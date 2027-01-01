; vmx: the CPU's own way to run a guest machine (Intel VT-x), for /dev/vmx and /dev/kvm.
; Asleep, with VT-x off, until one of them asks. /dev/vmx (GUEST n = 1): it switches
; VT-x on, runs a small guest once in memory of its own, switches VT-x off again and says
; in the log how it went. /dev/kvm (GUEST n = 2): it runs a program's vCPU until the
; guest does something the program must answer (vx_run). The guest gets four pages through a second set of page tables (EPT),
; starts as a PC does (16-bit, no paging), leaves a mark in its memory, and then reads
; an address outside it: the CPU stops that read and hands the guest back.
;
; What the CPU wants, from Intel's manual (volume 3, chapters 24 to 28): a page for
; VMXON and a page for the guest's control block (VMCS), each starting with the CPU's
; revision number; in the VMCS the guest's whole state, the state to come back to, and
; the settings, of which each bit must be as the CPU's own registers 0x481 to 0x490 allow.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
vmx_hears equ bit(GUEST)
vmx_sends equ bit(TEXT) | bit(GUESTED)
vmx_lines equ 0
vmx:    cmp dword [rdi], GUEST
        jne .ret
        cmp dword [rdi + 4], 1
        je vx_try
        cmp dword [rdi + 4], 2
        je vx_run
.ret:   ret

VX_MAGIC equ 0x58495242         ; what the guest leaves in ebx and in its memory: "BRIX"
VX_PAGES equ 4                  ; the guest's memory, in pages, from its address 0
VX_CODE  equ 0x1000             ; where in it the guest's code lies
VX_MARK  equ 0x2000             ; where the guest leaves its mark
VX_OUT   equ 0x20000            ; an address past its memory, which it then reads
VX_CR0_OURS equ 0x60000000      ; CR0's CD and NW: a guest never switches our cache off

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
        call vx_check
        jc .say
        pushfq
        cli
        call vx_vmon
        jc .fl
        ; the settings: what the CPU demands, that an interrupt for us ends the guest,
        ; memory through EPT, and a guest that may start without paging
        xor r10d, r10d
        xor r11d, r11d
        xor r9d, r9d
        xor r14d, r14d
        call vx_ctls
        jne .lack
        call vx_fixed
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
        call vx_inv_all
        call vx_host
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
        popfq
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
        call vx_skip            ; go on behind the VMCALL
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
        popfq
        lea rsi, [vx_odd]
        mov ecx, vx_odd_n
        cmp byte [vx_phase], 2
        jne .num
        lea rsi, [vx_ran]
        mov ecx, vx_ran_n
.num:   mov eax, r13d
        call vx_line
        jmp .say
.lack:  call vx_down
        popfq
        lea rsi, [vx_lack]
        mov edx, vx_lack_n
        jmp .say
.fl:    popfq
.say:   call print
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; vx_run: GUEST, n = 2, from /dev/kvm's KVM_RUN: run the vCPU whose block is at a
; (types.inc, KV_) until the guest stops in a way its program must hear of, then send
; GUESTED with n = a KX_ and a = the block. kvm_run tells the program how it stopped.
; VT-x is on only while this runs. What the guest may not touch ends it: every port,
; HLT, CPUID (answered here), CR8, and all MSRs, as the CPU always stops those.
vx_run: push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov rbx, [rdi + 8]
        mov qword [vx_blk], 0   ; no block of ours yet: GUESTED then carries none
        xor r12d, r12d          ; KX_DONE
        cmp qword [rbx + KV_RUN], 0     ; the vCPU went while its run waited: no run
        je .send
        cmp qword [rbx + KV_EPTP], 0
        je .send
        mov rsi, rbx            ; the linux brick's block is read-only here (the wall):
        lea rdi, [vx_cpu]       ; the guest runs from a copy in our own memory, and the
        mov ecx, KV_SIZE / 8    ; linux brick takes the result from it at GUESTED
        rep movsq
        lea rbx, [vx_cpu]
        mov [vx_blk], rbx
        call vx_check
        jc .nox
        mov rbx, [vx_blk]
        mov ecx, [rbx + KV_IN]  ; what the program answered to the guest's IN
        test ecx, ecx
        jz .noin
        mov dword [rbx + KV_IN], 0
        mov rsi, [rbx + KV_RUN]
        mov eax, [rsi + 4096]
        cmp ecx, 2
        ja .in4
        je .in2
        mov [rbx + KV_REGS], al
        jmp .noin
.in2:   mov [rbx + KV_REGS], ax
        jmp .noin
.in4:   mov [rbx + KV_REGS], rax        ; eax, the upper half cleared as IN EAX does
.noin:  pushfq
        cli
        call vx_vmon
        jc .novm
        ; HLT, MWAIT, RDPMC, CR8, every port and MONITOR end it
        mov r10d, 1 << 7 | 1 << 10 | 1 << 11 | 1 << 19 | 1 << 20 | 1 << 24 | 1 << 29
        mov r11d, 1 << 15       ; its EFER is its own
        mov rbx, [vx_blk]
        bt dword [rbx + KV_SREGS + 264], 10
        jnc .e32
        or r11d, 1 << 9         ; EFER.LMA: it is in 64-bit mode
.e32:   xor r14d, r14d
        cmp dword [rbx + KV_APIC], 0
        je .noap
        and r10d, ~(1 << 19 | 1 << 20)  ; the local APIC is kept here: the CPU does its
        or r10d, 1 << 21                ; registers, CR8 among them, from a page of ours
        mov r14d, 0x301
.noap:  mov r9d, 1 << 20 | 1 << 21      ; keep its EFER, and take ours back
        call vx_ctls
        jne .lack
        call vx_fixed
        VMW 0x4004, 0           ; its faults are its own to handle
        mov rbx, [vx_blk]
        mov rdx, [rbx + KV_EPTP]
        mov eax, 0x201A
        vmwrite rax, rdx
        mov eax, [rbx + KV_FLUSH]       ; pages left the tables since the last run
        cmp eax, [vx_flseen]
        je .nofl
        mov [vx_flseen], eax
        call vx_inv_all
