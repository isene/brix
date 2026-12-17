; nlink: a test of netlink, as Go's net.Interfaces and glibc's getifaddrs use it to list
; the machine's links and addresses (Syncthing's UPnP needs that list). A
; NETLINK_ROUTE socket binds and getsockname gives AF_NETLINK and a port id. Then
; RTM_GETLINK gives lo, a loopback link with index 1, and RTM_GETADDR gives
; 127.0.0.1/8 on it. Each message of an answer has the request's number and the
; port id, and NLMSG_DONE ends the answer. Then, as gaze's GLib and glibc's
; getaddrinfo need: poll says when an answer waits, recvmsg with MSG_PEEK, MSG_TRUNC and
; no buffer gives its size and leaves it, recvmsg says it came from the kernel (port 0,
; 12 bytes), and with no answer left a read gives EAGAIN, never 0. Last, RTM_GETROUTE
; gives a route. It prints "nlink: " and one letter a check, y when right and n when
; not. The right answer is "nlink: yyyyyyyy".
; "nlink news" binds for news of routes, as GLib's network monitor does, says it waits,
; and reads the first news, which comes when our address changes. It must come alone
; (an NLMSG_DONE after it crashes GLib), from the kernel's port 0, and be a route to
; everywhere: AF_INET, /0. Right is "nlink: news yyy".
; Build: nasm -f elf64 nlink.asm -o nlink.o && ld nlink.o -o nlink
default rel
section .text
global _start
_start:
        cmp qword [rsp], 1
        ja news
        lea r15, [msg + 7]              ; where the next letter goes
        mov eax, 41                     ; 1: socket(AF_NETLINK, SOCK_RAW, NETLINK_ROUTE)
        mov edi, 16
        mov esi, 3
        xor edx, edx
        syscall
        mov [fd], eax
        test eax, eax
        js .n1
        mov edi, eax
        mov eax, 49                     ; bind(fd, {AF_NETLINK}, 12)
        lea rsi, [kern]
        mov edx, 12
        syscall
        test eax, eax
        jnz .n1
        mov dword [len], 12
        mov eax, 51                     ; getsockname
        mov edi, [fd]
        lea rsi, [me]
        lea rdx, [len]
        syscall
        test eax, eax
        jnz .n1
        cmp word [me], 16
        jne .n1
        cmp dword [me + 4], 1           ; a port id that is not 0
        jb .n1
        cmp eax, eax
.n1:    call put
        mov esi, 18                     ; 2: RTM_GETLINK: lo first, index 1, loopback
        call ask
        mov edi, 16                     ; RTM_NEWLINK
        call walk
        jne .n2
        cmp dword [buf + 20], 1         ; ifi_index
        jne .n2
        mov eax, [buf + 24]             ; ifi_flags: IFF_LOOPBACK
        and eax, 8
        cmp eax, 8
        jne .n2
        cmp dword [buf + 36], "lo"      ; IFLA_IFNAME: "lo", a 0, a 0 to pad
.n2:    call put
        mov esi, 22                     ; 3: RTM_GETADDR: 127.0.0.1/8 on index 1
        call ask
        mov edi, 20                     ; RTM_NEWADDR
        call walk
        jne .n3
        cmp word [buf + 16], 2 | (8 << 8)       ; AF_INET, /8
        jne .n3
        cmp dword [buf + 20], 1
        jne .n3
        cmp dword [buf + 36], 0x0100007F        ; IFA_LOCAL, after IFA_ADDRESS
.n3:    call put
        call pollin                     ; 4: nothing asked: poll has no POLLIN
        test eax, eax
        call put
        mov esi, 22                     ; 5: an answer waits: POLLIN, and its size
        call send
        call pollin
        cmp eax, 1
        jne .n5
        mov esi, 0x22                   ; MSG_PEEK | MSG_TRUNC, with no buffer
        call rmsg
        mov r13d, eax
        cmp eax, 20
        jl .n5
        cmp eax, eax
.n5:    call put
        mov qword [iov + 8], BUF        ; 6: all of it, from the kernel's port 0
        xor esi, esi
        call rmsg
        cmp eax, r13d
        jne .n6
        cmp dword [mhdr + 8], 12
        jne .n6
        cmp dword [from], 16
        jne .n6
        cmp dword [from + 4], 0
.n6:    call put
.drain: mov esi, 0x40                   ; 7: then EAGAIN (MSG_DONTWAIT), after Linux's
        call rmsg                       ; own last piece
        test eax, eax
        jg .drain
        cmp eax, -11
        call put
        mov esi, 26                     ; 8: RTM_GETROUTE
        call ask
        mov edi, 24                     ; RTM_NEWROUTE
        call walk
        call put
        mov byte [r15], 10
        lea rdx, [r15 + 1]
        lea rsi, [msg]
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

news:   lea r15, [nmsg + 12]
        mov eax, 41                     ; socket(AF_NETLINK, SOCK_RAW, NETLINK_ROUTE)
        mov edi, 16
        mov esi, 3
        xor edx, edx
        syscall
        mov [fd], eax
        mov edi, eax
        mov eax, 49                     ; bind(fd, {AF_NETLINK, RTMGRP_IPV4_ROUTE}, 12)
        lea rsi, [grp]
        mov edx, 12
        syscall
        mov eax, 1
        mov edi, 1
        lea rsi, [wmsg]
        mov edx, WMSG
        syscall
        mov qword [iov + 8], BUF
        xor esi, esi
        call rmsg                       ; it waits for the news
        cmp eax, 16
        jl .n1
        cmp [buf], eax                  ; 1: one message, nothing after it
