"""The short styles: Buzz, Undercut and SidePart. See styles.py and tress.py.

Clipped hair has no locks. `Nap` is a thin layer of even height, laid out from the hairline inward so
that its edge is one clean line, with the strand map laid small and short along the way hair grows.
"""
import numpy as np
from scipy.ndimage import gaussian_filter, gaussian_filter1d, map_coordinates, maximum_filter
from scipy.spatial import Delaunay, cKDTree
import make as mk
from hair import CORE, LINE, G, guide, hairline, polar, scalp
from heads import step
from tress import DEEP, Fit, Style, Volume, combed, lock
from styles import FITS, ring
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


class Nap:
    """Hair clipped to a height(phi, el) all over, up to a line. tone(phi, el, into): its shade."""

    def __init__(self, height, line=LINE, tone=lambda phi, el, into: 1, seed=1, wave=.3, relief=.0035, patchy=.08):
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

    def mesh(self, near, far, under=None):
        return [self._level(many, under) for many in (near, far)]


def buzz():
    """Clipped close all over, a little longer on top: velvet, with a sharp line at the brow."""
    line = np.array([(0, 28), (12, 28.6), (22, 31), (31, 35), (38, 35.5), (45, 27), (53, 12), (59, -1), (64, -12), (68, -18), (73, -16), (78, -2), (86, 2), (98, 1), (105, -7), (111, -24), (125, -34), (150, -42), (180, -44)], float)

    def height(phi, el):
        side = np.interp(np.abs(phi), [0, 40, 75, 130, 180], [0, .25, 1, .9, .75])
        return np.interp(el - 10 * (1 - side), [-45, -20, 10, 35, 62], [.010, .015, .021, .032, .042])

    def tone(phi, el, into):
        fade = np.interp(height(phi, el), [.012, .022, .034], [1.3, 1.1, .96])  # skin shimmers through where it is shortest
        return fade * np.interp(into, [0, .02, .08], [1.12, 1.06, 1])
    made = Nap(height, line, tone)
    return {"open": dict(hair=made, budget=(1800, 300)), "cap": dict(hair=made, budget=(1100, 200)), "hat": dict(hair=made, budget=(1100, 200))}
