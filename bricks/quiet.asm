; quiet: cards that no brick drives still draw power. At START it puts each such card
; to sleep (D3hot, the deepest sleep a card enters by itself): a display card that does
; not show the screen (a laptop's second GPU), a network card neither the net nor the
; wifi brick drives, an NVMe disk (UEFI has read the files by then), and the kinds in
; qt_cls: a camera's and an AI chip, a card reader, a sound card, a USB4 host, and each
; xHCI but the one the usb brick drives. Started again while Brix OS runs, it leaves each
; card a brick drives as it is (a brick turns on its bus mastering), and repeats none of
; its chip setup: the cores, the screen's firmware and self refresh, the backlight and
; RC6 keep what the first start set. It looks at bus 0 and the buses under its bridges. Two TICKs later it reads each card back and
; says which sleep, which card shows the screen, and which have no power switch. After
; that it does nothing. The Intel graphics of Meteor Lake and Arrow Lake show the screen and
; stay awake, but their GPU gets RC6, the state where it cuts its own power when idle.
; On one laptop, whose firmware it checks byte for byte, it then cuts the power of the
; NVIDIA card under root port 00:01.0, with the steps of the firmware's own PXP._OFF.
QT_MAX  equ 32                  ; the cards it keeps track of
; qt_demand: from Meteor Lake on the screen tells the chip's power unit what it needs
; (PM demand: two words, bit 31 of the second sends them). The firmware asks for all the
; memory bandwidth there is (0xFFFF), so memory never runs at its slow, frugal speed. Ask
; for what i915 asks with one screen on (0x0200). On the Dell the battery gave 5.3 W
; where it gave 5.9 W. A chip without the register reads something else there and is
; left alone. rsi = the registers; keeps rsi and r8.
qt_demand:
        mov eax, [rsi + QT_PMD]
        cmp eax, -1
        je .r                   ; no such register
        mov edx, eax
        shr edx, 16
        cmp edx, 0xFFFF
        jne .r
        mov edx, [rsi + QT_PMD + 4]
        test edx, edx
        js .r                   ; a demand is on its way
        and eax, 0xFFFF
        or eax, 0x0200 << 16
        mov [rsi + QT_PMD], eax
        or edx, 1 << 31
        mov [rsi + QT_PMD + 4], edx
        push rsi
        push r8
        lea rsi, [qt_pmdm]
        mov edx, qt_pmdm_n
        call print
        pop r8
        pop rsi
.r:     ret

QT_BLMAX equ 0xC8254            ; the backlight's full level
QT_BLNOW equ 0xC8258            ; and its level now
QT_PMD  equ 0x45230             ; what the screen needs from the power unit, two dwords
QT_FW   equ 0xA188              ; Intel GT: forcewake, written with its mask bit (16)
QT_FWACK equ 0xDFC              ; its answer in bit 0 (Meteor Lake and later)
QT_RCCTL equ 0xA090             ; RC6 control
QT_RCIDLE equ 0xA0AC            ; idle time before RC6, in steps of 1.28 us
QT_RC6CNT equ 0x138108          ; counts while the GT rests in RC6
QT_MEDIA equ 0x380000           ; the media GT's registers: the same, this much higher
QT_PCTL equ 0x70180             ; pipe A, plane 1: its control (bit 31 on, format at 27:23)
QT_PSURF equ 0x7019C            ; its picture's place: a write applies its new watermarks
QT_WM   equ 0x70240             ; its watermark levels 0 to 5, a dword each
QT_BUF  equ 0x7027C             ; its part of the screen's buffer: first and last block
QT_LAT  equ 0x45780             ; memory latency of levels 0 to 5 in us, two a dword
QT_LTIME equ 0x45270            ; pipe A's line time, in 1/8 us
QT_HTOT equ 0x60000             ; pipe A's line length in pixels, less 1, at bits 28:16
QT_DMCG equ 0x46530             ; clock gating: bits 15 and 14 off for the pipes' DMC programs
QT_DMCP equ 0x45250             ; pipe A's DMC program: bit 0 on
QT_DCDBG equ 0x45520            ; DC state debug: 3, as i915 leaves it
QT_DCEN equ 0x45504             ; the screen's sleep states allowed: 2 = up to DC6
QT_PWB  equ 0x45400             ; power sections the boot firmware asks for
QT_PWD  equ 0x45404             ; power sections the driver asks for: bit 2i+1 asks, 2i = on
QT_PIPEB equ 0x71008            ; pipe B's control: bit 31 = it runs
QT_PIPEC equ 0x72008            ; pipe C's
QT_VGA  equ 0x41000             ; the VGA plane: bit 31 = off
QT_TRANS equ 0x70008            ; transcoder A: bit 31 on while it sends the picture
QT_PSRC equ 0x60800             ; self refresh (PSR) control, transcoder A: bit 31 on
QT_PSRM equ 0x60860             ; what may not end self refresh (its mask)
QT_PSR2 equ 0x60900             ; PSR2 control: bit 31 on
QT_AUX  equ 0x64010             ; AUX channel A to the panel: control, then five data dwords
QT_RC6T equ 700                 ; TICKs until the counter is read again (7 s)
QT_RP   equ 1                   ; root port 00:01.0, as pci takes it
QT_PWR  equ 0xE0D30670          ; GPIO pad GPP_H_7: the NVIDIA card's power, on when high
QT_RST  equ 0xE0D306A0          ; GPIO pad GPP_H_10: its reset, held while low
QT_CLK  equ 0x3FFF0648080       ; IOE clock gates (PCR 0x64, 0x8080): bit 0 is its clock
QT_AHDT equ 0x51CECEAE          ; the firmware's wait after reset, in ms (SGOP + 0x16)
QT_GNVS equ 0x51CE39C2          ; the firmware's notes on those pads (GNVS + 0x9C2)
QT_DSDTN equ 801506             ; that laptop's DSDT: its length
QT_DSDTC equ 0x0B               ; and its checksum byte
QT_PADM equ 0x1D01              ; a pad's mode (0 = GPIO), output off, output level
QT_IO   equ 0xFFFF810000000000  ; where qt_map shows a register's GiB (PML4 slot 258)

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
quiet_hears equ bit(START) | bit(TICK) | bit(LIGHT) | bit(CORE) | bit(KEY)
%else
quiet_hears equ bit(START) | bit(TICK) | bit(LIGHT) | bit(CORE)
%endif
quiet_sends equ bit(TEXT) | bit(LIGHT)
quiet_lines equ 0
quiet:  mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh breaks this brick with Ctrl-A
        jne .real
        cmp dword [rdi + 4], 0x0B       ; and Ctrl-K gives it a made-up backlight
        jne .brk
        mov dword [qt_fake], 1000
        mov dword [qt_fake + 4], 300
        lea rsi, [qt_fake]
        sub rsi, QT_BLMAX
        mov [qt_mmio], rsi
        jmp qt_light
.brk:
        cmp dword [rdi + 4], 0x01
        jne .real
        ud2
.real:
%endif
        cmp eax, TICK
        je qt_tick
        cmp eax, START
        je qt_start
        cmp eax, LIGHT
        je qt_lset
        cmp eax, CORE
        je qt_lend
        ret

qt_start:
%ifndef TEST                    ; (its made-up backlight has no panel registers behind it)
        mov byte [qt_ptry], 2   ; dark means no power: 1.05 W on the Dell where it was 1.55
%endif
        push rbx
        push r12
        push r13
        xor ebx, ebx            ; bus * 32 + slot, as pci takes it
        mov r13d, 32            ; where to stop: past bus 0, or past the last bridged bus
.slot:  xor r12d, r12d          ; the function
.fn:    mov ecx, r12d
        shl ecx, 8
        call pci
        cmp ax, 0xFFFF
        je .none
        mov r8d, eax            ; vendor, and device above it
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x0C
        call pci
        shr eax, 16
        mov r9d, eax            ; its header type: bit 7 on function 0 = it has more
        and al, 0x7F
        cmp al, 1
        jne .card
        mov ecx, r12d           ; a bridge: the buses under it
        shl ecx, 8
        or ecx, 0x18
        call pci
        shr eax, 16
        movzx eax, al           ; the last bus under it
        inc eax
        shl eax, 5
        cmp eax, r13d
        cmova r13d, eax
        jmp .next
.card:  push r9
        call qt_maybe
        pop r9
.next:  test r12d, r12d
        jnz .more
        test r9b, 0x80
        jz .nexts
.more:  inc r12d
        cmp r12d, 8
        jb .fn
        jmp .nexts
.none:  test r12d, r12d         ; no function 0: no card in the slot
        jnz .more
.nexts: inc ebx
        cmp ebx, r13d
        jb .slot
        cmp dword [qt_n], 0
        je .out
        mov byte [qt_wait], 2   ; a card needs 10 ms to fall asleep
.out:   cmp byte [booted], 0    ; started again: the cores keep what the first start set
        jne .again
        call qt_hwp
        call qt_cores
.again:
%ifdef TEST
        call qt_fw              ; the test sees which firmware quiet found
        jnc .pop
        call qt_fwno
.pop:
%endif
        pop r13
        pop r12
        pop rbx
        ret

; qt_maybe: function r12d in slot ebx, r8d = its vendor and device. A card no brick
; drives goes to sleep.
qt_maybe:
        mov ecx, r12d
        shl ecx, 8
        or ecx, 8
        call pci
        shr eax, 8              ; class, subclass, interface
        mov r10d, eax
        shr eax, 16
        cmp al, 2
        je .net
        cmp al, 3
        je .display
        cmp byte [booted], 0    ; started again while Brix OS runs: a card a brick drives
        je .cls                 ; (the disk, the sound chip) reaches memory itself, so
        mov ecx, r12d           ; its bus mastering is on; it stays as it is
        shl ecx, 8
        or ecx, 4
        call pci
        test al, 4
        jnz .drv
.cls:   mov eax, r10d
        shr eax, 8              ; class and subclass
        lea rdi, [qt_cls]
        mov ecx, qt_cls_n
        cld
        repne scasw
        je qt_sleep             ; a kind of card no brick drives
        cmp eax, 0x0401         ; sound: the sound brick drives QEMU's AC97
        je .sound
        cmp r10d, 0x0C0340      ; a USB4 (Thunderbolt) host: no brick drives it
        je qt_sleep
        cmp r10d, 0x0C0330      ; xHCI: the usb brick drives the first on bus 0 with a
        je .xhci                ; function 0, as it looks in that order
        ret
.sound: cmp r8d, 0x24158086
        jne qt_sleep
        ret
.xhci:  cmp ebx, 32
        jae .xoff
        test r12d, r12d
        jnz .xoff
        cmp byte [qt_xhci], 0
        jne .xoff
        mov byte [qt_xhci], 1
        ret
.xoff:  call qt_idle
        jmp qt_sleep
.net:   cmp r8w, 0x1AF4         ; QEMU's virtio card: the net brick drives it
        je .drv
%ifdef wifi_id
        cmp r8d, 0x77408086     ; Intel's BE201 wifi card: the wifi brick drives it
        je .drv
%endif
        jmp qt_sleep
.drv:   ret
.display:
        call qt_screen
        jc .shows
        cmp r8w, 0x8086         ; Intel's own graphics at 00:02.0 shows a laptop's screen
        jne .other              ; even when the screen's memory is in none of its BARs
        cmp ebx, 2
        jne .other
        cmp qword [fb_base], 0
        jne .shows
.other: cmp r8w, 0x10DE         ; NVIDIA: perhaps the card whose power quiet can cut
        jne qt_sleep
        call qt_nvsee
        jmp qt_sleep
.shows: call qt_rc6             ; its GPU may still rest
        mov r9d, 1              ; it shows the screen: it stays awake
        jmp qt_keep

; qt_rc6: Intel graphics of Meteor Lake and Arrow Lake (devices 0x7Dxx) never rest with
; no driver, since RC6 is off until one turns it on. Turn it on for the main GT and the
; media GT as the xe driver does when the GuC does not: wake the GT (forcewake), set
; the idle time, enable RC6, let the GT sleep again. r8d = vendor and device. Keeps r8
; rbx r12.
qt_rc6: cmp r8w, 0x8086
        jne .r
        mov eax, r8d
        shr eax, 24
        cmp al, 0x7D
        jne .r
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x10
        call pci                ; BAR 0: the registers
        test al, 1
        jnz .r                  ; an I/O BAR: not the card it knows
        mov esi, eax
        and esi, -16
        and eax, 6
        cmp eax, 4
        jne .b32
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x14
        call pci
        shl rax, 32
        or rsi, rax
.b32:   test rsi, rsi
        jz .r
        mov rax, 1 << 39        ; PHYS maps the first 512 GiB
        cmp rsi, rax
        jae .r
        mov rax, PHYS
        add rsi, rax
        mov [qt_mmio], rsi
        cmp byte [booted], 0    ; started again: the chip keeps what the first start set
        jne .r                  ; (watermarks, firmware, self refresh, the light, RC6)
        call qt_wm
        call qt_demand
        call qt_dmc
        call qt_psr
        call qt_light
        mov eax, [rsi + QT_RC6CNT]
        mov [qt_rc6a], eax
        call .gt                ; the main GT
        add rsi, QT_MEDIA
        call .gt                ; and the media GT
        mov dword [qt_rc6w], QT_RC6T
.r:     ret
.gt:    mov dword [rsi + QT_FW], 0x00010001
        mov ecx, 1000000        ; a few ms for its answer
.w:     mov eax, [rsi + QT_FWACK]
        test al, 1
        jnz .on
        pause
        dec ecx
        jnz .w
        ret                     ; no answer: no such GT, so leave it
.on:    mov dword [rsi + QT_RCIDLE], 0x3B9ACA   ; RC6 after 5 s idle
        mov dword [rsi + QT_RCCTL], 0x90040000  ; hardware control, timeout mode, RC6
        mov dword [rsi + QT_FW], 0x00010000     ; the GT may sleep again
        inc byte [qt_gts]
        ret

; qt_light: the boot firmware leaves the backlight where it likes (30% on battery on the
; laptop this was written on). Set it to 60% of full, so the screen looks the same at
; every start and a power number can be compared with one taken on another system.
; A backlight that is off, or a chip without these two registers, is left alone.
; The level is then told with LIGHT. Takes rsi = the screen chip's registers and keeps
; rsi and r8.
qt_light:
        mov eax, [rsi + QT_BLMAX]
        test eax, eax
        jz .r
        mov ecx, [rsi + QT_BLNOW]
        test ecx, ecx
        jz .r                   ; off stays off
        cmp ecx, eax
        ja .r                   ; not a level: not these registers
        mov ecx, 3
        mul rcx
        mov ecx, 5
        div rcx
        mov [rsi + QT_BLNOW], eax
        jmp qt_lsay
.r:     ret

; qt_lset: a LIGHT message with n = 0: set the backlight to a, then say what it is.
; With n = 2, a is the panel trial: 0 none, 1 the panel sleeps while the backlight is at
; 0, 2 its power is cut then (qt_pgo, qt_pon).
qt_lset:
        mov eax, [rdi + 4]
        cmp eax, 2
        je .trial
        test eax, eax
        jnz .r                  ; this brick's own answer
        mov rsi, [qt_mmio]
        test rsi, rsi
        jz .r
        mov eax, [rdi + 8]
        cmp eax, [rsi + QT_BLMAX]
        ja .r
        test eax, eax
        jz .zero
        cmp byte [qt_poff], 0
        je .set
        push rax
        call qt_pon
        pop rax
.set:   mov [rsi + QT_BLNOW], eax
        jmp qt_lsay
.zero:  mov [rsi + QT_BLNOW], eax
        cmp byte [qt_ptry], 0
        je qt_lsay
        cmp byte [qt_poff], 0
        jne qt_lsay
        call qt_pgo
        jmp qt_lsay
.trial: mov eax, [rdi + 8]
        cmp eax, 2
        ja .r
        mov [qt_ptry], al
        cmp eax, 2
        jne .r
        cmp byte [qt_poff], 0
        jne .r
        mov rsi, [qt_mmio]
        test rsi, rsi
        jz .r
        mov eax, [rsi + QT_DCEN]
        mov [qt_pdc], eax
        mov dword [rsi + QT_DCEN], 0
        mov ecx, 3
        call qt_ms
        call qt_pkeep
        jc .dc
        call qt_pshow
.dc:    mov eax, [qt_pdc]
        mov [rsi + QT_DCEN], eax
.r:     ret

; ---- A trial: the panel off while the screen is dark ----
; With the backlight at 0 the panel still runs: it keeps and shows a black picture.
; qt_pgo stops that, qt_pon brings it back. Both lean on self refresh (qt_psr): while
; the panel shows its own copy the chip sends nothing, and when self refresh ends the
; chip trains the link by itself. So the panel goes off while the chip sends nothing,
; and comes back by ending self refresh. Trial 1 tells the panel to sleep (DPCD 0x600 =
; 2). Trial 2 cuts its power as well (the panel power sequencer). Facts from i915, no
; code. Each step that fails says so and leaves the rest alone. Both block the brick
; while they wait, up to about 2 s; a trial may.
QT_PSRS equ 0x60840             ; self refresh status: its state in bits 29 to 31
QT_PPS  equ 0xC7200             ; panel power: status (bit 31 on, 28-29 moving, 27 cycle wait)
QT_PPC  equ 0xC7204             ; and control (bit 0 power, 1 off at reset, 2 backlight, 3 VDD)
QT_DBUF equ 0x64000             ; port A's buffer: bit 31 on
QT_PBUF equ 0x64004             ; and its link to the PHY: bit 29 on, 28 it is, 7 the PHY idles
QT_DPTP equ 0x60540             ; what the link sends: bit 31 on, bits 8 to 10 the pattern
QT_DPTS equ 0x60544             ; bit 25: the idle pattern went out
QT_DPLS equ 0xC2020             ; bit 29 held while the panel's power comes on (a workaround)

; qt_rd1: eax = a DPCD address. al = the byte there. CF if the panel gave none.
qt_rd1: shl eax, 8
        or eax, 0x90000000
        xor edx, edx
        mov ecx, 4
        call qt_aux
        jc .r
        shr eax, 16
        and eax, 0xFF           ; (and clears CF)
.r:     ret

; qt_wr1: eax = a DPCD address, dl = the byte to write there. CF if the panel refused.
qt_wr1: shl eax, 8
        or eax, 0x80000000
        shl edx, 24
        mov ecx, 5
        jmp qt_aux

; qt_psrwait: wait up to ebx ms until the chip sends nothing (self refresh state 2 or
; 3). CF if it did not get there. Changes rax rbx rcx.
qt_psrwait:
.w:     mov eax, [rsi + QT_PSRS]
        shr eax, 29
        sub eax, 2
        cmp eax, 1
        jbe .r
        mov ecx, 1
        call qt_ms
        dec ebx
        jnz .w
        stc
        ret
.r:     clc
        ret

; qt_pline: print the line at rdx, ecx bytes. Keeps rsi and r8.
qt_pline:
        push rsi
        push r8
        mov rsi, rdx
        mov edx, ecx
        call print
        pop r8
        pop rsi
        ret

; What the panel is told about the link, which it forgets without power: speed, lanes,
; swing per lane, spread, coding, scrambler, and which speed of its own table.
qt_pka: dw 0x100, 0x101, 0x103, 0x104, 0x105, 0x106, 0x107, 0x108, 0x10A, 0x115
qt_pka_n equ ($ - qt_pka) / 2

; qt_pkeep: read all that from the panel into qt_pk. CF if it did not give one.
qt_pkeep:
        push rbx
        xor ebx, ebx
.n:     lea rax, [qt_pka]
        movzx eax, word [rax + rbx * 2]
        call qt_rd1
        jc .r
        lea rcx, [qt_pk]
        mov [rcx + rbx], al
        inc ebx
        cmp ebx, qt_pka_n
        jb .n
        clc
.r:     pop rbx
        ret

; qt_psay: say the number in eax, after the letter in dl. Changes rax rcx rdx rdi.
qt_psay:
        push rsi
        push r8
        mov r8d, eax
        lea rdi, [qt_line]
        lea rsi, [qt_pm5]
        call qt_cat
        mov al, dl
        stosb
        mov eax, ' 0x'
        stosd
        dec rdi
        mov eax, r8d
        mov ecx, 8
        call qt_hex
        mov al, 10
        stosb
        lea rdx, [qt_line]
        mov rcx, rdi
        sub rcx, rdx
        pop r8
        pop rsi
        jmp qt_pline
qt_pm5: db "quiet: the panel's link ", 0

; qt_ptab: read the panel's own table of speeds (0x010 to 0x01F). Some boards have a chip
; between the port and the panel that learns the speeds by hearing this answer go by, and
; forgets them without power (i915 reads it before each training for that; a fact, no
; code). eax = the answer's first bytes.
qt_ptab:
        mov eax, 0x9000100F
        xor edx, edx
        mov ecx, 4
        jmp qt_aux

; qt_pshow: say what the panel was told, and the first of its speeds: k, l, m, t.
qt_pshow:
        mov eax, [qt_pk]
        mov dl, 'k'
        call qt_psay
        mov eax, [qt_pk + 4]
        mov dl, 'l'
        call qt_psay
        movzx eax, word [qt_pk + 8]
        mov dl, 'm'
        call qt_psay
        call qt_ptab
        mov dl, 't'
        jmp qt_psay

; qt_pgive: give it back. A panel with a table of speeds is told its place in the table
; (0x115) with 0 in 0x100: the Dell's panel says 0x0A (2.7 Gbit/s) in 0x100 though the
; link runs at 2.43, the table's third. A panel with no table is told the speed in 0x100.
qt_pgive:
        push rbx
        call qt_ptab
        jc .old
        test eax, 0x00FFFF00
        jz .old
        mov byte [qt_pk], 0
.old:   xor ebx, ebx
.n:     lea rcx, [qt_pk]
        mov dl, [rcx + rbx]
        cmp ebx, qt_pka_n - 1
        jne .put
        cmp byte [rcx], 0       ; a speed in 0x100: leave 0x115
        jne .next
.put:   lea rax, [qt_pka]
        movzx eax, word [rax + rbx * 2]
        call qt_wr1             ; one it refuses shows as a link that does not lock
.next:  inc ebx
        cmp ebx, qt_pka_n
        jb .n
        pop rbx
        ret

; qt_pbit: wait up to about 2 ms until register edx, masked by eax, is ecx. Changes eax.
qt_pbit:
        push rbx
        push rdi
        mov ebx, 200
        mov edi, eax
.w:     mov eax, [rsi + rdx]
        and eax, edi
        cmp eax, ecx
        je .r
        push rcx
        mov ecx, 10
.u:     in al, 0x80             ; about 1 us each
        dec ecx
        jnz .u
        pop rcx
        dec ebx
        jnz .w
.r:     pop rdi
        pop rbx
        ret

; qt_plock: ask the panel how the link is. ebx = 0x11 to see each lane's clock locked, or
; 0x77 for all of it, then with the lanes lined up too. CF if not.
qt_plock:
        mov eax, 0x90020202
        xor edx, edx
        mov ecx, 4
        call qt_aux
        jc .r
        mov [qt_plink], eax
        bswap eax
        shr eax, 8              ; 0x202 in the low byte, then 0x203, 0x204
        cmp ebx, 0x77
        jne .lanes
        bt eax, 16              ; the lanes are lined up
        jnc .no
.lanes: movzx ecx, byte [qt_pk + 1]
        and ecx, 7
        shl ecx, 2              ; four bits a lane
        mov edx, 1
        shl edx, cl
        dec edx
        imul ecx, ebx, 0x101
        and ecx, edx
        and eax, ecx
        cmp eax, ecx
        jne .no
        clc
.r:     ret
.no:    stc
        ret

; qt_ppat: the link sends pattern eax (as QT_DPTP has it), and the panel hears dl (0x102)
; and its swing again.
qt_ppat:
        mov ecx, [rsi + QT_DPTP]
        and ecx, ~0x700
        or ecx, eax
        or ecx, 1 << 31
        mov [rsi + QT_DPTP], ecx
        mov eax, 0x102
        call qt_wr1
        mov eax, 0x80010303
        mov edx, [qt_pk + 2]
        bswap edx
        mov ecx, 8
        jmp qt_aux

; qt_ptrain: the whole link training, for a panel that lost its power. The picture runs on
; and self refresh is off. The port's buffer goes off and on, as i915 does it on this chip
; (facts, no code); the PHY keeps its speed and swing, so the panel gets the same swing the
; firmware settled on. CF if the link did not lock; qt_plink says how far it came.
qt_ptrain:
        push rbx
        push r12
        and dword [rsi + QT_DBUF], ~(1 << 31)
        mov edx, QT_PBUF
        mov eax, 1 << 7
        mov ecx, eax
        call qt_pbit
        and dword [rsi + QT_PBUF], ~(1 << 29)
        mov eax, 1 << 28
        xor ecx, ecx
        call qt_pbit
        mov eax, [rsi + QT_DPTP]
        and eax, ~((1 << 31) | 0x700)
        mov [rsi + QT_DPTP], eax
        or eax, 1 << 31         ; pattern 1 waits behind the closed port
        mov [rsi + QT_DPTP], eax
        or dword [rsi + QT_PBUF], 1 << 29
        mov eax, 1 << 28
        mov ecx, eax
        call qt_pbit
        or dword [rsi + QT_DBUF], 1 << 31
        mov eax, 1 << 7
        xor ecx, ecx
        call qt_pbit
        xor eax, eax            ; first the clock
        mov dl, 0x21
        call qt_ppat
        mov r12d, 5
.clk:   mov ecx, 2
        call qt_ms
        mov ebx, 0x11
        call qt_plock
        jnc .eq
        dec r12d
        jnz .clk
        mov eax, [rsi + QT_DBUF]
        mov dl, 'b'
        call qt_psay
        mov eax, [rsi + QT_PBUF]
        mov dl, 'p'
        call qt_psay
        mov eax, [rsi + QT_DPTP]
        mov dl, 'c'
        call qt_psay
        mov eax, [rsi + QT_PSRS]
        mov dl, 's'
        call qt_psay
        mov eax, 0x90010002     ; 0x100 to 0x102 as the panel has them
        xor edx, edx
        mov ecx, 4
        call qt_aux
        mov dl, 'r'
        call qt_psay
        mov eax, 0x115
        call qt_rd1
        mov dl, 'e'
        call qt_psay
        mov eax, 0x90020601     ; 0x206, 0x207: the swing it asks for
        xor edx, edx
        mov ecx, 4
        call qt_aux
        mov dl, 'a'
        call qt_psay
        jmp .bad
.eq:    mov eax, 3              ; then the rest, by the best pattern the panel knows
        call qt_rd1
        jc .bad
        mov ebx, eax
        mov eax, 2
        call qt_rd1
        jc .bad
        mov ecx, eax
        mov eax, 5 << 8
        mov dl, 0x07
        test bl, 0x80
        jnz .pat
        mov eax, 4 << 8
        mov dl, 0x23
        test cl, 0x40
        jnz .pat
        mov eax, 1 << 8
        mov dl, 0x22
.pat:   call qt_ppat
        mov r12d, 5
.ch:    mov ecx, 20
        call qt_ms
        mov ebx, 0x77
        call qt_plock
        jnc .end
        dec r12d
        jnz .ch
.bad:   call .normal
        stc
        jmp .r
.end:   call .normal
        clc
.r:     pop r12
        pop rbx
        ret
.normal:                        ; idle, then the picture
        mov eax, [rsi + QT_DPTP]
        and eax, ~0x700
        or eax, 2 << 8
        mov [rsi + QT_DPTP], eax
        mov edx, QT_DPTS
        mov eax, 1 << 25
        mov ecx, eax
        call qt_pbit
        mov eax, 0x102
        mov dl, 0
        call qt_wr1
        or dword [rsi + QT_DPTP], 3 << 8
        ret

; qt_pgo: the backlight went to 0 and the trial is on: panel off. rsi = the registers.
qt_pgo: push rbx
        mov eax, [rsi + QT_DCEN]
        mov [qt_pdc], eax
        mov dword [rsi + QT_DCEN], 0    ; the AUX channel needs the chip awake
        mov ecx, 3
        call qt_ms
        mov eax, [rsi + QT_PSRC]
        test eax, eax
        jns .no
        call qt_pkeep           ; what the panel must hear again when it comes back
        jc .no
        mov ebx, 400
        call qt_psrwait
        jc .no
        mov eax, 0x600
        mov dl, 2               ; sleep (D3)
        call qt_wr1
        jc .no
        cmp byte [qt_ptry], 2
        jne .slept
        mov ebx, 400            ; the message may have ended self refresh: wait again
        call qt_psrwait
        jc .slept
        mov eax, [rsi + QT_PPC]
        mov [qt_ppc], eax
        and eax, ~0xF
        mov [rsi + QT_PPC], eax
        mov ebx, 1500
.woff:  test dword [rsi + QT_PPS], (1 << 31) | (3 << 28)
        jz .cut
        mov ecx, 1
        call qt_ms
        dec ebx
        jnz .woff
.cut:   mov byte [qt_poff], 2
        lea rdx, [qt_pm2]
        mov ecx, qt_pm2_n
        jmp .say
.slept: mov byte [qt_poff], 1
        lea rdx, [qt_pm1]
        mov ecx, qt_pm1_n
        jmp .say
.no:    lea rdx, [qt_pm0]
        mov ecx, qt_pm0_n
.say:   call qt_pline
        mov eax, [qt_pdc]
        mov [rsi + QT_DCEN], eax
        pop rbx
        ret

; qt_pon: the backlight leaves 0 and the panel is off: bring it back. Power first (trial
; 2), then wake it and give it the link's speed and lanes again, then end self refresh
; so the chip trains the link, and read from the panel whether it locked. Up to three
; tries. Then self refresh on again. rsi = the registers; keeps rsi.
qt_pon: push rbx
        push r12
        mov eax, [rsi + QT_DCEN]
        mov [qt_pdc], eax
        mov dword [rsi + QT_DCEN], 0
        mov ecx, 3
        call qt_ms
        mov dword [qt_pagain], 0
        cmp byte [qt_poff], 2
        jne .wake
.power: or dword [rsi + QT_DPLS], 1 << 29
        mov ebx, 1500           ; the wait between off and on, kept by the chip
.wcyc:  mov eax, [rsi + QT_PPS]
        test eax, (1 << 27) | 0xF
        jz .pwr
        mov ecx, 1
        call qt_ms
        dec ebx
        jnz .wcyc
.pwr:   mov eax, [qt_ppc]
        and eax, ~4             ; power, the backlight's switch comes last
        or eax, 1
        mov [rsi + QT_PPC], eax
        mov ebx, 3000
.won:   mov eax, [rsi + QT_PPS]
        and eax, (1 << 31) | (3 << 28) | 0xF
        cmp eax, (1 << 31) | 8
        je .isup
        mov ecx, 1
        call qt_ms
        dec ebx
        jnz .won
.isup:  and dword [rsi + QT_DPLS], ~(1 << 29)
.wake:  mov ebx, 60             ; awake (D0): a panel just powered answers late
.d0:    mov eax, 0x600
        mov dl, 1
        call qt_wr1
        jnc .cfg
        mov ecx, 10
        call qt_ms
        dec ebx
        jnz .d0
.cfg:   mov ecx, 2
        call qt_ms
        cmp byte [qt_poff], 2
        jne .train
        call qt_pgive
.train: mov r12d, 3
.try:   cmp byte [qt_poff], 2
        je .stop
        mov ebx, 400            ; the chip must send nothing, so that ending it trains
        call qt_psrwait
.stop:
        and dword [rsi + QT_PSRC], ~(1 << 31)
        mov ebx, 2000
.widle: mov eax, [rsi + QT_PSRS]
        shr eax, 29
        jz .idle
        mov ecx, 1
        call qt_ms
        dec ebx
        jnz .widle
.idle:  cmp byte [qt_poff], 2
        jne .short
        call qt_ptrain          ; no power: the chip's short training is not enough
        jc .bad
.short: mov ecx, 30
        call qt_ms
        mov eax, 0x90020202     ; 0x202 to 0x204: what the panel says of the link
        xor edx, edx
        mov ecx, 4
        call qt_aux
        jc .bad
        mov [qt_plink], eax
        mov edx, eax
        shr edx, 16
        and edx, 7
        cmp edx, 7              ; lane 0: clock, equaliser and symbols locked
        jne .bad
        test eax, 1
        jz .bad                 ; the lanes are not lined up
        lea rdx, [qt_pm3]
        mov ecx, qt_pm3_n
        call qt_pline
        jmp .arm
.bad:   cmp byte [qt_poff], 2
        je .less
        call qt_psr             ; self refresh on again, for one more try
.less:  dec r12d
        jnz .try
        cmp byte [qt_poff], 2   ; a panel that lost its power: cut it and start over, once
        jne .tell
        bts dword [qt_pagain], 0
        jc .tell
        lea rdx, [qt_pm6]
        mov ecx, qt_pm6_n
        call qt_pline
        mov eax, [rsi + QT_PPC]
        and eax, ~0xF
        mov [rsi + QT_PPC], eax
        mov ebx, 1500
.wcut:  test dword [rsi + QT_PPS], (1 << 31) | (3 << 28)
        jz .power
        mov ecx, 1
        call qt_ms
        dec ebx
        jnz .wcut
        jmp .power
.tell:
        lea rdi, [qt_line]
        push rsi
        lea rsi, [qt_pm4]
        call qt_cat
        pop rsi
        mov eax, [qt_plink]
        mov ecx, 8
        call qt_hex
        mov al, 10
        stosb
        lea rdx, [qt_line]
        mov rcx, rdi
        sub rcx, rdx
        call qt_pline
        jmp .lit
.arm:   call qt_psr
.lit:   cmp byte [qt_poff], 2
        jne .out
        mov eax, [qt_ppc]
        mov [rsi + QT_PPC], eax ; the backlight's switch as it was
.out:   mov byte [qt_poff], 0
        mov eax, [qt_pdc]
        mov [rsi + QT_DCEN], eax
        pop r12
        pop rbx
        ret
qt_pm0: db "quiet: the panel stays on: the chip did not stop sending, or the panel did not answer", 10
qt_pm0_n equ $ - qt_pm0
qt_pm1: db "quiet: the panel sleeps", 10
qt_pm1_n equ $ - qt_pm1
qt_pm2: db "quiet: the panel's power is cut", 10
qt_pm2_n equ $ - qt_pm2
qt_pm6: db "quiet: the panel's link did not lock: its power goes off and on once more", 10
qt_pm6_n equ $ - qt_pm6
qt_pm3: db "quiet: the panel is back and its link locked", 10
qt_pm3_n equ $ - qt_pm3
qt_pm4: db "quiet: the panel's link did not lock, it says 0x", 0

; qt_lsay: say the backlight's level and its full level. Keeps rsi and r8.
qt_lsay:
        push rsi
        push r8
        mov edx, [rsi + QT_BLNOW]
        mov ecx, [rsi + QT_BLMAX]
        xor r8d, r8d
        mov esi, 1
        mov edi, LIGHT
        call send
        pop r8
        pop rsi
        ret

; qt_psr: the screen's signal runs 120 times a second though the picture stands still,
; and while it runs the chip never rests below package C6. A panel with self refresh
; (PSR) keeps the last picture in its own memory, so the chip may stop sending. Ask the
; panel over the AUX channel whether it can (DPCD 0x70), switch it on in the panel (0x170:
; 4 then 5, with the CRC check; 0x600 = 1, awake), then in the chip: the mask i915 sets
; on this chip, and the control with the longest sleep, the slowest and safest wake-up
; and 6 still frames before it starts. The chip ends it by itself when a plane register
; is written; the screen brick writes one before each draw (sc_wake). On the Dell the
; chip rested in package C10 80% of the time, where it had 0%, and the battery gave
; 4.7 W where it gave 5.6 W. Facts from i915, no code. Any step that fails leaves the
; screen as it was. rsi = the registers; keeps rsi and r8.
qt_psr: mov eax, [rsi + QT_TRANS]
        test eax, eax
        jns .r                  ; pipe A sends no picture
        mov eax, [rsi + QT_PSR2]
        or eax, [rsi + QT_PSRC]
        js .r                   ; it is on already
        mov eax, 0x90007000     ; read 1 byte at 0x70
        xor edx, edx
        mov ecx, 4
        call qt_aux
        jc .r
        test eax, 0x00FF0000
        jz .r                   ; a panel without self refresh
        mov eax, 0x80017000     ; write 1 byte at 0x170
        mov edx, 0x04000000
        mov ecx, 5
        call qt_aux
        jc .r
        mov eax, 0x80017000
        mov edx, 0x05000000
        mov ecx, 5
        call qt_aux
        jc .r
        mov eax, 0x80060000     ; and at 0x600
        mov edx, 0x01000000
        mov ecx, 5
        call qt_aux
        jc .r
.on:    mov dword [rsi + QT_PSRM], 0x16000000
        mov eax, [rsi + QT_PSRC]
        and eax, 1 << 29
        or eax, 0x81F006E6
        mov [rsi + QT_PSRC], eax
        push rsi
        push r8
        lea rsi, [qt_psrm]
        mov edx, qt_psrm_n
        call print
        pop r8
        pop rsi
.r:     ret

; qt_aux: one message to the panel over AUX channel A, and its answer. eax = the
; message's first four bytes, the first in the high byte (command << 4, then the
; address, then the length less 1); edx = the next four; ecx = how many bytes it is.
; eax = the answer's first four bytes, the same way: the high byte is 0 for "taken".
; CF if the channel has no power, or after 12 tries with no such answer. On Meteor Lake
; bit 19 of the control asks for the channel's power and bit 18 says it is there.
; rsi = the registers. Changes rax rcx rdx.
qt_aux: push rbx
        push r9
        push r10
        push r11
        mov r9d, eax
        mov r10d, edx
        mov r11d, ecx
        mov ebx, 100            ; ms to wait for its power
        bt dword [rsi + QT_AUX], 18
        jc .pw
        or dword [rsi + QT_AUX], 1 << 19