.nofl:  call vx_gput
        call vx_gmore
        call vx_host
        mov ecx, 0xC0000080     ; our EFER, to come back to
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov rbx, rax
        VMW 0x2C02, rbx
        lea rbx, [.back]
        VMW 0x6C16, rbx
        VMW 0x6C14, rsp
        mov rbx, [vx_blk]
        call vx_apin
        mov rbx, [vx_blk]
        call vx_msrin
        lea rdi, [vx_hfpu]      ; our x87, SSE and AVX registers aside, the guest's in
        call vx_fps
        mov rdi, [vx_blk]
        add rdi, KV_FPU
        call vx_fpl
        mov rbx, [vx_blk]
        call vx_xin
        mov byte [vx_launched], 0
        mov byte [vx_didrun], 0
        mov rsi, [rbx + KV_RUN]
        call vx_event
        jnc .go
        mov dword [rsi + 8], 7  ; KVM_EXIT_IRQ_WINDOW_OPEN: it can take one right now
        xor r12d, r12d
        jmp .end
.go:    call vx_lma
        cmp byte [vx_launched], 0
        mov rbx, [vx_blk]
        mov rax, [rbx]
        mov rcx, [rbx + 16]
        mov rdx, [rbx + 24]
        mov rsi, [rbx + 32]
        mov rdi, [rbx + 40]
        mov rbp, [rbx + 56]
        mov r8, [rbx + 64]
        mov r9, [rbx + 72]
        mov r10, [rbx + 80]
        mov r11, [rbx + 88]
        mov r12, [rbx + 96]
        mov r13, [rbx + 104]
        mov r14, [rbx + 112]
        mov r15, [rbx + 120]
        mov rbx, [rbx + 8]
        jne .res
        vmlaunch
        jmp .nogo
.res:   vmresume
        ; here only when the CPU refused: the registers are the guest's, the stack ours
.nogo:  mov rbx, [vx_blk]
        mov eax, 0x4400
        vmread rdx, rax         ; the CPU's reason, a number from 1 to 28
        mov rsi, [rbx + KV_RUN]
        mov dword [rsi + 8], 9  ; KVM_EXIT_FAIL_ENTRY
        mov [rsi + 32], rdx
        xor r12d, r12d          ; KX_DONE
        jmp .end

        ; back from the guest: the stack is ours again, the other registers are the guest's
.back:  push rbx
        mov rbx, [vx_blk]
        mov [rbx], rax
        pop qword [rbx + 8]
        mov [rbx + 16], rcx
        mov [rbx + 24], rdx
        mov [rbx + 32], rsi
        mov [rbx + 40], rdi
        mov [rbx + 56], rbp
        mov [rbx + 64], r8
        mov [rbx + 72], r9
        mov [rbx + 80], r10
        mov [rbx + 88], r11
        mov [rbx + 96], r12
        mov [rbx + 104], r13
        mov [rbx + 112], r14
        mov [rbx + 120], r15
        lgdt [vx_gdtr]          ; the CPU set both tables' lengths to 64 KiB
        lidt [vx_idtr]
        mov byte [vx_launched], 1
        mov byte [vx_didrun], 1
        xor r12d, r12d          ; KX_DONE, unless a case below says otherwise
        mov rsi, [rbx + KV_RUN]
        mov eax, 0x4402
        vmread rdx, rax         ; why it ended
        mov r13d, edx
        test edx, edx
        js .fail                ; bit 31: the CPU did not take the guest's state
        movzx eax, dx
        cmp eax, VX_EXITS
        jae .other
        lea rcx, [vx_exits]
        jmp [rcx + rax * 8]

.cpuid: cmp dword [rbx + KV_NCPUID], 0
        jne .cpt
        mov eax, [rbx]          ; CPUID with no list from the program: the CPU's own
        mov ecx, [rbx + 16]     ; answer, less VT-x, plus "a guest"
        push rbx
        cpuid
        mov r8d, ebx
        pop rbx
        cmp dword [rbx], 1
        jne .cp
        btr ecx, 5
        bts ecx, 31
.cp:    mov [rbx], rax
        mov [rbx + 8], r8
        mov [rbx + 16], rcx
        mov [rbx + 24], rdx
        call vx_skip
        jmp .go
.cpt:   mov eax, [rbx]          ; the program's list (KVM_SET_CPUID2)
        mov ecx, [rbx + 16]
        lea r8, [rbx + KV_CPUID]
        mov r9d, [rbx + KV_NCPUID]
        xor r10d, r10d
        xor r11d, r11d
        xor r14d, r14d
        xor r15d, r15d
.cf:    cmp eax, [r8]
        jne .cn
        test byte [r8 + 8], 1   ; does the index count for this one
        jz .ch
        cmp ecx, [r8 + 4]
        je .ch
.cn:    add r8, 40
        dec r9d
        jnz .cf
        jmp .cs                 ; not in the list: all zero
.ch:    mov r10d, [r8 + 12]
        mov r11d, [r8 + 16]
        mov r14d, [r8 + 20]
        mov r15d, [r8 + 24]
        cmp eax, 1
        jne .cd
        btr r14d, 27            ; OSXSAVE: as its CR4 has it now
        mov eax, 0x6804
        vmread rdx, rax
        bt edx, 18
        jnc .cs
        bts r14d, 27
        jmp .cs
.cd:    cmp eax, 0xD
        jne .cs
        cmp ecx, 1
        ja .cs
        mov r11d, 576           ; XSAVE's size for what its XCR0 has on now
        test byte [rbx + KV_XCR0], 4
        jz .cs
        mov r11d, 832
.cs:    mov [rbx], r10
        mov [rbx + 8], r11
        mov [rbx + 16], r14
        mov [rbx + 24], r15
        call vx_skip
        jmp .go

.rdmsr: mov ecx, [rbx + 16]
        call vx_rdmsr
        jc .gp                  ; a register the guest's CPU lacks
        mov edx, eax
        mov [rbx], rdx
        shr rax, 32
        mov [rbx + 24], rax
        call vx_skip
        jmp .go
.wrmsr: mov ecx, [rbx + 16]
        mov eax, [rbx + 24]
        shl rax, 32
        mov edx, [rbx]
        or rax, rdx
        call vx_wrmsr
        jc .gp
        call vx_skip
        jmp .go
.xset:  cmp dword [rbx + 16], 0 ; XSETBV: only XCR0, only what the guest may have
        jne .gp
        cmp dword [rbx + 24], 0
        jne .gp
        mov rax, cr4
        bt eax, 18
        jnc .ud
        mov eax, [rbx]
        mov ecx, [vx_hxcr0]
        and ecx, 7
        not ecx
        test eax, ecx
        jnz .gp
        test al, 1
        jz .gp
        mov ecx, eax
        and ecx, 6
        cmp ecx, 4
        je .gp
        mov [rbx + KV_XCR0], rax
        xor ecx, ecx
        xor edx, edx
        xsetbv
        call vx_skip
        jmp .go
