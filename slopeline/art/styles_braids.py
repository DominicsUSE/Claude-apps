"""Braided hair: one builder for a three-strand weave, and the styles made of it."""
import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
from scipy.spatial import cKDTree
import make as mk
from hair import CORE, guide, hairline, scalp, smooth, spline
from heads import step
from human import above_hat
from tress import GRAIN, Style, Volume, combed, lock
from styles import CAP_GAP, NAPE, links, tie
from styles_curly import fronted

FINE = .0105  # studs between two samples along a strand: it winds too tightly for the usual step


def along(path, gap=FINE):
    """A curve through points with evenly spaced samples, and its direction."""
    p = spline(path, max(int(np.linalg.norm(np.diff(spline(path, 60), axis=0), axis=1).sum() / gap), 8))
    t = np.gradient(p, axis=0)
    return p, t / np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)


def weave(path, size, up, pitch=2.5, phase=0.0, tone=1.0, seed=0, fat=1.0, start=1.0):
    """Three strands that pass over and under each other along a path. size: half its width, along
    the path; up: which way its flat face looks, along the path; pitch: length of one full turn in
    widths, so a braid that gets thinner gets finer too. Returns the three locks."""
    rng = np.random.default_rng(seed)
    C, t = along(path)
    m = len(C)
    u = np.linspace(0, 1, m)
    r = np.interp(u, np.linspace(0, 1, np.size(size)), np.atleast_1d(size))
    up = np.atleast_2d(np.asarray(up, float))
    n = np.stack([np.interp(u, np.linspace(0, 1, len(up)), up[:, k]) for k in range(3)], 1)
    n = smooth(n, 6)
    n -= (n * t).sum(1, keepdims=True) * t
    n /= np.linalg.norm(n, axis=1, keepdims=True)
    side = np.cross(t, n)
    ds = np.linalg.norm(np.diff(C, axis=0), axis=1)
    turn = 2 * np.pi * np.r_[0, np.cumsum(ds / (pitch * 2 * (r[1:] + r[:-1]) / 2))] + phase
    out = []
    for k in range(3):
        a = turn + 2 * np.pi * k / 3
        p = C + side * (np.sin(a) * .54 * r)[:, None] + n * (np.sin(2 * a) * .33 * r)[:, None]
        way = np.gradient(p, axis=0)
        way /= np.linalg.norm(way, axis=1, keepdims=True)
        lean = np.radians(48) * np.cos(a)  # the back of a strand turns with it round the edge of the braid
        b = side * np.cos(lean)[:, None] + n * np.sin(lean)[:, None]
        b -= (b * way).sum(1, keepdims=True) * way
        b /= np.linalg.norm(b, axis=1, keepdims=True)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))]
        own = rng.uniform(.95, 1.05)
        out.append(dict(p=p, t=way, n=b, s=np.cross(way, b), a=r * .50 * fat * rng.uniform(.96, 1.04), b=r * .40 * fat, tone=tone * own * (.97 + .07 * np.abs(np.sin(2 * a))), u=run,
                        rib=np.full(m, .10), beat=np.full(m, rng.uniform(1.2, 1.7)), ph=np.full(m, rng.uniform(0, 6.28)), off=np.full(m, rng.uniform(0, 1))))
    return out


def tuft(at, way, up, r, long, seed, count=6, flare=1.25):
    """The loose end below a band: a small brush that opens a little and closes again."""
    rng = np.random.default_rng(seed)
    way = np.array(way) / np.linalg.norm(way)
    a = np.array(up, float) - np.dot(up, way) * way
    a /= np.linalg.norm(a)
    b = np.cross(way, a)
    out = [lock([at - way * .02, at + way * long * .35, at + way * long * .7], r * 1.5, r * 1.3, taper=(.7, 1.1, 1, .5), up=a, tone=.92, rib=0, bed=.5)]
    for k in range(count):
        th = 2 * np.pi * (k + rng.uniform(-.2, .2)) / count
        o = a * np.cos(th) + b * np.sin(th)
        end = long * rng.uniform(.8, 1.08)
        p = [at - way * .02 + o * r * .35, at + way * end * .3 + o * r * .62 * flare, at + way * end * .68 + o * r * .58 * flare, at + way * end + o * r * .16 + b * rng.uniform(-.2, .2) * r]
        out.append(lock(p, r * 1.15, r * .72, taper=(.8, 1, 1.05, .9, .62, .14), up=o, tone=rng.uniform(.96, 1.08), root=.88, bed=.45))
    return out


def even(rows, n=8):
    """Guides with any number of points, each brought to n evenly spaced ones."""
    out = []
    for r in rows:
        g = guide(*r)
        s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(g[:, :3], axis=0), axis=1))]
        out.append(np.c_[spline(g[:, :3], n), np.interp(np.linspace(0, s[-1], n), s, g[:, 3])])
    return out


def dots(lines):
    """Lines on the scalp as a tree of directions seen from the middle of the skull."""
    d = np.concatenate([np.asarray(l, float) for l in lines]) - CORE
    return cKDTree(d / np.linalg.norm(d, axis=1, keepdims=True))


class Parted(Volume):
    """Hair that lies down to the skin at its partings as it does at the hairline."""

    floor = .85

    def __init__(self, points, lines, near=.10, **kw):
        super().__init__(points, **kw)
        ph, el = np.radians(np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij"))
        d = np.stack([np.sin(ph) * np.cos(el), np.sin(el), -np.cos(ph) * np.cos(el)], -1)
        x = np.clip(dots(lines).query(d.reshape(-1, 3))[0].reshape(ph.shape) * .47 / near, 0, 1)
        self.grid = np.minimum(self.grid, .008 + (self.high - .008) * np.sqrt(1 - (1 - x) ** 2))


def tidied(v, f):
    """A cut mesh without slivers, each drawn together along its shortest side so that no hole is
    left, and without the crumbs that a cut leaves lying."""
    v = v.copy()
    for _ in range(6):
        _, first, key = np.unique(np.round(v * 4000).astype(np.int64), axis=0, return_index=True, return_inverse=True)
        key = key.ravel()
        v = v[first][key]
        k = key[f]
        f = f[(k[:, 0] != k[:, 1]) & (k[:, 1] != k[:, 2]) & (k[:, 2] != k[:, 0])]
        thin = f[np.linalg.norm(np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), axis=1) < 1e-6]
        if not len(thin):
            break
        for t in thin:
            i = min(range(3), key=lambda i: np.linalg.norm(v[t[i]] - v[t[i - 1]]))
            v[key == key[t[i]]] = v[t[i - 1]]
    k, m = key[f], len(f)  # what holds on to the rest by a corner only is a crumb too
    side, many = np.unique(np.sort(np.concatenate([k[:, [0, 1]], k[:, [1, 2]], k[:, [2, 0]]]), 1), axis=0, return_inverse=True, return_counts=True)[1:]
    pair = np.argsort(side.ravel(), kind="stable")
    pair = pair[many[side.ravel()[pair]] == 2].reshape(-1, 2) % m
    body = connected_components(coo_matrix((np.ones(len(pair)), pair.T), shape=(m, m)), directed=False)[1]
    return v, f[np.bincount(body)[body] > .02 * m]


