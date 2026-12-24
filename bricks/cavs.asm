; cavs: the sound chip in Intel's Arrow Lake laptops (8086:7728, which Intel calls cAVS),
; built from what Linux's SOF driver does (Intel, BSD-3-Clause). The chip is a computer of
; its own, a DSP, and is silent until firmware runs on it. At START this brick finds the
; chip and leaves it asleep (D3hot, see quiet). When the linux brick has read the files
; (NETS) it wakes the chip, hands it the firmware from the boot disk through one of the
; chip's own DMA streams, and waits on the TICKs until the firmware says it is ready. Then
; it starts the wires (SoundWire) to the laptop's four amplifiers (Cirrus CS35L56) and
; loads those with the file tools/ampfile makes: their firmware, their tuning and what
; the factory measured on each speaker, so they never drive a speaker too hard. They keep
; that until the laptop is off. Then it says ROOM, as the sound brick does, and the chip
; sleeps until a SOUND comes. SOUND wakes it, builds the path from memory to the speakers,
; and 2 s after the last sample the chip sleeps again. Asleep, a TICK is one compare.
CV_IO    equ 0xFFFF838000000000 ; where the chip's registers show (PML4 slot 263)
CV_FWMAX equ 0x180000           ; room for the firmware
CV_ST    equ 0x80 + 10 * 0x20   ; the first stream out: ten streams in come before it
CV_WAIT  equ 300                ; TICKs to wait for the firmware (3 s)
CV_RING  equ 0x20000            ; the samples the chip reads, 8 bytes each: 341 ms, around and around
CV_AHEAD equ 0x10000            ; how far ahead of the chip they are written: 171 ms,
CV_LEAST equ 10 * 48 * 8        ; and 10 ms at least
CV_IDLE  equ 200                ; TICKs of silence before the chip sleeps (2 s)
CV_VOL   equ 0x03750000         ; how loud at first: 0.027 of all (30 on a cubic scale of 100)

; BAR 0: the HD Audio side
CV_GCTL  equ 0x008              ; bit 0: out of reset
CV_INTC  equ 0x020              ; which interrupts are on
CV_SPBE  equ 0x704              ; streams that stop where CV_SPB says, a bit each
CV_SPB   equ 0x708 + 10 * 8     ; how far the first stream out may read
CV_PPC   equ 0x804              ; bit 30: the DSP is on; bit n: stream n belongs to it
; BAR 4: the DSP side
CV_SUB   equ 0x1000             ; the DSP's power: bit 16 asks, bit 24 answers
CV_PWR   equ 0x1D18             ; the power of its parts: bit 0 asks for the cores' part,
CV_PWRS  equ 0x1D1C             ; and bit 0 here answers
CV_TDR   equ 0x73200            ; a message from the DSP: bit 31 = there is one,
CV_TDA   equ 0x73204            ; bit 31 cleared = it is read,
CV_TDDY  equ 0x73300            ; and its second word
CV_IDR   equ 0x73210            ; a message to the DSP: bit 31 sends it,
CV_IDDY  equ 0x73380            ; and its second word,
CV_BOX   equ 0x188000           ; and its other words
CV_IDA   equ 0x73214            ; bit 31 = it is read, a 1 written clears that
CV_FSR   equ 0x163200           ; what the DSP's first core does now; 5 = in the firmware
CV_ERR   equ 0x163204           ; and its last error
CV_CORE  equ 0x178D04           ; the first core: bit 0 asks for power, bit 8 answers,
                                ; bits 24 and 25 say who owns it (2: this side)

; The wires, in BAR 4 too: Intel's part around them, and a part by Cadence for each wire
CV_SHIM  equ 0x38000            ; +4: power, +0xC: the beat they share
CV_WIRE  equ 0x30000            ; wire 0's own registers; the next ones every 0x10000
CV_WIRES equ 1100b              ; the wires to the amplifiers: 2 and 3
CV_GATE  equ 0x24000            ; the DSP's gates to the wires, 4 bytes each
CV_ALL   equ 15                 ; the device number that all on a wire listen to

; The amplifiers' registers
CA_ID    equ 0x0000000          ; 0x35A56
CA_MBOX  equ 0x0011020          ; a command to the firmware; 0 again when it is taken
CA_BOOT  equ 0x28021E0          ; how far the firmware is: 2 and up = it runs
CA_VER   equ 0x2800010          ; its version
CA_PM    equ 0x2804308          ; 1 = the firmware is shut down
CA_PROT  equ 0x34000D8          ; bit 0: the chip still has only what it was born with
CA_STOP  equ 0x02000005         ; the commands: shut down,
CA_START equ 0x02000007         ; start again,
CA_AWAKE equ 0x02000003         ; never sleep by yourself,
CA_REDO  equ 0x0B000003         ; take the speakers' measures,
CA_PLAY  equ 0x0B000001         ; play,
CA_PAUSE equ 0x0B000002         ; and stop playing
CA_MUTE  equ 0x3400024          ; 1 = silent

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
cavs_hears equ bit(START) | bit(TICK) | bit(NETS) | bit(SOUND) | bit(VOLUME)
cavs_sends equ bit(TEXT) | bit(ROOM)
cavs_lines equ 0
cavs:   mov eax, [rdi]
        cmp eax, TICK
        je cv_tick
        cmp eax, SOUND
        je cv_take
        cmp eax, VOLUME
        je cv_loud
        cmp eax, NETS
        je cv_go
        cmp eax, START
        je cv_start
.r:     ret

; cv_loud: a VOLUME message. A path that is there already (states 8 and 9) changes while it
; plays; else the next path starts with it.
cv_loud:
        mov eax, [rdi + 8]
        mov [cv_vol], eax
        mov ecx, [cv_state]
        sub cl, 8
        cmp cl, 1
        ja cavs.r
        push r13
        mov r13, [cv_bar4]
        lea rsi, [cv_louder]
        call cv_ipc
        pop r13
        jnc cavs.r
        lea rsi, [cv_nolou]     ; the message and its answer are in cv_num
        jmp cv_say

; cv_start: find the chip. Started again, or swapped in, while Brix OS runs: the files are
; read long ago, so go on at once.
cv_start:
        push rbx
        push r12
        xor ebx, ebx            ; the slot on bus 0
.slot:  xor r12d, r12d          ; the function * 256, as pci takes it
.fn:    mov ecx, r12d
        call pci
        cmp eax, 0x77288086     ; Intel, Arrow Lake
        je .found
        add r12d, 0x100
        cmp r12d, 0x800
        jb .fn
        inc ebx
        cmp ebx, 32
        jb .slot
        jmp .r
.found: mov [cv_slot], ebx
        mov [cv_fn], r12d
        mov byte [cv_have], 1
        mov dword [cv_vol], CV_VOL
        cmp byte [booted], 0
        je .r
        call cv_go
.r:     pop r12
        pop rbx
        ret

