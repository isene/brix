; serial: TEXT out and KEYs in over the first serial port (COM1).
COM1    equ 0x3F8

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
serial_hears equ bit(START) | bit(TEXT) | bit(IRQ)
serial_sends equ bit(KEY)
serial_lines equ bit(4)
serial:                         ; rdi = the message
        mov eax, [rdi]
        cmp eax, TEXT
        je .text
        cmp eax, IRQ
        je .irq
        cmp eax, START
        jne .done
        mov edx, COM1 + 1
        xor eax, eax
        out dx, al              ; no interrupts while we set it up
        mov edx, COM1 + 3
        mov al, 0x80
        out dx, al              ; the speed divisor comes next
        mov edx, COM1
        mov al, 1
        out dx, al              ; 115200 baud
        mov edx, COM1 + 1
        xor eax, eax
        out dx, al
        mov edx, COM1 + 3
        mov al, 3
        out dx, al              ; 8 bits, no parity, one stop bit
        mov edx, COM1 + 2
        mov al, 7
        out dx, al              ; buffer on and emptied
        mov edx, COM1 + 4
        mov al, 0x0B
        out dx, al              ; ready, and OUT2 so the interrupt reaches the 8259
        mov edx, COM1 + 1
        mov al, 1
        out dx, al              ; interrupt when a byte arrives
        mov edi, 4
        jmp irq_on
.irq:   cmp dword [rdi + 4], 4
        jne .done
.rx:    mov edx, COM1 + 5
        in al, dx
        cmp al, 0xFF            ; no port there
        je .done
        test al, 1
        jz .done
        mov edx, COM1
        in al, dx
%ifdef TEST
        cmp al, 0x0E            ; test/run.sh breaks this brick with Ctrl-N
        jne .real
        ud2
.real:
%endif
        movzx esi, al
        mov edi, KEY
        call send
        jmp .rx
.text:  mov ecx, [rdi + 4]
        lea rsi, [rdi + 8]
.byte:  lodsb
        cmp al, 10
        jne .put
        mov al, 13              ; a new line is CR LF on the wire
        call .out
        mov al, 10
.put:   call .out
        dec ecx
        jnz .byte
.done:  ret
.out:   mov ah, al              ; al = the byte; wait until the port can take it,
        mov edx, COM1 + 5       ; and drop the byte when a port that is not there
        push rcx                ; never can
        mov ecx, 100000
.wait:  in al, dx
        test al, 0x20
        jnz .take
        dec ecx
        jnz .wait
        pop rcx
        ret
.take:  pop rcx
        mov al, ah
        mov edx, COM1
        out dx, al
        ret
