; stty: shows and changes how the terminal on stdin treats keys and output.
;   stty            its speed and size, and the settings that differ from a new terminal's
;   stty -a         every setting
;   stty -g         the settings as one word; stty takes that word back to restore them
;   stty size       rows and columns
;   stty raw, -raw or cooked, sane, [-]echo, [-]icanon, [-]isig, [-]icrnl, [-]opost and
;                   the other flags -a shows, min N, time N, rows N, cols N
; Build: nasm -f elf64 stty.asm -o stty.o && ld stty.o -o stty
default rel
section .text
global _start

TCGETS  equ 0x5401
TCSETS  equ 0x5402
TIOCGWINSZ equ 0x5413
TIOCSWINSZ equ 0x5414
CC      equ 17                  ; where c_cc starts in struct termios
VEOF    equ 4
VTIME   equ 5
VMIN    equ 6

; rbx: bit 0 = the settings changed, bit 1 = the size changed. r12 = arguments left,
; r13 = the next one, r14 = the one at hand, r15 = where output goes in ob.
_start: lea r15, [ob]
        mov eax, 16             ; ioctl(0, TCGETS)
        xor edi, edi
        mov esi, TCGETS
        lea rdx, [tio]
        syscall
        test rax, rax
        js notty
        mov eax, 16             ; the size; it stays 0 0 if the terminal has none
        xor edi, edi
        mov esi, TIOCGWINSZ
        lea rdx, [ws]
        syscall
        xor ebx, ebx
        mov r12, [rsp]
        lea r13, [rsp + 16]
        dec r12
        jnz .next
        call show
        jmp done
.next:  test r12, r12
        jz .apply
        mov rsi, [r13]
        add r13, 8
        dec r12
        call one
        jmp .next
.apply: test bl, 1
        jz .size
        mov eax, 16
        xor edi, edi
        mov esi, TCSETS
        lea rdx, [tio]
        syscall
        test rax, rax
        js noset
.size:  test bl, 2
        jz done
        mov eax, 16
        xor edi, edi
        mov esi, TIOCSWINSZ
        lea rdx, [ws]
        syscall
done:   call flush
        mov eax, 60
        xor edi, edi
        syscall

; one: rsi = an argument. A word from the words table, a saved word (it has a colon), or
; a flag's name, with - in front to turn it off.
one:    mov r14, rsi
        lea rbp, [words]
.w:     mov rdi, [rbp]
        test rdi, rdi
        jz .saved
        mov rsi, r14
        call streq
        je .hit
        add rbp, 16
        jmp .w
.hit:   jmp [rbp + 8]
.saved: mov rsi, r14
.c:     lodsb
        cmp al, ':'
        je restore
        test al, al
        jnz .c
        mov rsi, r14            ; a flag
        xor edx, edx            ; 1: turn it off
        cmp byte [rsi], '-'
        jne .f0
        inc rsi
        inc edx
.f0:    mov r8, rsi
        lea rbp, [flags]
.f:     cmp byte [rbp], 0
        je bad
        mov rsi, r8
        mov rdi, rbp
        call streq
        je .flag
        add rbp, 12
        jmp .f
.flag:  movzx ecx, byte [rbp + 8]
        movzx eax, word [rbp + 10]
        lea rdi, [tio]
        or bl, 1
        test edx, edx
        jnz .off
        or [rdi + rcx], eax
        ret
.off:   not eax
        and [rdi + rcx], eax
        ret

raw:    and dword [tio], ~0x3DFF        ; no break, parity, strip, CR or flow handling
        and dword [tio + 4], ~1         ; output as it is
        and dword [tio + 12], ~7        ; no signals, no lines
        mov byte [tio + CC + VMIN], 1
        mov byte [tio + CC + VTIME], 0
        or bl, 1
        ret

cooked: or dword [tio], 0x500           ; icrnl ixon
        or dword [tio + 4], 1           ; opost
        or dword [tio + 12], 3          ; isig icanon
        mov byte [tio + CC + VEOF], 4   ; ^D
        or bl, 1
        ret

sane:   lea rsi, [tio0]
        lea rdi, [tio]
        mov ecx, 36
        rep movsb
        or bl, 1
        ret

