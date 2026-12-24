; keeplog: copy Brix OS's log (/proc/log) to /var/log/last.log, so what happened before a
; shutdown or a restart can be read after it. reboot and poweroff call it before they
; save the files. A step that fails ends it; nothing is said. Changes rax, rcx, rdx,
; rsi, rdi, r11, r12 and r13.
KL_MAX  equ 16384
keeplog:
        lea rdi, [kl_var]
        mov esi, 0o755
        mov eax, 83                     ; mkdir /var and /var/log; there already is fine
        syscall
        lea rdi, [kl_dir]
        mov esi, 0o755
        mov eax, 83
        syscall
        lea rdi, [kl_log]
        xor esi, esi
        mov eax, 2                      ; open the log
        syscall
        test eax, eax
        js .r
        mov r12d, eax
        xor r13d, r13d                  ; r13 = bytes read so far
.rd:    mov edx, KL_MAX
        sub edx, r13d
        jz .got
        lea rsi, [kl_buf]
        add rsi, r13
        mov edi, r12d
        xor eax, eax                    ; read
        syscall
        test rax, rax
        jle .got
        add r13, rax
        jmp .rd
.got:   mov edi, r12d
        mov eax, 3                      ; close
        syscall
        test r13d, r13d
        jz .r
        lea rdi, [kl_out]
        mov esi, 0o1101                 ; for writing, made if missing, cut to nothing
        mov edx, 0o600                  ; yours alone: a log can name your networks
        mov eax, 2
        syscall
        test eax, eax
        js .r
        mov r12d, eax
        mov edi, eax
        lea rsi, [kl_buf]
        mov edx, r13d
        mov eax, 1                      ; write
        syscall
        mov edi, r12d
        mov eax, 3
        syscall
.r:     ret
section .rodata
kl_var: db "/var", 0
kl_dir: db "/var/log", 0
kl_log: db "/proc/log", 0
kl_out: db "/var/log/last.log", 0
section .bss
kl_buf: resb KL_MAX
section .text