.gp:    VMW 0x4016, 0x80000B0D  ; it gets a general protection fault
        VMW 0x4018, 0
        jmp .go
.ud:    VMW 0x4016, 0x80000306  ; it gets "no such instruction"
        jmp .go
.vmc:   mov qword [rbx], -1000  ; VMCALL: KVM's "no such call"
.skgo:  call vx_skip            ; INVD, WBINVD: nothing to do
        jmp .go
.win:   mov eax, 0x4002         ; it can take an interrupt now
        vmread rdx, rax
        btr edx, 2
        vmwrite rax, rdx
        mov eax, [rbx + KV_INTR]
        test eax, eax
        jz .wino
        movzx eax, al
        bts eax, 31
        mov rdx, rax
        mov eax, 0x4016
        vmwrite rax, rdx
        mov dword [rbx + KV_INTR], 0
        jmp .go
.wino:  mov dword [rsi + 8], 7  ; the program asked to hear of it
        jmp .end

.cr:    mov eax, 0x6400         ; MOV to or from a control register, CLTS, LMSW
        vmread rdx, rax
        mov ecx, edx
        shr ecx, 8
        and ecx, 15
        lea r8, [vx_regi]
        movzx ecx, byte [r8 + rcx]      ; where that register is in the block
        mov r10d, edx
        and r10d, 15
        mov r11d, edx
        shr r11d, 4
        and r11d, 3
        cmp r11d, 1
        je .crf
        ja .crm
        mov r8, [rbx + rcx]
        cmp r10d, 8
        je .cr8
        cmp r10d, 4
        je .cr4
        test r10d, r10d
        jnz .other
        mov eax, 0x6004         ; CR0: what it reads back is what it wrote; the CPU's
        vmwrite rax, r8         ; own keeps our cache bits and the bit VT-x demands
        mov edx, r8d
        and edx, ~VX_CR0_OURS
        or edx, 0x20
        mov eax, 0x6800
        vmwrite rax, rdx
        mov eax, 0x2806         ; long mode is active when paging is on with LME set
        vmread r9, rax
        btr r9, 10
        bt edx, 31
        jnc .cw
        bt r9, 8
        jnc .cw
        bts r9, 10
.cw:    vmwrite rax, r9
        jmp .crd
.cr4:   mov eax, 0x6006
        vmwrite rax, r8
        mov edx, r8d
        or edx, 0x2000
        mov eax, 0x6804
        vmwrite rax, rdx
        jmp .crd
.cr8:   and r8d, 15             ; the program keeps the APIC: it hears of the new CR8
        mov [rbx + KV_SREGS + 256], r8
        mov dword [rsi + 8], 11 ; KVM_EXIT_SET_TPR
        jmp .step
.crf:   cmp r10d, 8
        jne .other
        mov rax, [rbx + KV_SREGS + 256]
        mov [rbx + rcx], rax
        jmp .crd
.crm:   cmp r11d, 2
        jne .lmsw
        mov eax, 0x6800         ; CLTS
        vmread r9, rax
        btr r9, 3
        vmwrite rax, r9
        mov eax, 0x6004
        vmread r9, rax
        btr r9, 3
        vmwrite rax, r9
        jmp .crd
.lmsw:  shr edx, 16             ; LMSW: PE (which it can only set), MP, EM, TS
        and edx, 15
        mov eax, 0x6800
        vmread r9, rax
        and r9, ~0xE
        or r9, rdx
        vmwrite rax, r9
        mov eax, 0x6004
        vmread r9, rax
        and r9, ~0xE
        or r9, rdx
        vmwrite rax, r9
.crd:   call vx_skip
        jmp .go

.io:    mov eax, 0x6400         ; a port: which, how wide, and which way
        vmread rdx, rax
        test edx, 0x10          ; INS or OUTS: the linux brick does it, as it reaches
        jnz .emul               ; the guest's memory
        mov eax, edx
        shr eax, 16
        cmp eax, 0x80           ; a byte at port 0x80, a guest's "wait a microsecond":
        jne .io1                ; done here. Out to QEMU and back took 76 us, so a
        test edx, 7             ; nap of 100 ms lasted 7 s and the brick seemed hung
        jnz .io1
        bt edx, 3
        jnc .skgo               ; out: QEMU drops it
        mov byte [rbx], 0xFF    ; in: what QEMU answers
        jmp .skgo
.io1:   mov dword [rsi + 8], 2  ; KVM_EXIT_IO
        mov ecx, edx
        and ecx, 7
        inc ecx                 ; 1, 2 or 4 bytes
        mov [rsi + 33], cl
        mov eax, edx
        shr eax, 16
        mov [rsi + 34], ax
        mov dword [rsi + 36], 1
        mov qword [rsi + 40], 4096      ; the data, in kvm_run's second page
        bt edx, 3
        jc .in
        mov byte [rsi + 32], 1  ; out: the value goes along
        mov eax, [rbx]
        mov [rsi + 4096], eax
        jmp .step
.in:    mov byte [rsi + 32], 0  ; in: the program's answer goes into rax at the next run
        mov [rbx + KV_IN], ecx
        jmp .step
.hlt:   cmp dword [rbx + KV_APIC], 0
        je .hltp
        call vx_skip            ; the local APIC is kept here: the linux brick lets
        mov r12d, KX_HLT        ; its thread sleep until an interrupt waits
        jmp .end
.apacc: mov eax, 0x6400         ; a register of the local APIC the CPU does not do
        vmread rdx, rax         ; itself: the linux brick does the instruction
        and edx, 0xFFF
        or edx, 0xFEE00000
        mov [rbx + KV_GPA], rdx
        jmp .emul
.eoi:   mov eax, 0x6400         ; it ended an interrupt the program's chip wants to
        vmread rdx, rax         ; hear the end of: KVM_EXIT_IOAPIC_EOI
        mov dword [rsi + 8], 26
        mov [rsi + 32], dl
        jmp .end
.apw:   mov r12d, KX_APICW      ; it wrote a register of the local APIC
        jmp .why
.hltp:  mov dword [rsi + 8], 5  ; KVM_EXIT_HLT
.step:  call vx_skip
        jmp .end
.ept:   mov eax, 0x2400         ; guest memory with no page yet: the linux brick finds it
        vmread rdx, rax
        mov [rbx + KV_GPA], rdx
        mov r12d, KX_EPT
        jmp .why
