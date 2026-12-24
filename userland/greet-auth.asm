; greet-auth: the login gate slop-greet runs, as /usr/local/bin/bolt-greet-auth, when
; no ciphered files are in use. Run with no argument it says no at once: Brix OS has
; no reader. With --password it reads the typed password from stdin and says yes
; (exit 0) only when it matches /etc/greet-pass. Any other way it ends says no.
;
; /etc/greet-pass holds one line: a salt (32 hex digits), a number of rounds and a
; SHA-256 hash (64 hex digits). The hash is h = SHA-256(salt + password), then
; h = SHA-256(h + password) for each further round, so a stolen file takes a long
; time to guess from. The password itself is never stored.
;
; It is also /usr/local/bin/bolt-auth, the gate of bolt, the screen lock, which runs it
; with no argument and the typed password on stdin. With ciphered files in use,
; /dev/vault is there, and their passphrase is what unlocks the screen.
; Build: nasm -f elf64 greet-auth.asm -o greet-auth.o && ld greet-auth.o -o greet-auth
%ifndef PASSFILE
  %define PASSFILE "/etc/greet-pass"
%endif
MAXPW   equ 256

default rel
section .text
global _start
_start:
        cld
        cmp qword [rsp], 1
        jne .opt
        mov rsi, [rsp + 8]              ; argv[0]: bolt's gate needs no argument
        lea rdi, [bolt]
        mov ecx, BOLT
        repe cmpsb
        jne no
        jmp .typed
.opt:   cmp qword [rsp], 2
        jne no
        mov rsi, [rsp + 16]             ; argv[1] must be --password
        lea rdi, [opt]
        mov ecx, OPT
        repe cmpsb
        jne no

.typed: xor ebx, ebx                    ; read the password to its end
.rd:    xor eax, eax
        xor edi, edi
        lea rsi, [pw + rbx]
        mov edx, MAXPW
        sub edx, ebx
        jz no                           ; too long
        syscall
        cmp rax, -4
        je .rd
        test rax, rax
        js no
        jz .got
        add ebx, eax
        jmp .rd
.got:   test ebx, ebx
        jz no
        cmp byte [pw + rbx - 1], 10     ; one newline at the end is not part of it
        jne .len
        dec ebx
        jz no
.len:   mov [pwlen], ebx

        mov eax, 2                      ; a ciphered place: the crypt brick knows
        lea rdi, [vault]
        mov esi, 1
        syscall
        test eax, eax
        js .file
        mov r12d, eax
.ask:   mov eax, 1
        mov edi, r12d
        lea rsi, [pw]
        mov edx, ebx
        syscall
        cmp eax, ebx
        je yes
        cmp rax, -11                    ; a save has the disk: ask again in 0.1 s
        jne no
        mov eax, 35
        lea rdi, [tenth]
        xor esi, esi
        syscall
        jmp .ask
.file:
        mov eax, 2                      ; open and read the pass file
        lea rdi, [passfile]
        xor esi, esi
        syscall
        test eax, eax
        js no
        mov edi, eax
        xor eax, eax
        lea rsi, [line]
        mov edx, 255
        syscall
        cmp rax, 32 + 1 + 1 + 1 + 64
        jl no
        lea rsi, [line]                 ; the salt
        lea rdi, [salt]
        mov ecx, 16
        call unhex
        jc no
        cmp byte [rsi], ' '
        jne no
        inc rsi
        xor eax, eax                    ; the rounds
.num:   movzx ecx, byte [rsi]
        sub ecx, '0'
        cmp ecx, 9
        ja .numend
        imul eax, eax, 10
        add eax, ecx
        inc rsi
        cmp eax, 100000000
        ja no
        jmp .num
.numend:
        test eax, eax
        jz no
        mov [rounds], eax
        cmp byte [rsi], ' '
        jne no
        inc rsi
        lea rdi, [want]                 ; the hash
        mov ecx, 32
        call unhex
        jc no

        lea rdi, [msg]                  ; h = SHA-256(salt + password)
        lea rsi, [salt]
        mov ecx, 16
        rep movsb
        lea rsi, [pw]
        mov ecx, [pwlen]
        rep movsb
        lea rsi, [msg]
        mov ecx, [pwlen]
        add ecx, 16
        call sha256
.round: dec dword [rounds]
        jz .cmp
        lea rdi, [msg]                  ; h = SHA-256(h + password)
        lea rsi, [digest]
        mov ecx, 32
        rep movsb
        lea rsi, [pw]
        mov ecx, [pwlen]
        rep movsb
        lea rsi, [msg]
        mov ecx, [pwlen]
        add ecx, 32
        call sha256
        jmp .round
.cmp:   xor eax, eax                    ; every byte is looked at, match or not
        xor ecx, ecx
.c:     mov dl, [digest + rcx]
        xor dl, [want + rcx]
        or al, dl
        inc ecx
        cmp ecx, 32
        jb .c
        test al, al
        jnz no
yes:    mov eax, 60
        xor edi, edi
        syscall
no:     mov eax, 60
        mov edi, 1
        syscall

; unhex: rsi = hex digits, rdi = where the bytes go, ecx = how many bytes. Moves rsi
; past the digits; carry set if one is not a hex digit.
unhex:
.b:     call .nib
        jc .r
        shl al, 4
        mov dl, al
        call .nib
        jc .r
        or al, dl
        stosb
        dec ecx
        jnz .b
        clc