set_min:
        call argnum
        mov [tio + CC + VMIN], al
        or bl, 1
        ret
set_time:
        call argnum
        mov [tio + CC + VTIME], al
        or bl, 1
        ret
set_rows:
        call argnum
        mov [ws], ax
        or bl, 2
        ret
set_cols:
        call argnum
        mov [ws + 2], ax
        or bl, 2
        ret

; argnum: eax = the next argument, a number. r14 points at it, for the error.
argnum: test r12, r12
        jz bad
        mov rsi, [r13]
        add r13, 8
        dec r12
        mov r14, rsi
        xor eax, eax
        cmp byte [rsi], 0
        je bad
.d:     movzx ecx, byte [rsi]
        test ecx, ecx
        jz .r
        sub ecx, '0'
        cmp ecx, 9
        ja bad
        imul eax, eax, 10
        add eax, ecx
        inc rsi
        jmp .d
.r:     ret

; restore: r14 = a word from stty -g: four flag words, then the control characters, in
; hex with colons between. It goes into a copy first, so a bad word changes nothing.
restore:
        lea rsi, [tio]
        lea rdi, [tmp]
        mov ecx, 36
        rep movsb
        mov rsi, r14
        xor r9d, r9d            ; fields read
.f:     call hexnum
        jc bad
        lea rdi, [tmp]
        cmp r9d, 4
        jae .cc
        mov [rdi + r9 * 4], eax
        jmp .sep
.cc:    lea ecx, [r9 - 4]
        cmp ecx, 19
        jae bad
        mov [rdi + CC + rcx], al
.sep:   inc r9d
        lodsb
        cmp al, ':'
        je .f
        test al, al
        jnz bad
        cmp r9d, 4
        jb bad
        lea rsi, [tmp]
        lea rdi, [tio]
        mov ecx, 36
        rep movsb
        or bl, 1
        ret

; hexnum: rsi = hex digits. eax = their value, rsi after them; CF if none or over 8.
hexnum: xor eax, eax
        xor ecx, ecx
.d:     movzx edx, byte [rsi]
        sub edx, '0'
        cmp edx, 9
        jbe .ok
        sub edx, 'a' - '0'
        cmp edx, 5
        ja .end
        add edx, 10
.ok:    cmp ecx, 8
        jae .bad
        shl eax, 4
        or eax, edx
        inc ecx
        inc rsi
        jmp .d
.end:   test ecx, ecx
        jz .bad
        clc
        ret
.bad:   stc
        ret

show:   call line1
        mov edx, 1
        call flagsout
        jmp flush

show_all:
        call line1
        lea rbp, [ccs]
.c:     mov rsi, [rbp]
        test rsi, rsi
        jz .f
        call puts
        movzx ecx, byte [rbp + 8]
        lea rsi, [tio + CC]
        movzx eax, byte [rsi + rcx]
        cmp byte [rbp + 9], 0
        jne .num
        call putcc
        jmp .semi
.num:   call putn
.semi:  mov word [r15], "; "
        add r15, 2
        add rbp, 16
        jmp .c
.f:     mov byte [r15 - 1], 10
        xor edx, edx
        call flagsout
        jmp flush

save:   lea rbp, [tio]
        mov r9d, 4
.w:     mov eax, [rbp]
        call puth
        mov byte [r15], ':'
        inc r15
        add rbp, 4
        dec r9d
        jnz .w
        lea rbp, [tio + CC]
        mov r9d, 19
.b:     movzx eax, byte [rbp]
        call puth
        mov byte [r15], ':'
        inc r15
        inc rbp
        dec r9d
        jnz .b
        mov byte [r15 - 1], 10
        jmp flush

size:   movzx eax, word [ws]
        call putn
        mov byte [r15], ' '
        inc r15
        movzx eax, word [ws + 2]
        call putn
        mov byte [r15], 10
        inc r15
        jmp flush

; line1: "speed 38400 baud; rows 25; columns 80; line = 0;"
line1:  lea rsi, [m_speed]
        call puts
        mov eax, [tio + 8]
        mov ecx, eax
        and ecx, 0xF
        test eax, 0x1000
        jz .lo
        add ecx, 15             ; 0x1001 is 57600, entry 16
.lo:    cmp ecx, 20
        jb .sp
        xor ecx, ecx