.pwl:   mov ecx, 1
        call qt_ms
        bt dword [rsi + QT_AUX], 18
        jc .pw
        dec ebx
        jnz .pwl
        jmp .bad
.pw:    mov ebx, 12             ; tries
.try:   mov edx, 5              ; ms to wait for a message still on its way
.nb:    mov eax, [rsi + QT_AUX]
        test eax, eax
        jns .send
        mov ecx, 1
        call qt_ms
        dec edx
        jnz .nb
.send:  mov [rsi + QT_AUX + 4], r9d
        mov [rsi + QT_AUX + 8], r10d
        mov eax, r11d
        shl eax, 20             ; send: clear done, timeout and error, the longest
        or eax, 0xFE08023F      ; timeout, power, sync pulses 18 and 32
        mov [rsi + QT_AUX], eax
        mov edx, 20             ; ms for the answer
.wt:    mov ecx, 1
        call qt_ms
        mov eax, [rsi + QT_AUX]
        test eax, eax
        jns .got
        dec edx
        jnz .wt
        jmp .again              ; still sending: leave it, try again
.got:   mov ecx, eax
        or ecx, (1 << 30) | (1 << 28) | (1 << 25)
        mov [rsi + QT_AUX], ecx ; clear what it said
        test eax, (1 << 28) | (1 << 25)
        jnz .again              ; no answer in time, or a garbled one
        bt eax, 30
        jnc .again
        mov eax, [rsi + QT_AUX + 4]
        test eax, 0xF0000000
        jz .out                 ; taken (test leaves CF clear)
