"""The rock of the Kettle: beds, joints and weathering as functions of place, so that faces made
apart still belong to one mountain. Shared by rock.py and water.py. Units are studs.
"""
import numpy as np
from scipy.ndimage import distance_transform_edt, gaussian_filter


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


def number(*ids):
    """One number for every set of ids that occurs, from 0."""
    key = np.zeros(len(ids[0]), np.int64)
    for k in ids:
        k = k - k.min()
        key = key * (int(k.max()) + 1) + k
    return np.unique(key, return_inverse=True)[1]


def between(a, step):
    """Every second row of a grid, filled in again along each of its axes."""
    for axis, n in enumerate(step):
        t = np.arange(n) / 2
        i = np.minimum(t.astype(int), a.shape[axis] - 1)
        j = np.minimum(i + 1, a.shape[axis] - 1)
        w = (t - i).astype(np.float32).reshape([-1 if k == axis else 1 for k in range(3)])
        a = np.take(a, i, axis) * (1 - w) + np.take(a, j, axis) * w
    return a


def buttresses(x, B, seed, wide=46.0):
    """How far a face steps back between its buttresses: each has a long side and a short one, and some a gully beside it."""
    t = x + .14 * B + 7 * noise(B / 42, x / 95, seed)
    k, lo, hi = lengths(t, wide, np.zeros(t.shape, np.int64), seed=seed + 1, loose=.9)
    much, at = 3 + 5 * hashed(k, seed=seed + 2), .22 + .2 * hashed(k, seed=seed + 3)
    u = (t - lo) / (hi - lo)
    out = much * np.where(u < at, 1 - u / at, (u - at) / (1 - at))
    return out + 5.5 * (hashed(k, seed=seed + 4) > .45) * np.exp(-((t - lo) / 2.6) ** 2) - 3


