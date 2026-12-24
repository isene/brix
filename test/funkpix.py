# funkpix.py FUNKEYS: run funkeys in a terminal that says it is kitty (TERM=xterm-kitty),
# on a PATH with no ImageMagick, as in glass on Brix OS, and check that the cards' pictures
# go out as kitty pictures, not as half blocks.
import os, pty, select, shutil, struct, sys, tempfile, termios, fcntl, time

home = tempfile.mkdtemp()
pid, fd = pty.fork()
if pid == 0:
    os.execve(sys.argv[1], [sys.argv[1]], {"TERM": "xterm-kitty", "PATH": "/nonexistent", "HOME": home})
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 160, 1600, 1000))
out, end = b"", time.time() + 4
while time.time() < end and b"\x1b_G" not in out:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            out += os.read(fd, 65536)
        except OSError:
            break
os.kill(pid, 9)
os.waitpid(pid, 0)
shutil.rmtree(home, ignore_errors=True)
blocks = out.count("▀".encode()) + out.count("▄".encode())
print("pictures right" if b"\x1b_G" in out and not blocks else "kitty %d, half blocks %d" % (out.count(b"\x1b_G"), blocks))