def parted(level, lines, wide=.0065, deep=.05):
    """Partings cut into a finished mesh, exactly along lines on the scalp: a cut made in the solid
    turns ragged when that is thinned out. The two edges are turned down into the skin. lines: points
    on the scalp, or (points, half its width from end to end)."""
    v, f, n, tone, uv = level
    lev = (v, f, n, tone[:, None], uv)
    for line in lines:
        P, w = line if isinstance(line, tuple) else (line, wide)
        P = spline(P, max(int(np.linalg.norm(np.diff(P, axis=0), axis=1).sum() / .01), 6))
        w = np.interp(np.linspace(0, 1, len(P)), np.linspace(0, 1, np.size(w)), np.atleast_1d(w))
        T = np.gradient(P, axis=0)
        T /= np.linalg.norm(T, axis=1, keepdims=True)
        side = np.cross(T, scalp().near_gap(P)[1])
        side /= np.linalg.norm(side, axis=1, keepdims=True)
        tree = cKDTree(P)

        def off(q):
            """How far to the side of the line, and how wide the cut is there: less than nothing past
            its ends, and deep in the skin, where the roots hold both sides together."""
            k = tree.query(q)[1]
            d = q - P[k]
            past = np.maximum(np.where(k == 0, -(d * T[0]).sum(1), 0), np.where(k == len(P) - 1, (d * T[-1]).sum(1), 0))
            return (d * side[k]).sum(1), w[k] - np.where(past > .004, past * 6 + .1, 0) - np.clip(-5 - scalp().near_gap(q)[0] / .01, 0, 1) * .1
        near = tree.query(lev[0])[0] < .16
        some = near[lev[1]].any(1)
        rest, part = mk.pick(lev, ~some), mk.pick(lev, some)
        for sign in (1, -1):
            x, h = off(part[0])
            part = mk.isocut(part, x * sign - h)[0]
        x, h = off(part[0][part[1]].mean(1))
        part = mk.pick(part, np.abs(x) > h)
        lev = mk.join([rest, part])
    v, f, n, tone, uv = lev
    _, ids, inv = np.unique(np.round(np.c_[v, n, tone, uv] * 5000).astype(np.int64), axis=0, return_index=True, return_inverse=True)
    v, n, tone, uv = v[ids], n[ids], tone[ids, 0], uv[ids]
    f = inv.ravel()[f]
    v, f = tidied(v, f)
    # Every edge the cuts have left goes down into the skin
    key = np.unique(np.round(v * 5000).astype(np.int64), axis=0, return_inverse=True)[1].ravel()[f]
    e, o = np.concatenate([key[:, [0, 1]], key[:, [1, 2]], key[:, [2, 0]]]), np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]])
    _, back, many = np.unique(np.sort(e, 1), axis=0, return_inverse=True, return_counts=True)
    g, m = scalp().near_gap(v)
    rim = o[(many[back.ravel()] == 1)]
    rim = rim[g[rim].max(1) > -.03]
    ids, inv = np.unique(rim.ravel(), return_inverse=True)
    inv = inv.reshape(-1, 2) + len(v)
    f = np.concatenate([f, np.c_[rim[:, 1], rim[:, 0], inv[:, 0]], np.c_[rim[:, 1], inv[:, 0], inv[:, 1]]])
    return np.r_[v, v[ids] - m[ids] * (np.maximum(g[ids], 0) + deep)[:, None]], f, np.r_[n, n[ids]], np.r_[tone, tone[ids] * .6], np.r_[uv, uv[ids]]


class Combed(Style):
    """A Style with partings."""

    def __init__(self, *a, lines=(), wide=.0065, afar=False, **kw):
        super().__init__(*a, **kw)
        self.lines, self.wide, self.afar = lines, wide, afar

    def mesh(self, near, far, under=None, **kw):
        a, b = super().mesh(int(near * (.85 if under and self.lines else .985)), int(far * (.97 if self.afar and not under else 1)), fronted(under), **kw)  # a cut adds some
        return [parted(a, self.lines, self.wide), parted(b, self.lines, self.wide) if self.afar and under is None else b]


def twinbraids():
    """Parted down the middle from the forehead to the nape, each half combed down behind the ear
    and plaited tight from there, over the shoulder and down the chest."""
    back = np.radians(np.arange(24, 232, 1.0))  # round the middle of the head, and nobody parts hair with a ruler
    slip = .008 * np.sin(back * 3.1) + .004 * np.sin(back * 7 + 1)
    middle = np.array([scalp().at(np.degrees(np.arctan2(x, np.cos(b))), np.degrees(np.arcsin(np.sin(b) / np.hypot(1, x)))) for x, b in zip(slip, back)])
    closed = np.r_[np.full(22, .0075), .005, 0]  # the hair of both sides meets again at the nape
    vol = Parted([(0, 90, .05), (0, 40, .036), (30, 60, .062), (-30, 60, .06), (70, 45, .062), (-70, 45, .06), (90, 15, .045), (-90, 15, .045), (180, 60, .055), (180, 15, .05), (180, -35, .013),
                  (125, 25, .066), (-125, 25, .064), (125, -10, .055), (-125, -10, .055), (118, -28, .05), (-118, -28, .05), (62, 0, .012), (-62, 0, .012)], [middle], soft=.09, seed=12)

    def plaited(lid):
        """Hair combed to both sides, and the two plaits. Under a helmet they start lower, against
        the neck, to come out below its edge without touching it."""
        locks, tails = [], []
        for s in (1, -1):
            T = scalp().at(s * 118, -33, .052) if not lid else scalp().at(s * 122, -40, .032)
            k = (1 if s > 0 else .96) * (.7 if lid else 1)
            foot = [T + [0, .02, -.004], T + [s * .03, -.055, -.004]] if not lid else [T + [0, .02, 0], (s * .324, 5.32, .03)]
            q = lambda *r: [(s * a, e, u * k) for a, e, u in r] + [("at", *p) for p in foot]
            rows = [q((1.6, 31.8, .004), (20, 32, .02), (38, 29.3, .026), (51, 18, .03), (62, 9, .034), (80, 9, .04), (98, 4, .045), (110, -12, .05)),
                    q((1.6, 40, .004), (28, 41, .04), (52, 31, .05), (74, 20, .055), (95, 10, .06), (109, -8, .06)),
                    q((1.8, 56, .005), (38, 53, .055), (70, 38, .062), (94, 20, .066), (109, -2, .066)),
                    q((3, 78, .006), (62, 67, .06), (91, 42, .066), (106, 15, .07)),
                    q((175, 80, .006), (122, 66, .06), (113, 38, .068), (114, 9, .07)),
                    q((178.6, 58, .006), (146, 50, .055), (128, 28, .064), (120, 2, .068)),
                    q((179, 30, .005), (152, 25, .05), (135, 9, .06), (123, -9, .064)),
                    q((179, 5, .004), (156, 1, .042), (139, -10, .050), (126, -22, .06)),
                    q((179, -18, .003), (158, -20, .028), (141, -26, .038), (128, -30, .05)),
                    q((178.6, -36, .002), (160, -35, .010), (144, -35, .020), (129, -34, .042)),
                    q((178, -46, .000), (161, -43.5, .002), (146, -40.5, .008), (131, -37, .030))]
            locks += combed(even(rows), 24, .115, np.array([.014, .028, .036, .036, .034, .03]), 90 + s, jitter=.007, length=(1, 1), vary=.13, m=12, taper=(.6, .95, 1.05, 1, .85, .62, .5, .3), bed=.5, root=.9, tip=.9)
            end_ = [(s * .465, 4.735, -.545), (s * .437, 4.51, -.655), (s * .41, 4.31, -.715)]
            if lid:
                # It starts inside the hair, or one sees a cut end on the neck, and is as thick as shell and neck allow
                body = [(s * .325, 5.50, .040), (s * .318, 5.43, .034), (s * .278, 5.34, .026), (s * (.243 + .004 * s), 5.24, .016), (s * (.262 + .004 * s), 5.13, .0), (s * .314, 5.055, -.05), (s * .372, 5.01, -.145), (s * .432, 4.965, -.26), (s * .460, 4.875, -.39), *end_]
                size = (.030, .043, .049, .050, .055, .068, .080, .087, .090, .088, .078, .065)
            else:
                body = [T + [-s * .045, .05, .01], T + [s * .012, -.045, -.004], (s * .435, 5.24, -.055), (s * .472, 5.095, -.18), (s * .487, 4.935, -.36), *end_]
                size = (.05, .080, .090, .092, .090, .084, .076, .064)
            face = [(s * 1, .1, .2)] * 3 * lid + [(s * .8, .2, .6), (s * .9, 0, .5), (s * 1, .1, 0), (s * .9, .2, -.5), (s * .5, .3, -.9), (s * .25, 0, -1), (s * .2, 0, -1)]
            three = weave(body, size, face, pitch=2.15, phase=.4 * s, seed=5 + s)
            P, t = along(body)
            end, way = P[-1], t[-1]
            brush = tuft(end + way * .012, way, (s * .2, 0, -1), .058, .20, 95 + s)
            # Under a helmet it swings from the edge of the shell on, and its first joint lies clear of the neck
            top = [[s * (.273 + .004 * s), 5.13, .0], *links(body[7:-1] + [end - way * .06], 5)[:4]] if lid else links(body[:-1] + [end - way * .06], 6)[:5]
            bones = [*top, *links([end - way * .10, end + way * .2], 2)]
            name = "Left" if s < 0 else "Right"
            at = (s * .294, 5.36, .022) if lid else body[0]  # where the neck of a head decides how far it moves in
            tails += [dict(name="Tail" + name, hair=Style(None, three + brush, size=.010, fill=.012), budget=(1290, 290), pivot=at, opts=dict(map="over_strands", chain=bones, loose=.6, thick=.125)),
                      dict(name="Tie" + name, role="tie", hair=tie(end, way, .053, .05), budget=(200, 50), pivot=at, opts=dict(color="C9574A", chain=bones, link=len(bones) - 1, thick=.125))]
        return locks, tails

    def made(lid=False):
        locks, tails = plaited(lid)
        return dict(hair=Combed(vol, locks, lines=[(middle, closed)], afar=True, fill=0, trim=True), tails=tails)
    return {"open": made(), "lid": made(True)}


