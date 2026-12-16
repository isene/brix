; ping: asks a machine whether it answers, four times, a second apart, and says how
; long each answer took. `ping 9.9.9.9`, or `ping -c 2 9.9.9.9` for two times. It takes
; an address in numbers, no name. It ends with 0 if any answer came, else with 1.
; -c3 and -W1 are taken as Linux's ping takes them (an answer always has one second), and
; after two echoes or more the last line is Linux's "rtt min/avg/max/mdev = ...", timed
; by the CPU's own counter: the status bar's bits-ping reads both.
; Build: nasm -f elf64 ping.asm -o ping.o && ld ping.o -o ping
default rel
section .text
global _start
_start: lea r12, [rsp + 16]             ; the first word after the name
        mov r13d, 4                     ; how many times
.opt:   mov rsi, [r12]
        test rsi, rsi
        jz usage
        cmp byte [rsi], '-'
        jne .addr
        mov cl, [rsi + 1]
        add rsi, 2
        add r12, 8
        cmp byte [rsi], 0
        jne .val
        mov rsi, [r12]                  ; the number is the next word
        test rsi, rsi
        jz usage
        add r12, 8
.val:   mov bl, cl
        call number
        jc usage
        cmp byte [rsi], 0
        jne usage
        test eax, eax
        jz usage
        cmp bl, 'W'
        je .opt
        cmp bl, 'c'
        jne usage
        mov r13d, eax
        jmp .opt
.addr:  xor ebp, ebp                    ; four numbers with dots between
        lea rdi, [dest + 4]
.q:     call number
        jc usage
        cmp eax, 255
        ja usage
        stosb
        inc ebp
        cmp ebp, 4
        je .last
        cmp byte [rsi], '.'
        jne usage
        inc rsi
        jmp .q
.last:  cmp byte [rsi], 0
        jne usage
        lea rdi, [astr]                 ; the address as text, for the lines below
        xor ebp, ebp
.a:     movzx eax, byte [dest + 4 + rbp]
        call say_n
        mov al, '.'
        stosb
        inc ebp
        cmp ebp, 4
        jb .a
        mov byte [rdi - 1], 0

        mov eax, 41                     ; socket(AF_INET, SOCK_DGRAM, ICMP): a ping socket
        mov edi, 2
        mov esi, 2
        mov edx, 1
        syscall
        test eax, eax
        js nonet
        mov r14d, eax
        mov [pfd], eax
        xor ebx, ebx                    ; the answers so far
        xor r15d, r15d                  ; the echo's turn
        mov rax, 0x7FEFFFFFFFFFFFFF     ; the biggest number there is
        mov [tmin], rax
        call now
        mov [clk0], rax
        call tsc
        mov [tsc0], rax
.next:  inc r15d
        mov eax, r15d
        xchg al, ah
        mov [msg + 6], ax
        call now
        mov rbp, rax                    ; when it went, in millionths of a second
        call tsc
        mov [tsent], rax
        mov eax, 44                     ; sendto
        mov edi, r14d
        lea rsi, [msg]
        mov edx, 16
        xor r10d, r10d
        lea r8, [dest]
        mov r9d, 16
        syscall
        test rax, rax
        js nonet
.wait:  call now                        ; an answer has a second to come
        sub rax, rbp
        mov ecx, 1000000
        sub rcx, rax
        jbe .none
        mov rax, rcx
        xor edx, edx
        mov ecx, 1000
        div rcx
        lea edx, [rax + 1]
        mov eax, 7                      ; poll
        lea rdi, [pfd]
        mov esi, 1
        syscall
        test eax, eax
        jle .none
        mov eax, 45                     ; recvfrom
        mov edi, r14d
        lea rsi, [buf]
        mov edx, 64
        mov r10d, 0x40                  ; and never wait here
        xor r8d, r8d
        xor r9d, r9d
        syscall
        cmp rax, 8
        jl .wait
        cmp byte [buf], 0
        jne .wait
        mov ax, [buf + 6]               ; an answer to an earlier echo does not count
        cmp ax, [msg + 6]
        jne .wait
        inc ebx
        call tsc                        ; how long, in the counter's steps
        sub rax, [tsent]
        cvtsi2sd xmm0, rax
        movsd xmm1, [tmin]
        minsd xmm1, xmm0
        movsd [tmin], xmm1
        movsd xmm1, [tmax]
        maxsd xmm1, xmm0
        movsd [tmax], xmm1
        movsd xmm1, [tsum]
        addsd xmm1, xmm0
        movsd [tsum], xmm1
        mulsd xmm0, xmm0
        addsd xmm0, [tsq]
        movsd [tsq], xmm0
        call now
        sub rax, rbp
        mov r12, rax
        lea rdi, [obuf]
        lea rsi, [s_from]
        call say_s
        lea rsi, [astr]
        call say_s
        lea rsi, [s_seq]
        call say_s
        mov eax, r15d
        call say_n
        lea rsi, [s_time]
        call say_s
        mov rax, r12                    ; in whole milliseconds: the clock steps by 10
        xor edx, edx
        mov ecx, 1000
        div rcx
        test eax, eax
        jnz .ms
        lea rsi, [s_under]
        call say_s
        mov eax, 10
.ms:    call say_n
        lea rsi, [s_ms]
        call say_s
        call flush
        cmp r15d, r13d
        jae .done
        call now                        ; the rest of the second
        sub rax, rbp
        mov ecx, 1000000
        sub rcx, rax
        jbe .next
        imul rcx, rcx, 1000
        mov qword [ts], 0
        mov [ts + 8], rcx
        mov eax, 35                     ; nanosleep
        lea rdi, [ts]
        xor esi, esi
        syscall
        jmp .next
