; tcpip: the network: TCP, UDP and ping over IPv4, with ARP and DHCP. A card's brick (net
; or wifi) brings each frame in with FRAME; WIRE lends it one to send, and SENT gives those
; back. The network gives our address, its gateway and its name server (DHCP).
;
; The linux brick has the sockets, this one the connections. Each writes only its own
; table (SK_ and TC_ in types.inc) and reads the other's. LINK says "look at this one
; again". The bytes lie in rings linux gives: this brick fills a ring in, and takes from a
; ring out. If this brick breaks, its connections are gone, and nothing else: the base
; starts it again, linux tells it which sockets listen, and DHCP gives the address anew.
TP_OON   equ 16                 ; stretches of bytes past a gap kept per connection
TP_OOSZ  equ TP_OON * 8 + 8     ; and the bytes that takes: the stretches, then the newest
TP_LOS   equ 32                 ; frames inside this machine that wait (net_lo), a power of 2
TP_WS    equ 5                  ; a connection counts its window in 32s (window scale)
TP_CWMAX equ 0x10000            ; the most bytes a connection has out, not acked
TP_FAR   equ 10000              ; the timer ticks within this many ms with nobody asking

TF_FIN   equ 1                  ; TC_FLAGS: our FIN has gone
TF_APP   equ 2                  ; the program has closed it
TF_ACK   equ 4                  ; a segment found no free buffer: send again (net_kick)
TF_SACK  equ 8                  ; the other end reads which bytes past a gap we have
TF_LOCAL equ SO_LOCAL           ; bound to 127.x.x.x: nothing from the network reaches it
TF_ICMP  equ SO_ICMP            ; a ping socket: ICMP echo, its port is the echo's number

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
tcpip_hears equ bit(START) | bit(TICK) | bit(FAULT) | bit(FRAME) | bit(SENT) | bit(LINK) | bit(KEY)
%else
tcpip_hears equ bit(START) | bit(TICK) | bit(FAULT) | bit(FRAME) | bit(SENT) | bit(LINK)
%endif
tcpip_sends equ bit(TEXT) | bit(WIRE) | bit(LINK)
tcpip_lines equ 0
tcpip:  mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh breaks this brick with Ctrl-W
        jne .real
        cmp dword [rdi + 4], 0x17
        jne .r
        ud2
.real:
%endif
        cmp eax, TICK
        je tp_tick
        call tp_fresh
        cmp eax, FRAME
        je tp_frame
        cmp eax, LINK
        je tp_link
        cmp eax, SENT
        je tp_sent
        cmp eax, START
        je tp_start
        cmp eax, FAULT
        je tp_fault
.r:     ret

; tp_start: say that this brick is here, with no connections. A card that is on already
; (this brick was started again) says so once more when asked with an empty WIRE.
tp_start:
        mov eax, 1              ; does the CPU have RDRAND?
        push rbx
        cpuid
        pop rbx
        bt ecx, 30
        setc byte [tp_hwrand]
%ifdef TEST
        call net_test           ; test builds check the network's input checks first
        lea rsi, [nt_ok]
        mov edx, nt_ok_n
        jnc .nt
        lea rsi, [nt_bad]
        mov edx, nt_bad_n
.nt:    call print
%endif
        mov edi, LINK
        mov esi, LK_UP
        lea rdx, [tp_pub]
        call send
        mov edi, WIRE
        xor esi, esi
        xor edx, edx
        jmp send

; tp_tick: the timer: send again what nothing came back for, and ask for the address.
tp_tick:
        mov rax, [rdi + 8]
        add rax, [tp_tbase]
        mov [tp_tlast], rax
        call tp_fresh
        cmp byte [tp_lost], 0   ; a LINK was lost on a full queue: say all again
        je .w
        call tp_all
.w:     mov rcx, [tp_tcpdue]
        jrcxz .dh
        cmp rcx, [tp_now]
        ja .dh
        call tcp_timer
.dh:    mov rcx, [tp_dhdue]
        jrcxz .lo
        cmp rcx, [tp_now]
        ja .lo
        call dh_timer
.lo:    cmp dword [tp_lon], 0   ; frames whose LINK was lost
        je tp_ask
        cmp byte [tp_lop], 0
        jne tp_ask
        call tp_lodo
        ; on into tp_ask

; tp_ask: tell the timer when the first thing here is due. Changes nothing.
tp_ask: push rax
        push rcx
        mov eax, TP_FAR         ; the timer comes that soon by itself
        mov rcx, [tp_tcpdue]
        call .min
        mov rcx, [tp_dhdue]
        call .min
        cmp byte [tp_lost], 0
        je .a
        xor eax, eax
.a:     cmp eax, TP_FAR
        jae .r
        cmp eax, 10
        jae .s
        mov eax, 10
.s:     call tick_want
.r:     pop rcx
        pop rax
        ret
.min:   jrcxz .m                ; 0: not set
        sub rcx, [tp_now]
        jns .p
        xor ecx, ecx
.p:     cmp rcx, rax
        cmovb rax, rcx
.m:     ret

; tp_fresh: tp_now = the time now: the last TICK's and the ms since. It never goes back.
; Changes nothing.
tp_fresh:
        push rax
        call tick_gone
        add rax, [tp_tlast]
        cmp rax, [tp_now]
        jbe .r
        mov [tp_now], rax
.r:     pop rax
        ret

; tp_fault: a brick broke. The net brick: the frames lent to it went with it; started
; again, its SENT gives them all back. Out for good, only connections inside this machine
; work (127.0.0.1). The timer: started again it counts from 0, so add what went before.
tp_fault:
        mov rax, [rdi + 8]
%ifdef timer_id
        cmp eax, timer_id
        jne .nt
        mov rax, [tp_now]
        mov [tp_tbase], rax
        mov [tp_tlast], rax
        ret
.nt:
%endif
%ifdef net_id
        cmp eax, net_id
        jne .r
        mov dword [tp_txfree], 0
        cmp dword [rdi + 24], 0
        jne .r
        mov dword [tp_neton], 0
        mov qword [tp_dhdue], 0 ; DHCP asks no more
        jmp tp_addr
%endif
.r:     ret

; tp_frame: a frame came in, lent by the card's brick until this message has passed.
tp_frame:
        mov esi, [rdi + 4]
        mov rax, PHYS
        add rax, [rdi + 8]
        mov rdi, rax
        jmp net_frame

; tp_sent: the card sent n frames out, so their buffers are free again. With an address
; (a) it says there is a card, that takes n: then ask the network for an address. The
; third word's byte 2 says n is all it takes now: the answer to an empty WIRE.
tp_sent:
        mov eax, [rdi + 4]
        cmp byte [rdi + 26], 0
        jne .all
        cmp qword [rdi + 8], 0
        je .add
        test eax, eax
        jz .is                  ; the same card on a network anew: it has our frames yet
.all:   mov [tp_txfree], eax    ; a brick that just started has none of them
        jmp .is
.add:   add [tp_txfree], eax
.is:    cmp qword [rdi + 8], 0
        je .kick
        cmp dword [tp_neton], 0
        je .card
        cmp byte [rdi + 26], 0  ; on already, and said so because it was asked
        jne .kick
.card:  mov dword [tp_neton], 1
        mov rax, [rdi + 8]
        mov [tp_mac], rax
        push rdi                ; a new network: the hosts of the last one are not here,
        lea rdi, [tp_nbs]       ; even when the address is the same
        mov ecx, LK_NB * 16
        xor eax, eax
        cld
        rep stosb
        mov dword [tp_gwmac], -1
        mov word [tp_gwmac + 4], -1
        pop rdi
        call tp_addr
        call tp_rdrand
        mov [tp_dhxid], eax
        mov byte [tp_dhst], 1
        mov dword [tp_dhwait], 2000
        jmp dh_ask
.kick:  cmp byte [tp_txwait], 0
        jne net_kick
        ret

; tp_addr: our addresses changed: tell linux. Changes rax rcx rdx rsi rdi r8-r11.
tp_addr:
        mov edi, LINK
        mov esi, LK_ADDR
        call send
        test eax, eax
        jz tp_see.r
        mov byte [tp_lost], 1
        ret

; tp_see: connection rbx changed: tell linux, once until it has looked.
; Changes rax rcx rdx rsi rdi r8-r11.
tp_see: cmp dword [rbx + TC_TOLD], 0
        jne .r
        mov rdx, rbx
        lea rax, [tp_tcbs]
        sub rdx, rax
        shr edx, 7
        mov edi, LINK
        mov esi, LK_SEE
        call send
        test eax, eax
        jnz .lost
        mov dword [rbx + TC_TOLD], 1
.r:     ret
.lost:  mov byte [tp_lost], 1   ; the queue was full: the next TICK says it again
        jmp tp_ask

; tp_all: tell linux to look at every connection and at our addresses.
tp_all: mov byte [tp_lost], 0
        push rbx
        lea rbx, [tp_tcbs]
.t:     cmp dword [rbx + TC_GEN], 0
        je .n
        call tp_see
.n:     add rbx, TC_SIZE
        lea rax, [tp_tcbs + LK_SOCKS * TC_SIZE]
        cmp rbx, rax
        jb .t
        pop rbx
        jmp tp_addr

; tp_link: the linux brick says something, or this brick to itself.
tp_link:
        mov eax, [rdi + 4]
        cmp eax, LK_LOOK
        je .look
        cmp eax, LK_DGRAM
        je .dg
        cmp eax, LK_SEE
        je .seen
        cmp eax, LK_LOOP
        je tp_lodo
        cmp eax, LK_HI
        jne .r
        mov rax, [rdi + 8]      ; linux answers our LK_UP: where its sockets are
        mov [tp_socks], rax
.r:     ret
.dg:    cmp qword [tp_socks], 0
        je .r
        mov rax, [rdi + 8]
        jmp udp_out
.seen:  mov eax, [rdi + 8]      ; linux looked, just before us
        shl eax, 7
        lea rcx, [tp_tcbs]
        mov dword [rcx + rax + TC_TOLD], 0
        ret
.look:  mov r11, [tp_socks]     ; asked before linux said hello: meant for this brick as
        test r11, r11           ; it was before it broke
        jz .r
        mov eax, [rdi + 8]
        shl eax, 7
        push rbx
        lea rbx, [tp_tcbs]
        add rbx, rax
        add r11, rax
        call tp_look
        pop rbx
        ret

; tp_look: linux's socket r11 changed; rbx = our entry for it.
tp_look:
        mov eax, [r11 + SK_WANT]
        cmp eax, SW_LSN
        jb .r                   ; nothing to do for it yet, or no more
        mov ecx, [r11 + SK_GEN]
        cmp ecx, [rbx + TC_GEN]
        je .old
        cmp eax, SW_SPARE
        je .r                   ; tp_spare takes it when a connection comes in
        push rax
        mov rax, rbx
        call tcp_init
        pop rax
        test dword [r11 + SK_FLAGS], SO_GONE
        jnz tcp_free            ; closed before we saw it
        cmp eax, SW_CONN
        je .conn
        mov ecx, TS_UDP
        cmp eax, SW_UDP
        je .set
        mov ecx, TS_LSN
.set:   mov [rbx + TC_STATE], ecx
.r:     ret
.conn:  mov eax, [r11 + SK_RIP]
        mov [rbx + TC_RIP], eax
        mov ax, [r11 + SK_RPORT]
        mov [rbx + TC_RPORT], ax
        call tp_rdrand          ; the first number: random. The clock's count let
                                ; someone who saw one guess the next, and forge
                                ; packets into a connection they never see
        mov [rbx + TC_UNA], eax
        inc eax
        mov [rbx + TC_NXT], eax
        mov dword [rbx + TC_MSS], 536
        mov dword [rbx + TC_STATE], TS_SYN
        jmp tcp_syn
.old:   mov eax, [rbx + TC_STATE]
        test eax, eax
        jz tp_see               ; gone already: say so again
        test dword [r11 + SK_FLAGS], SO_GONE
        jnz tcp_bye
        cmp eax, TS_EST
        je .est
        mov eax, [r11 + SK_FLAGS]       ; UDP: bound, or it got its port
        and eax, TF_LOCAL | TF_ICMP
        or [rbx + TC_FLAGS], eax
        mov ax, [r11 + SK_LPORT]
        mov [rbx + TC_LPORT], ax
        ret
.est:   call tcp_out            ; the program wrote, or it read: if that made 16 KiB
        call tp_room            ; more room than the other end knows of, tell it, or
        add eax, [rbx + TC_RCV] ; it waits
        sub eax, [rbx + TC_EDGE]
        cmp eax, 0x4000
        jge tcp_ack
        ret

