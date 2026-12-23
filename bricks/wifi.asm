; wifi: Intel's BE201 wifi card (8086:7740, the family Linux's iwlwifi driver calls BZ),
; built from what that driver does (Intel, BSD-3-Clause). At START it finds the card,
; wakes it, copies the firmware from the boot disk into memory the card reads, sets up
; the rings it talks through, and starts the firmware. It reads the card on each TICK
; until the firmware is alive, gives it the radio's settings (the PNVM), sets it up,
; reads the card's address and scans every channel once, naming each network it hears
; (about 4 s). If /etc/wifi names one (a line "name=..."), it joins the one named first
; in the file, the strongest by that name. With a line "password=..." it does WPA2's four key messages (wpa.asm has the
; sums) and gives the firmware the keys. Then it stops the firmware and puts the card to
; sleep (D3hot), as it does after an error or 20 s without the end. With no firmware on the boot
; disk the card sleeps at once. With no card, a TICK is one compare.
WF_IO    equ 0xFFFF818000000000 ; where the card's registers show (PML4 slot 259)
WF_RBN   equ 1024               ; entries in each ring of buffers in
WF_RBS   equ 1016               ; buffers in, 4 KiB each (504 ran full in a burst)
WF_TFDS  equ 128                ; entries in the command ring, 256 bytes each
WF_FWMAX equ 0x220000           ; room for the firmware's parts, each on pages of its own
WF_IMLMAX equ 0x4000            ; room for its image loader
WF_SCRN  equ 1724               ; the scratch page the firmware boots from: its size,
WF_DRAM  equ 124                ; and where the parts' addresses start in it: umac, lmac,
WF_HOT   equ 200                ; TICKs the timer keeps its 10 ms after a frame (2 s)
WF_WAIT  equ 2000               ; then paging, 64 each. TICKs to wait for the firmware
WF_CMDS  equ 16                 ; commands kept, 2 KiB each
WF_ROWS  equ 27                 ; steps in wf_talk
WF_JOIN  equ 16                 ; the state once the scan has ended
WF_END   equ WF_ROWS + 3        ; the state after the last step
WF_ON    equ WF_ROWS + 4        ; the state on the network: frames go both ways
WF_ETHS  equ 1024               ; frames in kept for the linux brick, 2 KiB each
WF_LOOK  equ 900                ; frames one look may lend; the rest wait for the next.
                                ; One more buffer may follow, with 40 small frames at most
%if WF_LOOK + 64 > WF_ETHS
%error "one look lends more frames than wf_eth keeps apart"
%endif
WF_RATE  equ 0x4104             ; frames out go at 24 Mbps (OFDM), on radio A
WF_DTFDS equ 256                ; entries in the ring for data frames, where the firmware
                                ; picks each frame's rate (a network with the fast modes)
WF_NETS  equ 64                 ; networks the scan remembers
WF_PNVMAX equ 0x10000           ; room for the PNVM's pieces, each on pages of its own
WF_CFGMAX equ 4096              ; room for /etc/wifi

; The card's registers (Linux's iwl-csr.h)
WF_HWIF  equ 0x000              ; owner bits; bit 1 boots from the context info
WF_COAL  equ 0x004              ; interrupts gathered, in 32 us steps (a byte)
WF_INT   equ 0x008              ; what happened: a 1 written clears it
WF_MASK  equ 0x00C              ; which of those interrupt
WF_GP    equ 0x024              ; MAC on, firmware start, reset
WF_REV   equ 0x028              ; the chip's revision
WF_SCRAT equ 0x02C              ; scratch, set before the firmware starts
WF_GIO   equ 0x03C
WF_GP1C  equ 0x05C              ; clears handshake bits with the firmware
WF_MBOX  equ 0x088
WF_SHAD  equ 0x0A8              ; shadow registers
WF_CHICK equ 0x100
WF_CTXT  equ 0x118              ; where the context info is (64 bits)
WF_IMLA  equ 0x120              ; where the image loader is (64 bits)
WF_IMLN  equ 0x128              ; and its length
WF_HPET  equ 0x240
WF_LPM   equ 0x250
WF_WRPTR equ 0x460              ; a ring's write index: the ring's number in bits 16 and up
WF_FHC   equ 0x2800             ; MSI-X causes from the DMA side (bit 0: ring 0 of buffers in)
WF_FHM   equ 0x2804             ; and which of them are masked
WF_HWC   equ 0x2808             ; MSI-X causes from the rest (bit 0: alive)
WF_HWM   equ 0x280C
WF_AUTO  equ 0x2810             ; a 1 lets vector n interrupt again: the card shuts it at each one
WF_IVAR  equ 0x2880             ; a byte per cause: its vector, bit 7 = left set until cleared

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
wifi_hears equ bit(START) | bit(TICK) | bit(WIRE) | bit(NETS) | bit(FRAME) | bit(IRQ)
wifi_sends equ bit(TEXT) | bit(FRAME) | bit(SENT)
wifi_lines equ bit(16)          ; the card's own message (MSI-X)
wifi:   mov eax, [rdi]
        cmp eax, FRAME
        je wf_read
        cmp eax, IRQ
        je wf_irq
        cmp eax, TICK
        je wf_tick
        cmp eax, WIRE
        je wf_wire
        cmp eax, NETS
        je wf_conf
        cmp eax, START
        je wf_start
.r:     ret

; wf_read: a FRAME passes. If it is one this brick lent, the linux brick reads it right
; after this brick has heard it, so its place in wf_eth is free for any later look.
wf_read:
        lea rax, [wf_eth]
        call phys
        mov rdx, [rdi + 8]
        sub rdx, rax
        cmp rdx, WF_ETHS << 11
        jae wifi.r              ; another card's frame
        cmp dword [wf_lent], 0
        je wifi.r
        dec dword [wf_lent]
        ret

; wf_irq: the card says buffers came in (its MSI-X message, line 16). On the network,
; look at them now and not at the next TICK. While the card starts or joins, the TICK
; does it, and counts how long the card stays silent.
wf_irq: cmp dword [rdi + 4], 16
        jne wifi.r
        cmp byte [wf_state], WF_ON
        jne wifi.r
        cmp byte [wf_msion], 1  ; the first one since the card started: say that its
        jne wf_tick.new         ; interrupt arrives, once
        mov byte [wf_msion], 2
        lea rsi, [wf_wakes]
        lea rdi, [wf_line]
        call wf_txt
        call wf_say
        jmp wf_tick.new

; wf_start: find the card, and let it sleep (D3hot) until the linux brick has read the
; files and says what /etc/wifi holds (NETS).
wf_start:
%ifdef TEST
        call wpa_test           ; test builds check the WPA2 sums first
        lea rsi, [wf_sumok]
        jnc .sum
        lea rsi, [wf_sumbad]
.sum:   lea rdi, [wf_line]
        call wf_txt
        call wf_say
%endif
        push rbx
        push r12
        xor ebx, ebx            ; the slot on bus 0
.slot:  xor r12d, r12d          ; the function * 256, as pci takes it
.fn:    mov ecx, r12d
        call pci
        cmp eax, 0x77408086     ; Intel, BE201
        je .found
        add r12d, 0x100
        cmp r12d, 0x800
        jb .fn
        inc ebx
        cmp ebx, 32
        jb .slot
        jmp .none               ; no card
.found: mov [wf_fn], r12d
        mov [wf_slot], ebx
        mov esi, 3
        call wf_power
        mov byte [wf_idle], 1
        mov byte [wf_have], 1
        movzx eax, byte [booted]        ; started again, or swapped in, while SlopOS runs:
        mov [wf_again], eax             ; ask for /etc/wifi at the next TICK (wf_tick). At
                                        ; boot the linux brick says it on its own
.none:  pop r12
        pop rbx
        ret

; wf_conf: the linux brick has read the files (NETS: n = the bytes of /etc/wifi, 0 if
; there is none, a = where they are, physical). Keep them, at most WF_CFGMAX. Then, with
; firmware, wake the card and start that, else let it sleep on. With b = 1 the card is
; switched off: it leaves its network and sleeps. A NETS counts only while
; the brick waits for one: at boot, and when it tries again after a lost network.
wf_conf:
        cmp byte [wf_have], 0
        je wifi.r               ; no card
        mov al, [rdi + 16]      ; b = 1: switched off (a write of "off" to /dev/wifi).
        mov [wf_off], al        ; Leave the network and sleep until a NETS without it
        test al, al
        jz .on
        mov dword [wf_again], 0
        mov dword [wf_gap], 0
        cmp byte [wf_state], 0
        je wifi.r
        mov byte [wf_redo], 0
        mov byte [wf_state], WF_END
        ret
.on:    cmp byte [wf_state], 0
        je .go
        mov byte [wf_redo], 1   ; starting, or on a network: stop that first. The card
        mov byte [wf_state], WF_END     ; sleeps at the next TICK and asks for this anew
        ret
.go:    mov byte [wf_idle], 0
        mov dword [wf_again], 0
        call wf_fresh
        mov ecx, [rdi + 4]
        cmp ecx, WF_CFGMAX
        jbe .n
        mov ecx, WF_CFGMAX
.n:     mov [wf_cfgn], ecx
        mov rsi, PHYS
        add rsi, [rdi + 8]
        lea rdi, [wf_cfg]
        cld
        rep movsb
        push rbx
        push r12
        mov ebx, [wf_slot]
        lea r8, [wf_fwname]
        mov r9d, wf_fwname_n
        call wf_find
        jnc .fw
        mov esi, 3              ; no firmware: D3hot
        call wf_power
        lea rsi, [wf_nofw]
        jmp .say
.fw:    call wf_load
        lea rsi, [wf_badfw]
        jc .say
        xor esi, esi            ; awake (D0), then 10 ms to wake up
        call wf_power
        mov ecx, 10
        call wf_ms
        mov ecx, [wf_fn]
        or ecx, 4
        call pci
        or eax, 6               ; it answers at its registers and reaches memory itself
        out dx, ax
        mov ecx, [wf_fn]
        or ecx, 0x40
        call pci
        and eax, ~0xFF00        ; no retry timeout (byte 0x41), as Linux sets it
        out dx, eax
        mov ecx, [wf_fn]
        or ecx, 0x10
        call pci                ; BAR 0: the registers
        mov esi, eax
        and esi, -16
        and eax, 6
        cmp eax, 4
        jne .b32
        mov ecx, [wf_fn]
        or ecx, 0x14
        call pci
        shl rax, 32
        or rsi, rax
.b32:   lea rax, [wf_pdpt]      ; show the GiB they are in at WF_IO, uncached
        call phys
        or rax, 3
        mov [pml4 + 259 * 8], rax
        mov rax, rsi
        and rax, -0x40000000
        or rax, 0x9B
        mov [wf_pdpt], rax
        and esi, 0x3FFFFFFF
        mov r12, WF_IO
        add r12, rsi
        mov [wf_regs], r12
        invlpg [r12]            ; started again: the CPU may remember the old page
        call wf_msi
        call wf_hw
        lea rsi, [wf_noans]
        jc .say
        call wf_rings
        call wf_go
        lea rsi, [wf_noans]
        jc .say
        mov byte [wf_state], 1
        mov dword [wf_left], WF_WAIT
        lea rsi, [wf_started]
        test dword [r12 + WF_GP], 0x08000000    ; the radio switch
        jnz .rv
        lea rsi, [wf_rfkill]
.rv:    lea rdi, [wf_line]
        call wf_txt
        lea rsi, [wf_revs]
        mov eax, [wf_rev]
        call wf_also
        jmp .end
.say:   lea rdi, [wf_line]
        call wf_txt
.end:   call wf_say
.out:   pop r12
        pop rbx
        ret

; wf_find: find the file named r8 (r9d bytes with the 0) among the files on the boot
; disk. rsi = its first byte, rcx = its length; CF if it is not there.
wf_find:
        cmp qword [files_n], 0
        je .no
        mov rdx, PHYS
        add rdx, [files_at]
        cld
.e:     mov rax, [rdx]          ; the entry's size, 0 at the end
        test rax, rax
        jz .no
        lea rsi, [rdx + 24]     ; its name
        mov rdi, r8
        mov ecx, r9d
        repe cmpsb
        je .yes
        add rdx, rax
        jmp .e
.yes:   mov eax, [rdx + 20]     ; where its bytes start
        lea rsi, [rdx + rax]
        mov rcx, [rdx + 8]
        clc
        ret
.no:    stc
        ret

; wf_known: is the network named rbx (ecx bytes) one /etc/wifi names, in a line
; "name=..."? CF if not; else rax = where that line ends. A file may name many networks.
; Keeps rbx rcx; changes rax rdx rsi rdi r8 r9.
wf_known:
        lea eax, [rcx - 1]
        cmp eax, 31
        ja .no
        lea rsi, [wf_cfg]
        mov r8d, [wf_cfgn]
        add r8, rsi             ; the file's end
        cld
.line:  lea rax, [rsi + 5]
        cmp rax, r8
        ja .no
        cmp dword [rsi], 'name'
        jne .skip
        cmp byte [rsi + 4], '='
        jne .skip
        add rsi, 5
        lea rax, [rsi + rcx]
        cmp rax, r8
        ja .no
        mov rdx, rsi
        mov rdi, rbx
        mov r9, rcx
        repe cmpsb
        mov rcx, r9
        jne .back
        cmp rsi, r8             ; and the line ends there
        je .yes
        cmp byte [rsi], 10
        je .yes
        cmp byte [rsi], 13
        je .yes
.back:  mov rsi, rdx
.skip:  cmp rsi, r8             ; on to the next line
        jae .no
        lodsb
        cmp al, 10
        jne .skip
        jmp .line
.yes:   mov rax, rsi
        clc
        ret
.no:    stc
        ret

; wf_pass: the scan is over. If the line after the picked network's name (wf_pwp) reads
; "password=..." with 8 to 63 bytes, the PMK comes from the two (6 ms). Then the file's
; copy is wiped: of all its passwords only that PMK stays in this brick.
wf_pass:
        mov byte [wf_pmkok], 0
        cmp dword [wf_apsc], 0
        je .wipe
        mov rsi, [wf_pwp]
        lea r8, [wf_cfg]
        mov eax, [wf_cfgn]
        add r8, rax
.nl:    cmp rsi, r8
        jae .wipe
        mov al, [rsi]
        cmp al, 10
        je .n1
        cmp al, 13
        jne .pw
.n1:    inc rsi
        jmp .nl
.pw:    lea rax, [rsi + 9]
        cmp rax, r8
        ja .wipe
        mov rax, 'password'
        cmp [rsi], rax
        jne .wipe
        cmp byte [rsi + 8], '='
        jne .wipe
        add rsi, 9
        mov r10, rsi
.e:     cmp rsi, r8
        jae .pe
        mov al, [rsi]
        cmp al, 10
        je .pe
        cmp al, 13
        je .pe
        inc rsi
        jmp .e
.pe:    sub rsi, r10
        mov ecx, esi
        lea eax, [rcx - 8]
        cmp eax, 63 - 8
        ja .wipe
        mov rsi, r10
        lea rdx, [wf_ssid]
        mov r8d, [wf_ssidn]
        lea rdi, [wf_pmk]
        call wpa_pmk
        mov byte [wf_pmkok], 1
.wipe:  lea rdi, [wf_cfg]
        mov ecx, WF_CFGMAX
        xor eax, eax
        cld
        rep stosb
        ret

; wf_load: copy each part of the firmware that runs (a SEC_RT entry) into wf_fw, on
; pages of its own, and note where it is in the scratch page: first the lmac parts, then
; after a marker the umac parts, then after another the paging parts. Copy the image
; loader (IML) into wf_iml. rsi = the file, rcx = its length. CF if it is not firmware
; this brick knows.
wf_load:
        cmp rcx, 88
        jb .bad
        cmp dword [rsi + 4], 0x0A4C5749 ; "IWL" and a newline
        jne .bad
        lea r8, [rsi + rcx]     ; its end
        add rsi, 88             ; the first entry: type, length, then the data
        lea r9, [wf_fw]         ; where the next part goes
        mov r10d, WF_DRAM + 512 ; the lmac parts' addresses
        xor r11d, r11d          ; parts of this kind so far
        cld
.tlv:   lea rax, [rsi + 8]
        cmp rax, r8
        ja .end
        mov eax, [rsi]          ; its type
        mov ecx, [rsi + 4]      ; its length
        lea rdx, [rsi + 8 + rcx]
        cmp rdx, r8
        ja .bad
        cmp eax, 19             ; SEC_RT: a part of the firmware that runs
        je .sec
        cmp eax, 52             ; IML: the image loader
        je .iml
        cmp eax, 54             ; where the UMAC keeps its error table
        je .uerr
        cmp eax, 55             ; and where the LMAC keeps its
        je .lerr
        cmp eax, 23             ; PHY_SKU: the radio's setting, for the PHY command
        je .phy
        cmp eax, 22             ; DEF_CALIB: its calibration words
        je .cal
        cmp eax, 74             ; PNVM_DATA: the PNVM a BZ card takes, as Linux does
        je .pnv
.next:  add ecx, 3              ; each entry starts on 4 bytes
        and ecx, -4
        lea rsi, [rsi + 8 + rcx]
        jmp .tlv
.sec:   cmp ecx, 4
        jb .bad
        mov eax, [rsi + 8]      ; where it loads, or a marker
        cmp eax, 0xFFFFCCCC
        je .umac
        cmp eax, 0xAAAABBBB
        je .paging
        cmp r11d, 64
        jae .bad
        lea eax, [rcx - 4 + 4095]
        and eax, -4096
        add rax, r9
        lea rdx, [wf_fw + WF_FWMAX]
        cmp rax, rdx
        ja .bad
        push rax
        mov rax, r9
        call phys
        mov [wf_scr + r10 + r11 * 8], rax
        inc r11d
        push rsi
        push rcx
        add rsi, 12
        sub ecx, 4
        mov rdi, r9
        rep movsb
        pop rcx
        pop rsi
        pop r9
        jmp .next
