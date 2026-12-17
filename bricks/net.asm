; net: QEMU's virtio network card, driven the legacy way, through I/O ports. At START it
; sets the card up and says so with SENT (n = NET_TXBUFS: the frames it may be lent at
; once, a = its MAC address). Each frame that comes in goes out as FRAME (n = bytes,
; a = where, physical). This brick sits after linux, so it hears its own FRAME once
; linux has read it, and only then gives the memory back to the card. WIRE lends it a
; frame to send. Each interrupt first gives back those sent, with SENT; once it has all
; NET_TXBUFS, it asks the card for an interrupt for that. Idle, it does nothing.
NT_QUEUE equ 3 * 4096           ; a queue: its descriptors, buffers to take, those done
NT_BUF   equ 2048               ; a frame in: the virtio header, then the frame

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
net_hears equ bit(START) | bit(IRQ) | bit(FRAME) | bit(WIRE) | bit(KEY)
%else
net_hears equ bit(START) | bit(IRQ) | bit(FRAME) | bit(WIRE)
%endif
net_sends equ bit(FRAME) | bit(SENT)
net_lines equ IRQ_PCI
net:    mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh breaks this brick with Ctrl-O
        jne .real
        cmp dword [rdi + 4], 0x0F
        jne .real
        ud2
.real:
%endif
        cmp eax, IRQ
        je nt_irq
        cmp eax, FRAME
        je nt_frame
        cmp eax, WIRE
        je nt_wire
        cmp eax, START
        je nt_start
        ret

; nt_irq: the card's interrupt. First the frames it sent go back, so that linux has
; buffers out for its answers to what comes in; then each frame it filled goes out as
; FRAME.
nt_irq: mov eax, [rdi + 4]
        cmp eax, [nt_line]
        jne .r
        mov edx, [nt_io]
        test edx, edx
        jz .r                   ; no card: line 0 is the timer's
        add edx, 0x13
        in al, dx               ; reading the cause lowers the line
        call nt_give
.next:  mov rsi, [nt_qu]
        mov ax, [rsi + 2]
        cmp ax, [nt_rxn]
        je .r
        movzx ecx, word [nt_rxn]
        inc word [nt_rxn]
        mov edx, [nt_qn]
        dec edx
        and ecx, edx
        mov eax, [rsi + 4 + rcx * 8]    ; which buffer
        and eax, NET_BUFS - 1
        mov esi, [rsi + 8 + rcx * 8]    ; and how much it holds
        sub esi, 10
        jbe .back               ; nothing past the header
        mov ecx, eax            ; b: the buffer, for nt_frame
        shl eax, 11
        add rax, [nt_rxphys]
        lea rdx, [rax + 10]     ; past the header
        push rcx
        mov edi, FRAME
        call send
        test eax, eax
        pop rax
        jnz .back               ; lost on a full queue: the card may fill it again
        inc dword [nt_lent]
        jmp .next
.back:  call nt_back
        jmp .next
.r:     ret

; nt_frame: its own FRAME, back after every brick before it: the buffer is free again.
; With none lent, the FRAME is from before the brick was started again, and the card
; has that buffer already.
nt_frame:
        cmp dword [nt_lent], 0
        je nt_back.r
        mov eax, [rdi + 16]
        dec dword [nt_lent]
        ; on into nt_back

; nt_back: give buffer eax back to the card. Once none is lent, tell the card.
nt_back:
        mov rsi, [nt_qa]
        movzx ecx, word [rsi + 2]
        mov edx, [nt_qn]
        dec edx
        and edx, ecx
        mov [rsi + 4 + rdx * 2], ax
        inc ecx
        mov [rsi + 2], cx
        cmp dword [nt_lent], 0
        jne .r
        mov edx, [nt_io]
        add edx, 0x10
        xor eax, eax            ; queue 0 has buffers again
        out dx, ax
.r:     ret

