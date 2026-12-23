; crypt: keeps the files on the disk ciphered. A files' place whose first sector starts
; with SLOPCRPT is one tools/mkcrypt made: that sector has a salt, a round count and a
; check, in the clear, and all after it is AES-256 in XTS mode (IEEE 1619), a sector at a
; time, numbered from the place's start. The linux brick asks this brick with VAULT in
; place of DISK, and hears VDONE in place of DONE.
;
; First it asks to open the place. This brick reads the first sector, asks for the
; passphrase on the console, and makes the keys from it (PBKDF2 with HMAC-SHA1, then
; AES for the two XTS keys and the check). A wrong one is asked for again; an empty
; line gives up, and the files stay locked. The keys live in this brick's memory only.
; The linux brick may give the passphrase with the request (the desk's greeter took it):
; then nothing is asked, and a wrong one is a plain no. Given for a place that is open
; already, it is only checked: yes or no, and the keys in use stay as they are.
;
; A write is ciphered into this brick's own 2 MiB and goes to the disk from there; a
; read comes into it and is put in the clear in the memory VAULT lent. The CPU's AES
; steps (AES-NI) do the work, in xmm0 to xmm5, which are put back as they were: a
; program's SSE state is its own.
CR_BUF   equ 0x200000           ; the most one VAULT may ask for
CR_MAXIT equ 1000000            ; the most rounds a first sector may ask for
CR_PW    equ 63                 ; the longest passphrase (an HMAC key of one block)

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
crypt_hears equ bit(START) | bit(VAULT) | bit(DONE) | bit(KEY) | bit(FAULT)
crypt_sends equ bit(DISK) | bit(VDONE) | bit(TEXT)
crypt_lines equ 0
crypt:  mov eax, [rdi]
        cmp eax, KEY
        je cr_key
        cmp eax, DONE
        je cr_done
        cmp eax, VAULT
        je cr_ask
        cmp eax, FAULT
        je cr_fault
.r:     ret

; cr_ask: the linux brick asks: n = the disk * 4, plus 0 to read, 1 to write, 2 to open.
; To read or write: a = the first sector, b = the memory (physical), c = bytes. To open:
; a = the first sector of the files' place, c = the brick whose disk it is, b = 0 to ask
; for the passphrase, or where one waits (physical): a count, then that many bytes.
cr_ask: mov eax, [rdi + 4]
        mov ecx, eax
        and ecx, 3
        shr eax, 2
        cmp ecx, 2
        je .open
        ja cr_no
        cmp byte [cr_st], 3     ; not open, or one request runs already
        jne cr_no
        cmp byte [cr_busy], 0
        jne cr_no
        cmp eax, [cr_drive]
        jne cr_no
        mov rax, [rdi + 24]
        test rax, rax
        jz cr_no
        test eax, 511
        jnz cr_no
        cmp rax, CR_BUF
        ja cr_no
        mov [cr_len], eax
        mov rax, [rdi + 8]
        mov [cr_sec], rax
        mov rax, [rdi + 16]
        mov [cr_mem], rax
        test ecx, ecx
        jz .read
        mov rsi, PHYS           ; a write: its bytes, ciphered here
        add rsi, rax
        lea rdi, [cr_buf]
        mov ecx, [cr_len]
        cld
        rep movsb
        call cr_xin
        xor r8d, r8d
        call cr_buf_xts
        call cr_xout
        mov byte [cr_busy], 2
        mov esi, 1
        jmp .disk
.read:  mov byte [cr_busy], 1
        xor esi, esi
.disk:  mov eax, [cr_drive]
        lea esi, [rsi + rax * 2]        ; n = the disk, and read or write
        lea rax, [cr_buf]
        call phys
        mov rcx, rax            ; b = this brick's memory, the disk's until DONE
        mov rdx, [cr_sec]
        mov r8d, [cr_len]
        mov edi, DISK
        call send
        test eax, eax
        jz .sent
        mov byte [cr_busy], 0   ; the message queue was full: say no, or every later
        jmp cr_no               ; request was refused and linux waited for ever
.sent:  ret
.open:  mov rdx, [rdi + 16]
        test rdx, rdx
        jz .new
        cmp byte [cr_st], 3
        je .chk                 ; open already: is this its passphrase?
.new:   mov [cr_gp], rdx
        mov [cr_drive], eax
        mov rax, [rdi + 8]
        mov [cr_base], rax
        mov [cr_sec], rax
        mov eax, [rdi + 24]
        mov [cr_owner], eax
        mov byte [cr_busy], 0
        mov byte [cr_st], 0
        push rbx
        mov eax, 1
        cpuid
        pop rbx
        and ecx, 1 << 25 | 1 << 19      ; AES-NI, and SSE4.1 for the tweak
        cmp ecx, 1 << 25 | 1 << 19
        je .aes
        lea rsi, [cr_noaes]
        mov edx, cr_noaes_len
        call print
        jmp cr_no
.aes:   mov byte [cr_st], 1
        mov dword [cr_len], 512
        xor esi, esi
        jmp .disk
.chk:   cmp eax, [cr_drive]
        jne cr_no
        cmp byte [cr_busy], 0
        jne cr_no
        call cr_take
        call cr_kdf             ; the check alone, with round keys of its own: those
        call cr_xin             ; in use are not touched
        lea rsi, [cr_mk]
        lea rdi, [cr_tk]
        call cr_expand
        mov ecx, 4
        pxor xmm0, xmm0
        movd xmm0, ecx
        lea rdx, [cr_tk]
        call cr_enc1
        movdqu [cr_keys], xmm0
        call cr_xout
        mov rax, [cr_keys]
        mov rdx, [cr_keys + 8]
        xor rax, [cr_chk]
        xor rdx, [cr_chk + 8]
        or rax, rdx
        lea rdi, [cr_wipe]
        mov ecx, cr_wipe_end - cr_wipe
        mov rdx, rax
        xor eax, eax
        cld
        rep stosb
        test rdx, rdx
        jnz cr_no
        xor esi, esi
        jmp cr_say

; cr_take: the passphrase the linux brick gave, at rdx (physical), into cr_pw.
cr_take:
        mov rsi, PHYS
        add rsi, rdx
        movzx ecx, byte [rsi]
        inc rsi
        cmp ecx, CR_PW
        jbe .n
        mov ecx, CR_PW
.n:     mov [cr_pwn], ecx
        lea rdi, [cr_pw]
        cld
        rep movsb
        ret

; cr_no: say no to the linux brick. cr_say: answer it with esi (0: it went well).
cr_no:  mov esi, 1
cr_say: mov edi, VDONE
        mov edx, [cr_drive]
        xor ecx, ecx
        xor r8d, r8d
        jmp send

; cr_buf_xts: cipher (r8d = 0) or put in the clear (1) the cr_len bytes in cr_buf,
; which start at sector cr_sec.
cr_buf_xts:
        lea rdi, [cr_buf]
        mov ecx, [cr_len]
        mov rax, [cr_sec]
        sub rax, [cr_base]      ; sectors count from the place's start
        jmp cr_xts

; cr_done: the disk did what this brick asked (n = 0 if it went well, a = which disk).
cr_done:
        mov eax, [rdi + 8]
        cmp eax, [cr_drive]
        jne crypt.r
        mov esi, [rdi + 4]
        cmp byte [cr_st], 1
        je .hdr
        cmp byte [cr_st], 3
        jne crypt.r
        movzx eax, byte [cr_busy]
        mov byte [cr_busy], 0
        cmp eax, 1
        je .rd
        ja cr_say               ; a write: as the disk said
        test esi, esi           ; nothing was asked: a disk that went says so
        jnz cr_say
        ret
.rd:    test esi, esi
        jnz cr_say
        call cr_xin
        mov r8d, 1
        call cr_buf_xts
        call cr_xout
        lea rsi, [cr_buf]
        mov rdi, PHYS
        add rdi, [cr_mem]
        mov ecx, [cr_len]
        cld
        rep movsb
        xor esi, esi
        jmp cr_say
.hdr:   test esi, esi           ; the first sector: SLOPCRPT, dd 1, dd rounds, 16 bytes
        jnz .bad                ; of salt, 16 of check
        mov rax, 'SLOPCRPT'
        cmp [cr_buf], rax
        jne .bad
        cmp dword [cr_buf + 8], 1
        jne .bad
        mov eax, [cr_buf + 12]
        test eax, eax
        jz .bad
        cmp eax, CR_MAXIT
        ja .bad
        mov [cr_iter], eax
        mov rax, [cr_buf + 16]
        mov [cr_salt], rax
        mov rax, [cr_buf + 24]
        mov [cr_salt + 8], rax
        mov rax, [cr_buf + 32]
        mov [cr_chk], rax
        mov rax, [cr_buf + 40]
        mov [cr_chk + 8], rax
        mov byte [cr_st], 2
        mov dword [cr_pwn], 0
        mov rdx, [cr_gp]
        test rdx, rdx
        jz .ask
        call cr_take            ; it came with the request: as if typed, with Enter
        jmp cr_key.enter
.ask:   lea rsi, [cr_prompt]
        mov edx, cr_prompt_len
        jmp print
.bad:   mov byte [cr_st], 0
        lea rsi, [cr_badhdr]
        mov edx, cr_badhdr_len
        call print
        jmp cr_no

; cr_fault: a brick broke. If it is the one whose disk this is, what it was asked is
; lost with it; the linux brick hears the same and stops waiting.
cr_fault:
        mov eax, [rdi + 8]
        cmp eax, [cr_owner]
        jne crypt.r
        mov byte [cr_busy], 0
        cmp byte [cr_st], 3
        je crypt.r
        mov byte [cr_st], 0
        ret

; cr_key: a typed key, while the passphrase is asked for: a star shows for each.
cr_key: cmp byte [cr_st], 2
        jne crypt.r
        mov eax, [rdi + 4]
        cmp eax, 13
        je .enter
        cmp eax, 10
        je .enter
        cmp eax, 8
        je .bs
        cmp eax, 127
        je .bs
        cmp eax, 32
        jb crypt.r
        cmp eax, 126
        ja crypt.r
        mov ecx, [cr_pwn]
        cmp ecx, CR_PW
        jae crypt.r
        mov [cr_pw + rcx], al
        inc dword [cr_pwn]
        lea rsi, [cr_star]
        mov edx, 1
        jmp print_out
.bs:    cmp dword [cr_pwn], 0
        je crypt.r
        dec dword [cr_pwn]
        lea rsi, [cr_back]
        mov edx, 3
        jmp print_out
.enter: cmp dword [cr_pwn], 0
        je .quit
        call cr_kdf             ; 32 bytes from the passphrase and the salt,
        call cr_xin
        lea rsi, [cr_mk]
        lea rdi, [cr_k1e]
        call cr_expand          ; as an AES key, give five blocks: two keys and the check
        xor ecx, ecx
.five:  pxor xmm0, xmm0
        movd xmm0, ecx
        lea rdx, [cr_k1e]
        call cr_enc1
        mov eax, ecx
        shl eax, 4
        movdqu [cr_keys + rax], xmm0
        inc ecx
        cmp ecx, 5
        jb .five
        mov rax, [cr_keys + 64]
        mov rdx, [cr_keys + 72]
        xor rax, [cr_chk]
        xor rdx, [cr_chk + 8]
        or rax, rdx
        push rax
        lea rsi, [cr_keys]
        lea rdi, [cr_k1e]
        call cr_expand
        lea rsi, [cr_k1e]
        lea rdi, [cr_k1d]
        call cr_invert
        lea rsi, [cr_keys + 32]
        lea rdi, [cr_k2e]
        call cr_expand
        call cr_xout
        lea rdi, [cr_wipe]      ; the passphrase and all made on the way go
        mov ecx, cr_wipe_end - cr_wipe
        xor eax, eax
        cld
        rep stosb
        pop rax
        test rax, rax
        jnz .wrong
        mov byte [cr_st], 3
        lea rsi, [cr_open]
        mov edx, cr_open_len
        call print
        xor esi, esi
        jmp cr_say
.wrong: lea rdi, [cr_k1e]       ; keys from a wrong passphrase go too
        mov ecx, 3 * 240
        xor eax, eax
        rep stosb
        lea rsi, [cr_wrong]
        mov edx, cr_wrong_len
        call print
        cmp qword [cr_gp], 0
        je .again
        mov byte [cr_st], 0     ; a given one is not asked for again
        jmp cr_no
.again: lea rsi, [cr_prompt]
        mov edx, cr_prompt_len
        jmp print
.quit:  mov byte [cr_st], 0
        lea rsi, [cr_locked]
        mov edx, cr_locked_len
        call print
        jmp cr_no

cr_prompt:      db "crypt: passphrase: "
cr_prompt_len   equ $ - cr_prompt
cr_open:        db 10, "crypt: the saved files are open", 10
cr_open_len     equ $ - cr_open
cr_wrong:       db 10, "crypt: wrong passphrase", 10
cr_wrong_len    equ $ - cr_wrong
cr_locked:      db 10, "crypt: no passphrase, so the saved files stay locked", 10
cr_locked_len   equ $ - cr_locked
cr_noaes:       db "crypt: this CPU has no AES steps, so the saved files stay locked", 10
cr_noaes_len    equ $ - cr_noaes
cr_badhdr:      db "crypt: the first sector of the ciphered files will not read", 10
cr_badhdr_len   equ $ - cr_badhdr
cr_star:        db "*"
cr_back:        db 8, " ", 8

; cr_xin: keep xmm0 to xmm5 as they are; cr_xout: put them back.
cr_xin: movdqu [cr_xs], xmm0
        movdqu [cr_xs + 16], xmm1
        movdqu [cr_xs + 32], xmm2
        movdqu [cr_xs + 48], xmm3
        movdqu [cr_xs + 64], xmm4
        movdqu [cr_xs + 80], xmm5
        ret
cr_xout:
        movdqu xmm0, [cr_xs]
        movdqu xmm1, [cr_xs + 16]
        movdqu xmm2, [cr_xs + 32]
        movdqu xmm3, [cr_xs + 48]
        movdqu xmm4, [cr_xs + 64]
        movdqu xmm5, [cr_xs + 80]
        ret

; cr_expand: AES-256's 15 round keys (240 bytes) at rdi, from the 32-byte key at rsi.
; Changes rdi xmm1-xmm4.
cr_expand:
        movdqu xmm1, [rsi]
        movdqu xmm3, [rsi + 16]
        movdqu [rdi], xmm1
        movdqu [rdi + 16], xmm3
%assign ri 1
%rep 7
        aeskeygenassist xmm2, xmm3, ri
        pshufd xmm2, xmm2, 0xFF
        movdqa xmm4, xmm1
        pslldq xmm4, 4
        pxor xmm1, xmm4
        pslldq xmm4, 4
        pxor xmm1, xmm4
        pslldq xmm4, 4
        pxor xmm1, xmm4
        pxor xmm1, xmm2
        add rdi, 32
        movdqu [rdi], xmm1
  %if ri < 64
        aeskeygenassist xmm2, xmm1, 0
        pshufd xmm2, xmm2, 0xAA
        movdqa xmm4, xmm3
        pslldq xmm4, 4
        pxor xmm3, xmm4
        pslldq xmm4, 4
        pxor xmm3, xmm4
        pslldq xmm4, 4
        pxor xmm3, xmm4
        pxor xmm3, xmm2
        movdqu [rdi + 16], xmm3
  %endif
  %assign ri ri * 2
%endrep
        ret

; cr_invert: the round keys to put a block in the clear, at rdi, from those at rsi.
; Changes rax xmm5.
cr_invert:
        movdqu xmm5, [rsi + 224]
        movdqu [rdi], xmm5
        mov eax, 16
.k:     neg rax
        movdqu xmm5, [rsi + rax + 224]
        neg rax
        aesimc xmm5, xmm5
        movdqu [rdi + rax], xmm5
        add eax, 16
        cmp eax, 224
        jb .k
        movdqu xmm5, [rsi]
        movdqu [rdi + 224], xmm5
        ret

; cr_enc1: cipher the block in xmm0 with the round keys at rdx. cr_dec1: put it in the
; clear, with the keys cr_invert made. Change rax xmm5.
cr_enc1:
        movdqu xmm5, [rdx]
        pxor xmm0, xmm5
        mov eax, 16
.r:     movdqu xmm5, [rdx + rax]
        aesenc xmm0, xmm5
        add eax, 16
        cmp eax, 224
        jb .r
        movdqu xmm5, [rdx + 224]
        aesenclast xmm0, xmm5
        ret
cr_dec1:
        movdqu xmm5, [rdx]
        pxor xmm0, xmm5
        mov eax, 16
.r:     movdqu xmm5, [rdx + rax]
        aesdec xmm0, xmm5
        add eax, 16
        cmp eax, 224
        jb .r
        movdqu xmm5, [rdx + 224]
        aesdeclast xmm0, xmm5
        ret

; cr_xts: AES-256-XTS over the ecx bytes at rdi (whole sectors), the first of them
; sector rax: r8d = 0 to cipher, 1 to put in the clear. Each sector's tweak is its
; number ciphered with the second key, doubled from block to block in GF(2^128).
; Changes rax rcx rdx r9-r11 xmm0 xmm1 xmm5.
cr_xts: push rbx
        push r12
        push r13
        push r14
        mov rbx, rdi
        mov r12d, ecx
        shr r12d, 9
        mov r13, rax
        mov r14d, r8d
.sec:   test r12d, r12d
        jz .out
        movq xmm0, r13
        lea rdx, [cr_k2e]
        call cr_enc1
        movq r10, xmm0
        pextrq r11, xmm0, 1
        mov r9d, 32
.b:     movq xmm1, r10
        pinsrq xmm1, r11, 1
        movdqu xmm0, [rbx]
        pxor xmm0, xmm1
        test r14d, r14d
        jnz .d
        lea rdx, [cr_k1e]
        call cr_enc1
        jmp .x
.d:     lea rdx, [cr_k1d]
        call cr_dec1
.x:     pxor xmm0, xmm1
        movdqu [rbx], xmm0
        add rbx, 16
        add r10, r10
        adc r11, r11
        jnc .nc
        xor r10, 0x87
.nc:    dec r9d
        jnz .b
        inc r13
        dec r12d
        jmp .sec
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

; cr_kdf: cr_mk = PBKDF2 with HMAC-SHA1 (RFC 8018) of the passphrase in cr_pw and the
; salt, cr_iter rounds: two blocks of 20 bytes, of which the first 32 bytes count.
cr_kdf: push rbx
        push r12
        push r15
        lea rdi, [cr_hp]
        lea rsi, [cr_pw]
        mov ecx, [cr_pwn]
        call cr_hkey
        lea r15, [cr_mk]
        mov ebx, 1                      ; the block's number
.blk:   mov rax, [cr_salt]              ; the salt, then the number, big endian
        mov [cr_msg], rax
        mov rax, [cr_salt + 8]
        mov [cr_msg + 8], rax
        mov eax, ebx
        bswap eax
        mov [cr_msg + 16], eax
        lea rdi, [cr_hp]
        lea rsi, [cr_msg]
        mov ecx, 20
        mov rdx, r15
        call cr_hmac                    ; the first round, which the block starts as
        mov rax, [r15]
        mov [cr_u], rax
        mov rax, [r15 + 8]
        mov [cr_u + 8], rax
        mov eax, [r15 + 16]
        mov [cr_u + 16], eax
        mov r12d, [cr_iter]
.it:    dec r12d
        jz .nx
        lea rdi, [cr_hp]                ; each round takes the last one's HMAC,
        lea rsi, [cr_u]
        mov ecx, 20
        mov rdx, rsi
        call cr_hmac
        mov rax, [cr_u]                 ; and the block gathers them all
        xor [r15], rax
        mov rax, [cr_u + 8]
        xor [r15 + 8], rax
        mov eax, [cr_u + 16]
        xor [r15 + 16], eax
        jmp .it
.nx:    add r15, 20
        inc ebx
        cmp ebx, 2
        jbe .blk
        pop r15
        pop r12
        pop rbx
        ret

; SHA-1 and HMAC-SHA1 (FIPS 180-4, RFC 2104), as in wpa.asm, which the wifi brick
; keeps in its own memory: no brick calls another.
; cr_blk: SHA-1's step: mix the 64 bytes at rsi into the five words at rdi.
; Changes rax rcx rdx r8-r11.
cr_blk:
        push r12
        xor ecx, ecx
.ld:    mov eax, [rsi + rcx * 4]        ; the block's 16 words, big endian,
        bswap eax
        mov [cr_w + rcx * 4], eax
        inc ecx
        cmp ecx, 16
        jb .ld
.ex:    mov eax, [cr_w + rcx * 4 - 12] ; and 64 more from them
        xor eax, [cr_w + rcx * 4 - 32]
        xor eax, [cr_w + rcx * 4 - 56]
        xor eax, [cr_w + rcx * 4 - 64]
        rol eax, 1
        mov [cr_w + rcx * 4], eax
        inc ecx
        cmp ecx, 80
        jb .ex
        mov r8d, [rdi]                  ; a
        mov r9d, [rdi + 4]              ; b
        mov r10d, [rdi + 8]             ; c
        mov r11d, [rdi + 12]            ; d
        mov r12d, [rdi + 16]            ; e
        xor ecx, ecx
.rnd:   cmp ecx, 20
        jae .r2
        mov eax, r10d                   ; rounds 0-19: d ^ (b & (c ^ d))
        xor eax, r11d
        and eax, r9d
        xor eax, r11d
        mov edx, 0x5A827999
        jmp .mix
.r2:    cmp ecx, 40
        jae .r3
        mov eax, r9d                    ; 20-39: b ^ c ^ d
        xor eax, r10d
        xor eax, r11d
        mov edx, 0x6ED9EBA1
        jmp .mix
.r3:    cmp ecx, 60
        jae .r4
        mov eax, r9d                    ; 40-59: the majority of b, c and d
        or eax, r10d
        and eax, r11d
        mov edx, r9d
        and edx, r10d
        or eax, edx
        mov edx, 0x8F1BBCDC
        jmp .mix
.r4:    mov eax, r9d                    ; 60-79: b ^ c ^ d
        xor eax, r10d
        xor eax, r11d
        mov edx, 0xCA62C1D6
.mix:   add eax, edx
        add eax, r12d
        add eax, [cr_w + rcx * 4]
        mov edx, r8d
        rol edx, 5
        add eax, edx
        mov r12d, r11d                  ; e = d, d = c, c = b turned 30, b = a
        mov r11d, r10d
        mov r10d, r9d
        rol r10d, 30
        mov r9d, r8d
        mov r8d, eax
        inc ecx
        cmp ecx, 80
        jb .rnd
        add [rdi], r8d
        add [rdi + 4], r9d
        add [rdi + 8], r10d
        add [rdi + 12], r11d
        add [rdi + 16], r12d
        pop r12
        ret

; cr_h0: SHA-1's five starting words at rdi.
cr_h0: mov dword [rdi], 0x67452301
        mov dword [rdi + 4], 0xEFCDAB89
        mov dword [rdi + 8], 0x98BADCFE
        mov dword [rdi + 12], 0x10325476
        mov dword [rdi + 16], 0xC3D2E1F0
        ret

; cr_fin: end a SHA-1 whose five words at rdi have taken one 64-byte block, as both
; halves of an HMAC have: add the rcx bytes at rsi, pad, and leave the 20-byte digest
; at rdi. Changes rax rcx rdx rsi r8-r11.
cr_fin:
        push rbx
        lea rbx, [rcx + 64]             ; the whole length, for the padding
        cld
.full:  cmp rcx, 64
        jb .tail
        push rcx
        call cr_blk
        pop rcx
        add rsi, 64
        sub rcx, 64
        jmp .full
.tail:  push rdi
        lea rdi, [cr_pad]
        mov edx, ecx
        rep movsb
        mov al, 0x80
        stosb
        lea ecx, [rdx + 1]
        neg ecx
        add ecx, 128
        xor eax, eax
        rep stosb
        pop rdi
        shl rbx, 3                      ; the length in bits, big endian, ends the
        bswap rbx                       ; last block
        lea rsi, [cr_pad]
        cmp edx, 56
        jb .one
        call cr_blk                    ; no room for it in this block: one more
        add rsi, 64
.one:   mov [rsi + 56], rbx
        call cr_blk
        xor ecx, ecx
.out:   mov eax, [rdi + rcx * 4]
        bswap eax
        mov [rdi + rcx * 4], eax
        inc ecx
        cmp ecx, 5
        jb .out
        pop rbx
        ret

; cr_hkey: set up the HMAC at rdi (40 bytes: the inner half's five words, then the
; outer's) for the key at rsi, ecx bytes (at most 64).
; Changes rax rcx rdx rsi r8-r11.
cr_hkey:
        push rbx
        mov rbx, rdi
        cld
        push rsi
        push rcx
        lea rdi, [cr_pad]
        xor eax, eax
        mov ecx, 64
        rep stosb
        pop rcx
        pop rsi
        lea rdi, [cr_pad]
        rep movsb
        mov dl, 0x36                    ; the inner pad
        call .half
        add rbx, 20
        mov dl, 0x36 ^ 0x5C             ; then the outer one
        call .half
        pop rbx
        ret
.half:  xor ecx, ecx
.x:     xor [cr_pad + rcx], dl
        inc ecx
        cmp ecx, 64
        jb .x
        mov rdi, rbx
        call cr_h0
        lea rsi, [cr_pad]
        jmp cr_blk

; cr_hmac: the HMAC set up at rdi of the rcx bytes at rsi, as 20 bytes at rdx (which
; may be the message itself). Changes rax rcx rdx rsi rdi r8-r11.
cr_hmac:
        push rbx
        push r12
        mov rbx, rdi
        mov r12, rdx
        lea rdi, [cr_si]
        mov rax, [rbx]
        mov [rdi], rax
        mov rax, [rbx + 8]
        mov [rdi + 8], rax
        mov eax, [rbx + 16]
        mov [rdi + 16], eax
        call cr_fin
        lea rdi, [cr_so]
        mov rax, [rbx + 20]
        mov [rdi], rax
        mov rax, [rbx + 28]
        mov [rdi + 8], rax
        mov eax, [rbx + 36]
        mov [rdi + 16], eax
        lea rsi, [cr_si]
        mov ecx, 20
        call cr_fin
        mov rax, [cr_so]
        mov [r12], rax
        mov rax, [cr_so + 8]
        mov [r12 + 8], rax
        mov eax, [cr_so + 16]
        mov [r12 + 16], eax
        pop r12
        pop rbx
        ret

section .bss
                alignb 16
cr_k1e:         resb 240        ; the first key's rounds, to cipher,
cr_k1d:         resb 240        ; and to put in the clear;
cr_k2e:         resb 240        ; the second key's, for the tweaks
cr_xs:          resb 96         ; xmm0 to xmm5, as they were
cr_base:        resq 1          ; the first sector of the files' place
cr_sec:         resq 1          ; what runs now: its first sector,
cr_mem:         resq 1          ; the memory VAULT lent (physical),
cr_len:         resd 1          ; and its bytes
cr_drive:       resd 1          ; the disk
cr_owner:       resd 1          ; and the brick whose disk it is
cr_iter:        resd 1          ; the rounds the first sector asks for
cr_salt:        resb 16         ; its salt
cr_chk:         resb 16         ; and its check
cr_gp:          resq 1          ; where a given passphrase waits, 0 to ask on the console
cr_st:          resb 1          ; 0 shut, 1 the first sector is being read, 2 the
                                ; passphrase is asked for, 3 open
cr_busy:        resb 1          ; 1 a read runs, 2 a write
                alignb 8
cr_wipe:                        ; from here to cr_wipe_end goes once the keys are made
cr_pwn:         resd 1          ; the passphrase's bytes so far
cr_pw:          resb CR_PW + 1
                alignb 8
cr_mk:          resb 40         ; what the passphrase and the salt give
cr_keys:        resb 80         ; the two XTS keys, and the check
cr_w:           resd 80         ; SHA-1's words for one block
cr_pad:         resb 128        ; the last block or two, padded
cr_si:          resb 20         ; an HMAC's inner half, while it runs,
cr_so:          resb 20         ; and its outer half
cr_hp:          resb 40         ; the HMAC set up for the passphrase
cr_u:           resb 20         ; a round of the sum
cr_msg:         resb 20         ; the salt and the block's number
cr_tk:          resb 240        ; round keys for a check of a given passphrase
cr_wipe_end:
                alignb 4096
cr_buf:         resb CR_BUF     ; a request's bytes, ciphered; the disk reads and writes here
section .text
