; vmx: the CPU's own way to run a guest machine (Intel VT-x), the ground for a /dev/kvm
; to come. Asleep, with VT-x off, until /dev/vmx is written. Then it switches VT-x on,
; runs a small guest once in memory of its own, switches VT-x off again and says in the
; log how it went. The guest gets four pages through a second set of page tables (EPT),
; starts as a PC does (16-bit, no paging), leaves a mark in its memory, and then reads
; an address outside it: the CPU stops that read and hands the guest back.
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

VX_MAGIC equ 0x58495242         ; what the guest leaves in ebx and in its memory: "BRIX"
VX_PAGES equ 4                  ; the guest's memory, in pages, from its address 0
VX_CODE  equ 0x1000             ; where in it the guest's code lies
VX_MARK  equ 0x2000             ; where the guest leaves its mark
VX_OUT   equ 0x20000            ; an address past its memory, which it then reads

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

        ; the settings: what the CPU demands, that an interrupt for us ends the guest,
        ; memory through EPT, and a guest that may start without paging
        mov eax, 0x9            ; an interrupt or an NMI ends the guest
        mov ecx, 0x481
        call vx_ctl
        VMW 0x4000, rax
        mov eax, 1 << 31        ; there is a second set of settings
        mov ecx, 0x482
        call vx_ctl
        test eax, eax
        jns .lack
        VMW 0x4002, rax
        mov ecx, 0x48B
        rdmsr
        mov ecx, edx
        and ecx, 0x82           ; EPT, and the unrestricted guest
        cmp ecx, 0x82
        jne .lack
        or eax, 0x82
        and eax, edx
        VMW 0x401E, rax
        mov ecx, 0x48C
        rdmsr
        mov r15d, eax
        and eax, 0x4040         ; EPT tables four deep, of memory that is cached
        cmp eax, 0x4040
        jne .lack
        mov eax, 1 << 9         ; come back in 64-bit mode
        mov ecx, 0x483
        call vx_ctl
        VMW 0x400C, rax
        xor eax, eax            ; the guest does not start in 64-bit mode
        mov ecx, 0x484
        call vx_ctl
        VMW 0x4012, rax
        VMW 0x2800, -1          ; no second VMCS behind this one
        lea rbx, [vx_tab]       ; the fields with a fixed value, the guest's state among them
.t:     movzx eax, word [rbx]
        test eax, eax
        jz .td
        mov edx, [rbx + 2]
        vmwrite rax, rdx
        add rbx, 6
        jmp .t
.td:
        ; the guest's memory, empty but for its code, and the tables that give it
        ; those pages and nothing else
        cld
        lea rdi, [vx_gmem]
        mov ecx, VX_PAGES * 512
        xor eax, eax
        rep stosq
        lea rsi, [vx_stub]
        lea rdi, [vx_gmem + VX_CODE]
        mov ecx, vx_stub_n
        rep movsb
        lea rdi, [vx_ept]
        mov ecx, 4 * 512
        rep stosq
        lea rax, [vx_ept + 4096]
        call phys
        or rax, 7               ; may be read, written and run
        mov [vx_ept], rax
        lea rax, [vx_ept + 8192]
        call phys
        or rax, 7
        mov [vx_ept + 4096], rax
        lea rax, [vx_ept + 12288]
        call phys
        or rax, 7
        mov [vx_ept + 8192], rax
        xor ebx, ebx
