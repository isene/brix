; naps: a test of short sleeps: twenty poll calls that wait for nothing but their 100 ms,
; as a program with a timer of its own does. With a word after its name: a hundred that
; wait 2 ms each.
; Build: nasm -f elf64 naps.asm -o naps.o && ld naps.o -o naps
global _start
section .text
_start:
        mov ebx, 20
        mov r12d, 100
        cmp qword [rsp], 1
        je .n
        mov ebx, 100
        mov r12d, 2
.n:     mov eax, 7                      ; poll(0, 0, 100)
        xor edi, edi
        xor esi, esi
        mov edx, r12d
        syscall
        dec ebx
        jnz .n
        mov eax, 60
        xor edi, edi
        syscall
