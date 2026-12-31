"""Hair that coils: loose curls and the afro.

Both are two things together. A shell close round the head carries the shape and the shade: a smooth
surface with soft swellings, over which the map of small coils runs, so wherever one looks there is
curled hair and never a bare cap. On the shell of the curls lie springs, one for each ringlet: a cord
wound so closely that its turns touch, thin where it grows out of the hair, round along its length
and running out to a tip. An afro has coils too small to model: there the shell is all of it.
"""
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import cKDTree
from hair import CORE, LINE, guide, hairline, polar, scalp, smooth, spline
import make as mk
from heads import step
from styles import FITS, links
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


# ------------------------------------------------------------------ one ringlet


def wander(rng, u, much, turns=1.6):
    """Slow drift about 1 along a curl."""
    a, b = rng.uniform(.6, 1.2, 2) * turns
    p, q = rng.uniform(0, 6.28, 2)
    return 1 + much * (.65 * np.sin(6.28 * a * u + p) + .35 * np.sin(6.28 * 2.3 * b * u + q))


def spring(axis, r, rng, pitch=1.65, wide=1.36, thick=.86, out=None, roof=None, tone=1.0, lies=True, slim=(.5, .85, 1, 1, 1, .95, .80, .45), cord=(.55, .9, 1, 1, 1, 1, .85, .35), hook=.3, flat=.94):
    """One ringlet: a round cord wound into a spring. axis: what it winds round; r: how far it reaches
    from there; pitch, wide, thick: studs a turn and the size of the cord, all as shares of r; slim, cord:
    how the spring and the cord thin out from root to tip; hook: how much the end turns up; lies: hair or
    skin hides its underside; roof(p): how high it may be there."""
    n = 240
    C = spline(axis, n)
    u = np.linspace(0, 1, n)
    long = np.linalg.norm(np.diff(C, axis=0), axis=1).sum()
    if out is None:
        d, y = scalp().near_gap(C)
        away = unit(C * [1, 0, 1] + [0, 0, .12])
        k = step(np.maximum(d - .2, (5.35 - C[:, 1]) * .8), 0, .14)[:, None]
        y = smooth(y * (1 - k) + away * k, 50)
    else:
        y = np.tile(np.asarray(out, float), (n, 1))
    C = C + y * (r * hook * 1.6 * np.clip((u - .72) / .28, 0, 1) ** 2)[:, None]
    t = unit(np.gradient(C, axis=0))
    y = unit(y - (y * t).sum(1, keepdims=True) * t)
    ramp = lambda row: np.interp(u, np.linspace(0, 1, len(row)), row)
    R = ramp(slim) * wander(rng, u, .10)
    if roof is not None:
        R = np.minimum(R, np.maximum(roof(C) * .45, .006) / r)
    k = ramp(cord) * np.minimum(1, R / ramp(slim) * 1.1)
    p = r * pitch * wander(rng, u, .16) * np.interp(u, [0, .7, 1], [1, 1, 1.12]) * np.clip(R, .75, 1)
    turn = np.r_[0, np.cumsum(long / (n - 1) / p[1:])]
    return dict(C=C, t=t, y=y * flat, x=np.cross(t, y) * rng.choice([-1, 1]), R=r * R * (1 - thick * .5), W=r * wide * k / 2, H=r * thick * k / 2, p=p, turn=turn + rng.uniform(), tone=tone * rng.uniform(.92, 1.08), lies=lies, tight=roof is not None)


