"""Hair that coils: loose curls and the afro.

Loose curls are locks, each a bundle as wide as a finger that winds round a line about as closely as it
is wide. They lie in rows from the nape to the crown, every row over the roots of the one below, and
between them one sees shade: a plain dark layer close to the head. An afro has coils too small to model:
a shell with soft swellings carries its shape, and over that runs the map of small coils.
"""
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import cKDTree
from hair import CORE, LINE, hairline, polar, scalp, smooth, spline
import make as mk
from heads import step
from styles import CAP_GAP, FITS
from tress import DEEP, GRAIN, Fit, Style, Volume, lock


def _edge(p):
    """Behind, hats come a little lower than the line they share, most of all the bucket hat's brim."""
    return FITS["hat"].rim(p) + .055 * step(np.abs(polar(p)[0]), 100, 130)


# A cap worn backwards has its opening over the forehead: hair has to be seen in it
_FRONT = lambda p: np.linalg.norm((p - [0, 5.97, -.6]) / [.27, .12, .2], axis=1)
HAT = Fit(rim=_edge, room=lambda p: .02 + .003 * np.clip(2.2 - 2 * _FRONT(p), 0, 1), bare=FITS["hat"].bare, keep=.13)


def fronted(under):
    """The fit under a hat, with the hair that is seen in a cap worn backwards."""
    return HAT if under is FITS["hat"] else under


# ------------------------------------------------------------------ the shell


def _way(phi, el):
    a, e = np.radians(phi), np.radians(el)
    return np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], -1)


def _angles(d):
    return np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(np.clip(d[:, 1], -1, 1)))


def unit(q):
    return q / np.maximum(np.linalg.norm(q, axis=1, keepdims=True), 1e-9)


def _ball(fine):
    import trimesh
    m = trimesh.creation.icosphere(subdivisions=fine)
    return np.array(m.vertices), np.array(m.faces)


def charted(v, f, n, tone, tile, seed=1):
    """Lays the map of small coils over a surface, `tile` studs to a repeat, on flat pieces that face
    a dozen ways. Coils lie in every direction, so where two pieces meet there is no more of a break
    than between one coil and the next."""
    rng = np.random.default_rng(seed)
    axes = _ball(0)[0] @ np.linalg.qr(rng.normal(size=(3, 3)))[0].T
    own = (unit(n[f].mean(1)) @ axes.T).argmax(1)
    ids, inv = np.unique(np.stack([f.ravel(), np.repeat(own, 3)], 1), axis=0, return_inverse=True)
    a = unit(np.cross(axes, [.31, .2, .93]))
    b = np.cross(axes, a)
    turn, off = rng.uniform(0, 6.28, len(axes)), rng.uniform(0, 1, (len(axes), 2))
    a, b = a * np.cos(turn)[:, None] + b * np.sin(turn)[:, None], b * np.cos(turn)[:, None] - a * np.sin(turn)[:, None]
    q, w = v[ids[:, 0]] - CORE, ids[:, 1]
    uv = np.c_[(q * a[w]).sum(1), (q * b[w]).sum(1)] / tile + off[w]
    return v[ids[:, 0]], inv.reshape(-1, 3), n[ids[:, 0]], tone[ids[:, 0]], uv


class Shell:
    """A closed surface round the head with soft swellings of two sizes, thin at the hairline and
    running on under the skin there. place(d) says where it is for directions seen from the skull."""

    tile, seed = .42, 5
    swell = ((.14, .016), (.075, .009))  # how far apart, how high
    roll, tall, soft = .012, .10, .6  # slow unevenness; full height of the swellings; how much of them the light sees
    crease, gone, others = .30, None, ()

    def place(self, d):
        raise NotImplementedError

    def _all(self):
        d, f = _ball(6)
        v, h, there = self.place(d)
        f = f[there[f].any(1)]
        if self.gone:
            f = f[~self.gone(v[f].mean(1))]
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        v, h, f = v[ids], h[ids], inv.reshape(-1, 3)
        out = mk.normals(v, f)
        thick = np.clip(h / self.tall, 0, 1)
        rng = np.random.default_rng(self.seed)
        lump = rng.normal(size=(6, 3)) * 5
        up, low = self.roll * np.sin(v @ lump.T + rng.uniform(0, 6.28, 6)).sum(1) / 2, np.zeros(len(v))
        for apart, high in self.swell:
            at = [rng.integers(len(v))]
            far = np.linalg.norm(v - v[at[0]], axis=1)
            while far.max() > apart * .75:
                k = int((far * rng.uniform(.6, 1, len(far))).argmax())
                at.append(k)
                far = np.minimum(far, np.linalg.norm(v - v[k], axis=1))
            near, _ = cKDTree(v[at]).query(v, k=2)
            x = 2 * near[:, 0] / np.maximum(near.sum(1), 1e-9)  # nought in the middle of one, 1 half way to the next
            up += high * (.6 - x ** 2.2)
            low = np.maximum(low, x ** 4 * high / self.swell[0][1])
        v = v + out * (up * thick)[:, None]
        n = unit(mk.normals(v, f) * self.soft + out * (1 - self.soft))
        return v, f, n, 1 - self.crease * low * thick

    def mesh(self, near=None, far=None, under=None):
        v, f, n, tone = self._all()
        out = []
        for many in (near, far):
            if not many:
                out.append(None)
                continue
            a, b = mk.fewer(v, f, many)
            m, t = mk.onto(v, f, a, n, tone[:, None])
            m = unit(m)
            sky = mk.shade(a, m, [(a, b), (scalp().v, scalp().f), *self.others], rays=30, reach=.30, deep=.40, lift=.012)
            out.append(charted(a, b, m, t[:, 0] * sky * 1.12, self.tile, self.seed))
        return out


