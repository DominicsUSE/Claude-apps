"""The head under the hair, the tools every style is drawn with, and beards.

`scalp()` answers where the skin is, `guide`, `spline` and `comb` lay paths over it, `slim`
says how far hair moves in to meet each of the eight heads. The styles themselves are drawn
in styles.py and the styles_*.py beside it, from the solid locks of tress.py.
Run it to pack styles and beards for the game: python hair.py [names]
"""
import os, sys
import numpy as np
import bpy
import human as h
import studio as st
import cloth as c
import make as mk
import heads as H
from heads import step
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from scipy.ndimage import gaussian_filter, map_coordinates, maximum_filter
from scipy.spatial import cKDTree

CORE = np.array([0, 5.68, -0.19])  # the middle of the skull: hair is placed by angles seen from here
_c = {}


# ------------------------------------------------------------------ the head under the hair

class Scalp:
    """The largest of the eight heads, without its ears, as something to grow hair on."""

    def __init__(self):
        N = H.net()
        at = f"{os.environ['S']}/arttry/cache/scalp.npy"
        if os.path.exists(at):
            q = np.load(at)
        else:
            n = mk.normals(N.q, N.f)
            far = np.zeros(N.n)
            for name in H.FACES:
                far = np.maximum(far, ((N.map @ H.sculpt(name)[:13380] - N.q) * n).sum(1))
            q = N.q + n * np.minimum(far, .06)[:, None]
            os.makedirs(os.path.dirname(at), exist_ok=True)
            np.save(at, q)
        i, d = h.target("ears/l-ear-trans-up")
        m = np.linalg.norm(d, axis=1)
        e = np.zeros(19158)
        e[i[m > m.max() * .88]] = 1
        e = N.map @ e[:13380] > .5
        ear = e | (cKDTree(N.q[e]).query(N.q * [-1, 1, 1])[0] < .004)
        self.ear = (N.q[ear], N.f[ear[N.f].all(1)])
        self.ear_ids = np.flatnonzero(ear)
        f = N.f[~ear[N.f].any(1)]
        # Close the holes the ears leave
        edge = {}
        for t in f:
            for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
                edge[(a, b)] = 1
        open_ = [(a, b) for a, b in edge if (b, a) not in edge]
        # with the bulge a head has there, not with a flat lid
        import trimesh
        k = ~ear & (h.above_hat(q) > -.35) & (q[:, 1] > 5.2)
        hull = trimesh.convex.convex_hull(q[k])
        hull = BVHTree.FromPolygons(hull.vertices.tolist(), hull.faces.tolist())
        v, extra = q.tolist(), []
        for s in (-1, 1):
            best = []
            follow = dict(open_)
            while follow:
                row = [next(iter(follow))]
                while row[-1] in follow:
                    row.append(follow.pop(row[-1]))
                row = row[:-1]
                if s * q[row][:, 0].mean() > .2 and len(row) > len(best):
                    best = row
            row = best
            mid = q[row].mean(0)
            last = row
            for t in (.3, .6, .85):
                new = []
                for i in row:
                    p = q[i] * (1 - t) + mid * t
                    hit = hull.ray_cast(Vector([s * 1.0, p[1], p[2]]), Vector((-s, 0, 0)), 2)
                    if hit[0] is not None and s * hit[0][0] > s * p[0]:
                        p = p + (np.array(hit[0]) - p) * min(1, t * 1.6)
                    v.append(p.tolist())
                    new.append(len(v) - 1)
                m = len(row)
                for j in range(m):
                    a_, b_, c1, d1 = last[j], last[(j + 1) % m], new[(j + 1) % m], new[j]
                    extra += [(b_, a_, d1), (b_, d1, c1)]
                last = new
            v.append(np.mean([v[i] for i in last], 0).tolist())
            extra += [(last[(j + 1) % m], last[j], len(v) - 1) for j in range(m)]
        self.v, self.f = np.array(v), np.r_[f, np.array(extra)]
        self.n = mk.normals(self.v, self.f)
        self.tree = BVHTree.FromPolygons(self.v.tolist(), self.f.tolist())
        # A dense cloud of its surface, for distances
        a, b, d = (self.v[self.f[:, k]] for k in range(3))
        na, nb, nd = (self.n[self.f[:, k]] for k in range(3))
        ps, ns = [], []
        for i in range(5):
            for j in range(5 - i):
                w = np.array([i, j, 4 - i - j]) / 4
                ps.append(a * w[0] + b * w[1] + d * w[2])
                ns.append(na * w[0] + nb * w[1] + nd * w[2])
        self.p, self.pn = np.concatenate(ps), np.concatenate(ns)
        self.near = cKDTree(self.p)

    def gap(self, p):
        """Height above the skin and the way out of it."""
        d, i = self.near.query(p, k=8)
        w = 1 / (d + 1e-3) ** 2
        w /= w.sum(1, keepdims=True)
        n = (self.pn[i] * w[..., None]).sum(1)
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        return (((p[:, None] - self.p[i]) * self.pn[i]).sum(2) * w).sum(1), n

    def near_gap(self, p):
        """The same read off a fine grid round the head: for the many points of a solid."""
        low, size = np.array([-.8, 4.9, -1.05]), .02
        if not hasattr(self, "grid"):
            at = f"{os.environ['S']}/arttry/cache/gap.npy"
            if not os.path.exists(at):
                n = (np.array([.8, 6.75, .85]) - low) / size
                q = np.stack(np.meshgrid(*[np.arange(int(k) + 1) * size + o for k, o in zip(n, low)], indexing="ij"), -1)
                d, way = zip(*[self.gap(x) for x in np.array_split(q.reshape(-1, 3), 12)])
                np.save(at, np.c_[np.concatenate(d), np.concatenate(way)].reshape(*q.shape[:3], 4).astype(np.float32))
            self.grid = np.load(at)
        x = ((p - low) / size).T
        d, a, b, c_ = (map_coordinates(self.grid[..., k], x, order=1, mode="nearest") for k in range(4))
        n = np.stack([a, b, c_], 1)
        return d, n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)

    def at(self, phi, el, up=0.0):
        """A place on the head: phi 0 is the face, 90 the rider's right, 180 the back; el 90 the crown."""
        a, e = np.radians(phi), np.radians(el)
        d = np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)])
        hit = self.tree.ray_cast(Vector(CORE + d * 3), Vector(-d), 3)
        p = np.array(hit[0]) if hit[0] is not None else CORE + d * .4
        if up:
            p = p + self.gap(p[None])[1][0] * up
        return p


