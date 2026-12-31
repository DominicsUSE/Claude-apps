"""Hair that coils: loose curls and the afro.

A curl is a flat lock wound round a line that falls from the scalp. No two turns of it are alike:
its width, its pitch and at times its hand wander on the way down, it lies flatter where it rests on
the head, and it opens at the end. Under a hat the turns grow together into one solid; bare, each
curl is a ribbon of its own over a dark layer close to the head, so between two turns one looks
into shade and never through.
"""
from copy import copy
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import ConvexHull, cKDTree
from hair import CORE, LINE, guide, hairline, polar, scalp, smooth, spline
import make as mk
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from heads import step
from styles import FITS, links
from tress import GRAIN, Fit, Style, Volume, lock


def _edge(p):
    """Behind, hats come a little lower than the line they share, most of all the bucket hat's brim."""
    return FITS["hat"].rim(p) + .055 * step(np.abs(polar(p)[0]), 100, 130)


# A cap worn backwards has its opening over the forehead: hair has to be seen in it
_FRONT = lambda p: np.linalg.norm((p - [0, 5.97, -.6]) / [.27, .12, .2], axis=1)
HAT = Fit(rim=_edge, room=lambda p: .02 + .003 * np.clip(2.2 - 2 * _FRONT(p), 0, 1), bare=FITS["hat"].bare, keep=.13)


def fronted(under):
    """The fit under a hat, with the hair that is seen in a cap worn backwards."""
    return HAT if under is FITS["hat"] else under


class Bulk(Volume):
    """A Volume that says how high the curls on it reach, so that a hat presses all of them."""

    def __init__(self, points, reach, **kw):
        super().__init__(points, **kw)
        self.high = Volume(reach, **kw).high


class Curly(Style):
    """A Style with many small locks close together: more of them are asked at every point, the
    strands are finer, and what lies deep between the curls is darker."""

    fine = (1.5, 1.0)
    soft = 1
    shade = ((0, .05, .11), (.46, .86, 1.18))  # tone by height above the hair underneath

    def _locks(self, q, K=34):
        return super()._locks(q, max(K, 34))

    def mesh(self, near, far, under=None, soften=None):
        under = fronted(under)
        return super().mesh(near, far, under, self.soft if soften is None else soften)

    def _dress(self, v, f, n, under):
        v, f, n, tone, uv = super()._dress(v, f, n, under)
        if uv is not None:
            uv = uv * self.fine
        if self.volume is not None:
            at = v if under is None else under.open_up(self, v)[0]
            phi, el, _ = polar(at)
            rise = scalp().near_gap(at)[0] - np.maximum(self.volume(phi, el), 0)
            tone = tone * np.interp(rise, *self.shade)
        return v, f, n, tone, uv


# ------------------------------------------------------------------ one curl

def wander(rng, u, much, turns=1.6):
    """Slow drift about 1 along a curl."""
    a, b = rng.uniform(.6, 1.2, 2) * turns
    p, q = rng.uniform(0, 6.28, 2)
    return 1 + much * (.65 * np.sin(6.28 * a * u + p) + .35 * np.sin(6.28 * 2.3 * b * u + q))


def helix(axis, r, pitch, wide, thick, rng, out=None, roof=None, flat=.72, hand=None, flip=.15, tone=1.0, start=.25, open_=1.12, swell=.22, uneven=.28, begin=None):
    """The line of one curl. axis: what it winds round; r: how far; pitch: studs a turn; flat: how
    much less it stands off the head than it spreads along it; flip: how likely it changes hand on the
    way; out: which way is off the head; roof(p): how high it may be there, for hair that comes from
    under a hat; begin: the angle it sets off at, a quarter turn being straight out."""
    n = 360
    C = spline(axis, n)
    u = np.linspace(0, 1, n)
    long = np.linalg.norm(np.diff(C, axis=0), axis=1).sum()
    t = np.gradient(C, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    if out is None:
        d, y = scalp().near_gap(C)
        away = C * [1, 0, 1] + [0, 0, .12]
        away /= np.maximum(np.linalg.norm(away, axis=1, keepdims=True), 1e-6)
        k = step(np.maximum(d - .2, (5.35 - C[:, 1]) * .8), 0, .14)[:, None]
        y = smooth(y * (1 - k) + away * k, 60)
    else:
        y = np.tile(np.asarray(out, float), (n, 1))
    y -= (y * t).sum(1, keepdims=True) * t
    y /= np.maximum(np.linalg.norm(y, axis=1, keepdims=True), 1e-9)
    x = np.cross(t, y)
    hand = hand or rng.choice([-1, 1])
    turn = np.full(n, float(hand))
    if rng.uniform() < flip:
        turn *= np.tanh((rng.uniform(.35, .65) - u) * 14)
    a = (rng.uniform(0, 6.28) if begin is None else begin) + np.cumsum(turn * 6.283 / (pitch * wander(rng, u, uneven))) * long / n
    R = r * wander(rng, u, swell) * np.interp(u, np.linspace(0, 1, len(start)), start) if np.ndim(start) else r * wander(rng, u, swell) * np.interp(u, [0, .22, .8, 1], [start, 1, 1, open_])
    if roof is not None:
        R = np.minimum(R, roof(C) * .42)
    P = C + (x * np.cos(a)[:, None] + y * (np.sin(a) * flat)[:, None]) * R[:, None]
    if roof is None:  # a turn that would go into the head lies on it
        for _ in range(3):
            g, m = scalp().near_gap(P)
            P += m * np.maximum(thick * .6 * np.clip(u * 8, 0, 1) - g, 0)[:, None]
    back = x * (np.cos(a) * flat)[:, None] + y * np.sin(a)[:, None]
    return dict(C=C, P=P, back=back, y=y, a=a, R=R, r=r, slim=.45 + .55 * np.clip(R / r, 0, 1) if roof is not None else np.ones(n),
                wide=wide * rng.uniform(.88, 1.12), thick=thick * rng.uniform(.9, 1.1), tone=tone * rng.uniform(.92, 1.08), flat=flat)


def coil(axis, r, pitch, wide, thick, rng, core=.62, taper=(.5, .9, 1, 1, 1, 1, .95, .75, .22), rib=.2, **kw):
    """One curl as locks, to be fused with others. See helix."""
    return fused(helix(axis, r, pitch, wide, thick, rng, **kw), core, taper, rib)


def fused(h, core=.62, taper=(.5, .9, 1, 1, 1, 1, .95, .75, .22), rib=.2):
    n, P, C, a = len(h["P"]), h["P"], h["C"], h["a"]
    run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))]
    m = max(int(run[-1] / .03), 8)
    even = lambda q: np.stack([np.interp(np.linspace(0, run[-1], m), run, q[:, i]) for i in range(3)], 1)
    slim = even(h["slim"][:, None] * [1, 1, 1])[:, 0]
    L = lock(even(P), h["wide"] * slim, h["thick"] * slim, taper=taper, up=even(h["back"]), tone=h["tone"], bed=.5, rib=rib, root=.85, tip=1.08)
    # Handed on in short lengths: two turns side by side are two locks to the strands on them
    turns = max(abs(a[-1] - a[0]) / 6.283, .5)
    cut = np.unique(np.linspace(0, len(L["p"]), max(int(turns * 2.2), 1) + 1).astype(int))
    parts = [{q: L[q][i:j] for q in L} for i, j in zip(cut[:-1], cut[1:]) if j > i]
    if core:
        k = np.linspace(0, n - 1, 12).astype(int)
        c = h["R"][k]
        parts.append(lock(C[k], c * 2 * core, c * 2 * core * h["flat"], taper=(.9, 1, 1, 1, .9, .55), up=h["y"][k], tone=.62 * h["tone"], rib=0, bed=.5, root=1, tip=1))
    return parts


