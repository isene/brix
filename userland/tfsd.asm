; tfsd: serves a TFS image as a folder: tfsd IMAGE FOLDER [@SNAPSHOT]
;
; A TFS image keeps files flat, each under one fixed path, with tags (tools/tfs makes
; and changes one; its head says how the image is laid out). tfsd reads the image
; once, up to its last whole commit or to the named snapshot, and then answers the
; questions the system asks about FOLDER, as a FUSE program:
;   FOLDER/files/...      every file, as the tree its paths make
;   FOLDER/tag/NAME/...   the same tree with only the files under that tag, or under
;                         a tag that lies under it
;   FOLDER/type/EXT/...   the same tree with only the files of that type
; A folder here is a view, made when it is asked for.
; Under files/ a program can make, change, rename and remove files. A file's new
; bytes are kept in memory while it is open; when it is closed they go to the
; image's end as one record, and then one commit: old bytes are never written over.
; A snapshot and type/ are read only. A folder made with mkdir is kept in memory
; until a file is saved in it.
; Under tag/ the files stay where they are and only their tags change: a folder made
; there is a new tag, a file moved into tag/NAME gets that tag (moved there from
; another tag, it loses that one), and a file removed from tag/NAME loses the tag.
; It sleeps in one read() of /dev/fuse, so it costs nothing while nobody asks.
; Build: nasm -f elf64 tfsd.asm -o tfsd.o && ld tfsd.o -o tfsd
default rel

%define MAXF   8192             ; files
%define FSZ    48               ; a file: dq path, dd its length, dd 1 while it is there,
                                ; dq where its bytes start, dq how many, dq time, dq tags
%define MAXK   512              ; tags
%define MAXP   4096             ; records that wait for their commit
%define PSZ    48               ; one: dq sort, dq a, dq b, dq place, dq length, dq time
%define MAXN   4096             ; nodes
%define NSZ    32               ; a node: dd kind, dd arg, dq prefix, dd its length, dd 0, dq type
%define HEAPSZ (2 << 20)        ; every text kept
%define CHUNK  65536
%define IBUF   0x21000
%define DBUF   0x40000
%define W_N    8                ; files open for writing at once
%define WSZ    48               ; one: dd in use, dd changed, dq which file, dq its
                                ; bytes, dq room there, dq how many bytes
%define RBSZ   0x22000          ; records on their way to the image

K_ROOT  equ 0
K_ALL   equ 1                   ; the tree of every file
K_TAGS  equ 2                   ; the list of tags
K_TAG   equ 3                   ; the tree under one tag: arg = which
K_TYPES equ 4                   ; the list of types
K_TYPE  equ 5                   ; the tree of one type: the node's type text
K_FILE  equ 6                   ; a file: arg = which

section .text
global _start
_start:
        mov rbx, [rsp]
        cmp rbx, 3
        jb usage
        mov rax, [rsp + 16]
        mov [img_name], rax
        mov rax, [rsp + 24]
        mov [dir_name], rax
        cmp rbx, 4
        jb .noat
        mov rax, [rsp + 32]
        cmp byte [rax], '@'
        jne usage
        inc rax
        mov [want], rax
.noat:  lea rax, [heap]
        mov [heap_at], rax
        mov eax, 2              ; open(image, read only)
        mov rdi, [img_name]
        xor esi, esi
        xor edx, edx
        syscall
        test rax, rax
        js noimg
        mov [img_fd], eax
        call load
        cmp qword [want], 0
        je .ok
        cmp byte [found], 0
        je nosnap
.ok:    cmp qword [want], 0     ; a snapshot is read only
        jne .ro
        mov eax, 2              ; open(image, write only, at its end)
        mov rdi, [img_name]
        mov esi, 0x401
        xor edx, edx
        syscall
        test rax, rax
        js .ro
        mov [wfd], eax
        jmp .w
.ro:    mov byte [ro], 1
.w:     call now
        mov dword [nodes], K_ROOT               ; node 1: the folder itself
        mov dword [nodes + NSZ], K_ALL          ; 2: files
        mov dword [nodes + 2 * NSZ], K_TAGS     ; 3: tag
        mov dword [nodes + 3 * NSZ], K_TYPES    ; 4: type
        lea rax, [empty]
        mov [nodes + 8], rax
        mov [nodes + NSZ + 8], rax
        mov [nodes + 2 * NSZ + 8], rax
        mov [nodes + 3 * NSZ + 8], rax
        mov dword [node_n], 4
        mov eax, 2              ; open("/dev/fuse", read and write)
        lea rdi, [devfuse]
        mov esi, 2
        xor edx, edx
        syscall
        test rax, rax
        js nofuse
        mov [fuse_fd], eax
        lea rdi, [opts + 3]     ; "fd=N,rootmode=40000,user_id=0,group_id=0"
        mov ecx, 10
        xor edx, edx
        div ecx
        test eax, eax
        jz .d1
        add al, '0'
        stosb
.d1:    lea eax, [rdx + '0']
        stosb
        lea rsi, [opts_rest]
.oc:    lodsb
        stosb
        test al, al
        jnz .oc
        mov eax, 165            ; mount("tfs", folder, "fuse", 0, options)
        lea rdi, [src]
        mov rsi, [dir_name]
        lea rdx, [fstype]
        xor r10d, r10d
        lea r8, [opts]
        syscall
        test rax, rax
        js nomount
        mov byte [serving], 1
        jmp serve

usage:  lea rsi, [m_usage]
        jmp die
noimg:  lea rsi, [m_noimg]
        jmp die
nosnap: lea rsi, [m_nosnap]
        jmp die
nofuse: lea rsi, [m_nofuse]
        jmp die
nomount: lea rsi, [m_nomount]
        jmp die
full:   lea rsi, [m_full]
die:    mov rdi, rsi            ; rsi = a message with its 0: say it and end with 1
        call strlen
        mov rdx, rax
        mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall
exit0:  mov eax, 60
        xor edi, edi
        syscall

; ---- small helpers ----

strlen:                         ; rdi = a text with its 0. rax = its length. Changes nothing else.
        xor eax, eax
.l:     cmp byte [rdi + rax], 0
        je .e
        inc rax
        jmp .l
.e:     ret

memeq:                          ; rdi, rsi = two places, ecx = how many bytes. ZF set if the
        push rdi                ; same. Keeps every register but rcx.
        push rsi
        test ecx, ecx           ; (ZF set for none)
        repe cmpsb
        pop rsi
        pop rdi
        ret

heap_add:                       ; rsi = bytes, ecx = how many. rax = their copy, with a 0
        mov rdi, [heap_at]      ; after (0 when full). Changes rcx rdx rsi rdi.
        lea rax, [rdi + rcx + 1]
        lea rdx, [heap + HEAPSZ]
        cmp rax, rdx
        ja .full
        mov rax, rdi
        rep movsb
        mov byte [rdi], 0
        inc rdi
        mov [heap_at], rdi
        ret
.full:  cmp byte [serving], 0   ; while reading the image: say so and end
        je full
        xor eax, eax            ; while serving: rax = 0, and the caller refuses
        ret

pread:                          ; rsi = where to, rdx = how many, r10 = from where in the
        mov eax, 17             ; image. rax = bytes read. Changes rcx rdi r11.
        mov edi, [img_fd]
        syscall
        ret

fnv:                            ; eax = the sum so far, rsi = bytes, rcx = how many. eax =
        test rcx, rcx           ; the sum with them. Changes rcx rdx rsi.
        jz .r
.l:     movzx edx, byte [rsi]
        inc rsi
        xor eax, edx
        imul eax, eax, 16777619
        dec rcx
        jnz .l
.r:     ret

atoi:                           ; rsi = digits. rax = their number, rsi = past them.
        xor eax, eax            ; Changes rdx.
.l:     movzx edx, byte [rsi]
        sub edx, '0'
        cmp edx, 9
        ja .e
        imul rax, rax, 10
        add rax, rdx
        inc rsi
        jmp .l
.e:     ret

; ---- reading the image ----

; load: every whole record, in order. A record counts once its commit is read. A torn
; one drops what waited, and the next whole record is looked for.
load:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        xor r12d, r12d          ; r12: the place in the image
.next:  lea rsi, [hdr]
        mov edx, 9
        mov r10, r12
        call pread
        cmp rax, 9
        jl .done
        cmp dword [hdr], 'TFS1'
        jne .bad
        mov r13d, [hdr + 5]     ; r13: the payload's length
        movzx r14d, byte [hdr + 4]      ; r14: the record's sort
        mov eax, 2166136261
        lea rsi, [hdr + 4]
        mov ecx, 5
        call fnv
        mov ebp, eax            ; ebp: the checksum so far
        mov edx, r13d           ; the payload's first piece
        mov eax, CHUNK
        cmp edx, eax
        cmova edx, eax
        mov r15d, edx
        lea rsi, [pbuf]
        lea r10, [r12 + 9]
        call pread
        cmp rax, r15
        jne .bad
        mov byte [pbuf + r15], 0
        mov eax, ebp
        lea rsi, [pbuf]
        mov ecx, r15d
        call fnv
        mov ebp, eax
        mov rbx, r15            ; rbx: payload bytes summed