.sp:    lea rsi, [speeds]
        mov eax, [rsi + rcx * 4]
        call putn
        lea rsi, [m_rows]
        call puts
        movzx eax, word [ws]
        call putn
        lea rsi, [m_cols]
        call puts
        movzx eax, word [ws + 2]
        call putn
        lea rsi, [m_line]
        call puts
        movzx eax, byte [tio + 16]
        call putn
        mov word [r15], `;\n`
        add r15, 2
        ret

; flagsout: each flag as its name or -name, a line for each of c_lflag, c_oflag and
; c_iflag. edx = 1: only those that differ from a new terminal's.
flagsout:
        lea rbp, [flags]
        xor r9d, r9d            ; 1 once this line has a flag
        mov r8d, -1             ; the field of the last flag written
.f:     cmp byte [rbp], 0
        je .end
        movzx ecx, byte [rbp + 8]
        movzx eax, word [rbp + 10]
        lea rsi, [tio]
        mov r10d, [rsi + rcx]
        and r10d, eax           ; its bit now
        lea rsi, [tio0]
        mov r11d, [rsi + rcx]
        and r11d, eax           ; in a new terminal
        test edx, edx
        jz .put
        cmp r10d, r11d
        je .next
.put:   cmp ecx, r8d
        je .same
        mov r8d, ecx
        test r9d, r9d
        jz .same
        mov byte [r15], 10
        inc r15
        xor r9d, r9d
.same:  test r9d, r9d
        jz .first
        mov byte [r15], ' '
        inc r15
.first: mov r9d, 1
        test r10d, r10d
        jnz .name
        mov byte [r15], '-'
        inc r15
.name:  mov rsi, rbp
        call puts
.next:  add rbp, 12
        jmp .f
.end:   test r9d, r9d
        jz .r
        mov byte [r15], 10
        inc r15
.r:     ret

; putcc: al = a control character, as ^C, ^? or <undef>
putcc:  test eax, eax
        jz .undef
        cmp eax, 127
        je .del
        cmp eax, 32
        jae .plain
        mov byte [r15], '^'
        add eax, 64
        mov [r15 + 1], al
        add r15, 2
        ret
.del:   mov word [r15], "^?"
        add r15, 2
        ret
.plain: mov [r15], al
        inc r15
        ret
.undef: lea rsi, [m_undef]
        jmp puts

; streq: ZF = 1 if the strings at rsi and rdi (each ending in 0) are the same
streq:  mov al, [rsi]
        cmp al, [rdi]
        jne .r
        inc rsi
        inc rdi
        test al, al
        jnz streq
.r:     ret

puts:   lodsb                   ; rsi = a string ending in 0, copied to the output
        test al, al
        jz .r
        mov [r15], al
        inc r15
        jmp puts
.r:     ret

putn:   lea rdi, [nb + 11]      ; eax in decimal
        mov ecx, 10
.d:     xor edx, edx
        div ecx
        add dl, '0'
        dec rdi
        mov [rdi], dl
        test eax, eax
        jnz .d
.copy:  lea rcx, [nb + 11]
.c:     mov al, [rdi]
        mov [r15], al
        inc r15
        inc rdi
        cmp rdi, rcx
        jb .c
        ret

puth:   lea rdi, [nb + 11]      ; eax in hex
        lea rsi, [hex]
.d:     mov edx, eax
        and edx, 15
        mov dl, [rsi + rdx]
        dec rdi
        mov [rdi], dl
        shr eax, 4
        jnz .d
        jmp putn.copy

flush:  lea rsi, [ob]
        mov rdx, r15
        sub rdx, rsi
        jz .r
        mov eax, 1
        mov edi, 1
        syscall
        lea r15, [ob]
.r:     ret

notty:  lea rsi, [m_notty]
        call puts
        jmp err
noset:  call flush
        lea rsi, [m_noset]
        call puts
        jmp err
bad:    call flush
        lea rsi, [m_bad]
        call puts
        mov rsi, r14
        call puts
        lea rsi, [m_bad2]
        call puts
err:    lea rsi, [ob]
        mov rdx, r15
        sub rdx, rsi
        mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
