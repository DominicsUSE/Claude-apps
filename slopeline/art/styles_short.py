"""The short styles: Buzz, Undercut and SidePart. See styles.py and tress.py.

Clipped hair has no locks. `Nap` is a thin layer of even height, laid out from the hairline inward so
that its edge is one clean line, with the strand map laid small and short along the way hair grows.
"""
import copy, os
import numpy as np
from scipy.ndimage import gaussian_filter, gaussian_filter1d, map_coordinates, maximum_filter
from scipy.spatial import Delaunay, cKDTree
import make as mk
from hair import CORE, LINE, guide, hairline, polar, scalp, spline
from heads import step
from tress import DEEP, Fit, Style, Volume, combed, lock
from styles import FITS, ring
from styles_long import Fine, clumps, sheet
from mathutils import Vector

# ------------------------------------------------------------------ clipped hair

STUBBLE = (.075, .12)  # studs across and along one repeat of the strand map, where hair is clipped


def dirs(phi, el):
    a, e = np.radians(phi), np.radians(el)
    return np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], -1)


WHORL = dirs(165, 64)
_e1 = np.cross(WHORL, [1.0, 0, 0])
_e1 /= np.linalg.norm(_e1)
_e2 = np.cross(WHORL, _e1)
_r = np.linspace(.01, 3.1, 900)
_lean = np.radians(8 + 42 * np.exp(-(_r / .5) ** 2))  # hair turns about the whorl close by, and lies straight out from it farther off
_turn = np.cumsum(np.tan(_lean) / np.sin(_r)) * (_r[1] - _r[0])
_run = np.cumsum(1 / np.cos(_lean)) * (_r[1] - _r[0])
_plots = {}


def flow(p):
    """Where p lies on the scalp as hair grows: how far from the whorl, and which line of growth it is on."""
    d = (p - CORE) / np.linalg.norm(p - CORE, axis=1, keepdims=True)
    r = np.arccos(np.clip(d @ WHORL, -1, 1))
    return r, np.arctan2(d @ _e2, d @ _e1) - np.interp(r, _r, _turn)


def plots(count=150, seed=3):
    """Small patches of scalp, smaller near the whorl. The strand map starts anew on each, or it would fan out."""
    if not _plots:
        rng = np.random.default_rng(seed)
        d = rng.normal(size=(9000, 3))
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        d = d[rng.uniform(0, 1, len(d)) < .12 / (.12 + np.arccos(d @ WHORL)) + .1]
        c = d[:count]
        for _ in range(12):  # evened out
            j = cKDTree(c).query(d)[1]
            c = np.stack([d[j == k].mean(0) if (j == k).any() else c[k] for k in range(len(c))])
            c /= np.linalg.norm(c, axis=1, keepdims=True)
        r, a = flow(CORE + c)
        _plots.update(r=r, a=a, wide=np.sin(r) * np.cos(np.interp(r, _r, _lean)) * .47, off=rng.uniform(0, 1, (count, 2)), tree=cKDTree(c))
    return _plots


def clipped_map(v, f, at):
    """Splits a mesh along the plots. Returns the old vertex behind each new one, faces and coordinates."""
    c = plots()
    mid = at[f].mean(1) - CORE
    own = c["tree"].query(mid / np.linalg.norm(mid, axis=1, keepdims=True))[1]
    corner = np.stack([f.ravel(), np.repeat(own, 3)], 1)
    ids, inv = np.unique(corner, axis=0, return_inverse=True)
    k = ids[:, 1]
    r, a = flow(at[ids[:, 0]])
    a = (a - c["a"][k] + np.pi) % (2 * np.pi) - np.pi
    uv = np.c_[a * c["wide"][k] / STUBBLE[0], np.interp(r, _r, _run) * .47 / STUBBLE[1]] + c["off"][k]
    return ids[:, 0], inv.reshape(-1, 3), uv


class Mist:
    """Soft uneven patches, a value about nought for every place."""

    def __init__(self, size, seed):
        rng = np.random.default_rng(seed)
        n = int(2.2 / size) ** 3 // 6
        self.p = rng.uniform([-.7, 5.0, -1], [.7, 6.5, .6], (n, 3))
        self.k, self.tree, self.size = rng.normal(size=n), cKDTree(self.p), size

    def __call__(self, q):
        r, j = self.tree.query(q, k=12)
        w = np.exp(-(r / self.size) ** 2)
        return (w * self.k[j]).sum(1) / np.maximum(np.sqrt((w ** 2).sum(1)), 1e-6)