class Solid:
    """Rock with the shape it breaks into. Beds and two sets of joints cut the mountain into blocks, large ones into
    small ones; a shape is given, and what is left of the mountain is every block that lies in it, less those that came
    off at its corners. So all its faces are joints and all its ledges beds, whichever side it is seen from.

    s, h, d: the lines of a grid of cubes `step` apart, along the face, up, and into the hill.
    D: how deep the shape lies at every (s, h). bed: height among the beds, at every (s, h).
    large, small: blocks as (along, deep, high). turn: how far the two sets of joints are turned from the face and from
    square to it, in degrees. loose: how readily corners come off. worn: how round its edges are."""

    def __init__(self, s, h, d, D, bed, seed, large=(19, 9, 10), small=(8, 4, 4.2), turn=(20, 11), loose=1.0, worn=1.0, reach=13.0, dive=.06, relief=1.0):
        self.s, self.h, self.d, self.step = s, h, d, step = s, h, d, d[1] - d[0]
        shape = (len(s), len(h), len(d))
        coarse = d[None, None, ::2] > D[::2, ::2, None]
        far = distance_transform_edt(coarse) - distance_transform_edt(~coarse)
        far = between(gaussian_filter(far.astype(np.float32), .9) * 2 * step, shape)
        i, j, k = np.nonzero(np.abs(far) < reach)
        x, y, z = s[i], h[j], d[k]
        rough = .24 * noise(x / 3.3 + z / 2.4, y / 2.8 - z / 3.6, seed + 20) + .45 * noise(x / 9 - z / 11, y / 8 + z / 9, seed + 21)
        B = bed[i, j] + dive * z + 1.6 * noise(x / 37, z / 31 + 7, seed + 22) + .7 * rough
        a, b = np.radians(turn[0]), np.radians(turn[1])
        A = x * np.sin(a) + z * np.cos(a) + 5 * noise(x / 52, (y - z) / 45, seed + 23) + rough
        C = x * np.cos(b) - z * np.sin(b) + .12 * y + 4 * noise(z / 38 + 3, y / 41, seed + 24) + .8 * rough
        none = np.zeros(len(x), np.int64)
        kA, lo, hi = lengths(B, large[2], none, seed=seed, loose=.8)
        thick = .7 + 1.6 * hashed(kA, seed=seed + 16) ** 2  # some beds are massive, some come off in slabs
        kB, bl, bh = shares(B, lo, hi, small[2] * thick, kA, seed=seed + 2)
        C = C + 1.1 * (hashed(kA, kB, seed=seed + 3) - .5) * relief
        pair = kA // 2  # a joint often goes through more than one bed
        jA, lo, hi = lengths(C, large[0] * (.7 + .7 * hashed(pair, seed=seed + 4)), pair, seed=seed + 5)
        jB, cl, ch = shares(C, lo, hi, small[0] * np.sqrt(thick) * (.75 + .6 * hashed(kA, kB, seed=seed + 6)), jA, kA, kB, seed=seed + 7)
        own = lambda n: hashed(jA, jB, kA, kB, seed=seed + n) - .5
        A = A + (1.0 * own(8) + .20 * own(9) * (C - (cl + ch) / 2) + .24 * own(10) * (B - (bl + bh) / 2)) * relief
        iA, lo, hi = lengths(A, large[1], jA, kA, seed=seed + 11)
        iB, al, ah = shares(A, lo, hi, small[1], iA, jA, jB, kA, kB, seed=seed + 12)

        block = number(iA, jA, kA)
        depth = np.bincount(block, far[i, j, k]) / np.bincount(block)
        chance = hashed(iA, jA, kA, seed=seed + 13) - .5
        there = depth[block] + .45 * min(large) * chance > 0
        solid = far > 0
        solid[i, j, k] = there
        # Blocks at a corner have less rock round them: those come off first.
        piece = number(iA, iB, jA, jB, kA, kB)
        open_ = gaussian_filter(solid.astype(np.float32), .7 * min(small) / step)
        held = np.bincount(piece, open_[i, j, k]) / np.bincount(piece)
        there &= held[piece] > .34 + .20 * loose * hashed(iA, iB, jA, jB, kA, kB, seed=seed + 14) ** 2
        solid[i, j, k] = there
        edge = np.minimum(np.minimum(B - bl, bh - B), np.minimum(np.minimum(C - cl, ch - C), np.minimum(A - al, ah - A)))
        part = solid.astype(np.float32)
        part[i, j, k] = np.clip(.5 + np.where(there, edge + .12, -edge) / step, 0, 1)
        self.kind = np.full(shape, .5, np.float32)
        self.kind[i, j, k] = hashed(iA, iB, jA, jB, kA, kB, seed=seed + 15)
        f = gaussian_filter(part, .75) - .5
        # Edges are worn, in some places much and in others hardly.
        wide = gaussian_filter(part, 1.5 / step)
        i, j, k = np.nonzero((wide > .02) & (wide < .7))
        x, y, z = s[i], h[j], d[k]
        f[i, j, k] = np.minimum(f[i, j, k], wide[i, j, k] - (.23 + .17 * noise(x / 13 + z / 17, y / 11 - z / 19, seed + 25) + .07 * noise(x / 3 + z / 4, y / 3 - z / 4, seed + 26)) * worn)
        self.f = f

    def meet(self, near=None, back=None):
        """Cuts it off in front of `near` and fills it up behind `back`, depths at every (s, h)."""
        if near is not None:
            self.f = np.minimum(self.f, np.clip((self.d - near[..., None]) / self.step * .5, -.5, .5).astype(np.float32))
        if back is not None:
            self.f = np.maximum(self.f, np.clip((self.d - back[..., None]) / self.step * .5, -.5, .5).astype(np.float32))

    def front(self):
        """How deep its surface lies, seen from the front, at every (s, h)."""
        on = self.f > 0
        k = np.argmax(on, 2)
        none = ~on.any(2)
        i, j = np.indices(k.shape)
        a, b = self.f[i, j, np.maximum(k - 1, 0)], self.f[i, j, k]
        t = np.where(k > 0, b / np.maximum(b - a, 1e-6), 0)
        return np.where(none, self.d[-1], self.d[k] - np.clip(t, 0, 1) * self.step)