def scalp():
    if "scalp" not in _c:
        _c["scalp"] = Scalp()
    return _c["scalp"]


def polar(p):
    d = p - CORE
    r = np.linalg.norm(d, axis=1)
    return np.degrees(np.arctan2(d[:, 0], -d[:, 2])), np.degrees(np.arcsin(np.clip(d[:, 1] / r, -1, 1))), r


# The eight heads share a skull but not a neck: some are a tenth of a stud slimmer at the nape than
# the largest, which hair is cut on. How much, for every 15 degrees round and every 10 up.
ROUND, UP = np.arange(-180, 181, 15), np.arange(-70, 41, 10)


def slim(name):
    at = f"{os.environ['S']}/arttry/cache/slim2-{name}.npy"
    if not os.path.exists(at):
        N, S_ = H.net(), scalp()
        n = mk.normals(N.q, N.f)
        q = N.map @ H.sculpt(name)[:13380]
        # Nearest, not along the normals: the net slides over the skin from face to face
        ear = np.zeros(N.n, bool)
        ear[S_.ear_ids] = True
        tree = BVHTree.FromPolygons(q.tolist(), N.f[~ear[N.f].any(1)].tolist())
        out = np.zeros((len(ROUND), len(UP)))
        for i, phi in enumerate(ROUND):
            for j, el in enumerate(UP):
                p = S_.at(phi, el)
                way = S_.near_gap(p[None])[1][0]
                hit = tree.ray_cast(Vector(p + way * .12), Vector(-way), .4)
                out[i, j] = np.nan if hit[0] is None or hit[3] > .235 or (abs(abs(phi) - 90) < 20 and el < 10) else .12 - hit[3]
        for row in out.T:  # behind the ears: from either side
            ok = ~np.isnan(row)
            row[:] = np.interp(ROUND, ROUND[ok], row[ok])
        out = gaussian_filter(out, .6, mode=("wrap", "nearest"))
        out *= np.interp(np.abs(ROUND), [45, 70], [0, 1])[:, None] * np.interp(UP, [20, 35], [1, 0])
        np.save(at, np.clip(out, -.13, .03))
    return np.load(at)


def slimmed(v, name, grid=None):
    """Moves hair in to the head it is worn on. client/Stock does the same."""
    grid = slim(name) if grid is None else grid
    phi, el, _ = polar(v)
    d = map_coordinates(grid, [(phi + 180) / 15, (el - UP[0]) / 10], order=1, mode="nearest")
    d *= np.clip((v[:, 1] - CORE[1] + .95) / .35, 0, 1)  # what lies on the shoulders stays there
    way = (v - CORE) * [1, .25, 1]
    return v + way / np.maximum(np.linalg.norm(way, axis=1, keepdims=True), 1e-6) * d[:, None]


