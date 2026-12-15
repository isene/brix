; net: a test program for TCP and UDP. It connects to 10.0.2.100 port 80, where the
; test has QEMU start cat for each connection, sends 256 KiB through it and checks that
; every byte comes back in order. The rings on the way hold 64 KiB, so this only works
; when each end tells the other how much room it has left. Then it sends two UDP
; datagrams at once (sendmmsg, as glibc asks for names) to 10.0.2.2 port 47123, where
; the test echoes them, and checks what comes back and from where. Last it listens on
; port 7, which the test reaches through QEMU, and sends back the line that comes in.
; A TCP listener and a UDP socket on 127.0.0.1 port 8 must get nothing meanwhile,
; though the test sends to port 8 through QEMU too.
; Build: nasm -f elf64 net.asm -o net.o && ld net.o -o net
SIZE    equ 256 << 10
ECHO    equ 47123

default rel
section .text
global _start
_start:
        mov r15b, 's'
        mov eax, 41                     ; socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0)
        mov edi, 2
        mov esi, 1 | 0x800
        xor edx, edx
        syscall
        test rax, rax
        js fail
        mov [pfd], eax
        mov r15b, 'c'
        mov edi, eax
        mov eax, 42                     ; connect: on its way
        lea rsi, [addr]
        mov edx, 16
        syscall
        cmp rax, -115                   ; EINPROGRESS
        jne fail
        mov word [pfd + 4], 4           ; POLLOUT, once it is connected
        call ready
        test byte [pfd + 6], 0x18       ; and not an error or a hangup
        jnz fail
        mov r15b, 'e'
        mov eax, 55                     ; getsockopt(fd, SOL_SOCKET, SO_ERROR): none
        mov edi, [pfd]
        mov esi, 1
        mov edx, 4
        lea r10, [err]
        lea r8, [len]
        syscall
        test rax, rax
        jnz fail
        cmp dword [err], 0
        jne fail
        mov r15b, 't'
        mov edi, [pfd]                  ; SO_TYPE: a stream
        call type
        cmp eax, 1
        jne fail
        mov eax, 41                     ; and a UDP socket: datagrams
        mov edi, 2
        mov esi, 2
        xor edx, edx
        syscall
        mov edi, eax
        call type
        cmp eax, 2
        jne fail
        mov eax, 3                      ; close it
        syscall
        mov r15b, 'n'
        mov eax, 52                     ; getpeername: 10.0.2.100 port 80
        mov edi, [pfd]
        lea rsi, [peer]
        lea rdx, [len]
        syscall
        test rax, rax
        jnz fail
        mov rax, [addr]
        cmp [peer], rax
        jne fail
        xor ecx, ecx                    ; the bytes to send: 0 to 250, again and again
        mov ebx, 251
.fill:  mov eax, ecx
        xor edx, edx
        div ebx
        mov [out + rcx], dl
        inc ecx
        cmp ecx, SIZE
        jb .fill
        mov r15b, 'x'
        xor r12d, r12d                  ; sent
        xor r13d, r13d                  ; come back
.loop:  cmp r13d, SIZE
        jae .check
        mov word [pfd + 4], 1           ; POLLIN, and POLLOUT while bytes are left to send
        cmp r12d, SIZE
        jae .w
        mov word [pfd + 4], 5
.w:     call ready
        test byte [pfd + 6], 0x18
        jnz fail
        test byte [pfd + 6], 4
        jz .rd
        mov eax, 1                      ; write what it takes
        mov edi, [pfd]
        lea rsi, [out + r12]
        mov edx, SIZE
        sub edx, r12d
        syscall
        test rax, rax
        jle .rd
        add r12d, eax
.rd:    test byte [pfd + 6], 1
        jz .loop
        xor eax, eax                    ; read what came
        mov edi, [pfd]
        lea rsi, [in + r13]
        mov edx, SIZE
        sub edx, r13d
        syscall
        test rax, rax
        jle fail
        add r13d, eax
        jmp .loop