class Thatch(Shell):
    """The shell that follows a Volume, as low as a hat asks for."""

    def __init__(self, vol, roof=None, **kw):
        self.vol, self.roof = vol, roof
        self.__dict__.update(kw)

    def place(self, d):
        phi, el = _angles(d)
        ph, e = np.arange(-180, 181, 3), np.arange(-90, 91, 3)
        skin = np.array([[scalp().at(x, y) for y in e] for x in ph])
        q = np.stack([map_coordinates(skin[..., k], [(phi + 180) / 3, (el + 90) / 3], order=1, mode="nearest") for k in range(3)], 1)
        n = scalp().near_gap(q)[1]
        h = self.vol(phi, el)
        for _ in range(4 if self.roof else 0):  # the further out, the further from the edge of the hat
            h = np.where(h > .004, np.minimum(h, np.maximum(self.roof(q + n * np.maximum(h, 0)[:, None]) * .85, .004)), h)
        return q + n * h[:, None], np.maximum(h, 0), h > DEEP * .75


# ------------------------------------------------------------------ Curls


def wander(rng, u, much, turns=1.6):
    """Slow drift about 1 along a curl."""
    a, b = rng.uniform(.6, 1.2, 2) * turns
    p, q = rng.uniform(0, 6.28, 2)
    return 1 + much * (.65 * np.sin(6.28 * a * u + p) + .35 * np.sin(6.28 * 2.3 * b * u + q))


def bundle(h, rng):
    """The mesh of one lock from coil(). The strands of a curl do not run along it like the grain of wood: they
    cross it this way and that, draw together and part again."""
    n, m, curl, fork = len(h["C"]), h["sides"], h["curl"], h["fork"]
    # Rings follow the winding, and the way the line itself goes where it winds little
    a = np.linspace(h["turn"][0], h["turn"][-1], max(int(np.ceil((h["turn"][-1] - h["turn"][0]) * h["rings"])), 4) + 1)
    end = a[-1] - (a[-1] - a[-2]) * (.55 if fork else .30)
    a = np.r_[a[:-1 - fork], end]
    at = np.interp(a, h["turn"], np.arange(n))
    get = lambda x: np.stack([np.interp(at, np.arange(n), x[:, k]) for k in range(3)], 1) if x.ndim == 2 else np.interp(at, np.arange(n), x)[:, None]
    p, t, e, w, b = (get(h[k]) for k in ("p", "t", "e", "w", "b"))
    t = unit(t)
    e = unit(e - (e * t).sum(1, keepdims=True) * t)
    s = np.cross(t, e)
    ph = (np.arange(m + 1) + (m - 1) * curl + .25 * (m % 2)) / m * 2 * np.pi  # a curl begins on the side that lies below
    c, d = np.cos(ph)[None, :, None], np.sin(ph)[None, :, None]
    v = (p[:, None] + s[:, None] * c * w[:, None] + e[:, None] * d * b[:, None]).reshape(-1, 3)
    nn = unit((s[:, None] * c / w[:, None] + e[:, None] * d / b[:, None]).reshape(-1, 3))
    rows, wide = len(a), m + 1
    i, j = np.meshgrid(np.arange(rows - 1), np.arange(m), indexing="ij")
    q = (i * wide + j).ravel()
    q0, q1, q2, q3 = q, q + 1, q + wide + 1, q + wide
    one = np.linalg.norm(v[q0] - v[q2], axis=1) < np.linalg.norm(v[q1] - v[q3], axis=1)  # split along the shorter way over, or a twist shows as a crease
    f = np.r_[np.c_[q0, q1, np.where(one, q2, q3)], np.c_[np.where(one, q0, q1), q2, q3]]
    # Closed at both ends: the root lies in the hair, the tip is drawn out
    if not curl:
        tip, root, last = rows * wide, rows * wide + 1, (rows - 1) * wide
        k = np.arange(m)
        f = np.r_[f, np.c_[last + k, last + k + 1, np.full(m, tip)], np.c_[k + 1, k, np.full(m, root)]]
        v = np.r_[v, [p[-1] + t[-1] * w[-1] * 1.2, p[0] - t[0] * w[0] * .4]]
        nn = np.r_[nn, [t[-1], -t[0]]]
        cr = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
        if (cr * nn[f].mean(1)).sum() < 0:
            f = f[:, ::-1]
        along = np.interp(at / (n - 1), [0, .2, .6, 1], h.get("ramp", (.55, .82, 1.0, 1.10)))
        around = .86 + .20 * np.sin(ph) + np.r_[g := rng.normal(size=m) * .10, g[:1]]  # lighter and darker strands side by side
        tone = np.r_[np.outer(along, around).ravel(), 1.08, .5] * h["tone"]
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))] / GRAIN[1] + rng.uniform()
        o = rng.uniform()
        uv = np.stack(np.broadcast_arrays(o + np.arange(wide)[None] / m, run[:, None]), -1).reshape(-1, 2)
        return v, f, nn, tone, np.r_[uv, [[o + .5, run[-1] + .03], [o + .5, run[0] - .01]]]
    root, last = rows * wide, (rows - 1) * wide
    k = np.arange(m)
    f = np.r_[f, np.c_[k + 1, k, np.full(m, root)]]
    more, way, mid = [p[0] - t[0] * w[0] * .4], [-t[0]], [.5]
    if fork:
        side, on = rng.choice([-1, 1]), unit(t[-1:] + h["t"][-1:])[0]
        for x, g, aside in ((side, rng.uniform(1.5, 2.1), .25), (-side, rng.uniform(.7, 1.2), .75)):
            more.append(p[-1] + (on * g + s[-1] * x * aside) * w[-1])
            way.append(unit((s[-1] * x + e[-1])[None])[0]), mid.append(.5 - x * .2)
        l, r = (root + 1, root + 2) if side > 0 else (root + 2, root + 1)  # the point on the side of s, and the other one
        f = np.r_[f, last + np.array([[0, 1, 0], [1, 2, 0], [2, 0, 0]]) * [1, 1, 0] + [0, 0, l - last], last + np.array([[2, 3, 0], [3, 4, 0], [4, 2, 0]]) * [1, 1, 0] + [0, 0, r - last]]
    else:
        more.append(p[-1] + t[-1] * w[-1] * 1.2), way.append(t[-1]), mid.append(.5)
        f = np.r_[f, np.c_[last + k, last + k + 1, np.full(m, root + 1)]]
    v, nn = np.r_[v, more], np.r_[nn, way]
    cr = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    if (cr * nn[f].mean(1)).sum() < 0:
        f = f[:, ::-1]
    run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))]
    slow = lambda apart, many=1: np.sin(run[:, None] * 2 * np.pi / rng.uniform(*apart, many) + rng.uniform(0, 6.28, many))
    along = np.interp(at / (n - 1), [0, .2, .6, 1], h.get("ramp", (.55, .82, 1.0, 1.10)))[:, None]
    around = .86 + .20 * np.sin(ph) + (lambda g: np.c_[g, g[:, :1]])(slow((.22, .6), m) * .09)  # lighter and darker strands side by side, never the same ones for long
    tone = np.r_[(along * around).ravel(), .5, np.full(len(more) - 1, 1.02)] * h["tone"]
    dense = 2.0 + .45 * slow((.3, .5))
    x = rng.uniform() + .10 * slow((.28, .45)) + (np.arange(wide)[None] / m - .5) * dense
    y = np.broadcast_to(run[:, None] / GRAIN[1] + rng.uniform(), x.shape)
    far = [(x[0].mean(), y[0, 0] - .01)] + [(x[-1].mean() + (g - .5) * dense[-1, 0], y[-1, 0] + .05) for g in mid[1:]]
    return v, f, nn, tone, np.r_[np.stack([x, y], -1).reshape(-1, 2), far]