_round = {}


def rounded(d):
    """How far the scalp is from the middle of the skull in the directions d, without its flat facets."""
    if not _round:
        rng = np.random.default_rng(2)
        q = rng.normal(size=(14000, 3))
        q /= np.linalg.norm(q, axis=1, keepdims=True)
        S = scalp()
        far = [S.tree.ray_cast(Vector(CORE + w * 3), Vector(-w), 3)[3] for w in q]
        ok = np.array([x is not None for x in far])
        _round.update(far=np.array([3 - x for x in np.array(far)[ok]], float), tree=cKDTree(q[ok]))
    r, j = _round["tree"].query(d, k=70)
    w = np.exp(-(r / .075) ** 2)
    return (w * _round["far"][j]).sum(1) / w.sum(1)


_swell = {}


def swell(phi, el):
    """How far the skin of any of the heads stands past the one hair is cut on. Long hair hides it, clipped hair would not."""
    if not _swell:
        import heads as H
        from mathutils.bvhtree import BVHTree
        from hair import slimmed
        P, E = np.meshgrid(np.arange(-180, 181, 5), np.arange(-50, 91, 5), indexing="ij")
        foot = np.stack([scalp().at(a, e) for a, e in zip(P.ravel(), E.ravel())])
        most = np.zeros(P.size)
        for face in H.FACES:
            skin = [p for p in H.made(face) if p.role == "skin" and "name" not in p.opts]
            q = slimmed(foot, face)
            far = np.linalg.norm(q - CORE, axis=1)
            for level in (0, 1):
                for p in skin:
                    if p.levels[level] is None:
                        continue
                    tree = BVHTree.FromPolygons(p.levels[level][0].tolist(), np.asarray(p.levels[level][1]).tolist())
                    for k, way in enumerate((q - CORE) / far[:, None]):
                        hit = tree.ray_cast(Vector(CORE + way * 1.2), Vector(-way), 1.2)[0]
                        if hit is not None:
                            most[k] = max(most[k], np.linalg.norm(np.array(hit) - CORE) - far[k])
        most[(np.abs(np.abs(P.ravel()) - 88) < 24) & (E.ravel() < 14)] = 0  # that is the ear
        _swell["grid"] = gaussian_filter(maximum_filter(np.minimum(most, .035).reshape(P.shape), 3), 1.2, mode=("wrap", "nearest"))
    return map_coordinates(_swell["grid"], [(np.asarray(phi) + 180) / 5, (np.asarray(el) + 50) / 5], order=1, mode="nearest")


def seen(under, swollen=True, brow=False):
    """What presses on the hair, minding two things: under its edge there is room for the skin of every head, and
    a cap worn backwards shows the hair above the brow through its opening."""
    if under is None:
        return None
    room, bare = under.room, under.bare
    more = (lambda p: (room(p) if callable(room) else room) + 1.6 * swell(*polar(p)[:2])) if swollen else room
    hole = lambda p: (np.abs(p[:, 0]) < .37) & (p[:, 2] < -.22) & (p[:, 1] < 6.13)
    look = (lambda p: hole(p) | bare(p) if bare else hole(p)) if brow else bare
    return Fit(under.rim, more, under.spring, under.wall, under.keep, look)


class Pressed(Fine):
    """A style that lies well under a hat. brow: it may be seen through the opening of a backwards cap."""
    brow = False

    def mesh(self, near, far, under=None, **kw):
        return super().mesh(near, far, seen(under, brow=self.brow), **kw)


def fits(open_, hat=None, lid=None, near=1900, far=420, bare=(4400, 900)):
    """The same hair for every kind of hat, or what each is given of its own."""
    hat = hat or open_
    back = copy.copy(hat)
    back.brow = True
    return {"open": dict(hair=open_, budget=bare), "cap": dict(hair=hat, budget=(near, far)), "hat": dict(hair=back, budget=(near, far)), "lid": dict(hair=lid or hat, budget=(near, far))}