.umac:  mov r10d, WF_DRAM
        xor r11d, r11d
        jmp .next
.uerr:  mov eax, [rsi + 8]
        and eax, 0x3FFFFFFF     ; without the cache bits
        mov [wf_uerr], eax
        jmp .next
.lerr:  mov eax, [rsi + 8]
        and eax, 0x3FFFFFFF
        mov [wf_lerr], eax
        jmp .next
.pnv:   lea rax, [rsi + 8]
        mov [wf_pnvp], rax
        mov [wf_pnvl], ecx
        jmp .next
.phy:   mov eax, [rsi + 8]      ; Linux masks it with the antennas it names itself
        mov [wf_phyc], eax
        jmp .next
.cal:   cmp dword [rsi + 8], 0  ; those for the firmware that runs (IWL_UCODE_REGULAR)
        jne .next
        mov rax, [rsi + 12]
        mov [wf_phyc + 4], rax
        jmp .next
.paging:
        mov r10d, WF_DRAM + 1024
        xor r11d, r11d
        jmp .next
.iml:   cmp ecx, WF_IMLMAX
        ja .bad
        mov [wf_imln], ecx
        push rsi
        push rcx
        add rsi, 8
        lea rdi, [wf_iml]
        rep movsb
        pop rcx
        pop rsi
        jmp .next
.end:   cmp dword [wf_imln], 0
        je .bad
        clc
        ret
.bad:   stc
        ret

; wf_msi: let the card interrupt with a message of its own (MSI-X): entry 0 of its table
; gets the address and the value the base names. wf_msion = 1 if that went well; else
; the brick finds new frames at each TICK only, as before. ebx = its slot, r12 = its
; registers, which show BAR 0. Changes rax rcx rdx r8-r11.
wf_msi: mov byte [wf_msion], 0
        mov r10d, 0x11          ; the MSI-X capability
        call wf_capn
        test eax, eax
        jz .r
        mov r11d, eax
        mov ecx, [wf_fn]
        lea ecx, [rcx + r11 + 4]
        call pci                ; where its table is: a BAR (the low 3 bits), an offset
        test al, 7
        jnz .r                  ; not in BAR 0
        cmp eax, 0x100000
        jae .r
        mov r8d, eax
        push r8
        call msi_on
        pop r8
        cmp eax, -1
        je .r
        mov [r12 + r8], eax     ; entry 0: the address,
        mov dword [r12 + r8 + 4], 0
        mov [r12 + r8 + 8], edx ; the value,
        mov dword [r12 + r8 + 12], 0    ; and not masked
        mov ecx, [wf_fn]
        add ecx, r11d
        call pci
        btr eax, 30             ; no entry masked by the card as a whole,
        bts eax, 31             ; and MSI-X on
        out dx, eax
        mov byte [wf_msion], 1
.r:     ret

; wf_cap: eax = where the card keeps its power switch (its PCI power capability), 0 for
; none. ebx = its slot. Changes rcx rdx r8 r9 r10. wf_capn: the same for capability r10b.
wf_cap: mov r10d, 1
wf_capn:
        mov ecx, [wf_fn]
        or ecx, 4
        call pci
        bt eax, 20              ; it has a list of capabilities
        jnc .no
        mov ecx, [wf_fn]
        or ecx, 0x34
        call pci
        movzx r8d, al           ; the first one
        mov r9d, 48             ; no list is longer
.cap:   and r8d, 0xFC
        jz .no
        mov ecx, [wf_fn]
        or ecx, r8d
        call pci
        cmp al, r10b            ; the one asked for
        je .yes
        shr eax, 8
        movzx r8d, al           ; the next one
        dec r9d
        jnz .cap
.no:    xor eax, eax
        ret
.yes:   mov eax, r8d
        ret

; wf_power: put the card in power state esi: 0 awake (D0), 3 asleep (D3hot).
wf_power:
        call wf_cap
        test eax, eax
        jz .r
        mov ecx, [wf_fn]
        lea ecx, [rcx + rax + 4]
        call pci
        and eax, ~3
        or eax, esi
        out dx, ax
.r:     ret

; wf_ms: wait about ecx ms: port 0x80 takes about a microsecond to answer. Changes al ecx.
wf_ms:  imul ecx, ecx, 1000
.w:     in al, 0x80
        dec ecx
        jnz .w
        ret

; wf_ready: take the card from whoever had it (iwl_pcie_prepare_card_hw). r12 = its
; registers. CF if it will not let go. Changes rax rcx rdx r8.
wf_ready:
        call .try
        jnc .r
        or dword [r12 + WF_LPM], 0x80000000     ; link power management off
        mov ecx, 2
        call wf_ms
        mov edx, 10             ; ten rounds
.round: or dword [r12 + WF_HWIF], 0x08000000    ; wake me
        mov r8d, 150            ; each about 150 ms of tries
.t:     call .try
        jnc .r
        mov ecx, 1
        call wf_ms
        dec r8d
        jnz .t
        mov ecx, 25
        call wf_ms
        dec edx
        jnz .round
        stc
.r:     ret
.try:   or dword [r12 + WF_HWIF], 0x00400000    ; the driver owns it
        mov ecx, 50             ; it says yes within 50 us
.w:     test dword [r12 + WF_HWIF], 0x00400000
        jnz .ok
        in al, 0x80
        dec ecx
        jnz .w
        stc
        ret
.ok:    or dword [r12 + WF_MBOX], 1 << 5        ; the driver is alive
        clc
        ret

; wf_apm: the card's basic functions on (iwl_pcie_gen2_apm_init). CF if its MAC does
; not come up within 25 ms. Changes al ecx.
wf_apm: or dword [r12 + WF_CHICK], 0x00800000   ; L1 without waiting for L0s
        or dword [r12 + WF_HPET], 0xFFFF0000    ; its longest wait for memory
        or dword [r12 + WF_HWIF], 0x00080000    ; the bus may wake it from L1
        or dword [r12 + WF_GIO], 2              ; no L0s
        or dword [r12 + WF_GP], (1 << 21) | (1 << 6)    ; MAC access, MAC on
        mov ecx, 25000
.w:     test dword [r12 + WF_GP], 1 << 20       ; the MAC is up (test clears CF)
        jnz .r
        in al, 0x80
        dec ecx
        jnz .w
        stc
.r:     ret

; wf_hw: take the card, reset it, and turn on its basic functions (Linux's start_hw).
; CF if it does not answer.
wf_hw:  call wf_ready
        jc .r
        or dword [r12 + WF_GP], (1 << 21) | (1 << 6)    ; MAC access, MAC on
        mov ecx, 25000
.w:     test dword [r12 + WF_GP], 1 << 20       ; the MAC is up
        jnz .up
        in al, 0x80
        dec ecx
        jnz .w
        stc
        ret
.up:    call wf_step
        and dword [r12 + WF_GP], ~(1 << 21)     ; give the MAC back
        or dword [r12 + WF_GP], 1 << 31 ; reset
        mov ecx, 15
        call wf_ms
        call wf_ready
        jc .r
        call wf_apm
        jc .r
        mov eax, 0xA05C00       ; UREG_CHICK: causes as MSI-X, the only way a BZ is driven
        mov edx, 1 << 25
        call wf_prphw
        xor ecx, ecx            ; buffers in from ring n go to vector n, as Linux maps them
.rx:    mov [r12 + WF_IVAR + rcx], cl
        inc ecx
        cmp ecx, 15
        jb .rx
        lea rsi, [wf_ivars]     ; the other causes go to vector 15 and stay set
        mov ecx, wf_ivars_n
.iv:    movzx eax, byte [rsi]
        mov byte [r12 + WF_IVAR + rax], 0x8F
        inc rsi
        loop .iv
        mov eax, 0x002B7FFF     ; all masked: the device sends nothing, this brick reads
        cmp byte [wf_msion], 0  ; the causes on each TICK. With MSI-X on, buffers in on
        je .mk                  ; ring 0 interrupt as well, so a frame need not wait
        dec eax                 ; for the TICK
.mk:    mov [r12 + WF_FHM], eax
        mov dword [r12 + WF_HWM], 0xFFFFFFFF
        or dword [r12 + WF_GP], 1 << 26 ; the radio switch may wake it from L1
        clc
.r:     ret

; wf_step: before the reset, give the MAC the bus to the radio side (WFPM), which the
; firmware waits for, then read the chip's step into wf_rev (Linux's get_crf_id).
wf_step:
        mov eax, 0xA03030       ; WFPM_CTRL: the MAC owns the bus to the radio side
        call wf_prph
        bts eax, 31
        mov edx, eax
        mov eax, 0xA03030
        call wf_prphw
        mov eax, 0xA200B0       ; CNVI_AUX_MISC_CHIP: on a BZ the MAC's step is here
        call wf_prph0
        mov ecx, eax
        shr ecx, 24
        and ecx, 15             ; the step: A = 0, B = 1
        jnz .step
        and eax, 0xFFF
        cmp eax, 0x930          ; a BZ-U counts step A as B
        jne .step
        inc ecx
.step:  mov eax, [r12 + WF_REV]
        mov edx, eax
        shr edx, 4
        and edx, 0xFFF
        cmp edx, 0x46           ; a BZ: the revision carries that step
        jne .rev
        or eax, ecx
.rev:   mov [wf_rev], eax
        ret

; wf_rings: fill in the scratch page, the context info and the ring of buffers in.
wf_rings:
        mov eax, [wf_rev]
        mov [wf_scr], ax        ; the chip's revision, as the firmware checks it
        mov word [wf_scr + 4], WF_SCRN / 4
        mov dword [wf_scr + 8], 0xF0000 ; 4 KiB buffers in, 256-byte command entries
        lea rax, [wf_free]
        call phys
        mov [wf_scr + 48], rax  ; the ring of buffers in
        lea rax, [wf_info]
        call phys
        mov [wf_ctxt + 8], rax  ; a page for the card's own notes,
        lea rcx, [rax + 2048]
        mov [wf_ctxt + 24], rcx ; and in its second half, indexes nobody reads
        add rax, 3072
        mov [wf_ctxt + 32], rax
        lea rax, [wf_stts]
        call phys
        mov [wf_ctxt + 16], rax ; where the card counts the buffers it filled
        lea rax, [wf_tfd]
        call phys
        mov [wf_ctxt + 52], rax ; the command ring
        lea rax, [wf_used]
        call phys
        mov [wf_ctxt + 60], rax ; the ring of buffers filled
        mov dword [wf_ctxt + 68], 4 | (10 << 16) ; 128 commands (2^(4+3)), 1024 buffers (2^10)
        lea rax, [wf_scr]
        call phys
        mov [wf_ctxt + 88], rax
        mov dword [wf_ctxt + 96], WF_DRAM + 3 * 512     ; the scratch page, without fseq
        lea rax, [wf_rb]
        call phys
        mov [wf_rbp], rax
        xor ecx, ecx            ; buffer i, number i + 1, goes in entry i
.rb:    mov edx, ecx
        shl edx, 4
        lea r8d, [rcx + 1]
        mov [wf_free + rdx], r8w
        mov r8, rcx
        shl r8, 12
        add r8, rax
        mov [wf_free + rdx + 8], r8
        inc ecx
        cmp ecx, WF_RBS
        jb .rb
        mov dword [wf_rxw], WF_RBS
        ret

; wf_go: start the firmware (iwl_trans_pcie_gen2_start_fw and the context info kick).
; CF if the card does not answer.
wf_go:  call wf_ready
        jc .r
        mov dword [r12 + WF_INT], -1    ; forget what happened before
        mov dword [r12 + WF_MASK], 0
        mov dword [r12 + WF_GP1C], 2    ; the radio switch handshake,
        mov dword [r12 + WF_GP1C], 4    ; and commands blocked
        mov dword [r12 + WF_INT], -1
        call wf_apm
        jc .r
        mov byte [r12 + WF_COAL], 0x40
        or dword [r12 + WF_SHAD], 0x800FFFFF
        mov dword [r12 + WF_HWC], -1    ; forget old causes
        mov dword [r12 + WF_FHC], -1
        lea rax, [wf_ctxt]
        call phys
        mov [r12 + WF_CTXT], eax
        shr rax, 32
        mov [r12 + WF_CTXT + 4], eax
        lea rax, [wf_iml]
        call phys
        mov [r12 + WF_IMLA], eax
        shr rax, 32
        mov [r12 + WF_IMLA + 4], eax
        mov eax, [wf_imln]
        mov [r12 + WF_IMLN], eax
        or dword [r12 + WF_HWIF], 2     ; boot from the context info
        mov dword [r12 + WF_SCRAT], 0x01010101
        or dword [r12 + WF_GP], 1 << 7  ; go (test clears CF)
        test eax, eax
.r:     ret

; wf_tick: while the firmware starts, read what the card says, until it is set up or
; WF_WAIT TICKs have passed. On the network, read the frames that came.
wf_tick:
        cmp byte [wf_state], 0
        je .idle
        cmp byte [wf_state], WF_ON
        jne .fast
        movzx eax, word [wf_stts]       ; on the network: the card writes into memory how
        and eax, WF_RBN - 1             ; many buffers it filled. With none new, leave its
        cmp eax, [wf_rxr]               ; registers alone, so its link may sleep; look at
        jne .new                        ; them for an error once in 256 TICKs
        cmp dword [wf_hot], 0           ; frames went by a moment ago: the next may come
        je .cold                        ; soon, so the timer keeps its 10 ms, unless the
        dec dword [wf_hot]              ; card wakes this brick itself
        cmp byte [wf_msion], 2
        je .cold
        mov eax, 10
        call tick_want
.cold:  dec byte [wf_beat]
        jnz .r
        jmp .look
.new:   mov dword [wf_hot], WF_HOT
        cmp byte [wf_msion], 2          ; the card says when the next frame comes
        je .look
.fast:  mov eax, 10                     ; a frame came, or the card starts or joins
        call tick_want
.look:  push r12
        mov r12, [wf_regs]
        mov eax, [r12 + WF_HWC]
        cmp eax, -1
        je .err                 ; the card is gone
        test eax, (1 << 29) | (1 << 5) | (1 << 3) ; a hardware, firmware or TOP error (BZ bits)
        jnz .err
        cmp byte [wf_state], 1
        jne .rx
        test al, 1              ; alive: the firmware can take buffers now
        jz .wait
        mov dword [r12 + WF_HWC], 1
        mov eax, [wf_rxw]
        and eax, ~7
        or eax, 512 << 16       ; ring 0 of buffers in
        mov [r12 + WF_WRPTR], eax
        mov byte [wf_state], 2
.rx:    call wf_rx
        cmp dword [wf_lent], WF_LOOK    ; the look stopped with buffers left: the card
        jb .rxd                         ; will not say so again, so the next TICK reads
        mov eax, 10                     ; them, soon
        call tick_want
.rxd:   cmp byte [wf_state], WF_END
        je .sleep
        cmp byte [wf_state], WF_ON
        je .out                 ; on the network: nothing to wait for
.wait:  dec dword [wf_left]
        jnz .out
        lea rsi, [wf_quiet]
        jmp .tell
.err:   lea rsi, [wf_error]
.tell:  lea rdi, [wf_line]
        call wf_txt
        mov eax, [r12 + WF_HWC]
        mov ecx, 8
        call wf_hex
        lea rsi, [wf_gpis]
        mov eax, [r12 + WF_GP]
        call wf_also
        lea rsi, [wf_imls]
        mov eax, [r12 + 0x12C]          ; the image loader's answer
        call wf_also
        lea rsi, [wf_boots]
        mov eax, [wf_info]              ; how far the card's boot got
        call wf_also
        lea rsi, [wf_steps]
        movzx eax, byte [wf_state]      ; and how far this brick's talk with it got
        call wf_also
        lea rsi, [wf_roms]
        mov eax, 0xA038C4               ; the boot ROM's error or state
        call wf_prph
        call wf_also
        lea rsi, [wf_datas]
        mov eax, 0xA038C0
        call wf_prph
        call wf_also
        call wf_say
        mov eax, [wf_uerr]
        lea rsi, [wf_uerrs]
        call wf_errs
        mov eax, [wf_lerr]
        lea rsi, [wf_lerrs]
        call wf_errs
        jmp .sleep              ; the card sleeps after an error too
.out:   pop r12
        ret
.sleep: or dword [r12 + WF_GP], 1 << 31 ; the firmware works: stop it, and the card
        push rbx                        ; sleeps until this brick can give it work
        mov ebx, [wf_slot]
        mov esi, 3
        call wf_power
        pop rbx
        lea rsi, [wf_sleeps]
        lea rdi, [wf_line]
        call wf_txt
        call wf_say
        mov byte [wf_state], 0
        cmp byte [wf_redo], 0
        je .saved
        mov byte [wf_redo], 0   ; stopped for a new /etc/wifi: ask for it at the next TICK
        mov dword [wf_gap], 0
        mov dword [wf_again], 1
        jmp .back
.saved: cmp dword [wf_cfgn], 0
        je .back                ; no networks saved: nothing to try again for
        cmp byte [wf_off], 0
        jne .back               ; switched off: it tries nothing by itself
        mov eax, [wf_gap]       ; try again after 10 s, then 20, up to 160: a scan costs
        add eax, eax
        jnz .gap
        mov eax, 1000
.gap:   cmp eax, 16000
        jbe .set
        mov eax, 16000
.set:   mov [wf_gap], eax
        mov [wf_again], eax
.back:  xor esi, esi            ; the frames linux lent that the card never answered for
        xor ecx, ecx            ; go back to it
.held:  movzx eax, byte [wf_txd + rcx]
        add esi, eax
        mov byte [wf_txd + rcx], 0
        inc ecx
        cmp ecx, WF_TFDS
        jb .held
        xor ecx, ecx
