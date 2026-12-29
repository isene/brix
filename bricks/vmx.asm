; vmx: the CPU's own way to run a guest machine (Intel VT-x), the ground for a /dev/kvm
; to come. Asleep, with VT-x off, until /dev/vmx is written. Then it switches VT-x on,
; runs a guest of three instructions once, switches VT-x off again and says in the log
; how it went. The guest runs on this brick's own page tables, so it is no wall yet:
; this step only shows that the CPU goes in and comes back.
;
; What the CPU wants, from Intel's manual (volume 3, chapters 24 to 28): a page for
; VMXON and a page for the guest's control block (VMCS), each starting with the CPU's
; revision number; in the VMCS the guest's whole state, the state to come back to, and
; the settings, of which each bit must be as the CPU's own registers 0x481 to 0x490 allow.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
vmx_hears equ bit(GUEST)
vmx_sends equ bit(TEXT)
vmx_lines equ 0
vmx:    cmp dword [rdi], GUEST
        jne .ret
        cmp dword [rdi + 4], 1
        je vx_try
.ret:   ret

VX_MAGIC equ 0x58495242         ; what the guest leaves in ebx: "BRIX"

; VMW field, value: write a field of the VMCS. Changes rax rdx.
%macro VMW 2
        mov rdx, %2
        mov eax, %1
        vmwrite rax, rdx
%endmacro

; vx_try: GUEST, n = 1.
vx_try: push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov eax, 1
        cpuid
        lea rsi, [vx_none]
        mov edx, vx_none_n
        bt ecx, 5
        jnc .say
        mov ecx, 0x3A           ; the firmware's switch: bit 0 locks it, bit 2 allows VT-x
        rdmsr
        test al, 1
        jnz .lock
        or eax, 5               ; not locked (a test machine): allow it, and lock
        wrmsr
        jmp .on
.lock:  lea rsi, [vx_off]
        mov edx, vx_off_n
        test al, 4
        jz .say
.on:    pushfq
        cli
        mov rax, cr0
        mov [vx_cr0], rax
        or eax, 0x20            ; NE: VT-x wants the CPU's own way to report a number fault
        mov cr0, rax
        mov rax, cr4
        mov [vx_cr4], rax
        or eax, 0x2000          ; VMXE
        mov cr4, rax
        mov ecx, 0x480
        rdmsr
        and eax, 0x7FFFFFFF     ; the revision number both pages start with
        mov [vx_onp], eax
        mov [vx_csp], eax
        bt edx, 23              ; bit 55: the registers 0x48D to 0x490 say what may be 0
        setc byte [vx_true]
        lea rax, [vx_onp]
        call phys
        mov [vx_pa], rax
        vmxon [vx_pa]
        jbe .noon
        lea rax, [vx_csp]
        call phys
        mov [vx_pa], rax
        vmclear [vx_pa]
        jbe .nocs
        vmptrld [vx_pa]
        jbe .nocs

        ; the settings: only what the CPU demands, and that an interrupt for us ends the guest
        mov eax, 0x9            ; an interrupt or an NMI ends the guest
        mov ecx, 0x481
        call vx_ctl
        VMW 0x4000, rax
        xor eax, eax
        mov ecx, 0x482
        call vx_ctl
        VMW 0x4002, rax
        mov eax, 1 << 9         ; come back in 64-bit mode
        mov ecx, 0x483
        call vx_ctl
        VMW 0x400C, rax
        mov eax, 1 << 9         ; the guest runs in 64-bit mode
        mov ecx, 0x484
        call vx_ctl
        VMW 0x4012, rax
        VMW 0x4004, 0xFFFFFFFF  ; any fault in the guest ends it
        VMW 0x2800, -1          ; no second VMCS behind this one
        lea rbx, [vx_zero]      ; the fields that are 0
.z:     movzx eax, word [rbx]
        test eax, eax
        jz .zd
        xor edx, edx
        vmwrite rax, rdx
        add rbx, 2
        jmp .z
.zd:    lea rbx, [vx_unused]    ; the segments the guest does not use
.u:     movzx eax, word [rbx]
        test eax, eax
        jz .ud
        mov edx, 0x10000
        vmwrite rax, rdx
        add rbx, 2
        jmp .u