class Springs:
    """Ringlets as they are meshed: the cord has three edges, but its normals are those of a round one,
    so each turn is smooth to the light. Takes the place of a Style."""

    # Where round the ringlet the cord has its corners, in turns from the side that faces out: fewer where nobody looks
    LYING, TIGHT, HANGING, AFAR = np.array([0, .13, .28, .5, .72, .87]), np.array([0, .16, .37, .63, .84]), np.arange(6) / 6, np.array([.12, .5, .88])

    def __init__(self, curls, others=(), far=True, reach=.30):
        self.curls, self.others, self.far, self.reach = curls, list(others), far, reach

    def _one(self, h, level, rng):
        ring, turn, n = self.HANGING if not h["lies"] else self.TIGHT if h["tight"] else self.LYING, h["turn"], len(h["turn"])
        fat = 1
        if level:  # from afar with half the turns, twice as wide
            ring, turn, fat = self.AFAR, turn[0] + (turn - turn[0]) * .55, 1.5
        a = (np.arange(np.floor(turn[0]), np.ceil(turn[-1]) + 1)[:, None] + ring).ravel()
        a = np.r_[turn[0], a[(a > turn[0] + .04) & (a < turn[-1] - .04)], turn[-1]]
        at, m = np.interp(a, turn, np.arange(n)), len(a)
        get = lambda x: np.stack([np.interp(at, np.arange(n), x[:, k]) for k in range(3)], 1) if x.ndim == 2 else np.interp(at, np.arange(n), x)[:, None]
        th = (a * 2 * np.pi)[:, None]
        x, y, t, R, W, H = (get(h[k]) for k in "xytRWH")
        e, ahead = y * np.cos(th) + x * np.sin(th), x * np.cos(th) - y * np.sin(th)
        p = get(h["C"]) + e * R
        ahead = unit(ahead * R * 2 * np.pi + t * get(h["p"]))
        s = np.cross(ahead, unit(e))
        s *= np.sign((s * t).sum(1))[:, None]
        e = unit(e + s * .35)  # each turn leans over the next
        s = unit(s - (s * e).sum(1, keepdims=True) * e)
        W = W * fat
        v = np.concatenate([p - e * H * .7 - s * W, p + e * H, p - e * H * .7 + s * W])
        nn = unit(np.concatenate([-s * .85 - e * .25, e, s * .85 - e * .25]))
        j = np.arange(m - 1)
        f = [g for k in range(3) for g in (np.c_[k * m + j, (k + 1) % 3 * m + j, (k + 1) % 3 * m + j + 1], np.c_[k * m + j, (k + 1) % 3 * m + j + 1, k * m + j + 1])]
        f = np.concatenate(f + [[(0, 2 * m, m), (m - 1, 2 * m - 1, 3 * m - 1)]])
        c = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
        if (c * nn[f].mean(1)).sum() < 0:
            f = f[:, ::-1]
        along = np.interp(at / (n - 1), [0, .15, .6, 1], [.78, .92, 1.0, 1.12])
        tone = np.outer([.74, 1.08, .66], along).ravel() * h["tone"]
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))] / GRAIN[1] + rng.uniform()
        o = rng.uniform()
        uv = np.concatenate([np.c_[o + k * W / GRAIN[0] * 1.3, run] for k in (-1, 0, 1)])
        return v, f, nn, tone, uv

    def mesh(self, near=None, far=None, under=None):
        out = []
        for level in (0, 1):
            if level and not self.far:
                out.append(None)
                continue
            rng = np.random.default_rng(3)
            bits = [self._one(h, level, rng) for h in self.curls]
            base = np.r_[0, np.cumsum([len(b[0]) for b in bits])]
            v, n, tone, uv = (np.concatenate([b[k] for b in bits]) for k in (0, 2, 3, 4))
            f = np.concatenate([b[1] + o for b, o in zip(bits, base)])
            sky = mk.shade(v, n, [(v, f), (scalp().v, scalp().f), *self.others], rays=30, reach=self.reach, deep=.36, lift=.010)
            out.append((v, f, n, tone * sky, uv))
        return out


class Done:
    """Finished levels in the place of a Style."""

    def __init__(self, *levels):
        self.levels = levels

    def mesh(self, near=None, far=None, under=None):
        return self.levels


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


# ------------------------------------------------------------------ Curls

PART = .13  # the parting, a little to one side

# Curls this long fall over the ears: from the temple the hair runs on below them to the nape
OVER_EARS = np.array([*LINE[LINE[:, 0] < 60], (62, -25), (65, -40), (70, -47), (82, -49), (100, -48), (118, -46), (150, -47), (180, -47)], float)


def flow(p, rng, stray=.25):
    """Away from the parting in front, out from the crown behind."""
    back = step(p[:, 2] + .2, 0, .25)[:, None]
    side = np.where(p[:, 0] > PART, 1.0, -1.0)[:, None]
    out = np.c_[p[:, 0] - .05, np.zeros(len(p)), p[:, 2] + .12]
    out /= np.maximum(np.linalg.norm(out, axis=1, keepdims=True), .05)
    d = (side * [1, 0, -.28]) * (1 - back) + out * back
    return d * .8 + rng.normal(size=(len(p), 3)) * [stray, 0, stray]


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
    ramp = np.clip(at * ds / .08, .1, 1)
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
        rest = (floor(phi, el) + R * np.interp(el, [48, 72], [1.5, .6])) * ramp
        x = x + move + n * (np.maximum(rest - g, 0) * .5 - np.maximum(g - rest - R * .9, 0) * .12 * (x[:, 1] > 5.5))[:, None]
        Y = X.copy()
        Y[who, at] = x
        soft = Y.copy()
        soft[:, 1:-1] += .2 * (Y[:, :-2] + Y[:, 2:] - 2 * Y[:, 1:-1])
        last = np.arange(len(lines)), many - 1
        soft[last] = Y[last]
        soft += (first - soft) * .05
        soft[:, 0] = root
        for k in range(1, K):
            d = soft[:, k] - soft[:, k - 1]
            soft[:, k] = soft[:, k - 1] + d / np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-9) * long[:, k - 1:k]
        X = np.where(gone > 0, X, soft)
    return [X[i, :many[i]] for i in range(len(lines))]


