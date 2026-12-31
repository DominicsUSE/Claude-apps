"""The short styles: Buzz, Undercut and SidePart. See styles.py and tress.py.

Clipped hair has no locks. `Nap` is a thin layer of even height, laid out from the hairline inward, that
thins out to bare skin at its edge. A map of stubble lies on it along the way hair grows.
"""
import copy, os
import numpy as np
from scipy.ndimage import gaussian_filter, gaussian_filter1d, map_coordinates, maximum_filter
from scipy.spatial import Delaunay, cKDTree
import make as mk
from hair import CORE, LINE, guide, hairline, polar, round_reach, scalp, spline
from heads import net
from tress import DEEP, Fit, Volume, combed
from styles import FITS, ring
from styles_long import Fine, clumps
from mathutils import Vector

# ------------------------------------------------------------------ clipped hair

SPECKS = .45  # studs of scalp the map of stubble covers. Its first quarter thins out to nothing: that is for the hairline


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
    if brow == "both":  # one cut for caps worn either way
        front, back = look, FITS["cap"].bare
        look = lambda p: front(p) | back(p)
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
    """Hair clipped to a height(phi, el) over the skin, up to a line. It takes the shape of every head (hair.near), so it
    needs no slack and has no edge to stand off. `thick(phi, el, into)`: how much of the skin it hides, from 0 to 1. The
    game mixes skin and dye by that, point by point, so at its line the hair ends in skin of the same colour."""
    brow = False

    def __init__(self, height, line=LINE, thick=lambda phi, el, into: 1, seed=1, wave=.5, ragged=.012, shine=1.0, upto=None):
        """line: rows of (phi, el), the same on both sides, or a function of phi. upto(phi, el): below nought where
        longer hair lies over it and it can be left out."""
        self.height, self.thick, self.ragged, self.shine, self.upto = height, thick, ragged, shine, upto
        th = np.linspace(-180, 180, 3601)
        e = line(th) if callable(line) else hairline(th, line)
        e = e + wave * (np.sin(np.radians(th) * 9 + seed) + .7 * np.sin(np.radians(th) * 17 + 2 * seed))
        self.line_at = np.r_[gaussian_filter1d(e[:-1], 14, mode="wrap"), 0]
        self.line_at[-1] = self.line_at[0]
        self.rim = dirs(th, self.line_at)
        self.rim_at = cKDTree(self.rim)
        self.soft, self.fine = Mist(.10, seed), Mist(.03, seed + 1)

    def _into(self, d):
        """How far inside the hairline, in studs, below nought outside it."""
        phi, el = np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(np.clip(d[:, 1], -1, 1)))
        return self.rim_at.query(d)[0] * .47 * np.where(el > np.interp(phi, np.linspace(-180, 180, 3601), self.line_at), 1, -1), phi, el

    def _up(self, d, under, sag):
        into, phi, el = self._into(d)
        top = self.height(phi, el)
        if under is not None:
            top = np.minimum(top, under.limit(CORE + d * round_reach(d)[:, None]) * .9)
        low = .0035 + sag
        x = np.clip(into / .09, 0, 1)
        # At its line it goes under the skin at so flat an angle that no step is seen there
        out = np.interp(into, [-.036, -.026, 0], [DEEP, -.004, low]) if sag < .005 else DEEP * 1.15
        return np.where(into > 0, low + np.maximum(top - low, sag) * x * x * (3 - 2 * x), out), into, phi, el

    def _spots(self, many):
        """Places on the unit ball: rows along the hairline and an even scatter inside them."""
        if many > 500:
            gap, rows, inner = .034, (-.040, -.026, .004, .030), .0405
        else:
            gap, rows, inner = .085, (-.012, .004, .06), .15
        wider = np.clip(((1800 if many > 500 else 300) / many) ** .5, 1, 1.25)
        gap, inner = gap * wider / .47, inner * wider / .47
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
                q = q[(self._into(q)[0] - r * .8) * np.sign(r) > 0]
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
        f = f[(self._into(self._norm(d[f].mean(1)))[0] > -.039) & ~(f < edge).all(1)]
        g = np.cross(d[f[:, 1]] - d[f[:, 0]], d[f[:, 2]] - d[f[:, 0]])
        f = np.where(((g * d[f[:, 0]]).sum(1) < 0)[:, None], f[:, ::-1], f)
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        d, f = d[ids], inv.reshape(-1, 3)
        foot = CORE + d * round_reach(d)[:, None]
        up, into, phi, el = self._up(d, under, .001 if many > 500 else .010)  # a wide triangle cuts the corner of a round head
        v = foot + d * up[:, None]
        # It leans as the skin does: across so thin a layer light has no slope to show
        e, n = .02, d.copy()
        for way in (np.cross(d, [0, 1.0, .013]), np.cross(d, np.cross(d, [0, 1.0, .013]))):
            way = self._norm(way)
            a, b = (self._norm(d + way * e * k) for k in (1, -1))
            n -= way * ((round_reach(a) - round_reach(b)) / (2 * e * .47))[:, None]
        n = self._norm(n)
        if under is not None:
            f = f[~under.hides(v)[f].all(1)]
        if self.upto:
            f = f[(self.upto(phi, el)[f] > 0).any(1)]
        if under is not None or self.upto:
            ids, inv = np.unique(f.ravel(), return_inverse=True)
            v, n, d, foot, into, phi, el, f = v[ids], n[ids], d[ids], foot[ids], into[ids], phi[ids], el[ids], inv.reshape(-1, 3)
        S = scalp()
        sky = mk.shade(foot + d * .012, n, [(S.v, S.f), (net().q, S.ear[1])], rays=26, reach=.42, deep=.5, lift=.004)
        ragged = into + self.ragged * (self.fine(foot) + .6 * self.soft(foot)) * np.clip(into / .02, 0, 1)
        share = np.where(into > 0, np.clip(self.thick(phi, el, ragged), 0, 1), 0)
        tone = np.c_[sky * self.shine, share, np.zeros(len(v))]
        old, f, uv = self._specks(f, d, into)
        return v[old], f, n[old], tone[old], uv

    def _specks(self, f, d, into):
        """Lays the map of stubble: in patches whose middle part of the map has no beginning and no end, and along the
        hairline in a band that starts where the map is empty. Answers the old vertex behind each new one, faces and coordinates."""
        c = plots()
        own = c["tree"].query(self._norm(d[f].mean(1)))[1]
        own[(into[f] < .085).all(1)] = -1
        corner = np.stack([f.ravel(), np.repeat(own, 3)], 1)
        ids, inv = np.unique(corner, axis=0, return_inverse=True)
        inv = inv.reshape(-1, 3)
        i, k = ids.T
        r, a = flow(CORE + d[i])
        a = (a - c["a"][k] + np.pi) % (2 * np.pi) - np.pi
        uv = np.c_[a * c["wide"][k], (np.interp(r, _r, _run) - np.interp(c["r"][k], _r, _run)) * .47] / SPECKS
        uv = np.clip(uv, -.3, .3) + np.c_[c["off"][k][:, 0], .56 + .14 * c["off"][k][:, 1]]
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(self.rim, axis=0), axis=1))] * .47
        turns = round(run[-1] / SPECKS)
        band = k < 0
        uv[band] = np.c_[run[self.rim_at.query(d[i[band]])[1]] / run[-1] * turns, .02 + np.maximum(into[i[band]], 0) / SPECKS]
        # Where the band meets its own beginning the map goes on instead of running back
        g = inv[own < 0]
        wrap = g[np.ptp(uv[g, 0], axis=1) > turns / 2]
        if len(wrap):
            low = np.unique(wrap[uv[wrap, 0] < turns / 2])
            new = np.full(len(i), -1)
            new[low] = len(i) + np.arange(len(low))
            hit = (own < 0) & (np.ptp(uv[inv, 0], axis=1) > turns / 2)
            inv[hit] = np.where((new[inv[hit]] >= 0) & (uv[inv[hit], 0] < turns / 2), new[inv[hit]], inv[hit])
            i, uv = np.r_[i, i[low]], np.r_[uv, uv[low] + [turns, 0]]
        return i, inv, uv

    @staticmethod
    def _norm(x):
        return x / np.maximum(np.linalg.norm(x, axis=1, keepdims=True), 1e-9)

    def mesh(self, near, far, under=None):
        return [self._level(many, seen(under, False, self.brow)) for many in (near, far)]


