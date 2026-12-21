; gputest: runs one batch of its own on the graphics chip, through the calls Mesa makes
; (/dev/dri/renderD128). It makes an address space, two objects (the batch and a target),
; names them at 0x100000 and 0x200000, and runs a batch that stores 51090004 in the
; target. It prints what the target has after, or the call that failed.
; Build: nasm -f elf64 gputest.asm -o gputest.o && ld gputest.o -o gputest
default rel
section .text
global _start

%macro CALL 3                   ; ioctl %2 on the words at %3; step %1 if it fails
        mov eax, 16
        mov edi, r12d
        mov esi, %2
        lea rdx, [%3]
        syscall
        mov r9d, %1
        test rax, rax
        js fail
%endmacro

_start: cmp qword [rsp], 1      ; with a word after its name: the copy engine
        je .open
        mov word [inst], 1
.open:  mov eax, 2              ; open
        lea rdi, [path]
        mov esi, 2
        syscall
        mov r9d, '0'
        test rax, rax
        js fail
        mov r12d, eax
        mov eax, 16             ; what the chip is like: the driver's name, and question 2
        mov edi, r12d
        mov esi, 0xC0406400
        lea rdx, [ver]
        syscall
        test rax, rax
        js .ask
        cmp word [vname], "xe"
        jne .ask
        mov eax, 16
        mov edi, r12d
        mov esi, 0xC0286440
        lea rdx, [qry]
        syscall                 ; first: how long is the answer?
        test rax, rax
        js .ask
        cmp dword [qry + 12], 48
        jne .ask
        mov eax, 16
        mov edi, r12d
        mov esi, 0xC0286440
        lea rdx, [qry]
        syscall
        test rax, rax
        js .ask
        mov eax, [qans + 8]     ; the device, in the low half of the first number
        and eax, 0xFFFF
        lea rdi, [knows + knows_n - 9]
        call hex
        mov eax, 1
        mov edi, 1
        lea rsi, [knows]
        mov edx, knows_n
        syscall
.ask:
        CALL '1', 0xC0206443, vm                ; an address space
        mov eax, [vm + 12]
        mov [bind + 8], eax
        mov [queue + 12], eax
        lea r14, [batch]
        mov r15d, 0x100000
.obj:   mov qword [gem + 8], 4096               ; an object, one page
        mov dword [gem + 16], 1
        CALL '2', 0xC0386441, gem
        mov eax, [gem + 28]
        mov [off + 8], eax
        mov [bind + 32], eax
        CALL '3', 0xC0286442, off
        mov eax, 9              ; mmap: the program sees it
        xor edi, edi
        mov esi, 4096
        mov edx, 3
        mov r10d, 1
        mov r8d, r12d
        mov r9, [off + 16]
        syscall
        mov r9d, '4'
        cmp rax, -4096
        ja fail
        mov [r14], rax
        mov qword [bind + 48], 4096             ; and the chip sees it, at r15
        mov [bind + 56], r15
        CALL '5', 0x40886445, bind
        add r14, 8
        add r15d, 0x100000
        cmp r15d, 0x300000
        jb .obj
        mov rdi, [batch]
        mov dword [rdi], 0x10000002             ; store a number at an address,
        mov dword [rdi + 4], 0x200000
        mov dword [rdi + 8], 0
        mov dword [rdi + 12], 0x51090004
        mov dword [rdi + 16], 0x05000000        ; and end
        lea rax, [inst]
        mov [queue + 24], rax
        CALL '6', 0xC0306446, queue
        CALL '7', 0xC00864BF, sync
        mov eax, [queue + 20]
        mov [exec + 8], eax
        mov eax, [sync]
        mov [told + 16], eax
        mov [hand], eax
        lea rax, [told]
        mov [exec + 16], rax
        CALL '8', 0x40386449, exec
        mov eax, 228            ; the time now, and 2 s more to wait at most
        mov edi, 1
        lea rsi, [now]
        syscall
        imul rax, [now], 1000000000
        add rax, [now + 8]
        mov rcx, 2000000000
        add rax, rcx
        mov [wt + 8], rax
        lea rax, [hand]
        mov [wt], rax
        CALL '9', 0xC02864C3, wt
        lea rax, [hand]         ; the calls Mesa makes around a batch: untell the object,
        mov [sset], rax
        CALL 'a', 0xC01064C4, sset
        mov rax, [wt + 8]
        mov [late], rax
        mov qword [wt + 8], 0   ; now a wait with no time must come back empty
        mov eax, 16
        mov edi, r12d
        mov esi, 0xC02864C3
        lea rdx, [wt]
        syscall
        mov r9d, 'b'
        test rax, rax
        jns fail
        mov word [exec + 32], 0 ; a run with no batch tells it once the queue is idle
        CALL 'c', 0x40386449, exec
        mov rax, [late]
        mov [wt + 8], rax
        CALL 'd', 0xC02864C3, wt
        mov eax, [hand]         ; and the object as a file, which Mesa closes again
        mov [tofd], eax
        CALL 'e', 0xC01064C1, tofd
        mov eax, 3
        mov edi, [tofd + 8]
        syscall
        mov r9d, 'f'
        test rax, rax
        js fail
        mov eax, [gem + 28]     ; the target as a file, the way a window's picture goes
        mov [prime], eax        ; to frame: the same object comes back from the file,
        CALL 'g', 0xC00C642D, prime
        mov eax, [prime + 8]
        mov [imp + 8], eax
        CALL 'h', 0xC00C642E, imp
        mov r9d, 'i'
        mov eax, [imp]
        cmp eax, [gem + 28]
        jne fail
        mov eax, 8              ; the file's end is the object's size,
        mov edi, [prime + 8]
        xor esi, esi
        mov edx, 2
        syscall
        mov r9d, 'j'
        cmp rax, 4096
        jne fail
        mov eax, 9              ; and a map of the file shows what the chip wrote,
        xor edi, edi
        mov esi, 4096
        mov edx, 1
        mov r10d, 1
        mov r8d, [prime + 8]
        xor r9d, r9d
        syscall
        mov r9d, 'k'
        cmp rax, -4096
        ja fail
        mov r13, rax
        mov r9d, 'l'
        mov eax, [r13]
        cmp eax, 0x51090004
        jne fail
        CALL 'm', 0x40086409, gem + 28  ; also after the object itself is closed
        mov r9d, 'n'
        mov eax, [r13]
        cmp eax, 0x51090004
        jne fail
        mov r14d, 11            ; eleven more queues: GTK and a browser make that many
