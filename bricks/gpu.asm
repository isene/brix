; gpu: Intel's graphics chip in the Dell (Arrow Lake, 8086:7D51), the part that draws. This
; is the driver's second step, and the first one inside SlopOS: when /dev/gpu is written,
; the brick gives the chip's render engine one context, and checks that three numbers land
; in memory. The first comes from the ring, the second from a batch that lies in an
; address space of its own (as a program's batches will), the third from the ring again.
; All pages are RAM of this brick, not the chip's own memory as in the lab program.
; Until /dev/gpu is written the brick touches nothing but the chip's PCI id: the chip
; sleeps, and the screen is the screen brick's as before. On any other machine it says
; that there is no such chip. The wake request is held only while the run lasts: each
; one keeps the chip awake about 3 s (measured on the Dell).
; Step three: a program's own batch. The linux brick sends GPU with n = 2 when a program
; asks (the xe calls on /dev/dri/card0): a = one of GP_CTXS contexts, and the run's number
; in the high half; b = where the batch lies in the program's graphics address space;
; c = that space's top table (physical), which the linux brick builds. The brick runs one
; such batch at a time and answers GPUDONE. It looks for the end for about 2 ms right
; after the start, then at each TICK (every 10 ms while a batch runs): an interrupt will
; replace those looks.
; Facts from Intel's documents as Linux's i915 names them; no code of it.

GP_IO     equ 0xFFFF850000000000 ; where the chip's registers show, uncached (PML4 slot 266)
GP_RCS    equ 0x2000            ; the render engine's registers
GP_GGTT   equ 0x800000          ; the chip's own page table, 8 MiB into its registers
GP_G      equ 0x60000000        ; the addresses this brick takes in that table
GP_PAGES  equ 32                ; its pages: the context (24: the chip saves all of it),
GP_RING   equ 24                ; the ring of commands,
GP_HWSP   equ 25                ; the page where the engine says what it switched to,
GP_BATCH  equ 26                ; the batch,
GP_TARGET equ 27                ; the page the three numbers land in,
GP_PML4   equ 28                ; and the four tables of the batch's own address space
GP_PDP    equ 29
GP_PD     equ 30
GP_PT     equ 31
GP_VA     equ 0x100000          ; where that space shows the batch; the target follows it
GP_CTX    equ 5                 ; the context's number: never 0, which the chip takes as none
GP_TRIES  equ 100               ; TICKs the engine gets (about a second)
GP_SPIN   equ 2000              ; looks for a batch's end right after its start (about 2 ms)
GP_SETTLE equ 200               ; then this long for the context to be saved (about 0.2 ms)
GP_CPG    equ 26                ; pages of each: 24 the chip saves, the ring, one spare
GP_X      equ GP_PAGES          ; where they start among the brick's pages in the chip's table
GP_DONE   equ GP_X + GP_CTXS * GP_CPG   ; the page each run's number lands in when it ends,
GP_XHWSP  equ GP_DONE + 1       ; and the page the engine writes when programs' batches run
GP_XPAGES equ GP_CTXS * GP_CPG + 3     ; (a page of its own for each engine)
GP_BCS    equ 0x22000           ; the copy engine's registers
GP_QN     equ 16                ; batches that may wait for the one that runs
GP_SPINI  equ 300               ; the looks after a start when the chip says "done" itself
GP_MSTR   equ 0x190010          ; the chip's interrupts: all of them on or off (bit 31),
GP_IDW    equ 0x190018          ; which engines have one waiting,
GP_IEN    equ 0x190030          ; which the render and copy engines may raise,
GP_IID    equ 0x190060          ; what one engine's is (bit 31: the answer is there),
GP_ISEL   equ 0x190070          ; the engine asked about,
GP_IMR    equ 0x190090          ; and the render engine's mask (the copy engine's 16 on)
GP_ICS    equ 0x100             ; an engine's "a context was put away"
GP_IMANY  equ 64                ; interrupts one batch may bring before the brick stops them

gpu_hears equ bit(START) | bit(TICK) | bit(GPU) | bit(IRQ)
gpu_sends equ bit(TEXT) | bit(GPUDONE)
gpu_lines equ bit(16)           ; the chip's own message (MSI): a batch ended
gpu:    mov eax, [rdi]
        cmp eax, IRQ
        je gp_irq
        cmp eax, TICK
        je gp_tick
        cmp eax, GPU
        je gp_ask
        cmp eax, START
        je gp_start
gp_r:   ret

; gp_start: is the chip there? Nothing else.
gp_start:
        mov byte [gp_wait], 0
        mov byte [gp_found], 0
        push rbx
        mov ebx, 2
        xor ecx, ecx
        call pci
        cmp eax, 0x7D518086
        jne .out
        mov byte [gp_found], 1
.out:   pop rbx
        ret

; gp_ask: GPU: n = 1 tries the chip, n = 2 runs a program's batch.
gp_ask: cmp dword [rdi + 4], 2
        je gp_exec
        cmp dword [rdi + 4], 3  ; "irq" was written to /dev/gpu: the chip may interrupt
        jne .t                  ; from the next batch on. Off until asked: a trial
        cmp byte [gp_irqwant], 0
        jne gp_r
        mov byte [gp_irqwant], 1
        lea rsi, [gp_mwant]
        mov edx, gp_mwant_n
        jmp print