def nap(hair, near, far):
    """Clipped hair as styles.build takes it: with the map of stubble, and close to every head."""
    return dict(hair=hair, budget=(near, far), opts=dict(map="over_stubble", near=True))


def buzz():
    """Clipped close all over, a little longer on top. The scalp shimmers through it, more toward the neck and the
    ears, and round the face it ends in single hairs."""
    line = np.array([(0, 28), (12, 28.4), (22, 29), (32, 29.5), (40, 26.5), (47, 19), (53, 9), (58, 0), (62.5, -8), (66, -12.5), (70, -13.5), (74, -11.5), (78, -4), (83, .5), (90, 2.5), (98, 1.5), (105, -6), (112, -20), (122, -31), (140, -39), (160, -42.5), (180, -43)], float)

    def height(phi, el):
        side = np.interp(np.abs(phi), [0, 40, 75, 130, 180], [0, .25, 1, .9, .75])
        return np.interp(el - 10 * (1 - side), [-45, -34, -20, 10, 35, 62], [.007, .011, .013, .016, .024, .032])

    def thick(phi, el, into):
        a = np.abs(phi)
        full = np.interp(el, [-30, -5, 25, 50], [.66, .74, .86, .90])
        slow = np.interp(a, [0, 35, 60, 78, 100, 125, 180], [.075, .085, .07, .075, .10, .20, .22])  # how soon it is that thick
        return full * np.clip(into / slow, 0, 1) ** .75
    short = Nap(height, line, thick)
    low = copy.copy(short)
    low.brow = "both"
    return {"open": dict(hair=None, more=[nap(short, 1800, 300)]), "cap": False, "hat": dict(hair=None, more=[nap(low, 1100, 200)])}