; cv_go: wake the chip and start the firmware. The rest comes with the TICKs.
cv_go:
        cmp byte [cv_have], 0
        je cavs.r
        cmp byte [cv_state], 0
        jne cavs.r              ; under way
        push rbx
        push r12
        push r13
        mov ebx, [cv_slot]
        call cv_fware
        lea rsi, [cv_nofw]
        jc .say
        xor esi, esi            ; awake (D0), then 10 ms to wake up
        call cv_power
        mov ecx, 10
        call cv_ms
        mov ecx, 4
        call cv_pci
        or eax, 6               ; it answers at its registers and reaches memory itself
        out dx, ax
        mov ecx, 0x44
        call cv_pci
        and eax, ~7             ; its traffic has no class of its own, as Linux sets it
        out dx, eax
        call cv_map
        mov ecx, 0x48
        call cv_pci
        and eax, ~0x40          ; its clocks stay on while it is reset
        out dx, eax
        and dword [r12 + CV_GCTL], ~1
        lea rdi, [r12 + CV_GCTL]
        mov esi, 1
        call cv_clear
        lea rsi, [cv_nores]
        jc .off
        mov ecx, 1
        call cv_ms
        or dword [r12 + CV_GCTL], 1
        mov esi, 1
        call cv_set
        lea rsi, [cv_nores]
        jc .off
        mov ecx, 1
        call cv_ms
        mov ecx, 0x48
        call cv_pci
        or eax, 0x40
        out dx, eax
        mov dword [r12 + CV_INTC], 0            ; this brick looks, on the TICKs
        or dword [r12 + CV_PPC], 1 << 30
        or dword [r13 + CV_SUB], 1 << 16        ; power for the DSP
        mov ecx, 1              ; its answer wavers at first
        call cv_ms
        lea rdi, [r13 + CV_SUB]
        mov esi, 1 << 24
        call cv_set
        lea rsi, [cv_nopow]
        jc .off
        or dword [r13 + CV_PWR], 1 | 1 << 9     ; and for its cores and the wires
        mov ecx, 1
        call cv_ms
        lea rdi, [r13 + CV_PWRS]
        mov esi, 1
        call cv_set
        lea rsi, [cv_nopow]
        jc .off
        mov ecx, [cv_fwlen]
        lea rax, [cv_fw]
        mov r8d, 0x40           ; the format the ROM reads
        call cv_stream
        lea rsi, [cv_nostr]
        jc .off
        mov ecx, [cv_fwlen]
        mov [r12 + CV_SPB], ecx
        or dword [r12 + CV_SPBE], 1 << 10
        mov dword [r13 + CV_IDR], 0x81004000    ; take new firmware, from stream tag 1
        mov eax, [r13 + CV_CORE]
        and eax, ~(3 << 24)
        or eax, 2 << 24
        mov [r13 + CV_CORE], eax
        or dword [r13 + CV_CORE], 1             ; the first core starts in its ROM
        mov ecx, 1
        call cv_ms
        lea rdi, [r13 + CV_CORE]
        mov esi, 1 << 8
        call cv_set
        lea rsi, [cv_nocor]
        jc .off
        lea rdi, [r13 + CV_IDA]
        mov esi, 1 << 31
        call cv_set             ; the ROM has read the message
        lea rsi, [cv_norom]
        jc .off
        mov dword [r13 + CV_IDA], 1 << 31
        or dword [r12 + CV_ST], 2               ; the firmware flows
        mov byte [cv_state], 1
        mov dword [cv_left], CV_WAIT
        mov eax, 10
        call tick_want
        jmp .r
.off:   call cv_regs
        call cv_say
        call cv_sleep
        call cv_back
        jmp .r
.say:   call cv_say
        call cv_back
.r:     pop r13
        pop r12
        pop rbx
        ret

; cv_take: a SOUND message: n bytes of samples at a. It waits in a row until the chip has
; room. The first one wakes the chip.
cv_take:
        cmp byte [cv_have], 0
        je cavs.r
        cmp byte [cv_dead], 0
        jne .no
        mov eax, [cv_qn]
        add eax, [cv_qr]
        and eax, SD_BUFS - 1
        lea rdx, [cv_row]
        mov ecx, [rdi + 8]
        mov [rdx + rax * 8], ecx        ; where
        mov ecx, [rdi + 4]
        mov [rdx + rax * 8 + 4], ecx    ; how many bytes
        inc dword [cv_qn]
        jmp cv_go
.no:    mov edi, ROOM                   ; the chip does not play: give it back
        mov esi, 1
        jmp send

; cv_back: the chip failed: give back all that waits, and try no more
cv_back:
        mov esi, [cv_qn]
        test esi, esi
        jz cavs.r
        mov dword [cv_qn], 0
        mov byte [cv_dead], 1
        mov edi, ROOM
        jmp send

; cv_tick: one step a TICK, by cv_state. Each step ends at .next (go on with the next
; state), .stay (the same again, until cv_left runs out), .end (it failed: print rsi, then
; sleep) or .sleep.
cv_tick:
        cmp byte [cv_state], 0
        je cavs.r
        mov eax, 10
        call tick_want
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov ebx, [cv_slot]
        mov r12, [cv_bar0]
        mov r13, [cv_bar4]
        movzx eax, byte [cv_state]
        lea rdx, [cv_steps]
        jmp [rdx + rax * 8 - 8]
.next:  inc byte [cv_state]
        mov dword [cv_left], CV_WAIT
        jmp .r
.stay:  dec dword [cv_left]
        jnz .r
        lea rdx, [cv_lates]             ; what did not come in time
        movzx eax, byte [cv_state]
        mov rsi, [rdx + rax * 8 - 8]
.bad:   call cv_regs
.end:   call cv_say
        call cv_sleep
        call cv_back
        jmp .r
.sleep: call cv_sleep
        cmp dword [cv_qn], 0            ; more came while it stopped
        je .r
        call cv_go
.r:     pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; 1: the firmware is on its way
cv_fwin:
        mov eax, [r13 + CV_FSR]
        and eax, 0xFFFFFF
        cmp eax, 5
        jne cv_tick.stay
        and dword [r12 + CV_ST], ~2     ; all of it is there
        jmp cv_tick.next

; 2: it runs, and says so with a message. Then the wires start.
cv_fwup:
        mov eax, [r13 + CV_TDR]
        test eax, eax
        jns cv_tick.stay
        mov [cv_msg], eax
        mov dword [r13 + CV_TDR], 1 << 31       ; read
        and dword [r13 + CV_TDA], 0x7FFFFFFF
        lea rsi, [cv_other]
        mov eax, [cv_msg]
        and eax, 0x5FFF0000
        cmp eax, 0x1B080000                     ; FW_READY
        jne cv_tick.bad
        call cv_wires
        lea rsi, [cv_nowire]
        jc cv_tick.bad
        jmp cv_tick.next