.t:
        cmp dword [rdi + 4], 1
        jne gp_r
; gp_run: /dev/gpu was written. Wake the chip, build the pages, name them in the chip's
; table, and hand the context to the engine. The TICKs then look for the three numbers.
gp_run: cmp byte [gp_found], 0
        jne .have
        lea rsi, [gp_mnone]
        mov edx, gp_mnone_n
        jmp print
.have:  cmp byte [gp_wait], 0
        jne gp_r                ; a run is on its way
        call gp_stat
        push rbx
        push r12
        push r13
        call gp_map
        mov eax, 0x00010001
        call gp_wake
        jnc .awake
        lea rsi, [gp_mdead]
        mov edx, gp_mdead_n
        call print
        jmp .out
.awake: lea rdi, [gp_mem]
        mov ecx, GP_PAGES * 512
        xor eax, eax
        cld
        rep stosq
        xor ebx, ebx            ; the chip's table: each page's place in memory, and "there"
.pte:   mov eax, ebx
        call gp_pp
        or rax, 1
        mov [r12 + GP_GGTT + (GP_G >> 12) * 8 + rbx * 8], rax
        inc ebx
        cmp ebx, GP_PAGES
        jb .pte
        mov dword [r12 + 0x101008], 1           ; the table changed
        mov eax, GP_PDP                         ; the batch's own space: four tables down
        call gp_pp                              ; to the batch and the target
        or rax, 3
        mov [gp_mem + GP_PML4 * 4096], rax
        mov eax, GP_PD
        call gp_pp
        or rax, 3
        mov [gp_mem + GP_PDP * 4096], rax
        mov eax, GP_PT
        call gp_pp
        or rax, 3
        mov [gp_mem + GP_PD * 4096], rax
        mov eax, GP_BATCH
        call gp_pp
        or rax, 3
        mov [gp_mem + GP_PT * 4096 + (GP_VA >> 12) * 8], rax
        mov eax, GP_TARGET
        call gp_pp
        or rax, 3
        mov [gp_mem + GP_PT * 4096 + (GP_VA >> 12) * 8 + 8], rax
        lea rsi, [gp_ring]
        lea rdi, [gp_mem + GP_RING * 4096]
        mov ecx, gp_ring_n
        rep movsd
        lea rsi, [gp_batch]
        lea rdi, [gp_mem + GP_BATCH * 4096]
        mov ecx, gp_batch_n
        rep movsd
        lea rsi, [gp_image]                     ; the context's registers, its second page
        lea rdi, [gp_mem + 4096]
        mov ecx, 128
        rep movsd
        mov eax, GP_PML4
        call gp_pp
        mov [gp_mem + 4096 + 0x33 * 4], eax     ; where the batch's space starts
        shr rax, 32
        mov [gp_mem + 4096 + 0x31 * 4], eax
        lea rdi, [gp_mem]                       ; the chip reads memory, not this core's
        mov ecx, GP_PAGES * 64                  ; cache: push every line out
.fl:    clflush [rdi]
        add rdi, 64
        dec ecx
        jnz .fl
        mfence
        mov dword [r12 + GP_RCS + 0x98], 0xFFFFFFFF     ; the engine alone writes its page
        mov dword [r12 + GP_RCS + 0x29C], 0x00080008    ; contexts by the ports below
        mov dword [r12 + GP_RCS + 0x9C], 0x01000000     ; the ring may run
        mov dword [r12 + GP_RCS + 0x80], GP_G + GP_HWSP * 4096
        mov eax, [r12 + GP_RCS + 0x80]
        mov dword [r12 + GP_RCS + 0x510], GP_G | 0x11D  ; the context: there, restored in
        mov dword [r12 + GP_RCS + 0x514], GP_CTX << 7   ; full, 4-level tables; its number
        mov dword [r12 + GP_RCS + 0x518], 0
        mov dword [r12 + GP_RCS + 0x51C], 0
        mov dword [r12 + GP_RCS + 0x550], 1             ; take the ports
        mov byte [gp_wait], GP_TRIES
        mov eax, 10
        call tick_want
.out:   pop r13
        pop r12
        pop rbx
        ret

; gp_map: let the chip answer at its registers and read memory, and show the registers.
; r12 = them. Changes rax rcx rdx.
gp_map: push rbx
        push r13
        mov ebx, 2
        mov ecx, 4
        call pci
        or eax, 6               ; it answers at its registers and reads memory itself
        out dx, ax
        mov ecx, 0x10           ; BAR 0, 64 bits wide: the registers
        call pci
        mov r13d, eax
        and r13d, -16
        mov ecx, 0x14
        call pci
        shl rax, 32
        or r13, rax
        mov rax, r13
        and rax, -0x40000000
        or rax, 0x9B            ; present, writable, uncached, 1 GiB
        mov [gp_pdpt], rax
        lea rax, [gp_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 266 * 8], rax
        and r13d, 0x3FFFFFFF
        mov r12, GP_IO
        add r12, r13
        invlpg [r12]
        mov [gp_regs], r12
        pop r13
        pop rbx
        ret

; gp_pp: eax = one of the brick's pages. rax = where it lies in memory. Changes rdx.
gp_pp:  shl eax, 12
        lea rdx, [gp_mem]
        add rax, rdx
        jmp phys

