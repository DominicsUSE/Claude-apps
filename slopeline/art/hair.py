"""Hair and beards.

A style is drawn the way a hairdresser thinks: guide locks say where the hair grows, where it
goes and how far it stands off the head; many locks are combed between them, each a tapered,
ribbed clump. A thin cap with a drawn hairline lies underneath, so no scalp shows through.
Every style comes twice: as it is, and pressed flat where a hat sits (`when` = "open" / "hat").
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
from scipy.ndimage import gaussian_filter, map_coordinates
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
    way = (v - CORE) * [1, .25, 1]
    return v + way / np.maximum(np.linalg.norm(way, axis=1, keepdims=True), 1e-6) * d[:, None]


# Hairline: elevation by angle from the face to the nape
LINE = np.array([(0, 29), (22, 28.5), (36, 27), (46, 21), (53, 11), (59, -1), (64, -13), (68, -21), (73, -18), (78, -3), (86, 1), (98, 0), (105, -8), (111, -26), (125, -36), (150, -45), (180, -47)], float)


def hairline(phi, line=LINE, wave=0.0, seed=0):
    a = np.abs(phi)
    e = np.interp(a, line[:, 0], line[:, 1])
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


def cap(thick, line=LINE, wave=1.0, seed=0, fine=4, soft=.055, tone=.62, many=420, bump=None, grain=None):
    """A close layer of hair over the scalp that thins out to nothing at the hairline.
    `thick`: height above the skin, or a function of (phi, el)."""
    import trimesh
    S_ = scalp()
    ico = trimesh.creation.icosphere(subdivisions=fine)
    d, f = np.array(ico.vertices), np.array(ico.faces)
    v = np.empty_like(d)
    for k, w in enumerate(d):
        hit = S_.tree.ray_cast(Vector(CORE + w * 3), Vector(-w), 3)
        v[k] = np.array(hit[0]) if hit[0] is not None else CORE + w * .3
    phi, el, r = polar(v)
    into = np.radians(el - hairline(phi, line, wave, seed)) * r
    # The line is steep at the temples: measure across it, not along the head
    ph = np.linspace(-180, 180, 721)
    le = hairline(ph, line, wave, seed)
    rim = np.c_[np.sin(np.radians(ph)) * np.cos(np.radians(le)), np.sin(np.radians(le)), -np.cos(np.radians(ph)) * np.cos(np.radians(le))]
    dist = cKDTree(rim).query(d)[0] * r
    into = np.where(into > 0, dist, -dist)
    _, n = S_.gap(v)
    t = thick(phi, el) if callable(thick) else np.full(len(v), thick)
    up = np.where(into > 0, t * np.clip(into / soft, 0, 1) ** .55, into * .6) - .002
    p = v + n * up[:, None]
    keep = (into[f] > -.03).any(1)
    f = f[keep]
    g = np.cross(p[f[:, 1]] - p[f[:, 0]], p[f[:, 2]] - p[f[:, 0]])
    if (g * n[f].mean(1)).sum() < 0:
        f = f[:, ::-1]
    ids, inv = np.unique(f.ravel(), return_inverse=True)
    p, f, into = p[ids], inv.reshape(-1, 3), into[ids]
    nn = mk.normals(p, f)
    tt = tone * np.interp(into, [-.02, .02, .09], [1.02, .96, 1])
    if grain:
        tt = tt * grain(p)
    a, b = mk.fewer(p, f, many)
    nn, tt = mk.onto(p, f, a, nn, tt[:, None])
    return a, b, nn / np.linalg.norm(nn, axis=1, keepdims=True), tt[:, 0]


# ------------------------------------------------------------------ styles

def mirror(g):
    g = np.array(g, float).copy()
    g[:, 0] *= -1
    return g


def G(*rows):
    return [guide(*r) for r in rows]


def side_part():
    """Short and combed: a real part, volume rolling off it to one side, tapered behind the ears."""
    over = G(((-25, 29, .008), (-9, 33, .05), (15, 33, .06), (40, 27, .05), (58, 12, .03)),
             ((-26, 33, .012), (-10, 42, .12), (18, 43, .15), (46, 33, .11), (64, 15, .05)),
             ((-32, 48, .015), (2, 61, .15), (44, 54, .14), (72, 32, .10), (83, 8, .035)),
             ((-44, 66, .015), (55, 78, .13), (92, 54, .11), (100, 28, .08), (105, 4, .03)),
             ((-95, 80, .015), (130, 74, .11), (134, 47, .09), (138, 14, .055), (141, -16, .02)))
    under = G(((-26, 29, .008), (-41, 25, .035), (-54, 14, .035), (-63, 1, .02), (-68, -12, .01)),
              ((-34, 50, .012), (-60, 41, .06), (-77, 25, .055), (-87, 8, .035), (-92, -4, .012)),
              ((-54, 70, .012), (-94, 56, .07), (-109, 32, .06), (-117, 9, .035), (-121, -6, .012)),
              ((-120, 82, .012), (-142, 54, .08), (-147, 22, .06), (-149, -10, .035), (-151, -35, .012)))
    back = G(((141, 70, .03), (148, 48, .09), (152, 20, .065), (154, -10, .035), (156, -38, .012)),
             ((-160, 78, .03), (176, 50, .09), (178, 20, .065), (179, -10, .035), (180, -40, .012)),
             ((-141, 70, .03), (-150, 48, .085), (-154, 20, .06), (-157, -10, .035), (-160, -38, .012)))
    p = [cap(lambda phi, el: np.interp(el, [-45, -10, 20, 40], [.012, .02, .03, .04]), seed=2)]
    p += comb(back, 13, .15, .035, 3, tip=1.0)
    p += comb(under, 16, .14, .035, 4)
    p += comb(over, 21, .16, .045, 5, taper=(.7, 1, 1.05, 1, .85, .5, .05))
    p += comb(over[1:4], 9, .075, .035, 6, rib=("one",), jitter=.02, tone=1.1, length=(.7, 1.02), ends=(.02, .9), vary=.25)
    return dict(open=p, slope=1.1)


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


def crop():
    """Short and textured: choppy pieces pushed forward from the crown, clean at the sides."""
    side = lambda p: np.interp(abs(p), [0, 35, 65, 110, 150, 180], [.075, .07, .035, .032, .04, .045])
    p = [cap(lambda phi, el: np.interp(el, [-45, 0, 25, 45, 70], [.010, .018, .035, .055, .085]), seed=4, tone=.66)]
    kw = dict(m=5, vary=.22, taper=(.7, 1, 1.05, .9, .28))
    p += around_head(lambda q: hairline(q) + np.interp(abs(q), [0, 60, 110, 180], [16, 24, 26, 38]), -1.5, side, 34, .105, .026, 11, turn=7, length=(.82, 1.06), end=.006, jitter=.010, tip=1.0, **kw)
    p += around_head(lambda q: np.interp(abs(q), [0, 60, 110, 180], [60, 52, 44, 26]), lambda q: np.interp(abs(q), [0, 60, 110, 180], [8, 14, 2, -26]), lambda q: side(q) + .012, 30, .115, .032, 12, turn=11, length=(.7, 1.08), end=.035, jitter=.014, tip=1.02, **kw)
    p += around_head(76, lambda q: np.interp(abs(q), [0, 60, 110, 180], [22, 34, 30, 8]), lambda q: side(q) + .028, 24, .125, .036, 15, turn=16, end=.05, length=(.7, 1.08), jitter=.018, **kw)
    fringe = [guide((x * .8 + 6, 60, .06), (x * .95 + 4, 48, .10), (x, 35, .085), (x - 3, 26 + 2.5 * np.sin(x / 9), .035)) for x in (-48, -24, 0, 24, 48)]
    p += comb(fringe, 16, .105, .036, 13, jitter=.016, length=(.8, 1.05), roll=12, **kw)
    top = [guide((a_, 82, .05), (a_ + b_ * .4, 72, .105), (a_ + b_ * .8, 60, .10), (a_ + b_, 48, .075)) for a_, b_ in ((-150, 40), (-90, 30), (-40, 20), (0, 10), (40, -5), (90, -20), (150, -30))]
    p += comb(top, 17, .125, .04, 14, jitter=.022, length=(.75, 1.0), roll=12, tone=1.05, **kw)
    return dict(open=p, slope=1.0)


def messy():
    """Grown out and left alone: falls across the brow, covers the tops of the ears, flicks at the neck."""
    p = [cap(lambda phi, el: np.interp(el, [-45, 0, 25, 45], [.015, .03, .05, .07]), seed=5, tone=.58)]
    low = lambda q: np.interp(abs(q), [0, 56, 70, 88, 104, 120, 180], [-6, -6, -2, -14, -12, -8, -9])
    p += around_head(lambda q: hairline(q) + 44, low, .095, 24, .17, .045, 21, turn=-10, end=.05, m=6, vary=.3, jitter=.03, length=(.85, 1.1), phis=np.arange(58, 303, 20), roll=14, closed=True)
    p += around_head(74, lambda q: np.interp(abs(q), [0, 60, 110, 180], [14, 6, 12, 14]), .125, 18, .17, .05, 22, turn=-16, end=.075, m=6, vary=.3, jitter=.024, length=(.8, 1.0), phis=np.arange(50, 311, 20), roll=16, closed=True)
    fringe = [guide((150, 78, .06), (60, 78, .15), (44, 56, .17), (40, 34, .13), (46, 14, .075), (54, 0, .06)),
              guide((160, 80, .06), (20, 76, .17), (18, 54, .19), (14, 34, .15), (17, 17, .085), (24, 5, .06)),
              guide((-170, 82, .06), (-14, 72, .17), (-14, 52, .18), (-18, 33, .14), (-16, 18, .085), (-8, 8, .06)),
              guide((-150, 80, .06), (-46, 70, .15), (-42, 50, .16), (-46, 30, .12), (-52, 10, .075), (-52, -2, .055))]
    p += comb(fringe, 15, .155, .05, 23, m=7, vary=.25, jitter=.022, length=(.86, 1.05), roll=14, closed=True)
    p += comb(fringe, 8, .07, .035, 24, m=7, vary=.3, jitter=.035, length=(.8, 1.08), roll=20, tone=1.1, rib=("edge",), closed=True)
    return dict(open=p, slope=1.6)


def undercut():
    """Shaved sides under a long top that is thrown over to one side."""
    shaved = lambda phi, el: np.where(el > 40, .03, np.interp(el, [-45, 0, 30], [.008, .013, .018]))
    p = [cap(shaved, seed=6, tone=.78, soft=.025, many=620, wave=.3, fine=5)]
    top = G(((-44, 30, .02), (-44, 45, .10), (-20, 66, .15), (62, 62, .15), (84, 36, .10), (94, 14, .07)),
            ((-24, 30, .02), (-22, 44, .15), (8, 60, .18), (56, 48, .15), (74, 26, .10), (80, 5, .07)),
            ((0, 30, .02), (2, 42, .16), (24, 50, .18), (52, 36, .14), (64, 16, .09), (68, -4, .06)),
            ((22, 30, .02), (24, 39, .12), (38, 38, .13), (52, 26, .10), (60, 9, .06), (63, -8, .045)))
    back = G(((-50, 40, .02), (-70, 56, .08), (-150, 74, .12), (150, 60, .12), (134, 38, .08), (126, 20, .05)),
             ((-68, 42, .02), (-100, 52, .07), (-150, 58, .10), (176, 46, .10), (160, 28, .07), (150, 14, .04)),
             ((-88, 42, .015), (-118, 44, .055), (-150, 42, .07), (-172, 32, .06), (175, 20, .04), (168, 10, .02)))
    part = guide((-48, 36, .02), (-57, 54, .09), (-84, 80, .135), (110, 74, .13), (108, 42, .085), (112, 22, .05))
    p += comb([top[0], part], 5, .15, .05, 34, m=8, vary=.2, jitter=.014, closed=True) + comb([part, back[0]], 4, .15, .045, 35, m=8, vary=.2, jitter=.014)
    p += comb(back, 14, .15, .045, 31, m=7, vary=.22, jitter=.018)
    p += comb(top, 15, .17, .05, 32, m=8, vary=.2, jitter=.018, closed=True, length=(.85, 1.05))
    p += comb(top, 8, .07, .035, 33, m=8, vary=.3, jitter=.03, closed=True, tone=1.1, rib=("edge",), length=(.8, 1.08))
    return dict(open=p, slope=1.3)


def buzz():
    """Clipped close all over: a crisp line at the brow, velvet and nothing else."""
    rng = np.random.default_rng(8)
    d = rng.normal(size=(500, 3))
    d = CORE + d / np.linalg.norm(d, axis=1, keepdims=True) * .45
    t, val = cKDTree(d), rng.uniform(.93, 1.06, 500)

    def grain(p):
        a, i = t.query(p, k=3)
        return val[i].mean(1)

    line = LINE.copy()
    line[2] = (38, 28.5)
    p = [cap(lambda phi, el: np.interp(el, [-45, -20, 0, 30], [.010, .022, .025, .027]), line=line, wave=.35, seed=1, fine=5, soft=.022, tone=.92, many=1500, grain=grain)]
    return dict(open=p, slope=1.0, far=260)


def waves():
    """Long and loose: a soft off-centre part, big waves down the back and over one shoulder."""
    A = lambda x, y, z: ("at", x, y, z)
    right = G(((10, 29, .006), (30, 32, .06), (53, 16, .07), (64, -10, .06), A(.40, 5.16, -.46), A(.45, 4.82, -.60), A(.42, 4.42, -.66)),
              ((12, 44, .012), (48, 44, .10), (74, 20, .10), (82, -12, .10), A(.48, 5.12, -.34), A(.54, 4.80, -.54), A(.50, 4.38, -.64)),
              ((16, 62, .012), (78, 52, .11), (94, 22, .11), (98, -10, .13), A(.52, 5.12, -.16), A(.60, 4.86, -.42), A(.57, 4.46, -.56)))
    left = G(((8, 29, .006), (-19, 34, .07), (-46, 22, .08), (-61, -2, .06), (-70, -26, .05), A(-.43, 5.02, -.46), A(-.45, 4.60, -.62)),
             ((9, 44, .012), (-40, 46, .10), (-70, 26, .10), (-78, -4, .09), A(-.45, 5.16, -.34), A(-.52, 4.88, -.52), A(-.49, 4.44, -.63)))
    back = G(((9, 50, .012), (-52, 52, .10), (-84, 26, .11), (-96, -4, .13), A(-.49, 5.14, .02), A(-.52, 4.88, .36), A(-.44, 4.40, .53)),
             ((14, 68, .012), (-88, 60, .11), (-108, 26, .11), (-114, -8, .13), A(-.44, 5.08, .24), A(-.42, 4.76, .49), A(-.36, 4.30, .57)),
             ((-30, 78, .02), (-132, 58, .11), (-142, 22, .11), (-146, -14, .11), A(-.28, 5.02, .42), A(-.28, 4.68, .56), A(-.26, 4.22, .60)),
             ((180, 84, .03), (178, 54, .11), (178, 20, .11), (178, -14, .11), A(.0, 5.02, .47), A(.0, 4.66, .60), A(.0, 4.18, .63)),
             ((30, 78, .02), (128, 58, .11), (138, 22, .11), (142, -14, .11), A(.30, 5.02, .40), A(.32, 4.68, .55), A(.30, 4.24, .60)),
             ((18, 66, .012), (96, 56, .11), (110, 24, .11), (114, -10, .13), A(.46, 5.06, .24), A(.46, 4.76, .49), A(.42, 4.32, .56)),
             ((15, 54, .012), (72, 50, .10), (96, 26, .11), (102, -4, .13), A(.51, 5.12, .02), A(.54, 4.88, .36), A(.48, 4.40, .53)))
    p = [cap(lambda phi, el: np.interp(el, [-45, 0, 30], [.03, .04, .04]), seed=7, tone=.55, many=360)]
    kw = dict(m=11, closed=True, taper=(.6, .95, 1.05, 1.1, 1.05, .8, .12))
    p += comb(back, 15, .30, .062, 48, wave=(.055, 1.9), coherent=.45, rib=("one", "two"), jitter=.02, **kw)
    p += comb(right, 7, .26, .06, 42, wave=(.05, 1.8), coherent=.35, jitter=.018, **kw)
    p += comb(left, 6, .26, .06, 43, wave=(.05, 1.8), coherent=.35, jitter=.018, **kw)
    # A shorter layer that ends on the shoulder and closes the view through to the neck
    for s, g in ((1, right[2]), (-1, back[0])):
        inner = [np.r_[g[:3], [[s * .44, 5.42, z, .1], [s * .47, 5.12, z + .02, .1], [s * .50, 4.98, z, .1]]] for z in (-.26, -.08, .10)]
        p += comb(inner, 3, .24, .05, 46 + s, wave=(.03, 1.2), jitter=.015, tone=.9, **kw)
    p += comb(right[:2], 3, .09, .04, 44, wave=(.045, 2.0), rib=("edge",), jitter=.03, tone=1.12, **kw)
    p += comb(left[:2], 3, .09, .04, 45, wave=(.045, 1.9), rib=("edge",), jitter=.03, tone=1.12, **kw)
    return dict(open=p, slope=2.2, near_hat=3500)


def pulled(T, tilt=0.0):
    """Every lock of the head drawn back to one point."""
    side = lambda s: [guide((0, 28, .006), (s * 2, 52, .045), (s * 60, 84, .055), (180, 62, .06), ("at", *T)),
                      guide((s * 24, 28, .006), (s * 36, 48, .05), (s * 80, 66, .06), (s * 160, 58, .06), ("at", *T)),
                      guide((s * 46, 21, .006), (s * 66, 36, .045), (s * 100, 46, .055), (s * 150, 44, .06), ("at", *T)),
                      guide((s * 58, 2, .006), (s * 80, 18, .04), (s * 112, 28, .05), (s * 150, 32, .055), ("at", *T)),
                      guide((s * 88, 1, .008), (s * 108, 8, .035), (s * 134, 16, .05), (s * 158, 22, .055), ("at", *T)),
                      guide((s * 113, -25, .006), (s * 132, -10, .03), (s * 152, 2, .045), (s * 166, 14, .055), ("at", *T)),
                      guide((s * 160, -45, .006), (s * 164, -26, .03), (s * 168, -8, .045), (s * 174, 8, .055), ("at", *T)),
                      guide((s * 180, -46, .006), (s * 180, -28, .03), (s * 180, -10, .045), (s * 180, 6, .055), ("at", *T))]
    kw = dict(taper=(.5, 1, 1.05, 1, .8, .6, .42), tip=.8, root=.8, m=8)
    return comb(side(1), 21, .13, .032, 51, jitter=.007, **kw) + comb(side(-1), 21, .13, .032, 52, jitter=.007, **kw)


def ring_of(at, way, r, thick, seg=12, tone=1.0):
    """A hair tie."""
    way = np.array(way, float) / np.linalg.norm(way)
    a = np.cross(way, [1, 0, 0])
    a /= np.linalg.norm(a)
    b = np.cross(way, a)
    v, n, f = [], [], []
    for i in range(seg):
        u = 2 * np.pi * i / seg
        d = a * np.cos(u) + b * np.sin(u)
        for j in range(5):
            w = 2 * np.pi * j / 5
            m = d * np.cos(w) + way * np.sin(w)
            v.append(np.array(at) + d * r + m * thick), n.append(m)
        for j in range(5):
            p, q = i * 5 + j, i * 5 + (j + 1) % 5
            k = lambda x: (x + 5) % (seg * 5)
            f += [(p, q, k(q)), (p, k(q), k(p))]
    v, n, f = np.array(v), np.array(n), np.array(f)
    g = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    f[(g * n[f].mean(1)).sum(1) < 0] = f[(g * n[f].mean(1)).sum(1) < 0][:, ::-1]
    return v, f, n, np.full(len(v), tone)


def strands(T, ends, count, wide, thick, seed, wave=None, m=9, spread=.03, up=None, **kw):
    """Free locks from one point along curves in space, for tails and tufts."""
    rng = np.random.default_rng(seed)
    out = []
    E_ = [np.array(e, float) for e in ends]
    for k in range(count):
        t = (k + .5 + rng.uniform(-.2, .2)) / count * (len(E_) - 1)
        i = min(int(t), len(E_) - 2)
        ctrl = E_[i] * (1 - (t - i)) + E_[i + 1] * (t - i)
        ctrl = np.r_[[T], ctrl] + np.r_[np.zeros((1, 3)), rng.normal(size=(len(ctrl), 3)) * spread]
        path = spline(ctrl, m)
        mid = np.r_[[T], sum(E_) / len(E_)]
        axis = spline(mid, m)
        out_ = path - axis
        out_ += np.array(up if up is not None else [0, .02, .03])
        n = out_ / np.maximum(np.linalg.norm(out_, axis=1, keepdims=True), 1e-9)
        if wave:
            tt = np.gradient(path, axis=0)
            tt /= np.linalg.norm(tt, axis=1, keepdims=True)
            u = np.linspace(0, 1, m)
            path = path + np.cross(tt, n) * (np.sin(u * wave[1] * 2 * np.pi + rng.uniform(-.4, .4)) * wave[0] * u)[:, None]
        out.append(lock(path, wide * rng.uniform(.85, 1.15), thick * rng.uniform(.85, 1.15), kw.get("rib", "one"), rng.uniform(.93, 1.07) * kw.get("tone", 1), up=n, closed=True, taper=kw.get("taper", (.5, .9, 1.1, 1.05, .9, .6, .05))))
    return out


def loose(seed, which="both"):
    """Strands that got away in front of the ears and at the neck."""
    p = []
    for s in (-1, 1):
        g = [guide((s * 47, 19, .01), (s * 55, 6, .035), (s * 60, -12, .035), (s * 58, -30, .03)), guide((s * 54, 9, .01), (s * 61, -5, .03), (s * 65, -20, .03), (s * 66, -40, .02))]
        p += comb(g, 3, .045, .022, seed + s, m=7, rib=("edge",), closed=True, jitter=.012, length=(.7 if s < 0 else .85, 1.05), wave=(.014, 1.0), tone=1.06)
    return p


def ponytail():
    """Pulled back without much care, tied high, swinging."""
    T = np.array([.01, 5.90, .40])
    p = [cap(lambda phi, el: np.interp(el, [-45, 0, 30], [.02, .03, .035]), seed=9, tone=.66)]
    p += pulled(T) + loose(60)
    ends = [[(x * .5, 6.0 - abs(x) * .3, .55), (x * 1.1, 5.80, .74 + z), (x * 1.25, 5.42, .76 + z), (x * 1.1, 5.06, .68 + z * .7), (x * .5, 4.80, .62)] for x, z in ((-.13, 0), (-.06, .06), (.05, .07), (.14, .01), (.05, -.10), (-.08, -.10), (-.13, 0))]
    tail = strands(T, ends, 13, .15, .05, 61, wave=(.03, 1.1), m=9, spread=.012) + strands(T, ends, 4, .05, .03, 62, wave=(.05, 1.4), m=9, spread=.03, tone=1.1, rib="edge")
    band = [ring_of(T + [0, .02, .035], (0, .35, 1), .058, .026, tone=1)]
    low = np.array([0, -.60, -.11])
    return dict(open=p, slope=.35, near=2500, far=490, tails=[dict(name="Tail", pivot=T, pieces=tail, move=low, near=950, far=170),
                                           dict(name="Tie", role="tie", pivot=T, pieces=band, move=low, near=120, far=24, opts=dict(color="3A3F4A"))])


def bun():
    """Wound up on top of the head, with the short bits coming loose."""
    T = np.array([.0, 6.17, .07])
    p = [cap(lambda phi, el: np.interp(el, [-45, 0, 30], [.02, .03, .035]), seed=10, tone=.66)]
    p += pulled(T) + loose(70)
    rng = np.random.default_rng(71)
    way = np.array([0, .93, .36])
    a = np.array([1.0, 0, 0])
    b = np.cross(way, a)
    C = T + way * .10

    def coil(turn0, turn1, r0, r1, h0, h1, wide, thick, tone, m=11):
        u = np.linspace(0, 1, m)
        th = 2 * np.pi * (turn0 + (turn1 - turn0) * u)
        r, k = r0 + (r1 - r0) * u, h0 + (h1 - h0) * u
        path = C + np.outer(r * np.cos(th), a) + np.outer(r * np.sin(th), b) + np.outer(k, way)
        out = path - (C + way * -.03)
        return lock(path, wide, thick, "two", tone, up=out / np.linalg.norm(out, axis=1, keepdims=True), closed=False, taper=(.35, .8, 1, 1.05, 1, .8, .3), tip=1.0, root=.85)

    knot = [coil(.05, .80, .155, .165, -.045, -.015, .15, .05, .95), coil(.55, 1.30, .160, .150, -.02, .02, .15, .05, 1.0), coil(.30, 1.0, .13, .115, .055, .075, .15, .05, 1.05),
            coil(.85, 1.55, .125, .085, .05, .105, .14, .05, 1.02), coil(.1, .75, .07, .035, .105, .125, .13, .045, 1.08), coil(.6, 1.2, .06, .02, .11, .135, .11, .04, 1.0)]
    for u in (.12, .47, .81):  # three short ends that slipped out and curl along the knot
        d = a * np.cos(2 * np.pi * u) + b * np.sin(2 * np.pi * u)
        s = C + d * .13 + way * .05
        e = np.cross(way, d)
        path = spline([s - d * .02, s + d * .035 + e * .04 + way * .015, s + d * .055 + e * .10 - way * .02, s + d * .075 + e * .15 - way * rng.uniform(.03, .08)], 7)
        knot.append(lock(path, .05, .026, "edge", 1.08, up=way, closed=True))
    base = [ring_of(T + way * .03, way, .10, .035, tone=.6)]
    # Under a hat it is wound low on the neck instead
    low = np.array([0, 5.27, .40])
    Rm = _turn(way, np.array([0, .10, 1.0]))
    moved = [((v - T) @ Rm.T * .82 + low - [0, 0, .05], f, n @ Rm.T, t) for v, f, n, t in knot + base]
    return dict(open=p + knot + base, slope=.35, hat=moved, hat_from=p)


def _turn(a, b):
    a, b = a / np.linalg.norm(a), np.array(b) / np.linalg.norm(b)
    v = np.cross(a, b)
    k = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]])
    return np.eye(3) + k + k @ k / (1 + a @ b)


def loft(path, up, wide, deep, sides=6, tone=1.0, tip=1.05):
    """A closed tube with an oval section that can change along the way."""
    p = np.asarray(path, float)
    m = len(p)
    t = np.gradient(p, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    n = np.asarray(up, float) - (np.asarray(up, float) * t).sum(1, keepdims=True) * t
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    s = np.cross(t, n)
    a = 2 * np.pi * (np.arange(sides) + .5) / sides
    v = (p[:, None] + s[:, None] * (np.cos(a)[None, :, None] * np.broadcast_to(wide, m)[:, None, None]) + n[:, None] * (np.sin(a)[None, :, None] * np.broadcast_to(deep, m)[:, None, None])).reshape(-1, 3)
    f = []
    for i in range(m - 1):
        for j in range(sides):
            a_, b_ = i * sides + j, i * sides + (j + 1) % sides
            f += [(a_, b_, b_ + sides), (a_, b_ + sides, a_ + sides)]
    f = np.array(f)
    mid = p.repeat(sides, 0)
    g = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    if (g * (v - mid)[f].mean(1)).sum() < 0:
        f = f[:, ::-1]
    return v, f, mk.normals(v, f), np.repeat(np.linspace(.9, tip, m), sides) * tone


def outside(path):
    """Away from the head, or from the spine further down."""
    d, n = scalp().gap(path)
    away = path * [1, 0, 1] + [0, 0, .12]
    away /= np.maximum(np.linalg.norm(away, axis=1, keepdims=True), 1e-6)
    k = step(np.maximum(d - .16, (5.3 - path[:, 1]) * .8), 0, .14)[:, None]
    return smooth(n * (1 - k) + away * k, 2)


def box_braid(r, link=.145):
    """One thin braid: plump links with a pinch between them, leaning left and right in turn."""

    def make(path, rng, a_=0):
        length = np.linalg.norm(np.diff(path, axis=0), axis=1).sum()
        k = max(3, int(length / link))
        fine = spline(path, 200)
        i = np.arange(3 * k + 1)
        at = (i // 3 + np.array([0, .24, .74])[i % 3]) / k
        path = np.stack([np.interp(at, np.linspace(0, 1, 200), fine[:, j]) for j in range(3)], 1)
        up = outside(path)
        t = np.gradient(path, axis=0)
        side = np.cross(t / np.linalg.norm(t, axis=1, keepdims=True), up)
        fat = np.array([.72, 1.08, 1.0])[i % 3] * r * np.interp(at, [0, .1, .8, 1], [.8, 1.05, .95, .55]) * rng.uniform(.92, 1.1)
        turn = np.where(i // 3 % 2 == 0, 1, -1)
        path = path + side * (np.array([0, .22, -.05])[i % 3] * turn * r)[:, None]
        v, f, n, t_ = loft(path, up, fat * 1.25, fat * 1.0, 4, rng.uniform(.9, 1.08))
        t_ = t_ * np.array([.50, 1.10, .96])[i % 3].repeat(4)
        return [(v, f, n, t_)]

    return make


def box_braids():
    """Shoulder length, a third of them tied back, the rest hanging free."""
    A = lambda x, y, z: ("at", x, y, z)
    p = [cap(lambda phi, el: np.interp(el, [-45, 0, 30], [.016, .024, .026]), seed=12, tone=.55, soft=.03, wave=.4, many=560)]
    kw = dict(jitter=.012, length=(.92, 1.03), m=9, vary=.12)
    T = np.array([0, 5.98, .37])
    tied = [guide((-60, 4, .02), (-84, 22, .055), (-120, 36, .07), (-160, 38, .10), A(*T)), guide((-40, 26, .02), (-54, 46, .06), (-110, 64, .075), (-168, 50, .10), A(*T)),
            guide((-14, 30, .02), (-18, 58, .06), (-60, 84, .075), (180, 58, .10), A(*T)), guide((14, 30, .02), (18, 58, .06), (60, 84, .075), (180, 58, .10), A(*T)),
            guide((40, 26, .02), (54, 46, .06), (110, 64, .075), (168, 50, .10), A(*T)), guide((60, 4, .02), (84, 22, .055), (120, 36, .07), (160, 38, .10), A(*T))]
    p += comb(tied, 8, 0, 0, 81, make=box_braid(.050), **kw)
    fall = [guide(("at", *T), A(-.10, 5.93, .47), A(-.17, 5.60, .41), A(-.20, 5.16, .45), A(-.19, 4.74, .62)), guide(("at", *T), A(0, 5.97, .50), A(0, 5.62, .45), A(0, 5.18, .49), A(0, 4.66, .67)),
            guide(("at", *T), A(.10, 5.93, .47), A(.17, 5.60, .41), A(.20, 5.16, .45), A(.19, 4.76, .62))]
    p += comb(fall, 4, 0, 0, 82, make=box_braid(.050), **kw)
    p += [ring_of(T + [0, .01, .04], (0, .3, 1), .085, .03, tone=.8)]
    free = [guide((-56, 8, .02), (-66, -8, .05), (-70, -30, .07), A(-.44, 5.08, -.42), A(-.46, 4.72, -.60)), guide((-78, 20, .02), (-84, -6, .11), (-86, -30, .12), A(-.52, 5.06, -.20), A(-.56, 4.80, -.46)),
            guide((-98, 28, .02), (-106, -10, .10), (-110, -32, .11), A(-.48, 5.05, .16), A(-.49, 4.86, .40)), guide((-128, 33, .02), (-132, -12, .08), (-136, -34, .10), A(-.36, 5.02, .34), A(-.38, 4.72, .54)),
            guide((-155, 34, .02), (-158, -12, .08), (-160, -36, .10), A(-.16, 5.0, .43), A(-.17, 4.70, .60)), guide((180, 34, .02), (180, -12, .08), (180, -36, .10), A(0, 5.0, .45), A(0, 4.68, .62)),
            guide((155, 34, .02), (158, -12, .08), (160, -36, .10), A(.16, 5.0, .43), A(.17, 4.70, .60)), guide((128, 33, .02), (132, -12, .08), (136, -34, .10), A(.36, 5.02, .34), A(.38, 4.72, .54)),
            guide((98, 28, .02), (106, -10, .10), (110, -32, .11), A(.48, 5.05, .16), A(.49, 4.86, .40)), guide((78, 20, .02), (84, -6, .11), (86, -30, .12), A(.52, 5.06, -.20), A(.56, 4.80, -.46)),
            guide((56, 8, .02), (66, -8, .05), (70, -30, .07), A(.44, 5.08, -.42), A(.46, 4.72, -.60))]
    p += comb(free[:2], 3, 0, 0, 83, make=box_braid(.050), **kw) + comb(free[2:9], 8, 0, 0, 84, make=box_braid(.056), **kw) + comb(free[9:], 3, 0, 0, 85, make=box_braid(.050), **kw)
    return dict(open=p, slope=2.4, near_hat=3500)


def plait(path, size, turns, seed, tone=1.0):
    """Three strands that really cross over and under each other, and the tuft below the tie."""
    m = int(turns * 9) + 1
    path = spline(path, m)
    up = smooth(outside(path), 4)
    t = np.gradient(path, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    up = up - (up * t).sum(1, keepdims=True) * t
    up /= np.linalg.norm(up, axis=1, keepdims=True)
    side = np.cross(t, up)
    u = np.linspace(0, 1, m)
    fat = np.interp(u, [0, .12, .5, .92, 1], [.8, 1.05, 1, .74, .5]) * size
    out = []
    for k in range(3):
        a = 2 * np.pi * (u * turns + k / 3)
        x, y = np.sin(a) * .62, np.sin(2 * a) * .30
        p = path + side * (x * fat)[:, None] + up * (y * fat)[:, None]
        v, f, n, tt = loft(p, up, fat * np.interp(u, [0, .6, 1], [.50, .54, .66]), fat * np.interp(u, [0, .6, 1], [.40, .44, .56]), 6, tone * (.95 + .06 * k))
        tt = tt * np.repeat(np.interp(y, [-.3, .3], [.72, 1.08]), 6)
        out.append((v, f, n, tt))
    return out, path[-1], t[-1], fat[-1]


def twin_braids():
    """A centre part and two thick plaits over the shoulders."""
    p = [cap(lambda phi, el: np.interp(el, [-45, 0, 30], [.018, .026, .026]), seed=13, tone=.55)]
    tails = []
    for s in (1, -1):
        T = scalp().at(s * 111, -33, .055)
        g = G(((s * 1.5, 29, .006), (s * 34, 27, .040), (s * 64, 13, .045), (s * 94, 5, .045), ("at", *T)),
              ((s * 2.5, 50, .010), (s * 48, 44, .045), (s * 82, 24, .050), (s * 103, 3, .050), ("at", *T)),
              ((s * 5, 76, .010), (s * 86, 58, .050), (s * 104, 28, .055), (s * 112, 0, .055), ("at", *T)),
              ((s * 177, 60, .010), (s * 138, 44, .050), (s * 122, 14, .055), (s * 115, -10, .055), ("at", *T)),
              ((s * 178, 6, .010), (s * 150, -2, .045), (s * 130, -14, .050), (s * 118, -24, .050), ("at", *T)),
              ((s * 178, -44, .006), (s * 154, -38, .032), (s * 134, -35, .040), (s * 121, -33, .045), ("at", *T)))
        p += comb(g, 21, .125, .034, 90 + s, m=8, jitter=.007, taper=(.7, 1, 1.05, 1, .85, .65, .5), root=.8, tip=.85)
        body = [T - [0, -.02, 0], (s * .46, 5.22, -.16), (s * .52, 5.02, -.36), (s * .51, 4.74, -.57), (s * .47, 4.44, -.66), (s * .44, 4.22, -.67)]
        three, end, way, fat = plait(body, .098, 3.6, 5)
        tie = ring_of(end, way, fat * .62, .017, seg=9)
        ends = [[end + way * .05 + np.array([x, 0, z]), end + way * .14 + np.array([x * 1.6, 0, z * 1.5]), end + way * .24 + np.array([x * .6, 0, z * .5])] for x, z in ((-.04, -.02), (.0, -.05), (.04, -.02), (.02, .04), (-.03, .03))]
        tuft = strands(end, ends, 6, .062, .035, 95 + s, m=5, spread=.006)
        tails.append(dict(name="TailLeft" if s < 0 else "TailRight", pivot=T, pieces=three + tuft, near=760, far=150))
        tails.append(dict(name="TailLeft" if s < 0 else "TailRight", role="tie", pivot=T, pieces=[tie], near=90, far=0, opts=dict(color="C9574A")))
    strays = [guide((-50, 16, .01), (-57, 2, .035), (-60, -16, .035), (-57, -34, .03)), guide((-55, 6, .01), (-62, -8, .03), (-65, -22, .03), (-65, -38, .02))]
    p += comb(strays, 2, .045, .022, 97, m=7, rib=("edge",), closed=True, jitter=.01, wave=(.012, 1.0), tone=1.06)
    p += comb([mirror_guide(q) for q in strays], 2, .045, .022, 98, m=7, rib=("edge",), closed=True, jitter=.01, wave=(.012, 1.0), tone=1.06, length=(.7, .9))
    return dict(open=p, slope=.8, tails=tails, near=1900, far=350)


def mirror_guide(g):
    g = g.copy()
    g[:, 0] *= -1
    return g


def coil(size, turns, fat):
    """A corkscrew curl around the way the lock falls, as balls strung on a wire."""

    def make(path, rng, a_=0):
        m = int(turns * 16) + 6
        path = spline(path, m)
        up = outside(path)
        t = np.gradient(path, axis=0)
        t /= np.linalg.norm(t, axis=1, keepdims=True)
        up = up - (up * t).sum(1, keepdims=True) * t
        up /= np.linalg.norm(up, axis=1, keepdims=True)
        side = np.cross(t, up)
        u = np.linspace(0, 1, m)
        a = 2 * np.pi * turns * rng.uniform(.88, 1.12) * u * (1 if a_ < .5 else -1) + rng.uniform(0, 6.28)
        k = rng.uniform(.85, 1.18)
        r = size * k * np.interp(u, [0, .2, .8, 1], [.5, 1, 1.05, .6])
        p = path + side * (np.cos(a) * r)[:, None] + up * (np.sin(a) * r)[:, None]
        return [(p, fat * k * np.interp(u, [0, .15, .8, 1], [.8, 1, 1, .55]), np.full(m, rng.uniform(.88, 1.10)))]

    return make


def curls():
    """Natural curls to the jaw, every clump its own spiral, more on top than at the sides."""
    kw = dict(m=7, jitter=.018, length=(.86, 1.1), vary=.14)
    low = lambda q: np.interp(abs(q), [0, 48, 58, 70, 88, 106, 125, 180], [-3, -4, -10, -18, -30, -20, -8, -4])
    top = lambda q: np.interp(abs(q), [0, 60, 88, 180], [12, 8, 0, 10])
    wires = around_head(lambda q: hairline(q) + 30, low, .085, 30, 0, 0, 101, end=.07, phis=np.arange(50, 311, 20), make=coil(.036, 2.3, .034), **kw)
    wires += around_head(56, top, .155, 24, 0, 0, 102, start=.08, end=.12, phis=np.arange(48, 313, 20), make=coil(.040, 2.2, .037), **kw)
    wires += around_head(82, 30, .195, 13, 0, 0, 103, start=.15, end=.14, make=coil(.042, 1.9, .039), turn=24, **kw)
    front = [guide((x * .7 + 14, 66, .16), (x * .9 + 8, 50, .22), (x + 3, 34, .165), (x * 1.04, 19 - abs(x + 14) * .16, .075)) for x in (-52, -28, 0, 28, 52)]
    wires += comb(front, 13, 0, 0, 104, make=coil(.038, 2.2, .035), **kw)

    def height(phi, el):
        t = np.clip((el - hairline(phi, LINE, 1.0, 5)) / 26, 0, 1)
        return np.where(t > 0, np.interp(el, [-45, -10, 20, 50, 90], [.05, .08, .145, .195, .20]) * (t * (2 - t)) ** .6, -.05)

    box = ((-.80, 4.98, -1.0), (.80, 6.50, .72))
    fat = [(p, r * 1.3, t) for p, r, t in wires]  # from far away the gaps between the curls are closed
    return dict(open=fused(height, wires, *box, knit=.010), rough=fused(height, fat, *box, size=.045, knit=.05), slope=1.9)


def fused(height, tubes, low, high, size=.02, knit=.014):
    """One solid of hair: everything under `height` above the scalp, with curls laid into its surface."""
    S_ = scalp()
    c_, r, val = (np.concatenate([t[k] for t in tubes]) for k in range(3))
    tree = cKDTree(c_)

    def base(q):
        phi, el, _ = polar(q)
        return S_.gap(q)[0] - height(phi, el)

    def field(q):
        a = base(q)
        k = np.abs(a - .04) < .16  # curls live near the surface only
        d, j = tree.query(q[k], k=8)
        b, g = (d - r[j]).min(1), a[k]
        hh = np.clip(.5 + .5 * (b - g) / knit, 0, 1)
        a[k] = b * (1 - hh) + g * hh - knit * hh * (1 - hh)
        return a

    v, f = c.solid(field, low, high, size)
    d, j = tree.query(v, k=4)
    near = val[j][np.arange(len(v)), (d - r[j]).argmin(1)]
    rise = base(v)
    n, t = mk.normals(v, f), np.interp(rise, [-.03, .0, .025, .06], [.52, .68, .95, 1.16]) * near
    f = f[(S_.gap(v)[0][f] > -.02).any(1)]
    a, b = mk.fewer(v, f, 5000)
    n, t = mk.onto(v, f, a, n, t[:, None])
    return [(a, b, n / np.linalg.norm(n, axis=1, keepdims=True), t[:, 0])]


def afro():
    """A full round afro sculpted as rolling curls, each a comma of its own size and turn."""
    def height(phi, el):
        t = np.clip((el - hairline(phi, LINE, 1.2, 3)) / 24, 0, 1)
        full = np.interp(el, [-45, -10, 20, 60, 90], [.13, .25, .28, .28, .26])
        full = full * (1 - .55 * step(24 - np.abs(np.abs(phi) - 56), 0, 16) * step(18 - el, 0, 22)) + .015 * np.sin(np.radians(phi) * 3 + 1)
        return np.where(t > 0, full * (t * (2 - t)) ** .55, -.05)

    rng = np.random.default_rng(21)
    k = 118
    z = 1 - 2 * (np.arange(k) + .5) / k
    a = np.arange(k) * np.pi * (3 - 5 ** .5)
    d = np.c_[np.sqrt(1 - z * z) * np.cos(a), z, np.sqrt(1 - z * z) * np.sin(a)]
    tubes = []
    for w in d:
        w = w + rng.normal(size=3) * .06
        w /= np.linalg.norm(w)
        phi, el, _ = polar((CORE + w)[None])
        if el[0] < hairline(phi)[0] + 4:
            continue
        p = scalp().at(phi[0], el[0]) + w * height(phi, el)[0] * .97
        e = np.cross(w, rng.normal(size=3))
        e /= np.linalg.norm(e)
        g = np.cross(w, e)
        s, R = rng.choice([-1, 1]), rng.uniform(.070, .105)
        u = np.linspace(0, 1, 26)
        turn = u * 2 * np.pi * rng.uniform(1.0, 1.35) * s
        rad = R * (1 - .82 * u)
        pts = p + np.outer(rad * np.cos(turn), e) + np.outer(rad * np.sin(turn), g) + np.outer(.030 * u - .5 * rad ** 2 / .7, w)
        tubes.append((pts, R * np.interp(u, [0, .2, 1], [.28, .42, .36]), np.full(26, rng.uniform(.92, 1.08))))
    return dict(open=fused(height, tubes, (-.85, 5.12, -1.05), (.85, 6.60, .75)), slope=1.3)


STYLES = {"Afro": afro, "Crop": crop, "Messy": messy, "SidePart": side_part, "Curls": curls, "BoxBraids": box_braids, "TwinBraids": twin_braids, "Waves": waves, "Undercut": undercut, "Buzz": buzz, "Bun": bun, "Ponytail": ponytail}


# ------------------------------------------------------------------ finishing

def finer(f, n):
    """Every triangle in four. Gives the triangles and what brings values of the n old corners along."""
    e = np.sort(np.r_[f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]], 1)
    edges, back = np.unique(e, axis=0, return_inverse=True)
    m = n + back.reshape(3, -1)
    fine = np.concatenate([np.c_[f[:, 0], m[0], m[2]], np.c_[f[:, 1], m[1], m[0]], np.c_[f[:, 2], m[2], m[1]], np.c_[m[0], m[1], m[2]]])
    return fine, lambda a: np.r_[a, (a[edges[:, 0]] + a[edges[:, 1]]) / 2]


def pressed(p, slope):
    """The same hair with a hat pulled over it, minus what the hat hides."""
    out = []
    flat = max(scalp().gap(v)[0].max() for v, f, n, t in p) < .03  # clipped hair fits under a hat as it is
    for v, f, n, t in p:
        a = h.above_hat(v)
        cross = (a[f].max(1) > -.05) & (a[f].min(1) < .02)
        if cross.any() and np.linalg.norm(v[f[cross, 0]] - v[f[cross, 1]], axis=1).max() > .09:
            f, split = finer(f, len(v))  # long triangles would leave the hat as splinters
            v, t = split(v), split(t)
            a = h.above_hat(v)
        d, nn = scalp().gap(v)
        # Squeezed, not cut off: what lay on top stays on top
        lim = .018 + slope * np.maximum(0, -.02 - a)
        k = np.maximum(d, 0) / .22
        if not flat:
            v = v - nn * np.maximum(d - lim * np.where(k < 1, k ** .6, k ** .3), 0)[:, None]
        f = f[(a[f] < .05).any(1)]
        if len(f):
            ids, inv = np.unique(f.ravel(), return_inverse=True)
            v, f, t = v[ids], inv.reshape(-1, 3), t[ids]
            out.append((v, f, mk.normals(v, f), t))
    return out


def lifted(v, f, least=.016, rounds=8):
    """Big flat triangles cut through a round head: raise their corners until the middles are clear of it."""
    v, sum_ = v.copy(), np.zeros(len(v))
    mix = np.array([[1, 1, 1], [.5, .5, 0], [0, .5, .5], [.5, 0, .5], [.7, .15, .15], [.15, .7, .15], [.15, .15, .7]])
    mix = mix / mix.sum(1, keepdims=True)
    for _ in range(rounds):
        q = np.einsum("kc,fcx->kfx", mix, v[f]).reshape(-1, 3)
        d, n = scalp().gap(q)
        miss = np.where((d > -.12) & (q[:, 1] > 5.25), np.maximum(least - d, 0), 0)
        if miss.max() < .002:
            break
        up = np.zeros(len(v))
        for c_ in range(3):
            np.maximum.at(up, np.tile(f[:, c_], len(mix)), miss)
        up = np.minimum(up, .065 - sum_)
        sum_ += up
        v += scalp().gap(v)[1] * up[:, None]
    return v


def finish(p, near, far, solids=None, cull=True):
    """Joins pieces, drops what nobody can see, thins to a budget and lays in the shadows."""
    N = H.net()
    v, f, n, t = H.join(p)
    head = [(N.q, N.f)] if solids is None else solids
    if cull:
        see, _ = H.visible(v, f, head, rays=30)
        f = f[see]
    lum = t.copy()

    def shaded(v, n, t):
        a = mk.shade(v, n, [(v0, f0)] + head, rays=24, reach=.45, deep=.38, lift=.008)
        return t * a[:, None]

    v0, f0 = v, f
    out = []
    for many, soft in ((near, 0), (far, 1)):
        if soft:
            a, b = mk.fewer(v, f, many)
            nn, tt = mk.onto(v, f, a, n, t)
            if cull:
                a = lifted(a, b)
        elif len(f) > many:
            ids, b = H.thin(v, f, many, np.zeros(len(v), bool), np.ones(len(v)), t)
            a, nn, tt = v[ids], n[ids], t[ids]
        else:
            ids, inv = np.unique(f.ravel(), return_inverse=True)
            a, b, nn, tt = v[ids], inv.reshape(-1, 3), n[ids], t[ids]
        nn = nn / np.maximum(np.linalg.norm(nn, axis=1, keepdims=True), 1e-9)
        out.append((a, b, nn, shaded(a, nn, tt)))
    return out


def hair(name):
    import styles
    if name in styles.ALL:
        return styles.build(name)
    s = STYLES[name]()
    parts = []
    for when in ("open", "hat"):
        p = s["open"] if when == "open" else pressed(s.get("hat_from", s["open"]), s.get("slope", 1.2)) + s.get("hat", [])
        near, far = finish(p, min(s.get("near", 3600), 10 ** 9 if when == "open" else s.get("near_hat", 2000)), s.get("far", 680))
        if "rough" in s:
            far = finish(s["rough"] if when == "open" else pressed(s["rough"], s["slope"]), s.get("far", 680), 10 ** 9)[0]
        if when == "hat" and "hat" not in s:
            v = far[0]
            d, n = scalp().gap(v)
            v -= n * (np.maximum(d - .028, 0) * (h.above_hat(v) > -.02))[:, None]
        parts.append(H.lay(near, far, "hair", "Fabric", when=when))
        for t in s.get("tails", []):
            if t.get("when", when) != when:
                continue
            q = [(v + t.get("move", 0) * (when == "hat"), f, n, k) for v, f, n, k in t["pieces"]]
            a, b = finish(q, t.get("near", 900), t.get("far", 160))
            parts.append(H.lay(a, b, t.get("role", "hair"), "Fabric", name=t["name"], when=when, pivot=[round(float(x), 4) for x in np.array(t["pivot"]) + t.get("move", 0) * (when == "hat")], **t.get("opts", {})))
    return parts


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
    text = "\n".join(["-- Written by art/hair.py. How far hair moves in to meet each head, in thousandths of a stud: for",
                      "-- every 15 degrees round the skull, a row for every 10 degrees up it from `low`.", "return {",
                      f"\tcore = {{ {', '.join(str(x) for x in CORE)} }},", f"\tround = {len(ROUND)}, wide = {len(UP)}, low = {UP[0]},", *rows, "}", ""])
    open(f"{H.STOCK}/Slim.luau", "w").write(text)


if __name__ == "__main__":
    st.clear()
    pack_slim()
    for n in sys.argv[1:] or list(STYLES) + BEARDS:
        if n in BEARDS:
            mk.pack(n, beard(n), H.STOCK)
            continue
        parts = hair(n)  # what goes under a hat has a file of its own: only half the riders need it
        mk.pack(n, [p for p in parts if p.opts["when"] == "open"], H.STOCK)
        mk.pack(n + "Under", [p for p in parts if p.opts["when"] != "open"], H.STOCK)
