; screen: draws TEXT on the screen UEFI handed over, in the 8x13 font.
; Each font pixel is a square, sized so that about 40 lines fit.
; It reads the escape codes a terminal program writes: colours (ESC [ ... m),
; cursor moves (A B C D G H d f), erasing (J K) and save and restore (s u).
; Other codes are read and dropped.
SC_COLS equ 256                 ; the most text the screen keeps
SC_ROWS equ 128
SC_INK  equ 0xF2E8CF            ; colours as 0xRRGGBB
SC_PAPER equ 0x1B2340

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
screen_hears equ bit(START) | bit(TEXT) | bit(CLEAR) | bit(PICTURE) | bit(POINTER) | bit(KEY) | bit(TICK)
%else
screen_hears equ bit(START) | bit(TEXT) | bit(CLEAR) | bit(PICTURE) | bit(POINTER) | bit(TICK)
%endif
screen_sends equ bit(SIZE) | bit(TEXT)     ; TEXT: its one log line, on a panel that missed a picture
screen_lines equ 0
screen:
%ifdef TEST
        cmp dword [rdi], KEY    ; test/run.sh breaks this brick with Ctrl-X
        jne .real
        cmp dword [rdi + 4], 0x18
        jne .real
        ud2
.real:
%endif
        cmp qword [fb_base], 0
        je .done                ; no screen
        mov eax, [rdi]
        cmp eax, PICTURE
        je sc_picture
        cmp eax, POINTER
        je sc_pointer
        cmp eax, TICK
        je sc_tick
        cmp byte [sc_off], 0
        jne .done               ; a program draws the screen now
        call sc_wake
        cmp eax, TEXT
        je .text
        cmp eax, CLEAR
        je screen_clear
        cmp eax, START
        jne .done
        mov eax, [fb_h]
        xor edx, edx
        mov ecx, 13 * 40
        div ecx
        test eax, eax
        jnz .s
        inc eax
.s:     mov [sc_scale], eax
        lea ecx, [eax * 8]      ; a cell's width
        mov eax, [fb_w]
        xor edx, edx
        div ecx
        mov ecx, SC_COLS
        cmp eax, ecx
        cmova eax, ecx
        mov [sc_cols], eax
        imul ecx, [sc_scale], 13
        mov eax, [fb_h]
        xor edx, edx
        div ecx
        mov ecx, SC_ROWS
        cmp eax, ecx
        cmova eax, ecx
        mov [sc_rows], eax
        mov edi, SIZE           ; tell the other bricks
        mov esi, [sc_cols]
        mov edx, eax
        call send
        mov eax, SC_INK
        mov ecx, SC_PAPER
        cmp dword [fb_fmt], 0
        jne .col
        bswap eax               ; this screen wants red in the low byte
        shr eax, 8
        bswap ecx
        shr ecx, 8
.col:   mov [sc_ink], eax
        mov [sc_fg], eax
        mov [sc_paper], ecx
        call screen_clear
        jmp sc_hello
.text:  push rbx
        push r12
        lea rbx, [rdi + 8]
        mov r12d, [rdi + 4]
        lea eax, [r12 - 1]      ; 1 to 24 bytes fit in a message
        cmp eax, 23
        ja .tx0
        call screen_here        ; hide the cursor
.ch:    movzx eax, byte [rbx]
        inc rbx
        call screen_byte
        dec r12d
        jnz .ch
        pop r12
        pop rbx
        jmp screen_cursor
.tx0:   pop r12
        pop rbx
        ret
.done:  ret

; Wipe everything, cursor to the top left.
screen_clear:
        mov eax, [sc_rows]
        imul eax, [sc_cols]
        mov edx, eax
        mov ecx, eax
        lea rdi, [sc_text]
        mov al, ' '
        rep stosb
        mov ecx, edx
        lea rdi, [sc_inks]
        mov eax, [sc_ink]
        rep stosd
        mov dword [sc_col], 0
        mov dword [sc_row], 0
        mov ecx, [fb_pitch]
        imul ecx, [fb_h]
        mov rdi, [fb_base]
        mov eax, [sc_paper]
        rep stosd
screen_cursor:                  ; the cursor: the cell under it in reverse, once
        cmp byte [booted], 0    ; every brick has started; until then nobody types
        je .r
        mov edi, [sc_col]
        mov eax, [sc_cols]      ; past the last column (a wrap waits): draw it there
        dec eax
        cmp edi, eax
        cmova edi, eax
        mov esi, [sc_row]
        mov ecx, esi
        imul ecx, [sc_cols]
        add ecx, edi
        mov r8d, [sc_paper]
        mov r9d, [sc_inks + rcx * 4]
        jmp screen_cell
.r:     ret
screen_here:                    ; draw the cell under the cursor
        mov edi, [sc_col]
        mov eax, [sc_cols]
        dec eax
        cmp edi, eax
        cmova edi, eax
        mov esi, [sc_row]
screen_draw:                    ; draw the cell at column edi, row esi, in its own ink
        mov ecx, esi
        imul ecx, [sc_cols]
        add ecx, edi
        mov r8d, [sc_inks + rcx * 4]
        mov r9d, [sc_paper]
        jmp screen_cell

; sc_hello: the first line on the clean screen at START: Brix OS in the toy bricks'
; colours, its version, the CPU's name and the memory UEFI's map lists as RAM, so the
; screen says what starts while the bricks start.
sc_hello:
        push rbx
        push r12
        lea rsi, [sc_hi]
        lea rdi, [sc_line]
        mov ecx, sc_hi_n
        cld
        rep movsb
        mov eax, 0x80000000
        cpuid
        cmp eax, 0x80000004
        jb .mem                 ; a CPU without its name
        mov dword [rdi], " on "
        add rdi, 4
        mov r12d, 0x80000002
.id:    mov eax, r12d
        cpuid
        stosd
        mov eax, ebx
        stosd
        mov eax, ecx
        stosd
        mov eax, edx
        stosd
        inc r12d
        cmp r12d, 0x80000004
        jbe .id
        lea rsi, [rdi - 48]     ; its 48 bytes, without the spaces in front, to the 0
        mov rdi, rsi
        mov ecx, 48
.sp:    cmp byte [rsi], ' '
        jne .c
        inc rsi
        dec ecx
        jnz .sp
        jmp .mem
.c:     lodsb
        test al, al
        jz .mem
        stosb
        dec ecx
        jnz .c
.mem:   lea rsi, [mm_buf]       ; UEFI's map: kinds 1 to 7 are RAM
        mov r9, [mm_size]
        add r9, rsi
        xor r8d, r8d
.e:     cmp rsi, r9
        jae .sum
        mov eax, [rsi]
        dec eax
        cmp eax, 7
        jae .n
        mov rax, [rsi + 24]
        shl rax, 12
        add r8, rax
.n:     add rsi, [mm_dsize]
        jmp .e
.sum:   test r8, r8
        jz .out
        mov word [rdi], ", "
        add rdi, 2
        lea rsi, [sc_mib]
        mov ecx, 20
        cmp r8, 1 << 30
        jb .up
        lea rsi, [sc_gib]
        mov ecx, 30
.up:    mov edx, 1              ; whole MiB or GiB, rounded up
        shl rdx, cl
        dec rdx
        lea rax, [r8 + rdx]
        shr rax, cl
        xor ecx, ecx
        mov r10d, 10
.dv:    xor edx, edx
        div r10
        push rdx
        inc ecx
        test rax, rax
        jnz .dv
.dg:    pop rax
        add al, '0'
        stosb
        dec ecx
        jnz .dg
        movsd                   ; " GiB" or " MiB"
.out:   mov word [rdi], 0x0A0A
        add rdi, 2
        lea rbx, [sc_line]
        mov r12, rdi
.w:     movzx eax, byte [rbx]
        inc rbx
        call screen_byte
        cmp rbx, r12
        jb .w
        pop r12
        pop rbx
        jmp screen_cursor

; One byte of TEXT, through the escape-code reader.
screen_byte:
        mov ecx, [sc_state]
        jmp [.states + rcx * 8]
.states: dq .plain, .esc, .csi, .str, .stresc
.plain: cmp al, 27
        jne screen_put
        mov dword [sc_state], 1
        ret
.esc:   mov dword [sc_state], 0 ; after ESC
        cmp al, '['
        je .csi0
        cmp al, ']'             ; a title or a link, up to BEL or ESC and a backslash
        je .str0
        cmp al, 'P'
        jne .ret
.str0:  mov dword [sc_state], 3
        ret
.csi0:  mov dword [sc_state], 2
        lea rdi, [sc_par]
        mov ecx, 13             ; the numbers, their count and the private mark
        xor eax, eax
        rep stosd
        ret
.str:   cmp al, 7               ; inside a string: BEL or ESC ends it
        je .end
        cmp al, 27
        jne .ret
        mov dword [sc_state], 4
        ret
.stresc:
.end:   mov dword [sc_state], 0
.ret:   ret
.csi:   lea ecx, [eax - '0']    ; inside ESC [: numbers, then one final letter
        cmp ecx, 9
        ja .notdig
        mov edx, [sc_np]
        imul eax, [sc_par + rdx * 4], 10
        add eax, ecx
        mov [sc_par + rdx * 4], eax
        ret
.notdig:
        cmp al, ';'
        jne .notsep
        cmp dword [sc_np], 7
        jae .ret
        inc dword [sc_np]
        ret
.notsep:
        cmp al, '@'
        jae .final
        mov [sc_priv], al       ; ? > = : codes of other types, dropped at the end
        ret
.final: mov dword [sc_state], 0
        inc dword [sc_np]       ; now the count of numbers
        cmp byte [sc_priv], 0
        je .run
        cmp byte [sc_priv], '?' ; ESC [ ? 1049 h and l: the other screen, for full-screen programs
        jne .ret
        cmp dword [sc_par], 1049
        jne .ret
        cmp al, 'h'
        je screen_away
        cmp al, 'l'
        je screen_back
        ret
.run:   lea rdi, [.letters]
        mov ecx, .jumps - .letters
        repne scasb
        jne .ret
        lea rcx, [.letters + 1]
        sub rdi, rcx
        jmp [.jumps + rdi * 8]
.letters: db "mABCDGdHfJKsu"
.jumps: dq .sgr, .up, .down, .right, .left, .col, .row, .pos, .pos, .ed, .el, .save, .load
.n:     mov eax, [sc_par]       ; the first number, at least 1
        mov ecx, 1
        test eax, eax
        cmovz eax, ecx
        ret
.up:    call .n
        neg eax
        jmp .vert
.down:  call .n
.vert:  mov esi, [sc_row]
        add esi, eax
        mov edi, [sc_col]
        jmp screen_go
.left:  call .n
        neg eax
        jmp .horiz
.right: call .n
.horiz: mov edi, [sc_col]
        add edi, eax
        mov esi, [sc_row]
        jmp screen_go
.col:   mov edi, [sc_par]
        dec edi
        mov esi, [sc_row]
        jmp screen_go
.row:   mov esi, [sc_par]
        dec esi
        mov edi, [sc_col]
        jmp screen_go
.pos:   mov esi, [sc_par]
        dec esi
        mov edi, [sc_par + 4]
        dec edi
        jmp screen_go
.save:  mov eax, [sc_col]
        mov [sc_saved], eax
        mov eax, [sc_row]
        mov [sc_saved + 4], eax
        ret
.load:  mov edi, [sc_saved]
        mov esi, [sc_saved + 4]
        jmp screen_go
.ed:    mov eax, [sc_rows]      ; erase in the screen: 0 from the cursor on,
        imul eax, [sc_cols]     ; 1 up to the cursor, 2 and 3 all of it
        mov edx, [sc_row]
        imul edx, [sc_cols]
        add edx, [sc_col]
        xor edi, edi
        xor esi, esi
        cmp dword [sc_par], 1
        je .to
        ja .all
        sub eax, edx
        mov edx, eax
        mov edi, [sc_col]
        mov esi, [sc_row]
        jmp screen_blank
.to:    inc edx
        cmp edx, eax            ; the cursor may wait past the last column
        cmova edx, eax
        jmp screen_blank
.all:   mov edx, eax
        jmp screen_blank
.el:    mov esi, [sc_row]       ; erase in the line, the same three ways
        mov edx, [sc_cols]
        xor edi, edi
        cmp dword [sc_par], 1
        je .elto
        ja screen_blank
        mov edi, [sc_col]
        sub edx, edi
        jmp screen_blank
.elto:  mov edx, [sc_col]
        inc edx
        cmp edx, [sc_cols]      ; the cursor may wait past the last column
        cmova edx, [sc_cols]
        jmp screen_blank
.sgr:   push rbx                ; colours: each number in turn
        xor ebx, ebx
.p:     cmp ebx, [sc_np]
        jae .pdone
        mov eax, [sc_par + rbx * 4]
        inc ebx
        test eax, eax
        jz .dflt
        cmp eax, 39
        je .dflt
        cmp eax, 38
        je .ext
        cmp eax, 48
        je .bg
        lea ecx, [eax - 30]
        cmp ecx, 8
        jb .pal
        lea ecx, [eax - 90]
        cmp ecx, 8
        jae .p
        add ecx, 8
.pal:   mov eax, ecx
        call screen_colour
        mov [sc_fg], eax
        jmp .p
.dflt:  mov eax, [sc_ink]
        mov [sc_fg], eax
        jmp .p
.ext:   cmp dword [sc_par + rbx * 4], 5 ; 38;5;N: colour N, 38;2;R;G;B: that colour
        jne .rgb
        movzx ecx, byte [sc_par + rbx * 4 + 4]
        add ebx, 2
        jmp .pal
.rgb:   cmp dword [sc_par + rbx * 4], 2
        jne .p
        movzx eax, byte [sc_par + rbx * 4 + 4]
        shl eax, 8
        mov al, [sc_par + rbx * 4 + 8]
        shl eax, 8
        mov al, [sc_par + rbx * 4 + 12]
        add ebx, 4
        call screen_rgb
        mov [sc_fg], eax
        jmp .p
.bg:    cmp dword [sc_par + rbx * 4], 5 ; backgrounds: skipped, the paper stays
        je .skip2
        cmp dword [sc_par + rbx * 4], 2
        jne .p
        add ebx, 2
.skip2: add ebx, 2
        jmp .p
.pdone: pop rbx
        ret

; Move the cursor to column edi, row esi, kept on the screen.
screen_go:
        xor eax, eax
        test edi, edi
        cmovs edi, eax
        test esi, esi
        cmovs esi, eax
        mov eax, [sc_cols]
        dec eax
        cmp edi, eax
        cmovg edi, eax
        mov eax, [sc_rows]
        dec eax
        cmp esi, eax
        cmovg esi, eax
        mov [sc_col], edi
        mov [sc_row], esi
        ret

; Blank edx cells from column edi, row esi on. Cells already blank are not drawn again.
screen_blank:
        push rbx
        push r12
        push r13
        mov ebx, edi
        mov r12d, esi
        mov r13d, edx
.b:     test r13d, r13d
        jz .done
        mov ecx, r12d
        imul ecx, [sc_cols]
        add ecx, ebx
        mov eax, [sc_ink]
        cmp byte [sc_text + rcx], ' '
        jne .draw
        cmp [sc_inks + rcx * 4], eax
        je .next
.draw:  mov byte [sc_text + rcx], ' '
        mov [sc_inks + rcx * 4], eax
        mov edi, ebx
        mov esi, r12d
        call screen_draw
.next:  inc ebx
        cmp ebx, [sc_cols]
        jb .count
        xor ebx, ebx
        inc r12d
.count: dec r13d
        jmp .b
.done:  pop r13
        pop r12
        pop rbx
        ret

; Colour number eax (0-255, as xterm numbers them), as the screen wants it.
screen_colour:
        cmp eax, 16
        jae .cube
        mov eax, [sc_basic + rax * 4]
        jmp screen_rgb
.cube:  cmp eax, 232
        jae .grey
        sub eax, 16             ; 6 steps each of red, green, blue
        mov ecx, 6
        xor edx, edx
        div ecx
        movzx r8d, byte [sc_level + rdx]
        xor edx, edx
        div ecx
        movzx edx, byte [sc_level + rdx]
        movzx eax, byte [sc_level + rax]
        shl eax, 16
        shl edx, 8
        or eax, edx
        or eax, r8d
        jmp screen_rgb
.grey:  sub eax, 232            ; 24 greys
        imul eax, 10
        add eax, 8
        imul eax, 0x010101
screen_rgb:                     ; eax = 0xRRGGBB, as the screen wants it
        cmp dword [fb_fmt], 0
        jne .ret
        bswap eax
        shr eax, 8
.ret:   ret

; Write character al at the cursor and move on.
screen_put:
        cmp al, 10
        je .nl
        cmp al, 13
        je .cr
        cmp al, 8
        je .bs
        cmp al, 32
        jb .ret                 ; other control bytes: nothing to draw
        cmp al, 0xC0            ; UTF-8: a character's first byte takes one cell,
        jae .one                ; drawn blank, and the bytes after it take none
        cmp al, 0x80
        jae .ret
.one:   mov edi, [sc_col]
        cmp edi, [sc_cols]      ; the last column is full: wrap now, as terminals do
        jb .put
        push rax
        call .nl
        pop rax
        xor edi, edi
.put:   mov esi, [sc_row]
        mov ecx, esi
        imul ecx, [sc_cols]
        add ecx, edi
        mov [sc_text + rcx], al
        mov eax, [sc_fg]
        mov [sc_inks + rcx * 4], eax
        call screen_draw
        inc dword [sc_col]
        ret
.nl:    mov dword [sc_col], 0
        mov eax, [sc_row]
        inc eax
        cmp eax, [sc_rows]
        jae screen_scroll
        mov [sc_row], eax
        ret
.cr:    mov dword [sc_col], 0
        ret
.bs:    cmp dword [sc_col], 0
        je .ret
        dec dword [sc_col]
.ret:   ret

; Keep the text and the cursor aside and start on a clear screen.
screen_away:
        cmp byte [sc_alt], 0
        jne .ret
        mov byte [sc_alt], 1
        lea rsi, [sc_text]
        lea rdi, [sc_alt_text]
        call screen_swap
        jmp screen_clear
.ret:   ret

; Put back the text and the cursor screen_away kept.
screen_back:
        cmp byte [sc_alt], 0
        je .ret
        mov byte [sc_alt], 0
        lea rsi, [sc_alt_text]
        lea rdi, [sc_text]
        call screen_swap
        jmp screen_redraw
.ret:   ret

; Copy the text, inks and cursor from rsi to rdi (sc_text or sc_alt_text).
screen_swap:
        mov ecx, SC_COLS * SC_ROWS * 5 + 8
        rep movsb
        ret

; Move all text up one line and draw it again.
screen_scroll:
        mov ecx, [sc_rows]
        dec ecx
        imul ecx, [sc_cols]
        mov edx, ecx
        lea rdi, [sc_text]
        mov esi, [sc_cols]
        lea rsi, [sc_text + rsi]
        rep movsb
        mov ecx, [sc_cols]
        mov al, ' '
        rep stosb
        mov ecx, edx
        lea rdi, [sc_inks]
        mov esi, [sc_cols]
        lea rsi, [sc_inks + rsi * 4]
        rep movsd
        mov ecx, [sc_cols]
        mov eax, [sc_ink]
        rep stosd
        jmp screen_redraw

; sc_wake: a panel in self refresh shows its own copy of the picture, and the chip sees
; no change in a picture drawn into the same memory. So before each draw, tell the chip:
; a write to this register (the cursor's surface, live, pipe A) ends self refresh, as
; i915 does it. Only for Intel's Meteor Lake and Arrow Lake graphics at 00:02.0, the
; ones the quiet brick puts in self refresh; any other screen costs one compare.
; Keeps every register.
sc_wake:
        push rax
        mov rax, [sc_reg]
        test rax, rax
        jnz .have
        call sc_find
.have:  cmp rax, 1
        je .r                   ; not that chip
        mov dword [rax + SC_CURLIVE], 0
.r:     pop rax
        ret

; sc_find: rax = the registers of that chip, through PHYS, or 1 if this is another. It
; keeps the answer in sc_reg. Keeps every other register.
sc_find:
        push rbx
        push rcx
        push rdx
        mov ebx, 2              ; slot 00:02.0
        xor ecx, ecx
        call pci
        cmp ax, 0x8086
        jne .no
        shr eax, 24
        cmp al, 0x7D            ; the device ids 0x7Dxx
        jne .no
        mov ecx, 0x10
        call pci                ; BAR 0: the registers
        test al, 1
        jnz .no
        mov ecx, eax
        and ecx, -16
        and eax, 6
        cmp eax, 4
        jne .b32
        push rcx
        mov ecx, 0x14
        call pci
        pop rcx
        shl rax, 32
        or rcx, rax
.b32:   test rcx, rcx
        jz .no
        mov rax, 1 << 39        ; PHYS maps the first 512 GiB
        cmp rcx, rax
        jae .no
        mov rax, PHYS
        add rax, rcx
        jmp .set
.no:    mov eax, 1
.set:   mov [sc_reg], rax
        pop rdx
        pop rcx
        pop rbx
        ret
SC_CURLIVE equ 0x700AC

; sc_picture: a PICTURE message. Copy the picture it lends to the screen, and the
; pointer over it. From then on a program draws the screen, so text stays away.
sc_picture:
        call sc_wake
        mov byte [sc_off], 1
        mov rax, [rdi + 8]
        mov [sc_pic], rax
        mov rax, [rdi + 16]
        mov [sc_picw], rax      ; and its height
        mov eax, [rdi + 4]
        mov [sc_picp], eax
        push rbx
        push r12
        mov r8d, [sc_pich]
        cmp r8d, [fb_h]
        cmova r8d, [fb_h]
        mov r9d, [sc_picw]
        cmp r9d, [fb_w]
        cmova r9d, [fb_w]
        mov r10d, [sc_picp]
        mov eax, r10d           ; no wider than one of its lines is long
        shr eax, 2
        cmp r9d, eax
        cmova r9d, eax
        mov r11d, [fb_pitch]
        shl r11, 2
        mov rbx, PHYS
        add rbx, [sc_pic]
        mov r12, [fb_base]
        cld
.row:   test r8d, r8d
        jz .done
        mov rsi, rbx
        mov rdi, r12
        mov ecx, r9d
        rep movsd
        add rbx, r10
        add r12, r11
        dec r8d
        jmp .row
.done:  pop r12
        pop rbx
        cmp qword [sc_reg], 1
        jbe .p                  ; no panel with self refresh
        mov byte [sc_late], 2   ; tell the panel once more, 20 to 40 ms from now
        mov eax, 20
        call tick_want
.p:     mov r9d, 1
        jmp sc_paint

; sc_tick: a TICK. A panel that was just going into self refresh when sc_wake wrote can
; miss it, and then shows its old copy until the next picture. So 20 to 40 ms after the
; last picture, write once more. The panel needs 50 ms of still picture to go back into
; self refresh, so if it shows its own copy this soon, it missed the first write: say so
; once in the log. At rest this is one compare for each TICK.
sc_tick:
        cmp byte [sc_late], 0
        je .r
        dec byte [sc_late]
        jz .now
        mov eax, 20
        jmp tick_want
.now:   mov rax, [sc_reg]
        mov eax, [rax + SC_PSRST]
        shr eax, 29             ; 1 to 3: going into self refresh, in it, link off
        dec eax
        cmp eax, 2
        ja .w
        inc dword [sc_miss]
        cmp dword [sc_miss], 1
        jne .w
        lea rsi, [sc_missm]
        mov edx, sc_missm_n
        call print
.w:     call sc_wake
.r:     ret
SC_PSRST equ 0x60840            ; self refresh status, transcoder A: its state in bits 29 to 31
sc_missm:       db "screen: the panel kept its own copy after a new picture; told it again", 10
sc_missm_n      equ $ - sc_missm

; sc_pointer: a POINTER message. Put back what is under the pointer, then draw its
; new picture at its new place.
sc_pointer:
        call sc_wake
        push rdi
        xor r9d, r9d
        call sc_paint
        pop rdi
        mov rax, [rdi + 8]
        mov [sc_ptr], rax
        mov eax, [rdi + 4]
        mov [sc_ptrp], eax
        mov rax, [rdi + 16]
        mov [sc_ptrx], rax      ; and y
        mov rax, [rdi + 24]
        mov [sc_ptrw], rax      ; and its height
        mov eax, [sc_ptrw]      ; 1 to 256 each way, or it stays hidden: the size is a
        dec eax                 ; program's word, and 0 would never end the loops below
        cmp eax, 256
        jae .hide
        mov eax, [sc_ptrh]
        dec eax
        cmp eax, 256
        jb .show
.hide:  mov qword [sc_ptr], 0
.show:  mov r9d, 1
        ; on into sc_paint

; sc_paint: r9d = 1: draw the pointer on the screen; 0: put back the picture under it.
; The pointer's picture is ARGB with the colours already times alpha.
sc_paint:
        cmp qword [sc_pic], 0
        je .ret                 ; no picture to draw it on
        mov r11, [sc_ptr]
        test r11, r11
        jz .ret                 ; hidden
        mov rax, PHYS
        add r11, rax
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, [sc_pic]
        add rbx, rax
        xor r12d, r12d          ; its row
.row:   mov eax, [sc_ptry]
        add eax, r12d           ; the screen's row
        cmp eax, [fb_h]
        jae .nrow               ; off the screen (a negative row too)
        xor r13d, r13d          ; its column
.col:   mov ecx, [sc_ptrx]
        add ecx, r13d
        cmp ecx, [fb_w]
        jae .next
        mov edx, [fb_pitch]
        imul edx, eax
        add edx, ecx
        mov rdi, [fb_base]
        lea rdi, [rdi + rdx * 4]
        test r9d, r9d
        jnz .draw
        xor edx, edx            ; the picture's pixel, or black past its edge
        cmp ecx, [sc_picw]
        jae .put
        cmp eax, [sc_pich]
        jae .put
        mov edx, [sc_picp]
        imul edx, eax
        add rdx, rbx
        mov edx, [rdx + rcx * 4]
        jmp .put
.draw:  mov edx, [sc_ptrp]
        imul edx, r12d
        add rdx, r11
        mov edx, [rdx + r13 * 4]
        mov ecx, edx
        shr ecx, 24             ; alpha
        jz .next
        cmp ecx, 255
        je .put
        neg ecx
        add ecx, 256
        mov r14d, [rdi]         ; what shows through: red and blue, then green
        mov r15d, r14d
        and r14d, 0x00FF00FF
        and r15d, 0x0000FF00
        imul r14, rcx
        imul r15, rcx
        shr r14, 8
        shr r15, 8
        and r14d, 0x00FF00FF
        and r15d, 0x0000FF00
        add edx, r14d
        add edx, r15d
.put:   mov [rdi], edx
.next:  inc r13d
        cmp r13d, [sc_ptrw]
        jb .col
.nrow:  inc r12d
        cmp r12d, [sc_ptrh]
        jb .row
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
.ret:   ret

screen_redraw:                  ; draw every cell again
        push rbx
        push r12
        xor r12d, r12d
.r:     xor ebx, ebx
.c:     mov edi, ebx
        mov esi, r12d
        call screen_draw
        inc ebx
        cmp ebx, [sc_cols]
        jb .c
        inc r12d
        cmp r12d, [sc_rows]
        jb .r
        pop r12
        pop rbx
        ret

; Draw the character at column edi, row esi, in ink r8d on paper r9d.
screen_cell:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov eax, esi
        imul eax, [sc_cols]
        add eax, edi
        movzx eax, byte [sc_text + rax]
        sub eax, 32
        cmp eax, 95
        jb .g
        xor eax, eax            ; not printable: a blank
.g:     imul eax, 13
        lea rbx, [font + rax]   ; the glyph's 13 rows
        mov r12d, [sc_scale]
        imul eax, esi, 13
        imul eax, r12d
        imul eax, [fb_pitch]
        mov ecx, edi
        shl ecx, 3
        imul ecx, r12d
        add eax, ecx
        mov r13, [fb_base]
        lea r13, [r13 + rax * 4] ; the cell's top left pixel
        mov r14d, 13
.row:   movzx r15d, byte [rbx]  ; leftmost pixel in bit 7
        mov r10d, r12d
.line:  mov rdi, r13
        mov edx, 0x80
.bit:   mov eax, r9d
        test r15d, edx
        cmovnz eax, r8d
        mov ecx, r12d
        rep stosd
        shr edx, 1
        jnz .bit
        mov eax, [fb_pitch]
        lea r13, [r13 + rax * 4]
        dec r10d
        jnz .line
        inc rbx
        dec r14d
        jnz .row
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

sc_basic:       dd 0x000000, 0xCD0000, 0x00CD00, 0xCDCD00, 0x0000EE, 0xCD00CD, 0x00CDCD, 0xE5E5E5
                dd 0x7F7F7F, 0xFF0000, 0x00FF00, 0xFFFF00, 0x5C5CFF, 0xFF00FF, 0x00FFFF, 0xFFFFFF
sc_level:       db 0, 95, 135, 175, 215, 255
sc_hi:          db 27, "[38;2;208;16;18mB", 27, "[38;2;245;205;47mr", 27, "[38;2;64;140;230mi"
                db 27, "[38;2;35;160;65mx ", 27, "[38;2;254;138;24mO", 27, "[38;2;244;244;244mS"
                db 27, "[0m ", VERSION
sc_hi_n         equ $ - sc_hi
sc_mib:         db " MiB"
sc_gib:         db " GiB"

section .bss
sc_scale:       resd 1
sc_cols:        resd 1
sc_rows:        resd 1
sc_ink:         resd 1
sc_paper:       resd 1
sc_fg:          resd 1          ; the ink new text gets
sc_state:       resd 1          ; the escape-code reader: 0 plain text, 1 after ESC,
                                ; 2 inside ESC [, 3 inside a string, 4 ESC in a string
sc_par:         resd 8          ; the numbers of an ESC [ code
sc_np:          resd 1          ; how many
sc_pad:         resd 3          ; read past the numbers by a short 38 or 48 code
sc_priv:        resd 1          ; a ? > = mark: a code we drop
sc_line:        resb 256        ; sc_hello's line
sc_saved:       resd 2          ; the cursor ESC [ s saved: column, row
sc_text:        resb SC_COLS * SC_ROWS  ; screen_swap copies these four as one block
sc_inks:        resd SC_COLS * SC_ROWS  ; each cell's ink
sc_col:         resd 1
sc_row:         resd 1
sc_alt_text:    resb SC_COLS * SC_ROWS  ; what screen_away kept, in the same order
                resd SC_COLS * SC_ROWS
                resd 2
sc_alt:         resb 1          ; on the other screen
sc_off:         resb 1          ; a program draws the screen: draw nothing
sc_late:        resb 1          ; ticks until sc_tick tells the panel once more, 0 for none
                alignb 8
sc_pic:         resq 1          ; the picture shown (physical), 0 for none
sc_picw:        resd 1          ; its width, height and bytes per line
sc_pich:        resd 1
sc_picp:        resd 1
sc_ptrp:        resd 1          ; the pointer's bytes per line
sc_ptr:         resq 1          ; the pointer's picture (physical), 0 for hidden
sc_ptrx:        resd 1          ; where its corner is
sc_ptry:        resd 1
sc_ptrw:        resd 1          ; its width and height
sc_ptrh:        resd 1
sc_reg:         resq 1          ; Intel's screen registers (sc_find): 0 not looked, 1 none
sc_miss:        resd 1          ; times the panel kept its own copy after a picture (sc_tick)
section .text
