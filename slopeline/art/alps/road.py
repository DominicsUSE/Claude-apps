"""Furniture of the pass road: signs, trusses for the race gates, drains, gabions, snow barriers,
road works, grit bins, cabinets. `road.py [Name ...]` packs; `road.py show Name` draws /tmp/Name.png.
"""
import sys
import numpy as np
import trimesh

from pack import pack, piece
from show import show
from mathutils.geometry import tessellate_polygon  # there once `show` has brought in Blender

RNG = np.random.default_rng(12)
STEEL, RED, WHITE, BLACK, CAST, STONE = (.66, .69, .71), (.62, .2, .16), (.88, .87, .83), (.15, .15, .16), (.62, .61, .57), (.55, .55, .55)


def turning(p):
    x, y = np.asarray(p, float).T
    return np.sum(x * np.roll(y, -1) - np.roll(x, -1) * y)  # above 0: anticlockwise


def soft(p, r, n=3):
    """A convex outline with its corners rounded to radius r."""
    p = np.asarray(p, float)
    p = p if turning(p) > 0 else p[::-1]
    out = []
    for a, b, c in zip(np.roll(p, 1, 0), p, np.roll(p, -1, 0)):
        u, w = (a - b) / np.linalg.norm(a - b), (c - b) / np.linalg.norm(c - b)
        half = np.arccos(np.clip(u @ w, -1, 1)) / 2
        mid = b + (u + w) / np.linalg.norm(u + w) * r / np.sin(half)
        start, end = b + u * r / np.tan(half) - mid, b + w * r / np.tan(half) - mid
        for t in np.linspace(0, 1, n):
            d = start * (1 - t) + end * t
            out.append(mid + d / np.linalg.norm(d) * r)
    return np.array(out)


def inset(p, d):
    """A convex outline drawn in by d."""
    p = np.asarray(p, float)
    p = p if turning(p) > 0 else p[::-1]
    out = []
    for a, b, c in zip(np.roll(p, 1, 0), p, np.roll(p, -1, 0)):
        n0, n1 = np.array([a[1] - b[1], b[0] - a[0]]), np.array([b[1] - c[1], c[0] - b[0]])
        n0, n1 = n0 / max(np.linalg.norm(n0), 1e-9), n1 / max(np.linalg.norm(n1), 1e-9)
        out.append(b + (n0 + n1) * d / (1 + n0 @ n1))
    return np.array(out)


def within(p, frame):
    """The part of an outline that lies inside a convex one."""
    p, frame = [np.asarray(q, float) for q in p], np.asarray(frame, float)
    frame = frame if turning(frame) > 0 else frame[::-1]
    for a, b in zip(frame, np.roll(frame, -1, 0)):
        side = [(b[0] - a[0]) * (q[1] - a[1]) - (b[1] - a[1]) * (q[0] - a[0]) for q in p]
        out = []
        for k in range(len(p)):
            q, r, s, u = p[k], p[(k + 1) % len(p)], side[k], side[(k + 1) % len(p)]
            if s >= 0:
                out.append(q)
            if s * u < 0:
                out.append(q + (r - q) * s / (s - u))
        p = out
        if not p:
            break
    return np.array(p)


class Heap:
    """Solids of one material, each with its own colour, gathered into one piece."""

    def __init__(self, mat):
        self.mat, self.v, self.f, self.n, self.c, self.count = mat, [], [], [], [], 0

    def add(self, v, f, color, n=None, tone=1.0):
        v, f = np.asarray(v, float), np.asarray(f, int)
        if n is None:  # flat faces
            v, tone = v[f.ravel()], np.broadcast_to(np.asarray(tone, float), (len(v),))[f.ravel()]
            f = np.arange(f.size).reshape(-1, 3)
            n = np.repeat(np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), 3, 0)
        color = np.broadcast_to(np.asarray(color, float), (len(v), 3))
        self.v.append(v), self.f.append(f + self.count), self.n.append(n)
        self.c.append(color * np.broadcast_to(np.asarray(tone, float), (len(v),))[:, None])
        self.count += len(v)
        return self

    def box(self, at, size, color, turn=None, tone=1.0, skip=""):
        x = np.array([[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1], [-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]]) / 2
        v = x * size
        sides = dict(f=[[0, 3, 2], [0, 2, 1]], b=[[4, 5, 6], [4, 6, 7]], l=[[0, 4, 7], [0, 7, 3]], r=[[1, 2, 6], [1, 6, 5]], t=[[3, 7, 6], [3, 6, 2]], u=[[0, 1, 5], [0, 5, 4]])
        f = [t for k, s in sides.items() if k not in skip for t in s]
        if turn is not None:
            v = v @ np.asarray(turn).T
        return self.add(v + at, f, color, tone=tone)

    def tube(self, a, b, r, color, sides=6, r2=None, ends=True, tone=1.0):
        a, b = np.asarray(a, float), np.asarray(b, float)
        d = (b - a) / np.linalg.norm(b - a)
        x = np.cross(d, [0, 0, 1] if abs(d[2]) < .9 else [0, 1, 0])
        x /= np.linalg.norm(x)
        y = np.cross(d, x)
        t = np.arange(sides) / sides * 2 * np.pi
        ring = np.cos(t)[:, None] * x + np.sin(t)[:, None] * y
        v = np.r_[a + ring * r, b + ring * (r if r2 is None else r2)]
        k = np.arange(sides)
        n = (k + 1) % sides
        f = np.r_[np.c_[k, n, n + sides], np.c_[k, n + sides, k + sides]]
        self.add(v, f, color, np.r_[ring, ring], tone)
        if ends:
            fan = np.c_[np.zeros(sides - 2, int), k[1:-1], k[2:]]
            self.add(v, np.r_[fan[:, ::-1], fan + sides], color, tone=tone)
        return self

    def flat(self, shape, z, color, back=False, tone=1.0, hole=None):
        """An outline in the xy plane, seen from the front (-Z)."""
        rings = [shape] + ([hole] if hole is not None else [])
        v = np.concatenate([np.asarray(r, float) for r in rings])
        f = np.array(tessellate_polygon([[(x, y, 0) for x, y in r] for r in rings]))
        a = v[f]
        b, c = a[:, 1] - a[:, 0], a[:, 2] - a[:, 0]
        turn = b[:, 0] * c[:, 1] - b[:, 1] * c[:, 0] > 0
        f = np.where((turn != back)[:, None], f[:, ::-1], f)
        return self.add(np.c_[v, np.full(len(v), z)], f, color, tone=tone)

    def plate(self, shape, z0, z1, color, edge=None):
        """An outline with thickness: front at z0, back at z1."""
        self.flat(shape, z0, color).flat(shape, z1, edge or STEEL, back=True, tone=.7)
        p = np.asarray(shape, float)
        p = p[::-1] if turning(p) > 0 else p
        for a, b in zip(p, np.roll(p, -1, 0)):
            self.add([[*a, z0], [*b, z0], [*b, z1], [*a, z1]], [[0, 1, 2], [0, 2, 3]], edge or STEEL, tone=.85)
        return self

    def done(self):
        v, f, n, c = np.concatenate(self.v), np.concatenate(self.f), np.concatenate(self.n), np.concatenate(self.c)
        return piece(v, f, n, np.clip(c, .02, 1.25), "FFFFFF", self.mat)


