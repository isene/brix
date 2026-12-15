; edge: a test of epoll with EPOLLET, as Go's netpoller uses it, on a pipe. Each
; change is said once: room to write, then data to read, then new data after a read
; that found none, and new data after a read that found some (crossterm reads one
; key, then waits). A set takes more than five fds. It prints "edge: " and one
; letter a check, y when right and n when not. Then come three checks of EPOLLONESHOT,
; as Bun uses it on the terminal: room to write is said once, not again, and again
; after EPOLL_CTL_MOD. Then three of an eventfd that is written and never read, as Bun
; wakes its network thread: each write is said. The right answer is "edge: yyyyyyyyyyyyyy".
; Build: nasm -f elf64 edge.asm -o edge.o && ld edge.o -o edge
default rel
EPOLLIN  equ 1
EPOLLOUT equ 4
EPOLLET  equ 0x80000000
EPOLLONESHOT equ 0x40000000
section .text
global _start
_start:
        lea r15, [msg + 6]              ; where the next letter goes
        mov eax, 293                    ; pipe2(fds, O_NONBLOCK)
        lea rdi, [fds]
        mov esi, 0x800
        syscall
        mov eax, 291                    ; epoll_create1(0)
        xor edi, edi
        syscall
        mov r12d, eax                   ; r12 = the set
        mov dword [ev], EPOLLIN | EPOLLET
        mov edi, [fds]
        call add
        mov dword [ev], EPOLLOUT | EPOLLET
        mov edi, [fds + 4]
        call add
        call ask                        ; room to write: said once
        cmp eax, 1
        jne .w1
        cmp dword [got], EPOLLOUT
.w1:    call put
        call ask                        ; and not again
        test eax, eax
        call put
        call write                      ; data: said once
        call ask
        cmp eax, 1
        jne .w2
        cmp dword [got], EPOLLIN
.w2:    call put
        call ask                        ; and not again, though it was not read
        test eax, eax
        call put
        call read                       ; read it all, then find none (EAGAIN)
        call read
        cmp rax, -11
        call put
        call write                      ; new data: said again
        call ask
        cmp eax, 1
        jne .w3
        cmp dword [got], EPOLLIN
.w3:    call put
        call read                       ; read it, and more comes before the wait
        call write
        call ask
        cmp eax, 1
        jne .w4
        cmp dword [got], EPOLLIN
.w4:    call put
        mov r13d, 8                     ; eight more fds in the set
.more:  mov eax, 32                     ; dup(the read end)
        mov edi, [fds]
        syscall
        mov dword [ev], EPOLLIN
        mov edi, eax
        call add
        test rax, rax
        jnz .full
        dec r13d
        jnz .more
.full:  test rax, rax
        call put
        mov eax, 291                    ; a new set, with the write end in it
        xor edi, edi
        syscall
        mov r12d, eax
        mov dword [ev], EPOLLOUT | EPOLLONESHOT
        mov edi, [fds + 4]
        call add
        call ask                        ; room to write: said once
        cmp eax, 1
        call put
        call ask                        ; and not again
        test eax, eax
        call put
        mov eax, 233                    ; epoll_ctl(set, EPOLL_CTL_MOD, fd, &ev)
        mov edi, r12d
        mov esi, 3
        mov edx, [fds + 4]
        lea r10, [ev]
        syscall
        call ask                        ; asked for anew: said again
        cmp eax, 1
        call put
        mov eax, 291                    ; a new set, with an eventfd in it
        xor edi, edi
        syscall
        mov r12d, eax
        mov eax, 290                    ; eventfd2(0, EFD_NONBLOCK)
        xor edi, edi
        mov esi, 0x800
        syscall
        mov r14d, eax
        mov dword [ev], EPOLLIN | EPOLLET
        mov edi, eax
        call add
        call count                      ; a write: said once
        call ask
        cmp eax, 1
        call put
        call ask                        ; and not again
        test eax, eax
        call put
        call count                      ; the next write is said too, though nobody
        call ask                        ; read the count
        cmp eax, 1
        call put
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

add:    mov edx, edi                    ; epoll_ctl(set, EPOLL_CTL_ADD, edi, &ev)
        mov eax, 233
        mov edi, r12d
        mov esi, 1
        lea r10, [ev]
        syscall
        ret

ask:    mov eax, 232                    ; epoll_wait(set, got, 4, 0): eax = how many
        mov edi, r12d
        lea rsi, [got]
        mov edx, 4
        xor r10d, r10d
        syscall
        ret

write:  mov eax, 1                      ; one byte into the pipe
        mov edi, [fds + 4]
        lea rsi, [msg]
        mov edx, 1
        syscall
        ret

count:  mov eax, 1                      ; add 1 to the eventfd's count
        mov edi, r14d
        lea rsi, [one]
        mov edx, 8
        syscall
        ret

read:   xor eax, eax                    ; read up to 16 bytes from it
        mov edi, [fds]
        lea rsi, [buf]
        mov edx, 16
        syscall
        ret

put:    mov cl, 'y'                     ; the next letter: y when ZF is set
        je .p
        mov cl, 'n'
.p:     mov [r15], cl
        inc r15
        ret

section .data
one:    dq 1
msg:    db "edge: nnnnnnnnnnnnnn", 10

section .bss
fds:    resd 2
ev:     resb 12
got:    resb 48
buf:    resb 16
