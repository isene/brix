; unlock: asks for the passphrase of the ciphered files and then runs a command that may
; use the hardware files (/dev/mem, /dev/msr, /dev/port, /dev/pci, /dev/boot, /dev/brick,
; /dev/nvme), as may all that it starts. With no command it runs bare, until you leave it.
;   unlock                  a shell that may
;   unlock make install     one command that may
; Where nothing is locked it asks nothing. With an empty passphrase the command runs
; without the right. A wrong one ends with exit status 1 and runs nothing.
; Build: nasm -f elf64 unlock.asm -o unlock.o && ld unlock.o -o unlock
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea r12, [rsp + 16]             ; r12 = the command's argv
        lea r15, [rsp + rbx * 8 + 16]   ; the settings
        cmp qword [r12], 0
        jne .open
        lea r12, [bare_v]
.open:  mov eax, 2                      ; open
        lea rdi, [dev]
        mov esi, 2
        syscall
        test eax, eax
        js run                          ; an older Brix OS: nothing is locked
        mov ebp, eax
        mov edi, ebp
        xor eax, eax
        lea rsi, [pw]
        mov edx, 2
        syscall
        cmp byte [pw], '1'
        jne .free                       ; this program may already
        lea rsi, [m_ask]
        mov edx, m_ask_n
        call say
        mov eax, 16                     ; no echo while it is typed: TCGETS
        xor edi, edi
        mov esi, 0x5401
        lea rdx, [tio]
        syscall
        mov r13d, eax                   ; 0 when the passphrase comes from a terminal
        test eax, eax
        jnz .read
        mov r14d, [tio + 12]            ; its c_lflag
        mov eax, r14d
        and eax, ~8                     ; ECHO off,
        or eax, 2                       ; a line at a time
        mov [tio + 12], eax
        call .tset
.read:  xor ebx, ebx                    ; a byte at a time: the rest is the command's
.rd:    xor eax, eax
        xor edi, edi
        lea rsi, [pw + rbx]
        mov edx, 1
        syscall
        cmp rax, -4                     ; a signal came
        je .rd
        cmp rax, 1
        jne .end
        cmp byte [pw + rbx], 10
        je .end
        inc ebx
        cmp ebx, 64
        jb .rd
.end:   test r13d, r13d
        jnz .ask
        mov [tio + 12], r14d
        call .tset
        lea rsi, [nl]
        mov edx, 1
        call say
.ask:   test ebx, ebx
        jz .none
.try:   mov eax, 1
        mov edi, ebp
        lea rsi, [pw]
        mov edx, ebx
        syscall
        cmp rax, -11                    ; a save has the disk: ask again in 0.1 s
        jne .said
        mov eax, 35
        lea rdi, [tenth]
        xor esi, esi
        syscall
        jmp .try
.said:  mov r13, rax
        lea rdi, [pw]                   ; it stays nowhere in this program
        mov ecx, 64
        xor eax, eax
        cld
        rep stosb
        test r13, r13
        jns .free
        lea rsi, [m_bad]
        mov edx, m_bad_n
        cmp r13, -13
        je .no
        lea rsi, [m_shut]
        mov edx, m_shut_n
.no:    call say
        mov edi, 1
        jmp exit
.none:  lea rsi, [m_none]
        mov edx, m_none_n
        call say
.free:  mov eax, 3                      ; close
        mov edi, ebp
        syscall
        jmp run
.tset:  mov eax, 16                     ; TCSETS
        xor edi, edi
        mov esi, 0x5402
        lea rdx, [tio]
        syscall
        ret

; run: the command at r12, from PATH when its name has no /.
run:    mov rsi, [r12]
        xor ecx, ecx
.h:     mov al, [rsi + rcx]
        test al, al
        jz .path
        inc rcx
        cmp al, '/'
        jne .h
        mov rdi, rsi                    ; a path: run it as it is
        call exec
        jmp .no
.path:  lea rsi, [path_set]             ; PATH from the settings, else /bin:/usr/bin
        mov r8, r15
.e:     mov rdi, [r8]
        test rdi, rdi
        jz .dirs
        add r8, 8
        cmp dword [rdi], 'PATH'
        jne .e
        cmp byte [rdi + 4], '='
        jne .e
        lea rsi, [rdi + 5]
.dirs:  lea rdi, [pathbuf]              ; the next folder, then /, then the command
.d:     lodsb
        cmp al, ':'
        je .tryd
        test al, al
        jz .tryd
        lea rcx, [pathbuf + 4096]
        cmp rdi, rcx
        jae .d                          ; a folder name longer than that is cut
        stosb
        jmp .d
.tryd:  push rsi
        push rax
        mov byte [rdi], '/'
        inc rdi
        mov rsi, [r12]
        mov ecx, 255
.c:     lodsb
        stosb
        test al, al
        jz .go
        dec ecx
        jnz .c
        mov byte [rdi], 0
.go:    lea rdi, [pathbuf]
        call exec
        pop rax
        pop rsi
        test al, al
        jnz .dirs
.no:    lea rsi, [m_run]
        mov edx, m_run_n
        call say
        mov rsi, [r12]
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .s
        inc edx
        jmp .l
.s:     call say
        lea rsi, [nl]
        mov edx, 1
        call say
        mov edi, 127
exit:   mov eax, 60
        syscall

exec:   mov eax, 59                     ; execve(rdi, argv, settings): back only if it failed
        mov rsi, r12
        mov rdx, r15
        syscall
        ret

say:    mov eax, 1                      ; edx bytes at rsi to stderr
        mov edi, 2
        syscall
        ret

section .data
bare_v: dq bare_n, 0
tenth:  dq 0, 100000000
bare_n: db "bare", 0
dev:    db "/dev/unlock", 0
path_set: db "/bin:/usr/bin", 0
m_ask:  db "unlock: passphrase: "
m_ask_n equ $ - m_ask
m_bad:  db "unlock: wrong passphrase", 10
m_bad_n equ $ - m_bad
m_shut: db "unlock: the saved files are not open, so there is no passphrase to check", 10
m_shut_n equ $ - m_shut
m_none: db "unlock: no passphrase: the hardware files stay locked", 10
m_none_n equ $ - m_none
m_run:  db "unlock: cannot run "
m_run_n equ $ - m_run
nl:     db 10

section .bss
pw:     resb 64
tio:    resb 64
        alignb 8
pathbuf: resb 4096 + 256
