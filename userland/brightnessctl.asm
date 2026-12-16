; brightnessctl: the screen's backlight, with the words of the Linux tool of that name,
; so a key bound to it there works here too:
;   brightnessctl           says the level, in percent of full
;   brightnessctl b         the same for the status bar: three places wide, no %
;   brightnessctl s 60%     sets it to 60% of full
;   brightnessctl s +10%    10% of full brighter ("10%+" too)
;   brightnessctl s 10%-    10% of full darker; never below 1%, so the screen stays lit
; A number with no % counts in the chip's own steps. It writes the Intel screen chip's
; backlight register (0xC8258; full is what 0xC8254 holds) through /dev/pci and
; /dev/mem. On another chip, or none, it says so and changes nothing.
; Build: nasm -f elf64 brightnessctl.asm -o brightnessctl.o && ld brightnessctl.o -o brightnessctl
default rel
BL_MAX  equ 0xC8254
BL_NOW  equ 0xC8258
CHIP    equ 2 << 11                     ; device 00:02.0 in /dev/pci
section .text
global _start
_start: mov r15, rsp                    ; [r15] = how many words, [r15 + 8...] = the words
        lea rdi, [pci]
        xor esi, esi
        mov eax, 2                      ; open
        syscall
        test eax, eax
        js none
        mov r12d, eax
        mov r10d, CHIP
        call rd4
        cmp ax, 0x8086                  ; Intel's
        jne none
        mov r10d, CHIP | 0x08
        call rd4
        shr eax, 24
        cmp eax, 3                      ; a screen chip
        jne none
        mov r10d, CHIP | 0x10
        call rd4
        mov r13d, eax
        mov r10d, CHIP | 0x14
        call rd4
        shl rax, 32
        or r13, rax
        and r13, -16                    ; r13 = where its registers are
        jz none
        mov edi, r12d
        mov eax, 3                      ; close
        syscall
        lea rdi, [mem]
        mov esi, 2                      ; for reading and writing
        mov eax, 2
        syscall
        test eax, eax
        js none
        mov r12d, eax
        lea r10, [r13 + BL_MAX]
        call rd4
        mov r14d, eax                   ; r14 = full
        test eax, eax
        jz none
        lea r10, [r13 + BL_NOW]
        call rd4
        mov ebx, eax                    ; rbx = the level now
        cmp ebx, r14d
        ja none                         ; not a level: not these registers
        cmp qword [r15], 3
        jb tell                         ; no level given: say the one it has
        mov rsi, [r15 + 24]             ; the level's word
        xor r8d, r8d                    ; r8: 0 to that level, 1 brighter, -1 darker
        mov al, [rsi]
        cmp al, '+'
        jne .m
        inc r8d
        inc rsi
        jmp .num
.m:     cmp al, '-'
        jne .num
        dec r8d
        inc rsi
.num:   xor ecx, ecx                    ; rcx = the number
        movzx eax, byte [rsi]
        sub eax, '0'
        cmp eax, 9
        ja usage                        ; it must start with a digit
.dig:   movzx eax, byte [rsi]
        sub eax, '0'
        cmp eax, 9
        ja .end
        imul rcx, rcx, 10
        add rcx, rax
        cmp rcx, 100000000
        ja usage
        inc rsi
        jmp .dig
.end:   mov rax, rcx
        cmp byte [rsi], '%'
        jne .dir
        inc rsi
        mul r14                         ; percent of full
        mov ecx, 100
        div rcx
.dir:   cmp byte [rsi], '+'
        jne .d2
        mov r8d, 1
.d2:    cmp byte [rsi], '-'
        jne .calc
        mov r8d, -1
.calc:  test r8d, r8d
        jz .clamp
        js .down
        add rax, rbx
        jmp .clamp
.down:  mov rcx, rax
        mov rax, rbx
        sub rax, rcx                    ; may go below nothing: the floor takes it
.clamp: mov rcx, rax
        mov eax, r14d
        xor edx, edx
        mov edi, 100
        div edi                         ; the floor: 1% of full, one step at least
        test eax, eax
        jnz .fl
        inc eax
.fl:    cmp rcx, rax
        jge .top
        mov rcx, rax
.top:   cmp rcx, r14
        jle .set
        mov rcx, r14
.set:   mov ebx, ecx
        mov [val], ecx
        mov edi, r12d
        lea rsi, [val]
        mov edx, 4
        lea r10, [r13 + BL_NOW]
        mov eax, 18                     ; pwrite
        syscall
        cmp rax, 4
        jne none
tell:   mov eax, ebx                    ; say the level in percent, rounded
        mov ecx, 100
        mul rcx
        mov ecx, r14d
        shr ecx, 1
        add rax, rcx
        xor edx, edx
        div r14
        lea rdi, [txt + 7]
        mov byte [rdi], 10
        cmp qword [r15], 2
        jne .pc
        mov rcx, [r15 + 16]
        cmp word [rcx], 'b'             ; with its 0
        jne .pc
        mov word [txt + 4], '  '        ; blanks before a short number
        jmp .ten
.pc:    dec rdi
        mov byte [rdi], '%'
.ten:   mov ecx, 10
.say:   xor edx, edx
        div ecx
        add dl, '0'
        dec rdi
        mov [rdi], dl
        test eax, eax
        jnz .say
        cmp byte [txt + 4], 0           ; the bar's: from its first place on
        je .out
        lea rax, [txt + 4]
        cmp rdi, rax
        cmova rdi, rax
.out:   mov rsi, rdi
        lea rdx, [txt + 8]
        sub rdx, rdi
        mov eax, 1
        mov edi, 1
        syscall
        xor edi, edi
        mov eax, 60
        syscall

; rd4: eax = the four bytes at place r10 of the file r12 has open.
rd4:    mov edi, r12d
        lea rsi, [val]
        mov edx, 4
        mov eax, 17                     ; pread
        syscall
        cmp rax, 4
        jne none
        mov eax, [val]
        ret

usage:  lea rsi, [how]
        mov edx, how_len
        jmp fail
none:   lea rsi, [no]
        mov edx, no_len
fail:   mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall
section .rodata
pci:    db "/dev/pci", 0
mem:    db "/dev/mem", 0
no:     db "brightnessctl: no Intel screen backlight here", 10
no_len  equ $ - no
how:    db "brightnessctl: say a level, as in: brightnessctl s 60%   s +10%   s 10%-", 10
how_len equ $ - how
section .bss
val:    resd 1
txt:    resb 8