.more:  cmp rbx, r13
        jae .sum
        cmp r14d, 1             ; only a file is longer than one piece
        jne .bad
        mov rdx, r13
        sub rdx, rbx
        mov eax, CHUNK
        cmp rdx, rax
        cmova rdx, rax
        push rdx
        lea rsi, [chunk]
        lea r10, [r12 + rbx + 9]
        call pread
        pop rdx
        cmp rax, rdx
        jne .bad
        add rbx, rdx
        mov rcx, rdx
        mov eax, ebp
        lea rsi, [chunk]
        call fnv
        mov ebp, eax
        jmp .more
.sum:   lea rsi, [sumb]
        mov edx, 4
        lea r10, [r12 + r13 + 9]
        call pread
        cmp rax, 4
        jne .bad
        cmp ebp, [sumb]
        jne .bad
        cmp r14d, 5
        je .commit
        cmp r14d, 4
        ja .skip                ; a sort this version does not know
        mov eax, [pend_n]
        cmp eax, MAXP
        jae full
        imul rbx, rax, PSZ
        lea rbx, [pend + rbx]   ; rbx: the waiting record
        mov [rbx], r14
        lea rdi, [pbuf]         ; a: up to the first line end, or all of it
        xor ecx, ecx
.a:     mov al, [rdi + rcx]
        test al, al
        jz .ae
        cmp al, 10
        je .ae
        inc ecx
        jmp .a
.ae:    lea r15, [rdi + rcx]    ; r15: where a ended
        mov rsi, rdi
        call heap_add
        mov [rbx + 8], rax
        lea rax, [empty]
        mov [rbx + 16], rax
        cmp byte [r15], 10
        jne .took
        inc r15
        cmp r14d, 1
        je .file
        mov rdi, r15            ; b: the rest
        call strlen
        mov ecx, eax
        mov rsi, r15
        call heap_add
        mov [rbx + 16], rax
        jmp .took
.file:  mov rsi, r15            ; a file: its time, a line end, then its bytes
        call atoi
        mov [rbx + 40], rax
        cmp byte [rsi], 10
        jne .skip               ; (not taken: pend_n is not counted up)
        inc rsi
        lea rax, [pbuf]
        sub rsi, rax            ; the bytes' place in the payload
        lea rax, [r12 + rsi + 9]
        mov [rbx + 24], rax
        mov rax, r13
        sub rax, rsi
        mov [rbx + 32], rax
.took:  inc dword [pend_n]
.skip:  lea r12, [r12 + r13 + 13]
        jmp .next
.commit:
        call apply
        lea rsi, [pbuf]
        call atoi
        mov [seq], rax          ; the last commit's number
        lea rsi, [pbuf]         ; "number, line end, time, line end, name"
        xor ecx, ecx            ; line ends seen
.cn:    mov al, [rsi]
        test al, al
        jz .skip
        inc rsi
        cmp al, 10
        jne .cn
        inc ecx
        cmp ecx, 2
        jb .cn
        mov rdi, [want]         ; rsi: the commit's name
        test rdi, rdi
        jz .skip
.cc:    mov al, [rsi]
        cmp al, [rdi]
        jne .skip
        inc rsi
        inc rdi
        test al, al
        jnz .cc
        mov byte [found], 1     ; the snapshot asked for: the image as it was here
        jmp .done
.bad:   mov dword [pend_n], 0
        lea rsi, [chunk]        ; look for the next record's first four bytes
        mov edx, 4096
        lea r10, [r12 + 1]
        call pread
        cmp rax, 4
        jl .done
        xor ecx, ecx
        lea rdx, [rax - 3]
.scan:  cmp dword [chunk + rcx], 'TFS1'
        je .hit
        inc rcx
        cmp rcx, rdx
        jb .scan
        add r12, rdx            ; none in this piece: on from its last three bytes
        jmp .bad
.hit:   lea r12, [r12 + rcx + 1]
        jmp .next
.done:  mov dword [pend_n], 0
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; apply: a commit was read: the records that waited count now.
apply:
        push rbx
        push r12
        xor r12d, r12d
.l:     cmp r12d, [pend_n]
        jae .e
        imul rbx, r12, PSZ
        lea rbx, [pend + rbx]
        inc r12d
        mov rdi, [rbx + 8]
        call strlen
        mov ecx, eax
        cmp dword [rbx], 4
        je .kin
        call file_find
        cmp dword [rbx], 2
        je .gone
        cmp dword [rbx], 3
        je .tags
        test rax, rax           ; a file: a new one, or new bytes for one that is there
        jnz .put
        mov eax, [file_n]
        cmp eax, MAXF
        jae full
        inc dword [file_n]
        imul rax, rax, FSZ
        lea rax, [files + rax]
        mov rdx, [rbx + 8]
        mov [rax], rdx
        mov [rax + 8], ecx
        mov dword [rax + 12], 1
        mov qword [rax + 40], 0
.put:   mov rdx, [rbx + 24]
        mov [rax + 16], rdx
        mov rdx, [rbx + 32]
        mov [rax + 24], rdx
        mov rdx, [rbx + 40]
        mov [rax + 32], rdx
        jmp .l
.gone:  test rax, rax
        jz .l
        mov dword [rax + 12], 0
        jmp .l
.tags:  test rax, rax
        jz .l
        mov rdx, [rbx + 16]
        mov [rax + 40], rdx
        jmp .l
.kin:   call kin_find
        test rax, rax
        jnz .kp
        mov eax, [kin_n]
        cmp eax, MAXK
        jae full
        inc dword [kin_n]
        shl rax, 4
        lea rax, [kin + rax]
        mov rdx, [rbx + 8]
        mov [rax], rdx
.kp:    mov rdx, [rbx + 16]
        mov [rax + 8], rdx
        jmp .l
.e:     mov dword [pend_n], 0
        pop r12
        pop rbx
        ret

; file_find: rdi = a path, ecx = its length. rax = the file that is there under it,
; or 0. Changes rdx rsi r8.
file_find:
        xor edx, edx
.l:     cmp edx, [file_n]
        jae .no
        imul rax, rdx, FSZ
        lea rax, [files + rax]
        inc edx
        cmp dword [rax + 12], 0
        je .l
        cmp [rax + 8], ecx
        jne .l
        mov rsi, [rax]
        mov r8d, ecx
        call memeq
        mov ecx, r8d
        jne .l
        ret
.no:    xor eax, eax
        ret

; kin_find: rdi = a tag, ecx = its length. rax = its entry (dq name, dq the tags over
; it), or 0. Changes rdx r9 r10 r11.
kin_find:
        xor edx, edx
.l:     cmp edx, [kin_n]
        jae .no
        mov r9, rdx
        shl r9, 4
        lea r9, [kin + r9]
        inc edx
        mov r10, [r9]
        xor r11d, r11d
.c:     cmp r11d, ecx
        je .end
        mov al, [r10 + r11]
        cmp al, [rdi + r11]
        jne .l
        inc r11d
        jmp .c
.end:   cmp byte [r10 + r11], 0
        jne .l
        mov rax, r9
        ret
.no:    xor eax, eax
        ret

; ---- views ----

; leads: rsi = a tag, ecx = its length, r8 = the wanted tag's entry, edx = how deep.
; eax = 1 if it is that tag or lies under it. Keeps r8 and the saved registers.
leads:
        push rbx
        push r13
        mov r13d, edx
        mov rdi, rsi
        call kin_find
        test rax, rax
        jz .no
        cmp rax, r8
        je .yes
        cmp r13d, 16
        jae .no
        mov rbx, [rax + 8]      ; the tags over it, with spaces between
.w:     cmp byte [rbx], ' '
        jne .w1
        inc rbx
        jmp .w
.w1:    cmp byte [rbx], 0
        je .no
        mov rsi, rbx
        xor ecx, ecx
.wl:    mov al, [rbx]
        test al, al
        jz .wd
        cmp al, ' '
        je .wd
        inc rbx
        inc ecx
        jmp .wl
.wd:    lea edx, [r13 + 1]
        call leads
        test eax, eax
        jz .w
.yes:   mov eax, 1
        jmp .o
.no:    xor eax, eax
.o:     pop r13
        pop rbx
        ret

; ext: rbx = a file. rsi = its type (what follows the last dot of its name), ecx =
; that type's length, 0 for none. Changes rdx r9.
ext:
        mov rsi, [rbx]
        mov ecx, [rbx + 8]
        lea rdx, [rsi + rcx]    ; the path's end
        mov r9, rdx
.b:     dec r9
        cmp r9, rsi
        jbe .none
        cmp byte [r9], '/'
        je .none
        cmp byte [r9], '.'
        jne .b
        cmp byte [r9 - 1], '/'  ; a name that starts with a dot has no type
        je .none
        lea rsi, [r9 + 1]
        mov rcx, rdx
        sub rcx, rsi
        ret
.none:  xor ecx, ecx
        ret

; ext_is: rbx = a file, rdi = a type in small letters, with its 0. eax = 1 if the
; file is of that type. Changes rcx rdx rsi r9.
ext_is:
        call ext
        test ecx, ecx
        jz .no
        xor edx, edx
.c:     mov al, [rsi + rdx]
        cmp al, 'A'
        jb .k
        cmp al, 'Z'
        ja .k
        add al, 32
