; first: does the program that reads the keyboard run first when a key comes? It starts
; 16 programs that never stop working, then one that waits for a key and prints
; "FIRSTGOT" when it has one. The test times that from outside. With every program
; taking its turn in one long round, the answer took seconds: each
; program had its 10 ms before the key was even looked at, and again before the reader ran.
; Build: nasm -f elf64 first.asm -o first.o && ld first.o -o first
default rel
BUSY    equ 16
section .text
global _start
_start: xor r12d, r12d
.s:     mov eax, 57                     ; fork: one that works without end
        syscall
        test eax, eax
        jz busy
        js .go
        mov [pids + r12 * 4], eax
        inc r12d
        cmp r12d, BUSY
        jb .s
.go:    mov eax, 57                     ; the reader comes last in the table
        syscall
        test eax, eax
        jz reader
        js .k                           ; no room for it: no wait
        mov edi, eax
        mov eax, 61                     ; wait4 for the reader
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
.k:     test r12d, r12d
        jz .x
        dec r12d
        mov eax, 62                     ; kill each busy one
        mov edi, [pids + r12 * 4]
        mov esi, 9
        syscall
        jmp .k
.x:     mov eax, 60
        xor edi, edi
        syscall

busy:   jmp busy

reader: mov eax, 2                      ; open("/dev/input/event0", O_RDONLY)
        lea rdi, [dev]
        mov esi, 0x800                  ; O_NONBLOCK
        syscall
        mov ebx, eax
.old:   xor eax, eax                    ; old events go: only a new key counts
        mov edi, ebx
        lea rsi, [ev]
        mov edx, 24
        syscall
        cmp eax, 24
        je .old
.r:     mov dword [pfd], ebx            ; poll for the next one
        mov dword [pfd + 4], 1
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, -1
        syscall
        xor eax, eax                    ; an event: 16 bytes of time, type, code, value
        mov edi, ebx
        lea rsi, [ev]
        mov edx, 24
        syscall
        cmp eax, 24
        jne .r
        cmp word [ev + 16], 1           ; EV_KEY
        jne .r
        mov eax, 1
        mov edi, 1
        lea rsi, [got]
        mov edx, gotl
        syscall
        mov eax, 35                     ; nanosleep 0.3 s: the key goes up again
        lea rdi, [nap]
        xor esi, esi
        syscall
.up:    xor eax, eax                    ; and that event goes too: the next test
        mov edi, ebx                    ; counts the events it reads
        lea rsi, [ev]
        mov edx, 24
        syscall
        cmp eax, 24
        je .up
        mov eax, 60
        xor edi, edi
        syscall

section .data
dev:    db "/dev/input/event0", 0
nap:    dq 0, 300000000
got:    db "FIRST", "GOT", 10
gotl    equ $ - got
section .bss
pids:   resd BUSY
pfd:    resq 1
ev:     resb 24