class Nap:
    """Hair clipped to a height(phi, el) all over, up to a line. tone(phi, el, into): its shade."""

    def __init__(self, height, line=LINE, tone=lambda phi, el, into: 1, seed=1, wave=.3, relief=.0035, patchy=.025):  # more, and a light dye shows blots
        self.height, self.line, self.tone, self.seed, self.wave = height, line, tone, seed, wave
        self.relief, self.patchy = relief, patchy
        th = np.linspace(-180, 180, 3601)
        e = hairline(th, line, wave, seed)
        self.line_at = np.r_[gaussian_filter1d(e[:-1], 14, mode="wrap"), 0]
        self.line_at[-1] = self.line_at[0]
        self.rim = dirs(th, self.line_at)
        self.rim_at = cKDTree(self.rim)
        self.soft, self.fine = Mist(.10, seed), Mist(.045, seed + 1)

    def _edge(self, phi):
        return np.interp(phi, np.linspace(-180, 180, 3601), self.line_at)

    def _into(self, d):
        """How far inside the hairline, in studs, below nought outside it."""
        phi, el = np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(np.clip(d[:, 1], -1, 1)))
        return self.rim_at.query(d)[0] * .47 * np.where(el > self._edge(phi), 1, -1), phi, el

    def _up(self, foot, d, under):
        into, phi, el = self._into(d)
        top = self.height(phi, el) + self.relief * self.soft(foot) + self.relief * .5 * self.fine(foot)
        if under is not None:
            lim = under.limit(foot)
            top = np.minimum(top, lim * .9 + .1 * np.minimum(lim, .06))
        top = top + swell(phi, el)
        x = np.clip(into / .075, 0, 1)
        low = .005 + swell(phi, el)
        return np.where(into > 0, low + (top - low) * (1 - (1 - x) ** 2), DEEP * 1.15), into, phi, el

    def _spots(self, many):
        """Places on the unit ball: rows along the hairline and an even scatter inside them."""
        if many > 700:
            gap, rows, inner = .034, (-.012, .003, .028), .039
        else:
            gap, rows, inner = .085, (-.012, .003, .05), .15
        gap, inner = gap / .47, inner / .47
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(self.rim, axis=0), axis=1))]
        base = self.rim[np.searchsorted(run, np.linspace(0, run[-1], int(run[-1] / gap), endpoint=False))]
        t = np.roll(base, -1, 0) - np.roll(base, 1, 0)
        t /= np.linalg.norm(t, axis=1, keepdims=True)
        inward = np.cross(t, base)
        inward *= np.sign((self._into(base + inward * .02)[0] > 0) - .5)[:, None]
        # Round a corner the rows bend less than the line does
        out = []
        for k, r in enumerate(rows):
            q = base + inward * r / .47
            q /= np.linalg.norm(q, axis=1, keepdims=True)
            if k:
                q = q[self._into(q)[0] > r * .8]
                q = q[np.r_[True, np.linalg.norm(np.diff(q, axis=0), axis=1) > gap * .5]]
            out.append(q)
        have = np.concatenate(out)
        rng = np.random.default_rng(5)
        d = rng.normal(size=(60000, 3))
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        into = self._into(d)[0] / .47
        ok = into > rows[-1] / .47 + gap * .7
        d, into = d[ok], into[ok]
        apart = np.interp(into, [0, .35], [gap * 1.25, inner])
        pts = list(have)
        free = cKDTree(have).query(d)[0] > apart * .8
        d, apart = d[free], apart[free]
        near = np.full(len(d), 9.0)
        while len(d):
            q = d[0]
            pts.append(q)
            keep = np.linalg.norm(d - q, axis=1) > apart
            d, apart = d[keep], apart[keep]
        return np.array(pts), len(out[0])

    def _level(self, many, under):
        d, edge = self._spots(many)
        # Laid flat from below, where angles are kept, the even net on the ball is the even net on paper
        flat = np.c_[d[:, 0], d[:, 2]] / np.maximum(1 + d[:, 1:2], 1e-3)
        f = Delaunay(flat).simplices
        f = f[(self._into(self._norm(d[f].mean(1)))[0] > -.011) & ~(f < edge).all(1)]
        g = np.cross(d[f[:, 1]] - d[f[:, 0]], d[f[:, 2]] - d[f[:, 0]])
        f = np.where(((g * d[f[:, 0]]).sum(1) < 0)[:, None], f[:, ::-1], f)
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        d, f = d[ids], inv.reshape(-1, 3)
        S = scalp()
        ang = np.c_[np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(np.clip(d[:, 1], -1, 1)))]
        foot = np.stack([S.at(*a) for a in ang])
        soft = step(self._into(d)[0], .02, .10)[:, None]
        foot = foot * (1 - soft) + (CORE + d * rounded(d)[:, None]) * soft
        n = S.gap(foot)[1]
        up, into, phi, el = self._up(foot, d, under)
        up = self._clear(foot, n, up, f, edge)
        v = foot + n * up[:, None]
        # How it leans, from the height close by: finer than the net can carry
        s = np.cross(n, [0, 1.0, .01])
        s /= np.linalg.norm(s, axis=1, keepdims=True)
        t = np.cross(n, s)
        e, m = .012, n.copy()
        for way in (s, t):
            a, b = (foot + way * e * k for k in (1, -1))
            ha, hb = (self._up(q, self._norm(q - CORE), under)[0] for q in (a, b))
            slope = np.clip((ha - hb) / (2 * e), -1.2, 1.2) * np.clip((into - .002) / .01, .35, 1)
            m -= way * slope[:, None]
        m = self._norm(m)
        if under is not None:
            f = f[~under.hides(v[f].mean(1))]
            ids, inv = np.unique(f.ravel(), return_inverse=True)
            v, m, foot, into, phi, el, f = v[ids], m[ids], foot[ids], into[ids], phi[ids], el[ids], inv.reshape(-1, 3)
        sky = mk.shade(v, m, [(v, f), (S.v, S.f)], rays=26, reach=.42, deep=.5, lift=.008)
        tone = sky * self.tone(phi, el, into) * (1 + self.patchy * (self.soft(foot) + .7 * self.fine(foot)))
        old, f, uv = clipped_map(v, f, foot)
        return v[old], f, m[old], tone[old], uv

    def _clear(self, foot, n, up, f, edge):
        """A flat triangle cuts through a round head: its corners are raised until the middle is clear."""
        mix = np.array([[1, 1, 1], [2, 1, 1], [1, 2, 1], [1, 1, 2], [1, 1, 0], [0, 1, 1], [1, 0, 1]], float)
        mix /= mix.sum(1, keepdims=True)
        f = f[(f >= edge).all(1)]
        up = up.copy()
        for _ in range(12):
            q = np.einsum("kc,fcx->kfx", mix, (foot + n * up[:, None])[f]).reshape(-1, 3)
            phi, el, _r = polar(q)
            miss = np.clip(.006 + swell(phi, el) - scalp().near_gap(q)[0], 0, .03)
            if miss.max() < .001:
                break
            more = np.zeros(len(up))
            for c in range(3):
                np.maximum.at(more, np.tile(f[:, c], len(mix)), miss)
            up += more * .7
        return up

    @staticmethod
    def _norm(x):
        return x / np.maximum(np.linalg.norm(x, axis=1, keepdims=True), 1e-9)

    brow = False

    def mesh(self, near, far, under=None):
        return [self._level(many, seen(under, False, self.brow)) for many in (near, far)]