class Mop:
    """Loose curls as they are meshed: a plain dark layer close to the head, hardly seen, and over it separate
    locks, each a bundle that winds round a line about as closely as it is wide, so there is no way to look
    through it. The normals are those of the smooth bundle, along it and across. What nobody can see is left
    out. chains: the ways down it that swing, side by side from one cheek round the back to the other; no part
    of it hangs from another, so there is no seam. Takes the place of a Style."""

    def __init__(self, locks, under, afar, chains=(), gone=None, others=(), reach=.26, deep=.20):
        self.locks, self.under, self.afar, self.gone, self.others, self.reach, self.deep = locks, under, afar, gone, list(others), reach, deep
        if len(chains):
            self.chains = [np.array(c) for c in chains]
        # Which way the hair lies at a place, for the single hairs along the edge
        self.L, self.tree = dict(t=np.concatenate([unit(np.gradient(h["C"], axis=0)) for h in locks])), cKDTree(np.concatenate([h["C"] for h in locks]))

    def mesh(self, near=None, far=None, under=None):
        rng = np.random.default_rng(3)
        bits = [self.under] + [bundle(h, rng) for h in self.locks]
        base = np.r_[0, np.cumsum([len(b[0]) for b in bits])]
        v, n, tone, uv = (np.concatenate([b[k] for b in bits]) for k in (0, 2, 3, 4))
        f = np.concatenate([b[1] + o for b, o in zip(bits, base)])
        solids = [(v, f), (scalp().v, scalp().f), *self.others]
        plain = np.arange(len(f)) < len(self.under[1])
        keep = plain | seen(v, f, solids)
        if self.gone:
            keep &= plain | ~self.gone(v[f].mean(1))
        f = f[keep]
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        v, n, tone, uv, f = v[ids], n[ids], tone[ids], uv[ids], inv.reshape(-1, 3)
        sky = mk.shade(v, n, solids, rays=30, reach=self.reach, deep=self.deep, lift=.010)
        low = ids < len(self.under[0])  # dark, but never a black hole
        return [(v, f, n, tone * np.where(low, np.maximum(sky, .62), sky), uv), self.afar(far)]

    def grip(self, v):
        """What moves each point: at most four bones, and how much of each, summing to 255. Bone 0 is the head."""
        n, N = len(self.chains[0]) - 1, len(self.chains)
        round_ = np.array([polar(c[1:2])[0][0] % 360 for c in self.chains])
        c = np.interp(polar(v)[0] % 360, round_, np.arange(N))
        i = np.minimum(c.astype(int), N - 2)
        t = c - i
        high = np.mean([c[:, 1] for c in self.chains], 0)
        along = np.interp(-v[:, 1], -high, np.arange(n + 1) + 1.0)
        mid = np.clip(along - .5, 1, n)
        j = np.minimum(mid.astype(int), n - 1)
        x = mid - j
        soft = lambda x: x * x * (3 - 2 * x)
        t, x, free = soft(t), soft(x), soft(np.clip((along - 1) / .8, 0, 1)) * np.clip(scalp().near_gap(v)[0] / .06, 0, 1)
        w, r = np.zeros((len(v), 1 + N * n)), np.arange(len(v))
        w[:, 0] = 1 - free
        for a, wa in ((i, 1 - t), (i + 1, t)):
            for b, wb in ((j, 1 - x), (j + 1, x)):
                w[r, 1 + a * n + b - 1] += free * wa * wb
        order = np.argsort(-w, 1)[:, :4]
        top = np.take_along_axis(w, order, 1)
        top[top < .02] = 0
        top = np.round(top / top.sum(1, keepdims=True) * 255).astype(np.int64)
        top[:, 0] += 255 - top.sum(1)
        return np.where(top > 0, order, order[:, :1]), top