; 3: look for the amplifiers until all four are there and their firmware runs
cv_find:
        call cv_look
        mov eax, [cv_amp]               ; a byte each: the wire it is on
        mov [cv_num], eax
        lea edx, [rax - 0x01010101]     ; a zero byte among them? (the wires are 2 and 3)
        test edx, 0x80808080
        jnz cv_tick.stay
        mov ebp, 3
.a:     mov edi, CA_BOOT
        call ca_read
        jc cv_tick.stay
        lea edx, [rax - 2]
        cmp edx, 0xFFFF - 2
        jae cv_tick.stay
        mov edi, CA_VER
        call ca_read
        jc cv_tick.stay
        lea rdx, [cv_num]
        mov [rdx + rbp * 4], eax
        dec ebp
        jns .a
        cmp byte [cv_loaded], 0
        jne .new
        mov ebp, 3                      ; does one of them have only its first firmware?
.p:     mov edi, CA_PROT
        call ca_read
        jc cv_tick.stay
        test eax, 1
        jnz .load
        dec ebp
        jns .p
        mov byte [cv_state], 5          ; all have theirs since an earlier start
        jmp cv_tick.next
.load:  lea rdi, [cv_ampname]
        mov ecx, cv_ampname_n
        call cv_file
        lea rsi, [cv_noamp]
        jc cv_tick.end
        cmp dword [rax], 'AMP1'
        jne cv_tick.end
        mov ecx, [rax + 4]
        mov [cv_ver], ecx
        add rax, 8
        mov [cv_at], rax
        mov dword [cv_done], 0
        mov ebp, 3                      ; their firmware stops, so its memory can change
.s:     mov edi, CA_PM
        call ca_read
        cmp eax, 1                      ; stopped at an earlier try
        je .sn
        mov eax, CA_STOP
        call ca_tell
        jc cv_tick.stay
        mov ecx, 2
        call cv_ms
        mov edi, CA_PM
        call ca_read
        cmp eax, 1
        jne cv_tick.stay
.sn:    dec ebp
        jns .s
        jmp cv_tick.next
.new:   mov ecx, [cv_ver]
        lea rsi, [cv_old]               ; the firmware it was born with still runs
        mov ebp, 3
.v:     lea rdx, [cv_num]
        cmp [rdx + rbp * 4], ecx
        jne cv_tick.end
        dec ebp
        jns .v
        mov byte [cv_state], 4
        jmp cv_tick.next

; 4: load them, a piece a TICK, so the rest of Brix OS goes on meanwhile. After the last
; piece they start again, and leave the wire for a moment: back to step 3.
cv_load:
        mov ebp, 2                      ; about 5 ms
.p:     call cv_piece
        lea rsi, [cv_nowrite]
        jc cv_tick.bad
        jz .all
        dec ebp
        jnz .p
        mov dword [cv_left], CV_WAIT
        jmp cv_tick.stay
.all:   mov ebp, 3
.s:     xor eax, eax
        mov edi, CA_BOOT
        call ca_write
        mov eax, CA_START
        mov edi, CA_MBOX
        call ca_write
        dec ebp
        jns .s
        mov dword [cv_amp], 0
        mov byte [cv_loaded], 1
        mov ecx, 5
        call cv_ms
        mov byte [cv_state], 2
        jmp cv_tick.next

; 5: the new firmware runs: the speakers' measures
cv_tune:
        call cv_piece
        lea rsi, [cv_nowrite]
        jc cv_tick.bad
        jnz cv_tune
        mov ebp, 3
.a:     mov edi, CA_PROT                ; they have their firmware: for the next start
        call ca_read
        jc cv_tick.bad
        and eax, ~1
        mov edi, CA_PROT
        call ca_write
        mov eax, CA_REDO
        call ca_tell
        jc cv_tick.stay
        dec ebp
        jns .a
        jmp cv_tick.next

; 6: ready
cv_up:  mov ebp, 3
.a:     mov eax, CA_AWAKE
        call ca_tell
        jc cv_tick.stay
        dec ebp
        jns .a
        cmp byte [cv_said], 0
        jne .go
        mov byte [cv_said], 1
        lea rsi, [cv_ready]
        call cv_say
        mov edi, ROOM                   ; there is a sound card
        mov esi, SD_BUFS
        call send
.go:    cmp dword [cv_qn], 0
        je cv_tick.sleep
        jmp cv_tick.next

; 7: something plays. The path: the chip reads the ring of samples with the stream that
; brought its firmware; a copier, the volume, a filter that keeps the deepest tones from
; the small speakers, and a copier that gives both wires both channels.
cv_path:
        lea rdi, [cv_ring]
        mov ecx, CV_RING / 8
        xor eax, eax
        cld
        rep stosq
        mov [cv_pos], eax
        mov [cv_put], eax
        mov [cv_lead], eax
        mov [cv_qo], eax
        mov [cv_hush], eax
        and dword [r12 + CV_SPBE], ~(1 << 10)   ; no end: around and around
        lea rax, [cv_ring]
        mov ecx, CV_RING
        mov r8d, 0x41                   ; 48 kHz, 32 bits, 2 channels
        call cv_stream
        lea rsi, [cv_nostr]
        jc cv_tick.bad
        xor ebp, ebp
.w:     bt dword [cv_mask], ebp
        jnc .wn
        mov r14d, ebp
        shl r14, 16
        lea r14, [r13 + r14 + CV_WIRE]
        mov eax, ebp                    ; the DSP's gate to the wire's third port
        shl eax, 4
        add eax, 7
        mov dword [r13 + rax * 4 + CV_GATE], 1 << 16 | 3        ; two channels
        shl eax, 8
        or eax, 1 << 4                  ; channels 0 to 1 of that gate
        imul edx, ebp, 0x60
        mov [r13 + rdx + CV_SHIM + 0x26], ax
        mov dword [r14 + 0x230], 0      ; out
        mov dword [r14 + 0x1120], 1 << 24 | 3 << 8 | 2
        mov dword [r14 + 0x218], 23 << 8        ; 24 bits a sample,
        mov dword [r14 + 0x220], 199            ; every 200 bits of the wire: 48 kHz,
        mov dword [r14 + 0x224], 1              ; from bit 1 on,
        mov dword [r14 + 0x228], 0x33           ; in column 3,
        mov dword [r14 + 0x21C], 3              ; both channels
.wn:    inc ebp
        cmp ebp, 4
        jb .w
        lea rsi, [cv_build]
        call cv_ipc
        lea rsi, [cv_norun]
        jc cv_tick.end

; The amplifiers' first port listens in the same way, in the second set of settings. The
; wires use the first set now.
        mov ebp, 3
.a:     lea rbx, [cv_ports]
.p:     movzx edx, word [rbx]
        mov al, [rbx + 2]
        add rbx, 3
        call ca_one
        lea rsi, [cv_deaf]
        jc cv_tick.bad
        lea rdx, [cv_ports_end]
        cmp rbx, rdx
        jb .p
        dec ebp
        jns .a
        jmp cv_tick.next