def buzz():
    """Clipped close all over, a little longer on top: velvet, with a sharp line at the brow."""
    line = np.array([(0, 28), (12, 28.6), (22, 30), (30, 32), (37, 31.5), (44, 26), (52, 13), (59, -1), (64, -12), (68, -18), (73, -16), (78, -2), (86, 2), (98, 1), (105, -7), (111, -24), (125, -34), (150, -42), (180, -44)], float)

    def height(phi, el):
        side = np.interp(np.abs(phi), [0, 40, 75, 130, 180], [0, .25, 1, .9, .75])
        return np.interp(el - 10 * (1 - side), [-45, -20, 10, 35, 62], [.010, .015, .021, .032, .042])

    def tone(phi, el, into):
        fade = np.interp(height(phi, el), [.012, .022, .034], [1.3, 1.1, .96])  # skin shimmers through where it is shortest
        return fade * np.interp(into, [0, .02, .08], [1.12, 1.06, 1])
    return fits(Nap(height, line, tone), near=1100, far=200, bare=(1800, 300))


# ------------------------------------------------------------------ long on top, clipped at the sides

class Mixed(Volume):
    """A volume with a height of its own above a line round the head, and clipped below it. edge: (phi, el) of
    that line; nap: height of what is clipped, a function of phi and el; over: degrees from one to the other, or
    (phi, degrees) where it is a step in one place and a slope in another."""

    def __init__(self, points, edge, nap, over=5, line=LINE, seed=0, **kw):
        super().__init__(points, line=line, seed=seed, **kw)
        ph, el = np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij")

        def round_(x):
            a, b = np.array(sorted(((q + 180) % 360 - 180, y) for q, y in x), float).T
            at = gaussian_filter1d(np.interp(np.arange(-180, 180), np.r_[a - 360, a, a + 360], np.r_[b, b, b]), 3, mode="wrap")
            return np.r_[at, at[0]][:, None]
        k = step((el - round_(edge)) / round_(over if np.ndim(over) else [(0, over)]), -.3, .7)
        short = nap(ph, el) + swell(ph, el)
        in_ = np.clip(self.into / .05, 0, 1)
        short = np.where(self.into > 0, .006 + (short - .006) * (1 - (1 - in_) ** 2), self.grid)
        self.grid = np.where(self.into > 0, np.maximum(short * (1 - k) + self.grid * k, np.minimum(short, .02)), self.grid)
        self.high = short * (1 - k) + self.high * k