.n1:    call put
        cmp dword [mhdr + 8], 12        ; 2: from the kernel's port 0
        jne .n2
        cmp dword [from], 16
        jne .n2
        cmp dword [from + 4], 0
.n2:    call put
        mov ax, [buf + 4]               ; 3: RTM_NEWROUTE or RTM_DELROUTE,
        sub ax, 24
        cmp ax, 1
        ja .n3
        cmp word [buf + 16], 2          ; AF_INET, to everywhere (/0)
.n3:    call put
        mov byte [r15], 10
        lea rdx, [r15 + 1]
        lea rsi, [nmsg]
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; ask: esi = a request type. It goes out as a dump with number 7, and the answer is
; read into buf until a piece of it ends with NLMSG_DONE (Linux sends that one
; alone); eax = its length.
ask:    call send
        jmp recv
send:   mov [req + 4], si
        mov eax, 44                     ; sendto(fd, req, 17, 0, {AF_NETLINK}, 12)
        mov edi, [fd]
        lea rsi, [req]
        mov edx, REQ
        xor r10d, r10d
        lea r8, [kern]
        mov r9d, 12
        syscall
        ret
recv:   xor r12d, r12d                  ; r12 = the length read so far
.rd:    mov eax, 45                     ; recvfrom(fd, buf + r12, the room left, 0, 0, 0)
        mov edi, [fd]
        lea rsi, [buf + r12]
        mov edx, BUF
        sub edx, r12d
        xor r10d, r10d
        xor r8d, r8d
        xor r9d, r9d
        syscall
        test eax, eax
        jle .out
        lea rsi, [buf + r12]            ; look through the new piece for NLMSG_DONE
        add r12d, eax
        lea rdx, [buf + r12]
.s:     cmp word [rsi + 4], 3
        je .out
        mov ecx, [rsi]
        cmp ecx, 16
        jb .out
        add ecx, 3
        and ecx, ~3
        add rsi, rcx
        cmp rsi, rdx
        jb .s
        jmp .rd
.out:   mov eax, r12d
        ret

; walk: eax = an answer's length in buf, edi = the type its first message must have.
; ZF set when it has, every message has number 7 and our port id, and the last one
; is NLMSG_DONE.
walk:   test eax, eax
        jle .no
        lea rsi, [buf]
        lea rdx, [buf + rax]
        cmp [rsi + 4], di
        jne .r
.m:     cmp dword [rsi + 8], 7
        jne .r
        mov ecx, [me + 4]
        cmp [rsi + 12], ecx
        jne .r
        cmp word [rsi + 4], 3           ; NLMSG_DONE: it must end the answer
        je .done
        mov ecx, [rsi]
        cmp ecx, 16
        jb .r                           ; ZF is clear: a length under 16
        add ecx, 3
        and ecx, ~3
        add rsi, rcx
        cmp rsi, rdx
        jb .m
.no:    test rsp, rsp                   ; ZF clear: no NLMSG_DONE
.r:     ret
.done:  add rsi, 20
        cmp rsi, rdx
        ret

; pollin: eax = 1 when poll says POLLIN at once, else 0.
pollin: mov eax, [fd]
        mov [pfd], eax
        mov dword [pfd + 4], 1
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        xor edx, edx
        syscall
        movzx eax, word [pfd + 6]
        and eax, 1
        ret

; rmsg: esi = flags. recvmsg into buf, the sender's address into from.
rmsg:   lea rax, [from]
        mov dword [from], -1
        mov dword [from + 4], -1
        mov [mhdr], rax
        mov qword [mhdr + 8], 128
        lea rax, [iov]
        mov [mhdr + 16], rax
        mov qword [mhdr + 24], 1
        mov qword [mhdr + 32], 0
        mov qword [mhdr + 40], 0
        lea rax, [buf]
        mov [iov], rax
        mov edx, esi
        mov edi, [fd]
        lea rsi, [mhdr]
        mov eax, 47
        syscall
        ret

put:    mov cl, 'y'                     ; the next letter: y when ZF is set
        je .p
        mov cl, 'n'
.p:     mov [r15], cl
        inc r15
        ret

section .data
msg:    db "nlink: nnnnnnnn", 10
nmsg:   db "nlink: news nnn", 10
wmsg:   db "nlink: waiting for news", 10
WMSG    equ $ - wmsg
grp:    dw 16, 0                        ; sockaddr_nl: port 0, RTMGRP_IPV4_ROUTE
        dd 0, 0x40
kern:   dw 16                           ; sockaddr_nl: AF_NETLINK, the kernel's port 0
        dw 0
        dd 0, 0
req:    dd REQ                          ; nlmsghdr: length,
        dw 0                            ; type (ask sets it),
        dw 0x301                        ; NLM_F_REQUEST | NLM_F_DUMP,
        dd 7, 0                         ; number, port id;
        db 0, 0, 0, 0                   ; rtgenmsg: AF_UNSPEC
REQ     equ 17
BUF     equ 65536

section .bss
fd:     resd 1
len:    resd 1
me:     resb 12
pfd:    resd 2
from:   resb 128
iov:    resq 2
mhdr:   resq 7
buf:    resb BUF