def seen(v, f, solids, rays=90, far=1.6, least=3):
    """Which triangles anybody can see: from a few places on each one looks out into the open. What lies
    against the head or inside another lock is left out."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    vs, fs, base = [], [], 0
    for a, b in solids:
        vs += a.tolist()
        fs += (np.asarray(b) + base).tolist()
        base += len(a)
    tree = BVHTree.FromPolygons(vs, fs)
    k = np.arange(rays) + .5  # evenly over the sphere
    y, a = 1 - 2 * k / rays, np.pi * (1 + 5 ** .5) * k
    ways = np.stack([np.cos(a) * np.sqrt(1 - y * y), y, np.sin(a) * np.sqrt(1 - y * y)], 1)
    ways = ways[ways[:, 1] > -.75]  # nobody looks from under the feet
    p = v[f]
    n = unit(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]))
    out = np.zeros(len(f), int)
    for w in np.array([[1, 1, 1], [3, .5, .5], [.5, 3, .5], [.5, .5, 3]]) / [[3], [4], [4], [4]]:
        q = (p * w[None, :, None]).sum(1) + n * .0015
        for i in np.flatnonzero(out < least):
            at = Vector(q[i])
            for d in ways[ways @ n[i] > .08]:
                out[i] += tree.ray_cast(at, Vector(d), far)[0] is None
                if out[i] >= least:
                    break
    return out >= least


def coil(line, r, rng, pitch=3.5, amp=(.3, .85, 1, 1, 1, .95, .8), full=None, wide=.70, thick=.54, wind=.55, flat=.85, lean=.7, phase=None, hand=None, tone=1.0, sides=4, rings=10, roof=None, curl=False):
    """One lock. line: what it winds round; r: how far it reaches from there, all other sizes are shares of it;
    pitch: studs a turn; amp, full: how much it winds and how full it is from root to tip; roof(p): how high it may be there;
    curl: one of a curly head, see bundle()."""
    n, fork = 200, curl and sides == 4 and roof is None  # it ends in two points of unlike length; the short ones under a hat in one
    full = full or ((.35, .80, 1, 1, .96, .88, .72, .42) if fork else (.35, .80, 1, 1, .95, .84, .64, .32))
    C = spline(line, n)
    u = np.linspace(0, 1, n)
    long = np.linalg.norm(np.diff(C, axis=0), axis=1).sum()
    d, y = scalp().near_gap(C)
    away = unit(C * [1, 0, 1] + [0, 0, .12])
    k = step(np.maximum(d - .2, (5.45 - C[:, 1]) * .8), 0, .14)[:, None]
    y = smooth(y * (1 - k) + away * k, 40)
    t = unit(np.gradient(C, axis=0))
    y = unit(y - (y * t).sum(1, keepdims=True) * t)
    x = np.cross(t, y)
    ramp = lambda row: np.interp(u, np.linspace(0, 1, len(row)), row)
    low = np.ones(n) if roof is None else np.clip(smooth(roof(C), 6) * .46 / r, .10, 1)  # pressed flat where it comes out from under something
    broad = .85 + .15 * low
    k = ramp(full)
    p = r * pitch * wander(rng, u, .18) * np.interp(u, [0, .8, 1], [1.1, 1, .85])
    turn = np.r_[0, np.cumsum(long / (n - 1) / p[1:])] * (hand or rng.choice([-1, 1])) + (rng.uniform() if phase is None else phase)
    th = turn[:, None] * 2 * np.pi
    R = (r * wind * ramp(amp) * wander(rng, u, .15))[:, None]
    e = y * np.cos(th) * flat * low[:, None] + x * np.sin(th) * broad[:, None]
    P = C + e * R
    turn = np.abs(turn - turn[0])
    lean = lean * 2 * np.pi * (turn - turn[0])[:, None]  # how far the bundle itself turns over as it winds
    face = y * (1.02 - low[:, None] + np.cos(lean)) + (x * np.sin(lean) + e * .35) * low[:, None]
    return dict(C=C, y=y, p=P, t=unit(np.gradient(P, axis=0)), e=unit(face), w=r * wide * k * broad, b=r * thick * k * low, turn=turn, sides=sides, curl=curl, fork=fork, rings=rings, r=r, tone=tone * rng.uniform(.90, 1.10))


def lie(top, brow, back, low, nape, over, ear, temple):
    """The points of a Volume, by where they are on the head."""
    sides = [(90, 50), (-90, 50)], [(90, 15), (-90, 15)], [(62, 0), (-62, 0)]
    return [(0, 90, top), (0, 60, top), (0, 38, brow), (180, 60, back), (180, 20, back), (180, -20, low), (180, -42, nape)] + [(*q, x) for g, x in zip(sides, (over, ear, temple)) for q in g]


# Curls this long fall over the ears: from the temple the hair runs on below them to the nape
OVER_EARS = np.array([*LINE[LINE[:, 0] < 60], (62, -25), (65, -40), (70, -47), (82, -49), (100, -48), (118, -46), (150, -47), (180, -47)], float)
DROP = .0094  # studs a degree, below the widest part of the head: there hair hangs, it does not follow the neck


def drape(phi, v, up):
    """A place in the hair. phi: round the head; v: elevation over the skull, and below nought how far down it
    hangs; up: how far out from the skin, or from the widest part of the head."""
    if v >= 0:
        p = scalp().at(phi, v)
        n = scalp().near_gap(p[None])[1][0]
        side = np.array([n[0], 0, n[2]]) / max(np.hypot(n[0], n[2]), 1e-6)
        return p + unit((n * min(v / 14, 1) + side * (1 - min(v / 14, 1)))[None])[0] * up
    p = scalp().at(phi, 0)
    a = np.radians(phi)
    side = np.array([np.sin(a), 0, -np.cos(a)])
    q = p + side * (up - .05 * (v / 50) ** 2) + [0, v * DROP, 0]
    g, n = scalp().near_gap(q[None])
    return q + n[0] * max(.03 - g[0], 0)


def apart(rows, r, near=.95, rounds=40, most=.09):
    """Moves locks round the head, off one another, until they lie evenly: what one leaves bare its neighbours
    take. rows: for each the places of drape() it goes through."""
    M = 9
    X = np.array([[np.interp(np.linspace(0, 1, M), np.linspace(0, 1, len(q)), c) for c in np.array(q, float).T] for q in rows]).transpose(0, 2, 1)
    r = np.repeat(np.asarray(r)[:, None], M, 1).ravel()
    who = np.repeat(np.arange(len(rows)), M)
    v, up = X[..., 1].ravel(), X[..., 2].ravel()
    wide = (.40 + up) * np.cos(np.radians(np.clip(v, 0, 82)))
    i, j = np.nonzero((np.abs(v[:, None] - v[None]) * DROP < .10) & (np.abs(up[:, None] - up[None]) < .085) & (who[:, None] != who[None]))
    free = np.tile(np.r_[.4, .7, np.ones(M - 2)], len(rows))
    was, phi = X[..., 0].ravel(), X[..., 0].ravel().copy()
    for _ in range(rounds):
        d = np.radians((phi[i] - phi[j] + 180) % 360 - 180) * wide[i]
        far = np.hypot(d, (v[i] - v[j]) * DROP)
        push = np.maximum((r[i] + r[j]) * near - far, 0) * np.sign(d + 1e-9) * .12
        x = (phi + np.degrees(np.bincount(i, push, len(phi)) / wide) * free).reshape(-1, M)
        x[:, 1:-1] = (x[:, :-2] + 2 * x[:, 1:-1] + x[:, 2:]) / 4
        limit = np.degrees(most / wide)
        phi = was + np.clip(x.ravel() - was, -limit, limit)
    X[..., 0] = phi.reshape(-1, M)
    return X


def combed(want, rng, roof=None):
    """The locks for a list of (places, how wide, whether a thinner one leaves it on the way, options)."""
    out = []

    def press(line):
        for _ in range(3 if roof else 0):
            g, n = scalp().near_gap(line)
            line = line - n * np.maximum(g - roof(line) * .5, 0)[:, None]
        return line
    for line, (_, r, pal, kw) in zip(apart([w[0] for w in want], [w[1] for w in want]), want):
        line = press(spline([drape(*q) for q in line], 40))
        out.append(coil(line, r, rng, roof=roof, curl=True, **kw))
        if pal:
            side = np.cross(line[-1] - line[20], out[-1]["y"][-1])
            off = np.linspace(0, 1, 26)[:, None] ** 1.5 * side / np.linalg.norm(side) * rng.choice([-1, 1]) * r * rng.uniform(.5, 1.0)
            line = press(line[14:] + off + (line[-1] - line[-6]) * (np.linspace(0, 1, 26)[:, None] ** 3) * rng.uniform(-.3, 1.0))
            out.append(coil(line, r * .85, rng, wide=.36, thick=.26, wind=.62, full=(.3, 1, 1, .9, .3), sides=3, rings=9, roof=roof, curl=True))
    return out


def filled(drawn, rng, many, size, where, up, reach=(20, 24), roof=None):
    """Adds locks where the layer below them would show, the widest gap first. where: (phi, el) to look at; up: how high they lie."""
    at = unit(np.array([drape(a, e, up * .6) for a, e in where]) - CORE) * .6
    drawn = list(drawn)
    for _ in range(many):
        body = unit(np.concatenate([h["p"] for h in drawn]) - CORE) * .6
        thick = np.concatenate([h["w"] for h in drawn])
        d, i = cKDTree(body).query(at, k=6)
        k = (d - thick[i]).min(1).argmax()
        a, e = where[k]
        t = np.linspace(0, 1, 5)
        lean = np.sign(a) * np.interp(abs(a), [0, 30, 80, 120], [14, 12, 4, 0]) + rng.uniform(-6, 6)
        top = max(e + reach[0], sum(reach) - 50 + rng.uniform(-4, 4))
        line = np.c_[a + lean * (t - .45), top - sum(reach) * t, up * np.array([.35, .85, 1, 1, .9])]
        drawn += combed([(line, size * rng.choice([.85, 1.0, 1.1]), False, {})], rng, roof)
    return drawn


def layer(vol, many, roof=None, gone=None):
    """The dark layer below the locks, with strands that run down it."""
    v, f, n, tone, _ = Thatch(vol, roof, swell=(), gone=gone).mesh(many)[0]
    phi, el, _ = polar(v)
    return v, f, n, tone * np.interp(el, [20, 48], [.44, .27]), np.c_[phi / 24, el / 100]  # darker on top, where the light falls on it


def fused(vol, drawn, under=None, gone=None):
    """From afar the locks and what they lie on are one."""
    def level(many):
        body = [lock(h["p"][::9], h["w"][::9] * 2.1, h["b"][::9] * 2, taper=(1, 1), up=h["e"][::9], rib=0, bed=.5, tone=h["tone"], root=.6) for h in drawn]
        a, b, n, tone, uv = Style(vol, body, fill=.013, knit=.012, size=.018).mesh(many, many)[1]
        phi, el, _ = polar(a)
        rise = scalp().near_gap(a)[0] - np.maximum(vol(phi, el), 0)
        tone = tone * np.interp(rise, (-.01, .04, .10), (.55, .85, 1.05))
        if gone:
            b = b[~gone(a[b].mean(1))]
        return a, b, n, tone, uv
    return level


def swings(highs, up=.13):
    """Chains round the head from one cheek to the other: where the links begin, from the top down."""
    return [[drape(a, (y - CORE[1]) / DROP, up if a in (75, 285) else up + .02) for y in highs] for a in range(75, 286, 30)]


def curls():
    """Chin length and full: locks in rows from the nape up to the crown, each row lying over the roots of the one
    below, and in front from a parting a little off the middle to both sides and over the forehead."""
    rng = np.random.default_rng(7)
    line = OVER_EARS + np.c_[4 * step(OVER_EARS[:, 0], 30, 50) * step(OVER_EARS[:, 1], -20, 5), 4 * step(-OVER_EARS[:, 0], -50, -30)]  # the dark layer begins a little behind the locks at the brow
    vol = Volume(lie(.08, .06, .085, .08, .05, .08, .085, .045), line=line, soft=.12, wave=1.2, seed=3)
    want = []
    size = lambda: .084 * rng.choice([.76, .90, 1.0, 1.1, 1.2])
    t = np.array([0, .22, .5, .78, 1])
    for row, (v0, count, front, v1, up0, up1) in enumerate(((-14, 14, 74, -50, .02, .08), (10, 18, 62, -43, .025, .125), (32, 19, 50, -19, .03, .150), (52, 16, 38, 6, .03, .145), (70, 11, 22, 30, .04, .14), (87, 7, 0, 50, .05, .12))):
        for k in range(count):
            phi = 180 + (k + .5 + rng.uniform(-.22, .22) - count / 2) / count * 2 * (180 - front)
            phi = (phi + 180) % 360 - 180
            sweep = np.sign(phi) * np.interp(abs(phi), [0, 30, 80, 120], [30, 22, 8, 0]) + rng.uniform(-7, 7)
            high = up1 + rng.uniform(-.02, .02)
            up = np.interp(t, [0, .3, .7, 1], [up0, up0 + (high - up0) * .8, high, high + rng.uniform(-.04, .05)])
            want.append((np.c_[phi + sweep * t ** .8 + np.r_[0, rng.normal(size=4) * 2.0], v0 + rng.uniform(-5, 5) + (v1 + rng.uniform(-9, 9) * (.6 if row == 0 else 1) - v0) * t, up], size(), k % 3 == 1 and row in (1, 2, 3), dict(rings=8) if row == 0 else {}))
    for r, *points in (
            (.088, (10, 72, .03), (30, 64, .14), (46, 46, .16), (57, 24, .15), (62, 4, .13), (66, -18, .12)),
            (.080, (4, 60, .03), (24, 55, .13), (40, 40, .145), (52, 21, .12), (57, 4, .10), (59, -12, .09)),
            (.090, (-2, 70, .03), (-24, 64, .14), (-43, 48, .16), (-55, 27, .15), (-61, 6, .13), (-64, -12, .13)),
            (.078, (2, 56, .03), (-16, 54, .13), (-35, 42, .145), (-48, 25, .11), (-54, 8, .09), (-56, -6, .08)),
            # Over the forehead, from well behind the hairline on, so that they lie over the roots at the parting
            (.066, (6, 68, .05), (10, 58, .12), (12, 46, .135), (10, 34, .11), (14, 22, .07), (12, 14, .055)),
            (.058, (-2, 66, .05), (-3, 56, .12), (-1, 45, .13), (-6, 34, .11), (-3, 24, .07)),
            (.054, (3, 77, .06), (4, 67, .125), (1, 58, .14), (6, 49, .145), (3, 41, .125)),
            (.070, (16, 64, .04), (25, 54, .13), (30, 42, .135), (29, 30, .10), (33, 18, .07)),
            (.064, (-10, 62, .04), (-17, 52, .13), (-21, 41, .135), (-19, 30, .105), (-23, 18, .07), (-21, 11, .055)),
            (.060, (-16, 64, .04), (-31, 50, .14), (-36, 38, .13), (-35, 26, .10), (-39, 14, .07)),
            (.064, (24, 60, .04), (38, 46, .14), (43, 34, .125), (42, 22, .095), (46, 9, .07)),
            # and small ones between and under those
            (.044, (3, 43, .02), (4, 37, .085), (6, 30, .08), (3, 23, .05), (6, 17, .04)),
            (.036, (-11, 42, .02), (-12, 36, .08), (-13, 29, .07), (-10, 22, .04)),
            (.046, (-28, 42, .02), (-28, 35, .09), (-30, 27, .075), (-27, 19, .045)),
            (.040, (21, 42, .02), (21, 36, .085), (23, 29, .07), (20, 21, .045)),
            (.036, (37, 37, .02), (36, 31, .08), (38, 24, .06), (36, 17, .04)),
            (.038, (-42, 33, .02), (-43, 27, .08), (-44, 19, .06), (-42, 12, .045)),
            (.066, (58, 20, .02), (61, 10, .06), (64, -6, .08), (66, -24, .08), (66, -38, .09)),
            (.066, (-58, 22, .02), (-61, 8, .06), (-63, -10, .08), (-66, -28, .08), (-68, -42, .09))):
        want.append((points, r, False, {}))
    want += [(np.array([(a, 86, .06), (a, 76, .10), (a + d, 65, .12), (a + d, 54, .13), (a + 2 * d, 44, .12)], float), .080, False, {}) for a, d in ((138, 5), (166, -4), (196, 6), (222, -5))]
    want += [(np.array([(a, 80, .06), (a + d, 69, .11), (a + 2 * d, 58, .13), (a + 3 * d, 48, .12), (a + 5 * d, 39, .09)], float), .078, False, {}) for a, d in ((38, -4), (12, -5), (-24, -4))]  # where the hair parts
    want += [(np.array([(176, 64, .05), (172, 54, .11), (177, 42, .13), (171, 30, .13), (176, 18, .11)], float), .088, False, {}), (np.array([(16, 70, .05), (10, 62, .10), (8, 54, .12), (2, 46, .11), (-3, 39, .08)], float), .078, False, {})]
    drawn = combed(want, rng)
    drawn = filled(drawn, rng, 9, .082, [(a, e) for e in range(4, 72, 6) for a in range(-178, 180, 6) if e > np.interp(abs(a), [0, 40, 60, 80], [44, 38, 20, 4])], .13)
    drawn = filled(drawn, rng, 3, .058, [(a, e) for e in range(38, 66, 4) for a in range(-48, 50, 4)], .125, (14, 18))  # smaller ones in front
    hang = dict(ears=True, loose=.45, thick=.09)
    out = {"open": dict(hair=Mop(drawn, layer(vol, 420), fused(vol, drawn), swings((5.62, 5.45, 5.28, 5.10))), opts=hang, budget=(None, 1518), wisps=dict(at=.012, budget=1800, outer=((0, .045), (180, .055))))}
    for fit in ("hat", "cap", "lid"):
        out[fit] = beneath(fit, hang if fit != "lid" else {})
    return out


class Eared(Fit):
    """The same fit, with room for hair that lies over the ears: pressed as low as elsewhere, it would
    let the tips of them through."""

    def limit(self, p):
        by = np.clip(1.8 - np.abs(np.abs(polar(p)[0]) - 93) / 14, 0, 1) * np.clip(-self.rim(p) / .11, 0, 1) ** 1.5  # slowly, or it comes through a brim
        return super().limit(p) + .075 * by


def _under(p):
    """How high the underside of a bucket hat's brim is over the skin beside the temples."""
    return np.interp(-FITS["hat"].rim(p), [0, .04, .06, .08, .10, .12, .15, .2], [.021, .028, .036, .053, .066, .082, .16, .5])