def rounded(w, h, r=.3, x=0, y=0):
    return soft([(x - w / 2, y - h / 2), (x + w / 2, y - h / 2), (x + w / 2, y + h / 2), (x - w / 2, y + h / 2)], r)


def spin(axis, a):
    c, s = np.cos(a), np.sin(a)
    return np.array({"x": [[1, 0, 0], [0, c, -s], [0, s, c]], "y": [[c, 0, s], [0, 1, 0], [-s, 0, c]], "z": [[c, -s, 0], [s, c, 0], [0, 0, 1]]}[axis])


def dirt(p, low=0, high=3, much=.25, seed=0):
    """Darker towards the ground, and blotched a little."""
    v = p["v"]
    n = np.sin(v[:, 0] * 2.1 + seed) * np.sin(v[:, 1] * 1.7 + seed * 2) * np.sin(v[:, 2] * 2.3 + v[:, 1])
    k = 1 - much * np.clip((high - v[:, 1]) / (high - low), 0, 1) + n * .06
    p["tone"] = np.clip(p["tone"] * (k[:, None] if p["tone"].ndim > 1 else k), .02, 1.25)
    return p


def lump(w, h, d, seed=0, res=6, base=0.0):
    """Snow lying on a thing w by d: flat below, softly heaped."""
    g = np.linspace(-1, 1, res)
    x, z = np.meshgrid(g, np.linspace(-1, 1, 4), indexing="ij")
    r = np.random.default_rng(seed)
    y = h * (1 - np.abs(x) ** 3 * .75) * (1 - np.abs(z) ** 3 * .75) * (1 + r.uniform(-.18, .18, x.shape))
    v = np.c_[(x * w / 2).ravel(), (y + base).ravel(), (z * d / 2).ravel()]
    k = np.arange(res * 4).reshape(res, 4)
    a, b, c, e = k[:-1, :-1].ravel(), k[1:, :-1].ravel(), k[1:, 1:].ravel(), k[:-1, 1:].ravel()
    f = np.r_[np.c_[a, e, c], np.c_[a, c, b]]
    # skirts
    rim = np.r_[k[:, 0], k[-1, 1:], k[-2::-1, -1], k[0, -2:0:-1]]
    low = v[rim] * [1, 0, 1] + [0, base - .06, 0]
    m, q = len(v), len(rim)
    i, j = np.arange(q), (np.arange(q) + 1) % q
    f = np.r_[f, np.c_[rim[i], rim[j], m + j], np.c_[rim[i], m + j, m + i]]
    return np.r_[v, low], f


def snowcap(items, tone=1.0):
    vs, fs, n = [], [], 0
    for (w, h, d, x, y, z, s) in items:
        v, f = lump(w, h, d, s)
        vs.append(v + [x, y, z]), fs.append(f + n)
        n += len(v)
    return piece(np.concatenate(vs), np.concatenate(fs), None, tone, "EEF2F6", "Snow")


def chevron(w, h, thick, way, x=0, y=0):
    """An arrow head pointing to `way` along x, h tall."""
    t = thick
    p = [(-w / 2, h / 2), (-w / 2 + t, h / 2), (w / 2, 0), (-w / 2 + t, -h / 2), (-w / 2, -h / 2), (w / 2 - t, 0)]
    return [(x + a * way, y + b) for a, b in p]


# --------------------------------------------------------------------------- signs
# A sign's front is -Z, towards the rider; +X on the model is then the rider's LEFT.

def legs(h, xs, top, z=.16, r=.12):
    for x in xs:
        h.tube((x, -3, z + r), (x, top, z + r), r, STEEL, 8)
        for y in (top - .7, top - 3.6):
            h.box((x, y, z + r), (r * 2 + .16, .16, r * 2 + .1), (.5, .52, .54))


def bend_sign(way, wide, snow):
    """Red chevrons on white, on two slim posts, for the outside of a bend; the plate's middle is 5.4 up."""
    out = []
    for k in range(2):
        h = Heap("Metal")
        W, H, y = 4.6 * wide + .3, 4.6, 5.4
        body = rounded(W, H, .35, 0, y)
        h.plate(body, 0, .1, WHITE)
        for c in range(wide):
            h.flat(chevron(3.3, 3.9, 1.55, way, (c - (wide - 1) / 2) * 4.6, y), -.02, RED)
        if k == 0:
            legs(h, [-W * .32, W * .32], y + H / 2 - .1)
            for yy in (y + 1.2, y - 1.4):
                h.box((0, yy, .14), (W * .9, .22, .08), (.5, .52, .54))
        else:
            for x in (-W * .32, W * .32):
                h.box((x, 1.4, .2), (.24, 8.6, .24), STEEL)
        level = [dirt(h.done(), 3, 6, .16, way)]
        if snow and k == 0:
            level.append(snowcap([(W - .3, .34, .5, 0, y + H / 2 - .05, .1, 3)]))
        out.append(level)
    return out


