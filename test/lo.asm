; lo: a test of connections inside this machine, by 127.0.0.1, as Syncthing's own
; tools reach its web page and ssh -L passes a tunnel on. A child connects to a TCP
; listener on 127.0.0.1 and sends 256 KiB, which the parent checks byte by byte; a
; connect to a port where nothing listens is refused at once; a UDP datagram goes to
; a socket on 127.0.0.1 and comes with that address; recvfrom and recvmsg with
; MSG_DONTWAIT on that empty socket say EAGAIN at once and leave it without
; O_NONBLOCK; 8 UDP sockets bound to port 0 get ports from 32768 up, not one after
; another, so nobody can guess the next, and getsockname says 127.0.0.1. 9: a connection its program closed while its
; bytes wait for room keeps its channels until it goes, so a new connection gets
; none of them; one once did, and read an end of file when the old one went.
; 10: shutdown(SHUT_WR) ends one way only: the other end reads to its end, then
; answers, and the answer comes. It needs
; no network card. It prints "lo: " and one letter a check, y when right and n when
; not. The right answer is "lo: yyyyyyyyyy". An alarm ends it after 10 s, should a
; connection or a read hang.
; Build: nasm -f elf64 lo.asm -o lo.o && ld lo.o -o lo
SIZE    equ 256 << 10
PORT    equ 40009                       ; and the next one, where nothing listens,
                                        ; and the one after, for check 9

default rel
section .text
global _start
_start:
        mov eax, 37                     ; alarm(10)
        mov edi, 10
        syscall
        lea r15, [msg + 4]              ; where the next letter goes
        xor ecx, ecx                    ; the bytes the child sends: i ^ (i >> 8)
.fill:  mov eax, ecx
        shr eax, 8
        xor eax, ecx
        mov [out + rcx], al
        inc ecx
        cmp ecx, SIZE
        jb .fill
        mov eax, 41                     ; 1: a TCP listener on 127.0.0.1
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .n1
        mov [lfd], eax
        mov edi, eax
        mov eax, 49                     ; bind
        lea rsi, [lo9]
        mov edx, 16
        syscall
        test eax, eax
        jnz .n1
        mov eax, 50                     ; listen
        mov edi, [lfd]
        mov esi, 4
        syscall
        test eax, eax
.n1:    call yes_if_z
        cmp byte [r15 - 1], 'n'
        je .print                       ; no listener: the rest cannot run
        mov eax, 57                     ; the child connects and sends it all
        syscall
        test eax, eax
        jnz .parent
        mov eax, 41
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        mov ebx, eax
        mov edi, eax
        mov eax, 42                     ; connect
        lea rsi, [lo9]
        mov edx, 16
        syscall
        test eax, eax
        jnz .cbad
        lea r12, [out]
        mov r13d, SIZE
.wr:    mov eax, 1
        mov edi, ebx
        mov rsi, r12
        mov edx, r13d
        syscall
        test rax, rax
        jle .cbad
        add r12, rax
        sub r13d, eax
        jnz .wr
        mov eax, 3                      ; close: the parent reads to its end
        mov edi, ebx
        syscall
        xor edi, edi
        jmp .cexit
.cbad:  mov edi, 1
.cexit: mov eax, 60
        syscall
.parent:
        mov [kid], eax
        mov dword [len], 16             ; 2: accept, from 127.0.0.1
        mov eax, 43
        mov edi, [lfd]
        lea rsi, [peer]
        lea rdx, [len]
        syscall
        test eax, eax
        js .n2
        mov [afd], eax
        cmp dword [peer + 4], 0x0100007F
.n2:    call yes_if_z
        xor r12d, r12d                  ; 3: 256 KiB come, each byte right
        xor r13d, r13d                  ; 1 once a byte was wrong
.rd:    xor eax, eax
        mov edi, [afd]
        lea rsi, [in]
        mov edx, 65536
        syscall
        test rax, rax
        jle .eof
        xor ecx, ecx
.ck:    lea edx, [r12 + rcx]
        mov r8d, edx
        shr r8d, 8
        xor edx, r8d
        cmp dl, [in + rcx]
        je .same
        mov r13d, 1
.same:  inc ecx
        cmp rcx, rax
        jb .ck
        add r12, rax
        jmp .rd
.eof:   cmp r12d, SIZE
        jne .n3
        test r13d, r13d