class Done:
    """Finished levels in the place of a Style."""

    def __init__(self, *levels):
        self.levels = levels

    def mesh(self, near=None, far=None, under=None):
        return self.levels


class Ribbons:
    """Curls laid out turn by turn. Rings this small are lost when one solid is thinned out to a few
    thousand triangles, so each curl is a ribbon of its own: a flat inside, a rounded back, pointed at
    both ends. Takes the place of a Style in a tail. behind: solids that hide them and keep the light
    off; seen: leave out the parts of a curl that cannot be seen from anywhere."""

    def __init__(self, curls, taper=(.4, .8, .95, 1, 1, 1, 1, .95, .84, .62, .26), behind=None, far=0, sides=8, deep=.30, seen=False):
        self.curls, self.taper, self.behind, self.far, self.sides, self.deep, self.seen = curls, taper, behind or [], far, sides, deep, seen

    def _open(self, bits):
        """For each curl, which of its lengths are in sight."""
        v = np.concatenate([b[0] for b in bits])
        base = np.r_[0, np.cumsum([len(b[0]) for b in bits])]
        f = np.concatenate([b[1] + o for b, o in zip(bits, base)])
        vs, fs, o = [v], [f], len(v)
        for a, b in self.behind + [(scalp().v, scalp().f)]:
            vs.append(a), fs.append(np.asarray(b) + o)
            o += len(a)
        tree = BVHTree.FromPolygons(np.concatenate(vs).tolist(), np.concatenate(fs).tolist())
        k = np.arange(90) + .5
        y = 1 - 1.55 * k / len(k)  # nobody looks from far below
        way = np.stack([np.sqrt(1 - y * y) * np.sin(k * 2.39996), y, np.sqrt(1 - y * y) * np.cos(k * 2.39996)], 1)
        out = []
        for a, tri, *_ in bits:
            n = np.cross(a[tri[:, 1]] - a[tri[:, 0]], a[tri[:, 2]] - a[tri[:, 0]])
            size = np.linalg.norm(n, axis=1)
            n /= np.maximum(size, 1e-12)[:, None]
            much = np.zeros(len(tri))  # how large it looks from all of them together
            for i in range(len(tri)):
                q = Vector(a[tri[i]].mean(0) + n[i] * .0015)
                much[i] = sum(size[i] * (d @ n[i]) for d in way[way @ n[i] > .05] if tree.ray_cast(q, Vector(d), 3)[0] is None)
            out.append(much[:-2].reshape(-1, 6).sum(1) > .012)
        return out

    def _cut(self, bit, keep):
        """A curl without the lengths that are out of sight, closed where it was cut."""
        v, f, *more = bit
        m, M = len(keep), len(keep) + 1
        side = f[-2:]  # the caps at its two ends say which way round they go
        out = [f[:-2].reshape(-1, 6, 3)[keep].reshape(-1, 3)]
        for i in range(m):
            if keep[i] and (i == 0 or not keep[i - 1]):
                out.append(side[:1] + i * 3)
            if keep[i] and (i == m - 1 or not keep[i + 1]):
                out.append(side[1:] - m * 3 + (i + 1) * 3)
        f = np.concatenate(out)
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        return v[ids], inv.reshape(-1, 3), *(x[ids] for x in more)

    def _one(self, h, sides, rng):
        a, P = np.unwrap(h["a"]), h["P"]
        # Closely spaced where it bends out of the hair, wide apart where it lies buried
        way = np.abs(np.gradient(a)) * (1 + h.get("lies", .8) * np.sin(a)) + np.linalg.norm(np.gradient(P, axis=0), axis=1) / h["r"] * .2
        run = np.r_[0, np.cumsum(way[1:])]
        m = max(int(round(run[-1] / 6.283 * sides * (h["r"] / .058) ** .5 / (1.2 if h.get("lies", 1) else 1.1))), 5)  # as round, large or small
        at = np.interp(np.linspace(0, run[-1], m + 1), run, np.arange(len(P)))
        g = lambda q: np.stack([np.interp(at, np.arange(len(P)), q[:, k]) for k in range(q.shape[1])], 1)
        p, b, y = g(P), g(h["back"]), g(h["y"])
        t = np.stack([np.interp(at, np.arange(len(P)), np.gradient(P[:, k])) for k in range(3)], 1)
        t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
        b -= (b * t).sum(1, keepdims=True) * t
        b /= np.maximum(np.linalg.norm(b, axis=1, keepdims=True), 1e-9)
        s = np.cross(t, b)
        u = at / (len(P) - 1)
        k = np.interp(u, np.linspace(0, 1, len(self.taper)), self.taper) * np.interp(at, np.arange(len(P)), h["slim"])
        w, d = h["wide"] * k[:, None] / 2, h["thick"] * k[:, None] ** .6
        w[-1] *= .1
        low = p - b * d * .45
        ends = np.stack([low + s * w, p + b * d * .55, low - s * w], 1)  # left edge, back, right edge
        n0 = np.stack([s * .88 + b * .48, b, b * .48 - s * .88], 1)
        n0 /= np.linalg.norm(n0, axis=2, keepdims=True)
        M = m + 1
        v = np.concatenate([ends.reshape(-1, 3), ends[:, [0, 2]].reshape(-1, 3)])
        n = np.concatenate([n0.reshape(-1, 3), np.repeat(-b, 2, 0)])
        f = []
        for i in range(m):
            for j in range(2):
                q = i * 3 + j
                f += [(q, q + 1, q + 4), (q, q + 4, q + 3)]
            q = M * 3 + i * 2
            f += [(q, q + 3, q + 1), (q, q + 2, q + 3)]
        f += [(0, 2, 1), (m * 3, m * 3 + 1, m * 3 + 2)]
        f = np.array(f)
        c = np.cross(v[f[0, 1]] - v[f[0, 0]], v[f[0, 2]] - v[f[0, 0]])
        if c @ b[0] < 0:
            f = f[:, ::-1]
        root = np.interp(u, [0, .12, .6, 1], [.72, .92, 1.02, 1.14])
        tone = np.concatenate([(root[:, None] * [.80, 1.08, .80]).ravel(), np.repeat(root, 2) * .5]) * h["tone"]
        far = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))] / GRAIN[1] + rng.uniform(0, 1)
        x = np.array([-1, 0, 1]) * h["wide"] / 2 / GRAIN[0] * 1.3
        o = rng.uniform(0, 1)
        uv = np.concatenate([np.stack([np.tile(x + o, M), np.repeat(far, 3)], 1), np.stack([np.tile(x[[0, 2]] + o, M), np.repeat(far, 2)], 1)])
        return v, f, n, tone, uv

    def mesh(self, near=None, far=None, under=None):
        out = []
        for sides in (self.sides, self.far):
            if not sides:
                out.append(None)
                continue
            rng = np.random.default_rng(3)
            bits = [self._one(h, sides, rng) for h in self.curls]
            if self.seen:
                bits = [self._cut(b, k) for b, k in zip(bits, self._open(bits)) if k.any()]
            base = np.r_[0, np.cumsum([len(b[0]) for b in bits])]
            v, n, tone, uv = (np.concatenate([b[k] for b in bits]) for k in (0, 2, 3, 4))
            f = np.concatenate([b[1] + o for b, o in zip(bits, base)])
            solids = [(v, f), (scalp().v, scalp().f)] + self.behind
            out.append((v, f, n, tone * mk.shade(v, n, solids, rays=30, reach=self.deep, deep=.24, lift=.008), uv))
        return out