; 8: when the ports are ready, the amplifiers play, both wires change to the second set
; on the same beat, and the DSP runs.
cv_open:
        mov ebp, 3
.a:     call ca_on
        mov r8d, r10d
        shl r8d, 24
        or r8d, 2 << 28 | 0x104 << 8
        mov ecx, 1
        lea rsi, [cv_zero]
        call cv_talk
        jc cv_tick.stay
        test byte [cv_in], 3
        jnz cv_tick.stay
        dec ebp
        jns .a
        mov ebp, 3
.p:     xor eax, eax
        mov edi, CA_MUTE
        call ca_write
        mov eax, CA_PLAY
        mov edi, CA_MBOX
        call ca_write
        jc cv_tick.stay
        dec ebp
        jns .p
        lea r15, [r13 + CV_SHIM]
        or dword [r15 + 0xC], CV_WIRES << 16
        mov eax, 1 << 31 | 3 << 28 | CV_ALL << 24 | 0x70 << 8 | 9
        mov [r13 + CV_WIRE + 0x20080], eax
        mov [r13 + CV_WIRE + 0x30080], eax
        or dword [r15 + 0xC], 1 << 24
        lea rdi, [r15 + 0xC]
        mov esi, 1 << 24
        call cv_clear
        lea rsi, [cv_nowire]
        jc cv_tick.bad
        lea rsi, [cv_run]
        call cv_ipc
        lea rsi, [cv_norun]
        jc cv_tick.end
        or dword [r12 + CV_ST], 2               ; the samples flow
        jmp cv_tick.next

; 9: it plays. Look how far the chip has read, make what it has read silent, so it finds
; silence if no more comes, and write what waits.
cv_play:
        mov eax, [r12 + CV_ST + 4]
        and eax, CV_RING - 8
        mov ecx, eax
        mov edi, [cv_pos]
        mov [cv_pos], eax
        sub ecx, edi
        and ecx, CV_RING - 1            ; bytes read since the last look
        sub [cv_lead], ecx
        shr ecx, 3
        lea rbx, [cv_ring]
        jz .old
.z:     mov qword [rbx + rdi], 0
        add edi, 8
        and edi, CV_RING - 1
        dec ecx
        jnz .z
.old:   cmp dword [cv_lead], CV_LEAST
        jge .more
        mov eax, [cv_pos]               ; it ran out, or starts: go on 20 ms ahead of it
        add eax, 2 * CV_LEAST
        and eax, CV_RING - 1
        mov [cv_put], eax
        mov dword [cv_lead], 2 * CV_LEAST
.more:  inc dword [cv_hush]
        cmp dword [cv_hush], CV_IDLE
        jae .stop
        xor ebp, ebp                    ; buffers used up
.b:     cmp dword [cv_qn], 0
        je .back
        mov edx, CV_AHEAD
        sub edx, [cv_lead]
        jbe .back
        mov dword [cv_hush], 0
        mov eax, [cv_qr]
        lea rsi, [cv_row]
        mov ecx, [rsi + rax * 8 + 4]
        mov esi, [rsi + rax * 8]
        mov eax, [cv_qo]
        sub ecx, eax
        add rsi, rax
        mov rax, PHYS
        add rsi, rax
        shr ecx, 2                      ; samples left in this buffer,
        shr edx, 3                      ; that there is room for,
        cmp ecx, edx
        cmova ecx, edx
        mov edi, [cv_put]
        mov edx, CV_RING
        sub edx, edi
        shr edx, 3                      ; and to the ring's end
        cmp ecx, edx
        cmova ecx, edx
        lea eax, [ecx * 4]
        add [cv_qo], eax
        lea eax, [ecx * 8]
        add [cv_lead], eax
        add eax, edi
        and eax, CV_RING - 1
        mov [cv_put], eax
        add rdi, rbx
        test ecx, ecx
        jz .next
        cld
.s:     lodsd                           ; 16 bits each, left and right
        mov edx, eax
        shl eax, 16
        stosd
        mov eax, edx
        and eax, 0xFFFF0000
        stosd
        dec ecx
        jnz .s
.next:  mov eax, [cv_qr]
        lea rsi, [cv_row]
        mov ecx, [rsi + rax * 8 + 4]
        sub ecx, [cv_qo]
        cmp ecx, 4
        jge .b
        mov dword [cv_qo], 0
        inc eax
        and eax, SD_BUFS - 1
        mov [cv_qr], eax
        dec dword [cv_qn]
        inc ebp
        jmp .b
.back:  test ebp, ebp
        jz .r
        mov edi, ROOM
        mov esi, ebp
        call send
.r:     jmp cv_tick.r
.stop:
        mov ebp, 3
.q:     mov eax, CA_PAUSE
        call ca_tell
        dec ebp
        jns .q
        mov dword [cv_left], 5
        inc byte [cv_state]
        jmp cv_tick.r

; 10: the amplifiers have 50 ms to end softly
cv_down:
        dec dword [cv_left]
        jnz cv_tick.r
        jmp cv_tick.sleep

cv_steps:       dq cv_fwin, cv_fwup, cv_find, cv_load, cv_tune, cv_up, cv_path, cv_open, cv_play
                dq cv_down
cv_lates:       dq cv_quiet, cv_quiet, cv_few, cv_nowrite, cv_deaf, cv_deaf, cv_deaf, cv_deaf

; cv_ipc: give the firmware the messages from rsi on, each once it has said yes to the one
; before: the two words, how many bytes more, those bytes. 0 ends. CF if it says no, with
; the message and its answer in cv_num. Changes all but rbx rbp r12 to r15.
cv_ipc: mov eax, [rsi]
        test eax, eax                   ; CF = 0
        jz .r
        mov [cv_num], eax
        mov edx, [rsi + 4]
        mov [cv_num + 4], edx
        mov dword [cv_num + 8], -1
        mov dword [cv_num + 12], 0
        mov ecx, [rsi + 8]
        add rsi, 12
        mov r8d, eax
        lea rdi, [r13 + CV_BOX]
        cld
        shr ecx, 2
        jz .send
.w:     lodsd
        mov [rdi], eax
        add rdi, 4
        dec ecx
        jnz .w
        mov eax, [cv_vol]
        cmp r8d, 0x40000007             ; the volume starts where it was left,
        jne .set
        mov [r13 + CV_BOX + 44], eax
.set:   cmp r8d, 0x44000007             ; or changes
        jne .send
        mov [r13 + CV_BOX + 4], eax
.send:  mov [r13 + CV_IDDY], edx
        or r8d, 1 << 31
        mov [r13 + CV_IDR], r8d
        mov ecx, 20000                  ; about 20 ms; it takes 1
.a:     mov eax, [r13 + CV_TDR]
        test eax, eax
        js .got
        in al, 0x80
        dec ecx
        jnz .a
