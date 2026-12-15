; naps: a test of short sleeps: twenty poll calls that wait for nothing but their 100 ms,
; as a program with a timer of its own does.
; Build: nasm -f elf64 naps.asm -o naps.o && ld naps.o -o naps
global _start
section .text
_start:
        mov ebx, 20
.n:     mov eax, 7                      ; poll(0, 0, 100)
        xor edi, edi
        xor esi, esi
        mov edx, 100
        syscall
        dec ebx
        jnz .n
        mov eax, 60
        xor edi, edi
        syscall