# ------------------------------------------------------------------ how it falls

def fall(roots, lean, length, high, rng, heavy=.2, grow=.2, stop=None, shy=True, sway=.3, roof=None, ds=.022):
    """Lines that hair would hang along. roots: (phi, el) of each; lean: the way it sets off besides
    straight out; length: studs; high: how far off the scalp it lies once it has risen, a row of
    numbers for one that changes on the way; heavy: how
    soon it bows to its weight; stop: the height in space at which each one ends; sway: how far it
    strays from the straightest way."""
    length, high = np.asarray(length, float), np.atleast_2d(np.asarray(high, float))
    p = np.array([scalp().at(a, e, .004) for a, e in roots])
    n = scalp().near_gap(p)[1]
    d = n * (.55 - .3 * step(np.array([e for _, e in roots]), 50, 80))[:, None] + lean
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    rows = [p.copy()]
    beat, ph = rng.uniform(9, 18, len(p)), rng.uniform(0, 6.28, len(p))
    for k in range(int(length.max() / ds)):
        g, n = scalp().near_gap(p)
        tall = high[min(int(k * ds / length.max() * len(high)), len(high) - 1)]
        want = tall * np.clip((k + 1) * ds / grow, .15, 1) ** .7
        if roof is not None:
            want = np.minimum(want, roof(p) * .52)
        hold = np.interp(p[:, 1], [5.35, 5.5, 6.0, 6.2], [.06, .4, .6, .9])  # over the skull hair rests on hair, below it hangs free
        d = d + np.array([0, -1, 0]) * heavy * np.clip(.35 + k * ds * 2, 0, 1) + n * np.clip((want - g) * 7, -hold, .9)[:, None]
        side = np.cross(d, n)
        d = d + side * (np.cos(beat * k * ds + ph) * sway * beat * ds)[:, None]
        if shy:  # out of the face
            phi, el, _ = polar(p)
            d[:, 2] += .4 * step(56 - np.abs(phi), 0, 10) * step(26 - el, 0, 12)
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        p = p + d * ds
        g, n = scalp().near_gap(p)
        p -= n * (np.maximum(g - tall * 1.08, 0) * .5 * step(p[:, 1], 5.5, 5.75))[:, None]
        rows.append(p.copy())
    rows = np.array(rows)
    out = []
    for i in range(len(roots)):
        end = max(int(length[i] / ds), 6)
        if stop is not None:
            low = np.flatnonzero(rows[:, i, 1] < stop[i])
            end = min(end, max(low[0], 6)) if len(low) else end
        out.append(rows[:end + 1, i])
    return out


def spread(count, rng, keep, near=.0):
    """Places on the scalp about evenly far apart, as (phi, el), where keep(phi, el) says so."""
    z = rng.uniform(np.sin(np.radians(-50)), 1, 6000)
    phi, el = rng.uniform(-180, 180, 6000), np.degrees(np.arcsin(z))
    ok = keep(phi, el)
    phi, el = phi[ok], el[ok]
    a, e = np.radians(phi), np.radians(el)
    d = np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], 1)
    got, far = [0], np.linalg.norm(d - d[0], axis=1)
    while len(got) < count:
        far = np.minimum(far, np.linalg.norm(d - d[got[-1]], axis=1))
        got.append(int((far * rng.uniform(.75, 1, len(far))).argmax()))
    return np.c_[phi[got], el[got]]


def cover(lines, wide, count, first=(), edge=((0, 45, 54, 64, 180), (26, 19, 2, -24, -40)), over=.45):
    """Which of many possible curls to keep so that the head is covered evenly: each time the one
    that covers most bare places and lies least on others. wide: how broad each one is, in studs;
    edge: how far down there has to be hair."""
    way = lambda p: (p - CORE) / np.linalg.norm(p - CORE, axis=1, keepdims=True)
    k = np.arange(2600) + .5
    y = 1 - 2 * k / len(k)
    a = k * 2.39996
    d = np.stack([np.sqrt(1 - y * y) * np.sin(a), y, np.sqrt(1 - y * y) * np.cos(a)], 1)
    phi, el = np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(d[:, 1]))
    d = d[el > np.interp(np.abs(phi), *edge)]
    under = np.array([(cKDTree(way(l[2:])).query(d)[0] < w / 2 / .62) for l, w in zip(lines, wide)], float)
    times = np.zeros(len(d))
    got = list(first)
    for g in got:
        times += under[g]
    free = np.ones(len(lines), bool)
    free[got] = False
    while len(got) < count:
        gain = under @ (times == 0) - over * (under @ (times > 0)) - .5 * (under @ (times > 1))
        gain[~free] = -1e9
        b = int(gain.argmax())
        if gain[b] < 3:
            break
        got.append(b)
        free[b] = False
        times += under[b]
    return got, float((times == 0).mean())


# ------------------------------------------------------------------ Curls

PART = .13  # the parting, a little to one side


def flow(p, rng, stray=.25):
    """Away from the parting in front, out from the crown behind."""
    back = step(p[:, 2] + .2, 0, .25)[:, None]
    side = np.where(p[:, 0] > PART, 1.0, -1.0)[:, None]
    out = np.c_[p[:, 0] - .05, np.zeros(len(p)), p[:, 2] + .12]
    out /= np.maximum(np.linalg.norm(out, axis=1, keepdims=True), .05)
    d = (side * [1, 0, -.28]) * (1 - back) + out * back
    return d * .8 + rng.normal(size=(len(p), 3)) * [stray, 0, stray]


def ringlets(at, ends, r, pitch, wide, rng, name, links_=4, loose=.5):
    """A few curls that hang from one place and swing together."""
    at = np.array(at, float)
    curls = []
    for k, end in enumerate(ends):
        end = np.array(end, float)
        a = at + rng.normal(size=3) * [.02, .01, .02]
        mid = (a + end) / 2 + (end - at) * [.35, 0, .35] + rng.normal(size=3) * [.012, 0, .012]
        curls.append(helix([a, mid, end], r * rng.uniform(.85, 1.15), pitch * rng.uniform(.85, 1.2), wide, .036, rng, flat=.92, flip=0, start=.55, open_=rng.uniform(.75, 1.05)))
    tip = np.mean(ends, 0)
    path = [at, (at + tip) / 2 + (tip - at) * [.35, 0, .35], tip]
    return dict(name=name, hair=Ribbons(curls, far=4, sides=7), pivot=at, opts=dict(map="over_strands", chain=links(path, links_), loose=loose))