.no:    stc
.r:     ret
.got:   mov dword [r13 + CV_TDR], 1 << 31
        and dword [r13 + CV_TDA], 0x7FFFFFFF
        bt eax, 29                      ; an answer? else it is news
        jnc .a
        mov dword [r13 + CV_IDA], 1 << 31
        mov [cv_num + 8], eax
        test eax, 0xFFFFFF
        jnz .no
        jmp cv_ipc

; ca_one: the byte al to the register edx, below 0x8000, of amplifier ebp. CF if it does
; not answer.
ca_one: push rax
        call ca_on
        pop rax
        mov r8d, r10d
        shl r8d, 24
        shl edx, 8
        or r8d, edx
        or r8d, 3 << 28
        jmp cv_one

; cv_wires: power for the wires and a first reset of all that is on them. CF if one of
; them does not start. Every wait for a wire is short. Changes all but rbx r12 r13.
cv_wires:
        lea r15, [r13 + CV_SHIM]
        mov eax, [r15 + 0xC]
        and eax, ~0x7FFF
        or eax, 38400 / 4 - 1 | 0x8000  ; they share a beat, 4 a ms of a 38.4 MHz clock
        mov [r15 + 0xC], eax
        or dword [r15 + 4], CV_WIRES
        xor ebp, ebp
.p:     bt dword [cv_mask], ebp
        jnc .pn
        mov esi, 0x100
        mov ecx, ebp
        shl esi, cl
        lea rdi, [r15 + 4]
        call cv_set
        jc .r
.pn:    inc ebp
        cmp ebp, 4
        jb .p
        lea rdi, [r15 + 0xC]
        mov esi, 0x8000
        call cv_clear
        jc .r
        and dword [r15 + 4], ~(7 << 27) ; the clock from the crystal
        xor ebp, ebp
.w:     bt dword [cv_mask], ebp
        jnc .wn
        call cv_wire
        jc .r
.wn:    inc ebp
        cmp ebp, 4
        jb .w
        mov dword [cv_amp], 0
        mov byte [cv_loaded], 0
        clc
.r:     ret

; cv_wire: start wire ebp. First its two pins go from Intel's part to Cadence's, a step
; at a time; then the clock (4.8 MHz), the frame (50 rows, 4 columns) and a bus reset.
cv_wire:
        mov r14d, ebp
        shl r14, 16
        lea r14, [r13 + r14 + CV_WIRE]
        imul edx, ebp, 0x60
        add rdx, r15
        lea rsi, [cv_pins]
        mov r8d, 8
.pin:   movzx eax, byte [rsi]
        mov [rdx + 0x6C], ax
        inc rsi
        mov ecx, 12
.us:    in al, 0x80
        dec ecx
        jnz .us
        dec r8d
        jnz .pin
        mov ax, [rdx + 0x6E]
        and eax, ~0x18
        or eax, 8 | 2 | 1               ; when the pins change, against the clock
        mov [rdx + 0x6E], ax
        or dword [r14 + 4], 0x40        ; Cadence's part starts over
        call .go
        jc .r
        lea rdi, [r14 + 4]
        mov esi, 0x40
        call cv_clear
        jc .r
        mov ecx, ebp
        mov eax, 1 << 16
        shl eax, cl
        or [r15 + 0xC], eax             ; it starts on the shared beat
        mov eax, [r14 + 0x30]
        mov al, 3
        mov [r14 + 0x30], eax
        mov eax, [r14 + 0x38]
        mov al, 3
        mov [r14 + 0x38], eax
        mov dword [r14 + 0x14], 1 << 3 | 1
        mov dword [r14 + 0x20], 12
        mov dword [r14 + 0x28], 12
        mov eax, [r14 + 4]
        or eax, 0x80                    ; no commands wait
        mov [r14 + 4], eax
        mov eax, [r14 + 4]
        and eax, ~1
        or eax, 2                       ; commands are taken
        mov [r14 + 4], eax
        mov eax, [r14]
        and eax, ~(0x40 | 0x20 | 8 | 7)
        or eax, 0x80
        mov [r14], eax
        mov dword [r14 + 0x18], 1
        or dword [r15 + 0xC], 1 << 24
        call .done
        jc .r
        or dword [r14 + 4], 0x10        ; the bus reset
.go:    mov dword [r14 + 0x18], 1       ; the settings above count from here
.done:  lea rdi, [r14 + 0x18]
        mov esi, 1
        jmp cv_clear
.r:     ret

; cv_look: give a number to each new device on the wires. All start as number 0 and
; answer together; the bus lets one win. An amplifier's own number is 0 to 3, and it
; becomes device 1 to 4; cv_amp notes its wire.
cv_look:
        mov dword [cv_key], -1
        xor ebp, ebp
.w:     bt dword [cv_mask], ebp
        jnc .n
        mov r14d, ebp
        shl r14, 16
        lea r14, [r13 + r14 + CV_WIRE]
        mov r15d, 4
.d:     mov r8d, 2 << 28 | 0x50 << 8    ; read who it is, 6 bytes
        mov ecx, 6
        lea rsi, [cv_zero]
        call cv_talk
        jc .n
        movzx eax, byte [cv_in]
        and eax, 15
        mov r9d, 11                     ; not an amplifier of ours: out of the way
        cmp dword [cv_in + 1], 0x5635FA01
        jne .num
        cmp eax, 4
        jae .num
        lea r9d, [rax + 1]
        lea rdx, [cv_amp]
        mov [rdx + rax], bpl
.num:   mov r10d, r9d
        mov r8d, 3 << 28 | 0x46 << 8    ; its number from now on
        mov al, r10b
        call cv_one
        jc .n
        shl r10d, 24
        lea r8d, [r10 + (3 << 28 | 0x4D << 8)]
        mov al, 1                       ; the bus clock: made from 19.2 MHz,
        call cv_one
        lea r8d, [r10 + (3 << 28 | 0x62 << 8)]
        mov al, 3                       ; a fourth of it, in both sets of settings
        call cv_one
        lea r8d, [r10 + (3 << 28 | 0x72 << 8)]
        mov al, 3
        call cv_one
        dec r15d
        jnz .d
.n:     inc ebp
        cmp ebp, 4
        jb .w
        ret

; cv_one: write the byte al with the command r8d on the wire r14
cv_one: mov [cv_out], al
        lea rsi, [cv_out]
        mov ecx, 1

; cv_talk: ecx (1 to 8) commands on the wire r14, for registers in a row. r8d = the first
; command: 2 (read) or 3 (write) << 28, the device << 24, the register << 8. rsi = the
; bytes to write. Bytes read come in cv_in. CF if a command got no yes. Changes rax rcx
; rdx rsi rdi r8 r9.
cv_talk:
        mov edx, 64
.old:   test dword [r14 + 0x7C], 0x3F   ; an answer nobody waits for any more
        jz .send
        mov eax, [r14 + 0x80]
        dec edx
        jnz .old
.send:  mov r9d, ecx
        lea rdi, [r14 + 0x80]
        cld
