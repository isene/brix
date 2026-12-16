; wifikeys: the wifi brick's wf_eapol on this machine, for test/wifikeys.py. Reads the
; card's and the network's addresses, the network's cipher, the PMK, our nonce, then
; message 1 and message 3 (each after its length); writes message 2 and message 4 (each
; after its length, then the state after it) and the two SEC_KEY_CMDs. Then, on the
; network, a message with a new group key: writes the answer and its state, the frame's
; flags, the group's SEC_KEY_CMD, the key's number and the count of frames to all.
BITS 64
DEFAULT ABS
%include "types.inc"
PHYS equ 0
global _start
section .text
_start:
        xor r15d, r15d
.rd:    xor eax, eax
        xor edi, edi
        lea rsi, [inb + r15]
        mov edx, 65536
        syscall
        test rax, rax
        jle .go
        add r15, rax
        jmp .rd
.go:    cld
        lea rsi, [inb]
        lea rdi, [wf_mac]
        movsd
        movsw
        lea rdi, [wf_bssid]
        movsd
        movsw
        lodsd
        mov [wf_apgc], eax
        lea rdi, [wf_pmk]
        mov ecx, 32
        rep movsb
        lea rdi, [wf_snon]
        mov ecx, 32
        rep movsb
        mov [m3p], rsi
        lea r12, [regs]
        lea rbx, [outb]
        ; message 1
        mov rsi, [m3p]
        movzx ecx, word [rsi]
        add rsi, 2
        lea rdi, [rsi + rcx]
        mov [m3p], rdi
        mov byte [wf_state], WF_END - 4 ; the row that waits for key messages
        call wf_eapol
        mov edx, 0
        call take
        ; message 3
        mov rsi, [m3p]
        movzx ecx, word [rsi]
        add rsi, 2
        lea rdi, [rsi + rcx]
        mov [m3p], rdi
        mov byte [wf_state], WF_END - 4 ; the row that waits for key messages
        call wf_eapol
        mov edx, 1
        call take
        lea rsi, [wf_ptkx]
        mov rdi, rbx
        mov ecx, 160
        rep movsb
        mov rbx, rdi
        ; a new group key, on the network
        mov rsi, [m3p]
        movzx ecx, word [rsi]
        add rsi, 2
        lea rdi, [rsi + rcx]
        mov byte [wf_state], WF_ON
        mov byte [wf_aprsn], 1
        mov qword [wf_gpn], 77
        call wf_rekey
        mov edx, 2
        call take
        mov ax, [wf_txb + 2 * 2048 + 6]
        mov [rbx], ax
        add rbx, 2
        lea rsi, [wf_gtkx]
        mov rdi, rbx
        mov ecx, 80
        rep movsb
        mov al, [wf_gid]
        stosb
        mov rax, [wf_gpn]
        stosq
        mov rbx, rdi
        mov eax, 1
        mov edi, 1
        lea rsi, [outb]
        mov rdx, rbx
        sub rdx, rsi
        syscall
        mov eax, 60
        xor edi, edi
        syscall
; take: copy ring entry edx's frame and the state to rbx
take:   mov eax, edx
        shl eax, 11
        lea rsi, [wf_txb + rax]
        movzx ecx, word [rsi + 4]
        cmp edx, [wf_txw]
        jb .has
        xor ecx, ecx
.has:   mov [rbx], cx
        add rbx, 2
        add rsi, 32
        mov rdi, rbx
        rep movsb
        mov al, [wf_state]
        stosb
        mov rbx, rdi
        ret
send:   xor eax, eax
        ret
pci:    mov eax, -1
        ret
phys:   ret
tick_want: ret
msi_on: or eax, -1
        ret
print:  mov eax, 1
        mov edi, 2
        syscall
        ret
%include "bricks/wifi.asm"
section .bss
files_at: resq 1
files_n:  resq 1
booted:   resb 1
pml4:   resq 512
regs:   resb 65536
inb:    resb 70000
outb:   resb 4096
m3p:    resq 1