.ud:
        ; where we are: the tables and the task register, read from the CPU
        sgdt [vx_gdtr]
        sidt [vx_idtr]
        xor eax, eax
        str ax
        mov r12d, eax           ; the task register's selector
        mov r13, [vx_gdtr + 2]  ; where the segment table is
        and eax, 0xFFF8
        lea rsi, [r13 + rax]
        movzx eax, word [rsi + 2]
        movzx ecx, byte [rsi + 4]
        shl ecx, 16
        or eax, ecx
        movzx ecx, byte [rsi + 7]
        shl ecx, 24
        or eax, ecx
        mov ecx, [rsi + 8]
        shl rcx, 32
        or rax, rcx
        mov r14, rax            ; where the task segment is

        ; the control registers: the guest's, and ours to come back to
        mov rax, cr0
        mov rbx, rax
        VMW 0x6800, rbx
        VMW 0x6C00, rbx
        mov rax, cr3
        mov rbx, rax
        VMW 0x6802, rbx
        VMW 0x6C02, rbx
        mov rax, cr4
        mov rbx, rax
        VMW 0x6804, rbx
        VMW 0x6C04, rbx
        ; the guest: our own code segment, a stack of its own, and the stub
        VMW 0x681A, 0x400       ; DR7 as after a reset
        lea rbx, [vx_gtop]
        VMW 0x681C, rbx
        lea rbx, [vx_stub]
        VMW 0x681E, rbx
        VMW 0x6820, 2           ; flags: interrupts off
        xor ebx, ebx
        mov bx, cs
        VMW 0x802, rbx
        VMW 0xC02, rbx
        VMW 0x4802, 0xFFFFFFFF
        VMW 0x4816, 0xA09B      ; 64-bit code, there, read before
        xor ebx, ebx
        mov bx, ss
        and ebx, 0xFFF8
        VMW 0x804, rbx
        VMW 0xC04, rbx
        VMW 0x4804, 0xFFFFFFFF
        mov ecx, 0x10000        ; ring 0 in 64-bit mode may have no stack segment
        test ebx, ebx
        jz .ss
        mov ecx, 0xC093
.ss:    VMW 0x4818, rcx
        VMW 0x80E, r12
        VMW 0xC0C, r12
        VMW 0x480E, 0x67
        VMW 0x4822, 0x8B        ; a 64-bit task segment in use
        VMW 0x6814, r14
        VMW 0x6C0A, r14
        VMW 0x6816, r13
        VMW 0x6C0C, r13
        movzx ebx, word [vx_gdtr]
        VMW 0x4810, rbx
        mov rbx, [vx_idtr + 2]
        VMW 0x6818, rbx
        VMW 0x6C0E, rbx
        movzx ebx, word [vx_idtr]
        VMW 0x4812, rbx
        ; ours to come back to: the data segments (as selectors of ring 0), FS and GS
        ; as they lie, and where a SYSENTER would go
        xor ebx, ebx
        mov bx, es
        mov [vx_seg], bx
        and ebx, 0xFFF8
        VMW 0xC00, rbx
        mov bx, ds
        mov [vx_seg + 2], bx
        and ebx, 0xFFF8
        VMW 0xC06, rbx
        mov bx, fs
        mov [vx_seg + 4], bx
        and ebx, 0xFFF8
        VMW 0xC08, rbx
        mov bx, gs
        mov [vx_seg + 6], bx
        and ebx, 0xFFF8
        VMW 0xC0A, rbx
        mov ecx, 0xC0000100
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov [vx_fsb], rax
        mov rbx, rax
        VMW 0x6C06, rbx
        mov ecx, 0xC0000101
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov [vx_gsb], rax
        mov rbx, rax
        VMW 0x6C08, rbx
        mov ecx, 0x174
        rdmsr
        mov ebx, eax
        VMW 0x4C00, rbx
        mov ecx, 0x175
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov rbx, rax
        VMW 0x6C10, rbx
        mov ecx, 0x176
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov rbx, rax
        VMW 0x6C12, rbx
        lea rbx, [.back]
        VMW 0x6C16, rbx
        VMW 0x6C14, rsp
        mov dword [vx_goes], 0
        xor ebx, ebx
        vmlaunch
        jmp .nogo               ; here only when the CPU refused

        ; back from the guest: the stack is ours again, the other registers are the guest's
.back:  mov r12d, ebx           ; what the guest left
        mov eax, 0x4402
        vmread rdx, rax         ; why it ended
        mov r13d, edx
        lgdt [vx_gdtr]          ; the CPU set both tables' lengths to 64 KiB
        lidt [vx_idtr]
        cmp r13w, 1             ; an interrupt for us: take it, and go in again
        jne .out
        inc dword [vx_goes]
        cmp dword [vx_goes], 100
        ja .out
        sti
        nop
        nop
        cli
        vmresume
.nogo:  mov eax, 0x4400
        vmread rdx, rax         ; the CPU's reason, a number from 1 to 28
        mov r13d, edx
        call vx_leave
        lea rsi, [vx_nogo]
        mov ecx, vx_nogo_n
        mov eax, r13d
        call vx_line
        jmp .say
.out:   call vx_leave
        lea rsi, [vx_odd]
        mov ecx, vx_odd_n
        cmp r13d, 18            ; VMCALL, which is how the stub ends
        jne .num
        cmp r12d, VX_MAGIC
        jne .num
        lea rsi, [vx_ran]
        mov ecx, vx_ran_n
.num:   mov eax, r13d
        call vx_line
        jmp .say
.nocs:  call vx_leave
        jmp .bad
.noon:  call vx_cr
        popfq
.bad:   lea rsi, [vx_noon]
        mov edx, vx_noon_n
.say:   call print
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; vx_leave: VT-x off, and the CPU as it was before vx_try. Called with the flags vx_try
; pushed right above the return address; it takes them off.
vx_leave:
        vmxoff
        call vx_cr
        mov ax, [vx_seg]        ; a data segment whose selector asked for ring 3 came back
        mov bx, es              ; as one of ring 0: put it back as it was
        cmp ax, bx
        je .ds
        mov es, ax
