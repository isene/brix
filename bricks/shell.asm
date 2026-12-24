; shell: gathers KEYs into a line and runs it as a command.
SH_MAX  equ 200                 ; the longest line

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
shell_hears equ bit(START) | bit(KEY) | bit(FAULT)
shell_sends equ bit(TEXT) | bit(CLEAR)
shell_lines equ 0
shell:
        mov eax, [rdi]
        cmp eax, KEY
        je .key
        cmp eax, FAULT
        je .fault
        cmp eax, START
        jne .ret
        lea rsi, [sh_hello]
        mov edx, sh_hello_len
        call print
        jmp sh_prompt
.key:   mov eax, [rdi + 4]
        mov cl, [sh_last]
        mov [sh_last], al
        cmp al, 10
        jne .notlf
        cmp cl, 13
        je .ret                 ; the LF of a CR LF pair
        jmp .enter
.notlf: cmp al, 13
        je .enter
        cmp al, 8
        je .back
        cmp al, 127
        je .back
        cmp al, ' '
        jb .ret
        cmp al, '~'
        ja .ret
        mov ecx, [sh_len]
        cmp ecx, SH_MAX
        jae .ret
        mov [sh_line + rcx], al
        inc dword [sh_len]
        movzx edx, al           ; echo it
        mov edi, TEXT
        mov esi, 1
        jmp send
.back:  cmp dword [sh_len], 0
        je .ret
        dec dword [sh_len]
        lea rsi, [sh_rubout]
        mov edx, 3
        jmp print
.enter: lea rsi, [sh_nl]
        mov edx, 1
        call print
        call sh_run
        mov dword [sh_len], 0
        jmp sh_prompt
.fault: mov dword [sh_len], 0   ; the base said which brick broke: drop the
        jmp sh_prompt           ; half-typed line and ask again
.ret:   ret

sh_prompt:
        lea rsi, [sh_ps]
        mov edx, 6
        jmp print

; Run the line: find its first word in the command table.
sh_run: xor ecx, ecx
.w:     cmp ecx, [sh_len]
        jae .end
        cmp byte [sh_line + rcx], ' '
        je .end
        inc ecx
        jmp .w
.end:   test ecx, ecx
        jz .ret
        mov r9d, ecx            ; the first word's length
        lea r8, [sh_table]
.entry: movzx eax, byte [r8]
        test eax, eax
        jz .unknown
        cmp eax, r9d
        jne .skip
        lea rsi, [r8 + 1]
        lea rdi, [sh_line]
        mov ecx, eax
        repe cmpsb
        jne .skip
        jmp [r8 + rax + 1]
.skip:  lea r8, [r8 + rax + 9]
        jmp .entry
.unknown:
        push r9
        lea rsi, [sh_what]
        mov edx, sh_what_len
        call print
        pop rdx
        lea rsi, [sh_line]
        call print
        lea rsi, [sh_nl]
        mov edx, 1
        jmp print
.ret:   ret

sh_table:                       ; a length byte, the name, then where it runs
        db 4, "help"
        dq sh_help
        db 6, "bricks"
        dq sh_bricks
        db 3, "mem"
        dq sh_mem
        db 4, "echo"
        dq sh_echo
        db 5, "clear"
        dq sh_clear
        db 6, "reboot"
        dq sh_reboot
        db 3, "off"
        dq sh_off
        db 0

sh_help:
        lea rsi, [sh_help_text]
        mov edx, sh_help_len
        jmp print

sh_bricks:                      ; every brick, one per line
        push rbx
        push r12
        lea rbx, [brick_names]
        xor r12d, r12d
.b:     movzx edx, byte [rbx]
        lea rsi, [rbx + 1]
        lea rbx, [rbx + rdx + 1]
        call print
        cmp byte [unplugged + r12], 0
        je .nl
        lea rsi, [sh_off_text]
        mov edx, sh_off_len
        call print
.nl:    lea rsi, [sh_nl]
        mov edx, 1
        call print
        inc r12d
        cmp r12d, NBRICKS
        jb .b
        pop r12
        pop rbx
        ret

sh_mem:                         ; add up what UEFI marked usable: types 1 to 4 and 7
        xor eax, eax
        lea rsi, [mm_buf]
        mov rcx, [mm_size]
        add rcx, rsi
.m:     cmp rsi, rcx
        jae .sum
        mov edx, [rsi]
        cmp edx, 7
        je .add
        dec edx
        cmp edx, 3
        ja .next
.add:   add rax, [rsi + 24]
.next:  add rsi, [mm_dsize]
        jmp .m
.sum:   shr rax, 8              ; 4 KiB pages to MiB
        mov ecx, 10
        call sh_num
        lea rsi, [sh_mib]
        mov edx, sh_mib_len
        jmp print

sh_echo:
        mov edx, [sh_len]
        sub edx, 5
        jbe .nl
        lea rsi, [sh_line + 5]
        call print
.nl:    lea rsi, [sh_nl]
        mov edx, 1
        jmp print

sh_clear:
        mov edi, CLEAR
        xor esi, esi
        jmp send

sh_reboot:
        xor edi, edi
        jmp power

sh_off: mov edi, 2
        jmp power

; Print rax in base ecx (10 or 16).
sh_num: lea rsi, [sh_digits + 24]
.d:     xor edx, edx
        div rcx
        mov dl, [sh_hex + rdx]
        dec rsi
        mov [rsi], dl
        test rax, rax
        jnz .d
        lea rdx, [sh_digits + 24]
        sub rdx, rsi
        jmp print

sh_hello:       db "Brix OS ", VERSION, 10
sh_hello_len    equ $ - sh_hello
sh_help_text:   db "help bricks mem echo clear reboot off", 10
sh_help_len     equ $ - sh_help_text
sh_what:        db "unknown command: "
sh_what_len     equ $ - sh_what
sh_off_text:    db " (unplugged)"
sh_off_len      equ $ - sh_off_text
sh_mib:         db " MiB of memory", 10
sh_mib_len      equ $ - sh_mib
sh_ps:          db "slop> "
sh_rubout:      db 8, " ", 8
sh_nl:          db 10
sh_hex:         db "0123456789abcdef"

section .bss
sh_len:         resd 1
sh_last:        resb 1
sh_line:        resb SH_MAX + 24
sh_digits:      resb 24
section .text