.n3:    call yes_if_z
        mov eax, 61                     ; 4: the child connected and wrote it all
        mov edi, [kid]
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        cmp dword [status], 0
        call yes_if_z
        mov eax, 41                     ; 5: the port where nothing listens: refused
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        mov edi, eax
        mov eax, 42
        lea rsi, [lo10]
        mov edx, 16
        syscall
        cmp rax, -111
        call yes_if_z
        mov eax, 41                     ; 6: UDP to a socket on 127.0.0.1
        mov edi, 2
        mov esi, 2
        xor edx, edx
        syscall
        test eax, eax
        js .n6
        mov [ufd], eax
        mov edi, eax
        mov eax, 49
        lea rsi, [lo9]
        mov edx, 16
        syscall
        test eax, eax
        jnz .n6
        mov eax, 41
        mov edi, 2
        mov esi, 2
        xor edx, edx
        syscall
        test eax, eax
        js .n6
        mov edi, eax
        mov eax, 44                     ; sendto
        lea rsi, [dg]
        mov edx, 6
        xor r10d, r10d
        lea r8, [lo9]
        mov r9d, 16
        syscall
        cmp eax, 6
        jne .n6
        mov dword [len], 16
        mov eax, 45                     ; recvfrom, with who sent it
        mov edi, [ufd]
        lea rsi, [in]
        mov edx, 64
        xor r10d, r10d
        lea r8, [peer]
        lea r9, [len]
        syscall
        cmp eax, 6
        jne .n6
        mov eax, [dg]
        cmp [in], eax
        jne .n6
        cmp dword [peer + 4], 0x0100007F
.n6:    call yes_if_z
        mov eax, 45                     ; 7: recvfrom(ufd, MSG_DONTWAIT): EAGAIN
        mov edi, [ufd]
        lea rsi, [in]
        mov edx, 64
        mov r10d, 0x40
        xor r8d, r8d
        xor r9d, r9d
        syscall
        cmp rax, -11
        jne .n7
        mov eax, 47                     ; recvmsg(ufd, mh, MSG_DONTWAIT): EAGAIN
        mov edi, [ufd]
        lea rsi, [mh]
        mov edx, 0x40
        syscall
        cmp rax, -11
        jne .n7
        mov eax, 72                     ; fcntl(ufd, F_GETFL): still no O_NONBLOCK
        mov edi, [ufd]
        mov esi, 3
        syscall
        test eax, 0x800
.n7:    call yes_if_z
        xor ebx, ebx                    ; 8: 8 UDP sockets on port 0: random ports
.p8:    mov eax, 41                     ; socket(AF_INET, SOCK_DGRAM, 0)
        mov edi, 2
        mov esi, 2
        xor edx, edx
        syscall
        test eax, eax
        js .n8
        mov r12d, eax
        mov edi, eax
        mov eax, 49                     ; bind(fd, 127.0.0.1:0)
        lea rsi, [lo0]
        mov edx, 16
        syscall
        test eax, eax
        jnz .n8
        mov dword [len], 16
        mov eax, 51                     ; getsockname: the port it got
        mov edi, r12d
        lea rsi, [peer]
        lea rdx, [len]
        syscall
        test eax, eax
        jnz .n8
        cmp dword [peer + 4], 0x0100007F        ; and 127.0.0.1, not the card's address
        jne .n8
        movzx eax, word [peer + 2]
        xchg al, ah
        cmp eax, 32768
        jb .n8                          ; ZF is clear: below 32768
        mov [ports + rbx * 4], eax
        inc ebx
        cmp ebx, 8
        jb .p8
        xor ecx, ecx                    ; ecx = the steps of 1 from one to the next
        mov ebx, 1
.s8:    mov eax, [ports + rbx * 4]
        sub eax, [ports + rbx * 4 - 4]
        cmp eax, 1
        jne .o8
        inc ecx
.o8:    inc ebx
        cmp ebx, 8
        jb .s8
        cmp ecx, 7                      ; all 7: in order
        setne al
        cmp al, 1
.n8:    call yes_if_z
        mov eax, 35                     ; 9: the connections before end first
        lea rdi, [ms100]
        xor esi, esi
        syscall
        mov eax, 41                     ; a listener on PORT + 2
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .n9
        mov [l2fd], eax
        mov edi, eax
        mov eax, 49
        lea rsi, [lo11]
        mov edx, 16
        syscall
        test eax, eax
        jnz .n9
        mov eax, 50
        mov edi, [l2fd]
        mov esi, 4
        syscall
        test eax, eax
        jnz .n9
        lea rdi, [cfd]                  ; connection A, and its server end
        lea rsi, [sfd]
        call pair9
        jnz .n9
        call fill9                      ; its bytes fill both ends: A's window shuts
        mov eax, 35
        lea rdi, [ms100]
        xor esi, esi
        syscall
        call fill9
        mov eax, 3                      ; the server end closes with bytes to send
        mov edi, [sfd]
        syscall
        mov eax, 3                      ; A closes: its FIN shuts the last end of
        mov edi, [cfd]                  ; the server end's channel in
        syscall
        mov eax, 35
        lea rdi, [ms100]
        xor esi, esi
        syscall
        lea rdi, [bfd]                  ; connection B
        lea rsi, [b2fd]
        call pair9
        jnz .n9
        mov eax, 35                     ; the server end of A tries again after 1 s,
        lea rdi, [ms1500]               ; gets a reset, and goes
        xor esi, esi
        syscall
        xor eax, eax                    ; B's server end has nothing to read yet:
        mov edi, [b2fd]                 ; EAGAIN, not an end of file
        lea rsi, [in]
        mov edx, 64
        syscall
        cmp rax, -11