.s:     lodsb
        movzx eax, al
        or eax, r8d
        mov [rdi], eax
        add rdi, 4
        add r8d, 0x100
        dec ecx
        jnz .s
        mov ecx, 5000                   ; a command takes 20 us
.w:     mov edx, [r14 + 0x7C]
        and edx, 0x3F
        cmp edx, r9d
        jae .got
        in al, 0x80
        dec ecx
        jnz .w
        stc
        ret
.got:   lea rsi, [r14 + 0x80]
        lea rdi, [cv_in]
        mov edx, 1
.a:     mov eax, [rsi]
        add rsi, 4
        xor eax, 2                      ; yes is bit 0, no is bit 1
        and edx, eax
        bt eax, 1
        sbb ecx, ecx
        and edx, ecx
        shr eax, 8
        stosb
        dec r9d
        jnz .a
        cmp edx, 1                      ; CF unless every one said yes
        ret

; ca_at: point device r10d on the wire r14 at its register edi: the low 15 bits go in
; each command, the rest in two registers of the device. r8d = the register's place in a
; command. CF if it does not answer. Keeps rdi r10; changes the rest of cv_talk's.
ca_at:  push rdi
        lea eax, [rdi + 0x8000]
        mov r8d, eax
        and r8d, 0x7FFF
        or r8d, 0x8000
        shl r8d, 8
        mov ecx, r10d
        shl ecx, 24
        or r8d, ecx
        shr eax, 15
        mov edx, r14d                   ; the wires lie 0x10000 apart
        and edx, 0xF0000
        shl edx, 12
        or ecx, eax
        xor ecx, edx
        cmp ecx, [cv_key]               ; the same page as last time
        je .r
        mov [cv_key], ecx
        push r8
        xchg al, ah                     ; the pages: bits 23 to 30, then 15 to 22
        mov [cv_out], ax
        mov r8d, r10d
        shl r8d, 24
        or r8d, 3 << 28 | 0x48 << 8
        lea rsi, [cv_out]
        mov ecx, 2
        call cv_talk
        pop r8
        jnc .r
        mov dword [cv_key], -1
.r:     pop rdi
        ret

; ca_on: the wire and the device number of amplifier ebp: r14 and r10d
ca_on:  lea rax, [cv_amp]
        movzx r14d, byte [rax + rbp]
        shl r14, 16
        lea r14, [r13 + r14 + CV_WIRE]
        lea r10d, [rbp + 1]
        ret

; ca_read: eax = the register edi of amplifier ebp. CF if it does not answer.
ca_read:
        call ca_on
        call ca_at
        jc .r
        or r8d, 2 << 28
        mov ecx, 4
        lea rsi, [cv_zero]
        call cv_talk
        mov eax, [cv_in]
.r:     ret

; ca_write: eax to the register edi of amplifier ebp. CF if it does not answer.
ca_write:
        mov [cv_word], eax
        call ca_on
        lea rsi, [cv_word]
        mov ecx, 4

; ca_put: ecx bytes from rsi to the registers from edi on, of device r10d on the wire
; r14. CF if it does not answer. Keeps rbp r10 r11 r14.
ca_put: push rbx
        push r12
        push r15
        mov rbx, rsi
        mov r12d, ecx
.n:     test r12d, r12d                 ; CF = 0
        jz .r
        call ca_at
        jc .r
        or r8d, 3 << 28
        mov r15d, 8
        cmp r12d, r15d
        cmovb r15d, r12d
        mov eax, edi
        not eax
        and eax, 0x7FFF
        inc eax                         ; what is left of this page
        cmp eax, r15d
        cmovb r15d, eax
        mov ecx, r15d
        mov rsi, rbx
        push rdi
        call cv_talk
        pop rdi
        jc .r
        add rbx, r15
        add edi, r15d
        sub r12d, r15d
        jmp .n
.r:     pop r15
        pop r12
        pop rbx
        ret

; ca_tell: the command eax to the firmware of amplifier ebp, and wait until it is taken,
; 5 ms at most. CF if it is not.
ca_tell:
        mov edi, CA_MBOX
        call ca_write
        jc .r
        push rbx
        mov ebx, 20
.w:     mov edi, CA_MBOX
        call ca_read
        jc .e
        test eax, eax
        jz .e
        mov ecx, 250
.us:    in al, 0x80
        dec ecx
        jnz .us
        dec ebx
        jnz .w
        stc
.e:     pop rbx
.r:     ret

; cv_piece: write the next 64 bytes of the amplifiers' file (see tools/ampfile). ZF if
; there are no more: the end of what goes in while their firmware is stopped, or the end
; of the file once it runs again. CF if an amplifier does not take it. Keeps rbp.
cv_piece:
        mov rdx, [cv_at]
        mov eax, [rdx]                  ; who
        test eax, eax
        jz .r
        mov ecx, eax
        shr ecx, 8
        cmp cl, [cv_loaded]
        je .go
        xor eax, eax                    ; ZF, CF = 0
        ret
.go:    push rbp
        push r15
        mov r11d, [cv_done]
        mov r15d, [rdx + 8]
        sub r15d, r11d
        mov ecx, 64
        cmp r15d, ecx
        cmova r15d, ecx
        cmp al, 15
        jne .amp
        mov r10d, CV_ALL                ; the same for all four: once on each wire
        xor ebp, ebp
.w:     bt dword [cv_mask], ebp
        jnc .wn
        mov r14d, ebp
        shl r14, 16
        lea r14, [r13 + r14 + CV_WIRE]
        call .put
        jc .e
.wn:    inc ebp
        cmp ebp, 4
        jb .w
        jmp .ok
.amp:   movzx eax, al
        bsf ebp, eax
        call ca_on
        call .put
        jc .e
.ok:    mov rdx, [cv_at]
        add r11d, r15d
        cmp r11d, [rdx + 8]
        jb .more
        lea rdx, [rdx + r11 + 12]
        mov [cv_at], rdx
        xor r11d, r11d
.more:  mov [cv_done], r11d
        or eax, 1                       ; not the end, CF = 0
.e:     pop r15
        pop rbp
.r:     ret
.put:   mov rdx, [cv_at]
        mov edi, [rdx + 4]
        add edi, r11d
        lea rsi, [rdx + r11 + 12]
        mov ecx, r15d
        jmp ca_put

; cv_fware: find the firmware and copy it, without the header for the driver that comes
; first, to where the chip reads it. CF if it is not there or not one.
cv_fware:
        lea rdi, [cv_fwname]
        mov ecx, cv_fwname_n
        call cv_file
        jc .no
        mov rsi, rax
        mov rcx, rdx
        cmp rcx, 4096
        jb .no
        cmp dword [rsi], '$AE1'
        jne .no
        mov eax, [rsi + 4]      ; the header's length
        sub rcx, rax
        jbe .no
        cmp rcx, CV_FWMAX
        ja .no
        test ecx, 0xFF          ; the two halves start on 128 bytes
        jnz .no
        add rsi, rax
        mov [cv_fwlen], ecx
        lea rdi, [cv_fw]
        rep movsb
        clc
        ret