# ------------------------------------------------------------------ thin braids

class Plaits:
    """Thin braids, dozens to a head: a weave this fine is lost when a solid is thinned out to a few
    thousand triangles, so its links are laid out one by one. The face of a braid is two columns of
    plump links that lean in to the middle and tuck under each other, the way three strands show;
    its back is plain. Takes the place of a Style in a tail."""

    def __init__(self, rows, link=2.95, deep=.8, lying=False):
        """rows: dicts of path, r (half the width, along the path), up (which way the face looks,
        along the path; away from the head when left out), tone, seed. link: length of one link in
        half widths; lying: they lie on the head, so their backs are flat and their ends hidden."""
        self.rows, self.link, self.deep, self.lying = rows, link, deep, lying

    def _frame(self, row):
        C, t = along(row["path"], .012)
        u = np.linspace(0, 1, len(C))
        up = np.asarray(row["up"], float) if row.get("up") is not None else outward(C)
        n = smooth(np.stack([np.interp(u, np.linspace(0, 1, len(up)), up[:, k]) for k in range(3)], 1), 8)
        n -= (n * t).sum(1, keepdims=True) * t
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(C, axis=0), axis=1))]
        w = np.interp(u, np.linspace(0, 1, np.size(row["r"])), np.atleast_1d(row["r"]))

        def put(at, x, z):
            """at: studs along; x, z: across and out of the face, in half widths and depths."""
            g = lambda a: np.stack([np.interp(at, s, a[:, k]) for k in range(3)], -1)
            r = np.interp(at, s, w)[..., None]
            m, k = g(n), g(np.cross(t, n))
            over = np.maximum(at - s[-1], 0)[..., None] * t[-1] + np.minimum(at, 0)[..., None] * t[0]
            return g(C) + over + k * np.asarray(x)[..., None] * r + m * np.asarray(z)[..., None] * r * self.deep, m, g(t)
        return put, s[-1], w

    def _near(self, row):
        put, S, w = self._frame(row)
        rng = np.random.default_rng(row.get("seed", 0))
        lean, plump, top = .55, *((.94, .78) if self.lying else (1.02, 1.0))
        J = max(int(round(S / (self.link * w.mean()) - .5 - lean)), 2)
        L = S / (J + .5 + lean)
        j = np.arange(J + 1)
        vary = lambda k: rng.uniform(-.05, .05, k)
        # Where links meet at the left and right edge, their bulges, the middle line, their crests, the spine of the back
        rows = [put(j * L, -.78 + vary(J + 1), np.full(J + 1, -.34)), put((j + .5) * L, .78 + vary(J + 1), np.full(J + 1, -.34)),
                put((j[:-1] + .5) * L, -plump + vary(J), np.full(J, -.02)), put((j[:-1] + 1) * L, plump + vary(J), np.full(J, -.02)),
                put((np.arange(2 * J + 2) / 2 + lean) * L, np.tile([-.15, .15], J + 1), np.full(2 * J + 2, .42)),
                put((j[:-1] + .5 + lean / 2) * L, -.47 + vary(J), top + vary(J)), put((j[:-1] + 1 + lean / 2) * L, .47 + vary(J), top + vary(J)),
                put((j + .25) * L, np.zeros(J + 1), np.full(J + 1, -.80))]
        P = np.concatenate([q[0] for q in rows])
        N = np.concatenate([q[1] for q in rows])
        T = np.concatenate([q[2] for q in rows])
        o = np.cumsum([0] + [len(q[0]) for q in rows])
        OL, OR, EL, ER, M, PL, PR, B = [(lambda k: (lambda i: int(o[k] + i)))(k) for k in range(8)]
        shade_ = np.concatenate([np.full(J + 1, .62), np.full(J + 1, .62), np.full(J, .86), np.full(J, .86), np.full(2 * J + 2, .55), np.full(J, 1.1), np.full(J, 1.1), np.where(j % 2, .95, .75)])
        out = []  # corners, axis of the hair, group
        g = 0
        for i in range(J):
            for loop, top, d in (([OL(i), EL(i), OL(i + 1), M(2 * i + 2), M(2 * i + 1), M(2 * i)], PL(i), 1), ([OR(i), ER(i), OR(i + 1), M(2 * i + 3), M(2 * i + 2), M(2 * i + 1)], PR(i), -1)):
                a = P[loop[3]] - P[loop[0]]
                out += [((*(loop[k], loop[(k + 1) % 6])[::d], top), a, g) for k in range(6)]
                g += 1
        flat = g
        rims = [x for i in range(J) for x in (OL(i), EL(i))] + [OL(J)], [x for i in range(J) for x in (OR(i), ER(i))] + [OR(J)]
        for i in range(J):
            a, m, b = rims[0][2 * i:2 * i + 3]
            c, k, d = rims[1][2 * i:2 * i + 3]
            if self.lying:
                back = [(a, c, m), (c, k, m), (m, k, b), (k, d, b)]
            else:
                p, q = B(i), B(i + 1)
                back = [(a, p, m), (m, p, b), (b, p, q), (c, k, p), (k, q, p), (k, d, q)]
            out += [(t, T[a], flat + (0 if self.lying or n < 3 else 1)) for n, t in enumerate(back)]
        g += 1
        f = np.array([x[0] for x in out])
        # The two ends: what is still open there is closed on one point, or on a short brush
        e = {}
        for t in f:
            for a, b in zip(t, np.roll(t, -1)):
                e[(a, b)] = 1
        rest = dict((b, a) for a, b in e if (b, a) not in e)
        P, N, T, shade_ = list(P), list(N), list(T), list(shade_)
        while rest:
            ring = [next(iter(rest))]
            while ring[-1] in rest:
                ring.append(rest.pop(ring[-1]))
            ring = ring[:-1]
            mid = np.mean([P[k] for k in ring], 0)
            last = np.linalg.norm(mid - P[M(2 * J + 1)]) < np.linalg.norm(mid - P[M(0)])
            way = T[M(2 * J + 1)] if last else -T[M(0)]
            g += 1
            r = w[-1] if last else w[0]
            if last and not self.lying:  # bound with thread, and a blunt little brush below that
                for wide, on, dark in ((.62, .45, .42), (.80, 1.35, 1.05)):
                    new = []
                    for k in ring:
                        d = P[k] - mid
                        d -= (d @ way) * way
                        P.append(mid + d / max(np.linalg.norm(d), 1e-9) * r * wide + way * r * on)
                        N.append(N[k]), T.append(way), shade_.append(dark)
                        new.append(len(P) - 1)
                    m = len(ring)
                    for k in range(m):
                        a, b, c, d = ring[k], ring[(k + 1) % m], new[k], new[(k + 1) % m]
                        out += [((a, b, d), way, g), ((a, d, c), way, g)]
                    ring = new
                    g += 1
                mid = mid + way * r * 1.35
            P.append(mid + way * r * (.18 if last else .5))
            N.append(way), T.append(way), shade_.append(.8 if last else .6)
            out += [((ring[k], ring[(k + 1) % len(ring)], len(P) - 1), way, g) for k in range(len(ring))]
        return self._finish(row, np.array(P), np.array(N), np.array(shade_), out, rng)

    def _finish(self, row, P, N, shade_, out, rng):
        f = np.array([x[0] for x in out])
        axis, group = np.array([x[1] for x in out]), np.array([x[2] for x in out])
        if np.einsum("ij,ij->i", P[f[:, 0]], np.cross(P[f[:, 1]], P[f[:, 2]])).sum() < 0:
            f = f[:, ::-1]
        corner = np.stack([f.ravel(), np.repeat(group, 3)], 1)
        ids, first, inv = np.unique(corner, axis=0, return_index=True, return_inverse=True)
        v, tri = P[ids[:, 0]], inv.reshape(-1, 3)
        fn = np.cross(v[tri[:, 1]] - v[tri[:, 0]], v[tri[:, 2]] - v[tri[:, 0]])
        n = np.zeros_like(v)
        mid = np.zeros_like(v)
        many = np.zeros(len(v))
        for k in range(3):
            np.add.at(n, tri[:, k], fn)
            np.add.at(mid, tri[:, k], v[tri].mean(1))
            np.add.at(many, tri[:, k], 1)
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
        mid = v - mid / many[:, None]
        n += .55 * mid / np.maximum(np.linalg.norm(mid, axis=1, keepdims=True), 1e-9) * (many < 5)[:, None]  # links are round to the edge
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        a = axis[np.repeat(np.arange(len(f)), 3)[first]]
        a = a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)
        b = np.cross(N[ids[:, 0]], a)
        off = rng.uniform(0, 1, (group.max() + 1, 2))[ids[:, 1]]
        uv = np.c_[(v * b).sum(1) / GRAIN[0], (v * a).sum(1) / GRAIN[1]] + off
        return v, tri, n, shade_[ids[:, 0]] * row.get("tone", 1.0) * rng.uniform(.95, 1.05, group.max() + 1)[ids[:, 1]], uv

    def _far(self, row):
        """From afar: a three-sided rope that still wavers."""
        put, S, w = self._frame(row)
        rng = np.random.default_rng(row.get("seed", 0))
        m = max(int(S / (w.mean() * (7.5 if self.lying else 4.4))), 2) + 1
        at = np.linspace(0, S, m)
        way = np.where(np.arange(m) % 2, .22, -.22)
        P = np.concatenate([put(at, x + way, np.full(m, z))[0] for x, z in ((-.95, -.2), (0, .9), (.95, -.2))])
        N = np.concatenate([put(at, x + way, np.full(m, z))[1] for x, z in ((-.95, -.2), (0, .9), (.95, -.2))])
        T = put(at, 0 * at, 0 * at)[2]
        out = []
        for k in range(m - 1):
            for a, b in ((0, 1), (1, 2), (2, 0)):
                out += [((a * m + k, b * m + k, b * m + k + 1), T[k], 0), ((a * m + k, b * m + k + 1, a * m + k + 1), T[k], 0)]
        out += [((0, 2 * m, m), T[0], 0), ((m - 1, 2 * m - 1, 3 * m - 1), T[-1], 0)]
        return self._finish(row, P, N, np.tile(np.where(np.arange(m) % 2, .92, .8), 3), out, rng)

    def mesh(self, near=None, far=None, under=None):
        done = []
        for make in (self._near, self._far):
            v, f, n, tone, uv, base = [], [], [], [], [], 0
            for row in self.rows:
                a, b, c, d, e = make(row)
                v.append(a), f.append(b + base), n.append(c), tone.append(d), uv.append(e)
                base += len(a)
            v, f, n, tone, uv = (np.concatenate(x) for x in (v, f, n, tone, uv))
            sky = mk.shade(v, n, [(v, f), (scalp().v, scalp().f)], rays=26, reach=.36, deep=.36, lift=.006)
            done.append((v, f, n, tone * sky, uv))
        return done