.again: mov ecx, 1
        call qt_ms
        dec ebx
        jnz .try
.bad:   stc
.out:   pop r11
        pop r10
        pop r9
        pop rbx
        ret

; qt_ms: wait about ecx ms: port 0x80 takes about a microsecond to answer. Changes ecx.
qt_ms:  push rax
        imul ecx, ecx, 1000
.w:     in al, 0x80
        dec ecx
        jnz .w
        pop rax
        ret

; qt_dmc: Intel's screen firmware (DMC) saves and restores the screen's registers
; when the chip rests in its deepest states. With /lib/firmware/i915/mtl_dmc.bin among
; the files on the boot disk, load it as i915 does (facts, no code): clock gating off
; for the pipes' programs first, bits 15 and 14, left so for good; without them the
; firmware loads and never runs. Then each program that fits any chip step ("**"), the
; main one (0) and pipe A's (1): its dwords to its place, then its list of registers
; and values. A pipe program's events (registers ending 0x034 to 0x050) get 0x00010001,
; off. Then pipe A's program on, and the sleep states up to DC6 allowed. The file is
; Intel's and no part of Brix OS; with no such file nothing is done. A file's numbers
; are checked against its length, and every register it names must lie in the DMC's
; range. rsi = the registers; keeps rsi and r8.
qt_dmc: push rbx
        push r12
        push r13
        push r14
        push r15
        push rsi
        push r8
        mov r12, rsi
        lea r8, [qt_dmcn]
        mov r9d, qt_dmcn_n
        call qt_find
        jc .out
        mov r13, rsi            ; the file
        mov r14, rcx            ; its length
        cmp r14, 512
        jb .out
        mov eax, [r13 + 4]      ; the first header's length in dwords
        shl rax, 2
        lea rdx, [rax + 16 + 32 * 12]
        cmp rdx, r14
        ja .out
        lea r15, [r13 + rax]    ; the package header
        movzx ebx, byte [r15]
        lea rbx, [rax + rbx * 4]        ; where the programs' part starts, in the file
        mov r9d, [r15 + 12]     ; how many it lists
        cmp r9d, 32
        ja .out
        or dword [r12 + QT_DMCG], 0xC000
        xor r10d, r10d          ; programs loaded
        add r15, 16