.g:     mov eax, ebx
        shl eax, 12
        lea rdx, [vx_gmem]
        add rax, rdx
        call phys
        or rax, 0x37            ; and cached, as memory is
        mov [vx_ept + 12288 + rbx * 8], rax
        inc ebx
        cmp ebx, VX_PAGES
        jb .g
        lea rax, [vx_ept]
        call phys
        or rax, 0x1E            ; four deep, cached
        mov rbx, rax
        VMW 0x201A, rbx
        and r15d, 1 << 20 | 1 << 26
        cmp r15d, 1 << 20 | 1 << 26
        jne .ud
        mov qword [vx_inv], 0   ; forget what the CPU kept of any older tables
        mov qword [vx_inv + 8], 0
        mov eax, 2
        invept rax, [vx_inv]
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

        ; ours to come back to: the control registers, the code and stack segments,
        ; the task register and both tables
        mov rax, cr0
        mov rbx, rax
        VMW 0x6C00, rbx
        mov rax, cr3
        mov rbx, rax
        VMW 0x6C02, rbx
        mov rax, cr4
        mov rbx, rax
        VMW 0x6C04, rbx
        xor ebx, ebx
        mov bx, cs
        VMW 0xC02, rbx
        xor ebx, ebx
        mov bx, ss
        and ebx, 0xFFF8
        VMW 0xC04, rbx
        VMW 0xC0C, r12
        VMW 0x6C0A, r14
        VMW 0x6C0C, r13
        mov rbx, [vx_idtr + 2]
        VMW 0x6C0E, rbx
        ; the data segments (as selectors of ring 0), FS and GS as they lie, and where
        ; a SYSENTER would go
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
        mov byte [vx_phase], 0
        xor ebx, ebx
        vmlaunch
        jmp .nogo               ; here only when the CPU refused

        ; back from the guest: the stack is ours again, the other registers are the guest's
.back:  mov r12d, ebx           ; what the guest left
        lgdt [vx_gdtr]          ; the CPU set both tables' lengths to 64 KiB
        lidt [vx_idtr]
        mov eax, 0x4402
        vmread rdx, rax         ; why it ended
        mov r13d, edx
        cmp r13w, 1             ; an interrupt for us: take it, and go in again
        jne .why
        inc dword [vx_goes]
        cmp dword [vx_goes], 100
        ja .out
        sti
        nop
        nop
        cli
.again: vmresume
.nogo:  mov eax, 0x4400
        vmread rdx, rax         ; the CPU's reason, a number from 1 to 28
        mov r13d, edx
        call vx_leave
        lea rsi, [vx_nogo]
        mov ecx, vx_nogo_n
        mov eax, r13d
        call vx_line
        jmp .say
.why:   cmp r13d, 18            ; VMCALL: the guest's first stop, with its mark made
        jne .wall
        cmp byte [vx_phase], 0
        jne .out
        cmp r12d, VX_MAGIC
        jne .out
        cmp dword [vx_gmem + VX_MARK], VX_MAGIC
        jne .out
        mov byte [vx_phase], 1
        mov eax, 0x440C
        vmread rdx, rax         ; the VMCALL's length: go on behind it
        mov eax, 0x681E
        vmread rcx, rax
        add rdx, rcx
        vmwrite rax, rdx
        jmp .again
.wall:  cmp r13d, 48            ; the guest touched memory it has not got
        jne .out
        cmp byte [vx_phase], 1
        jne .out
        mov eax, 0x2400
        vmread rdx, rax         ; which address
        mov r13d, edx
        mov byte [vx_phase], 2
.out:   call vx_leave
        lea rsi, [vx_odd]
        mov ecx, vx_odd_n
        cmp byte [vx_phase], 2
        jne .num
        lea rsi, [vx_ran]
        mov ecx, vx_ran_n
.num:   mov eax, r13d
        call vx_line
        jmp .say
.lack:  call vx_leave
        lea rsi, [vx_lack]
        mov edx, vx_lack_n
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

; The guest, as a PC starts: 16-bit code with no paging. It leaves its mark in ebx and
; in its memory and stops; let on, it reads a byte past its memory. That read never
; ends: were it to, the second stop says so.
vx_stub:
        bits 16
        mov ebx, VX_MAGIC
        mov [VX_MARK], ebx
        vmcall
        mov ax, VX_OUT >> 4
        mov ds, ax
        mov al, [0]
.end:   vmcall
        jmp .end
        bits 64
vx_stub_n equ $ - vx_stub

; VMCS fields with a fixed value: the field, then the value.
%macro VF 2
        dw %1
        dd %2
