; touchpad: a laptop's touchpad on Intel's I2C bus, as a "precision touchpad" with up to five
; fingers. The firmware's own tables (ACPI) say where it is: its I2C controller, its address,
; its registers, its speed and the pin it pulls low when a report waits. The brick starts
; the controller as Linux's LPSS and DesignWare drivers do, greets the pad as Linux's
; i2c-hid does, reads the pad's own description of its reports, and switches it from mouse
; to touchpad mode. Each report goes to the linux brick as a MOUSE message with bit 31 of
; n set, which makes the multitouch events Linux makes. A report waiting rings interrupt
; line 14 through the chip's GPIO pins: no timer and no polling, unless that line stays
; silent, which the brick tests once at start and says. The controller sleeps (D3) after
; a second with no report. On a machine whose firmware names no touchpad it does nothing.

; The DesignWare I2C controller's registers (facts from Synopsys' DW_apb_i2c, as Linux names them)
DW_CON   equ 0x00               ; 0x65: master, 400 kHz, repeated starts, never a slave
DW_TAR   equ 0x04               ; the address to talk to
DW_DATA  equ 0x10               ; a byte out, or a read (bit 8); bit 9 STOP, bit 10 RESTART
DW_SSH   equ 0x14               ; the clock's high and low counts, at 100 kHz
DW_SSL   equ 0x18
DW_FSH   equ 0x1C               ; and at 400 kHz or 1 MHz
DW_FSL   equ 0x20
DW_MASK  equ 0x30               ; which interrupts it sends: none, the brick looks
DW_RAW   equ 0x34               ; what happened: bit 6 the transfer broke off, bit 9 a STOP
DW_RXTL  equ 0x38
DW_TXTL  equ 0x3C
DW_CLR   equ 0x40               ; read: clears them all
DW_CLRAB equ 0x54               ; read: clears the broken-off transfer
DW_CLRST equ 0x60               ; read: clears the STOP
DW_EN    equ 0x6C               ; 1: on
DW_STAT  equ 0x70               ; bit 0 busy, bit 2 nothing to send, bit 5 driving the bus
DW_TXFLR equ 0x74               ; commands that wait
DW_RXFLR equ 0x78               ; bytes that came
DW_HOLD  equ 0x7C               ; how long a data line holds after the clock falls
DW_WHY   equ 0x80               ; why a transfer broke off
DW_ENST  equ 0x9C               ; bit 0: still on
DW_PARAM equ 0xF4               ; bits 16-23 and 8-15: its two queues' depth, less one
DW_VER   equ 0xF8
DW_TYPE  equ 0xFC               ; 0x44570140 on every DesignWare I2C
LP_CLOCK equ 0x200              ; Intel's LPSS wrapper: its clock (Linux leaves it alone on I2C)
LP_RESET equ 0x204              ; Intel's LPSS wrapper: 0 in reset, 7 out of it, with its DMA
LP_REMAP equ 0x240              ; and the controller's own address, 64 bits
LP_IDLE  equ 0x24C              ; its own sleep in D0 (D0i3): bit 2 asleep, bit 0 still busy,
                                ; bit 3 "restore me" (set on the Dell, 0 on Linux; a 1 written
                                ; clears it). [assumption] where PCI setting 0x9C points (0x24C1)
LP_GEN   equ 0x208              ; 0x05000000 on Linux, meaning unknown
LP_LTR   equ 0x210              ; how long it may wait for memory: busy, then idle (0x214)

TPD_IO   equ 0xFFFF848000000000 ; the controller's registers and the GPIO pins show here,
                                ; uncached (PML4 slot 265): one GiB each
TPD_WAIT equ 5000               ; µs a report's transfer may wait for its next byte,
TPD_SLOW equ 25000              ; and one while the pad is set up, as it may wake slowly
TPD_RESETS equ 3                ; tries of power on and reset before the pad is given up
TPD_TRIES equ 5                 ; tries for each transfer while the pad is set up
TPD_LINE equ 14                 ; the GPIO pins' interrupt line, as the firmware has it
TPD_CYCLE equ 1                 ; 0: no D3 and back to D0 before the controller is set up
TPD_HAND equ 1                  ; 1: once the pad is set up on I2C, tell Dell's firmware, so it
                                ; stops sending the same moves on PS/2 (tpd_hand). Never before:
                                ; in 0.0.258 that took the pad off PS/2 while I2C still failed

; tpd_state
TPD_NONE equ 0                  ; nothing: no touchpad, or it stopped
TPD_TEST equ 1                  ; the pin is read the other way round: does line 14 ring?
TPD_ON   equ 2                  ; line 14 brings each report
TPD_POLL equ 3                  ; line 14 is silent: the timer looks every 20 ms

%ifdef TEST
touchpad_hears equ bit(START) | bit(TICK) | bit(IRQ) | bit(KEY)
%else
touchpad_hears equ bit(START) | bit(TICK) | bit(IRQ)
%endif
touchpad_sends equ bit(MOUSE) | bit(TEXT)
touchpad_lines equ bit(TPD_LINE)
touchpad:
        mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh: Ctrl-F plays four made-up reports
        je tpd_key
%endif
        cmp eax, IRQ
        je tpd_irq
        cmp eax, TICK
        je tpd_tick
        cmp eax, START
        je tpd_start
.r:     ret

; tpd_start: read the firmware's facts, start the controller, set up the pin, greet the pad,
; learn its reports, switch it to touchpad mode, and test line 14.
tpd_start:
        push rbx
        push r12
        push r13
        mov byte [tpd_state], TPD_NONE
        mov byte [tpd_awake], 0
        mov byte [tpd_said], 0
        mov qword [tpd_due], 0
        mov qword [tpd_last], 0
        mov dword [tpd_lim], TPD_SLOW
        call tpd_acpi           ; none: no touchpad here, and nothing to say
        jc .out
        mov byte [tpd_step], 2
        mov eax, [tpd_v + 28]   ; SGIR: the pins' line,
        shl eax, 8
        or eax, [tpd_v + 4]     ; and TPDM: 0 when the pad's interrupt is a GPIO pin
        mov [tpd_why], eax
        cmp eax, TPD_LINE << 8
        jne .fail
        mov byte [tpd_step], 3
        call tpd_ctl
        jc .fail
        mov byte [tpd_step], 4
        call tpd_pin
        jc .fail
        mov byte [tpd_step], 5  ; the pad's descriptor: 30 bytes, version 1.00
        mov r12, [tpd_regs]
        mov ebx, TPD_TRIES      ; one that came back wrong is asked for again
.desc:  mov eax, [tpd_v + 12]
        mov [tpd_out], ax
        mov ecx, 2
        mov edx, 30
        call tpd_xfer
        jc .fail
        cld
        lea rsi, [tpd_in]
        lea rdi, [tpd_desc]
        mov ecx, 30
        rep movsb
        mov eax, [tpd_desc]
        mov [tpd_why], eax
        cmp eax, 0x0100001E
        je .dok
        dec ebx
        jz .fail
        mov ecx, 1
        call tpd_ms
        jmp .desc
.dok:
        movzx eax, word [tpd_desc + 10] ; its longest report
        cmp eax, 3
        jb .fail
        cmp eax, 512
        ja .fail
        mov byte [tpd_rtry], 0
; Power on, reset, and the description of its reports: up to TPD_RESETS times, as a pad
; still busy with its reset holds the bus and gives no bytes (0.0.360, one start in two).
.pow:   inc byte [tpd_rtry]
        mov byte [tpd_rgood], 0
        mov byte [tpd_step], 6
        mov dword [tpd_rms], 0
        mov byte [tpd_rans], 0
        mov edx, 0x0800         ; on (SET_POWER),
        call tpd_cmd
        jc .again
        mov ecx, 60             ; 60 ms for it to wake, as Linux's driver gives a pad,
        call tpd_ms
        mov edx, 0x0100         ; and start again (RESET)
        call tpd_cmd
        jc .again
        mov r13d, 100           ; the wait for its answer: 100 ms on the first try, as the
        cmp byte [tpd_rtry], 2  ; Dell's pad never pulls its pin and is ready by then
        jb .wt                  ; (0.0.361 waited a second each start); 500 ms on the
        mov r13d, 500           ; second and a second on the third, for a pad still busy
        je .wt
        mov r13d, 1000
.wt:    xor ebx, ebx            ; it pulls its pin low when done, and then answers two
.rst:   mov ecx, 1              ; zero bytes. A pin low before that is an old report: read
        call tpd_ms             ; it and wait on
        inc ebx
        cmp ebx, r13d
        jae .rgo
        mov rsi, [tpd_pad]
        test dword [rsi], 2
        jnz .rst
        xor ecx, ecx
        movzx edx, word [tpd_desc + 10]
        call tpd_xfer
        jnc .rz
        add ebx, 130            ; a read that failed took its five tries: about 130 ms
        jmp .rst
.rz:    cmp word [tpd_in], 0
        jne .rst
        mov byte [tpd_rans], 1
.rgo:   mov [tpd_rms], ebx
        mov byte [tpd_step], 7  ; the description of its reports
        movzx eax, word [tpd_desc + 6]
        mov [tpd_out], ax
        movzx edx, word [tpd_desc + 4]
        mov [tpd_why], edx
        cmp edx, 4096
        ja .fail
        mov ecx, 2
        call tpd_xfer
        jc .again
        movzx ecx, word [tpd_desc + 4]
        call tpd_parse
        jc .again
        mov byte [tpd_rgood], 1
        call tpd_rsay
        mov byte [tpd_step], 8
        call tpd_modes
        jc .fail
        call tpd_say
        mov dword [tpd_lim], TPD_WAIT
        mov byte [tpd_step], 9
        call tpd_listen
        jc .fail
        call tpd_hand           ; only now: the pointer must never be left with neither
        jmp .out
.again: call tpd_rsay           ; say how this try went, then once more from power on
        cmp byte [tpd_rtry], TPD_RESETS
        jb .pow
.fail:  call tpd_fail
.out:   pop r13
        pop r12
        pop rbx
        ret

; ---- The firmware's facts ----

; tpd_acpi: find the DSDT, the touchpad's I2C controller (TPD0 sits under I2Cn) and the
; numbers Intel's firmware keeps for it in its memory (GNVS and PNVA). CF = 1 if any is
; missing, or the firmware says there is no touchpad.
tpd_acpi:
        mov rax, PHYS
        mov rsi, [acpi_rsdp]
        test rsi, rsi
        jz .no
        mov rsi, [rsi + rax + 24]       ; the XSDT lists the tables
        test rsi, rsi
        jz .no
        add rsi, rax
        mov ecx, [rsi + 4]
        sub ecx, 36
        jbe .no
        shr ecx, 3
        jz .no
        add rsi, 36
.t:     mov rdi, [rsi]
        add rdi, rax
        cmp dword [rdi], 'FACP'
        je .f
        add rsi, 8
        dec ecx
        jnz .t
        jmp .no
.f:     mov esi, [rdi + 40]     ; the DSDT, or its 64-bit address if there is one
        cmp dword [rdi + 4], 148
        jb .d
        mov rdx, [rdi + 140]
        test rdx, rdx
        cmovnz rsi, rdx
