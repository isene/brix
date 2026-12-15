; keyboard: KEYs from the PS/2 keyboard (US layout) and MOUSE moves from the PS/2
; mouse. Both sit on one chip, the i8042.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
keyboard_hears equ bit(START) | bit(IRQ)
keyboard_sends equ bit(KEY) | bit(SCAN) | bit(MOUSE)
keyboard_lines equ bit(1) | bit(12)
keyboard:
        mov eax, [rdi]
        cmp eax, IRQ
        je .irq
        cmp eax, START
        jne .done
        in al, 0x64
        cmp al, 0xFF            ; no chip there
        je .done
        mov cl, 0xA8            ; the mouse port on
        call .cmd
        mov cl, 0x20            ; read the chip's settings
        call .cmd
.full:  in al, 0x64
        test al, 1
        jz .full
        in al, 0x60
        or al, 0x43             ; interrupt on a key and on a mouse byte; translate to
        and al, ~0x30           ; scan code set 1; keyboard and mouse on
        mov ah, al
        mov cl, 0x60            ; write the settings
        call .cmd
        call .ready
        mov al, ah
        out 0x60, al
        mov byte [kb_mlen], 3
        mov al, 0xF3            ; the keyboard: a held key repeats after 250 ms, 30 times
        call .kbd               ; a second (it starts at 500 ms and 11)
        xor eax, eax
        call .kbd
        mov al, 0xF6            ; the mouse: its defaults
        call .aux
        cmp al, 0xFA            ; no answer: no mouse
        jne .flush
        mov al, 0xE8            ; 8 steps a mm; it starts at 4, half the speed
        call .aux
        mov al, 3
        call .aux
        lea rsi, [kb_wheel]
.wh:    lodsb
        test al, al
        jz .id
        call .aux
        jmp .wh
.id:    call .byte              ; 3 or 4: it has a wheel and sends 4 bytes a move
        cmp al, 3
        je .w4
        cmp al, 4
        jne .en
.w4:    mov byte [kb_mlen], 4
.en:    mov al, 0xF4            ; send moves
        call .aux
.flush: in al, 0x64             ; drop anything left from UEFI
        test al, 1
        jz .on
        in al, 0x60
        jmp .flush
.on:    mov edi, 12
        call irq_on
        mov edi, 1
        jmp irq_on
.irq:   mov eax, [rdi + 4]
        cmp eax, 1
        je .read
        cmp eax, 12
        jne .done
.read:  in al, 0x64
        test al, 1
        jz .done
        test al, 0x20           ; a mouse byte
        in al, 0x60
        jnz .mouse
%ifdef TEST
        cmp al, 0x57            ; with F11 it writes into the screen brick's memory,
        jne .f12                ; which the base's wall turns into a page fault
        inc byte [screen_mem]
.f12:   cmp al, 0x44            ; with F10 it writes into the base's code, which is
        jne .f12b               ; read-only
        inc byte [image]
.f12b:  cmp al, 0x58            ; test/run.sh breaks this brick with F12
        jne .key
        ud2
.key:
%endif
        lea r11, [kb_shift]
        call kb_code
        jmp .read
.done:  ret
.mouse: movzx ecx, byte [kb_mn] ; al = its byte number ecx of a move
        test ecx, ecx
        jnz .mb
        test al, 8              ; a move's first byte has bit 3 set; until one comes,
        jz .read                ; the bytes are out of step
.mb:    mov [kb_mp + rcx], al
        inc ecx
        mov [kb_mn], cl
        cmp cl, [kb_mlen]
        jb .read
        mov byte [kb_mn], 0
        call .move
        jmp .read
.move:  movzx esi, byte [kb_mp] ; the buttons, and the signs of x and y
        movzx edx, byte [kb_mp + 1]
        test esi, 0x10
        jz .mx
        sub edx, 256
.mx:    movzx ecx, byte [kb_mp + 2]
        test esi, 0x20
        jz .my
        sub ecx, 256