# ------------------------------------------------------------------ long on top, clipped at the sides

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


def rows(*made, m=6):
    """Guides of the same number of points, however many each was drawn with."""
    out = []
    for r in made:
        g = guide(*r)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(g[:, :3], axis=0), axis=1))]
        out.append(np.c_[spline(g[:, :3], m), np.interp(np.linspace(0, run[-1], m), run, g[:, 3])])
    return out


SIZE = float(os.environ.get("VOXEL", .013))


# Where the long top of the undercut ends: along the parting on the left, low over the right side, higher behind
SHELF = [(-46, 27), (-54, 38), (-66, 46), (-85, 50), (-105, 50), (-125, 47), (-145, 42), (-165, 37), (180, 33), (160, 30), (140, 28), (120, 26), (100, 23), (82, 18), (70, 14), (60, 13), (52, 17), (42, 25), (30, 28.6), (0, 29), (-30, 29)]


def around(rows, smooth=4):
    """A line round the head through (phi, el), as a function of phi."""
    a, b = np.array(sorted(((q + 180) % 360 - 180, y) for q, y in rows), float).T
    at = gaussian_filter1d(np.interp(np.arange(-180, 180), np.r_[a - 360, a, a + 360], np.r_[b, b, b]), smooth, mode="wrap")
    return lambda phi: np.interp((np.asarray(phi, float) + 180) % 360 - 180, np.arange(-180, 181), np.r_[at, at[0]])