; gp_wake: eax = 0x00010001 to keep the chip's graphics part and its render part awake,
; 0x00010000 to let them sleep. r12 = the registers. Carry set if the chip did not
; answer in about 50 ms. Changes rax rcx rdx rsi rdi r9.
gp_wake:
        mov r9d, eax
        mov esi, eax
        and esi, 1
        mov edx, 0xA188
        mov edi, 0xDFC
        call .one
        jc .r
        mov edx, 0xA278
        mov edi, 0xD84
.one:   mov [r12 + rdx], r9d
        mov ecx, 50000
.w:     mov eax, [r12 + rdi]
        and eax, 1
        cmp eax, esi
        je .ok
        in al, 0x80             ; about a microsecond
        dec ecx
        jnz .w
        stc
.r:     ret
.ok:    clc
        ret

; gp_tick: while a run waits: are the three numbers there? After GP_TRIES looks it gives
; up. Either way it says so, with what the engine's registers hold, and lets the chip sleep.
gp_tick:
        cmp byte [gp_busy], 0
        jne gp_xtick
        cmp byte [gp_wait], 0
        je gp_r
        clflush [gp_mem + GP_TARGET * 4096]     ; read memory, not an old line of the cache
        mfence
        lea rsi, [gp_mok]
        mov edx, gp_mok_n
        cmp dword [gp_mem + GP_TARGET * 4096], 0x51090001
        jne .not
        cmp dword [gp_mem + GP_TARGET * 4096 + 4], 0x51090002
        jne .not
        cmp dword [gp_mem + GP_TARGET * 4096 + 8], 0x51090003
        je .say
.not:   dec byte [gp_wait]
        jz .late
        mov eax, 10
        jmp tick_want
.late:  lea rsi, [gp_mlate]
        mov edx, gp_mlate_n
.say:   mov byte [gp_wait], 0
        call print
        call gp_dump
        push r12
        mov r12, [gp_regs]      ; gp_wake reaches the registers through r12
        mov eax, 0x00010000
        call gp_wake
        pop r12
        ret

; gp_dump: one line with the engine's registers and what it wrote, for a run that failed.
gp_dump:
        cmp qword [gp_regs], 0
        je .none
        push rbx
        push r12
        mov r12, [gp_regs]
        lea rdi, [gp_line]
        lea rbx, [gp_names]
        cld
.reg:   movzx ecx, byte [rbx]   ; a name, then the register's number
        test ecx, ecx
        jz .mem
        lea rsi, [rbx + 1]
        rep movsb
        mov eax, [rsi]
        lea rbx, [rsi + 4]
        mov ecx, eax            ; an engine's register: the engine that ran last
        sub ecx, GP_RCS
        cmp ecx, 0x1000
        jae .abs
        add eax, [gp_eoff]
.abs:   mov eax, [r12 + rax]
        call gp_hex
        jmp .reg
.mem:   clflush [gp_mem + GP_HWSP * 4096 + 64]
        mfence
        lea rsi, [gp_ntgt]
        mov ecx, gp_ntgt_n
        rep movsb
        lea rbx, [gp_mem + GP_TARGET * 4096]
        mov r8d, 3
        call gp_words
        lea rsi, [gp_nhws]
        mov ecx, gp_nhws_n
        rep movsb
        lea rbx, [gp_mem + GP_HWSP * 4096 + 64] ; what the engine switched to, and from
        mov r8d, 4
        call gp_words
        mov al, 10
        stosb
        lea rsi, [gp_line]
        mov rdx, rdi
        sub rdx, rsi
        call print
        pop r12
        pop rbx
.none:  ret

; gp_words: write r8d dwords from rbx at rdi, in hex, a space before each.
gp_words:
        mov al, ' '
        stosb
        mov eax, [rbx]
        add rbx, 4
        call gp_hex
        dec r8d
        jnz gp_words
        ret

; gp_hex: write eax at rdi as 8 hex digits. Changes rax rcx rdx.
gp_hex: mov edx, eax
        mov ecx, 8
.d:     rol edx, 4
        mov eax, edx
        and eax, 15
        cmp al, 10
        jb .n
        add al, 7               ; A to F
.n:     add al, '0'
        stosb
        dec ecx
        jnz .d
        ret

; gp_exec: a program's batch (GPU, n = 2). It waits its turn; with none running it starts.
gp_exec:
        movzx eax, byte [gp_qn]
        cmp eax, GP_QN
        jb .room
        mov rdx, [rdi + 8]      ; no room: it failed
        jmp gp_no
.room:  movzx ecx, byte [gp_qt]
        lea ecx, [rcx + rcx * 2]
        mov rax, [rdi + 8]
        mov [gp_q + rcx * 8], rax
        mov rax, [rdi + 16]
        mov [gp_q + rcx * 8 + 8], rax
        mov rax, [rdi + 24]
        mov [gp_q + rcx * 8 + 16], rax
        inc byte [gp_qt]
        and byte [gp_qt], GP_QN - 1
        inc byte [gp_qn]
        cmp byte [gp_busy], 0
        jne gp_r
; gp_next: start the batch that waited longest. With none, the chip may sleep.
gp_next:
        mov byte [gp_busy], 0
        mov byte [gp_wait], 0   ; or the next TICK takes the looks left for step two's
        cmp byte [gp_qn], 0
        jne .one
        cmp byte [gp_awake], 0
        je gp_r
        mov byte [gp_awake], 0
        push r12
        mov r12, [gp_regs]
        mov eax, 0x00010000
        call gp_wake
        pop r12
        ret