.d:     test rsi, rsi
        jz .no
        add rsi, rax
        cmp dword [rsi], 'DSDT'
        jne .no
        mov [tpd_dsdt], rsi
        call tpd_bus
        jc .no
        mov [tpd_i2c], eax
        xor ebx, ebx            ; the facts, in the order of tpd_facts
.v:     mov r8d, [tpd_facts + rbx*8]
        mov r9d, [tpd_facts + rbx*8 + 4]
        call tpd_val
        jc .no
        mov [tpd_v + rbx*4], eax
        inc ebx
        cmp ebx, TPD_NFACTS
        jb .v
        cmp dword [tpd_v], 0    ; TPDT: 0, no touchpad
        je .no
        mov eax, [tpd_v + 16]   ; TPDS: 0 100 kHz, 1 400 kHz, 2 1 MHz
        cmp eax, 2
        ja .no
        imul eax, eax, 9        ; its three counts: high, low, hold, named for the bus
        lea r12, [tpd_sn + rax]
        mov r13d, [tpd_i2c]
        add r13d, '0'
        shl r13d, 24
.s:     mov r9d, [r12]
        and r9d, 0xFFFFFF
        or r9d, r13d
        mov r8d, 'GNVS'
        call tpd_val
        jc .no
        mov [tpd_v + rbx*4], eax
        add r12, 3
        inc ebx
        cmp ebx, TPD_NFACTS + 3
        jb .s
        clc
        ret
.no:    stc
        ret

; tpd_val: eax = field r9d of region r8d, read from the region's memory. CF = 1 if none.
; Changes rcx rdx rsi rdi r10 r11.
tpd_val:
        push r9
        call tpd_region
        pop r9
        jc .r
        push rax
        call tpd_field
        pop rsi
        jc .r
        mov ecx, eax
        shr eax, 3
        mov rdi, PHYS
        add rsi, rdi
        mov rax, [rsi + rax]
        and ecx, 7
        shr rax, cl
        mov ecx, edx
        mov edx, 1
        shl rdx, cl
        dec rdx
        cmp ecx, 32
        jb .m
        mov edx, -1
.m:     and rax, rdx
        clc
.r:     ret

; tpd_region: rax = where region r8d (SystemMemory) starts: a number, or a Name with one.
; CF = 1 if none. Changes rsi rdi r9 r11.
tpd_region:
        mov rdi, [tpd_dsdt]
        mov r11d, [rdi + 4]
        add r11, rdi
        lea rsi, [rdi + 36]
.f:     lea rax, [rsi + 16]
        cmp rax, r11
        jae .no
        cmp word [rsi], 0x805B  ; OperationRegion
        jne .n
        cmp [rsi + 2], r8d
        jne .n
        cmp byte [rsi + 6], 0
        jne .n
        movzx eax, byte [rsi + 7]
        cmp eax, 0x0C           ; a dword
        je .dw
        cmp eax, 0x0E           ; a qword
        je .qw
        mov r9d, [rsi + 7]      ; a name: find Name (it, dword)
        lea rsi, [rdi + 36]
.g:     lea rax, [rsi + 16]
        cmp rax, r11
        jae .no
        cmp byte [rsi], 0x08
        jne .gn
        cmp [rsi + 1], r9d
        jne .gn
        cmp byte [rsi + 5], 0x0C
        jne .gn
        mov eax, [rsi + 6]
        clc
        ret
.gn:    inc rsi
        jmp .g
.dw:    mov eax, [rsi + 8]
        clc
        ret
.qw:    mov rax, [rsi + 8]
        clc
        ret
.n:     inc rsi
        jmp .f
.no:    stc
        ret

; tpd_field: eax = the first bit of field r9d in a Field of region r8d, edx = its bits.
; CF = 1 if none. Changes rcx rsi rdi r10 r11.
tpd_field:
        mov rdi, [tpd_dsdt]
        mov r11d, [rdi + 4]
        add r11, rdi
        lea rsi, [rdi + 36]
.f:     lea rax, [rsi + 8]
        cmp rax, r11
        jae .no
        cmp word [rsi], 0x815B  ; Field
        je .op
        inc rsi
        jmp .f
.op:    add rsi, 2
        push rsi
        call tpd_pkg
        mov r10, rsi
        add r10, rax            ; its end
        cmp r10, r11
        cmova r10, r11
        add rsi, rcx
        call tpd_name
        add rsi, rcx
        inc rsi                 ; its flags
        cmp edx, r8d
        jne .next
        xor edi, edi            ; bits so far
.e:     cmp rsi, r10
        jae .next
        movzx eax, byte [rsi]
        test eax, eax
        jz .res
        cmp eax, 1
        je .acc
        cmp eax, 3
        je .ext
        cmp eax, '_'
        je .nm
        sub eax, 'A'
        cmp eax, 25
        ja .next                ; Connect, or what is not known: the next Field
.nm:    mov edx, [rsi]
        add rsi, 4
        push rdx
        call tpd_pkg
        pop rdx
        add rsi, rcx
        cmp edx, r9d
        je .yes
        add edi, eax
        jmp .e
.res:   inc rsi                 ; bits left out
        call tpd_pkg
        add rsi, rcx
        add edi, eax
        jmp .e
.acc:   add rsi, 3              ; how it is read: no bits
        jmp .e
.ext:   add rsi, 4
        jmp .e
.next:  pop rsi
        jmp .f
.yes:   pop rsi
        mov edx, eax
        mov eax, edi
        clc
        ret
.no:    stc
        ret

; tpd_pkg: eax = the AML length at rsi, ecx = its bytes. Changes rdx.
tpd_pkg:
        movzx eax, byte [rsi]
        mov ecx, eax
        shr ecx, 6
        jnz .more
        and eax, 0x3F
        mov ecx, 1
        ret
.more:  and eax, 0x0F
        movzx edx, byte [rsi + 1]
        shl edx, 4
        or eax, edx
        cmp ecx, 2
        jb .d
        movzx edx, byte [rsi + 2]
        shl edx, 12
        or eax, edx
        cmp ecx, 3
        jb .d
        movzx edx, byte [rsi + 3]
        shl edx, 20
        or eax, edx
.d:     inc ecx
        ret

; tpd_name: edx = the last 4-byte part of the AML name at rsi, ecx = the name's bytes.
tpd_name:
        mov rcx, rsi
.p:     cmp byte [rcx], 0x5C    ; the root
        je .s
        cmp byte [rcx], 0x5E    ; the parent
        jne .t
.s:     inc rcx
        jmp .p
.t:     cmp byte [rcx], 0x2E    ; two parts
        je .two
        cmp byte [rcx], 0x2F    ; more
        je .many
        cmp byte [rcx], 0
        je .none
        mov edx, [rcx]
        add rcx, 4
        jmp .len
.two:   mov edx, [rcx + 5]
        add rcx, 9
        jmp .len
.many:  movzx edx, byte [rcx + 1]
        lea rcx, [rcx + rdx*4 + 2]
        mov edx, [rcx - 4]
        jmp .len
.none:  xor edx, edx
        inc rcx
.len:   sub rcx, rsi
        ret

; tpd_bus: eax = n of the "\_SB.PC00.I2Cn" the DSDT's TPD0 device names. CF = 1 if none.
tpd_bus:
        mov rdi, [tpd_dsdt]
        mov r11d, [rdi + 4]
        add r11, rdi
        lea rsi, [rdi + 42]
.f:     lea rax, [rsi + 8]
        cmp rax, r11
        jae .no
        cmp dword [rsi], 'TPD0'
        jne .n
        mov r10d, 3             ; Device: 5B 82, its length (1 to 4 bytes), its name
.b:     mov rax, rsi
        sub rax, r10
        cmp word [rax], 0x825B
        jne .bn
        push rsi
        lea rsi, [rax + 2]
        call tpd_pkg
        mov r8, rsi
        add r8, rax             ; the device's end
        pop rsi
        lea edx, [r10 - 2]
        cmp ecx, edx
        jne .bn
        mov rcx, rsi
.s:     lea rax, [rcx + 6]
        cmp rax, r8
        jae .bn
        cmp dword [rcx], '.I2C'
        jne .sn
        movzx eax, byte [rcx + 4]
        sub eax, '0'
        cmp eax, 9
        ja .sn
        cmp byte [rcx + 5], 0
        jne .sn
        clc
        ret
.sn:    inc rcx
        jmp .s
.bn:    inc r10d
        cmp r10d, 6
        jbe .b
.n:     inc rsi
        jmp .f
.no:    stc
        ret

; ---- The controller ----

; tpd_ctl: find the controller (I2C n on bus 0), check that it is one of Intel's, find its
; registers, and start it. CF = 1 if not.
tpd_ctl:
        push rbx
        mov eax, [tpd_i2c]      ; I2C 0-3: slot 0x15, 4-5: slot 0x19
        mov ebx, 0x15
        cmp eax, 4
        jb .fn
        mov ebx, 0x19
        sub eax, 4
.fn:    shl eax, 8
        mov [tpd_fn], eax
        mov [tpd_slot], ebx
        xor ecx, ecx
        call tpd_pci
        mov [tpd_why], eax
        cmp ax, 0x8086
        jne .no
        shr eax, 16
        lea rsi, [tpd_ids]
        mov ecx, tpd_ids_n
.id:    cmp ax, [rsi]
        je .ok
        add rsi, 2
        dec ecx
        jnz .id
        jmp .no
.ok:    mov r10d, 1             ; where it keeps its sleep state (D0-D3)
        call tpd_cap
        mov [tpd_pm], eax
        mov ecx, 0x10           ; BAR 0, 64 bits wide
        call tpd_pci
        mov [tpd_bar], eax
        mov ebx, eax
        and eax, 6
        cmp eax, 4
        mov eax, 0
        jne .b32
        mov ecx, 0x14
        call tpd_pci
