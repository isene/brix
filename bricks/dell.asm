; dell: what only a Dell laptop has: the battery, the lid and the backlight under it. Their
; numbers are in the embedded controller, the small chip that also runs the keyboard and
; the fans. This brick alone talks to it. It looks at the lid once a second, and reads the
; battery when the linux brick asks with LOOK; BATTERY is the answer. Once it has found
; its battery at START it says BATTERY too, so linux knows there is one. On another
; machine it stays still and says nothing: another make of laptop gets a brick of its own
; beside this one, with the same messages. The two brightness keys come through the
; firmware and the controller too, and go on as SCAN, like the keyboard's own keys.

DL_ACPI equ 1                   ; 0: never call the firmware; the brightness keys do nothing

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
dell_hears equ bit(START) | bit(TICK) | bit(LOOK) | bit(KEY)
%else
dell_hears equ bit(START) | bit(TICK) | bit(LOOK) | bit(LIGHT)
%endif
dell_sends equ bit(BATTERY) | bit(TEXT) | bit(SCAN)
dell_lines equ 0
dell:   mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh: Ctrl-V gives this brick a controller made
        jne .real               ; of a table, and Ctrl-V again breaks the brick
        cmp dword [rdi + 4], 0x16
        jne .r
        cmp byte [dl_bat], 0
        je .fake
        ud2
.fake:  mov byte [dl_bat], 1
        mov byte [dl_fkeys], 2
        lea rsi, [dl_batis]
        mov edx, dl_batis_len
        call print
        jmp dl_look
.real:
%endif
        cmp eax, TICK
        je dl_tick
        cmp eax, LOOK
        je dl_look
        cmp eax, LIGHT
        je dl_row
        cmp eax, START
        jne .r
        call dl_find
        call dl_acpi
        jmp dl_look             ; says nothing if there is none
.r:     ret

; dl_tick: the lid, looked at once a second on a TICK that comes anyway, so it costs no
; wake-up of its own: one read of the controller a second. And ten times a second one read
; of a port, for the controller's events (dl_event). The time since the last look
; counts without a sign, so a timer brick that starts again at 0 makes a look due.
dl_tick:
        cmp byte [dl_bat], 0
        je .r
        mov rax, [rdi + 8]
%if DL_ACPI
        mov rcx, rax
        sub rcx, [dl_asked]
        cmp rcx, 100
        jb .lid
        mov [dl_asked], rax
        push rax
        call dl_event
        pop rax
.lid:
%endif
        mov rcx, rax
        sub rcx, [dl_last]
        cmp rcx, 1000
        jb .r
        mov [dl_last], rax
        jmp dl_lid
.r:     ret

; dl_row: the screen was dimmed (LIGHT with n = 3, a = 1) or is lit again (a = 0). The
; controller hears what Dell's own ACPI code (PEPD's _DSM) writes to its byte 0xB9 then:
; 3, the screen is off, and 7, standby starts; or 8, standby ends, and 4, the screen is on.
; On 7 the touch row above the keys goes dark; 3 alone does not do it (tried 2026-12-27).
; Byte 0xB8 = 1 says first that the system knows such standby.
dl_row: cmp dword [rdi + 4], 3
        jne .no
        cmp byte [dl_bat], 0
        je .no
        push rbx
        push qword [rdi + 8]
        mov bx, 0x01B8
        call dl_ecwr
        pop rax
        mov bx, 0x03B9
        test eax, eax
        jnz .two
        mov bh, 8
.two:   push rbx
        call dl_ecwr
        pop rbx
        xor bh, 4               ; 3 becomes 7
        cmp bh, 7
        je .last
        mov bh, 4               ; and after 8 comes 4
.last:  call dl_ecwr
        pop rbx
.no:    ret

; dl_look: read the battery and say it, with BATTERY. The controller's event words are
; read first. No answer from the controller: nothing is said, and linux keeps the last
; numbers.
dl_look:
        cmp byte [dl_bat], 0
        je .no
        push rbx
        push r12
        push r13
        call dl_events
        call dl_sel
        jc .r
        lea r13, [.which]
        xor r12d, r12d
