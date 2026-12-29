; fifo: named pipes (mkfifo). It makes one, asks what it is, opens both ends in each
; order, sends bytes through, renames it and takes it away. It prints "fifo right", or
; "fifo: step X wrong" at the first step that goes wrong. It works in /tmp/p1 and /tmp/p2.
; Build: nasm -f elf64 fifo.asm -o fifo.o && ld fifo.o -o fifo
default rel

%macro SYS 1-4                          ; SYS call, rdi, rsi, rdx
%if %0 > 1
        mov rdi, %2
%endif
%if %0 > 2
        mov rsi, %3
%endif
%if %0 > 3
        mov rdx, %4
%endif
        mov eax, %1
        syscall
%endmacro
%macro WANT 2                           ; step's letter, what rax must be
        mov bl, %1
        cmp rax, %2
        jne wrong
%endmacro

section .text
global _start
_start:
        lea r12, [p1]
        lea r13, [p2]
        lea r14, [buf]
        SYS 87, r12                     ; what an earlier run left
        SYS 87, r13
        SYS 133, r12, 0x11B6, 0         ; mknod: a named pipe
        WANT 'a', 0
        SYS 133, r12, 0x11B6, 0         ; again: EEXIST
        WANT 'b', -17
        call kind                       ; stat says it is a pipe
        WANT 'c', 0x1000
        SYS 2, r12, 0x801               ; for writing, O_NONBLOCK, no reader: ENXIO
        WANT 'd', -6

        SYS 57                          ; fork: the child writes, this one reads
        test eax, eax
        jnz .rd
        SYS 2, r12, 1                   ; it waits here for the reader
        SYS 1, rax, hi, 2
        SYS 60, 0
.rd:    call nap                        ; the child waits first
        SYS 2, r12, 0
        mov r15, rax
        SYS 0, r15, r14, 16
        WANT 'e', 2
        cmp word [r14], "hi"
        jne wrong
        SYS 0, r15, r14, 16             ; the writer is gone: the end
        WANT 'f', 0
        SYS 3, r15
        call reap

        SYS 57                          ; the other order: the child reads and waits first
        test eax, eax
        jnz .wr
        SYS 2, r12, 0
        SYS 0, rax, r14, 16
        movzx edi, byte [r14 + 1]       ; it ends with the second byte: 'i'
        mov eax, 60
        syscall
.wr:    call nap
        SYS 2, r12, 1
        mov r15, rax
        SYS 1, r15, hi, 2
        WANT 'g', 2
        SYS 3, r15
        call reap
        WANT 'h', 'i'

        SYS 2, r12, 2                   ; both ways at once, as QEMU opens it
        mov r15, rax
        SYS 1, r15, hi, 2
        WANT 'i', 2
        SYS 0, r15, r14, 16
        WANT 'j', 2
        SYS 1, r15, hi, 1               ; one byte stays unread
        SYS 82, r12, r13                ; a new name: still a pipe
        WANT 'k', 0
        mov r12, r13
        call kind
        WANT 'l', 0x1000
        SYS 3, r15
        SYS 2, r12, 0x802               ; all ends were closed: the unread byte is gone
        mov r15, rax
        SYS 72, r15, 4, 0x800           ; O_NONBLOCK
        SYS 0, r15, r14, 16
        WANT 'm', -11
        SYS 87, r12
        WANT 'n', 0
        SYS 4, r12, st
        WANT 'o', -2
        SYS 1, 1, good, good.n
        SYS 60, 0

wrong:  mov [bad.x], bl
        SYS 1, 1, bad, bad.n
        SYS 60, 1

kind:   SYS 4, r12, st                  ; rax = the file type of r12, or the error
        test rax, rax
        js .r
        mov eax, [st + 24]
        and eax, 0xF000
.r:     ret
nap:    SYS 35, ms100, 0
        ret
reap:   SYS 61, -1, stat, 0             ; rax = how the child ended
        movzx eax, byte [stat + 1]
        ret

section .data
p1:     db "/tmp/p1", 0
p2:     db "/tmp/p2", 0
hi:     db "hi"
good:   db "fifo right", 10
.n      equ $ - good
bad:    db "fifo: step "
.x:     db "? wrong", 10
.n      equ $ - bad
        align 8
ms100:  dq 0, 100000000

section .bss
buf:    resb 16
stat:   resq 1
st:     resb 256