.b32:   mov [tpd_bar + 4], eax
        shl rax, 32
        and ebx, -16
        or rax, rbx
        jnz .map
        test byte [tpd_bar], 4  ; no address (the Dell's firmware gives it none), and
        jz .no                  ; only a 64-bit one is free: Linux gives it one too
        call tpd_place
        jc .no
        mov ecx, [tpd_bar]
        and ecx, 15
        or ecx, eax
        mov [tpd_bar], ecx
        mov rdx, rax
        shr rdx, 32
        mov [tpd_bar + 4], edx
        push rax
        lea rsi, [tpd_placem]
        mov ecx, tpd_placem_n
        call tpd_at
        pop rax
.map:   xor ecx, ecx
        call tpd_window
        mov [tpd_regs], rax
%if TPD_CYCLE
        mov ecx, [tpd_pm]       ; D3 first, as Linux's runtime PM leaves it between uses;
        test ecx, ecx           ; tpd_up then brings it to D0 with a clean start
        jz .up
        add ecx, 4
        call tpd_pci
        or eax, 3
        out dx, eax
        mov ecx, 10
        call tpd_ms
.up:
%endif
        call tpd_up
        jc .no
        pop rbx
        clc
        ret
.no:    pop rbx
        stc
        ret

; tpd_place: rax = where a 4 KiB BAR can go that no device or bridge on bus 0 uses:
; past the highest 64-bit one. A BAR is at most as big as its address's lowest set bit,
; so each is taken to end that far on. CF = 1 if bus 0 has none above 4 GiB.
tpd_place:
        push rbx
        push r12
        push r13
        push r14
        push r15
        xor r12d, r12d          ; the highest end so far
        xor ebx, ebx            ; the slot
.slot:  xor r13d, r13d          ; the function, << 8
.fn:    mov ecx, r13d
        call pci
        cmp ax, 0xFFFF
        je .nofn
        lea ecx, [r13 + 0x0C]
        call pci
        shr eax, 16
        movzx r14d, al          ; its header's type; bit 7: it has more functions
        mov r15d, 0x10
.bar:   mov ecx, 0x24           ; a device has six BARs,
        test r14b, 0x7F
        jz .lim
        mov ecx, 0x14           ; a bridge two
.lim:   cmp r15d, ecx
        ja .win
        lea ecx, [r13 + r15]
        call pci
        add r15d, 4
        test al, 1
        jnz .bar                ; I/O ports
        mov edx, eax
        and edx, 6
        cmp edx, 4
        jne .bar                ; 32 bits wide
        and eax, -16
        mov r8d, eax
        lea ecx, [r13 + r15]
        call pci
        add r15d, 4
        shl rax, 32
        or rax, r8
        mov rdx, rax
        shr rdx, 32
        jz .bar                 ; below 4 GiB
        mov rdx, rax
        neg rdx
        and rdx, rax
        add rax, rdx
        cmp rax, r12
        cmova r12, rax
        jmp .bar
.win:   mov eax, r14d
        and eax, 0x7F
        cmp eax, 1
        jne .next
        lea ecx, [r13 + 0x24]   ; a bridge's 64-bit window: where its limit ends
        call pci
        mov r8d, eax
        and eax, 0xF
        cmp eax, 1
        jne .next
        lea ecx, [r13 + 0x2C]
        call pci
        shl rax, 32
        mov edx, r8d
        shr edx, 16
        and edx, 0xFFF0
        shl rdx, 16
        or rax, rdx
        add rax, 0x100000
        cmp rax, r12
        cmova r12, rax
.next:  test r13d, r13d
        jnz .more
        test r14b, r14b
        jns .ns
.more:  add r13d, 0x100
        cmp r13d, 0x800
        jb .fn
.ns:    inc ebx
        cmp ebx, 32
        jb .slot
        mov rax, r12
        add rax, 0xFFF
        and rax, -0x1000
        mov rdx, rax
        shr rdx, 32
        cmp rdx, 1              ; CF = 1: nothing above 4 GiB
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret
.nofn:  test r13d, r13d
        jnz .more
        jmp .ns

; tpd_at: "touchpad: " the ecx bytes at rsi, then rax in 12 hex digits.
tpd_at: push rax
        lea rdi, [tpd_text]
        push rsi
        push rcx
        lea rsi, [tpd_name1]
        mov ecx, tpd_name1_n
        call tpd_put
        pop rcx
        pop rsi
        call tpd_put
        mov rdx, [rsp]
        shr rdx, 32
        shl edx, 16
        mov ecx, 4
        call tpd_hex
        pop rdx
        mov ecx, 8
        call tpd_hex
        jmp tpd_end

; tpd_up: wake the controller (D0), give it back its address, and start it as Linux's
; LPSS and DesignWare drivers do. r12 = its registers. CF = 1 if it does not answer.
tpd_up: mov ecx, [tpd_pm]
        test ecx, ecx
        jz .d0
        add ecx, 4
        call tpd_pci
        test al, 3
        jz .d0
        and eax, ~3
        out dx, eax
        mov ecx, 10             ; the 10 ms PCI asks after D3
        call tpd_ms
.d0:    mov ecx, 0x10           ; its address, which D3 may have lost
        call tpd_pci
        mov eax, [tpd_bar]
        out dx, eax
        mov ecx, 0x14
        call tpd_pci
        mov eax, [tpd_bar + 4]
        test dword [tpd_bar], 4
        jz .cmd
        out dx, eax
.cmd:   mov ecx, 4
        call tpd_pci
        or eax, 6               ; it answers at its registers
        out dx, ax
        mov r12, [tpd_regs]
        mov dword [r12 + LP_RESET], 0
        mov dword [r12 + LP_RESET], 7
        mov eax, [tpd_bar]
        and eax, -16
        mov [r12 + LP_REMAP], eax
        mov eax, [tpd_bar + 4]
        mov [r12 + LP_REMAP + 4], eax
        mov eax, [r12 + LP_IDLE]
        mov [tpd_idl0], eax
        test eax, 0x0C
        jz .awake
        and eax, ~4             ; asleep in D0, or wants its state restored: wake it, write
                                ; bit 3 back to clear it, and wait while it is busy
        mov [r12 + LP_IDLE], eax
        mov ecx, 1000
.busy:  test dword [r12 + LP_IDLE], 1
        jz .awake
        in al, 0x80
        dec ecx
        jnz .busy
.awake: mov eax, [r12 + DW_TYPE]
        mov [tpd_why], eax
        cmp eax, 0x44570140
        jne .no
        call tpd_halt
        jc .no
        mov eax, [tpd_v + 32]   ; the clock's counts, as the firmware has them
        mov ecx, [tpd_v + 36]
        cmp dword [tpd_v + 16], 0
        jne .fast
        mov [r12 + DW_SSH], eax
        mov [r12 + DW_SSL], ecx
        mov eax, 0x63
        jmp .con
.fast:  mov [r12 + DW_FSH], eax
        mov [r12 + DW_FSL], ecx
        mov eax, 0x65
.con:   mov [r12 + DW_CON], eax
        mov eax, [tpd_v + 40]
        cmp dword [r12 + DW_VER], 0x3131312A
        jb .h
        test eax, 0xFF0000
        jnz .h
        or eax, 1 << 16         ; and one clock of hold when reading, as Linux sets
.h:     mov [r12 + DW_HOLD], eax
        mov dword [r12 + DW_TXTL], 0
        mov dword [r12 + DW_RXTL], 0
        mov dword [r12 + DW_MASK], 0
        mov eax, [r12 + DW_PARAM]
        movzx ecx, ah           ; the shorter of its two queues
        shr eax, 16
        movzx eax, al
        cmp eax, ecx
        cmova eax, ecx
        inc eax
        mov [tpd_depth], eax
        mov byte [tpd_awake], 1
        clc
        ret
.no:    stc
        ret

; tpd_down: the controller sleeps (D3), as Linux lets it when the pad is still.
tpd_down:
        mov byte [tpd_awake], 0
        mov ecx, [tpd_pm]
        test ecx, ecx
        jz .r
        add ecx, 4
        call tpd_pci
        or eax, 3
        out dx, eax
.r:     ret

; tpd_halt: the controller off, and wait until it is. CF = 1 if it stays on.
tpd_halt:
        mov dword [r12 + DW_EN], 0
        mov ecx, 10000
.w:     test dword [r12 + DW_ENST], 1
        jz .r
        in al, 0x80
        dec ecx
        jnz .w
        stc
.r:     ret

; tpd_xfer: one I2C transfer to the pad: ecx bytes from tpd_out, then edx bytes into tpd_in
; (none if 0), with a repeated start between. While the pad is set up it tries up to
; TPD_TRIES times, 1 ms apart, as Linux too finds its first reads lost. A report gets one
; try: the next tick tries again. CF = 1 if the pad did not answer; tpd_why says why.
; r12 = the registers.
tpd_xfer:
        push rbx
        xor ebx, ebx
.t:     inc ebx
        mov [tpd_tries], ebx
        push rcx
        push rdx
        call tpd_try
        pop rdx
        pop rcx
        jnc .r
        cmp byte [tpd_step], 9
        jae .no
        cmp ebx, TPD_TRIES
        jae .no
        push rcx
        mov ecx, 1
        call tpd_ms
        pop rcx
        jmp .t
.no:    stc
.r:     pop rbx
        ret

tpd_try:
        push rbx
        push r13
        push r14
        push r15
        xor r15d, r15d
        mov r13d, ecx
        mov r14d, edx
        call tpd_halt
        jc .bad
        movzx eax, byte [tpd_v + 8]     ; TPDB: its address
        mov [r12 + DW_TAR], eax
        mov eax, [r12 + DW_CLR]
        mov dword [r12 + DW_EN], 1
        mov ecx, [tpd_lim]
.ena:   test dword [r12 + DW_RAW], 0x10 ; ready: its queue says "empty". Linux sends bytes only
        jnz .go                         ; then; on the Dell, bytes sent while "on" alone are lost
        in al, 0x80
        dec ecx
        jnz .ena
        jmp .bad
.go:    mov eax, [tpd_lim]
        sub eax, ecx
        mov [tpd_rdy], eax      ; how long it took, in waits of about 1 us
        xor ebx, ebx
.w:     cmp ebx, r13d
        jae .rd
        call tpd_room
        jc .bad
        movzx eax, byte [tpd_out + rbx]
        inc ebx
        cmp ebx, r13d
        jne .put
        test r14d, r14d
        jnz .put
        or eax, 0x200           ; the last byte, and nothing to read: STOP
.put:   mov [r12 + DW_DATA], eax
        jmp .w                  ; no pause between bytes: the pad lets go of a bus held
                                ; over 20 ms (0.0.261 looked 22 ms after the first byte)
.rd:    mov eax, [r12 + DW_TXFLR]       ; what the queue took, before the bus can empty it
        mov [tpd_q1], eax
        mov eax, [r12 + DW_RAW]
        mov [tpd_r1], eax
        xor ebx, ebx            ; reads asked for
        xor r15d, r15d          ; bytes read
        mov dword [tpd_idle], 0
.q:     cmp ebx, r14d
        jae .rx
        mov eax, [r12 + DW_TXFLR]
        cmp eax, [tpd_depth]
        jae .rx
        mov eax, ebx
        sub eax, r15d
        cmp eax, [tpd_depth]    ; no more asked than its queue holds
        jae .rx
        mov eax, 0x100
        test ebx, ebx
        jnz .q1
        test r13d, r13d
        jz .q1
        or eax, 0x400           ; RESTART before the first read
.q1:    inc ebx
        cmp ebx, r14d
        jne .q2
        or eax, 0x200           ; STOP after the last
.q2:    mov [r12 + DW_DATA], eax
        jmp .q
.rx:    cmp r15d, r14d
        jae .stop
        mov ecx, [r12 + DW_RXFLR]
        test ecx, ecx
        jz .idle
.b:     mov eax, [r12 + DW_DATA]
        mov [tpd_in + r15], al
        inc r15d
        mov dword [tpd_idle], 0
        cmp r15d, r14d
        jae .stop
        dec ecx
        jnz .b
        jmp .q
.idle:  test dword [r12 + DW_RAW], 0x40
        jnz .bad
        in al, 0x80
        inc dword [tpd_idle]
        mov eax, [tpd_idle]
        cmp eax, [tpd_lim]
        jb .q
        jmp .bad
.stop:  mov ecx, [tpd_lim]
.s:     mov eax, [r12 + DW_RAW]
        test eax, 0x40
        jnz .bad
        test eax, 0x200
        jnz .done
        in al, 0x80
        dec ecx
        jnz .s
.bad:   call tpd_note
        mov eax, [tpd_abrt]
        mov [tpd_why], eax
        mov eax, [r12 + DW_CLRAB]
        mov eax, [r12 + DW_ENST]
        or eax, [r12 + DW_EN]
        test eax, 1
        jz .off
        mov dword [r12 + DW_EN], 1      ; still busy: break off, which ends with a STOP,
        mov ecx, 25                     ; 25 µs after it is on, as the databook asks
.on:    in al, 0x80
        dec ecx
        jnz .on
        mov dword [r12 + DW_EN], 3
        mov ecx, 1000
.ab:    test dword [r12 + DW_EN], 2
        jz .off
        in al, 0x80
        dec ecx
        jnz .ab
.off:   mov dword [r12 + DW_EN], 0
        stc
        jmp .r
.done:  cmp byte [tpd_step], 9
        jae .fin
        call tpd_note
.fin:   mov eax, [r12 + DW_CLRST]
        mov dword [r12 + DW_EN], 0
        clc
.r:     pop r15
        pop r14
        pop r13
        pop rbx
        ret

; tpd_note: the controller's state after a transfer (r15d bytes came), for tpd_detail.
tpd_note:
        mov eax, [r12 + DW_RAW]
        mov [tpd_raw], eax
        mov eax, [r12 + DW_STAT]
        mov [tpd_stat], eax
        mov eax, [r12 + DW_RXFLR]
        shl eax, 16
        or eax, [r12 + DW_TXFLR]
        mov [tpd_flr], eax
        mov eax, [r12 + DW_WHY]
        mov [tpd_abrt], eax
        mov eax, [r12 + DW_EN]
        mov [tpd_en], eax
        mov eax, [r12 + DW_ENST]
        mov [tpd_enst], eax
        mov eax, [r12 + DW_CON]
        mov [tpd_con], eax
        mov eax, [r12 + DW_TAR]
        mov [tpd_tar], eax
        mov [tpd_got], r15d
        ret

; tpd_room: wait until the controller's queue has room. CF = 1 if it never does. (Up to
; 0.0.260 it left "jb" carry set when there was room, so no byte ever went out.)
tpd_room:
        mov ecx, [tpd_lim]