.r:     ret
.nib:   lodsb
        sub al, '0'
        cmp al, 9
        jbe .ok
        sub al, 'a' - '0'
        cmp al, 5
        ja .bad
        add al, 10
.ok:    clc
        ret
.bad:   stc
        ret

; sha256: rsi = bytes, ecx = how many (at most MAXPW + 32). The hash goes to digest.
sha256:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov edx, ecx                    ; the message, padded: a 1 bit, zeros, its length
        lea rdi, [sbuf]
        rep movsb
        mov byte [rdi], 0x80
        inc rdi
        lea eax, [edx + 9 + 63]
        shr eax, 6
        mov [nblk], eax
        shl eax, 6
        lea rcx, [sbuf + rax - 8]
        sub rcx, rdi
        push rax
        xor eax, eax
        rep stosb
        pop rax
        mov ecx, edx
        shl rcx, 3
        bswap rcx
        mov [sbuf + rax - 8], rcx
        lea rsi, [h0]
        lea rdi, [hh]
        mov ecx, 8
        rep movsd
        lea rsi, [sbuf]
.blk:   xor ecx, ecx                    ; the block's 64 words
.ld:    mov eax, [rsi + rcx * 4]
        bswap eax
        mov [w + rcx * 4], eax
        inc ecx
        cmp ecx, 16
        jb .ld
.ex:    mov eax, [w + rcx * 4 - 8]      ; s1(w[i-2])
        mov ebx, eax
        ror eax, 17
        mov edx, ebx
        ror edx, 19
        xor eax, edx
        shr ebx, 10
        xor eax, ebx
        mov ebx, [w + rcx * 4 - 60]     ; s0(w[i-15])
        mov edx, ebx
        ror edx, 7
        mov edi, ebx
        ror edi, 18
        xor edx, edi
        shr ebx, 3
        xor edx, ebx
        add eax, edx
        add eax, [w + rcx * 4 - 28]     ; w[i-7]
        add eax, [w + rcx * 4 - 64]     ; w[i-16]
        mov [w + rcx * 4], eax
        inc ecx
        cmp ecx, 64
        jb .ex
        mov r8d, [hh]                   ; a to h
        mov r9d, [hh + 4]
        mov r10d, [hh + 8]
        mov r11d, [hh + 12]
        mov r12d, [hh + 16]
        mov r13d, [hh + 20]
        mov r14d, [hh + 24]
        mov r15d, [hh + 28]
        xor ebp, ebp
.rnd:   mov eax, r12d                   ; S1(e)
        ror eax, 6
        mov ebx, r12d
        ror ebx, 11
        xor eax, ebx
        ror ebx, 14
        xor eax, ebx
        mov ebx, r12d                   ; ch(e, f, g)
        and ebx, r13d
        mov ecx, r12d
        not ecx
        and ecx, r14d
        xor ebx, ecx
        add eax, ebx
        add eax, r15d
        add eax, [k + rbp * 4]
        add eax, [w + rbp * 4]          ; t1
        mov ebx, r8d                    ; S0(a)
        ror ebx, 2
        mov ecx, r8d
        ror ecx, 13
        xor ebx, ecx
        ror ecx, 9
        xor ebx, ecx
        mov ecx, r8d                    ; maj(a, b, c)
        and ecx, r9d
        mov edx, r8d
        and edx, r10d
        xor ecx, edx
        mov edx, r9d
        and edx, r10d
        xor ecx, edx
        add ebx, ecx                    ; t2
        mov r15d, r14d
        mov r14d, r13d
        mov r13d, r12d
        lea r12d, [r11d + eax]
        mov r11d, r10d
        mov r10d, r9d
        mov r9d, r8d
        lea r8d, [eax + ebx]
        inc ebp
        cmp ebp, 64
        jb .rnd
        add [hh], r8d
        add [hh + 4], r9d
        add [hh + 8], r10d
        add [hh + 12], r11d
        add [hh + 16], r12d
        add [hh + 20], r13d
        add [hh + 24], r14d
        add [hh + 28], r15d
        add rsi, 64
        dec dword [nblk]
        jnz .blk
        xor ecx, ecx
.out:   mov eax, [hh + rcx * 4]
        bswap eax
        mov [digest + rcx * 4], eax
        inc ecx
        cmp ecx, 8
        jb .out
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

section .data
opt:    db "--password", 0
OPT     equ $ - opt
passfile: db PASSFILE, 0
bolt:   db "/usr/local/bin/bolt-auth", 0
BOLT    equ $ - bolt
vault:  db "/dev/vault", 0
        align 8, db 0
tenth:  dq 0, 100000000
h0:     dd 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
        dd 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
k:      dd 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
        dd 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
        dd 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
        dd 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
        dd 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
        dd 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
        dd 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
        dd 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2

section .bss
pw:     resb MAXPW
pwlen:  resd 1
rounds: resd 1
nblk:   resd 1
line:   resb 256
salt:   resb 16
want:   resb 32
digest: resb 32
hh:     resd 8
w:      resd 64
msg:    resb MAXPW + 32
sbuf:   resb MAXPW + 32 + 72