.one:   movzx ecx, byte [gp_qh]
        lea ecx, [rcx + rcx * 2]
        mov rax, [gp_q + rcx * 8]
        mov [gp_cur], rax
        mov rax, [gp_q + rcx * 8 + 8]
        mov [gp_cur + 8], rax
        mov rax, [gp_q + rcx * 8 + 16]
        mov [gp_cur + 16], rax
        inc byte [gp_qh]
        and byte [gp_qh], GP_QN - 1
        dec byte [gp_qn]
        mov byte [gp_busy], 1
        cmp byte [gp_cur], GP_CTXS
        jae gp_fail
        cmp byte [gp_cur + 1], 1        ; the engine: 0 render, 1 copy
        ja gp_fail
        cmp byte [gp_found], 0
%ifdef TEST
        je gp_sim               ; no chip in the test: the brick reads the batch itself
%else
        je gp_fail
%endif
        cmp byte [gp_dead], 0
        jne gp_fail
        jmp gp_submit

; gp_fail: the batch that runs failed. gp_ok: it ran. Say so, and start the next.
gp_fail:
        mov rdx, [gp_cur]
        call gp_no
        jmp gp_next
gp_ok:  mov rdx, [gp_cur]
        xor esi, esi
        call gp_say
        jmp gp_next
; gp_no: GPUDONE for run rdx: it failed. gp_say: the same with esi = how it went.
gp_no:  mov esi, 1
gp_say: mov edi, GPUDONE
        xor ecx, ecx
        xor r8d, r8d
        jmp send

; gp_submit: hand the batch in gp_cur to the engine, in its context.
gp_submit:
        push rbx
        push r12
        cmp qword [gp_regs], 0
        jne .have
        call gp_map
.have:  mov r12, [gp_regs]
        cmp byte [gp_awake], 0
        jne .awake
        mov eax, 0x00010001
        call gp_wake
        jnc .up
        lea rsi, [gp_mdead]
        mov edx, gp_mdead_n
        call print
        pop r12
        pop rbx
        jmp gp_fail
.up:    mov byte [gp_awake], 1
.awake: cmp byte [gp_named], 0
        jne .named
        ; No look at what the places have first: the table lives in memory that keeps
        ; its content over a warm restart, so it has this brick's entries of the boot
        ; before and, further on, bytes nobody wrote. Only the firmware's screen (at the
        ; table's start) and this brick use the table.
        mov byte [gp_named], 1
        xor ebx, ebx            ; the chip's table: the contexts' pages, once
.pte:   mov eax, ebx
        shl eax, 12
        lea rdx, [gp_xmem]
        add rax, rdx
        call phys
        or rax, 1
        mov [r12 + GP_GGTT + ((GP_G >> 12) + GP_X) * 8 + rbx * 8], rax
        inc ebx
        cmp ebx, GP_XPAGES
        jb .pte
        mov dword [r12 + 0x101008], 1
.named: cmp byte [gp_irqwant], 1
        jne .nm
        mov byte [gp_irqwant], 2
        call gp_ion
.nm: movzx ebx, byte [gp_cur]        ; the context
        imul ebx, ebx, GP_CPG
        mov eax, ebx
        shl eax, 12
        lea rdx, [gp_xmem]
        add rdx, rax                    ; its pages
        push r13
        xor r13d, r13d                  ; r13: how far the engine's registers are from
        cmp byte [gp_cur + 1], 0        ; the render engine's
        je .eng
        mov r13d, GP_BCS - GP_RCS
.eng:   cmp byte [gp_cur + 2], 0
        jne .new
        ; A queue that ran before: the chip saved all its state in these pages when the
        ; batch ended, and loads it again now. A program counts on that: it sets its
        ; drawing state once, not in every batch. Only the ring starts anew.
        mov dword [rdx + 4096 + 3 * 4], 0x00090008
        mov dword [rdx + 4096 + 5 * 4], 0
        jmp .rcs
.new:   lea rsi, [gp_image]             ; a queue's first batch: its registers from here,
        lea rdi, [rdx + 4096]           ; and nothing else loaded
        mov ecx, 128
        cld
        rep movsd
        test r13d, r13d
        jz .rcs
        lea rdi, [rdx + 4096 + 2 * 4]   ; the copy engine: the same page with its own
                                        ; register numbers, and an end after the tables
        mov ecx, 15
.b1:    add [rdi], r13d
        add rdi, 8
        dec ecx
        jnz .b1
        lea rdi, [rdx + 4096 + 34 * 4]
        mov ecx, 9
.b2:    add [rdi], r13d
        add rdi, 8
        dec ecx
        jnz .b2
        lea rdi, [rdx + 4096 + 52 * 4]
        mov ecx, 0x70 - 52
        xor eax, eax
        rep stosd
        mov dword [rdx + 4096 + 52 * 4], 0x05000001