.emul:  mov r12d, KX_EMUL
.why:   movzx eax, r13w
        mov [rbx + KV_WHY], eax
        mov eax, 0x6400         ; what the linux brick needs to know of it
        vmread rdx, rax
        mov [rbx + KV_QUAL], rdx
        mov eax, 0x640A
        vmread rdx, rax
        mov [rbx + KV_GLA], rdx
        mov eax, 0x440E
        vmread rdx, rax
        mov [rbx + KV_INFO], edx
        mov eax, 0x440C
        vmread rdx, rax
        mov [rbx + KV_ILEN], edx
        jmp .end
.intr:  mov r12d, KX_INTR       ; an interrupt for us, or an NMI: run it again after
        jmp .end
.shut:  mov dword [rsi + 8], 8  ; a triple fault: KVM_EXIT_SHUTDOWN
        jmp .end
.fail:  mov dword [rsi + 8], 9  ; KVM_EXIT_FAIL_ENTRY, with the CPU's reason
        movzx eax, dx
        mov [rsi + 32], rax
        jmp .end
.other: mov dword [rsi + 8], 0  ; KVM_EXIT_UNKNOWN, with the CPU's reason
        movzx eax, r13w
        mov [rsi + 32], rax

.end:   mov rbx, [vx_blk]
        call vx_xout
        mov rdi, [vx_blk]       ; the guest's registers back in the block, ours back in
        add rdi, KV_FPU
        call vx_fps
        lea rdi, [vx_hfpu]
        call vx_fpl
        mov rbx, [vx_blk]
        call vx_gget
        call vx_gless
        call vx_apout
        call vx_msrout
        call vx_leave
        popfq
        jmp .send
.lack:  call vx_down
.novm:  popfq
.nox:   mov rbx, [vx_blk]       ; no VT-x: it fails as an entry the CPU refused
        mov rsi, [rbx + KV_RUN]
        mov dword [rsi + 8], 9
        mov qword [rsi + 32], 0
        xor r12d, r12d
.send:  mov edi, GUESTED
        mov esi, r12d
        mov rdx, [vx_blk]
        xor ecx, ecx
        xor r8d, r8d
        call send
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; Where vx_run goes for each reason the CPU gives for a guest's end, below VX_EXITS.
%macro VXE 2
  %rep %1 - vxe_at
        dq vx_run.other
  %endrep
        dq vx_run.%2
  %assign vxe_at %1 + 1
%endmacro
%assign vxe_at 0
vx_exits:
        VXE 0, intr             ; an NMI
        VXE 1, intr             ; an interrupt
        VXE 2, shut
        VXE 7, win
        VXE 10, cpuid
        VXE 12, hlt
        VXE 13, skgo            ; INVD
        VXE 15, gp              ; RDPMC
        VXE 18, vmc
        VXE 19, ud              ; VT-x's own instructions: a guest has no VT-x
        VXE 20, ud
        VXE 21, ud
        VXE 22, ud
        VXE 23, ud
        VXE 24, ud
        VXE 25, ud
        VXE 26, ud
        VXE 27, ud
        VXE 28, cr
        VXE 30, io
        VXE 31, rdmsr
        VXE 32, wrmsr
        VXE 36, ud              ; MWAIT
        VXE 39, ud              ; MONITOR
        VXE 44, apacc
        VXE 45, eoi
        VXE 48, ept
        VXE 50, ud
        VXE 53, ud
        VXE 54, skgo            ; WBINVD
        VXE 55, xset
        VXE 56, apw
VX_EXITS equ ($ - vx_exits) / 8

; kvm_regs keeps rax rbx rcx rdx rsi rdi rsp rbp; the CPU counts rax rcx rdx rbx rsp rbp
; rsi rdi. Each register's place in the block, by the CPU's number:
vx_regi: db 0, 16, 24, 8, 48, 56, 32, 40, 64, 72, 80, 88, 96, 104, 112, 120

KV_MSRCODE vx

; The registers SYSCALL and SWAPGS use from the CPU itself: the guest's are in them while
; it runs. Their places in KV_MSRS are 3 to 7.
vx_smsr: dd 0xC0000081, 0xC0000082, 0xC0000083, 0xC0000084, 0xC0000102

; vx_canon: CF = 1 if rax is no address the CPU takes (bits 63 to 47 not all the same).
; Changes rdx.
vx_canon:
        mov rdx, rax
        sar rdx, 47
        inc rdx
        cmp rdx, 1
        ja .no
        clc
        ret
.no:    stc
        ret

; vx_msrin: ours of those five aside, the guest's in (rbx = the block). A value the CPU
; would fault on, here in ring 0, goes in as 0. Changes rax rcx rdx r8.
vx_msrin:
        xor r8d, r8d
.l:     mov ecx, [vx_smsr + r8 * 4]
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov [vx_hmsr + r8 * 8], rax
        mov rax, [rbx + KV_MSRS + 24 + r8 * 8]
        call vx_msrok
        mov rdx, rax
        shr rdx, 32
        wrmsr
        inc r8d
        cmp r8d, 5
        jb .l
        ret

; vx_msrok: rax = a value for register r8d of vx_smsr, made one the CPU takes.
vx_msrok:
        test r8d, r8d           ; STAR: any
        jz .r
        cmp r8d, 3              ; SFMASK: 32 bits
        jne .a
        mov eax, eax
        ret
.a:     push rdx
        call vx_canon
        pop rdx
        jnc .r
        xor eax, eax
.r:     ret

; vx_msrout: the guest's kernel GS back in the block (SWAPGS changes it), ours back in.
vx_msrout:
        cmp byte [vx_didrun], 0
        je .h
        mov ecx, 0xC0000102
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov [rbx + KV_MSRS + 56], rax
.h:     xor r8d, r8d
.l:     mov ecx, [vx_smsr + r8 * 4]
        mov eax, [vx_hmsr + r8 * 8]
        mov edx, [vx_hmsr + r8 * 8 + 4]
        wrmsr
        inc r8d
        cmp r8d, 5
        jb .l
        ret

; vx_xin: with XSAVE on, our XCR0 aside and the guest's in; vx_xout: ours back.
vx_xin: mov rax, cr4
        bt eax, 18
        jnc .r
        xor ecx, ecx
        xgetbv
        mov [vx_hxcr0], eax
        mov [vx_hxcr0 + 4], edx
        and eax, 7
        and eax, [rbx + KV_XCR0]
        or eax, 1
        mov ecx, eax
        and ecx, 6
        cmp ecx, 4              ; AVX without SSE: the CPU would fault
        jne .w
        mov eax, 1