%endmacro
vx_tab: VF 0x4004, 0xFFFFFFFF   ; any fault in the guest ends it
        ; no page-fault filter, no CR3 targets, no MSR lists, nothing to bring into the
        ; guest, no masks on CR0 and CR4, the clock as it is
        VF 0x4006, 0
        VF 0x4008, 0
        VF 0x400A, 0
        VF 0x400E, 0
        VF 0x4010, 0
        VF 0x4014, 0
        VF 0x4016, 0
        VF 0x6000, 0
        VF 0x6002, 0
        VF 0x6004, 0
        VF 0x6006, 0
        VF 0x2010, 0
        ; the guest not held, awake, no debug fault waiting, no SYSENTER, no debug control
        VF 0x4824, 0
        VF 0x4826, 0
        VF 0x482A, 0
        VF 0x6822, 0
        VF 0x6824, 0
        VF 0x6826, 0
        VF 0x2802, 0
        ; its segments as after a reset: selector 0, from address 0, 64 KiB long
%assign i 0
%rep 8
        VF 0x800 + i, 0
%assign i i + 2
%endrep
%assign i 0
%rep 10
        VF 0x4800 + i, 0xFFFF   ; lengths, both tables' too
        VF 0x6806 + i, 0        ; and places
%assign i i + 2
%endrep
        VF 0x4814, 0x93         ; ES: data, there, read before
        VF 0x4816, 0x9B         ; CS: code
        VF 0x4818, 0x93         ; SS
        VF 0x481A, 0x93         ; DS
        VF 0x481C, 0x93         ; FS
        VF 0x481E, 0x93         ; GS
        VF 0x4820, 0x10000      ; no LDT
        VF 0x4822, 0x8B         ; a task segment in use, as the CPU demands
        VF 0x681A, 0x400        ; DR7 as after a reset
        VF 0x681C, 0xFFF0       ; its stack, which it never uses
        VF 0x681E, VX_CODE
        VF 0x6820, 2            ; flags: interrupts off
        VF 0x6800, 0x30         ; CR0: no protected mode, no paging
        VF 0x6802, 0
        VF 0x6804, 0x2000       ; CR4: only the bit VT-x demands
        dw 0

vx_none:        db "vmx: this CPU has no VT-x", 10
vx_none_n       equ $ - vx_none
vx_off:         db "vmx: the firmware has switched VT-x off", 10
vx_off_n        equ $ - vx_off
vx_noon:        db "vmx: VT-x did not switch on", 10
vx_noon_n       equ $ - vx_noon
vx_lack:        db "vmx: this CPU cannot give a guest memory of its own", 10
vx_lack_n       equ $ - vx_lack
vx_ran:         db "vmx: a guest ran in memory of its own; its read outside was stopped at: "
vx_ran_n        equ $ - vx_ran
vx_odd:         db "vmx: the guest ended in a way not asked for: "
vx_odd_n        equ $ - vx_odd
vx_nogo:        db "vmx: the CPU would not start the guest; its reason: "
vx_nogo_n       equ $ - vx_nogo

section .bss
                alignb 4096
vx_onp:         resb 4096       ; the page VMXON wants
vx_csp:         resb 4096       ; the guest's control block (VMCS)
vx_ept:         resb 4 * 4096   ; the guest's page tables (EPT), four deep
vx_gmem:        resb VX_PAGES * 4096    ; the guest's memory
vx_inv:         resq 2          ; what INVEPT reads
vx_pa:          resq 1          ; a page's place in memory, for the instruction that takes it
vx_cr0:         resq 1          ; the control registers as they were
vx_cr4:         resq 1
vx_fsb:         resq 1          ; where FS and GS point
vx_gsb:         resq 1
vx_gdtr:        resb 10         ; the segment table's length and place
vx_idtr:        resb 10         ; the interrupt table's
vx_seg:         resw 4          ; ES, DS, FS, GS as they were
vx_goes:        resd 1          ; how often an interrupt ended the guest before its end
vx_text:        resb 96         ; the line vx_line makes
vx_phase:       resb 1          ; 0: the guest has not stopped yet, 1: its mark is made, 2: its read was stopped
vx_true:        resb 1          ; 1: the CPU has the registers 0x48D to 0x490
section .text