def settle(lines, r, floor, rounds=80, near=.92, ds=.03, still=()):
    """Curls take room from one another: each is a string of balls that push apart, rest on the hair
    below them and keep their length. floor(phi, el): how high that is. still: those that stay put."""
    K = max(int(np.linalg.norm(np.diff(l, axis=0), axis=1).sum() / ds) for l in lines) + 2
    many = np.array([max(int(np.linalg.norm(np.diff(l, axis=0), axis=1).sum() / ds) + 1, 4) for l in lines])
    X = np.zeros((len(lines), K, 3))
    for i, l in enumerate(lines):
        X[i, :many[i]] = spline(l, many[i])
    here = np.arange(K)[None] < many[:, None]
    gone = np.zeros((len(lines), 1, 1))
    gone[list(still)] = 1
    who, at = np.nonzero(here)
    R = np.asarray(r)[who]
    long = np.linalg.norm(np.diff(X, axis=1), axis=2)
    root, first = X[:, 0].copy(), X.copy()
    ramp = np.clip(at * ds / .14, .1, 1)
    for _ in range(rounds):
        x = X[who, at]
        i, j = cKDTree(x).query_pairs(2 * R.max() * near, output_type="ndarray").T
        ok = (who[i] != who[j]) | (np.abs(at[i] - at[j]) * ds > 3 * R[i])
        i, j = i[ok], j[ok]
        d = x[i] - x[j]
        far = np.maximum(np.linalg.norm(d, axis=1), 1e-6)
        push = np.maximum((R[i] + R[j]) * near * np.minimum(ramp[i], ramp[j]) - far, 0) / far * .28
        move = np.zeros_like(x)
        np.add.at(move, i, d * push[:, None])
        np.add.at(move, j, -d * push[:, None])
        g, n = scalp().near_gap(x)
        phi, el, _ = polar(x)
        rest = (floor(phi, el) + R * .62) * ramp
        x = x + move + n * (np.maximum(rest - g, 0) * .5 - np.maximum(g - rest - R * .9, 0) * .12 * (x[:, 1] > 5.5))[:, None]
        Y = X.copy()
        Y[who, at] = x
        soft = Y.copy()
        soft[:, 1:-1] += .2 * (Y[:, :-2] + Y[:, 2:] - 2 * Y[:, 1:-1])
        last = np.arange(len(lines)), many - 1
        soft[last] = Y[last]
        soft += (first - soft) * .02
        soft[:, 0] = root
        for k in range(1, K):
            d = soft[:, k] - soft[:, k - 1]
            soft[:, k] = soft[:, k - 1] + d / np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-9) * long[:, k - 1:k]
        X = np.where(gone > 0, X, soft)
    return [X[i, :many[i]] for i in range(len(lines))]


def snail(phi, el, r, turns, rng, up=.0, lean=(0, 0, 0)):
    """A curl that lies coiled up on the others and shows its rings: it winds inwards as it rises."""
    p = scalp().at(phi, el)
    n = scalp().near_gap(p[None])[1][0]
    way = n + np.asarray(lean)
    way /= np.linalg.norm(way)
    a = p + n * up
    side = np.cross(way, [.3, .8, .5])
    tall = r * rng.uniform(.45, .7)
    h = helix([a, a + way * tall * .5 + side * r * .10, a + way * tall], r, tall / turns, r * .92, .034, rng, out=np.cross(way, side) / np.linalg.norm(np.cross(way, side)), flat=1, flip=0, start=(1.02, 1, .74, .42, .2), swell=.08, uneven=.1)
    turn = h["C"] - h["P"]  # the back of the ribbon looks up and out of the coil
    turn /= np.maximum(np.linalg.norm(turn, axis=1, keepdims=True), 1e-9)
    h["back"] = way * .85 - turn * .55
    h["wide"], h["thick"], h["lies"] = r * rng.uniform(.60, .72), .040, 0
    return h


def holes(lines, r, rng, count, least, edge=((0, 40, 52, 62, 100, 130, 180), (35, 32, 22, 12, 8, -20, -30))):
    """The widest places no curl covers, one after the other: (phi, el, how wide)."""
    k = np.arange(3200) + .5
    y = 1 - 2 * k / len(k)
    d = np.stack([np.sqrt(1 - y * y) * np.sin(k * 2.39996), y, np.sqrt(1 - y * y) * np.cos(k * 2.39996)], 1)
    phi, el = np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(d[:, 1]))
    keep = el > np.interp(np.abs(phi), *edge)
    d, phi, el = d[keep], phi[keep], el[keep]
    x = np.concatenate([l[2:] for l in lines]) - CORE
    far = np.linalg.norm(x, axis=1)
    free = np.min([np.linalg.norm(d - (q / f), axis=1) * f - w for q, f, w in zip(x, far, np.concatenate([np.full(len(l) - 2, w) for l, w in zip(lines, r)]))], axis=0)
    out = []
    for _ in range(count):
        i = int(free.argmax())
        if free[i] < least:
            break
        wide = float(free[i])
        out.append((phi[i], el[i], wide))
        free = np.minimum(free, np.linalg.norm(d - d[i], axis=1) * .72 - wide * 1.25)
    return out


def sunk(level, much):
    """The level with its normals turned from the sky, where much is 1."""
    v, f, n, *rest = level
    n = np.asarray(n) - np.multiply.outer(np.ones(len(v)) * much, [0, .8, 0])
    return (v, f, n / np.linalg.norm(n, axis=1, keepdims=True), *rest)