.check: mov r15b, 'd'
        lea rsi, [out]
        lea rdi, [in]
        mov ecx, SIZE
        repe cmpsb
        jne fail
        mov eax, 3                      ; close
        mov edi, [pfd]
        syscall
        mov eax, 1
        mov edi, 1
        lea rsi, [ok]
        mov edx, ok_len
        syscall
        mov r15b, 'u'
        mov eax, 41                     ; socket(AF_INET, SOCK_DGRAM | SOCK_NONBLOCK, 0)
        mov edi, 2
        mov esi, 2 | 0x800
        xor edx, edx
        syscall
        test rax, rax
        js fail
        mov [pfd], eax
        mov r15b, 'b'
        mov edi, eax
        mov eax, 42                     ; connect: where datagrams go
        lea rsi, [echo]
        mov edx, 16
        syscall
        test rax, rax
        jnz fail
        mov r15b, 'g'
        mov dword [len], 16
        mov eax, 51                     ; getsockname: 10.0.2.15 and a port
        mov edi, [pfd]
        lea rsi, [peer]
        lea rdx, [len]
        syscall
        test rax, rax
        jnz fail
        cmp dword [peer + 4], 0x0F02000A
        jne fail
        cmp word [peer + 2], 0
        je fail
        mov r15b, 'm'
        mov eax, 307                    ; sendmmsg: both at once
        mov edi, [pfd]
        lea rsi, [msgs]
        mov edx, 2
        xor r10d, r10d
        syscall
        cmp rax, 2
        jne fail
        cmp dword [msgs + 56], 4        ; each says how much went
        jne fail
        lea r12, [d1]                   ; what each should bring back
        call dgram
        lea r12, [d2]
        call dgram
        mov eax, 3
        mov edi, [pfd]
        syscall
        lea rsi, [uok]
        mov edx, uok_len
        call put
        mov r15b, 'l'                   ; a listener and a UDP socket on 127.0.0.1 port 8
        mov eax, 41
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test rax, rax
        js fail
        mov [lfd], eax
        mov edi, eax
        mov eax, 49                     ; bind
        lea rsi, [lo8]
        mov edx, 16
        syscall
        test rax, rax
        jnz fail
        mov eax, 50                     ; listen
        mov edi, [lfd]
        mov esi, 4
        syscall
        test rax, rax
        jnz fail
        mov eax, 41                     ; socket(AF_INET, SOCK_DGRAM, 0)
        mov edi, 2
        mov esi, 2
        xor edx, edx
        syscall
        test rax, rax
        js fail
        mov [lfd + 8], eax
        mov edi, eax
        mov eax, 49
        lea rsi, [lo8]
        mov edx, 16
        syscall
        test rax, rax
        jnz fail
        mov r15b, 'S'
        mov eax, 41                     ; socket(AF_INET, SOCK_STREAM, 0)
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test rax, rax
        js fail
        mov [pfd], eax
        mov r15b, 'B'
        mov edi, eax
        mov eax, 49                     ; bind: port 7
        lea rsi, [srv]
        mov edx, 16
        syscall
        test rax, rax
        jnz fail
        mov r15b, 'L'
        mov eax, 50                     ; listen
        mov edi, [pfd]
        mov esi, 4
        syscall
        test rax, rax
        jnz fail
        lea rsi, [lok]
        mov edx, lok_len
        call put
        mov r15b, 'W'
        mov word [pfd + 4], 1           ; someone connects
        call ready
        mov r15b, 'A'
        mov dword [len], 16
        mov eax, 43                     ; accept, with who it is
        mov edi, [pfd]
        lea rsi, [peer]
        lea rdx, [len]
        syscall
        test rax, rax
        js fail
        mov ebx, [pfd]
        mov [pfd], eax
        cmp dword [len], 16
        jne fail
        cmp word [peer], 2
        jne fail
        cmp dword [peer + 4], 0x0202000A        ; 10.0.2.2: QEMU, for the test
        jne fail
        mov r15b, 'G'                   ; a line first, before the other end has acked
        mov eax, 1                      ; our SYN, as an ssh server sends its version
        mov edi, [pfd]
        lea rsi, [hello]
        mov edx, hello_len
        syscall
        cmp rax, hello_len
        jne fail
        mov r15b, 'R'
        lea r12, [in + 6]               ; after "echo: "