class With:
    """A head of hair and the thin braids that are pinned to it, as one part."""

    def __init__(self, hair, plaits):
        self.hair, self.plaits = hair, plaits

    def mesh(self, near, far, under=None):
        more = self.plaits.mesh()
        some = self.hair.mesh(near - len(more[0][1]), far - len(more[1][1]), under)
        return [(np.concatenate([a[0], b[0]]), np.concatenate([a[1], b[1] + len(a[0])]), *(np.concatenate([x, y]) for x, y in zip(a[2:], b[2:]))) for a, b in zip(some, more)]


class Beads:
    """Smooth beads on the ends of braids: (place, direction, half width) for each."""

    def __init__(self, rows, long=2.2, sides=6):
        self.rows, self.long, self.sides = rows, long, sides

    def mesh(self, near=None, far=None, under=None):
        done = []
        for sides, turn in ((self.sides, (( -1, .74), (-.45, 1.0), (.45, 1.0), (1, .74))), (4, ((-1, .85), (1, .85)))):
            v, f, n, base = [], [], [], 0
            for at, way, r in self.rows:
                way = np.asarray(way, float) / np.linalg.norm(way)
                a = np.cross(way, [.3, .1, 1.0])
                a /= np.linalg.norm(a)
                b = np.cross(way, a)
                th = 2 * np.pi * np.arange(sides) / sides
                d = np.outer(np.cos(th), a) + np.outer(np.sin(th), b)
                for h, k in turn:
                    v.append(np.asarray(at) + way * h * r * self.long / 2 + d * r * k)
                    n.append(d + way * h * .8)
                v.append(np.asarray(at) + np.outer([-1, 1], way) * r * self.long / 2)
                n.append(np.outer([-1, 1], way))
                q = np.arange(sides)
                p = (q + 1) % sides
                for i in range(len(turn) - 1):
                    f += [np.c_[q + i * sides, p + i * sides, p + (i + 1) * sides] + base, np.c_[q + i * sides, p + (i + 1) * sides, q + (i + 1) * sides] + base]
                e = len(turn) * sides
                f += [np.c_[p, q, np.full(sides, e)] + base, np.c_[q + e - sides, p + e - sides, np.full(sides, e + 1)] + base]
                base += e + 2
            v, f, n = np.concatenate(v), np.concatenate(f), np.concatenate(n)
            if np.einsum("ij,ij->i", v[f[:, 0]], np.cross(v[f[:, 1]], v[f[:, 2]])).sum() < 0:
                f = f[:, ::-1]
            done.append((v, f, n / np.linalg.norm(n, axis=1, keepdims=True), np.ones(len(v))))
        return done