.none:  lea rdi, [obuf]
        lea rsi, [s_none]
        call say_s
        lea rsi, [astr]
        call say_s
        lea rsi, [s_seq]
        call say_s
        mov eax, r15d
        call say_n
        mov al, 10
        stosb
        call flush
        cmp r15d, r13d
        jb .next
.done:  lea rdi, [obuf]
        mov eax, r15d
        call say_n
        lea rsi, [s_sent]
        call say_s
        mov eax, ebx
        call say_n
        lea rsi, [s_ans]
        call say_s
        call flush
        test ebx, ebx                   ; the times, once the counter's speed is known
        jz .end
        cmp r15d, 2
        jb .end
        call now
        sub rax, [clk0]
        jz .end
        cvtsi2sd xmm6, rax
        call tsc
        sub rax, [tsc0]
        cvtsi2sd xmm0, rax
        divsd xmm6, xmm0                ; xmm6 = millionths of a second a step
        lea rdi, [obuf]
        lea rsi, [s_rtt]
        call say_s
        movsd xmm0, [tmin]
        call say_ms
        cvtsi2sd xmm5, ebx
        movsd xmm4, [tsum]
        divsd xmm4, xmm5                ; the mean
        movsd xmm0, xmm4
        call say_ms
        movsd xmm0, [tmax]
        call say_ms
        movsd xmm0, [tsq]               ; the spread: the root of the mean square, less
        divsd xmm0, xmm5                ; the mean's square
        mulsd xmm4, xmm4
        subsd xmm0, xmm4
        xorpd xmm1, xmm1
        maxsd xmm0, xmm1
        sqrtsd xmm0, xmm0
        call say_ms
        dec rdi                         ; over the last /
        lea rsi, [s_ms]
        call say_s
        call flush
.end:   xor edi, edi
        test ebx, ebx
        setz dil
        mov eax, 60
        syscall

nonet:  lea rsi, [e_net]
        mov edx, e_net_len
        jmp die
usage:  lea rsi, [e_use]
        mov edx, e_use_len
die:    mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 2
        syscall

; number: eax = the number written at rsi, rsi = past it. CF if there is none, or it
; is too big.
number: xor eax, eax
        xor ecx, ecx
.d:     movzx edx, byte [rsi]
        sub edx, '0'
        cmp edx, 9
        ja .e
        imul eax, eax, 10
        add eax, edx
        cmp eax, 100000
        ja .bad
        inc rsi
        inc ecx
        jmp .d
.e:     cmp ecx, 1                      ; CF with no digit
        ret
.bad:   stc
        ret

; now: rax = the time since the machine started, in millionths of a second.
now:    mov eax, 228                    ; clock_gettime, the clock that never jumps
        mov edi, 1
        lea rsi, [ts]
        syscall
        mov rax, [ts + 8]
        xor edx, edx
        mov ecx, 1000
        div rcx
        imul rcx, [ts], 1000000
        add rax, rcx
        ret

tsc:    rdtsc                           ; rax = the CPU's counter
        shl rdx, 32
        or rax, rdx
        ret

; say_ms: xmm0 steps in milliseconds with three decimals, and a /, to rdi.
say_ms: mulsd xmm0, xmm6
        cvtsd2si rax, xmm0
        xor edx, edx
        mov ecx, 1000
        div rcx
        push rdx
        call say_n
        mov al, '.'
        stosb
        pop rax
        mov ecx, 100                    ; three digits, zeros too
.d:     xor edx, edx
        div ecx
        add al, '0'
        stosb
        mov eax, ecx
        mov ecx, 10
        push rdx
        xor edx, edx
        div ecx
        mov ecx, eax
        pop rax
        test ecx, ecx
        jnz .d
        mov al, '/'
        stosb
        ret

say_s:  lodsb                           ; the text at rsi, to rdi
        test al, al
        jz .r
        stosb
        jmp say_s
.r:     ret

say_n:  mov ecx, 10                     ; eax as a number, to rdi
        xor r8d, r8d
.d:     xor edx, edx
        div ecx
        push rdx
        inc r8d
        test eax, eax
        jnz .d
.o:     pop rax
        add al, '0'
        stosb
        dec r8d
        jnz .o
        ret

flush:  lea rsi, [obuf]                 ; write the line that ends at rdi
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        ret

section .rodata
s_from: db "answer from ", 0
s_none: db "no answer from ", 0
s_seq:  db ": seq=", 0
s_time: db " time=", 0
s_ms:   db " ms", 10, 0
s_under: db "under ", 0
s_sent: db " sent, ", 0
s_ans:  db " answered", 10, 0
s_rtt:  db "rtt min/avg/max/mdev = ", 0
e_use:  db "ping: give an address in numbers, as in: ping 9.9.9.9 (or ping -c 2 9.9.9.9)", 10
e_use_len equ $ - e_use
e_net:  db "ping: the network does not take it", 10
e_net_len equ $ - e_net

section .data
dest:   dw 2, 0                         ; a sockaddr_in: AF_INET, no port, the address
        dd 0, 0, 0
msg:    db 8, 0, 0, 0, 0, 0, 0, 0       ; an echo: SlopOS fills in its number and checksum
        db "SlopOS", 0, 0
pfd:    dd 0                            ; for poll: the socket, "something to read"
        dw 1, 0

section .bss
ts:     resq 2
clk0:   resq 1                          ; the clock and the counter at the start
tsc0:   resq 1
tsent:  resq 1                          ; the counter when the echo went
tmin:   resq 1                          ; the times: smallest, biggest, sum, sum of squares
tmax:   resq 1
tsum:   resq 1
tsq:    resq 1
astr:   resb 16
buf:    resb 64
obuf:   resb 128