.w:     xor ecx, ecx
        xor edx, edx
        xsetbv
.r:     ret
vx_xout:
        mov rax, cr4
        bt eax, 18
        jnc .r
        xor ecx, ecx
        mov eax, [vx_hxcr0]
        mov edx, [vx_hxcr0 + 4]
        xsetbv
.r:     ret

; vx_rdmsr: ecx = a register the guest reads (RDMSR), rbx = the block. rax = its value.
vx_rdmsr:
        cmp ecx, 0x10           ; the clock: the CPU's own
        jne .n1
        rdtsc
        shl rdx, 32
        or rax, rdx
        ret
.n1:    mov eax, 0x2806
        cmp ecx, 0xC0000080
        je .vm
        mov eax, 0x680E
        cmp ecx, 0xC0000100
        je .vm
        mov eax, 0x6810
        cmp ecx, 0xC0000101
        je .vm
        cmp ecx, 0xC0000102
        jne vx_msrget
        rdmsr
        shl rdx, 32
        or rax, rdx
        ret
.vm:    vmread rdx, rax
        mov rax, rdx
        ret

; vx_wrmsr: ecx = a register the guest writes (WRMSR), rax = the value, rbx = the block.
; CF = 1: the CPU would refuse that value. What the CPU itself uses for the guest goes
; into the CPU or the VMCS as well as into the block.
vx_wrmsr:
        cmp ecx, 0x10
        je .ok
        cmp ecx, 0xC0000080
        jne .n1
        and eax, 0x901          ; EFER: SCE, LME, NXE; LMA stays the CPU's
        mov r8, rax
        mov eax, 0x2806
        vmread rdx, rax
        and edx, 0x400
        or rdx, r8
        vmwrite rax, rdx
        jmp .ok
.n1:    mov r9d, 0x680E
        cmp ecx, 0xC0000100
        je .base
        mov r9d, 0x6810
        cmp ecx, 0xC0000101
        je .base
        mov r9d, 0x6824
        cmp ecx, 0x175
        je .bslot
        mov r9d, 0x6826
        cmp ecx, 0x176
        je .bslot
        cmp ecx, 0x174
        jne .n2
        mov eax, eax
        mov r8, rax
        mov eax, 0x482A
        vmwrite rax, r8
        mov rax, r8
        jmp vx_msrset
.n2:    xor r8d, r8d            ; one of the five the CPU itself uses?
.f:     cmp ecx, [vx_smsr + r8 * 4]
        je .live
        inc r8d
        cmp r8d, 5
        jb .f
        call vx_msrset
.ok:    clc
        ret
.live:  mov r9, rax
        call vx_msrok
        cmp rax, r9
        je .lv
        cmp r8d, 3              ; SFMASK's upper half is cut; the others are refused
        jne .bad
.lv:    mov [rbx + KV_MSRS + 24 + r8 * 8], rax
        mov rdx, rax
        shr rdx, 32
        wrmsr
        clc
        ret
.bslot: call vx_canon
        jc .bad
        mov r8, rax
        mov eax, r9d
        vmwrite rax, r8
        mov rax, r8
        call vx_msrset
        clc
        ret
.base:  call vx_canon
        jc .bad
        mov r8, rax
        mov eax, r9d
        vmwrite rax, r8
        clc
        ret
.bad:   stc
        ret

; vx_lma: the entry setting "a 64-bit guest" as the guest's EFER says (LMA): the guest
; may have gone into or out of long mode since. Changes rax rcx rdx.
vx_lma: mov eax, 0x2806
        vmread rdx, rax
        mov eax, 0x4012
        vmread rcx, rax
        btr ecx, 9
        bt edx, 10
        jnc .w
        bts ecx, 9
.w:     vmwrite rax, rcx
        ret

; vx_apin: the local APIC's registers from the block at rbx into the page the CPU keeps
; them in while the guest runs, when they are kept here (KV_APIC). The CPU then takes
; the guest's reads and most of its writes itself, and hands it the interrupts that wait
; there. An interrupt marked "level" ends the guest at its end (EOI), for the program's
; chip. Changes rax rcx rdx rsi rdi r8.
vx_apin:
        cmp dword [rbx + KV_APIC], 0
        je .r
        lea rsi, [rbx + KV_LAPIC]
        lea rdi, [vx_vapic]
        mov ecx, 128
        rep movsq
        lea rax, [vx_vapic]
        call phys
        mov rdx, rax
        mov eax, 0x2012
        vmwrite rax, rdx
        mov rbx, [vx_blk]
        mov rdx, [rbx + KV_APACC]
        mov eax, 0x2014
        vmwrite rax, rdx
        xor edx, edx
        mov eax, 0x401C
        vmwrite rax, rdx
        lea rsi, [vx_vapic + 0x200]     ; the highest that waits, and the highest in work
        call vx_top
        mov r8d, eax
        lea rsi, [vx_vapic + 0x100]
        call vx_top
        shl eax, 8
        or r8d, eax
        mov eax, 0x810
        vmwrite rax, r8
        lea rsi, [vx_vapic + 0x180]     ; "level" for each of the 256
        xor ecx, ecx
.e:     mov edx, [rsi + 16]
        shl rdx, 32
        mov eax, [rsi]
        or rdx, rax
        lea eax, [0x201C + rcx * 2]
        vmwrite rax, rdx
        add rsi, 32
        inc ecx
        cmp ecx, 4
        jb .e
.r:     ret

; vx_top: eax = the highest of the 256 bits at rsi, 32 in each 16 bytes, 0 for none.
; Changes rcx.
vx_top: mov ecx, 7
.l:     mov eax, ecx
        shl eax, 4
        mov eax, [rsi + rax]
        test eax, eax
        jnz .hit
        dec ecx
        jns .l
        xor eax, eax
        ret
.hit:   bsr eax, eax
        shl ecx, 5
        add eax, ecx
        ret

; vx_apout: after a guest ran: the local APIC's registers back into the block at rbx.
; Changes rcx rsi rdi.
vx_apout:
        cmp dword [rbx + KV_APIC], 0
        je .r
        cmp byte [vx_didrun], 0
        je .r
        lea rsi, [vx_vapic]
        lea rdi, [rbx + KV_LAPIC]
        mov ecx, 128
        rep movsq