def glyph(kind):
    """What a triangle warns of, as polygons in a space about 3 wide, seen by the rider: +x is his right."""
    def line(p, w):
        p = np.asarray(p, float)
        d = np.diff(p, axis=0)
        n = np.c_[-d[:, 1], d[:, 0]] / np.linalg.norm(d, axis=1)[:, None]
        m = np.r_[n[:1], (n[:-1] + n[1:]) / (1 + np.sum(n[:-1] * n[1:], 1))[:, None], n[-1:]] * w / 2
        return np.r_[p + m, (p - m)[::-1]]
    if kind in ("right", "left"):
        s = 1 if kind == "right" else -1
        a = [(-.35, -1.0), (-.35, -.25), (.3, .3), (.3, .75)]
        arrow = [([(-.2, .7), (.8, .7), (.3, 1.45)])]
        return [[(x * s, y) for x, y in g] for g in [line(a, .42), *arrow]]
    if kind == "wind":
        return [line([(-.4, -1), (-.4, -.55), (.35, -.1), (-.35, .4), (-.05, .85)], .38), ([(-.5, .75), (.35, .65), (.1, 1.45)])]
    if kind == "steep":
        return [([(-1.5, -.9), (1.5, -.9), (-1.5, .45)]), line([(-.75, .75), (.85, .02)], .2), ([(.62, -.2), (1.3, -.2), (.95, .42)])]
    if kind == "ice":
        out = []
        for a in (0, np.pi / 3, 2 * np.pi / 3):
            c, s = np.cos(a), np.sin(a)
            out.append(line([(-1.05 * s, -1.05 * c + .05), (1.05 * s, 1.05 * c + .05)], .17))
            for e in (-1, 1):
                for w in (-1, 1):
                    p = np.array([s, c]) * e * .6
                    q = p + (np.array([s, c]) * e + np.array([c, -s]) * w * 1.1) * .27
                    out.append(line([p + [0, .05], q + [0, .05]], .13))
        return out
    if kind == "works":
        head = ([(-.12 + .24 * np.cos(t), .95 + .24 * np.sin(t)) for t in np.linspace(0, 6.28, 9)[:-1]])
        return [head, line([(-.1, .7), (.1, -.05)], .42), line([(.08, 0), (-.3, -.45), (-.28, -1)], .26), line([(.12, 0), (.5, -.5), (.75, -1)], .26),
                line([(-.05, .55), (.5, .15), (.95, -.35)], .18), line([(.35, .45), (1.15, -.72)], .11), ([(.85, -1), (1.65, -1), (1.3, -.55)])]
    if kind == "rocks":
        r = np.random.default_rng(4)
        blobs = [([(x + s * np.cos(t) * r.uniform(.75, 1.1), y + s * np.sin(t) * r.uniform(.75, 1.1)) for t in np.linspace(0, 6.28, 7)[:-1]]) for x, y, s in [(.1, .55, .2), (.5, .1, .24), (.15, -.3, .17), (.75, -.65, .28), (1.2, -.8, .16)]]
        return [([(-1.4, -1), (-1.4, .1), (-.6, 1.1), (-.35, .5), (-.15, -.1), (-.3, -.55), (.1, -1)]), *blobs]
    raise ValueError(kind)


def warning(kind, snow):
    """A European warning triangle, red rim on white, the tip 11 up."""
    out = []
    top, side = 11.0, 6.0
    tall = side * .866
    tri = soft([(-side / 2, top - tall), (side / 2, top - tall), (0, top)], .4)
    mid = top - tall * .64
    for k in range(2):
        h = Heap("Metal")
        h.plate(tri, 0, .1, RED)
        h.flat(soft([(-side / 2 + .95, top - tall + .55), (side / 2 - .95, top - tall + .55), (0, top - 1.1)], .12), -.02, WHITE)
        for g in glyph(kind):
            g = ([(-x * .78, y * .78 + mid - .12) for x, y in g])  # the rider's right is -x
            h.flat(g, -.04, BLACK)
        if k == 0:
            h.tube((0, -3, .24), (0, top - .5, .24), .15, STEEL, 8)
            for y in (top - tall + .5, top - 2):
                h.box((0, y, .14), (1.1, .2, .12), (.5, .52, .54))
        else:
            h.box((0, 3.8, .22), (.3, 13, .24), STEEL)
        level = [dirt(h.done(), 5, 10, .14, len(kind))]
        if snow and k == 0:
            v, f = lump(1.5, .3, .5, 2)
            level.append(piece(v + [0, top - .22, .06], f, None, 1.0, "EEF2F6", "Snow"))
        out.append(level)
    return out


def frame(w, h_, snow):
    """What a name board hangs on: two galvanised posts with braces and a thin rim. The board's
    middle is at the origin, so its parts, which carry the words, need no sums."""
    out = []
    for k in range(2):
        h = Heap("Metal")
        for x in (-w * .34, w * .34):
            if k == 0:
                h.tube((x, -14, .42), (x, h_ / 2 + .3, .42), .2, STEEL, 8)
                h.tube((x, -h_ / 2 - .4, .42), (x, -14, 4.2), .12, STEEL, 6, ends=False)
            else:
                h.box((x, -7 + h_ / 4, .42), (.36, 14 + h_ / 2, .36), STEEL)
        for y in (-h_ * .3, h_ * .3):
            h.box((0, y, .2), (w * .94, .24, .14), (.52, .54, .56))
        for x, y, a, b in ((0, h_ / 2, w + .1, .1), (0, -h_ / 2, w + .1, .1), (w / 2, 0, .1, h_), (-w / 2, 0, .1, h_)):
            h.box((x, y, .06), (a, b, .22), (.7, .72, .74))
        level = [h.done()]
        if snow and k == 0:
            level.append(snowcap([(w - .4, .36, .6, 0, h_ / 2, .1, 5)]))
        out.append(level)
    return out


def stone_(w, h, d, seed, res=3, jag=.06, taper=.9):
    """A hewn block, w by h by d, standing on the ground, its corners worn."""
    b = trimesh.creation.box((2, 2, 2)).subdivide().subdivide() if res > 2 else trimesh.creation.box((2, 2, 2)).subdivide()
    v = np.array(b.vertices)
    r = np.linalg.norm(v, axis=1, keepdims=True)
    v = v * (1 - .1 * np.clip(r - 1.1, 0, 1))
    g = np.random.default_rng(seed)
    k = g.uniform(1, 3, (3, 3))
    v += jag * np.sin(v @ k + seed) + g.uniform(-jag, jag, v.shape) * .5
    v[:, [0, 2]] *= np.where(v[:, 1:2] > 0, 1 - (1 - taper) * v[:, 1:2], 1)
    return (v + [0, 1, 0]) * [w / 2, h / 2, d / 2], np.array(b.faces)