.more:  CALL 'o', 0xC0306446, queue
        dec r14d
        jnz .more
        mov rdi, [target]
        mov eax, [rdi]
        lea rsi, [ran]
        mov edx, ran_n
        cmp eax, 0x51090004
        je .say
        lea rsi, [nran]
        mov edx, nran_n
.say:   lea rdi, [rsi + rdx - 9]
        call hex
        mov eax, 1
        mov edi, 1
        syscall
        xor edi, edi
        jmp exit

; fail: call r9b failed with rax.
fail:   mov [bad + bad_at], r9b
        lea rdi, [bad + bad_n - 9]
        call hex
        mov eax, 1
        mov edi, 1
        lea rsi, [bad]
        mov edx, bad_n
        syscall
        mov edi, 1
exit:   mov eax, 60
        syscall

; hex: eax as 8 digits at rdi. Changes rax rcx r8.
hex:    mov ecx, 8
.d:     rol eax, 4
        mov r8d, eax
        and r8d, 15
        add r8d, '0'
        cmp r8d, '9'
        jbe .p
        add r8d, 7
.p:     mov [rdi], r8b
        inc rdi
        dec ecx
        jnz .d
        ret

section .data
path:   db "/dev/dri/renderD128", 0
ran:    db "gputest: THE PROGRAM'S BATCH RAN: 00000000", 10
ran_n   equ $ - ran
nran:   db "gputest: the batch did not run, the target has 00000000", 10
nran_n   equ $ - nran
knows:  db "gputest: the driver is xe, the chip is 00000000", 10
knows_n equ $ - knows
bad:    db "gputest: call "
bad_at  equ $ - bad
        db "0 failed: 00000000", 10
bad_n   equ $ - bad
        align 8
ver:    dd 0, 0, 0, 0
        dq 8, vname, 0, 0, 0, 0
vname:  dq 0
qry:    dq 0
        dd 2, 0                 ; question 2: the configuration
        dq qans, 0, 0
qans:   times 48 db 0
queue:  dq 0
        dw 1, 1                 ; one engine, one place
        dd 0, 0, 0
        dq 0, 0, 0
exec:   dq 0
        dd 0, 1                 ; the queue, one sync entry
        dq 0, 0x100000          ; where the batch is
        dw 1
        times 22 db 0
told:   dq 0
        dd 0, 1                 ; a sync object, to be told
        dd 0, 0
        dq 0, 0, 0
wt:     dq 0, 0
        dd 1, 0, 0, 0
        dq 0
prime:  dd 0, 0x80000, 0
imp:    dd 0, 0, 0
sset:   dq 0
        dd 1, 0
tofd:   dd 0, 1, 0, 0           ; as a sync file
late:   dq 0
bind:   dq 0
        dd 0, 0, 0, 1           ; one bind
        times 136 - 24 db 0

section .bss
vm:     resb 32
gem:    resb 56
off:    resb 40
sync:   resb 8
inst:   resb 8
hand:   resd 2
now:    resq 2
batch:  resq 1
target: resq 1