def undercut():
    """Shaved at the sides and behind; the long top is parted on the left, thrown over to the right and swept back there.
    What shows as its lower edge is one long lock after another lying along it, never a row of ends."""
    shelf = around(SHELF)
    line = around([(q, e) for q, e in LINE if q < 105] + [(-q, e) for q, e in LINE if q < 105] + [(s * q, e) for s in (-1, 1) for q, e in ((112, -22), (122, -32), (140, -40), (160, -44), (180, -45))], 2)
    sides = Nap(lambda phi, el: np.interp(el, [-45, -34, -20, 10, 40], [.007, .010, .011, .013, .015]), line,
                lambda phi, el, into: np.interp(el, [-30, -5, 25, 50], [.72, .78, .83, .86]) * np.clip(into / np.interp(np.abs(phi), [0, 35, 60, 78, 100, 125, 180], [.075, .085, .07, .075, .10, .18, .20]), 0, 1) ** .75,
                seed=6, upto=lambda phi, el: shelf(phi) + 9 + 9 * np.exp(-((phi + 44) / 16) ** 2) - el)
    low = copy.copy(sides)
    low.brow = "both"
    top = Volume([(0, 90, .10), (0, 62, .12), (60, 66, .115), (20, 42, .10), (-10, 40, .095), (50, 34, .065), (62, 18, .03), (80, 26, .05), (92, 45, .085), (110, 32, .045), (180, 64, .08), (170, 44, .038), (145, 38, .042), (-150, 55, .04), (-125, 58, .045), (-100, 60, .05), (-70, 56, .055), (-54, 46, .05), (0, 31, .05), (30, 31, .04)],
                 line=shelf, wave=0, soft=.06, seed=6)
    # One flow from the parting to the back of the head. The first row lies along the lower edge, the last beside the parting
    fan = rows(((22, 29.5, .012), (37, 35, .085), (56, 28, .078), (80, 23, .066), (108, 26, .058), (138, 30, .046), (166, 32, .022)),
               ((4, 29.8, .012), (24, 43, .125), (52, 39, .118), (80, 34, .100), (110, 35, .080), (142, 35, .058), (174, 34, .026)),
               ((-14, 30, .012), (6, 47, .150), (44, 51, .150), (78, 45, .126), (112, 43, .100), (146, 40, .070), (-178, 37, .030)),
               ((-32, 30.5, .012), (-10, 52, .152), (36, 64, .160), (80, 56, .142), (118, 51, .114), (152, 46, .080), (-172, 40, .032)),
               ((-46, 33, .014), (-26, 60, .145), (28, 77, .152), (90, 69, .142), (130, 59, .120), (160, 51, .084), (-168, 41, .032)),
               ((-56, 43, .014), (-44, 67, .125), (-18, 82, .138), (128, 78, .132), (150, 64, .114), (172, 54, .078), (-163, 42, .030)),
               ((-70, 51, .014), (-64, 72, .108), (-70, 85, .118), (172, 80, .116), (174, 66, .100), (-174, 55, .070), (-160, 44, .028)),
               ((-86, 54, .014), (-92, 70, .088), (-116, 78, .100), (-160, 72, .092), (-166, 60, .072), (-160, 51, .046), (-152, 43, .022)),
               ((-104, 54, .014), (-112, 64, .064), (-126, 67, .072), (-142, 63, .062), (-146, 55, .046), (-146, 48, .030), (-142, 43, .016)), m=8)
    flow_ = dict(taper=(.45, .85, 1.02, 1.05, 1.05, 1, .92, .80, .62, .42, .2), bed=.40, m=14, rib=.16)
    p = combed(fan, 24, .15, .040, 41, jitter=.004, length=(.80, .84), vary=.08, tone=.92, **dict(flow_, taper=(.6, 1, 1, 1, 1, .98, .9, .75, .5, .25)))
    p += combed(fan, 17, .175, .058, 42, jitter=.014, length=(.78, 1.0), roll=14, vary=.28, **flow_)
    proud = [g + np.outer(np.interp(np.arange(8), [0, 1, 2, 5, 7], [0, .5, 1, .8, .3]) * .026, [0, 0, 0, 1]) for g in fan]
    p += combed(proud, 10, .095, .044, 44, jitter=.018, length=(.60, 1.0), roll=14, tone=1.06, vary=.28, **flow_)
    # Two locks that did not stay up fall over the right temple
    p += clumps([([(4, 36, .10), (28, 42, .15), (50, 34, .125), (65, 20, .082), (74, 5, .046), (79, -5, .026)], .15, .03, 3),
                 ([(16, 34, .10), (42, 40, .135), (66, 29, .105), (84, 17, .070), (95, 8, .036)], .13, .03, 3)], .046, 48, tone=1.03, bed=.30)
    over = lambda phi, q: np.interp(np.asarray(phi) % 360, [34, 48, 112, 135, 200, 222], [0, .11, .11, .045, .045, 0])  # ends may lie on the short hair to the right and behind
    made = Pressed(reaching(top, p), p, size=SIZE, fill=.022, knit=.010, trim=over)
    back = copy.copy(made)
    back.brow = True
    return {"open": dict(hair=made, budget=(3300, 700), more=[nap(sides, 1100, 200)]), "cap": dict(hair=made, budget=(800, 210), more=[nap(low, 1000, 200)]),
            "hat": dict(hair=back, budget=(800, 210), more=[nap(low, 1000, 200)])}


# ------------------------------------------------------------------ combed

