; elfs: a test of what execve does with a program file that lies. It writes a tiny
; program that ends with 7 and runs it; then the same file with one or two words changed,
; each a lie execve must refuse with ENOEXEC: a piece placed in the base's memory with a
; length that wraps around, bytes past the file's end, more bytes than room, a list of
; pieces past the end, and more pieces than the file has. Then three calls with a number
; no program should pass: F_DUPFD with bits above 32, an mmap of nearly all addresses,
; and a getrandom of more than 32 MiB.
; Build: nasm -f elf64 elfs.asm -o elfs.o && ld elfs.o -o elfs
default rel
section .text
global _start
_start:
        lea r15, [cases]
.case:  lea rsi, [tiny]                 ; a fresh copy, then this case's lies
        lea rdi, [file]
        mov ecx, tiny_len
        rep movsb
        mov eax, [r15]
        mov rdx, [r15 + 8]
        mov [file + rax], rdx
        mov eax, [r15 + 16]
        mov rdx, [r15 + 24]
        mov [file + rax], rdx
        lea rdi, [path]
        mov esi, 0x241                  ; O_WRONLY | O_CREAT | O_TRUNC
        mov edx, 0755o
        mov eax, 2                      ; open
        syscall
        test rax, rax
        js fail
        mov r12, rax
        mov edi, eax
        lea rsi, [file]
        mov edx, tiny_len
        mov eax, 1                      ; write
        syscall
        cmp rax, tiny_len
        jne fail
        mov edi, r12d
        mov eax, 3                      ; close
        syscall
        mov eax, 57                     ; fork
        syscall
        test rax, rax
        js fail
        jnz .wait
        lea rdi, [path]                 ; the child runs the file; if execve comes
        lea rsi, [argv]                 ; back, it ends with the error's number
        xor edx, edx
        mov eax, 59                     ; execve
        syscall
        neg eax
        mov edi, eax
        mov eax, 60                     ; exit
        syscall
.wait:  mov edi, -1
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        mov eax, 61                     ; wait4
        syscall
        test rax, rax
        js fail
        mov eax, [status]
        test al, 0x7F                   ; ended by itself,
        jnz fail
        shr eax, 8
        cmp eax, [r15 + 32]             ; with 7 (it ran) or 8 (ENOEXEC)
        jne fail
        add r15, 40
        lea rax, [cases_end]
        cmp r15, rax
        jb .case

        xor edi, edi                    ; F_DUPFD from number 5, with bits above 32 set:
        xor esi, esi                    ; the number is an int
        mov rdx, (1 << 40) + 5
        mov eax, 72                     ; fcntl
        syscall
        cmp rax, 5
        jl fail
        cmp rax, 128
        jae fail

        xor edi, edi                    ; an mmap of nearly every address: no memory
        mov rsi, -8192
        mov edx, 3
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        mov eax, 9                      ; mmap
        syscall
        cmp rax, -12                    ; ENOMEM
        jne fail

        xor edi, edi                    ; room for 48 MiB, and getrandom fills 32 of it
        mov esi, 48 << 20
        mov edx, 3
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        mov eax, 9                      ; mmap
        syscall
        cmp rax, -4096
        ja fail
        mov rdi, rax
        mov esi, 48 << 20
        xor edx, edx
        mov eax, 318                    ; getrandom
        syscall
        cmp rax, 32 << 20
        jne fail

        lea rdi, [path]                 ; the program file again: a pread and a pwrite before
        mov esi, 2                      ; its start, and a write that ends past all room
        mov eax, 2                      ; open
        syscall
        test eax, eax
        js fail
        mov r12d, eax
        mov edi, r12d
        lea rsi, [file]
        mov edx, 16
        mov r10, -4096
        mov eax, 17                     ; pread64
        syscall
        cmp rax, -22
        jne fail
        mov edi, r12d
        lea rsi, [file]
        mov edx, 16
        mov r10, -4096
        mov eax, 18                     ; pwrite64
        syscall
        cmp rax, -22
        jne fail
        mov edi, r12d
        lea rsi, [file]
        mov edx, 1
        mov r10, 0x7FFFFFFFFFFFFFFF
        mov eax, 18
        syscall
        cmp rax, -28
        jne fail
        mov edi, r12d
        mov rsi, 0x7FFFFFFFFFFFF000
        mov eax, 77                     ; ftruncate
        syscall
        cmp rax, -27
        jne fail

        lea rdi, [card]                 ; the screen: a picture 0 dots high, then one whose
        mov esi, 2                      ; size wraps to 0, must both be refused
        mov eax, 2                      ; open
        syscall
        test eax, eax
        js fail
        mov r12d, eax
        mov dword [dumb], 0
        call mkdumb
        cmp rax, -22
        jne fail
        mov dword [dumb], 1080
        mov dword [dumb + 4], 0x40000000
        call mkdumb
        cmp rax, -22
        jne fail

        mov dword [vbl], 1              ; WAIT_VBLANK: 0 pictures from now comes back at
        mov dword [vbl + 4], 0          ; once with the count, and 2 from now comes back
        call waitv                      ; when the count is 2 higher
        test rax, rax
        jnz fail
        mov r13d, [vbl + 4]
        mov dword [vbl], 1
        mov dword [vbl + 4], 2
        call waitv
        test rax, rax
        jnz fail
        mov eax, [vbl + 4]
        sub eax, r13d
        cmp eax, 2
        jb fail
        cmp eax, 4
        ja fail

        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say