# ------------------------------------------------------------------ box braids

LOWER = (66, 81, 97, 120, 148, 180)  # upright partings of the lower half, on either side
ROW = .084  # studs from one row of the upper half to the next, at its edge


def half(phi):
    """The parting between the hair that is tied back and the hair that hangs."""
    return np.interp(np.abs(phi), [44, 52, 64, 90, 130, 180], [21, 18, 20, 23, 21, 16])


def hair_edge(phi):
    return float(hairline(np.array([phi]))[0])


def spoke(turn, aim):
    """From the edge of the upper half to the tie, the shortest way but for a slight bow: phi, el and
    how far it still is to the tie, in degrees. turn: the hour on the clock round the tie, nought for
    the middle of the forehead."""
    u = np.radians(np.arange(9, 140, .5))
    a = np.radians(turn) * (1 + .07 * np.sin(np.pi * np.clip((u - .3) / 1.6, 0, 1)))
    d = np.outer(np.cos(u), aim) + np.sin(u)[:, None] * (np.outer(np.cos(a), [0, aim[2], -aim[1]]) + np.outer(np.sin(a), [1, 0, 0]))
    phi, el = np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(d[:, 1]))
    out = np.flatnonzero(el < np.maximum(half(phi) - 1.5, np.where(np.abs(phi) < 60, hairline(phi), -90)))[0]
    return phi[:out][::-1], el[:out][::-1], np.degrees(u[:out])[::-1]


def hours(aim):
    """Where the rows stand on that clock, so that they are equally far apart where they begin."""
    t = np.arange(0, 181, 2.0)
    far = np.sin([np.radians(spoke(x, aim)[2][0]) for x in t]) * np.radians(2) * .5 / ROW
    c = np.r_[0, np.cumsum((far[1:] + far[:-1]) / 2)]
    c *= (np.floor(c[-1]) + .5) / c[-1]  # a parting, not a braid, ends in the middle of the nape
    at = np.interp(np.arange(int(c[-1]) + 1), c, t)
    return np.r_[-at[:0:-1], at]


def partings(which=LOWER):
    """The upright ones of the lower half, as they are cut below a hat. They stop just short of the
    hairline, where a few hairs always cross."""
    return [[scalp().at(s * p, e) for e in np.arange(half(p) + 1, (4 if p < 100 else hair_edge(p) + 1.5), -1.2)] for p in which for s in (1, -1) if p < 180 or s > 0]


def boxes():
    """The lower half, box by box: phi and el of the middle, and of its corners."""
    out = []
    x = (52, *LOWER)
    for s in (1, -1):
        for p0, p1 in zip(x[:-1], x[1:]):
            m = (p0 + p1) / 2
            foot, top = max(hair_edge(m), -30), half(m) - 3.5
            out.append((s * m, half(m) - 12 if m > 100 else (half(m) + foot) / 2, [(s * a, b) for a in (p0 + (5 if p0 == 52 else 1.5), m, p1 - 1.5) for b in (top, (top + foot) / 2, foot)]))
    return out


def combed_flat(corners, root, high=.010):
    """The hair of one square, drawn from its edges into the foot of its braid."""
    out = []
    end = scalp().at(*root, high)
    for k, c in enumerate(corners):
        if k == 4:
            continue
        a = scalp().at(*c, .004)
        a = a + (end - a) * .16
        out.append(lock([a, (a + end) / 2 + (end - scalp().at(*root)) * .12, end], .06, .010, taper=(.9, 1, .7), tone=.94, root=.9, tip=.92, bed=.6, rib=.2))
    return out


def outward(path):
    """Away from the skull, or from the spine further down."""
    p = np.asarray(path, float)
    n = scalp().gap(p)[1]
    away = p * [1, 0, 1] + [0, 0, .02]
    away /= np.maximum(np.linalg.norm(away, axis=1, keepdims=True), 1e-6)
    k = step((5.42 - p[:, 1:2]) * 1.0, 0, .12)
    return n * (1 - k) + away * k


class Under(Volume):
    """Hair combed flat, but under a hat there is a braid on top of it to press down as well."""

    floor = .8

    def full(self, phi, el):
        return Volume.full(self, phi, el) + .05


class Quilt:
    """The boxes of the lower half as one sheet that dives under the skin along every parting: that
    keeps them fine and straight. In each the hair is drawn from all sides to the foot of its braid."""

    def __init__(self, boxes, high=.022, wide=.0065, cone=.034):
        self.boxes, self.high, self.wide, self.cone = boxes, high, wide, cone

    def mesh(self, near=None, far=None, under=None):
        x = [52, *LOWER] + [360 - p for p in (52, *LOWER)[-2::-1]]
        middle = {round(p % 360): (p, e) for p, e, _ in self.boxes}
        cols, own = [], []
        for k, (a, b) in enumerate(zip(x[:-1], x[1:])):
            cols += [a] if k else [a - .01]
            cols += [(a, 1)] + [a + (b - a) * u for u in (.2, .4, .6, .8)] + [(b, -1)]
            own += [k] * 7
        cols.append(x[-1])
        own.append(len(x) - 2)
        down = (0, 1, .13, .28, .43, .58, .73, .88, 2, 3)  # shares of the way from the parting above to the hairline, but for the two rows at either end
        n = len(down)
        V, H = [], []
        for c, k in zip(cols, own):
            c, side = c if isinstance(c, tuple) else (c, 0)
            valley = not side and c in (x[k], x[k + 1], x[0] - .01)
            for r, u in enumerate(down):
                line = lambda p: (float(half((p + 180) % 360 - 180)), hair_edge((p + 180) % 360 - 180))
                top, foot = line(c)
                foot = min(foot, top - 1.5)
                deg = np.degrees(self.wide / .47)
                e = {0: top, 1: top - deg, n - 2: foot + .6, n - 1: foot - .4}.get(r, top + (foot - top) * u)
                p = c + side * deg / max(np.cos(np.radians(e)), .5)
                a, b = x[k], x[k + 1]
                turn = np.cos(np.radians(e)) * np.radians(1) * .47
                gap = min((p - a) * turn, (b - p) * turn, (top - e) * np.radians(1) * .47) - self.wide
                rim = (e - foot) * np.radians(1) * .47
                t = np.clip(min(gap / .022, rim / .035 + .2), 0, 1)
                h = -.07 if r in (0, n - 1) or valley else .011 + (self.high - .011) * np.sqrt(1 - (1 - t) ** 2)
                if h > 0:  # where the skull goes over into the neck hair moves in a little further than a slim neck does
                    h += .014 * np.exp(-((e + 19) / 7) ** 2)
                q = (p + 180) % 360 - 180
                V.append(scalp().at(q, e))
                H.append(h)
        V, H = np.array(V), np.array(H)
        own = np.repeat(own, n)
        roots = np.array([scalp().at(*middle[round((a + b) / 2)]) for a, b in zip(x[:-1], x[1:])])
        m = scalp().near_gap(V)[1]
        d = np.linalg.norm(V - roots[own], axis=1)
        V = V + m * (H + np.where(H > 0, self.cone * np.exp(-(d / .062) ** 2), 0))[:, None]
        f, k = [], []
        for i in range(len(cols) - 1):
            for r in range(n - 1):
                a, b, c_, e = i * n + r, (i + 1) * n + r, i * n + r + 1, (i + 1) * n + r + 1
                f += [(a, c_, b), (b, c_, e)] if (i + r) % 2 else [(a, e, b), (a, c_, e)]
                k += [own[a]] * 2
        f, k = np.array(f), np.array(k)
        out = np.cross(V[f[:, 1]] - V[f[:, 0]], V[f[:, 2]] - V[f[:, 0]])
        if ((out * (V[f[:, 0]] - CORE)).sum(1)).sum() < 0:
            f = f[:, ::-1]
        nor = mk.normals(V, f)
        tone = np.where(H < 0, .5, np.interp(H, [.011, .018], [.70, 1.0])) * np.interp(d, [.03, .16], [1.12, .86]) * mk.shade(V, nor, [(V, f), (scalp().v, scalp().f)], rays=26, reach=.10, deep=.2, lift=.004)
        # The strands run to the root; where they meet again is under the braid
        up = np.array([0, 1.0, 0])
        way = roots - CORE
        way /= np.linalg.norm(way, axis=1, keepdims=True)
        b = up - way * (way @ up)[:, None]
        b /= np.linalg.norm(b, axis=1, keepdims=True)
        a = np.cross(b, way)
        r = V[f] - roots[k][:, None]
        th = np.arctan2((r * a[k][:, None]).sum(2), (r * b[k][:, None]).sum(2))
        th = th[:, :1] + (th - th[:, :1] + np.pi) % (2 * np.pi) - np.pi
        uv = np.stack([th * .055 / GRAIN[0] + k[:, None] * .37, np.linalg.norm(r, axis=2) / GRAIN[1] + k[:, None] * .61], -1)
        key, first, inv = np.unique(np.c_[f.ravel(), np.round(uv.reshape(-1, 2) * 2000).astype(int)], axis=0, return_index=True, return_inverse=True)
        i = f.ravel()[first]
        level = V[i], inv.reshape(-1, 3), nor[i], tone[i], uv.reshape(-1, 2)[first]
        return level, level


