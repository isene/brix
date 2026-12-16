; sound: an AC97 card (Intel 82801AA), the one QEMU plays through. At START it wakes the
; card and says so with ROOM (n = SD_BUFS: the buffers it may be lent at once). A SOUND
; message lends it a buffer of 16-bit stereo samples at 48 kHz (n = its bytes, a = where
; it is, physical), which joins what the card plays. While the card has buffers, each
; TICK looks how far it got and sends ROOM with how many it has played; the sender may
; fill those again. Silent, it does nothing.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
sound_hears equ bit(START) | bit(TICK) | bit(SOUND) | bit(VOLUME) | bit(KEY)
%else
sound_hears equ bit(START) | bit(TICK) | bit(SOUND) | bit(VOLUME)
%endif
sound_sends equ bit(ROOM)
sound_lines equ 0
sound:  mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh breaks this brick with Ctrl-^
        jne .real
        cmp dword [rdi + 4], 0x1E
        jne .real
        ud2
.real:
%endif
        cmp eax, TICK
        je sd_tick
        cmp eax, SOUND
        je sd_take
        cmp eax, VOLUME
        je sd_loud
        cmp eax, START
        je sd_start
        ret

; sd_loud: a VOLUME message. The mixer takes steps of 1.5 dB down from full, 31 at most,
; and bit 15 for silence.
sd_loud:
        cmp dword [sd_bm], 0
        je .r
        mov esi, [rdi + 8]
        mov eax, 0x8000
        test esi, esi
        jz .set
        xor eax, eax
        mov ecx, 0x7FFFFFFF
.l:     cmp ecx, esi
        jbe .both
        cmp eax, 31
        je .both
        imul rcx, rcx, 27571    ; 1.5 dB less: times 0.8414
        shr rcx, 15
        inc eax
        jmp .l
.both:  mov ah, al              ; left and right
.set:   mov edx, [sd_mix]
        add edx, 2
        out dx, ax
.r:     ret

; sd_tick: if the card has played buffers since the last look, give them back.
sd_tick:
        mov ecx, [sd_q]
        test ecx, ecx
        jz .r                   ; nothing lent: nothing to look at
        mov eax, 10             ; the card plays: look again in 10 ms
        call tick_want
        mov edx, [sd_bm]
        add edx, 0x16
        in ax, dx
        test al, 1              ; DCH: stopped, all played
        jnz .back
        sub edx, 2
        in al, dx               ; CIV: the buffer it plays now
        movzx eax, al
        mov edx, [sd_w]
        sub edx, ecx            ; the first buffer not played yet
        sub eax, edx
        and eax, SD_BUFS - 1    ; those before CIV are played
        jz .r
        mov ecx, eax
.back:  sub [sd_q], ecx
        mov edi, ROOM
        mov esi, ecx
        jmp send
.r:     ret

; sd_take: a SOUND message. The buffer goes in the list the card reads, as the last one
; it may play (LVI).
sd_take:
        cmp dword [sd_bm], 0    ; no such card: another brick's ROOM brought this
        je .r
        mov eax, [sd_w]
        lea rdx, [sd_bdl]
        mov ecx, [rdi + 8]
        mov [rdx + rax * 8], ecx        ; where it is
        mov ecx, [rdi + 4]
        shr ecx, 1                      ; in samples
        mov [rdx + rax * 8 + 4], cx
        mov word [rdx + rax * 8 + 6], 0 ; QEMU then plays silence once it runs out
        mov edx, [sd_bm]
        add edx, 0x15           ; LVI: a stopped card goes on from here
        out dx, al
        inc eax
        and eax, SD_BUFS - 1
        mov [sd_w], eax
        inc dword [sd_q]
        cmp byte [sd_run], 0
        jne .r
        add edx, 0x1B - 0x15
        mov al, 1               ; run
        out dx, al
        mov byte [sd_run], 1
.r:     ret

; sd_start: find the card, wake its codec, turn the volume up, give it the list of
; buffers, and say it is there.
sd_start:
        push rbx
        xor ebx, ebx
.slot:  xor ecx, ecx
        call pci
        cmp eax, 0x24158086     ; Intel (0x8086), 82801AA AC97 (0x2415)
        je .found
        inc ebx
        cmp ebx, 32
        jb .slot
        jmp .out                ; no card: no ROOM, so /dev/dsp says so
.found: mov ecx, 4
        call pci
        or eax, 5               ; it may answer I/O and reach memory itself
        out dx, ax
        mov ecx, 0x10
        call pci
        and eax, 0xFFFC
        mov r9d, eax            ; the mixer
        mov ecx, 0x14
        call pci
        and eax, 0xFFFC
        mov r8d, eax            ; the bus master
        lea edx, [r8 + 0x2C]    ; out of cold reset
        mov eax, 2
        out dx, eax
        lea edx, [r8 + 0x30]
        mov ecx, 1 << 22
.rdy:   in eax, dx
        test eax, 0x100         ; the codec is ready
        jnz .ok
        pause
        dec ecx
        jnz .rdy
        jmp .out
.ok:    mov edx, r9d
        xor eax, eax
        out dx, ax              ; reset the mixer
        add edx, 2
        out dx, ax              ; the main volume: loudest, not muted
        add edx, 0x18 - 2
        mov eax, 0x0808         ; the samples' volume: as they are
        out dx, ax
        lea edx, [r8 + 0x1B]    ; the output's registers start again
        mov al, 2
        out dx, al
        mov ecx, 1 << 20
.rst:   in al, dx
        test al, 2
        jz .list
        pause
        dec ecx
        jnz .rst
        jmp .out
.list:  lea rax, [sd_bdl]
        call phys
        lea edx, [r8 + 0x10]
        out dx, eax             ; where the list is
        mov [sd_bm], r8d
        mov [sd_mix], r9d
        mov edi, ROOM
        mov esi, SD_BUFS
        call send
.out:   pop rbx
        ret

section .bss
                alignb 8
sd_bdl:         resq SD_BUFS    ; the list the card reads: dd where, dw samples, dw flags
sd_bm:          resd 1          ; the card's bus master ports
sd_w:           resd 1          ; the next place in the list
sd_q:           resd 1          ; buffers lent and not given back yet
sd_mix:         resd 1          ; and its mixer's
sd_run:         resb 1          ; the card has been told to run
section .text
