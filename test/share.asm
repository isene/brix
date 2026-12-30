; share: a test program for what WebKit's helpers need from the linux brick. A child
; gets two fds through a socket: a memfd and an eventfd. It maps the memfd, reads what
; the parent wrote there, writes back, and wakes the parent through the eventfd.
; First a vfork child (clone with CLONE_VM and CLONE_VFORK, as posix_spawn does) must
; have run before its parent goes on, an fd a thread opens must be its program's, a
; thread that spins must let another run, and a SOCK_SEQPACKET socket must keep each
; packet apart. sysinfo must tell the memory, sched_getaffinity one CPU,
; /proc/self/maps must open, a timerfd must fire once, and pwrite must leave the
; file position alone. A shared map of that file that may run code gets EPERM.
; A terminal from /dev/ptmx must keep a typed line until Enter,
; take back a byte on Backspace, show what is typed, and end on Ctrl-D.
; Last it deletes /bin/bigmem and moves /bin/stripconf to /tmp,
; so the test can check that both stay gone after a restart.
; Build: nasm -f elf64 share.asm -o share.o && ld share.o -o share
SIZE    equ 4 << 20

default rel
section .text
global _start
_start:
        mov r15b, 'v'
        mov eax, 56                     ; clone(CLONE_VM | CLONE_VFORK | SIGCHLD, stack)
        mov edi, 0x4111
        lea rsi, [vstack + 4096]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test rax, rax
        jz vchild
        js fail
        cmp byte [vflag], 1             ; it ran first
        jne fail
        mov edi, eax
        mov eax, 61                     ; wait4(it, &status, 0, 0)
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        cmp dword [status], 0
        jne fail
        mov r15b, 't'
        mov eax, 56                     ; clone(VM, FS, FILES, SIGHAND, THREAD, stack)
        mov edi, 0x10f00
        lea rsi, [vstack + 4096]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test rax, rax
        jz tchild
        js fail
.tw:    mov eax, [tfd]                ; wait for the fd it opens
        test eax, eax
        jnz .tgot
        mov eax, 202                    ; futex(&tfd, FUTEX_WAIT, 0, NULL)
        lea rdi, [tfd]
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
        jmp .tw
.tgot:  lea edi, [rax - 1]
        mov eax, 1                      ; write to it: the thread's fd is ours too
        lea rsi, [one]
        mov edx, 8
        syscall
        cmp rax, 8
        jne fail
        mov r15b, 's'
        mov eax, 56                     ; a thread that sets sflag
        mov edi, 0x10f00
        lea rsi, [sstack + 4096]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test rax, rax
        jz schild
        js fail