# Clipped hair lies so close that it has to follow each head all over. How far the skin of a head is from the
# middle of the skull, less how far it is on the one hair is cut on: every 10 degrees round and up, along the ray.
NEAR_ROUND, NEAR_UP = np.arange(-180, 181, 10), np.arange(-60, 91, 10)


def ways(phi, el):
    a, e = np.radians(phi), np.radians(el)
    return np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], -1)


def reach(tree, d):
    """How far out the skin is in the directions d; not a number where an ear was cut away."""
    out = np.full(len(d), np.nan)
    for k, w in enumerate(d):
        hit = tree.ray_cast(Vector(CORE + w * 1.4), Vector(-w), 1.15)
        if hit[0] is not None:
            out[k] = 1.4 - hit[3]
    return out


def bald(name):
    """The skin of a face as the game shows it, without its ears; the largest head for None."""
    if name is None:
        return scalp().tree
    N, S_ = H.net(), scalp()
    ear = np.zeros(N.n, bool)
    ear[S_.ear_ids] = True
    return BVHTree.FromPolygons(H.skins(name)[0].tolist(), N.f[~ear[N.f].any(1)].tolist())


def closed(grid, phi):
    """Fills the gaps along each row from either side."""
    for row in grid.T:
        ok = ~np.isnan(row)
        row[:] = np.interp(phi, phi[ok], row[ok]) if ok.any() else 0
    return grid


def near(name):
    at = f"{os.environ['S']}/arttry/cache/near2-{name}.npy"
    if not os.path.exists(at):
        # Read four times as finely and averaged, so that a cell stands for all of it
        P, E = np.arange(-180, 180, 2.5), np.arange(-60, 90.1, 2.5)
        p, e = np.meshgrid(P, E, indexing="ij")
        far = closed(reach(bald(name), ways(p.ravel(), e.ravel())).reshape(p.shape), P) - round_reach(ways(p.ravel(), e.ravel())).reshape(p.shape)
        even = gaussian_filter(far, 1.0, mode=("wrap", "nearest"))
        even = np.r_[even[::4, ::4], even[:1, ::4]]
        # Between the cells the skin may bulge out; there the cells next to it rise by most of that
        back = map_coordinates(even, [((p + 180) / 10).ravel(), ((e + 60) / 10).ravel()], order=1, mode="nearest").reshape(p.shape)
        bulge = maximum_filter(np.maximum(far - back, 0), 5, mode=("wrap", "nearest"))[::4, ::4] * .7
        np.save(at, even + np.r_[bulge, bulge[:1]])
    return np.load(at)


def round_reach(d):
    """How far out the head is that clipped hair is cut on: the largest one, without its flat facets."""
    if "round" not in _c:
        q = np.random.default_rng(2).normal(size=(14000, 3))
        q /= np.linalg.norm(q, axis=1, keepdims=True)
        far = reach(bald(None), q)
        ok = ~np.isnan(far)
        _c["round"] = far[ok], cKDTree(q[ok])
    far, tree = _c["round"]
    r, j = tree.query(d, k=70)
    w = np.exp(-(r / .075) ** 2)
    return (w * far[j]).sum(1) / w.sum(1)


def neared(v, name):
    """Moves clipped hair in to the head it is worn on. client/Stock does the same."""
    phi, el, r = polar(v)
    d = map_coordinates(near(name), [(phi + 180) / 10, (el - NEAR_UP[0]) / 10], order=1, mode="nearest")
    return v + (v - CORE) / np.maximum(r, 1e-6)[:, None] * d[:, None]


# Hairline: elevation by angle from the face to the nape
LINE = np.array([(0, 29), (22, 28.5), (36, 27), (45, 22), (51, 13), (55.5, 3), (59, -6), (62, -14), (65, -19), (69, -21.5), (73, -20.5), (76, -15), (79, -6), (83, -.5), (89, 1), (98, 0), (105, -8), (111, -26), (125, -36), (150, -45), (180, -47)], float)


def hairline(phi, line=LINE, wave=0.0, seed=0):
    a = np.abs(phi)
    e = line(phi) if callable(line) else np.interp(a, line[:, 0], line[:, 1])  # one that differs from side to side is a function
    if wave:
        e = e + wave * (np.sin(np.radians(phi) * 9 + seed) + .7 * np.sin(np.radians(phi) * 17 + 2 * seed))
    return e


# ------------------------------------------------------------------ building pieces

def smooth(a, times=2):
    a = np.array(a, float)
    for _ in range(times):
        a[1:-1] = a[1:-1] * .5 + (a[:-2] + a[2:]) * .25
    return a