.w:     mov eax, [r12 + DW_TXFLR]
        cmp eax, [tpd_depth]
        jb .r
        in al, 0x80
        dec ecx
        jnz .w
        stc
        ret
.r:     clc
        ret

; tpd_cmd: send the pad's command register two bytes: dl, then dh. CF = 1 if it did not
; take them.
tpd_cmd:
        movzx eax, word [tpd_desc + 16]
        mov [tpd_out], ax
        mov [tpd_out + 2], dx
        mov ecx, 4
        xor edx, edx
        jmp tpd_xfer

; tpd_pci: eax = the controller's PCI setting ecx. dx = the port to write it.
tpd_pci:
        push rbx
        mov ebx, [tpd_slot]
        or ecx, [tpd_fn]
        call pci
        pop rbx
        ret

; tpd_cap: eax = where the controller keeps capability r10b, 0 for none. Changes rcx rdx r9.
tpd_cap:
        mov ecx, 4
        call tpd_pci
        bt eax, 20
        jnc .no
        mov ecx, 0x34
        call tpd_pci
        movzx r9d, al
        mov edx, 48
.c:     and r9d, 0xFC
        jz .no
        mov ecx, r9d
        push rdx
        call tpd_pci
        pop rdx
        cmp al, r10b
        je .yes
        shr eax, 8
        movzx r9d, al
        dec edx
        jnz .c
.no:    xor eax, eax
        ret
.yes:   mov eax, r9d
        ret

; tpd_window: rax = a physical address. rax = where to reach it: its GiB shows at TPD_IO
; + ecx GiB (ecx 0 or 1), uncached. Changes rcx rsi.
tpd_window:
        mov rsi, rax
        and rax, -0x40000000
        or rax, 0x9B            ; present, writable, uncached, 1 GiB
        mov [tpd_pdpt + rcx*8], rax
        lea rax, [tpd_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 265 * 8], rax
        and esi, 0x3FFFFFFF
        shl rcx, 30
        mov rax, TPD_IO
        add rax, rcx
        add rax, rsi
        invlpg [rax]
        ret

tpd_ms: imul ecx, ecx, 1000     ; ecx ms, as port 0x80 takes about 1 µs
.w:     in al, 0x80
        dec ecx
        jnz .w
        ret

; ---- The pin ----

; tpd_pin: find the pad's pin (GPDI: its pad, group and community), check that it is an
; input pin in GPIO mode, turn every pin's interrupt off as Linux's driver does at start,
; and take ours: the system owns it, and low means "a report waits". CF = 1 if not.
tpd_pin:
        mov eax, [tpd_v + 20]
        mov [tpd_why], eax
        mov ecx, eax
        shr ecx, 10
        and ecx, 7              ; its community
        cmp ecx, 4
        ja .no
        mov edx, eax
        shr edx, 7
        and edx, 7              ; its group
        cmp edx, 3
        ja .no
        lea r8d, [rcx*4 + rdx]
        movzx r8d, word [tpd_padcfg + r8*2]
        test r8d, r8d
        jz .no
        and eax, 0x7F
        mov [tpd_bit], eax
        shl eax, 4              ; 16 bytes a pin
        add r8d, eax
        shl edx, 2
        mov [tpd_grp], edx
        mov r9d, ecx
        mov eax, [tpd_v + 24]   ; SBRG: the chip's sideband registers
        test eax, eax
        jz .no
        add rax, 0xD10000       ; community 0; all five sit in one GiB
        mov rdx, rax
        add rdx, 0x4FFFF
        xor rdx, rax
        shr rdx, 30
        jnz .no
        push r8
        push r9
        mov ecx, 1
        call tpd_window
        pop r9
        pop r8
        mov [tpd_gpio], rax
        shl r9d, 16
        add rax, r9
        mov [tpd_comm], rax
        mov edx, [rax + 0x0C]   ; where its pins' settings start: 0x600, as the firmware's
        mov [tpd_why], edx      ; table has it
        cmp edx, 0x600
        jne .no
        add rax, r8
        mov [tpd_pad], rax
        mov edx, [rax]
        mov [tpd_why], edx
        test edx, 0xF << 10     ; GPIO mode,
        jnz .no
        and edx, 0x300
        cmp edx, 0x100          ; an input
        jne .no
        mov rsi, [tpd_gpio]     ; every pin's interrupt off, and its status clear
        lea rdi, [tpd_padcfg]
        mov ecx, 5 * 4
.m:     cmp word [rdi], 0
        je .mn
        mov eax, 5 * 4
        sub eax, ecx
        mov edx, eax
        shr edx, 2
        shl edx, 16             ; the community
        and eax, 3
        shl eax, 2              ; the group
        add rdx, rax
        mov dword [rsi + rdx + 0x210], 0
        mov dword [rsi + rdx + 0x200], -1
.mn:    add rdi, 2
        dec ecx
        jnz .m
        mov rsi, [tpd_comm]
        mov eax, [tpd_grp]
        mov ecx, [tpd_bit]
        mov edx, [rsi + rax + 0x140]    ; the system owns it (HOSTSW_OWN), as the
        bts edx, ecx                    ; firmware's _INI would set
        mov [rsi + rax + 0x140], edx
        mov rsi, [tpd_pad]
        mov eax, [rsi]
        and eax, ~(3 << 25)     ; a level,
        bts eax, 23             ; read the other way round: low rings
        mov [rsi], eax
        call tpd_clear
        clc
        ret
.no:    stc
        ret

; tpd_clear: clear the pin's status (GPI_IS), so a report that comes later rings again.
tpd_clear:
        mov rsi, [tpd_comm]
        mov eax, [tpd_grp]
        mov ecx, [tpd_bit]
        xor edx, edx
        bts edx, ecx
        mov [rsi + rax + 0x200], edx
        ret

; tpd_inv: the pin read as the pad means it again, after the test of line 14.
tpd_inv:
        mov rsi, [tpd_pad]
        mov eax, [rsi]
        bts eax, 23
        mov [rsi], eax
        jmp tpd_clear

; tpd_listen: line 14 on an edge (as a level, the 8259 would ask again and again), its
; interrupt through, our pin's interrupt on, and a test: the pin read the other way round
; looks like a report at once. An IRQ within 100 ms means the line works. CF = 1 if the
; line is refused.
tpd_listen:
        mov ecx, TPD_LINE - 8
        mov edx, 0x4D1
        in al, dx
        btr eax, ecx
        out dx, al
        mov edi, TPD_LINE
        call irq_on
        mov dword [tpd_why], TPD_LINE
        cmp eax, -1
        je .no
        mov rsi, [tpd_comm]
        mov eax, [tpd_grp]
        mov ecx, [tpd_bit]
        mov edx, [rsi + rax + 0x210]
        bts edx, ecx
        mov [rsi + rax + 0x210], edx
        mov byte [tpd_state], TPD_TEST
        mov qword [tpd_due], 0
        mov rsi, [tpd_pad]
        mov eax, [rsi]
        btr eax, 23
        mov [rsi], eax
        mov eax, 10
        call tick_want
        clc
        ret
.no:    stc
        ret

; ---- Reports ----

tpd_irq:
        cmp dword [rdi + 4], TPD_LINE
        jne touchpad.r
        movzx eax, byte [tpd_state]
        cmp eax, TPD_ON
        je tpd_drain
        cmp eax, TPD_NONE
        je touchpad.r
        call tpd_inv            ; the line works (also when it rang after the test gave up)
        mov byte [tpd_state], TPD_ON
        lea rsi, [tpd_okm]
        mov edx, tpd_okm_n
        call print
        jmp tpd_drain

tpd_tick:
        movzx eax, byte [tpd_state]
        cmp eax, TPD_NONE
        je touchpad.r
        mov rdx, [rdi + 8]      ; ms since boot
        mov [tpd_now], rdx
        cmp eax, TPD_TEST
        jne .look
        cmp qword [tpd_due], 0
        jne .late
        add rdx, 100
        mov [tpd_due], rdx
.want:  mov eax, 20
        jmp tick_want
.late:  cmp rdx, [tpd_due]
        jb .want
        mov rsi, [tpd_pad]      ; no IRQ came: the timer looks from now on
        mov eax, [rsi]
        mov [tpd_why], eax
        call tpd_inv
        mov byte [tpd_state], TPD_POLL
        call tpd_silent
.look:  call tpd_drain          ; ON: a report whose ring was lost; POLL: each report
        cmp byte [tpd_awake], 0
        je .p
        cmp byte [tpd_seen], 0
        je .still
        mov byte [tpd_seen], 0
        mov rax, [tpd_now]
        mov [tpd_last], rax
        mov eax, 1000
        call tick_want
        jmp .p
.still: mov rax, [tpd_now]
        sub rax, [tpd_last]
        cmp rax, 1000
        jb .p
        call tpd_down           ; a second with no report: the controller sleeps
.p:     cmp byte [tpd_state], TPD_POLL
        je .want
        ret

; tpd_drain: while the pin is low, read a report. The status is cleared before each look,
; so a report that comes after the last look rings line 14 again.
tpd_drain:
        push rbx
        push r12
        mov ebx, 16