; nt_wire: a WIRE message: the frame goes to the card, behind the shared header. If the
; card now has every frame, ask for an interrupt once it has sent some.
nt_wire:
        cmp dword [nt_io], 0
        je .r                   ; no card here: the frame is the wifi brick's
        cmp dword [rdi + 4], 0
        je .ask
        movzx eax, word [nt_txn]
        mov ecx, eax
        and ecx, NET_TXBUFS - 1
        shl ecx, 5              ; its two descriptors: the header, then the frame
        mov rdx, [rdi + 8]
        mov [nt_q + NT_QUEUE + rcx + 16], rdx
        mov edx, [rdi + 4]
        mov [nt_q + NT_QUEUE + rcx + 24], edx
        shr ecx, 4              ; the first one starts it
        mov rsi, [nt_qa + 8]
        mov edx, [nt_qn + 4]
        dec edx
        and edx, eax
        mov [rsi + 4 + rdx * 2], cx
        inc eax
        mov [nt_txn], ax
        mov [rsi + 2], ax
        mov edx, [nt_io]
        add edx, 0x10
        mov eax, 1              ; queue 1 has a frame
        out dx, ax
        mov ax, [nt_txn]
        sub ax, [nt_txr]
        cmp ax, NET_TXBUFS
        jb .r
        mov byte [nt_full], 1
        mov word [rsi], 0       ; interrupts for frames sent, for now
        mfence                  ; it may have sent some before it saw that
        jmp nt_give
.ask:   mov edi, SENT           ; the tcpip brick was started again: say anew what there is
        movzx eax, word [nt_txn]
        sub ax, [nt_txr]
        mov esi, NET_TXBUFS
        sub esi, eax
        mov rdx, [nt_mac]
        mov r8d, 1 << 16
        jmp send
.r:     ret

; nt_give: give back the frames the card has sent, with SENT.
nt_give:
        mov rax, [nt_qu + 8]
        mov si, [rax + 2]
        sub si, [nt_txr]
        jz .r
        movzx esi, si
        mov edi, SENT
        xor edx, edx            ; no address: not a card's first word
        xor r8d, r8d
        call send
        test eax, eax
        jnz .r                  ; lost on a full queue: again at the next interrupt
        add [nt_txr], si
        mov byte [nt_full], 0
        mov rax, [nt_qa + 8]
        mov word [rax], 1       ; no interrupts for frames sent again
.r:     ret

; nt_start: find the card, give it its queues and buffers, switch it on, and say so.
nt_start:
        push rbx
        xor ebx, ebx
.slot:  xor ecx, ecx
        call pci
        cmp eax, 0x10001AF4     ; virtio (0x1AF4), a network card (0x1000)
        je .found
        inc ebx
        cmp ebx, 32
        jb .slot
        jmp .out                ; no card: no SENT, so sockets say so
.found: mov ecx, 0x3C
        call pci
        movzx eax, al
        mov [nt_line], eax      ; its interrupt line
        mov ecx, 4
        call pci
        or eax, 5               ; it may answer I/O and reach memory itself
        out dx, ax
        mov ecx, 0x10
        call pci
        and eax, 0xFFFC
        mov [nt_io], eax        ; its registers, as I/O ports
        lea edx, [rax + 0x12]
        xor eax, eax            ; status: start again from nothing
        out dx, al
        mov al, 3               ; then: seen, and a driver knows it
        out dx, al
        sub edx, 0x12 - 4
        mov eax, 1 << 5         ; the one feature we take: it tells its MAC address
        out dx, eax
        xor ebx, ebx            ; its two queues
.q:     mov edx, [nt_io]
        add edx, 0x0E
        mov eax, ebx
        out dx, ax
        sub edx, 2
        in ax, dx               ; the queue's size, which the card sets
        movzx eax, ax
        cmp eax, 2 * NET_TXBUFS ; a frame out takes two descriptors
        jb .off
        cmp eax, 256
        ja .off
        mov [nt_qn + rbx * 4], eax
        imul edi, ebx, NT_QUEUE
        lea rdi, [nt_q + rdi]   ; its descriptors, 16 bytes each
        shl eax, 4
        lea rcx, [rdi + rax]
        mov [nt_qa + rbx * 8], rcx      ; then the buffers it may take
        mov eax, [nt_qn + rbx * 4]
        imul eax, eax, 18
        add eax, 6 + 4095
        and eax, -4096
        add rax, rdi
        mov [nt_qu + rbx * 8], rax      ; and on a new page, those it is done with
        mov rax, rdi
        call phys
        shr rax, 12
        mov edx, [nt_io]
        add edx, 8
        out dx, eax             ; where the queue is, in pages
        inc ebx
        cmp ebx, 2
        jb .q
        lea rax, [nt_bufs]
        call phys
        mov [nt_rxphys], rax
        lea rax, [nt_hdr]
        call phys
        mov rsi, [nt_qa]
        xor ecx, ecx            ; buffer i is descriptor i of queue 0