def hanging(at, ends, r, rng, name, links_=4, loose=.5):
    """A few ringlets that hang from one place and swing together."""
    at = np.array(at, float)
    curls = []
    for end in ends:
        end = np.array(end, float)
        a = at + rng.normal(size=3) * [.02, .01, .02]
        mid = (a + end) / 2 + (end - at) * [.35, 0, .35] + rng.normal(size=3) * [.012, 0, .012]
        size = r * rng.uniform(.85, 1.15)
        curls.append(spring([a, mid, end], size, rng, lies=False, flat=1, pitch=1.95))
    tip = np.mean(ends, 0)
    path = [at, (at + tip) / 2 + (tip - at) * [.35, 0, .35], tip]
    return dict(name=name, hair=Springs(curls), pivot=at, opts=dict(map="over_strands", chain=links(path, links_), loose=loose))


def lie(top, brow, back, low, nape, over, ear, temple):
    """The points of a Volume, by where they are on the head."""
    sides = [(90, 50), (-90, 50)], [(90, 15), (-90, 15)], [(62, 0), (-62, 0)]
    return [(0, 90, top), (0, 60, top), (0, 38, brow), (180, 60, back), (180, 20, back), (180, -20, low), (180, -42, nape)] + [(*q, x) for g, x in zip(sides, (over, ear, temple)) for q in g]


def curls():
    rng = np.random.default_rng(7)
    vol = Volume(lie(.14, .06, .125, .095, .05, .105, .07, .03), line=OVER_EARS, soft=.09, wave=2.2, seed=3)
    # In tiers from the crown down, each lying over the roots of the next: how high, how many, from which
    # angle on, how long
    roots, long = [], []
    for el, count, front, length in ((70, 5, 0, .36), (55, 8, 0, .40), (39, 9, 38, .42), (22, 9, 50, .40), (3, 7, 70, .34), (-14, 5, 80, .28)):
        for k in range(count):
            phi = 180 + (k + .5 + rng.uniform(-.3, .3) - count / 2) / count * 2 * (180 - front)
            roots.append(((phi + 180) % 360 - 180, el + rng.uniform(-7, 7)))
            long.append(length * rng.uniform(.8, 1.2))
    roots = np.array(roots)
    phi, el = roots.T
    P = np.array([scalp().at(a, e) for a, e in roots])
    r = (.055 + .008 * np.clip((el + 10) / 80, 0, 1)) * rng.choice([.82, .98, 1.12, 1.24], len(el))  # looser on top
    high = np.interp(el, [-40, 0, 40, 55, 70, 90], [.09, .13, .17, .14, .07, .06])
    stop = np.interp(np.abs(phi), [0, 60, 100, 180], [5.40, 5.33, 5.24, 5.17]) + rng.uniform(-.05, .08, len(el))
    lines = fall(roots, flow(P, rng, .42), long, high, rng, stop=stop, heavy=.16, sway=.45)
    # A few fall out over the forehead, on both sides of the parting, each in its own way
    G = lambda *q: guide(*q)[:, :3]
    brow = [G((-3, 46, .150), (-9, 37, .172), (-14, 27, .095), (-16, 17, .045), (-13.5, 8, .040)), G((22, 47, .150), (15, 38, .172), (9, 29, .106), (8, 21, .045), (11, 14, .040)), G((36, 40, .136), (36, 31, .150), (33, 22, .055), (36, 13, .045)),
            G((-27, 45, .150), (-34, 35, .164), (-40, 25, .106), (-42, 16, .050)), G((-40, 48, .150), (-49, 36, .179), (-55, 21, .080), (-57, 6, .060)), G((42, 41, .150), (47, 29, .164), (51, 16, .070), (55, 4, .055))]
    lines, r = brow + lines, np.r_[.044, .052, .042, .048, .054, .050, r]
    laid = settle(lines, r * .85, vol, still=range(6))
    drawn = [spring(l, x, rng, pitch=1.9) for l, x in zip(laid, r)]
    shell = Thatch(vol, tile=.95, swell=((.16, .014), (.08, .006)))
    near = shell.mesh(800)[0]
    crown = dict(name="TailCurls", hair=Springs(drawn, others=[near[:2]], far=False), still=True, opts=dict(map="over_strands", ears=True))
    # From afar the ringlets and what they lie on are one
    body = [lock(h["C"][::12], x * 2, x * 1.9, taper=(.6, 1, 1, .9, .4), up=h["y"][::12], rib=0, bed=.5) for h, x in zip(drawn, r)]
    a, b, n, *_ = Style(vol, body, fill=.013, knit=.02, size=.018).mesh(3000, 1000)[1]
    phi, el, _ = polar(a)
    rise = scalp().near_gap(a)[0] - np.maximum(vol(phi, el), 0)
    tone = np.interp(rise, (-.01, .05, .11), (.62, .9, 1.08)) * mk.shade(a, n, [(a, b), (scalp().v, scalp().f)], rays=26, reach=.3, deep=.4, lift=.012)
    afar = charted(a, b, n, tone, .5)
    # The longest ones, beside the cheeks and at the nape, hang free and bounce. Under a hat there are others beside the cheeks
    free, few = [], []
    for s in (-1, 1):
        u = rng.uniform(-.03, .03, 6)
        cheek = [(s * .55, 5.19 + u[0], -.31), (s * .55, 5.25 + u[1], -.20)]
        free.append(hanging((s * .48, 5.62, -.24), cheek, .048, rng, "Tail" + "RL"[s > 0]))
        few.append(hanging((s * .49, 5.50, -.25), cheek[1:], .050, rng, "Tail" + "RL"[s > 0]))
        for row in (free, few):
            row.append(hanging((s * .34, 5.43 if row is free else 5.38, .19), [(s * .47, 5.13 + u[2], .16), (s * .38, 5.05 + u[3], .30)], .050, rng, "TailBack" + "RL"[s > 0]))
    for row in (free, few):
        row.append(hanging((.02, 5.40 if row is free else 5.34, .30), [(-.10, 5.07, .44), (.11, 5.03, .44)], .050, rng, "TailNape"))
    out = {"open": dict(hair=Done(near, afar), map="over_coils", tails=[crown] + free)}
    for fit in ("hat", "cap", "lid"):
        out[fit] = beneath(fit, few if fit != "lid" else [])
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