.d:     call tpd_clear
        mov rsi, [tpd_pad]
        test dword [rsi], 2     ; the pin is high: nothing waits
        jnz .r
        call tpd_read
        jc .r
        dec ebx
        jnz .d
.r:     pop r12
        pop rbx
        ret

; tpd_read: wake the controller if it sleeps, read one report and send it on. CF = 1 if
; that failed; the first failure is said.
tpd_read:
        cmp byte [tpd_awake], 0
        jne .go
        call tpd_up
        jc .bad
.go:    mov r12, [tpd_regs]
        xor ecx, ecx
        movzx edx, word [tpd_desc + 10]
        call tpd_xfer
        jc .bad
        mov byte [tpd_seen], 1
        call tpd_decode
        clc
        ret
.bad:   cmp byte [tpd_said], 0
        jne .r
        mov byte [tpd_said], 1
        lea rdi, [tpd_text]
        lea rsi, [tpd_lostm]
        mov ecx, tpd_lostm_n
        call tpd_put
        call tpd_whyhex
.r:     stc
        ret

; tpd_odd: a report that is no touchpad report (an empty one is the pad's word that it
; reset itself; a mouse report means it is a mouse again, and frame gets nothing). After 8
; in a row the pad is put in touchpad mode again; the first five times are said, with the
; report's number and length. r12 = the registers.
tpd_odd:
        inc byte [tpd_oddn]
        cmp byte [tpd_oddn], 8
        jb .r
        mov byte [tpd_oddn], 0
        cmp byte [tpd_odds], 5  ; five times at most, so that a pad that will not take
        jae .r                  ; the mode cannot keep the first core busy
        inc byte [tpd_odds]
        mov eax, [tpd_in]
        and eax, 0xFFFFFF
        mov [tpd_why], eax
        lea rdi, [tpd_text]
        lea rsi, [tpd_oddm]
        mov ecx, tpd_oddm_n
        call tpd_put
        call tpd_whyhex
%ifndef TEST
        jmp tpd_modes
%endif
.r:     ret

; tpd_decode: one report in tpd_in (its length, its number, its data) to the linux brick:
; MOUSE with n = the fingers down (bit f for finger f: tip and no palm), the button at bit
; 8 and bit 31; a = the first four fingers' x, 16 bits each, b their y, c = the fifth's x
; and y, then each finger's contact number (6 bits each) from bit 32.
tpd_decode:
        movzx eax, word [tpd_in]
        cmp eax, 3
        jb tpd_odd
        movzx eax, byte [tpd_in + 2]
        cmp al, [tpd_trid]
        jne tpd_odd
        mov byte [tpd_oddn], 0
        push rbx
        push r12
        push r13
        push r14
        push r15
        movzx edi, word [tpd_ccoff]
        movzx esi, byte [tpd_ccsiz]
        call tpd_bits
        mov r14d, eax           ; the fingers this report has
        xor r15d, r15d          ; those down
        xor ebx, ebx
        mov qword [tpd_ma], 0
        mov qword [tpd_mb], 0
        mov qword [tpd_mc], 0
.f:     cmp bl, [tpd_nf]
        jae .send
        cmp ebx, r14d
        jae .send
        imul r12d, ebx, 5       ; its fields: confidence, tip, contact, x, y
        mov edi, 1
        call .get
        test eax, eax
        jz .pos
        cmp byte [tpd_siz + r12], 0
        je .down                ; no confidence field: a finger
        xor edi, edi
        call .get
        test eax, eax
        jz .pos                 ; a palm
.down:  bts r15d, ebx
.pos:   mov edi, 3
        call .get
        movzx r13d, ax
        mov edi, 4
        call .get
        movzx eax, ax
        cmp ebx, 4
        jae .five
        mov ecx, ebx
        shl ecx, 4
        shl r13, cl
        or [tpd_ma], r13
        shl rax, cl
        or [tpd_mb], rax
        jmp .id
.five:  shl eax, 16
        or eax, r13d
        or [tpd_mc], rax
.id:    mov edi, 2
        call .get
        and eax, 63
        lea ecx, [rbx + rbx*2]
        lea ecx, [rcx*2 + 32]
        shl rax, cl
        or [tpd_mc], rax
        inc ebx
        jmp .f
.send:  movzx edi, word [tpd_btoff]
        movzx esi, byte [tpd_btsiz]
        call tpd_bits
        and eax, 1
        shl eax, 8
        or eax, r15d
        bts eax, 31
        mov esi, eax
        mov edi, MOUSE
        mov rdx, [tpd_ma]
        mov rcx, [tpd_mb]
        mov r8, [tpd_mc]
        call send
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
.r:     ret
.get:   add edi, r12d           ; eax = field edi of this finger
        movzx esi, byte [tpd_siz + rdi]
        movzx edi, word [tpd_off + rdi*2]
        jmp tpd_bits

; tpd_bits: eax = the esi bits (up to 32) from bit edi of the report's data.
tpd_bits:
        mov eax, edi
        shr eax, 3
        mov rax, [tpd_in + 3 + rax]
        mov ecx, edi
        and ecx, 7
        shr rax, cl
        mov ecx, esi
        mov edx, 1
        shl rdx, cl
        dec rdx
        and rax, rdx
        ret

; ---- The pad's description of its reports ----

; tpd_parse: read the HID report descriptor in tpd_in (ecx bytes) as Linux's parser does,
; and keep where the touchpad report has each finger's fields, the finger count and the
; button, and where the settings reports have the mode and the two switches. CF = 1 if it
; has no touchpad report.
tpd_parse:
        push rbx
        push r12
        push r13
        push r14
        push r15
        cld
        mov r8d, ecx
        lea rdi, [tpd_lay]
        mov ecx, tpd_lay_n
        xor eax, eax
        rep stosb
        lea rbx, [tpd_in]
        lea r15, [rbx + r8]     ; the end
.i:     cmp rbx, r15
        jae .end
        movzx eax, byte [rbx]
        inc rbx
        cmp eax, 0xFE
        jne .short
        movzx eax, byte [rbx]   ; a long item: its bytes, then its tag
        lea rbx, [rbx + rax + 2]
        jmp .i
.short: mov ecx, eax
        and ecx, 3
        cmp ecx, 3
        jne .sz
        mov ecx, 4
.sz:    xor edx, edx
        test ecx, ecx
        jz .got
        mov edx, [rbx]
        cmp ecx, 1
        jne .s2
        movzx edx, dl
.s2:    cmp ecx, 2
        jne .s4
        movzx edx, dx
.s4:    add rbx, rcx
.got:   and eax, 0xFC
        cmp eax, 0x04
        je .page
        cmp eax, 0x74
        je .size
        cmp eax, 0x84
        je .rid
        cmp eax, 0x94
        je .count
        cmp eax, 0xA4
        je .push
        cmp eax, 0xB4
        je .pop
        cmp eax, 0x08
        je .usage
        cmp eax, 0x80
        je .input
        cmp eax, 0xB0
        je .feat
        cmp eax, 0x90
        je .clear
        cmp eax, 0xA0
        je .coll
        cmp eax, 0xC0
        je .endc
        jmp .i
.page:  mov [tpd_g], edx
        jmp .i
.size:  mov [tpd_g + 4], edx
        jmp .i
.rid:   movzx edx, dl
        mov [tpd_g + 8], edx
        jmp .i
.count: mov [tpd_g + 12], edx
        jmp .i
.push:  mov eax, [tpd_gsp]
        cmp eax, 4
        jae .i
        inc dword [tpd_gsp]
        shl eax, 4
        movdqu xmm0, [tpd_g]
        movdqu [tpd_gs + rax], xmm0
        jmp .i
.pop:   mov eax, [tpd_gsp]
        test eax, eax
        jz .i
        dec eax
        mov [tpd_gsp], eax
        shl eax, 4
        movdqu xmm0, [tpd_gs + rax]
        movdqu [tpd_g], xmm0
        jmp .i
.usage: cmp ecx, 4
        je .u4
        mov eax, [tpd_g]
        shl eax, 16
        or edx, eax
.u4:    mov eax, [tpd_nus]
        cmp eax, 16
        jae .i
        mov [tpd_us + rax*4], edx
        inc dword [tpd_nus]
        jmp .i
.clear: mov dword [tpd_nus], 0
        jmp .i
.coll:  xor eax, eax
        cmp dword [tpd_nus], 0
        je .c1
        mov eax, [tpd_us]
.c1:    mov dword [tpd_nus], 0
        inc dword [tpd_dep]
        cmp edx, 1              ; an application
        jne .c2
        mov [tpd_app], eax
        mov dword [tpd_fcnt], 0
.c2:    cmp eax, 0x000D0022     ; a finger, in a touchpad
        jne .i
        cmp dword [tpd_app], 0x000D0005
        jne .i
        cmp dword [tpd_fdep], 0
        jne .i
        mov eax, [tpd_dep]
        mov [tpd_fdep], eax
        mov eax, [tpd_fcnt]
        mov [tpd_cur], eax
        inc dword [tpd_fcnt]
        jmp .i
.endc:  mov eax, [tpd_dep]
        cmp eax, [tpd_fdep]
        jne .e1
        mov dword [tpd_fdep], 0
.e1:    test eax, eax
        jz .i
        dec eax
        mov [tpd_dep], eax
        jnz .i
        mov dword [tpd_app], 0
        jmp .i
.input: xor r13d, r13d
        lea r12, [tpd_ipos]
        jmp .field
.feat:  mov r13d, 1
        lea r12, [tpd_fpos]
.field: mov r14d, [tpd_g + 8]   ; its report
        mov r10d, [r12 + r14*4] ; where in it this item starts
        and edx, 3
        cmp edx, 2              ; data, one value each: kept
        jne .skip
        xor r11d, r11d
.k:     cmp r11d, [tpd_g + 12]
        jae .skip
        xor eax, eax
        mov ecx, [tpd_nus]
        test ecx, ecx
        jz .k1
        dec ecx
        cmp ecx, r11d
        cmova ecx, r11d
        mov eax, [tpd_us + rcx*4]
.k1:    mov edi, r11d
        imul edi, [tpd_g + 4]
        add edi, r10d
        mov esi, [tpd_g + 4]
        call .rec
        inc r11d
        jmp .k
.skip:  mov eax, [tpd_g + 12]
        imul eax, [tpd_g + 4]
        add [r12 + r14*4], eax
        mov dword [tpd_nus], 0
        jmp .i
.end:   xor ecx, ecx            ; fingers: those with an x, from finger 0 on
.n:     cmp ecx, 5
        jae .nd
        imul eax, ecx, 5
        cmp byte [tpd_siz + rax + 3], 0
        je .nd
        inc ecx
        jmp .n
.nd:    mov [tpd_nf], cl
        movzx eax, byte [tpd_trid]
        shl ecx, 8
        or eax, ecx
        movzx ecx, byte [tpd_ccsiz]
        shl ecx, 16
        or eax, ecx
        mov [tpd_why], eax
        cmp byte [tpd_trid], 0
        je .no
        cmp byte [tpd_nf], 0
        je .no
        cmp byte [tpd_ccsiz], 0
        je .no
        clc
        jmp .out
