; slots: how many files one program may open, and how many programs and threads can
; run at once. It opens /dev/null until open says no and prints "fds: N"; then it
; starts threads that wait in pause,
; until clone says no, prints "slots: N" with N the threads it got, then ends them all
; with exit_group. Brix OS has LX_PROCS slots for programs and threads; the shell and
; the desk take a few. Threads share memory, so the count is the slots alone; forked
; copies would run out of memory first.
; Build: nasm -f elf64 slots.asm -o slots.o && ld slots.o -o slots
MAXK    equ 1024
STK     equ 256                         ; a thread's stack: it only makes system calls
FLAGS   equ 0x50F00                     ; CLONE_VM FS FILES SIGHAND THREAD SYSVSEM

default rel
section .text
global _start
_start:
        xor ebx, ebx                    ; first the fds: open /dev/null until EMFILE
.fd:    mov eax, 2
        lea rdi, [null]
        xor esi, esi
        syscall
        test eax, eax
        js .fds
        inc ebx
        jmp .fd
.fds:   lea rdi, [fmsg + 5]             ; "fds: N"
        mov eax, ebx
        call dec
        mov byte [rdi], 10
        inc rdi
        lea rsi, [fmsg]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        xor ebx, ebx                    ; the threads so far
.more:  cmp ebx, MAXK
        jae .full
        mov eax, 56                     ; clone(FLAGS, its stack, 0, 0, 0)
        mov edi, FLAGS
        lea rsi, [stacks + STK]
        mov ecx, ebx
        shl ecx, 8                      ; STK = 256
        add rsi, rcx
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test eax, eax
        js .full                        ; no slot left
        jz .wait
        inc ebx
        jmp .more
.wait:  mov eax, 34                     ; a thread: pause until exit_group ends it.
        syscall                         ; Before 0.0.249 Brix OS had no pause, so the
        jmp .wait                       ; threads spun and the first one starved

.full:  lea rdi, [msg + 7]              ; "slots: " then the count
        mov eax, ebx
        call dec
        mov byte [rdi], 10
        inc rdi
        lea rsi, [msg]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 231                    ; exit_group: every thread ends
        xor edi, edi
        syscall

dec:    mov ecx, 10                     ; eax in decimal at rdi; rdi moves past it
        lea rsi, [num + 16]
.d:     xor edx, edx
        div ecx
        add dl, '0'
        dec rsi
        mov [rsi], dl
        test eax, eax
        jnz .d
.c:     lea rdx, [num + 16]
        cmp rsi, rdx
        jae .r
        mov al, [rsi]
        mov [rdi], al
        inc rsi
        inc rdi
        jmp .c
.r:     ret

section .data
msg:    db "slots: "
        times 16 db 0
fmsg:   db "fds: "
        times 16 db 0
null:   db "/dev/null", 0

section .bss
num:    resb 16
stacks: resb MAXK * STK