.w:     movzx ebx, byte [r13]
        test ebx, ebx
        jz .fl
        call dl_ecrw
        jc .r
        shl r12, 16
        or r12, rax
        inc r13
        jmp .w
.fl:    mov bl, 0x10            ; bit 0: it loses charge, bit 1: it gains
        call dl_ecrd
        jc .r
        and eax, 3
        lea r13d, [rax * 4 + 1]
        mov bl, 6               ; bit 0: a charger is in
        call dl_ecrd
        jc .r
        and eax, 1
        lea esi, [r13 + rax * 2]
        mov edi, BATTERY
        mov rdx, r12
        xor ecx, ecx
        mov r8d, [current]
        call send
.r:     pop r13
        pop r12
        pop rbx
.no:    ret
.which: db 0x14, 0x12, 0x1E, 0x16, 0    ; mV, mA (with a sign), mAh when full, mAh now

; The controller is asked a byte at a time through two ports, with the steps of the ACPI
; standard: wait until it is free, send 0x80 (read) or 0x81 (write), the byte's number,
; and the byte. The numbers here are the ones Dell's firmware reads in its own battery
; methods (_BST and _BIF).
DL_SC   equ 0x934               ; the controller's status and command port on a Dell
DL_D    equ 0x930               ; and its data port
; dl_free: wait until the controller has taken the last byte. Carry if it never does.
dl_free:
        mov ecx, 20000
        mov edx, DL_SC
.w:     in al, dx
        test al, 2
        jz .r
        dec ecx
        jnz .w
        stc
.r:     ret
; dl_ecrd: al = the controller's byte number bl; carry if it does not answer.
dl_ecrd:
%ifdef TEST
        movzx eax, bl
        lea rdx, [.fake]
        mov al, [rdx + rax]
        cmp bl, 7               ; an event is read once
        jne .notev
        xchg al, [dl_fev]
.notev: cmp bl, 0x16            ; and 1% more charge at each look
        jne .ok
        inc byte [dl_fakes]
        add al, [dl_fakes]
.ok:    clc
        ret
.fake:  db 0x10, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0
        db 2, 0, 0x18, 0xFC, 0xE0, 0x2E, 74, 0, 0, 0, 0, 0, 0, 0, 100, 0
%else
        call dl_free
        jc .r
        mov al, 0x80
        out dx, al
        call dl_free
        jc .r
        mov al, bl
        mov edx, DL_D
        out dx, al
        jmp dl_ecgot
.r:     ret
; dl_ecgot: al = the byte the controller answers with; carry if none.
dl_ecgot:
        mov ecx, 20000
        mov edx, DL_SC
.w:     in al, dx
        test al, 1
        jnz .got
        dec ecx
        jnz .w
        stc
        ret
.got:   mov edx, DL_D
        in al, dx
        clc
        ret
%endif
; dl_ecrw: eax = the 16 bits at byte numbers bl and bl + 1; carry if no answer.
dl_ecrw:
        call dl_ecrd
        jc .r
        movzx r8d, al
        inc bl
        call dl_ecrd
        jc .r
        movzx eax, al
        shl eax, 8
        or eax, r8d
.r:     ret
; dl_sel: tell the controller that the next reads are about the first battery
; (byte 3 = 1), as the firmware does before each of its own. Carry if no answer.
dl_sel: mov bx, 0x0103
; dl_ecwr: write bh to the controller's byte number bl. Carry if no answer.
dl_ecwr:
%ifdef TEST
        clc
        ret
%endif
        call dl_free
        jc .r
        mov al, 0x81
        out dx, al
        call dl_free
        jc .r
        mov al, bl
        mov edx, DL_D
        out dx, al
        call dl_free
        jc .r
        mov al, bh
        mov edx, DL_D
        out dx, al
        call dl_free
.r:     ret

