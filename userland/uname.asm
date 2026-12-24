; uname: names the system: uname [-snrvma]. -s the system (the default), -n the
; machine's name, -r the release, -v the version, -m the processor, -a all five.
; The system call says "Linux 6.1.0", since Linux programs ask it what they run on.
; This tool says the truth to a person: Brix OS, and Brix OS's own version as the release.
; Called as hostname, it prints the machine's name. Simpler has no call for these.
; Build: nasm -f elf64 uname.asm -o uname.o && ld uname.o -o uname
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 8]              ; argv
        mov eax, 63                     ; uname(buf): six names, 65 bytes each
        lea rdi, [uts]
        syscall
        lea rsi, [uts + 3 * 65]         ; the version: "#1 Brix OS 0.0.1"
        mov rax, '#1 Brix '
        cmp [rsi], rax
        jne .lin                        ; another system: say what it says
        cmp word [rsi + 8], 'OS'
        jne .lin
        add rsi, 11
        lea rdi, [uts + 2 * 65]         ; the release
.rel:   lodsb
        stosb
        test al, al
        jnz .rel
        mov dword [uts], 'Brix'
        mov dword [uts + 4], ' OS'      ; with its 0
.lin:
        xor r12d, r12d                  ; r12 = the names wanted, bit i for name i
        mov rsi, [rbp]                  ; argv[0]
        call slen
        cmp edx, 8
        jb .args
        mov rax, [rsi + rdx - 8]
        mov rcx, 'hostname'
        cmp rax, rcx
        jne .args
        mov r12d, 2
        jmp .out
.args:  add rbp, 8
        dec rbx
        jz .out
        mov rsi, [rbp]
        cmp byte [rsi], '-'
        jne usage
.f:     inc rsi
        movzx eax, byte [rsi]
        test eax, eax
        jz .args
        lea rdi, [flags]
        mov ecx, flags_len
        repne scasb
        jne usage
        mov eax, flags_len - 1
        sub eax, ecx                    ; its place in flags
        or r12d, [fbits + rax * 4]
        jmp .f
.out:   test r12d, r12d
        jnz .go
        mov r12d, 1
.go:    lea rdi, [line]
        lea r13, [uts]                  ; r13 = the name
        xor ebx, ebx                    ; ebx = which
.n:     bt r12d, ebx
        jnc .next
        lea rax, [line]
        cmp rdi, rax
        je .c
        mov byte [rdi], ' '
        inc rdi
.c:     mov rsi, r13
.b:     lodsb
        test al, al
        jz .next
        stosb
        jmp .b
.next:  add r13, 65
        inc ebx
        cmp ebx, 5
        jb .n
        mov byte [rdi], 10
        inc rdi
        lea rsi, [line]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

slen:                                   ; edx = the length of the text at rsi
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .r
        inc edx
        jmp .l
.r:     ret

usage:  lea rsi, [use]
        mov edx, use_len
        mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
flags:  db "snrvma"
flags_len equ $ - flags
fbits:  dd 1, 2, 4, 8, 16, 31
use:    db "usage: uname [-snrvma]", 10
use_len equ $ - use

section .bss
uts:    resb 6 * 65
line:   resb 6 * 66