.no:    stc
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret
; .rec: keep field eax (its usage) of report r14d: bit edi, esi bits. r13d 0 input, 1 feature.
.rec:   test r13d, r13d
        jnz .rf
        cmp dword [tpd_app], 0x000D0005
        jne .rr
        cmp eax, 0x000D0054     ; the finger count
        jne .r1
        mov [tpd_ccoff], di
        mov [tpd_ccsiz], sil
        ret
.r1:    cmp eax, 0x00090001     ; the button
        jne .r2
        mov [tpd_btoff], di
        mov [tpd_btsiz], sil
        ret
.r2:    cmp dword [tpd_fdep], 0
        je .rr
        mov ecx, [tpd_cur]
        cmp ecx, 5
        jae .rr
        imul ecx, ecx, 5
        xor edx, edx
.r3:    cmp eax, [tpd_fus + rdx*4]
        je .r4
        inc edx
        cmp edx, 5
        jb .r3
.rr:    ret
.r4:    add ecx, edx
        mov [tpd_off + rcx*2], di
        mov [tpd_siz + rcx], sil
        cmp edx, 3
        jne .rr
        mov [tpd_trid], r14b
        ret
.rf:    cmp eax, 0x000D0052     ; the mode
        jne .f1
        mov [tpd_mrid], r14b
        mov [tpd_moff], di
        ret
.f1:    cmp eax, 0x000D0057     ; the surface switch
        jne .f2
        mov [tpd_srid], r14b
        mov [tpd_soff], di
        ret
.f2:    cmp eax, 0x000D0058     ; the button switch
        jne .rr
        mov [tpd_brid], r14b
        mov [tpd_boff], di
        ret

; tpd_modes: send each settings report the brick knows a field of: touchpad mode, both
; switches on. CF = 1 if there is no mode, or the pad did not take one.
tpd_modes:
        movzx eax, byte [tpd_mrid]
        test eax, eax
        jz .no
        call tpd_feat
        jc .r
        movzx eax, byte [tpd_srid]
        test eax, eax
        jz .b
        cmp al, [tpd_mrid]
        je .b
        call tpd_feat
        jc .r
.b:     movzx eax, byte [tpd_brid]
        test eax, eax
        jz .ok
        cmp al, [tpd_mrid]
        je .ok
        cmp al, [tpd_srid]
        je .ok
        jmp tpd_feat
.ok:    clc
.r:     ret
.no:    stc
        ret

; tpd_feat: send settings report eax (SET_REPORT, a feature) with the fields the brick
; knows set: the mode 3 (touchpad), a switch 1 (on), the rest 0. CF = 1 if not taken.
tpd_feat:
        push rbx
        mov ebx, eax
        cld
        lea rdi, [tpd_out]
        movzx eax, word [tpd_desc + 16] ; the command register
        stosw
        mov eax, ebx
        cmp eax, 15
        jb .small
        mov al, 0x3F
        stosb
        mov al, 3
        stosb
        mov al, bl
        stosb
        jmp .data
.small: or al, 0x30             ; a feature, its number
        stosb
        mov al, 3               ; SET_REPORT
        stosb
.data:  movzx eax, word [tpd_desc + 18] ; the data register
        stosw
        mov ecx, [tpd_fpos + rbx*4]
        add ecx, 7
        shr ecx, 3              ; the report's bytes
        cmp ecx, 8
        ja .no
        lea eax, [rcx + 3]      ; its length counts the length and the number
        stosw
        mov al, bl
        stosb
        xor eax, eax
        mov [rdi], rax
        mov [rdi + 8], rax
        cmp bl, [tpd_mrid]
        jne .s
        movzx eax, word [tpd_moff]
        mov edx, 3
        call tpd_set
.s:     cmp bl, [tpd_srid]
        jne .bs
        movzx eax, word [tpd_soff]
        mov edx, 1
        call tpd_set
.bs:    cmp bl, [tpd_brid]
        jne .go
        movzx eax, word [tpd_boff]
        mov edx, 1
        call tpd_set
.go:    add rdi, rcx
        lea rax, [tpd_out]
        sub rdi, rax
        mov ecx, edi
        xor edx, edx
        pop rbx
        jmp tpd_xfer
.no:    pop rbx
        stc
        ret

; tpd_set: or edx into the bits at bit eax of [rdi]. Changes r8.
tpd_set:
        push rcx
        mov r8d, eax
        shr r8d, 3
        mov ecx, eax
        and ecx, 7
        shl rdx, cl
        or [rdi + r8], rdx
        pop rcx
        ret

; ---- What it says ----

; tpd_say: "touchpad: VVVV:PPPP, 5 fingers in report 3, its mode in report 4"
tpd_say:
        lea rdi, [tpd_text]
        lea rsi, [tpd_name1]
        mov ecx, tpd_name1_n
        call tpd_put
        movzx edx, word [tpd_desc + 20]
        shl edx, 16
        mov ecx, 4
        call tpd_hex
        mov al, ':'
        stosb
        movzx edx, word [tpd_desc + 22]
        shl edx, 16
        mov ecx, 4
        call tpd_hex
        mov ax, ', '
        stosw
        movzx eax, byte [tpd_nf]
        call tpd_dec
        lea rsi, [tpd_say1]
        mov ecx, tpd_say1_n
        call tpd_put
        movzx eax, byte [tpd_trid]
        call tpd_dec
        lea rsi, [tpd_say2]
        mov ecx, tpd_say2_n
        call tpd_put
        movzx eax, byte [tpd_mrid]
        call tpd_dec
        jmp tpd_end

; tpd_rsay: "touchpad: reset try N: answered after M ms" (or "no answer in M ms"), then
; ", and its reports' description did not come (step S)" when the try failed.
tpd_rsay:
        lea rdi, [tpd_text]
        lea rsi, [tpd_rs1]
        mov ecx, tpd_rs1_n
        call tpd_put
        movzx eax, byte [tpd_rtry]
        call tpd_dec
        lea rsi, [tpd_rs2]
        mov ecx, tpd_rs2_n
        cmp byte [tpd_rans], 0
        jne .a
        lea rsi, [tpd_rs3]
        mov ecx, tpd_rs3_n
.a:     call tpd_put
        mov eax, [tpd_rms]
        call tpd_dec
        lea rsi, [tpd_rs4]
        mov ecx, tpd_rs4_n
        call tpd_put
        cmp byte [tpd_rgood], 0
        jne tpd_end
        lea rsi, [tpd_rs5]
        mov ecx, tpd_rs5_n
        call tpd_put
        movzx eax, byte [tpd_step]
        call tpd_dec
        mov al, ')'
        stosb
        jmp tpd_end

; tpd_silent: "touchpad: line 14 is silent (pin XXXXXXXX), so the timer looks every 20 ms"
tpd_silent:
        lea rdi, [tpd_text]
        lea rsi, [tpd_quiet1]
        mov ecx, tpd_quiet1_n
        call tpd_put
        mov edx, [tpd_why]
        mov ecx, 8
        call tpd_hex
        lea rsi, [tpd_quiet2]
        mov ecx, tpd_quiet2_n
        call tpd_put
        jmp tpd_end

; tpd_fail: "touchpad: stopped at step N (XXXXXXXX)", and the controller to sleep.
; For steps 5 to 8 a second line tells how the last transfer ended (tpd_detail).
tpd_fail:
        mov byte [tpd_state], TPD_NONE
        cmp byte [tpd_awake], 0
        je .say
        mov rsi, [tpd_regs]
        mov eax, [rsi + LP_CLOCK]
        mov [tpd_clk], eax
        mov eax, [rsi + LP_RESET]
        mov [tpd_rst], eax
        mov eax, [rsi + LP_IDLE]
        mov [tpd_idl1], eax
        mov eax, [rsi + LP_GEN]
        mov [tpd_gen], eax
        mov eax, [rsi + LP_LTR]
        mov [tpd_ltr], eax
        mov eax, [rsi + LP_LTR + 4]
        mov [tpd_ltr + 4], eax
        mov ecx, [tpd_pm]
        test ecx, ecx
        jz .down
        add ecx, 4
        call tpd_pci
        mov [tpd_pmv], eax
.down:  call tpd_down
.say:   call .line
        movzx eax, byte [tpd_step]
        cmp eax, 5
        jb .r
        cmp eax, 8
        ja .r
        call tpd_detail
        call tpd_detail2
        jmp tpd_detail3
.r:     ret
.line:  lea rdi, [tpd_text]
        lea rsi, [tpd_failm]
        mov ecx, tpd_failm_n
        call tpd_put
        movzx eax, byte [tpd_step]
        call tpd_dec
tpd_whyhex:                     ; " (XXXXXXXX)" and the end of the line
        mov ax, ' ('
        stosw
        mov edx, [tpd_why]
        mov ecx, 8
        call tpd_hex
        mov al, ')'
        stosb
tpd_end:
        mov al, 10
        stosb
        lea rsi, [tpd_text]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; tpd_detail: "touchpad: try N, why W, raw R, status S, queues Q, B bytes, clock C": the
; last transfer's try, why it broke off, what the controller saw (raw: bit 6 broke off,
; 9 STOP, 10 START, 13 holding the bus), its queues (bytes in << 16, commands out) and the
; LPSS clock register. A transfer that timed out has no START, or START and no bytes.
tpd_detail:
        lea rdi, [tpd_text]
        lea rsi, [tpd_d1]
        mov ecx, tpd_d1_n
        call tpd_put
        mov eax, [tpd_tries]
        call tpd_dec
        lea rsi, [tpd_d2]
        mov ecx, tpd_d2_n
        mov edx, [tpd_abrt]
        call tpd_lab
        lea rsi, [tpd_d3]
        mov ecx, tpd_d3_n
        mov edx, [tpd_raw]
        call tpd_lab
        lea rsi, [tpd_d4]
        mov ecx, tpd_d4_n
        mov edx, [tpd_stat]
        call tpd_lab
        lea rsi, [tpd_d5]
        mov ecx, tpd_d5_n
        mov edx, [tpd_flr]
        call tpd_lab
        mov ax, ', '
        stosw
        mov eax, [tpd_got]
        call tpd_dec
        lea rsi, [tpd_d6]
        mov ecx, tpd_d6_n
        mov edx, [tpd_clk]
        call tpd_lab
        jmp tpd_end

; tpd_detail2: "touchpad: enable E, enabled S, con C, tar T, resets R, idle I then J, pm P":
; what the brick wrote and what the controller says back: on or not, its settings, its
; LPSS reset, its own sleep in D0 when woken and at the end, and its PCI sleep state.
tpd_detail2:
        lea rdi, [tpd_text]
        lea rsi, [tpd_e1]
        mov ecx, tpd_e1_n
        mov edx, [tpd_en]
        call tpd_lab
        lea rsi, [tpd_e2]
        mov ecx, tpd_e2_n
        mov edx, [tpd_enst]
        call tpd_lab
        lea rsi, [tpd_e3]
        mov ecx, tpd_e3_n
        mov edx, [tpd_con]
        call tpd_lab
        lea rsi, [tpd_e4]
        mov ecx, tpd_e4_n
        mov edx, [tpd_tar]
        call tpd_lab
        lea rsi, [tpd_e5]
        mov ecx, tpd_e5_n
        mov edx, [tpd_rst]
        call tpd_lab
        lea rsi, [tpd_e6]
        mov ecx, tpd_e6_n
        mov edx, [tpd_idl0]
        call tpd_lab
        lea rsi, [tpd_e7]
        mov ecx, tpd_e7_n
        mov edx, [tpd_idl1]
        call tpd_lab
        lea rsi, [tpd_e8]
        mov ecx, tpd_e8_n
        mov edx, [tpd_pmv]
        call tpd_lab
        jmp tpd_end

