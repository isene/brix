; poll: a test of poll() on a /proc file. It opens /proc/uptime, asks poll whether it can
; be read, and prints "POLL" and what poll said (1 when it can be read). Then select and
; pselect6 on an empty pipe: "SEL" and a y for each right answer, "SEL yyyyyy" in all.
; Build: nasm -f elf64 poll.asm -o poll.o && ld poll.o -o poll
default rel
section .text
global _start
_start:
        mov eax, 2                      ; open("/proc/uptime", O_RDONLY)
        lea rdi, [path]
        xor esi, esi
        syscall
        test eax, eax
        js .bad
        mov [pfd], eax
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7                      ; poll(&pfd, 1, 0)
        lea rdi, [pfd]
        mov esi, 1
        xor edx, edx
        syscall
        movzx eax, word [pfd + 6]       ; revents, one digit is enough here
        and eax, 7
        add al, '0'
        mov [msg + 5], al
        mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_len
        syscall
        lea r15, [sel + 4]
        mov eax, 22                     ; pipe(p)
        lea rdi, [p]
        syscall
        mov eax, [p]                    ; its empty end to read, and the one to write
        bts [rs], eax
        mov eax, [p + 4]
        bts [ws], eax
        mov eax, 270                    ; pselect6(64, rs, ws, none, no limit, no mask): 1
        mov edi, 64
        lea rsi, [rs]
        lea rdx, [ws]
        xor r10d, r10d
        xor r8d, r8d
        xor r9d, r9d
        syscall
        cmp eax, 1
        call yes
        cmp qword [rs], 0               ; there is nothing to read,
        call yes
        mov eax, [p + 4]                ; and room to write
        xor ecx, ecx
        bts rcx, rax
        cmp [ws], rcx
        call yes
        mov eax, [p]
        bts [rs], eax
        mov eax, 23                     ; select(64, rs, none, none, 20 ms): 0
        mov edi, 64
        lea rsi, [rs]
        xor edx, edx
        xor r10d, r10d
        lea r8, [tv]
        syscall
        test rax, rax
        call yes
        cmp qword [rs], 0
        call yes
        mov byte [rs + 6], 4            ; fd 50, which is not open: EBADF
        mov eax, 270
        mov edi, 64
        lea rsi, [rs]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        xor r9d, r9d
        syscall
        cmp rax, -9
        call yes
        mov eax, 1
        mov edi, 1
        lea rsi, [sel]
        mov edx, sel_len
        syscall
        xor edi, edi
        jmp .end
.bad:   mov edi, 1
.end:   mov eax, 60
        syscall

yes:    mov byte [r15], 'n'             ; the next letter: y when the flags say equal
        jne .r
        mov byte [r15], 'y'
.r:     inc r15
        ret

section .data
sel:    db "SEL ??????", 10
sel_len equ $ - sel
tv:     dq 0, 20000
path:   db "/proc/uptime", 0
msg:    db "POLL ?", 10
msg_len equ $ - msg

section .bss
pfd:    resd 2
p:      resd 2
rs:     resq 2
ws:     resq 2
