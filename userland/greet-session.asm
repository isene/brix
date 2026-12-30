; greet-session: what brix-greet runs, as /usr/local/bin/greet-session, once you have
; proved who you are. Choice 1 is the desktop: frame and tile, started together (tile's
; connect waits for frame to listen). When either ends, every program of the session
; is asked to end (SIGTERM to its group: the status bar, astro, each glass), and
; greet-session returns to the greeter. Any other choice ends at once.
; brix-greet hands its children a plain console setting, so the desktop's own
; settings are kept here; they match LX_ENV in bricks/linux.asm.
; Build: nasm -f elf64 greet-session.asm -o greet-session.o && ld greet-session.o -o greet-session
SIGTERM equ 15

default rel
section .text
global _start
_start:
        cmp qword [rsp], 2
        jne bye
        mov rsi, [rsp + 16]             ; argv[1] must be "1"
        cmp word [rsi], "1"
        jne bye
        mov eax, 109                    ; setpgid(0, 0): a group for the session,
        xor edi, edi                    ; away from the greeter's
        xor esi, esi
        syscall
        mov eax, 80                     ; chdir to the home folder
        lea rdi, [home]
        syscall
        lea rbx, [envp]                 ; rbx = the settings: drawn by the CPU,
        mov eax, 21                     ; or by the graphics chip where its facts
        lea rdi, [chipfacts]            ; are (access: is the file there?) and no
        xor esi, esi                    ; ~/.cpudraw says otherwise
        syscall
        test eax, eax
        jnz .cpu
        mov eax, 21
        lea rdi, [cpudraw]
        xor esi, esi
        syscall
        test eax, eax
        jz .cpu
        lea rbx, [envp_chip]
.cpu:   lea r14, [path_frame]
        mov eax, 21                     ; a frame to try, put there by a session that
        lea rdi, [next_frame]           ; built one (access: may it run?). It is tried
        mov esi, 1                      ; once: renamed first, so a frame that breaks
        syscall                         ; costs one login, and the next start is the
        test eax, eax                   ; shipped frame again. To keep it, the file is
        jnz .ship                       ; put there again after a good start.
        mov eax, 82                     ; rename
        lea rdi, [next_frame]
        lea rsi, [tried_frame]
        syscall
        test eax, eax
        jnz .ship
        lea r14, [tried_frame]
.ship:  mov rdi, r14
        lea rsi, [argv_frame]
        call spawn
        mov r12d, eax                   ; r12 = frame
        lea rdi, [path_tile]
        lea rsi, [argv_tile]
        call spawn
        mov r13d, eax                   ; r13 = tile
.wait:  mov eax, 61                     ; wait4(-1): whichever ends
        mov edi, -1
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        cmp rax, -4                     ; EINTR
        je .wait
        test eax, eax
        js .done                        ; ECHILD: both are gone
        cmp eax, r12d
        je .end
        cmp eax, r13d
        jne .wait
.end:   cmp byte [ended], 0
        jne .wait
        mov byte [ended], 1
        mov eax, 13                     ; rt_sigaction(SIGTERM, ignore): the kill
        mov edi, SIGTERM                ; below reaches greet-session too
        lea rsi, [ignore]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 62                     ; kill(0, SIGTERM): the whole session
        xor edi, edi
        mov esi, SIGTERM
        syscall
        jmp .wait
.done:  xor edi, edi
        mov eax, 60
        syscall
bye:    mov eax, 60
        mov edi, 1
        syscall

; spawn: rdi = path, rsi = argv, rbx = the settings. Returns the child's number in eax (or below 0).
spawn:  mov r8, rdi
        mov r9, rsi
        mov eax, 57                     ; fork
        syscall
        test eax, eax
        jnz .r
        mov rdi, r8
        mov rsi, r9
        mov rdx, rbx
        mov eax, 59                     ; execve
        syscall
        mov eax, 60                     ; it did not start
        mov edi, 127
        syscall
.r:     ret

section .data
home:       db "/home/brix", 0
path_frame: db "/bin/frame", 0
next_frame: db "/home/brix/.next/frame", 0         ; a frame to try at the next login,
tried_frame: db "/home/brix/.next/frame.tried", 0  ; and its name once it was started
a_frame:    db "frame", 0
a_display:  db "--display", 0
path_tile:  db "/bin/tile", 0
a_tile:     db "tile", 0
chipfacts:  db "/lib/gpu/q0", 0             ; what the chip is like: only where the driver knows it
cpudraw:    db "/home/brix/.cpudraw", 0     ; the way back: with this file, all is drawn by the CPU
e0:  db "HOME=/home/brix", 0
e1:  db "PATH=/bin:/usr/bin:/home/brix/bin", 0   ; ~/bin too, as on Linux
e2:  db "TERM=xterm-256color", 0
e3:  db "USER=brix", 0
e4:  db "SHELL=/bin/bare", 0
e5:  db "DISPLAY=:7", 0
e6:  db "GSK_RENDERER=cairo", 0
e7:  db "GDK_BACKEND=x11", 0
e8:  db "NO_AT_BRIDGE=1", 0
e9:  db "XDG_RUNTIME_DIR=/tmp", 0
e10: db "WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1", 0
e11: db "GIGACAGE_ENABLED=no", 0
e12: db "LIBGL_ALWAYS_SOFTWARE=1", 0
e13: db "XCURSOR_PATH=/usr/share/chasm/xcursors", 0   ; frame's hand over a link
e14: db "WEBKIT_DISABLE_COMPOSITING_MODE=1", 0   ; WebKit paints straight to the window: no GL on one core
e15: db "INTEL_DEBUG=noccs,nofc", 0   ; Mesa: no packed colour pictures, no quick clears (the chip hangs on them here)
e16: db "GSK_RENDERER=gl", 0     ; with the chip: GTK and WebKit draw through Mesa's iris
e17: db "MESA_LOADER_DRIVER_OVERRIDE=iris", 0
e18: db "GAZE_FULL_RATE=1", 0    ; gaze: a page draws at the screen's rate, 120 a second, not near 60
e19: db "SIMPLER_KEEP_MAX=1048576", 0   ; rm, mv and cp keep no undo copy of a file over 1 MB
e20: db "EDITOR=scribe", 0      ; what pointer and git open a text in; without it, vim, which is not here
align 8
argv_frame: dq a_frame, a_display, 0
argv_tile:  dq a_tile, 0
envp:       dq e0, e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, e12, e13, e14, e15, e19, e20, 0
envp_chip:  dq e0, e1, e2, e3, e4, e5, e16, e7, e8, e9, e10, e11, e13, e15, e17, e18, e19, e20, 0
ignore:     dq 1, 0, 0, 0                   ; SIG_IGN, no flags, no mask

section .bss
status: resd 1
ended:  resb 1