OVER = {"hat": Eared(HAT.rim, HAT.room, HAT.spring, None, HAT.keep, HAT.bare), "cap": Eared(*[getattr(FITS["cap"], k) for k in ("rim", "room", "spring", "wall", "keep", "bare")])}


def room(fit):
    """How high hair may be under each kind of hat. The shell of a helmet comes down over the ears and
    the nape, and is closest at the ears."""
    limit = OVER.get(fit, FITS[fit]).limit
    if fit == "hat":  # the brim of a bucket hat hangs close to the temples
        return lambda p: np.where(np.abs(polar(p)[0]) < 118, np.minimum(limit(p), _under(p)), limit(p))
    if fit == "cap":
        return limit
    return lambda p: np.minimum(limit(p), np.interp(np.abs(polar(p)[0]), [40, 60, 80, 100, 114, 180], [.04, .042, .028, .030, .062, .068]))


def beneath(fit, hang):
    """What shows of the curls below the edge of a hat: the same locks, thin where they come out from under it."""
    least, edge = room(fit), FITS[fit].rim
    roof = (lambda p: np.maximum(least(p), .02 + .13 * np.clip(1.05 - np.linalg.norm((p - CAP_GAP) / [.25, .13, .30], axis=1), 0, 1) * np.clip((p[:, 1] - 5.545) / .03, 0, 1))) if fit == "cap" else least  # there is some in the opening
    rng = np.random.default_rng(23)
    vol = Volume(lie(.05, .03, .05, .06, .05, .06, .06 if fit == "lid" else .085, .03 if fit == "lid" else .045), line=LINE if fit == "lid" else OVER_EARS, soft=.07, wave=1.2, seed=3)
    bare = FITS[fit].bare or (lambda p: np.zeros(len(p), bool))
    gone = lambda p: (edge(p) > .10) & ~bare(p) if fit != "lid" else edge(p) > .10
    want = []
    size = lambda: .074 * rng.choice([.80, .92, 1.0, 1.1, 1.2])
    t = np.array([0, .25, .5, .75, 1])
    els = np.arange(-45, 60, 1.5)

    def start(phi, over):
        """The elevation at which the skin is that far above the edge of the hat."""
        return float(np.interp(over, edge(np.array([scalp().at(phi, e) for e in els])), els))
    if fit == "lid":  # a helmet leaves room for small ones only, and only on the nape, clear of its straps
        for a, v0, v1 in [(a, -20, -44) for a in range(146, 215, 11)] + [(a, -30, -51) for a in range(152, 210, 11)]:
            a, v0 = (a + rng.uniform(-2, 2) + 180) % 360 - 180, v0 + rng.uniform(-3, 3)
            want.append((np.c_[a + rng.uniform(-6, 6) * t, v0 + (v1 + rng.uniform(-5, 5) - v0) * t, np.full(5, .04)], .054 * rng.choice([.85, 1, 1.15]), False, dict(rings=7)))
    else:
        for over, count, front, low, up1 in ((-.07, 13, 76, -52, .07), (.05, 19, 63, -45, .12)):
            for k in range(count):
                phi = 180 + (k + .5 + rng.uniform(-.22, .22) - count / 2) / count * 2 * (180 - front)
                phi = (phi + 180) % 360 - 180
                v0, high = start(phi, over), up1 + rng.uniform(-.02, .02)
                up = np.interp(t, [0, .4, .8, 1], [.01, high * .7, high, high + rng.uniform(-.03, .04)])
                want.append((np.c_[phi + rng.uniform(-7, 7) * t + np.r_[0, rng.normal(size=4) * 2], v0 + (max(low + rng.uniform(-10, 10), -90 if abs(phi) < 150 else -49) - v0) * t, up], size(), over > 0 and k % 4 == 1, dict(rings=10 if abs(phi) < 82 else 7)))  # the first ones stand against the face
    if hang:  # over the lobes of the ears, which stand out
        want += [(np.c_[side * (np.array([84, 88, 91, 93, 95]) + d), [-4, -14, -26, -38, -48 + d / 2], [.05, .10, .13, .14, .12]], .080, False, dict(rings=8)) for side in (-1, 1) for d in (0, 13)]
    if fit == "cap":  # a few lie in the opening at the back, no higher than its edge
        for a, v0, turn in ((-22, 7, 12), (-13, 12, -10), (-3, 14, 12), (8, 13, -13), (18, 9, 10), (26, 5, -8), (-17, 0, 8), (-6, 3, -9), (5, 2, 9), (15, -1, -7)):
            want.append((np.c_[180 + a + turn * t, v0 - 17 * t, np.interp(t, [0, .5, 1], [.01, .05, .045])], .058, False, dict(rings=6)))
    drawn = combed(want, rng, roof)
    if hang:
        spots = [(a, e) for e in np.arange(-40, 24, 4) for a in range(-178, 180, 5) if abs(a) > 66 and -.20 < edge(scalp().at(a, e)[None])[0] < .0]
        drawn = filled(drawn, rng, 5, .066, spots, .07, (10, 24), roof)
    under = lambda p: np.maximum(np.minimum(roof(p), .03) * np.where((edge(p) > -.06) & (p[:, 2] > .2) & (np.abs(p[:, 0]) < .3) | (np.abs(polar(p)[0]) < 105), .85, .45), roof(p) - np.where(edge(p) > 0, 1, .025))  # the locks lie on it even where there is hardly room
    return dict(hair=Mop(drawn, layer(vol, 300 if fit == "cap" else 240, under, gone), fused(vol, drawn, gone=gone), swings((5.47, 5.35, 5.22, 5.08)) if hang else (), gone), opts=hang, budget=(None, dict(cap=1030, hat=925, lid=405)[fit]))


