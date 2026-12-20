; utime: a test of setting a file's times. `utime FILE` sets by path: last read at
; 1000000000 and last changed at 1234567890 (seconds since 1970). `utime FILE fd` opens
; the file and sets by its fd: last read stays, last changed 1111111111.
; It prints "UTIME 0", or the error's number.
; Build: nasm -f elf64 utime.asm -o utime.o && ld utime.o -o utime
default rel
section .text
global _start
_start: mov rsi, [rsp + 16]             ; the file
        cmp qword [rsp], 3
        jae .fd
        mov edi, -100                   ; AT_FDCWD
        lea rdx, [bypath]
        jmp .set
.fd:    mov rdi, rsi
        xor esi, esi
        mov eax, 2                      ; open, for reading
        syscall
        test eax, eax
        js .say
        mov edi, eax
        xor esi, esi                    ; no path: the open file
        lea rdx, [byfd]
.set:   xor r10d, r10d
        mov eax, 280                    ; utimensat
        syscall
.say:   neg eax
        mov ecx, 10
        xor edx, edx
        div ecx
        add eax, '0'
        add edx, '0'
        mov [num], al
        mov [num + 1], dl
        mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_len
        syscall
        mov eax, 60
        xor edi, edi
        syscall
section .data
bypath: dq 1000000000, 0, 1234567890, 0
byfd:   dq 0, 0x3FFFFFFE, 1111111111, 0 ; UTIME_OMIT, then the time
msg:    db "UTIME "
num:    db "00", 10
msg_len equ $ - msg