; dl_events: read the controller's event words as an ACPI system does (bytes 0x07-0x08
; and 0x0B-0x0C; reading clears them). On the Dell events waited unread for ever, and the
; touch key row went dim two minutes after the start. Bit 7 of byte 0x07 says that the
; firmware has something to tell: dl_keys asks it. The rest is not used.
dl_events:
        push rbx
        mov bl, 0x0B
        call dl_ecrw
        jc .r
        mov bl, 0x07
        call dl_ecrw
        jc .r
        test al, 0x80
        jz .r
        call dl_keys
.r:     pop rbx
        ret

; dl_event: does an event wait? Bit 5 of the controller's status says so once the firmware
; runs in ACPI mode. The controller is then asked which; 0x66 is the only one a Dell has,
; and it means: read the event words.
dl_event:
%ifdef TEST
        cmp byte [dl_fkeys], 0  ; two events wait in the made-up controller
        je .r
        dec byte [dl_fkeys]
        mov byte [dl_fev], 0x80
        jmp dl_events
%else
        mov edx, DL_SC
        in al, dx
        test al, 0x20
        jz .r
        test al, 1              ; a byte nobody read: not the moment
        jnz .r
        call dl_free
        jc .r
        mov al, 0x84            ; which event?
        out dx, al
        call dl_ecgot
        jc .r
        cmp al, 0x66
        je dl_events
%endif
.r:     ret

; dl_keys: ask the firmware what happened, as Dell's own ACPI code does (SMIE and SMEE in
; its DSDT): function 0x10 says in bit 2 that a key was pressed, and function 0x11 which:
; bit 2 is brighter, bit 1 is darker. The key goes on as the codes linux knows it by.
dl_keys:
        push rbx
        mov edi, 0x10
        xor esi, esi
        call dl_smi
        test al, 4
        jz .r
        mov edi, 0x11
        xor esi, esi
        call dl_smi
        mov ebx, eax
        test bl, 4
        jz .dn
        mov esi, 0x06
        call .press
.dn:    test bl, 2
        jz .r
        mov esi, 0x05
        call .press
.r:     pop rbx
        ret
.press: push rbx
        mov ebx, esi            ; down: E0 and the code, up: E0 and the code + 0x80
        call .code
        or ebx, 0x80
        call .code
        pop rbx
        ret
.code:  mov esi, 0xE0
        mov edi, SCAN
        call send
        mov esi, ebx
        mov edi, SCAN
        jmp send

; dl_smi: call Dell's firmware: function edi with the number esi; eax = its answer, 0 if
; there is no way to call it. The two go into a small piece of memory the firmware keeps
; for this, and a write to port 0xB2 stops all the cores while it works.
dl_smi:
%ifdef TEST
        mov eax, 4              ; 0x10: a key; 0x11: brighter first, then darker
        cmp edi, 0x11
        jne .r
        movzx ecx, byte [dl_fkeys]
        xor ecx, 1
        shr eax, cl
%else
        xor eax, eax
        mov rcx, [dl_smba]
        test rcx, rcx
        jz .r
        mov [rcx], edi
        mov [rcx + 4], esi
        mov al, 0xE0
        out 0xB2, al
        mov eax, [rcx + 4]
%endif
.r:     ret

; dl_acpi: switch the firmware to ACPI mode, as Linux does at its start; before that it
; keeps the brightness keys to itself. The fixed table names the port and the byte that
; ask for it, and bit 0 of its PM1a control port says that it is on. Then the controller
; and the firmware hear that a system of today's type runs (the numbers Dell's code gives
; for Windows 11, which Linux passes for). Each step that fails ends it, and is said.
dl_acpi:
%if DL_ACPI
        cmp byte [dl_bat], 0
        je .no
        push rbx
        mov rsi, [dl_dsdt]      ; Name (SMBA, number): where the firmware wants its calls
        mov ecx, [rsi + 4]
        sub ecx, 10
        jbe .fail
        lea r8, [rsi + rcx]
.s:     cmp dword [rsi + 1], 'SMBA'
        jne .next
        cmp byte [rsi], 0x08
        jne .next
        cmp byte [rsi + 5], 0x0C
        je .found
.next:  inc rsi
        cmp rsi, r8
        jb .s
        jmp .fail