.dheld: movzx eax, byte [wf_dtxd + rcx]
        add esi, eax
        mov byte [wf_dtxd + rcx], 0
        inc ecx
        cmp ecx, WF_DTFDS
        jb .dheld
        mov byte [wf_dok], 0
        mov byte [wf_oddsaid], 0
        mov edi, SENT           ; with 2 in its third word: off the network
        xor edx, edx
        xor ecx, ecx
        mov r8d, 2
        call send
        pop r12
.r:     ret
.idle:  cmp dword [wf_again], 0 ; asleep: a TICK is two compares
        je .r
        dec dword [wf_again]
        jnz .r
        mov byte [wf_idle], 1   ; time to try again: ask linux for /etc/wifi anew (its
        mov edi, SENT           ; NETS starts the card as at boot)
        xor esi, esi
        xor edx, edx
        xor ecx, ecx
        mov r8d, 1
        jmp send

; wf_fresh: forget the last try, so a start after a lost network is as the first one.
; Keeps rdi.
wf_fresh:
        push rdi
        cld
        xor eax, eax
%macro WF_ZERO 2
        lea rdi, [%1]
        mov ecx, %2 - %1
        rep stosb
%endmacro
        WF_ZERO wf_ctxt, wf_txb
        WF_ZERO wf_scan, wf_cfg
        WF_ZERO wf_pwt, wf_idle
        WF_ZERO wf_ssid, wf_isup
        WF_ZERO wf_seq, wf_regs
        WF_ZERO wf_uerr, wf_gap
        pop rdi
        ret

; wf_errs: print the text at rsi, then the first words of the firmware's error table at
; eax in the card's memory: valid, error id, then where and with what it stopped.
wf_errs:
        test eax, eax
        jz .r
        mov [r12 + 0x40C], eax  ; HBUS_TARG_MEM_RADDR
        lea rdi, [wf_line]
        call wf_txt
        push rbx
        mov ebx, 15
.w:     mov al, ' '
        stosb
        mov eax, [r12 + 0x41C]  ; HBUS_TARG_MEM_RDAT: the next word
        mov ecx, 8
        call wf_hex
        dec ebx
        jnz .w
        pop rbx
        call wf_say
.r:     ret

; wf_also: write the text at rsi, then eax in hex, at rdi.
wf_also:
        push rax
        call wf_txt
        pop rax
        mov ecx, 8
        jmp wf_hex

; wf_prph: eax = the card's own register eax, on its UMAC side (iwl_read_umac_prph).
; Changes eax.
wf_prph:
        add eax, 0x300000
wf_prph0:                       ; the same for a register outside the UMAC side
        and eax, 0x00FFFFFF
        or eax, 3 << 24
        mov [r12 + 0x448], eax
        mov eax, [r12 + 0x450]
        ret

; wf_prphw: set the card's own register eax, on its UMAC side, to edx
; (iwl_write_umac_prph). Changes eax.
wf_prphw:
        add eax, 0x300000
        and eax, 0x00FFFFFF
        or eax, 3 << 24
        mov [r12 + 0x444], eax
        mov [r12 + 0x44C], edx
        ret

; wf_rx: read each buffer the card filled, in order, say what it holds, and give it back.
wf_rx:  push rbx
        mov dword [r12 + WF_FHC], 1     ; ring 0's cause
.next:  cmp dword [wf_lent], WF_LOOK    ; frames lent and not yet read (wf_read counts them
        jae .r                          ; down): lend no more than wf_eth keeps apart, or a
        movzx eax, word [wf_stts]       ; late frame overwrites one not yet read
        and eax, WF_RBN - 1
        mov ecx, [wf_rxr]
        cmp eax, ecx
        je .r
        movzx ebx, word [wf_used + rcx * 4]     ; which buffer, from 1
        inc ecx
        and ecx, WF_RBN - 1
        mov [wf_rxr], ecx
        dec ebx
        cmp ebx, WF_RBS
        jae .next               ; not one of ours
        mov rsi, rbx
        shl rsi, 12
        lea rsi, [wf_rb + rsi]
        call wf_buffer
        call wf_give
        jmp .next
.r:     cmp byte [wf_msion], 0
        je .q
        mov dword [r12 + WF_AUTO], 1    ; vector 0 may interrupt again
.q:     pop rbx
        ret

; wf_buffer: a buffer the card filled, at rsi. In a burst the card puts several packets
; in one buffer, each starting on a 64-byte step: read them all, up to the card's end
; mark (0x55550000), an empty length, or the buffer's end. Reading only the first one
; lost most frames of a burst.
wf_buffer:
        mov [wf_rxb], rsi
        mov dword [wf_rxo], 0
.pkt:   mov eax, [wf_rxo]
        cmp eax, 4096 - 8
        jae .r
        mov rsi, [wf_rxb]
        add rsi, rax
        mov eax, [rsi]
        cmp eax, 0x55550000
        je .r
        test eax, 0x3F0000              ; bits 16 to 21 name the ring it is for, and this
        jnz .odd                        ; brick has ring 0 alone: old bytes, not a packet
        and eax, 0x3FFF                 ; the packet's bytes after its first 4
        cmp eax, 4
        jb .r
        add eax, 4 + 63
        and eax, -64
        add eax, [wf_rxo]
        cmp eax, 4096
        ja .r
        mov [wf_rxo], eax               ; where the next one starts
        call wf_packet
        jmp .pkt
.odd:   cmp byte [wf_oddsaid], 0        ; said once a start of the card: it shows whether
        jne .r                          ; the card leaves old bytes behind its packets
        mov byte [wf_oddsaid], 1
        lea rsi, [wf_odds]
        lea rdi, [wf_line]
        call wf_txt
        mov eax, [wf_rxo]
        call wf_dec
        jmp wf_say
.r:     ret

; wf_give: give buffer ebx back to the card. Changes rax rcx rdx.
wf_give:
        mov eax, [wf_rxw]
        mov ecx, eax
        shl ecx, 4
        lea edx, [rbx + 1]
        mov [wf_free + rcx], dx
        mov rdx, rbx
        shl rdx, 12
        add rdx, [wf_rbp]
        mov [wf_free + rcx + 8], rdx
        inc eax
        and eax, WF_RBN - 1
        mov [wf_rxw], eax
        test al, 7              ; the card hears of them 8 at a time
        jnz .r
        or eax, 512 << 16
        mov [r12 + WF_WRPTR], eax
.r:     ret

; wf_packet: a buffer the card filled, at rsi: a length, then the command and its group,
; then the data. The alive message starts the talk in wf_talk; wf_event takes the rest.
wf_packet:
        movzx eax, word [rsi + 4]       ; the command, then its group
        cmp eax, 0x00C1                 ; a frame heard on the air
        je wf_heard
        cmp eax, 0x001C                 ; how a frame this card sent went
        je wf_sent
        cmp eax, 0x00C5                 ; or several at once, on the ring for data frames
        je wf_ba
        cmp eax, 0x0517                 ; a ring is there: on the network it is the one
        jne .al                         ; for data frames
        cmp byte [wf_state], WF_ON
        je wf_dring
.al:
        cmp eax, 1                      ; command 1 of group 0: alive
        jne wf_event
        cmp word [rsi + 8], 0xCAFE
        jne wf_event
        mov eax, [rsi + 124]            ; the card's kind (SKU), which picks its PNVM part
        mov [wf_sku], eax
        mov eax, [rsi + 128]
        mov [wf_sku + 4], eax
        mov eax, [rsi + 132]
        mov [wf_sku + 8], eax
        push rsi
        lea rsi, [wf_alive]
        lea rdi, [wf_line]
        call wf_txt
        mov rsi, [rsp]
        mov eax, [rsi + 12]     ; the firmware's version, as Linux shows it
        call wf_dec
        mov al, '.'
        stosb
        pop rsi
        mov eax, [rsi + 16]
        mov ecx, 8
        call wf_hex
        lea rsi, [wf_kinds]
        mov eax, [wf_sku]
        call wf_also
        call wf_say
        mov byte [wf_state], 3
        mov eax, [wf_sku]
        or eax, [wf_sku + 4]
        or eax, [wf_sku + 8]
        mov eax, 0x0CFE         ; no kind: Linux gives no PNVM, so go on as if it was taken
        jz wf_event
        call wf_pnvm
        jmp wf_bell

; wf_event: event eax (a packet's command and group, or one of wf_ap's), with the packet
; at rsi. In state n, from 3, row n - 3 of wf_talk waits for one event. When it comes,
; send the row's command, or run its routine (command 0), or stop (both 0).
wf_event:
        cmp eax, 0x03F6                 ; the firmware missed the network's beacons
        je wf_deaf
        movzx ecx, byte [wf_state]
        sub ecx, 3
        jb .r
        cmp ecx, WF_ROWS - 1
        ja .r
        shl ecx, 4
        lea rdx, [wf_talk + rcx]
        cmp ax, [rdx]
        jne .r
        inc byte [wf_state]
        mov dword [wf_left], WF_WAIT    ; each step has the whole wait: a long scan took the join's
        cmp eax, 0x0C02                 ; the NVM's answer: say the card's address
        jne .send
        push rdx
        push rsi
        call wf_done
        pop rsi
        pop rdx
.send:  movzx eax, word [rdx + 2]
        test eax, eax
        jz .run
        movzx ecx, word [rdx + 4]
        movzx r9d, word [rdx + 6]
        mov rsi, [rdx + 8]
        mov edx, eax
        jmp wf_send
.run:   mov rax, [rdx + 8]
        test rax, rax
        jz .end
        jmp rax
.end:   mov byte [wf_state], WF_END
.r:     ret

; wf_pnvm: find the card's own part of the PNVM inside the firmware file (by the kind the
; alive message gave). A BZ card takes this copy, not the separate .pnvm file, whose
; pieces differ. Copy its pieces into wf_pnv, each on pages of its own, and give the firmware
; a list of where they are in the scratch page, as this firmware wants them
; (FRAGMENTED_PNVM_IMG). The file is the FM radio's, the only one this brick drives,
; so its hardware entries are not checked. If the part is not there, the firmware
; starts without it, as Linux lets it.
wf_pnvm:
        mov rsi, [wf_pnvp]
        mov ecx, [wf_pnvl]
        test rsi, rsi
        jz .r
        lea r8, [rsi + rcx]     ; its end
.tlv:   lea rax, [rsi + 8]
        cmp rax, r8
        ja .r
        mov eax, [rsi]          ; its type
        mov ecx, [rsi + 4]      ; its length
        lea rdx, [rsi + 8 + rcx]
        cmp rdx, r8
        ja .r
        cmp eax, 64             ; PNVM_SKU: a part for one kind of card
        jne .next
        cmp ecx, 12
        jb .r
        mov eax, [rsi + 8]
        cmp eax, [wf_sku]
        jne .next
        mov eax, [rsi + 12]
        cmp eax, [wf_sku + 4]
        jne .next
        mov eax, [rsi + 16]
        cmp eax, [wf_sku + 8]
        je .mine
.next:  add ecx, 3              ; each entry starts on 4 bytes
        and ecx, -4
        lea rsi, [rsi + 8 + rcx]
        jmp .tlv
.mine:  lea r9, [wf_pnv]        ; where the next piece goes
        xor r10d, r10d          ; pieces so far
        xor r11d, r11d          ; and their bytes
.part:  add ecx, 3              ; the entry after
        and ecx, -4
        lea rsi, [rsi + 8 + rcx]
        lea rax, [rsi + 8]
        cmp rax, r8
        ja .give
        mov eax, [rsi]
        mov ecx, [rsi + 4]
        lea rdx, [rsi + 8 + rcx]
        cmp rdx, r8
        ja .give
        cmp eax, 64             ; the next kind's part
        je .give
        cmp eax, 19             ; SEC_RT: a piece, after where it loads
        jne .part
        cmp ecx, 4
        jbe .part
        cmp dword [rsi + 8], 0xDDDDEEEE ; an old separator, no piece
        je .part
        cmp r10d, 64
        jae .give
        lea eax, [rcx - 4 + 4095]
        and eax, -4096
        add rax, r9
        lea rdx, [wf_pnv + WF_PNVMAX]
        cmp rax, rdx
        ja .give
        push rax
        mov rax, r9
        call phys
        mov [wf_pnvd + r10 * 8], rax
        inc r10d
        lea r11d, [r11 + rcx - 4]
        push rsi
        push rcx
        add rsi, 12
        sub ecx, 4
        mov rdi, r9
        rep movsb
        pop rcx
        pop rsi
        pop r9
        jmp .part
.give:  test r10d, r10d
        jz .r
        lea rax, [wf_pnvd]
        call phys
        mov [wf_scr + 16], rax  ; where the list is,
        mov [wf_scr + 24], r11d ; and the pieces' bytes together
.r:     ret

; wf_bell: tell the firmware the PNVM is in place (UREG_DOORBELL_TO_ISR6), with the MAC
; held awake around it, as Linux does.
wf_bell:
        or dword [r12 + WF_GP], 1 << 21 ; MAC access
        mov ecx, 25000
.w:     test dword [r12 + WF_GP], 1 << 20       ; granted
        jnz .up
        in al, 0x80
        dec ecx
        jnz .w
.up:    mov eax, 0xA05C04
        mov edx, 1 << 20
        call wf_prphw
        and dword [r12 + WF_GP], ~(1 << 21)
        ret

; wf_send: send command edx (its group in bits 8 to 15) with the ecx bytes at rsi on the
; command ring: a wide header, then the bytes, in two pieces as Linux splits them
; (iwl_pcie_gen2_enqueue_hcmd). If r9 is not 0, the card's address goes in at byte r9
; of the bytes. Changes rax rcx rdx rsi rdi r8.
wf_send:
        mov r8d, [wf_cmdw]      ; the ring's entry
        mov eax, r8d
        and eax, WF_CMDS - 1
        shl eax, 11
        lea rdi, [wf_cmd + rax]
        push rdi
        mov [rdi], dx           ; the command, then its group
        mov [rdi + 2], r8w      ; sequence: ring 0, this entry
        mov [rdi + 4], cx       ; the bytes' count
        mov word [rdi + 6], 0   ; and version 0
        add rdi, 8
        push rcx
        cld
        rep movsb
        pop rcx
        test r9d, r9d
        jz .head
        mov rax, [rsp]
        mov edx, [wf_mac]
        mov [rax + 8 + r9], edx
        mov dx, [wf_mac + 4]
        mov [rax + 12 + r9], dx
.head:  add ecx, 8              ; with the header
        pop rax
        call phys
        mov edx, r8d
        shl edx, 8
        lea rdi, [wf_tfd + rdx]
        mov [rdi + 4], rax      ; piece 1: up to 20 bytes
        cmp ecx, 20
        jbe .one
        mov word [rdi], 2
        mov word [rdi + 2], 20
        add rax, 20
        mov [rdi + 14], rax     ; piece 2: the rest
        sub ecx, 20
        mov [rdi + 12], cx
        jmp .go
.one:   mov word [rdi], 1
        mov [rdi + 2], cx
.go:    inc r8d
        and r8d, WF_TFDS - 1
        mov [wf_cmdw], r8d
        mov [r12 + WF_WRPTR], r8d       ; ring 0's new write index
        ret

; wf_done: the NVM answered, so the firmware is set up: say so, with the card's address
; (MAC_ADDR0_OTP and MAC_ADDR1_OTP, where a BZ has it), and keep the address in wf_mac.
wf_done:
        call wf_mkscan
        lea rsi, [wf_set]
        lea rdi, [wf_line]
        call wf_txt
        mov r8d, [r12 + 0x30]   ; bytes 0 to 3, byte 0 on top
        shl r8, 16
        mov eax, [r12 + 0x34]   ; bytes 4 and 5
        mov r8w, ax
        shl r8, 16              ; byte 0 in the top 8 bits
        mov r9d, 6
.b:     rol r8, 8
        movzx eax, r8b
        lea rdx, [wf_mac + 6]
        sub rdx, r9
        mov [rdx], al
        mov ecx, 2
        call wf_hex
        mov al, ':'
        stosb
        dec r9d
        jnz .b
        dec rdi                 ; no ':' after the last
        jmp wf_say

; wf_mkscan: build the scan request in wf_scan (SCAN_REQ_UMAC, version 17), as Linux
; asks for it: each channel in wf_chans once, all beacons passed up, and a probe request
; that asks every network to answer. Changes rax rcx rsi rdi r8.
wf_mkscan:
        lea rdi, [wf_scan]
        mov dword [rdi + 4], 6          ; priority when off the channel
        mov word [rdi + 8], 0x0082      ; pass all beacons up; adaptive dwell
        mov word [rdi + 12], 0x0A0A     ; listen 10 TU after a probe, on both radios
        mov dword [rdi + 14], 0x000A0802 ; networks to expect: 2.4 GHz, 5 GHz, social
        mov word [rdi + 18], 300        ; adaptive dwell adds at most 300 TU
        mov dword [rdi + 36], 6         ; the scan's priority
        mov word [rdi + 40], 0x6E6E     ; listen 110 TU on a channel where probes are banned
        mov dword [rdi + 44], 0x020A0027 ; channel flags as Linux's, count below, networks
        lea r8, [rdi + 48]
        lea rsi, [wf_chans]
        xor ecx, ecx
.ch:    lodsb
        test al, al
        jz .chd
        mov dword [r8], 1
        cmp al, 14
        ja .five
        mov byte [r8 + 3], 0x40 ; 2.4 GHz (band 1 in bit 30)
.five:  mov [r8 + 4], al
        mov byte [r8 + 6], 1    ; once
        add r8, 8
        inc ecx
        jmp .ch
.chd:   mov [rdi + 45], cl
        mov byte [rdi + 586], 1                 ; one round
        mov dword [rdi + 596], 26 << 16         ; the probe's head: 26 bytes from 0
        mov dword [rdi + 600], (19 << 16) | 26  ; its 2.4 GHz part
        mov dword [rdi + 604], (10 << 16) | 45  ; its 5 GHz part
        mov dword [rdi + 608], 55               ; no 6 GHz part,
        mov dword [rdi + 612], 55               ; and nothing common
        add rdi, 616
        lea rsi, [wf_probe]
        mov ecx, wf_probe_n
        rep movsb
        ret

