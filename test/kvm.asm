; kvm: a guest machine through /dev/kvm, as a program on Linux makes one. The guest is
; 16-bit code at its address 0x1000: it writes "4" (2 + 2) to a serial port, reads a
; byte from the port, which this program answers with "K", writes that, then a new line,
; and stops (HLT). It prints "kvm right: 4K", or "kvm: no VT-x" where the CPU has none,
; or "kvm: step X wrong" at the first that goes wrong.
; Build: nasm -f elf64 kvm.asm -o kvm.o && ld kvm.o -o kvm
default rel

%macro STEP 2                           ; its letter, and the jump that means wrong
        mov bl, %1
        %2 wrong
%endmacro
%macro IOCTL 3                          ; fd (a register or memory), call, argument
        mov edi, %1
        mov esi, %2
        mov rdx, %3
        mov eax, 16
        syscall
%endmacro

section .text
global _start
_start:
        lea rdi, [dev]
        mov esi, 0x80002                ; O_RDWR, O_CLOEXEC
        mov eax, 2
        syscall
        cmp eax, -19                    ; ENODEV: no VT-x here
        je novmx
        test eax, eax
        STEP 'a', js
        mov [kvm], eax
        IOCTL [kvm], 0xAE00, 0          ; KVM_GET_API_VERSION
        cmp eax, 12
        STEP 'b', jne
        IOCTL [kvm], 0xAE01, 0          ; KVM_CREATE_VM
        test eax, eax
        STEP 'c', js
        mov [vm], eax

        xor edi, edi                    ; the guest's memory: 64 KiB from its address 0
        mov esi, 0x10000
        mov edx, 3                      ; read, write
        mov r10d, 0x22                  ; private, anonymous
        mov r8, -1
        xor r9d, r9d
        mov eax, 9
        syscall
        test rax, rax
        STEP 'd', js
        mov [mem], rax
        lea rdi, [rax + 0x1000]
        lea rsi, [guest]
        mov ecx, guest_len
        rep movsb
        mov rax, [mem]
        mov [region + 24], rax
        lea rax, [region]
        IOCTL [vm], 0x4020AE46, rax     ; KVM_SET_USER_MEMORY_REGION
        test eax, eax
        STEP 'e', jnz

        IOCTL [vm], 0xAE41, 0           ; KVM_CREATE_VCPU
        test eax, eax
        STEP 'f', js
        mov [vcpu], eax
        IOCTL [kvm], 0xAE04, 0          ; KVM_GET_VCPU_MMAP_SIZE
        cmp eax, 4096
        STEP 'g', jb
        xor edi, edi                    ; kvm_run
        mov esi, eax
        mov edx, 3
        mov r10d, 1                     ; shared
        mov r8d, [vcpu]
        xor r9d, r9d
        mov eax, 9
        syscall
        test rax, rax
        STEP 'h', js
        mov [run], rax

        lea rax, [sregs]                ; code and data from address 0
        IOCTL [vcpu], 0x8138AE83, rax    ; KVM_GET_SREGS
        test eax, eax
        STEP 'i', jnz
        mov qword [sregs], 0            ; cs: base 0,
        mov word [sregs + 12], 0        ; selector 0
        lea rax, [sregs]
        IOCTL [vcpu], 0x4138AE84, rax    ; KVM_SET_SREGS
        test eax, eax
        STEP 'j', jnz
        mov qword [regs], 2             ; rax
        mov qword [regs + 8], 2         ; rbx
        mov qword [regs + 128], 0x1000  ; rip
        mov qword [regs + 136], 2       ; rflags
        lea rax, [regs]
        IOCTL [vcpu], 0x4090AE82, rax    ; KVM_SET_REGS
        test eax, eax
        STEP 'k', jnz

.go:    IOCTL [vcpu], 0xAE80, 0          ; KVM_RUN
        cmp eax, -4                     ; EINTR: again
        je .go
        test eax, eax
        STEP 'l', jnz
        mov r12, [run]
        mov eax, [r12 + 8]              ; why it stopped
        cmp eax, 5                      ; HLT
        je .hlt
        cmp eax, 2                      ; a port
        STEP 'm', jne
        cmp word [r12 + 34], 0x3F8
        STEP 'n', jne
        cmp byte [r12 + 33], 1          ; one byte
        STEP 'o', jne
        mov rax, [r12 + 40]             ; where its data is in kvm_run
        add rax, r12
        cmp byte [r12 + 32], 0          ; in: the program answers
        je .in
        movzx ecx, byte [rax]
        mov edx, [outn]
        cmp edx, 8
        STEP 'p', jae
        lea rdi, [out]
        mov [rdi + rdx], cl
        inc dword [outn]
        jmp .go
.in:    mov byte [rax], 'K'
        jmp .go

.hlt:   lea rax, [regs]                 ; the guest stopped behind its HLT
        IOCTL [vcpu], 0x8090AE81, rax    ; KVM_GET_REGS
        test eax, eax
        STEP 'q', jnz
        cmp qword [regs + 128], 0x1000 + guest_len
        STEP 'r', jne
        cmp dword [outn], 3
        STEP 's', jne
        cmp word [out], '4K'
        STEP 't', jne
        cmp byte [out + 2], 10
        STEP 'u', jne
        lea rsi, [good]
        mov edx, good_len
        jmp say

novmx:  lea rsi, [none]
        mov edx, none_len
        jmp say
wrong:  mov [badl], bl
        lea rsi, [bad]
        mov edx, bad_len
say:    mov edi, 1
        mov eax, 1
        syscall
        xor edi, edi
        mov eax, 60
        syscall

section .data
dev:    db "/dev/kvm", 0
guest:  db 0xBA, 0xF8, 0x03             ; mov dx, 0x3F8
        db 0x00, 0xD8                   ; add al, bl
        db 0x04, '0'                    ; add al, '0'
        db 0xEE                         ; out dx, al
        db 0xEC                         ; in al, dx
        db 0xEE                         ; out dx, al
        db 0xB0, 10                     ; mov al, 10
        db 0xEE                         ; out dx, al
        db 0xF4                         ; hlt
guest_len equ $ - guest
region: dd 0, 0                         ; slot 0, no flags
        dq 0, 0x10000, 0                ; the guest's address, the length, ours
good:   db "kvm right: 4K", 10
good_len equ $ - good
none:   db "kvm: no VT-x", 10
none_len equ $ - none
bad:    db "kvm: step "
badl:   db "? wrong", 10
bad_len equ $ - bad
section .bss
kvm:    resd 1
vm:     resd 1
vcpu:   resd 1
outn:   resd 1
mem:    resq 1
run:    resq 1
out:    resb 8
regs:   resb 144
sregs:  resb 312
