# ishplay.py HARNESS: play Intel's sensor hub to the ish brick (test/ishplay.asm) and check
# each setting it writes and each message it sends: the link's reset, the bus's start, the
# list of clients and what each is, and the answer to "does the system sleep?". Also a hub
# that never answers, one that resets too often, and a machine with no hub.
import struct, subprocess, sys

PUT, TICK, IRQ, START, GET = 2, 3, 4, 5, 6
PIMR, PISR, FWSTS, COMM, IN, OUT, OMSG, IMSG, RMP2 = 0x08, 0x0C, 0x34, 0x38, 0x48, 0x54, 0x60, 0xE0, 0x368
SLOT = 18
fails = []


def need(c, what):
    if not c:
        fails.append(what)


def cfg(dev=0x77458086, bar64=True, msi64=True, d3=True):
    """The hub's 256 bytes of settings: a power list at 0x40, an MSI list at 0x50."""
    c = bytearray(256)
    struct.pack_into('<II', c, 0, dev, 1 << 20)
    if bar64:
        struct.pack_into('<II', c, 0x10, 0x2ACF0004, 0x5A)
    else:
        struct.pack_into('<I', c, 0x10, 0xFE100000)
    c[0x34] = 0x40
    struct.pack_into('<BBHI', c, 0x40, 1, 0x50, 3, 3 if d3 else 0)
    struct.pack_into('<BBH', c, 0x50, 5, 0, 0x86 if msi64 else 0x06)
    return bytes(c)


def mng(cmd, data=b''):
    return (1 << 31 | cmd << 16 | 3 << 10 | len(data)), data


def bus(data, fw=0):
    return (1 << 31 | 1 << 10 | (4 + len(data))), struct.pack('<I', 1 << 31 | len(data) << 16 | fw) + data


def msg(*dwords):
    return struct.pack('<%dI' % len(dwords), *dwords)


class Hub:
    def __init__(self, c, slot=SLOT, pimr=0x100):
        self.p = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.put(PIMR, msg(pimr))
        self.first = self.do(START, c + bytes([slot]))

    def do(self, kind, body=b''):
        self.p.stdin.write(struct.pack('<BH', kind, len(body)) + body)
        self.p.stdin.flush()
        got = []
        while True:
            t, n = struct.unpack('<BH', self.p.stdout.read(3))
            b = self.p.stdout.read(n)
            if t == 0xFF:
                return got
            got.append((t, b))

    def put(self, off, b):
        self.do(PUT, struct.pack('<H', off) + b)

    def reg(self, off):
        return struct.unpack('<I', self.do(GET, struct.pack('<HH', off, 4))[0][1])[0]

    def tick(self, ms):
        return self.do(TICK, struct.pack('<Q', ms))

    def send(self, m, pisr=1):
        """The hub's message m (doorbell, bytes) waits, and its interrupt comes."""
        self.put(OMSG, m[1] + bytes(128 - len(m[1])))
        self.put(OUT, msg(m[0]))
        self.put(PISR, msg(pisr))
        return self.do(IRQ, msg(16))

    def end(self):
        self.p.stdin.close()
        self.p.wait()


def kinds(got, t):
    return [b for k, b in got if k == t]


RESET, ACK = msg(0x80030C04, 1), None
BEGIN = msg(0x80000408, 0x80040000, 0x01000001)
ENUM = msg(0x80000408, 0x80040000, 4)
QUERY = msg(0x8000040C, 1 << 31 | 8 << 16 | 13, 3, 0)
AWAKE = msg(0x80000414, 1 << 31 | 16 << 16 | 13, 2, 0, 3, 0)
SAID = b'ish: the sensor hub hears that the system is awake\n'


def props(n):
    return msg(0x80000408, 0x80040000, n << 8 | 5)