; tpd_detail3: "touchpad: ready after N; right after the bytes: queue Q, raw R; 208 G, ltr
; A B": how long the controller took to say it was ready, whether its queue took the bytes
; the brick wrote, and three LPSS registers.
tpd_detail3:
        lea rdi, [tpd_text]
        lea rsi, [tpd_f0]
        mov ecx, tpd_f0_n
        mov edx, [tpd_rdy]
        call tpd_lab
        lea rsi, [tpd_f1]
        mov ecx, tpd_f1_n
        mov edx, [tpd_q1]
        call tpd_lab
        lea rsi, [tpd_f2]
        mov ecx, tpd_f2_n
        mov edx, [tpd_r1]
        call tpd_lab
        lea rsi, [tpd_f3]
        mov ecx, tpd_f3_n
        mov edx, [tpd_gen]
        call tpd_lab
        lea rsi, [tpd_f4]
        mov ecx, tpd_f4_n
        mov edx, [tpd_ltr]
        call tpd_lab
        lea rsi, [tpd_f5]
        mov ecx, tpd_f5_n
        mov edx, [tpd_ltr + 4]
        call tpd_lab
        jmp tpd_end

; tpd_hand: tell Dell's firmware that the pad now runs on I2C, as the TPD0 _DSM does the
; first time Linux asks it for the pad's descriptor (EV12, EDPE, then EISC 0x81 0x20). Until
; then the firmware may keep the pad as a PS/2 mouse. Function 8 and the bytes 0x81 0x20
; go into the memory the DSDT names SMBA, and 0xE0 to port 0xB2 calls the firmware, as the
; dell brick calls it. Says the firmware's answer; nothing if the DSDT names no SMBA.
tpd_hand:
%if TPD_HAND
        mov rsi, [tpd_dsdt]
        mov ecx, [rsi + 4]
        sub ecx, 10
        jbe .r
        lea r8, [rsi + rcx]
.s:     cmp dword [rsi + 1], 'SMBA'     ; Name (SMBA, a 32-bit number)
        jne .n
        cmp byte [rsi], 0x08
        jne .n
        cmp byte [rsi + 5], 0x0C
        je .f
.n:     inc rsi
        cmp rsi, r8
        jb .s
        ret
.f:     mov ecx, [rsi + 6]
        test ecx, ecx
        jz .r
        mov rax, PHYS
        add rcx, rax
        mov dword [rcx], 8
        mov dword [rcx + 4], 0x2081
        mov al, 0xE0
        out 0xB2, al
        mov eax, [rcx + 4]
        mov [tpd_hans], eax
        mov ecx, 10             ; and a moment for the firmware to let go
        call tpd_ms
        jmp tpd_handsay
%endif
.r:     ret

tpd_handsay:
        lea rdi, [tpd_text]
        lea rsi, [tpd_h0]
        mov ecx, tpd_h0_n
        mov edx, [tpd_hans]
        call tpd_lab
        jmp tpd_end

; tpd_lab: the label at rsi (ecx bytes), then edx in 8 hex digits, at rdi.
tpd_lab:
        call tpd_put
        mov ecx, 8
        jmp tpd_hex

tpd_put:
        cld
        rep movsb
        ret

; tpd_hex: ecx hex digits from the top of edx, at rdi.
tpd_hex:
        rol edx, 4
        mov eax, edx
        and eax, 15
        mov al, [tpd_hexd + rax]
        stosb
        dec ecx
        jnz tpd_hex
        ret

; tpd_dec: eax in decimal, at rdi.
tpd_dec:
        cmp eax, 10
        jb .one
        xor edx, edx
        mov ecx, 10
        div ecx
        push rdx
        call tpd_dec
        pop rax
.one:   add al, '0'
        stosb
        ret

%ifdef TEST
; tpd_key: Ctrl-F reads a made-up descriptor (a mouse, a touchpad with five fingers, its
; settings) and plays four reports: a finger lands, moves, a second lands with the button
; down, and all let go.
tpd_key:
        cmp dword [rdi + 4], 6
        jne touchpad.r
        push rbx
        cld
        lea rsi, [tpd_tdesc]
        lea rdi, [tpd_in]
        mov ecx, tpd_tdesc_n
        rep movsb
        mov ecx, tpd_tdesc_n
        call tpd_parse
        jc .r
        call tpd_say
        call tpd_place          ; and where a controller with no address would go
        jc .f0
        lea rsi, [tpd_roomm]
        mov ecx, tpd_roomm_n
        call tpd_at
.f0:    mov dword [tpd_tries], 5        ; the line a failed transfer leaves, made up
        mov dword [tpd_abrt], 0x1000
        mov dword [tpd_raw], 0x2450
        mov dword [tpd_stat], 6
        mov dword [tpd_flr], 0x00020000
        mov dword [tpd_got], 12
        mov dword [tpd_clk], 0x80000001
        call tpd_detail
        mov dword [tpd_en], 1
        mov dword [tpd_enst], 0
        mov dword [tpd_con], 0x65
        mov dword [tpd_tar], 0x2C
        mov dword [tpd_rst], 7
        mov dword [tpd_idl0], 4
        mov dword [tpd_idl1], 0
        mov dword [tpd_pmv], 8
        call tpd_detail2
        mov dword [tpd_rdy], 0x30
        mov dword [tpd_q1], 2
        mov dword [tpd_r1], 0x410
        mov dword [tpd_gen], 0x05000000
        mov dword [tpd_ltr], 0x800
        mov dword [tpd_ltr + 4], 0x800
        call tpd_detail3
        movzx eax, byte [tpd_step]      ; and a made-up second try of power on and reset
        push rax
        mov byte [tpd_step], 7
        mov byte [tpd_rtry], 2
        mov byte [tpd_rans], 1
        mov byte [tpd_rgood], 0
        mov dword [tpd_rms], 37
        call tpd_rsay
        pop rax
        mov [tpd_step], al
        mov dword [tpd_hans], 0x2081
        call tpd_handsay
        call tpd_pretend
        lea rbx, [tpd_fake]
.f:     mov rsi, rbx
        lea rdi, [tpd_in]
        mov ecx, 32
        rep movsb
        call tpd_decode
        add rbx, 32
        lea rax, [tpd_fake + 4 * 32]
        cmp rbx, rax
        jb .f
        mov ebx, 8              ; then eight mouse reports, as a pad that reset itself sends
.o:     mov dword [tpd_in], 0x00010004
        call tpd_decode
        dec ebx
        jnz .o
.r:     pop rbx
        ret

; tpd_pretend: two bytes to a pretend controller in memory, whose queue is empty and whose
; STOP has come, as a real one looks once its bytes went out. Says whether tpd_try took
; them, the last with STOP.
tpd_pretend:
        push r12
        lea r12, [tpd_page]
        mov dword [r12 + DW_RAW], 0x210
        mov dword [r12 + DW_ENST], 0
        mov dword [r12 + DW_TXFLR], 0
        mov dword [r12 + DW_DATA], 0
        mov eax, [tpd_depth]
        push rax
        movzx eax, byte [tpd_step]
        push rax
        mov dword [tpd_depth], 64
        mov byte [tpd_step], 9          ; as after set-up: no looks after the first byte
        mov word [tpd_out], 0xAB20
        mov ecx, 2
        xor edx, edx
        call tpd_try
        pop rax                         ; pop and mov leave the carry as tpd_try set it
        mov [tpd_step], al
        pop rax
        mov [tpd_depth], eax
        lea rsi, [tpd_pn]
        mov ecx, tpd_pn_n
        jc .say
        cmp dword [r12 + DW_DATA], 0x2AB
        jne .say
        lea rsi, [tpd_pk]
        mov ecx, tpd_pk_n
.say:   pop r12
        lea rdi, [tpd_text]
        call tpd_put
        jmp tpd_end

tpd_pk:    db "touchpad: a pretend controller took both bytes, the last with STOP"
tpd_pk_n   equ $ - tpd_pk
tpd_pn:    db "touchpad: a pretend controller got no byte"
tpd_pn_n   equ $ - tpd_pn
tpd_roomm: db "a controller with no address would go at "
tpd_roomm_n equ $ - tpd_roomm
tpd_tdesc:
        db 0x05,0x01, 0x09,0x02, 0xA1,0x01, 0x85,0x01, 0x09,0x01, 0xA1,0x00     ; a mouse
        db 0x05,0x09, 0x19,0x01, 0x29,0x02, 0x15,0x00, 0x25,0x01, 0x75,0x01, 0x95,0x02
        db 0x81,0x02, 0x95,0x06, 0x81,0x03
        db 0x05,0x01, 0x09,0x30, 0x09,0x31, 0x15,0x81, 0x25,0x7F, 0x75,0x08, 0x95,0x02
        db 0x81,0x06, 0xC0, 0xC0
        db 0x05,0x0D, 0x09,0x05, 0xA1,0x01, 0x85,0x03                           ; a touchpad
%rep 5
        db 0x05,0x0D, 0x09,0x22, 0xA1,0x02                                      ; a finger
        db 0x15,0x00, 0x25,0x01, 0x09,0x47, 0x09,0x42, 0x95,0x02, 0x75,0x01, 0x81,0x02
        db 0x95,0x01, 0x75,0x06, 0x25,0x3F, 0x09,0x51, 0x81,0x02
        db 0x05,0x01, 0x75,0x10, 0x26,0xFF,0x7F, 0x09,0x30, 0x81,0x02, 0x09,0x31, 0x81,0x02
        db 0xC0
%endrep
        db 0x05,0x0D, 0x09,0x56, 0x75,0x10, 0x95,0x01, 0x27,0xFF,0xFF,0x00,0x00, 0x81,0x02
        db 0x09,0x54, 0x25,0x7F, 0x75,0x08, 0x81,0x02
        db 0x05,0x09, 0x09,0x01, 0x25,0x01, 0x75,0x01, 0x81,0x02, 0x95,0x07, 0x81,0x03
        db 0xC0
        db 0x05,0x0D, 0x09,0x0E, 0xA1,0x01, 0x85,0x04, 0x09,0x22, 0xA1,0x02     ; settings
        db 0x09,0x52, 0x15,0x00, 0x25,0x0A, 0x75,0x08, 0x95,0x01, 0xB1,0x02, 0xC0
        db 0x09,0x22, 0xA1,0x00, 0x85,0x06, 0x09,0x57, 0x09,0x58, 0x75,0x01, 0x95,0x02
        db 0x25,0x01, 0xB1,0x02, 0x95,0x06, 0xB1,0x03, 0xC0, 0xC0