.line:  mov word [pfd + 4], 1
        call ready
        xor eax, eax                    ; read
        mov edi, [pfd]
        mov rsi, r12
        mov edx, 64
        syscall
        test rax, rax
        jle fail
        add r12, rax
        cmp byte [r12 - 1], 10
        jne .line
        mov eax, [epre]
        mov [in], eax
        mov ax, [epre + 4]
        mov [in + 4], ax
        mov r15b, 'E'
        mov eax, 1                      ; write it back
        mov edi, [pfd]
        lea rsi, [in]
        mov rdx, r12
        sub rdx, rsi
        mov r13, rdx
        syscall
        cmp rax, r13
        jne fail
        mov eax, 3
        mov edi, [pfd]
        syscall
        mov eax, 3
        mov edi, ebx
        syscall
        lea rsi, [sok]
        mov edx, sok_len
        call put
        mov r15b, 'P'                   ; port 8 on 127.0.0.1 got nothing
        mov eax, 7                      ; poll, without waiting
        lea rdi, [lfd]
        mov esi, 2
        xor edx, edx
        syscall
        test rax, rax
        jnz fail
        lea rsi, [look]
        mov edx, look_len
        xor ebx, ebx
        jmp say

; dgram: wait for a datagram, read it with recvfrom and check that it reads as the
; 4 bytes at r12 and came from the echo.
dgram:  mov r15b, 'r'
        mov word [pfd + 4], 1
        call ready
        mov dword [len], 16
        mov eax, 45                     ; recvfrom(fd, buf, n, 0, addr, len)
        mov edi, [pfd]
        lea rsi, [in]
        mov edx, 64
        xor r10d, r10d
        lea r8, [peer]
        lea r9, [len]
        syscall
        cmp rax, 4
        jne fail
        mov eax, [r12]
        cmp [in], eax
        jne fail
        mov r15b, 'f'
        mov rax, [echo]
        cmp [peer], rax
        jne fail
        cmp dword [len], 16
        jne fail
        ret

; ready: poll pfd for 5 s at most; it fails unless the fd is ready.
ready:  mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 5000
        syscall
        cmp rax, 1
        jne fail
        ret

; type: eax = getsockopt(edi, SOL_SOCKET, SO_TYPE). Keeps edi.
type:   mov eax, 55
        mov esi, 1
        mov edx, 3
        lea r10, [err]
        lea r8, [len]
        syscall
        mov eax, [err]
        ret

fail:   mov [no + no_len - 2], r15b
        lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
put:    mov edi, 1                      ; write rsi, rdx bytes
        mov eax, 1
        syscall
        ret

say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 60                     ; exit
        syscall

section .data
addr:   dw 2, 0x5000                    ; AF_INET, port 80 as the wire has it
        db 10, 0, 2, 100
        dq 0
len:    dd 16
pfd:    dd 0
        dw 0, 0
echo:   dw 2, (ECHO >> 8) | ((ECHO & 255) << 8)
        db 10, 0, 2, 2
        dq 0
d1:     db "one!"
d2:     db "two!"
iov1:   dq d1, 4
iov2:   dq d2, 4
msgs:   dq 0, 0, iov1, 1, 0, 0, 0, 0    ; two mmsghdr: a msghdr, then msg_len
        dq 0, 0, iov2, 1, 0, 0, 0, 0
ok:     db "net: 256 KiB went to cat and came back in order", 10
ok_len  equ $ - ok
uok:    db "net: two UDP datagrams went out at once and came back", 10
uok_len equ $ - uok
srv:    dw 2, 0x0700                    ; port 7, from any address
        dd 0
        dq 0
epre:   db "echo: "
hello:  db "slop: hello", 10
hello_len equ $ - hello
lok:    db "net: listening on port 7", 10
lok_len equ $ - lok
sok:    db "net: a connection came in on port 7 and its line went back", 10
sok_len equ $ - sok
look:   db "net: nothing from the network reached 127.0.0.1 port 8", 10
look_len equ $ - look
lo8:    dw 2, 0x0800                    ; port 8 on 127.0.0.1
        db 127, 0, 0, 1
        dq 0
lfd:    dd 0                            ; two pollfd: the listener, the UDP socket
        dw 1, 0
        dd 0
        dw 1, 0
no:     db "net: failed at ?", 10
no_len  equ $ - no

section .bss
err:    resd 1
peer:   resb 16
out:    resb SIZE
in:     resb SIZE