; wf_heard: a frame the card heard, at rsi: the packet's head, a 64-byte description
; (signal at 48 and 49, channel at 50), then the frame at 72. While scanning, a beacon or
; a probe answer names a network: say each one once, by its BSSID, and keep the best one
; /etc/wifi names (wf_pick). While joining, wf_ap takes the frames.
wf_heard:
        movzx ecx, word [rsi + 8]       ; the frame's length
        cmp ecx, 24
        jb .r
        cmp ecx, 4096 - 72
        ja .r
        lea rdi, [rsi + 72]             ; the frame
        cmp byte [wf_state], WF_ON
        je wf_in
        cmp byte [wf_state], WF_JOIN
        jae wf_ap
        cmp ecx, 36
        jb .r
        mov ax, [rdi]
        cmp ax, 0x0080                  ; a beacon
        je .net
        cmp ax, 0x0050                  ; an answer to a probe
        jne .r
.net:   mov eax, [rdi + 16]             ; the BSSID: heard before?
        movzx edx, word [rdi + 20]
        xor r8d, r8d
.seen:  cmp r8d, [wf_nets]
        jae .new
        lea r9, [r8 + r8 * 2]
        cmp eax, [wf_bss + r9 * 2]
        jne .on
        cmp dx, [wf_bss + r9 * 2 + 4]
        je .r
.on:    inc r8d
        jmp .seen
.new:   cmp r8d, WF_NETS
        jae .r
        lea r9, [r8 + r8 * 2]
        mov [wf_bss + r9 * 2], eax
        mov [wf_bss + r9 * 2 + 4], dx
        inc dword [wf_nets]
        push rbx
        push rsi
        mov r10, rdi                    ; the frame
        lea r11, [rdi + rcx]            ; and its end
        add rdi, 36                     ; its first element, after the fixed fields
        mov r8, r11
        xor edx, edx                    ; element 0: the network's name
        call wf_ie
        jc .hid
        lea rbx, [rdi + 2]
        test ecx, ecx
        jz .hid
        cmp ecx, 32                     ; a name is 32 bytes at most: a longer one ran
        ja .hid                         ; past wf_line into the brick's own state
        cmp byte [rbx], 0               ; a hidden name is all zeros
        je .hid
        mov rsi, [rsp]
        call wf_pick
        mov r9d, ecx
        lea rsi, [wf_nett]
        lea rdi, [wf_line]
        call wf_txt
.ch:    mov al, [rbx]
        inc rbx
        cmp al, ' '
        jb .odd
        cmp al, 127
        jne .put
.odd:   mov al, '?'
.put:   stosb
        dec r9d
        jnz .ch
        jmp .rest
.hid:   lea rsi, [wf_nett]
        lea rdi, [wf_line]
        call wf_txt
        lea rsi, [wf_hidden]
        call wf_txt
.rest:  mov rbx, [rsp]                  ; the packet
        lea rsi, [wf_chs]
        call wf_txt
        push rdi
        mov rsi, rbx
        call wf_chan
        pop rdi
        call wf_dec
        lea rsi, [wf_sigs]
        call wf_txt
        mov rsi, rbx
        call wf_sig
        call wf_dec
        lea rsi, [wf_dbm]
        call wf_txt
        call wf_say
        pop rsi
        pop rbx
.r:     ret

; wf_ie: find element dl among the elements from rdi to r8. rdi = it, ecx = its length;
; CF if it is not there, or runs past r8. Changes rax rcx rdi.
wf_ie:  lea rax, [rdi + 2]
        cmp rax, r8
        ja .no
        movzx ecx, byte [rdi + 1]
        add rax, rcx
        cmp rax, r8
        ja .no
        cmp [rdi], dl
        je .yes
        lea rdi, [rdi + 2 + rcx]
        jmp wf_ie
.yes:   clc
        ret
.no:    stc
        ret

; wf_chan: the channel of the beacon or probe answer r10 to r11 in packet rsi: the one
; its DS element names, else the card's. Changes rax rcx rdx rdi r8.
wf_chan:
        lea rdi, [r10 + 36]
        mov r8, r11
        mov dl, 3
        call wf_ie
        jc .card
        test ecx, ecx
        jz .card
        movzx eax, byte [rdi + 2]
        ret
.card:  movzx eax, byte [rsi + 50]
        ret

; wf_sig: the signal of packet rsi in -dBm: the stronger of its two radios (the lower
; number that is not 0). Changes eax ecx.
wf_sig: movzx eax, byte [rsi + 48]
        movzx ecx, byte [rsi + 49]
        test eax, eax
        jz .b
        test ecx, ecx
        jz .r
        cmp ecx, eax
        jae .r
.b:     mov eax, ecx
.r:     ret

; wf_pick: the network named rbx (ecx bytes) sent the frame r10 to r11, in packet rsi.
; If /etc/wifi names it, and it is better than the one kept, keep its address, channel,
; capability, rates, fast modes and ciphers. Better is the name that comes first in
; /etc/wifi; of two with one name the stronger, where 2.4 GHz must be 15 dB stronger
; than 5 GHz.
; Keeps rbx rcx r10 r11; changes rax rdx rsi rdi r8 r9.
wf_pick:
        push rcx
        push rsi
        call wf_known
        pop rsi
        jc .out
        mov [wf_pwt], rax
        call wf_sig
        push rax
        call wf_chan
        pop rcx
        mov r9d, ecx                    ; its signal, for the line wf_found says
        inc ecx                         ; a score: lower is better, 0 is none
        cmp eax, 14
        ja .sc
        add ecx, 15                     ; 2.4 GHz must be 15 dB stronger to win
.sc:    cmp dword [wf_apsc], 0
        je .keep
        mov rdx, [wf_pwt]
        cmp rdx, [wf_pwp]               ; the one /etc/wifi names first wins, however
        jb .keep                        ; weak; the signal picks between two of one name
        ja .out
        cmp ecx, [wf_apsc]
        jae .out
.keep:  mov [wf_apsc], ecx
        mov [wf_apch], al
        mov [wf_apsig], r9b
        mov rdx, [wf_pwt]               ; where its name's line ends, for wf_pass,
        mov [wf_pwp], rdx
        mov ecx, [rsp]                  ; and its name
        mov [wf_ssidn], ecx
        mov rsi, rbx
        lea rdi, [wf_ssid]
        cld
        rep movsb
        mov eax, [r10 + 16]             ; its address (BSSID)
        mov [wf_bssid], eax
        mov ax, [r10 + 20]
        mov [wf_bssid + 4], ax
        mov ax, [r10 + 34]
        mov [wf_apcap], ax
        mov dl, 1                       ; its rates
        lea rsi, [wf_aprt]
        mov r9d, 8
        call wf_keep
        mov [wf_aprtn], ecx
        mov dl, 50                      ; and its extended rates
        lea rsi, [wf_apxr]
        mov r9d, 32
        call wf_keep
        mov [wf_apxrn], ecx
        call wf_modes
        mov byte [wf_aprsn], 0          ; its RSN element: ciphers and key kinds
        mov byte [wf_apakm], 0
        lea rdi, [r10 + 36]
        mov r8, r11
        mov dl, 48
        call wf_ie
        jc .out
        cmp ecx, 8
        jb .out
        mov eax, [rdi + 4]              ; the cipher for frames to all
        mov [wf_apgc], eax
        mov byte [wf_aprsn], 1
        add rdi, 2                      ; its body
        movzx eax, word [rdi + 6]       ; how many ciphers for frames to one
        lea r9d, [rax * 4 + 8]          ; then how many key kinds
        lea eax, [r9 + 2]
        cmp eax, ecx
        ja .out
        movzx edx, word [rdi + r9]
        add r9d, 2
.akm:   test edx, edx
        jz .out
        lea eax, [r9 + 4]
        cmp eax, ecx
        ja .out
        movzx eax, byte [rdi + r9 + 3]  ; the kind: 2 a password (WPA2), 8 SAE (WPA3)
        cmp byte [wf_apakm], 0
        je .set
        cmp al, 2                       ; a password beats the rest
        jne .nx
.set:   mov [wf_apakm], al
.nx:    add r9d, 4
        dec edx
        jmp .akm
.out:   pop rcx
.r:     ret

; wf_modes: which fast modes the network of the frame r10 to r11 has: HT (802.11n), and
; on 5 GHz VHT (802.11ac) and how wide its channel is, with where this card's 20 MHz
; lies in it. HT needs WMM, so without that all stay 0. Changes rax rcx rdx rdi r8.
wf_modes:
        xor eax, eax
        mov [wf_apht], eax              ; HT, VHT, the width and the place
        lea rdi, [r10 + 36]
.wmm:   mov r8, r11
        mov dl, 221                     ; WMM: a vendor element, 00:50:F2, kind 2
        call wf_ie
        jc .r
        cmp ecx, 5
        jb .wn
        cmp dword [rdi + 2], 0x02F25000
        je .ht
.wn:    lea rdi, [rdi + rcx + 2]
        jmp .wmm
.ht:    lea rdi, [r10 + 36]
        mov dl, 45                      ; HT capabilities
        call wf_ie
        jc .r
        mov byte [wf_apht], 1
        xor eax, eax
        mov [wf_aphtc], eax
        mov [wf_apvhtc], eax
        mov [wf_apvhtm], ax
        cmp ecx, 5
        jb .ht20
        mov ax, [rdi + 2]               ; what it can take: its HT word,
        mov [wf_aphtc], ax
        mov ax, [rdi + 5]               ; and the HT rates, one and two streams
        mov [wf_aphtm], ax
.ht20:  cmp byte [wf_apch], 14
        jbe .r                          ; 2.4 GHz stays 20 MHz wide
        lea rdi, [r10 + 36]
        mov dl, 61                      ; HT operation: the second 20 MHz, above or below
        call wf_ie
        jc .vht
        cmp ecx, 2
        jb .vht
        mov al, [rdi + 3]
        and al, 3
        cmp al, 1
        je .w40                         ; above: this card's is the lower one (place 0)
        cmp al, 3
        jne .vht
        mov byte [wf_appos], 4          ; below: the upper one
.w40:   mov byte [wf_apw], 1
.vht:   lea rdi, [r10 + 36]
        mov dl, 191                     ; VHT capabilities
        call wf_ie
        jc .r
        cmp ecx, 12
        jb .r
        mov byte [wf_apvht], 1
        mov eax, [rdi + 2]              ; its VHT word, and the VHT rates per stream
        mov [wf_apvhtc], eax
        mov ax, [rdi + 6]
        mov [wf_apvhtm], ax
        lea rdi, [r10 + 36]
        mov dl, 192                     ; VHT operation: 80 MHz, and its middle channel
        call wf_ie
        jc .r
        cmp ecx, 2
        jb .r
        cmp byte [rdi + 2], 0
        je .r
        movzx eax, byte [wf_apch]
        movzx ecx, byte [rdi + 3]
        sub eax, ecx                    ; ours from the middle, in 5 MHz steps
        mov dl, 1
        cmp eax, -6
        je .w80
        mov dl, 0
        cmp eax, -2
        je .w80
        mov dl, 4
        cmp eax, 2
        je .w80
        mov dl, 5
        cmp eax, 6
        jne .r
.w80:   mov [wf_appos], dl
        mov byte [wf_apw], 2
.r:     ret

; wf_keep: copy element dl of the frame r10 to r11 to rsi, its body cut to r9d bytes.
; ecx = the bytes copied, 0 if there is no such element. Changes rax rcx rsi rdi r8.
wf_keep:
        lea rdi, [r10 + 36]
        mov r8, r11
        call wf_ie
        jc .no
        cmp ecx, r9d
        jbe .n
        mov ecx, r9d
.n:     mov [rsi], dl
        mov [rsi + 1], cl
        push rcx
        xchg rsi, rdi
        add rsi, 2
        add rdi, 2
        rep movsb
        pop rcx
        add ecx, 2
        ret
.no:    xor ecx, ecx
        ret

; wf_found: the scan ended: say how many networks it heard. Then join the one wf_pick
; kept: say which, and set up a channel for it (PHY_CONTEXT_CMD). With none, stop.
wf_found:
        lea rsi, [wf_scanned]
        lea rdi, [wf_line]
        call wf_txt
        mov eax, [wf_nets]
        call wf_dec
        lea rsi, [wf_netss]
        call wf_txt
        call wf_say
        call wf_pass
        cmp dword [wf_apsc], 0
        jne .join
        mov byte [wf_state], WF_END
        cmp dword [wf_cfgn], 0
        je .r
        lea rsi, [wf_nojoin]
        lea rdi, [wf_line]
        call wf_txt
        jmp wf_say
.join:  cmp byte [wf_ftry], 0           ; the last try asked for the fast modes and never
        je .fast                        ; got on: this one joins the plain way
        xor eax, eax
        mov [wf_apht], eax
        mov [wf_ftry], al
.fast:  mov al, [wf_apht]
        mov [wf_ftry], al
        lea rsi, [wf_joins]
        lea rdi, [wf_line]
        call wf_txt
        lea rsi, [wf_ssid]
        mov ecx, [wf_ssidn]
        rep movsb
        lea rsi, [wf_chs]
        call wf_txt
        movzx eax, byte [wf_apch]
        call wf_dec
        lea rsi, [wf_sigs]
        call wf_txt
        movzx eax, byte [wf_apsig]
        call wf_dec
        lea rsi, [wf_dbm]
        call wf_txt
        cmp byte [wf_apht], 0
        je .kind
        lea rsi, [wf_hts]
        cmp byte [wf_apvht], 0
        je .mode
        lea rsi, [wf_vhts]
.mode:  call wf_txt
        mov eax, 20
        mov cl, [wf_apw]
        shl eax, cl
        call wf_dec
        lea rsi, [wf_mhz]
        call wf_txt
.kind:
        lea rsi, [wf_open]
        cmp byte [wf_aprsn], 0
        je .sec
        lea rsi, [wf_wpa2]
        cmp byte [wf_apakm], 2
        je .sec
        lea rsi, [wf_wpa3]
        cmp byte [wf_apakm], 8
        je .sec
        lea rsi, [wf_wpax]
.sec:   call wf_txt
        call wf_say
        cmp byte [wf_aprsn], 0
        je .go                          ; open: no keys
        lea rsi, [wf_cant]
        cmp byte [wf_apakm], 2
        jne .stop
        lea rsi, [wf_nopw]
        cmp byte [wf_pmkok], 0
        jne .go
.stop:  mov byte [wf_state], WF_END
        lea rdi, [wf_line]
        call wf_txt
        jmp wf_say
.go:    lea rdi, [wf_phyx]              ; PHY context 0 on its channel, 20 MHz wide
        mov dword [rdi + 4], 1
        movzx eax, byte [wf_apch]
        mov [rdi + 8], eax
        cmp eax, 14
        setbe byte [rdi + 12]           ; band 1 is 2.4 GHz, 0 is 5 GHz
        lea rdi, [wf_stax]              ; the network as station 0, on link 0
        mov eax, [wf_bssid]
        mov [rdi + 8], eax
        mov [rdi + 16], eax
        mov ax, [wf_bssid + 4]
        mov [rdi + 12], ax
        mov [rdi + 20], ax
        mov dword [rdi + 40], 1         ; MIMO, as Linux sets it
        lea rdi, [wf_qcx]               ; a ring for its management frames (TID 15)
        mov dword [rdi + 4], 1
        mov byte [rdi + 8], 15
        mov dword [rdi + 16], 4         ; 128 entries
        lea rax, [wf_txbc]
        call phys
        mov [rdi + 20], rax
        lea rax, [wf_txr]
        call phys
        mov [rdi + 28], rax
        mov edx, 0x0108
        mov ecx, 32
        lea rsi, [wf_phyx]
        xor r9d, r9d
        jmp wf_send
.r:     ret

; wf_wide: the channel is there, 20 MHz wide: make it as wide as the network's (40 or
; 80 MHz), as Linux does before it joins (PHY_CONTEXT_CMD again, as a change).
wf_wide:
        lea rsi, [wf_phyx]
        mov dword [rsi + 4], 2
        mov al, [wf_apw]
        mov [rsi + 13], al
        mov al, [wf_appos]
        mov [rsi + 14], al
        mov edx, 0x0108
        mov ecx, 32
        xor r9d, r9d
        jmp wf_send

; wf_queued: the ring for frames out is set up: keep its number, and ask for air time on
; the channel for the join (SESSION_PROTECTION_CMD).
wf_queued:
        movzx eax, word [rsi + 8]
        mov [wf_txq], eax
        movzx eax, word [rsi + 12]      ; where the card expects the first frame
        mov [wf_txw], eax
        and eax, WF_TFDS - 1
        mov [wf_txrd], eax
        mov edx, 0x0305
        mov ecx, 24
        lea rsi, [wf_protc]
        xor r9d, r9d
        jmp wf_send

; wf_auth: the air time started (status 1), so say hello (authentication, open system).
wf_auth:
        mov eax, [rsi + 12]
        cmp eax, 1
        je .go
        lea rsi, [wf_noair]
        jmp wf_fail
.go:    mov eax, 0x00B0
        lea rdi, [wf_frm]
        call wf_hdr
        mov dword [rdi], 1 << 16        ; open system, step 1
        mov word [rdi + 4], 0
        lea rsi, [wf_frm]
        mov ecx, 30
        jmp wf_tx