.rcs:   mov [gp_eoff], r13d
        add r13, r12                    ; now: where the engine's registers show
        lea eax, [rbx + GP_X + 24]      ; the ring: its page, and the 8 words below
        shl eax, 12
        add eax, GP_G
        mov [rdx + 4096 + 9 * 4], eax
        mov dword [rdx + 4096 + 7 * 4], 8 * 4
        mov rax, [gp_cur + 16]          ; where the program's space starts
        mov [rdx + 4096 + 0x33 * 4], eax
        shr rax, 32
        mov [rdx + 4096 + 0x31 * 4], eax
        lea rdi, [rdx + 24 * 4096]
        mov dword [rdi], 0x18800101     ; run the batch, in that space,
        mov rax, [gp_cur + 8]
        mov [rdi + 4], rax
        mov dword [rdi + 12], 0x10400002        ; then store the run's number
        mov dword [rdi + 16], GP_G + GP_DONE * 4096
        mov dword [rdi + 20], 0
        mov eax, [gp_cur + 4]
        mov [rdi + 24], eax
        mov dword [rdi + 28], 0
        clflush [rdi]
        mov ecx, 2 * 64                 ; and out of this core's cache with the registers
        lea rdi, [rdx + 4096 - 64]
.fl:    add rdi, 64
        clflush [rdi]
        dec ecx
        jnz .fl
        mfence
        mov dword [r13 + GP_RCS + 0x98], 0xFFFFFFFF
        cmp byte [gp_irqon], 0
        je .noi
        mov dword [r13 + GP_RCS + 0xA8], ~GP_ICS        ; the engine may say "put away"
        mov dword [gp_irqs], 0
.noi:
        mov dword [r13 + GP_RCS + 0x29C], 0x00080008
        mov dword [r13 + GP_RCS + 0x9C], 0x01000000
        movzx eax, byte [gp_cur + 1]    ; each engine writes a page of its own
        add eax, GP_XHWSP
        shl eax, 12
        add eax, GP_G
        mov [r13 + GP_RCS + 0x80], eax
        mov eax, [r13 + GP_RCS + 0x80]
        lea eax, [rbx + GP_X]
        shl eax, 12
        add eax, GP_G | 0x11D
        mov [r13 + GP_RCS + 0x510], eax
        movzx eax, byte [gp_cur]
        add eax, GP_CTX + 1             ; each context has a number of its own
        shl eax, 7
        mov [r13 + GP_RCS + 0x514], eax
        mov dword [r13 + GP_RCS + 0x518], 0
        mov dword [r13 + GP_RCS + 0x51C], 0
        mov dword [r13 + GP_RCS + 0x550], 1
        pop r13
        ; Most batches end within a millisecond, and the timer's TICK is 10 ms away:
        ; look for the end right here for a short while first. A long batch is left
        ; to the TICKs, as before.
        mov ebx, GP_SPIN
        cmp byte [gp_irqon], 0
        je .spin
        mov ebx, GP_SPINI       ; the chip says when: a short look is enough
.spin:  in al, 0x80             ; about a microsecond
        call gp_ended
        je .fast
        dec ebx
        jnz .spin
        mov byte [gp_wait], GP_TRIES
        mov byte [gp_cool], 0
        mov eax, 10
        call tick_want
        pop r12
        pop rbx
        ret
.fast:  inc dword [gp_nfast]
        mov ebx, GP_SETTLE      ; the head is saved early: give the engine the time to
.set:   in al, 0x80             ; save the rest of the context before the next batch
        dec ebx                 ; may change those pages
        jnz .set
        pop r12
        pop rbx
        jmp gp_ok

; gp_ended: has the batch that runs ended, and has the engine put its context away? ZF
; set when both. The run's number has landed, and the ring's head, which the brick set
; to 0 in the context's pages, is saved there as the ring's end. Changes rax, rdx.
gp_ended:
        clflush [gp_xmem + (GP_DONE - GP_X) * 4096]    ; read memory, not the cache
        movzx eax, byte [gp_cur]
        imul eax, eax, GP_CPG * 4096
        lea rdx, [gp_xmem + 4096]
        add rdx, rax
        clflush [rdx]
        mfence
        mov eax, [gp_cur + 4]
        cmp [gp_xmem + (GP_DONE - GP_X) * 4096], eax
        jne .r
        mov eax, [rdx + 5 * 4]
        and eax, 0x1FFFFC
        cmp eax, 8 * 4
.r:     ret

; gp_xtick: a program's batch runs: has its number landed? The TICK after that the
; engine has put the context away, and the next batch may start. After GP_TRIES looks
; the brick gives up, for good: an engine that stands still is not kicked again.
gp_xtick:
        cmp byte [gp_cool], 0
        je .look
        inc dword [gp_ntick]
        jmp gp_ok
.look:
        clflush [gp_xmem + (GP_DONE - GP_X) * 4096]
        mfence
        mov eax, [gp_cur + 4]
        cmp [gp_xmem + (GP_DONE - GP_X) * 4096], eax
        jne .not
        mov byte [gp_cool], 1
        jmp .want
.not:   dec byte [gp_wait]
        jz .late
.want:  mov eax, 10
        jmp tick_want
.late:  mov byte [gp_dead], 1
        lea rsi, [gp_mstuck]
        mov edx, gp_mstuck_n
        call print
        call gp_dump
        lea rdi, [gp_line]      ; and which batch: queue and engine, its number, what landed
        mov dword [rdi], 'gpu:'
        mov byte [rdi + 4], ' '
        add rdi, 5
        mov eax, [gp_cur]
        call gp_hex
        mov al, ' '
        stosb
        mov eax, [gp_cur + 4]
        call gp_hex
        mov al, ' '
        stosb
        mov eax, [gp_xmem + (GP_DONE - GP_X) * 4096]
        call gp_hex
        mov al, 10
        stosb
        lea rsi, [gp_line]
        mov edx, 32
        call print
        call gp_where
        mov rdx, [gp_cur]
        mov esi, 2              ; it may still read the program's memory
        call gp_say
        jmp gp_next