.found: mov ebx, [rsi + 6]
        test ebx, ebx
        jz .fail
        mov rdi, [dl_fadt]
        mov r8d, [rdi + 64]
        test r8d, r8d
        jz .fail
        mov edx, r8d
        in ax, dx
        test al, 1
        jnz .on
        mov edx, [rdi + 48]
        test edx, edx
        jz .fail
        mov al, [rdi + 52]
        test al, al
        jz .fail
        out dx, al
        mov edx, r8d
        mov ecx, 300000         ; a third of a second at most
.w:     in ax, dx
        test al, 1
        jnz .on
        dec ecx
        jnz .w
        jmp .fail
.on:    mov rax, PHYS
        add rax, rbx
        mov [dl_smba], rax
        mov bx, 0x0105          ; the controller: ACPI is on,
        call dl_ecwr
        jc .fail
        mov bx, 0x8001          ; and for whom
        call dl_ecwr
        jc .fail
        mov bx, 0x0816
        call dl_ecwr
        jc .fail
        mov edi, 0x06           ; the same to the firmware
        mov esi, 0x80
        call dl_smi
        mov edi, 0x2E
        mov esi, 8
        call dl_smi
        lea rsi, [dl_kon]
        mov edx, dl_kon_len
        jmp .say
.fail:  mov qword [dl_smba], 0
        lea rsi, [dl_koff]
        mov edx, dl_koff_len
.say:   call print
        pop rbx
.no:
%endif
        ret
dl_kon:         db "dell: the firmware passes the brightness keys on", 10
dl_kon_len      equ $ - dl_kon
dl_koff:        db "dell: no ACPI mode, so the brightness keys do nothing", 10
dl_koff_len     equ $ - dl_koff

; dl_find: dl_bat = 1 if this is a Dell whose controller answers with a battery
; that makes sense: a full charge above 0, and no more charge than that in it now.
dl_find:
        push rbx
        mov rax, PHYS           ; the firmware's DSDT table names its maker
        mov rsi, [acpi_rsdp]
        test rsi, rsi
        jz .no
        mov rsi, [rsi + rax + 24]       ; the XSDT lists the tables
        test rsi, rsi
        jz .no
        add rsi, rax
        mov ecx, [rsi + 4]
        sub ecx, 36
        jbe .no
        shr ecx, 3
        jz .no
        add rsi, 36
.t:     mov rdi, [rsi]
        add rdi, rax
        cmp dword [rdi], 'FACP'
        je .f
        add rsi, 8
        dec ecx
        jnz .t
        jmp .no
.f:     mov esi, [rdi + 40]     ; the DSDT, or its 64-bit address if there is one
        cmp dword [rdi + 4], 148
        jb .d
        mov rdx, [rdi + 140]
        test rdx, rdx
        cmovnz rsi, rdx
.d:     test rsi, rsi
        jz .no
        add rsi, rax
        cmp dword [rsi], 'DSDT'
        jne .no
        cmp dword [rsi + 10], 'DELL'
        jne .no
        mov [dl_fadt], rdi
        mov [dl_dsdt], rsi
        mov edx, DL_SC
        in al, dx
        cmp al, 0xFF            ; no chip at the port
        je .no
        test al, 1              ; a byte nobody read: take it away
        jz .sel
        mov edx, DL_D
        in al, dx
.sel:   call dl_sel
        jc .no
        mov bl, 0x1E            ; the charge when full
        call dl_ecrw
        jc .no
        test eax, eax
        jz .no
        cmp eax, 0xFFFF
        je .no
        mov r9d, eax
        mov bl, 0x16            ; the charge now
        call dl_ecrw
        jc .no
        cmp eax, r9d
        ja .no
        mov byte [dl_bat], 1
        lea rsi, [dl_batis]
        mov edx, dl_batis_len
        call print
.no:    pop rbx
        ret
dl_batis:       db "dell: the battery can be read", 10
dl_batis_len    equ $ - dl_batis