.n9:    call yes_if_z
        lea rdi, [cfd]                  ; 10: shutdown(SHUT_WR) ends one way only
        lea rsi, [sfd]
        call pair9
        jnz .n10
        mov eax, 1                      ; "ab", then the end
        mov edi, [cfd]
        lea rsi, [abc]
        mov edx, 2
        syscall
        cmp eax, 2
        jne .n10
        mov eax, 48                     ; shutdown(cfd, SHUT_WR)
        mov edi, [cfd]
        mov esi, 1
        syscall
        test eax, eax
        jnz .n10
        mov edi, [sfd]                  ; the server end reads "ab",
        call rd10
        cmp eax, 2
        jne .n10
        cmp word [in], 'ab'
        jne .n10
        mov edi, [sfd]                  ; then its end
        call rd10
        test rax, rax
        jnz .n10
        mov eax, 1                      ; and answers "c"
        mov edi, [sfd]
        lea rsi, [abc + 2]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .n10
        mov edi, [cfd]                  ; which comes
        call rd10
        cmp eax, 1
        jne .n10
        cmp byte [in], 'c'
.n10:   call yes_if_z
.print: mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msglen
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; pair9: connect to PORT + 2 and accept that connection, nonblocking. The fds go to
; [rdi] and [rsi]. ZF set when both worked.
pair9:
        push rbx
        push r12
        mov rbx, rdi
        mov r12, rsi
        mov eax, 41
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov [rbx], eax
        mov edi, eax
        mov eax, 42
        lea rsi, [lo11]
        mov edx, 16
        syscall
        test eax, eax
        jnz .no
        mov eax, 288                    ; accept4(l2fd, 0, 0, SOCK_NONBLOCK)
        mov edi, [l2fd]
        xor esi, esi
        xor edx, edx
        mov r10d, 0x800
        syscall
        test eax, eax
        js .no
        mov [r12], eax
        xor eax, eax
.no:    pop r12
        pop rbx
        ret

; rd10: edi = an fd: wait up to 1 s for something to read, and read it. rax = what read
; said, or EAGAIN when nothing came.
rd10:
        mov [pfd], edi
        mov dword [pfd + 4], 1          ; POLLIN
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 1000
        syscall
        test eax, eax
        jle .no
        xor eax, eax
        mov edi, [pfd]
        lea rsi, [in]
        mov edx, 64
        syscall
        ret
.no:    mov rax, -11
        ret

; fill9: write to sfd until it is full.
fill9:
        mov eax, 1
        mov edi, [sfd]
        lea rsi, [out]
        mov edx, 65536
        syscall
        test rax, rax
        jg fill9
        ret

; yes_if_z: ZF set: the next letter is y, else n.
yes_if_z:
        mov al, 'n'
        jnz .n
        mov al, 'y'
.n:     mov [r15], al
        inc r15
        ret

section .data
msg:    db "lo: nnnnnnnnnn", 10
msglen  equ $ - msg
lo9:    dw 2, (PORT >> 8) | ((PORT & 255) << 8)
        db 127, 0, 0, 1
        dq 0
lo10:   dw 2, ((PORT + 1) >> 8) | (((PORT + 1) & 255) << 8)
        db 127, 0, 0, 1
        dq 0
lo11:   dw 2, ((PORT + 2) >> 8) | (((PORT + 2) & 255) << 8)
        db 127, 0, 0, 1
        dq 0
lo0:    dw 2, 0                         ; 127.0.0.1, port 0: any
        db 127, 0, 0, 1
        dq 0
dg:     db "dgram!"
iov:    dq in, 64
mh:     dq peer, 16, iov, 1, 0, 0, 0    ; recvmsg's msghdr
ms100:  dq 0, 100000000
abc:    db "abc"
ms1500: dq 1, 500000000

section .bss
lfd:    resd 1
afd:    resd 1
ufd:    resd 1
kid:    resd 1
len:    resd 1
status: resd 1
l2fd:   resd 1
cfd:    resd 1
sfd:    resd 1
bfd:    resd 1
b2fd:   resd 1
pfd:    resq 1
peer:   resb 16
ports:  resd 8
out:    resb SIZE
in:     resb 65536