; gp_irq: the chip's own message came (line 16; other cards share it). Take what the
; chip has waiting, so it can send the next. If the batch that runs has ended, the
; next one starts now and not at a TICK. A chip that keeps interrupting with no batch
; ending is told to stop: the TICKs do the work again.
gp_irq: cmp dword [rdi + 4], 16
        jne gp_r
        cmp byte [gp_irqon], 0
        je gp_r
        push rbx
        push r12
        mov r12, [gp_regs]
        mov dword [r12 + GP_MSTR], 0
        mov eax, [r12 + GP_MSTR]        ; what waits: bits 0 and 1 are the engines' two
        and eax, 0x7FFFFFFF             ; lists; any other is not this brick's to take
        jz .mine                        ; another card's
        test eax, ~3
        jnz .off
        xor esi, esi                    ; the two lists, 4 bytes apart
.dw:    mov ebx, [r12 + GP_IDW + rsi]
        xor ecx, ecx
.bit:   bt ebx, ecx
        jnc .nb
        mov eax, 1
        shl eax, cl
        mov [r12 + GP_ISEL + rsi], eax
        mov edx, 200
.id:    mov eax, [r12 + GP_IID + rsi]
        bt eax, 31
        jc .got
        in al, 0x80
        dec edx
        jnz .id
.got:   mov dword [r12 + GP_IID + rsi], 0x80000000
.nb:    inc ecx
        cmp ecx, 32
        jb .bit
        mov [r12 + GP_IDW + rsi], ebx
        add esi, 4
        cmp esi, 8
        jb .dw
        inc dword [gp_irqs]
        cmp dword [gp_irqs], GP_IMANY
        jb .mine
.off:   mov byte [gp_irqon], 0  ; too many for one batch, or not an engine's: off, for good
        lea rsi, [gp_mmany]
        mov edx, gp_mmany_n
        call print
        pop r12
        pop rbx
        ret
.mine:  mov dword [r12 + GP_MSTR], 0x80000000
        pop r12
        pop rbx
        cmp byte [gp_busy], 0
        je gp_r
        cmp byte [gp_wait], 0   ; the look right after the start is not over, or this
        je gp_r                 ; is the chip test
        cmp byte [gp_found], 0
        je gp_r
        clflush [gp_xmem + (GP_DONE - GP_X) * 4096]
        mfence
        mov eax, [gp_cur + 4]
        cmp [gp_xmem + (GP_DONE - GP_X) * 4096], eax
        jne gp_r                ; not this batch's end (its start interrupts too)
        push rbx
        mov ebx, GP_SPINI       ; the number lands a moment before the context is away
.w:     call gp_ended
        je .done
        in al, 0x80
        dec ebx
        jnz .w
        pop rbx
        ret
.done:  pop rbx
        inc dword [gp_nirq]
        mov byte [gp_cool], 0
        jmp gp_ok

; gp_ion: let the chip interrupt with a message of its own (MSI) when an engine has put
; a context away. gp_irqon = 1 if that went well; else the TICKs look, as before.
; r12 = the registers, the chip awake. Changes rax rbx rcx rdx rsi r8 r9 r10.
gp_ion: mov byte [gp_irqon], 0
        mov ebx, 2
        mov ecx, 4
        call pci
        bt eax, 20              ; it has a list of capabilities
        jnc .r
        mov ecx, 0x34
        call pci
        movzx r9d, al
        mov r10d, 48            ; no list is longer
.c:     and r9d, 0xFC
        jz .r
        mov ecx, r9d
        call pci
        cmp al, 5               ; MSI
        je .yes
        shr eax, 8
        movzx r9d, al
        dec r10d
        jnz .c
.r:     ret
.yes:   mov r8d, r9d
        call msi_on
        cmp eax, -1
        je .r
        mov esi, edx
        push rax
        lea ecx, [r8 + 4]
        call pci
        pop rax
        out dx, eax             ; the address,
        mov ecx, r8d
        call pci
        mov r10d, 8             ; the value: at 8, or at 12 after the address's high half
        bt eax, 23
        jnc .v
        lea ecx, [r8 + 8]       ; that high half: 0
        call pci
        xor eax, eax
        out dx, eax
        mov r10d, 12
.v:     lea ecx, [r8 + r10]
        call pci
        mov eax, esi
        out dx, eax
        mov dword [r12 + GP_MSTR], 0            ; the chip's side: only "put away" of the
        mov dword [r12 + GP_IEN], GP_ICS << 16 | GP_ICS  ; render and copy engines
        xor eax, eax                            ; and nothing from the chip's other parts
        mov [r12 + GP_IEN + 4], eax             ; (video engines, firmware, power, ...)
        mov [r12 + GP_IEN + 8], eax
        mov [r12 + GP_IEN + 12], eax
        mov [r12 + GP_IEN + 16], eax
        mov [r12 + GP_IEN + 20], eax
        mov [r12 + GP_IEN + 24], eax
        mov dword [r12 + GP_IMR], ~(GP_ICS << 16)
        mov dword [r12 + GP_IMR + 16], ~(GP_ICS << 16)
        mov ecx, r8d
        call pci
        and eax, ~(0x7F << 16)  ; one message, not masked, and on
        bts eax, 16
        out dx, eax
        mov ecx, 4              ; and no interrupt on the old line
        call pci
        bts eax, 10
        out dx, ax
        mov byte [gp_irqon], 1
        mov dword [r12 + GP_MSTR], 0x80000000
        ret