.r:     ret

; vx_gmore: the rest of the guest's state from the block at rbx into the VMCS: SYSENTER's
; three, what holds interrupts back, DR7, and a 32-bit guest's top page table entries.
; Changes rax rcx rdx.
vx_gmore:
        mov edx, [rbx + KV_MSRS]
        mov eax, 0x482A
        vmwrite rax, rdx
        mov rdx, [rbx + KV_MSRS + 8]
        mov eax, 0x6824
        vmwrite rax, rdx
        mov rdx, [rbx + KV_MSRS + 16]
        mov eax, 0x6826
        vmwrite rax, rdx
        mov edx, [rbx + KV_ISTATE]
        and edx, 0xF
        mov eax, 0x4824
        vmwrite rax, rdx
        mov edx, [rbx + KV_DR + 40]
        and edx, 0xFFFF23FF
        or edx, 0x400
        mov eax, 0x681A
        vmwrite rax, rdx
        xor ecx, ecx
.p:     mov rdx, [rbx + KV_PDPTE + rcx * 8]
        lea eax, [0x280A + rcx * 2]
        vmwrite rax, rdx
        inc ecx
        cmp ecx, 4
        jb .p
        ret

; vx_gless: after a guest ran: what vx_gmore put in comes back, with an event the guest
; was in the middle of taking; then kvm_run's words on interrupts. Changes rax rcx rdx rsi.
vx_gless:
        cmp byte [vx_didrun], 0
        je .sync
        mov eax, 0x4824
        vmread rdx, rax
        mov [rbx + KV_ISTATE], edx
        xor ecx, ecx
.p:     lea eax, [0x280A + rcx * 2]
        vmread rdx, rax
        mov [rbx + KV_PDPTE + rcx * 8], rdx
        inc ecx
        cmp ecx, 4
        jb .p
        mov eax, 0x4408
        vmread rdx, rax
        test edx, edx
        jns .sync
        btr edx, 12
        mov [rbx + KV_REINJ], edx
        mov eax, 0x440A
        vmread rdx, rax
        mov [rbx + KV_REINJ + 4], edx
        mov eax, 0x440C
        vmread rdx, rax
        mov [rbx + KV_REINJ + 8], edx
.sync:  mov rsi, [rbx + KV_RUN]
        mov word [rsi + 12], 0
        mov word [rsi + 14], 0
        mov rax, [rbx + KV_SREGS + 256]
        mov [rsi + 16], rax
        mov rax, [rbx + KV_SREGS + 272]
        mov [rsi + 24], rax
        test byte [rbx + 137], 2        ; interrupts on?
        jz .r
        mov byte [rsi + 13], 1
        test dword [rbx + KV_ISTATE], 3
        jnz .r
        cmp dword [rbx + KV_INTR], 0
        jne .r
        cmp dword [rbx + KV_REINJ], 0
        jl .r
        mov byte [rsi + 12], 1          ; and it can take one right now
.r:     ret

; vx_event: before the guest goes in (rbx = the block, rsi = kvm_run): an event that
; waits goes in with it: first one it was taking when it stopped, then an NMI, then the
; program's interrupt, if the guest takes interrupts now. If not, or if the program asked
; to hear of it, the guest stops as soon as it does. CF = 1: nothing goes in, the guest
; takes interrupts now and the program asked to hear: no need to run. Changes rax rcx rdx.
vx_event:
        mov ecx, [rbx + KV_REINJ]
        test ecx, ecx
        jns .nmi
        and ecx, 0x80000FFF
        VMW 0x4016, rcx
        mov ecx, [rbx + KV_REINJ + 4]
        VMW 0x4018, rcx
        mov ecx, [rbx + KV_REINJ + 8]
        VMW 0x401A, rcx
        mov dword [rbx + KV_REINJ], 0
        jmp .wait
.nmi:   cmp dword [rbx + KV_NMI], 0
        je .int
        test dword [rbx + KV_ISTATE], 0xB
        jnz .int
        VMW 0x4016, 0x80000202
        mov dword [rbx + KV_NMI], 0
        jmp .wait
.int:   test byte [rbx + 137], 2
        jz .wait
        test dword [rbx + KV_ISTATE], 3
        jnz .wait
        mov ecx, [rbx + KV_INTR]
        test ecx, ecx
        jz .open
        movzx ecx, cl
        bts ecx, 31
        VMW 0x4016, rcx
        mov dword [rbx + KV_INTR], 0
.wait:  cmp dword [rbx + KV_INTR], 0
        jne .w
        cmp byte [rsi], 0
        je .go
.w:     mov eax, 0x4002         ; stop when it takes interrupts
        vmread rdx, rax
        bts edx, 2
        vmwrite rax, rdx
.go:    clc
        ret
.open:  cmp byte [rsi], 0
        je .go
        stc
        ret

; vx_check: does this CPU have VT-x, and has the firmware left it on? CF = 1 if not, with
; rsi, edx = the line that says so. Changes rax rbx rcx rdx.
vx_check:
        mov eax, 1
        cpuid
        lea rsi, [vx_none]
        mov edx, vx_none_n
        bt ecx, 5
        jnc .no
        mov ecx, 0x3A           ; the firmware's switch: bit 0 locks it, bit 2 allows VT-x
        rdmsr
        test al, 1
        jnz .lock
        or eax, 5               ; not locked (a test machine): allow it, and lock
        wrmsr
        clc
        ret
.lock:  lea rsi, [vx_off]
        mov edx, vx_off_n
        test al, 4
        jnz .yes
.no:    stc
        ret
.yes:   clc
        ret

; vx_vmon: VT-x on, with interrupts off, and a fresh control block (VMCS) in use.
; CF = 1 if the CPU would not, with the CPU as it was and rsi, edx = the line that says so.
vx_vmon:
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
        clc
        ret
.nocs:  vmxoff
.noon:  call vx_cr
        lea rsi, [vx_noon]
        mov edx, vx_noon_n
        stc
        ret