def km_stone(snow):
    """An old granite distance stone, limewashed at the head; the number goes on a plate at y 2.3, z -.62."""
    out = []
    for k in range(2):
        v, f = stone_(1.7, 3.6, 1.15, 5, 3 if k == 0 else 2, .05)
        v[:, 1] -= .3
        white = np.clip((v[:, 1] - 1.35) * 6, 0, 1)[:, None]
        tone = (1 - white) * np.array([.52, .52, .5]) + white * np.array([.84, .83, .78])
        tone = tone * (1 - .3 * np.clip(.8 - v[:, 1], 0, 1))[:, None]
        level = [piece(v, f, None, tone, "FFFFFF", "Granite", soft=False)]
        if snow and k == 0:
            level.append(snowcap([(1.75, .5, 1.25, 0, 3.22, 0, 7)]))
        out.append(level)
    return out


# --------------------------------------------------------------------------- the race
def truss(long, detail):
    """A length of aluminium box truss lying along X, from 0 to `long`, 2 square, its middle on the axis."""
    h = Heap("Metal")
    c = (.74, .75, .77)
    r, a = .13, .87
    for y in (-a, a):
        for z in (-a, a):
            h.tube((0, y, z), (long, y, z), r, c, 6 if detail else 4, ends=False)
    bays = int(round(long / 2.4))
    step = long / bays
    if not detail:
        bays, step = int(round(long / 4.8)), long / int(round(long / 4.8))
    for k in range(bays):
        x0, x1 = k * step, (k + 1) * step
        if k % 2:
            x0, x1 = x1, x0
        for p, q in (((x0, -a, -a), (x1, a, -a)), ((x0, a, a), (x1, -a, a)), ((x0, a, -a), (x1, a, a)), ((x0, -a, a), (x1, -a, -a))):
            h.tube(p, q, .06, (.66, .67, .69), 4 if detail else 3, ends=False)
    if detail:
        for x in (0.08, long - .08):  # end frames, pinned to the next length
            for p, q in (((x, -a, -a), (x, a, -a)), ((x, a, -a), (x, a, a)), ((x, a, a), (x, -a, a)), ((x, -a, a), (x, -a, -a))):
                h.tube(p, q, .09, (.6, .61, .63), 5, ends=False)
            for y in (-a, a):
                for z in (-a, a):
                    h.tube((x - .12, y, z), (x + .12, y, z), .19, (.5, .51, .53), 6)
    return h.done()


def gate_foot():
    """A steel base for a leg of the gate with four concrete weights on it."""
    out = []
    for k in range(2):
        h = Heap("Metal")
        h.box((0, .12, 0), (5.4, .24, 5.4), (.42, .44, .46))
        if k == 0:
            for x in (-1, 1):
                for z in (-1, 1):
                    h.tube((x * 2.4, .2, z * 2.4), (x * .87, 3.2, z * .87), .08, STEEL, 5, ends=False)
        w = Heap("Concrete")
        for x in (-1.75, 1.75):
            for z in (-1.4, 1.4):
                w.box((x, .95, z), (1.5, 1.4, 2.3), CAST, tone=1 - .1 * RNG.random())
                if k == 0:
                    h.box((x, 1.7, z), (.1, .3, .7), (.35, .36, .38))
        out.append([h.done(), dirt(w.done(), 0, 1.5, .3)])
    return out


# --------------------------------------------------------------------------- what the slope needs
def rubble(n, spread, size, seed, res=1):
    """Broken stones as (points, faces) inside a box `spread`."""
    r = np.random.default_rng(seed)
    out = []
    for k in range(n):
        s = trimesh.creation.icosahedron() if res == 1 else trimesh.creation.box((1.5, 1.5, 1.5))
        v = np.array(s.vertices) * r.uniform(.72, 1.12, (len(s.vertices), 1)) * r.uniform(.7, 1.25, 3)
        q = trimesh.transformations.random_rotation_matrix(r.random(3))[:3, :3]
        v = v @ q.T * size * r.uniform(.7, 1.2) + r.uniform(-1, 1, 3) * spread
        out.append((v, np.array(s.faces)))
    return out


def gabion(cells, rows, seed):
    """Wire baskets full of broken stone, `rows` high and stepped back, each cell 6 long, 3 high and deep."""
    out = []
    for k in range(3):
        r = np.random.default_rng(seed)
        s, w = Heap("Slate"), Heap("Metal")
        wire = (.55, .57, .58)
        for row in range(rows):
            for c in range(cells):
                x, y, z = (c - (cells - 1) / 2) * 6, row * 3, row * 1.1 + 1.5
                s.box((x, y + 1.42, z + .1), (5.7, 2.75, 2.75), (.3, .3, .3), skip="ub")
                if k < 2:
                    cols, lines = (8, 4) if k == 0 else (4, 2)
                    for i in range(cols):
                        for j in range(lines):
                            for face in ("front", "top") + (("side",) if c in (0, cells - 1) else ()):
                                if (face == "top" and row < rows - 1 and j > 1) or (face == "side" and i > 3):
                                    continue
                                ball = trimesh.creation.icosahedron()
                                a = np.array(ball.vertices) * r.uniform(.84, 1.1, (12, 1))
                                q = trimesh.transformations.random_rotation_matrix(r.random(3))[:3, :3]
                                px, py = 5.9 / cols, 2.9 / lines
                                a = a @ q.T * [px * .62, py * .62, .42]
                                u, t = -2.95 + (i + .5 + r.uniform(-.2, .2)) * px, .05 + (j + .5 + r.uniform(-.2, .2)) * py
                                if face == "front":
                                    out_, at = [0, 0, -1], [x + u, y + t, z - 1.2]
                                elif face == "top":
                                    a, out_, at = a[:, [0, 2, 1]], [0, 1, 0], [x + u, y + 2.62, z - 1.45 + t]
                                else:
                                    e = -1 if c == 0 else 1
                                    a, out_, at = a[:, [2, 1, 0]], [e, 0, 0], [x + e * 2.62, y + .1 + (j + .5) * py, z - 1.4 + (i + .5) * .72]
                                n = a / np.linalg.norm(a, axis=1, keepdims=True)
                                f = np.array(ball.faces)
                                f = f[n[f].mean(1) @ np.array(out_) > -.05]  # not what looks into the basket
                                shade = r.uniform(.42, .68) * (.72 + .4 * np.clip(n @ np.array(out_), 0, 1))
                                s.add(a + at, f, np.array([1, r.uniform(.96, 1), r.uniform(.9, 1)]), n, shade)
                else:
                    s.box((x, y + 1.5, z), (5.9, 2.95, 2.95), np.array([.52, .52, .5]) * r.uniform(.9, 1.1), skip="ub")
                if k == 0:
                    for e in (-3, 3):
                        for a, b in (((e, 0, -1.5), (e, 3, -1.5)), ((e, 3, -1.5), (e, 3, 1.5))):
                            w.tube(np.array(a) + [x, y, z], np.array(b) + [x, y, z], .05, wire, 3, ends=False)
                    for yy in np.linspace(0, 3, 6):
                        w.tube((x - 3, y + yy, z - 1.55), (x + 3, y + yy, z - 1.55), .022, wire, 3, ends=False)
                    for xx in np.linspace(-3, 3, 11)[1:-1]:
                        w.tube((x + xx, y, z - 1.55), (x + xx, y + 3, z - 1.55), .022, wire, 3, ends=False)
        level = [dirt(s.done(), 0, 4, .22, seed)]
        if k == 0:
            level.append(w.done())
        out.append(level)
    return out