.no:    stc
        ret

; cv_file: find the file named rdi (ecx bytes with the 0) among those from the boot disk:
; rax = its bytes, rdx = how many. CF if it is not there. Changes rcx rsi rdi r8 r9.
cv_file:
        mov r8, rdi
        mov r9d, ecx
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
        add rax, rdx
        mov rdx, [rdx + 8]
        clc
        ret
.no:    stc
        ret

; cv_stream: make the first stream out ready to read ecx bytes from rax on, in two halves,
; since the chip wants two pieces at least. r8d = the format. CF if it does not reset.
cv_stream:
        mov r9, rax
        mov r10d, ecx
        or dword [r12 + CV_PPC], 1 << 10        ; the DSP gets the stream, no plug does
        and dword [r12 + CV_ST], ~0x1E
        or dword [r12 + CV_ST], 1
        lea rdi, [r12 + CV_ST]
        mov esi, 1
        call cv_set
        jc .r
        and dword [r12 + CV_ST], ~1
        mov esi, 1
        call cv_clear
        jc .r
        mov byte [r12 + CV_ST + 3], 0x1C        ; old news of the stream, cleared
        mov [r12 + CV_ST + 8], r10d
        mov rax, r9
        call phys
        mov ecx, r10d
        shr ecx, 1
        lea rdx, [cv_list]
        mov [rdx], rax
        mov [rdx + 8], rcx
        add rax, rcx
        mov [rdx + 16], rax
        mov [rdx + 24], rcx
        mov [r12 + CV_ST + 0x12], r8w
        mov word [r12 + CV_ST + 0x0C], 1        ; the last piece
        mov rax, rdx
        call phys
        mov [r12 + CV_ST + 0x18], eax
        shr rax, 32
        mov [r12 + CV_ST + 0x1C], eax
        mov eax, [r12 + CV_ST]
        and eax, 0x000FFFFF                     ; the top byte is the news, left alone
        or eax, 1 << 20                         ; stream tag 1
        mov [r12 + CV_ST], eax
        clc
.r:     ret

; cv_map: show the chip's two sets of registers, each in a GiB of its own, uncached.
; r12 = BAR 0's, r13 = BAR 4's. Changes rax rcx rdx rdi rsi.
cv_map:
        lea rax, [cv_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 263 * 8], rax
        mov ecx, 0x10
        call cv_bar
        lea rdx, [cv_pdpt]
        mov rcx, rax
        and rcx, -0x40000000
        or rcx, 0x9B
        mov [rdx], rcx
        and eax, 0x3FFFFFFF
        mov r12, CV_IO
        add r12, rax
        mov ecx, 0x20
        call cv_bar
        lea rdx, [cv_pdpt]
        mov rcx, rax
        and rcx, -0x40000000
        or rcx, 0x9B
        mov [rdx + 8], rcx
        and eax, 0x3FFFFFFF
        mov r13, CV_IO + 0x40000000
        add r13, rax
        mov [cv_bar0], r12
        mov [cv_bar4], r13
        mov rax, cr3            ; started again: the CPU may remember the old pages
        mov cr3, rax
        ret

; cv_bar: rax = the 64-bit address in the setting ecx. Changes rcx rdx rsi.
cv_bar: mov esi, ecx
        add ecx, 4
        call cv_pci
        mov edi, eax
        mov ecx, esi
        call cv_pci
        and eax, -16
        shl rdi, 32
        or rax, rdi
        ret

; cv_pci: pci for this chip: ecx = which setting
cv_pci: or ecx, [cv_fn]
        jmp pci

; cv_power: the chip's sleep: esi = 0 (awake) or 3 (D3hot)
cv_power:
        mov ecx, 0x54
        call cv_pci
        and eax, ~3
        or eax, esi
        out dx, ax
        ret

; cv_sleep: stop the wires, the stream and the DSP, then D3hot.
cv_sleep:
        cmp byte [cv_state], 2          ; the wires start in step 2
        mov byte [cv_state], 0
        jb .dsp
        lea rdx, [r13 + CV_SHIM]
        xor ecx, ecx
.w:     bt dword [cv_mask], ecx
        jnc .wn
        imul eax, ecx, 0x60
        or word [rdx + rax + 0x6C], 0x24        ; Intel's part has the pins again
        and word [rdx + rax + 0x6C], ~1
.wn:    inc ecx
        cmp ecx, 4
        jb .w
        and dword [rdx + 4], ~CV_WIRES
.dsp:
        and dword [r12 + CV_ST], ~2
        and dword [r13 + CV_CORE], ~1
        mov ecx, 1
        call cv_ms
        lea rdi, [r13 + CV_CORE]
        mov esi, 1 << 8
        call cv_clear
        and dword [r13 + CV_SUB], ~(1 << 16)
        mov ecx, 1
        call cv_ms
        lea rdi, [r13 + CV_SUB]
        mov esi, 1 << 24
        call cv_clear
        and dword [r12 + CV_PPC], ~(1 << 30 | 1 << 10)
        and dword [r12 + CV_GCTL], ~1
        mov esi, 3
        jmp cv_power

; cv_set, cv_clear: wait up to 50 ms until the bit esi of the register rdi is set, or
; clear. CF if it never is. Changes rax rcx.
cv_set: mov ecx, 50000
.w:     test [rdi], esi         ; CF = 0
        jnz .r
        in al, 0x80             ; about a microsecond
        dec ecx
        jnz .w
        stc
.r:     ret
cv_clear:
        mov ecx, 50000
.w:     test [rdi], esi
        jz .r
        in al, 0x80
        dec ecx
        jnz .w
        stc
.r:     ret

; cv_ms: wait about ecx ms. Changes rax rcx.
cv_ms:  imul ecx, ecx, 1000
.w:     in al, 0x80
        dec ecx
        jnz .w
        ret

; cv_regs: for cv_say: what the DSP does (CV_FSR), its last error and message, and cv_amp.
; Keeps all but rax.
cv_regs:
        mov eax, [r13 + CV_FSR]
        mov [cv_num], eax
        mov eax, [r13 + CV_ERR]
        mov [cv_num + 4], eax
        mov eax, [cv_msg]
        mov [cv_num + 8], eax
        mov eax, [cv_amp]
        mov [cv_num + 12], eax
        ret

; cv_say: print the text rsi, and if it ends in a colon the four numbers in cv_num.
cv_say: lea rdi, [cv_line]
        cld
.c:     lodsb
        test al, al
        jz .n
        stosb
        jmp .c
.n:     cmp byte [rdi - 1], ':'
        jne .end
        lea rsi, [cv_num]
        mov r9d, 4
.num:   lodsd
        mov r8d, eax
        mov al, ' '
        stosb
        mov ecx, 8
.d:     rol r8d, 4
        mov eax, r8d
        and eax, 15
        cmp eax, 10
        jb .dig
        add eax, 'a' - '0' - 10