; wf_assoc: the network said yes to the hello, so ask to join it (association): the
; capability, its name, its rates, and with an RSN element the ciphers (CCMP) and a
; password as the key kind (PSK). A network with the fast modes is told this card has
; them too (HT and VHT capabilities, as Linux's but with no 160 MHz and no beamforming),
; so it sends at their rates.
wf_assoc:
        xor eax, eax
        lea rdi, [wf_frm]
        call wf_hdr
        movzx eax, word [wf_apcap]
        and eax, 0x10                   ; encryption, if the network has it
        or eax, 1                       ; a station of a network (ESS)
        cmp byte [wf_apch], 14
        ja .cap
        or eax, 0x420                   ; short preamble and slot time on 2.4 GHz
.cap:   mov [rdi], ax
        mov word [rdi + 2], 10          ; wakes for at least each 10th beacon
        add rdi, 4
        mov byte [rdi], 0               ; its name
        mov ecx, [wf_ssidn]
        mov [rdi + 1], cl
        add rdi, 2
        lea rsi, [wf_ssid]
        rep movsb
        lea rsi, [wf_aprt]
        mov ecx, [wf_aprtn]
        rep movsb
        lea rsi, [wf_apxr]
        mov ecx, [wf_apxrn]
        rep movsb
        cmp byte [wf_aprsn], 0
        je .send
        lea rsi, [wf_rsn]
        mov ecx, wf_rsn_n
        rep movsb
        mov eax, [wf_apgc]              ; the network's cipher for frames to all
        mov [rdi - wf_rsn_n + 4], eax
.send:  cmp byte [wf_apht], 0
        je .go
        lea rsi, [wf_htc]               ; the fast modes this card takes: HT,
        mov ecx, 28
        rep movsb
        cmp byte [wf_apw], 0
        jne .vht
        mov word [rdi - 26], 0x09AD     ; on a 20 MHz channel: nothing for 40 MHz
.vht:   cmp byte [wf_apvht], 0
        je .wmm
        lea rsi, [wf_vhtc]              ; VHT,
        mov ecx, 14
        rep movsb
.wmm:   lea rsi, [wf_wmmc]              ; and WMM, which both need
        mov ecx, 9
        rep movsb
.go:    lea rsi, [wf_frm]
        mov rcx, rdi
        sub rcx, rsi
        jmp wf_tx

; wf_assoced: the network took this card: say so, with the station number it gave, and
; tell the firmware (MAC_CONFIG_CMD: joined, that number, group frames only). An open
; network ends here; with WPA2, make our nonce for the key messages.
wf_assoced:
        mov byte [wf_m1], 0             ; a new join: no message 1 yet
        cmp byte [wf_aprsn], 0
        je .say
        lea rdi, [wf_snon]              ; 32 bytes from the CPU's random numbers
        mov ecx, 4
        mov edx, 1000                   ; tries, so a CPU that gives none stops nothing
.rnd:   rdrand rax
        jc .got
        dec edx
        jnz .rnd                        ; none ready yet
        rdtsc                           ; none at all: the clock's count, mixed
        shl rdx, 32
        or rax, rdx
        imul rax, rax, 0x5851F42D
        xor edx, edx
        inc edx
.got:   stosq
        dec ecx
        jnz .rnd
.say:   lea rsi, [wf_joined]
        lea rdi, [wf_line]
        call wf_txt
        mov eax, [wf_aid]
        call wf_dec
        call wf_say
        lea rdi, [wf_maca]
        mov dword [rdi + 4], 2
        mov dword [rdi + 8], 5
        mov dword [rdi + 20], 4
        mov dword [rdi + 36], 1
        mov eax, [wf_aid]
        mov [rdi + 40], eax
        mov dword [rdi + 44], 0x20      ; the data policy Linux sets
        mov edx, 0x0308
        mov ecx, 52
        lea rsi, [wf_maca]
        mov r9d, 12
        cmp byte [wf_aprsn], 0
        jne .send
        push rsi                        ; an open network: on it now
        push rdx
        push rcx
        push r9
        call wf_up
        pop r9
        pop rcx
        pop rdx
        pop rsi
.send:  jmp wf_send

; wf_eapol: a key message from the network (EAPOL-Key) at rsi, up to rdi. Message 1
; brings its nonce: work out the PTK from it and ours, and answer with message 2.
; Message 3 brings the group key: check its MIC, unwrap the key with the KEK, answer
; with message 4, and give the firmware the pair's key (SEC_KEY_CMD); the next rows
; give it the group's. Anything else is left alone.
wf_eapol:
        dec byte [wf_state]             ; this row waits for message 3
        lea rax, [rsi + 99]
        cmp rax, rdi
        ja .r
        movzx ecx, word [rsi + 2]       ; the length it gives, big endian,
        xchg cl, ch
        add ecx, 4
        lea rax, [rsi + rcx]
        cmp rax, rdi
        ja .r
        movzx edx, word [rsi + 97]      ; and its key data's
        xchg dl, dh
        add edx, 99
        cmp edx, ecx
        ja .r
        cmp byte [rsi + 1], 3           ; a key
        jne .r
        mov rax, [rsi + 9]              ; its counter, which the answer repeats
        movzx edx, word [rsi + 5]       ; its key info
        xchg dl, dh
        test edx, 0x0100                ; a MIC: message 3
        jnz .m3
        mov [wf_rc], rax
        add rsi, 17                     ; message 1: keep its nonce
        lea rdi, [wf_anon]
        mov ecx, 32
        cld
        rep movsb
        lea rsi, [wf_bssid]
        lea rdx, [wf_mac]
        lea r8, [wf_anon]
        lea r9, [wf_snon]
        call wpa_pke
        lea rsi, [wf_pmk]
        lea rdi, [wf_ptk]
        call wpa_ptk
        lea rsi, [wf_ptk]               ; the KCK signs from here on
        mov ecx, 16
        lea rdi, [wf_kck]
        call wpa_hkey
        mov byte [wf_m1], 1
        lea rdi, [wf_rsnx]              ; message 2 carries the RSN element the join sent
        lea rsi, [wf_rsn]
        mov ecx, wf_rsn_n
        rep movsb
        mov eax, [wf_apgc]
        mov [wf_rsnx + 4], eax
        mov eax, 0x010A                 ; a MIC, the pair's key, HMAC-SHA1 and AES
        lea rsi, [wf_rsnx]
        mov ecx, wf_rsn_n
        lea rdx, [wf_snon]
        jmp wf_eapo
.m3:    cmp byte [wf_m1], 0             ; only after a message 1: without it the key
        je .r                           ; that signs is all zeros, and the check that the
        mov r9, rax                     ; network knows the password proved nothing
        push rsi
        push rdi
        push rcx                        ; the message's length, for wf_gkey
        add rsi, 17                     ; and with message 1's nonce
        lea rdi, [wf_anon]
        mov ecx, 32
        cld
        repe cmpsb
        pop rcx
        pop rdi
        pop rsi
        jne .r
        and edx, 0x1040                 ; it puts keys in, and its key data is wrapped
        cmp edx, 0x1040
        jne .r
        call wf_gkey
        jc .bad
        lea rdi, [wf_ptkx]              ; and for the pair's: number 0, CCMP, the TK
        mov dword [rdi], 1
        mov dword [rdi + 4], 1
        mov dword [rdi + 12], 2
        lea rsi, [wf_ptk + 32]
        add rdi, 16
        mov ecx, 16
        rep movsb
        mov eax, 0x030A                 ; message 4: a MIC, secure, the pair's key
        xor ecx, ecx
        xor edx, edx
        call wf_eapo
        inc byte [wf_state]             ; on to the next row
        mov edx, 0x0518
        mov ecx, 80
        lea rsi, [wf_ptkx]
        xor r9d, r9d
        jmp wf_send
.bad:   mov byte [wf_state], WF_END
        lea rdi, [wf_line]
        call wf_txt
        jmp wf_say
.r:     ret

; wf_gkey: the key message at rsi (ecx bytes, its counter in r9) brings a group key:
; check its MIC, unwrap its key data with the KEK, and fill wf_gtkx, the firmware's
; command for that key. Carry set, with a line at rsi, when the MIC or the key data is
; wrong.
wf_gkey:
        mov rax, [rsi + 81]             ; its MIC, with 0s in its place for the check
        mov [wf_mic], rax
        mov rax, [rsi + 89]
        mov [wf_mic + 8], rax
        xor eax, eax
        mov [rsi + 81], rax
        mov [rsi + 89], rax
        push rsi
        push r9
        lea rdi, [wf_kck]
        lea rdx, [wf_dig]
        call wpa_hmac
        pop r9
        pop rsi
        mov rax, [wf_dig]
        cmp rax, [wf_mic]
        jne .badmic
        mov rax, [wf_dig + 8]
        cmp rax, [wf_mic + 8]
        jne .badmic
        mov [wf_rc], r9
        movzx ecx, word [rsi + 97]      ; unwrap the key data with the KEK
        xchg cl, ch
        cmp ecx, 24
        jb .badkey
        cmp ecx, 256 + 8
        ja .badkey
        test ecx, 7
        jnz .badkey
        push rcx
        add rsi, 99
        lea rdx, [wf_ptk + 16]
        lea rdi, [wf_kd]
        call wpa_unwrap
        pop rcx
        jc .badkey
        lea rsi, [wf_kd]                ; find the group key: dd, its length, 00 0f ac 01
        lea r8, [rsi + rcx - 8]
.kde:   lea rax, [rsi + 2]
        cmp rax, r8
        ja .badkey
        movzx ecx, byte [rsi + 1]
        lea rdx, [rax + rcx]
        cmp rdx, r8
        ja .badkey
        cmp byte [rsi], 0xDD
        jne .next
        cmp ecx, 6 + 16
        jb .next
        cmp dword [rsi + 2], 0x01AC0F00
        je .gtk
.next:  mov rsi, rdx
        jmp .kde
.gtk:   lea rdi, [wf_gtkx]              ; SEC_KEY_CMD for the group's key: add it,
        mov dword [rdi], 1              ; for station 0, its number, CCMP to many
        mov dword [rdi + 4], 1
        movzx eax, byte [rsi + 6]
        and eax, 3
        mov [rdi + 8], eax
        mov [wf_gid], al                ; frames to all name the key they use by it
        mov dword [rdi + 12], 0x42
        add rsi, 8
        add rdi, 16
        mov ecx, 16
        rep movsb
        clc
        ret
.badmic:
        lea rsi, [wf_badmic]
        stc
        ret
.badkey:
        lea rsi, [wf_badkey]
        stc
        ret

; wf_rekey: a key message at rsi, up to rdi, while the card is on the network. A network
; gives its stations a new group key now and then (group message 1 of 2). Check it,
; give the firmware the key (SEC_KEY_CMD), start the numbers of frames to all anew, and
; answer with message 2, ciphered as all frames are by now. A card that does not take
; the key can no longer read frames to all, such as a question for its address (ARP),
; and the network stops reaching it. Anything else is left alone.
wf_rekey:
        cmp byte [wf_aprsn], 0
        je .r
        lea rax, [rsi + 99]
        cmp rax, rdi
        ja .r
        movzx ecx, word [rsi + 2]       ; the length it gives, big endian,
        xchg cl, ch
        add ecx, 4
        lea rax, [rsi + rcx]
        cmp rax, rdi
        ja .r
        movzx edx, word [rsi + 97]      ; and its key data's
        xchg dl, dh
        add edx, 99
        cmp edx, ecx
        ja .r
        cmp byte [rsi + 1], 3           ; a key
        jne .r
        movzx edx, word [rsi + 5]       ; its key info: wrapped key data, secure, a MIC,
        xchg dl, dh                     ; wants an answer, and not the pair's key
        and edx, 0x1388
        cmp edx, 0x1380
        jne .r
        mov r9, [rsi + 9]               ; its counter: above the last one taken
        mov rax, r9
        bswap rax
        mov rdx, [wf_rc]
        bswap rdx
        cmp rax, rdx
        jbe .r
        call wf_gkey
        jc .r
        xor eax, eax
        mov [wf_gpn], rax
        lea rsi, [wf_newkey]
        lea rdi, [wf_line]
        call wf_txt
        call wf_say
        mov byte [wf_ekc], 1
        mov eax, 0x0302                 ; message 2: a MIC, secure, the group's key
        xor ecx, ecx
        xor edx, edx
        call wf_eapo
        mov edx, 0x0518
        mov ecx, 80
        lea rsi, [wf_gtkx]
        xor r9d, r9d
        jmp wf_send
.r:     ret

; wf_eapo: send a key message to the network: key info eax, the nonce at rdx (0: none),
; the key data at rsi (ecx bytes), the network's counter, and the MIC the KCK gives.
wf_eapo:
        push rbx
        push rsi
        push rcx
        push rdx
        mov ebx, eax
        mov eax, 0x0108                 ; data, to the network,
        cmp byte [wf_ekc], 0
        je .hd
        mov eax, 0x4108                 ; ciphered once the card is on it
.hd:    lea rdi, [wf_frm]
        call wf_hdr
        mov rax, 0x8E8800000003AAAA     ; LLC and SNAP, then EAPOL
        stosq
        push rdi                        ; the key message starts here
        xor eax, eax
        mov ecx, 99
        cld
        rep stosb
        mov rdi, [rsp]
        mov word [rdi], 0x0301          ; EAPOL version 1, a key
        mov byte [rdi + 4], 2           ; RSN's kind
        mov eax, ebx
        xchg al, ah
        mov [rdi + 5], ax               ; the key info, big endian
        mov rax, [wf_rc]
        mov [rdi + 9], rax
        mov rsi, [rsp + 8]
        test rsi, rsi
        jz .data
        add rdi, 17
        mov ecx, 32
        rep movsb
        mov rdi, [rsp]
.data:  mov rsi, [rsp + 24]
        mov ecx, [rsp + 16]
        mov eax, ecx
        xchg al, ah
        mov [rdi + 97], ax
        lea eax, [rcx + 95]             ; the length after the first 4 bytes
        xchg al, ah
        mov [rdi + 2], ax
        add rdi, 99
        rep movsb
        mov rbx, rdi                    ; the frame's end
        mov rsi, [rsp]
        mov rcx, rdi
        sub rcx, rsi
        lea rdi, [wf_kck]
        lea rdx, [wf_dig]
        call wpa_hmac                   ; the MIC: its HMAC's first 16 bytes
        mov rdi, [rsp]
        mov rax, [wf_dig]
        mov [rdi + 81], rax
        mov rax, [wf_dig + 8]
        mov [rdi + 89], rax
        add rsp, 32
        lea rsi, [wf_frm]
        mov rcx, rbx
        sub rcx, rsi
        pop rbx
        cmp byte [wf_ekc], 0
        je wf_tx
        mov byte [wf_ekc], 0
        call wf_txbuf                   ; as wf_tx, but the firmware ciphers it with the
        push rcx                        ; pair's key
        cld
        rep movsb
        pop rcx
        mov edx, 1
        mov eax, WF_RATE
        jmp wf_txgo

; wf_keyed: the firmware took both keys: the card is on the network.
wf_keyed:
        lea rsi, [wf_keys]
        lea rdi, [wf_line]
        call wf_txt
        call wf_say
        ; on into wf_up

; wf_up: the card is on the network. Tell the linux brick there is a card, with SENT, as
; the net brick does: n = the frames it may be lent at once, a = the card's address.
wf_up:  mov byte [wf_state], WF_ON
        mov byte [wf_ftry], 0
        call wf_fast
        mov dword [wf_gap], 0           ; the next loss waits 10 s again
        xor eax, eax
        mov [wf_gpn], rax
        lea rdi, [wf_pn]
        mov ecx, 18                     ; with wf_gpn and wf_pnw, which follow
        cld
        rep stosq
        mov edi, SENT
        mov esi, NET_TXBUFS
        cmp byte [wf_isup], 0
        je .first
        xor esi, esi                    ; on a network again: linux has its buffers, and
.first: mov byte [wf_isup], 1           ; the address tells it to ask for an IP address anew
        mov rdx, [wf_mac]
        lea rax, [wf_ssid]              ; and the network's name, for /dev/wifi: where it
        call phys                       ; is, and its length in the third word's second byte
        mov rcx, rax
        mov r8d, [wf_ssidn]
        shl r8d, 8
        movzx eax, byte [wf_apsig]      ; and its signal (-dBm) in the fourth, as each SENT
        mov [wf_rxsig], al              ; has it from now on
        shl eax, 24
        or r8d, eax
        jmp send

; wf_fast: on a network with the fast modes, tell the firmware what the network can take
; (TLC_MNG_CONFIG_CMD, as Linux's iwl_mld_send_tlc_cmd fills it) and ask for a ring for
; data frames (kind of traffic 0). On that ring the firmware picks each frame's rate.
; wf_dring takes the answer; until then, and on a plain network, frames go the old way.
; Changes rax rcx rdx rsi rdi r8 r9.
wf_fast:
        mov byte [wf_dok], 0
        cmp byte [wf_apht], 0
        je .r
        lea rdi, [wf_tlcx]
        xor eax, eax
        mov ecx, 5
        cld
        rep stosq
        lea rdi, [wf_tlcx]
        mov al, [wf_apw]
        mov [rdi + 4], al               ; as wide as the channel
        mov byte [rdi + 6], 3           ; both of this card's aerials
        movzx eax, word [wf_aphtc]
        mov edx, eax
        shr edx, 5
        and edx, 3                      ; short gaps at 20 and 40 MHz
        xor ecx, ecx
        test eax, 0x300
        setnz cl                        ; it takes STBC,
        test al, 1
        jz .nl
        or cl, 2                        ; and LDPC
.nl:    mov word [rdi + 36], 3839       ; the longest frame it takes
        bt eax, 11
        jnc .rates
        mov word [rdi + 36], 7935
.rates: mov word [rdi + 10], 0x0FF0     ; 6 to 54 Mbps,
        cmp byte [wf_apch], 14
        ja .mode
        mov word [rdi + 10], 0x0FFF     ; and 1 to 11 Mbps on 2.4 GHz
.mode:  cmp byte [wf_apvht], 0
        jne .vht
        mov byte [rdi + 5], 1           ; HT: its rates for one stream and for two
        movzx eax, byte [wf_aphtm]
        mov [rdi + 12], ax
        movzx eax, byte [wf_aphtm + 1]
        mov [rdi + 24], ax
        jmp .send
.vht:   mov byte [rdi + 5], 2
        mov eax, [wf_apvhtc]
        test eax, 0x20
        jz .v1
        or dl, 4                        ; short gaps at 80 MHz
.v1:    test eax, 0x700
        jz .v2
        or cl, 1
.v2:    test al, 0x10
        jz .v3
        or cl, 2
.v3:    and eax, 3
        jz .v4
        mov word [rdi + 36], 7991
        cmp eax, 1
        je .v4
        mov word [rdi + 36], 11454
.v4:    movzx eax, word [wf_apvhtm]     ; two bits a stream: rates up to 7, 8 or 9, or none
        lea r8, [rdi + 12]
.vs:    mov r9d, eax
        and r9d, 3
        cmp r9d, 3
        je .vn
        push rcx
        lea ecx, [r9 + 8]
        mov r9d, 1
        shl r9d, cl
        dec r9d
        pop rcx
        cmp byte [wf_apw], 0
        jne .vw
        and r9d, 0x1FF                  ; no rate 9 at 20 MHz
.vw:    mov [r8], r9w
.vn:    shr eax, 2
        add r8, 12
        lea r9, [rdi + 36]
        cmp r8, r9
        jb .vs
.send:  mov [rdi + 7], dl
        mov [rdi + 8], cx
        mov edx, 0x050F
        mov ecx, 40
        lea rsi, [wf_tlcx]
        xor r9d, r9d
        call wf_send
        lea rdi, [wf_dqcx]              ; SCD_QUEUE_CONFIG_CMD: add, for station 0,
        xor eax, eax
        mov [rdi], rax
        mov [rdi + 8], rax
        mov dword [rdi + 4], 1
        mov dword [rdi + 16], 5         ; kind of traffic 0, 256 entries
        lea rax, [wf_dbc]
        call phys
        mov [rdi + 20], rax
        lea rax, [wf_dtr]
        call phys
        mov [rdi + 28], rax
        mov edx, 0x0517
        mov ecx, 36
        lea rsi, [wf_dqcx]
        xor r9d, r9d
        call wf_send
.r:     ret

; wf_dring: the firmware's answer about the ring for data frames (packet at rsi): keep
; its number and where the card expects the first frame. From now on wf_wire uses it.
wf_dring:
        cmp byte [wf_apht], 0
        je .r
        cmp byte [wf_dok], 0            ; one answer for each time on a network: a second
        jne .r                          ; one once sent every frame to ring 59197
        movzx eax, word [rsi + 8]
        test eax, eax
        jz .r
        cmp eax, 512                    ; the card has no more rings than that
        jae .r
        cmp eax, [wf_txq]
        je .r
        mov [wf_dq], eax
        movzx eax, word [rsi + 12]
        mov [wf_dw], eax
        and eax, WF_DTFDS - 1
        mov [wf_drd], eax
        mov dword [wf_dbad], 0
        mov byte [wf_dok], 1
        lea rsi, [wf_fasts]
        lea rdi, [wf_line]
        call wf_txt
        mov eax, [wf_dq]
        call wf_dec
        jmp wf_say
.r:     ret

; wf_wire: the linux brick lends a frame to send (WIRE: n = bytes, a = where, physical),
; as it leaves a network cable: to, from, kind, then the data. On the air it gets a head
; with the network, this card and where it goes, then LLC and SNAP with the kind. On a
; network with keys the head says ciphered, and the firmware does the rest: it puts in
; the packet number (CCMP, 8 bytes), ciphers and adds the MIC, as it does for Linux
; (which sets no IEEE80211_KEY_FLAG_PUT_IV_SPACE for this card). Its SENT comes once the card says how it went (wf_sent). Off the network the
; frame is dropped, as on a cable pulled out.
wf_wire:
        cmp byte [wf_isup], 0
        je .r                           ; this brick never said it has a card
        mov ecx, [rdi + 4]
        test ecx, ecx
        jz .ask
        mov rsi, PHYS
        add rsi, [rdi + 8]
        cmp byte [wf_state], WF_ON
        jne .drop
        mov dword [wf_hot], WF_HOT      ; a frame goes out: its answer may come soon
        mov eax, 10
        call tick_want
        cmp ecx, 14
        jb .drop
        cmp ecx, 1514
        ja .drop
        push r12
        push rbx
        mov r12, [wf_regs]
        cmp byte [wf_dok], 0
        jne .fast
        call wf_txbuf
        mov rbx, rdi
        mov eax, 0x0108                 ; data, to the network,
        cmp byte [wf_aprsn], 0
        je .head
        mov eax, 0x4108                 ; ciphered
.head:  call wf_hdr
        mov eax, [rsi]                  ; where it goes in the end
        mov [rbx + 16], eax
        mov ax, [rsi + 4]
        mov [rbx + 20], ax
        mov edx, 3                      ; this brick's rate, no cipher
        cmp byte [wf_aprsn], 0
        je .llc
        mov edx, 1                      ; this brick's rate, ciphered by the firmware
.llc:   mov dword [rdi], 0x0003AAAA
        mov word [rdi + 4], 0
        mov ax, [rsi + 12]
        mov [rdi + 6], ax
        add rdi, 8
        add rsi, 14
        sub ecx, 14
        cld
        rep movsb
        mov rcx, rdi
        sub rcx, rbx
        mov eax, [wf_txw]
        and eax, WF_TFDS - 1
        mov byte [wf_txd + rax], 1      ; one of linux's: wf_sent gives it back
        mov eax, WF_RATE
        call wf_txgo
        pop rbx
        pop r12
.r:     ret
.fast:  mov eax, [wf_dw]                ; on the data ring: a QoS head (26 bytes, kind of
        and eax, WF_DTFDS - 1           ; traffic 0), two bytes to fill up to a whole
        mov byte [wf_dtxd + rax], 1     ; word, then LLC and the data. No rate is named:
        shl eax, 11                     ; the firmware picks it
        lea rdi, [wf_dtxb + rax + 32]
        mov rbx, rdi
        mov eax, 0x0188
        cmp byte [wf_aprsn], 0
        je .fh
        mov eax, 0x4188                 ; ciphered
.fh:    call wf_hdr
        mov eax, [wf_dw]                ; its number is its place in the ring: the firmware
        shl eax, 4                      ; counts on that when it sends several in one go
        mov [rbx + 22], ax
        mov eax, [rsi]                  ; where it goes in the end
        mov [rbx + 16], eax
        mov ax, [rsi + 4]
        mov [rbx + 20], ax
        mov dword [rdi], 0              ; QoS control, and the fill
        mov dword [rdi + 4], 0x0003AAAA
        mov word [rdi + 8], 0
        mov ax, [rsi + 12]
        mov [rdi + 10], ax
        add rdi, 12
        add rsi, 14
        sub ecx, 14
        cld
        rep movsb
        mov rcx, rdi
        sub rcx, rbx
        sub ecx, 2                      ; the frame's length leaves the fill out
        call wf_dgo
        pop rbx
        pop r12
        ret
.drop:  mov edi, SENT
        mov esi, 1
        xor edx, edx
        xor ecx, ecx
        xor r8d, r8d
        jmp send
.ask:   mov esi, NET_TXBUFS             ; the tcpip brick was started again, and asks what
        lea rdx, [wf_txd]               ; there is: the frames it may lend now are all but
        mov ecx, WF_TFDS                ; those the rings still have
        call .count
        lea rdx, [wf_dtxd]
        mov ecx, WF_DTFDS
        call .count
        mov edi, SENT
        mov r8d, 1 << 16
        xor ecx, ecx
        xor edx, edx
        cmp byte [wf_state], WF_ON
        jne send                        ; off the network: no address, so no card yet
        mov rdx, [wf_mac]
        jmp send
.count: movzx eax, byte [rdx]
        sub esi, eax
        inc rdx
        dec ecx
        jnz .count
        ret

; wf_in: a frame heard while on the network, at rdi (ecx bytes; rsi = the packet). Data
; from the network, to this card or to all, goes to the linux brick as FRAME, in the
; shape it has on a cable. On a network with keys only a frame the firmware deciphered
; and found whole (its MIC) is taken, and its packet number must be above the last one
; (per kind of traffic for frames to this card, one count for frames to all): a frame
; played back is dropped. The frame is lent from wf_eth, a ring long enough that the
; linux brick has read a frame before its place comes round again.
wf_in:  mov al, [rdi]
        and al, 0x4C
        cmp al, 0x08                    ; data, and not an empty frame
        jne wf_ap
        mov al, [rdi + 1]
        and al, 3
        cmp al, 2                       ; from a network to a station
        jne .r
        mov eax, [rdi + 10]             ; from ours?
        cmp eax, [wf_bssid]
        jne .r
        mov ax, [rdi + 14]
        cmp ax, [wf_bssid + 4]
        jne .r
        push rcx
        call wf_sig                     ; its signal, for /dev/wifi: each SENT carries the
        pop rcx                         ; last one heard
        test eax, eax
        jz .sg
        mov [wf_rxsig], al
.sg:    mov eax, [rdi + 16]             ; this card's own frame to all, sent on by the
        cmp eax, [wf_mac]               ; network: not for us
        jne .to
        mov ax, [rdi + 20]
        cmp ax, [wf_mac + 4]
        je .r
.to:    lea r11, [wf_gpn]
        test byte [rdi + 4], 1          ; to all, or to a group
        jnz .mine
        xor r11d, r11d
        mov eax, [rdi + 4]              ; else to this card only
        cmp eax, [wf_mac]
        jne .r
        mov ax, [rdi + 8]
        cmp ax, [wf_mac + 4]
        jne .r
.mine:  test dword [rsi + 20], 1 << 22  ; heard before
        jnz .r
        mov edx, 24                     ; the head: 24 bytes, 26 with QoS,
        xor r8d, r8d
        test byte [rdi], 0x80
        jz .hd
        mov edx, 26
        movzx r8d, byte [rdi + 24]      ; whose kind of traffic counts packets apart
        and r8d, 15
        cmp r8d, 8
        jae .r
        test byte [rdi + 1], 0x80
        jz .hd
        add edx, 4                      ; 4 more with an HT control word
.hd:    movzx eax, byte [rsi + 10]      ; the MIC's bytes the card left at the end
        shr eax, 4
        add eax, eax
        sub ecx, eax
        jbe .r
        test byte [rdi + 1], 0x40
        jz .plain
        cmp byte [wf_aprsn], 0
        je .r
        mov eax, [rsi + 20]             ; deciphered, whole, and not played back
        and eax, (1 << 11) | (1 << 7) | (1 << 6)
        cmp eax, (1 << 11) | (1 << 6)
        jne .r
        lea eax, [rdx + 8]
        cmp ecx, eax
        jb .r
        test byte [rdi + rdx + 3], 0x20 ; the long packet number
        jz .r
        movzx eax, word [rdi + rdx]     ; the packet number, 48 bits
        mov r9d, [rdi + rdx + 4]
        shl r9, 16
        or r9, rax
        test r11, r11
        jnz .grp
        lea r11, [wf_pn + r8 * 8]
        jmp .pn
.grp:   movzx eax, byte [rdi + rdx + 3] ; to all: under the group key in use now (a frame
        shr eax, 6                      ; under the one before must not move its numbers)
        cmp al, [wf_gid]
        jne .r
.pn:    cmp r9, [r11]
        ja .new
        jb .old
.seen:  test byte [rsi + 11], 0x40      ; the same number again: only a later piece of
        jz .r                           ; an A-MSDU, whose pieces share one
        test byte [rsi + 12], 0x7F
        jz .r
        jmp .took
.old:   lea rax, [wf_gpn]               ; an older number: frames the network sent this
        cmp r11, rax                    ; card in one go may come out of order, so one up
        je .r                           ; to 63 back passes, once (wf_pnw has a bit for
        mov rax, [r11]                  ; each of the last 64)
        sub rax, r9
        cmp rax, 64
        jae .r
        bt [r11 + wf_pnw - wf_pn], rax
        jc .seen
        bts [r11 + wf_pnw - wf_pn], rax
        jmp .took
.new:   mov r10, rcx
        mov rcx, r9
        sub rcx, [r11]                  ; how far the numbers moved on: the bits move too
        mov rax, [r11 + wf_pnw - wf_pn]
        cmp rcx, 64
        jb .sh
        xor eax, eax
        xor ecx, ecx
.sh:    shl rax, cl
        or rax, 1
        mov [r11 + wf_pnw - wf_pn], rax
        mov rcx, r10
        mov [r11], r9
.took:  add edx, 8
        jmp .body
.plain: cmp byte [wf_aprsn], 0          ; a network with keys: a plain frame is dropped
        jne .r
.body:  test byte [rsi + 11], 0x20      ; 2 more if the card padded it
        jz .llc
        add edx, 2
.llc:   lea r10, [rdi + 4]              ; to, and from 12 bytes on: as the head has them
        lea r11, [rdi + 16]
        lea eax, [rdx + 8]
        cmp ecx, eax
        jb .r
        cmp dword [rdi + rdx], 0x0003AAAA       ; LLC and SNAP
        je .snap
        test byte [rsi + 11], 0x40      ; a piece of an A-MSDU (the card hands each on its
        jz .r                           ; own) may start with its own to, from and length
        lea eax, [rdx + 22]
        cmp ecx, eax
        jb .r
        lea r10, [rdi + rdx]
        lea r11, [r10 + 6]
        add edx, 14
        cmp dword [rdi + rdx], 0x0003AAAA
        jne .r
        movzx eax, word [rdi + rdx - 2] ; its length, which may end before the frame does
        xchg al, ah
        add eax, edx
        cmp eax, ecx
        ja .r
        mov ecx, eax
.snap:  lea eax, [rdx + 8]
        sub ecx, eax                    ; the data's bytes
        jb .r
        cmp ecx, 1500
        ja .r
        cmp word [rdi + rdx + 4], 0
        jne .r
        cmp word [rdi + rdx + 6], 0x8E88        ; a key message: for this brick
        je .key
        mov r8d, [wf_ethw]
        inc dword [wf_ethw]
        inc dword [wf_lent]
        and r8d, WF_ETHS - 1
        shl r8, 11
        lea r8, [wf_eth + r8]
        mov eax, [r10]                  ; to,
        mov [r8], eax
        mov ax, [r10 + 4]
        mov [r8 + 4], ax
        mov eax, [r11]                  ; from,
        mov [r8 + 6], eax
        mov ax, [r11 + 4]
        mov [r8 + 10], ax
        mov ax, [rdi + rdx + 6]         ; the kind,
        mov [r8 + 12], ax
        lea rsi, [rdi + rdx + 8]        ; and the data
        lea rdi, [r8 + 14]
        mov edx, ecx
        cld
        rep movsb
        lea esi, [rdx + 14]
        mov rax, r8
        call phys
        mov rdx, rax
        mov edi, FRAME
        xor ecx, ecx
        xor r8d, r8d
        call send
        test eax, eax
        jz .r
        dec dword [wf_lent]             ; refused on a full queue: no FRAME comes back,
.r:     ret                             ; so it does not count as lent
.key:   test byte [rdi + 4], 1          ; only one to this card alone, ciphered
        jnz .r
        test byte [rdi + 1], 0x40
        jz .r
        lea rsi, [rdi + rdx + 8]
        lea rdi, [rsi + rcx]
        jmp wf_rekey

; wf_ap: a frame heard while joining, at rdi (ecx bytes; rsi = the packet). Answers from
; the network to this card become events for wf_event: 0xF0B0 it said yes to the hello,
; 0xF010 it took us, 0xF088 its first key message (EAPOL). A no, or being sent away,
; stops the join.
wf_ap:  mov eax, [rdi + 4]              ; to this card?
        cmp eax, [wf_mac]
        jne .r
        mov ax, [rdi + 8]
        cmp ax, [wf_mac + 4]
        jne .r
        mov eax, [rdi + 10]             ; from the network?
        cmp eax, [wf_bssid]
        jne .r
        mov ax, [rdi + 14]
        cmp ax, [wf_bssid + 4]
        jne .r
        movzx eax, byte [rdi]           ; its kind
        cmp al, 0xB0                    ; authentication
        je .auth
        cmp al, 0x10                    ; association answer
        je .assoc
        cmp al, 0xC0                    ; sent away (deauthentication)
        je .away
        cmp al, 0xA0                    ; (disassociation)
        je .away
        cmp al, 0xD0                    ; an action frame
        je .act
        mov edx, eax
        and edx, 0x0C
        cmp edx, 0x08                   ; data
        jne .r
        mov edx, 24                     ; the head: 24 bytes, 26 with QoS,
        test al, 0x80
        jz .pad
        mov edx, 26
.pad:   test byte [rsi + 11], 0x20      ; and 2 more if the card padded it
        jz .llc
        add edx, 2
.llc:   lea eax, [rdx + 8]
        cmp ecx, eax
        jb .r
        cmp dword [rdi + rdx], 0x0003AAAA       ; LLC and SNAP,
        jne .r
        cmp dword [rdi + rdx + 4], 0x8E880000   ; then EAPOL
        jne .r
        lea rsi, [rdi + rdx + 8]        ; the key message,
        add rdi, rcx                    ; up to the frame's end
        mov eax, 0xF088
        jmp wf_event
.auth:  cmp ecx, 30
        jb .r
        cmp word [rdi + 26], 2          ; the network's step
        jne .r
        movzx eax, word [rdi + 28]      ; its status: 0 is yes
        test eax, eax
        jnz .no
        mov eax, 0xF0B0
        jmp wf_event
.assoc: cmp ecx, 30
        jb .r
        movzx eax, word [rdi + 26]
        test eax, eax
        jnz .no
        movzx eax, word [rdi + 28]
        and eax, 0x3FFF
        mov [wf_aid], eax
        mov eax, 0xF010
        jmp wf_event
.no:    lea rsi, [wf_refused]
        jmp wf_fail
.act:   cmp byte [wf_state], WF_ON
        jne .r
        test byte [rdi + 1], 0x40
        jnz .r
        cmp ecx, 33
        jb .r
        cmp word [rdi + 24], 0x0003     ; block ack, a request to start (ADDBA)
        je wf_addba
        ret
.away:  cmp ecx, 26
        jb .r
        movzx eax, word [rdi + 24]      ; why
        lea rsi, [wf_away]
        cmp eax, 15                     ; the key messages timed out
        jne .why
        lea rsi, [wf_badpw]
.why:   jmp wf_fail
.r:     ret

; wf_sent: how a frame on the ring for frames out went (TX_CMD's answer, its status at
; 48: 1 or 2 is sent). If it did not go, say so and stop.
wf_sent:
        cmp byte [wf_state], WF_ON
        je .on
        movzx eax, word [rsi + 48]
        lea ecx, [rax - 1]
        cmp cl, 1
        jbe .r
        lea rsi, [wf_unsent]
        jmp wf_fail
.r:     ret
.on:    cmp byte [wf_dok], 0
        je .old
        movzx eax, word [rsi + 44]      ; the ring it tells of
        cmp eax, [wf_dq]
        jne .old
        movzx eax, byte [rsi + 48]      ; 1 and 2: it went out
        dec eax
        cmp eax, 1
        jbe .fine
        inc dword [wf_dbad]
        cmp dword [wf_dbad], 16         ; 16 in a row lost: the old way from here on
        jb .cnt
        mov byte [wf_dok], 0
        push rsi
        lea rsi, [wf_slow]
        lea rdi, [wf_line]
        call wf_txt
        call wf_say
        pop rsi
        jmp .cnt
.fine:  mov dword [wf_dbad], 0
.cnt:   movzx edx, word [rsi + 52]
        and edx, WF_DTFDS - 1
        mov ecx, [wf_drd]
        xor esi, esi
.de:    cmp ecx, edx
        je .dback
        movzx eax, byte [wf_dtxd + rcx]
        add esi, eax
        mov byte [wf_dtxd + rcx], 0
        inc ecx
        and ecx, WF_DTFDS - 1
        jmp .de
.dback: mov [wf_drd], ecx
        jmp .give
.old:   movzx edx, word [rsi + 52]      ; on the network: the ring is done up to here
        and edx, WF_TFDS - 1            ; (iwl_mld_handle_tx_resp_notif). Give the linux
        mov ecx, [wf_txrd]              ; brick back its frames among those, sent or lost
        xor esi, esi
.e:     cmp ecx, edx
        je .back
        movzx eax, byte [wf_txd + rcx]
        add esi, eax
        mov byte [wf_txd + rcx], 0
        inc ecx
        and ecx, WF_TFDS - 1
        jmp .e
.back:  mov [wf_txrd], ecx
.give:  test esi, esi
        jz .r
        mov edi, SENT
        xor edx, edx
        xor ecx, ecx
        movzx r8d, byte [wf_rxsig]      ; the network's signal (-dBm), for /dev/wifi
        shl r8d, 24
        jmp send

; wf_ba: once several data frames wait, the firmware sends them in one go and the network
; answers them all at once. It then tells of them here, not by TX_CMD's answer: a list
; at 40 of rings and how far each is done, their count at 36 (as Linux's
; iwl_mld_handle_compressed_ba_notif reads it). Give the linux brick its frames back.
; Without this the ring never emptied: after 64 frames linux had no buffer left to send.
wf_ba:  cmp byte [wf_state], WF_ON
        jne .r
        movzx r8d, word [rsi + 36]
        mov eax, [rsi]
        and eax, 0x3FFF
        lea ecx, [r8 * 8 + 36]
        cmp ecx, eax
        ja .r                           ; the list does not fit the packet
        lea r9, [rsi + 40]
        xor esi, esi
.t:     test r8d, r8d
        jz .give
        movzx eax, word [r9]
        cmp eax, [wf_dq]
        jne .n
        mov dword [wf_dbad], 0
        movzx edx, word [r9 + 2]
        and edx, WF_DTFDS - 1
        mov ecx, [wf_drd]
.de:    cmp ecx, edx
        je .dback
        movzx eax, byte [wf_dtxd + rcx]
        add esi, eax
        mov byte [wf_dtxd + rcx], 0
        inc ecx
        and ecx, WF_DTFDS - 1
        jmp .de
.dback: mov [wf_drd], ecx
.n:     add r9, 8
        dec r8d
        jmp .t
.give:  test esi, esi
        jz .r
        mov edi, SENT
        xor edx, edx
        xor ecx, ecx
        movzx r8d, byte [wf_rxsig]      ; the network's signal (-dBm), for /dev/wifi
        shl r8d, 24
        jmp send
.r:     ret

; wf_deaf: the firmware counts the beacons it missed in a row (at 16), and those since
; it last heard anything from the network (at 12). A network that went away with no
; goodbye sends nothing more: at 19 and 4, the limits Linux has, stop and join anew.
wf_deaf:
        cmp byte [wf_state], WF_ON
        jne .r
        cmp dword [rsi + 12], 4
        jb .r
        mov eax, [rsi + 16]
        cmp eax, 19
        jb .r
        lea rsi, [wf_silent]
        jmp wf_fail
.r:     ret
wf_silent: db "wifi: the network went silent; beacons missed in a row: ", 0

; wf_fail: say the text at rsi with the number eax, and stop: the card sleeps.
wf_fail:
        push rax
        lea rdi, [wf_line]
        call wf_txt
        pop rax
        call wf_dec
        call wf_say
        mov byte [wf_state], WF_END
        ret

; wf_hdr: write the head of a management frame of kind eax at rdi, from this card to
; the network, with the next sequence number. rdi = after it. Changes eax.
wf_hdr: mov [rdi], eax                  ; its kind, no duration
        mov eax, [wf_bssid]
        mov [rdi + 4], eax
        mov [rdi + 16], eax
        mov ax, [wf_bssid + 4]
        mov [rdi + 8], ax
        mov [rdi + 20], ax
        mov eax, [wf_mac]
        mov [rdi + 10], eax
        mov ax, [wf_mac + 4]
        mov [rdi + 14], ax
        mov eax, [wf_seq]
        mov [rdi + 22], ax
        add dword [wf_seq], 16
        add rdi, 24
        ret

; wf_addba: the network asks to send this card many frames in one go, with one answer
; for all (an ADDBA request, the frame at rdi). Tell the firmware, which then answers
; such bursts on the air (RX_BAID_ALLOCATION_CONFIG_CMD, as Linux sends it), and say yes
; to the network. The frames of a burst can come out of order; nothing here puts them
; back: the replay check lets each number pass once (wf_pnw), and TCP keeps what comes
; early. Kinds of traffic from 8 up are not taken, so they get no answer.
wf_addba:
        movzx edx, word [rdi + 27]      ; what it asks: the kind of traffic, how many frames
        mov eax, edx
        shr eax, 2
        and eax, 15
        cmp eax, 8
        jae .r
        mov cl, [rdi + 26]              ; its number for this talk
        mov [wf_bat], cl
        mov [wf_bap], dx
        mov cx, [rdi + 29]              ; how long a quiet session lasts
        mov [wf_bat + 2], cx
        movzx ecx, word [rdi + 31]      ; the first frame's number
        shr ecx, 4
        lea rdi, [wf_bac]
        mov dword [rdi], 0              ; add,
        mov dword [rdi + 4], 1          ; for station 0,
        mov [rdi + 8], eax              ; this kind of traffic,
        mov [rdi + 12], cx              ; from this frame number,
        shr edx, 6                      ; and up to 64 frames in one go
        jz .max
        cmp edx, 64
        jbe .win
.max:   mov edx, 64
.win:   mov [rdi + 14], dx
        mov edx, 0x0516
        mov ecx, 16
        lea rsi, [wf_bac]
        xor r9d, r9d
        call wf_send
        mov eax, 0x00D0
        lea rdi, [wf_frm]
        call wf_hdr
        mov word [rdi], 0x0103          ; block ack, the answer:
        mov al, [wf_bat]
        mov [rdi + 2], al               ; to its talk,
        mov word [rdi + 3], 0           ; yes,
        movzx eax, word [wf_bap]
        and eax, 0x003D                 ; A-MSDUs as it asked, its kind of traffic,
        or eax, 2                       ; answered at once,
        movzx edx, word [wf_bac + 14]
        shl edx, 6
        or eax, edx                     ; this many frames,
        mov [rdi + 5], ax
        mov ax, [wf_bat + 2]
        mov [rdi + 7], ax               ; its time
        lea rsi, [wf_frm]
        mov ecx, 33
        jmp wf_tx
.r:     ret

; wf_txbuf: rdi = where the next frame out is written: after the head and the TX command
; in its buffer. Changes rax.
wf_txbuf:
        mov eax, [wf_txw]
        and eax, WF_TFDS - 1
        shl eax, 11
        lea rdi, [wf_txb + rax + 32]
        ret

; wf_tx: send the frame at rsi (ecx bytes) on the ring for frames out, unencrypted, at
; a fixed rate: 1 Mbps on 2.4 GHz, 6 Mbps on 5 GHz. Changes rax rcx rdx rsi rdi r8.
wf_tx:  call wf_txbuf
        push rcx
        cld
        rep movsb
        pop rcx
        mov edx, 3                      ; the rate below, no encryption
        mov eax, 0x4000                 ; CCK 1 Mbps, on radio A
        cmp byte [wf_apch], 14
        jbe wf_txgo
        mov eax, 0x4100                 ; OFDM 6 Mbps
        ; on into wf_txgo

; wf_txgo: send the frame wf_txbuf's place holds (ecx bytes) at rate eax, with the TX
; command's flags edx (1: this rate, 2: the frame is not to be ciphered). The buffer holds a
; head, the TX command (TX_CMD_API_S_VER_10), then the frame; the card reads it in two
; pieces, as Linux gives it (iwl_txq_gen2_build_tx). Changes rax rcx rdx rsi rdi r8.
wf_txgo:
        mov r8d, [wf_txw]               ; the ring's entry
        and r8d, WF_TFDS - 1
        mov esi, r8d
        shl esi, 11
        lea rdi, [wf_txb + rsi]
        mov [rdi + 20], eax             ; the rate
        mov eax, [wf_txq]               ; TX_CMD, group 0, then the sequence: ring, entry
        shl eax, 8
        or eax, r8d
        shl eax, 16
        mov al, 0x1C
        mov [rdi], eax
        mov [rdi + 4], cx               ; the frame's length
        mov [rdi + 6], dx
        xor eax, eax
        mov [rdi + 8], eax              ; no offloads
        mov [rdi + 12], rax             ; no key numbers
        mov [rdi + 24], rax             ; no time stamp
        mov [wf_txbc + r8 * 2], cx      ; the byte count the card reads first
        add ecx, 32 - 20                ; piece 2: all after the first 20 bytes
        mov rax, rdi
        call phys
        mov edx, r8d
        shl edx, 8
        lea rdi, [wf_txr + rdx]
        mov word [rdi], 2
        mov word [rdi + 2], 20
        mov [rdi + 4], rax
        add rax, 20
        mov [rdi + 12], cx
        mov [rdi + 14], rax
        mov r8d, [wf_txw]               ; the write index the card reads counts on to
        inc r8d                         ; 65536 (iwl_txq_inc_wrap on a BZ), though the
        movzx r8d, r8w                  ; ring has WF_TFDS places. Wrapped at the ring's
        mov [wf_txw], r8d               ; size it told the card of 65408 frames to send,
        mov eax, [wf_txq]               ; and the network sent this card away
        shl eax, 16
        or eax, r8d
        mov [r12 + WF_WRPTR], eax       ; the ring's new write index
        ret

; wf_dgo: send the data frame the data ring's next place holds (ecx bytes, the fill after
; its 26-byte head not counted), as wf_txgo does on the other ring. The TX command names
; no rate and no flags; it tells the firmware of the head's length and the fill (as
; Linux's iwl_mld_fill_tx_cmd does). Changes rax rcx rdx rsi rdi r8.
wf_dgo: mov r8d, [wf_dw]
        and r8d, WF_DTFDS - 1
        mov esi, r8d
        shl esi, 11
        lea rdi, [wf_dtxb + rsi]
        mov eax, [wf_dq]                ; TX_CMD, group 0, then the sequence: ring, entry
        shl eax, 8
        or eax, r8d
        shl eax, 16
        mov al, 0x1C
        mov [rdi], eax
        mov [rdi + 4], cx               ; the frame's length
        mov word [rdi + 6], 0           ; no flags: the firmware's rate, its cipher
        mov dword [rdi + 8], 0x2D00     ; a head of 13 words, then a fill
        xor eax, eax
        mov [rdi + 12], rax
        mov [rdi + 20], eax             ; no rate
        mov [rdi + 24], rax
        mov [wf_dbc + r8 * 2], cx       ; the byte count the card reads first
        add ecx, 32 - 20 + 2            ; piece 2: all after the first 20 bytes
        mov rax, rdi
        call phys
        mov edx, r8d
        shl edx, 8
        lea rdi, [wf_dtr + rdx]
        mov word [rdi], 2
        mov word [rdi + 2], 20
        mov [rdi + 4], rax
        add rax, 20
        mov [rdi + 12], cx
        mov [rdi + 14], rax
        mov r8d, [wf_dw]
        inc r8d
        movzx r8d, r8w
        mov [wf_dw], r8d
        mov eax, [wf_dq]
        shl eax, 16
        or eax, r8d
        mov [r12 + WF_WRPTR], eax       ; the ring's new write index
        ret

; wf_txt: copy the 0-ended text at rsi to rdi. Changes al rsi.
wf_txt: lodsb
        test al, al
        jz .r
        stosb
        jmp wf_txt
.r:     ret

; wf_hex: write the low ecx hex digits of eax at rdi. Changes eax ecx edx.
wf_hex: mov edx, eax
        shl ecx, 2              ; in bits
.d:     sub ecx, 4
        mov eax, edx
        shr eax, cl
        and eax, 15
        mov al, [wf_digits + rax]
        stosb
        test ecx, ecx
        jnz .d
        ret

; wf_dec: write eax in decimal at rdi. Changes eax ecx edx.
wf_dec: mov ecx, 10
        xor edx, edx
        div ecx
        test eax, eax
        jz .d
        push rdx
        call wf_dec
        pop rdx
.d:     lea eax, [rdx + '0']
        stosb
        ret

; wf_say: print wf_line up to rdi, with a newline.
wf_say: mov al, 10
        stosb
        lea rsi, [wf_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

wf_fwname:      db "/lib/firmware/iwlwifi-bz-b0-fm-c0-c101.ucode", 0
wf_fwname_n     equ $ - wf_fwname
; The talk after the PNVM (Linux's iwl_mld_run_fw_init_sequence, the NVM read, then
; iwl_mld_config_fw, a scan and a join): in state n, from 3, the event that moves it on
; (most are the answer to the command before), the command sent then, its bytes' count,
; where the card's address goes in it (0: nowhere), and where the bytes are. Command 0:
; the bytes are a routine to run instead; both 0: the end. Events from 0xF000 up are
; frames from the network (wf_ap).
wf_talk:        dw 0x0CFE, 0x0203, 4, 0 ; PNVM taken: INIT_EXTENDED_CFG
                dq wf_extc
                dw 0x0203, 0x016A, 28, 0        ; PHY_CONFIGURATION_CMD
                dq wf_phyc
                dw 0x0004, 0x0C02, 4, 0 ; INIT_COMPLETE: NVM_GET_INFO
                dq wf_nvmc
                dw 0x0C02, 0x0198, 4, 0 ; TX_ANT_CONFIGURATION_CMD
                dq wf_antc
                dw 0x0198, 0x019B, 8, 0 ; BT_CONFIG
                dq wf_btc
                dw 0x019B, 0x0201, 8, 0 ; SOC_CONFIGURATION_CMD
                dq wf_socc
                dw 0x0201, 0x010C, 12, 0        ; SCAN_CFG_CMD
                dq wf_scfc
                dw 0x010C, 0x0177, 4, 0 ; POWER_TABLE_CMD
                dq wf_powc
                dw 0x0177, 0x01C8, 28, 0        ; MCC_UPDATE_CMD
                dq wf_mccc
                dw 0x01C8, 0x0308, 52, 12       ; MAC_CONFIG_CMD
                dq wf_macc
                dw 0x0308, 0x0309, 208, 16      ; LINK_CONFIG_CMD
                dq wf_linkc
                dw 0x0309, 0x010D, 1940, 626    ; SCAN_REQ_UMAC
                dq wf_scan
                dw 0x000F, 0, 0, 0      ; SCAN_COMPLETE_UMAC: say what it heard; join
                dq wf_found
                dw 0x0108, 0, 0, 0      ; the channel is there: as wide as the network's
                dq wf_wide
                dw 0x0108, 0x0309, 208, 16      ; LINK_CONFIG_CMD: the link's channel, rates
                dq wf_lnkr
                dw 0x0309, 0x0309, 208, 16      ; and the link on
                dq wf_lnka
                dw 0x0309, 0x030A, 104, 0       ; STA_CONFIG_CMD: the network as a station
                dq wf_stax
                dw 0x030A, 0x0517, 36, 0        ; SCD_QUEUE_CONFIG_CMD: a ring for frames out
                dq wf_qcx
                dw 0x0517, 0, 0, 0      ; keep its number; ask for air time
                dq wf_queued
                dw 0x03FB, 0, 0, 0      ; SESSION_PROTECTION_NOTIF: say hello
                dq wf_auth
                dw 0xF0B0, 0, 0, 0      ; the network said yes: ask to join
                dq wf_assoc
                dw 0xF010, 0, 0, 0      ; it took us: tell the firmware
                dq wf_assoced
                dw 0xF088, 0, 0, 0      ; key messages 1 and 3 (wf_eapol stays on
                dq wf_eapol             ; this row until message 3)
                dw 0x0518, 0x0518, 80, 0        ; the pair's key taken: the group's
                dq wf_gtkx
                dw 0x0518, 0x01D2, 60, 0        ; both taken: REPLY_BEACON_FILTERING_CMD
                dq wf_bfc
                dw 0x01D2, 0x01A9, 40, 0        ; taken: MAC_PM_POWER_TABLE
                dq wf_pmc
                dw 0x01A9, 0, 0, 0      ; the radio may sleep between beacons
                dq wf_keyed
%macro WF_LINK 2                ; LINK_CONFIG_CMD changing link 0: what changes, on or off
                dd 2, 0, 0, 0   ; change link 0, on MAC 0, PHY context 0
                times 8 db 0    ; its address
                dd %1, %2, 0
                dd 0x0F, 0x11   ; rates for answers, as Linux's: 1 to 11 Mbps, 6 and 24 Mbps
                dd 0, 0, 0, 2   ; no short preamble, slot or protection; QoS as Linux's
                dw 15, 1023     ; four kinds of traffic: their wait windows, gap and queue
                db 2, 1, 0, 0
                dw 15, 1023
                db 2, 2, 0, 0
                dw 15, 1023
                db 2, 4, 0, 0
                dw 15, 1023
                db 2, 8, 0, 0
                times 44 db 0
                dd 100          ; a beacon each 100 TU
                times 68 db 0
%endmacro
wf_lnkr:        WF_LINK 2, 0
wf_lnka:        WF_LINK 1, 1
wf_protc:       dd 0, 1, 0, 878, 0, 0   ; link 0: add, for a join, 878 TU
wf_rsn:         db 48, 20, 1, 0         ; RSN, version 1
                db 0, 0, 0, 0           ; the cipher for frames to all: the network's
                db 1, 0, 0x00, 0x0F, 0xAC, 4    ; for frames to one: CCMP
                db 1, 0, 0x00, 0x0F, 0xAC, 2    ; keys from a password (PSK)
                db 0, 0
wf_rsn_n        equ $ - wf_rsn
wf_htc:         db 45, 26               ; HT capabilities: LDPC, 40 MHz, short guard,
                dw 0x19EF               ; STBC, A-MSDUs of 7935 bytes
                db 0x17                 ; A-MPDUs of 64 KiB, 4 us apart
                db 0xFF, 0xFF, 0, 0, 0, 0, 0, 0, 0, 0   ; two streams, MCS 0 to 15,
                dw 300                  ; up to 300 Mbps
                db 1, 0, 0, 0
                times 7 db 0
wf_vhtc:        db 191, 12              ; VHT capabilities: MPDUs of 11454 bytes, LDPC,
                db 0xB2, 0x01, 0x80, 0x03       ; short guard at 80 MHz, STBC, long A-MPDUs
                db 0xFA, 0xFF, 0, 0     ; two streams in, MCS 0 to 9,
                db 0xFA, 0xFF, 0, 0     ; and out
wf_wmmc:        db 221, 7, 0x00, 0x50, 0xF2, 2, 0, 1, 0 ; WMM, version 1
wf_extc:        dd 1 << 2       ; the PHY command comes before the init ends (IWL_INIT_PHY)
wf_nvmc:        dd 0
wf_antc:        dd 3            ; send on radios A and B
wf_btc:         dd 1, 0x11      ; Bluetooth shares the air as the firmware decides
wf_socc:        dd 0x0A, 12000  ; built in, low latency; the clock settles in 12 ms
wf_scfc:        dd 0, 3, 3      ; scans send and listen on radios A and B
wf_powc:        dd 1            ; the card may save power
; The two below are the bytes Linux's driver sent to this card with this firmware once the
; keys were in (read from a trace of its commands; the last of each kind).
wf_bfc:         dd 4, 1, 0x41, 0x70     ; the firmware keeps the beacons that say nothing new
                dd 1, 5, 1, 0, 0, 6, 1
                dd 0, 0, 0, 0
wf_pmc:         dd 0            ; MAC 0 may sleep between beacons:
                dw 0x4803, 25   ; power save and power management on; a keep-alive each 25 s
                dd 100000, 100000       ; awake 100 ms after a frame in or out
                dd 50000, 50000
                dd 75, 0, 0, 0
wf_mccc:        dw 'ZZ'         ; the world's rules, until a network says the country
                db 0x10, 0
                times 24 db 0
wf_macc:        dd 0, 1, 5      ; MAC 0: add, a station
                times 8 db 0    ; its address
                dd 0x0C         ; take group frames and beacons
                times 28 db 0
wf_linkc:       dd 1, 0, 0, 0xFF        ; link 0: add, on MAC 0, no channel yet
                times 8 db 0    ; its address
                times 184 db 0
wf_chans:       db 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
                db 36, 40, 44, 48, 52, 56, 60, 64
                db 100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140, 144
                db 149, 153, 157, 161, 165, 169, 173, 177, 0
wf_probe:       db 0x40, 0, 0, 0                ; a probe request
                db -1, -1, -1, -1, -1, -1       ; to everyone
                times 6 db 0                    ; from the card
                db -1, -1, -1, -1, -1, -1       ; any network
                dw 0
                db 0, 0                         ; any name
                db 1, 8, 0x02, 0x04, 0x0B, 0x16, 0x0C, 0x12, 0x18, 0x24 ; 2.4 GHz rates
                db 50, 4, 0x30, 0x48, 0x60, 0x6C
                db 3, 1, 0                      ; the channel, set by the card
                db 1, 8, 0x0C, 0x12, 0x18, 0x24, 0x30, 0x48, 0x60, 0x6C ; 5 GHz rates
wf_probe_n      equ $ - wf_probe
wf_nett:        db "wifi: network ", 0
wf_hidden:      db "(hidden)", 0
wf_chs:         db ", channel ", 0
wf_sigs:        db ", signal -", 0
wf_dbm:         db " dBm", 0
wf_scanned:     db "wifi: the scan heard ", 0
wf_netss:       db " networks", 0
wf_nojoin:      db "wifi: the scan did not hear the network /etc/wifi names", 0
wf_joins:       db "wifi: joining ", 0
wf_hts:         db ", HT ", 0
wf_vhts:        db ", VHT ", 0
wf_mhz:         db " MHz", 0
wf_open:        db ", open", 0
wf_wpa2:        db ", WPA2", 0
wf_wpa3:        db ", WPA3 only", 0
wf_wpax:        db ", an unknown key kind", 0
wf_noair:       db "wifi: the card got no air time for the join; status ", 0
wf_refused:     db "wifi: the network said no; status ", 0
wf_away:        db "wifi: the network sent this card away; reason ", 0
wf_unsent:      db "wifi: a frame to the network did not go out; status ", 0
wf_odds:        db "wifi: bytes that are no packet were left unread in a buffer, from byte ", 0
wf_fasts:       db "wifi: the firmware picks each frame's rate from here on; data frames go on ring ", 0
wf_slow:        db "wifi: 16 frames in a row were lost at the firmware's rates; the fixed rate from here on", 0
wf_joined:      db "wifi: joined, as station ", 0
wf_badpw:       db "wifi: the network sent this card away, as the key messages did not match: "
                db "is the password right? Reason ", 0
wf_nopw:        db "wifi: /etc/wifi gives no password for it (a line password=..., 8 to 63 bytes)", 0
wf_cant:        db "wifi: this brick joins open and WPA2 networks only", 0
wf_badmic:      db "wifi: the network's third key message failed its check (MIC)", 0
wf_badkey:      db "wifi: the group key in the network's third key message did not unwrap", 0
wf_keys:        db "wifi: connected; the card has the WPA2 keys", 10
                db "wifi: the radio sleeps between beacons", 0
wf_newkey:      db "wifi: the network gave a new group key", 0
%ifdef TEST
wf_sumok:       db "wifi: the WPA2 sums are right", 0
wf_sumbad:      db "wifi: the WPA2 sums are WRONG", 0
%endif
wf_digits:      db "0123456789abcdef"
wf_ivars:       db 0x10, 0x11, 0x13, 0x15, 0x20, 0x21, 0x22, 0x23, 0x25, 0x26, 0x27, 0x28
                db 0x3A, 0x3B, 0x3D, 0x3E
wf_ivars_n      equ $ - wf_ivars
wf_nofw:        db "wifi: no firmware on the boot disk, so the card sleeps", 0
wf_badfw:       db "wifi: the firmware file is not one this brick knows", 0
wf_noans:       db "wifi: the card does not answer", 0
wf_started:     db "wifi: the card starts its firmware", 0
wf_rfkill:      db "wifi: the card starts its firmware; the radio switch is off", 0
wf_alive:       db "wifi: the firmware is alive, version ", 0
wf_kinds:       db ", kind ", 0
wf_set:         db "wifi: the firmware is set up; the card's address is ", 0
wf_wakes: db "wifi: the card wakes this brick when frames come in", 0
wf_sleeps:      db "wifi: the card sleeps until this brick can use it", 0
wf_quiet:       db "wifi: no word from the firmware; int ", 0
wf_error:       db "wifi: the card stopped with an error; int ", 0
wf_gpis:        db ", gp ", 0
wf_revs:        db "; revision ", 0
wf_imls:        db ", iml ", 0
wf_boots:       db ", boot ", 0
wf_steps:       db ", step ", 0
wf_roms:        db ", rom ", 0
wf_datas:       db ", data ", 0
wf_uerrs:       db "wifi: umac error table:", 0
wf_lerrs:       db "wifi: lmac error table:", 0
%include "bricks/wpa.asm"

section .bss
                alignb 4096
wf_pdpt:        resq 512        ; the page table that shows the card's registers
wf_ctxt:        resb 4096       ; the context info: where everything below is
wf_scr:         resb 4096       ; the scratch page: settings, and the firmware's parts
wf_info:        resb 4096       ; the card's own notes
wf_free:        resb WF_RBN * 16        ; buffers in the card may fill: number, address
wf_used:        resb WF_RBN * 4         ; buffers it filled: number, flags
wf_stts:        resb 64                 ; how many it filled (16 bits, wrapping)
                alignb 4096
wf_tfd:         resb WF_TFDS * 256      ; the command ring
wf_txr:         resb WF_TFDS * 256      ; the ring for frames out
wf_txbc:        resb 4096               ; and their byte counts
wf_dtr:         resb WF_DTFDS * 256     ; the ring for data frames,
wf_dbc:         resb 4096               ; their byte counts,
wf_txb:         resb WF_TFDS * 2048     ; and their buffers
wf_dtxb:        resb WF_DTFDS * 2048    ; and their buffers
wf_eth:         resb WF_ETHS * 2048     ; frames in, as the linux brick reads them
wf_iml:         resb WF_IMLMAX          ; the image loader
wf_rb:          resb WF_RBS * 4096      ; the buffers in
wf_fw:          resb WF_FWMAX           ; the firmware's parts
wf_pnv:         resb WF_PNVMAX          ; the PNVM's pieces
wf_cmd:         resb WF_CMDS * 2048     ; the commands
wf_scan:        resb 1940               ; the scan request
wf_bss:         resb WF_NETS * 6        ; the networks heard, by BSSID
wf_nets:        resd 1                  ; and how many
wf_mac:         resb 8                  ; the card's address
wf_cfg:         resb WF_CFGMAX          ; /etc/wifi, until the scan is over,
wf_cfgn:        resd 1                  ; and its length, 0 if none
wf_pwt:         resq 1                  ; where the line of a name found in it ends,
wf_pwp:         resq 1                  ; and that of the network picked
wf_idle:        resb 1                  ; 1: the card sleeps until NETS comes
wf_ssid:        resb 32                 ; the network picked
wf_ssidn:       resd 1                  ; and its name's length
wf_bssid:       resb 8                  ; the one the scan picked: its address (BSSID),
wf_apsc:        resd 1                  ; its score (0: none picked),
wf_apch:        resb 1                  ; channel,
wf_apsig:       resb 1                  ; signal (-dBm),
wf_apht:        resb 1                  ; whether it has HT,
wf_apvht:       resb 1                  ; and VHT,
wf_apw:         resb 1                  ; how wide its channel is (0, 1, 2: 20, 40, 80 MHz),
wf_appos:       resb 1                  ; where this card's 20 MHz lies in that,
wf_aprsn:       resb 1                  ; whether it has an RSN element,
wf_aphtc:       resw 1                  ; what it can take: its HT word,
wf_aphtm:       resw 1                  ; its HT rates for one stream and for two,
wf_apvhtm:      resw 1                  ; its VHT rates, two bits a stream,
wf_apvhtc:      resd 1                  ; and its VHT word,
wf_apakm:       resb 1                  ; the key kind it takes,
wf_apcap:       resw 1                  ; capability,
wf_apgc:        resd 1                  ; cipher for frames to all,
wf_aprt:        resb 12                 ; rates element,
wf_aprtn:       resd 1
wf_apxr:        resb 36                 ; and extended rates element
wf_apxrn:       resd 1
wf_phyx:        resb 32                 ; the join's commands: PHY_CONTEXT_CMD,
wf_stax:        resb 104                ; STA_CONFIG_CMD,
wf_qcx:         resb 36                 ; SCD_QUEUE_CONFIG_CMD,
wf_maca:        resb 52                 ; MAC_CONFIG_CMD once joined
wf_frm:         resb 256                ; a frame to the network
wf_txq:         resd 1                  ; the ring for frames out: its number,
wf_txw:         resd 1                  ; its write index (the entry is its low bits),
wf_txrd:        resd 1                  ; the first entry the card has not answered for,
wf_txd:         resb WF_TFDS            ; and which entries hold a frame of linux's
wf_dq:          resd 1                  ; the same for the ring for data frames,
wf_dw:          resd 1
wf_drd:         resd 1
wf_dbad:        resd 1                  ; how many of its frames in a row were lost,
wf_dtxd:        resb WF_DTFDS
wf_oddsaid:     resb 1                  ; 1 once wf_odds was said since the card started
wf_dok:         resb 1                  ; and 1 once the firmware said the ring is there
wf_tlcx:        resb 40                 ; TLC_MNG_CONFIG_CMD,
wf_dqcx:        resb 36                 ; and the data ring's SCD_QUEUE_CONFIG_CMD
wf_pn:          resq 8                  ; the last packet number heard, per kind of traffic,
wf_gpn:         resq 1                  ; and in frames to all
wf_pnw:         resq 9                  ; per wf_pn and wf_gpn: which of the last 64 numbers came
wf_bac:         resb 16                 ; the command that starts a session of bursts in
wf_bat:         resb 4                  ; the network's ask: its talk's number, and its time
wf_bap:         resw 1                  ; and what it asked for
wf_ethw:        resd 1                  ; the next place in wf_eth
wf_m1:          resb 1                  ; 1: a message 1 came in this join
                alignb 4
wf_lent:        resd 1                  ; frames lent and not yet read
wf_isup:        resb 1                  ; 1: this brick told linux it has a card
wf_seq:         resd 1                  ; the next frame's sequence number, times 16
wf_aid:         resd 1                  ; the station number the network gave
wf_pmk:         resb 40                 ; the PMK, from the password and the name
wf_pmkok:       resb 1                  ; 1: /etc/wifi gave a password
wf_snon:        resb 32                 ; our nonce for the key messages,
wf_anon:        resb 32                 ; the network's,
wf_rc:          resq 1                  ; and its counter, as it sent it
wf_ptk:         resb 60                 ; the PTK: KCK, KEK and TK, 16 bytes each
wf_kck:         resb 40                 ; an HMAC set up for the KCK
wf_dig:         resb 20                 ; a MIC, worked out,
wf_mic:         resb 16                 ; and as the network sent it
wf_rsnx:        resb 24                 ; the RSN element message 2 carries
wf_kd:          resb 256                ; message 3's key data, unwrapped
wf_ptkx:        resb 80                 ; SEC_KEY_CMD for the pair's key,
wf_gtkx:        resb 80                 ; and for the group's
                alignb 64       ; the firmware reads the list below itself
wf_pnvd:        resq 64         ; where the PNVM's pieces are, as the firmware reads them
wf_phyc:        resd 7          ; the PHY command: setting, calibration words, 4 filters
wf_sku:         resd 3          ; the card's kind, from the alive message
wf_pnvp:        resq 1          ; the PNVM inside the firmware file, and its length
wf_pnvl:        resd 1
wf_cmdw:        resd 1          ; the next entry on the command ring
wf_regs:        resq 1          ; where the card's registers are
wf_rbp:         resq 1          ; where the buffers in are, physical
wf_fn:          resd 1          ; the card's function * 256, as pci takes it
wf_slot:        resd 1          ; and its slot on bus 0
wf_imln:        resd 1          ; the image loader's length
wf_rev:         resd 1          ; the chip's revision, with its step
wf_uerr:        resd 1          ; the UMAC's error table, in the card's memory
wf_lerr:        resd 1          ; the LMAC's
wf_left:        resd 1          ; TICKs left to wait for the firmware
wf_rxr:         resd 1          ; the next filled buffer to read
wf_rxw:         resd 1          ; the next entry to give a buffer in
wf_state:       resb 1          ; 0 idle, 1 starting, 2 alive soon, from 3 in wf_talk
wf_line:        resb 256        ; a line to print
wf_gap:         resd 1          ; TICKs between tries to get back on a network, 0 once on one
wf_again:       resd 1          ; TICKs until the next try, 0 for none
wf_beat:        resb 1          ; counts the quiet TICKs between looks at the card's registers
wf_hot:         resd 1          ; TICKs left of looking every 10 ms after a frame came or went
wf_have:        resb 1          ; 1: there is a card
wf_msion:       resb 1          ; 1: the card interrupts when buffers come in (MSI-X), 2: one came
wf_redo:        resb 1          ; 1: a new /etc/wifi came while busy: stop, then start with it
wf_off:         resb 1          ; 1: switched off by a write of "off" to /dev/wifi
wf_ftry:        resb 1          ; 1: the join under way asked for the fast modes
wf_rxb:         resq 1                  ; the buffer wf_buffer reads
wf_rxo:         resd 1                  ; where its next packet starts
wf_gid:         resb 1          ; the number of the group key in use
wf_ekc:         resb 1          ; 1: wf_eapo's next key message goes out ciphered
wf_rxsig:       resb 1          ; the network's signal (-dBm) in the last frame from it
section .text