.e:     test r9d, r9d
        jz .end
        dec r9d
        cmp word [r15 + 2], '**'
        jne .next               ; for one chip step alone
        movzx r11d, byte [r15 + 1]
        cmp r11d, 1
        ja .next                ; another pipe's
        mov eax, [r15 + 4]
        lea rdi, [rbx + rax * 4]
        lea rdx, [rdi + 256]
        cmp rdx, r14
        ja .next
        add rdi, r13            ; the program's header
        cmp dword [rdi], 0x40403E3E
        jne .next
        cmp byte [rdi + 5], 3   ; a version 3 header
        jne .next
        movzx eax, byte [rdi + 4]
        lea rsi, [rdi + rax * 4]        ; its dwords
        mov ecx, [rdi + 12]     ; how many
        cmp ecx, 0x4000
        ja .next
        lea rdx, [rsi + rcx * 4]
        lea rax, [r13 + r14]
        cmp rdx, rax
        ja .next                ; past the file's end
        mov edx, [rdi + 20]     ; where they go
        call .ok
        jc .next
        lea eax, [rdx + rcx * 4]
        cmp eax, 0x98000
        ja .next
        push rdi
        lea rdi, [r12 + rdx]
        cld
        rep movsd
        pop rdi
        mov ecx, [rdi + 92]     ; its registers
        cmp ecx, 20
        ja .cnt
        xor eax, eax
.m:     cmp eax, ecx
        jae .cnt
        mov edx, [rdi + 96 + rax * 4]
        call .ok
        jc .mn
        mov esi, [rdi + 176 + rax * 4]
        test r11d, r11d
        jz .w
        push rdx
        and edx, 0xFFF
        sub edx, 0x34
        cmp edx, 0x20
        pop rdx
        jae .w
        mov esi, 0x00010001     ; a pipe's event: off
.w:     mov [r12 + rdx], esi
.mn:    inc eax
        jmp .m
.cnt:   inc r10d
.next:  add r15, 12
        jmp .e
.end:   test r10d, r10d
        jz .out
        mov rsi, r12
        call qt_wells
        or dword [r12 + QT_DMCP], 1
        or dword [r12 + QT_DCDBG], 3
        mov dword [r12 + QT_DCEN], 2
        lea rsi, [qt_dmcm]
        mov edx, qt_dmcm_n
        call print