.k:     cmp al, [rdi + rdx]
        jne .no
        inc edx
        cmp edx, ecx
        jb .c
        cmp byte [rdi + rdx], 0
        jne .no
        mov eax, 1
        ret
.no:    xor eax, eax
        ret

; pass: rbx = a file that is there, r12 = a view's node. eax = 1 if the view shows it.
pass:
        mov eax, [r12]
        cmp eax, K_TAG
        je .tag
        cmp eax, K_TYPE
        je .type
        mov eax, 1
        ret
.type:  mov rdi, [r12 + 24]
        jmp ext_is
.tag:   push r13
        push r14
        mov r13, [rbx + 40]     ; the file's tags, with spaces between
        xor eax, eax
        test r13, r13
        jz .o
        mov r8d, [r12 + 4]
        shl r8, 4
        lea r14, [kin + r8]
.w:     cmp byte [r13], ' '
        jne .w1
        inc r13
        jmp .w
.w1:    xor eax, eax
        cmp byte [r13], 0
        je .o
        mov rsi, r13
        xor ecx, ecx
.wl:    mov al, [r13]
        test al, al
        jz .wd
        cmp al, ' '
        je .wd
        inc r13
        inc ecx
        jmp .wl
.wd:    mov r8, r14
        xor edx, edx
        call leads
        test eax, eax
        jz .w
.o:     pop r14
        pop r13
        ret

; mark: r12 = a view's node. shown[i] = 1 for each file the view shows.
mark:
        push rbx
        push r13
        xor r13d, r13d
.l:     cmp r13d, [file_n]
        jae .e
        imul rbx, r13, FSZ
        lea rbx, [files + rbx]
        xor eax, eax
        cmp dword [rbx + 12], 0
        je .s
        call pass
.s:     mov [shown + r13], al
        inc r13d
        jmp .l
.e:     pop r13
        pop rbx
        ret

; under: rbx = a file, r12 = a tree's node. If the file lies under the node's prefix:
; eax = 1, rsi = the next name on its path, ecx = that name's length, edx = 1 when a
; folder (more of the path follows). Else eax = 0. Changes rdi.
under:
        mov ecx, [r12 + 16]
        mov eax, [rbx + 8]
        lea edx, [rcx + 1]
        cmp eax, edx
        jbe .no
        mov rdi, [rbx]
        mov rsi, [r12 + 8]
        mov edx, ecx
        call memeq
        jne .no
        cmp byte [rdi + rdx], '/'
        jne .no
        lea rsi, [rdi + rdx + 1]
        xor ecx, ecx
        xor edx, edx
.n:     mov al, [rsi + rcx]
        test al, al
        jz .y
        cmp al, '/'
        je .d
        inc ecx
        jmp .n
.d:     mov edx, 1
.y:     mov eax, 1
        ret
.no:    xor eax, eax
        ret

; dent: one more entry of the folder being listed. rsi = its name, ecx = the name's
; length (1 to 255), edx = 4 for a folder or 8 for a file. Changes rax rcx rsi rdi r8.
dent:
        mov edi, [dlen]
        lea eax, [rdi + rcx + 32]
        cmp eax, DBUF
        ja .r
        lea rdi, [dbuf + rdi]
        mov eax, [dcount]
        inc eax
        mov [dcount], eax
        mov [rdi + 8], rax      ; where the entry after it starts: its number
        add eax, 100
        mov [rdi], rax          ; an inode number, for show
        mov [rdi + 16], ecx
        mov [rdi + 20], edx
        lea r8d, [rcx + 24 + 7]
        and r8d, ~7             ; the whole entry, to the next 8 bytes
        add [dlen], r8d
        add r8, rdi
        add rdi, 24
        rep movsb
.z:     cmp rdi, r8
        jae .r
        mov byte [rdi], 0
        inc rdi
        jmp .z
.r:     ret

; list: r12 = a node. Its entries go to dbuf, dlen bytes of them, dcount in all.
list:
        push rbx
        push r13
        push r14
        push r15
        push rbp
        mov dword [dlen], 0
        mov dword [dcount], 0
        mov eax, [r12]
        cmp eax, K_ROOT
        je .root
        cmp eax, K_TAGS
        je .tags
        cmp eax, K_TYPES
        je .types
        cmp eax, K_FILE
        je .e
        call mark               ; a tree: the next name of each file under its prefix,
        xor r13d, r13d          ; each name once
.t:     cmp r13d, [file_n]
        jae .e
        cmp byte [shown + r13], 0
        je .tn
        imul rbx, r13, FSZ
        lea rbx, [files + rbx]
        call under
        test eax, eax
        jz .tn
        mov r14, rsi            ; r14, r15d: the name, ebp: 4 or 8
        mov r15d, ecx
        lea ebp, [rdx * 4]
        xor ebp, 8
        and ebp, 12             ; 1 gives 4 (a folder), 0 gives 8 (a file)
        test r15d, r15d
        jz .tn
        cmp r15d, 255
        ja .tn
        xor eax, eax            ; was the same name there for an earlier file?
        mov [seen_i], eax
.tj:    mov eax, [seen_i]
        cmp eax, r13d
        jae .tnew
        inc dword [seen_i]
        cmp byte [shown + rax], 0
        je .tj
        imul rbx, rax, FSZ
        lea rbx, [files + rbx]
        call under
        test eax, eax
        jz .tj
        cmp ecx, r15d
        jne .tj
        mov rdi, r14
        call memeq
        jne .tj
        jmp .tn
.tnew:  mov rsi, r14
        mov ecx, r15d
        mov edx, ebp
        call dent
.tn:    inc r13d
        jmp .t
.root:  lea rsi, [n_files]
        mov ecx, 5
        mov edx, 4
        call dent
        lea rsi, [n_tag]
        mov ecx, 3
        mov edx, 4
        call dent
        lea rsi, [n_type]
        mov ecx, 4
        mov edx, 4
        call dent
        jmp .e
.tags:  xor r13d, r13d
.g:     cmp r13d, [kin_n]
        jae .e
        mov rax, r13
        shl rax, 4
        mov rdi, [kin + rax]
        call strlen
        mov ecx, eax
        mov rsi, rdi
        mov edx, 4
        test ecx, ecx
        jz .gn
        cmp ecx, 255
        ja .gn
        call dent
.gn:    inc r13d
        jmp .g
.types: xor r13d, r13d          ; each type once, in small letters
.y:     cmp r13d, [file_n]
        jae .e
        imul rbx, r13, FSZ
        lea rbx, [files + rbx]
        inc r13d
        cmp dword [rbx + 12], 0
        je .y
        call ext
        test ecx, ecx
        jz .y
        cmp ecx, 255
        ja .y
        mov r15d, ecx
        lea rdi, [low]
.yl:    lodsb
        cmp al, 'A'
        jb .yk
        cmp al, 'Z'
        ja .yk
        add al, 32
.yk:    stosb
        dec ecx
        jnz .yl
        mov byte [rdi], 0
        xor r14d, r14d          ; an earlier file of the same type?
.yj:    lea eax, [r13 - 1]
        cmp r14d, eax
        jae .ynew
        imul rbx, r14, FSZ
        lea rbx, [files + rbx]
        inc r14d
        cmp dword [rbx + 12], 0
        je .yj
        lea rdi, [low]
        call ext_is
        test eax, eax
        jz .yj
        jmp .y
.ynew:  lea rsi, [low]
        mov ecx, r15d
        mov edx, 4
        call dent
        jmp .y
.e:     pop rbp
        pop r15
        pop r14
        pop r13
        pop rbx
        ret

; node_get: edi = a kind, esi = its arg, rdx = its type text or 0, rcx = its prefix,
; r8d = the prefix's length. eax = the node's number, made if it was not there; 0
; when there is room for no more.
node_get:
        push rbx
        push r13
        push r14
        mov r13, rcx
        mov r14d, r8d
        xor ebx, ebx
.l:     cmp ebx, [node_n]
        jae .new
        mov rax, rbx
        shl rax, 5
        lea rax, [nodes + rax]
        inc ebx
        cmp [rax], edi
        jne .l
        cmp [rax + 4], esi
        jne .l
        cmp [rax + 24], rdx
        jne .l
        cmp [rax + 16], r14d
        jne .l
        push rdi
        push rsi
        mov rdi, [rax + 8]
        mov rsi, r13
        mov ecx, r14d
        call memeq
        pop rsi
        pop rdi
        jne .l
        mov eax, ebx
        jmp .o
.new:   xor eax, eax
        cmp ebx, MAXN
        jae .o
        shl rbx, 5
        lea rbx, [nodes + rbx]
        mov [rbx], edi
        mov [rbx + 4], esi
        mov [rbx + 24], rdx
        mov [rbx + 16], r14d
        lea rax, [empty]
        test r14d, r14d
        jz .np
        mov rsi, r13
        mov ecx, r14d
        call heap_add
        test rax, rax
        jz .o
.np:    mov [rbx + 8], rax
        inc dword [node_n]
        mov eax, [node_n]
.o:     pop r14
        pop r13
        pop rbx
        ret