; gp_stat: one line at a chip test: how programs' batches ended so far. Fast: seen right
; after the start. Signal: the chip said so. Timer: a TICK found it.
gp_stat:
        lea rdi, [gp_line]
        lea rsi, [gp_mstat]
        mov ecx, gp_mstat_n
        cld
        rep movsb
        mov eax, [gp_nfast]
        call gp_hex
        mov al, ' '
        stosb
        mov eax, [gp_nirq]
        call gp_hex
        mov al, ' '
        stosb
        mov eax, [gp_ntick]
        call gp_hex
        mov al, 10
        stosb
        lea rsi, [gp_line]
        mov edx, gp_mstat_n + 27
        jmp print

; gp_where: four lines with the 32 words of the batch around the place where the engine
; stands (16 before it), read through the program's tables. A word no table names shows
; as BAD0BAD0. For a batch that did not end: which command was it?
gp_where:
        push rbx
        push r12
        push r13
        push r14
        mov rbx, [gp_cur + 8]           ; no chip: the batch's start
        mov r12, [gp_regs]
        test r12, r12
        jz .go
        mov eax, [gp_eoff]
        add r12, rax
        mov ebx, [r12 + GP_RCS + 0x5C]  ; the high half of where it stands,
        shl rbx, 32
        mov eax, [r12 + GP_RCS + 0x74]  ; and the low
        or rbx, rax
        and rbx, ~3
        sub rbx, 64
.go:    mov r13d, 4
.line:  lea rdi, [gp_line]
        mov dword [rdi], 'gpu:'
        add rdi, 4
        mov r14d, 8
.w:     mov al, ' '
        stosb
        push rdi
        mov rax, rbx
        call gp_simva
        pop rdi
        mov edx, 0xBAD0BAD0
        jc .put
        mov edx, [rax]
.put:   mov eax, edx
        call gp_hex
        add rbx, 4
        dec r14d
        jnz .w
        mov al, 10
        stosb
        lea rsi, [gp_line]
        mov edx, 77
        call print
        dec r13d
        jnz .line
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

%ifdef TEST
; gp_sim: no chip (QEMU): read the batch as the chip would, through the program's tables.
; It knows three commands: store a number, nothing, and the end.
gp_sim: mov rsi, [gp_cur + 8]
        mov ecx, 64
.c:     mov rax, rsi
        call gp_simva
        jc gp_fail
        mov edx, [rax]
        cmp edx, 0x05000000
        je gp_ok
        test edx, edx
        jnz .st
        add rsi, 4
        jmp .n
.st:    cmp edx, 0x10000002
        jne gp_fail
        mov r10d, [rax + 12]
        mov rax, [rax + 4]
        call gp_simva
        jc gp_fail
        mov [rax], r10d
        add rsi, 16
.n:     dec ecx
        jnz .c
        jmp gp_fail
%endif

; gp_simva: rax = an address in the program's graphics space. rax = where that is, or
; carry set if no table names it. Changes rdx rdi r8 r9.
gp_simva:
        mov r8, [gp_cur + 16]
        mov edi, 39
.l:     mov rdx, rax
        push rcx
        mov ecx, edi
        shr rdx, cl
        pop rcx
        and edx, 0x1FF
        mov r9, PHYS
        add r9, r8
        mov r8, [r9 + rdx * 8]
        test r8b, 1
        jz .no
        mov r9, 0x000FFFFFFFFFF000
        and r8, r9
        sub edi, 9
        cmp edi, 12
        jae .l
        and eax, 0xFFF
        add rax, r8
        mov r9, PHYS
        add rax, r9
        clc
        ret
.no:    stc
        ret

gp_mnone:  db "gpu: no Intel graphics chip this brick knows", 10
gp_mnone_n equ $ - gp_mnone
gp_mdead:  db "gpu: the chip did not wake", 10
gp_mdead_n equ $ - gp_mdead
gp_mok:    db "gpu: STEP TWO WORKS: the engine ran a ring and a batch in its own space, from RAM", 10
gp_mok_n   equ $ - gp_mok
gp_mlate:  db "gpu: step two did not finish; the next line says how far it came", 10
gp_mlate_n equ $ - gp_mlate
gp_mmany:  db "gpu: the chip's interrupt is off again; the timer looks for a batch's end", 10
gp_mmany_n equ $ - gp_mmany
gp_mwant:  db "gpu: the chip may interrupt from the next batch on", 10
gp_mwant_n equ $ - gp_mwant
gp_mstat:  db "gpu: batches ended fast, by signal, by timer: "
gp_mstat_n equ $ - gp_mstat
gp_mstuck: db "gpu: a program's batch did not end; the brick runs no more of them until a restart", 10
gp_mstuck_n equ $ - gp_mstuck
gp_ntgt:   db " target"
gp_ntgt_n  equ $ - gp_ntgt
gp_nhws:   db " switched"
gp_nhws_n  equ $ - gp_nhws
%macro GP_NAME 2
        db %%e - %%s