def spline(ctrl, m):
    """Catmull-Rom through control points, evenly spaced."""
    p = np.array(ctrl, float)
    if len(p) == 2:
        fine = np.linspace(p[0], p[1], 40)
    else:
        q = np.r_[[2 * p[0] - p[1]], p, [2 * p[-1] - p[-2]]]
        fine = []
        for k in range(len(p) - 1):
            a, b, c_, d = q[k:k + 4]
            t = np.linspace(0, 1, 24, endpoint=k == len(p) - 2)[:, None]
            fine.append(.5 * (2 * b + (c_ - a) * t + (2 * a - 5 * b + 4 * c_ - d) * t ** 2 + (3 * b - a - 3 * c_ + d) * t ** 3))
        fine = np.concatenate(fine)
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(fine, axis=0), axis=1))]
    u = np.linspace(0, s[-1], m)
    return np.stack([np.interp(u, s, fine[:, k]) for k in range(3)], 1)


RIBS = {
    # height of a lock's section from edge to edge
    "one": (-.25, .72, 1.0, .66, -.25),
    "two": (-.25, .74, .98, .70, 1.0, .62, -.25),
    "flat": (-.25, .8, .9, -.25),
    "edge": (-.25, 1.0, -.25),
}


def lock(path, wide, thick, rib="one", tone=1.0, up=None, taper=(.62, .95, 1, .97, .84, .52, .05), closed=False, roll=0.0, tip=1.12, root=.62):
    """One clump of hair along a path: a flat, ribbed, tapered ribbon with its back to the head."""
    S_ = scalp()
    p = np.asarray(path, float)
    m = len(p)
    u = np.linspace(0, 1, m)
    t = np.gradient(p, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    if up is None:
        d, n = S_.gap(p)
        away = p * [1, 0, 1] + [0, 0, .12]
        away /= np.maximum(np.linalg.norm(away, axis=1, keepdims=True), 1e-6)
        k = step(np.maximum(d - .16, (5.3 - p[:, 1]) * .8), 0, .14)[:, None]
        n = n * (1 - k) + away * k
    else:
        n = np.broadcast_to(up, p.shape).copy()
    n = smooth(n, 2)
    n = n - (n * t).sum(1, keepdims=True) * t
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    side = np.cross(t, n)
    if np.any(roll):
        a = np.radians(np.interp(u, [0, 1], [0, roll]) if np.isscalar(roll) else np.interp(u, np.linspace(0, 1, len(roll)), roll))[:, None]
        n, side = n * np.cos(a) + side * np.sin(a), side * np.cos(a) - n * np.sin(a)
    k = np.interp(u, np.linspace(0, 1, len(taper)), taper)
    wide = np.interp(u, np.linspace(0, 1, np.size(wide)), np.atleast_1d(wide)) * k
    thick = np.interp(u, np.linspace(0, 1, np.size(thick)), np.atleast_1d(thick)) * np.maximum(k, .12) ** .6 * (.25 + .75 * step(u, 0, .2))
    prof = np.array(RIBS[rib])
    xs = np.linspace(-1, 1, len(prof))
    w = len(prof)
    v = (p[:, None] + side[:, None] * (xs[None, :, None] * wide[:, None, None] / 2) + n[:, None] * (prof[None, :, None] * thick[:, None, None])).reshape(-1, 3)
    f = []
    for i in range(m - 1):
        for j in range(w - 1):
            a = i * w + j
            f += [(a, a + 1, a + w + 1), (a, a + w + 1, a + w)]
        if closed:
            a, b = i * w, i * w + w - 1
            f += [(b, a, a + w), (b, a + w, b + w)]
    f = np.array(f)
    g = np.cross(v[f[0, 1]] - v[f[0, 0]], v[f[0, 2]] - v[f[0, 0]])
    if g @ n[0] < 0:
        f = f[:, ::-1]
    nn = mk.normals(v, f)
    ridge = np.interp(prof, [-.3, .7, 1], [.72, .95, 1.06])
    tt = np.interp(u, [0, .22, .7, 1], [root, .92, 1.02, tip])
    return v, f, nn, (tt[:, None] * ridge[None, :]).ravel() * tone


def press(p, up):
    """Keeps a path at least `up` above the skin."""
    S_ = scalp()
    p = p.copy()
    for _ in range(3):
        d, n = S_.gap(p)
        short = np.clip(up - d, 0, .3)
        p += n * short[:, None]
    return p


def guide(*points):
    """Control points, each (phi, el, height) on the head, or ("at", x, y, z) in space."""
    out = []
    for q in points:
        if q[0] == "at":
            out.append((*q[1:], 0.02))
        else:
            out.append((*scalp().at(*q), q[2]))
    return np.array(out, float)


def comb(guides, count, wide, thick, seed=1, m=7, rib=("one", "two"), jitter=.012, spread=None, length=(.86, 1.04), vary=.18, tone=1.0, wave=None, ends=(0, 1), make=None, coherent=.5, **kw):
    """`count` locks combed between the guides, side by side."""
    rng = np.random.default_rng(seed)
    g = np.array(guides)
    out = []
    for k in range(count):
        t = ends[0] + (ends[1] - ends[0]) * (k + .5 + rng.uniform(-.22, .22)) / count if count > 1 else .5
        x = t * (len(g) - 1)
        i = min(int(x), len(g) - 2)
        a = x - i
        ctrl = g[i] * (1 - a) + g[i + 1] * a
        ctrl = ctrl.copy()
        ctrl[0, :3] += rng.normal(size=3) * min(jitter, .012) * .6
        ctrl[1:, :3] += rng.normal(size=(len(ctrl) - 1, 3)) * jitter * np.linspace(.4, 1.4, len(ctrl) - 1)[:, None]
        cut = rng.uniform(*length)
        fine = spline(ctrl[:, :3], 60)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(ctrl[:, :3], axis=0), axis=1))]
        up = np.interp(np.linspace(0, 1, 60), run / run[-1], ctrl[:, 3])
        path = fine[np.round(np.linspace(0, 59 * min(cut, 1), m)).astype(int)]
        lift = up[np.round(np.linspace(0, 59 * min(cut, 1), m)).astype(int)] * rng.uniform(1 - vary, 1 + vary)
        path = press(path, np.maximum(lift, .004))
        if wave:
            size, turns = wave
            uu = np.linspace(0, 1, m)
            tt = np.gradient(path, axis=0)
            tt /= np.linalg.norm(tt, axis=1, keepdims=True)
            nn = path * [1, 0, 1] + [0, 0, .12]
            nn /= np.maximum(np.linalg.norm(nn, axis=1, keepdims=True), 1e-6)
            sd = np.cross(tt, nn)
            ph = kw.get("phase", 0) + rng.uniform(-coherent, coherent)
            path = path + sd * (np.sin(uu * turns * 2 * np.pi + ph) * size * step(uu, .3, .6))[:, None] + nn * (np.cos(uu * turns * 2 * np.pi + ph) * size * .35 * step(uu, .3, .6))[:, None]
        kk = {a_: b_ for a_, b_ in kw.items() if a_ != "phase"}
        roll = kk.pop("roll", 0)
        if roll:
            roll = roll * rng.uniform(-1, 1)
        if make:
            out += make(path, rng, a_=t)
            continue
        out.append(lock(path, np.array(wide) * rng.uniform(1 - vary, 1 + vary), np.array(thick) * rng.uniform(1 - vary, 1 + vary), rib[rng.integers(len(rib))], tone * rng.uniform(.93, 1.07), roll=roll, **kk))
    return out


