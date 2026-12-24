; wififrames: the wifi brick's frames in and out on this machine, for test/wififrames.py.
; Reads the card's and the network's addresses and whether the network has keys, and
; puts the brick on the network. Then records, each a kind, a length and bytes: 1 a
; frame the linux brick lends (WIRE), 2 a packet from the card, 4 a state to set, 5 what
; /etc/wifi holds (NETS), 6 a network's name to look up there (answer 0xFD, n = 1 if it
; is named), 7 the same as the network picked (answer 0xFB: whether a PMK came, whether
; the file's copy is wiped, then the PMK), 8 a whole buffer from the card, 9 the scan is
; over: join the network picked (answer 0xFA: the channel command, then the frame that
; asks to join), 14 START, at boot (0) or later (1), then one TICK. Writes
; each message the brick sends (its type, n, and the frame or the data word), and after
; a WIRE the ring entry it filled (0xFE, the frame's length, the TX command, the frame).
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
        lea rax, [inb + r15]
        mov [ine], rax
        lea rax, [outb]
        mov [outp], rax
        lea rax, [regs]
        mov [wf_regs], rax
        lea rsi, [inb]
        lea rdi, [wf_mac]
        movsd
        movsw
        lea rdi, [wf_bssid]
        movsd
        movsw
        lodsb
        mov [wf_aprsn], al
        mov byte [wf_apch], 36
        mov dword [wf_txq], 3
        mov [inp], rsi
        call wf_up
.rec:   mov rsi, [inp]
        cmp rsi, [ine]
        jae .end
        movzx eax, byte [rsi]
        movzx ecx, word [rsi + 1]
        add rsi, 3
        lea rdx, [rsi + rcx]
        mov [inp], rdx
        cmp al, 1
        je .wire
        cmp al, 2
        je .pkt
        cmp al, 5
        je .conf
        cmp al, 6
        je .known
        cmp al, 7
        je .pick
        cmp al, 8
        je .buf
        cmp al, 9
        je .join
        cmp al, 10
        je .fast
        cmp al, 11
        je .look
        cmp al, 12
        je .read
        cmp al, 13
        je .again
        cmp al, 14
        je .start
        mov al, [rsi]                   ; 4: the state
        mov [wf_state], al
        jmp .rec
.conf:  mov dword [msg], NETS
        mov [msg + 4], ecx
        mov [msg + 8], rsi
        mov qword [msg + 16], 0         ; not switched off
        mov byte [wf_have], 1           ; a card was found, and it sleeps
        mov byte [wf_state], 0
        lea rdi, [msg]
        call wifi
        jmp .rec
.start: mov al, [rsi]
        mov [booted], al
        mov byte [card], 1
        mov byte [wf_state], 0
        mov dword [msg], START
        lea rdi, [msg]
        call wifi
        mov dword [msg], TICK
        lea rdi, [msg]
        call wifi
        jmp .rec
.known: mov rbx, rsi
        call wf_known
        setnc cl
        movzx ecx, cl
        mov rdi, [outp]
        mov al, 0xFD
        stosb
        mov [rdi], cx
        add rdi, 10
        mov [outp], rdi
        jmp .rec
.pick:  mov rbx, rsi
        mov [wf_ssidn], ecx
        lea rdi, [wf_ssid]
        push rcx
        rep movsb
        pop rcx
        call wf_known
        mov [wf_pwp], rax
        mov dword [wf_apsc], 1
        call wf_pass
        mov rdi, [outp]
        mov al, 0xFB
        stosb
        mov word [rdi], 34
        add rdi, 2
        mov al, [wf_pmkok]
        stosb
        lea rsi, [wf_cfg]
        mov ecx, WF_CFGMAX
        xor eax, eax
.z:     or al, [rsi]
        inc rsi
        dec ecx
        jnz .z
        stosb
        lea rsi, [wf_pmk]
        mov ecx, 32
        rep movsb
        mov [outp], rdi
        jmp .rec
.join:  lea r12, [regs]
        call wf_found
        call wf_wide
        mov ebx, [wf_txw]
        and ebx, WF_TFDS - 1
        call wf_assoc
        shl ebx, 11
        lea rsi, [wf_txb + rbx]
        movzx ecx, word [rsi + 4]
        mov rdi, [outp]
        mov al, 0xFA
        stosb
        lea eax, [rcx + 32]
        mov [rdi], ax
        add rdi, 2
        push rsi
        push rcx
        lea rsi, [wf_phyx]
        mov ecx, 32
        rep movsb
        pop rcx
        pop rsi
        add rsi, 32
        rep movsb
        mov [outp], rdi
        jmp .rec
.pkt:   lea r12, [regs]
        mov ebx, [wf_txw]
        mov r13d, [wf_cmdw]
        call wf_packet
        cmp r13d, [wf_cmdw]
        je .pkt1
        and r13d, WF_CMDS - 1           ; it sent the firmware a command: its head and
        shl r13d, 11                    ; 16 bytes
        lea rsi, [wf_cmd + r13]
        mov rdi, [outp]
        mov al, 0xF7
        stosb
        mov word [rdi], 24
        add rdi, 2
        mov ecx, 24
        rep movsb
        mov [outp], rdi
.pkt1:  cmp ebx, [wf_txw]
        jne .txout                      ; and a frame out
        jmp .rec
.fast:  lea r12, [regs]                 ; 10: on the network: what wf_fast tells the firmware
        call wf_fast
        mov byte [wf_state], WF_ON
        mov rdi, [outp]
        mov al, 0xF9
        stosb
        mov word [rdi], 41
        add rdi, 2
        mov al, [wf_dok]
        stosb
        lea rsi, [wf_tlcx]
        mov ecx, 40
        rep movsb
        mov [outp], rdi
        jmp .rec
.look:  movzx ebx, word [rsi]           ; the card filled this many buffers, each with the
        add rsi, 2                      ; packet that follows: one look at them (wf_rx)
        sub ecx, 2
        xor edx, edx
        cld
.lk1:   cmp edx, ebx
        jae .lk2
        mov eax, edx
        shl eax, 12
        lea rdi, [wf_rb + rax]
        push rsi
        push rcx
        rep movsb
        pop rcx
        pop rsi
        lea eax, [rdx + 1]
        mov [wf_used + rdx * 4], ax
        inc edx
        jmp .lk1
.lk2:   mov [wf_stts], bx
        mov dword [wf_rxr], 0
.read:  mov ebx, [wf_lent]              ; the linux brick reads what was lent: each FRAME
.rd1:   test ebx, ebx                   ; passes the wifi brick. Then one more look
        jz .again
        mov dword [msg], FRAME
        lea rax, [wf_eth]
        mov [msg + 8], rax
        lea rdi, [msg]
        push rsi
        push rcx
        call wifi
        pop rcx
        pop rsi
        dec ebx
        jmp .rd1
.again: lea r12, [regs]                 ; one more look, with nothing read in between
        call wf_rx
        mov rdi, [outp]
        mov al, 0xF6
        stosb
        xor eax, eax
        stosw
        mov [outp], rdi
        jmp .rec
.buf:   lea rdi, [rbuf]                 ; a whole buffer from the card: packets in a row
        push rcx
        mov ecx, 4096
        xor eax, eax
        rep stosb
        pop rcx
        lea rdi, [rbuf]
        rep movsb
        lea rsi, [rbuf]
        lea r12, [regs]
        call wf_buffer
        jmp .rec
.wire:  mov dword [msg], WIRE
        mov [msg + 4], ecx
        mov [msg + 8], rsi
        mov ebx, [wf_txw]
        mov r13d, [wf_dw]
        lea rdi, [msg]
        call wifi
        cmp r13d, [wf_dw]
        jne .dwire
        cmp ebx, [wf_txw]
        je .rec
.txout: shl ebx, 11
        lea rsi, [wf_txb + rbx]
        mov rdi, [outp]
        mov al, 0xFE
        stosb
        movzx ecx, word [rsi + 4]
        mov [rdi], cx
        add rdi, 2
        add ecx, 32
        rep movsb
        mov [outp], rdi
        jmp .rec
.dwire: and r13d, WF_DTFDS - 1          ; it went on the data ring: its TX command, head, fill
        mov ebx, r13d                   ; and data, then the two pieces' lengths
        shl r13d, 11
        lea rsi, [wf_dtxb + r13]
        mov rdi, [outp]
        mov al, 0xF8
        stosb
        movzx ecx, word [rsi + 4]
        add ecx, 34
        lea eax, [rcx + 4]
        mov [rdi], ax
        add rdi, 2
        rep movsb
        shl ebx, 8
        mov ax, [wf_dtr + rbx + 2]
        stosw
        mov ax, [wf_dtr + rbx + 12]
        stosw
        mov [outp], rdi
        jmp .rec
.end:   mov eax, 1
        mov edi, 1
        lea rsi, [outb]
        mov rdx, [outp]
        sub rdx, rsi
        syscall
        mov eax, 60
        xor edi, edi
        syscall
; send: note the message at outp
send:   push rsi
        push rdi
        push rcx
        mov eax, edi
        mov ecx, esi
        mov rdi, [outp]
        stosb
        mov [rdi], cx
        add rdi, 2
        cmp al, FRAME
        jne .word
        mov rsi, rdx
        rep movsb
        jmp .out
.word:  mov [rdi], rdx
        add rdi, 8
        cmp al, SENT
        jne .out
        mov ecx, r8d
        shr ecx, 24                     ; the network's signal riding on a SENT: a record
        jz .out                         ; of its own
        mov byte [rdi], 0xF5
        mov [rdi + 1], cx
        add rdi, 3
.out:   mov [outp], rdi
        pop rcx
        pop rdi
        pop rsi
        xor eax, eax
        ret
pci:    mov eax, -1
        cmp byte [card], 0
        je .r
        xor eax, eax
        test cl, cl
        jnz .r
        mov eax, 0x77408086     ; the card is there, with no list of capabilities
.r:     ret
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
booted:   resb 1                ; as the base has it: 1 once Brix OS runs
card:     resb 1                ; 1: pci finds the card
pml4:   resq 512
regs:   resb 65536
inb:    resb 400000
outb:   resb 400000
inp:    resq 1
ine:    resq 1
outp:   resq 1
msg:    resb 32
rbuf:   resb 4096