; tcp_bye: the program closed connection rbx.
tcp_bye:
        or dword [rbx + TC_FLAGS], TF_APP
        cmp dword [rbx + TC_STATE], TS_EST
        jne tcp_free            ; not connected, or broken: nobody to say goodbye to
        call tcp_out            ; the FIN goes after the bytes
        jmp tcp_done

; tp_spare: rax = an entry for a connection that comes in to listener r15 (linux's
; entry), or 0: linux has no rings ready, or as many wait for accept as may, counting
; those it has not seen yet. Keeps rdx, rsi and rdi.
tp_spare:
        push rsi
        mov r8, [tp_socks]
        mov rsi, r15
        sub rsi, r8
        shr esi, 7              ; which socket listens
        lea r9, [tp_tcbs]
        mov r11d, [r15 + SK_QN]
        xor r10d, r10d
        mov ecx, LK_SOCKS
.f:     cmp dword [r8 + SK_WANT], SW_SPARE
        jne .n
        mov eax, [r8 + SK_GEN]
        cmp eax, [r9 + TC_GEN]
        je .took
        mov r10, r9
        jmp .n
.took:  cmp [r9 + TC_LSN], esi
        jne .n
        inc r11d
.n:     add r8, SK_SIZE
        add r9, TC_SIZE
        dec ecx
        jnz .f
        xor eax, eax
        test r10, r10
        jz .r
        cmp r11d, LK_QMAX
        jae .r
        mov rax, r10
        lea r11, [tp_tcbs]
        sub r10, r11
        mov r11, [tp_socks]
        add r11, r10
        call tcp_init
        mov [rax + TC_LSN], esi
.r:     pop rsi
        ret

; tp_shut: ZF clear when no more bytes may go into connection rbx's ring in: the program
; closed it, or the other end said it was done. Changes nothing else.
tp_shut:
        push rax
        cmp dword [rbx + TC_EOF], 0
        jne .r
        mov rax, [rbx + TC_SK]
        test dword [rax + SK_FLAGS], SO_GONE
.r:     pop rax
        ret

; tp_room: eax = the room in connection rbx's ring in. Changes rcx.
tp_room:
        mov rcx, [rbx + TC_SK]
        mov rax, [rcx + SK_INC]
        mov eax, [rax]
        add eax, [rcx + SK_INN]
        sub eax, [rbx + TC_ITAIL]
        ret

; tp_outn: eax = the bytes in connection rbx's ring out, not acked. Changes nothing else.
tp_outn:
        mov rax, [rbx + TC_SK]
        mov rax, [rax + SK_OUTC]
        mov eax, [rax]
        sub eax, [rbx + TC_OHEAD]
        ret

; tp_put: copy edx bytes at rsi into connection rbx's ring in, or as many as there is
; room for. eax = how many. Changes rcx rsi rdi r8 r9.
tp_put: call tp_room
        cmp edx, eax
        cmovb eax, edx
        mov r9d, eax
        mov rcx, [rbx + TC_SK]
        mov rdi, [rcx + SK_IN]
        mov ecx, [rcx + SK_INN]
        lea r8d, [rcx - 1]
        and r8d, [rbx + TC_ITAIL]
        add [rbx + TC_ITAIL], eax
        sub ecx, r8d            ; up to the ring's end, then from its start
        cmp ecx, eax
        cmova ecx, eax
        sub eax, ecx
        push rdi
        add rdi, r8
        cld
        rep movsb
        pop rdi
        mov ecx, eax
        rep movsb
        mov eax, r9d
        ret

; tp_rdrand: rax = 8 random bytes. RDRAND may say "none yet" for a moment, so ask up to
; 10 times, as Intel says; with none, the clock mixed with the last state. Changes rdx.
tp_rdrand:
        cmp byte [tp_hwrand], 0
        je .clk
        mov edx, 10
.a:     rdrand rax
        jc .r
        dec edx
        jnz .a
.clk:   rdtsc
        shl rdx, 32
        or rax, rdx
        xor rax, [tp_seed]
        mov [tp_seed], rax
.r:     ret

tp_cat: lodsb                   ; copy the 0-ended rsi to rdi, without the 0
        test al, al
        jz .r
        stosb
        jmp tp_cat
.r:     ret

; tp_ip: write the address in eax, as the wire has it, at rdi as 10.0.2.15.
; Changes rax, rcx, rdx.
tp_ip:  push rbx
        mov ebx, eax
        bts rbx, 32             ; a marker: the four bytes are out when it alone is left
.d:     movzx eax, bl
        mov ecx, 100
        cmp eax, 10
        jb .one
        cmp eax, ecx
        jb .two
        xor edx, edx
        div ecx
        add al, '0'
        stosb
        mov eax, edx
.two:   xor edx, edx
        mov ecx, 10
        div ecx
        add al, '0'
        stosb
        mov eax, edx
.one:   add al, '0'
        stosb
        shr rbx, 8
        cmp rbx, 1
        je .r
        mov al, '.'
        stosb
        jmp .d
.r:     pop rbx
        ret

; udp_out: send the datagram linux put at rax (DG_ in types.inc): one from a UDP socket,
; or an ICMP echo from a ping socket. One that finds every buffer out is lost, as on a
; busy network.
udp_out:
        push rbx
        push r12
        push r14
        mov r12, rax
        mov ebx, [r12 + DG_SOCK]
        shl ebx, 7
        add rbx, [tp_socks]     ; linux's entry for the socket
        mov r14d, [r12 + DG_IP]
        mov eax, r14d
        call net_to
        push rsi                ; to which MAC
        call net_txbuf
        pop rsi
        test rdi, rdi
        jz .out                 ; lost
        mov ax, 0x0008
        call net_eth            ; IPv4
        mov r9, rdi             ; the IP header
        mov r11d, [r12 + DG_N]
        lea eax, [r11 + 28]
        test byte [rbx + SK_FLAGS], SO_ICMP
        jz .len
        sub eax, 8              ; a ping has no UDP header
.len:   xchg al, ah
        shl eax, 16
        or eax, 0x45
        mov [r9], eax
        mov dword [r9 + 4], 0x00400000  ; no number, do not fragment
        mov dword [r9 + 8], 0x1140      ; TTL 64, UDP, then the checksum
        test byte [rbx + SK_FLAGS], SO_ICMP
        jz .pr
        mov byte [r9 + 9], 1    ; ICMP
.pr:    mov eax, r14d           ; to 127.x.x.x: from that address too
        cmp al, 127
        je .src
        mov eax, [tp_me]
.src:   mov [r9 + 12], eax
        mov [r9 + 16], r14d
        mov rsi, r9
        mov ecx, 20
        xor eax, eax
        call net_sum
        not eax
        mov [r9 + 10], ax
        lea rdi, [r9 + 20]      ; the UDP header: our port, theirs, the size
        test byte [rbx + SK_FLAGS], SO_ICMP
        jnz .cp
        mov ax, [rbx + SK_LPORT]
        stosw
        mov ax, [r12 + DG_PORT]
        stosw
        lea eax, [r11 + 8]
        xchg al, ah
        stosw
        xor eax, eax            ; and no checksum, which IPv4 allows
        stosw
.cp:    lea rsi, [r12 + DG_DATA]        ; the bytes
        mov ecx, r11d
        cld
        rep movsb
        lea edx, [r11 + 42]     ; Ethernet, IP, UDP
        test byte [rbx + SK_FLAGS], SO_ICMP
        jz .tx
        sub edx, 8
        mov ax, [rbx + SK_LPORT]        ; the echo's number is our port, and its
        mov [r9 + 24], ax               ; checksum is made here, as Linux does
        mov word [r9 + 22], 0
        lea rsi, [r9 + 20]
        mov ecx, r11d
        xor eax, eax
        push rdx
        call net_sum
        pop rdx
        not eax
        mov [r9 + 22], ax
.tx:    call net_send
.out:   pop r14
        pop r12
        pop rbx
        ret

; net_kick: buffers out are free again: send what waited for one.
net_kick:
        mov byte [tp_txwait], 0
        push rbx
        lea rbx, [tp_tcbs]
.t:     cmp dword [rbx + TC_STATE], TS_EST
        jne .n
        btr dword [rbx + TC_FLAGS], 2   ; TF_ACK
        jnc .o
        call tcp_ack
.o:     call tcp_out
.n:     add rbx, TC_SIZE
        lea rax, [tp_tcbs + LK_SOCKS * TC_SIZE]
        cmp rbx, rax
        jb .t
        pop rbx
        ret

; net_frame: a frame that came in at rdi, esi bytes long.
net_frame:
        cmp esi, 42             ; shorter than any ARP, TCP or UDP packet
        jb .r
        mov ax, [rdi + 12]
        cmp ax, 0x0608          ; ARP
        je net_arpin
        cmp ax, 0x0008          ; IPv4
        jne .r
        cmp dword [rdi + 34], 0x44004300        ; from port 67 to 68 after a 20-byte
        je .dhcp                ; IP header: DHCP's answer
.ip:    cmp byte [tp_inlo], 0
        jne .to
        mov eax, [rdi + 26]     ; from the network: never "from" the loop, everyone,
        cmp al, 127             ; this machine or a group
        je .r
        cmp eax, -1
        je .r
        cmp eax, [tp_me]
        je .r
        and al, 0xF0
        cmp al, 0xE0
        je .r
.to:    mov eax, [tp_me]
        cmp [rdi + 30], eax
        je .us
        cmp byte [tp_inlo], 0   ; to 127.x.x.x: from this machine only, never from
        je .r                   ; the network
        cmp byte [rdi + 30], 127
        jne .r
.us:    mov al, [rdi + 23]
        cmp al, 6               ; TCP
        je net_tcpin
        cmp al, 17              ; UDP
        je net_udpin
        cmp al, 1               ; ICMP
        je net_icmpin
.r:     ret
.dhcp:  cmp byte [rdi + 23], 17
        jne .ip
        jmp dh_in