.dig:   add eax, '0'
        stosb
        dec ecx
        jnz .d
        dec r9d
        jnz .num
.end:   mov al, 10
        stosb
        lea rsi, [cv_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

cv_mask:        dd CV_WIRES
cv_pins:        db 0x20, 0x60, 0x68, 0x78, 0x68, 0x60, 0x61, 0x41
cv_zero:        dq 0
cv_ampname:     db "/lib/firmware/slopos/amps", 0
cv_ampname_n    equ $ - cv_ampname
cv_fwname:      db "/lib/firmware/intel/sof-ipc4/arl/sof-arl.ri", 0
cv_fwname_n     equ $ - cv_fwname
cv_nofw:        db "cavs: no firmware for the sound chip on the boot disk, so it sleeps", 0
cv_nores:       db "cavs: the sound chip does not reset:", 0
cv_nopow:       db "cavs: the sound chip's DSP gets no power:", 0
cv_nolou:       db "cavs: the sound chip did not take the volume:", 0
cv_nostr:       db "cavs: the sound chip's stream does not reset:", 0
cv_nocor:       db "cavs: the DSP's core does not start:", 0
cv_norom:       db "cavs: the DSP's ROM does not answer:", 0
cv_quiet:       db "cavs: no word from the sound chip's firmware:", 0
cv_other:       db "cavs: the sound chip's firmware said something else first:", 0
cv_nowire:      db "cavs: the wires to the amplifiers do not start:", 0
cv_few:         db "cavs: not all four amplifiers answer:", 0
cv_noamp:       db "cavs: no file for the amplifiers on the boot disk, so there is no sound", 0
cv_nowrite:     db "cavs: an amplifier does not take its firmware:", 0
cv_old:         db "cavs: an amplifier did not start its new firmware:", 0
cv_deaf:        db "cavs: an amplifier does not take a command:", 0
cv_norun:       db "cavs: the sound chip's firmware says no to a message:", 0
cv_ready:       db "cavs: the sound chip and its four amplifiers are ready", 0

; The amplifiers' first port: register and value
cv_ports:       dw 0x102
                db 0x20
                dw 0x103
                db 23                   ; 24 bits a sample
                dw 0x132
                db 199
                dw 0x133
                db 0
                dw 0x134
                db 1
                dw 0x135
                db 0
                dw 0x136
                db 0x33
                dw 0x137
                db 0
                dw 0x130
                db 3                    ; both channels
                dw 0x105
                db 3                    ; make them ready
cv_ports_end:

; The messages that build the path, as Linux sends them for the same speakers
%macro CV_FMT 1                         ; samples: 48 kHz in 32 bits, %1 of them used, stereo
                dd 48000, 32, 0xFFFFFF10, 1, 0, %1 << 8 | 2 | (%1 == 32) << 16
%endmacro
%macro CV_MOD 2                         ; a module: cycles a ms, pages; 1 ms in and out
                dd %1, 384, 384, %2
                CV_FMT 32
%endmacro
                align 4
cv_build:       dd 0x11000013, 0, 0     ; a pipeline, 19 pages
                dd 0x40000005, 0x15, 84 ; copier 0: from the stream with tag 1
                CV_MOD 0x18F4, 1
                CV_FMT 32
                dd 0, 0, 0x600, 1, 0
                dd 0x40000007, 0x10, 64 ; the volume: all channels, 20 ms to change
                CV_MOD 0x27C7, 0
                dd -1, 0, 2, 0, 200000, 0
                dd 0x40000012, 0x0A, 40 ; the filter,
                CV_MOD 0x2C5D, 0
                dd 0x44000012, 0x30000058, 88   ; and its numbers
                dd 0x58, 2, 1, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0
                dd 0xC12C82BD, 0x7ED0B52E, 0x1FC7CC0C, 0xC07067E9, 0x1FC7CC0C, 0, 0x7FB4
                dd 0x40010005, 0x1A, 104        ; copier 1: to the gates 0x27 and 0x37
                CV_MOD 0x18F4, 1
                CV_FMT 24
                dd 0, 0x1050, 0x600, 6, 0, 2, 0x1037, 3, 0x1027, 3
                dd 0x45000005, 0x00007, 0       ; one after the other
                dd 0x45000007, 0x00012, 0
                dd 0x45000012, 0x10005, 0
                dd 0
cv_louder:      dd 0x44000007, 0x30000018, 24   ; another volume, for all channels: cv_ipc puts
                dd -1, 0, 2, 0, 200000, 0       ; it in, 20 ms to change
                dd 0
cv_run:         dd 0x13000003, 0, 0     ; the pipeline: ready,
                dd 0x13000004, 0, 0     ; run
                dd 0

section .bss
                alignb 4096
cv_pdpt:        resq 512        ; the page table that shows the chip's registers
cv_fw:          resb CV_FWMAX   ; the firmware, as the chip reads it
                alignb 128
cv_ring:        resb CV_RING    ; the samples, as the chip reads them
cv_list:        resq 4          ; a stream's two pieces: where, and how long
cv_bar0:        resq 1          ; where the registers show
cv_bar4:        resq 1
cv_at:          resq 1          ; the amplifiers' file: the next piece,
cv_done:        resd 1          ; and how much of it is written
cv_ver:         resd 1          ; the firmware version it brings
cv_amp:         resd 1          ; a byte for each amplifier: the wire it is on, 0 = none
cv_key:         resd 1          ; which device and page the last command went to
cv_num:         resd 4          ; numbers to print
cv_word:        resd 1
cv_in:          resq 1          ; the last bytes read on a wire
cv_out:         resd 1          ; bytes to write
cv_fwlen:       resd 1
cv_slot:        resd 1          ; the chip's slot on bus 0,
cv_fn:          resd 1          ; and its function * 256, as pci takes it
cv_left:        resd 1          ; TICKs left to wait
cv_msg:         resd 1          ; the last message from the DSP
cv_row:         resq SD_BUFS    ; the buffers SOUND lent: dd where, dd bytes
cv_qr:          resd 1          ; the first of them,
cv_qn:          resd 1          ; how many wait,
cv_qo:          resd 1          ; and how much of the first is used
cv_pos:         resd 1          ; where the chip reads in cv_ring,
cv_put:         resd 1          ; where the next sample goes,
cv_lead:        resd 1          ; and how many bytes that is ahead
cv_hush:        resd 1          ; TICKs since the last sample came
cv_vol:         resd 1          ; how loud, of 0x7FFFFFFF
cv_dead:        resb 1          ; 1: it failed while something played
cv_said:        resb 1          ; 1: ROOM is sent
cv_have:        resb 1          ; 1: there is a chip
cv_state:       resb 1          ; 0 asleep, else the step: cv_steps
cv_loaded:      resb 1          ; 1: the amplifiers have just got new firmware
cv_line:        resb 256        ; a line to print
section .text