def reaching(vol, locks):
    """A volume that knows how high its locks stand, so that a hat presses down all of them."""
    q = np.concatenate([l["p"] + l["n"] * l["b"][:, None] for l in locks])
    wide = np.concatenate([l["a"] for l in locks])
    phi, el, _ = polar(q)
    high = np.maximum(scalp().near_gap(q)[0], 0)
    P, E = np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij")
    d, w = dirs(P.ravel(), E.ravel()), dirs(phi, el)
    r, j = cKDTree(w).query(d, k=40)
    top = np.where(r * .47 < wide[j] * 1.1 + .01, high[j], 0).max(1).reshape(P.shape)
    vol.high = np.maximum(vol.high, gaussian_filter(top, 1.0))
    return vol


class Shorn(Pressed):
    """Locks over a volume that is clipped in places: there the strand map is laid as on a buzz cut."""

    def _dress(self, v, f, n, under):
        v, f, n, tone, uv = super()._dress(v, f, n, under)
        at = v if under is None else under.open_up(self, v)[0]
        mid = at[f].mean(1)
        phi, el, _ = polar(mid)
        bare = (self._locks(mid, 16)[0].min(1) > self.knit * .6) & (self.volume(phi, el) < .035)
        # A face alone among the other kind follows its neighbours
        pal = cKDTree(mid).query(mid, k=7)[1]
        bare = bare[pal].mean(1) > .5
        if not bare.any():
            return v, f, n, tone, uv
        old, g, uv2 = clipped_map(v, f[bare], v)
        out = f.copy()
        out[bare] = g + len(v)
        short = .84
        v, n, tone, uv = np.r_[v, v[old]], np.r_[n, n[old]], np.r_[tone, tone[old] * short], np.r_[uv, uv2]
        ids, inv = np.unique(out.ravel(), return_inverse=True)
        return v[ids], inv.reshape(-1, 3), n[ids], tone[ids], uv[ids]


def rows(*made, m=6):
    """Guides of the same number of points, however many each was drawn with."""
    out = []
    for r in made:
        g = guide(*r)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(g[:, :3], axis=0), axis=1))]
        out.append(np.c_[spline(g[:, :3], m), np.interp(np.linspace(0, run[-1], m), run, g[:, 3])])
    return out


SIZE = float(os.environ.get("VOXEL", .013))