.my:    neg ecx                 ; the mouse counts y up, the screen down
        mov al, [kb_mp + 3]     ; the wheel: 4 bits, counted toward you
        shl al, 4
        sar al, 4
        neg al
        movsx r8, al
        movsxd rdx, edx
        movsxd rcx, ecx
        and esi, 7
        mov edi, MOUSE
        jmp send
.kbd:   mov ah, al              ; al = a byte for the keyboard; al = its answer (0xFA)
        call .ready
        mov al, ah
        out 0x60, al
        jmp .byte
.aux:   mov ah, al              ; al = a byte for the mouse; al = its answer (0xFA)
        mov cl, 0xD4
        call .cmd
        call .ready
        mov al, ah
        out 0x60, al
.byte:  mov ecx, 1000           ; al = the next byte from the chip, or 0 if none comes
.bw:    in al, 0x64             ; within about 0.1 s. It looks every 0.1 ms and no more
        test al, 1              ; often: on the Dell one look at this port takes long,
        jnz .bgot               ; and 65536 of them held the start up for seconds
        mov edx, 100
.bp:    out 0x80, al            ; port 0x80 takes about a microsecond to answer
        dec edx
        jnz .bp
        dec ecx
        jnz .bw
        xor eax, eax
        ret
.bgot:  in al, 0x60
        ret
.ready: in al, 0x64             ; wait until the chip takes a byte
        test al, 2
        jnz .ready
        ret
.cmd:   call .ready             ; cl = the command
        mov al, cl
        out 0x64, al
        ret

; kb_code: al = a scan code (set 1), from this keyboard or a USB one. Pass it on raw as
; SCAN, for programs that read keys themselves, and as a KEY. r11 = the caller's own
; three bytes: Shift down, Ctrl down, an 0xE0 just came. The USB brick keeps its own,
; since the wall keeps it out of this brick's memory.
kb_code:
        push r11
        push rax
        movzx esi, al
        mov edi, SCAN
        call send
        pop rax
        pop r11
        cmp al, 0xE0
        je .e0
        cmp byte [r11 + 2], 0
        mov byte [r11 + 2], 0
        jne .ret                ; arrows and other extended keys: not yet
        mov ah, al
        and ah, 0x7F
        cmp ah, 0x2A
        je .shift
        cmp ah, 0x36
        je .shift
        cmp ah, 0x1D
        je .ctrl
        cmp al, 58
        jae .ret                ; a release, or a key we do not map
        movzx eax, al
        cmp byte [r11], 0
        je .map
        add eax, 58
.map:   movzx esi, byte [kb_map + rax]
        test esi, esi
        jz .ret
        cmp byte [r11 + 1], 0
        je .send
        and esi, 0x1F           ; Ctrl+letter
.send:  mov edi, KEY
        jmp send
.shift: test al, 0x80
        setz byte [r11]
        ret
.ctrl:  test al, 0x80
        setz byte [r11 + 1]
        ret
.e0:    mov byte [r11 + 2], 1
.ret:   ret

kb_wheel: db 0xF3, 200, 0xF3, 100, 0xF3, 80, 0xF2, 0  ; rates 200, 100, 80 ask for the
                                ; wheel; then its id
kb_map:                         ; scan codes 0 to 57, then the same with Shift
        db 0, 27, "1234567890-=", 8, 9, "qwertyuiop[]", 13, 0
        db "asdfghjkl;'`", 0, "\zxcvbnm,./", 0, "*", 0, " "
        db 0, 27, "!@#$%^&*()_+", 8, 9, "QWERTYUIOP{}", 13, 0
        db 'ASDFGHJKL:"~', 0, "|ZXCVBNM<>?", 0, "*", 0, " "

section .bss
kb_shift:       resb 1          ; kb_code's three bytes for this keyboard
kb_ctrl:        resb 1
kb_e0:          resb 1
kb_mn:          resb 1          ; bytes of the mouse's move so far
kb_mlen:        resb 1          ; bytes a move has: 3, or 4 with a wheel
kb_mp:          resb 4          ; the move
section .text