def curls():
    rng = np.random.default_rng(7)
    sides = [(90, 50), (-90, 50)], [(90, 15), (-90, 15)], [(62, 0), (-62, 0)]
    lie = lambda top, brow, back, low, nape, over, ear, temple: [(0, 90, top), (0, 60, top), (0, 38, brow), (180, 60, back), (180, 20, back), (180, -20, low), (180, -42, nape)] + [(*q, x) for g, x in zip(sides, (over, ear, temple)) for q in g]
    low = .13, .04, .11, .085, .05, .09, .06, .022
    vol = Bulk(lie(*low), lie(.20, .14, .21, .20, .15, .21, .19, .13), soft=.09, wave=2.2, seed=3)
    # Many places a curl could grow from; those that grow close together go the same way
    front = lambda phi, el: (np.abs(phi) < 40) & (el < 58)
    roots = spread(420, rng, lambda phi, el: (el > hairline(phi) + 3) & ~front(phi, el))
    fringe = spread(50, rng, lambda phi, el: (el > 40) & front(phi, el))
    P = np.array([scalp().at(a, e) for a, e in roots])
    herd = cKDTree(P[:38]).query(P)[1]
    lean = (flow(P[:38], rng, .32) - flow(P[:38], rng, 0))[herd] + flow(P, rng, .16)
    phi, el = roots.T
    size = rng.choice([.64, .84, 1.04, 1.28], len(el), p=[.2, .3, .3, .2]) * rng.uniform(.93, 1.07, len(el))
    size = np.where(el > 66, np.minimum(size, 1.02), size)
    t = np.clip((el + 10) / 80, 0, 1)  # looser on top, tighter at the sides
    r = (.050 + .013 * t) * size
    high = np.interp(el, [-40, 0, 40, 70, 90], [.08, .11, .15, .16, .16])
    length = np.interp(el, [-40, 0, 40, 90], [.30, .40, .46, .50]) * rng.uniform(.75, 1.2, len(el))
    stop = np.interp(np.abs(phi), [0, 60, 100, 180], [5.40, 5.33, 5.24, 5.17]) + rng.uniform(-.05, .08, len(el))
    lines = fall(roots, lean, length, high, rng, stop=stop)
    # Over the forehead they lie to both sides of the parting
    P = np.array([scalp().at(a, e) for a, e in fringe])
    lean = np.c_[np.where(P[:, 0] > PART, 1, -1), np.zeros(len(P)), rng.uniform(-.75, -.2, len(P))]
    k = len(P)
    lines = fall(fringe, lean, rng.uniform(.26, .42, k), .12, rng, heavy=.12, stop=6.02 + rng.uniform(-.04, .06, k), shy=False) + lines
    r = np.r_[rng.uniform(.042, .060, k), r]
    # and three fall out of it, each in its own way
    G = lambda *q: guide(*q)[:, :3]
    brow = [G((-3, 46, .10), (-9, 37, .115), (-14, 27, .062), (-16, 17, .045), (-13.5, 8, .040)), G((22, 47, .10), (15, 38, .115), (9, 29, .07), (8, 21, .045), (11, 14, .040)), G((36, 40, .09), (36, 31, .10), (33, 22, .055), (36, 13, .045)),
            G((-27, 45, .10), (-34, 35, .11), (-40, 25, .07), (-42, 16, .05)), G((-40, 48, .10), (-49, 36, .12), (-55, 21, .08), (-57, 6, .06)), G((42, 41, .10), (47, 29, .11), (51, 16, .07), (55, 4, .055))]
    lines, r = brow + lines, np.r_[.042, .052, .036, .047, .055, .050, r]
    some, _ = cover(lines[:k + 6], 2 * r[:k + 6], 14, range(6), over=.05)
    got, _ = cover(lines, 2.4 * r, 47, some, over=.35)
    lines, r = [lines[i] for i in got], r[got]
    laid = settle(lines, r, vol, still=range(6))
    drawn = []
    for l, x in zip(laid, r):
        pitch = .122 * (x / .058) ** .6 * rng.uniform(.88, 1.2)
        drawn.append(helix(l, x, pitch, min(pitch * rng.uniform(.72, .86), .112), .044, rng, flat=.86, flip=0, start=(.5, 1, 1, 1, 1, 1, .95, rng.uniform(.5, .8))))
    # Where that leaves room, one lies coiled up
    gaps = holes(laid, r, rng, 24, .027)
    for a, e, wide in gaps:
        drawn.append(snail(a, e, min(wide * 1.25 + .028, .105), rng.uniform(1.5, 2.1), rng, up=float(vol(np.array([a]), np.array([e]))[0]) + .01, lean=rng.normal(size=3) * .22))
    # What one sees between them is hair too, close to the head and in the dark
    close = Volume([(a, e, h * (.72 if h > .06 else 1)) for a, e, h in lie(*low)], soft=.09, wave=2.2, seed=3)
    pads = []
    for l in laid[6:]:
        phi, el, _ = polar(l[::3])
        on = el > hairline(phi) + 1
        if on.sum() > 2:
            pads.append(lock([scalp().at(a, e, h) for a, e, h in np.c_[phi, el, np.maximum(close(phi, el), .004)][on]], .15, .03, taper=(.6, 1, 1, .8, .3), tone=.86, bed=.8, rib=.25))
    under = Curly(close, pads, fill=.013, knit=.03, size=.018)
    under.shade = ((0, .1), (.62, .86))  # any darker and it is a black hole under a light dye
    under = under.mesh(700, 60)[0]
    # The curls stand between it and the sky. Lit like the outside it would shine through them, a pale patch
    under = sunk(under, 1)
    afar = Curly(vol, [l for h in drawn for l in fused(h)], fill=.013, knit=.008, size=.018).mesh(3000, 1300)[1]
    afar = sunk(afar, np.interp(afar[3], (.6, .95), (1, 0)))  # from afar the hollows are one piece with the curls
    # The longest ones, beside the cheeks and at the nape, hang free and bounce
    free = []
    for s in (-1, 1):
        u = rng.uniform(-.03, .03, 6)
        free.append(ringlets((s * .50, 5.50, -.27), [(s * .55, 5.19 + u[0], -.31), (s * .55, 5.25 + u[1], -.20)], .046, .105, .082, rng, "Tail" + "RL"[s > 0]))
        free.append(ringlets((s * .36, 5.38, .22), [(s * .47, 5.13 + u[2], .16), (s * .38, 5.05 + u[3], .30)], .048, .11, .084, rng, "TailBack" + "RL"[s > 0]))
    free.append(ringlets((.02, 5.34, .36), [(-.12, 5.08, .44), (.04, 5.02, .45), (.17, 5.10, .42)], .048, .11, .084, rng, "TailNape"))
    crown = dict(name="TailCurls", hair=Ribbons(drawn, behind=[under[:2]], sides=7.1, seen=True), pivot=scalp().at(0, 90))
    out = {"open": dict(hair=Done(under, afar), tails=[crown] + free)}
    for fit in ("hat", "cap", "lid"):
        out[fit] = dict(hair=beneath(fit, lie), tails=free if fit != "lid" else [], budget=(1900, 420))
    return out


class Eared(Fit):
    """The same fit, with room for hair that lies over the ears: pressed as low as elsewhere, it would
    let the tips of them through."""

    def limit(self, p):
        by = np.clip(1.8 - np.abs(np.abs(polar(p)[0]) - 93) / 14, 0, 1) * np.clip(-self.rim(p) / .11, 0, 1) ** 1.5  # slowly, or it comes through a brim
        return super().limit(p) + .075 * by


def _brim(p):
    """How far something is outside the underside of a bucket hat's brim, which hangs close to the temples."""
    under = np.interp(-FITS["hat"].rim(p), [0, .04, .06, .08, .10, .12, .15, .2], [.021, .028, .036, .053, .066, .082, .16, .5])
    return scalp().near_gap(p)[0] - under


OVER = {"hat": Eared(HAT.rim, HAT.room, HAT.spring, _brim, HAT.keep, HAT.bare), "cap": Eared(*[getattr(FITS["cap"], k) for k in ("rim", "room", "spring", "wall", "keep", "bare")])}


class Shed(Curly):
    """What of the curls hangs out from under a hat."""

    def mesh(self, near, far, under=None, soften=None):
        k = next((k for k in OVER if under is FITS[k]), None)
        return super().mesh(near, far, OVER.get(k, under), soften)


def room(fit):
    """How high hair may be under each kind of hat. The shell of a helmet comes down over the ears and
    the nape, and is closest at the ears."""
    limit = OVER.get(fit, FITS[fit]).limit
    if fit != "lid":
        return limit
    return lambda p: np.minimum(limit(p), np.interp(np.abs(polar(p)[0]), [40, 60, 80, 100, 114, 180], [.04, .042, .028, .030, .062, .068]))