waitv:  mov edi, r12d
        mov esi, 0xC018643A             ; DRM_IOCTL_WAIT_VBLANK
        lea rdx, [vbl]
        mov eax, 16                     ; ioctl
        syscall
        ret
mkdumb: mov edi, r12d
        mov esi, 0xC02064B2             ; DRM_IOCTL_MODE_CREATE_DUMB
        lea rdx, [dumb]
        mov eax, 16                     ; ioctl
        syscall
        ret
fail:   lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 231                    ; exit_group
        syscall

section .data
; a whole program in 132 bytes: the ELF header, one piece, and "exit(7)"
tiny:   db 0x7F, "ELF", 2, 1, 1, 0
        dq 0
        dw 2, 0x3E                      ; a program with fixed addresses, for x86-64
        dd 1
        dq 0x400000 + code - tiny       ; where it starts
        dq 64, 0                        ; its list of pieces follows the header
        dd 0
        dw 64, 56, 1, 0, 0, 0
        dd 1, 5                         ; one piece, to load: read and run
        dq 0, 0x400000, 0x400000        ; from the file's start, to 0x400000
        dq tiny_len, tiny_len, 0x1000
code:   mov edi, 7
        mov eax, 60
        syscall
tiny_len equ $ - tiny

; each case: two (where in the file, the word that goes there), then how the child ends.
; 80 is the piece's address, 104 its room, 72 where its bytes are in the file, 96 how many.
cases:  dq 8, 0, 8, 0, 7                                        ; as it is: runs
        dq 80, 0xFFFFFFFF80000000, 104, 0x80400000, 8           ; in the base, and wraps
        dq 80, 0xFFFFFFFFFFFFF000, 104, tiny_len, 8             ; the last page there is
        dq 72, 0x10000000, 8, 0, 8                              ; bytes past the end
        dq 96, 0x1000, 104, 0x1000, 8                           ; more bytes than the file
        dq 104, 16, 8, 0, 8                                     ; more bytes than room
        dq 32, 0x7FFFFFFF0000, 8, 0, 8                          ; a list past the end
        dq 56, 0xFFFF, 8, 0, 8                                  ; 65,535 pieces
cases_end:
argv:   dq path, 0
path:   db "/tmp/elfs.bin", 0
card:   db "/dev/dri/card0", 0
dumb:   dd 0, 64, 32, 0                 ; height, width, bits a dot, flags
vbl:    dq 0, 0, 0                      ; type and sequence, then the time that comes back
        times 16 db 0
ok:     db "elfs: a program file that lies about its pieces is refused, and so are numbers too large, places before a file, and a picture of no size", 10
ok_len  equ $ - ok
no:     db "elfs: a lie got through", 10
no_len  equ $ - no

section .bss
status: resd 1
file:   resb 256
