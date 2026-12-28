; ---- The next image: a new Brix OS that waits in the files' place ----
; Where Brix OS keeps its files on another system's disk, it writes nothing outside that
; place (\brixmap), so it cannot put a new Brix OS on the boot disk. It puts one in the
; place, past the files' two copies (tools/nextput), and the image UEFI started looks
; there first. A newer image with the right sum is started in its stead:
;   state NX_NEW: it is marked NX_TRIED before it starts, so it gets one try,
;   state NX_GOOD: it started well once (tools/nextput good said so), so it starts,
;   anything else, or an image no newer than this one: this one goes on.
; The word "own" given to this image (GRUB: chainloader FILE own) makes it look nowhere.
; Only one sector is written here, the head's, and only in a place whose mark is right.
; The head: "BRIXNEXT", dd state, dd CRC-32 of the image, dq its bytes, dq its BUILD_STAMP.
; The image starts NX_DATA sectors after it.
NX_NEW   equ 1
NX_TRIED equ 2
NX_GOOD  equ 3
NX_STEP  equ 0x800000           ; the most one read takes

; next_in: what the image that started us left: CF = 0 if it had read the boot disk's
; files already, and files_at to store_n are filled. rbx = boot services, as in all here.
next_in:
        push rbp
        mov rbp, rsp
        push rsi
        push rdi
        sub rsp, 32
        and rsp, -16
        mov byte [nx_own], 1
        mov rcx, [efi_handle]
        lea rdx, [li_guid]
        lea r8, [fl_p]
        call [rbx + 152]        ; HandleProtocol: how we were loaded
        test rax, rax
        jnz .no
        mov rax, [fl_p]
        mov rcx, [rax + 24]
        mov [nx_dev], rcx       ; the disk we came from
        mov rsi, [rax + 56]     ; the words we were given,
        mov ecx, [rax + 48]     ; and their bytes
        test rsi, rsi
        jz .look
        cmp ecx, NX_PASS
        jne .word
        mov rax, 'BRIXPASS'
        cmp [rsi], rax
        jne .word
        add rsi, 8
        lea rdi, [files_at]
        mov ecx, (NX_PASS - 8) / 8
        cld
        rep movsq
        clc
        jmp .r
.word:  cmp ecx, 6
        jb .look
        cmp dword [rsi], 'o' | 'w' << 16
        jne .look
        cmp word [rsi + 4], 'n'
        je .no
.look:  mov byte [nx_own], 0
.no:    stc
.r:     lea rsp, [rbp - 16]
        pop rdi
        pop rsi
        pop rbp
        ret

; next_try: start the image in the files' place, if there is one to start. It returns
; when there is none, or when that image gave up before it took the machine.
next_try:
        push rbp
        mov rbp, rsp
        push rsi
        push rdi
        push r12
        push r13
        push r14
        push r15
        sub rsp, 64
        and rsp, -16
        cmp byte [nx_own], 0
        jne .r
        mov r12, [map_at]       ; the map: "SLOPMAP1", the mark's 32 bytes, dq pieces, the pieces
        mov rcx, [map_n]
        cmp rcx, 48 + 16
        jb .r
        mov rax, 'SLOPMAP1'
        cmp [r12], rax
        jne .r
        mov r13, [r12 + 40]
        lea rax, [r13 - 1]
        cmp rax, 4096
        jae .r
        mov rax, r13
        shl rax, 4
        add rax, 48
        cmp rax, rcx
        ja .r
        mov ecx, 1
        lea r9, [nx_buf]
        call .pages
        jnz .r
        mov ecx, 2              ; all that speak a protocol:
        lea rdx, [bio_guid]
        xor r8d, r8d
        lea r9, [nx_count]
        lea rax, [nx_list]
        mov [rsp + 32], rax
        call [rbx + 312]        ; LocateHandleBuffer: the disks
        test rax, rax
        jnz .r
        xor r14d, r14d
.disk:  cmp r14, [nx_count]
        jae .r
        mov rcx, [nx_list]
        mov rcx, [rcx + r14 * 8]
        inc r14
        lea rdx, [bio_guid]
        lea r8, [nx_bio]
        call [rbx + 152]
        test rax, rax
        jnz .disk
        mov rax, [nx_bio]
        mov rax, [rax + 8]      ; what is in it
        cmp byte [rax + 5], 0   ; nothing
        je .disk
        cmp byte [rax + 6], 0   ; a part of a disk: the map counts from the disk's start
        jne .disk
        cmp dword [rax + 12], 512
        jne .disk
        mov rax, r13            ; the mark is in the last piece's last 8 sectors
        shl rax, 4
        mov rdx, [r12 + rax + 32]
        add rdx, [r12 + rax + 40]
        sub rdx, 8
        mov r8d, 512
        mov r9, [nx_buf]
        call .read
        jnz .disk
        mov rsi, [nx_buf]
        mov rax, 'SLOPFILE'
        cmp [rsi], rax
        jne .disk
        add rsi, 8
        lea rdi, [r12 + 8]
        mov ecx, 32
        cld
        repe cmpsb
        jne .disk

        mov eax, NX_AT          ; the place is on this disk: the head
        call .where
        jc .r
        mov [nx_head], rax
        mov rdx, rax
        mov r8d, 512
        mov r9, [nx_buf]
        call .read
        jnz .r
        mov rsi, [nx_buf]
        mov rax, 'BRIXNEXT'
        cmp [rsi], rax
        jne .r
        mov eax, [rsi + 8]
        cmp eax, NX_NEW
        je .st
        cmp eax, NX_GOOD
        jne .r