class Parting:
    """A line where hair falls to either side: at the line itself a hair's breadth of skin, and beside it hair that rises
    from nothing in a soft curve, as it does when it is combed away. line: (phi, el) from the brow back. wide: half the
    width of the skin along it; lift: how high hair may stand on the line, which closes it slowly toward its end."""
    spare = False  # small triangles along it even where no skin shows. Needed where little hair is left round it

    def __init__(self, line, wide=(0,), lift=(.012, .012, .013, .015, .019, .026, .04, .06, .09), high=.19, slow=.10):
        d = spline(dirs(*np.array(line, float).T), 160)
        along = lambda x: np.interp(np.linspace(0, 1, 160), np.linspace(0, 1, len(x)), x)
        self.wide, self.lift, self.high, self.slow = along(wide), along(lift), high, slow
        # A comb does not draw it with a ruler
        self.wide = self.wide * (1 + .25 * np.sin(np.arange(160) * .31) + .2 * np.sin(np.arange(160) * .83 + 1))
        self.tree = cKDTree(d / np.linalg.norm(d, axis=1, keepdims=True))

    def _near(self, q):
        d = q - CORE
        a, j = self.tree.query(d / np.maximum(np.linalg.norm(d, axis=1), 1e-6)[:, None])
        return a * .47, j

    def off(self, q):
        """How far q lies beside the line, in studs. Where the hair has closed over it, that is far."""
        a, j = self._near(q)
        return a + (self.lift[j] > .03 if self.spare else self.wide[j] < .002)

    def __call__(self, q):
        a, j = self._near(q)
        out = np.sqrt(a ** 2 + .016 ** 2) - .016 - self.wide[j]  # round at the bottom: a sharp one breaks up into beads
        most = self.lift[j] + np.where(out > 0, self.high * (1 - np.exp(-np.maximum(out, 0) / self.slow)), out * 2)
        return np.minimum(scalp().near_gap(q)[0] - most, .03)


# Side part: cut a little shorter than it grows, and below that clipped to nothing
TRIMMED = [(0, 29), (22, 28.5), (36, 27), (45, 22), (51, 13), (56, 3), (61, -5), (66, -9.5), (71, -10), (75, -6), (79, -.5), (84, 2), (90, 3), (98, 2.5), (105, -5), (112, -19), (125, -29), (150, -36), (180, -38)]


