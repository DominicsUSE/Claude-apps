"""The rock of the Kettle: beds, joints and weathering as functions of place, so that faces made
apart still belong to one mountain. Shared by rock.py and water.py. Units are studs.
"""
import numpy as np


def hashed(*ks, seed=0):
    """0 to 1 for whole numbers, the same every time."""
    x = np.uint64(seed * 7919 + 17)
    for k in ks:
        k = np.asarray(k, np.int64).astype(np.uint64)
        x = (x ^ k) * np.uint64(0x9E3779B97F4A7C15)
        x = x ^ (x >> np.uint64(29))
    x = x * np.uint64(0xBF58476D1CE4E5B9)
    return ((x ^ (x >> np.uint64(32))) & np.uint64(0xFFFFFF)).astype(float) / 0xFFFFFF


def noise(x, y, seed=0):
    """Smooth, -1 to 1."""
    x, y = np.broadcast_arrays(np.asarray(x, float), np.asarray(y, float))
    i, j = np.floor(x), np.floor(y)
    u, v = x - i, y - j
    u, v = u * u * u * (u * (u * 6 - 15) + 10), v * v * v * (v * (v * 6 - 15) + 10)
    i, j = i.astype(np.int64), j.astype(np.int64)

    def corner(a, b):
        t = hashed(i + a, j + b, seed=seed) * 2 * np.pi
        return np.cos(t) * (x - i - a) + np.sin(t) * (y - j - b)
    return 1.5 * ((corner(0, 0) * (1 - u) + corner(1, 0) * u) * (1 - v) + (corner(0, 1) * (1 - u) + corner(1, 1) * u) * v)


def fbm(x, y, octaves=4, seed=0, fade=.5):
    out, gain, k = 0, 1, 1
    for o in range(octaves):
        out = out + noise(np.asarray(x) * k + o * 17.3, np.asarray(y) * k - o * 9.1, seed + o) * gain
        gain *= fade
        k *= 2.03
    return out


def smooth(x, a, b):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def lengths(x, wide, *ids, seed=0, loose=.62):
    """Cuts a line into lengths of about `wide`, in its own way for every set of ids.
    Returns the number of the length each x lies in, and where that one begins and ends."""
    off = 9 * hashed(*ids, seed=seed)
    t = x / wide + off
    i = np.floor(t).astype(np.int64)
    line = lambda k: k + loose * (hashed(k, *ids, seed=seed + 1) - .5)
    low, high = line(i), line(i + 1)
    down, up = t < low, t >= high
    i = i - down + up
    low, high = np.where(down, line(i), np.where(up, high, low)), np.where(up, line(i + 1), np.where(down, low, high))
    return i, (low - off) * wide, (high - off) * wide


def shares(x, low, high, wide, *ids, seed=0, loose=.5):
    """Cuts lengths that are there already into parts of about `wide`."""
    long = np.maximum(high - low, 1e-6)
    n = np.maximum(np.round(long / wide), 1).astype(np.int64)
    t = np.clip((x - low) / long, 0, 1 - 1e-9) * n
    i = np.floor(t).astype(np.int64)
    line = lambda k: np.where((k <= 0) | (k >= n), k, k + loose * (hashed(k, *ids, seed=seed) - .5))
    a, b = line(i), line(i + 1)
    down, up = t < a, t >= b
    i = i - down + up
    a, b = np.where(down, line(i), np.where(up, b, a)), np.where(up, line(i + 1), np.where(down, a, b))
    return i, low + a / n * long, low + b / n * long


class Beds:
    """The pile of beds at every height B among them. It is uneven: massive bands, and between them thin bundles that
    weather back. So a wall is a few tall faces, each ending in a lip with a ledge, and over the ledge a low dark step
    under the foot of the next face.

    k: number of the band. low, lip, high: where it begins, where its massive part ends, and where the next one begins."""

    def __init__(self, B, thick, seed, thin=1.0):
        none = np.zeros(B.shape, np.int64)
        self.B, self.seed, self.thick = B, seed, thick
        self.k, self.low, self.high = lengths(B, thick, none, seed=seed, loose=.95)
        self.lip = self.high - self.bundle(self.k, self.high - self.low, thin)

    def bundle(self, k, tall, thin):
        much = hashed(k, seed=self.seed + 11)
        return np.where(much > .3, np.minimum(tall * (.10 + .22 * much), .30 * self.thick), 0) * thin

    def on(self, k, S, wide):
        """How far the ledge over band k has formed at each place: it runs on for a good way, then dies out."""
        a = noise(S / (2.1 * wide), k * 3.7, self.seed + 12) + .5 * hashed(k, seed=self.seed + 13) - .22
        return smooth(a, -.22, .16)


