; flood: a test of forged SYNs and wrong checksums. It listens on TCP port 9 and UDP
; port 10, says "flood: listening", then waits for a line; by then test/flood.py has
; sent 20 SYNs to port 9 from addresses that never answer, and to port 10 a datagram
; "bad!" with a wrong checksum, then "good" with a right one.
; 1: it connects to itself by 127.0.0.1 and sends a byte; accept must hand out that
;    connection, not a forged one.
; 2: port 10 has "good" and nothing more.
; 3: flood.py connected to port 12 and sent "world" before "hello"; both must wait
;    there, in the right order, though nobody sends "world" a second time.
; 4: a datagram of 1514 bytes to 127.0.0.1 arrives whole.
; It also listens on TCP port 11 and never accepts: flood.py makes 34 connections there.
; Beside them a child connects 4 times to 192.0.2.1 port 7, past the gateway, once
; DHCP gave an address; flood.py reads the 4 SYNs' first numbers.
; The child keeps them open 6 s, as flood.py answers one and sends it 112,000 bytes.
; It prints "flood: " and a letter a check, y when right and n when not: "flood: yyyy"
; is right. An alarm ends it after 10 s, should anything hang.
; Build: nasm -f elf64 flood.asm -o flood.o && ld flood.o -o flood
default rel
section .text
global _start
_start:
        mov eax, 37                     ; alarm(10)
        mov edi, 10
        syscall
        mov eax, 41                     ; socket(AF_INET, SOCK_STREAM, 0)
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov [lfd], eax
        mov edi, eax
        mov eax, 49                     ; bind to port 9 of every address
        lea rsi, [any]
        mov edx, 16
        syscall
        test eax, eax
        jnz .no
        mov eax, 50                     ; listen
        mov edi, [lfd]
        mov esi, 8
        syscall
        test eax, eax
        jnz .no
        mov eax, 41                     ; port 11, where nobody accepts
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov [qfd], eax
        mov edi, eax
        mov eax, 49
        lea rsi, [any11]
        mov edx, 16
        syscall
        test eax, eax
        jnz .no
        mov eax, 50
        mov edi, [qfd]
        mov esi, 8
        syscall
        test eax, eax
        jnz .no
        mov eax, 41                     ; port 12: flood.py sends "world" before "hello"
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov [ofd], eax
        mov edi, eax
        mov eax, 49
        lea rsi, [any12]
        mov edx, 16
        syscall
        test eax, eax
        jnz .no
        mov eax, 50
        mov edi, [ofd]
        mov esi, 8
        syscall
        test eax, eax
        jnz .no
        mov eax, 41                     ; socket(AF_INET, SOCK_DGRAM, 0)
        mov edi, 2
        mov esi, 2
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov [ufd], eax
        mov edi, eax
        mov eax, 49                     ; bind to port 10 of every address
        lea rsi, [any10]
        mov edx, 16
        syscall
        test eax, eax
        jnz .no
        mov eax, 1
        mov edi, 1
        lea rsi, [ready]
        mov edx, readylen
        syscall
        mov eax, 57                     ; fork: the child connects out
        syscall
        test eax, eax
        jz .out4
        xor eax, eax                    ; wait for the line
        xor edi, edi
        lea rsi, [buf]
        mov edx, 64
        syscall
        mov eax, 41                     ; then connect to itself
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .two
        mov [cfd], eax
        mov edi, eax
        mov eax, 42
        lea rsi, [lo]
        mov edx, 16
        syscall
        test eax, eax
        jnz .two
        mov eax, 1                      ; and send a byte
        mov edi, [cfd]
        lea rsi, [zed]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .two
        mov eax, 288                    ; accept4(lfd, 0, 0, SOCK_NONBLOCK)
        mov edi, [lfd]
        xor esi, esi
        xor edx, edx
        mov r10d, 0x800
        syscall
        test eax, eax
        js .two
        mov [pfd], eax                  ; the byte must come to it within 1 s
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 1000
        syscall
        cmp eax, 1
        jne .two
        xor eax, eax
        mov edi, [pfd]
        lea rsi, [buf]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .two
        cmp byte [buf], 'z'
        jne .two
        mov byte [msg + 7], 'y'
.two:   mov eax, [ufd]                  ; 2: one datagram waits,
        mov [pfd], eax
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        xor edx, edx
        syscall
        cmp eax, 1
        jne .three
        xor eax, eax                    ; and it is "good"
        mov edi, [ufd]
        lea rsi, [buf]
        mov edx, 64
        syscall
        cmp eax, 4
        jne .three
        cmp dword [buf], 'good'
        jne .three
        mov eax, 7                      ; and nothing waits after it
        lea rdi, [pfd]
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        jnz .three
        mov byte [msg + 8], 'y'