def beneath(fit, lie):
    """What shows of the curls below the edge of a hat: they start flat under it and spring open."""
    roof, edge, k = room(fit), FITS[fit].rim, .6 if fit == "lid" else 1
    rng = np.random.default_rng(23)
    vol = Bulk(lie(*np.array([.03, .02, .04, .045, .045, .04, .045, .02]) * k), lie(*[.03 * k] * 8), soft=.07, wave=2.2, seed=3)
    phi = np.r_[np.linspace(52, 308, 23), np.linspace(60, 300, 14)] + rng.uniform(-4, 4, 37)
    phi = (phi + 180) % 360 - 180
    els = np.arange(-45, 60, 1.5)
    root = [np.interp(.05, edge(np.array([scalp().at(a, e) for e in els])), els) for a in phi]
    long = np.arange(37) < 23
    lean = np.array([np.cross([0, 1, 0], scalp().at(a, e) - CORE) for a, e in zip(phi, root)]) * rng.uniform(-1.2, 1.2, 37)[:, None] + [0, -.8, 0]
    stop = np.interp(np.abs(phi), [0, 60, 100, 180], [5.42, 5.35, 5.26, 5.18]) + rng.uniform(-.05, .07, 37) + .07 * ~long + (.08 if fit == "lid" else 0)
    if fit == "lid":  # clear of the ears, which straps and pads need
        stop = np.where((np.abs(phi) > 70) & (np.abs(phi) < 108), 5.71, np.maximum(stop, np.where(np.abs(phi) < 80, 5.52, 0)))
    lines = fall(np.c_[phi, root], lean, np.where(long, .6, .42), np.where(long, .10, .15), rng, grow=.05, stop=stop, roof=roof)
    if fit != "lid":  # by chance alone the skin over the ear can stay bare
        over = np.array([(p, np.interp(.05, edge(np.array([scalp().at(p, e) for e in els])), els)) for p in (84, 94, 104, -84, -94, -104)])
        lines += fall(over, np.tile([0, -.8, .05], (6, 1)), np.array([.46, .40, .52, .50, .38, .44]), .16, rng, grow=.05, stop=np.array([5.36, 5.42, 5.28, 5.30, 5.44, 5.37]), roof=roof)
    # and what is seen in the opening of a cap, behind or in front
    a = {"cap": [(150, 14), (163, 20), (176, 16), (-172, 21), (-160, 13), (-149, 17), (170, 10), (-178, 11)], "hat": [(-32, 40), (-22, 46), (-12, 41), (-2, 47), (7, 41), (16, 47), (26, 40), (34, 44)], "lid": []}[fit]
    if a:
        lines += fall(np.array(a, float), rng.normal(size=(8, 3)) * [1, .2, 0], rng.uniform(.2, .3, 8) * (1 if fit == "cap" else .55), rng.uniform(.045, .075, 8), rng, roof=roof, shy=False)
    locks = []
    for k, line in enumerate(lines):
        size = rng.uniform(.8, 1.25)
        locks += coil(line, .047 * size, .135 * size * rng.uniform(.9, 1.3), .088 * size, .038, rng, roof=roof, start=.8, flat=.8)
    return Shed(vol, locks, fill=.013, knit=.008)


# ------------------------------------------------------------------ Afro

# Hair this full hides most of the sideburn: a short square one is left
AFRO = LINE.copy()
_burn = (AFRO[:, 0] > 55) & (AFRO[:, 0] < 80)
AFRO[_burn, 1] = np.interp(AFRO[_burn, 0], [55, 59, 64, 68, 73, 78], [8, 3, -5, -9, -8, 0])
PRESSED = AFRO.copy()  # and what a hat pushes down lies over the top of the ears
PRESSED[(AFRO[:, 0] > 65) & (AFRO[:, 0] < 104), 1] = -2.5


class Fleece(Curly):
    """Coils too small to follow one by one: softer, with short crimped strands."""

    fine = (2.6, 3.0)
    shade = ((0, .035, .075), (.42, .8, 1.22))


class Crowded(Volume):
    """A volume kept low by what is worn over it. roof(p): how high hair may be."""

    def __init__(self, points, roof, deep, most=9.0, **kw):
        super().__init__(points, **kw)
        phi, el = np.arange(-180, 181, 6), np.arange(-60, 91, 5)
        q = np.array([scalp().at(a, e) for a in phi for e in el])
        n = scalp().near_gap(q)[1]
        h = self(np.repeat(phi, len(el)), np.tile(el, len(phi)))
        for _ in range(3):  # the higher it stands the further it is from the edge
            h = np.minimum(np.minimum(h, most), roof(q + n * np.maximum(h, 0)[:, None]) * .8)
        a, e = np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij")
        cap = map_coordinates(h.reshape(len(phi), -1), [(a + 180) / 6, (e + 60) / 5], order=1, mode="nearest")
        self.top = np.minimum(self.grid, np.maximum(cap, .004))
        self.grid = np.where(self.top > .008, np.maximum(self.top - deep, .006), self.top)
        self.high = self.high * 0 + .04  # by the edge there is little to press

    def surface(self, phi, el):
        return self._read(self.top, phi, el)


def fleece(vol, count, rng, sizes=(.7, 1, 1.35), odds=(.36, .42, .22), rough=.017, least=.62, line=AFRO, shown=None):
    """Coils that lie in the surface of a volume, ends sunk, so that only their rings show. shown(p):
    leaves out those nobody sees."""
    at = spread(count, rng, lambda phi, el: el > hairline(phi, line) + np.interp(np.abs(phi), [50, 62, 110, 150], [8, 3, 3, 5]))
    q = np.array([scalp().at(a, e) for a, e in at])
    if shown is not None:
        at, q = at[shown(q)], q[shown(q)]
        count = len(q)
    n = scalp().near_gap(q)[1]
    size = rng.choice(sizes, count, p=odds) * rng.uniform(.88, 1.12, count)
    lump = rng.normal(size=(4, 3)) * 5
    high = vol.surface(*at.T) + (rng.normal(size=count) * rough + .010 * np.sin(q @ lump.T).sum(1) / 2) * np.clip(vol.surface(*at.T) / .12, 0, 1)
    size *= np.clip(high / .16, least, 1)
    brow = step(62 - np.abs(at[:, 0]), 0, 10) * step(52 - at[:, 1], 0, 12)  # over the forehead they stay short
    a = rng.normal(size=(count, 3))
    a -= n * (a * n).sum(1, keepdims=True)
    a /= np.linalg.norm(a, axis=1, keepdims=True)
    b = np.cross(n, a)
    r = .046 * size
    long, bend = rng.uniform(.11, .22, count) * size * (1 - .5 * brow), rng.uniform(-.35, .35, count)
    s = np.linspace(-1, 1, 7)[None, :, None]
    p = q[:, None] + a[:, None] * s * (long / 2)[:, None, None] + b[:, None] * s ** 2 * (bend * long)[:, None, None]
    g, m = scalp().near_gap(p.reshape(-1, 3))
    lie = high[:, None] - r[:, None] * (.7 + 1.1 * s[..., 0] ** 4)
    lie = np.maximum(lie.ravel(), .004)
    phi, el, _ = polar(p.reshape(-1, 3))
    lie -= (lie + .05) * step(hairline(phi, line) - el, -3, 2)  # past the hairline they go into the skin, not over it
    p = (p.reshape(-1, 3) + m * (lie - g)[:, None]).reshape(p.shape)
    locks = []
    for k in range(count):
        locks += coil(p[k], r[k], rng.uniform(.095, .13) * size[k], .072 * size[k], .038 * size[k] ** .5, rng, out=n[k], flat=1, start=1, open_=1, flip=0, core=.58, taper=(.9, 1, 1, 1, .9), tone=rng.uniform(.88, 1.06))
    return locks


def _middle(ring, rng):
    """From where in a flat ring one sees the most of it, and how much room there is: less than
    nothing when a side stays hidden."""
    nxt = np.roll(ring, -1, axis=0)
    cross = ring[:, 0] * nxt[:, 1] - ring[:, 1] * nxt[:, 0]
    mid = ((ring + nxt) * cross[:, None]).sum(0) / 3 / cross.sum() if cross.sum() > 1e-6 else ring.mean(0)
    along = (nxt - ring) / np.maximum(np.linalg.norm(nxt - ring, axis=1, keepdims=True), 1e-6)
    room = lambda q: ((q - ring)[:, 1] * along[:, 0] - (q - ring)[:, 0] * along[:, 1]).min()
    if room(mid) < .25 * np.linalg.norm(ring - mid, axis=1).mean():
        mid = max([mid, *(ring[rng.integers(0, len(ring), (60, 3))] * rng.dirichlet([1, 1, 1], 60)[:, :, None]).sum(1)], key=room)
    return mid, room(mid)


