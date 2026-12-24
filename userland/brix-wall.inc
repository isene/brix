; paint_wall: brix-greet's login picture, painted into wallpaper_buf at the screen's
; size: a night sky that warms toward the ground, stars, a valley of toy bricks along
; the bottom (low in the middle, where the passphrase box sits), and the name, a
; colour to each letter. The same picture every time: the dice start from one seed.
; It draws with fill_rect and draw_glyph, which are pointed at wallpaper_buf meanwhile.
%define PW_STARS    260
%define PW_SKY0     0x00070A1E          ; the sky at the top,
%define PW_SKY1     0x002A1A5E          ; half way down,
%define PW_SKY2     0x00C8553D          ; and at the ground
%define PW_EDGE     0x000A0C14          ; the line round a brick

section .rodata
pw_pal:     dd 0x00D01712, 0x00F5C400, 0x001E6FD0, 0x0012A040, 0x00E8890F, 0x00F2F3F2

section .bss
pw_x:       resd 1                      ; the brick being drawn: its left,
pw_y:       resd 1                      ; its top,
pw_c:       resd 1                      ; its colour, lit,
pw_cl:      resd 1
pw_cd:      resd 1                      ; and in shade
pw_e:       resd 1                      ; the width of a lit or shaded edge
pw_w:       resd 1                      ; a brick's width
pw_h:       resd 1                      ; and height

section .text
paint_wall:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov eax, [fb_w]
    imul eax, [fb_h]
    shl rax, 2
    cmp rax, WALL_MAX
    ja  .pw_out                         ; a screen too big for the buffer: plain
    push qword [fb_addr]
    mov eax, [fb_pitch]
    push rax
    lea rax, [wallpaper_buf]
    mov [fb_addr], rax
    mov eax, [fb_w]
    shl eax, 2
    mov [fb_pitch], eax

    ; ---- the sky, a row at a time ----
    xor r12d, r12d
.pw_sky:
    cmp r12d, [fb_h]
    jge .pw_sky_done
    mov eax, r12d
    shl eax, 9
    xor edx, edx
    div dword [fb_h]                    ; 0..511 down the screen
    mov edx, eax
    mov esi, PW_SKY0
    mov edi, PW_SKY1
    cmp edx, 256
    jb  .pw_mix
    sub edx, 256
    mov esi, PW_SKY1
    mov edi, PW_SKY2
.pw_mix:
    call pw_mix
    mov r8d, eax
    xor edi, edi
    mov esi, r12d
    mov edx, [fb_w]
    mov ecx, 1
    call fill_rect
    inc r12d
    jmp .pw_sky
.pw_sky_done:

    ; ---- stars, in the upper six tenths ----
    mov ebx, 20261207                   ; the seed
    mov r12d, PW_STARS
.pw_star:
    call pw_rnd
    xor edx, edx
    div dword [fb_w]
    mov r13d, edx                       ; x
    mov eax, [fb_h]
    imul eax, 6
    xor edx, edx
    mov ecx, 10
    div ecx
    mov ecx, eax
    call pw_rnd
    xor edx, edx
    div ecx
    mov r14d, edx                       ; y
    call pw_rnd
    mov r15d, eax
    and r15d, 1
    inc r15d                            ; 1 or 2 pixels wide,
    test eax, 0x70
    jnz .pw_small
    inc r15d                            ; one in eight is 3
.pw_small:
    call pw_rnd
    and eax, 127
    add eax, 120                        ; how bright
    imul r8d, eax, 0x010101
    mov edi, r13d
    mov esi, r14d
    mov edx, r15d
    mov ecx, r15d
    call fill_rect
    dec r12d
    jnz .pw_star

    ; ---- the bricks: 16 columns, taller toward the edges ----
    mov eax, [fb_w]
    shr eax, 4
    mov [pw_w], eax
    imul eax, 6
    xor edx, edx
    mov ecx, 10
    div ecx
    mov [pw_h], eax
    xor edx, edx
    mov ecx, 12
    div ecx
    cmp eax, 2
    jae .pw_e
    mov eax, 2
.pw_e:
    mov [pw_e], eax
    xor r12d, r12d                      ; the column
.pw_col:
    mov eax, r12d
    imul eax, [pw_w]
    cmp eax, [fb_w]
    jae .pw_cols_done
    mov [pw_x], eax
    lea eax, [r12d * 2 - 15]            ; how far from the middle
    cdq
    xor eax, edx
    sub eax, edx
    mov r13d, eax
    shr eax, 2
    lea ecx, [eax + 1]
    call pw_rnd
    xor edx, edx
    div ecx
    mov eax, r13d                       ; one brick in the middle, three to six at
    mov r13d, edx                       ; the edges, with the dice in between
    xor edx, edx
    mov ecx, 6
    div ecx
    lea r15d, [r13d + eax + 1]          ; how many this column has
    xor ebp, ebp