# ------------------------------------------------------------------ Afro

# Hair this full hides most of the sideburn: a short square one is left
AFRO = LINE.copy()
_burn = (AFRO[:, 0] > 55) & (AFRO[:, 0] < 80)
AFRO[_burn, 1] = np.interp(AFRO[_burn, 0], [55, 59, 64, 68, 73, 78], [8, 3, -5, -9, -8, 0])
AFRO[-2:, 1] = -41, -39  # straight across the nape
PRESSED = AFRO.copy()  # and what a hat pushes down lies over the top of the ears
PRESSED[(AFRO[:, 0] > 65) & (AFRO[:, 0] < 104), 1] = -2.5
PRESSED[-3:, 1] = -38, -45, -44


class Cloud(Shell):
    """Hair too tightly coiled to follow one curl at a time, picked out to a round shape."""

    tile, seed = .30, 8
    swell = ((.20, .024), (.10, .006))
    roll, tall, soft, crease = .020, .16, .55, .30

    def __init__(self, middle=(0, 5.835, -.155), size=(.765, .735, .785), line=LINE, over=.045, spare=.16, roof=None, **kw):
        self.middle, self.size, self.line, self.spare, self.roof = np.array(middle), np.array(size), line, spare, roof
        self.__dict__.update(kw)
        # Its edge in section: up from the hairline, out over the skin and round to the full height
        self.low = np.radians(35)
        self.a = over / (1 - np.cos(self.low))
        self.c = self.a * np.cos(self.low)
        ph, el = np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij")
        d = _way(ph.ravel(), el.ravel())
        th = np.linspace(-180, 180, 1441)
        rim = _way(th, hairline(th, line, 1.4, self.seed))
        far = cKDTree(rim).query(d)[0].reshape(ph.shape) * .47
        x = np.where(el > hairline(ph, line, 1.4, self.seed), far, -far)
        # Rounded where the hairline has a corner, or the hair would be folded there
        blur = lambda k: gaussian_filter(x, (k, k), mode=("wrap", "nearest"))
        self.map, self.slope = blur(3), blur(9)
        ph, el = np.arange(-180, 181, 3), np.arange(-90, 91, 3)
        self.skin = np.array([[np.linalg.norm(scalp().at(a, e) - CORE) for e in el] for a in ph])

    def into(self, d):
        """How far from the hairline, less than nothing outside it, in studs."""
        phi, el = _angles(d)
        return map_coordinates(self.map, [phi + 180, el + 90], order=1, mode="nearest")

    def _inward(self, d):
        a = np.cross(d, [.31, .2, .93])
        a /= np.linalg.norm(a, axis=1, keepdims=True)
        b = np.cross(d, a)
        unit = lambda q: q / np.linalg.norm(q, axis=1, keepdims=True)
        look = lambda q: map_coordinates(self.slope, [x + y for x, y in zip(_angles(unit(q)), (180, 90))], order=1, mode="nearest")
        g = sum(w * (look(d + w * .05) - look(d - w * .05))[:, None] for w in (a, b))
        return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-9)

    def place(self, d):
        """The edge is longer than the skin below it, so it is given some of the room of the face and
        the neck."""
        into = self.into(d)
        s = np.clip((into + self.spare) / (self.c + self.spare), 0, 1)
        th = -self.low + s * (np.pi / 2 + self.low)
        q = d + self._inward(d) * (np.where(s < 1, self.c - self.a * np.cos(th) - into, 0) / .47)[:, None]
        q /= np.linalg.norm(q, axis=1, keepdims=True)
        phi, el = _angles(q)
        skin = map_coordinates(self.skin, [(phi + 180) / 3, (el + 90) / 3], order=1, mode="nearest")
        o, r = CORE - self.middle, self.size
        A, B, C = ((q / r) ** 2).sum(1), 2 * (q * o / r ** 2).sum(1), ((o / r) ** 2).sum() - 1
        full = np.maximum((-B + np.sqrt(np.maximum(B * B - 4 * A * C, 0))) / 2 / A - skin, .04)
        rise = (np.sin(th) + np.sin(self.low)) / (1 + np.sin(self.low))
        h = full * rise
        for _ in range(6 if self.roof else 0):  # the further it stands out the higher its roof may be
            h = np.minimum(h, self.roof(CORE + q * (skin + h)[:, None]) * np.sqrt(rise))
        if self.roof:  # and it is roundest a little nearer to the hat than to the hairline, the more so where there is more of it
            down, up = np.maximum(-self.rim(CORE + q * skin[:, None]), 0), np.maximum(into, 0)
            wide = np.maximum(down + up, .01)
            h = np.minimum(h, .02 + np.minimum(wide * .62, np.interp(np.abs(phi), [55, 80, 105, 135], [.06, .10, .14, .14])) * (4 * (down / wide) ** .9 * (up / wide) ** 1.1) ** .6)
        sunk = np.where(into < -self.spare + .004, .04, 0)
        return CORE + q * (skin + h - sunk)[:, None], h, into > -self.spare