; dl_lid: a closed lid makes the screen dark and nothing more; Brix OS never suspends. Bit
; 4 of the controller's byte 0 is 1 while the lid is open (Dell's _LID). When it closes,
; the backlight's level is kept and set to 0; when it opens, the level comes back. The
; backlight is register 0xC8258 of an Intel screen chip at 00:02.0, and 0xC8254 is its
; full level; with another chip there, nothing is done. A brick started again while the
; lid is closed finds the level 0 and no memory of the old one: then half of full comes
; back.
DL_BLMAX equ 0xC8254
DL_BLNOW equ 0xC8258
dl_lid: push rbx
        xor ebx, ebx
        call dl_ecrd
        jc .r
        not al
        shr al, 4
        and al, 1               ; 1 = closed
        mov cl, [dl_seen]       ; the first look since START?
        mov byte [dl_seen], 1
        cmp al, [dl_shut]
        je .r
        movzx ebx, al
        mov bh, cl
        mov eax, 0x80001000     ; 00:02.0: whose chip,
        call .cfg
        cmp ax, 0x8086
        jne .r
        mov eax, 0x80001008     ; and is it a screen chip
        call .cfg
        shr eax, 24
        cmp eax, 3
        jne .r
        mov eax, 0x80001014     ; where its registers are
        call .cfg
        mov ecx, eax
        shl rcx, 32
        mov eax, 0x80001010
        call .cfg
        and eax, -16
        or rax, rcx
        jz .r
        add rax, DL_BLNOW
        call dl_map
        lea rsi, [dl_up]
        mov edx, dl_up_len
        test bl, bl
        jz .open
        lea rsi, [dl_dn]
        mov edx, dl_dn_len
        mov ecx, [rax]          ; the level now is kept, 0 too: a screen that was
        test ecx, ecx           ; dark stays dark when the lid opens
        jnz .keep
        test bh, bh
        jnz .keep
        mov ecx, [rax + DL_BLMAX - DL_BLNOW]
        shr ecx, 1
.keep:  mov [dl_level], ecx
        mov dword [rax], 0
        jmp .set
.open:  mov ecx, [dl_level]
        test ecx, ecx
        jz .set
        mov [rax], ecx
.set:   mov [dl_shut], bl
        call print
.r:     pop rbx
        ret
.cfg:   mov edx, 0xCF8          ; eax = the setting at address eax of the PCI space
        out dx, eax
        mov edx, 0xCFC
        in eax, dx
        ret
dl_dn:          db "dell: the lid closed: the screen is dark", 10
dl_dn_len       equ $ - dl_dn
dl_up:          db "dell: the lid opened: the screen is lit", 10
dl_up_len       equ $ - dl_up

; dl_map: rax = a physical address. rax = where to reach it: its GiB shows at DL_IO,
; uncached, until the next call. Changes rcx.
DL_IO   equ 0xFFFF830000000000  ; PML4 slot 262
dl_map: mov rcx, rax
        and rcx, -0x40000000
        or rcx, 0x9B            ; present, writable, uncached, 1 GiB
        mov [dl_pdpt], rcx
        cmp qword [pml4 + 262 * 8], 0
        jne .on
        push rax
        lea rax, [dl_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 262 * 8], rax
        pop rax
.on:    and eax, 0x3FFFFFFF
        mov rcx, DL_IO
        add rax, rcx
        invlpg [rax]
        ret

section .bss
        alignb 4096
dl_pdpt:        resq 512        ; dl_map's window: one entry used
dl_last:        resq 1          ; when the lid was last looked at (ms, the TICK's)
dl_level:       resd 1          ; the backlight's level from before the lid closed
dl_bat:         resb 1          ; a Dell's battery can be read
dl_shut:        resb 1          ; the lid was closed at the last look
dl_seen:        resb 1          ; the lid has been looked at since START
        alignb 8
dl_asked:       resq 1          ; when the controller was last asked for an event
dl_fadt:        resq 1          ; ACPI's fixed table,
dl_dsdt:        resq 1          ; its DSDT,
dl_smba:        resq 1          ; and the memory a call to the firmware goes through
%ifdef TEST
dl_fkeys:       resb 1          ; events that wait in the made-up controller
dl_fev:         resb 1          ; and the one to read now
dl_fakes:       resb 1          ; the looks at the table in place of a controller
%endif
section .text