.ds:    mov ax, [vx_seg + 2]
        mov bx, ds
        cmp ax, bx
        je .fs
        mov ds, ax
.fs:    mov ax, [vx_seg + 4]
        mov bx, fs
        cmp ax, bx
        je .gs
        mov fs, ax
        mov ecx, 0xC0000100     ; loading FS loses where it points
        mov eax, [vx_fsb]
        mov edx, [vx_fsb + 4]
        wrmsr
.gs:    mov ax, [vx_seg + 6]
        mov bx, gs
        cmp ax, bx
        je .fl
        mov gs, ax
        mov ecx, 0xC0000101
        mov eax, [vx_gsb]
        mov edx, [vx_gsb + 4]
        wrmsr
.fl:    pop rax                 ; our return address
        popfq                   ; interrupts as they were
        jmp rax

; vx_cr: the control registers as they were.
vx_cr:  mov rax, [vx_cr4]
        mov cr4, rax
        mov rax, [vx_cr0]
        mov cr0, rax
        ret

; vx_ctl: eax = the bits wanted in a settings field, ecx = the register that says what
; the CPU allows (0x481 to 0x484). eax = the field: what must be 1 is, what may not be is not.
vx_ctl: mov r8d, eax
        cmp byte [vx_true], 0
        je .m
        add ecx, 0xC            ; 0x48D to 0x490: the same, with fewer bits that must be 1
.m:     rdmsr
        or eax, r8d
        and eax, edx
        ret

; vx_line: the text at rsi (ecx bytes), then eax as 8 hex digits and a new line, in
; vx_text. rsi = that line, edx = its length.
vx_line:
        push rdi
        lea rdi, [vx_text]
        mov r8d, eax
        mov edx, ecx
        add edx, 9
        rep movsb
        mov ecx, 8
.d:     rol r8d, 4
        mov eax, r8d
        and eax, 15
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 'a' - '0' - 10
.p:     stosb
        dec ecx
        jnz .d
        mov al, 10
        stosb
        lea rsi, [vx_text]
        pop rdi
        ret

; The guest: it leaves a mark and asks to end.
vx_stub:
        mov ebx, VX_MAGIC
        vmcall
        jmp vx_stub

; VMCS fields that are 0: no page-fault filter, no CR3 targets, no MSR lists, nothing
; to bring into the guest, no masks on CR0 and CR4, the clock as it is; the guest not
; held, awake, with no debug fault waiting, no SYSENTER, no debug control; the unused
; segments' selectors, lengths and places, and the code and stack segments' places.
vx_zero:
        dw 0x4006, 0x4008, 0x400A, 0x400E, 0x4010, 0x4014, 0x4016
        dw 0x6000, 0x6002, 0x6004, 0x6006, 0x2010
        dw 0x4824, 0x4826, 0x482A, 0x6822, 0x6824, 0x6826, 0x2802
        dw 0x800, 0x806, 0x808, 0x80A, 0x80C
        dw 0x4800, 0x4806, 0x4808, 0x480A, 0x480C
        dw 0x6806, 0x6808, 0x680A, 0x680C, 0x680E, 0x6810, 0x6812
        dw 0
; and the segments marked as not in use: ES, DS, FS, GS and the LDT
vx_unused:
        dw 0x4814, 0x481A, 0x481C, 0x481E, 0x4820, 0

vx_none:        db "vmx: this CPU has no VT-x", 10
vx_none_n       equ $ - vx_none
vx_off:         db "vmx: the firmware has switched VT-x off", 10
vx_off_n        equ $ - vx_off
vx_noon:        db "vmx: VT-x did not switch on", 10
vx_noon_n       equ $ - vx_noon
vx_ran:         db "vmx: a guest ran and came back; why it ended: "
vx_ran_n        equ $ - vx_ran
vx_odd:         db "vmx: the guest ended in a way not asked for: "
vx_odd_n        equ $ - vx_odd
vx_nogo:        db "vmx: the CPU would not start the guest; its reason: "
vx_nogo_n       equ $ - vx_nogo

section .bss
                alignb 4096
vx_onp:         resb 4096       ; the page VMXON wants
vx_csp:         resb 4096       ; the guest's control block (VMCS)
vx_gstack:      resb 256        ; the guest's stack; the stub never uses it
vx_gtop:
vx_pa:          resq 1          ; a page's place in memory, for the instruction that takes it
vx_cr0:         resq 1          ; the control registers as they were
vx_cr4:         resq 1
vx_fsb:         resq 1          ; where FS and GS point
vx_gsb:         resq 1
vx_gdtr:        resb 10         ; the segment table's length and place
vx_idtr:        resb 10         ; the interrupt table's
vx_seg:         resw 4          ; ES, DS, FS, GS as they were
vx_goes:        resd 1          ; how often an interrupt ended the guest before its end
vx_text:        resb 80         ; the line vx_line makes
vx_true:        resb 1          ; 1: the CPU has the registers 0x48D to 0x490
section .text
