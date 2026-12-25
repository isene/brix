; inot: a test of inotify. It watches /tmp/inot and prints "INOT" and a letter for each
; thing that went right, ? otherwise. The right answer is "INOT A C W M P D K R S":
;   A  a read with nothing waiting says EAGAIN
;   C  a new file is IN_CREATE with its name
;   W  closing it after a write is IN_CLOSE_WRITE
;   M  a rename is IN_MOVED_FROM and IN_MOVED_TO with the same number
;   P  poll says nothing waits, and after an unlink that one event does
;   D  the unlink is IN_DELETE
;   K  a new folder is IN_CREATE with IN_ISDIR
;   R  removing it is IN_DELETE with IN_ISDIR
;   S  removing the watched folder is IN_DELETE_SELF, then IN_IGNORED
; Build: nasm -f elf64 inot.asm -o inot.o && ld inot.o -o inot
default rel
section .text
global _start
_start:
        mov eax, 87                     ; what a run before left: unlink a and b,
        lea rdi, [fa]                   ; rmdir d and the folder
        syscall
        mov eax, 87
        lea rdi, [fb]
        syscall
        mov eax, 84
        lea rdi, [fd]
        syscall
        mov eax, 84
        lea rdi, [dir]
        syscall
        mov eax, 83                     ; mkdir("/tmp/inot", 0755)
        lea rdi, [dir]
        mov esi, 0o755
        syscall
        mov eax, 294                    ; inotify_init1(IN_NONBLOCK)
        mov edi, 0x800
        syscall
        mov r12d, eax
        xor eax, eax                    ; A: read with nothing there
        mov edi, r12d
        lea rsi, [buf]
        mov edx, 4096
        syscall
        cmp eax, -11
        jne .a
        mov byte [msg + 5], 'A'
.a:     mov eax, 254                    ; inotify_add_watch(fd, dir, what ferry asks for)
        mov edi, r12d
        lea rsi, [dir]
        mov edx, 0x7C8
        syscall
        mov r13d, eax
        test eax, eax
        jle done
        mov eax, 2                      ; C, W: open(a, O_WRONLY | O_CREAT), write, close
        lea rdi, [fa]
        mov esi, 0x41
        mov edx, 0o600
        syscall
        mov r14d, eax
        mov eax, 1
        mov edi, r14d
        lea rsi, [msg]
        mov edx, 1
        syscall
        mov eax, 3
        mov edi, r14d
        syscall
        mov edx, 0x100
        mov cl, 'a'
        call expect
        jne .c
        mov byte [msg + 7], 'C'
.c:     mov edx, 8
        mov cl, 'a'
        call expect
        jne .w
        mov byte [msg + 9], 'W'
.w:     mov eax, 82                     ; M: rename(a, b)
        lea rdi, [fa]
        lea rsi, [fb]
        syscall
        mov edx, 0x40
        mov cl, 'a'
        call expect
        jne .m
        mov r15d, [rbx + 8]
        test r15d, r15d
        jz .m
        mov edx, 0x80
        mov cl, 'b'
        call expect
        jne .m
        cmp [rbx + 8], r15d
        jne .m
        mov byte [msg + 11], 'M'
.m:     call pollin                     ; P: nothing waits, then unlink(b), and one does
        test eax, eax
        jnz .p
        mov eax, 87
        lea rdi, [fb]
        syscall
        call pollin
        cmp eax, 1
        jne .p
        mov byte [msg + 13], 'P'
.p:     mov edx, 0x200                  ; D
        mov cl, 'b'
        call expect
        jne .d
        mov byte [msg + 15], 'D'
.d:     mov eax, 83                     ; K: mkdir(d)
        lea rdi, [fd]
        mov esi, 0o755
        syscall
        mov edx, 0x40000100
        mov cl, 'd'
        call expect
        jne .k
        mov byte [msg + 17], 'K'
.k:     mov eax, 84                     ; R: rmdir(d)
        lea rdi, [fd]
        syscall
        mov edx, 0x40000200
        mov cl, 'd'
        call expect
        jne .r
        mov byte [msg + 19], 'R'
.r:     mov eax, 84                     ; S: rmdir of the watched folder
        lea rdi, [dir]
        syscall
        mov edx, 0x400
        xor ecx, ecx
        call expect
        jne done
        mov edx, 0x8000
        xor ecx, ecx
        call expect
        jne done
        mov byte [msg + 21], 'S'
done:   mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_len
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; pollin: eax = what poll(the inotify, POLLIN, 0 ms) says
pollin: mov [pfd], r12d
        mov dword [pfd + 4], 1
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        xor edx, edx
        syscall
        ret

; expect: edx = the IN_ bits the next event must have, cl = its one-letter name or 0.
; ZF set when it is so; rbx = the event.
expect: mov r8d, ecx                    ; syscall changes rcx
        mov r9d, edx
        mov eax, [pos]
        cmp eax, [len]
        jb .have
        xor eax, eax
        mov edi, r12d
        lea rsi, [buf]
        mov edx, 4096
        syscall
        test eax, eax
        jle .bad
        mov [len], eax
        xor eax, eax
        mov [pos], eax
.have:  lea rbx, [buf]
        add rbx, rax
        mov ecx, [rbx + 12]
        lea eax, [rax + rcx + 16]
        mov [pos], eax
        cmp [rbx], r13d
        jne .bad
        cmp [rbx + 4], r9d
        jne .bad
        test r8b, r8b
        jz .ok
        cmp [rbx + 16], r8b
        jne .bad
        cmp byte [rbx + 17], 0
        jne .bad
.ok:    xor eax, eax
        ret
.bad:   mov eax, 1
        test eax, eax
        ret

section .data
dir:    db "/tmp/inot", 0
fa:     db "/tmp/inot/a", 0
fb:     db "/tmp/inot/b", 0
fd:     db "/tmp/inot/d", 0
msg:    db "INOT ? ? ? ? ? ? ? ? ?", 10
msg_len equ $ - msg

section .bss
buf:    resb 4096
pfd:    resb 8
pos:    resd 1
len:    resd 1