; lookup: r12 = a folder's node, rsi = a name with its 0. eax = the node of that name
; in the folder, or 0 for none.
lookup:
        push rbx
        push r13
        push r14
        push r15
        push rbp
        mov r13, rsi
        mov rdi, rsi
        call strlen
        mov r14d, eax           ; r13, r14d: the name
        mov eax, [r12]
        cmp eax, K_ROOT
        je .root
        cmp eax, K_TAGS
        je .tags
        cmp eax, K_TYPES
        je .types
        cmp eax, K_FILE
        je .none
        mov ecx, [r12 + 16]     ; a tree: the prefix, a slash, the name
        lea eax, [rcx + r14 + 1]
        cmp eax, 4000
        ja .none
        mov r15d, eax           ; r15d: that path's length
        mov rsi, [r12 + 8]
        lea rdi, [cand]
        rep movsb
        mov al, '/'
        stosb
        mov rsi, r13
        mov ecx, r14d
        rep movsb
        mov byte [rdi], 0
        call mark
        xor ebp, ebp            ; 1 once a file lies under that path: it is a folder
        xor r13d, r13d
.t:     cmp r13d, [file_n]
        jae .tdone
        cmp byte [shown + r13], 0
        je .tn
        imul rbx, r13, FSZ
        lea rbx, [files + rbx]
        cmp [rbx + 8], r15d
        jb .tn
        mov rdi, [rbx]
        lea rsi, [cand]
        mov ecx, r15d
        call memeq
        jne .tn
        cmp [rbx + 8], r15d
        je .tfile
        cmp byte [rdi + r15], '/'
        jne .tn
        mov ebp, 1
.tn:    inc r13d
        jmp .t
.tfile: mov edi, K_FILE
        mov esi, r13d
        xor edx, edx
        lea rcx, [empty]
        xor r8d, r8d
        call node_get
        jmp .o
.tdone: test ebp, ebp
        jz .none
        mov edi, [r12]
        mov esi, [r12 + 4]
        mov rdx, [r12 + 24]
        lea rcx, [cand]
        mov r8d, r15d
        call node_get
        jmp .o
.root:  mov eax, 2
        lea rdi, [n_files]
        call .is
        je .o
        mov eax, 3
        lea rdi, [n_tag]
        call .is
        je .o
        mov eax, 4
        lea rdi, [n_type]
        call .is
        je .o
        jmp .none
.is:    mov rsi, r13            ; ZF set if the name is the text at rdi, 0 and all
        lea ecx, [r14 + 1]
        jmp memeq
.tags:  mov rdi, r13
        mov ecx, r14d
        call kin_find
        test rax, rax
        jz .none
        lea rdx, [kin]
        sub rax, rdx
        shr rax, 4
        mov edi, K_TAG
        mov esi, eax
        xor edx, edx
        lea rcx, [empty]
        xor r8d, r8d
        call node_get
        jmp .o
.types: xor r15d, r15d          ; is there a file of that type?
.y:     cmp r15d, [file_n]
        jae .none
        imul rbx, r15, FSZ
        lea rbx, [files + rbx]
        inc r15d
        cmp dword [rbx + 12], 0
        je .y
        mov rdi, r13
        call ext_is
        test eax, eax
        jz .y
        xor ebx, ebx            ; the type's text: the one an earlier node has, or a copy
.yn:    cmp ebx, [node_n]
        jae .ycopy
        mov rax, rbx
        shl rax, 5
        lea rax, [nodes + rax]
        inc ebx
        cmp dword [rax], K_TYPE
        jne .yn
        mov rdi, [rax + 24]
        mov rsi, r13
        lea ecx, [r14 + 1]
        call memeq
        jne .yn
        mov rdx, rdi
        jmp .ynode
.ycopy: mov rsi, r13
        mov ecx, r14d
        call heap_add
        test rax, rax
        jz .none
        mov rdx, rax
.ynode: mov edi, K_TYPE
        xor esi, esi
        lea rcx, [empty]
        xor r8d, r8d
        call node_get
        jmp .o
.none:  xor eax, eax
.o:     pop rbp
        pop r15
        pop r14
        pop r13
        pop rbx
        ret

; attr: rdi = where 88 bytes of facts go, r12 = the node, ebx = its number.
attr:
        push rdi
        mov ecx, 11
        xor eax, eax
        rep stosq
        pop rdi
        mov [rdi], rbx          ; inode
        mov dword [rdi + 80], 4096
        cmp dword [r12], K_FILE
        je .file
        mov dword [rdi + 60], 0x416D    ; a folder all may read and enter
        mov dword [rdi + 64], 2
        mov rdx, [last_t]       ; its times: the last change here, or tfsd's start
        mov [rdi + 24], rdx
        mov [rdi + 32], rdx
        mov [rdi + 40], rdx
        cmp byte [ro], 0
        jne .r
        mov dword [rdi + 60], 0x41ED    ; and its owner may change
.r:     ret
.file:  mov eax, [r12 + 4]
        call slot_find
        mov r8, rdx
        imul rax, rax, FSZ
        lea rax, [files + rax]
        mov rdx, [rax + 24]
        test r8, r8
        jz .sz
        mov rdx, [r8 + 32]      ; open for writing: as long as it is there
.sz:    mov [rdi + 8], rdx      ; size
        add rdx, 511
        shr rdx, 9
        mov [rdi + 16], rdx     ; 512-byte blocks
        mov rdx, [rax + 32]
        mov [rdi + 24], rdx     ; read, changed, and its entry changed: when it was saved
        mov [rdi + 32], rdx
        mov [rdi + 40], rdx
        mov dword [rdi + 60], 0x8124    ; a file all may read
        mov dword [rdi + 64], 1
        cmp byte [ro], 0
        jne .fr
        mov dword [rdi + 60], 0x81A4    ; and its owner may change
.fr:    ret

; ---- saves ----

now:                            ; rax = the clock, in seconds, kept in last_t. Changes
                                ; rcx rsi rdi r11.
        sub rsp, 16
        mov eax, 228
        xor edi, edi
        mov rsi, rsp
        syscall
        mov rax, [rsp]
        mov [last_t], rax
        add rsp, 16
        ret

utoa:                           ; rax = a number, rdi = where its digits go. rdi = past
        lea rsi, [numb + 24]    ; them. Changes rax rcx rdx rsi.
        mov ecx, 10
.d:     xor edx, edx
        div rcx
        add dl, '0'
        dec rsi
        mov [rsi], dl
        test rax, rax
        jnz .d
        lea rcx, [numb + 24]
        sub rcx, rsi
        rep movsb
        ret

wr_all:                         ; rsi = bytes, rdx = how many: all of them to the image's
        push rbx                ; end. rax = 0, or below 0.
        push r12
        mov rbx, rsi
        mov r12, rdx
.l:     test r12, r12
        jz .ok
        mov eax, 1
        mov edi, [wfd]
        mov rsi, rbx
        mov rdx, r12
        syscall
        test rax, rax
        jle .bad
        add rbx, rax
        sub r12, rax
        jmp .l
.ok:    xor eax, eax
        jmp .o
.bad:   mov rax, -5
.o:     pop r12
        pop rbx
        ret

; rec_small: al = a record's sort, rsi = its payload, ecx = the payload's length. The
; whole record goes to the end of rbuf. rax = 0, or below 0 when rbuf is full.
rec_small:
        push rbx
        push r12
        push r13
        mov r12, rsi
        mov r13d, ecx
        mov ebx, [rb_len]
        lea edx, [rbx + rcx + 13]
        cmp edx, RBSZ
        ja .full
        lea rdi, [rbuf + rbx]
        mov dword [rdi], 'TFS1'
        mov [rdi + 4], al
        mov [rdi + 5], ecx
        add rdi, 9
        rep movsb
        mov eax, 2166136261
        lea rsi, [rbuf + rbx + 4]
        lea ecx, [r13 + 5]
        call fnv
        lea edx, [rbx + r13 + 9]
        mov [rbuf + rdx], eax
        add edx, 4
        mov [rb_len], edx
        xor eax, eax
        jmp .o
.full:  mov rax, -27
.o:     pop r13
        pop r12
        pop rbx
        ret

rec_commit:                     ; one commit record to the end of rbuf. rax = 0 or below.
        lea rdi, [cbuf]
        mov rax, [seq]
        inc rax
        call utoa
        mov byte [rdi], 10
        inc rdi
        push rdi
        call now
        pop rdi
        call utoa
        mov byte [rdi], 10
        inc rdi
        lea rsi, [cbuf]
        mov rcx, rdi
        sub rcx, rsi
        mov al, 5
        jmp rec_small

rb_flush:                       ; what is in rbuf goes to the image's end. rax = 0 or below.
        lea rsi, [rbuf]
        mov edx, [rb_len]
        mov dword [rb_len], 0
        jmp wr_all