def facets(x, y, seed):
    """Planes that meet at blunt edges, about 1 across: how far each spot lies back from the foremost."""
    i, j, out = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64), np.full(x.shape, -9.0)
    for a in (-1, 0, 1):
        for b in (-1, 0, 1):
            p, q = i + a, j + b
            at = lambda n: hashed(p, q, seed=seed + n)
            u, v = x - p - at(1), y - q - at(2)
            out = np.maximum(out, .55 * at(5) + (at(3) - .5) * 1.1 * u + (at(4) - .5) * .9 * v - .16 * (u * u + v * v))
    return out


def relief(S, y, B, seed, batter=.7, wide=52.0, thick=30.0, joint=17.0, bold=1.0, grain=1.0, thin=1.0, ledge=1.0):
    """How far a cliff stands back from the smooth line it keeps, at places S along it and y up, B among the beds.

    It is built from the large to the small, and each size keeps to the one before: buttresses with gullies between them
    that go through the whole wall; bands across them, whose ledges run on and die out; tall plates between the cracks of
    one band, most of them flush with their neighbours; and pieces broken out only at lips and cracks.

    batter: how far the smooth line leans back for each stud up. wide, thick, joint: buttresses, bands and plates across,
    in studs. bold: how much everything stands out. grain: size of the smallest things. Also returns how light each spot
    is (0 to 1), plate by plate, and how near a crack it is."""
    G, none = grain, np.zeros(S.shape, np.int64)
    away = 5 * noise(y / 58, S / 130, seed) + 1.6 * noise(y / 17, S / 40, seed + 1)
    t = S + .10 * y + away * min(wide / 40, 1)

    # Buttresses: a broad front turned a little to one side, two narrow sides, and a gully on either hand.
    k, lo, hi = lengths(t, wide, none, seed=seed + 2, loose=.8)
    h = lambda i, n: hashed(i, seed=seed + n)
    u, w = t - lo, hi - lo
    sides = [np.minimum(wide * (.05 + .11 * h(k, n) ** 1.5), .32 * w) for n in (3, 4)]
    gully = lambda i: bold * (2.5 + 9 * h(i, 5) ** 1.6)
    front = bold * (6 * (h(k, 6) - .5) + (h(k, 7) - .5) * .30 * (u - w / 2))
    out = front + gully(k) * np.clip(1 - u / sides[0], 0, 1) + gully(k + 1) * np.clip(1 - (w - u) / sides[1], 0, 1)
    for i, d in ((k, u), (k + 1, w - u)):  # some gullies end in a chimney
        out = out + bold * 5 * (h(i, 8) > .5) * np.exp(-(d / (1.1 + .9 * h(i, 9))) ** 4)
    side = np.maximum(1 - u / sides[0], 1 - (w - u) / sides[1]) > 0

    # Bands. Between two lips the rock stands nearly upright, and what it lacks to the smooth line is the ledge.
    bed = Beds(B, thick, seed=61, thin=thin)
    over = B > bed.lip
    first = np.where(over, bed.k, bed.k - 1)  # the lip below, and the one above
    below, tall_ = lengths(bed.low - 1e-6, thick, none, seed=61, loose=.95)[1:]
    foot = np.where(over, bed.lip, tall_ - bed.bundle(bed.k - 1, tall_ - below, thin))
    above, high_ = lengths(bed.high + 1e-6, thick, none, seed=61, loose=.95)[1:]
    head = np.where(over, high_ - bed.bundle(bed.k + 1, high_ - above, thin), bed.lip)
    tall = np.maximum(head - foot, 1)
    v = (B - foot) / tall
    e0, e1 = bed.on(first, S, wide), bed.on(first + 1, S, wide)
    j0, j1 = (e * bold * ledge * thick / 30 * (1.2 + 5 * hashed(i, seed=73) ** 1.4) for e, i in ((e0, first), (e1, first + 1)))
    lean = np.clip(np.minimum(batter - .10, 11.0 * bold * ledge / tall), 0, None) * tall
    out = out + (j0 + lean * e0) * .55 * (1 - v) - (j1 + lean * e1) * .45 * v
    back = bold * (.5 + 2.0 * hashed(bed.k, seed=74)) * smooth(noise(S / (1.3 * wide), bed.k * 2.9, seed + 10), -.45, .1)
    out = out + np.where(over, back, 0)

    # The thin beds of a bundle, each cut into slabs that hardly differ.
    i, bl, bh = shares(B, bed.lip, np.maximum(bed.high, bed.lip + .1), 1.9 * G, bed.k, seed=75)
    m, _, _ = lengths(t, 11 * G, bed.k, i, seed=seed + 12)
    slab = G * (1.0 * (hashed(bed.k, i, seed=76) - .4) + .5 * (hashed(bed.k, i, m, seed=seed + 13) - .5))
    out = out + np.where(over, slab, 0)

    # Plates. Their cracks often go through two bands, and are far apart in one place and close in another.
    pair = (bed.k + (hashed(bed.k, seed=77) > .6)) // 2
    slant = t + (hashed(pair, seed=seed + 14) - .5) * .30 * (B - bed.low)
    p, pl, ph = lengths(slant, joint * (.6 + .9 * hashed(pair, seed=seed + 15)), pair, seed=seed + 16, loose=.92)
    own = lambda n: hashed(p, pair, seed=seed + n)
    x = slant - (pl + ph) / 2
    lot = own(17)
    plate = np.where(lot < .26, .9 + 7 * lot, np.where(lot > .80, -.9 - 5 * (lot - .80), .7 * (own(18) - .5)))
    turned = (own(19) - .5) * .26 * x + (own(20) - .5) * .10 * (B - bed.low - thick / 2)
    # In some the upper part has come away along a parting, and left a niche under the lip.
    at = bed.low + (bed.lip - bed.low) * (.35 + .5 * own(21))
    gone = (own(22) > .70) & (B > at + .25 * x * (own(23) - .5)) & ~over
    near = np.minimum(slant - pl, ph - slant)
    line = np.where(slant - pl < ph - slant, p, p + 1)
    crack = hashed(line, pair, seed=seed + 24)
    calm = np.where(side, .35, 1.0)
    out = out + np.where(over, .3, 1) * calm * bold * (plate + turned + gone * (1.0 + 2.2 * own(25)))
    out = out + bold * (crack > .28) * (.5 + 1.8 * (crack - .28)) * np.exp(-(near / (.5 * G ** .5 + .25)) ** 2)

    # A massive band has its own courses: long seams that open and close again, and hardly a step at any of them.
    c, cl, ch = shares(B, bed.low, bed.lip, 8.5 * G, bed.k, seed=80, loose=.9)
    run = smooth(noise(S / (15 * G) + 5.3 * c, bed.k * 3.1 + 1.7 * c, seed + 38), -.3, .15)
    seam = 1.4 * run * (hashed(c, bed.k, seed=81) > .2) * G ** .5
    out = out + np.where(over, 0, seam * (.8 * np.exp(-((B - cl) / (.42 * G ** .5)) ** 2) + .9 * (hashed(c, bed.k, seed=82) - .5) * smooth(ch - B, 0, .4 * G)))

    # Corners broken off along lips and cracks, and nowhere else: each is one slanting cut.
    q, ql, qh = lengths(t, 7.5 * G, bed.k, seed=seed + 26, loose=.9)
    own = lambda n: hashed(q, bed.k, seed=seed + n)
    cut = G * 4.2 * (own(27) - .45) - (bed.lip - B) * (.45 + .7 * own(28)) - np.abs(t - (ql + qh) / 2) * (.25 + .5 * own(29)) + (t - ql) * .3 * (own(30) - .5)
    out = out + np.where(over, 0, np.clip(cut, 0, 3 * G))
    r, rl, rh = lengths(B, 9 * G, p, seed=seed + 31, loose=.9)
    own = lambda n: hashed(r, line, seed=seed + n)
    cut = G * 3.4 * (own(32) - .5) - near * (.5 + .7 * own(33)) - np.abs(B - (rl + rh) / 2) * (.2 + .3 * own(34))
    out = out + np.where(over, 0, np.clip(cut, 0, 2.5 * G))

    # And the faces themselves are never quite even.
    out = out + .75 * G ** .5 * bold * facets(t / (8.5 * G ** .5), y / (10.5 * G ** .5), seed + 35) + .65 * facets(t / 3.6 + .2 * y, y / 4.4, seed + 39) + .10 * noise(S / 2.3, y / 2.1, seed + 36)
    light = .5 + .30 * (hashed(p, pair, seed=seed + 37) - .5) + .35 * (hashed(bed.k, over * 1, seed=78) - .5) + .5 * np.where(over, hashed(bed.k, i, seed=79) - .5, 0)
    return out, light, near