def clients(*ns):
    m = bytearray(32)
    for n in ns:
        m[n // 8] |= 1 << (n % 8)
    return bus(bytes([0x84, 0, 0, 0]) + bytes(m))


def bring_up(h, t=1000):
    """From START to a running bus with clients 3 and 13: what each step sends."""
    steps = [h.tick(t)]
    steps.append(h.send(mng(4, msg(1))))
    h.put(FWSTS, msg(3))
    steps.append(h.tick(t + 100))
    steps.append(h.tick(t + 300))
    steps.append(h.tick(t + 400))
    steps.append(h.send(bus(bytes([0x81, 1, 0, 1]))))
    steps.append(h.send(mng(2)))
    steps.append(h.send(clients(3, 13)))
    steps.append(h.send(mng(2)))
    steps.append(h.send(bus(bytes([0x85, 3, 0, 0]) + bytes(28))))
    steps.append(h.send(bus(msg(1, 0, 3), fw=13)))
    steps.append(h.send(bus(bytes([0x85, 13, 0, 0]) + bytes(28))))
    return steps


# Arrow Lake's hub, asleep (D3), with a 64-bit BAR and 64-bit MSI
h = Hub(cfg())
w = kinds(h.first, 0xF2)
need(w == [msg(0x44, 0), msg(4, 0x00100006), msg(0x54, 0xFEE00000), msg(0x58, 0), msg(0x5C, 48),
           msg(0x50, 0x00810005)], 'settings at START: %r' % w)
need(kinds(h.first, 0xF5) == [struct.pack('<Q', 0x5A2ACF0000)], 'the registers\' address')
need(kinds(h.first, 0xF1) == [], 'no message before the first TICK')
need(h.reg(COMM) & 0x80 and h.reg(PIMR) == 1 and h.reg(RMP2) == 1, 'host ready, interrupts, RMP2')
s = bring_up(h)
need(kinds(s[0], 0xF1) == [RESET] and kinds(s[0], 0xF4) == [msg(100)], 'the reset, and TICKs wanted')
need(kinds(s[1], 0xF7) == [b''] and kinds(s[1], 0xF1) == [], 'the hub\'s answer is taken')
need(kinds(s[2], 0xF1) == [] and kinds(s[3], 0xF1) == [], 'the bus waits 300 ms')
need(kinds(s[4], 0xF1) == [BEGIN], 'the bus starts: %r' % kinds(s[4], 0xF1))
need(kinds(s[5], 0xF1) == [ENUM], 'the clients are asked for')
need(kinds(s[6], 0xF1) == [QUERY], 'who wants to know whether the system sleeps')
need(kinds(s[7], 0xF1) == [props(3)], 'what client 3 is')
need(kinds(s[8], 0xF1) == [], 'nothing waits')
need(kinds(s[9], 0xF1) == [props(13)], 'what client 13 is')
need(kinds(s[10], 0xF1) == [AWAKE] and kinds(s[10], 0xF3) == [SAID], 'the system is awake')
need(all(kinds(x, 0xF7) == [b''] for x in s[5:]), 'each message of the hub is taken')
need(s[11] == [(0xF7, b'')], 'done after the last client: %r' % s[11])
need(h.tick(5000) == [], 'once up, a TICK does nothing and wants none')
again = h.send(bus(msg(1, 0, 3), fw=13))
need(kinds(again, 0xF1) == [AWAKE] and kinds(again, 0xF3) == [], 'asked again: answered, said once')
h.put(OUT, msg(mng(2)[0]))
h.put(PISR, msg(0))
need(h.do(IRQ, msg(16)) == [] and h.reg(OUT) == mng(2)[0], 'another card\'s interrupt is left alone')
rst = h.send(mng(3, msg(7)))
need(kinds(rst, 0xF1) == [msg(0x80040C04, 7)], 'the hub resets: its number comes back')
need(kinds(h.tick(6000), 0xF4) == [msg(100)], 'and the TICKs start again')
need(kinds(h.tick(6300), 0xF1) == [BEGIN], 'and the bus starts again')
h.end()

# Meteor Lake's hub, awake, with a 32-bit BAR and 32-bit MSI
h = Hub(cfg(0x7E458086, bar64=False, msi64=False, d3=False))
w = kinds(h.first, 0xF2)
need(w == [msg(4, 0x00100006), msg(0x54, 0xFEE00000), msg(0x58, 48), msg(0x50, 0x00010005)],
     'Meteor Lake\'s settings: %r' % w)
need(kinds(h.first, 0xF5) == [struct.pack('<Q', 0xFE100000)], 'a 32-bit address')
s = bring_up(h)
need(kinds(s[10], 0xF1) == [AWAKE], 'Meteor Lake\'s hub hears the system is awake')
h.end()

# a hub that never answers the reset: after 10 s the brick says so, and wants no TICKs
h = Hub(cfg())
need(kinds(h.tick(1000), 0xF1) == [RESET], 'the reset goes')
need(h.tick(10999) == [(0xF4, msg(100))], 'it waits 10 s')
late = h.tick(11000)
need(late == [(0xF3, b'ish: no link with the sensor hub, at step 1 (FWSTS 00000000)\n')], 'late: %r' % late)
need(h.tick(12000) == [] and h.send(mng(4, msg(1))) == [], 'then it does nothing')
h.end()

# a hub that resets again and again: after ten the brick stops
h = Hub(cfg())
bring_up(h)
for i in range(10):
    need(kinds(h.send(mng(3, msg(i))), 0xF1) == [msg(0x80040C04, i)], 'reset %d answered' % i)
last = h.send(mng(3, msg(10)))
need(kinds(last, 0xF3) == [b'ish: no link with the sensor hub, at step 2 (FWSTS 00000003)\n']
     and kinds(last, 0xF1) == [], 'the eleventh: %r' % last)
need(h.tick(20000) == [], 'then it does nothing')
h.end()

# no hub: START touches nothing, and nothing after it does either
h = Hub(cfg(), slot=0xFF)
need(h.first == [], 'no hub: START does nothing: %r' % h.first)
need(h.tick(1000) == [] and h.send(mng(3, msg(1))) == [], 'no hub: nothing after')
h.end()

for f in fails:
    print('FAIL', f, file=sys.stderr)
print('hub right' if not fails else '%d wrong' % len(fails))