def undercut():
    """Shaved at the sides and behind; the long top is parted on the left and thrown over to the right.
    Under a hat the top lies flat and only the longest locks come out, down the right temple."""
    edge = [(-46, 28), (-56, 41), (-75, 50), (-100, 53), (-122, 49), (-140, 45), (-160, 42), (180, 39), (150, 37), (125, 35), (105, 31), (90, 24), (76, 13), (66, 3), (58, 2), (50, 8), (0, 14), (-36, 14)]
    nap = lambda phi, el: np.interp(el, [-45, -20, 10, 40], [.009, .015, .016, .017])
    top = lambda: Mixed([(0, 90, .11), (-62, 68, .09), (0, 62, .125), (60, 66, .12), (-22, 42, .115), (20, 42, .12), (50, 34, .10), (64, 8, .056), (62, 18, .065), (80, 26, .078), (92, 45, .095), (180, 64, .08), (170, 48, .048), (145, 45, .066), (-150, 55, .034), (-125, 60, .046), (-100, 66, .07), (-54, 48, .06), (0, 30, .05), (30, 30, .045), (52, 14, .035)],
                        edge, nap, over=[(-46, 14), (-110, 14), (-150, 11), (170, 8), (130, 5), (60, 5), (0, 5)], soft=.045, seed=6)
    # One fan from the front of the parting to the crown: over to the right, then back, then down behind
    fan = rows(((-44, 30, .018), (-26, 45, .155), (18, 53, .19), (57, 33, .15), (74, -8, .062)),
               ((-52, 39, .018), (-30, 58, .16), (40, 62, .18), (72, 40, .14), (84, 3, .072)),
               ((-61, 47, .018), (-44, 71, .145), (72, 66, .16), (87, 42, .13), (94, 10, .074)),
               ((-72, 53, .018), (-72, 77, .13), (110, 69, .14), (110, 46, .115), (111, 19, .070)),
               ((-84, 57, .018), (-118, 78, .105), (140, 71, .115), (132, 52, .10), (130, 25, .058)))
    behind = rows(((-84, 57, .018), (-118, 78, .105), (140, 71, .115), (132, 52, .10), (130, 25, .058)),
                  ((-97, 58, .018), (-133, 73, .078), (166, 66, .086), (155, 49, .072), (151, 27, .044)),
                  ((-108, 57, .018), (-141, 66, .048), (-174, 58, .056), (178, 44, .046), (174, 28, .030)),
                  ((-115, 54, .018), (-138, 57, .034), (-157, 50, .034), (-166, 41, .027), (-169, 31, .018)))
    front = rows(((-44, 30, .02), (-27, 43, .155), (16, 51, .185), (54, 35, .15), (68, 1, .060)),
                 ((-25, 29, .02), (-10, 40, .15), (22, 45, .18), (52, 28, .13), (65, -10, .046)),
                 ((0, 29, .02), (10, 37, .12), (31, 38, .145), (52, 21, .105), (62, 0, .046)),
                 ((20, 29, .015), (28, 34, .075), (39, 31, .09), (51, 16, .06), (58, 3, .03)))
    fringe = rows(((-14, 42, .10), (12, 40, .11), (34, 30, .08), (50, 9, .044), (59, -12, .028)),
                  ((-10, 40, .10), (20, 42, .12), (44, 31, .08), (58, 11, .046), (66, -10, .034)),
                  ((10, 44, .10), (38, 42, .12), (58, 28, .08), (68, 9, .046), (74, -13, .036)),
                  ((30, 50, .10), (58, 42, .12), (74, 25, .08), (80, 8, .05), (82, -2, .038)))
    fat = dict(taper=(.45, .85, 1.05, 1.05, 1, .78, .28), bed=.34, m=9, rib=.16)
    ends = np.array([1, 1, 1, 1, .95, .8, .55])  # a lock thins out before it stops, or it looks sawn off
    p = combed(fan, 15, .185, .072, 42, jitter=.014, length=(.62, .72), roll=14, vary=.2, **dict(fat, taper=(.45, .85, 1.05, 1.05, 1, .9, .7)))
    p += combed(front, 8, .18, .070 * ends, 43, jitter=.014, length=(.80, 1.05), roll=14, tone=1.02, vary=.22, **fat)
    proud = [g + np.outer(np.array([0, .5, 1, 1, 1, .8]) * .024, [0, 0, 0, 1]) for g in fan[:4]]
    p += combed(proud, 5, .10, .040 * ends, 44, jitter=.014, length=(.62, .80), roll=10, tone=1.06, vary=.08, **dict(fat, bed=.3))
    # The long side: five heavy locks across the shaved side, the longest by the temple. Each sweeps back at
    # its end, so that it lies on the next and the edge is one falling line
    side = [([(-44, 32, .02), (-10, 50, .17), (30, 53, .19), (56, 37, .155), (69, 13, .078), (78, -10, .034)], .27, .0, 4),
            ([(-50, 42, .02), (-14, 62, .165), (42, 61, .185), (68, 43, .15), (80, 23, .080), (92, 8, .040)], .24, .0, 4),
            ([(-60, 50, .02), (-26, 74, .155), (62, 67, .17), (81, 47, .14), (92, 25, .074), (106, 7, .034)], .30, .0, 4),
            ([(-72, 55, .02), (-66, 80, .135), (92, 71, .15), (99, 52, .125), (109, 34, .066), (122, 20, .034)], .25, .0, 4),
            ([(-86, 58, .02), (-114, 78, .108), (130, 71, .12), (119, 54, .11), (124, 36, .058), (137, 21, .030)], .28, .0, 4)]
    # Behind it thins out into the short hair, so that the back has no edge
    away = [([(-96, 58, .018), (-132, 73, .080), (168, 67, .088), (143, 54, .076), (141, 40, .046), (152, 28, .024)], .27, .0),
            ([(-104, 57, .018), (-140, 67, .058), (-176, 61, .066), (170, 49, .052), (168, 37, .030), (174, 28, .019)], .24, .0),
            ([(-111, 56, .018), (-139, 61, .042), (-162, 56, .046), (-174, 46, .035), (-178, 36, .023), (-174, 28, .016)], .22, .0),
            ([(-116, 53, .018), (-136, 56, .032), (-150, 51, .032), (-158, 43, .025), (-162, 36, .017)], .19, .0)]
    heavy = (.6, .88, 1, 1.05, 1.05, 1.04, 1.02, .98, .92, .84, .74, .62, .49, .37, .26, .14)
    p += sheet(side + away[:1], 22, .18, .045, 45, .93) + sheet(away, 10, .17, .026, 46, .90)
    p += clumps(away, .030, 47, bed=.55) + clumps(side, .056, 48, tone=1.02, tight=.40, taper=heavy)
    flat = [l for l in combed(fan, 14, .185, .06, 42, length=(.5, .6), **fat) + combed(behind, 10, .17, .05, 45, length=(.9, 1), **fat)]
    out = combed(fringe, 8, .115, .038, 46, jitter=.010, length=(.84, 1.06), roll=8, vary=.2, tone=1.03, **dict(fat, taper=(.6, .9, 1.05, 1.05, 1, .8, .34)))
    make = lambda locks: Shorn(reaching(top(), locks), locks, size=SIZE, fill=.02, knit=.010)
    return fits(make(p), make(flat + out), make(flat))


