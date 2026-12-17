; herd: how long a pipe round trip takes with N programs asleep beside it. "herd N" starts
; N programs that wait on a pipe nobody writes to, and one that sends each byte back.
; It times 20000 round trips and prints "herd N: T ns", T the time of one trip.
; Build: nasm -f elf64 herd.asm -o herd.o && ld herd.o -o herd
default rel
TRIPS   equ 20000
section .text
global _start
_start:
        mov rsi, [rsp + 16]             ; argv[1]: N, else 0
        xor ebx, ebx
        test rsi, rsi
        jz .go
.d:     movzx eax, byte [rsi]
        sub eax, '0'
        cmp eax, 9
        ja .go
        imul ebx, ebx, 10
        add ebx, eax
        inc rsi
        jmp .d
.go:    mov [n], ebx
        mov eax, 22                     ; pipe(ps): the one the sleepers wait on
        lea rdi, [ps]
        syscall
        mov r12d, ebx
.s:     test r12d, r12d
        jz .e
        mov eax, 57                     ; fork
        syscall
        test eax, eax
        jz sleeper
        js nomem
        dec r12d
        jmp .s
.e:     mov eax, 22                     ; pipe(pa): to the echo
        lea rdi, [pa]
        syscall
        mov eax, 22                     ; pipe(pb): back from it
        lea rdi, [pb]
        syscall
        mov eax, 57
        syscall
        test eax, eax
        jz echo
        js nomem
        mov eax, 35                     ; nanosleep 200 ms: the sleepers fall asleep
        lea rdi, [ts]
        xor esi, esi
        syscall
        mov eax, 228                    ; clock_gettime(CLOCK_MONOTONIC, t0)
        mov edi, 1
        lea rsi, [t0]
        syscall
        mov r12d, TRIPS
.t:     mov eax, 1
        mov edi, [pa + 4]
        lea rsi, [b]
        mov edx, 1
        syscall
        xor eax, eax
        mov edi, [pb]
        lea rsi, [b]
        mov edx, 1
        syscall
        dec r12d
        jnz .t
        mov eax, 228
        mov edi, 1
        lea rsi, [t1]
        syscall
        mov rax, [t1]
        sub rax, [t0]
        imul rax, rax, 1000000000
        add rax, [t1 + 8]
        sub rax, [t0 + 8]
        xor edx, edx
        mov ecx, TRIPS
        div rcx
        mov r13, rax
        lea rdi, [out]
        mov dword [rdi], 'herd'
        mov byte [rdi + 4], ' '
        add rdi, 5
        mov eax, [n]
        call dec
        mov word [rdi], ': '
        add rdi, 2
        mov rax, r13
        call dec
        mov dword [rdi], ' ns' | 10 << 24
        add rdi, 4
        lea rsi, [out]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        xor edi, edi                    ; leaving closes every pipe: all the others end
        mov eax, 60
        syscall

sleeper:                                ; wait for a byte that never comes, then end
        mov eax, 3
        mov edi, [ps + 4]
        syscall
        xor eax, eax
        mov edi, [ps]
        lea rsi, [b]
        mov edx, 1
        syscall
        jmp quit

echo:   mov eax, 3                      ; close the ends that are not its own
        mov edi, [ps + 4]
        syscall
        mov eax, 3
        mov edi, [pa + 4]
        syscall
        mov eax, 3
        mov edi, [pb]
        syscall
.r:     xor eax, eax
        mov edi, [pa]
        lea rsi, [b]
        mov edx, 1
        syscall
        test eax, eax
        jle quit
        mov eax, 1
        mov edi, [pb + 4]
        lea rsi, [b]
        mov edx, 1
        syscall
        jmp .r
quit:   xor edi, edi
        mov eax, 60
        syscall

nomem:  mov eax, 1                      ; fork failed: no memory for one more program
        mov edi, 2
        lea rsi, [nmsg]
        mov edx, nmsg_len
        syscall
        mov edi, 1
        mov eax, 60
        syscall

dec:                                    ; write rax in decimal at rdi, rdi moves past it
        mov rcx, rsp
        mov r8d, 10
.p:     xor edx, edx
        div r8
        add dl, '0'
        dec rsp
        mov [rsp], dl
        test rax, rax
        jnz .p
.c:     mov al, [rsp]
        stosb
        inc rsp
        cmp rsp, rcx
        jb .c
        ret

section .data
ts:     dq 0, 200000000
nmsg:   db "herd: fork failed", 10
nmsg_len equ $ - nmsg

section .bss
n:      resd 1
ps:     resd 2
pa:     resd 2
pb:     resd 2
b:      resb 8
t0:     resq 2
t1:     resq 2
out:    resb 64