# ------------------------------------------------------------------ styles

def G(*rows):
    return [guide(*r) for r in rows]


def around_head(el0, el1, up, count, wide, thick, seed, turn=0.0, line=LINE, phis=None, mid=.5, start=.02, end=.01, off=0.0, **kw):
    """A ring of locks combed from elevation el0 down to el1 above the hairline (functions of phi)."""
    f = lambda x, p: x(p) if callable(x) else x
    rows = []
    for p in phis if phis is not None else np.arange(-180, 181, 20):
        q = (p + 180) % 360 - 180
        a, b = f(el0, q), hairline(q, line) + f(el1, q)
        hgt = f(up, q)
        rows.append(guide((p, a, start), (p + turn * mid * .6, a + (b - a) * mid * .55, hgt), (p + turn * .8, a + (b - a) * (mid + .3), hgt * .8), (p + turn, b, f(end, q))))
    return comb(rows, count, wide, thick, seed, **kw)


STYLES = ("Afro", "Crop", "Messy", "SidePart", "Curls", "BoxBraids", "TwinBraids", "Waves", "Undercut", "Buzz", "Bun", "Ponytail")


# ------------------------------------------------------------------ finishing

def finer(f, n):
    """Every triangle in four. Gives the triangles and what brings values of the n old corners along."""
    e = np.sort(np.r_[f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]], 1)
    edges, back = np.unique(e, axis=0, return_inverse=True)
    m = n + back.reshape(3, -1)
    fine = np.concatenate([np.c_[f[:, 0], m[0], m[2]], np.c_[f[:, 1], m[1], m[0]], np.c_[f[:, 2], m[2], m[1]], np.c_[m[0], m[1], m[2]]])
    return fine, lambda a: np.r_[a, (a[edges[:, 0]] + a[edges[:, 1]]) / 2]


def hair(name):
    import styles
    return styles.build(name)