; rec_file: a file's record goes to the image's end, all but its checksum: rdi = the
; path, esi = its length, rdx = the bytes, rcx = how many, r8 = the time. rax = where
; the bytes start in the image, or below 0. The checksum is left as rbuf's first four
; bytes: the caller adds the commit and sends both.
rec_file:
        push rbx
        push r12
        push r13
        push r14
        push r15
        push rbp
        mov r12, rdi
        mov r13d, esi
        mov r14, rdx
        mov r15, rcx
        mov rbp, r8
        mov dword [rb_len], 0
        lea rdi, [rbuf + 9]
        mov rsi, r12
        mov ecx, r13d
        rep movsb
        mov byte [rdi], 10
        inc rdi
        mov rax, rbp
        call utoa
        mov byte [rdi], 10
        inc rdi
        lea rax, [rbuf]
        sub rdi, rax
        mov ebx, edi            ; ebx: the head's length
        mov dword [rbuf], 'TFS1'
        mov byte [rbuf + 4], 1
        lea rax, [rbx - 9]
        add rax, r15
        mov [rbuf + 5], eax
        mov eax, 2166136261
        lea rsi, [rbuf + 4]
        lea ecx, [rbx - 4]
        call fnv
        mov rsi, r14
        mov rcx, r15
        call fnv
        mov ebp, eax            ; ebp: the checksum
        mov eax, 8              ; lseek(image, 0, its end)
        mov edi, [wfd]
        xor esi, esi
        mov edx, 2
        syscall
        test rax, rax
        js .o
        lea r12, [rax + rbx]    ; r12: where the bytes will start
        lea rsi, [rbuf]
        mov edx, ebx
        call wr_all
        test rax, rax
        js .o
        mov rsi, r14
        mov rdx, r15
        call wr_all
        test rax, rax
        js .o
        mov [rbuf], ebp
        mov dword [rb_len], 4
        mov rax, r12
.o:     pop rbp
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

file_new:                       ; rdi = a path that stays, ecx = its length. rax = a new
        mov eax, [file_n]       ; file under it, empty, or 0 when there is room for no more.
        cmp eax, MAXF           ; Changes rdx.
        jae .no
        inc dword [file_n]
        imul rax, rax, FSZ
        lea rax, [files + rax]
        mov [rax], rdi
        mov [rax + 8], ecx
        mov dword [rax + 12], 1
        xor edx, edx
        mov [rax + 16], rdx
        mov [rax + 24], rdx
        mov [rax + 32], rdx
        mov [rax + 40], rdx
        ret
.no:    xor eax, eax
        ret

file_idx:                       ; rax = a file. eax = which it is. Changes rcx rdx.
        lea rdx, [files]
        sub rax, rdx
        xor edx, edx
        mov ecx, FSZ
        div rcx
        ret

; mkpath: r12 = a folder's node, rsi = a name with its 0. cand = the path of that name
; in the folder, cand_n = its length, rax = 0. Below 0: the folder is not under files/,
; or the name cannot be a file's. mkpath_any: the same in any folder.
mkpath:
        mov rax, -30
        cmp dword [r12], K_ALL
        jne mkpath_any.r
mkpath_any:
        mov rdi, rsi
        call strlen
        mov rdx, rax
        mov rax, -22
        test rdx, rdx
        jz .r
        mov ecx, [r12 + 16]
        lea r8, [rcx + rdx + 1]
        mov rax, -36
        cmp rdx, 255
        ja .r
        cmp r8, 4000
        ja .r
        mov [cand_n], r8d
        push rsi
        mov rsi, [r12 + 8]
        lea rdi, [cand]
        rep movsb
        mov al, '/'
        stosb
        pop rsi
.c:     lodsb
        test al, al
        jz .end
        cmp al, 32              ; a line end in a path would break its record
        jb .inv
        cmp al, '/'
        je .inv
        stosb
        jmp .c
.end:   mov byte [rdi], 0
        xor eax, eax
.r:     ret
.inv:   mov rax, -22
        ret

; retag: r13 = a file, r14 = the entry of a tag it gets, or 0, r15 = the entry of one it
; loses, or 0. Its new tags go to the image with a commit. rax = 0, or below 0: -1 when
; it has the tag to lose only through a narrower one.
retag:
        push rbx
        push rbp
        push r12
        xor ebp, ebp            ; 1: the tag to lose was among them, 2: the new one too
        lea rdi, [chunk]
        mov rsi, [r13]
        mov ecx, [r13 + 8]
        rep movsb
        mov al, 10
        stosb
        mov r12, rdi            ; r12: where the tags start
        mov rbx, [r13 + 40]
        test rbx, rbx
        jnz .w
        lea rbx, [empty]
.w:     cmp byte [rbx], ' '     ; each tag it has: keep it, or leave it out
        jne .w1
        inc rbx
        jmp .w
.w1:    cmp byte [rbx], 0
        je .add
        mov rsi, rbx
        xor ecx, ecx
.wl:    mov al, [rbx]
        test al, al
        jz .wd
        cmp al, ' '
        je .wd
        inc rbx
        inc ecx
        jmp .wl
.wd:    mov r8, r15
        call .same
        jne .new
        or ebp, 1
        jmp .w
.new:   mov r8, r14
        call .same
        jne .keep
        or ebp, 2
.keep:  call .put
        jc .big
        jmp .w
.add:   test r15, r15
        jz .add1
        mov rax, -1
        test ebp, 1
        jz .o
.add1:  test r14, r14
        jz .rec
        test ebp, 2
        jnz .rec
        push rdi
        mov rdi, [r14]
        call strlen
        mov ecx, eax
        mov rsi, rdi
        pop rdi
        call .put
        jc .big
.rec:   mov byte [rdi], 0
        mov rcx, rdi
        sub rcx, r12
        mov rsi, r12
        push rdi
        call heap_add           ; the tags as they stay in memory
        pop rdi
        test rax, rax
        jz .big
        mov rbx, rax
        mov dword [rb_len], 0
        lea rsi, [chunk]
        mov rcx, rdi
        sub rcx, rsi
        mov al, 3
        call rec_small
        test rax, rax
        js .o
        call rec_commit
        test rax, rax
        js .o
        call rb_flush
        test rax, rax
        js .o
        inc qword [seq]
        mov [r13 + 40], rbx
        xor eax, eax
.o:     pop r12
        pop rbp
        pop rbx
        ret
.big:   mov rax, -28
        jmp .o
.same:                          ; ZF set if the tag at rsi, ecx long, is the entry r8's
        test r8, r8
        jz .sno
        mov rdx, [r8]
        xor r9d, r9d
.sl:    cmp r9d, ecx
        je .se
        mov al, [rdx + r9]
        cmp al, [rsi + r9]
        jne .sr
        inc r9d
        jmp .sl
.se:    cmp byte [rdx + r9], 0
.sr:    ret
.sno:   or eax, 1               ; ZF clear
        ret
.put:                           ; the tag at rsi, ecx long, joins the others at rdi.
        lea rdx, [chunk + 60000]        ; CF set when there is no room
        lea r9, [rdi + rcx + 1]
        cmp rdx, r9
        jb .pr
        cmp rdi, r12
        je .p1
        mov al, ' '
        stosb
.p1:    rep movsb
        clc
.pr:    ret

slot_find:                      ; eax = which file. rdx = the slot it is open for writing
        lea rdx, [slots]        ; in, or 0. Changes rcx.
        mov ecx, W_N
.l:     cmp dword [rdx], 0
        je .n
        cmp [rdx + 8], rax
        je .r
.n:     add rdx, WSZ
        dec ecx
        jnz .l
        xor edx, edx
.r:     ret

slot_fh:                        ; rax = a handle from a question. rdx = its slot, or 0.
        dec rax
        cmp rax, W_N
        jae .no
        imul rdx, rax, WSZ
        lea rdx, [slots + rdx]
        cmp dword [rdx], 0
        jne .r
.no:    xor edx, edx
.r:     ret

slot_no:                        ; rdx = a slot. rax = its handle. Changes rcx rdx.
        lea rax, [slots]
        sub rdx, rax
        mov rax, rdx
        xor edx, edx
        mov ecx, WSZ
        div rcx
        inc rax
        ret

; slot_open: edi = which file, esi = 1 to start with the bytes it has. rax = a slot
; with those bytes in memory, or 0 when eight are open or memory is short.
slot_open:
        push rbx
        push r12
        push r13
        mov r12d, edi
        mov r13d, esi
        lea rbx, [slots]
        mov ecx, W_N
.l:     cmp dword [rbx], 0
        je .got
        add rbx, WSZ
        dec ecx
        jnz .l
        jmp .no
.got:   imul rax, r12, FSZ
        lea rax, [files + rax]
        xor edx, edx
        test r13d, r13d
        jz .len
        mov rdx, [rax + 24]
.len:   mov [rbx + 32], rdx
        lea rsi, [rdx + 0x1FFFF]
        and rsi, ~0xFFFF        ; room for 64 KiB more at least
        mov [rbx + 24], rsi
        mov eax, 9              ; mmap(0, room, read and write, private, no file)
        xor edi, edi
        mov edx, 3
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        syscall
        cmp rax, -4096
        ja .no
        mov [rbx + 16], rax
        mov [rbx + 8], r12
        mov dword [rbx], 1
        mov dword [rbx + 4], 0
        mov rdx, [rbx + 32]
        test rdx, rdx
        jz .ok
        imul rax, r12, FSZ
        mov r10, [files + rax + 16]
        mov rsi, [rbx + 16]
        call pread
        cmp rax, [rbx + 32]
        je .ok
        mov rdi, rbx
        call slot_close
        jmp .no
.ok:    mov rax, rbx
        jmp .o
.no:    xor eax, eax
.o:     pop r13
        pop r12
        pop rbx
        ret

