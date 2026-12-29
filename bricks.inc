; The bricks, in the order they hear each message. Delete a line to take one out.
BRICK serial, RESTART   ; the console on COM1; started again if it breaks
BRICK screen, RESTART   ; started again if it breaks
BRICK keyboard, RESTART ; the PS/2 keyboard and mouse; started again if it breaks
BRICK usb, RESTART      ; USB keyboards, mice and a stick, through an xHCI controller;
                        ; started again if it breaks
%ifdef DESK
  %define LINUX
%endif
%ifdef BARE
  %define LINUX
%endif
%ifdef LINUX
BRICK timer, RESTART    ; started again if it breaks
BRICK quiet, RESTART    ; cards no brick drives go to sleep; started again if it breaks
BRICK dell, RESTART     ; a Dell laptop's battery and lid; started again if it breaks
BRICK ish, RESTART      ; Intel's sensor hub, greeted so the touch row follows the light;
                        ; started again if it breaks
BRICK touchpad, RESTART ; the touchpad on Intel's I2C bus: its fingers, for scrolling
BRICK gpu, RESTART      ; Intel's graphics chip in the Dell: asleep until /dev/gpu is written;
                        ; started again if it breaks
BRICK vmx, RESTART      ; the CPU's way to run a guest machine (VT-x): asleep, with VT-x off,
                        ; until /dev/vmx is written; started again if it breaks
BRICK wifi, RESTART     ; Intel's BE201 wifi card; started again if it breaks
BRICK disk, RESTART     ; QEMU's virtio disk, for the files programs make; started again if it breaks
BRICK nvme, RESTART | RING3 ; the laptop's own NVMe disk, behind real walls; started again if it breaks
BRICK sound, RESTART    ; an AC97 card, for /dev/dsp; started again if it breaks
BRICK cavs, RESTART     ; Intel's Arrow Lake sound chip; started again if it breaks
BRICK crypt             ; a ciphered files' place: asks for its passphrase, then stands
                        ; between linux and the disk. Not started again: its keys would be gone
BRICK linux             ; make bare / make desk: runs Linux programs in place of shell
BRICK tcpip, RESTART    ; TCP and UDP over either network card, for linux's sockets; started again if it
                        ; breaks: its connections are gone then, and nothing else
BRICK net, RESTART      ; QEMU's virtio network card; after tcpip, which reads its frames;
                        ; started again if it breaks
%else
BRICK shell
%endif
%ifdef TEST
%ifndef LINUX           ; test/run.sh builds these into the plain image only:
BRICK timer             ; it has no timer, and the watchdog counts its ticks
BRICK crash             ; breaks on purpose
BRICK spin              ; and this one hangs on purpose
BRICK hostile, RESTART | RING3  ; and this one attacks the walls from ring 3
%endif
%endif