.out:   pop r8
        pop rsi
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret
.ok:    cmp edx, 0x5F000        ; CF unless register edx is one of the DMC's
        jb .no
        cmp edx, 0x98000        ; pipe A's program sits at 0x90000, pipe B's at 0x98000
        jae .no
        clc
        ret
.no:    stc
        ret

; qt_wells: the boot firmware leaves the power on for a second and a third screen (the
; sections PW_2, PW_B and PW_C), and with PW_2 on the screen never reaches its deep
; states (DC5, DC6), so the chip never rests in package C10. Switch them off as i915 does
; (facts, no code): only where PW_1 and PW_A are on and PW_D is not, and pipes B and C
; and the VGA plane are off; then one section a step, C, B, 2: take its request out of
; the firmware's register and the driver's, and wait for its "on" bit to clear. A section
; that stays on ends it. The line it says has the register before and after, and why it
; stopped: 0 done, 1 not this chip, 2 a pipe or VGA in use, 3 a section stayed on.
; Called from qt_dmc alone, so only with Intel's firmware file on the boot disk.
; rsi = the registers; keeps every register.
qt_wells:
        push rax
        push rbx
        push rcx
        push rdx
        push rsi
        push rdi
        push r12
        push r13
        mov r12, rsi
        mov ebx, [r12 + QT_PWD]         ; as it was
        mov r13d, '1'
        mov eax, ebx
        and eax, 0x30C03
        cmp eax, 0xC03                  ; PW_1 and PW_A asked for and on, PW_D neither
        jne .say
        mov r13d, '2'
        test dword [r12 + QT_PIPEB], 0x80000000
        jnz .say
        test dword [r12 + QT_PIPEC], 0x80000000
        jnz .say
        test dword [r12 + QT_VGA], 0x80000000
        jz .say
        mov r13d, '3'
        mov ecx, 7 * 2                  ; PW_C
        call .off
        jc .say
        mov ecx, 6 * 2                  ; PW_B
        call .off
        jc .say
        mov ecx, 1 * 2                  ; PW_2
        call .off
        jc .say
        mov r13d, '0'
.say:   lea rdi, [qt_line]
        lea rsi, [qt_pwm]
        mov ecx, qt_pwm_n
        cld
        rep movsb
        mov eax, ebx
        mov ecx, 8
        call qt_hex
        mov eax, ' -> '
        stosd
        mov eax, [r12 + QT_PWD]
        mov ecx, 8
        call qt_hex
        mov al, ' '
        stosb
        mov eax, r13d
        stosb
        mov al, 10
        stosb
        lea rsi, [qt_line]
        mov rdx, rdi
        sub rdx, rsi
        call print
        pop r13
        pop r12
        pop rdi
        pop rsi
        pop rdx
        pop rcx
        pop rbx
        pop rax
        ret
.off:   mov edx, 2                      ; cl = twice the section's number; CF if it stays on
        shl edx, cl                     ; its request bit
        mov eax, edx
        not eax
        test [r12 + QT_PWB], edx
        jz .d
        and [r12 + QT_PWB], eax
.d:     and [r12 + QT_PWD], eax
        shr edx, 1                      ; its "on" bit
        mov eax, 1000000                ; i915 waits 1 ms; this is more
.w:     test [r12 + QT_PWD], edx
        jz .gone
        pause
        dec eax
        jnz .w
        stc
        ret
.gone:  clc
        ret

; qt_find: find the file named r8 (r9d bytes with the 0) among the files on the boot
; disk. rsi = its first byte, rcx = its length; CF if it is not there. Changes rax rdx rdi.
qt_find:
        cmp qword [files_n], 0
        je .no
        mov rdx, PHYS
        add rdx, [files_at]
        cld
.e:     mov rax, [rdx]          ; the entry's size, 0 at the end
        test rax, rax
        jz .no
        lea rsi, [rdx + 24]     ; its name
        mov rdi, r8
        mov ecx, r9d
        repe cmpsb
        je .yes
        add rdx, rax
        jmp .e
.yes:   mov eax, [rdx + 20]     ; where its bytes start
        lea rsi, [rdx + rax]
        mov rcx, [rdx + 8]
        clc
        ret
.no:    stc
        ret

; qt_wm: the firmware gives the screen's plane watermark level 0 alone, so the screen
; cannot wait while memory sleeps, and the chip never rests below package C2. Turn on
; levels 1 to 5 as i915 sizes them, but twice as big: enough 512-byte blocks of the
; screen's buffer to last the level's memory latency (plus 10 us), read at the pixel
; rate (pixels a line / line time), 4 bytes a pixel. On the Dell, with port 00:06.0
; asleep too, the chip rested in package C6 54% of the time, where it had 0%, and the
; battery gave 6.4 W where it gave 8.1 W. rsi = the registers; keeps rsi and r8.
qt_wm:  mov eax, [rsi + QT_PCTL]
        test eax, eax
        jns .r                  ; the plane is off
        and eax, 0x0F800000
        cmp eax, 0x04000000     ; 4 bytes a pixel (XRGB 8888)
        jne .r
        mov r9d, [rsi + QT_LTIME]
        and r9d, 0x1FF
        jz .r
        shl r9d, 3              ; line time in 1/64 us: blocks = (us + 10) * pixels / this
        mov r10d, [rsi + QT_HTOT]
        shr r10d, 16
        and r10d, 0x1FFF
        inc r10d                ; pixels a line, the blank ones too, as i915 counts
        mov eax, [rsi + QT_BUF]
        mov r11d, eax
        shr eax, 16
        and eax, 0x7FF
        and r11d, 0x7FF
        sub eax, r11d
        inc eax
        mov r11d, eax           ; the plane's blocks
        xor ecx, ecx            ; levels turned on
.lv:    lea edx, [rcx + 1]      ; level n's latency: dword n / 2, low half for even n
        shr edx, 1
        mov eax, [rsi + QT_LAT + rdx * 4]
        test cl, 1
        jnz .lat                ; level n = ecx + 1; an even one is the low half
        shr eax, 16             ; an odd one the high half
.lat:   and eax, 0x1FFF
        jz .done                ; no latency: this level and those above stay off
        add eax, 10
        imul eax, r10d
        add eax, r9d
        dec eax
        xor edx, edx
        div r9d
        inc eax                 ; blocks
        cmp eax, r11d
        jae .done               ; more than its part of the buffer
        lea edx, [rax + 15]
        shr edx, 4              ; lines, at 16 blocks a line
        shl edx, 14
        or eax, edx
        or eax, 1 << 31
        mov [rsi + QT_WM + 4 + rcx * 4], eax
        inc ecx
        cmp ecx, 5
        jb .lv
.done:  test ecx, ecx
        jz .r
        mov eax, [rsi + QT_PSURF]
        mov [rsi + QT_PSURF], eax
        push rsi
        push r8
        lea rsi, [qt_wmm]
        mov edx, qt_wmm_n
        call print
        pop r8
        pop rsi
.r:     ret

; qt_rc6say: seven seconds after qt_rc6, say how far the RC6 counter moved; it moves
; only while the GPU rests.
qt_rc6say:
        mov rsi, [qt_mmio]
        mov r8d, [rsi + QT_RC6CNT]
        sub r8d, [qt_rc6a]
        lea rdi, [qt_line]
        lea rsi, [qt_rc6m]
.m:     lodsb
        stosb
        test al, al
        jnz .m
        dec rdi
        movzx eax, byte [qt_gts]
        add al, '0'
        stosb
        lea rsi, [qt_rc6n]
.n:     lodsb
        stosb
        test al, al
        jnz .n
        dec rdi
        mov eax, r8d
        mov ecx, 8
        call qt_hex
        lea rsi, [qt_rc6s]
