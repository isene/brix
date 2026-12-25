; stat: what the system knows about each file named, as Linux's stat. -c FORMAT (or
; --format=FORMAT, or --printf=FORMAT without the newline) prints only the parts asked for:
; %n name, %s size, %b blocks, %F kind, %a mode in octal, %A mode as rwx, %i inode, %h links,
; %Y %X %Z the time of change (Brix OS keeps one time; 0 for a built-in file), %% a percent sign. -L and -t are taken and dropped.
; Build: nasm -f elf64 stat.asm -o stat.o && ld stat.o -o stat
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        xor r14d, r14d                  ; the exit status
        dec rbx
        jz usage
.arg:   mov rsi, [rbp]
        add rbp, 8
        cmp byte [rsi], '-'
        jne .file
        cmp byte [rsi + 1], 0
        je .file
        mov rax, '--format'
        cmp [rsi], rax
        jne .pf
        cmp byte [rsi + 8], '='
        jne usage
        lea rax, [rsi + 9]
        mov [fmt], rax
        mov byte [fnl], 1
        jmp .next
.pf:    mov rax, '--printf'
        cmp [rsi], rax
        jne .c
        cmp byte [rsi + 8], '='
        jne usage
        lea rax, [rsi + 9]
        mov [fmt], rax
        mov byte [fnl], 0
        jmp .next
.c:     cmp word [rsi], '-c'
        jne .flags
        lea rax, [rsi + 2]              ; -cFORMAT, or -c FORMAT
        cmp byte [rax], 0
        jne .cset
        dec rbx
        jz usage
        mov rax, [rbp]
        add rbp, 8
.cset:  mov [fmt], rax
        mov byte [fnl], 1
        jmp .next
.flags: inc rsi                         ; -L, -t: nothing to change here
.fl:    lodsb
        test al, al
        jz .next
        cmp al, 'L'
        je .fl
        cmp al, 't'
        je .fl
        jmp usage
.file:  mov [name], rsi
        mov byte [any], 1
        call one
        or r14d, eax
.next:  dec rbx
        jnz .arg
        cmp byte [any], 0
        je usage
        call flush
        mov eax, 60
        mov edi, r14d
        syscall

; one: print what stat says about [name]. eax = 0, or 1 when it is not there.
one:    mov eax, 4                      ; stat(name, st)
        mov rdi, [name]
        lea rsi, [st]
        syscall
        test eax, eax
        js .no
        mov rsi, [fmt]
        test rsi, rsi
        jnz .f
        lea rsi, [deflt]
.f:     call format
        cmp qword [fmt], 0
        je .ok
        cmp byte [fnl], 0
        je .ok
        mov al, 10
        call putc
.ok:    xor eax, eax
        ret
.no:    call flush
        lea rsi, [m_no]                 ; "stat: cannot stat 'NAME': No such file or directory"
        call err
        mov rsi, [name]
        call err
        lea rsi, [m_no2]
        call err
        mov eax, 1
        ret

; format: the text at rsi, with each %X put in.
format: lodsb
        test al, al
        jz .end
        cmp al, '%'
        je .pc
        cmp al, '\'
        jne .put
        cmp qword [fmt], 0              ; \n and \t in a format of its own
        je .put
        lodsb
        test al, al
        jz .end
        mov dl, al
        mov al, 10
        cmp dl, 'n'
        je .put
        mov al, 9
        cmp dl, 't'
        je .put
        mov al, dl
.put:   call putc
        jmp format
.pc:    lodsb
        test al, al
        jz .end
        push rsi
        call part
        pop rsi
        jmp format
.end:   ret

; part: one %X, X in al.
part:   cmp al, 'n'
        jne .s
        mov rsi, [name]
        jmp puts
.s:     cmp al, 's'
        jne .b
        mov rax, [st + 48]
        jmp putn
.b:     cmp al, 'b'
        jne .i
        mov rax, [st + 64]
        jmp putn
.i:     cmp al, 'i'
        jne .h
        mov rax, [st + 8]
        jmp putn
.h:     cmp al, 'h'
        jne .t
        mov rax, [st + 16]
        jmp putn
.t:     cmp al, 'Y'                     ; the system keeps one time for all three
        je .time
        cmp al, 'X'
        je .time
        cmp al, 'Z'
        je .time
        cmp al, 'o'
        jne .a
        mov rax, [st + 56]
        jmp putn
