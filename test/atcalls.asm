; atcalls: a test of the *at calls with a real folder fd, as Go's os package makes them:
; mkdirat, openat, renameat, faccessat, newfstatat and unlinkat. It prints "atcalls: "
; and one letter a step, y when the call gave what it should and n when not. The right
; answer is "atcalls: yyyyyyyyyyy"; the last is newfstatat with no path.
; Build: nasm -f elf64 atcalls.asm -o atcalls.o && ld atcalls.o -o atcalls
default rel
section .text
global _start
_start:
        lea r15, [msg + 9]              ; where the next letter goes
        mov eax, 258                    ; mkdirat(AT_FDCWD, "/tmp/at", 0755)
        mov edi, -100
        lea rsi, [p_dir]
        mov edx, 0o755
        syscall
        call zero
        mov eax, 2                      ; open("/tmp/at", O_RDONLY | O_DIRECTORY)
        lea rdi, [p_dir]
        mov esi, 0x10000
        syscall
        mov r12d, eax                   ; the folder's fd
        call isfd
        mov eax, 257                    ; openat(folder, "f", O_WRONLY | O_CREAT, 0600)
        mov edi, r12d
        lea rsi, [p_f]
        mov edx, 0x41
        mov r10d, 0o600
        syscall
        mov r13d, eax
        call isfd
        mov eax, 1                      ; one byte in it, then close it
        mov edi, r13d
        lea rsi, [p_f]
        mov edx, 1
        syscall
        mov eax, 3
        mov edi, r13d
        syscall
        mov eax, 258                    ; mkdirat(folder, "d", 0755)
        mov edi, r12d
        lea rsi, [p_d]
        mov edx, 0o755
        syscall
        call zero
        mov eax, 264                    ; renameat(folder, "f", folder, "d/g")
        mov edi, r12d
        lea rsi, [p_f]
        mov edx, r12d
        lea r10, [p_g]
        syscall
        call zero
        mov eax, 269                    ; faccessat(folder, "d/g", F_OK)
        mov edi, r12d
        lea rsi, [p_g]
        xor edx, edx
        syscall
        call zero
        mov eax, 262                    ; newfstatat(folder, "d/g", buf, 0): 1 byte long
        mov edi, r12d
        lea rsi, [p_g]
        lea rdx, [buf]
        xor r10d, r10d
        syscall
        test rax, rax
        jnz .st
        mov rax, [buf + 48]             ; st_size
        dec rax
.st:    call zero
        mov eax, 263                    ; unlinkat(folder, "d/g", 0)
        mov edi, r12d
        lea rsi, [p_g]
        xor edx, edx
        syscall
        call zero
        mov eax, 263                    ; unlinkat(folder, "d", AT_REMOVEDIR)
        mov edi, r12d
        lea rsi, [p_d]
        mov edx, 0x200
        syscall
        call zero
        mov eax, 269                    ; faccessat(folder, "d", F_OK): ENOENT now
        mov edi, r12d
        lea rsi, [p_d]
        xor edx, edx
        syscall
        add eax, 2
        call zero
        mov eax, 262                    ; newfstatat(0, no path, buf, 0): EFAULT
        xor edi, edi
        xor esi, esi
        lea rdx, [buf]
        xor r10d, r10d
        syscall
        add eax, 14
        call zero
        mov byte [r15], 10
        lea rdx, [r15 + 1]
        lea rsi, [msg]
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

zero:   mov cl, 'y'                     ; the next letter: y when rax is 0
        test rax, rax
        jz put
        mov cl, 'n'
put:    mov [r15], cl
        inc r15
        ret

isfd:   mov cl, 'y'                     ; the next letter: y when eax is an fd
        test eax, eax
        jns put
        mov cl, 'n'
        jmp put

p_dir:  db "/tmp/at", 0
p_f:    db "f", 0
p_d:    db "d", 0
p_g:    db "d/g", 0

section .data
msg:    db "atcalls: ", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

section .bss
buf:    resb 144