; vx_ctls: the settings fields: those vx_try needs, plus r10d in the processor-based
; ones, r11d in those for entry and r9d in those for exit. r15d = what the CPU's EPT can.
; ZF = 0 if the CPU lacks a bit asked for.
vx_ctls:
        mov eax, 0x9            ; an interrupt or an NMI ends the guest
        mov ecx, 0x481
        call vx_ctl
        jne .r
        VMW 0x4000, rax
        mov eax, 1 << 31        ; there is a second set of settings
        or eax, r10d
        mov ecx, 0x482
        call vx_ctl
        jne .r
        VMW 0x4002, rax
        mov ecx, 0x48B
        rdmsr
        mov ecx, edx
        and ecx, 0x82           ; EPT, and the unrestricted guest
        cmp ecx, 0x82
        jne .r
        mov ecx, r14d           ; and what the caller asks for in r14d
        and ecx, edx
        cmp ecx, r14d
        jne .r
        or eax, r14d
        or eax, 0x82
        and eax, edx
        VMW 0x401E, rax
        mov ecx, 0x48C
        rdmsr
        mov r15d, eax
        and eax, 0x4040         ; EPT tables four deep, of memory that is cached
        cmp eax, 0x4040
        jne .r
        mov eax, 1 << 9         ; come back in 64-bit mode
        or eax, r9d
        mov ecx, 0x483
        call vx_ctl
        jne .r
        VMW 0x400C, rax
        mov eax, r11d
        mov ecx, 0x484
        call vx_ctl
        jne .r
        VMW 0x4012, rax
        xor eax, eax            ; ZF = 1: all there
.r:     ret

; vx_fixed: the fields with a fixed value (vx_tab), a guest's state among them.
; Changes rax rbx rdx.
vx_fixed:
        VMW 0x2800, -1          ; no second VMCS behind this one
        lea rbx, [vx_tab]
.t:     movzx eax, word [rbx]
        test eax, eax
        jz .r
        mov edx, [rbx + 2]
        vmwrite rax, rdx
        add rbx, 6
        jmp .t
.r:     ret

; vx_inv_all: the CPU forgets what it kept of any guest's page tables, if it can (r15d
; from vx_ctls). Changes rax rdx.
vx_inv_all:
        mov eax, r15d
        and eax, 1 << 20 | 1 << 26
        cmp eax, 1 << 20 | 1 << 26
        jne .r
        mov qword [vx_inv], 0
        mov qword [vx_inv + 8], 0
        mov eax, 2
        invept rax, [vx_inv]
.r:     ret

; vx_host: where to come back to, but for RIP and RSP: the control registers, the
; segments, the task register, both tables and where a SYSENTER would go, read from the
; CPU. Changes rax rbx rcx rdx rsi r12 r13 r14.
vx_host:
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
        ; the data segments (as selectors of ring 0), FS and GS as they lie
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
        ret

; vx_gput: the guest's state from the block at rbx into the VMCS: its segments, both
; tables, its control registers, EFER, RSP, RIP and RFLAGS. CR0's CD and NW and CR4's
; VMXE stay ours, as KVM keeps them; the guest reads its own values. Changes rax rcx
; rdx rsi r8 r9.
vx_gput:
        lea rsi, [rbx + KV_SREGS]
        lea r9, [vx_segi]
        xor ecx, ecx
.s:     movzx r8d, byte [r9 + rcx]
        add r8d, r8d            ; the step from ES's field to this segment's
        movzx edx, word [rsi + 12]
        lea eax, [r8 + 0x800]
        vmwrite rax, rdx
        mov edx, [rsi + 8]
        lea eax, [r8 + 0x4800]
        vmwrite rax, rdx
        mov rdx, [rsi]
        lea eax, [r8 + 0x6806]
        vmwrite rax, rdx
        call vx_ar
        lea eax, [r8 + 0x4814]
        vmwrite rax, rdx
        add rsi, 24
        inc ecx
        cmp ecx, 8
        jb .s
        mov rdx, [rbx + KV_SREGS + 192] ; the segment table
        mov eax, 0x6816
        vmwrite rax, rdx
        movzx edx, word [rbx + KV_SREGS + 200]
        mov eax, 0x4810
        vmwrite rax, rdx
        mov rdx, [rbx + KV_SREGS + 208] ; the interrupt table
        mov eax, 0x6818
        vmwrite rax, rdx
        movzx edx, word [rbx + KV_SREGS + 216]
        mov eax, 0x4812
        vmwrite rax, rdx
        mov rdx, [rbx + KV_SREGS + 224] ; CR0
        mov eax, 0x6004
        vmwrite rax, rdx
        and rdx, ~VX_CR0_OURS
        or rdx, 0x20
        mov eax, 0x6800
        vmwrite rax, rdx
        VMW 0x6000, VX_CR0_OURS | 0x20
        mov rax, [rbx + KV_SREGS + 232] ; CR2 lies in the CPU itself
        mov cr2, rax
        mov rdx, [rbx + KV_SREGS + 240] ; CR3
        mov eax, 0x6802
        vmwrite rax, rdx
        mov rdx, [rbx + KV_SREGS + 248] ; CR4
        mov eax, 0x6006
        vmwrite rax, rdx
        or rdx, 0x2000
        mov eax, 0x6804
        vmwrite rax, rdx
        VMW 0x6002, 0x2000
        mov rdx, [rbx + KV_SREGS + 264] ; EFER
        mov eax, 0x2806
        vmwrite rax, rdx
        mov rdx, [rbx + 48]
        mov eax, 0x681C
        vmwrite rax, rdx
        mov rdx, [rbx + 128]
        mov eax, 0x681E
        vmwrite rax, rdx
        mov rdx, [rbx + 136]
        or rdx, 2               ; RFLAGS bit 1 is always set
        mov eax, 0x6820
        vmwrite rax, rdx
        ret

; vx_ar: edx = the access rights VT-x wants for the struct kvm_segment at rsi. A
; segment not there is "unusable", as KVM does it. Changes eax.
%macro ARB 2
        movzx eax, byte [rsi + %1]
        and eax, 1
        shl eax, %2
        or edx, eax
%endmacro
vx_ar:  mov edx, 0x10000
        cmp byte [rsi + 22], 0
        jne .r
        cmp byte [rsi + 15], 0
        je .r
        movzx edx, byte [rsi + 14]      ; type
        and edx, 15
        or edx, 0x80                    ; there
        movzx eax, byte [rsi + 16]      ; its ring
        and eax, 3
        shl eax, 5
        or edx, eax
        ARB 18, 4                       ; s
        ARB 21, 12                      ; avl
        ARB 19, 13                      ; l
        ARB 17, 14                      ; db
        ARB 20, 15                      ; g
.r:     ret

; vx_gget: the guest's state from the VMCS back into the block at rbx, as vx_gput put it
; there. Changes rax rcx rdx rsi r8 r9.
%macro ARS 2
        bt edx, %1
        setc byte [rsi + %2]