.pw_brick:
    cmp ebp, r15d
    jae .pw_studs
    lea eax, [ebp + 1]
    imul eax, [pw_h]
    mov ecx, [fb_h]
    sub ecx, eax
    mov [pw_y], ecx
    call pw_rnd
    xor edx, edx
    mov ecx, 6
    div ecx
    mov eax, [pw_pal + rdx * 4]
    mov [pw_c], eax
    mov esi, eax
    mov edi, 0x00FFFFFF
    mov edx, 80
    call pw_mix
    mov [pw_cl], eax
    mov esi, [pw_c]
    xor edi, edi
    mov edx, 90
    call pw_mix
    mov [pw_cd], eax
    mov edi, [pw_x]                     ; its outline,
    mov esi, [pw_y]
    mov edx, [pw_w]
    mov ecx, [pw_h]
    mov r8d, PW_EDGE
    call fill_rect
    mov edi, [pw_x]                     ; its face,
    inc edi
    mov esi, [pw_y]
    inc esi
    mov edx, [pw_w]
    sub edx, 2
    mov ecx, [pw_h]
    sub ecx, 2
    mov r8d, [pw_c]
    call fill_rect
    mov edi, [pw_x]                     ; lit along the top
    inc edi
    mov esi, [pw_y]
    inc esi
    mov edx, [pw_w]
    sub edx, 2
    mov ecx, [pw_e]
    mov r8d, [pw_cl]
    call fill_rect
    mov edi, [pw_x]                     ; and the left,
    inc edi
    mov esi, [pw_y]
    inc esi
    mov edx, [pw_e]
    mov ecx, [pw_h]
    sub ecx, 2
    mov r8d, [pw_cl]
    call fill_rect
    mov edi, [pw_x]                     ; in shade along the bottom
    inc edi
    mov esi, [pw_y]
    add esi, [pw_h]
    dec esi
    sub esi, [pw_e]
    mov edx, [pw_w]
    sub edx, 2
    mov ecx, [pw_e]
    mov r8d, [pw_cd]
    call fill_rect
    mov edi, [pw_x]                     ; and the right
    add edi, [pw_w]
    dec edi
    sub edi, [pw_e]
    mov esi, [pw_y]
    inc esi
    mov edx, [pw_e]
    mov ecx, [pw_h]
    sub ecx, 2
    mov r8d, [pw_cd]
    call fill_rect
    inc ebp
    jmp .pw_brick
.pw_studs:                              ; two studs on the column's top brick
    mov eax, [pw_w]
    shr eax, 3
    add eax, [pw_x]
    mov r13d, eax                       ; the first stud's left
    mov r14d, 2
.pw_stud:
    mov eax, [pw_h]
    xor edx, edx
    mov ecx, 5
    div ecx
    mov ecx, eax                        ; a stud's height
    mov esi, [pw_y]
    sub esi, ecx
    push rsi
    push rcx
    mov edi, r13d
    dec edi
    dec esi
    mov edx, [pw_w]
    shr edx, 2
    add edx, 2
    inc ecx
    mov r8d, PW_EDGE
    call fill_rect
    pop rcx
    pop rsi
    push rsi
    mov edi, r13d
    mov edx, [pw_w]
    shr edx, 2
    mov r8d, [pw_c]
    call fill_rect
    pop rsi
    mov edi, r13d
    mov edx, [pw_w]
    shr edx, 2
    mov ecx, [pw_e]
    mov r8d, [pw_cl]
    call fill_rect
    mov eax, [pw_w]
    shr eax, 1
    add r13d, eax
    dec r14d
    jnz .pw_stud
    inc r12d
    jmp .pw_col
.pw_cols_done:

    ; ---- the name, a colour to each letter, a fifth of the way down ----
    mov eax, [fb_w]
    xor edx, edx
    mov ecx, 192
    div ecx
    mov r15d, eax                       ; the letters' scale
    mov eax, [fb_h]
    xor edx, edx
    mov ecx, 5
    div ecx
    mov r14d, eax                       ; their top
    mov eax, r15d
    imul eax, 24                        ; half of six letters, 8 wide each
    mov r13d, [fb_w]
    shr r13d, 1
    sub r13d, eax                       ; the first one's left
    xor r12d, r12d
.pw_name:
    movzx ebp, byte [str_title + r12]
    test ebp, ebp
    jz  .pw_name_done
    mov eax, r15d                       ; its shadow first
    shr eax, 1
    lea edi, [r13d + eax]
    lea esi, [r14d + eax]
    mov eax, ebp
    mov ecx, r15d
    mov r8d, PW_EDGE
    call draw_glyph
    mov eax, r12d
    xor edx, edx
    mov ecx, 6
    div ecx
    mov r8d, [pw_pal + rdx * 4]
    mov eax, ebp
    mov edi, r13d
    mov esi, r14d
    mov ecx, r15d
    call draw_glyph
    lea r13d, [r13d + r15d * 8]
    inc r12d
    jmp .pw_name
.pw_name_done:
    mov eax, r15d                       ; and what it stands for, under it
    xor edx, edx
    mov ecx, 3
    div ecx
    cmp eax, 2
    jae .pw_subs
    mov eax, 2
.pw_subs:
    mov ecx, eax
    mov edi, [fb_w]
    shr edi, 1
    mov eax, r15d
    imul eax, 19
    lea esi, [r14d + eax]
    lea rdx, [str_sub]
    mov r8d, 0x00C8C8D8
    call draw_cstr_centered

    pop rax
    mov [fb_pitch], eax
    pop qword [fb_addr]
    mov byte [wallpaper_ok], 1
.pw_out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pw_mix: eax = the colour edx/256 of the way from esi to edi. Changes rcx r9 r10.
pw_mix:
    xor r9d, r9d
    xor ecx, ecx
.m: mov eax, esi
    shr eax, cl
    and eax, 255
    mov r10d, edi
    shr r10d, cl
    and r10d, 255
    sub r10d, eax
    imul r10d, edx
    sar r10d, 8
    add eax, r10d
    shl eax, cl
    or  r9d, eax
    add ecx, 8
    cmp ecx, 24
    jb  .m
    mov eax, r9d
    ret

; pw_rnd: eax = the next number of the dice (21 bits), from the seed in ebx.
pw_rnd:
    imul ebx, ebx, 1103515245
    add ebx, 12345
    mov eax, ebx
    shr eax, 10
    and eax, 0x1FFFFF
    ret
