; sync: waits until the disk has every file that changed. Brix OS saves them about
; once a second anyway; sync is for when that second matters, as before a power cut.
; Build: nasm -f elf64 sync.asm -o sync.o && ld sync.o -o sync
default rel
section .text
global _start
_start: mov eax, 162                    ; sync
        syscall
        mov eax, 60
        xor edi, edi
        syscall