def culvert(seed):
    """Where a gully meets the road: a headwall with wings, the mouth of a pipe, an apron of set stones.
    The front looks at the road; the ground behind it is about 4 up."""
    out = []
    for k in range(3):
        h, s = Heap("Concrete"), Heap("Slate")
        R, y0 = 1.25, 1.75
        hole = ([(R * np.cos(t), y0 + R * np.sin(t)) for t in np.linspace(0, 2 * np.pi, 17 if k == 0 else 9)[:-1]])
        wall = ([(-4, -1.5), (4, -1.5), (4, 4.4), (-4, 4.4)])
        h.flat(wall, 0, CAST, hole=hole)
        h.box((0, 4.55, .5), (8.5, .4, 1.5), CAST, tone=1.08, skip="u")
        h.box((-4, 1.45, .5), (.02, 5.9, 1), CAST, tone=.8, skip="fbrtu"), h.box((4, 1.45, .5), (.02, 5.9, 1), CAST, tone=.8, skip="fbltu")
        for e in (-1, 1):  # wings, turned out and stepping down
            p = np.array([[4 * e, -1.5, 0], [8.2 * e, -1.5, -2.2], [8.2 * e, 1.9, -2.2], [4 * e, 4.4, 0]])
            q = p + [0, 0, .7]
            f = np.array([[0, 1, 2], [0, 2, 3]]) if e < 0 else np.array([[0, 2, 1], [0, 3, 2]])
            h.add(p, f, CAST, tone=.94)
            h.add(np.r_[p[2:], q[2:]], [[0, 1, 3], [0, 3, 2]] if e > 0 else [[0, 3, 1], [0, 2, 3]], CAST, tone=1.1)
            h.add(np.r_[p[1:3], q[1:3]], [[0, 1, 3], [0, 3, 2]] if e < 0 else [[0, 3, 1], [0, 2, 3]], CAST, tone=.75)
        ring = np.array(hole)  # the pipe, dark inside
        n = len(ring)
        v = np.r_[np.c_[ring, np.zeros(n)], np.c_[ring, np.full(n, 3.0)]]
        i, j = np.arange(n), (np.arange(n) + 1) % n
        h.add(v, np.r_[np.c_[i, j, n + j], np.c_[i, n + j, n + i], np.c_[i, n + j, j], np.c_[i, n + i, n + j]], (.2, .2, .2), tone=np.r_[np.ones(n), np.full(n, .3)])
        h.flat(hole, 2.9, (.03, .03, .035))
        if k == 0:  # bars that keep wood out
            m = Heap("CorrodedMetal")
            for x in np.linspace(-1, 1, 6):
                m.tube((x, .5, -.12), (x, 3.0, -.05), .05, (.4, .33, .28), 5, ends=False)
            m.tube((-1.3, 2.4, -.08), (1.3, 2.4, -.08), .06, (.4, .33, .28), 5, ends=False)
        r = np.random.default_rng(seed)
        for _ in range((26, 10, 0)[k]):  # stones set in the bed
            a, d = r.uniform(-1, 1), r.uniform(.4, 4.4)
            v, f = stone_(r.uniform(.8, 1.5), .5, r.uniform(.7, 1.2), r.integers(99), 2, .1)
            v = v @ spin("y", r.uniform(0, 3)).T + [a * (1.6 + d * .7), -.25 - r.uniform(0, .12), -d]
            s.add(v, f, np.array([.5, .5, .49]) * r.uniform(.75, 1.1))
        s.add([[-2, -.05, 0], [2, -.05, 0], [5, -.2, -4.6], [-5, -.2, -4.6]], [[0, 1, 2], [0, 2, 3]], (.33, .32, .3))
        c = h.done()
        v = c["v"]
        run = np.exp(-(v[:, 0] / 1.5) ** 2) * (v[:, 1] < 1.2)  # wet below the mouth
        c["tone"] = c["tone"] * (1 - .5 * run)[:, None]
        level = [dirt(c, -1, 4, .25, seed), s.done()]
        if k == 0:
            level.append(m.done())
        out.append(level)
    return out