%%s:    db %1
%%e:    dd %2
%endmacro
gp_names:
        GP_NAME "gpu: el_status ", GP_RCS + 0x234
        GP_NAME " head ", GP_RCS + 0x34
        GP_NAME " tail ", GP_RCS + 0x30
        GP_NAME " acthd ", GP_RCS + 0x74
        GP_NAME " ipehr ", GP_RCS + 0x68
        GP_NAME " eir ", GP_RCS + 0xB0
        GP_NAME " csb ", GP_RCS + 0x3A0
        GP_NAME " ccid ", GP_RCS + 0x180
        GP_NAME " fault ", 0xCEC4
        GP_NAME " acthd_hi ", GP_RCS + 0x5C
        GP_NAME " instdone ", GP_RCS + 0x6C
        GP_NAME " bbaddr ", GP_RCS + 0x140
        db 0

; The ring: store 1 at the target (by the chip's table), run the batch in its own space,
; store 3. The batch: store 2 at the target as its own space shows it, and end.
        align 4
gp_ring:
        dd 0x10400002, GP_G + GP_TARGET * 4096, 0, 0x51090001
        dd 0x18800101, GP_VA, 0
        dd 0x10400002, GP_G + GP_TARGET * 4096 + 8, 0, 0x51090003
        dd 0
gp_ring_n  equ ($ - gp_ring) / 4
gp_batch:
        dd 0x10000002, GP_VA + 4096 + 4, 0, 0x51090002
        dd 0x05000000, 0
gp_batch_n equ ($ - gp_batch) / 4

; The context's register page, as this chip lays it out: commands that load registers,
; a number and a value each. The engine reads its ring, and the batch's space, from here.
gp_image:
        dd 0
        dd 0x1108101D                           ; 1: fifteen registers
        dd GP_RCS + 0x244, 0x00090009           ; restore nothing the page does not name
        dd GP_RCS + 0x34, 0                     ; the ring's head,
        dd GP_RCS + 0x30, gp_ring_n * 4         ; its tail,
        dd GP_RCS + 0x38, GP_G + GP_RING * 4096 ; where it is,
        dd GP_RCS + 0x3C, 1                     ; one page long, and on
        dd GP_RCS + 0x168, 0, GP_RCS + 0x140, 0, GP_RCS + 0x110, 0
        dd GP_RCS + 0x1C0, 0, GP_RCS + 0x1C4, 0, GP_RCS + 0x1C8, 0
        dd GP_RCS + 0x180, 0, GP_RCS + 0x2B4, 0, GP_RCS + 0x120, 0, GP_RCS + 0x124, 0
        dd 0
        dd 0x11081011                           ; 33: nine registers: the four table
        dd GP_RCS + 0x3A8, 0                    ; pointers, of which the last is used
        dd GP_RCS + 0x28C, 0, GP_RCS + 0x288, 0, GP_RCS + 0x284, 0
        dd GP_RCS + 0x280, 0, GP_RCS + 0x27C, 0, GP_RCS + 0x278, 0
        dd GP_RCS + 0x274, 0, GP_RCS + 0x270, 0 ; 0x31, 0x33: gp_run fills these in
        dd 0, 0
        dd 0x11081003                           ; 54: two registers
        dd GP_RCS + 0x5A8, 0, GP_RCS + 0x5AC, 0
        times 6 dd 0
        dd 0x11080001, GP_RCS + 0xC8, 0         ; 65: one register
        dd 0x05000001                           ; 68: the end
        times 0x71 - 69 dd 0
        dd 0x01000000                           ; 0x71: the ring is not stopped
        times 128 - 0x72 dd 0

section .bss
        alignb 4096
gp_pdpt:   resq 512             ; the window onto the registers: one entry used
gp_mem:    resb GP_PAGES * 4096 ; the pages the chip reads and writes
gp_regs:   resq 1               ; the registers, once a run has shown them
gp_line:   resb 400
gp_found:  resb 1               ; 1: the chip is there
gp_wait:   resb 1               ; looks left for the run that is on its way, 0: none
gp_busy:   resb 1               ; a program's batch runs
gp_cool:   resb 1               ; and its number has landed
gp_awake:  resb 1               ; the chip is held awake for programs' batches
gp_named:  resb 1               ; the chip's table names the contexts' pages
gp_dead:   resb 1               ; a batch did not end: no more are run
gp_irqwant: resb 1              ; 1: asked for (a write of "irq" to /dev/gpu), 2: tried
gp_irqon:  resb 1               ; 1: the chip says with an interrupt when a batch has ended
gp_qh:     resb 1               ; the batches that wait: the first,
gp_qt:     resb 1               ; where the next goes,
gp_qn:     resb 1               ; and how many
           alignb 8
gp_cur:    resq 3               ; the batch that runs: GPU's a, b and c
gp_irqs:   resd 1               ; interrupts since the last batch started
gp_nfast:  resd 1               ; programs' batches seen ended right after the start,
gp_nirq:   resd 1               ; at the chip's interrupt,
gp_ntick:  resd 1               ; and at a TICK
gp_eoff:   resd 1               ; how far the last engine's registers are from the render engine's
gp_q:      resq 3 * GP_QN
           alignb 4096
gp_xmem:   resb GP_XPAGES * 4096        ; the contexts, the page for numbers, the engine's page
section .text