.spin:  cmp byte [sflag], 0             ; no system call: only a timer tick lets it run
        je .spin
        mov r15b, 'a'
        mov eax, 53                     ; socketpair(AF_UNIX, SOCK_SEQPACKET, 0, sv)
        mov edi, 1
        mov esi, 5 | 0x80000
        xor edx, edx
        lea r10, [sv]
        syscall
        test rax, rax
        jnz fail
        mov r15b, 'p'
        mov eax, 20                     ; writev(sv[0], "ab", "c"): one packet of 3
        mov edi, [sv]
        lea rsi, [piov]
        mov edx, 2
        syscall
        cmp rax, 3
        jne fail
        mov eax, 1                      ; write(sv[0], "de"): a second packet
        mov edi, [sv]
        lea rsi, [pkt + 3]
        mov edx, 2
        syscall
        cmp rax, 2
        jne fail
        mov edi, 3                      ; each read takes one packet
        call pread
        mov edi, 2
        call pread
        mov r15b, 'm'
        mov eax, 99                     ; sysinfo: how much memory there is
        lea rdi, [sbuf]
        syscall
        test rax, rax
        jnz fail
        cmp qword [sbuf + 32], 0        ; totalram
        je fail
        cmp dword [sbuf + 104], 1       ; mem_unit
        jne fail
        mov eax, 204                    ; sched_getaffinity: 8 bytes written, CPU 0 alone
        xor edi, edi
        mov esi, 128
        lea rdx, [sbuf]
        syscall
        cmp rax, 8
        jne fail
        cmp qword [sbuf], 1
        jne fail
        mov eax, 204                    ; room for less than 8 bytes: EINVAL
        mov esi, 4
        syscall
        cmp rax, -22
        jne fail
        mov r15b, 'r'
        mov eax, 2                      ; open /proc/self/maps: glibc finds its stack there
        lea rdi, [maps]
        xor esi, esi
        syscall
        test rax, rax
        js fail
        mov edi, eax
        xor eax, eax                    ; read a line of it
        lea rsi, [sbuf]
        mov edx, 128
        syscall
        test rax, rax
        jle fail
        mov r15b, 'i'
        mov eax, 283                    ; timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK)
        mov edi, 1
        mov esi, 0x800
        syscall
        test rax, rax
        js fail
        mov [pfd], eax
        call tread                      ; not set yet: nothing to read
        cmp rax, -11
        jne fail
        mov eax, 286                    ; timerfd_settime(fd, 0, 20 ms from now, NULL)
        mov edi, [pfd]
        xor esi, esi
        lea rdx, [its]
        xor r10d, r10d
        syscall
        test rax, rax
        jnz fail
        mov eax, 7                      ; poll: it fires within 1 s
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 1000
        syscall
        cmp rax, 1
        jne fail
        call tread                      ; it fired once
        cmp rax, 8
        jne fail
        cmp qword [count], 1
        jne fail
        call tread                      ; and only once
        cmp rax, -11
        jne fail
        mov r15b, 'w'
        mov eax, 2                      ; open("pw.tmp", O_RDWR | O_CREAT | O_TRUNC)
        lea rdi, [pwname]
        mov esi, 0x242
        mov edx, 0o600
        syscall
        test rax, rax
        js fail
        mov r12d, eax
        mov eax, 1                      ; write "abcd"
        mov edi, r12d
        lea rsi, [pkt]
        mov edx, 4
        syscall
        cmp rax, 4
        jne fail
        mov eax, 18                     ; pwrite(fd, "x", 1, 1)
        mov edi, r12d
        lea rsi, [xbyte]
        mov edx, 1
        mov r10d, 1
        syscall
        cmp rax, 1
        jne fail
        mov eax, 1                      ; write "e": it goes at the end still
        mov edi, r12d
        lea rsi, [pkt + 4]
        mov edx, 1
        syscall
        cmp rax, 1
        jne fail
        mov eax, 17                     ; pread(fd, sbuf, 8, 0) gives "axcde"
        mov edi, r12d
        lea rsi, [sbuf]
        mov edx, 8
        xor r10d, r10d
        syscall
        cmp rax, 5
        jne fail
        cmp dword [sbuf], 'axcd'
        jne fail
        cmp byte [sbuf + 4], 'e'
        jne fail
        mov r15b, 'X'
        mov eax, 9                      ; mmap(0, 4096, PROT_READ | PROT_EXEC, MAP_SHARED, fd, 0)
        xor edi, edi
        mov esi, 4096
        mov edx, 5
        mov r10d, 1
        mov r8d, r12d
        xor r9d, r9d
        syscall
        cmp rax, -1                     ; EPERM, as on a noexec disk
        jne fail
        mov eax, 87                     ; unlink it
        lea rdi, [pwname]
        syscall
        mov eax, 57                     ; fork
        syscall
        test rax, rax
        jz child
        js fail

        mov r15b, 'b'                   ; the parent makes both fds after the fork,
        mov eax, 290                    ; so the child can only have them by passing
        xor edi, edi                    ; eventfd2(0, 0)
        xor esi, esi
        syscall
        test rax, rax
        js fail
        mov [fds + 4], eax
        mov r15b, 'c'
        mov eax, 319                    ; memfd_create(name, MFD_CLOEXEC)
        lea rdi, [name]
        mov esi, 1
        syscall
        test rax, rax
        js fail
        mov [fds], eax
        mov edi, eax
        mov eax, 77                     ; ftruncate
        mov esi, SIZE
        syscall
        test rax, rax
        jnz fail
        mov edi, [fds]
        call map
        mov rbx, rax
        mov byte [rbx + 1], 'P'
        mov r15b, 'd'
        mov eax, 46                     ; sendmsg: one byte and the two fds
        mov edi, [sv]
        lea rsi, [smsg]
        xor edx, edx
        syscall
        cmp rax, 1
        jne fail
        mov r15b, 'e'
        mov eax, 7                      ; poll the eventfd, 3 s at most
        lea rdi, [pfd]
        mov ecx, [fds + 4]
        mov [rdi], ecx
        mov esi, 1
        mov edx, 3000
        syscall
        cmp rax, 1
        jne fail
        mov eax, 0                      ; read the count
        mov edi, [fds + 4]
        lea rsi, [count]
        mov edx, 8
        syscall
        cmp rax, 8
        jne fail
        cmp qword [count], 1
        jne fail
        mov r15b, 'f'
        cmp byte [rbx], 'S'             ; what the child wrote, at both ends
        jne fail
        cmp byte [rbx + SIZE - 1], 'E'
        jne fail
        mov r15b, 'g'
        mov eax, 61                     ; wait4(-1, &status, 0, 0)
        mov rdi, -1
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        cmp dword [status], 0
        jne fail
        mov r15b, 'P'
        mov eax, 2                      ; open /dev/ptmx
        lea rdi, [ptmx]
        mov esi, 2
        syscall
        test rax, rax
        js fail
        mov r12d, eax
        mov eax, 16                     ; ioctl TIOCGPTN: its number
        mov edi, r12d
        mov esi, 0x80045430
        lea rdx, [count]
        syscall
        test rax, rax
        jnz fail
        mov eax, [count]
        add al, '0'
        mov [ptsn], al
        mov eax, 2                      ; open its slave
        lea rdi, [pts]
        mov esi, 2
        syscall
        test rax, rax
        js fail
        mov r13d, eax
        mov r15b, 'T'
        mov eax, 1                      ; type "ab", Backspace, "c", Enter
        mov edi, r12d
        lea rsi, [typed]
        mov edx, typed_len
        syscall
        cmp rax, typed_len
        jne fail
        xor eax, eax                    ; the slave reads the line
        mov edi, r13d
        lea rsi, [sbuf]
        mov edx, 64
        syscall
        cmp rax, 3
        jne fail
        cmp word [sbuf], "ac"
        jne fail
        cmp byte [sbuf + 2], 10
        jne fail
        mov r15b, 'O'
        xor eax, eax                    ; the master reads what showed
        mov edi, r12d
        lea rsi, [sbuf]
        mov edx, 64
        syscall
        cmp rax, shown_len
        jne fail
        mov rax, [shown]
        cmp [sbuf], rax
        jne fail
        mov r15b, 'D'
        mov eax, 1                      ; Ctrl-D on an empty line
        mov edi, r12d
        lea rsi, [ctrld]
        mov edx, 1
        syscall
        xor eax, eax                    ; reads 0: the end
        mov edi, r13d
        lea rsi, [sbuf]
        mov edx, 64
        syscall
        test rax, rax
        jnz fail
        mov eax, 3
        mov edi, r13d
        syscall
        mov eax, 3
        mov edi, r12d
        syscall
        mov r15b, 'u'
        mov eax, 87                     ; unlink
        lea rdi, [bigmem]
        syscall
        test rax, rax
        jnz fail
        mov r15b, 'n'
        mov eax, 82                     ; rename
        lea rdi, [strip]
        lea rsi, [stript]
        syscall
        test rax, rax
        jnz fail
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