def beneath(fit, free):
    """What shows of the curls below the edge of a hat: they start thin under it and spring open."""
    roof, edge = room(fit), FITS[fit].rim
    rng = np.random.default_rng(23)
    vol = Volume(lie(.05, .03, .08, .09, .05, .08, .07, .03), line=LINE if fit == "lid" else OVER_EARS, soft=.07, wave=2.2, seed=3)
    bare = FITS[fit].bare or (lambda p: np.zeros(len(p), bool))
    gone = lambda p: (edge(p) > .10) & ~bare(p) if fit != "lid" else edge(p) > .10
    shell = Thatch(vol, roof, tile=.95, swell=((.15, .014), (.08, .008)), tall=.06, gone=gone).mesh(460, 170 if fit != "lid" else 135)
    if fit == "lid":  # a helmet leaves room for small ones only, and only on the nape, clear of its straps
        drawn = []
        for a in (150, 159, 168, 177, -174, -165, -156):
            e, to = -33 + rng.uniform(-1, 1), rng.uniform(-6, 6, 2)
            line = guide((a, e, .020), (a + to[0], e - 8, .034), (a + to[1], e - rng.uniform(15, 21), .036))[:, :3]
            drawn.append(spring(line, rng.uniform(.030, .037), rng, pitch=1.8))
    else:  # ringlets all round, from just under the edge; the longer ones behind
        els = np.arange(-45, 60, 1.5)
        phi = np.r_[56, 68, 84, 103, 128, 156]
        phi = np.r_[phi, -phi - 3] + rng.uniform(-3, 3, 12)
        up = -.03 - .05 * np.tile([0, 1], 6)  # every other one grows lower and lies over its neighbours
        start = np.array([np.interp(u, edge(np.array([scalp().at(a, e) for e in els])), els) for a, u in zip(phi, up)])
        lean = np.array([np.cross([0, 1, 0], scalp().at(a, e) - CORE) for a, e in zip(phi, start)]) * rng.uniform(-1, 1, 12)[:, None] + [0, -.8, 0]
        stop = np.interp(np.abs(phi), [0, 60, 100, 180], [5.42, 5.35, 5.26, 5.18]) + rng.uniform(-.05, .07, 12)
        lines = fall(np.c_[phi, start], lean, np.full(12, .55), .12, rng, grow=.06, stop=stop, roof=roof)
        drawn = []
        for l, r in zip(lines, rng.uniform(.050, .062, 12)):
            l = l[np.argmax(np.r_[roof(l) * .45 > r * .6, True]):]  # where it is lower than that the shell is all there is
            if len(l) > 6:
                drawn.append(spring(l, r, rng, roof=roof, pitch=1.8))
    return dict(hair=Done(*shell), map="over_coils", tails=[dict(name="TailCurls", hair=Springs(drawn, others=[shell[0][:2]]), still=True, opts=dict(map="over_strands", **({} if fit == "lid" else {"ears": True})))] + free)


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