.time:  mov rax, [st + 88]
        jmp putn
.a:     cmp al, 'a'
        jne .A
        mov eax, [st + 24]              ; the mode in octal
        and eax, 0o7777
        xor ecx, ecx
.oct:   mov edx, eax
        and edx, 7
        add edx, '0'
        push rdx
        inc ecx
        shr eax, 3
        jnz .oct
.op:    pop rax
        push rcx
        call putc
        pop rcx
        dec ecx
        jnz .op
        ret
.A:     cmp al, 'A'
        jne .F
        mov al, '-'                     ; the kind letter, then rwx three times
        mov edx, [st + 24]
        and edx, 0xF000
        cmp edx, 0x4000
        jne .A1
        mov al, 'd'
.A1:    cmp edx, 0x1000
        jne .A2
        mov al, 'p'
.A2:    cmp edx, 0xC000
        jne .A3
        mov al, 's'
.A3:    cmp edx, 0x2000
        jne .A4
        mov al, 'c'
.A4:    call putc
        mov ecx, 8
.bit:   mov edx, [st + 24]
        bt edx, ecx
        mov al, '-'
        jnc .bp
        mov eax, ecx                    ; r, w, x by the place in each three
        xor edx, edx
        push rcx
        mov ecx, 3
        div ecx
        pop rcx
        lea rax, [rwx]
        mov al, [rax + rdx]
.bp:    push rcx
        call putc
        pop rcx
        dec ecx
        jns .bit
        ret
.F:     cmp al, 'F'
        jne .pct
        mov eax, [st + 24]
        and eax, 0xF000
        lea rsi, [k_dir]
        cmp eax, 0x4000
        je puts
        lea rsi, [k_fifo]
        cmp eax, 0x1000
        je puts
        lea rsi, [k_sock]
        cmp eax, 0xC000
        je puts
        lea rsi, [k_char]
        cmp eax, 0x2000
        je puts
        lea rsi, [k_empty]
        cmp qword [st + 48], 0
        je puts
        lea rsi, [k_file]
        jmp puts
.pct:   cmp al, '%'
        je putc
        push rax                        ; an unknown %X: as it is
        mov al, '%'
        call putc
        pop rax
        jmp putc

putn:   lea rdi, [num + 24]             ; rax as a decimal number
        mov ecx, 10
.d:     xor edx, edx
        div rcx
        add dl, '0'
        dec rdi
        mov [rdi], dl
        test rax, rax
        jnz .d
        mov rsi, rdi
        mov byte [num + 24], 0
puts:   lodsb                           ; the text at rsi, to the end
        test al, al
        jz .e
        push rsi
        call putc
        pop rsi
        jmp puts
.e:     ret

putc:   mov edx, [outn]                 ; one byte into the output buffer
        lea rdi, [out]
        mov [rdi + rdx], al
        inc edx
        mov [outn], edx
        cmp edx, 4096
        jb .r
        call flush
.r:     ret

flush:  mov edx, [outn]                 ; rsi is kept: format calls putc with its place in rsi
        test edx, edx
        jz .r
        push rsi
        mov eax, 1
        mov edi, 1
        lea rsi, [out]
        syscall
        mov dword [outn], 0
        pop rsi
.r:     ret

err:    xor edx, edx                    ; the text at rsi to stderr
.l:     cmp byte [rsi + rdx], 0
        je .w
        inc edx
        jmp .l
.w:     mov eax, 1
        mov edi, 2
        syscall
        ret

usage:  call flush
        lea rsi, [m_use]
        call err
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
deflt:   db "  File: %n", 10, "  Size: %s", 9, "Blocks: %b", 9, "IO Block: %o", 9, "%F", 10
         db "Inode: %i", 9, "Links: %h", 10, "Access: (%a/%A)", 10, 0
rwx:     db "xwr"
k_dir:   db "directory", 0
k_fifo:  db "fifo", 0
k_sock:  db "socket", 0
k_char:  db "character special file", 0
k_empty: db "regular empty file", 0
k_file:  db "regular file", 0
m_no:    db "stat: cannot stat '", 0
m_no2:   db "': No such file or directory", 10, 0
m_use:   db "usage: stat [-c FORMAT] FILE...", 10, 0

section .bss
name:   resq 1
fmt:    resq 1
outn:   resd 1
fnl:    resb 1
any:    resb 1
        alignb 8
st:     resb 144
num:    resb 32
out:    resb 4096
