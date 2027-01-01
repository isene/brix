; remap: a loader maps a whole file, then maps pieces of it again at their place in
; that room (MAP_FIXED). The linux brick copies nothing when the bytes are there
; already. This checks that such a map still shows the right bytes, and that every
; case where the bytes are no longer the file's gets a fresh copy:
;   1 the same piece again          -> as before
;   2 another piece of the file     -> that piece's bytes
;   3 the file written in between   -> the new byte
;   4 the room written in between   -> the file's byte again
; Build: nasm -f elf64 remap.asm -o remap.o && ld remap.o -o remap
PG      equ 4096

default rel
section .text
global _start
_start:
        cld
        lea rdi, [buf]                  ; three pages: A, B, C
        mov al, 'A'
        mov ecx, PG
        rep stosb
        mov al, 'B'
        mov ecx, PG
        rep stosb
        mov al, 'C'
        mov ecx, PG
        rep stosb
        mov eax, 2                      ; open(path, O_RDWR | O_CREAT | O_TRUNC, 0644)
        lea rdi, [path]
        mov esi, 0x242
        mov edx, 0o644
        syscall
        test eax, eax
        js bad
        mov r12d, eax
        mov edi, eax
        mov eax, 1                      ; write(fd, buf, 3 pages)
        lea rsi, [buf]
        mov edx, 3 * PG
        syscall
        cmp rax, 3 * PG
        jne bad

        mov ebp, 1                      ; 1: the same piece again
        call whole
        mov r13, rax
        lea rdi, [r13 + PG]
        mov r9d, PG
        call piece
        cmp byte [r13], 'A'
        jne bad
        cmp byte [r13 + PG], 'B'
        jne bad
        cmp byte [r13 + 2 * PG - 1], 'B'
        jne bad
        cmp byte [r13 + 2 * PG], 'C'
        jne bad

        mov ebp, 2                      ; 2: another piece of the file, then the first
        lea rdi, [r13 + 2 * PG]
        xor r9d, r9d
        call piece
        cmp byte [r13 + 2 * PG], 'A'
        jne bad
        lea rdi, [r13 + 2 * PG]
        mov r9d, 2 * PG
        call piece
        cmp byte [r13 + 2 * PG], 'C'
        jne bad

        mov ebp, 3                      ; 3: the file written in between
        call whole
        mov r13, rax
        mov eax, 18                     ; pwrite64(fd, "Z", 1, PG)
        mov edi, r12d
        lea rsi, [z]
        mov edx, 1
        mov r10d, PG
        syscall
        cmp rax, 1
        jne bad
        lea rdi, [r13 + PG]
        mov r9d, PG
        call piece
        cmp byte [r13 + PG], 'Z'
        jne bad
        cmp byte [r13 + PG + 1], 'B'
        jne bad

        mov ebp, 4                      ; 4: the room written in between
        call whole
        mov r13, rax
        mov eax, 10                     ; mprotect(room, 3 pages, READ | WRITE)
        mov rdi, r13
        mov esi, 3 * PG
        mov edx, 3
        syscall
        test rax, rax
        jnz bad
        mov byte [r13 + PG], 'Q'
        lea rdi, [r13 + PG]
        mov r9d, PG
        call piece
        cmp byte [r13 + PG], 'Z'
        jne bad

        mov eax, 87                     ; unlink
        lea rdi, [path]
        syscall
        lea rsi, [good]
        mov edx, good_n
        jmp say
bad:    add bpl, '0'
        mov [nr], bpl
        lea rsi, [wrong]
        mov edx, wrong_n
say:    mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; whole: rax = the whole file mapped to read, where mmap likes
whole:  mov eax, 9
        xor edi, edi
        mov esi, 3 * PG
        mov edx, 1                      ; PROT_READ
        mov r10d, 2                     ; MAP_PRIVATE
        mov r8d, r12d
        xor r9d, r9d
        syscall
        cmp rax, -4096
        ja bad
        ret

; piece: one page of the file, from byte r9, mapped at rdi (MAP_FIXED)
piece:  mov eax, 9
        mov esi, PG
        mov edx, 1
        mov r10d, 0x12                  ; MAP_PRIVATE | MAP_FIXED
        mov r8d, r12d
        syscall
        cmp rax, -4096
        ja bad
        ret

section .data
path:   db "/tmp/remap.f", 0
z:      db "Z"
good:   db "remap: a piece mapped again over a whole file shows the file's bytes, also after the file or the room changed", 10
good_n  equ $ - good
wrong:  db "remap: wrong bytes in step "
nr:     db "0", 10
wrong_n equ $ - wrong

section .bss
buf:    resb 3 * PG