def afro():
    """Picked out to a soft round cloud, even all round the head. A hat presses it down, and below the
    edge of the hat it swells out again."""
    out = {"open": dict(hair=Cloud(line=AFRO), map="over_coils", budget=(4200, 900))}
    bare = {"hat": lambda q: _FRONT(q) < 1.1, "cap": lambda q: (FITS["cap"].rim(q) < .3) & (q[:, 2] > .15), "lid": lambda q: np.zeros(len(q), bool)}
    for fit in ("hat", "cap", "lid"):
        rim = FITS[fit].rim

        def limit(p, fit=fit, rim=rim):
            most = np.where(rim(p) > 0, np.minimum(room(fit)(p), .06), room(fit)(p))
            a = np.abs(polar(p)[0])  # behind the ears no hat hangs lower than this
            behind = .02 + 2.4 * np.clip(-rim(p) - .055 + .04 * step(a, 120, 131), 0, .12) * step(a, 96, 106)
            return most if fit == "lid" else np.maximum(most, behind)

        gone = lambda p, fit=fit, rim=rim: (rim(p) > .06) & ~bare[fit](p)
        out[fit] = dict(hair=Cloud(line=AFRO if fit == "lid" else PRESSED, over=.03, roof=limit, rim=rim, gone=gone, tall=.09, swell=((.15, .014), (.08, .009))), map="over_coils", budget=(1500, 380))
    return out
