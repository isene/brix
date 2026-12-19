; twin: does a second core run a program's code, and bring it back whole? It writes 1 to
; /dev/cores, starts two programs that only count, and looks at every register when they
; are done ("TWINOK", or "TWINBAD"). Then it prints what /dev/cores says ("TWIN 1 1 n":
; on, the second core there, n threads went to it), kills a program that works without
; end ("TWINKILL ok"), and lets a thread spin while the program itself maps and unmaps
; memory ("TWINTHR ok"). At the end it leaves /dev/cores as it found it.
; Build: nasm -f elf64 twin.asm -o twin.o && ld twin.o -o twin
default rel
ROUNDS  equ 300000000
section .text
global _start
_start: mov eax, 2                      ; what /dev/cores was, to leave it so
        lea rdi, [dev]
        xor esi, esi
        syscall
        mov ebx, eax
        xor eax, eax
        mov edi, ebx
        lea rsi, [was]
        mov edx, 1
        syscall
        mov eax, 3
        mov edi, ebx
        syscall
        mov al, '1'
        call cores
        mov eax, 57                     ; fork: the first that counts
        syscall
        test eax, eax
        jz count
        mov eax, 57                     ; and the second
        syscall
        test eax, eax
        jz count
        call reap
        call reap
        mov eax, 2                      ; what /dev/cores says now
        lea rdi, [dev]
        xor esi, esi
        syscall
        mov ebx, eax
        xor eax, eax
        mov edi, ebx
        lea rsi, [buf]
        mov edx, 64
        syscall
        mov r12d, eax
        mov eax, 3
        mov edi, ebx
        syscall
        lea rsi, [twin]
        mov edx, 5
        call say
        lea rsi, [buf]
        mov edx, r12d
        call say

        mov eax, 57                     ; one that works without end, and is killed
        syscall
        test eax, eax
        jz spin
        mov ebx, eax
        mov ecx, ROUNDS / 2             ; this one works too, so the other goes away
.w:     dec ecx
        jnz .w
        mov eax, 62
        mov edi, ebx
        mov esi, 9
        syscall
        call reap
        lea rsi, [kill]
        mov edx, killl
        call say

        mov eax, 56                     ; clone: a thread in this program's memory
        mov edi, 0x10F00                ; VM, FS, FILES, SIGHAND, THREAD
        lea rsi, [stack + 4096]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test eax, eax
        jz thread
        mov r12d, 300
.m:     mov ecx, 2000000                ; work, so the tick cuts both
.mw:    dec ecx
        jnz .mw
        mov eax, 9                      ; mmap 64 KiB, write to it, munmap
        xor edi, edi
        mov esi, 65536
        mov edx, 3
        mov r10d, 0x22
        mov r8d, -1
        xor r9d, r9d
        syscall
        mov rbx, rax
        mov qword [rbx], 1
        mov qword [rbx + 61440], 2
        mov eax, 11
        mov rdi, rbx
        mov esi, 65536
        syscall
        dec r12d
        jnz .m
        mov byte [stop], 1
.j:     mov eax, 35                     ; the thread saw it and went
        lea rdi, [nap]
        xor esi, esi
        syscall
        cmp byte [gone], 1
        jne .j
        lea rsi, [thr]
        mov edx, thrl
        call say
        mov al, [was]
        call cores
        mov eax, 231                    ; exit_group
        xor edi, edi
        syscall

thread: cmp byte [stop], 1
        jne thread
        mov byte [gone], 1
        mov eax, 60
        xor edi, edi
        syscall

spin:   jmp spin

count:  mov rax, 0x1111111111111111     ; every register has its own value, and the
        mov rcx, ROUNDS                 ; counters all go the same way
        mov rdx, 0x3333333333333333
        mov rsi, 0x4444444444444444
        mov rdi, 0x5555555555555555
        mov r8, 0x6666666666666666
        mov r9, 0x7777777777777777
        mov r10, 0x8888888888888888
        mov r11, 0x9999999999999999
        xor ebx, ebx
        xor ebp, ebp
        xor r12d, r12d
        xor r13d, r13d
        xor r14d, r14d
        xor r15d, r15d
        pxor xmm0, xmm0
        pxor xmm15, xmm15
        movq xmm1, [one]
        fldz
.c:     inc rbx
        inc rbp
        inc r12
        inc r13
        inc r14
        inc r15
        paddq xmm0, xmm1
        paddq xmm15, xmm1
        dec rcx
        jnz .c
        fld1                            ; the x87 stack kept its zero under this one
        fsubp
        fistp qword [buf]
        cmp qword [buf], -1
        jne .bad
        mov rcx, 0x1111111111111111
        cmp rax, rcx
        jne .bad
        mov rcx, 0x3333333333333333
        cmp rdx, rcx
        jne .bad
        mov rcx, 0x4444444444444444
        cmp rsi, rcx
        jne .bad
        mov rcx, 0x5555555555555555
        cmp rdi, rcx
        jne .bad
        mov rcx, 0x6666666666666666
        cmp r8, rcx
        jne .bad
        mov rcx, 0x7777777777777777
        cmp r9, rcx
        jne .bad
        mov rcx, 0x8888888888888888
        cmp r10, rcx
        jne .bad
        mov rcx, 0x9999999999999999
        cmp r11, rcx
        jne .bad
        mov ecx, ROUNDS
        cmp rbx, rcx
        jne .bad
        cmp rbp, rcx
        jne .bad
        cmp r12, rcx
        jne .bad
        cmp r13, rcx
        jne .bad
        cmp r14, rcx
        jne .bad
        cmp r15, rcx
        jne .bad
        movq rax, xmm0
        cmp rax, rcx
        jne .bad
        movq rax, xmm15
        cmp rax, rcx
        jne .bad
        lea rsi, [good]
        mov edx, goodl
        jmp .say
.bad:   lea rsi, [badm]
        mov edx, badl
.say:   call say
        mov eax, 60
        xor edi, edi
        syscall

cores:  mov [buf], al                   ; write the digit in al to /dev/cores
        mov eax, 2
        lea rdi, [dev]
        mov esi, 1
        syscall
        mov ebx, eax
        mov eax, 1
        mov edi, ebx
        lea rsi, [buf]
        mov edx, 1
        syscall
        mov eax, 3
        mov edi, ebx
        syscall
        ret

reap:   mov eax, 61                     ; wait4 for any child
        mov edi, -1
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
        ret

say:    mov eax, 1                      ; write rsi, edx to stdout
        mov edi, 1
        syscall
        ret

section .data
dev:    db "/dev/cores", 0
one:    dq 1
nap:    dq 0, 2000000
twin:   db "TWIN "
good:   db "TWIN", "OK", 10
goodl   equ $ - good
badm:   db "TWIN", "BAD", 10
badl    equ $ - badm
kill:   db "TWIN", "KILL ok", 10
killl   equ $ - kill
thr:    db "TWIN", "THR ok", 10
thrl    equ $ - thr
section .bss
buf:    resb 64
was:    resb 1
stop:   resb 1
gone:   resb 1
        alignb 16
stack:  resb 4096