slot_close:                     ; rdi = a slot: its memory goes back. Keeps rdi.
        push rdi
        mov eax, 11
        mov rsi, [rdi + 24]
        mov rdi, [rdi + 16]
        syscall
        pop rdi
        mov dword [rdi], 0
        ret

; slot_room: rdi = a slot, rsi = how many bytes it must have room for. rax = 0, or
; below 0 (over 1 GiB, or memory is short). Keeps rdi.
slot_room:
        cmp rsi, [rdi + 24]
        jbe .ok
        mov rax, -27
        cmp rsi, 1 << 30
        ja .r
        push rbx
        mov rbx, rdi
        lea rdx, [rsi + 0x1FFFF]
        and rdx, ~0xFFFF
        push rdx
        mov eax, 25             ; mremap(bytes, room, new room, may move)
        mov rdi, [rbx + 16]
        mov rsi, [rbx + 24]
        mov r10d, 1
        syscall
        pop rdx
        mov rdi, rbx
        pop rbx
        cmp rax, -4096
        ja .nomem
        mov [rdi + 16], rax
        mov [rdi + 24], rdx
.ok:    xor eax, eax
.r:     ret
.nomem: mov rax, -12
        ret

; slot_size: rdi = a slot, rsi = the length its file gets: cut, or longer with zeros.
; rax = 0 or below.
slot_size:
        push rbx
        push r12
        mov rbx, rdi
        mov r12, rsi
        call slot_room
        test rax, rax
        js .o
        mov rcx, r12
        sub rcx, [rbx + 32]
        jbe .set
        mov rdi, [rbx + 16]
        add rdi, [rbx + 32]
        xor eax, eax
        rep stosb
.set:   mov [rbx + 32], r12
        mov dword [rbx + 4], 1
        xor eax, eax
.o:     pop r12
        pop rbx
        ret

; slot_save: rdi = a slot. If its bytes changed they go to the image as the file's
; new record, with a commit. rax = 0 or below.
slot_save:
        push rbx
        push r12
        push r13
        push r14
        mov rbx, rdi
        xor eax, eax
        cmp dword [rbx + 4], 0
        je .o
        imul r12, [rbx + 8], FSZ
        lea r12, [files + r12]
        cmp dword [r12 + 12], 0 ; removed while it was open: its bytes go with it
        je .clean
        call now
        mov r13, rax
        mov rdi, [r12]
        mov esi, [r12 + 8]
        mov rdx, [rbx + 16]
        mov rcx, [rbx + 32]
        mov r8, r13
        call rec_file
        test rax, rax
        js .o
        mov r14, rax
        call rec_commit
        test rax, rax
        js .o
        call rb_flush
        test rax, rax
        js .o
        inc qword [seq]
        mov [r12 + 16], r14
        mov rax, [rbx + 32]
        mov [r12 + 24], rax
        mov [r12 + 32], r13
.clean: mov dword [rbx + 4], 0
        xor eax, eax
.o:     pop r14
        pop r13
        pop r12
        pop rbx
        ret

; ---- the questions ----

answer:                         ; edx = the answer's bytes after its 16: send it
        add edx, 16
        mov [obuf], edx
        mov dword [obuf + 4], 0
.w:     mov rax, [ibuf + 8]
        mov [obuf + 8], rax
        mov eax, 1
        mov edi, [fuse_fd]
        lea rsi, [obuf]
        syscall
        ret
refuse:                         ; eax = an error number, below 0: say no with it
        mov dword [obuf], 16
        mov [obuf + 4], eax
        mov edx, 16
        jmp answer.w

serve:
.rd:    xor eax, eax            ; read: the next question, or sleep until one comes
        mov edi, [fuse_fd]
        lea rsi, [ibuf]
        mov edx, IBUF
        syscall
        cmp rax, -4
        je .rd
        cmp rax, 40
        jl exit0                ; unmounted, or the system is going down
        mov eax, [ibuf + 4]
        cmp eax, 2              ; FORGET: no answer is wanted
        je .rd
        cmp eax, 26
        je .init
        cmp eax, 38             ; DESTROY
        je .bye
        mov rbx, [ibuf + 16]    ; rbx: the node asked about, r12: its entry
        lea rdx, [rbx - 1]
        mov ecx, [node_n]
        cmp rdx, rcx
        jae .enoent
        shl rdx, 5
        lea r12, [nodes + rdx]
        cmp eax, 1
        je .lookup
        cmp eax, 3
        je .getattr
        cmp eax, 14
        je .open
        cmp eax, 15
        je .read
        cmp eax, 27
        je .zero16
        cmp eax, 28
        je .readdir
        cmp eax, 16
        je .write
        cmp eax, 18
        je .release
        cmp eax, 25             ; FLUSH and FSYNC: what is changed goes to the image now
        je .flush
        cmp eax, 20
        je .flush
        cmp eax, 29             ; RELEASEDIR and FSYNCDIR: nothing to do
        je .zero0
        cmp eax, 30
        je .zero0
        cmp eax, 35
        je .create
        cmp eax, 4
        je .setattr
        cmp eax, 10
        je .unlink
        cmp eax, 12
        je .rename
        cmp eax, 9
        je .mkdir
        cmp eax, 11
        je .rmdir
        cmp eax, 22             ; GETXATTR and LISTXATTR: there are none
        je .nosys
        cmp eax, 23
        je .nosys
        cmp eax, 17             ; STATFS
        je .nosys
.erofs: mov eax, -30            ; all else would change what cannot be changed
.fail:  call refuse             ; eax = an error number
        jmp .rd
.emfile: mov eax, -24
        jmp .fail
.ebadf: mov eax, -9
        jmp .fail
.nospc: mov eax, -28
        jmp .fail
.eexist: mov eax, -17
        jmp .fail
.einval: mov eax, -22
        jmp .fail
.nosys: mov eax, -38
        call refuse
        jmp .rd
.enoent: mov eax, -2
        call refuse
        jmp .rd
.bye:   xor edx, edx
        call answer
        jmp exit0
.zero0: xor edx, edx
        call answer
        jmp .rd
.zero16: xor eax, eax
        mov [obuf + 16], rax
        mov [obuf + 24], rax
        mov edx, 16
        call answer
        jmp .rd
.init:  mov eax, [ibuf + 48]    ; the read-ahead it offers
        mov dword [obuf + 16], 7        ; the protocol: 7.18
        mov dword [obuf + 20], 18
        mov [obuf + 24], eax
        xor eax, eax
        mov [obuf + 28], rax    ; no flags, no limits on waiting questions
        mov dword [obuf + 36], 65536    ; the most one write may bring (none comes)
        mov edx, 24
        call answer
        jmp .rd
.lookup:
        lea rsi, [ibuf + 40]
        call lookup
        test eax, eax
        jz .enoent
.entry: mov ebx, eax            ; eax = a node: tell its number and facts
        lea rdi, [obuf + 16]
        mov ecx, 16
        xor eax, eax
        rep stosq
        mov [obuf + 16], rbx    ; the node's number
        lea rdx, [rbx - 1]
        shl rdx, 5
        lea r12, [nodes + rdx]
        lea rdi, [obuf + 16 + 40]
        call attr
        mov edx, 128
        call answer
        jmp .rd
.getattr:
        xor eax, eax
        mov [obuf + 16], rax
        mov [obuf + 24], rax
        lea rdi, [obuf + 16 + 16]
        call attr
        mov edx, 104
        call answer
        jmp .rd
.open:  test dword [ibuf + 40], 3       ; for reading: no handle is needed
        jz .zero16
        cmp byte [ro], 0
        jne .erofs
        cmp dword [r12], K_FILE
        jne .isdir
        mov edi, [r12 + 4]      ; for writing: its bytes come into memory
        mov esi, 1
        call slot_open
        test rax, rax
        jz .emfile
        mov rdx, rax
        call slot_no
        mov [obuf + 16], rax
        mov qword [obuf + 24], 0
        mov edx, 16
        call answer
        jmp .rd
.read:  cmp dword [r12], K_FILE
        jne .isdir
        mov eax, [r12 + 4]
        call slot_find
        test rdx, rdx
        jnz .rd_slot
        imul rax, rax, FSZ
        lea rbx, [files + rax]
        mov r10, [ibuf + 48]    ; from where
        mov edx, [ibuf + 56]    ; how many
        mov eax, 0x20000
        cmp edx, eax
        cmova edx, eax
        mov rax, [rbx + 24]
        sub rax, r10
        ja .some
        xor edx, edx            ; at or past its end: nothing
        call answer
        jmp .rd
.some:  cmp rdx, rax
        cmova rdx, rax
        add r10, [rbx + 16]
        lea rsi, [obuf + 16]
        call pread
        test rax, rax
        js .eio
        mov edx, eax
        call answer
        jmp .rd
.eio:   mov eax, -5
        call refuse
        jmp .rd
.isdir: mov eax, -21
        call refuse
        jmp .rd
.rd_slot:                       ; open for writing: read what is in memory
        mov r10, [ibuf + 48]
        mov ecx, [ibuf + 56]
        mov eax, 0x20000
        cmp ecx, eax
        cmova ecx, eax
        mov rax, [rdx + 32]
        sub rax, r10
        ja .rs_some
        xor edx, edx
        call answer
        jmp .rd