# ------------------------------------------------------------------ combed

class Parting:
    """A line where hair falls to either side, down to the skin. line: (phi, el) from the brow back; wide: half its
    width at the skin along it."""

    def __init__(self, line, wide=(.009, .009, .009, .009, .008, .003, -.012, -.03), slope=.14):
        d = spline(dirs(*np.array(line, float).T), 160)
        self.wide, self.slope, self.tree = np.interp(np.linspace(0, 1, 160), np.linspace(0, 1, len(wide)), wide), slope, cKDTree(d / np.linalg.norm(d, axis=1, keepdims=True))

    def _near(self, q):
        d = q - CORE
        return self.tree.query(d / np.maximum(np.linalg.norm(d, axis=1), 1e-6)[:, None])

    def off(self, q):
        """How far q lies beside the line, in studs. Where the hair has closed over it, that is far."""
        a, j = self._near(q)
        return a * .47 + (self.wide[j] < .002)

    def __call__(self, q):
        a, j = self._near(q)
        high = scalp().near_gap(q)[0]
        return np.minimum(self.wide[j] + self.slope * np.maximum(high, 0) - a * .47, high + .03)


def sidepart():
    """Parted on the left and combed across: full where it leaves the parting, close at the ears and the neck."""
    vol = Volume([(0, 90, .10), (-26, 32, .03), (-33, 55, .05), (-50, 70, .06), (0, 38, .085), (12, 50, .115), (30, 62, .115), (60, 60, .105), (60, 38, .075), (90, 45, .09), (90, 24, .045), (110, 30, .062), (72, 30, .065),
                  (180, 74, .105), (118, 76, .125), (126, 62, .112), (142, 60, .10), (-145, 62, .098), (-148, 40, .088), (180, 48, .085), (180, 20, .05), (180, -8, .026), (180, -35, .014), (140, 40, .082), (-140, 42, .078), (135, 8, .035), (-135, 8, .035), (120, -15, .018), (-120, -15, .018),
                  (-50, 40, .045), (-75, 38, .05), (-90, 58, .06), (-90, 18, .042), (-106, 22, .05), (62, 5, .018), (-62, 5, .018), (90, 7, .020), (-90, 7, .022), (-80, 15, .036), (-101, 13, .038), (100, 13, .034)], soft=.055, seed=7)
    over = rows(((-25.5, 31, .014), (-12, 38, .09), (15, 43, .135), (45, 36, .10), (70, 17, .035)),
                ((-26, 36, .014), (-7, 48, .13), (25, 51, .155), (59, 41, .105), (84, 19, .028)),
                ((-29, 46, .014), (1, 60, .145), (43, 58, .145), (77, 41, .095), (99, 16, .028)),
                ((-34, 58, .016), (16, 74, .135), (76, 64, .13), (101, 42, .088), (116, 12, .030)),
                ((-50, 70, .018), (100, 84, .12), (121, 66, .115), (129, 40, .08), (135, 8, .036), (139, -18, .014)))
    brow = rows(((-25, 29.2, .012), (-10, 36, .085), (16, 41, .13), (45, 34, .095), (68, 16, .035)),
                ((-6, 29.5, .008), (5, 36, .095), (25, 40, .12), (49, 31, .08), (66, 14, .03)),
                ((12, 29.3, .008), (21, 35, .075), (36, 36, .09), (53, 25, .055), (64, 8, .022)),
                ((28, 28.5, .006), (36, 32, .05), (46, 27, .05), (56, 14, .032), (62, 0, .014)))
    under = rows(((-28, 30, .012), (-39, 31, .036), (-50, 21, .030), (-58, 8, .021), (-65, -8, .010)),
                 ((-31, 43, .012), (-51, 42, .055), (-69, 32, .058), (-81, 18, .038), (-89, 5, .014)),
                 ((-42, 57, .012), (-71, 56, .065), (-93, 43, .065), (-105, 24, .045), (-111, 3, .02)),
                 ((-62, 69, .014), (-105, 68, .072), (-122, 52, .07), (-129, 28, .05), (-133, 3, .026), (-136, -22, .012)),
                 ((-95, 79, .018), (-140, 72, .09), (-147, 52, .082), (-150, 26, .058), (-152, -2, .030), (-154, -31, .012)))
    back = rows(((126, 74, .05), (138, 59, .10), (142, 40, .085), (145, 18, .055), (148, -5, .030), (150, -32, .012)),
                ((168, 76, .05), (170, 60, .095), (171, 42, .082), (171, 18, .055), (171, -7, .032), (171, -38, .012)),
                ((-130, 79, .04), (-151, 64, .095), (-155, 43, .084), (-158, 18, .057), (-160, -5, .031), (-162, -35, .012)))
    neat = dict(taper=(.6, .95, 1, 1, .92, .68, .12), bed=.5, vary=.16, m=8, rib=.18, roll=5)
    soft = dict(neat, taper=(.6, .95, 1, 1, .95, .8, .55, .3, .12), m=11)  # ends that thin out on the way, some sooner than others
    # What lies under them is closed and ends in one clean line, as a barber leaves it
    p = ring(lambda q: hairline(q) + np.interp(abs(q), [40, 60, 110, 180], [12, 24, 30, 44]), lambda q: np.interp(abs(q), [92, 100, 112, 122], [1, 5, 5, 1]), lambda q: np.interp(abs(q), [40, 60, 110, 180], [.02, .02, .022, .03]), 50, .11, .020, 71, turn=10, length=(.97, 1.01), end=.008, taper=(.7, 1, 1.05, 1.0, .75), vary=.08, tone=.97, phis=np.linspace(60, 286, 15), jitter=.010, m=6, bed=.55, root=.98)  # they begin where the others thin out, so no dark roots
    p += combed(back, 13, .125, .034, 72, jitter=.011, length=(.93, 1.03), **soft)  # shorter, and their ends make a ledge across the back
    p += combed(under, 16, .115, .032, 73, jitter=.009, length=(.90, 1.03), **soft)
    p += combed(over, 21, .135, .040, 74, jitter=.010, length=(.92, 1.06), **neat)
    p += combed(brow, 9, .120, .038, 75, jitter=.010, length=(.84, 1.05), tone=1.02, **neat)
    p += combed(over, 7, .045, .022, 76, jitter=.012, length=(.7, 1.0), tone=1.1, **dict(neat, roll=16, bed=.1))
    # Out of place: one lock that fell on the brow with a thin one beside it, and one that will not lie down at the crown
    for path, wide in [(((-6, 38, .105), (3, 37, .125), (9, 31, .095), (13, 24, .040), (15, 18, .016)), .05), (((5, 40, .125), (13, 37, .135), (17, 30, .085), (19, 25, .035)), .035), (((-140, 80, .085), (-170, 73, .100), (178, 64, .104), (172, 55, .100)), .045)]:
        p.append(lock(spline(guide(*path)[:, :3], 9), wide, .026, taper=(.4, .9, 1, .9, .7, .32), bed=.2, rib=.1, tone=1.05))
    return fits(Pressed(reaching(vol, p), p, size=SIZE, fill=.02, trim=lambda phi, q: .2 * np.clip((56 - np.abs(phi)) / 8, 0, 1), cut=Parting([(-26, 25), (-27, 33), (-30, 46), (-38, 60), (-58, 72), (-100, 79)])))