.d:     mov edx, ecx
        shl edx, 11
        add rdx, [nt_rxphys]
        mov edi, ecx
        shl edi, 4
        mov [nt_q + rdi], rdx   ; in: the card writes it
        mov dword [nt_q + rdi + 8], NT_BUF
        mov word [nt_q + rdi + 12], 2
        mov [rsi + 4 + rcx * 2], cx
        inc ecx
        cmp ecx, NET_BUFS
        jb .d
        xor ecx, ecx            ; frame out i: descriptor 2i of queue 1, the header,
.o:     mov edi, ecx            ; then 2i + 1, the frame
        shl edi, 5
        mov [nt_q + NT_QUEUE + rdi], rax
        mov dword [nt_q + NT_QUEUE + rdi + 8], 10
        mov word [nt_q + NT_QUEUE + rdi + 12], 1
        lea edx, [rcx * 2 + 1]
        mov [nt_q + NT_QUEUE + rdi + 14], dx
        inc ecx
        cmp ecx, NET_TXBUFS
        jb .o
        mov word [rsi + 2], NET_BUFS
        mov rsi, [nt_qa + 8]
        mov word [rsi], 1       ; no interrupt for frames sent
        mov edx, [nt_io]
        add edx, 0x14
        lea rdi, [nt_mac]
        mov ecx, 6
        cld
.mac:   in al, dx
        stosb
        inc edx
        loop .mac
        mov edx, [nt_io]
        add edx, 0x12
        mov al, 7               ; status: ready
        out dx, al
        sub edx, 2
        xor eax, eax            ; queue 0 has buffers
        out dx, ax
        mov ecx, [nt_line]      ; its line fires on an edge: as a level, the 8259 would
        mov edx, 0x4D0          ; ask again and again until the brick read the cause
        cmp ecx, 8
        jb .e
        inc edx
        sub ecx, 8
.e:     in al, dx
        btr eax, ecx
        out dx, al
        mov edi, [nt_line]
        call irq_on
        mov edi, SENT
        mov esi, NET_TXBUFS
        mov rdx, [nt_mac]
        xor r8d, r8d
        call send
        jmp .out
.off:   mov edx, [nt_io]        ; a queue we cannot use: no network
        add edx, 0x12
        mov al, 0x80
        out dx, al
        mov dword [nt_io], 0
.out:   pop rbx
        ret

section .bss
                alignb 8
nt_qa:          resq 2          ; each queue: the buffers it may take,
nt_qu:          resq 2          ; and those it is done with
nt_rxphys:      resq 1          ; where the frames in are, physical
nt_mac:         resq 1          ; its MAC address, 6 bytes
nt_hdr:         resq 2          ; the virtio header of every frame out: nothing to do
nt_qn:          resd 2          ; each queue's size
nt_io:          resd 1          ; its I/O ports, 0 for no card
nt_line:        resd 1          ; its interrupt line
nt_lent:        resd 1          ; frames in out as FRAME, not back yet
nt_rxn:         resw 1          ; frames taken in
nt_txn:         resw 1          ; frames lent to send
nt_txr:         resw 1          ; and given back
nt_full:        resb 1          ; 1: it has every frame out, and may interrupt
                alignb 4096
nt_q:           resb 2 * NT_QUEUE       ; the two queues: in, then out
nt_bufs:        resb NET_BUFS * NT_BUF  ; the frames in
section .text