.rs_some:
        cmp rcx, rax
        cmova rcx, rax
        mov rsi, [rdx + 16]
        add rsi, r10
        lea rdi, [obuf + 16]
        mov edx, ecx
        rep movsb
        call answer
        jmp .rd
.write: mov rax, [ibuf + 40]
        call slot_fh
        test rdx, rdx
        jz .ebadf
        mov r13, rdx
        mov r14, [ibuf + 48]    ; from where
        mov r15d, [ibuf + 56]   ; how many
        lea rsi, [r14 + r15]
        mov rdi, r13
        call slot_room
        test rax, rax
        js .fail
        mov rcx, r14            ; a gap after the file's end is zeros
        sub rcx, [r13 + 32]
        jbe .w_copy
        mov rdi, [r13 + 16]
        add rdi, [r13 + 32]
        xor eax, eax
        rep stosb
.w_copy:
        mov rdi, [r13 + 16]
        add rdi, r14
        lea rsi, [ibuf + 80]
        mov ecx, r15d
        rep movsb
        lea rax, [r14 + r15]
        cmp rax, [r13 + 32]
        jbe .w_done
        mov [r13 + 32], rax
.w_done:
        mov dword [r13 + 4], 1
        mov [obuf + 16], r15d
        mov dword [obuf + 20], 0
        mov edx, 8
        call answer
        jmp .rd
.release:                       ; closed: what changed goes to the image
        mov rax, [ibuf + 40]
        call slot_fh
        test rdx, rdx
        jz .zero0
        mov r13, rdx
        mov rdi, rdx
        call slot_save
        mov rdi, r13
        call slot_close
        jmp .zero0
.flush: mov rax, [ibuf + 40]
        call slot_fh
        test rdx, rdx
        jz .zero0
        mov rdi, rdx
        call slot_save
        test rax, rax
        js .fail
        jmp .zero0
.setattr:
        test dword [ibuf + 40], 8       ; only a new length changes anything
        jz .getattr
        cmp byte [ro], 0
        jne .erofs
        cmp dword [r12], K_FILE
        jne .isdir
        test dword [ibuf + 40], 0x40    ; of an open file
        jz .sa_path
        mov rax, [ibuf + 48]
        call slot_fh
        test rdx, rdx
        jz .ebadf
        mov rdi, rdx
        mov rsi, [ibuf + 56]
        call slot_size
        test rax, rax
        js .fail
        jmp .getattr
.sa_path:                       ; of a file by its path: open, cut, save, close
        mov edi, [r12 + 4]
        mov esi, 1
        call slot_open
        test rax, rax
        jz .emfile
        mov r13, rax
        mov rdi, rax
        mov rsi, [ibuf + 56]
        call slot_size
        mov r14, rax
        test rax, rax
        js .sa_end
        mov rdi, r13
        call slot_save
        mov r14, rax
.sa_end:
        mov rdi, r13
        call slot_close
        mov rax, r14
        test rax, rax
        js .fail
        jmp .getattr
.create:
        cmp byte [ro], 0
        jne .erofs
        lea rsi, [ibuf + 56]
        call mkpath
        test rax, rax
        js .fail
        lea rdi, [cand]
        mov ecx, [cand_n]
        call file_find
        mov ebp, 0              ; ebp: 1 for a new file
        test rax, rax
        jnz .cr_open
        lea rsi, [cand]
        mov ecx, [cand_n]
        call heap_add
        test rax, rax
        jz .nospc
        mov rdi, rax
        mov ecx, [cand_n]
        call file_new
        test rax, rax
        jz .nospc
        mov r13, rax
        call now
        mov [r13 + 32], rax
        mov rax, r13
        mov ebp, 1
.cr_open:
        mov r15, rax            ; r15: the file
        call file_idx
        mov r13d, eax           ; r13d: which it is
        mov edi, eax
        mov esi, 1
        call slot_open
        test rax, rax
        jz .cr_no
        mov r14, rax            ; r14: its slot
        mov [r14 + 4], ebp      ; a new file is saved even with nothing written
        mov edi, K_FILE
        mov esi, r13d
        xor edx, edx
        lea rcx, [empty]
        xor r8d, r8d
        call node_get
        test eax, eax
        jz .cr_nonode
        mov ebx, eax
        lea rdi, [obuf + 16]
        mov ecx, 18
        xor eax, eax
        rep stosq
        mov [obuf + 16], rbx
        lea rdx, [rbx - 1]
        shl rdx, 5
        lea r12, [nodes + rdx]
        lea rdi, [obuf + 16 + 40]
        call attr
        mov rdx, r14
        call slot_no
        mov [obuf + 16 + 128], rax
        mov edx, 144
        call answer
        jmp .rd
.cr_nonode:
        mov rdi, r14
        call slot_close
.cr_no: test ebp, ebp           ; nothing came of it: a new file is gone again
        jz .emfile
        mov dword [r15 + 12], 0
        jmp .emfile
.unlink:
        cmp byte [ro], 0
        jne .erofs
        lea rsi, [ibuf + 40]
        cmp dword [r12], K_TAG
        je .untag
        call mkpath
        test rax, rax
        js .fail
        lea rdi, [cand]
        mov ecx, [cand_n]
        call file_find
        test rax, rax
        jz .enoent
        mov r13, rax
        mov dword [rb_len], 0
        mov al, 2               ; a "gone" record and a commit
        lea rsi, [cand]
        mov ecx, [cand_n]
        call rec_small
        call rec_commit
        test rax, rax
        js .fail
        call rb_flush
        test rax, rax
        js .fail
        inc qword [seq]
        mov dword [r13 + 12], 0
        jmp .zero0
.untag: call mkpath_any         ; in a tag's view: the file stays, without that tag
        test rax, rax
        js .fail
        lea rdi, [cand]
        mov ecx, [cand_n]
        call file_find
        test rax, rax
        jz .enoent
        mov r13, rax
        xor r14d, r14d
        mov r15d, [r12 + 4]
        shl r15, 4
        lea rax, [kin]
        add r15, rax
.tagged:
        call retag
        test rax, rax
        js .fail
        jmp .zero0
.newtag:                        ; mkdir in tag/: a tag with no wider one
        mov rdi, rsi
        call strlen
        mov ebp, eax            ; ebp: its length
        test eax, eax
        jz .einval
        cmp eax, 200
        ja .einval
        xor ecx, ecx
.nt:    cmp byte [rsi + rcx], ' '       ; a file's tags are kept with spaces between
        jbe .einval
        inc ecx
        cmp ecx, ebp
        jb .nt
        call kin_find
        test rax, rax
        jnz .eexist
        cmp dword [kin_n], MAXK
        jae .nospc
        mov ecx, ebp
        call heap_add
        test rax, rax
        jz .nospc
        mov r13, rax            ; r13: its name, kept
        mov rsi, rax
        lea rdi, [chunk]
        mov ecx, ebp
        rep movsb
        mov byte [rdi], 10
        mov dword [rb_len], 0
        lea rsi, [chunk]
        lea ecx, [rbp + 1]
        mov al, 4
        call rec_small
        call rec_commit
        test rax, rax
        js .fail
        call rb_flush
        test rax, rax
        js .fail
        inc qword [seq]
        mov esi, [kin_n]
        inc dword [kin_n]
        mov eax, esi
        shl rax, 4
        lea rdx, [kin]
        mov [rdx + rax], r13
        lea rcx, [empty]
        mov [rdx + rax + 8], rcx
        mov edi, K_TAG
        xor edx, edx
        xor r8d, r8d
        call node_get
        test eax, eax
        jz .nospc
        jmp .entry
.mkdir: cmp byte [ro], 0
        jne .erofs
        lea rsi, [ibuf + 48]
        cmp dword [r12], K_TAGS
        je .newtag
        call mkpath
        test rax, rax
        js .fail
        lea rdi, [cand]
        mov ecx, [cand_n]
        call file_find
        test rax, rax
        jnz .eexist
        mov eax, [cand_n]       ; a folder is kept as a path that ends in a slash: it
        mov word [cand + rax], '/'      ; shows as a folder and is never a file
        lea rsi, [cand]
        lea ecx, [rax + 1]
        call heap_add
        test rax, rax
        jz .nospc
        mov rdi, rax
        mov ecx, [cand_n]
        inc ecx
        call file_new
        test rax, rax
        jz .nospc
        mov r13, rax
        call now
        mov [r13 + 32], rax
        mov edi, K_ALL
        xor esi, esi
        xor edx, edx
        lea rcx, [cand]
        mov r8d, [cand_n]
        call node_get
        test eax, eax
        jz .nospc
        jmp .entry
.rmdir: cmp byte [ro], 0
        jne .erofs
        lea rsi, [ibuf + 40]
        call mkpath
        test rax, rax
        js .fail
        xor r13d, r13d          ; r13: the folder's own entry, r14d: 1 if a file is in it
        xor r14d, r14d
        xor r15d, r15d
        mov ebp, [cand_n]
.rl:    cmp r15d, [file_n]
        jae .rdone
        imul rax, r15, FSZ
        lea rax, [files + rax]
        inc r15d
        cmp dword [rax + 12], 0
        je .rl
        mov edx, [rax + 8]
        cmp edx, ebp
        jbe .rl
        mov rdi, [rax]
        cmp byte [rdi + rbp], '/'
        jne .rl
        lea rsi, [cand]
        mov ecx, ebp
        call memeq
        jne .rl
        lea ecx, [rbp + 1]
        cmp edx, ecx
        jne .rother
        mov r13, rax
        jmp .rl