; FLAG name, field, bit: a flag stty knows by name (7 letters at most)
%macro FLAG 3
%%n:    db %1
        times 8 - ($ - %%n) db 0
        db %2, 0
        dw %3
%endmacro
flags:  FLAG "isig", 12, 1
        FLAG "icanon", 12, 2
        FLAG "iexten", 12, 0x8000
        FLAG "echo", 12, 8
        FLAG "echoe", 12, 0x10
        FLAG "echok", 12, 0x20
        FLAG "echonl", 12, 0x40
        FLAG "noflsh", 12, 0x80
        FLAG "tostop", 12, 0x100
        FLAG "echoctl", 12, 0x200
        FLAG "echoke", 12, 0x800
        FLAG "opost", 4, 1
        FLAG "onlcr", 4, 4
        FLAG "ocrnl", 4, 8
        FLAG "ignbrk", 0, 1
        FLAG "brkint", 0, 2
        FLAG "ignpar", 0, 4
        FLAG "istrip", 0, 0x20
        FLAG "inlcr", 0, 0x40
        FLAG "igncr", 0, 0x80
        FLAG "icrnl", 0, 0x100
        FLAG "ixon", 0, 0x400
        FLAG "ixany", 0, 0x800
        FLAG "ixoff", 0, 0x1000
        FLAG "imaxbel", 0, 0x2000
        FLAG "iutf8", 0, 0x4000
        db 0

words:  dq s_a, show_all, s_all, show_all, s_g, save, s_save, save, s_size, size
        dq s_raw, raw, s_nraw, cooked, s_cooked, cooked, s_sane, sane
        dq s_min, set_min, s_time, set_time, s_rows, set_rows, s_cols, set_cols
        dq s_columns, set_cols, 0

; the control characters -a shows: the name, its place in c_cc, 1 for a number
ccs:    dq c_intr
        db 0, 0, 0, 0, 0, 0, 0, 0
        dq c_quit
        db 1, 0, 0, 0, 0, 0, 0, 0
        dq c_erase
        db 2, 0, 0, 0, 0, 0, 0, 0
        dq c_kill
        db 3, 0, 0, 0, 0, 0, 0, 0
        dq c_eof
        db VEOF, 0, 0, 0, 0, 0, 0, 0
        dq c_min
        db VMIN, 1, 0, 0, 0, 0, 0, 0
        dq c_time
        db VTIME, 1, 0, 0, 0, 0, 0, 0
        dq 0

; a new terminal's settings, as Brix OS and Linux give them
tio0:   dd 0x500, 5, 0xBF, 0x8A3B
        db 0, 3, 0x1C, 0x7F, 0x15, 4, 0, 1
        times 12 db 0

speeds: dd 0, 50, 75, 110, 134, 150, 200, 300, 600, 1200, 1800, 2400, 4800, 9600
        dd 19200, 38400, 57600, 115200, 230400, 460800
hex:    db "0123456789abcdef"

s_a:    db "-a", 0
s_all:  db "--all", 0
s_g:    db "-g", 0
s_save: db "--save", 0
s_size: db "size", 0
s_raw:  db "raw", 0
s_nraw: db "-raw", 0
s_cooked: db "cooked", 0
s_sane: db "sane", 0
s_min:  db "min", 0
s_time: db "time", 0
s_rows: db "rows", 0
s_cols: db "cols", 0
s_columns: db "columns", 0
c_intr: db "intr = ", 0
c_quit: db "quit = ", 0
c_erase: db "erase = ", 0
c_kill: db "kill = ", 0
c_eof:  db "eof = ", 0
c_min:  db "min = ", 0
c_time: db "time = ", 0
m_speed: db "speed ", 0
m_rows: db " baud; rows ", 0
m_cols: db "; columns ", 0
m_line: db "; line = ", 0
m_undef: db "<undef>", 0
m_notty: db "stty: standard input is not a terminal", 10, 0
m_noset: db "stty: the terminal refused the settings", 10, 0
m_bad:  db "stty: invalid argument '", 0
m_bad2: db "'", 10, 0

section .bss
tio:    resb 36                 ; the terminal's settings (struct termios)
tmp:    resb 36                 ; restore's copy
ws:     resw 4                  ; its size (struct winsize)
nb:     resb 12                 ; a number, written backward
ob:     resb 4096               ; the output
