; brightnessctl: the screen's backlight, with the words of the Linux tool of that name,
; so a key bound to it there works here too:
;   brightnessctl           says the level, in percent of full
;   brightnessctl b         the same for the status bar: three places wide, no %
;   brightnessctl s 60%     sets it to 60% of full
;   brightnessctl s +10%    10% of full brighter ("10%+" too)
;   brightnessctl s 10%-    10% of full darker; never below 1%, so the screen stays lit
; A number with no % counts in the chip's own steps. The level comes from /dev/backlight,
; as "now full", and a number written there sets it; the brick that drives the screen chip
; does it. With no such brick it says so and changes nothing.
; Build: nasm -f elf64 brightnessctl.asm -o brightnessctl.o && ld brightnessctl.o -o brightnessctl
default rel
section .text
global _start
_start: mov r15, rsp                    ; [r15] = how many words, [r15 + 8...] = the words
        lea rdi, [dev]
        mov esi, 2                      ; for reading and writing
        mov eax, 2                      ; open
        syscall
        test eax, eax
        js none
        mov r12d, eax
        mov edi, eax
        lea rsi, [val]
        mov edx, 31
        xor eax, eax                    ; read
        syscall
        test rax, rax
        jle none
        lea rsi, [val]
        call numb
        mov ebx, eax                    ; rbx = the level now
        call numb
        mov r14d, eax                   ; r14 = full
        test eax, eax
        jz none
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
        mov eax, ecx                    ; the level, in decimal
        lea rsi, [val + 31]
        mov ecx, 10
.dec:   xor edx, edx
        div ecx
        add dl, '0'
        dec rsi
        mov [rsi], dl
        test eax, eax
        jnz .dec
        lea rdx, [val + 31]
        sub rdx, rsi
        mov edi, r12d
        mov eax, 1                      ; write
        syscall
        test rax, rax
        jle none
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

; numb: eax = the number at rsi, which then is past the byte after it.
numb:   xor eax, eax
.d:     movzx ecx, byte [rsi]
        inc rsi
        sub ecx, '0'
        cmp ecx, 9
        ja .r
        imul eax, eax, 10
        add eax, ecx
        jmp .d
.r:     ret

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
dev:    db "/dev/backlight", 0
no:     db "brightnessctl: no Intel screen backlight here", 10
no_len  equ $ - no
how:    db "brightnessctl: say a level, as in: brightnessctl s 60%   s +10%   s 10%-", 10
how_len equ $ - how
section .bss
val:    resb 32
txt:    resb 8