tpd_tdesc_n equ $ - tpd_tdesc
tpd_fake:                       ; its length, report 3, five fingers, scan time, count, button
        db 32,0,3, 0x07,0xE8,0x03,0xF4,0x01
        times 20 db 0
        db 0,0, 1, 0
        db 32,0,3, 0x07,0xF2,0x03,0xF9,0x01
        times 20 db 0
        db 0,0, 1, 0
        db 32,0,3, 0x07,0xFC,0x03,0xFE,0x01, 0x0B,0xD0,0x07,0x58,0x02
        times 15 db 0
        db 0,0, 2, 1
        db 32,0,3
        times 25 db 0
        db 0,0, 0, 0
%endif

tpd_facts:                      ; region, name: tpd_v in this order
        dd 'GNVS', 'TPDT'       ; +0  its type, 0 for none
        dd 'GNVS', 'TPDM'       ; +4  0: its interrupt is a GPIO pin
        dd 'GNVS', 'TPDB'       ; +8  its I2C address
        dd 'GNVS', 'TPDH'       ; +12 its HID descriptor's register
        dd 'GNVS', 'TPDS'       ; +16 its speed
        dd 'GNVS', 'GPDI'       ; +20 its pin
        dd 'PNVA', 'SBRG'       ; +24 the chip's sideband registers
        dd 'PNVA', 'SGIR'       ; +28 the GPIO pins' interrupt line
TPD_NFACTS equ ($ - tpd_facts) / 8      ; then +32, +36, +40: the clock's counts and hold
tpd_sn:    db 'SSHSSLSSDFMHFMLFMDFPHFPLFPD', 0
tpd_ids:   dw 0x7750, 0x7751, 0x7778, 0x7779, 0x777A, 0x777B       ; Arrow Lake's I2C
           dw 0x7E50, 0x7E51, 0x7E78, 0x7E79, 0x7E7A, 0x7E7B       ; Meteor Lake's
tpd_ids_n  equ ($ - tpd_ids) / 2
tpd_padcfg:                     ; Meteor and Arrow Lake: each group's first pin's settings
        dw 0x600, 0x650, 0x7D0, 0
        dw 0x600, 0x790, 0, 0
        dw 0x600, 0x7A0, 0x940, 0xA30
        dw 0x600, 0x680, 0, 0
        dw 0x600, 0x790, 0x920, 0xB20
tpd_fus:   dd 0x000D0047, 0x000D0042, 0x000D0051, 0x00010030, 0x00010031
tpd_hexd:  db "0123456789ABCDEF"
tpd_name1: db "touchpad: "
tpd_name1_n equ $ - tpd_name1
tpd_say1:  db " fingers in report "
tpd_say1_n equ $ - tpd_say1
tpd_say2:  db ", its mode in report "
tpd_say2_n equ $ - tpd_say2
tpd_okm:   db "touchpad: line 14 brings its reports", 10
tpd_okm_n  equ $ - tpd_okm
tpd_quiet1: db "touchpad: line 14 is silent (pin "
tpd_quiet1_n equ $ - tpd_quiet1
tpd_quiet2: db "), so the timer looks every 20 ms"
tpd_quiet2_n equ $ - tpd_quiet2
tpd_d1:    db "touchpad: try "
tpd_d1_n   equ $ - tpd_d1
tpd_d2:    db ", why "
tpd_d2_n   equ $ - tpd_d2
tpd_d3:    db ", raw "
tpd_d3_n   equ $ - tpd_d3
tpd_d4:    db ", status "
tpd_d4_n   equ $ - tpd_d4
tpd_d5:    db ", queues "
tpd_d5_n   equ $ - tpd_d5
tpd_d6:    db " bytes, clock "
tpd_d6_n   equ $ - tpd_d6
tpd_f0:    db "touchpad: ready after "
tpd_f0_n   equ $ - tpd_f0
tpd_f1:    db "; right after the bytes: queue "
tpd_f1_n   equ $ - tpd_f1
tpd_f2:    db ", raw "
tpd_f2_n   equ $ - tpd_f2
tpd_f3:    db "; 208 "
tpd_f3_n   equ $ - tpd_f3
tpd_f4:    db ", ltr "
tpd_f4_n   equ $ - tpd_f4
tpd_f5:    db " "
tpd_f5_n   equ $ - tpd_f5
tpd_e1:    db "touchpad: enable "
tpd_e1_n   equ $ - tpd_e1
tpd_e2:    db ", enabled "
tpd_e2_n   equ $ - tpd_e2
tpd_e3:    db ", con "
tpd_e3_n   equ $ - tpd_e3
tpd_e4:    db ", tar "
tpd_e4_n   equ $ - tpd_e4
tpd_e5:    db ", resets "
tpd_e5_n   equ $ - tpd_e5
tpd_e6:    db ", idle "
tpd_e6_n   equ $ - tpd_e6
tpd_e7:    db " then "
tpd_e7_n   equ $ - tpd_e7
tpd_e8:    db ", pm "
tpd_e8_n   equ $ - tpd_e8
tpd_h0:    db "touchpad: the firmware was told the pad runs on I2C, answer "
tpd_h0_n   equ $ - tpd_h0
tpd_rs1:   db "touchpad: reset try "
tpd_rs1_n  equ $ - tpd_rs1
tpd_rs2:   db ": answered after "
tpd_rs2_n  equ $ - tpd_rs2
tpd_rs3:   db ": no answer in "
tpd_rs3_n  equ $ - tpd_rs3
tpd_rs4:   db " ms"
tpd_rs4_n  equ $ - tpd_rs4
tpd_rs5:   db ", and its reports' description did not come (step "
tpd_rs5_n  equ $ - tpd_rs5
tpd_failm: db "touchpad: stopped at step "
tpd_failm_n equ $ - tpd_failm
tpd_placem: db "its I2C controller had no address, so it gets "
tpd_placem_n equ $ - tpd_placem
tpd_oddm:  db "touchpad: 8 reports in a row were no touchpad report; touchpad mode is set again"
tpd_oddm_n equ $ - tpd_oddm
tpd_lostm: db "touchpad: a report did not come"
tpd_lostm_n equ $ - tpd_lostm

section .bss
        alignb 4096
tpd_pdpt:  resq 512             ; the window: the controller (0), the GPIO pins (1)
tpd_regs:  resq 1               ; the controller's registers
%ifdef TEST
tpd_page:  resb 0x100           ; tpd_pretend's controller
%endif
tpd_gpio:  resq 1               ; the GPIO pins' community 0
tpd_comm:  resq 1               ; our pin's community
tpd_pad:   resq 1               ; our pin's settings (PADCFG0)
tpd_dsdt:  resq 1
tpd_due:   resq 1               ; when the test of line 14 ends (ms)
tpd_now:   resq 1
tpd_last:  resq 1               ; the last tick that saw a report
tpd_ma:    resq 1               ; the MOUSE message being made
tpd_mb:    resq 1
tpd_mc:    resq 1
tpd_bar:   resd 2               ; the controller's BAR 0, as it was
tpd_v:     resd 16              ; the firmware's facts (tpd_facts)
tpd_i2c:   resd 1               ; its I2C controller's number
tpd_slot:  resd 1
tpd_fn:    resd 1               ; its PCI function, << 8
tpd_pm:    resd 1               ; where it keeps its sleep state
tpd_depth: resd 1               ; its queues' depth
tpd_idle:  resd 1
tpd_why:   resd 1               ; what the last step found
tpd_lim:   resd 1               ; how long a transfer waits: TPD_SLOW, then TPD_WAIT
tpd_tries: resd 1               ; the last transfer: its try,
tpd_abrt:  resd 1               ; why it broke off,
tpd_raw:   resd 1               ; what the controller saw,
tpd_stat:  resd 1               ; its status,
tpd_flr:   resd 1               ; its queues,
tpd_got:   resd 1               ; and the bytes that came
tpd_clk:   resd 1               ; the LPSS clock register when the brick stopped
tpd_en:    resd 1               ; the last transfer: its enable register,
tpd_enst:  resd 1               ; whether the controller says it is on,
tpd_con:   resd 1               ; its settings,
tpd_tar:   resd 1               ; and the address
tpd_rst:   resd 1               ; when the brick stopped: the LPSS reset register,
tpd_idl1:  resd 1               ; the sleep in D0,
tpd_pmv:   resd 1               ; and the PCI sleep state (PMCSR)
tpd_idl0:  resd 1               ; the sleep in D0 when the controller was last woken
tpd_rdy:   resd 1               ; waits until the controller said it was ready,
tpd_q1:    resd 1               ; the queue right after the bytes went in,
tpd_r1:    resd 1               ; and what had happened by then
tpd_gen:   resd 1               ; LPSS 0x208 when the brick stopped,
tpd_ltr:   resd 2               ; and its two LTR registers
tpd_hans:  resd 1               ; the firmware's answer to the handover (tpd_hand)
tpd_grp:   resd 1               ; our pin's group * 4
tpd_bit:   resd 1               ; and its bit in the group
tpd_desc:  resb 32              ; the pad's HID descriptor
tpd_out:   resb 48              ; bytes to send
tpd_text:  resb 192
tpd_lay:                        ; the parser's: cleared before each descriptor
tpd_off:   resw 25              ; each finger's confidence, tip, contact, x, y: first bit,
tpd_siz:   resb 25              ; and bits
tpd_ccsiz: resb 1               ; the finger count
tpd_btsiz: resb 1               ; the button
tpd_trid:  resb 1               ; the touchpad report's number
tpd_oddn:  resb 1               ; reports in a row that were no touchpad report,
tpd_odds:  resb 1               ; and how often that was said
tpd_nf:    resb 1               ; its fingers
tpd_mrid:  resb 1               ; the settings reports: the mode,
tpd_srid:  resb 1               ; the surface switch,
tpd_brid:  resb 1               ; the button switch
tpd_ccoff: resw 1
tpd_btoff: resw 1
tpd_moff:  resw 1
tpd_soff:  resw 1
tpd_boff:  resw 1
        alignb 4
tpd_g:     resd 4               ; the parser's globals: page, size, report, count
tpd_gs:    resd 16              ; and four pushed
tpd_gsp:   resd 1
tpd_us:    resd 16              ; the usages of the next item
tpd_nus:   resd 1
tpd_dep:   resd 1               ; collections open
tpd_fdep:  resd 1               ; the finger's collection, 0 outside one
tpd_cur:   resd 1               ; that finger's number
tpd_fcnt:  resd 1               ; fingers in this application
tpd_app:   resd 1               ; this application's usage
tpd_ipos:  resd 256             ; where the next field of each report starts, in bits
tpd_fpos:  resd 256
tpd_lay_n  equ $ - tpd_lay
tpd_in:    resb 4096 + 16       ; what the pad sent
tpd_state: resb 1
tpd_awake: resb 1               ; 1: the controller is in D0
tpd_seen:  resb 1               ; a report since the last tick
tpd_said:  resb 1               ; 1: a failed read was said
tpd_step:  resb 1
tpd_rtry:  resb 1               ; which try of power on and reset this is,
tpd_rans:  resb 1               ; 1: the pad answered its reset,
tpd_rgood: resb 1               ; 1: this try got the description
tpd_rms:   resd 1               ; and after how many ms
section .text