# ------------------------------------------------------------------ beards

def beard_skin(name):
    """The skin of a face with each of its three mouths, finely divided where a beard can grow."""
    N = H.net()
    q = N.q
    rest, shapes = H.skins(name)
    x, y, z = np.abs(q[:, 0]), q[:, 1], q[:, 2]
    zone = (y < 5.52) & (y > 4.98) & (z < -.02) & (N.hop < 2)
    f = N.f[zone[N.f].all(1)]
    fine, split = finer(f, N.n)
    out = {k: (split(v), split(mk.normals(v, N.f))) for k, v in {"rest": rest, **shapes}.items()}
    return split(q), fine, out, split((N.hop > 0).astype(float)), split(N.free), N.patch


def full_beard(q, lips):
    """How long the beard is at each place of the common face: 0 where the skin is bare."""
    x, y, z = np.abs(q[:, 0]), q[:, 1], q[:, 2]
    along = np.arctan2(x, -(z + .22))  # 0 at the chin, about 1.4 at the ear
    top = np.interp(along, [0, .18, .30, .45, .70, .95, 1.15, 1.35], [5.165, 5.165, 5.20, 5.27, 5.33, 5.40, 5.46, 5.46])
    top += .010 * np.sin(along * 23) + .006 * np.sin(along * 41 + 1)
    low = np.interp(along, [0, .4, .8, 1.2, 1.5], [5.045, 5.07, 5.13, 5.22, 5.30]) - .05
    k = np.minimum((top - y) / .035, (y - low) / .05)
    k = np.minimum(k, (1.30 - along + .10 * np.clip((y - 5.30) / .2, -.5, .5)) / .09)  # ends in front of the ear
    # Moustache, joined to the beard at the corners of the mouth
    front = z < -.5
    m = np.where(front, np.minimum(np.minimum((5.352 - y - x * .28) / .02, (.150 - x) / .03), (y - 5.262) / .02), -1)
    side = np.where(front, np.minimum(np.minimum((x - .098 + .7 * np.clip(5.215 - y, 0, .05)) / .02, (.175 - x) / .03), np.minimum((5.31 - y) / .02, (y - 5.1) / .02)), -1)
    long_ = np.interp(along, [0, .25, .6, 1.0, 1.35], [.075, .068, .045, .030, .014])
    k = np.clip(np.maximum(k, np.maximum(m * .8, side)), -1, 1)
    long_ = np.where(np.maximum(m, side) > (top - y) / .035, .030, long_)
    return np.where(lips > .5, -1, k), long_


def moustache_only(q, lips):
    x, y, z = np.abs(q[:, 0]), q[:, 1], q[:, 2]
    top = np.interp(x, [0, .02, .08, .16, .2], [5.335, 5.345, 5.345, 5.275, 5.23])
    low = np.interp(x, [0, .02, .10, .125, .17, .2], [5.292, 5.270, 5.258, 5.232, 5.205, 5.20])
    k = np.where(z < -.45, np.minimum(np.minimum((top - y) / .016, (y - low) / .012), (.172 - x) / .02), -1)
    return np.where(lips > .5, -1, np.clip(k, -1, 1)), np.interp(x, [0, .015, .06, .13, .17], [.012, .030, .038, .032, .018])


def clip(f, k, level):
    """The part of a surface where k is above the level, cut exactly along the line.
    Gives (i, j, t) to mix the corners from, the triangles, and which one each came from."""
    n = len(k)
    i, j, t, out, came, seen = list(range(n)), list(range(n)), [0.0] * n, [], [], {}

    def cut(a, b):
        key = (min(a, b), max(a, b))
        if key not in seen:
            seen[key] = len(i)
            i.append(key[0]), j.append(key[1]), t.append(float((level - k[key[0]]) / (k[key[1]] - k[key[0]])))
        return seen[key]

    for m, tri in enumerate(f):
        up = [k[c_] > level for c_ in tri]
        if all(up):
            new = [tuple(tri)]
        elif not any(up):
            continue
        else:
            r = [c_ for c_ in range(3) if up[c_] and not up[c_ - 1]][0]  # the first corner inside
            a, b, d = tri[r], tri[(r + 1) % 3], tri[(r + 2) % 3]
            if up[(r + 1) % 3]:
                new = [(a, b, cut(b, d)), (a, cut(b, d), cut(a, d))]
            else:
                new = [(a, cut(a, b), cut(a, d))]
        out += new
        came += [m] * len(new)
    return np.array(i), np.array(j), np.array(t), np.array(out), np.array(came)


BEARDS = ["Beard", "Moustache"]