def snow_bridge(seed):
    """A steel snow barrier for the slopes above: five sloping beams on raked supports, 18 long,
    7.4 high. The front looks downhill; it stands square to the slope."""
    out = []
    for k in range(3):
        h = Heap("Metal")
        c, d = (.56, .55, .53), (.44, .41, .38)
        lean = .28
        for x in (-6.4, 0, 6.4):
            top = np.array([x, 7.4, 7.4 * lean])
            if k < 2:
                h.box((x, 3.6, 3.6 * lean), (.42, 8, .42), d, spin("x", np.arctan(lean)))
                h.tube((x, 5.2, 5.2 * lean), (x, -.8, -3.9), .2, c, 6 if k == 0 else 3, ends=False)
                if k == 0:
                    h.box((x, -.1, -3.7), (1.5, .5, 1.5), (.5, .5, .48)), h.box((x, -.1, 0), (1.3, .5, 1.3), (.5, .5, .48))
            else:
                h.box((x, 3.6, 3.6 * lean), (.42, 8, .3), d, spin("x", np.arctan(lean)), skip="tu")
        r = np.random.default_rng(seed)
        for j in range(6):
            y = .7 + j * 1.32
            w = 18.4 + r.uniform(-.3, .3)
            z = y * lean + .36
            if k < 2:
                for dy, dz, a, b in ((.3, 0, .1, .44), (0, .16, .62, .1), (-.3, 0, .1, .44)) if k == 0 else ((0, 0, .7, .3),):
                    h.box((0, y + dy, z + dz), (w, a, b), c, spin("x", lean), tone=.9 + .15 * r.random())
            else:
                h.box((0, y, z), (w, .66, .1), c, skip="lrtu")
        p = h.done()
        rust = np.clip(np.sin(p["v"][:, 0] * 1.9 + seed) * np.sin(p["v"][:, 1] * 2.7) - .35, 0, 1)[:, None]
        p["tone"] = p["tone"] * (1 - rust) + rust * np.array([.42, .3, .22])
        level = [p]
        if k < 2:  # snow held behind it, and lying on the beams
            v, f = lump(17.6, 3.2, 5.2, seed, 9)
            v[:, 1] += np.where(v[:, 1] < 0, -1.5, 0)
            level.append(piece(v + [0, 0, 3.6], f, None, 1.0, "EEF2F6", "Snow"))
        out.append(level)
    return out


def grit_bin(snow):
    """A grit bin, as they stand at every steep bend: glass fibre, a hipped lid, a hatch."""
    out = []
    for k in range(2):
        h = Heap("SmoothPlastic")
        c = np.array([.5, .55, .36])
        w, d, a = 4.4, 2.7, .82
        low, high = np.array([[-w / 2 * a, .25, -d / 2 * a], [w / 2 * a, .25, -d / 2 * a], [w / 2 * a, .25, d / 2 * a], [-w / 2 * a, .25, d / 2 * a]]), np.array([[-w / 2, 2.3, -d / 2], [w / 2, 2.3, -d / 2], [w / 2, 2.3, d / 2], [-w / 2, 2.3, d / 2]])
        v = np.r_[low, high]
        for i in range(4):
            j = (i + 1) % 4
            h.add(v[[i, j, j + 4, i + 4]], [[0, 2, 1], [0, 3, 2]], c, tone=[.62, .62, 1, 1])
        rim, top = high * [1.05, 1, 1.07] + [0, .05, 0], np.array([[-w * .33, 3.05, -d * .2], [w * .33, 3.05, -d * .2], [w * .33, 3.05, d * .2], [-w * .33, 3.05, d * .2]])
        v = np.r_[rim - [0, .16, 0], rim, top]
        for i in range(4):
            j = (i + 1) % 4
            h.add(v[[i, j, j + 4, i + 4]], [[0, 2, 1], [0, 3, 2]], c, tone=.8)
            h.add(v[[i + 4, j + 4, j + 8, i + 8]], [[0, 2, 1], [0, 3, 2]], c, tone=1.1)
        h.add(top, [[0, 2, 1], [0, 3, 2]], c, tone=1.16)
        if k == 0:
            for x in (-1.4, 1.4):
                h.box((x, .13, 0), (.6, .28, d * .8), c * .6)
            h.box((0, 1.02, -d / 2 * .9 - .05), (1.5, .95, .16), c * .82, spin("x", -.12))
            h.box((0, 1.42, -d / 2 * .92 - .16), (.7, .12, .16), BLACK)
            for x in (-1.5, 1.5):
                h.box((x, 1.3, -d / 2 * .92 - .02), (.1, 1.7, .06), c * .8, spin("x", -.12))
        level = [dirt(h.done(), 0, 1.6, .35, 3)]
        if k == 0:  # spilt grit
            v, f = lump(3.2, .22, 1.7, 9)
            level.append(piece(v + [.3, 0, -1.9], f, None, .8, "8A857A", "Pebble"))
            if snow:
                level.append(snowcap([(4.4, .75, 2.7, 0, 2.5, 0, 11)]))
        out.append(level)
    return out


def cabinet(kind, snow):
    """kind 0: a road authority's switch cabinet on a plinth, with a vent and a lock. kind 1: an emergency phone."""
    out = []
    for k in range(2):
        h, p = Heap("Metal"), Heap("Concrete")
        if kind == 0:
            p.box((0, .3, 0), (3.6, .9, 1.7), CAST)
            c = np.array([.5, .54, .5])
            h.box((0, 2.55, 0), (3.3, 3.7, 1.4), c, skip="u")
            h.box((0, 4.5, -.04), (3.6, .16, 1.75), c * 1.08)
            if k == 0:
                h.box((0, 2.55, -.71), (.05, 3.5, .03), c * .45)
                for x in (-.9, .9):
                    for j in range(5):
                        h.box((x, 3.55 + j * .14, -.72), (1, .05, .04), c * .55)
                h.box((.22, 2.5, -.75), (.12, .5, .09), BLACK)
                h.box((-.95, 2.3, -.72), (.7, .5, .02), (.8, .68, .24))
            cap = (3.4, .42, 1.6, 0, 4.56, 0, 4)
        else:
            p.box((0, .15, 0), (1.7, .5, 1.5), CAST)
            c = np.array([.76, .4, .16])
            h.tube((0, .3, 0), (0, 3.2, 0), .28, STEEL, 8)
            h.box((0, 4.5, 0), (1.7, 2.8, 1.1), c)
            h.box((0, 6.02, -.05), (1.95, .16, 1.35), c * .85)
            if k == 0:
                h.box((0, 4.3, -.57), (1.2, 1.7, .04), c * .7)
                h.box((0, 4.75, -.6), (.6, .5, .05), BLACK)
                for x in (-.18, 0, .18):
                    h.box((x, 4.05, -.6), (.1, .1, .05), WHITE)
                h.flat(rounded(1.4, .5, .08, 0, 5.55), -.58, WHITE)
            cap = (1.8, .4, 1.25, 0, 6.08, 0, 6)
        level = [dirt(h.done(), 0, 3, .2, kind), dirt(p.done(), 0, 1, .3)]
        if snow and k == 0:
            level.append(snowcap([cap]))
        out.append(level)
    return out