def _way(phi, el):
    a, e = np.radians(phi), np.radians(el)
    return np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], -1)


def _angles(d):
    return np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(np.clip(d[:, 1], -1, 1)))


class Cloud:
    """Hair too tightly coiled to follow one curl at a time, picked out to a round shape. The head is
    covered with tufts of three sizes, each a small dome of its own with a deep crease all round it;
    here and there the crease is shallow and two of them hang together. Laid out tuft by tuft, since
    creases this fine are lost when a solid is thinned out."""

    def __init__(self, count, seed, middle=(0, 5.835, -.155), size=(.765, .735, .785), line=LINE, over=.045, spare=.10, rough=.016, deep=.058):
        self.count, self.seed, self.middle, self.size, self.line = count, seed, np.array(middle), np.array(size), line
        self.spare, self.rough, self.deep, self.roof, self.gone = spare, rough, deep, None, None
        self.tall = .16  # where it stands so high its creases have their full depth
        # Its edge in section: up from the hairline, out over the skin and round to the full height
        self.low = np.radians(35)
        self.a = over / (1 - np.cos(self.low))
        self.c = self.a * np.cos(self.low)
        ph, el = np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij")
        d = _way(ph.ravel(), el.ravel())
        th = np.linspace(-180, 180, 1441)
        rim = _way(th, hairline(th, line, 1.4, seed))
        far = cKDTree(rim).query(d)[0].reshape(ph.shape) * .47
        x = np.where(el > hairline(ph, line, 1.4, seed), far, -far)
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

    def at(self, d, up=0):
        """The place on the smooth outside of the cloud that a direction stands for. The edge is longer
        than the skin below it, so it is given some of the room of the face and the neck."""
        into = self.into(d)
        s = np.clip((into + self.spare) / (self.c + self.spare), 0, 1)
        th = -self.low + s * (np.pi / 2 + self.low)
        q = d + self._inward(d) * (np.where(s < 1, self.c - self.a * np.cos(th) - into, 0) / .47)[:, None]
        q /= np.linalg.norm(q, axis=1, keepdims=True)
        phi, el = _angles(q)
        skin = map_coordinates(self.skin, [(phi + 180) / 3, (el + 90) / 3], order=1, mode="nearest")
        o, r = CORE - self.middle, self.size
        A, B, C = ((q / r) ** 2).sum(1), 2 * (q * o / r ** 2).sum(1), ((o / r) ** 2).sum() - 1
        out = (-B + np.sqrt(np.maximum(B * B - 4 * A * C, 0))) / 2 / A
        h = np.maximum(out - skin, .04) * (np.sin(th) + np.sin(self.low)) / (1 + np.sin(self.low))
        if self.roof:  # cut to run out into the neck: at full height its edge would be a shelf
            h = np.minimum(h, .045 + .5 * np.maximum(into + .02, 0))
        for _ in range(6 if self.roof else 0):  # the further it stands out the higher its roof may be
            h = np.minimum(h, self.roof(CORE + q * (skin + h)[:, None]) * .75)
        return CORE + q * (skin + h + up)[:, None], h

    def _seeds(self, rng, count):
        """Tufts, big ones first, each keeping the others at its own distance; and a row on either
        side of the edge, so that the hair ends between them."""
        d = rng.normal(size=(90000, 3))
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        x = self.into(d) + self.spare
        gap = .085 * (720 / count) ** .5
        # Spaced out on the cloud itself, not on the head: in front it stands out furthest over the edge,
        # and tufts spread evenly on the skin would be drawn long there
        P = self.at(d)[0]
        few = np.flatnonzero(x > .022)[:6000]
        off, k = cKDTree(d[few]).query(d[few], k=2)
        scale = np.sqrt(np.mean((np.linalg.norm(P[few] - P[few][k[:, 1]], axis=1) / off[:, 1]) ** 2))
        rim = [d[np.abs(x) < .006][0]]
        for q in d[np.abs(x) < .006]:
            if np.linalg.norm(np.array(rim) - q, axis=1).min() > gap * .8:
                rim.append(q)
        rim = np.array(rim)
        inn, wide = self._inward(rim), rng.uniform(.030, .050, len(rim))[:, None]
        unit = lambda q: q / np.linalg.norm(q, axis=1, keepdims=True)
        got, big, m = list(unit(rim + inn * wide)), [.8] * len(rim), len(rim)
        d, P = d[x > .022], P[x > .022] / scale
        size = .92 * (9 / count) ** .5
        lie = list(self.at(np.array(got))[0] / scale)
        for share, r in ((.13, 1.5), (.45, 1.0), (1, .72)):
            tree = cKDTree(np.array(lie))
            for q, o in zip(d[:int(12000 / r ** 2)], P):
                if len(got) >= count * share + m:
                    break
                near = [k for k in range(tree.n, len(got))] + tree.query_ball_point(o, size * 1.6)
                if all(np.linalg.norm(lie[k] - o) > size * (r + big[k]) * .5 * .92 for k in near):
                    got.append(q), big.append(r), lie.append(o)
            d, P = d[int(12000 / r ** 2):], P[int(12000 / r ** 2):]
        return np.array(got), np.array(big), unit(rim - inn * wide), m

    def _out(self, d):
        """Which way is out of the smooth cloud."""
        a = np.cross(d, [.31, .2, .93])
        a /= np.linalg.norm(a, axis=1, keepdims=True)
        b = np.cross(d, a)
        unit = lambda q: q / np.linalg.norm(q, axis=1, keepdims=True)
        x, y = (self.at(unit(d + w * .06))[0] - self.at(unit(d - w * .06))[0] for w in (a, b))
        n = np.cross(x, y)
        n = unit(n * np.sign((np.cross(a, b) * d).sum(1))[:, None])
        return n

    def _level(self, count, rings, deep):
        rng = np.random.default_rng(self.seed)
        inner, big, outer, m = self._seeds(rng, count)
        D = np.concatenate([inner, outer, [[0, -1, -.3], [0, -1, .3], [.3, -1, 0], [-.3, -1, 0], [0, -.1, -1]]])
        D /= np.linalg.norm(D, axis=1, keepdims=True)
        hull = ConvexHull(D)
        t = hull.simplices
        c = np.cross(D[t[:, 1]] - D[t[:, 0]], D[t[:, 2]] - D[t[:, 0]])
        flip = (c * D[t[:, 0]]).sum(1) < 0
        t[flip] = t[flip][:, ::-1]
        c /= np.linalg.norm(c, axis=1, keepdims=True)
        c *= np.sign((c * D[t[:, 0]]).sum(1))[:, None]
        # A crease point is moved towards the middle of its three tufts, so that no cell gets long
        mid = D[t].mean(1)
        mid /= np.linalg.norm(mid, axis=1, keepdims=True)
        c = c * .5 + mid * .5
        c /= np.linalg.norm(c, axis=1, keepdims=True)
        N = len(inner)
        rimmed = (t >= N).any(1) & (t < N).any(1)
        lump = rng.normal(size=(5, 3)) * 6
        roll = lambda d: np.sin(d @ lump.T).sum(1) / 2.2
        size = np.concatenate([np.where(np.arange(N) < m, .8, big), np.ones(len(D) - N)])
        low = -deep * np.interp(size[t].mean(1), [.7, 1, 1.4], [.36, .6, 1.05]) * rng.uniform(.55, 1.3, len(t))
        low = np.where(rng.uniform(size=len(t)) < .30, low * .3, low)
        # Dark only where it is deep: were every crease as dark as the next, the tufts would look like stones
        dark = np.interp(-low / deep, [.1, .3, .6, 1.1], [.98, .84, .62, .5])
        dark = 1 - (1 - dark) * (.55 if self.roof else 1)
        cp, h = self.at(c, 0)
        thick = np.clip(h / self.tall, .12, 1)
        away = self._out(c)
        cp += away * np.maximum((low + roll(c) * .012) * thick, -(.4 if self.roof else .7) * h)[:, None]
        # the crease along the hairline lies under the skin
        low = cp[rimmed]
        for _ in range(6):
            g = scalp().near_gap(low)[0]
            way = CORE - low
            low += way / np.linalg.norm(way, axis=1, keepdims=True) * np.maximum(g + .035, 0)[:, None]
        cp[rimmed] = low
        high, h = self.at(D[:N], 0)
        thick = np.clip(h / self.tall, .22, 1)
        away = self._out(D[:N])
        top = (rng.normal(size=N) * self.rough + roll(D[:N]) * .012 + .012 * (size[:N] - 1) + np.where((rng.uniform(size=N) < .25) & (size[:N] > 1.2), .018, 0)) * thick
        high += away * top[:, None]
        # The crease points round each tuft, from neighbour to neighbour
        turn = [{} for _ in range(N)]
        for k, tri in enumerate(t):
            for q in range(3):
                if tri[q] < N:
                    turn[tri[q]][tri[(q + 1) % 3]] = k, tri[(q + 2) % 3]
        side = []
        for x in turn:
            k, ring = next(iter(x)), []
            for _ in x:
                q, k = x[k]
                ring.append(q)
            side.append(np.array(ring))
        axes = []
        for i in range(N):
            a = np.cross(away[i], np.cross([.3, .8, .5], away[i]))
            a /= np.linalg.norm(a)
            axes.append((a, np.cross(away[i], a)))
        # The top of a tuft stands over its own foot, or its sides would fold over: a foot too crooked
        # for that is evened out
        for _ in range(12):
            bad = 0
            for i in range(N):
                q = cp[side[i]]
                a, b = axes[i]
                if _middle(np.c_[(q - high[i]) @ a, (q - high[i]) @ b], rng)[1] < .006:
                    bad += 1
                    move = (np.roll(q, 1, axis=0) + np.roll(q, -1, axis=0)) / 2 - q
                    cp[side[i]] += np.where(rimmed[side[i]], 0, .35)[:, None] * (move - np.outer(move @ away[i], away[i]))
            if not bad:
                break
        V, F, T, U, o = [], [], [], [], 0
        for i in range(N):
            k, ring, a, b, n = side[i], cp[side[i]], *axes[i], len(side[i])
            if self.gone and self.gone(ring).all():
                continue
            j = np.arange(n)
            mid, free = _middle(np.c_[(ring - high[i]) @ a, (ring - high[i]) @ b], rng)
            free = max(free, .002)
            foot = ring.mean(0)  # a tall tip on a small foot would be a thorn
            stand, most = high[i] - foot, (.42 if self.roof else .62 if big[i] <= 1.2 else .8) * np.linalg.norm(ring - foot, axis=1).mean()
            high[i] = foot + stand * min(1, most / max(np.linalg.norm(stand), 1e-9))
            mid = mid + rng.normal(size=2) * .14 * free
            tip = high[i] + a * mid[0] + b * mid[1]
            v, f, tone = [tip[None]], [], [np.array([1.1])]
            if rings and not self.roof and big[i] > 1.2:
                w = rng.uniform(.52, .68, n)[:, None]
                r1 = tip * (1 - w) + ring * w + away[i] * (deep * thick[i] * rng.uniform(.18, .42, n))[:, None]
                v += [r1, ring]
                tone += [np.full(n, 1.0), dark[k]]
                f = [np.c_[0 * j, 1 + j, 1 + (j + 1) % n], np.c_[1 + j, 1 + n + j, 1 + n + (j + 1) % n], np.c_[1 + j, 1 + n + (j + 1) % n, 1 + (j + 1) % n]]
            else:
                v.append(ring)
                tone.append(dark[k])
                f = [np.c_[0 * j, 1 + j, 1 + (j + 1) % n]]
            v, th = np.concatenate(v), rng.uniform(0, 6.28)
            x, y = (v - tip) @ a, (v - tip) @ b
            U.append(np.c_[(x * np.cos(th) + y * np.sin(th)) / GRAIN[0] * 1.9, (y * np.cos(th) - x * np.sin(th)) / GRAIN[1] * 5.5] + rng.uniform(0, 1, 2))
            V.append(v), F.append(np.concatenate(f) + o), T.append(np.concatenate(tone) * rng.uniform(.9, 1.1))
            o += len(v)
        v, f, tone, uv = np.concatenate(V), np.concatenate(F), np.concatenate(T), np.concatenate(U)
        # One surface to the light, though each tuft has points of its own
        _, first, inv = np.unique(np.round(v * 20000).astype(np.int64), axis=0, return_index=True, return_inverse=True)
        n = mk.normals(v[first], inv.ravel()[f])[inv.ravel()]
        out = (v - CORE) / np.linalg.norm(v - CORE, axis=1, keepdims=True)
        n = n + out * .8  # hair this fine has no faces: the creases are dark, the light runs on over them
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        return v, f, n, tone * mk.shade(v, n, [(v, f), (scalp().v, scalp().f)], rays=26, reach=.18, deep=.26, lift=.006), uv

    def pressed(self, fit, bare):
        """The same tufts under a hat: as low as it asks, full again below its edge, and none where
        nobody can look. bare(p): where one looks in."""
        out, rim = copy(self), FITS[fit].rim
        # Closer at the temples and over the ears, where it would stand out like a flap
        near = lambda p: np.interp(np.abs(polar(p)[0]), [50, 66, 100, 122], [.6, .38, .4, 1])
        # In the opening of a cap there is room for a ponytail: one tuft that took it all would be a horn
        limit = lambda p: np.where(rim(p) > 0, np.minimum(room(fit)(p), .06), room(fit)(p))
        out.roof, out.gone, out.tall = lambda p: np.maximum(limit(p) * near(p), np.where((rim(p) > .07) | (np.abs(polar(p)[0]) < 48), .026, .036)), lambda p: (rim(p) > .035) & ~bare(p), .09
        return out

    def mesh(self, near=None, far=None, under=None):
        return self._level(self.count, True, self.deep), self._level(int(self.count * (.155 if self.roof else .235)), False, self.deep * 1.5)


def afro():
    """Picked out to a soft round cloud of tufts, even all round the head. A hat presses it down, and
    below the edge of the hat it swells out again."""
    out = {"open": dict(hair=Cloud(790, 8, line=AFRO, spare=.16), budget=(6700, 1330))}
    bare = {"hat": lambda q: _FRONT(q) < 1.1, "cap": lambda q: (FITS["cap"].rim(q) < .3) & (q[:, 2] > .15), "lid": lambda q: np.zeros(len(q), bool)}
    for fit, many in (("hat", 578), ("cap", 530), ("lid", 725)):
        out[fit] = dict(hair=Cloud(many, 8, line=AFRO if fit == "lid" else PRESSED, over=.03, spare=.16).pressed(fit, bare[fit]), budget=(1900, 420))
    return out