def beard(kind):
    """One version for every face, since a beard follows the jaw; the part around the lips once for each mouth."""
    shape = {"Beard": full_beard, "Moustache": moustache_only}[kind]
    parts = []
    near = {"Beard": (560, 460, 330), "Moustache": (0, 260, 70)}[kind]
    for name in H.FACES:
        q, f, skins, lips, free, _ = beard_skin(name)
        k, _ = shape(q, lips)
        inner = (free[f] > 0).any(1)
        i, j, t, f, came = clip(f, k, -.30)
        inner = inner[came]
        mix = lambda a: a[i] + (a[j] - a[i]) * (t[:, None] if a.ndim > 1 else t)
        q, lips = mix(q), np.maximum(lips[i], lips[j]) * (t == 0)
        skins = {m: (mix(v), mix(n)) for m, (v, n) in skins.items()}
        k, long_ = shape(q, lips)
        x, y, z = q.T
        along = np.arctan2(x, -(z + .22))
        # Combed grooves that run down and forward, no two the same width
        run = along * 1.0 + .35 * np.sign(x) * (y - 5.2) * (1 if kind == "Beard" else -3.2)
        comb_ = np.sin(run * 34 + 1.3 * np.sin(y * 19) + .8 * np.sin(run * 11))
        comb_ = .5 + .5 * comb_ + .22 * np.sin(run * 61 + y * 30)
        body = np.clip(k, 0, 1) ** .6
        up = np.where(k > 0, long_ * body * (.72 + .34 * comb_), k * .012) - .0015
        tone = (.70 + .34 * np.clip(comb_, 0, 1.1)) * (.86 + .14 * body)
        keep = np.ones(len(f), bool)
        for mouth, (v, n) in skins.items():
            here = keep & (~inner if mouth == "rest" else inner)
            if not here.any():
                continue
            fall = np.interp(q[:, 1], [5.0, 5.12], [1, .35])[:, None] * np.array([0, -.55, -.10])
            way = n + fall * (kind == "Beard")
            p = v + way * up[:, None]
            nn = mk.normals(p, f[keep])
            many = near[0] if mouth == "rest" else near[1]
            edge_ = np.zeros(len(q), bool)
            edge_[np.intersect1d(f[here].ravel(), f[keep & ~here].ravel())] = True
            ids, g = H.thin(p, f[here], many, edge_, np.ones(len(p)), tone)
            lev = (p[ids], g, nn[ids], tone[ids] * mk.shade(p[ids], nn[ids], [(v, f), (p, f[here])], rays=20, reach=.3, deep=.5, lift=.006))
            far = None
            if mouth == "MouthEasy":
                a, b = mk.fewer(p, f[keep], near[2])
                m_, t_ = mk.onto(p, f[keep], a, nn, tone[:, None])
                far = (a, b, m_ / np.maximum(np.linalg.norm(m_, axis=1, keepdims=True), 1e-9), t_[:, 0] * .9)
            opts = dict(face=name)
            if mouth != "rest":
                opts["name"] = mouth
            parts.append(H.lay(lev, far, "hair", "Fabric", **opts))
    return parts


# ---- looking at it

SUITS = {"SidePart": "Face6", "Afro": "Face1", "Crop": "Face3", "Messy": "Face4", "Curls": "Face7", "BoxBraids": "Face5", "TwinBraids": "Face8", "Waves": "Face2", "Undercut": "Face2", "Buzz": "Face1", "Bun": "Face5", "Ponytail": "Face7"}


def hat(x):
    """A stand-in for any hat: the head above the hat line, a little larger."""
    N = H.net()
    v = N.q + mk.normals(N.q, N.f) * .05
    f = N.f[(h.above_hat(v)[N.f] > -.01).all(1)]
    o = st.mesh("hat", v + [x, 0, 0], f)
    m = o.modifiers.new("s", "SOLIDIFY")
    m.thickness = .03
    st.paint(o, (70, 90, 120), .9)