.s:     lodsb
        stosb
        test al, al
        jnz .s
        mov byte [rdi - 1], 10
        lea rsi, [qt_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; qt_screen: carry set if function r12d in slot ebx shows the screen: the screen's
; memory is inside one of its BARs. Each BAR is sized the usual way, with the card's
; memory switched off meanwhile. Keeps r8 r10.
qt_screen:
        mov r11, [fb_base]
        test r11, r11
        jz .no                  ; no screen
        mov rax, PHYS
        sub r11, rax            ; where the screen's memory really is
        mov ecx, r12d
        shl ecx, 8
        or ecx, 4
        call pci
        push rax                ; its command word, for after
        and eax, ~2
        out dx, ax              ; memory off while the BARs are sized
        push r14
        push r15
        mov r14d, 0x10          ; the BAR
.bar:   mov ecx, r12d
        shl ecx, 8
        or ecx, r14d
        call pci
        test al, 1
        jnz .nextb              ; an I/O BAR
        mov r15d, eax           ; its low half
        or eax, -1
        out dx, eax
        in eax, dx
        mov r9d, eax            ; what it answers: the size
        mov eax, r15d
        out dx, eax             ; back as it was
        mov eax, r15d
        and eax, 6
        cmp eax, 4              ; a 64-bit BAR: the high half is next
        jne .b32
        add r14d, 4
        mov ecx, r12d
        shl ecx, 8
        or ecx, r14d
        call pci
        push rax                ; its high half
        or eax, -1
        out dx, eax
        in eax, dx
        mov rcx, rax
        pop rax
        out dx, eax
        shl rcx, 32
        or r9, rcx
        shl rax, 32
        or r15, rax
        jmp .test
.b32:   and r9d, -16            ; a 32-bit BAR: no answer, no BAR
        jz .nextb
        mov rax, 0xFFFFFFFF00000000
        or r9, rax              ; the size's high bits are all set
        mov r15d, r15d
.test:  and r15, -16            ; where it starts
        and r9, -16
        jz .nextb
        neg r9                  ; how big
        mov rax, r11
        sub rax, r15
        jb .nextb
        cmp rax, r9
        jb .yes
.nextb: add r14d, 4
        cmp r14d, 0x24
        jbe .bar
        clc
        jmp .back
.yes:   stc
.back:  pop r15
        pop r14
        pop rax                 ; the command word as it was
        pushfq
        push rax
        mov ecx, r12d
        shl ecx, 8
        or ecx, 4
        call pci
        pop rax
        out dx, ax
        popfq
        ret
.no:    clc
        ret

; qt_nvsee: the NVIDIA card in slot ebx, function r12d, is the one under root port
; 00:01.0 (a laptop's second GPU): note where qt_keep will list it. Keeps rbx r8 r12.
qt_nvsee:
        test r12d, r12d
        jnz .r
        push rbx
        mov ebx, QT_RP
        mov ecx, 0x18
        call pci                ; the buses under the root port
        pop rbx
        movzx eax, ah           ; the first one
        shl eax, 5
        cmp eax, ebx
        jne .r
        mov eax, [qt_n]
        inc eax
        mov [qt_nvi], eax       ; its place in qt_list, plus 1
.r:     ret

; qt_cap: r9d = where function r12d in slot ebx has its power switch (the PCI power
; capability), 0 for none. Changes r11.
qt_cap: mov ecx, r12d
        shl ecx, 8
        or ecx, 4
        call pci
        xor r9d, r9d
        bt eax, 20              ; it has a list of capabilities
        jnc .r
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x34
        call pci
        movzx r9d, al           ; the first one
        mov r11d, 48            ; no list is longer
.cap:   and r9d, 0xFC
        jz .r
        mov ecx, r12d
        shl ecx, 8
        or ecx, r9d
        call pci
        cmp al, 1               ; the power capability
        je .r
        shr eax, 8
        movzx r9d, al           ; the next one
        dec r11d
        jnz .cap
        xor r9d, r9d
.r:     ret

; qt_idle: an Intel xHCI asleep in D3hot keeps its part of the chip on until its idle bit
; (DevIdle, bit 2) is set. Config 0x9C points to that register in BAR 0: its place in bits
; 4 up, 1 in the low four. On the Dell the second USB controller's part then switched off,
; and another part with it. Only a card in D0 with its memory on and the controller halted
; is touched, so a start while Brix OS runs (the card asleep) leaves it as it is. r8d =
; vendor and device. Keeps rbx r8 r12.
qt_idle:
        cmp r8w, 0x8086
        jne .r
        push rsi
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x9C
        call pci
        mov edx, eax
        and edx, 0xF
        cmp edx, 1
        jne .out                ; no pointer here
        shr eax, 4
        cmp eax, 0xFFFC
        ja .out
        push rax                ; the register's place in BAR 0
        mov ecx, r12d
        shl ecx, 8
        or ecx, 4
        call pci
        test al, 2              ; its memory is on
        jz .pop
        call qt_cap
        test r9d, r9d
        jz .pop
        mov ecx, r12d
        shl ecx, 8
        lea ecx, [rcx + r9 + 4]
        call pci
        test al, 3              ; D0
        jnz .pop
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x10
        call pci                ; BAR 0
        test al, 1
        jnz .pop                ; an I/O BAR
        mov esi, eax
        and esi, -16
        and eax, 6
        cmp eax, 4
        jne .b32
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x14
        call pci
        shl rax, 32
        or rsi, rax
.b32:   test rsi, rsi
        jz .pop
        mov rax, 1 << 39        ; PHYS maps the first 512 GiB
        cmp rsi, rax
        jae .pop
        mov rax, PHYS
        add rsi, rax
        mov eax, [rsi]          ; read as whole words, as the card wants
        movzx eax, al           ; where the running registers start
        mov ecx, [rsi + rax + 4]
        test cl, 1
        jz .pop                 ; not halted: leave it
        pop rax
        or dword [rsi + rax], 4 ; the idle bit
        push r8
        lea rsi, [qt_idlem]
        mov edx, qt_idlem_n
        call print
        pop r8
        jmp .out
.pop:   pop rax
.out:   pop rsi
.r:     ret

; qt_sleep: find the card's power switch and set D3hot.
qt_sleep:
        call qt_cap
        test r9d, r9d
        jz qt_keep              ; no power switch
        call qt_keep
        mov ecx, r12d
        shl ecx, 8
        lea ecx, [rcx + r9 + 4]
        call pci                ; its power state
        or eax, 3               ; D3hot
        out dx, ax
        ret

; qt_keep: note function r12d in slot ebx for the read-back. r8d = its vendor and
; device, r9d = its power capability, or 0 for none, or 1 for the screen's card.
qt_keep:
        mov eax, [qt_n]
        cmp eax, QT_MAX
        jae .r
        inc dword [qt_n]
        lea rcx, [qt_list + rax * 8]
        mov [rcx], r8d
        mov edx, ebx
        shl edx, 8
        or edx, r12d
        shl edx, 8
        or edx, r9d
        mov [rcx + 4], edx      ; bus * 32 + slot, function, capability
.r:     ret

; qt_tick: the second TICK after START, read each card back and say how it sleeps.
qt_tick:
        mov al, [qt_aps]        ; steps that go by the tick: the timer keeps its 10 ms
        or al, [qt_nv]
        or al, [qt_wait]
        jz .q
        mov eax, 10
        call tick_want
.q:     cmp byte [qt_aps], 0
        je .nv
        call qt_apstep
.nv:    cmp byte [qt_nv], 0
        je .rc
        call qt_nvstep
.rc:    cmp dword [qt_rc6w], 0
        je .d3
        dec dword [qt_rc6w]
        jnz .d3
        call qt_rc6say
.d3:    cmp byte [qt_wait], 0
        je .r
        dec byte [qt_wait]
        jnz .r
        push rbx
        push r12
        push r13
        xor r13d, r13d
.c:     mov edx, [qt_list + r13 * 8 + 4]
        mov ebx, edx
        shr ebx, 16
        movzx ecx, dl           ; the capability
        lea r12, [qt_noswitch]
        test ecx, ecx
        jz .name
        lea r12, [qt_shows]
        cmp ecx, 1
        je .name
        add ecx, 4
        mov eax, edx
        and eax, 0xFF00         ; the function
        or ecx, eax
        call pci                ; its power state
        lea r12, [qt_asleep]
        and eax, 3
        cmp eax, 3
        jne .awk
        cmp ebx, 32             ; asleep under a bridge: the bridge may sleep too
        jb .name
        call qt_port
        jmp .name
.awk:   lea r12, [qt_awake]
.name:  call qt_say
        inc r13d
        cmp r13d, [qt_n]
        jb .c
        call qt_nvgo
        pop r13
        pop r12
        pop rbx
.r:     ret

; qt_port: the card in slot ebx (bus * 32 + slot, not on bus 0) sleeps. If every function
; in slot 0 of its bus sleeps, the bridge on bus 0 that leads there goes to D3hot too and
; joins qt_list, so the read-back names it. An awake port with nothing awake behind it
; kept the whole chip from resting deeper than its second level on a Dell (Linux, with
; that one port held awake: package C2 91% of the time, C10 0%, chip 2.9 W for 1.7 W).
; The NVIDIA card's port is left to qt_nvstep.
qt_port:
        push rbx
        push r12
        push r13
        mov r13d, ebx
        shr r13d, 5             ; the bus
        mov ebx, r13d
        shl ebx, 5
        xor r12d, r12d
.f:     mov ecx, r12d
        shl ecx, 8
        call pci
        cmp ax, 0xFFFF
        je .nf
        call qt_cap
        test r9d, r9d
        jz .out                 ; a card with no power switch is awake
        mov ecx, r12d
        shl ecx, 8
        lea ecx, [rcx + r9 + 4]
        call pci
        and eax, 3
        cmp eax, 3
        jne .out
.nf:    inc r12d
        cmp r12d, 8
        jb .f
        xor ebx, ebx            ; the bridge on bus 0 whose next bus this is
.s:     cmp ebx, QT_RP
        je .ns
        xor r12d, r12d
.bf:    mov ecx, r12d
        shl ecx, 8
        call pci
        cmp ax, 0xFFFF
        je .nb
        mov r8d, eax
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x0C
        call pci
        shr eax, 16
        and al, 0x7F
        cmp al, 1
        jne .nb
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x18
        call pci
        shr eax, 8
        movzx eax, al           ; the bus right under it
        cmp eax, r13d
        jne .nb
        call qt_cap
        call qt_keep            ; with no power switch, the read-back says so
        test r9d, r9d
        jz .out
        mov ecx, r12d
        shl ecx, 8
        lea ecx, [rcx + r9 + 4]
        call pci
        or eax, 3               ; D3hot
        out dx, ax
        jmp .out
.nb:    inc r12d
        cmp r12d, 8
        jb .bf
.ns:    inc ebx
        cmp ebx, 32
        jb .s
.out:   pop r13
        pop r12
        pop rbx
        ret

; qt_hwp: let the CPU pick its own speed (HWP), as Linux does: from its lowest to its
; highest, with the energy setting halfway (128, Linux's balance_performance). Capped at
; its most efficient speed with "save the most" (255), gaze drew a page row by row; this
; idles at the same watts (2.79 W against 2.89 W on the Dell). The firmware's fixed
; request had let one busy core run at 5 GHz with the chip at 17 W. Each other core sets
; its own range in qt_ap. A CPU without HWP (QEMU's, say) is left as it is.
qt_hwp: push rbx
        mov eax, 6
        cpuid
        mov r8d, eax            ; bit 7: HWP
        bt ecx, 3               ; the energy bias setting
        jnc .hwp
        mov ecx, 0x1B0
        mov eax, 6              ; Linux's "normal"
        xor edx, edx
        wrmsr
.hwp:   bt r8d, 7
        jnc .r
        mov ecx, 0x770          ; HWP on; it stays on until the next reset
        mov eax, 1
        xor edx, edx
        wrmsr
        mov ecx, 0x771          ; its range: highest, guaranteed, most efficient, lowest
        rdmsr
        mov edx, eax
        shr edx, 24             ; the least it may run at
        movzx eax, al
        shl eax, 8              ; the most
        or eax, edx
        or eax, 0x80000000      ; energy and speed weighed halfway
        mov ecx, 0x774
        xor edx, edx
        wrmsr
        lea rsi, [qt_hwpm]
        mov edx, qt_hwpm_n
        call print
.r:     pop rbx
        ret

; qt_cores: the firmware leaves every core but ours awake in a light nap, which keeps
; the whole chip from its deep sleep. Start each one anew (INIT, then a start address
; twice, 10 ms apart, as Intel asks) in the small program qt_ap, copied to a free page
; under 640 KiB: it counts itself and sleeps for good.
qt_cores:
        cmp qword [apic_at], 0
        je .r
        lea rsi, [mm_buf]
        mov r9, [mm_size]
        add r9, rsi
        xor r8d, r8d            ; the page: the highest free one under 640 KiB
.e:     cmp rsi, r9
        jae .got
        mov eax, [rsi]
        cmp eax, 7              ; free
        je .free
        cmp eax, 3              ; UEFI's own, free once it has handed over
        je .free
        cmp eax, 4
        jne .next
.free:  mov rax, [rsi + 8]
        mov rdx, [rsi + 24]
        shl rdx, 12
        add rdx, rax            ; its end
        cmp rdx, 0xA0000
        jbe .top
        mov edx, 0xA0000
.top:   sub rdx, 4096
        jb .next
        cmp rdx, rax
        jb .next
        cmp rdx, 4096           ; never page 0
        jb .next
        cmp rdx, r8
        jbe .next
        mov r8, rdx
.next:  add rsi, [mm_dsize]
        jmp .e
.got:   test r8, r8
        jz .r
        mov [qt_app], r8d
        mov rdi, PHYS
        add rdi, r8
        lea rsi, [qt_ap]
        mov ecx, qt_ap_end - qt_ap
        cld
        rep movsb
        mov ecx, 4096 - (qt_ap_end - qt_ap)     ; no call waits in the rest of the page
        xor eax, eax
        rep stosb
        push rbx                ; a core that sleeps by MWAIT hears a call; one that
        mov eax, 1              ; can only halt never does, so none is lent there
        cpuid
        pop rbx
        shr ecx, 3
        and ecx, 1
        mov [qt_lends], cl
        mov eax, 0xC4500        ; INIT, to every core but this one
        call qt_ipi
        mov byte [qt_aps], 1
.r:     ret

; qt_ipi: send eax through the local APIC's command register. Changes rcx rdx.
qt_ipi: mov rdx, [apic_at]
        cmp rdx, 1
        je .x2
        mov dword [rdx + 0x310], 0
        mov [rdx + 0x300], eax
        ret
.x2:    mov ecx, 0x830
        xor edx, edx
        wrmsr
        ret

; qt_apstep: a TICK while the other cores start. TICKs 2 and 3 after INIT give the
; start address; at TICK 7 it says how many cores went to sleep, and is done.
qt_apstep:
        inc byte [qt_aps]
        movzx eax, byte [qt_aps]
        cmp eax, 3
        jb .r
        cmp eax, 4
        ja .late
        mov eax, [qt_app]
        shr eax, 12             ; the page is where a core starts
        or eax, 0xC4600
        jmp qt_ipi
.late:  cmp eax, 8
        jb .r
        mov byte [qt_aps], 0
        mov eax, [qt_app]
        mov rdx, PHYS
        movzx eax, word [rdx + rax + qt_ap_n - qt_ap]
        test eax, eax
        jz .r
        lea rdi, [qt_line]
        lea rsi, [qt_apm]
        push rax
        call qt_cat
        pop rax
        xor ecx, ecx
        mov esi, 10
.dv:    xor edx, edx
        div esi
        push rdx
        inc ecx
        test eax, eax
        jnz .dv
.dg:    pop rax
        add al, '0'
        stosb
        dec ecx
        jnz .dg
        lea rsi, [qt_apt]
        call qt_cat
        lea rsi, [qt_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print
.r:     ret

; qt_lend: CORE, a brick asks for a core. Write its call into the page: the first
; sleeping core of the right kind takes it and is the brick's from then on. The core
; starts with this one's CR0, CR4 and EFER, so it has the same paging and SSE rules.
; On a chip with two kinds of core it is a big one, as this one is.
qt_lend:
        cmp byte [qt_lends], 0  ; a page an older quiet filled knows no calls
        je .r
        cmp byte [qt_aps], 0    ; the cores still start
        jne .r
        mov rax, [rdi + 16]
        mov rcx, rax
        shr rcx, 32             ; the 16-bit code loads 32 bits
        jnz .r
        mov esi, [qt_app]
        mov rdx, PHYS
        add rsi, rdx
        xor ecx, ecx            ; one call at a time: a call no core took (none of
        xchg cx, [rsi + QC_JOB] ; that kind sleeps) gives way to this one
        push rbx
        mov r8d, [rdi + 4]      ; n = 1: a core of any kind
        mov [rsi + QC_CR3], eax
        mov rax, [rdi + 8]
        mov [rsi + QC_GO], rax
        mov rax, [rdi + 24]
        mov [rsi + QC_RSP], rax
        mov rax, cr4
        mov [rsi + QC_CR4], eax
        mov rax, cr0
        mov [rsi + QC_CR0], eax
        mov ecx, 0xC0000080
        rdmsr
        and eax, ~0x400         ; "long mode runs" is the CPU's own bit
        mov [rsi + QC_EFER], eax
        mov qword [rsi + QC_GDT], 0
        mov rax, 0x00AF9B000000FFFF
        mov [rsi + QC_GDT + 8], rax     ; 0x08: 64-bit code
        mov rax, 0x00CF93000000FFFF
        mov [rsi + QC_GDT + 16], rax    ; 0x10: data
        mov word [rsi + QC_GDTR], 23
        mov eax, [qt_app]
        add eax, QC_GDT
        mov [rsi + QC_GDTR + 2], eax
        mov eax, [qt_app]
        add eax, qt_ap64 - qt_ap
        mov [rsi + QC_FAR], eax
        mov word [rsi + QC_FAR + 4], 0x08
        xor eax, eax
        cpuid
        xor edi, edi
        test r8d, 1
        jnz .any
        mov edi, r8d            ; a sort by its name
        cmp r8d, 2
        jae .any
        xor edi, edi
%ifdef KINDFAKE
        mov edi, 0x40
        jmp .any
%endif
        cmp eax, 0x1A
        jb .any
        mov eax, 7
        xor ecx, ecx
        cpuid
        bt edx, 15              ; two kinds of core in this chip
        jnc .any
        mov eax, 0x1A           ; the kind this core is: on the laptop the first core
        xor ecx, ecx            ; is a big one (a virtual machine may call all of its
        cpuid                   ; cores small, so "big" is not asked for by name)
        shr eax, 24
        mov edi, eax
.any:   mov [rsi + QC_WANT], dil
        mov word [rsi + QC_JOB], 1      ; the write that wakes them
        pop rbx
.r:     ret

; A call for a core, at one place in the page whatever code fills the rest, so a quiet
; swapped in later finds it:
QC       equ 0xF00
QC_JOB   equ QC                 ; dw: 1 while a call waits; the core that takes it zeroes it
QC_WANT  equ QC + 2             ; db: the kind wanted (CPUID 0x1A: 0x40 big, 0x20 small), 0 any
QC_CR3   equ QC + 4             ; dd each: the page tables, CR4, EFER and CR0 it starts with
QC_CR4   equ QC + 8
QC_EFER  equ QC + 12
QC_CR0   equ QC + 16
QC_GO    equ QC + 24            ; dq: where it starts, in 64-bit code
QC_RSP   equ QC + 32            ; dq: its stack
QC_GDTR  equ QC + 40            ; dw, dd: three segments, for the way into 64-bit code
QC_GDT   equ QC + 48
QC_FAR   equ QC + 72            ; dd, dw: the jump there

; qt_ap: what each other core runs, in real mode, from the start of its page. MWAIT
; with the deepest C-state this core lists (a small core lists others than a big one),
; interrupts off: only a write to the call's line wakes it. With no call for its kind
; it sleeps again; the one that takes a call goes to 64-bit code and is gone from here.
; A core without MWAIT halts.
        bits 16
qt_ap:  cli
        mov ax, cs
        mov ds, ax
        lock inc word [qt_ap_n - qt_ap]
        mov eax, 6              ; HWP: this core's own range, as qt_hwp sets the first's
        cpuid                   ; (a small core's highest is lower than a big one's)
        bt eax, 7
        jnc .mw
        mov ecx, 0x770
        mov eax, 1
        xor edx, edx
        wrmsr
        mov ecx, 0x771
        rdmsr
        mov edx, eax
        shr edx, 24
        movzx eax, al
        shl eax, 8
        or eax, edx
        or eax, 0x80000000
        mov ecx, 0x774
        xor edx, edx
        wrmsr
.mw:    xor ebp, ebp            ; bp: the kind of core this is, 0 where all are one kind
%ifdef KINDFAKE
        mov eax, 1
        cpuid
        shr ebx, 24
        mov ebp, 0x40
        cmp ebx, 2
        jb .one
        mov ebp, 0x20
        jmp .one
%endif
        xor eax, eax
        cpuid
        cmp eax, 0x1A
        jb .one
        mov eax, 7
        xor ecx, ecx
        cpuid
        bt edx, 15
        jnc .one
        mov eax, 0x1A
        xor ecx, ecx
        cpuid
        shr eax, 24
        mov ebp, eax
.one:   mov eax, 1
        cpuid
        bt ecx, 3
        jnc .hlt
        mov eax, 5
        cpuid
        shr edx, 4              ; as mw_setup: the deepest C-state with sub-states
        xor ecx, ecx
        xor esi, esi
.c:     mov eax, edx
        and eax, 15
        jz .n
        dec eax
        mov esi, ecx
        shl esi, 4
        or esi, eax
.n:     shr edx, 4
        inc ecx
        cmp ecx, 7
        jb .c
.s:     mov ax, QC              ; the line MONITOR watches: the call's
        xor ecx, ecx
        xor edx, edx
        monitor
        cmp word [QC_JOB], 0
        jne .call
.nap:   mov eax, esi
        xor ecx, ecx
        mwait
        jmp .s
.call:  mov al, [QC_WANT]
        test al, al
        jz .take
        mov bx, bp
        cmp al, bl
        jne .nap                ; not for this kind: the taker's write wakes it once more
.take:  xor ax, ax
        xchg ax, [QC_JOB]       ; one core gets the 1
        test ax, ax
        jz .s
        mov eax, [QC_CR4]
        mov cr4, eax
        mov eax, [QC_CR3]
        mov cr3, eax
        mov ecx, 0xC0000080
        mov eax, [QC_EFER]
        xor edx, edx
        wrmsr
        o32 lgdt [QC_GDTR]
        mov eax, [QC_CR0]       ; protected mode and paging at once: long mode
        mov cr0, eax
        jmp far dword [QC_FAR]
.hlt:   hlt
        jmp .hlt
        bits 64
qt_ap64:
        mov eax, 0x10
        mov ds, eax
        mov es, eax
        mov ss, eax
        mov rsp, [rel qt_ap + QC_RSP]
        jmp [rel qt_ap + QC_GO]
qt_ap_n: dw 0                   ; the cores that got here
qt_ap_end:
%if qt_ap_end - qt_ap > QC
%error "qt_ap runs into the call's place"
%endif

; qt_say: say "quiet: BB:SS.F VVVV:DDDD" and then the text at r12, for card r13d in
; qt_list. Changes rbx.
qt_say: mov edx, [qt_list + r13 * 8 + 4]
        mov ebx, edx
        shr ebx, 16
        mov rax, 'quiet: '
        mov [qt_line], rax
        lea rdi, [qt_line + 7]  ; then BB:SS.F VVVV:DDDD
        mov eax, ebx
        shr eax, 5
        mov ecx, 2
        call qt_hex
        mov al, ':'
        stosb
        mov eax, ebx
        and eax, 31
        mov ecx, 2
        call qt_hex
        mov al, '.'
        stosb
        mov edx, [qt_list + r13 * 8 + 4]
        movzx eax, dh
        add al, '0'
        stosb
        mov al, ' '
        stosb
        movzx eax, word [qt_list + r13 * 8]
        mov ecx, 4
        call qt_hex
        mov al, ':'
        stosb
        movzx eax, word [qt_list + r13 * 8 + 2]
        mov ecx, 4
        call qt_hex
        mov rsi, r12
.say:   lodsb
        stosb
        test al, al
        jnz .say
        mov byte [rdi - 1], 10
        lea rsi, [qt_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; qt_nvgo: after the read-back, if the NVIDIA card under 00:01.0 is there, the firmware
; is the one quiet knows, and both pads are as that firmware leaves them, start the
; power-off (qt_nvstep).
qt_nvgo:
        mov eax, [qt_nvi]
        test eax, eax
        jz .r
        call qt_fw
        jc qt_fwno
        mov rax, QT_PWR         ; both pads: GPIO outputs, high
        call qt_map
        mov eax, [rax]
        and eax, QT_PADM
        cmp eax, 1
        jne .pads
        mov rax, QT_RST
        call qt_map
        mov eax, [rax]
        and eax, QT_PADM
        cmp eax, 1
        jne .pads
        mov byte [qt_nv], 1
.r:     ret
.pads:  lea rsi, [qt_padm]
        mov edx, qt_padm_n
        jmp print

; qt_nvstep: one step per TICK of the firmware's own power-off for the NVIDIA card
; (PXP._OFF in its tables), once the card is in D3hot: the root port to D3hot, its link
; to L2/L3 Ready (L23E, then SCB0), the card held in reset, its clock off, its power off.
qt_nvstep:
        cmp byte [qt_nvn], 0
        je .go
        dec byte [qt_nvn]
        ret
.go:    push rbx
        push r12
        push r13
        mov ebx, QT_RP
        xor r12d, r12d
        movzx eax, byte [qt_nv]
        inc byte [qt_nv]        ; the next step, unless this one says otherwise
        cmp al, 2
        je .l23
        cmp al, 3
        je .poll
        cmp al, 4
        je .off
        cmp al, 5
        je .say
        call qt_cap             ; 1: the root port to D3hot, as Linux does first
        test r9d, r9d
        jz .out
        lea ecx, [r9 + 4]
        call pci
        or eax, 3
        out dx, ax
        jmp .out                ; 10 ms for it to get there
.l23:   mov ecx, 0xE0           ; 2: ask for L2/L3 Ready (L23E, 0xE2 bit 2)
        call pci
        shr eax, 16
        or al, 4
        mov dl, 0xFE
        out dx, al
        mov byte [qt_nvn], 1    ; the firmware waits 16 ms, then up to 80 more
        mov byte [qt_nvt], 9
        jmp .out
.poll:  mov ecx, 0xE0           ; 3: L23E clears once the link is ready
        call pci
        bt eax, 18
        jnc .ready
        dec byte [qt_nvt]
        jz .ready               ; the firmware goes on after its wait too
        dec byte [qt_nv]        ; look again next TICK
        jmp .out
.ready: or al, 1                ; SCB0 (0xE0 bit 0)
        out dx, al
        mov rax, QT_RST         ; the card into reset: its reset pad low
        call qt_map
        and dword [rax], ~1
        mov rax, PHYS
        mov eax, [rax + QT_AHDT] ; the firmware's wait after that, in ms
        add eax, 9
        xor edx, edx
        mov ecx, 10
        div ecx                 ; in TICKs
        cmp eax, 100
        jbe .w
        mov eax, 100
.w:     mov [qt_nvn], al
        jmp .out
.off:   mov rax, QT_CLK         ; 4: the card's clock off,
        call qt_map
        and dword [rax], ~1
        mov rax, QT_PWR         ; then its power
        call qt_map
        and dword [rax], ~1
        jmp .out
.say:   mov rax, QT_PWR         ; 5: read the power pad back
        call qt_map
        mov eax, [rax]
        lea r12, [qt_cut]
        test al, 1
        jz .s
        lea r12, [qt_uncut]
.s:     mov r13d, [qt_nvi]
        dec r13d
        call qt_say
        mov byte [qt_nv], 0     ; done
.out:   pop r13
        pop r12
        pop rbx
        ret

; qt_fw: carry clear if this is the laptop whose NVIDIA power-off quiet knows: its DSDT
; has the length, checksum and maker below, and the firmware's notes name the same power
; and reset pads. rsi = the DSDT, 0 if there is none.
qt_fw:  mov rax, PHYS
        mov rsi, [acpi_rsdp]
        test rsi, rsi
        jz .none
        mov rsi, [rsi + rax + 24] ; the XSDT
        test rsi, rsi
        jz .none
        add rsi, rax
        mov ecx, [rsi + 4]
        sub ecx, 36
        jbe .none
        shr ecx, 3              ; its tables
        jz .none
        add rsi, 36
.t:     mov rdi, [rsi]
        add rdi, rax
        cmp dword [rdi], 'FACP'
        je .facp
        add rsi, 8
        dec ecx
        jnz .t
.none:  xor esi, esi
        stc
        ret
.facp:  mov esi, [rdi + 40]     ; the DSDT,
        cmp dword [rdi + 4], 148
        jb .d
        mov rdx, [rdi + 140]    ; or its 64-bit address, if there is one
        test rdx, rdx
        cmovnz rsi, rdx
.d:     test rsi, rsi
        jz .none
        add rsi, rax
        cmp dword [rsi], 'DSDT'
        jne .none
        cmp dword [rsi + 4], QT_DSDTN
        jne .no
        cmp byte [rsi + 9], QT_DSDTC
        jne .no
        cmp dword [rsi + 10], 'DELL'
        jne .no
        mov rdi, QT_GNVS
        add rdi, rax
        cmp dword [rdi], 0x140807       ; power pad GPP_H_7, on when high
        jne .no
        cmp byte [rdi + 4], 1
        jne .no
        cmp dword [rdi + 5], 0x14080A   ; reset pad GPP_H_10, in reset when low
        jne .no
        cmp byte [rdi + 9], 0
        jne .no
        clc
        ret
.no:    stc
        ret

; qt_fwno: say that the firmware (rsi = its DSDT, 0 for none) is not the one quiet knows.
qt_fwno:
        lea rdi, [qt_line]
        push rsi
        lea rsi, [qt_fwm]
        call qt_cat
        pop rsi
        test rsi, rsi
        jz .n
        mov eax, [rsi + 10]     ; its maker, as the DSDT names it
        stosd
        mov ax, [rsi + 14]
        stosw
.n:     lea rsi, [qt_fwn]
        call qt_cat
        lea rsi, [qt_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; qt_cat: copy the text at rsi to rdi, without its 0.
qt_cat: lodsb
        test al, al
        jz .r
        stosb
        jmp qt_cat
.r:     ret

; qt_map: rax = the physical address of a register, anywhere. rax = where to reach it:
; its GiB shows at QT_IO, uncached, until the next call. Changes rcx.
qt_map: mov rcx, rax
        and rcx, -0x40000000
        or rcx, 0x9B            ; present, writable, uncached, 1 GiB
        mov [qt_pdpt], rcx
        cmp qword [pml4 + 258 * 8], 0
        jne .on
        push rax
        lea rax, [qt_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 258 * 8], rax
        pop rax
.on:    and eax, 0x3FFFFFFF
        mov rcx, QT_IO
        add rax, rcx
        invlpg [rax]
        ret

; qt_hex: write the low ecx hex digits of eax at rdi. Changes rax rcx rdx.
qt_hex: mov edx, eax
        shl ecx, 2              ; in bits
.d:     sub ecx, 4
        mov eax, edx
        shr eax, cl
        and eax, 15
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 'a' - '9' - 1
.p:     stosb
        test ecx, ecx
        jnz .d
        ret

qt_asleep:      db " asleep (D3hot)", 0
qt_awake:       db " would not sleep", 0
qt_shows:       db " shows the screen: awake", 0
qt_noswitch:    db " has no power switch", 0
qt_rc6m:        db "quiet: graphics RC6 on in ", 0
qt_rc6n:        db " of 2 GTs; its counter moved 0x", 0
qt_rc6s:        db " in 7 s (0 = never rested)", 0
; Kinds of card (class, subclass) no brick drives, each awake for nothing. On the Dell,
; with these, a USB4 host's two parts, the second xHCI and the sound card asleep, the
; whole board drew 7.3 W, not 8.0 W.
qt_cls:         dw 0x0108       ; an NVMe disk (UEFI has read the files by then)
                dw 0x0403       ; HD audio (the cavs brick wakes the one it drives)
                dw 0x0480       ; a camera's image processor (Intel IPU)
                dw 0x0880       ; Intel's GNA
                dw 0x1200       ; an AI accelerator (Intel NPU)
                dw 0xFF00       ; a card reader, among others
qt_cls_n        equ ($ - qt_cls) / 2
qt_idlem:       db "quiet: a USB controller no brick drives is idle (its part of the chip may switch off)", 10
qt_idlem_n      equ $ - qt_idlem
qt_apm:         db "quiet: ", 0
qt_hwpm:        db "quiet: the CPU picks its own speed", 10
qt_hwpm_n       equ $ - qt_hwpm
qt_wmm:         db "quiet: the screen can wait while memory sleeps (watermarks)", 10
qt_wmm_n        equ $ - qt_wmm
qt_pmdm:        db "quiet: the screen asks for the memory speed it needs, where it asked for the fastest", 10
qt_pmdm_n       equ $ - qt_pmdm
qt_psrm:        db "quiet: the panel shows its own copy of a still picture (self refresh)", 10
qt_psrm_n       equ $ - qt_psrm
qt_dmcm:        db "quiet: the screen's firmware (DMC) runs: the screen may sleep deeper", 10
qt_dmcm_n       equ $ - qt_dmcm
qt_dmcn:        db "/lib/firmware/i915/mtl_dmc.bin", 0
qt_dmcn_n       equ $ - qt_dmcn
%if qt_dmcn_n != 31
%error "qt_dmcn_n must be the firmware name's length with its 0: nothing may stand between"
%endif
qt_pwm:         db "quiet: screen power sections 0x"
qt_pwm_n        equ $ - qt_pwm
qt_apt:         db " other cores put to sleep", 10, 0
qt_cut:         db " power cut (D3cold)", 0
qt_uncut:       db " kept its power: the pad did not change", 0
qt_fwm:         db "quiet: firmware ", 0
qt_fwn:         db " is not the laptop quiet knows: the NVIDIA card keeps its power", 10, 0
qt_padm:        db "quiet: the NVIDIA card's pads are not as that firmware leaves them: it keeps its power", 10
qt_padm_n       equ $ - qt_padm

section .bss
qt_n:   resd 1                  ; the cards put to sleep
qt_aps: resb 1                  ; TICKs since the other cores got INIT, 0 when none or done
qt_app: resd 1                  ; the page they run in
qt_lends: resb 1                ; 1: this code filled that page, so a call in it is heard
qt_wait: resb 1                 ; TICKs until the read-back, 0 once done
qt_gts: resb 1                  ; Intel GTs that took RC6
qt_nv:  resb 1                  ; the NVIDIA power-off step (qt_nvstep), 0 when none
qt_xhci: resb 1                 ; 1 once the xHCI the usb brick drives was seen
qt_nvn: resb 1                  ; TICKs until that step
qt_nvt: resb 1                  ; TICKs left to wait for the link
qt_nvi: resd 1                  ; the NVIDIA card's place in qt_list, plus 1, or 0
qt_rc6w: resd 1                 ; TICKs until the RC6 counter is read again
qt_rc6a: resd 1                 ; the counter when RC6 was turned on
qt_mmio: resq 1                 ; the Intel card's registers, through PHYS
qt_ptry: resb 1                 ; the panel in the dark: 0 on, 1 asleep, 2 no power (LIGHT n = 2)
qt_poff: resb 1                 ; the panel is off now: 0 no, 1 asleep, 2 without power
qt_pk:  resb 10                 ; what the panel was told about the link (qt_pka)
        alignb 4
qt_pdc: resd 1                  ; the screen's sleep states, while qt_pgo and qt_pon work
qt_ppc: resd 1                  ; the panel power control, before its power was cut
qt_pagain: resd 1               ; bit 0: this way back has cut the power a second time
qt_plink: resd 1                ; the panel's last word on its link
        alignb 8
qt_list: resq QT_MAX            ; each: vendor and device; bus * 32 + slot, function, capability
qt_line: resb 128               ; a line it says
%ifdef TEST
qt_fake: resd 2                 ; a made-up backlight: full, now
%endif
        alignb 4096
qt_pdpt: resq 512               ; the page table that shows a register's GiB at QT_IO
section .text