.three: mov eax, 288                    ; 3: accept4(ofd, 0, 0, SOCK_NONBLOCK)
        mov edi, [ofd]
        xor esi, esi
        xor edx, edx
        mov r10d, 0x800
        syscall
        test eax, eax
        js .no
        mov [pfd], eax
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 1000
        syscall
        cmp eax, 1
        jne .no
        xor eax, eax                    ; both halves wait, in the right order
        mov edi, [pfd]
        lea rsi, [buf]
        mov edx, 64
        syscall
        cmp eax, 10
        jne .no
        mov rax, 'hellowor'
        cmp [buf], rax
        jne .no
        cmp word [buf + 8], 'ld'
        jne .no
        mov byte [msg + 9], 'y'
        mov eax, 41                     ; 4: 1514 bytes to port 10 at 127.0.0.1
        mov edi, 2
        mov esi, 2
        xor edx, edx
        syscall
        test eax, eax
        js .no
        lea rdi, [big]                  ; bytes that differ, so a cut or a shift shows
        mov r12d, eax
        xor ecx, ecx
.f4:    mov eax, ecx
        imul eax, eax, 7
        mov [rdi + rcx], al
        inc ecx
        cmp ecx, 1514
        jb .f4
        mov eax, 44                     ; sendto
        mov edi, r12d
        lea rsi, [big]
        mov edx, 1514
        xor r10d, r10d
        lea r8, [lo10]
        mov r9d, 16
        syscall
        cmp eax, 1514
        jne .no
        mov eax, [ufd]
        mov [pfd], eax
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 1000
        syscall
        cmp eax, 1
        jne .no
        xor eax, eax
        mov edi, [ufd]
        lea rsi, [big + 4096]
        mov edx, 4096
        syscall
        cmp eax, 1514
        jne .no
        lea rsi, [big]
        lea rdi, [big + 4096]
        mov ecx, 1514
        repe cmpsb
        jne .no
        mov byte [msg + 10], 'y'
        jmp .no
.out4:  xor ebx, ebx                    ; ebx = connections on their way
        mov r14d, -1                    ; the first of them
        mov r12d, 100                   ; tries, 100 ms apart
.o4:    mov eax, 41                     ; socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0)
        mov edi, 2
        mov esi, 0x801
        xor edx, edx
        syscall
        test eax, eax
        js .x4
        mov r13d, eax
        mov edi, eax
        mov eax, 42                     ; connect to 192.0.2.1:7
        lea rsi, [past]
        mov edx, 16
        syscall
        mov dword [len], 16
        mov eax, 51                     ; getsockname: an address yet?
        mov edi, r13d
        lea rsi, [buf]
        lea rdx, [len]
        syscall
        cmp dword [buf + 4], 0
        je .c4
        inc ebx
        cmp ebx, 1
        jne .o5
        mov r14d, r13d
.o5:    cmp ebx, 4
        jb .o4
        jmp .x4
.c4:    mov eax, 3                      ; none yet: close it, and 100 ms later again
        mov edi, r13d
        syscall
        mov eax, 35
        lea rdi, [ts]
        xor esi, esi
        syscall
        dec r12d
        jnz .o4
.x4:    mov r12d, 40                    ; 100,000 bytes for the first one: flood.py acks
.w4:    mov eax, 1                      ; none, and counts how many Brix OS sends anyway
        mov edi, r14d
        lea rsi, [big]
        mov edx, 100000
        syscall
        test eax, eax
        jg .s6
        mov eax, 35
        lea rdi, [ts]
        xor esi, esi
        syscall
        dec r12d
        jnz .w4
.s6:    mov eax, 35                     ; they stay open 6 s: flood.py answers one of them
        lea rdi, [ts6]
        xor esi, esi
        syscall
        mov eax, 60
        xor edi, edi
        syscall
.no:    mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msglen
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .data
ready:  db "flood: listening", 10
readylen equ $ - ready
msg:    db "flood: nnnn", 10
msglen  equ $ - msg
zed:    db "z"
any:    dw 2, 9 << 8
        dd 0
        dq 0
any10:  dw 2, 10 << 8
        dd 0
        dq 0
any11:  dw 2, 11 << 8
        dd 0
        dq 0
any12:  dw 2, 12 << 8
        dd 0
        dq 0
lo10:   dw 2, 10 << 8
        db 127, 0, 0, 1
        dq 0
lo:     dw 2, 9 << 8
        db 127, 0, 0, 1
        dq 0
past:   dw 2, 7 << 8
        db 192, 0, 2, 1
        dq 0
ts:     dq 0, 100000000
ts6:    dq 6, 0

section .bss
lfd:    resd 1
ufd:    resd 1
qfd:    resd 1
ofd:    resd 1
cfd:    resd 1
pfd:    resq 1
len:    resd 1
buf:    resb 64
big:    resb 100000
