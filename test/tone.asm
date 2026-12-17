; tone: plays a 440 Hz tone for one second through /dev/dsp, as 16-bit stereo samples
; at 48 kHz, the sound card's own rate. A second of them is more than the card's ring
; takes at once, so the write must wait for the card to play some. Then
; SNDCTL_DSP_GETODELAY must say some bytes still wait to play, as a video player asks.
; Last it asks for mono, as GStreamer does: the card must take it.
; `tone -` writes the second to its output instead, as 16-bit mono at 22050 Hz, the
; way funkey's games hand their sound to aplay: `tone - | aplay -r 22050 -c 1`.
; `tone 0` plays a second of silence, which leaves the test's count of the wave alone.
; Build: nasm -f elf64 tone.asm -o tone.o && ld tone.o -o tone
RATE    equ 48000
HALF    equ RATE / 440 / 2              ; samples in half a wave
MRATE   equ 22050                       ; for `tone -`
MHALF   equ MRATE / 440 / 2

default rel
section .text
global _start
_start:
        mov r14d, 8000                  ; how loud
        cmp qword [rsp], 2
        jne .card
        mov rax, [rsp + 16]             ; argv[1]
        cmp word [rax], "-"             ; with its 0
        je mono
        cmp word [rax], "0"
        jne .card
        xor r14d, r14d                  ; tone 0: silence
.card:  mov r15b, 'o'
        mov eax, 2                      ; open("/dev/dsp", O_WRONLY)
        lea rdi, [dsp]
        mov esi, 1
        syscall
        test rax, rax
        js fail
        mov r12d, eax
        mov r15b, 'f'
        mov esi, 0xC0045005             ; SNDCTL_DSP_SETFMT: 16 bits
        mov dword [arg], 0x10
        call set
        mov esi, 0xC0045006             ; SNDCTL_DSP_CHANNELS: 2
        mov dword [arg], 2
        call set
        mov esi, 0xC0045002             ; SNDCTL_DSP_SPEED: 48 kHz
        mov dword [arg], RATE
        call set
        lea rdi, [wave]                 ; a square wave, left and right alike
        xor ecx, ecx
        xor edx, edx                    ; samples into this half
        mov eax, r14d
.w:     mov [rdi], ax
        mov [rdi + 2], ax
        add rdi, 4
        inc edx
        cmp edx, HALF
        jb .n
        xor edx, edx
        neg ax
.n:     inc ecx
        cmp ecx, RATE
        jb .w
        mov r15b, 'w'
        mov eax, 1                      ; write it all
        mov edi, r12d
        lea rsi, [wave]
        mov edx, RATE * 4
        syscall
        cmp rax, RATE * 4
        jne fail
        mov r15b, 'd'                   ; SNDCTL_DSP_GETODELAY: some of it has not
        mov dword [arg], 0              ; played yet, and no more than the card's ring
        mov eax, 16                     ; and one buffer hold
        mov edi, r12d
        mov esi, 0x80045017
        lea rdx, [arg]
        syscall
        test rax, rax
        jnz fail
        mov eax, [arg]
        test eax, eax
        jz fail
        cmp eax, 33 * 4096
        ja fail
        mov r15b, 'm'                   ; mono, as GStreamer asks: CHANNELS 1 is taken,
        mov esi, 0xC0045006             ; and a buffer then holds 2048 of the program's bytes
        mov dword [arg], 1
        call set
        mov eax, 16                     ; SNDCTL_DSP_GETOSPACE
        mov edi, r12d
        mov esi, 0x8010500C
        lea rdx, [space]
        syscall
        test rax, rax
        jnz fail
        cmp dword [space + 8], 2048
        jne fail
        mov eax, 3
        mov edi, r12d
        syscall
        lea rsi, [ok]
        mov edx, ok_len
        test r14d, r14d
        jnz .said
        lea rsi, [oks]
        mov edx, oks_len
.said:  xor ebx, ebx
        jmp say

; set: ioctl esi on /dev/dsp with arg; it fails unless the card answers what was asked.
set:    mov r13d, [arg]
        mov eax, 16
        mov edi, r12d
        lea rdx, [arg]
        syscall
        test rax, rax
        jnz fail
        cmp [arg], r13d
        jne fail
        ret

mono:   lea rdi, [wave]                 ; a square wave of 25 samples a half: 441 Hz
        xor ecx, ecx
        xor edx, edx
        mov ax, 8000
.w:     mov [rdi], ax
        add rdi, 2
        inc edx
        cmp edx, MHALF
        jb .n
        xor edx, edx
        neg ax
.n:     inc ecx
        cmp ecx, MRATE
        jb .w
        mov r15b, 'p'
        lea rsi, [wave]
        mov edx, MRATE * 2
.put:   mov eax, 1                      ; write(1, ...) until all of it went
        mov edi, 1
        push rsi
        push rdx
        syscall
        pop rdx
        pop rsi
        test rax, rax
        jle fail
        add rsi, rax
        sub rdx, rax
        jnz .put
        lea rsi, [okm]
        mov edx, okm_len
        xor ebx, ebx
        mov edi, 2                      ; the message on stderr: stdout is the sound
        mov eax, 1
        syscall
        xor edi, edi
        mov eax, 60
        syscall

fail:   mov [no + no_len - 2], r15b
        lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 60                     ; exit
        syscall

section .data
dsp:    db "/dev/dsp", 0
ok:     db "tone: 1 s of 440 Hz went to /dev/dsp", 10
ok_len  equ $ - ok
oks:    db "tone: 1 s of silence went to /dev/dsp", 10
oks_len equ $ - oks
okm:    db "tone: 1 s of 441 Hz went out at 22050 Hz", 10
okm_len equ $ - okm
no:     db "tone: failed at ?", 10
no_len  equ $ - no

section .bss
arg:    resd 1
space:  resd 4
wave:   resb RATE * 4