.st:    mov rax, BUILD_STAMP
        cmp [rsi + 24], rax
        jbe .r                  ; no newer than we are
        mov r15, [rsi + 16]     ; its bytes
        lea rax, [r15 - 1]
        cmp rax, (NX_LEN - NX_DATA) * 512
        jae .r
        lea rcx, [r15 + 4095]
        shr rcx, 12
        lea r9, [nx_img]
        call .pages
        jnz .r
        xor r14d, r14d          ; the bytes read
.more:  mov rax, r14
        shr rax, 9
        add rax, NX_AT + NX_DATA
        call .where
        jc .drop
        shl rcx, 9              ; to the end of this piece,
        mov r8, r15
        sub r8, r14
        add r8, 511
        and r8, -512            ; of the image,
        cmp r8, rcx
        cmova r8, rcx
        mov ecx, NX_STEP        ; or of this step
        cmp r8, rcx
        cmova r8, rcx
        mov rdx, rax
        mov r9, [nx_img]
        add r9, r14
        add r14, r8
        call .read
        jnz .drop
        cmp r14, r15
        jb .more
        mov rcx, [nx_img]
        mov rdx, r15
        lea r8, [nx_crc]
        call [rbx + 344]        ; CalculateCrc32
        test rax, rax
        jnz .drop
        mov rsi, [nx_buf]
        mov eax, [nx_crc]
        cmp eax, [rsi + 12]
        jne .drop
        cmp dword [rsi + 8], NX_GOOD
        je .load
        mov dword [rsi + 8], NX_TRIED   ; its one try: on the disk before it starts
        mov rcx, [nx_bio]
        mov rax, [rcx + 8]
        mov edx, [rax]
        mov r8, [nx_head]
        mov r9d, 512
        mov [rsp + 32], rsi
        call [rcx + 32]         ; WriteBlocks
        test rax, rax
        jnz .drop
        mov rcx, [nx_bio]
        call [rcx + 40]         ; FlushBlocks
        test rax, rax
        jnz .drop
.load:  xor ecx, ecx
        mov rdx, [efi_handle]
        xor r8d, r8d
        mov r9, [nx_img]
        mov [rsp + 32], r15
        lea rax, [nx_new]
        mov [rsp + 40], rax
        call [rbx + 200]        ; LoadImage, from memory
        mov r14, rax
        call .free
        test r14, r14
        jnz .r
        mov rcx, [nx_new]
        lea rdx, [li_guid]
        lea r8, [fl_p]
        call [rbx + 152]
        test rax, rax
        jnz .r
        mov rdx, [fl_p]
        mov rax, [nx_dev]
        mov [rdx + 24], rax     ; the disk we came from is its disk too,
        lea rdi, [nx_pass]
        mov dword [rdx + 48], NX_PASS
        mov [rdx + 56], rdi     ; and what we read from it need not be read again
        mov rax, 'BRIXPASS'
        cld
        stosq
        lea rsi, [files_at]
        mov ecx, (NX_PASS - 8) / 8
        rep movsq
        mov rcx, [nx_new]
        xor edx, edx
        xor r8d, r8d
        call [rbx + 208]        ; StartImage: back only if it gave up
        jmp .r
.drop:  call .free
.r:     lea rsp, [rbp - 48]
        pop r15
        pop r14
        pop r13
        pop r12
        pop rdi
        pop rsi
        pop rbp
        ret

; rcx = pages, r9 = where their address goes. ZF if we have them.
.pages: push rbp
        mov rbp, rsp
        sub rsp, 32
        and rsp, -16
        mov r8, rcx
        xor ecx, ecx            ; anywhere
        mov edx, 2              ; EfiLoaderData
        call [rbx + 40]         ; AllocatePages
        leave
        test rax, rax
        ret
; the image's bytes as read, back to UEFI
.free:  push rbp
        mov rbp, rsp
        sub rsp, 32
        and rsp, -16
        mov rcx, [nx_img]
        lea rdx, [r15 + 4095]
        shr rdx, 12
        call [rbx + 48]         ; FreePages
        leave
        ret
; rdx = the disk's sector, r8 = bytes, r9 = where to. ZF if it was read.
.read:  push rbp
        mov rbp, rsp
        sub rsp, 48
        and rsp, -16
        mov [rsp + 32], r9
        mov r9, r8
        mov r8, rdx
        mov rcx, [nx_bio]
        mov rax, [rcx + 8]
        mov edx, [rax]          ; the medium's number
        call [rcx + 24]         ; ReadBlocks
        leave
        test rax, rax
        ret
; rax = a sector of the place: rax = it on the disk, rcx = the sectors from there to the
; end of its piece. CF if the place has no such sector (its last 8 are the mark's).
.where: lea rsi, [r12 + 48]
        mov rdx, r13
.n:     mov rcx, [rsi + 8]
        cmp rdx, 1
        jne .m
        sub rcx, 8
        jc .q
.m:     cmp rax, rcx
        jb .in
        sub rax, rcx
        add rsi, 16
        dec rdx
        jnz .n
        stc
.q:     ret
.in:    sub rcx, rax
        add rax, [rsi]
        clc
        ret

bio_guid:                       ; EFI_BLOCK_IO_PROTOCOL
        dd 0x964E5B21
        dw 0x6459, 0x11d2
        db 0x8E, 0x39, 0x00, 0xA0, 0xC9, 0x69, 0x72, 0x3B