vchild: mov byte [vflag], 1
        mov eax, 60                     ; exit(0)
        xor edi, edi
        syscall

tchild: mov eax, 290                    ; eventfd2(0, 0)
        xor edi, edi
        xor esi, esi
        syscall
        inc eax
        mov [tfd], eax
        mov eax, 202                    ; futex(&tfd, FUTEX_WAKE, 1)
        lea rdi, [tfd]
        mov esi, 1
        mov edx, 1
        syscall
        mov eax, 60                     ; exit: this thread alone
        xor edi, edi
        syscall

schild: mov byte [sflag], 1
        mov eax, 60                     ; exit: this thread alone
        xor edi, edi
        syscall

child:  mov r15b, 'h'
        mov eax, 47                     ; recvmsg: the byte and the fds
        mov edi, [sv + 4]
        lea rsi, [rmsg]
        xor edx, edx
        syscall
        cmp rax, 1
        jne .no
        cmp qword [rmsg + 40], 24       ; room for two fds was used
        jne .no
        cmp dword [cbuf + 12], 1        ; SCM_RIGHTS
        jne .no
        mov edi, [cbuf + 16]
        call map
        cmp byte [rax + 1], 'P'
        jne .no
        mov byte [rax], 'S'
        mov byte [rax + SIZE - 1], 'E'
        mov eax, 1                      ; write 1 to the eventfd
        mov edi, [cbuf + 20]
        lea rsi, [one]
        mov edx, 8
        syscall
        xor edi, edi
        jmp .end
