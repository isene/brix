; poweroff: switches the machine off. Brix OS saves the files that changed
; first, so nothing typed a moment ago is lost.
; Build: nasm -f elf64 poweroff.asm -o poweroff.o && ld poweroff.o -o poweroff
default rel
section .text
global _start
_start: call keeplog                    ; the log goes to /var/log/last.log first
        lea rsi, [saving]               ; say each step, so a machine that stays on
        mov edx, saving_len             ; shows which one it waits at
        call say
        mov eax, 162                    ; sync: every changed file is on the disk
        syscall
        lea rsi, [saved]
        mov edx, saved_len
        call say
        lea rdi, [nap]                  ; 0.1 s, so the terminal can show that line
        xor esi, esi
        mov eax, 35                     ; nanosleep
        syscall
        mov eax, 169                    ; reboot(magic, magic2, what)
        mov edi, 0xfee1dead
        mov esi, 672274793
        mov edx, 0x4321FEDC
        syscall
        lea rsi, [no]                   ; it came back: not allowed here
        mov edx, no_len
        mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall

say:    mov eax, 1
        mov edi, 1
        syscall
        ret
%include "userland/keeplog.inc"
section .rodata
nap:    dq 0, 100000000
saving: db "poweroff: saving the files", 10
saving_len equ $ - saving
saved:  db "poweroff: files saved, switching off", 10
saved_len equ $ - saved
no:     db "poweroff: not allowed", 10
no_len  equ $ - no
