; memfds: more pieces of shared memory at once than the 512 the linux brick once had.
; Each object a program makes for the graphics chip takes one too, so gaze's tabs,
; frame and Mesa took all 512, and the page of minecraft.net broke when Mesa got none.
; Six children each make 100 memfds and keep them; the parent says "memfds: 600 at
; once" when every child got its 100, then lets them end.
; Build: nasm -f elf64 memfds.asm -o memfds.o && ld memfds.o -o memfds
KIDS    equ 6
EACH    equ 100

default rel
section .text
global _start
_start:
        mov eax, 293                    ; pipe2(up, 0): each child says y or n here
        lea rdi, [up]
        xor esi, esi
        syscall
        test eax, eax
        jnz fail
        mov eax, 293                    ; pipe2(down, 0): its end lets the children end
        lea rdi, [down]
        xor esi, esi
        syscall
        test eax, eax
        jnz fail
        mov r12d, KIDS
.fork:  mov eax, 57                     ; fork
        syscall
        test rax, rax
        jz kid
        js fail
        dec r12d
        jnz .fork
        mov edi, [up + 4]               ; the parent keeps only the ends it reads and closes
        mov eax, 3
        syscall
        mov edi, [down]
        mov eax, 3
        syscall
        xor r13d, r13d                  ; answers read
        xor r14d, r14d                  ; of them y
.read:  xor eax, eax                    ; read(up[0], buf, 1)
        mov edi, [up]
        lea rsi, [buf]
        mov edx, 1
        syscall
        cmp rax, 1
        jne .told
        inc r13d
        cmp byte [buf], 'y'
        jne .n
        inc r14d
.n:     cmp r13d, KIDS
        jb .read
.told:  mov edi, [down + 4]             ; the children may end now
        mov eax, 3
        syscall
        mov r12d, KIDS
.wait:  mov eax, 61                     ; wait4(-1, 0, 0, 0)
        mov edi, -1
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
        dec r12d
        jnz .wait
        cmp r14d, KIDS
        jne few
        lea rsi, [right]
        mov edx, right_n
        jmp say

kid:    mov edi, [up]                   ; the child keeps the ends it writes and waits on
        mov eax, 3
        syscall
        mov edi, [down + 4]
        mov eax, 3
        syscall
        mov r12d, EACH
.make:  mov eax, 319                    ; memfd_create("m", 0)
        lea rdi, [name]
        xor esi, esi
        syscall
        test rax, rax
        js .said
        dec r12d
        jnz .make
.said:  mov byte [buf], 'y'
        test r12d, r12d
        jz .w
        mov byte [buf], 'n'
.w:     mov eax, 1                      ; write(up[1], buf, 1)
        mov edi, [up + 4]
        lea rsi, [buf]
        mov edx, 1
        syscall
        xor eax, eax                    ; read(down[0]): returns when the parent closes it
        mov edi, [down]
        lea rsi, [buf]
        mov edx, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

few:    lea rsi, [toofew]
        mov edx, toofew_n
        jmp say
fail:   lea rsi, [wrong]
        mov edx, wrong_n
say:    mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .data
name:   db "m", 0
right:  db "memfds: 600 at once", 10
right_n equ $ - right
toofew: db "memfds: too few", 10
toofew_n equ $ - toofew
wrong:  db "memfds: a call failed", 10
wrong_n equ $ - wrong

section .bss
up:     resd 2
down:   resd 2
buf:    resb 1