def look(names, path, angles=(0, 45, 90, 180), size=(420, 500), samples=10, zoom=170, whens=("open",), level=0, body=False, at=(0, 5.5, -.15), wide=1):
    st.clear()
    st.lights()
    cols = [(n, w) for n in names for w in whens]
    done = {}
    for k, (n, w) in enumerate(cols):
        face = SUITS.get(n, "Face1")
        x = k * 3.0
        d = H.dyes(face)
        H.stand(H.made(face), d, x, level)
        if n not in done:
            done[n] = hair(n)
            print(n, *[f"{p.opts.get('when')}{'/' + p.opts['name'] if 'name' in p.opts else ''} {len(p.levels[0][1])}/{len(p.levels[1][1]) if p.levels[1] else 0}" for p in done[n]], flush=True)
        H.stand([p for p in done[n] if p.opts["when"] == w], d, x, level)
        if w == "hat":
            hat(x)
        if body:
            import garments as g
            F = g.form()
            keep = [q for q in h.body_faces() if not H.NECK_CUT(F.v[q].mean(0) - [0, .05, 0])[0] and F.v[q][:, 1].min() > 3.6 and abs(F.v[q][:, 0]).max() < 1.25]
            st.paint(st.mesh("body", F.v[:13380] + F.n[:13380] * .09 * step(4.95 - F.v[:13380, 1:2], 0, .1) + [x, 0, 0], keep), (150, 160, 150), .9)
    from PIL import Image
    rows = []
    every = [o for o in bpy.data.objects if o.type == "MESH" and o.name != "floor"]
    for k in range(len(cols)):
        for o in every:
            x0 = np.mean([q[0] for q in o.bound_box])
            o.hide_render = bool(abs(x0 - k * 3.0) > 1.4)
        rows.append(f"{path}.{k}.png")
        st.sheet(rows[-1], [st.around((k * 3.0 + at[0], at[1], at[2]), 8, .1, (a,), zoom)[0] for a in angles], *size, cols=len(angles), samples=samples)
    ims = [Image.open(r).convert("RGB") for r in rows]
    out = Image.new("RGB", (ims[0].width * wide, ims[0].height * -(-len(ims) // wide)))
    for k, im in enumerate(ims):
        out.paste(im, (k % wide * im.width, k // wide * im.height))
        os.remove(rows[k])
    out.save(path)


def pack_slim():
    """The grids of slimmed() for client/Stock."""
    rows = [f"\t{n} = {{ {', '.join(str(int(round(x * 1000))) for x in slim(n).ravel())} }}," for n in H.FACES]
    close = [f"\t\t{n} = {{ {', '.join(str(int(round(x * 1000))) for x in near(n).ravel())} }}," for n in H.FACES]
    text = "\n".join(["-- Written by art/hair.py. How far hair moves in to meet each head, in thousandths of a stud: for",
                      "-- every 15 degrees round the skull, a row for every 10 degrees up it from `low`.", "return {",
                      f"\tcore = {{ {', '.join(str(x) for x in CORE)} }},", f"\tround = {len(ROUND)}, wide = {len(UP)}, low = {UP[0]},", *rows,
                      "\t-- For clipped hair: straight out from `core`, every 10 degrees round and up", f"\tnear = {{ round = {len(NEAR_ROUND)}, wide = {len(NEAR_UP)}, low = {NEAR_UP[0]},", *close, "\t},", "}", ""])
    open(f"{H.STOCK}/Slim.luau", "w").write(text)


EAR = (5.5, -.2)  # what the heights and depths below count from


def pack_ears():
    """Where each face has its ears, and the skin of the head under them, for client/Stock: it lays them flat under hair that covers them."""
    N, S_ = H.net(), scalp()
    ear, rows = np.zeros(N.n, bool), []
    ear[S_.ear_ids] = True
    for name in H.FACES:
        q = H.skins(name)[0]
        near = ~ear & (cKDTree(q[ear]).query(q)[0] < .10) & (np.abs(q[:, 0]) > .2)
        y, z = q[:, 1] - EAR[0], q[:, 2] - EAR[1]
        k = np.linalg.lstsq(np.stack([y * 0 + 1, y, z, y * y, y * z, z * z], 1)[near], np.abs(q[near, 0]), rcond=None)[0]
        box = [f(q[ear, j]) for j in (1, 2) for f in (np.min, np.max)]
        rows.append(f"\t{name} = {{ {', '.join(f'{x:.3f}' for x in box)}, {{ {', '.join(f'{x:.3f}' for x in k)} }} }},")
    text = "\n".join(["-- Written by art/hair.py. The ears of each face: from which height to which, from which depth to which, and how far",
                      "-- out the skin under them is: k1 + k2 y + k3 z + k4 yy + k5 yz + k6 zz, counted from `at`.", "return {",
                      f"\tat = {{ {EAR[0]}, {EAR[1]} }},", *rows, "}", ""])
    open(f"{H.STOCK}/Ears.luau", "w").write(text)


def pack(name):
    if name in BEARDS:
        return mk.pack(name, beard(name), H.STOCK)
    parts = hair(name)  # what goes under a hat has a file of its own: only half the riders need it
    mk.pack(name, [p for p in parts if p.opts["when"] == "open"], H.STOCK)
    mk.pack(name + "Under", [p for p in parts if p.opts["when"] != "open"], H.STOCK)


if __name__ == "__main__":
    st.clear()
    pack_slim()
    pack_ears()
    for n in sys.argv[1:] or list(STYLES) + BEARDS:
        pack(n)