# --------------------------------------------------------------------------- road works
def beacon():
    """The red and white board that guides traffic past the works, in its rubber foot."""
    out = []
    for k in range(2):
        h, r = Heap("SmoothPlastic"), Heap("Rubber")
        r.box((0, .16, 0), (1.5, .34, 2.9), (.18, .18, .19))
        if k == 0:
            r.box((0, .4, 0), (.9, .3, 1.4), (.2, .2, .21))
        body = rounded(1.0, 3.5, .12, 0, 2.35)
        h.plate(body, -.09, .09, WHITE, WHITE)
        for j in range(-1, 4):
            y = .9 + j * 1.02
            stripe = within([(-.5, y), (.5, y + .75), (.5, y + 1.25), (-.5, y + .5)], inset(body, .03))
            if len(stripe):
                h.flat(stripe, -.11, (.66, .22, .16))
                h.flat(stripe, .11, (.66, .22, .16), back=True)
        out.append([dirt(h.done(), .5, 2.5, .22), r.done()])
    return out


def barrier_board(wide):
    """A red and white works barrier on two feet, `wide` long."""
    out = []
    for k in range(2):
        h, r = Heap("SmoothPlastic"), Heap("Rubber")
        for y, t in ((3.0, .95), (1.55, .75)):
            body = ([(-wide / 2, y - t / 2), (wide / 2, y - t / 2), (wide / 2, y + t / 2), (-wide / 2, y + t / 2)])
            h.plate(body, -.08, .08, WHITE, WHITE)
            n = int(wide / 1.7)
            for j in range(n):
                if j % 2 == 0:
                    x = -wide / 2 + j * wide / n
                    h.flat([(x, y - t / 2), (x + wide / n, y - t / 2), (x + wide / n, y + t / 2), (x, y + t / 2)], -.1, (.66, .22, .16))
        for x in (-wide * .4, wide * .4):
            if k == 0:
                h.box((x, 1.9, .16), (.2, 3.4, .14), STEEL)
            r.box((x, .16, .1), (1.1, .34, 2.6), (.18, .18, .19))
        out.append([dirt(h.done(), .3, 2.5, .25), r.done()])
    return out