.no:    mov edi, 1
.end:   mov eax, 60
        syscall

; pread: read sv[1] with room for 32 bytes; it fails unless that gives edi bytes.
pread:  push rdi
        xor eax, eax
        mov edi, [sv + 4]
        lea rsi, [cbuf]
        mov edx, 32
        syscall
        pop rdi
        cmp rax, rdi
        jne fail
        ret

; tread: read the timer in pfd into count.
tread:  xor eax, eax
        mov edi, [pfd]
        lea rsi, [count]
        mov edx, 8
        syscall
        ret

; map: edi = a memfd. rax = SIZE bytes of it, shared, or it fails.
map:    mov r8d, edi
        xor edi, edi
        mov esi, SIZE
        mov edx, 3                      ; read, write
        mov r10d, 1                     ; MAP_SHARED
        xor r9d, r9d
        mov eax, 9
        syscall
        cmp rax, -4096
        ja fail
        ret

fail:   mov [no + no_len - 2], r15b
        lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 60                     ; exit
        syscall

section .data
name:   db "share", 0
maps:   db "/proc/self/maps", 0
pwname: db "pw.tmp", 0
ptmx:   db "/dev/ptmx", 0
pts:    db "/dev/pts/"
ptsn:   db "0", 0
typed:  db "ab", 127, "c", 13
typed_len equ $ - typed
shown:  db "ab", 8, " ", 8, "c", 13, 10
shown_len equ $ - shown
ctrld:  db 4
bigmem: db "/bin/bigmem", 0
strip:  db "/bin/stripconf", 0
stript: db "/tmp/stripconf", 0
one:    dq 1
xbyte:  db "x"
pkt:    db "abcde"
        align 8
piov:   dq pkt, 2, pkt + 2, 1
its:    dq 0, 0, 0, 20000000            ; no repeat, 20 ms
siov:   dq xbyte, 1
riov:   dq rbyte, 1
scm:    dq 24                           ; cmsg_len
        dd 1, 1                         ; SOL_SOCKET, SCM_RIGHTS
fds:    dd 0, 0
smsg:   dq 0, 0, siov, 1, scm, 24, 0
rmsg:   dq 0, 0, riov, 1, cbuf, 32, 0
pfd:    dd 0
        dw 1, 0                         ; POLLIN
ok:     db "share: vfork, threads, spinning, packets, sysinfo, maps, timers, pwrite, fd passing, memfd, eventfd, line mode, unlink and rename work", 10
ok_len  equ $ - ok
no:     db "share: failed at ?", 10
no_len  equ $ - no

section .bss
sv:     resd 2
count:  resq 1
tfd:    resd 1
status: resd 1
rbyte:  resb 1
vflag:  resb 1
sflag:  resb 1
        alignb 8
cbuf:   resb 32
sbuf:   resb 128
vstack: resb 4096
sstack: resb 4096
