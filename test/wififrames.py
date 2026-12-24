# wififrames.py HARNESS: lend the wifi brick frames to send and hand it packets as the
# card gives them (test/wififrames.asm), on a network with keys and on an open one, and
# check each frame it puts on the ring and each frame it passes to the linux brick.
import hashlib, os, struct, subprocess, sys

FRAME, SENT = 17, 19
DEC, MIC, REPLAY, DUP = 1 << 11, 1 << 6, 1 << 7, 1 << 22
mac, bssid, other = bytes([2]) + os.urandom(5), os.urandom(6), bytes([6]) + os.urandom(5)
peer = bytes([2]) + os.urandom(5)
ALL = b'\xff' * 6
LLC = bytes([0xaa, 0xaa, 3, 0, 0, 0])

def rec(kind, b): return struct.pack('<BH', kind, len(b)) + b
def eth(dst, kind, data, src=None): return dst + (src or mac) + struct.pack('>H', kind) + data

def pkt(to, data, kind=0x0800, pn=None, qos=True, pad=False, status=DEC | MIC, mic=8,
        frm=None, src=None, flags2=0, tid=0, llc=LLC, ds=2, sub=0, htc=False, idx=0, own=None, keyid=0, sig=0):
    """A frame from the network as the card hands it over: a descriptor, then the frame."""
    fc0 = 0x08 | (0x80 if qos else 0) | sub
    fc1 = ds | (0x40 if pn is not None else 0) | (0x80 if htc else 0)
    h = bytes([fc0, fc1, 0, 0]) + to + (frm or bssid) + (src or peer) + b'\x10\x00'
    if qos: h += bytes([tid, 0])
    if htc: h += b'\0' * 4
    if pn is not None:
        p = struct.pack('<Q', pn)[:6]
        h += bytes([p[0], p[1], 0, 0x20 | keyid << 6]) + p[2:6]
    if pad: h += b'\0\0'; flags2 |= 0x20
    if own: h += own + struct.pack('>H', 8 + len(data))  # an A-MSDU piece's own to, from, length
    f = h + llc + struct.pack('>H', kind) + data + os.urandom(mic)
    d = bytearray(72)
    d[0:4] = struct.pack('<I', 68 + len(f)); d[4] = 0xC1
    d[8:10] = struct.pack('<H', len(f)); d[10] = (mic // 2) << 4; d[11] = flags2; d[12] = idx
    d[20:24] = struct.pack('<I', status); d[48] = d[49] = sig
    return rec(2, bytes(d) + f)

def txdone(ssn):
    d = bytearray(64); d[4] = 0x1C; d[48] = 1; d[52:54] = struct.pack('<H', ssn)
    return rec(2, bytes(d))

def run(rsn, recs):
    p = subprocess.run([sys.argv[1]], input=mac + bssid + bytes([rsn]) + b''.join(recs), capture_output=True)
    o, out = p.stdout, []
    while o:
        t, n = struct.unpack('<BH', o[:3]); o = o[3:]
        if t == 0xFE: out.append(('tx', o[:32 + n])); o = o[32 + n:]
        elif t == FRAME: out.append(('frame', o[:n])); o = o[n:]
        elif t == 0xFA: out.append(('join', o[:32], o[32:n])); o = o[n:]
        elif t == 0xF9: out.append(('tlc', o[0], o[1:41])); o = o[41:]
        elif t == 0xF7: out.append(('cmd', o[:n])); o = o[n:]
        elif t == 0xF6: out.append(('look',))
        elif t == 0xF5: out.append(('sig', n))
        elif t == 0xF8: out.append(('dtx', o[:n - 4], struct.unpack('<HH', o[n - 4:n]))); o = o[n:]
        elif t == 0xFB: out.append(('pmk', o[0], o[1], o[2:34])); o = o[34:]
        else: out.append((t, n, o[:8])); o = o[8:]
    return out

fails = []
def need(c, what):
    if not c: fails.append(what)

# a network that goes silent: the firmware says how many beacons it missed. At 19 in a row
# with 4 since anything was heard the brick stops, so a frame out is dropped, not sent
def missed(row, since):
    d = bytearray(28); d[4] = 0xF6; d[5] = 3; d[12:16] = struct.pack('<I', since); d[16:20] = struct.pack('<I', row)
    return rec(2, bytes(d))
ping = rec(1, eth(bssid, 0x0800, b'x' * 40))
for row, since, sent in ((18, 18, 1), (25, 2, 1), (19, 4, 0), (40, 40, 0)):
    r = [e for e in run(0, [missed(row, since), ping]) if e[0] == 'tx']
    need(len(r) == sent, 'after %d beacons missed in a row, %d since a frame, the brick %s' %
         (row, since, 'goes on' if sent else 'stops'))

# the network asks to send many frames in one go (ADDBA): the firmware is told, as Linux
# tells it, and the network gets a yes for at most 64 frames; a kind of traffic from 8 up
# gets no answer
def addba(tid, token=7, frames=256, ssn=0x12):
    f = bytes([0xD0, 0, 0, 0]) + mac + bssid + bssid + b'\x30\x00' + bytes([3, 0, token])
    f += struct.pack('<HHH', 1 | 2 | tid << 2 | frames << 6, 0, ssn << 4)
    d = bytearray(72); d[0:4] = struct.pack('<I', 68 + len(f)); d[4] = 0xC1; d[8:10] = struct.pack('<H', len(f))
    return rec(2, bytes(d) + f)
r = [e for e in run(1, [addba(9), addba(0)])[1:] if e[0] in ('cmd', 'tx')]
need([e[0] for e in r] == ['cmd', 'tx'], 'asked for bursts: one command and one answer, none for kind of traffic 9 (%r)' % [e[0] for e in r])
if len(r) == 2:
    c, f = r[0][1], r[1][1][32:]
    need(c[:2] == bytes([0x16, 5]) and c[4:6] == b'\x10\x00', 'bursts in: RX_BAID_ALLOCATION_CONFIG_CMD, 16 bytes')
    need(c[8:24] == struct.pack('<IIIHH', 0, 1, 0, 0x12, 64), 'bursts in: add, station 0, kind 0, from frame 0x12, 64 frames (%s)' % c[8:24].hex())
    need(f[:2] == bytes([0xD0, 0]) and f[4:10] == bssid and f[10:16] == mac, 'bursts in: the answer is an action frame to the network')
    need(f[24:] == bytes([3, 1, 7, 0, 0]) + struct.pack('<HH', 1 | 2 | 64 << 6, 0), 'bursts in: yes, to its talk 7, 64 frames (%s)' % f[24:].hex())

def txcheck(e, n, dst, kind, data, rsn):
    if e[0] != 'tx': need(False, 'frame %d went on the ring' % n); return
    b = e[1]; f = b[32:]
    need(b[0] == 0x1C and b[2] == n and b[3] == 3, 'TX command head %d' % n)
    need(struct.unpack('<HH', b[4:8]) == (len(f), 1 if rsn else 3), 'TX length and flags %d' % n)
    need(struct.unpack('<I', b[20:24])[0] == 0x4104, 'TX rate %d' % n)
    need(f[:2] == bytes([8, 0x41 if rsn else 1]) and f[4:10] == bssid and f[10:16] == mac and f[16:22] == dst, 'head %d' % n)
    f = f[24:]      # no packet number here: the firmware puts it in
    need(f[:8] == LLC + struct.pack('>H', kind) and f[8:] == data, 'LLC and data %d' % n)

big, small = os.urandom(1500), os.urandom(28)
for rsn in (1, 0):
    r = run(rsn, [rec(1, eth(ALL, 0x0806, small)), rec(1, eth(peer, 0x0800, big)),
                  rec(1, eth(peer, 0x0800, big + b'x')), rec(1, b'short'),
                  txdone(1), txdone(2), rec(4, bytes([27])), rec(1, eth(peer, 0x0800, small))])
    need(r[0] == (SENT, 64, mac + b'\0\0'), 'on the network: SENT with the address')
    txcheck(r[1], 0, ALL, 0x0806, small, rsn)
    txcheck(r[2], 1, peer, 0x0800, big, rsn)
    need([e[:2] for e in r[3:]] == [(SENT, 1)] * 5, 'too long, too short, two sent, one off the network: SENT 1 each (%r)' % (r[3:],))

# an empty WIRE: a tcpip brick that was started again asks what there is. One frame is on
# the ring, so the brick takes 63, and it says the address while it is on the network
for off, n, a in ((0, 63, mac + b'\0\0'), (1, 64, bytes(8))):
    r = run(1, ([rec(4, bytes([27]))] if off else [rec(1, eth(ALL, 0x0806, small))]) + [rec(1, b'')])
    need(r[-1] == (SENT, n, a), 'an empty WIRE, %s the network: SENT %d (%r)' % ('off' if off else 'on', n, r[-1]))

u = lambda **k: pkt(mac, small, **k)
cases = [  # on a network with keys: the packet, and whether it passes
    (u(pn=5), 1), (u(pn=5), 0), (u(pn=4), 1), (u(pn=4), 0), (u(pn=6, pad=True), 1), (u(pn=7, qos=False), 1),
    (u(pn=3, tid=5), 1), (u(pn=3, tid=5), 0), (u(pn=9, tid=9), 0),
    (u(pn=20, status=MIC), 0), (u(pn=21, status=DEC), 0), (u(pn=22, status=DEC | MIC | REPLAY), 0),
    (u(pn=23, status=DEC | MIC | DUP), 0), (u(), 0), (u(pn=24, frm=other), 0),
    (u(pn=25, flags2=0x40), 1), (u(pn=25, flags2=0x40, idx=1), 1), (u(pn=25, flags2=0x40), 0),
    (u(pn=25, idx=1), 0), (u(pn=26, flags2=0x40, own=mac + other), 1),
    (u(pn=27, own=mac + other), 0), (u(pn=26, ds=1), 0), (u(pn=27, sub=0x40), 0),
    (u(pn=28, llc=bytes([0xaa, 0xaa, 3, 0, 0, 1])), 0), (u(pn=29, htc=True), 1), (u(pn=200), 1), (u(pn=137), 1), (u(pn=136), 0), (u(pn=137), 0),
    (pkt(ALL, small, pn=2, kind=0x0806), 1), (pkt(ALL, small, pn=2, kind=0x0806), 0),
    (pkt(ALL, small, pn=3, src=mac), 0), (pkt(other, small, pn=30), 0),
    # a frame to all under another group key than the one in use is dropped, and does not
    # move the count; a key message stays in the brick
    (pkt(ALL, small, pn=900, kind=0x0806, keyid=1), 0), (pkt(ALL, small, pn=4, kind=0x0806), 1),
    (u(pn=240, kind=0x888E), 0),
    (pkt(mac, big, pn=231), 1), (pkt(mac, big + b'x', pn=232), 0), (pkt(mac, b'', pn=233), 1),
]
r = run(1, [c[0] for c in cases])[1:]
want = [c for c in cases if c[1]]
need(len(r) == len(want), 'with keys %d frames pass, not %d' % (len(want), len(r)))
exp = [eth(mac, 0x0800, small, peer)] * 7 + [eth(mac, 0x0800, small, other)] + [eth(mac, 0x0800, small, peer)] * 3 + [eth(ALL, 0x0806, small, peer)] * 2 + [eth(mac, 0x0800, big, peer), eth(mac, 0x0800, b'', peer)]
for i, e in enumerate(r):
    need(i < len(exp) and e == ('frame', exp[i]), 'frame in %d is as on a cable' % i)
r = run(0, [u(), u(pn=1), u(qos=False, pad=True)])[1:]
need(r == [('frame', eth(mac, 0x0800, small, peer))] * 2, 'open network: plain frames pass, ciphered ones do not')

# a burst: the card puts several packets in one buffer, each on a 64-byte step, then its
# end mark; what lies after the mark is left from an earlier use and must not pass
one = lambda d: pkt(mac, d, qos=False)[3:]
step = lambda b: b + b'\0' * (-len(b) % 64)
a3 = [os.urandom(40), os.urandom(700), os.urandom(9)]
buf = b''.join(step(one(d)) for d in a3) + struct.pack('<I', 0x55550000) + b'\0' * 60 + step(one(small))
r = run(0, [rec(8, buf)])[1:]
need(r == [('frame', eth(mac, 0x0800, d, peer)) for d in a3], 'three packets in one buffer all pass, and none after the end mark (%d did)' % len(r))

# a long burst: the card filled 1000 buffers before one look. wf_eth keeps 1024 frames
# apart, so a look lends 900 at most that the linux brick has not read. A second look
# with nothing read lends none (a TICK or the card's interrupt can come in between);
# once the linux brick has read them, the next look lends the rest.
r = run(0, [rec(11, struct.pack('<H', 1000) + one(small)), rec(13, b''), rec(12, b'')])[1:]
ix = [i for i, x in enumerate(r) if x == ('look',)]
need(ix == [900, 901, 1002] and r.count(('frame', eth(mac, 0x0800, small, peer))) == 1000,
     'a burst of 1000 buffers: 900 frames lent, none more until they are read, then the other 100 (looks at %s)' % ix)

# the join: which of two networks with one name is picked, how wide the channel is made,
# and what the frame that asks to join says this card can do
def beacon(ch, sig, ies=b'', name=b'Open'):
    b = os.urandom(6)
    f = bytes([0x80, 0, 0, 0]) + ALL + b + b + bytes(10) + struct.pack('<HH', 100, 1) + bytes([0, len(name)]) + name
    f += bytes([1, 8, 0x8c, 0x12, 0x98, 0x24, 0xb0, 0x48, 0x60, 0x6c, 3, 1, ch]) + ies
    d = bytearray(72); d[0:4] = struct.pack('<I', 68 + len(f)); d[4] = 0xC1
    d[8:10] = struct.pack('<H', len(f)); d[48] = d[49] = sig; d[50] = ch
    return rec(2, bytes(d) + f)
HT, VHT = bytes([45, 26]) + bytes(26), bytes([191, 12]) + bytes(12)
WMM = bytes([221, 4, 0, 0x10, 0x18, 2, 221, 24, 0, 0x50, 0xf2, 2, 1, 1]) + bytes(18)
htop = lambda ch, sec: bytes([61, 22, ch, sec]) + bytes(20)
vhtop = lambda c: bytes([192, 5, 1, c, 0, 0, 0])
def join(aps, n=1, cfg=b'name=Open\n'):
    r = run(0, [rec(5, cfg), rec(4, bytes([15]))] + aps + [rec(9, b'')] * n)
    j = [e for e in r if e[0] == 'join'][-1]
    ies, f = {}, j[2][28:]
    while len(f) >= 2: ies[f[0]] = f[2:2 + f[1]]; f = f[2 + f[1]:]
    return struct.unpack('<IIBBB', j[1][4:15]), ies
fast = HT + htop(100, 1) + VHT + vhtop(106) + WMM
phy, ies = join([beacon(6, 50, HT + WMM), beacon(100, 60, fast)])
need(phy == (2, 100, 0, 2, 1), '5 GHz is picked when it is under 15 dB weaker, 80 MHz wide (%r)' % (phy,))
need(ies.get(45, b'')[:3] == bytes([0xEF, 0x19, 0x17]) and len(ies[45]) == 26, 'the join frame has HT for 40 MHz')
need(ies.get(191) == bytes([0xB2, 1, 0x80, 3, 0xFA, 0xFF, 0, 0, 0xFA, 0xFF, 0, 0]), 'and VHT')
need(ies.get(221) == bytes([0, 0x50, 0xF2, 2, 0, 1, 0]), 'and WMM')
phy, ies = join([beacon(6, 40, HT + WMM), beacon(100, 60, fast)])
need(phy == (2, 6, 1, 0, 0), '2.4 GHz is picked when it is 15 dB stronger, 20 MHz wide (%r)' % (phy,))
need(ies.get(45, b'')[:2] == bytes([0xAD, 0x09]) and 191 not in ies and 221 in ies, 'there the join frame has HT for 20 MHz and no VHT')
phy, ies = join([beacon(112, 60, HT + htop(112, 3) + VHT + vhtop(106) + WMM)])
need(phy == (2, 112, 0, 2, 5), 'the top 20 MHz of an 80 MHz channel (%r)' % (phy,))
phy, ies = join([beacon(36, 60, HT + htop(36, 1) + WMM)])
need(phy == (2, 36, 0, 1, 0) and 45 in ies and 191 not in ies, 'a 40 MHz network with no VHT (%r)' % (phy,))
phy, ies = join([beacon(100, 60, HT + htop(100, 1) + VHT + vhtop(106))])
need(phy == (2, 100, 0, 0, 0) and not {45, 191, 221} & set(ies), 'no WMM: the plain way (%r)' % (phy,))
phy, ies = join([beacon(100, 60, fast)], 2)
need(phy == (2, 100, 0, 0, 0) and not {45, 191, 221} & set(ies), 'a join anew after a fast one that never got on is plain (%r)' % (phy,))

# on a network with the fast modes: what the firmware is told the network can take, and
# data frames on a ring of their own, with a QoS head and no rate named
def ring(q, w):
    d = bytearray(24); d[4:6] = b'\x17\x05'; d[8:10] = struct.pack('<H', q); d[12:14] = struct.pack('<H', w)
    return rec(2, bytes(d))
def dtxdone(q, ssn, status=1):
    d = bytearray(64); d[4] = 0x1C; d[44:46] = struct.pack('<H', q); d[48] = status; d[52:54] = struct.pack('<H', ssn)
    return rec(2, bytes(d))
def onfast(ies, ch=100, sig=60, more=()):
    return run(0, [rec(5, b'name=Open\n'), rec(4, bytes([15])), beacon(ch, sig, ies), rec(9, b''), rec(10, b'')] + list(more))
HTC = lambda cap, m1, m2: bytes([45, 26]) + struct.pack('<HBBB', cap, 0x17, m1, m2) + bytes(21)
VHTC = lambda cap, mcs: bytes([191, 12]) + struct.pack('<IH', cap, mcs) + bytes(6)
ap = HTC(0x09EF, 255, 255) + htop(100, 1) + VHTC(0x000001B2, 0xFFFA) + vhtop(106) + WMM
wire = rec(1, eth(peer, 0x0800, small))
r = onfast(ap, more=[wire, ring(3, 0), wire, wire, dtxdone(3, 1), rec(4, bytes([27]))])
tlc = [e for e in r if e[0] == 'tlc']
want = bytes.fromhex('00000000020203070300f00fff0300000000000000000000ff0300000000000000000000be2c0000')
need(len(tlc) == 1 and tlc[0][2] == want, 'the rates command for an 80 MHz VHT network is Linux\'s (%s)' % (tlc and tlc[0][2].hex()))
kinds = [e[0] for e in r if e[0] in ('tx', 'dtx')]
need(kinds == ['tx', 'dtx', 'dtx'], 'data goes the old way until the ring is there, then on it (%r)' % kinds)
d = [e for e in r if e[0] == 'dtx']
if len(d) == 2:
    b, f = d[1][1], d[1][1][32:]
    need(b[0] == 0x1C and b[2] == 1 and b[3] == 3, 'data ring: the TX command names ring 3, entry 1')
    need(struct.unpack('<HHI', b[4:12]) == (34 + len(small), 0, 0x2D00) and b[20:24] == bytes(4), 'data ring: no flags, no rate, a 26-byte head and a fill')
    need(f[:2] == bytes([0x88, 1]) and f[16:22] == peer and f[24:28] == bytes(4), 'data ring: a QoS head, kind of traffic 0, then the fill')
    need(f[28:36] == LLC + struct.pack('>H', 0x0800) and f[36:] == small, 'data ring: LLC and data')
    need(d[1][2] == (20, 12 + 36 + len(small)), 'data ring: the two pieces cover head, fill and data (%r)' % (d[1][2],))
need(sum(1 for e in r if e[0] == SENT and e[1] == 1) == 1, 'data ring: one answer gives one frame back')
# frames the firmware sent in one go come back in one report: ring and place reached
def ba(q, upto, n=1):
    d = bytearray(40 + 8 * n); d[0:4] = struct.pack('<I', 36 + 8 * n); d[4] = 0xC5; d[36:38] = struct.pack('<H', n)
    d[40:44] = struct.pack('<HH', q, upto)
    return rec(2, bytes(d))
short = bytearray(ba(3, 3)); short[3:7] = struct.pack('<I', 20)
r = onfast(ap, more=[ring(3, 0), wire, wire, wire, ba(5, 3), bytes(short), ba(3, 2), ba(3, 3), ba(3, 3)])
got = [e[1] for e in r if e[0] == SENT and e[1] < 64]
need(got == [2, 1], 'a report for ring 3 up to place 2, then 3, gives 2 frames back, then 1; another ring and a cut list give none (%r)' % got)
r = onfast(HTC(0x002C, 255, 0) + WMM, ch=6, sig=40)
tlc = [e for e in r if e[0] == 'tlc']
want = bytes.fromhex('00000000000103010000ff0fff0000000000000000000000000000000000000000000000ff0e0000')
need(len(tlc) == 1 and tlc[0][2] == want, 'the rates command for a 20 MHz HT network on 2.4 GHz (%s)' % (tlc and tlc[0][2].hex()))
for aps in ([beacon(100, 40, fast), beacon(6, 80, HT + WMM, b'Home')], [beacon(6, 80, HT + WMM, b'Home'), beacon(100, 40, fast)]):
    phy, ies = join(aps, 1, b'name=Home\nname=Open\n')
    need(phy[1] == 6, 'the network /etc/wifi names first is picked, though the second is far stronger (%r)' % (phy,))
r = onfast(HT + htop(100, 1) + VHT + vhtop(106))
need([e[2] for e in r if e[0] == 'tlc'] == [bytes(40)], 'a plain network gets no rates command')

# the network's signal rides on each SENT, for /dev/wifi: that of the last frame heard
# from the network
r = run(0, [pkt(mac, small, sig=47), rec(1, eth(peer, 0x0800, small)), txdone(1)])
need([e[1] for e in r if e[0] == 'sig'] == [47], 'SENT carries the signal of the last frame from the network (%r)' % (r,))

# /etc/wifi with several networks: which names it knows, and the PMK of the one picked
cfg = b'name=Alpha\npassword=alphapass1\nname=Open net\nname=Beta\r\npassword=betapassword\r\n\nname=Short\npassword=1234567\nname=Alph\n'
names = [(b'Alpha', 1), (b'Alph', 1), (b'Alp', 0), (b'Beta', 1), (b'Open net', 1), (b'Gamma', 0), (b'A' * 33, 0),
         (b'', 0), (b'Alpha\npassword', 0), (b'Short', 1)]
r = run(1, [rec(5, cfg)] + [rec(6, n) for n, _ in names])[1:]
need([e[:2] for e in r] == [(0xFD, k) for _, k in names], 'the names /etc/wifi knows (%r)' % ([e[1] for e in r],))
for name, pw in ((b'Alpha', b'alphapass1'), (b'Beta', b'betapassword'), (b'Open net', None), (b'Short', None), (b'Alph', None)):
    r = run(1, [rec(5, cfg), rec(7, name)])[1:]
    ok = len(r) == 1 and r[0][0] == 'pmk' and r[0][2] == 0 and r[0][1] == (1 if pw else 0)
    if ok and pw: ok = r[0][3] == hashlib.pbkdf2_hmac('sha1', pw, name, 4096, 32)
    need(ok, 'the PMK for %s, and the file wiped' % name.decode())

# started while Brix OS runs (swapped in, or after it broke), the brick asks for /etc/wifi at
# the next TICK; at boot it waits, since the linux brick says it on its own
for late in (0, 1):
    r = [e for e in run(1, [rec(14, bytes([late]))])[1:] if e[0] == SENT]
    need(len(r) == late, 'started %s: %d asks for /etc/wifi' % ('later' if late else 'at boot', len(r)))
for f in fails: print('wrong:', f)
print('frames right' if not fails else '%d wrong' % len(fails))
