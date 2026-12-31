"""Braided hair: one builder for a three-strand weave, and the styles made of it."""
import numpy as np
from scipy.spatial import cKDTree
import make as mk
from hair import CORE, guide, hairline, scalp, smooth, spline
from heads import step
from human import above_hat
from tress import GRAIN, Style, Volume, combed, lock
from styles import CAP_GAP, NAPE, links, tie
from styles_tied import wisps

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

    def __init__(self, points, lines, near=.10, **kw):
        super().__init__(points, **kw)
        ph, el = np.radians(np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij"))
        d = np.stack([np.sin(ph) * np.cos(el), np.sin(el), -np.cos(ph) * np.cos(el)], -1)
        x = np.clip(dots(lines).query(d.reshape(-1, 3))[0].reshape(ph.shape) * .47 / near, 0, 1)
        self.grid = np.minimum(self.grid, .008 + (self.high - .008) * np.sqrt(1 - (1 - x) ** 2))


def furrow(lines, wide=.009, slope=.6, deep=.066, top=9.0):
    """Partings: a clean narrow cut along lines on the scalp, down to the skin. For Style(cut=...).
    What lies higher than `top` crosses over them whole."""
    tree = dots(lines)

    def cut(q):
        d = q - CORE
        far = np.linalg.norm(d, axis=1, keepdims=True)
        gap = scalp().near_gap(q)[0]
        off = tree.query(d / np.maximum(far, 1e-6))[0] * far[:, 0]
        return np.minimum(np.minimum(wide + slope * np.maximum(gap, 0) - off, gap + deep), top - gap)
    return cut


def twinbraids():
    """Parted down the middle from the forehead to the nape, each half combed down behind the ear
    and plaited tight from there, over the shoulder and down the chest."""
    back = np.radians(np.arange(24, 234, 1.0))  # round the middle of the head, and nobody parts hair with a ruler
    slip = .010 * np.sin(back * 6.4) + .006 * np.sin(back * 14 + 1)
    middle = CORE + np.stack([slip, np.sin(back), -np.cos(back)], 1)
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
            rows = [q((1.6, 29.6, .004), (20, 31, .02), (38, 28.8, .026), (51, 18, .03), (62, 9, .034), (80, 9, .04), (98, 4, .045), (110, -12, .05)),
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
            end_ = [(s * .458, 4.70, -.475), (s * .43, 4.48, -.578), (s * .405, 4.29, -.632)]
            if lid:
                body = [(s * .312, 5.36, .022), (s * (.285 + .004 * s), 5.24, .020), (s * (.277 + .004 * s), 5.13, .0), (s * .314, 5.045, -.04), (s * .367, 4.985, -.12), (s * .42, 4.93, -.22), (s * .450, 4.83, -.335), *end_]
                size = (.034, .035, .035, .054, .076, .087, .090, .088, .078, .065)
            else:
                body = [T + [-s * .045, .05, .01], T + [s * .012, -.045, -.004], (s * .43, 5.22, -.045), (s * .462, 5.05, -.14), (s * .475, 4.89, -.30), *end_]
                size = (.05, .080, .090, .092, .090, .084, .076, .064)
            face = [(s * 1, .1, .2)] * 3 * lid + [(s * .8, .2, .6), (s * .9, 0, .5), (s * 1, .1, 0), (s * .9, .2, -.5), (s * .5, .3, -.9), (s * .25, 0, -1), (s * .2, 0, -1)]
            three = weave(body, size, face, pitch=2.15, phase=.4 * s, seed=5 + s)
            P, t = along(body)
            end, way = P[-1], t[-1]
            brush = tuft(end + way * .012, way, (s * .2, 0, -1), .058, .20, 95 + s)
            # Under a helmet it swings from the edge of the shell on, and its first joint lies clear of the neck
            top = [list(body[2]), *links(body[5:-1] + [end - way * .06], 5)[:4]] if lid else links(body[:-1] + [end - way * .06], 6)[:5]
            bones = [*top, *links([end - way * .10, end + way * .2], 2)]
            name = "Left" if s < 0 else "Right"
            tails += [dict(name="Tail" + name, hair=Style(None, three + brush, size=.010, fill=.012), budget=(1290, 290), pivot=body[0], opts=dict(map="over_strands", chain=bones, loose=.6)),
                      dict(name="Tie" + name, role="tie", hair=tie(end, way, .053, .05), budget=(200, 50), pivot=body[0], opts=dict(color="C9574A", chain=bones, link=len(bones) - 1))]
        return locks, tails

    # What the comb missed in front of the ears
    loose = wisps([[(50, 12, .008), (55, 3, .024), (59, -10, .042), (62, -25, .044), (62, -40, .03)], [(-50, 12, .008), (-54, 4, .024), (-58, -8, .040), (-59, -20, .040), (-56, -32, .028)]], 13)

    def made(lid=False):
        locks, tails = plaited(lid)
        return dict(hair=Style(vol, locks + loose, cut=furrow([middle], .0065), fill=0), tails=tails)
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

def onto(a, b):
    """The skull unrolled from ear to ear: a is how far to the side, b how far back from the face
    over the top. Rows of partings run straight here. Gives phi and el."""
    a, b = np.radians(a), np.radians(b)
    x, y, z = np.sin(a), np.cos(a) * np.sin(b), -np.cos(a) * np.cos(b)
    return np.degrees(np.arctan2(x, -z)), np.degrees(np.arcsin(np.clip(y, -1, 1)))


def half(phi):
    """The parting between the hair that is tied back and the hair that hangs."""
    return np.interp(np.abs(phi), [44, 52, 64, 90, 130, 180], [21, 18, 20, 23, 21, 16])


# In front of the crown, row by row: from, to, partings between, laid like bricks. Behind it the
# partings run upright to the tie, in two rings.
ROWS = [(28.5, 50, (-29, -9, 10, 28)), (50, 73, (-41, -19, 1, 20, 40)), (73, 98, (-40, -13, 14, 41))]
RINGS = [(46, (128, 155, 180)), (90, (139, 180))]
LOWER = (66, 80, 100, 124, 151, 180)  # upright partings of the lower half, on either side


def behind(phi, el):
    a, e = np.radians(phi), np.radians(el)
    return -np.cos(a) * np.cos(e) > .139 * np.hypot(np.sin(e), np.cos(a) * np.cos(e)) - .002


def partings():
    out = []
    keep = lambda a, b: [scalp().at(*q) for q in (onto(x, y) for x, y in zip(a, b)) if q[1] > half(q[0]) - .5]
    for k, (b0, b1, cuts) in enumerate(ROWS):
        if k:
            out.append(keep(np.arange(-80, 81, 1.2), np.full(134, b0)))
        out += [keep(np.full(24, a), np.linspace(b0 - 3 * (k == 0), b1 - 4, 24)) for a in cuts]  # a few hairs always cross
    out.append(keep(np.arange(-80, 81, 1.2), np.full(134, 98)))
    out.append([scalp().at(p, 46) for p in np.arange(98, 263, 1.2) if behind(p, 46)])
    low = lambda p: half(p)
    for (top, cuts), foot in zip(RINGS, (low, lambda p: 46)):
        for p in cuts:
            for q in {p, -p} if p < 180 else {180}:
                out.append([scalp().at(q, e) for e in np.arange(foot(q), top, 1.2) if behind(q, e)])
    around = np.arange(44, 181, 1.2)
    out += [[scalp().at(s * p, half(p)) for p in around] for s in (1, -1)]
    out += [[scalp().at(s * p, e) for e in np.arange(half(p), 0 if p < 100 else hair_edge(p) - 2, -1.2)] for p in LOWER for s in (1, -1) if p < 180 or s > 0]
    return [l for l in out if len(l) > 2]


def hair_edge(phi):
    return float(hairline(np.array([phi]))[0])


def cells():
    """The middle and the corners of every square: (kind, phi, el, corners)."""
    up, low = [], []
    grid = lambda f, a0, a1, b0, b1: [f(a, b) for a in (a0, (a0 + a1) / 2, a1) for b in (b0, (b0 + b1) / 2, b1)]
    for k, (b0, b1, cuts) in enumerate(ROWS):
        edge = (47, 57, 64)[k]
        x = [-edge, *cuts, edge]
        for a0, a1 in zip(x[:-1], x[1:]):
            up.append((k, *onto((a0 + a1) / 2, (b0 + b1) / 2 - 1), grid(onto, a0, a1, b0, b1)))
    for k, (e0, e1, x) in enumerate(((20, 46, (101, 128, 155, 180)), (46, 78, (101, 139, 180)))):
        for s in (1, -1):
            for p0, p1 in zip(x[:-1], x[1:]):
                up.append((3 + k, s * (p0 + p1) / 2, (e0 + e1) / 2, grid(lambda p, e: (s * p, e), p0, p1, e0, e1)))
    x = (52, *LOWER)
    for s in (1, -1):
        for p0, p1 in zip(x[:-1], x[1:]):
            m = (p0 + p1) / 2
            foot = max(hair_edge(m), -30)
            low.append((s, s * m, half(m) - 12 if m > 100 else (half(m) + foot) / 2, grid(lambda p, e: (s * p, e), p0, p1, half(m), foot)))
    return up, low


def combed_flat(corners, root, high=.012):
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


class Squares(Parted):
    """Combed flat between the partings. Under a hat there is a braid on top of that to press down as well."""

    def full(self, phi, el):
        return Volume.full(self, phi, el) + .05


class Whole(Volume):
    """The same without partings."""
    full = Squares.full


class FromAfar:
    """Partings make a solid fall to crumbs when it is thinned out for a distance, so from there the
    head is drawn whole."""

    def __init__(self, hair, whole):
        self.hair, self.whole = hair, whole

    def mesh(self, near, far, under=None):
        return [self.hair.mesh(near, far, under)[0], self.whole.mesh(near, far, under)[1]]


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


def ends(rows, which, big=1.0):
    """Beads on some of the braids, a little above the tip."""
    out = []
    for k in which:
        p, t = along(rows[k]["path"])
        i = int((len(p) - 1) * .94)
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
    return [dict(name="Tail" + name, hair=Plaits(rows), budget=budget, pivot=pivot, opts=dict(map="over_strands", chain=chain, loose=loose)),
            dict(name="Tie" + name, role="tie", hair=ends(rows, which), pivot=pivot, opts=dict(color=GOLD, chain=chain, link=len(chain) - 1))]


def boxbraids():
    """Parted into squares, a braid from each. The upper half is drawn back and tied behind the
    crown, the rest hangs to the shoulders. Under a cap the tied half comes out of the opening;
    under other hats all but the two at each temple are tied at the nape."""
    lines = partings()
    high = [(0, 90, .026), (0, 40, .022), (90, 30, .024), (-90, 30, .024), (180, 40, .028), (180, 0, .028), (180, -35, .018), (62, 0, .012), (-62, 0, .012)]
    up, low = cells()
    flat = [l for _, p, e, c in up + low for l in combed_flat(c, (p, e))]
    front = [l for _, p, e, c in up + low if abs(p) < 100 for l in combed_flat(c, (p, e))]
    r = .046
    rng = np.random.default_rng(32)

    def drawn(T, way, rows, size, high=1.0, hold=.05, root=(.0, .016), brim=False):
        """Braids from their squares to a tie."""
        aim = (T - CORE) / np.linalg.norm(T - CORE)
        over = np.cross([1.0, 0, 0], way)
        over = over * np.sign(over[1])
        out = []
        for i, (kind, phi, el, _) in enumerate(rows):
            d = scalp().at(phi, el) - T
            th = np.arctan2(d[0], d @ over)
            last = T + (np.array([1.0, 0, 0]) * np.sin(th) + over * np.cos(th)) * hold * (.75 if kind > 2 else 1)
            lift = high * (.034 if kind < 2 else .018 if kind == 2 else .006)
            P = over_skull(phi, el, aim, (0, .14, .4, .68), (*root, .018 + lift * .5, .022 + lift))
            P += [last - way * .055, last + way * .03]
            if brim:  # comes out flat against the head from under the edge of a hat
                P = spline(P, 40)
                far, n = scalp().gap(P)[:2]
                P = P - n * (np.maximum(far + .032, 0) * step(above_hat(P), -.115, -.07))[:, None]
            out.append(dict(path=np.array(P), r=size * rng.uniform(.88, 1.1) * np.array([.5, .95, 1, 1, .95, .85]), tone=rng.uniform(.92, 1.06), seed=100 + i))
        return out

    # The braids that hang, root to tip, mirrored
    A = lambda s, *q: [(s * x, y, z) for x, y, z in q]

    def falls(s, front=True, back=True):
        el = [e for _, _, e, _ in low[:6]]
        f = [[(s * 59, el[0], .0), (s * 60, 2, .03), (s * 60.5, -12, .048)] + A(s, (.42, 5.42, -.445), (.435, 5.2, -.47), (.43, 4.98, -.50), (.42, 4.76, -.545)),
             [(s * 73, el[1], .0), (s * 72, 4, .03), (s * 70, -10, .050)] + A(s, (.455, 5.42, -.365), (.475, 5.22, -.375), (.48, 5.04, -.385), (.475, 4.90, -.405)),
             [(s * 90, el[2], .0), (s * 99, 8, .035), (s * 106, -5, .045), (s * 111, -21, .05)] + A(s, (.445, 5.33, .0), (.475, 5.18, .0), (.495, 5.04, -.01))]
        b = [[(s * 112, el[3], .0), (s * 116, 2, .035), (s * 121, -14, .05), (s * 126, -30, .055)] + A(s, (.39, 5.26, .155), (.415, 5.12, .175), (.43, 4.99, .22), (.435, 4.86, .325)),
             [(s * 137, el[4], .0), (s * 140, 0, .035), (s * 143, -16, .055), (s * 146, -32, .07)] + A(s, (.285, 5.24, .30), (.295, 5.07, .325), (.30, 4.91, .375), (.30, 4.75, .47)),
             [(s * 165.5, el[5], .0), (s * 164, 0, .035), (s * 163, -16, .055), (s * 162, -32, .075)] + A(s, (.145, 5.24, .355), (.15, 5.06, .375), (.155, 4.89, .43), (.155, 4.71, .505))]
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
        return [p for s, name in ((1, "Right"), (-1, "Left")) for p in hanging(name, rows(falls(s, back=False)[:2], seed + s, start=start), side(s, y), (0,) if s > 0 else (1,), (360, 90))]

    def lower(seed, y, start=None):
        back = rows(falls(1, front=False) + falls(-1, front=False), seed + 2, start=start)
        return hanging("Right", rows(falls(1, back=False), seed, start=start), side(1, y), (0, 2), (520, 120)) + \
            hanging("Left", rows(falls(-1, back=False), seed + 1, start=start), side(-1, y), (1,), (520, 120)) + hanging("Back", back, rear(y - .04), (1, 5), (900, 220))

    def tied(T, way, mid, seed, n=5, size=r * 1.1, band=.070, narrow=1.0):
        s = sheaf([T - way * .02, T + way * .02, *mid], size, n, ring * np.interp(np.arange(9), [0, 3], [narrow, 1]), seed)
        one = hanging("Top", s, [T, *mid], (0, 3), (1000, 230))
        return one + [dict(name="TieBand", role="tie", hair=wrapped(T + way * .015, way, band), budget=(150, 50), pivot=T, opts=dict(color=CLOTH, chain=one[0]["opts"]["chain"], link=1))]

    def rolled(at, turns=1.4):
        """One braid wound into a flat roll on the nape, its end tucked in behind."""
        u = np.linspace(0, 1, 30)
        th, far = 1.2 + 2 * np.pi * turns * u, .020 + .086 * u ** .85
        d = np.stack([np.cos(th), np.sin(th), 0 * u], 1)
        p = at + d * far[:, None] + np.outer(.030 * (1 - (far / .106) ** 2) - .045 * np.clip((u - .86) / .14, 0, 1), [0, -.12, 1])
        return Plaits([dict(path=p, r=.036, up=d * (far / .10)[:, None] + [0, -.12, 1], seed=18)], link=2.5)

    head = lambda more=(), pads=flat: FromAfar(
        Style(Squares(high, lines, near=.06, soft=.06, seed=31), pads + list(more), cut=furrow(lines, wide=.0065, slope=.4, top=.016), size=.0115, fill=0),
        Style(Whole([(p, e, h + .006) for p, e, h in high], soft=.06, seed=31), pads + list(more), size=.015))
    unit = lambda *v: np.array(v) / np.linalg.norm(v)
    T, way = scalp().at(180, 30, .115), unit(0, .42, 1.0)
    crown = dict(name="TailCrown", hair=Plaits(drawn(T, way, [c for c in up if c[0] < 4], .040), link=3.2, lying=True), budget=(2500, 500), pivot=T)
    bare = dict(hair=head(), budget=(2330, 420), tails=[crown] + tied(T, way, [T + way * .09 + [0, .012, 0], (.01, 5.99, .57), (.018, 5.77, .625), (.012, 5.47, .63), (-.01, 5.16, .615), (-.02, 4.88, .61)], 5) + lower(6, 5.52))

    # Through the opening of a cap, with the lower half hanging out from under its edge
    T, way = CAP_GAP + [0, .004, .035], unit(0, .08, 1)
    through = drawn(T, way, [(3, p, e, 0) for p, e in ((-164, 22), (-140, 12), (-118, 4), (180, 34), (164, 22), (140, 12), (118, 4))], .034, .4, .034)
    cap = dict(hair=head([l for w in through for l in weave(w["path"], w["r"], outward(w["path"]), pitch=2.5, tone=w["tone"], seed=w["seed"])]), budget=(1900, 420),
               tails=tied(T, way, [(.012, 5.60, .60), (.025, 5.45, .69), (.025, 5.17, .70), (0, 4.86, .66)], 9, narrow=.6, band=.056) + lower(10, 5.46, -.065))
    # Under other hats: tied at the nape, clear of the edge
    T, way = NAPE + [0, 0, .05], unit(0, -.35, 1)
    nape = [(3, s * p, e, 0) for s in (1, -1) for p, e in ((104, 0), (113, -5), (124, -9), (137, -13), (153, -17), (113, -27))]
    swept = drawn(T, way, nape, .041, .3, .045, (-.03, .0), brim=True)
    low_tail = tied(T, way, [(.008, 5.23, .475), (.02, 5.08, .54), (.02, 4.87, .565), (0, 4.62, .57)], 14, narrow=.8, band=.062)
    hat = dict(hair=head(pads=front), budget=(1100, 300), tails=[dict(name="TailCrown", hair=Plaits(swept, link=2.8, lying=True), budget=(1000, 200), pivot=T)] + low_tail + temples(16, 5.52, -.10))
    # Under a helmet: folded up on the nape
    far_in = drawn(T - [0, 0, .03], way, [(3, s * p, e, 0) for s in (1, -1) for p, e in ((104, 4), (113, -1), (124, -5), (137, -9), (153, -13), (113, -26))], .038, .3, .04, (-.02, .008))
    knot = NAPE + [.004, -.055, .035]
    core = lock([NAPE + [0, .03, -.10], NAPE + [0, 0, -.04], knot + [0, 0, .012]], .13, .13, taper=(.4, .95, 1, .9), tone=.7, rib=0)
    lid = dict(hair=With(head([core] + [l for w in far_in for l in weave(w["path"], w["r"], outward(w["path"]), pitch=2.5, tone=w["tone"], seed=w["seed"])], pads=front), rolled(knot)), budget=(1900, 420))
    return {"open": bare, "cap": cap, "hat": hat, "lid": lid}