class Rows(Plaits):
    """Braids along the head. In front the hair is gathered flat from the hairline into the first
    links, box beside box."""

    def __init__(self, rows, gathered, **kw):
        """gathered: for each of these, three lines side by side from the hairline into the row."""
        super().__init__(rows, lying=True, **kw)
        self.gathered = gathered

    def mesh(self, near=None, far=None, under=None):
        a, b = super().mesh()
        V, F, U, T, o = [], [], [], [], 0
        i = lambda r, c: r * 3 + c
        top = [t for r in (0, 1) for c in (0, 1) for t in ((i(r, c), i(r, c + 1), i(r + 1, c + 1)), (i(r, c), i(r + 1, c + 1), i(r + 1, c)))]
        ring = [0, 1, 2, 5, 8, 7, 6, 3]
        for g in self.gathered:
            up = np.array([[scalp().at(*q) for q in line] for line in g]).transpose(1, 0, 2).reshape(-1, 3)
            low = up - scalp().near_gap(up)[1] * .035
            f = top + [t for k, (x, y) in enumerate(zip(ring, ring[1:] + ring[:1])) for t in ((x, 9 + x, y), (y, 9 + x, 9 + y))]
            f = np.array(f + [(9 + x, 9 + z, 9 + y) for x, y, z in top])
            v = np.r_[up, low]
            out = np.cross(v[f[:8, 1]] - v[f[:8, 0]], v[f[:8, 2]] - v[f[:8, 0]])
            if (out * (v[f[:8, 0]] - CORE)).sum() < 0:
                f = f[:, ::-1]
            along_ = np.repeat([0, .5, 1], 3) * np.linalg.norm(up[7] - up[1])
            across = np.tile([-1, 0, 1], 3) * np.linalg.norm(up[2] - up[0]) / 2
            V.append(v), F.append(f + o), T.append(np.r_[np.repeat([.9, 1.0, .8], 3), np.full(9, .5)])
            U.append(np.tile(np.c_[across / GRAIN[0], along_ / GRAIN[1]] + o * .31, (2, 1)))
            o += 18
        v, f, uv, tone = np.concatenate(V), np.concatenate(F), np.concatenate(U), np.concatenate(T)
        n = mk.normals(v, f)
        return [(np.r_[a[0], v], np.r_[a[1], f + len(a[0])], np.r_[a[2], n], np.r_[a[3], tone], np.r_[a[4], uv]), b]


class FromAfar:
    """Partings fall to crumbs when the hair is thinned out for a distance, so from there the head is
    drawn whole."""

    def __init__(self, hair, whole):
        self.hair, self.whole = hair, whole

    def mesh(self, near, far, under=None):
        return [self.hair.mesh(near, far, under)[0], self.whole.mesh(near, far, fronted(under))[1]]


SLIM = np.array([.45, .92, 1.0, 1.04, 1.02, .98, .93, .87, .80])  # a braid from its root to its end


def over_skull(phi, el, aim, ts, highs):
    """Points along the shortest way over the skull to a direction."""
    d = scalp().at(phi, el) - CORE
    d /= np.linalg.norm(d)
    w = np.arccos(np.clip(d @ aim, -1, 1))
    out = []
    for t, h in zip(ts, highs):
        q = (np.sin((1 - t) * w) * d + np.sin(t * w) * aim) / np.sin(w)
        out.append(scalp().at(np.degrees(np.arctan2(q[0], -q[2])), np.degrees(np.arcsin(np.clip(q[1], -1, 1))), h))
    return out