def gravel(seed):
    """A tipped load of chippings with a shovel left in it, 13 across and 4 high."""
    out = []
    for k in range(3):
        n = (18, 9, 5)[k]
        r = np.random.default_rng(seed)
        t, q = np.meshgrid(np.linspace(0, 2 * np.pi, n + 1)[:-1], np.linspace(0, 1, n // 2 + 1), indexing="ij")
        w = 1 + .16 * np.sin(t * 2 + seed) + .1 * np.sin(t * 3 + 1)
        x, z = np.cos(t) * q * 6.6 * w, np.sin(t) * q * 5 * w
        y = 4.1 * np.clip(1 - q, 0, 1) ** 1.12 + r.uniform(-.1, .1, q.shape) * (q < .98) * (q > 0) - (q > .98) * .5
        v = np.c_[x.ravel(), y.ravel(), z.ravel()]
        m = q.shape[1]
        g = np.arange(n * m).reshape(n, m)
        nx = np.roll(g, -1, 0)
        a, b, c, d = g[:, :-1].ravel(), nx[:, :-1].ravel(), nx[:, 1:].ravel(), g[:, 1:].ravel()
        tone = .82 + r.uniform(-.1, .1, len(v)) + .1 * np.clip(v[:, 1] / 4, 0, 1)
        level = [piece(v, np.r_[np.c_[a, b, c], np.c_[a, c, d]], None, tone, "8F8A80", "Pebble")]
        if k < 2:
            s = Heap("Slate")
            for v, f in rubble((26, 8)[k], np.array([7.4, .1, 5.6]), .32, seed):
                if (np.mean(v, 0)[[0, 2]] / [6, 4.6] @ np.ones(2)) ** 2 > .2 or True:
                    s.add(v + [0, .1, 0], f, np.array([.56, .55, .52]) * r.uniform(.8, 1.1))
            level.append(s.done())
        if k == 0:
            tool = Heap("Wood")
            tool.tube((-1.6, 2.1, -2.2), (-3.0, 5.9, -3.6), .1, (.6, .49, .35), 6)
            tool.box((-1.42, 1.62, -2.0), (.95, 1.2, .08), (.35, .34, .33), spin("x", -.35))
            level.append(tool.done())
        out.append(level)
    return out


def roller():
    """A small tandem roller, parked: two drums, a canopy, a seat. Front along -Z."""
    out = []
    for k in range(3):
        n = (20, 10, 6)[k]
        d, b, g = Heap("Metal"), Heap("SmoothPlastic"), Heap("Rubber")
        paint = np.array([.74, .55, .2])
        for z in (-3.5, 3.5):
            d.tube((-2.1, 1.3, z), (2.1, 1.3, z), 1.3, (.55, .55, .54), n)
            for x in (-2.3, 2.3):
                b.box((x, 1.75, z), (.22, 1.3, 1.0), paint * .8)
            b.box((0, 2.72, z), (4.8, .5, 2.3), paint)
            if k == 0:
                b.box((0, 2.35, z + (1.35 if z > 0 else -1.35)), (4.4, .3, .1), (.2, .2, .2))
        b.box((0, 2.5, 0), (3.6, 1.1, 5), paint * .92)
        b.box((0, 3.5, 2.6), (3.7, 1.6, 2.7), paint)
        if k == 0:
            for j in range(5):
                b.box((0, 3.1 + j * .22, 3.97), (2.6, .08, .04), (.16, .16, .16))
            for x in (-1.87, 1.87):
                b.box((x, 3.5, 2.7), (.04, .9, 1.5), (.2, .2, .2))
        g.box((0, 3.3, .3), (1.7, .4, 1.5), (.16, .16, .17)), g.box((0, 4.2, 1.05), (1.7, 1.7, .4), (.16, .16, .17), spin("x", .12))
        d.tube((0, 2.9, -1.9), (0, 4.4, -1.35), .1, (.2, .2, .2), 6)
        if k == 0:
            t = np.linspace(0, 2 * np.pi, 13)
            for a, c in zip(t[:-1], t[1:]):
                d.tube((.62 * np.cos(a), 4.4 + .62 * np.sin(a) * .35, -1.35 + .62 * np.sin(a)), (.62 * np.cos(c), 4.4 + .62 * np.sin(c) * .35, -1.35 + .62 * np.sin(c)), .06, (.16, .16, .16), 4, ends=False)
        for x in (-1.9, 1.9):
            for z in (-1.7, 2.1):
                d.tube((x, 2.8, z), (x, 7.9, z * .92), .11, (.24, .24, .25), 6 if k == 0 else 3, ends=False)
        b.box((0, 8.0, .2), (4.7, .22, 4.9), paint * 1.02)
        b.box((0, 7.84, .2), (4.3, .14, 4.5), (.25, .25, .25))
        if k == 0:
            for x in (-1.7, 1.7):
                d.tube((x, 3.15, -4.65), (x, 3.15, -4.5), .26, (.8, .8, .74), 8)
            d.tube((1.5, 8.1, 1.7), (1.5, 8.55, 1.7), .2, (.8, .42, .12), 8)
        out.append([dirt(d.done(), 0, 3, .35), dirt(b.done(), 1, 4, .25, 2), g.done()])
    return out


def pole(snow):
    """A telephone pole: a debarked trunk, two cross-arms on iron braces, four insulators, footholds.
    26 tall; wires hang from (-3.4, 25.05, 0), (-1.2, ..), (1.2, ..), (3.4, ..)."""
    out = []
    for k in range(3):
        w, m, g = Heap("Wood"), Heap("Metal"), Heap("SmoothPlastic")
        n = (10, 6, 4)[k]
        wood = np.array([.5, .44, .37])
        ys = np.linspace(-4, 26, (9, 4, 2)[k])
        for a, b in zip(ys[:-1], ys[1:]):
            r0, r1 = .62 - (a + 4) * .0085, .62 - (b + 4) * .0085
            w.tube((np.sin(a) * .02, a, 0), (np.sin(b) * .02, b, 0), r0, wood, n, r2=r1, ends=b > 25, tone=.82 + .16 * RNG.random())
        w.box((0, 24.1, -.45), (7.8, .5, .42), wood * .92)
        if k < 2:
            for e in (-1, 1):
                m.box((e * 1.35, 23.2, -.5), (.12, 2.6, .06), (.4, .4, .4), spin("z", e * .95))
                for x in (1.2, 3.4):
                    m.tube((e * x, 24.3, -.45), (e * x, 24.75, -.45), .06, (.4, .4, .4), 4, ends=False)
                    g.tube((e * x, 24.62, -.45), (e * x, 24.85, -.45), .24, (.8, .8, .76), 8 if k == 0 else 5, r2=.2)
                    g.tube((e * x, 24.85, -.45), (e * x, 25.15, -.45), .15, (.84, .84, .8), 8 if k == 0 else 5, r2=.12)
        if k == 0:
            for j in range(7):
                y = 9 + j * 1.9
                e = 1 if j % 2 else -1
                m.tube((e * .4, y, 0), (e * 1.0, y, 0), .05, (.36, .34, .32), 4)
            m.box((0, 7.2, -.56), (.75, .5, .05), (.82, .72, .3))
        level = [dirt(w.done(), -1, 6, .25, 4)]
        if k < 2:
            level += [m.done(), g.done()]
        if snow and k == 0:
            level.append(snowcap([(7.7, .3, .5, 0, 24.33, -.45, 2), (1.0, .4, 1.0, 0, 26, 0, 3)]))
        out.append(level)
    return out


MODELS = {
    "BendSign": lambda: ([bend_sign(w, n, s) for n in (1, 3) for s in (False, True) for w in (-1, 1)], (130, 900)),
    "WarnSign": lambda: ([warning(k, s) for k in ("right", "left", "wind", "steep", "ice", "works", "rocks") for s in (False, True)], (130, 900)),
    "SignFrame": lambda: ([frame(w, h, s) for w, h in ((12, 4.6), (7, 3.4)) for s in (False, True)], (140, 900)),
    "KmStone": lambda: ([km_stone(False), km_stone(True)], (110, 500)),
    "Truss": lambda: ([[[truss(n, True)], [truss(n, False)]] for n in (9.6, 19.2)], (150, 900)),
    "GateFoot": lambda: ([gate_foot()], (110, 600)),
    "Gabion": lambda: ([gabion(3, 2, 3), gabion(2, 1, 8)], (80, 200, 600)),
    "Culvert": lambda: ([culvert(2), culvert(9)], (110, 260, 700)),
    "SnowBridge": lambda: ([snow_bridge(1), snow_bridge(6)], (160, 420, 1100)),
    "GritBin": lambda: ([grit_bin(False), grit_bin(True)], (110, 420)),
    "Cabinet": lambda: ([cabinet(k, s) for k in (0, 1) for s in (False, True)], (110, 420)),
    "Beacon": lambda: ([beacon()], (110, 420)),
    "WorksBoard": lambda: ([barrier_board(7), barrier_board(4.5)], (110, 420)),
    "GravelHeap": lambda: ([gravel(3)], (90, 240, 600)),
    "Roller": lambda: ([roller()], (90, 240, 700)),
    "LinePole": lambda: ([pole(False), pole(True)], (110, 300, 900)),
}

if __name__ == "__main__":
    args = sys.argv[1:]
    draw = args and args[0] == "show"
    for name in (args[1:] if draw else args) or MODELS:
        variants, reach = MODELS[name]()
        if draw:  # the nearest level of every other variant
            show(variants[::2], f"/tmp/{name}.png", views=(25, 205), levels=[0], size=(320, 300), up=.25, samples=4)
        else:
            pack(name, variants, reach)