%endmacro
vx_gget:
        lea rsi, [rbx + KV_SREGS]
        lea r9, [vx_segi]
        xor ecx, ecx
.s:     movzx r8d, byte [r9 + rcx]
        add r8d, r8d
        lea eax, [r8 + 0x800]
        vmread rdx, rax
        mov [rsi + 12], dx
        lea eax, [r8 + 0x4800]
        vmread rdx, rax
        mov [rsi + 8], edx
        lea eax, [r8 + 0x6806]
        vmread rdx, rax
        mov [rsi], rdx
        lea eax, [r8 + 0x4814]
        vmread rdx, rax
        mov eax, edx
        and eax, 15
        mov [rsi + 14], al
        mov eax, edx
        shr eax, 5
        and eax, 3
        mov [rsi + 16], al
        ARS 4, 18
        ARS 7, 15
        ARS 12, 21
        ARS 13, 19
        ARS 14, 17
        ARS 15, 20
        ARS 16, 22
        jnc .use
        mov byte [rsi + 15], 0  ; unusable: not there
.use:   mov byte [rsi + 23], 0
        add rsi, 24
        inc ecx
        cmp ecx, 8
        jb .s
        mov eax, 0x6816
        vmread rdx, rax
        mov [rbx + KV_SREGS + 192], rdx
        mov eax, 0x4810
        vmread rdx, rax
        mov [rbx + KV_SREGS + 200], dx
        mov eax, 0x6818
        vmread rdx, rax
        mov [rbx + KV_SREGS + 208], rdx
        mov eax, 0x4812
        vmread rdx, rax
        mov [rbx + KV_SREGS + 216], dx
        mov eax, 0x6800         ; CR0: the CPU's, but for the bits that are ours
        vmread rdx, rax
        and rdx, ~(VX_CR0_OURS | 0x20)
        mov rax, [rbx + KV_SREGS + 224]
        and eax, VX_CR0_OURS | 0x20
        or rdx, rax
        mov [rbx + KV_SREGS + 224], rdx
        mov rax, cr2
        mov [rbx + KV_SREGS + 232], rax
        mov eax, 0x6802
        vmread rdx, rax
        mov [rbx + KV_SREGS + 240], rdx
        mov eax, 0x6804         ; CR4, the same way
        vmread rdx, rax
        and rdx, ~0x2000
        mov rax, [rbx + KV_SREGS + 248]
        and eax, 0x2000
        or rdx, rax
        mov [rbx + KV_SREGS + 248], rdx
        mov eax, 0x2806
        vmread rdx, rax
        mov [rbx + KV_SREGS + 264], rdx
        mov eax, 0x681C
        vmread rdx, rax
        mov [rbx + 48], rdx
        mov eax, 0x681E
        vmread rdx, rax
        mov [rbx + 128], rdx
        mov eax, 0x6820
        vmread rdx, rax
        mov [rbx + 136], rdx
        ret

; kvm_sregs keeps the segments as cs ds es fs gs ss tr ldt; VT-x's fields go es cs ss
; ds fs gs ldtr tr. Each segment's place in VT-x's order:
vx_segi: db 1, 3, 0, 4, 5, 2, 7, 6

; vx_skip: the guest goes on behind the instruction that ended it, with no STI or
; MOV SS shadow left. Changes rax rcx rdx.
vx_skip:
        mov eax, 0x440C
        vmread rdx, rax         ; its length
        mov eax, 0x681E
        vmread rcx, rax
        add rdx, rcx
        vmwrite rax, rdx
        mov eax, 0x4824
        vmread rdx, rax
        and edx, ~3
        vmwrite rax, rdx
        ret

; vx_fps / vx_fpl: save or load the x87, SSE and AVX registers at rdi (64-byte aligned),
; with XSAVE when it is on. Change rax rdx.
vx_fps: mov rax, cr4
        bt eax, 18
        mov eax, -1
        mov edx, eax
        jnc .fx
        xsave [rdi]
        ret
.fx:    fxsave [rdi]
        ret
vx_fpl: mov rax, cr4
        bt eax, 18
        mov eax, -1
        mov edx, eax
        jnc .fx
        xrstor [rdi]
        ret
.fx:    fxrstor [rdi]
        ret

; vx_down: VT-x off, and the control registers as they were.
vx_down: vmxoff
        jmp vx_cr

; vx_leave: VT-x off, and the CPU as it was before a guest ran. Changes rax rbx rcx rdx.
vx_leave:
        call vx_down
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
        je .r
        mov gs, ax
        mov ecx, 0xC0000101
        mov eax, [vx_gsb]
        mov edx, [vx_gsb + 4]
        wrmsr
.r:     ret

; vx_cr: the control registers as they were.
vx_cr:  mov rax, [vx_cr4]
        mov cr4, rax
        mov rax, [vx_cr0]
        mov cr0, rax
        ret

; vx_ctl: eax = the bits wanted in a settings field, ecx = the register that says what
; the CPU allows (0x481 to 0x484). eax = the field: what must be 1 is, what may not be is
; not. ZF = 0 if a bit wanted may not be 1.
vx_ctl: mov r8d, eax
        cmp byte [vx_true], 0
        je .m
        add ecx, 0xC            ; 0x48D to 0x490: the same, with fewer bits that must be 1
.m:     rdmsr
        or eax, r8d
        and eax, edx
        mov ecx, eax
        and ecx, r8d
        cmp ecx, r8d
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
vx_vapic:       resb 4096       ; a vCPU's local APIC while it runs: the CPU reads and writes it
vx_gmem:        resb VX_PAGES * 4096    ; the guest's memory
vx_hfpu:        resb 1024       ; our x87, SSE and AVX registers while a vCPU runs (XSAVE)
vx_hmsr:        resq 5          ; our registers of vx_smsr while a guest's are in
vx_hxcr0:       resq 1          ; our XCR0 while a guest's is in
vx_didrun:      resb 1          ; 1: the guest has run in this vx_run
vx_blk:         resq 1          ; the vCPU vx_run runs (types.inc, KV_): vx_cpu, or 0
vx_flseen:      resd 1          ; the block's KV_FLUSH at the last flush
                alignb 64
vx_cpu:         resb KV_SIZE    ; our copy of the linux brick's vCPU block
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
vx_launched:    resb 1          ; 1: vx_run's guest has run since VMCLEAR: go in with VMRESUME
section .text