def sheaf(mid, r, n, ring, seed, long=(.84, 1.0), flat=.86, turn=.06):
    """Braids that hang side by side from one tie, round a middle line: rows for Plaits."""
    rng = np.random.default_rng(seed)
    C = spline(mid, 9)
    t = np.gradient(C, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    o = np.cross(np.cross(t, [0, .3, 1.0]), t)
    o /= np.linalg.norm(o, axis=1, keepdims=True)
    x = np.cross(t, o)
    out = []
    for k in range(n):
        th = 2 * np.pi * (k + turn + rng.uniform(-.13, .13)) / n + rng.uniform(-.25, .25) * np.linspace(0, 1, 9)
        g = ring * rng.uniform(.92, 1.08)
        P = C + x * (np.sin(th) * g)[:, None] + o * (np.cos(th) * g * flat)[:, None]
        P = spline(spline(P, 80)[:int(80 * rng.uniform(*long))], 9)
        out.append(dict(path=P, r=r * rng.uniform(.9, 1.1) * np.maximum(SLIM, .84), up=x * np.sin(th)[:, None] + o * np.cos(th)[:, None], tone=rng.uniform(.94, 1.06), seed=seed * 50 + k))
    return out


def ends(rows, which):
    """Beads on a few of the braids: (which one, how far down, how big)."""
    out = []
    for k, down, big in which:
        p, t = along(rows[k]["path"])
        i = int((len(p) - 1) * down)
        out.append((p[i], t[i], rows[k]["r"][-1] * 1.2 * big))
    return Beads(out)


def wrapped(at, way, r, thick=.036):
    """A strip of cloth wound twice round a bundle."""
    two = [tie(np.asarray(at) + way * d, way + np.array([t, 0, 0]), r, thick).locks[0] for d, t in ((-.014, .16), (.014, -.12))]
    return Style(None, two, size=.009, fill=0)


GOLD, CLOTH = "D8A24A", "7A3B2E"


def hanging(name, rows, chain, which, budget, loose=.5):
    """A bundle of braids and its beads on one chain."""
    pivot = np.array(chain[0], float)
    chain = links(chain, 6)
    return [dict(name="Tail" + name, hair=Plaits(rows), budget=budget, pivot=pivot, opts=dict(map="over_strands", chain=chain, loose=loose, thick=.025)),
            dict(name="Tie" + name, role="tie", hair=ends(rows, which), pivot=pivot, opts=dict(color=GOLD, chain=chain, link=len(chain) - 1, thick=.025))]


def boxbraids():
    """The upper half is braided close to the head, in rows from the hairline to a tie behind the
    crown, with bare skin between them; the lower half is parted into boxes, a braid from each, which
    hangs to the shoulders. Under a cap the tied half comes out of the opening; under other hats all
    but the two at each temple are tied at the nape."""
    high = [(0, 90, .026), (0, 40, .022), (90, 30, .024), (-90, 30, .024), (180, 40, .028), (180, 0, .028), (180, -35, .018), (62, 0, .012), (-62, 0, .012)]
    low = boxes()
    flat = [l for p, e, c in low for l in combed_flat(c, (p, e))]
    front = [l for p, e, c in low if abs(p) < 100 for l in combed_flat(c, (p, e))]
    r = .046
    rng = np.random.default_rng(32)

    def round_tie(T, way):
        """Where a braid that comes from a place on the head lies in the bundle."""
        over = np.cross([1.0, 0, 0], way)
        over = over * np.sign(over[1])

        def at(p, hold):
            d = p - T
            th = np.arctan2(d[0], d @ over)
            return T + (np.array([1.0, 0, 0]) * np.sin(th) + over * np.cos(th)) * hold
        return at

    def rowed(T, way, last=16, thin=1.0, sink=.0):
        """The upper half. The nearer to the tie the thinner they get; there every other one lies on
        top of its neighbours."""
        aim, at = (T - CORE) / np.linalg.norm(T - CORE), round_tie(T, way)
        out, gathered = [], []
        turns = hours(aim)
        for i, turn in enumerate(turns):
            phi, el, u = spoke(turn, aim)
            wide = np.interp(turn, turns, np.gradient(turns)) * np.radians(1) * .5 * np.sin(np.radians(u))
            end = max(np.argmax(u < last) - 1, 4) if u[0] > last + 6 else len(u) // 2
            k = (np.array([0, .07, .2, .36, .52, .68, .84, 1]) * end).astype(int)
            near = step(52 - u[k], 0, 36)
            over = near * (.034 if i % 2 else .012) + near ** 3 * .02
            r = np.clip(wide[k] * .50, .020, .048) * thin * rng.uniform(.97, 1.03)
            r = r * np.r_[.62 if abs(turn) < 60 else .42, np.ones(7)]
            if abs(turn) < 60:
                k[0] = 4  # out of the hair that is gathered there
            P = [scalp().at(a, e, h) for a, e, h in zip(phi[k], el[k], .006 - sink + over - .010 * (np.arange(8) == 0))]
            tip = at(P[0], .046)
            if abs(turn) < 60:
                sides = [spoke(turn + c * .43 * (turns[1] - turns[0] if i == 0 else np.interp(turn, turns, np.gradient(turns))), aim) for c in (-1, 0, 1)]
                centre = sides[1]
                lines_ = []
                for c, (a, e, _) in zip((-1, 0, 1), sides):
                    line = []
                    for m, w, h in ((0, 1, .007), (6, .92, .013), (15, .64, .018)):
                        x = [a[m] * w + centre[0][m] * (1 - w), e[m] * w + centre[1][m] * (1 - w), h + .004 * (c == 0)]
                        line.append(x)
                    lines_.append(line)
                gathered.append(lines_)
            out.append(dict(path=np.array(P + [tip - way * .055, tip + way * .03]), r=np.r_[r, r[-1], r[-1]], tone=rng.uniform(.94, 1.06), seed=100 + i))
        return out, gathered

    def drawn(T, way, roots, size, high=1.0, hold=.0375, root=(.0, .016), brim=False):
        """Braids from places on the head to a tie."""
        aim, at = (T - CORE) / np.linalg.norm(T - CORE), round_tie(T, way)
        out = []
        for i, (phi, el) in enumerate(roots):
            lift = high * .006
            P = over_skull(phi, el, aim, (0, .14, .4, .68), (*root, .018 + lift * .5, .022 + lift))
            end = at(scalp().at(phi, el), hold)
            P += [end - way * .055, end + way * .03]
            if brim:  # comes out flat against the head from under the edge of a hat
                P = spline(P, 40)
                far, n = scalp().gap(P)[:2]
                P = P - n * (np.maximum(far + .032, 0) * step(above_hat(P), -.115, -.07))[:, None]
            out.append(dict(path=np.array(P), r=size * rng.uniform(.88, 1.1) * np.array([.5, .95, 1, 1, .95, .85]), tone=rng.uniform(.92, 1.06), seed=100 + i))
        return out

    # The braids that hang, root to tip, mirrored
    A = lambda s, *q: [(s * x, y, z) for x, y, z in q]

    def falls(s, front=True, back=True):
        el = [e for _, e, _ in low[:6]]
        f = [[(s * 59, el[0], .0), (s * 60, 2, .03), (s * 60.5, -12, .048)] + A(s, (.42, 5.42, -.445), (.435, 5.2, -.47), (.43, 4.98, -.50), (.42, 4.76, -.545)),
             [(s * 73.5, el[1], .0), (s * 72, 4, .03), (s * 70, -10, .050)] + A(s, (.455, 5.42, -.365), (.475, 5.22, -.375), (.48, 5.04, -.385), (.475, 4.90, -.405)),
             [(s * 89, el[2], .0), (s * 98, 8, .035), (s * 106, -5, .045), (s * 111, -21, .05)] + A(s, (.445, 5.33, .0), (.475, 5.18, .0), (.495, 5.04, -.01))]
        b = [[(s * 108.5, el[3], .0), (s * 114, 2, .035), (s * 121, -14, .05), (s * 126, -30, .055)] + A(s, (.39, 5.26, .155), (.415, 5.12, .175), (.43, 4.99, .22), (.435, 4.86, .325)),
             [(s * 134, el[4], .0), (s * 138, 0, .035), (s * 143, -16, .055), (s * 146, -32, .07)] + A(s, (.285, 5.24, .30), (.295, 5.07, .325), (.30, 4.91, .375), (.30, 4.75, .47)),
             [(s * 164, el[5], .0), (s * 164, 0, .035), (s * 163, -16, .055), (s * 162, -32, .075)] + A(s, (.145, 5.24, .355), (.15, 5.06, .375), (.155, 4.89, .43), (.155, 4.71, .505))]
        return [guide(*[("at", *q) if abs(q[0]) < 1 else q for q in g])[:, :3] for g in f * front + b * back]

    def rows(paths, seed, long=(.93, 1.0), start=None):
        """Under a hat a braid begins where the edge of the hat lets it out."""
        g = np.random.default_rng(seed)
        out = []
        for k, p in enumerate(paths):
            p = spline(p, 120)
            p = p[:int(120 * g.uniform(*long))]
            if start is not None:
                p = p[np.argmax(above_hat(p) < start):]
                p = p - outward(p) * .04 * np.clip(1 - np.linspace(0, 6, len(p)), 0, 1)[:, None]
            out.append(dict(path=spline(p, 12), r=r * g.uniform(.9, 1.1) * SLIM, tone=g.uniform(.93, 1.06), seed=seed * 50 + k))
        return out

    side = lambda s, y: [(s * .45, y, -.17), (s * .54, 5.34, -.17), (s * .53, 5.18, -.19), (s * .51, 5.03, -.24), (s * .49, 4.90, -.32), (s * .47, 4.74, -.45)]
    rear = lambda y: [(0, y, .40), (0, 5.30, .43), (0, 5.13, .46), (0, 4.98, .47), (0, 4.82, .50), (0, 4.66, .55)]
    ring = np.array([.036, .046, .060, .070, .077, .083, .089, .095, .100])

    def temples(seed, y, start):
        return [p for s, name in ((1, "Right"), (-1, "Left")) for p in hanging(name, rows(falls(s, back=False)[:2], seed + s, start=start), side(s, y), ((0, .93, 1.0),) if s > 0 else ((1, .87, .9),), (360, 90))]

    def lower(seed, y, start=None):
        back = rows(falls(1, front=False) + falls(-1, front=False), seed + 2, start=start)
        return hanging("Right", rows(falls(1, back=False), seed, start=start), side(1, y), ((0, .94, 1.0),), (520, 120)) + \
            hanging("Left", rows(falls(-1, back=False), seed + 1, start=start), side(-1, y), ((1, .88, .9),), (520, 120)) + hanging("Back", back, rear(y - .04), ((1, .90, .95),), (900, 220))

    def tied(T, way, mid, seed, n=5, size=r * 1.1, band=.070, narrow=1.0):
        s = sheaf([T - way * .02, T + way * .02, *mid], size, n, ring * np.interp(np.arange(9), [0, 3], [narrow, 1]), seed)
        one = hanging("Top", s, [T, *mid], ((3, .95, 1.0), (3, .905, .8)), (1000, 230))
        return one + [dict(name="TieBand", role="tie", hair=wrapped(T + way * .015, way, band), budget=(150, 50), pivot=T, opts=dict(color=CLOTH, chain=one[0]["opts"]["chain"], link=1))]

    def rolled(at, turns=1.4):
        """One braid wound into a flat roll on the nape, its end tucked in behind."""
        u = np.linspace(0, 1, 30)
        th, far = 1.2 + 2 * np.pi * turns * u, .020 + .086 * u ** .85
        d = np.stack([np.cos(th), np.sin(th), 0 * u], 1)
        p = at + d * far[:, None] + np.outer(.030 * (1 - (far / .106) ** 2) - .045 * np.clip((u - .86) / .14, 0, 1), [0, -.12, 1])
        return Plaits([dict(path=p, r=.036, up=d * (far / .10)[:, None] + [0, -.12, 1], seed=18)], link=2.5)

    whole = lambda pads, more=(): Style(Under([(p, e, h + .006) for p, e, h in high], soft=.06, seed=31), pads + list(more), size=.015)
    bared = lambda pads, lines, more=(): FromAfar(Combed(Under(high, soft=.06, seed=31), pads + list(more), lines=partings(lines), size=.0115, fill=0), whole(pads, more))
    unit = lambda *v: np.array(v) / np.linalg.norm(v)
    T, way = scalp().at(180, 30, .115), unit(0, .42, 1.0)
    braided = rowed(T, way)
    # The rows once more as plain bands for the far level: without them its strands lie in all directions
    bands = [lock(w["path"][:8], .050, .022, tone=.62 if i % 2 else 1.12, bed=.5) for i, w in enumerate(braided[0])]
    crown = dict(name="TailCrown", hair=Rows(*braided, link=2.95), budget=(2500, 500), pivot=T)
    bare = dict(hair=FromAfar(Quilt(low), whole(flat, bands)), budget=(1300, 420), tails=[crown] + tied(T, way, [T + way * .09 + [0, .012, 0], (.01, 5.99, .57), (.018, 5.77, .625), (.012, 5.47, .63), (-.01, 5.16, .615), (-.02, 4.88, .61)], 5) + lower(6, 5.52))

    # Through the opening of a cap, with the lower half hanging out from under its edge
    T, way = CAP_GAP + [0, .004, .035], unit(0, .08, 1)
    through = drawn(T, way, [(-164, 22), (-140, 12), (-118, 4), (180, 34), (164, 22), (140, 12), (118, 4)], .034, .4, .0255)
    cap = dict(hair=bared(flat, LOWER[2:], [l for w in through for l in weave(w["path"], w["r"], outward(w["path"]), pitch=2.5, tone=w["tone"], seed=w["seed"])]), budget=(1900, 420),
               tails=tied(T, way, [(.012, 5.60, .60), (.025, 5.45, .69), (.025, 5.17, .70), (0, 4.86, .66)], 9, narrow=.6, band=.056) + lower(10, 5.46, -.065))
    # Under other hats: tied at the nape, clear of the edge
    T, way = NAPE + [0, 0, .05], unit(0, -.35, 1)
    nape = [(s * p, e) for s in (1, -1) for p, e in ((104, 0), (113, -5), (124, -9), (137, -13), (153, -17), (113, -27))]
    swept = drawn(T, way, nape, .041, .3, .034, (-.03, .0), brim=True)
    low_tail = tied(T, way, [(.008, 5.23, .475), (.02, 5.08, .54), (.02, 4.87, .565), (0, 4.62, .57)], 14, narrow=.8, band=.062)
    # and in the opening of a cap worn backwards one sees where the rows begin. They have a pivot of
    # their own: at the nape they would shift with the thickness of the neck
    first, box = rowed(scalp().at(180, 30, .115), unit(0, .42, 1.0), thin=.8, sink=.016)
    first = [dict(w, path=w["path"][:4] - np.outer([0, 0, .5, 1], scalp().near_gap(w["path"][3:4])[1][0]) * .03, r=w["r"][:4]) for w in first if w["path"][0, 1] > 5.9 and abs(w["path"][0, 0]) < .23]
    box = [[[(a, e, h - .006) for a, e, h in line] for line in g] for g in box if abs(g[1][0][0]) < 33]
    hat = dict(hair=bared(front, ()), budget=(1100, 300), tails=[dict(name="TailCrown", hair=Plaits(swept, link=2.8, lying=True), budget=(1000, 200), pivot=T),
                                                                            dict(name="TailFront", hair=Rows(first, box, link=2.8), budget=(500, 100), pivot=scalp().at(0, 80, 0))] + low_tail + temples(16, 5.52, -.10))
    # Under a helmet: folded up on the nape
    far_in = drawn(T - [0, 0, .03], way, [(s * p, e) for s in (1, -1) for p, e in ((104, 4), (113, -1), (124, -5), (137, -9), (153, -13), (113, -26))], .038, .3, .03, (-.02, .008))
    knot = NAPE + [.004, -.055, .035]
    core = lock([NAPE + [0, .03, -.10], NAPE + [0, 0, -.04], knot + [0, 0, .012]], .13, .13, taper=(.4, .95, 1, .9), tone=.7, rib=0)
    lid = dict(hair=With(bared(front, (), [core] + [l for w in far_in for l in weave(w["path"], w["r"], outward(w["path"]), pitch=2.5, tone=w["tone"], seed=w["seed"])]), rolled(knot)), budget=(1900, 420))
    return {"open": bare, "cap": cap, "hat": hat, "lid": lid}