; net_ip4: check the IPv4 header of the frame at rdi, esi bytes long. CF when the
; packet is to be dropped: a piece of a bigger one, not IPv4, a header under 20 bytes
; or with a wrong checksum, or a length that runs past the frame or is shorter than its
; own header (it once copied up to 64 KiB of this brick's memory into a UDP socket).
; Else r8 = the IP header, r9 = what it carries, ecx = how many bytes that is. Changes
; rax and rsi.
net_ip4:
        lea r8, [rdi + 14]
        test word [r8 + 6], 0xFF3F
        jnz .no                 ; a piece of a bigger one
        movzx eax, byte [r8]
        mov ecx, eax
        shr ecx, 4
        cmp ecx, 4
        jne .no                 ; not IPv4
        and eax, 15
        shl eax, 2              ; the header's length
        cmp eax, 20
        jb .no
        lea r9, [r8 + rax]
        movzx ecx, word [r8 + 2]
        rol cx, 8               ; the packet's length
        sub esi, 14
        cmp ecx, esi
        ja .no                  ; longer than the frame
        sub ecx, eax            ; CF when shorter than its header
        jc .r
        push rcx
        push rdx
        mov ecx, eax            ; the header's own sum: all ones when it came whole
        mov rsi, r8
        xor eax, eax
        call net_sum
        pop rdx
        pop rcx
        cmp eax, 0xFFFF
        je .r                   ; with CF clear
.no:    stc
.r:     ret

; net_udpin: a UDP datagram in the frame at rdi, esi bytes long. It waits in the
; ring of the socket with its port: its size (dd), from where (dd, dw, dw 0),
; then its bytes. With no such socket, no room or a wrong checksum, it is lost.
net_udpin:
        call net_ip4
        jc .r
        movzx edx, word [r9 + 4]
        rol dx, 8
        cmp edx, ecx
        ja .r
        cmp edx, 8
        jb .r
        cmp word [r9 + 6], 0    ; 0: the sender made no checksum, which IPv4 allows
        je .nosum
        mov ecx, edx
        call net_l4ok
        jc .r
        mov edx, ecx
.nosum: sub edx, 8              ; edx = its bytes
        mov ax, [r9 + 2]        ; to which port
        lea rcx, [tp_tcbs]
        lea r10, [tp_tcbs + LK_SOCKS * TC_SIZE]
.f:     cmp dword [rcx + TC_STATE], TS_UDP
        jne .n
        cmp ax, [rcx + TC_LPORT]
        jne .n
        test byte [rcx + TC_FLAGS], TF_ICMP
        jnz .n                  ; a ping socket has no UDP port
        test byte [rcx + TC_FLAGS], TF_LOCAL
        jz .got                 ; not one bound to 127.0.0.1,
        cmp byte [tp_inlo], 0
        jne .got                ; or it is, and this came from this machine
.n:     add rcx, TC_SIZE
        cmp rcx, r10
        jb .f
        ret
.got:   push rbx
        mov rbx, rcx
        push rdx                ; its bytes
        call tp_room
        pop rdx
        sub eax, 12             ; room, after the size and address
        cmp eax, edx
        jl .full
        sub rsp, 16
        mov [rsp], edx
        mov eax, [r8 + 12]
        mov [rsp + 4], eax
        movzx eax, word [r9]
        mov [rsp + 8], eax
        push r9
        lea rsi, [rsp + 8]
        mov edx, 12
        call tp_put
        pop rsi
        add rsi, 8
        mov edx, [rsp]
        call tp_put
        add rsp, 16
        call tp_see
.full:  pop rbx
.r:     ret

; net_icmpin: an ICMP message in the frame at rdi, esi bytes long. An echo's answer
; waits in the ping socket whose port is the echo's number, the whole message, as a UDP
; datagram would. An echo this machine sent to itself (127.0.0.1) is made its own
; answer here. All else is dropped: Brix OS answers no ping from the network.
net_icmpin:
        call net_ip4
        jc .r
        cmp ecx, 8
        jb .r
        mov edx, ecx
        push rdx
        mov rsi, r9
        xor eax, eax
        call net_sum
        pop rdx
        cmp eax, 0xFFFF
        jne .r                  ; changed on the way
        cmp byte [r9], 0        ; an echo's answer
        je .mine
        cmp byte [r9], 8        ; an echo
        jne .r
        cmp byte [tp_inlo], 0
        je .r
        mov byte [r9], 0        ; 8 less in the message, so 8 more in its checksum
        add word [r9 + 2], 8
        adc word [r9 + 2], 0
.mine:  mov ax, [r9 + 4]        ; its number
        lea rcx, [tp_tcbs]
        lea r10, [tp_tcbs + LK_SOCKS * TC_SIZE]
.f:     cmp dword [rcx + TC_STATE], TS_UDP
        jne .n
        cmp ax, [rcx + TC_LPORT]
        jne .n
        test byte [rcx + TC_FLAGS], TF_ICMP
        jnz .got
.n:     add rcx, TC_SIZE
        cmp rcx, r10
        jb .f
.r:     ret
.got:   sub r9, 8               ; net_udpin skips a UDP header's 8 bytes
        jmp net_udpin.got

; net_arpin: an ARP packet at rdi, esi bytes. The gateway's tells its MAC; a question
; for our address gets an answer.
net_arpin:
        mov eax, [tp_gw]
        cmp [rdi + 28], eax
        jne .nb
        mov eax, [rdi + 22]
        mov [tp_gwmac], eax
        mov ax, [rdi + 26]
        mov [tp_gwmac + 4], ax
        jmp .ask
.nb:    mov eax, [tp_me]        ; another host on our network that asks for us or
        cmp [rdi + 38], eax     ; answers us: its MAC is kept
        jne .ask
        mov eax, [rdi + 28]
        call net_onnet
        jne .ask
        call net_nb
        mov eax, [rdi + 22]
        mov [rsi + 4], eax
        mov ax, [rdi + 26]
        mov [rsi + 8], ax
        mov word [rsi + 10], 1  ; answered
.ask:   cmp word [rdi + 20], 0x0100
        jne .r
        mov eax, [tp_me]
        cmp [rdi + 38], eax
        jne .r
        lea rsi, [rdi + 22]
        mov edx, [rdi + 28]
        mov ecx, 2
        jmp net_arpout
.r:     ret

; net_onnet: eax = an address. ZF when it is another host on our own network, one a
; frame reaches straight; not us, the gateway or a broadcast. Changes ecx edx.
net_onnet:
        mov ecx, [tp_mask]
        test ecx, ecx
        jz .no                  ; no mask: all goes by the gateway
        mov edx, eax
        xor edx, [tp_me]
        test edx, ecx
        jnz .r                  ; another network
        test edx, edx
        jz .no                  ; us
        mov edx, eax
        or edx, ecx
        cmp edx, -1
        je .no                  ; our network's broadcast
        cmp eax, [tp_gw]
        je .no
        cmp eax, eax
        ret
.no:    test esp, esp           ; ZF clear
.r:     ret

; net_nb: eax = an address on our network. rsi = its entry in tp_nbs: the one it has,
; else the next one, taken for it, with no MAC yet. An entry: dd the address, 6 bytes
; its MAC, dw 1 once an ARP answer gave it, dd when we last asked (ms, 0 never).
; Changes ecx.
net_nb:
        lea rsi, [tp_nbs]
        mov ecx, LK_NB
.f:     cmp [rsi], eax
        je .r
        add rsi, 16
        dec ecx
        jnz .f
        mov ecx, [tp_nbnext]
        inc ecx
        and ecx, LK_NB - 1
        mov [tp_nbnext], ecx
        shl ecx, 4
        lea rsi, [tp_nbs + rcx]
        mov [rsi], eax
        xor ecx, ecx
        mov [rsi + 4], rcx
        mov [rsi + 12], ecx
.r:     ret

; net_to: eax = the address a frame goes to. rsi = the MAC it goes to: every card's
; for a broadcast; for another host on our network, the one its ARP answer gave; else,
; and until that answer comes, the gateway's. A host with no answer yet gets an ARP
; question, again a second later. For 127.x.x.x or our own address the frame stays
; in this machine: tp_lo tells net_txbuf so. Changes rax rcx rdx rsi rdi.
net_to:
        cmp al, 127
        je .lo
        cmp eax, [tp_me]
        jne .net
        test eax, eax
        jnz .lo
.net:   lea rsi, [tp_bcmac]
        cmp eax, -1
        je .r
        mov ecx, [tp_mask]
        not ecx
        or ecx, [tp_me]
        cmp eax, ecx            ; our network's broadcast
        je .r
        call net_onnet
        jne .gw
        call net_nb
        cmp word [rsi + 10], 0
        je .ask
        add rsi, 4              ; its MAC
.r:     ret
.ask:   mov rcx, [tp_now]
        cmp dword [rsi + 12], 0
        je .q                   ; never asked
        mov edx, ecx
        sub edx, [rsi + 12]
        cmp edx, 1000
        jb .gw
.q:     or ecx, 1               ; 0 means never
        mov [rsi + 12], ecx
        call .arp
.gw:    lea rsi, [tp_gwmac]
        cmp dword [rsi], -1     ; not known: it did not answer yet, or the card came back
        jne .r                  ; to its network. The router drops an IP packet sent to
        mov eax, [tp_gw]        ; every card, so ask for its MAC, again a second later
        test eax, eax
        jz .r
        mov rcx, [tp_now]
        mov edx, ecx
        sub edx, [tp_gwask]
        cmp edx, 1000
        jb .r
        mov [tp_gwask], ecx
        call .arp
        lea rsi, [tp_gwmac]
        ret
.lo:    mov byte [tp_lo], 1
        lea rsi, [tp_mac]
        ret
.arp:   push r8                 ; tcp_send's flags and lengths
        push r9
        push r10
        push r11
        mov edx, eax
        lea rsi, [tp_bcmac]
        mov ecx, 1
        call net_arpout
        pop r11
        pop r10
        pop r9
        pop r8
        ret

; net_arpout: send an ARP packet: ecx = 1 to ask, 2 to answer; rsi = to which MAC,
; edx = to which address.
net_arpout:
        call net_txbuf
        test rdi, rdi
        jz .r
        push rsi
        mov ax, 0x0608
        call net_eth
        mov eax, 0x00080100     ; for Ethernet and IPv4
        stosd
        shl ecx, 24
        lea eax, [rcx + 0x0406] ; 6-byte and 4-byte addresses; ask or answer
        stosd
        lea rsi, [tp_mac]       ; from us
        movsd
        movsw
        mov eax, [tp_me]
        stosd
        pop rsi                 ; to them
        movsd
        movsw
        mov eax, edx
        stosd
        mov edx, 42
        jmp net_send
.r:     ret

; net_eth: an Ethernet header at rdi, to the MAC at rsi, from ours, of type ax.
; rdi = past it.
net_eth:
        movsd
        movsw
        lea rsi, [tp_mac]
        movsd
        movsw
        stosw
        ret

; DHCP: the network gives our address.
; tp_dhst: 1 asks for an offer (DISCOVER), 2 asks for the address offered (REQUEST),
; 3 has it, 4 asks to keep it when half the lease is gone. Each ask is sent again after
; 2 s, then 4, 8 and so on up to 64 s, until an answer comes.

; dh_ask: send the ask tp_dhst calls for, and set when to send it again.
dh_ask:
        mov eax, [tp_dhwait]
        mov rcx, [tp_now]
        add rcx, rax
        mov [tp_dhdue], rcx
        call tp_ask
        add eax, eax
        cmp eax, 64000
        jbe .w
        mov eax, 64000
.w:     mov [tp_dhwait], eax
        call net_txbuf
        test rdi, rdi
        jz .r                   ; every buffer is out: the next try sends it
        mov r9, rdi
        xor eax, eax
        mov ecx, 342
        rep stosb
        dec eax
        mov [r9], eax           ; to everyone
        mov [r9 + 4], ax
        mov eax, [tp_mac]
        mov [r9 + 6], eax
        mov ax, [tp_mac + 4]
        mov [r9 + 10], ax
        mov word [r9 + 12], 0x0008      ; IPv4
        mov dword [r9 + 14], 0x48010045 ; a 20-byte header, 328 bytes in all
        mov dword [r9 + 22], 0x1140     ; TTL 64, UDP; from 0.0.0.0
        mov dword [r9 + 30], -1         ; to 255.255.255.255
        lea rsi, [r9 + 14]
        mov ecx, 20
        xor eax, eax
        call net_sum
        not eax
        mov [r9 + 24], ax
        mov dword [r9 + 34], 0x43004400 ; UDP from port 68 to 67
        mov dword [r9 + 38], 0x3401     ; 308 bytes, no checksum
        mov dword [r9 + 42], 0x00060101 ; an ask, for Ethernet
        mov eax, [tp_dhxid]
        mov [r9 + 46], eax
        mov eax, [tp_mac]
        mov [r9 + 70], eax
        mov ax, [tp_mac + 4]
        mov [r9 + 74], ax
        mov dword [r9 + 278], 0x63538263        ; DHCP's magic number
        lea rdi, [r9 + 282]     ; then its options
        mov ax, 0x0135          ; 53: which ask
        stosw
        mov al, 1               ; DISCOVER
        cmp byte [tp_dhst], 1
        je .disc
        mov al, 3               ; REQUEST
        stosb
        mov ax, 0x0432          ; 50: the address it wants
        stosw
        mov eax, [tp_dhoff]
        stosd
        mov ax, 0x0436          ; 54: from which server
        stosw
        mov eax, [tp_dhsrv]
        stosd
        jmp .list
.disc:  stosb
.list:  mov eax, 0x03010337     ; 55: it wants the mask, the gateway, a name server
        stosd
        mov ax, 0xFF06          ; and the end
        stosw
        mov edx, 342
        jmp net_send
.r:     ret

; dh_timer: no answer came in time, or half the lease is gone.
dh_timer:
        mov al, [tp_dhst]
        cmp al, 3
        jne .n3
        mov byte [tp_dhst], 4   ; ask to keep the address
        mov dword [tp_dhwait], 2000
        jmp dh_ask
.n3:    cmp al, 2
        jne dh_ask              ; 1 and 4 ask again
        mov byte [tp_dhst], 1   ; the offer went stale: ask for a new one
        jmp dh_ask

; dh_in: a DHCP answer in the frame at rdi, esi bytes long. An offer gets our REQUEST;
; the yes (ACK) gives us the address, the gateway and the name server; a no (NAK)
; starts again.
dh_in:
        cmp esi, 282            ; up to its magic number
        jb .r
        cmp byte [rdi + 14], 0x45
        jne .r
        cmp byte [rdi + 42], 2  ; an answer
        jne .r
        mov eax, [tp_dhxid]
        cmp [rdi + 46], eax     ; to our ask
        jne .r
        cmp dword [rdi + 278], 0x63538263
        jne .r
        push rbx
        lea rbx, [rdi + rsi]    ; the end of the frame
        lea rsi, [rdi + 282]
        xor r8d, r8d            ; 53, which answer
        xor r9d, r9d            ; 54, the server
        xor r10d, r10d          ; 3, the gateway
        xor r11d, r11d          ; 6, the name server
        mov edx, -1             ; 51, the lease in seconds: none means forever
.opt:   lea rax, [rsi + 2]
        cmp rax, rbx
        ja .done
        movzx eax, byte [rsi]
        cmp al, 255
        je .done
        test al, al             ; a pad byte
        jnz .len
        inc rsi
        jmp .opt
.len:   movzx ecx, byte [rsi + 1]
        lea rcx, [rsi + rcx + 2]
        cmp rcx, rbx
        ja .done                ; runs past the frame
        cmp al, 53
        jne .four
        mov r8b, [rsi + 2]
        jmp .next
.four:  cmp byte [rsi + 1], 4   ; the rest it reads are addresses, or 4-byte seconds
        jb .next
        mov ecx, [rsi + 2]
        cmp al, 1               ; the mask of our network
        jne .o54
        mov [tp_dhmask], ecx
        jmp .next
.o54:   cmp al, 54
        jne .o3
        mov r9d, ecx
        jmp .next
.o3:    cmp al, 3
        jne .o6
        mov r10d, ecx
        jmp .next
.o6:    cmp al, 6
        jne .o51
        mov r11d, ecx
        jmp .next
.o51:   cmp al, 51
        jne .next
        bswap ecx
        mov edx, ecx
.next:  movzx ecx, byte [rsi + 1]
        lea rsi, [rsi + rcx + 2]
        jmp .opt
.done:  mov eax, [rdi + 58]     ; the address it offers or gives
        cmp r8b, 2
        je .offer
        cmp r8b, 5
        je .ack
        cmp r8b, 6
        jne .out
        cmp r9d, [tp_dhsrv]     ; NAK: from the server asked, while an ask is out. Any
        jne .out                ; machine on the network could say it, and then hand
        mov cl, [tp_dhst]       ; out its own gateway
        cmp cl, 2
        je .nak
        cmp cl, 4
        jne .out
.nak:   mov byte [tp_dhst], 1
        jmp .ask
.offer: cmp byte [tp_dhst], 1
        jne .out                ; the first offer only
        mov [tp_dhoff], eax
        mov [tp_dhsrv], r9d
        mov byte [tp_dhst], 2
.ask:   mov dword [tp_dhwait], 2000
        pop rbx
        jmp dh_ask
.ack:   cmp r9d, [tp_dhsrv]     ; from the server asked
        jne .out
        mov cl, [tp_dhst]
        cmp cl, 2
        je .yes
        cmp cl, 4
        jne .out
.yes:   mov byte [tp_dhst], 3
        mov ecx, [tp_dhmask]
        mov [tp_mask], ecx
        call dh_half            ; ask to keep it when half the lease is gone
        jrcxz .due
        add rcx, [tp_now]
.due:   mov [tp_dhdue], rcx
        call tp_ask
        cmp eax, [tp_me]
        jne .new
        cmp r10d, [tp_gw]
        jne .new
        mov [tp_dns], r11d
        call tp_addr
        jmp .out                ; kept, as it was
.new:   mov [tp_me], eax
        mov [tp_gw], r10d
        mov [tp_dns], r11d
        lea rdi, [tp_line]
        lea rsi, [dh_got]
        call tp_cat
        mov eax, [tp_me]
        call tp_ip
        lea rsi, [dh_gway]
        call tp_cat
        mov eax, [tp_gw]
        call tp_ip
        lea rsi, [dh_names]
        call tp_cat
        mov eax, [tp_dns]
        call tp_ip
        mov byte [rdi], 10
        inc rdi
        lea rsi, [tp_line]
        mov rdx, rdi
        sub rdx, rsi
        call print
        call tp_addr
        pop rbx
        mov dword [tp_gwmac], -1        ; the gateway's MAC: everyone's, until it answers
        mov word [tp_gwmac + 4], -1
        lea rsi, [tp_gwmac]
        mov edx, [tp_gw]
        mov ecx, 1
        jmp net_arpout
.out:   pop rbx
.r:     ret

%ifdef TEST
; net_test: feed net_ip4, tcp_rstok and dh_half what they must refuse or allow. CF if
; one answers wrong. The old code took the frames with a 60-byte and a 16-byte header,
; and later those with a wrong header checksum or version.
net_test:
        push rbx
        push r13
        lea rbx, [nt_frames]
        mov r13d, nt_frames_n
.f:     mov rdi, rbx
        mov esi, 42
        call net_ip4
        setnc al
        cmp al, [rbx + 56]      ; 1 when it is to be taken
        jne .bad
        test al, al
        jz .nx
        cmp ecx, 8              ; the UDP header alone
        jne .bad
.nx:    add rbx, 57
        dec r13d
        jnz .f
        lea rbx, [nt_tcb]       ; a connection that waits for byte 1000
        lea r13, [nt_tcp]
        mov dword [rbx + TC_STATE], TS_EST
        mov dword [rbx + TC_RCV], 1000
        mov dword [r13 + 4], 0xE7030000         ; 999, as the wire has it
        call tcp_rstok
        je .bad
        mov dword [r13 + 4], 0xE8030000         ; 1000
        call tcp_rstok
        jne .bad
        mov dword [rbx + TC_STATE], TS_SYN      ; one that waits for its SYN's answer
        mov dword [rbx + TC_NXT], 5000
        mov dword [r13 + 8], 0x88130000         ; 5000
        mov byte [r13 + 13], 4                  ; RST alone
        call tcp_rstok
        je .bad
        mov byte [r13 + 13], 0x14               ; RST and ACK
        call tcp_rstok
        jne .bad
        mov dword [r13 + 8], 0x87130000         ; 4999
        call tcp_rstok
        je .bad
        xor edx, edx            ; a lease of 0: ask again in 30 s
        call dh_half
        cmp rcx, 30000
        jne .bad
        mov edx, -1             ; forever: never
        call dh_half
        test rcx, rcx
        jnz .bad
        mov edx, 7200           ; two hours: in one
        call dh_half
        cmp rcx, 3600000
        jne .bad
        lea rdi, [nt_dh]        ; DHCP answers from a server never asked: a NAK while
        mov byte [rdi + 14], 0x45       ; the address is kept, then a NAK and an ACK
        mov byte [rdi + 42], 2          ; while an ask is out. Nothing may change
        mov eax, [tp_dhxid]
        mov [rdi + 46], eax
        mov dword [rdi + 278], 0x63538263
        mov dword [rdi + 282], 0x36060135       ; 53, 1, NAK; 54, 4, 2.2.2.2;
        mov byte [rdi + 286], 4                 ; 1, 4, 255.0.0.0; the end
        mov dword [rdi + 287], 0x02020202
        mov word [rdi + 291], 0x0401
        mov dword [rdi + 293], 0x000000FF
        mov byte [rdi + 297], 255
        movzx eax, byte [tp_dhst]
        push rax
        push qword [tp_dhsrv]
        mov r13d, [tp_mask]
        mov dword [tp_dhsrv], 0x01010101
        mov bl, 3
        call .try
        jne .dhbad
        mov bl, 2
        call .try
        jne .dhbad
        mov byte [nt_dh + 284], 5
        call .try
        jne .dhbad
        pop rax
        mov [tp_dhsrv], eax
        pop rax
        mov [tp_dhst], al
        clc
        jmp .out
.dhbad: pop rax
        mov [tp_dhsrv], eax
        pop rax
        mov [tp_dhst], al
.bad:   stc
.out:   pop r13
        pop rbx
        ret
.try:   mov [tp_dhst], bl       ; one DHCP answer in state bl: ZF if nothing changed
        lea rdi, [nt_dh]
        mov esi, 300
        push rbx
        push r13
        call dh_in
        pop r13
        pop rbx
        cmp [tp_dhst], bl
        jne .t
        cmp [tp_mask], r13d
.t:     ret

; Frames for net_test, 42 bytes long: Ethernet, then an IPv4 header (its first byte,
; its length, its flags, and what to flip in its checksum, made right here), then 57th
; byte 1 when net_ip4 is to take it.
%macro NTF 5
        times 14 db 0
        db %1, 0, (%2) >> 8, (%2) & 255, 0, 0, %3, 0
%assign ntck ((%1) << 8) + (%2) + ((%3) << 8)
%assign ntck (~((ntck & 0xFFFF) + (ntck >> 16)) & 0xFFFF) ^ (%4)
        db 0, 0, ntck >> 8, ntck & 255  ; no TTL or protocol, then the checksum
        times 30 db 0
        db %5
%endmacro
nt_frames:
        NTF 0x45, 28, 0, 0, 1           ; a UDP header and nothing else: taken
        NTF 0x4F, 28, 0, 0, 0           ; a 60-byte header in a 28-byte packet
        NTF 0x44, 28, 0, 0, 0           ; a 16-byte header
        NTF 0x45, 28, 0x20, 0, 0        ; a piece of a bigger packet
        NTF 0x45, 100, 0, 0, 0          ; longer than the frame
        NTF 0x45, 28, 0, 0x100, 0       ; a wrong header checksum
        NTF 0x65, 28, 0, 0, 0           ; IP version 6
nt_frames_n equ ($ - nt_frames) / 57
nt_ok:  db "tcpip: the network input checks are right", 10
nt_ok_n equ $ - nt_ok
nt_bad: db "tcpip: the network input checks are WRONG", 10
nt_bad_n equ $ - nt_bad
%endif

; dh_half: edx = the lease in seconds, -1 for forever. rcx = when to ask to keep it,
; in ms from now: half the lease, but never under 30 s (a lease of 0 would ask again
; and again), and 0 for never.
dh_half:
        xor ecx, ecx
        cmp edx, -1
        je .r
        mov ecx, edx
        cmp ecx, 60
        jae .h
        mov ecx, 60
.h:     imul rcx, rcx, 500
.r:     ret

; net_txbuf: rdi = room for the next frame out, or 0 while the card has every buffer.
; A frame net_to found for this machine gets a place in the loop ring instead, or 0
; while that is full. Changes rax.
net_txbuf:
        xor edi, edi
        movzx eax, byte [tp_lo]
        mov byte [tp_lo], 0
        mov [tp_lotx], al
        test eax, eax
        jnz .lo
        cmp dword [tp_txfree], 0
        je .r
        movzx eax, byte [tp_ntxw]
        and eax, NET_TXBUFS - 1
        shl eax, 11
        lea rdi, [tp_ntx + rax]
.r:     ret
.lo:    cmp dword [tp_lon], TP_LOS
        jae .r                  ; TCP sends it again (net_kick, after tp_lodo)
        mov eax, [tp_low]
        and eax, TP_LOS - 1
        shl eax, 11
        lea rdi, [tp_lobuf + rax]
        ret

; net_send: lend the card the frame from net_txbuf, edx bytes long, with WIRE.
; Changes rax, rdx, rdi.
net_send:
        cmp byte [tp_lotx], 0
        jne net_lo
        push rsi
        push r9
        push r10
        mov esi, edx
        movzx eax, byte [tp_ntxw]
        and eax, NET_TXBUFS - 1
        shl eax, 11
        lea rax, [tp_ntx + rax]
        call phys
        mov rdx, rax
        mov edi, WIRE
        call send
        test eax, eax
        jnz .r                  ; lost on a full queue, as a frame on a wire can be
        inc byte [tp_ntxw]
        dec dword [tp_txfree]
.r:     pop r10
        pop r9
        pop rsi
        ret

; net_lo: the frame from net_txbuf, edx bytes long, is for this machine. It waits in
; the loop ring; the next LINK of our own hands it to net_frame (tp_lodo).
net_lo:
        mov byte [tp_lotx], 0
        mov eax, [tp_low]
        and eax, TP_LOS - 1
        mov [tp_lolen + rax * 4], edx
        inc dword [tp_low]
        inc dword [tp_lon]
        cmp byte [tp_lop], 0
        jne .r
        push rsi
        push r9
        push r10
        mov edi, LINK
        mov esi, LK_LOOP
        call send
        test eax, eax
        setz [tp_lop]           ; lost on a full queue: the next TICK sees to it
        pop r10
        pop r9
        pop rsi
.r:     ret

; tp_lodo: hand net_frame each frame in the loop ring, those there now: the answers
; they make wait for the next time. Then send what waited for room in it.
tp_lodo:
        mov byte [tp_lop], 0
        push qword [tp_low]
.f:     mov eax, [tp_lor]
        cmp eax, [rsp]
        je .done
        and eax, TP_LOS - 1
        mov esi, [tp_lolen + rax * 4]
        shl eax, 11
        lea rdi, [tp_lobuf + rax]
        mov byte [tp_inlo], 1
        call net_frame
        mov byte [tp_inlo], 0
        inc dword [tp_lor]
        dec dword [tp_lon]
        jmp .f
.done:  pop rax
        cmp byte [tp_txwait], 0
        jne net_kick
        ret

; net_sum: add ecx bytes at rsi to the sum in eax, as the Internet checksum adds.
; eax = the sum, in 16 bits. Changes rcx, rdx, rsi. It adds 8 bytes at a time: the sum
; is the same whatever the size of the pieces, when each carry is added back in.
net_sum:
        mov eax, eax
        mov edx, ecx
        shr ecx, 3
        jz .tail
.q:     add rax, [rsi]
        adc rax, 0
        add rsi, 8
        dec ecx
        jnz .q
.tail:  test dl, 4
        jz .t2
        mov ecx, [rsi]
        add rax, rcx
        adc rax, 0
        add rsi, 4
.t2:    test dl, 2
        jz .t1
        movzx ecx, word [rsi]
        add rax, rcx
        adc rax, 0
        add rsi, 2
.t1:    test dl, 1
        jz .f32
        movzx ecx, byte [rsi]
        add rax, rcx
        adc rax, 0
.f32:   mov rdx, rax
        shr rdx, 32
        mov eax, eax
        add rax, rdx
.fold:  mov rdx, rax
        shr rdx, 16
        movzx eax, ax
        add rax, rdx
        cmp rax, 0xFFFF
        ja .fold
        ret

; net_l4ok: is the checksum of the TCP or UDP segment at r9, ecx bytes, in the IPv4
; packet at r8 right? CF when not. Keeps rcx, r8 and r9; changes rax, rdx and rsi.
net_l4ok:
        push rcx
        mov eax, ecx            ; first what the sum covers with it: the length, the
        xchg al, ah             ; protocol and both addresses
        movzx edx, byte [r8 + 9]
        shl edx, 8
        add eax, edx
        lea rsi, [r8 + 12]
        mov ecx, 8
        call net_sum
        mov ecx, [rsp]
        mov rsi, r9
        call net_sum
        pop rcx
        cmp eax, 0xFFFF         ; a right one sums to all ones, and CF is clear
        je .r
        stc
.r:     ret

; net_tcpin: a TCP segment in the frame at rdi, esi bytes long. One whose checksum is
; wrong was changed on the way, and is dropped.
net_tcpin:
        push rbx
        push r12
        push r13
        push r14
        push r15
        call net_ip4
        jc .out
        call net_l4ok
        jc .out
        mov r12, r8             ; the IP header
        mov r13, r9             ; the TCP header
        mov r14d, ecx
        movzx eax, byte [r13 + 12]
        and eax, 0xF0           ; its length, in 4-byte words, above 4 bits kept free
        shr eax, 2
        cmp eax, 20
        jb .out
        lea r15, [r13 + rax]    ; the bytes
        sub r14d, eax           ; how many
        jb .out
        mov eax, [r12 + 12]     ; from where
        mov edx, [r13]          ; their port, then ours
        lea rbx, [tp_tcbs]
.f:     cmp dword [rbx + TC_STATE], TS_SYN
        jb .n
        cmp eax, [rbx + TC_RIP]
        jne .n
        cmp edx, [rbx + TC_RPORT]
        je .got
.n:     add rbx, TC_SIZE
        lea rcx, [tp_tcbs + LK_SOCKS * TC_SIZE]
        cmp rbx, rcx
        jb .f
        movzx eax, byte [r13 + 13]
        and eax, 0x16           ; SYN, RST, ACK
        cmp eax, 2              ; a SYN alone: a socket may listen on that port
        je .syn
        cmp eax, 0x10           ; an ACK alone: it may answer our SYN, ACK
        jne .rst
        call tcp_accept
        jc .out                 ; its listener's queue is full
        test rbx, rbx
        jnz .got                ; a new connection: this segment is its first
.rst:   call tcp_rst            ; no connection of ours
        jmp .out
.syn:   call tcp_passive
        jmp .out
.got:   movzx eax, byte [r13 + 13]
        test al, 4              ; RST: it is gone, if it is from the other end
        jz .live
        call tcp_rstok
        je .reset
        jmp .out                ; a guess at the ports: never mind it
.live:  cmp dword [rbx + TC_STATE], TS_SYN
        jne .est
        and al, 0x12            ; SYN and ACK, for our SYN: connected
        cmp al, 0x12
        jne .out
        mov eax, [r13 + 8]
        bswap eax
        cmp eax, [rbx + TC_NXT]
        jne .out
        mov [rbx + TC_UNA], eax
        mov eax, [r13 + 4]
        bswap eax
        inc eax                 ; its SYN takes a number
        mov [rbx + TC_RCV], eax
        call tcp_oo0
        call tcp_mss
        cmp byte [tp_sackin], 0
        je .nsk
        or dword [rbx + TC_FLAGS], TF_SACK
.nsk:   mov al, [tp_wsin]       ; it scales windows too: from now on both ends do
        test al, al
        jz .nows
        dec al
        mov [rbx + TC_FLAGS + 3], al
        mov byte [rbx + TC_FLAGS + 2], TP_WS
.nows:  mov dword [rbx + TC_STATE], TS_EST
        call tcp_heard
        mov dword [rbx + TC_TRIES], 0
        mov qword [rbx + TC_DUE], 0
        movzx eax, word [r13 + 14]
        xchg al, ah
        mov [rbx + TC_WND], eax
        call tcp_ack
        call tcp_out            ; what the program wrote while it waited
        call tp_see
        jmp .out
.reset: mov eax, 104            ; ECONNRESET
        cmp dword [rbx + TC_STATE], TS_SYN
        jne .fail
        mov al, 111             ; ECONNREFUSED
.fail:  call tcp_fail
        jmp .out
.est:   call tcp_heard          ; it is there: ask again only after a quiet minute
        test al, 0x10           ; an ACK: bytes the other end has
        jz .data
        mov eax, [r13 + 8]
        bswap eax
        mov ecx, eax
        sub ecx, [rbx + TC_UNA] ; new to us
        jz .dup
        mov edx, [rbx + TC_NXT]
        sub edx, [rbx + TC_UNA]
        cmp ecx, edx
        ja .wnd                 ; past what we sent
        mov [rbx + TC_UNA], eax
        call tp_outn
        cmp ecx, eax
        cmova ecx, eax          ; our FIN takes a number, but no byte
        add [rbx + TC_OHEAD], ecx
        mov dword [rbx + TC_TRIES], 0
        mov qword [rbx + TC_DUE], 0
        call tcp_grow
        call tp_see             ; a writer may wait for room
        jmp .wnd
.dup:   test r14d, r14d
        jnz .wnd
        test byte [r13 + 13], 3 ; a SYN or FIN is no sign of loss
        jnz .wnd
        mov eax, [rbx + TC_NXT]
        cmp eax, [rbx + TC_UNA]
        je .wnd                 ; nothing is out
        call tcp_dup
.wnd:   movzx eax, word [r13 + 14]
        xchg al, ah
        movzx ecx, byte [rbx + TC_FLAGS + 3]    ; its scale, 0 if none was agreed
        shl eax, cl
        mov [rbx + TC_WND], eax
        test eax, eax           ; a shut window, said by a peer that answers: it is
        jnz .data               ; there, so keep asking at the slowest pace and do
        cmp dword [rbx + TC_TRIES], 5   ; not give the connection up (an ssh stopped
        jbe .data                       ; with Ctrl-S once lost it after two minutes)
        mov dword [rbx + TC_TRIES], 5
.data:  mov eax, [r13 + 4]
        bswap eax
        mov ecx, [rbx + TC_RCV]
        sub ecx, eax            ; bytes of it we have already
        js .gap                 ; it starts past a gap: keep it for when the gap fills
        cmp ecx, r14d
        jae .fin                ; nothing new
        lea rsi, [r15 + rcx]
        mov edx, r14d
        sub edx, ecx
        call tp_shut
        jnz .drop               ; the program has closed it: keep nothing
        call tp_put             ; what does not fit was past our window
        add [rbx + TC_RCV], eax
        call tcp_oojoin
        call tp_see
        jmp .fin
.drop:  add [rbx + TC_RCV], edx
.fin:   test byte [r13 + 13], 1 ; FIN: no more bytes come
        jz .ack
        mov eax, [r13 + 4]
        bswap eax
        add eax, r14d
        cmp eax, [rbx + TC_RCV]
        jne .ack                ; bytes before it are missing, or it came before
        inc dword [rbx + TC_RCV]
        mov dword [rbx + TC_EOF], 1     ; reads now end
        call tp_see
.ack:   test r14d, r14d         ; bytes or a FIN, new or not: say what we have
        jnz .send
        test byte [r13 + 13], 1
        jnz .send
        mov eax, [r13 + 4]      ; no bytes and a number that is not the next one: the
        bswap eax               ; other end asks whether we are still here
        cmp eax, [rbx + TC_RCV]
        je .more
.send:  call tcp_ack
.more:  call tcp_out
        call tcp_done
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret
.gap:   call tcp_ookeep
        jmp .ack

; Bytes that come after a gap are kept, not dropped: one lost segment used to cost every
; segment after it, which the other end then sent again one at a time. They go into the
; ring in where they belong, past its tail. tp_oos notes up to TP_OON stretches kept
; per connection: each its first number and the number after its last (equal: none),
; then which stretch changed last. A segment that touches stretches joins them; one that
; finds no free place is dropped. When a gap fills, the channel's tail jumps over the
; stretch behind it. An answer names up to three stretches (SACK), the newest first, so
; the other end sends only what is missing.

; tcp_oop: rdx = the stretches of connection rbx. Changes nothing else.
tcp_oop:
        mov rdx, rbx
        sub rdx, tp_tcbs
        shr rdx, 7
        imul rdx, rdx, TP_OOSZ
        add rdx, tp_oos
        ret

; tcp_oo0: connection rbx starts: nothing is kept. Changes nothing else.
tcp_oo0:
        push rax
        push rcx
        push rdx
        push rdi
        call tcp_oop
        mov rdi, rdx
        mov ecx, TP_OOSZ / 8
        xor eax, eax
        cld
        rep stosq
        pop rdi
        pop rdx
        pop rcx
        pop rax
        ret

; tcp_ookeep: a segment for connection rbx that starts past a gap: r13 = its TCP header,
; r15 = its bytes, r14d = how many. Changes rax, rcx, rdx, rsi, rdi, r8-r11.
tcp_ookeep:
        test r14d, r14d
        jz .r
        call tp_shut
        jnz .r                  ; the program has closed it
        call tp_room            ; eax = the ring's room
        mov r10d, [r13 + 4]
        bswap r10d              ; the segment's first number
        mov r8d, r10d
        sub r8d, [rbx + TC_RCV] ; how far past the tail it goes
        lea edx, [r8 + r14]
        cmp edx, eax
        ja .r                   ; past our window
        lea r11d, [r10 + r14]   ; the number after its last
        call tcp_oop
        mov r9, rdx
        xor ecx, ecx
.i:     mov eax, [r9 + rcx * 8] ; every stretch it touches joins it
        mov edx, [r9 + rcx * 8 + 4]
        cmp eax, edx
        je .ni
        mov esi, edx
        sub esi, r10d
        js .ni                  ; it starts past this stretch's end
        mov esi, r11d
        sub esi, eax
        js .ni                  ; it ends before this stretch starts
        mov esi, r10d
        sub esi, eax
        js .i1
        mov r10d, eax           ; the stretch starts earlier
.i1:    mov esi, r11d
        sub esi, edx
        jns .i2
        mov r11d, edx           ; the stretch ends later
.i2:    mov qword [r9 + rcx * 8], 0
.ni:    inc ecx
        cmp ecx, TP_OON
        jb .i
        xor ecx, ecx
.f:     mov eax, [r9 + rcx * 8] ; a free place for what it is now
        cmp eax, [r9 + rcx * 8 + 4]
        je .put
        inc ecx
        cmp ecx, TP_OON
        jb .f
        jmp .r                  ; none: it comes again later
.put:   mov [r9 + rcx * 8], r10d
        mov [r9 + rcx * 8 + 4], r11d
        mov [r9 + TP_OON * 8], ecx
        add r8d, [rbx + TC_ITAIL]       ; copy it to where it belongs in the ring
        mov r9d, r8d
        mov rcx, [rbx + TC_SK]
        mov rdi, [rcx + SK_IN]
        mov ecx, [rcx + SK_INN]
        lea r8d, [rcx - 1]
        and r8d, r9d
        mov eax, r14d
        sub ecx, r8d            ; up to the ring's end, then from its start
        cmp ecx, eax
        cmova ecx, eax
        sub eax, ecx
        mov rsi, r15
        push rdi
        add rdi, r8
        cld
        rep movsb
        pop rdi
        mov ecx, eax
        rep movsb
.r:     ret

; tcp_oojoin: bytes came in order for connection rbx. Each stretch they reach is taken
; in: the tail and TC_RCV jump to its end. Changes rax, rcx, rdx, r9.
tcp_oojoin:
        push r8
        call tcp_oop
        mov r9, rdx
.again: xor r8d, r8d
.i:     mov eax, [r9 + r8 * 8]
        mov edx, [r9 + r8 * 8 + 4]
        cmp eax, edx
        je .n
        mov ecx, [rbx + TC_RCV]
        sub eax, ecx
        jg .n                   ; a gap before it is still there
        mov qword [r9 + r8 * 8], 0
        sub edx, ecx            ; the bytes of it that are new
        jle .n
        add [rbx + TC_RCV], edx
        add [rbx + TC_ITAIL], edx
        jmp .again
.n:     inc r8d
        cmp r8d, TP_OON
        jb .i
        pop r8
        ret

; tcp_lsn: rbx = the socket that listens on the port of the segment at r13, or 0. One
; bound to 127.0.0.1 hears only this machine. Changes rcx, rdx.
tcp_lsn:
        mov dx, [r13 + 2]       ; our port
        lea rbx, [tp_tcbs]
.f:     cmp dword [rbx + TC_STATE], TS_LSN
        jne .n
        cmp dx, [rbx + TC_LPORT]
        jne .n
        test byte [rbx + TC_FLAGS], TF_LOCAL
        jz .r                   ; not one bound to 127.0.0.1,
        cmp byte [tp_inlo], 0
        jne .r                  ; or it is, and this came from this machine
.n:     add rbx, TC_SIZE
        lea rcx, [tp_tcbs + LK_SOCKS * TC_SIZE]
        cmp rbx, rcx
        jb .f
        xor ebx, ebx
.r:     ret

; tcp_passive: a SYN that found no connection (r12, r13, r14 as in net_tcpin). If a
; socket listens on its port with room in its queue, a SYN, ACK answers it; with its
; queue full, nothing does, as on Linux, and the client sends its SYN again; with no
; socket, a reset does. Nothing is kept: the SYN, ACK's number is a cookie (tcp_cookie), and the ACK
; that comes back makes the connection (tcp_accept). So SYNs from forged addresses,
; which never come back, fill no table (SYN cookies, RFC 4987).
tcp_passive:
        push rbx
        call tcp_lsn
        test rbx, rbx
        jz .rst
        mov rax, [rbx + TC_SK]
        cmp dword [rax + SK_QN], LK_QMAX
        jae .out                ; its queue is full
        lea rbx, [tp_tcbrst]    ; the answer, made in the spare connection
        mov eax, [r12 + 12]
        mov [rbx + TC_RIP], eax
        mov eax, [r13]          ; their port, then ours
        mov [rbx + TC_RPORT], eax
        mov edi, [r13 + 4]
        bswap edi               ; their first number
        lea eax, [rdi + 1]      ; its SYN takes a number
        mov [rbx + TC_RCV], eax
        call tcp_oo0
        mov dword [rbx + TC_MSS], 536
        call tcp_mss
        mov eax, [rbx + TC_MSS] ; the MSS index: the biggest in tcp_msss it may take
        xor edx, edx
.m:     cmp edx, 3
        je .c
        cmp ax, [tcp_msss + rdx * 2 + 2]
        jb .c
        inc edx
        jmp .m
.c:     mov rsi, [tp_now]
        shr rsi, 16             ; the time slot, 65.5 s
        call tcp_cookie
        mov [rbx + TC_UNA], eax
        mov r8d, 0x12           ; SYN, ACK
        xor r9d, r9d
        xor r10d, r10d
        call tcp_send
        jmp .out
.rst:   call tcp_rst
.out:   pop rbx
        ret

; tcp_accept: an ACK alone that found no connection (r12, r13, r14 as in net_tcpin).
; If its number less one is a cookie from this time slot or the last one, and a socket
; listens on its port with room in its queue, it makes a new connection, connected,
; that waits for accept. rbx = the connection, or 0; CF when the queue was full: then
; the segment is dropped, as on Linux, and the client sends it again.
tcp_accept:
        push r15
        call tcp_lsn
        test rbx, rbx
        jz .out
        mov r15, [rbx + TC_SK]
        cmp dword [r15 + SK_QN], LK_QMAX
        jae .full
        mov edi, [r13 + 4]
        bswap edi
        dec edi                 ; their first number
        mov eax, [r13 + 8]
        bswap eax
        dec eax                 ; the cookie, if it is one
        mov edx, eax
        shr edx, 28
        and edx, 3              ; its MSS index
        mov rsi, [tp_now]
        shr rsi, 16             ; this time slot,
        mov ecx, esi
        shl ecx, 30
        xor ecx, eax
        shr ecx, 30
        jz .slot
        dec esi                 ; or the last one
        mov ecx, esi
        shl ecx, 30
        xor ecx, eax
        shr ecx, 30
        jnz .no
.slot:  push rax
        call tcp_cookie
        pop rcx
        cmp eax, ecx
        jne .no
        lea esi, [rcx + 1]      ; our SYN took a number
        call tp_spare           ; keeps rsi, rdx and rdi
        test rax, rax
        jz .full                ; none is ready: the client sends it again
        mov rbx, rax
        mov eax, [r12 + 12]
        mov [rbx + TC_RIP], eax
        mov eax, [r13]          ; their port, then ours
        mov [rbx + TC_RPORT], eax
        mov [rbx + TC_UNA], esi
        mov [rbx + TC_NXT], esi
        inc edi                 ; their SYN took a number
        mov [rbx + TC_RCV], edi
        call tcp_oo0
        add edi, 0xFFFF         ; the room our SYN, ACK told of
        mov [rbx + TC_EDGE], edi
        movzx eax, word [tcp_msss + rdx * 2]
        mov [rbx + TC_MSS], eax
        mov dword [rbx + TC_STATE], TS_EST
        call tp_see             ; linux makes its file: accept may wait
        jmp .out
.no:    xor ebx, ebx
.out:   pop r15
        clc
        ret
.full:  xor ebx, ebx
        pop r15
        stc
        ret

tcp_msss:       dw 536, 1300, 1440, 1460        ; the MSS a cookie can say, as Linux's

; tcp_cookie: eax = our first number for a connection from the address at [r12 + 12],
; the ports at [r13], their first number edi, time slot esi and MSS index edx (0-3).
; It is the slot's low 2 bits, the index, then 28 bits of SipHash-2-4 of all of them,
; keyed by a secret made at the first use: someone who never sees our SYN, ACK guesses
; it 1 time in 2^28. Changes rcx.
tcp_cookie:
        push rdx
        push r8
        push r9
        push r10
        push r11
        mov rax, [tp_ckey]
        or rax, [tp_ckey + 8]
        jnz .k
        call tp_rdrand
        mov [tp_ckey], rax
        call tp_rdrand
        mov [tp_ckey + 8], rax
        mov rdx, [rsp + 32]     ; tp_rdrand changed it
.k:     mov r8, 0x736f6d6570736575      ; SipHash's four words, from the secret
        xor r8, [tp_ckey]
        mov r9, 0x646f72616e646f6d
        xor r9, [tp_ckey + 8]
        mov r10, 0x6c7967656e657261
        xor r10, [tp_ckey]
        mov r11, 0x7465646279746573
        xor r11, [tp_ckey + 8]
        mov eax, [r13]          ; the ports, then the address
        shl rax, 32
        mov ecx, [r12 + 12]
        or rax, rcx
        call .eat
        lea eax, [rsi * 4 + rdx]        ; the slot and the index, then their number
        shl rax, 32
        mov ecx, edi
        or rax, rcx
        call .eat
        mov rax, 16 << 56       ; the length, 16 bytes
        call .eat
        xor r10, 0xFF
        call .round
        call .round
        call .round
        call .round
        xor r8, r9
        xor r8, r10
        xor r8, r11
        mov eax, esi
        shl eax, 2
        or eax, edx
        shl eax, 28
        and r8d, 0x0FFFFFFF
        or eax, r8d
        pop r11
        pop r10
        pop r9
        pop r8
        pop rdx
        ret
.eat:   xor r11, rax            ; one 8-byte word
        call .round
        call .round
        xor r8, rax
        ret
.round: add r8, r9
        rol r9, 13
        xor r9, r8
        rol r8, 32
        add r10, r11
        rol r11, 16
        xor r11, r10
        add r8, r11
        rol r11, 21
        xor r11, r8
        add r10, r9
        rol r9, 17
        xor r9, r10
        rol r10, 32
        ret

; tcp_rstok: may the RST in the TCP header at r13 end the connection at rbx? ZF when
; it may: its number is the next one we wait for, or, while we wait for the answer to
; our SYN, it answers it (ACK of our number). Anyone who can guess the ports and
; addresses could send one with any number (RFC 5961). Changes rax.
tcp_rstok:
        cmp dword [rbx + TC_STATE], TS_SYN
        je .syn
        mov eax, [r13 + 4]
        bswap eax
        cmp eax, [rbx + TC_RCV]
        ret
.syn:   test byte [r13 + 13], 0x10
        jnz .ack
        or eax, 1               ; ZF clear: an RST with no ACK says nothing
        ret
.ack:   mov eax, [r13 + 8]
        bswap eax
        cmp eax, [rbx + TC_NXT]
        ret

; tcp_mss: take the most bytes per segment from the options of the SYN at r13, and note
; its window scale in tp_wsin (0 if it gave none).
tcp_mss:
        mov byte [tp_wsin], 0
        mov byte [tp_sackin], 0
        movzx ecx, byte [r13 + 12]
        and ecx, 0xF0
        shr ecx, 2
        lea rsi, [r13 + 20]
        lea rdx, [r13 + rcx]
.o:     cmp rsi, rdx
        jae .r
        movzx eax, byte [rsi]
        test eax, eax           ; the end
        jz .r
        cmp eax, 1              ; nothing, for alignment
        jne .k
        inc rsi
        jmp .o
.k:     cmp eax, 3              ; its window scale: kept + 1 for whoever asked for one
        jne .m
        mov al, [rsi + 2]
        cmp al, 14
        jbe .ws
        mov al, 14
.ws:    inc al
        mov [tp_wsin], al
        jmp .skip
.m:     cmp eax, 4              ; it reads which bytes past a gap we have (SACK)
        jne .m2
        mov byte [tp_sackin], 1
        jmp .skip
.m2:    cmp eax, 2              ; MSS
        jne .skip
        movzx eax, word [rsi + 2]
        xchg al, ah
        cmp eax, 64
        jb .r
        cmp eax, 1460
        jbe .set
        mov eax, 1460
.set:   mov [rbx + TC_MSS], eax
        jmp .skip
.r:     ret
.skip:  movzx eax, byte [rsi + 1]
        test eax, eax
        jz .r
        add rsi, rax
        jmp .o

; tcp_rst: answer the segment at r12 (IP) and r13 (TCP), r14d bytes, with a reset.
tcp_rst:
        movzx eax, byte [r13 + 13]
        test al, 4              ; never a reset for a reset
        jnz .r
        push rbx
        lea rbx, [tp_tcbrst]
        mov ecx, [r12 + 12]
        mov [rbx + TC_RIP], ecx
        mov ecx, [r13]
        mov [rbx + TC_RPORT], ecx       ; their port, then ours
        mov r8d, 4              ; RST
        test al, 0x10
        jz .noack
        mov ecx, [r13 + 8]      ; with an ACK: our number is the one it expects
        bswap ecx
        mov [rbx + TC_UNA], ecx
        mov dword [rbx + TC_RCV], 0     ; and no ACK, so 0 where it goes, not one
        jmp .s                          ; from the last reset
.noack: mov dword [rbx + TC_UNA], 0
        mov ecx, [r13 + 4]      ; without: ack all it sent
        bswap ecx
        add ecx, r14d
        test al, 2
        jz .f
        inc ecx
.f:     test al, 1
        jz .a
        inc ecx
.a:     mov [rbx + TC_RCV], ecx
        mov r8d, 0x14           ; RST, ACK
.s:     xor r9d, r9d
        xor r10d, r10d
        call tcp_send
        pop rbx
.r:     ret

; tcp_send: send connection rbx a segment: r8d = its flags, r9d = how many bytes, taken
; from its channel out r10d bytes past the first one not acked, whose number it gets.
; eax = 1 if it went, 0 if no buffer was free.
tcp_send:
        push r12
        mov eax, [rbx + TC_RIP]
        call net_to
        mov r12, rsi            ; to which MAC
        call net_txbuf
        test rdi, rdi
        jnz .go
        or dword [rbx + TC_FLAGS], TF_ACK
        mov byte [tp_txwait], 1 ; SENT sends it again (net_kick)
        xor eax, eax
        jmp .r
.go:    mov rsi, r12
        mov ax, 0x0008
        call net_eth            ; IPv4
        mov r12, rdi            ; the IP header
        lea r11d, [r9 + 20]     ; the TCP length
        test r8b, 2
        jz .sk
        add r11d, 4             ; a SYN tells our MSS,
        test r8b, 0x10
        jnz .ip
        add r11d, 8             ; and one we open, that we scale our window and that
        jmp .ip                 ; we can say which bytes past a gap we have
.sk:    call tcp_sackq          ; an answer with no bytes names the stretch kept
        add r11d, eax
.ip:    lea eax, [r11 + 20]
        xchg al, ah
        shl eax, 16
        or eax, 0x45            ; IPv4, a 20-byte header, then the length
        mov [r12], eax
        mov dword [r12 + 4], 0x00400000 ; no number, do not fragment
        mov dword [r12 + 8], 0x0640     ; TTL 64, TCP, then the checksum
        mov eax, [rbx + TC_RIP] ; to 127.x.x.x: from that address too, as on Linux
        cmp al, 127
        je .src
        mov eax, [tp_me]
.src:   mov [r12 + 12], eax
        mov eax, [rbx + TC_RIP]
        mov [r12 + 16], eax
        mov rsi, r12
        mov ecx, 20
        xor eax, eax
        call net_sum
        not eax
        mov [r12 + 10], ax
        lea rdi, [r12 + 20]     ; the TCP header
        mov eax, [rbx + TC_RPORT]
        rol eax, 16             ; our port, then theirs
        mov [rdi], eax
        mov eax, [rbx + TC_UNA]
        add eax, r10d
        bswap eax
        mov [rdi + 4], eax
        mov eax, [rbx + TC_RCV]
        bswap eax
        mov [rdi + 8], eax
        mov eax, 5 << 4         ; the header's length in dwords, then the flags
        test r8b, 2
        jz .sk2
        mov eax, 6 << 4
        mov dword [rdi + 20], 0xB4050402        ; MSS 1460
        test r8b, 0x10
        jnz .fl
        mov eax, 8 << 4
        mov dword [rdi + 24], 0x00030301 | (TP_WS << 24)        ; nothing, then the scale
        mov dword [rdi + 28], 0x02040101                        ; nothing twice, then SACK
        jmp .fl
.sk2:   call tcp_sackq
        test eax, eax
        jnz .sk3
        mov eax, 5 << 4
        jmp .fl
.sk3:   push rdx
        push rcx
        push rsi
        push r8
        lea ecx, [rax - 2]      ; nothing twice, then SACK and its length
        shl ecx, 24
        or ecx, 0x00050101
        mov [rdi + 20], ecx
        lea esi, [rax - 4]
        shr esi, 3              ; how many stretches it names
        lea r8, [rdi + 24]
        call tcp_oop
        mov ecx, [rdx + TP_OON * 8]
        call tcp_sackb          ; the one that changed last comes first
        xor ecx, ecx
.sk4:   cmp ecx, [rdx + TP_OON * 8]
        je .sk6
        call tcp_sackb
.sk6:   inc ecx
        cmp ecx, TP_OON
        jb .sk4
        mov rax, r8
        sub rax, rdi            ; the header's bytes: its dwords go in the high half
        shl eax, 2
        pop r8
        pop rsi
        pop rcx
        pop rdx
.fl:    mov ecx, r8d
        shl ecx, 8
        or eax, ecx
        mov [rdi + 12], ax
        call tcp_window
        xchg al, ah
        mov [rdi + 14], ax
        mov dword [rdi + 16], 0 ; the checksum, nothing urgent
        movzx eax, byte [rdi + 12]
        shr eax, 2
        add rdi, rax
        call tcp_peek           ; the bytes
        mov eax, r11d           ; the checksum covers both addresses, TCP and the length
        xchg al, ah
        add eax, 0x0600
        lea rsi, [r12 + 12]
        mov ecx, 8
        call net_sum
        lea rsi, [r12 + 20]
        mov ecx, r11d
        call net_sum
        not eax
        mov [r12 + 36], ax
        lea edx, [r11 + 34]     ; Ethernet, IP, TCP
        call net_send
        mov eax, 1
.r:     pop r12
        ret

; tcp_sackq: eax = the bytes of SACK option a segment of r9d bytes for connection rbx
; takes: 0 if it has bytes, the other end does not read the option, or no stretch past
; a gap is kept; else 4 and 8 for each stretch, up to three. Changes nothing else.
tcp_sackq:
        xor eax, eax
        test r9d, r9d
        jnz .r
        push rdx
        push rcx
        push rsi
        lea rdx, [tp_tcbrst]
        cmp rbx, rdx
        je .p
        test dword [rbx + TC_FLAGS], TF_SACK
        jz .p
        call tcp_oop
        xor ecx, ecx
.n:     mov esi, [rdx + rcx * 8]
        cmp esi, [rdx + rcx * 8 + 4]
        je .e
        inc eax
.e:     inc ecx
        cmp ecx, TP_OON
        jb .n
        cmp eax, 3
        jbe .c
        mov eax, 3
.c:     test eax, eax
        jz .p
        lea eax, [rax * 8 + 4]
.p:     pop rsi
        pop rcx
        pop rdx
.r:     ret

; tcp_sackb: write stretch ecx of the table at rdx to r8, if it is kept and esi more may
; go: r8 moves on and esi counts down. Changes eax.
tcp_sackb:
        test esi, esi
        jz .r
        mov eax, [rdx + rcx * 8]
        cmp eax, [rdx + rcx * 8 + 4]
        je .r
        bswap eax
        mov [r8], eax
        mov eax, [rdx + rcx * 8 + 4]
        bswap eax
        mov [r8 + 4], eax
        add r8, 8
        dec esi
.r:     ret

; tcp_window: eax = the window to offer connection rbx: the room in its channel in.
; Once both ends said they scale windows, the number is the room / 32 (TC_FLAGS + 2 has
; our shift), so a 2 MiB ring can say all its room.
tcp_window:
        push rdx
        mov eax, 0xFFFF         ; a SYN, ACK by cookie (or a reset) has no ring yet:
        xor ecx, ecx
        lea rdx, [tp_tcbrst]    ; it offers what a new connection's channel has
        cmp rbx, rdx
        je .w
        call tp_shut            ; closed: its ring may be gone, and nothing is kept
        mov eax, 0xFFFF
        jnz .w
        call tp_room
        movzx ecx, byte [rbx + TC_FLAGS + 2]
        shr eax, cl
        cmp eax, 0xFFFF
        jbe .w
        mov eax, 0xFFFF
.w:     mov edx, eax
        shl edx, cl
        add edx, [rbx + TC_RCV]
        mov [rbx + TC_EDGE], edx
        pop rdx
        ret

; tcp_peek: copy r9d bytes of connection rbx's channel out, from r10d bytes past its
; first, to rdi. They stay there until acked.
tcp_peek:
        test r9d, r9d
        jz .r
        mov edx, [rbx + TC_OHEAD]
        add edx, r10d
        mov rcx, [rbx + TC_SK]
        mov rsi, [rcx + SK_OUT] ; the ring, and its size
        mov ecx, [rcx + SK_OUTN]
        lea eax, [rcx - 1]
        and edx, eax
        sub ecx, edx            ; up to the ring's end, then from its start
        cmp ecx, r9d
        cmova ecx, r9d
        mov eax, r9d
        sub eax, ecx
        push rsi
        add rsi, rdx
        rep movsb
        pop rsi
        mov ecx, eax
        rep movsb
.r:     ret

; tcp_ack: tell connection rbx what has come in, and how much room is left.
tcp_ack:
        mov r8d, 0x10
        xor r9d, r9d
        mov r10d, [rbx + TC_NXT]
        sub r10d, [rbx + TC_UNA]
        jmp tcp_send

; tcp_syn: ask to connect, again if need be.
tcp_syn:
        mov r8d, 2
        xor r9d, r9d
        xor r10d, r10d
        call tcp_send
        jmp tcp_arm

; tcp_out: send what connection rbx may send now: bytes waiting in its channel out,
; as far as the other end has room, then a FIN once the program has closed it.
tcp_out:
        cmp dword [rbx + TC_STATE], TS_EST
        jne .r
        push r12
.more:  test dword [rbx + TC_FLAGS], TF_FIN
        jnz .arm                ; nothing can follow the FIN
        call tp_outn
        mov r12d, eax                           ; bytes not acked
        mov r10d, [rbx + TC_NXT]
        sub r10d, [rbx + TC_UNA]                ; of them sent
        mov r9d, r12d
        sub r9d, r10d                           ; not sent yet
        jz .fin
        mov eax, [rbx + TC_WND]
        cmp eax, [rbx + TC_CWND]
        cmova eax, [rbx + TC_CWND]            ; no more than the network took so far
        sub eax, r10d                           ; the room it has left
        jbe .arm
        cmp r9d, eax
        cmova r9d, eax
        cmp r9d, [rbx + TC_MSS]
        cmova r9d, [rbx + TC_MSS]
        mov r8d, 0x18           ; PSH, ACK
        call tcp_send
        test eax, eax
        jz .arm                 ; no buffer: net_kick goes on
        add [rbx + TC_NXT], r9d
        jmp .more
.fin:   mov rax, [rbx + TC_SK]
        test dword [rax + SK_FLAGS], SO_END
        jz .arm                 ; the program may write more
        mov r8d, 0x11           ; FIN, ACK
        call tcp_send
        test eax, eax
        jz .arm
        inc dword [rbx + TC_NXT]
        or dword [rbx + TC_FLAGS], TF_FIN
.arm:   mov eax, [rbx + TC_NXT] ; the timer runs while bytes are out or waiting
        cmp eax, [rbx + TC_UNA]
        jne .on
        call tp_outn
        test eax, eax
        jnz .on
        mov qword [rbx + TC_DUE], 0
        jmp .q
.on:    cmp qword [rbx + TC_DUE], 0
        jne .q
        call tcp_arm
.q:     pop r12
.r:     ret

; tcp_arm: start connection rbx's timer: 1 s, doubled each time it fires.
tcp_arm:
        mov ecx, [rbx + TC_TRIES]
        mov eax, 1000
        shl eax, cl
        add rax, [tp_now]
        mov [rbx + TC_DUE], rax
        ; on into tcp_first

; tcp_first: a timer is due at rax: tp_tcpdue is the first of them. Changes rdx.
tcp_first:
        mov rdx, [tp_tcpdue]
        test rdx, rdx
        jz .s
        cmp rax, rdx
        jae .r
.s:     mov [tp_tcpdue], rax
        jmp tp_ask
.r:     ret

; tcp_timer: a TCP timer is due: run every one that is.
tcp_timer:
        push rbx
        mov qword [tp_tcpdue], 0
        lea rbx, [tp_tcbs]
.t:     mov rax, [rbx + TC_DUE]
        test rax, rax
        jz .n
        cmp rax, [tp_now]
        ja .later
        mov qword [rbx + TC_DUE], 0
        call tcp_again          ; it starts its timer again itself
        jmp .n
.later: call tcp_first
.n:     cmp dword [rbx + TC_STATE], TS_EST
        jne .n2
        ; a quiet connection: is the other end still there?
        mov rax, [rbx + TC_KADUE]
        test rax, rax
        jz .n2
        cmp rax, [tp_now]
        ja .kl
        call tcp_quiet
        cmp dword [rbx + TC_STATE], TS_EST
        jne .n2
        mov rax, [rbx + TC_KADUE]
        test rax, rax
        jz .n2
.kl:    call tcp_first
.n2:    add rbx, TC_SIZE
        lea rcx, [tp_tcbs + LK_SOCKS * TC_SIZE]
        cmp rbx, rcx
        jb .t
        pop rbx
        ret

; A connection that waits for the other end's answer has nothing of its own to send
; again, so a dead one waited for ever: a program once sat 32 minutes on an answer that
; could not come. So after a quiet minute a connection sends a segment with no bytes
; and a number one too low; a live other end answers it. Five of them with no answer,
; 10 s apart, and the connection ends with ETIMEDOUT. A program sets its own times with
; TCP_KEEPIDLE, TCP_KEEPINTVL and TCP_KEEPCNT (SK_KA, in seconds, 0 for ours).

; tcp_heard: connection rbx heard from the other end: it is there. Changes nothing.
tcp_heard:
        push rax
        push rcx
        push rdx
        mov dword [rbx + TC_KATRY], 0
        mov qword [rbx + TC_KADUE], 0
        cmp byte [rbx + TC_RIP], 127    ; this machine itself is always there
        je .r
        mov rcx, [rbx + TC_SK]
        mov eax, [rcx + SK_KA]
        imul eax, eax, 1000
        test eax, eax
        jnz .t
        mov eax, 60000
.t:     add rax, [tp_now]
        mov [rbx + TC_KADUE], rax
        call tcp_first
.r:     pop rdx
        pop rcx
        pop rax
        ret

; tcp_quiet: connection rbx heard nothing for its quiet time: ask, or give it up.
tcp_quiet:
        cmp qword [rbx + TC_DUE], 0
        jne tcp_heard           ; it sends bytes again: that timer judges it
        mov rcx, [rbx + TC_SK]
        mov eax, [rcx + SK_KA + 8]
        test eax, eax
        jnz .c
        mov eax, 5
.c:     cmp [rbx + TC_KATRY], eax
        jae .give
        inc dword [rbx + TC_KATRY]
        mov eax, [rcx + SK_KA + 4]
        imul eax, eax, 1000
        test eax, eax
        jnz .g
        mov eax, 10000
.g:     add rax, [tp_now]
        mov [rbx + TC_KADUE], rax
        mov r8d, 0x10           ; an ACK,
        xor r9d, r9d            ; no bytes,
        mov r10d, -1            ; the number before the first one not acked
        jmp tcp_send
.give:  mov qword [rbx + TC_KADUE], 0
        mov eax, 110            ; ETIMEDOUT
        jmp tcp_fail

; tcp_again: connection rbx heard nothing back in time: send the oldest thing not
; acked again, or give up after six times.
tcp_again:
        inc dword [rbx + TC_TRIES]
        cmp dword [rbx + TC_TRIES], 6
        ja .give
        cmp dword [rbx + TC_STATE], TS_SYN
        je tcp_syn
        cmp dword [rbx + TC_STATE], TS_EST
        jne .r
        call tp_outn
        mov r9d, eax
        mov eax, [rbx + TC_NXT]
        sub eax, [rbx + TC_UNA]
        cmp r9d, eax
        cmova r9d, eax          ; bytes sent and not acked
        test r9d, r9d
        jnz .data
        test eax, eax
        jnz .fin                ; only the FIN
        cmp dword [rbx + TC_WND], 0
        jne tcp_out
        mov dword [rbx + TC_WND], 1     ; its window is shut: try one byte
        jmp tcp_out
.data:  call tcp_lost
        mov eax, [rbx + TC_MSS]
        mov [rbx + TC_CWND], eax      ; start anew from one segment
        mov dword [rbx + TC_DUPS], 3  ; and send the next again when this one is acked
        call tcp_head
        jmp tcp_arm
.fin:   lea r10d, [rax - 1]
        mov r8d, 0x11
        call tcp_send
        jmp tcp_arm
.give:  mov eax, 110            ; ETIMEDOUT
        jmp tcp_fail
.r:     ret

; tcp_fail: connection rbx broke, eax = why. Reads end, writes fail.
tcp_fail:
        mov [rbx + TC_ERR], eax
        mov dword [rbx + TC_STATE], TS_DEAD
        mov qword [rbx + TC_DUE], 0
        test dword [rbx + TC_FLAGS], TF_APP
        jz tp_see
        jmp tcp_free

; tcp_done: free connection rbx once its program has closed it and the other end
; has acked every byte and our FIN. What it sends after that gets a reset.
tcp_done:
        mov eax, [rbx + TC_FLAGS]
        and eax, TF_APP | TF_FIN
        cmp eax, TF_APP | TF_FIN
        jne .r
        mov eax, [rbx + TC_NXT]
        cmp eax, [rbx + TC_UNA]
        je tcp_free
.r:     ret

; tcp_free: connection rbx is let go. Linux hears so, and frees its socket's rings.
tcp_free:
        mov dword [rbx + TC_STATE], 0
        mov qword [rbx + TC_DUE], 0
        mov qword [rbx + TC_KADUE], 0
        jmp tp_see

; tcp_init: entry rax is for linux's socket r11 from now on, all else in it as new.
; Changes rcx; keeps rax, rdx, rsi and rdi.
tcp_init:
        push rdi
        push rax
        mov rdi, rax
        mov ecx, TC_SIZE / 8
        xor eax, eax
        cld
        rep stosq
        pop rax
        pop rdi
        mov [rax + TC_SK], r11
        mov ecx, [r11 + SK_GEN]
        mov [rax + TC_GEN], ecx
        mov ecx, [r11 + SK_FLAGS]
        and ecx, TF_LOCAL | TF_ICMP
        mov [rax + TC_FLAGS], ecx
        mov cx, [r11 + SK_LPORT]
        mov [rax + TC_LPORT], cx
        mov rcx, [r11 + SK_INC]
        jrcxz .c
        mov ecx, [rcx]          ; its ring in starts where the program reads
        mov [rax + TC_ITAIL], ecx
.c:     mov dword [rax + TC_CWND], 14600        ; ten segments to start with, as Linux
        mov dword [rax + TC_SSTH], 0x7FFFFFFF
        ret

; A connection sends no more at once than TC_CWND says. It starts at ten segments and
; grows by what each ACK acks; after a loss it is halved and grows a segment per round.
; Without it a 2 MiB ring went out in one burst, and the network dropped most of it.
; A loss shows as three ACKs in a row for the same byte: the first segment goes again at
; once, and so does the next one each time an ACK moves on but not past TC_REC.

; tcp_head: send connection rbx's first segment not acked again.
tcp_head:
        call tp_outn
        mov r9d, eax
        mov eax, [rbx + TC_NXT]
        sub eax, [rbx + TC_UNA]
        cmp r9d, eax
        cmova r9d, eax
        test r9d, r9d
        jz .r                   ; only the FIN is out: its timer sends it
        cmp r9d, [rbx + TC_MSS]
        cmova r9d, [rbx + TC_MSS]
        xor r10d, r10d
        mov r8d, 0x18
        call tcp_send
.r:     ret

; tcp_lost: connection rbx lost a segment: halve what may be out (two segments at
; least), and note where the loss may reach. Changes rax, rcx, rdx.
tcp_lost:
        mov ecx, [rbx + TC_NXT]
        mov [rbx + TC_REC], ecx
        sub ecx, [rbx + TC_UNA]
        shr ecx, 1
        mov eax, [rbx + TC_MSS]
        add eax, eax
        cmp ecx, eax
        cmovb ecx, eax
        mov [rbx + TC_SSTH], ecx
        mov [rbx + TC_CWND], ecx
        ret

; tcp_grow: an ACK acked ecx new bytes of connection rbx.
tcp_grow:
        cmp dword [rbx + TC_DUPS], 3
        jb .open
        mov eax, [rbx + TC_REC]
        sub eax, [rbx + TC_UNA]
        test eax, eax
        jle .left
        jmp tcp_head            ; the next one was lost too
.left:  mov dword [rbx + TC_DUPS], 0
        ret
.open:  mov dword [rbx + TC_DUPS], 0
        mov eax, [rbx + TC_CWND]
        cmp eax, [rbx + TC_SSTH]
        jb .add
        mov eax, [rbx + TC_MSS]
        imul rax, rcx
        xor edx, edx
        mov ecx, [rbx + TC_CWND]
        div rcx
        mov ecx, eax
        test ecx, ecx
        jnz .add
        inc ecx
.add:   add ecx, [rbx + TC_CWND]
        cmp ecx, TP_CWMAX
        jbe .s
        mov ecx, TP_CWMAX
.s:     mov [rbx + TC_CWND], ecx
        ret

; tcp_dup: an ACK with no bytes acked nothing new while bytes are out. The third in a
; row means a segment was lost: send it again now.
tcp_dup:
        inc dword [rbx + TC_DUPS]
        cmp dword [rbx + TC_DUPS], 3
        jne .r
        call tcp_lost
        jmp tcp_head
.r:     ret

tp_bcmac: times 6 db 0xFF       ; the MAC every card takes
dh_got:         db "tcpip: the network gave us ", 0
dh_gway:        db ", gateway ", 0
dh_names:       db ", name server ", 0

section .bss
                alignb 64
tp_pub:                         ; what linux may read of ours: TI_ in types.inc
tp_me:          resd 1          ; our address, as the wire has it; 0 until DHCP gives one
tp_gw:          resd 1          ; the gateway's
tp_mask:        resd 1          ; our network's mask, from DHCP; 0: all by the gateway
tp_dns:         resd 1          ; the name server's
tp_mac:         resb 8          ; our MAC address, 6 bytes
tp_gwmac:       resb 8          ; the gateway's, all ones until it answers
tp_neton:       resd 1          ; 1: there is a network card: its SENT came
                resd 3
tp_nbs:         resb LK_NB * 16 ; hosts on our network and their MACs (net_nb)
                resb 16
tp_tcbs:        resb LK_SOCKS * TC_SIZE         ; the connections
%if (tp_gw - tp_pub) != TI_GW || (tp_mac - tp_pub) != TI_MAC || (tp_neton - tp_pub) != TI_ON
  %error "tp_pub is not as types.inc says"
%endif
%if (tp_nbs - tp_pub) != TI_NBS || (tp_tcbs - tp_pub) != TI_TCBS || (tp_gwmac - tp_pub) != TI_GWMAC
  %error "tp_pub is not as types.inc says"
%endif
tp_tcbrst:      resb TC_SIZE    ; for a reset to a stray segment, or a SYN, ACK by cookie
tp_oos:         resb (LK_SOCKS + 1) * TP_OOSZ   ; per connection: the stretches kept from past a gap
tp_socks:       resq 1          ; linux's sockets, 0 until it answered our LK_UP
tp_now:         resq 1          ; ms since boot
tp_tlast:       resq 1          ; the last TICK's time
tp_tbase:       resq 1          ; added to each TICK's time: tp_now when the timer broke
tp_tcpdue:      resq 1          ; when the first TCP timer is due, 0 for none
tp_dhdue:       resq 1          ; when DHCP asks again, 0 for never
tp_ckey:        resq 2          ; the SYN cookies' secret, made at the first use
tp_seed:        resq 1          ; tp_rdrand's state, for a CPU with no RDRAND
tp_txfree:      resd 1          ; buffers out not lent to the card
tp_nbnext:      resd 1          ; the tp_nbs entry taken last
tp_dhmask:      resd 1          ; the mask a DHCP answer names, kept once it is an ACK
tp_dhoff:       resd 1          ; the address offered
tp_dhsrv:       resd 1          ; by which DHCP server
tp_dhxid:       resd 1          ; the number our asks carry
tp_dhwait:      resd 1          ; ms until it asks again
tp_low:         resd 1          ; frames put in the loop ring, ever
tp_lor:         resd 1          ; and handed to net_frame
tp_lon:         resd 1          ; waiting there now
tp_lolen:       resd TP_LOS     ; each one's bytes
tp_gwask:       resd 1          ; when net_to last asked for the gateway's MAC
tp_dhst:        resb 1          ; DHCP's state, 0 with no card
tp_ntxw:        resb 1          ; the next buffer out to fill
tp_txwait:      resb 1          ; 1: a segment waits for a buffer out
tp_lo:          resb 1          ; 1: net_to found the frame is for this machine
tp_lotx:        resb 1          ; 1: net_txbuf gave a place in the loop ring
tp_inlo:        resb 1          ; 1: net_frame has a frame from the loop ring
tp_lop:         resb 1          ; 1: a LINK for the loop ring is on its way
tp_lost:        resb 1          ; 1: a LINK was lost: the next TICK says all again
tp_hwrand:      resb 1          ; 1: the CPU has RDRAND
tp_wsin:        resb 1          ; the window scale + 1 of the SYN tcp_mss last read
tp_sackin:      resb 1          ; 1 if that SYN takes SACK
tp_line:        resb 128        ; a message being put together
%ifdef TEST
nt_tcb:         resb TC_SIZE    ; net_test's connection and TCP header
nt_tcp:         resb 20
nt_dh:          resb 304        ; and its DHCP answer
%endif
                alignb 2048
tp_ntx:         resb NET_TXBUFS * 2048  ; frames out, lent to the card with WIRE
tp_lobuf:       resb TP_LOS * 2048      ; frames inside this machine (net_lo)
section .text