def sidepart():
    """Parted on the left and combed across: full where it leaves the parting, close at the ears and the neck, where it
    runs out into clipped hair."""
    line = np.array(TRIMMED, float)
    vol = Volume([(0, 90, .10), (-26, 32, .02), (-33, 55, .04), (-50, 70, .055), (0, 38, .085), (12, 50, .115), (30, 62, .115), (60, 60, .105), (60, 38, .075), (90, 45, .09), (90, 24, .045), (110, 30, .062), (72, 30, .065),
                  (180, 74, .105), (118, 76, .125), (126, 62, .112), (142, 60, .10), (-145, 62, .098), (-148, 40, .085), (180, 48, .088), (180, 20, .062), (180, -8, .038), (180, -35, .014), (140, 40, .082), (-140, 42, .078), (135, 8, .042), (-135, 8, .042), (120, -15, .020), (-120, -15, .020),
                  (-50, 40, .045), (-75, 38, .05), (-90, 58, .06), (-90, 18, .042), (-106, 22, .05), (62, 5, .018), (-62, 5, .018), (90, 7, .020), (-90, 7, .022), (-80, 15, .036), (-101, 13, .038), (100, 13, .034)], line=line, soft=.055, seed=7)
    over = rows(((-24.5, 31, .012), (-10, 38, .10), (15, 43, .140), (45, 36, .10), (70, 17, .035)),
                ((-25, 36, .012), (-6, 48, .135), (25, 51, .158), (59, 41, .105), (84, 19, .028)),
                ((-28, 46, .012), (2, 60, .145), (43, 58, .148), (77, 41, .095), (99, 16, .028)),
                ((-34, 58, .014), (17, 74, .135), (76, 64, .13), (101, 42, .088), (116, 12, .034)),
                ((-52, 70, .018), (100, 84, .12), (121, 66, .115), (129, 40, .084), (135, 8, .045), (139, -18, .020)))
    brow = rows(((-24, 29.2, .010), (-9, 36, .090), (16, 41, .13), (45, 34, .095), (68, 16, .035)),
                ((-6, 29.5, .008), (5, 36, .095), (25, 40, .12), (49, 31, .08), (66, 14, .03)),
                ((12, 29.3, .008), (21, 35, .075), (36, 36, .09), (53, 25, .055), (64, 8, .022)),
                ((28, 28.5, .006), (36, 32, .05), (46, 27, .05), (56, 14, .032), (62, 0, .014)))
    under = rows(((-29, 30, .010), (-39, 31, .036), (-50, 21, .030), (-58, 8, .021), (-65, -6, .010)),
                 ((-32, 43, .010), (-51, 42, .052), (-69, 32, .056), (-81, 18, .038), (-88, 5, .016)),
                 ((-43, 57, .010), (-71, 56, .060), (-93, 43, .064), (-105, 24, .046), (-111, 3, .024)),
                 ((-64, 69, .014), (-105, 68, .070), (-122, 52, .070), (-129, 28, .053), (-133, 3, .034), (-136, -20, .016)),
                 ((-97, 79, .018), (-140, 72, .09), (-147, 52, .084), (-150, 26, .062), (-152, -2, .038), (-154, -28, .016)))
    back = rows(((126, 74, .05), (138, 59, .10), (142, 40, .088), (145, 18, .064), (148, -5, .040), (150, -30, .016)),
                ((168, 76, .05), (170, 60, .095), (171, 42, .086), (171, 18, .064), (171, -7, .042), (171, -34, .016)),
                ((-130, 79, .04), (-151, 64, .095), (-155, 43, .086), (-158, 18, .064), (-160, -5, .041), (-162, -32, .016)))
    neat = dict(taper=(.6, .95, 1, 1, .92, .68, .12), bed=.5, vary=.16, m=8, rib=.18, roll=5, root=.92)
    soft = dict(neat, taper=(.6, .95, 1, 1, .95, .8, .55, .3, .12), m=11, root=.95, tip=1.0)  # ends that thin out on the way, some sooner than others
    # What lies under them is closed. It begins high up, where the hair over it is thick, so its roots never show
    p = ring(lambda q: hairline(q, line) + np.interp(abs(q), [40, 60, 110, 180], [12, 26, 40, 66]), lambda q: np.interp(abs(q), [92, 100, 112, 122], [1, 4, 4, 1]), lambda q: np.interp(abs(q), [40, 60, 110, 180], [.02, .02, .030, .044]), 50, .11, .020, 71, turn=10, line=line, length=(.97, 1.01), end=.008, taper=(.7, 1, 1.05, 1.0, .75), vary=.08, tone=.98, phis=np.linspace(60, 286, 15), jitter=.010, m=8, bed=.55, root=1, tip=1)
    p += combed(back, 13, .125, .030, 72, jitter=.011, length=(.90, 1.03), **soft)
    p += combed(under, 16, .115, .032, 73, jitter=.009, length=(.90, 1.03), **soft)
    p += combed(over, 21, .135, .040, 74, jitter=.010, length=(.92, 1.06), **neat)
    p += combed(brow, 9, .120, .038, 75, jitter=.010, length=(.84, 1.05), tone=1.02, **neat)
    p += combed(over, 7, .045, .022, 76, jitter=.012, length=(.7, 1.0), tone=1.08, **dict(neat, roll=16, bed=.1))
    part = Parting([(-25.5, 24), (-26.5, 33), (-30, 46), (-38, 59), (-56, 71), (-100, 79), (-150, 76)])
    grown = Pressed(reaching(vol, p), p, size=SIZE, fill=.02, cut=part)
    # Below the cut line clipped hair runs on over the sideburns, round the ears and down the neck, and ends in skin
    slack = lambda a: np.interp(a, [0, 36, 43, 50, 60, 72, 82, 95, 104, 114, 130, 180], [-3, -3, 0, 3, 10, 12, 4, 5, 9, 12, 12, 12])
    edge = Nap(lambda phi, el: 0 * phi + .008, lambda phi: hairline(phi, line) - slack(np.abs(phi)),
               lambda phi, el, into: .92 * np.clip(into / np.interp(np.abs(phi), [0, 50, 62, 74, 84, 95, 114, 180], [.02, .02, .035, .042, .020, .022, .045, .055]), 0, 1) ** .8,
               seed=7, ragged=.010, upto=lambda phi, el: np.where(np.abs(phi) < 33, -1, hairline(phi, line) + np.interp(np.abs(phi), [90, 120], [9, 4]) - el))
    worn = copy.copy(grown)
    worn.window, worn.cut = .8, copy.copy(part)
    worn.cut.spare = True
    made = fits(grown, worn, near=1500, far=255, bare=(3700, 740))
    low = copy.copy(edge)  # under a hat the hair over it lies closer, so it goes on up to where the hat hides it
    low.upto = lambda phi, el: np.where(np.abs(phi) < 33, -1, 1)
    for way, one in made.items():
        one["more"] = [nap(edge, 560, 160) if way == "open" else nap(low, 400, 100)]
    return made