.rother:
        mov r14d, 1
        jmp .rl
.rdone: mov eax, -39            ; not empty
        test r14d, r14d
        jnz .fail
        test r13, r13
        jz .zero0               ; it was there only through its files, and has none now
        mov dword [r13 + 12], 0
        jmp .zero0
.rn_tag:                        ; r13: the folder it goes to, a tag's. The file stays; it
        mov eax, [r12]          ; gets that tag, and loses the one it was moved from
        cmp eax, K_ALL
        je .rt_ok
        cmp eax, K_TAG
        jne .erofs
.rt_ok: lea rsi, [ibuf + 48]
        call mkpath_any
        test rax, rax
        js .fail
        lea rdi, [ibuf + 48]    ; under the same name: a new one is given in files/
        call strlen
        lea ecx, [rax + 1]
        lea rsi, [rdi + rcx]
        call memeq
        jne .einval
        lea rdi, [cand]
        mov ecx, [cand_n]
        call file_find
        test rax, rax
        jz .einval              ; a folder has no tags
        mov r14d, [r13 + 4]
        shl r14, 4
        lea rdx, [kin]
        add r14, rdx
        xor r15d, r15d
        cmp dword [r12], K_TAG
        jne .rt_go
        mov r15d, [r12 + 4]
        shl r15, 4
        add r15, rdx
        cmp r15, r14            ; within one tag: nothing to change
        je .zero0
.rt_go: mov r13, rax
        jmp .tagged
.rename:
        cmp byte [ro], 0
        jne .erofs
        mov rdx, [ibuf + 40]    ; the folder it goes to
        dec rdx
        mov ecx, [node_n]
        cmp rdx, rcx
        jae .enoent
        shl rdx, 5
        lea r13, [nodes + rdx]
        cmp dword [r13], K_TAG
        je .rn_tag
        lea rsi, [ibuf + 48]
        call mkpath
        test rax, rax
        js .fail
        lea rsi, [cand]         ; cand2: the old path
        lea rdi, [cand2]
        mov ecx, [cand_n]
        mov [cand2_n], ecx
        inc ecx
        rep movsb
        lea rdi, [ibuf + 48]
        call strlen
        lea r13, [ibuf + rax + 49]      ; the new name
        mov rdx, [ibuf + 40]    ; the folder it goes to
        dec rdx
        mov ecx, [node_n]
        cmp rdx, rcx
        jae .enoent
        shl rdx, 5
        lea r12, [nodes + rdx]
        mov rsi, r13
        call mkpath
        test rax, rax
        js .fail
        lea rdi, [cand2]
        mov ecx, [cand2_n]
        call file_find
        test rax, rax
        jz .einval              ; a folder is not renamed in this version
        mov r13, rax            ; r13: the file under its old path
        mov ecx, [cand_n]
        cmp ecx, [cand2_n]
        jne .rn_go
        lea rdi, [cand]
        lea rsi, [cand2]
        call memeq
        je .zero0               ; onto itself
.rn_go: xor r14d, r14d          ; r14: its bytes in memory, r15: how many
        mov r15, [r13 + 24]
        test r15, r15
        jz .rn_rec
        mov eax, 9
        xor edi, edi
        mov rsi, r15
        mov edx, 3
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        syscall
        cmp rax, -4096
        ja .nospc
        mov r14, rax
        mov rsi, r14
        mov rdx, r15
        mov r10, [r13 + 16]
        call pread
.rn_rec:
        call now
        mov rbp, rax            ; rbp: the time
        lea rdi, [cand]         ; the same bytes under the new path,
        mov esi, [cand_n]
        mov rdx, r14
        mov rcx, r15
        mov r8, rbp
        call rec_file
        mov rbx, rax            ; rbx: where they start now
        test r14, r14
        jz .rn_nf
        mov eax, 11
        mov rdi, r14
        mov rsi, r15
        syscall
.rn_nf: mov rax, rbx
        test rax, rax
        js .fail
        mov rsi, [r13 + 40]     ; its tags, if it has any,
        test rsi, rsi
        jz .rn_gone
        cmp byte [rsi], 0
        je .rn_gone
        push rsi
        lea rdi, [chunk]
        lea rsi, [cand]
        mov ecx, [cand_n]
        rep movsb
        mov al, 10
        stosb
        pop rsi
        lea rdx, [chunk + 60000]
.rt:    lodsb
        test al, al
        jz .rtd
        stosb
        cmp rdi, rdx
        jb .rt
.rtd:   lea rsi, [chunk]
        mov rcx, rdi
        sub rcx, rsi
        mov al, 3
        call rec_small
.rn_gone:
        mov al, 2               ; the old path gone, and one commit for all of it
        lea rsi, [cand2]
        mov ecx, [cand2_n]
        call rec_small
        call rec_commit
        test rax, rax
        js .fail
        call rb_flush
        test rax, rax
        js .fail
        inc qword [seq]
        lea rdi, [cand]         ; a file that was under the new path is taken over
        mov ecx, [cand_n]
        call file_find
        test rax, rax
        jnz .rn_have
        lea rsi, [cand]
        mov ecx, [cand_n]
        call heap_add
        test rax, rax
        jz .nospc
        mov rdi, rax
        mov ecx, [cand_n]
        call file_new
        test rax, rax
        jz .nospc
.rn_have:
        mov [rax + 16], rbx
        mov [rax + 24], r15
        mov [rax + 32], rbp
        mov rdx, [r13 + 40]
        mov [rax + 40], rdx
        mov dword [r13 + 12], 0
        call file_idx           ; a slot open on the old file follows it
        mov r14d, eax
        mov rax, r13
        call file_idx
        lea rdx, [slots]
        mov ecx, W_N
.rs:    cmp dword [rdx], 0
        je .rsn
        cmp [rdx + 8], rax
        jne .rsn
        mov [rdx + 8], r14
.rsn:   add rdx, WSZ
        dec ecx
        jnz .rs
        jmp .zero0
.readdir:
        call list
        mov r8, [ibuf + 48]     ; the number of the first entry wanted
        mov r9d, [ibuf + 56]    ; the most bytes
        mov eax, 0x10000
        cmp r9d, eax
        cmova r9d, eax
        lea rsi, [dbuf]
        mov eax, [dlen]
        lea r10, [rsi + rax]    ; the entries' end
        lea rdi, [obuf + 16]
        xor edx, edx            ; bytes given
.de:    cmp rsi, r10
        jae .dsend
        mov ecx, [rsi + 16]
        add ecx, 24 + 7
        and ecx, ~7             ; this entry's length
        test r8, r8
        jz .dcopy
        dec r8                  ; one before the first wanted
        add rsi, rcx
        jmp .de
.dcopy: lea eax, [rdx + rcx]
        cmp eax, r9d
        ja .dsend
        mov edx, eax
        rep movsb
        jmp .de
.dsend: call answer
        jmp .rd

section .data
devfuse:   db "/dev/fuse", 0
src:       db "tfs", 0
fstype:    db "fuse", 0
opts_rest: db ",rootmode=40000,user_id=0,group_id=0", 0
n_files:   db "files", 0
n_tag:     db "tag", 0
n_type:    db "type", 0
empty:     db 0
m_usage:   db "usage: tfsd IMAGE FOLDER [@SNAPSHOT]", 10, 0
m_noimg:   db "tfsd: the image cannot be read", 10, 0
m_nosnap:  db "tfsd: the image has no snapshot of that name", 10, 0
m_nofuse:  db "tfsd: /dev/fuse cannot be opened", 10, 0
m_nomount: db "tfsd: the folder cannot be mounted", 10, 0
m_full:    db "tfsd: the image has more files, tags or names than this version keeps", 10, 0
opts:      db "fd="
           times 64 db 0

section .bss
img_name:  resq 1
dir_name:  resq 1
want:      resq 1               ; the snapshot asked for, or 0
heap_at:   resq 1
img_fd:    resd 1
fuse_fd:   resd 1
file_n:    resd 1
kin_n:     resd 1
seq:       resq 1               ; the last commit's number
wfd:       resd 1               ; the image, open for adding to its end
rb_len:    resd 1
cand_n:    resd 1
cand2_n:   resd 1
last_t:    resq 1               ; when this folder last changed
ro:        resb 1               ; 1: nothing may change (a snapshot)
serving:   resb 1
numb:      resb 24
cbuf:      resb 64
cand2:     resb 4096
slots:     resb W_N * WSZ
rbuf:      resb RBSZ
pend_n:    resd 1
node_n:    resd 1
dlen:      resd 1
dcount:    resd 1
seen_i:    resd 1
sumb:      resd 1
found:     resb 1
hdr:       resb 16
low:       resb 256
cand:      resb 4096
shown:     resb MAXF
files:     resb MAXF * FSZ
kin:       resb MAXK * 16
pend:      resb MAXP * PSZ
nodes:     resb MAXN * NSZ
pbuf:      resb CHUNK + 8
chunk:     resb CHUNK
ibuf:      resb IBUF
obuf:      resb 0x20000 + 4096
dbuf:      resb DBUF
heap:      resb HEAPSZ
