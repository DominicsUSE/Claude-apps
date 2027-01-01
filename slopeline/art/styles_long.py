"""Hair that has grown: Messy to the collar, Waves past the shoulders."""
from copy import copy
import bpy
import numpy as np
import trimesh
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import cKDTree
import cloth
import make as mk
import studio as st
from human import above_hat
from hair import LINE, CORE, G, guide, polar, press, scalp, spline
from styles import CAP_GAP, KNOT, tucked
from styles_curly import seen
from tress import DEEP, GRAIN, Fit, Style, Volume, combed, lock

SIZE = .013
WISP = (.6, .88, 1, 1.05, 1.05, 1.01, .95, .87, .77, .66, .55, .45, .36, .29, .24, .12)  # thins out over the last third, as hair does


def clump(points, wide, thick, seed, n=3, bend=0.0, tone=1.0, bed=.42, m=16, taper=WISP, tight=.14, roll=7):
    """Strands that leave the head side by side and draw together towards one end. Each stops a little
    sooner or later than the next, so the end is a wisp. bend: studs the end curves to its left or right."""
    rng = np.random.default_rng(seed)
    g = guide(*points)
    run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(g[:, :3], axis=0), axis=1))]
    w = np.linspace(0, 1, m)
    path = press(spline(g[:, :3], m), np.interp(w, run / run[-1], g[:, 3]))
    t = np.gradient(path, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    up = scalp().gap(path)[1]
    side = np.cross(t, up)
    side /= np.linalg.norm(side, axis=1, keepdims=True)
    path = path + side * (bend * np.maximum(w - .5, 0) ** 2 * 4)[:, None]
    tone = tone * rng.uniform(.95, 1.05)
    ends = np.r_[1, rng.uniform(.84, .97, n - 1)]
    body = np.array([.9, 1, 1, 1.05, 1.25, 1.6, 1.9])  # the end stays round while it gets narrow
    out = []
    for i, s in enumerate(np.r_[0, np.resize([-1, 1, -.55, .55], n - 1)]):
        reach = s * wide * .34 * np.interp(w, [0, .45, 1], [1, 1, tight]) * rng.uniform(.85, 1.15)
        q = path + side * reach[:, None] + up * (thick * (.10 * abs(s) + rng.uniform(-.1, .22) * w))[:, None]
        k = w * (m - 1) * ends[i]
        q = np.stack([np.interp(k, np.arange(m), q[:, c]) for c in range(3)], 1)
        out.append(lock(q, wide * rng.uniform(.60, .74) * (1 if i else 1.15), thick * rng.uniform(.8, 1.05) * body, tone=tone * rng.uniform(.96, 1.05), roll=roll * rng.uniform(-1, 1), bed=bed, taper=taper, seed=seed + i))
    return out


def clumps(rows, thick, seed, **kw):
    """rows: (points, width, bend) and, where one is given, how many strands."""
    return [l for i, (p, wide, bend, *n) in enumerate(rows) for l in clump(p, wide, thick, seed * 100 + i * 7, bend=bend, **{**kw, **({"n": n[0]} if n else {})})]


def sheet(rows, count, wide, thick, seed, reach=.8, tone=.96):
    """What lies under clumps drawn from `rows`: the same way, closed, cut in one line a little shorter."""
    m = max(len(r[0]) for r in rows)
    even = []
    for r in rows:
        g = guide(*r[0])
        even.append(np.c_[spline(g[:, :3], m), np.interp(np.linspace(0, 1, m), np.linspace(0, 1, len(g)), g[:, 3] * .9)])
    return combed(even, count, wide, thick, seed, length=(reach - .015, reach + .015), jitter=.004, vary=.06, m=10, taper=(.6, 1, 1, 1, 1, 1, 1, .95, .8, .4), bed=.5, tone=tone)


class Fine(Style):
    """A style that spends its triangles where locks end: a wisp against skin shows every corner, the crown does not."""

    def mesh(self, near, far, under=None, soften=2):
        if self.volume is not None:
            return self._cut(under, soften, (near, .03), (far, .01))
        # From afar a length is one body: slits would leave folds once it has so few triangles
        plain = copy(self)
        plain.size, plain.fill = self.size * 1.6, self.fill * 2
        return self._cut(under, soften, (near, .03)) + plain._cut(under, 6, (far, .003))

    def _cut(self, under, soften, *levels):
        v, f = self._solid(under)
        m = trimesh.Trimesh(v, f, process=False)
        trimesh.smoothing.filter_taubin(m, iterations=soften * 2)
        v = np.array(m.vertices)
        g = scalp().near_gap(v)[0] if self.volume is not None else np.ones(len(v))
        keep = (g[f] > DEEP * .75).any(1) | (v[f][:, :, 1] < 5.12).all(1)
        if under is not None:
            keep &= ~under.hides(v[f].mean(1))
        f = f[keep]
        if self.volume is not None:  # leaves inside the head behind
            part = trimesh.graph.connected_component_labels(trimesh.graph.face_adjacency(f), node_count=len(f))
            out = np.zeros(part.max() + 1)
            np.maximum.at(out, part, g[f].max(1))
            f = f[out[part] > .008]
        else:  # the tip of a lock that got too thin on its way and hangs in the air
            part = trimesh.graph.connected_component_labels(trimesh.graph.face_adjacency(f), node_count=len(f))
            f = f[part == np.bincount(part).argmax()]
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        v, f = v[ids], inv.reshape(-1, 3)
        n = mk.normals(v, f)
        tips = np.concatenate([l["p"][int(len(l["p"]) * .78):] for l in self.locks])
        care = np.exp(-(cKDTree(tips).query(v)[0] / .05) ** 2)
        # Ends that lie in the hair need no more than the rest of it: only those by the skin, or clear of the head
        care *= np.clip(1.6 - np.abs(g[ids] - .02) / .03, 0, 1) if self.volume is not None else 1
        if self.cut is not None:  # a fine line needs small triangles all along it
            care = np.maximum(care, np.exp(-(self.cut.off(v) / .035) ** 2))
        if under is not None and under.bare and getattr(self, "window", 0):  # a smooth piece that shows by itself in the opening of a cap must not be thinned to nothing
            care = np.maximum(care, self.window * under.bare(v))
        out = []
        for many, k in levels:
            a, b = thinned(v, f, many, care, k)
            nn, = mk.onto(v, f, a, n)
            nn /= np.maximum(np.linalg.norm(nn, axis=1, keepdims=True), 1e-9)
            out.append(self._dress(a, b, nn, under))
        return out


class Layered(Fine):
    """A style with a few long flat locks lying over it. Each is laid down on what is there already: its root and both its
    edges go into the hair, so nothing stands off and there is no gap to look into, and only its tip comes free.
    over: (places (phi, el) from root to end, half its width, how far its tip lifts)."""

    RINGS, ACROSS = 13, np.array([-1, -.62, 0, .62, 1])

    def __init__(self, *a, over=(), seed=5, proud=.022, **kw):
        super().__init__(*a, **kw)
        self.over, self.seed, self.proud = over, seed, proud

    def _laid(self, solid, way, wide, lift, rng):
        """The mesh of one lock, and how far along it each point is."""
        way = np.array(way, float)
        a, e = np.radians(spline(np.c_[way, np.zeros(len(way))], self.RINGS)[:, :2]).T
        t, s = np.linspace(0, 1, self.RINGS), self.ACROSS
        d = np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], 1)
        ahead = np.gradient(d, axis=0)
        side = np.cross(ahead, d)
        side /= np.linalg.norm(side, axis=1, keepdims=True)
        k = np.interp(t, [0, .12, .30, .50, .66, .80, .91, 1], [.12, .62, 1, 1, .90, .66, .38, .06]) * wide
        k = k[:, None] * (1 + rng.uniform(-.10, .10, (len(t), len(s))) * (np.abs(s) == 1))
        q = d[:, None] + side[:, None] * (s * k)[..., None] / .55
        q /= np.linalg.norm(q, axis=2, keepdims=True)
        far = np.full(q.shape[:2], np.nan)
        for i in np.ndindex(far.shape):
            hit = solid.ray_cast(Vector(CORE + q[i] * 2), Vector(-q[i]), 1.8)
            far[i] = np.nan if hit[0] is None else 2 - hit[3]
        for i in range(len(t)):  # past the edge of the hair it goes on as it went
            far[i] = np.where(np.isnan(far[i]), np.nanmean(far[i]) if np.isfinite(far[i]).any() else far[i - 1], far[i])
        even = np.maximum(gaussian_filter(far, (1.4, .8), mode="nearest"), far - .006)
        down = (np.abs(s) == 1) * np.clip((.86 - t) / .16, 0, 1)[:, None]  # where the hair falls away beside it, its edge follows down
        far = even + down * np.minimum(far - even, 0)
        full = np.interp(t, [0, .10, .34, .8, 1], [-1.2, .1, 1, 1, .6])[:, None]
        free = lift * np.clip((t - .62) / .38, 0, 1)[:, None] ** 1.6
        high = self.proud * full * (1 - s ** 2) - (.010 + .022 * np.clip(1 - t / .14, 0, 1)[:, None]) * s ** 2 + free
        top = CORE + q * (far + high)[..., None]
        low = CORE + q[:, 2] * (far[:, 2] - .022 + free[:, 0] * .8 + .02 * np.clip((t - .8) / .2, 0, 1))[:, None]
        v = np.concatenate([top, low[:, None]], 1)  # five points over its back and one under it
        m, n = len(s) + 1, len(t)
        i, j = np.meshgrid(np.arange(n - 1), np.arange(m), indexing="ij")
        p0, p1 = (i * m + j).ravel(), (i * m + (j + 1) % m).ravel()
        f = np.r_[np.c_[p0, p1, p1 + m], np.c_[p0, p1 + m, p0 + m]]
        f = np.r_[f, [[(n - 1) * m + x for x in z] for z in ((0, 1, 5), (1, 2, 5), (2, 3, 5), (3, 4, 5))]]
        v = v.reshape(-1, 3)
        if np.einsum("ij,ij->i", np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), v[f[:, 0]] - np.repeat(low, m, 0)[f[:, 0]]).sum() < 0:
            f = f[:, ::-1]
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(top[:, 2], axis=0), axis=1))] / GRAIN[1]
        uv = np.stack(np.broadcast_arrays(np.r_[s, 0][None] * wide / GRAIN[0] + rng.uniform(), run[:, None] + rng.uniform()), -1).reshape(-1, 2)
        # Its edges turn over softly: with the normals of so thin a side they shine as one hard line
        up = v - CORE
        n_ = mk.normals(v, f) + .9 * np.tile(np.r_[np.abs(s), 0], n)[:, None] * up / np.linalg.norm(up, axis=1, keepdims=True)
        return v, f, n_ / np.linalg.norm(n_, axis=1, keepdims=True), uv, np.repeat(t, m), np.tile(np.r_[np.abs(s), 1], n)

    def mesh(self, near, far, under=None, soften=2):
        (v, f, n, tone, uv), afar = super().mesh(near - 84 * len(self.over), far, under, soften)
        rng = np.random.default_rng(self.seed)
        base, skull = (v, f), (scalp().v, scalp().f)
        was = np.maximum(mk.shade(v, n, [base, skull], rays=26, reach=.24, deep=.22, lift=.008), .05)
        here = cKDTree(v)
        bits = [(v, f, n, tone, uv, was)]
        for way, wide, lift in self.over:
            q, g = np.concatenate([b[0] for b in bits]), np.concatenate([b[1] + o for b, o in zip(bits, np.r_[0, np.cumsum([len(b[0]) for b in bits])])])
            p, h, up, w, t, s = self._laid(BVHTree.FromPolygons(q.tolist(), g.tolist()), way, wide, lift, rng)
            # What still looks through its back goes down under it
            mid = BVHTree.FromPolygons(p.tolist(), h[(s[h] < .7).all(1) & (t[h] > .16).all(1)].tolist())
            for b in bits:
                for x in np.flatnonzero(cKDTree(p).query(b[0])[0] < .10):
                    r = np.linalg.norm(b[0][x] - CORE)
                    d = (b[0][x] - CORE) / r
                    hit = mid.ray_cast(Vector(CORE + d * 2), Vector(-d), 1.8)
                    if hit[0] is not None and -.004 < r - (2 - hit[3]) < .03:
                        b[0][x] = CORE + d * (2 - hit[3] - .005)
            # As light as the hair it lies on, its end a little lighter, its edges a little darker
            i = here.query(p, 24)[1]
            own = tone[i].mean(1).reshape(self.RINGS, -1)
            own = gaussian_filter(own, (2.5, 2), mode="nearest").ravel()
            bits.append((p, h, up, own * np.interp(t, [0, .3, 1], [1, 1.03, 1.08]) * (1.02 - .09 * s ** 4), w, was[i].mean(1)))
        start = np.r_[0, np.cumsum([len(b[0]) for b in bits])]
        v, n, tone, uv, was = (np.concatenate([b[k] for b in bits]) for k in (0, 2, 3, 4, 5))
        f = np.concatenate([b[1] + o for b, o in zip(bits, start)])
        own = np.arange(len(f)) < len(base[1])
        solids = [(v, f), skull]
        f = f[own | seen(v, f, solids)]
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        v, n, tone, uv, was, f = v[ids], n[ids], tone[ids], uv[ids], was[ids], inv.reshape(-1, 3)
        sky = mk.shade(v, n, solids, rays=26, reach=.24, deep=.22, lift=.008)
        return [(v, f, n, tone * np.clip(sky / was, .78, 1), uv), afar]  # no deeper than between two strands

def thinned(v, f, count, care, k):
    """make.fewer, sparing the places where care is near 1. k: how much; with too much of it the rest cannot give enough."""
    if len(f) <= count:
        return v, f
    if k < 1e-4:
        return mk.fewer(v, f, count)
    o = st.mesh("d", v, f)
    group = o.vertex_groups.new(name="care")
    step_ = np.round(care * 8).astype(int)
    for s in range(1, 9):
        if (step_ == s).any():
            group.add(np.flatnonzero(step_ == s).tolist(), s / 8, "REPLACE")
    m = o.modifiers.new("d", "DECIMATE")
    m.ratio, m.use_collapse_triangulate = count / len(f), True
    m.vertex_group, m.vertex_group_factor, m.invert_vertex_group = group.name, k, True
    cloth.apply(o)
    out = mk.of(o)
    bpy.data.objects.remove(o)
    return out if len(out[1]) < count * 1.03 else thinned(v, f, count, care, k / 4)


LINKS = (5.56, 5.31, 5.06, 4.81, 4.55, 4.28)  # how high the links of the chains begin that long hair swings on; the short ones have only the first of them


class Curtain(Fine):
    """One sheet of hair from the crown to its tips. chains: the ways down it that swing, side by side from the
    front of one shoulder round the back to the other. No part of it is laid on another, so there is nowhere
    for it to begin; it only comes apart where a shoulder divides it. part: for each lock whether it
    goes in front of a shoulder (-1, 1) or down the back (0)."""

    def __init__(self, *a, chains, part, **kw):
        super().__init__(*a, **kw)
        self.chains, self.part = [np.array(c) for c in chains], np.array(part)

    def grip(self, v):
        """What moves each point: at most four bones, and how much of each, summing to 255. Bone 0 is the head."""
        N = len(self.chains)
        many = np.array([len(c) - 1 for c in self.chains])
        first = np.r_[1, 1 + np.cumsum(many)]
        y = v[:, 1]
        # Which chains it hangs between
        at = np.stack([np.stack([np.interp(-y, -c[:, 1], c[:, j]) for j in (0, 2)], 1) for c in self.chains], 1)
        q = v[:, None, [0, 2]] - at[:, :-1]
        way = np.diff(at, axis=1)
        t = np.clip((q * way).sum(2) / (way ** 2).sum(2), 0, 1)
        off = np.linalg.norm(q - way * t[..., None], axis=2)
        k = off.argmin(1)
        u = k + t[np.arange(len(v)), k]
        own = self.part[self.L["id"][self.tree.query(v, k=5)[1]]]  # the part of most of the nearest locks: -1 front, 0 back, 1 front
        side = np.sign(np.round(own.mean(1)))
        shut = np.where(side < 0, 0, np.where(side > 0, N - 1, np.clip(u, 1, N - 2)))
        g = np.clip((5.10 - y) / .16, 0, 1)
        g = g * g * (3 - 2 * g)
        u = u * (1 - g) + shut * g
        c = np.minimum(u.astype(int), N - 2)
        t = u - c
        t = t * t * (3 - 2 * t)
        along = np.interp(-y, -np.array(LINKS), np.arange(len(LINKS)) + 1.0)
        free = np.clip((along - 1) / .5, 0, 1) * np.clip(scalp().near_gap(v)[0] / .05, 0, 1)
        free = free * free * (3 - 2 * free)
        w = np.zeros((len(v), first[-1]))
        w[:, 0] = 1 - free
        r = np.arange(len(v))
        for a, wa in ((c, 1 - t), (c + 1, t)):
            mid = np.clip(along - .5, 1, many[a])  # which links of it
            j = np.minimum(mid.astype(int), many[a] - 1)
            x = mid - j
            x = x * x * (3 - 2 * x)
            for b, wb in ((j, 1 - x), (j + 1, x)):
                w[r, first[a] + b - 1] += free * wa * wb
        order = np.argsort(-w, 1)[:, :4]
        top = np.take_along_axis(w, order, 1)
        top[top < .02] = 0
        top = np.round(top / top.sum(1, keepdims=True) * 255).astype(np.int64)
        top[:, 0] += 255 - top.sum(1)
        return np.where(top > 0, order, order[:, :1]), top


class Under(Curtain):
    """A style that says itself how a hat sits on it, where the common way presses it too much or too little."""

    def __init__(self, style, fit):
        self.__dict__.update(style.__dict__)
        self.fit = fit
        # Locks that stand well over their volume have to be pressed for their own height, where the hat is
        phi, el = np.radians(np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij"))
        tall = np.interp(np.degrees(np.abs(phi)), [30, 60, 90, 120], [.065, .11, .11, .10])
        rise = above_hat(CORE + .5 * np.stack([np.sin(phi) * np.cos(el), np.sin(el), -np.cos(phi) * np.cos(el)], -1).reshape(-1, 3)).reshape(phi.shape)
        self.volume = copy(style.volume)
        self.volume.high = np.maximum(style.volume.high, tall * np.clip(rise / .1 + 1.8, 0, 1))

    def mesh(self, near, far, under=None, soften=2):
        return super().mesh(near, far, self.fit, soften)


class Low(Fit):
    """A fit for headwear that comes a little below the line all hats sit on: a cuff, a brim. Hair may
    only spring back once it is clear of that too."""

    def limit(self, p):
        return self.room(p) + self.spring * np.maximum(-.045 - self.rim(p), 0) ** 1.15


def opening(at, size, visor, room=0.0, brow=.03, wide=7, ear=0.0, close=.62):
    """Hair shows in the opening of a cap: where it is left standing, and how far it may swell there.
    brow: a fringe keeps this much more of its body as soon as it is clear of the rim. visor: at what
    angle its ends are, where hair has to lie closer (close), over so many degrees (wide) to either side. ear: how much further
    than the rest hair stands off where it lies over the ears."""
    at, size = np.array(at), np.array(size)
    inside = lambda p, k: np.linalg.norm((p - at) / (size * k), axis=1)

    def left(p):
        under, front = np.maximum(-.015 - above_hat(p), 0), np.clip(-p[:, 2] / .15 - 2.3, 0, 1)
        ends = np.clip(2 - np.abs(np.abs(polar(p)[0]) - visor) / wide, 0, 1) * np.clip(4 - under / .06, 0, 1)
        return .02 + room * np.clip(2 - 2 * inside(p, .6), 0, 1) + brow * np.clip((under - .01) / .04, 0, 1) * front - close * under ** 1.15 * ends \
            + ear * np.clip(1.7 - np.abs(np.abs(polar(p)[0]) - 92) / 16, 0, 1) * np.clip(under / .09, 0, 1) ** 1.5
    return dict(bare=lambda p: inside(p, 1) < 1, room=left)

BEHIND = opening(CAP_GAP, (.33, .19, .3), 57, .03)
BEFORE = opening((0, 5.98, -.62), (.33, .15, .3), 124, wide=9)  # a cap worn backwards has it over the brow

# ------------------------------------------------------------------ Messy

# Grown over the neck: cut there in a loose line of its own, for ends that hang free of it are thorns
SHAG = np.r_[LINE[LINE[:, 0] < 108], [(112, -26), (124, -38), (138, -46), (155, -50), (180, -51)]]


def messy():
    """Grown out and cut in layers: from a loose part it falls across the brow in separate locks, goes over the ears,
    and goes down the back in layers, with a few long locks laid flat over it."""
    high = [(0, 90, .085), (0, 70, .085), (0, 40, .055), (50, 50, .060), (-50, 50, .065), (180, 74, .085), (180, 50, .06), (180, 25, .040), (180, 0, .028), (180, -35, .018),
            (75, 40, .055), (70, 20, .042), (-70, 30, .050), (95, 20, .042), (-95, 15, .042), (125, 20, .036), (-125, 20, .036), (125, -20, .022), (-125, -20, .022), (62, 5, .020), (-62, 5, .022), (-60, 18, .036), (60, 18, .032)]
    vol = Volume(high, line=SHAG, wave=1.0, soft=.05, seed=6)
    # Bare, the crown is full to nearly the height of the locks that cross there: they left pits between them
    full = Volume([(0, 90, .172), (0, 68, .165), (170, 77, .215), (160, 64, .165), (-141, 67, .200), (38, 58, .185), (42, 47, .150), (66, 62, .150), (97, 62, .165), (-86, 60, .165), (-42, 62, .165)] + high[2:3] + high[4:5] + high[6:], line=SHAG, wave=1.0, soft=.05, seed=6)
    # Every lock has its shade: that and the step at its end is what sets it off from the next
    def layer(rows, thick, seed, tones, **kw):
        return [l for k, r in enumerate(rows) for l in clumps([r], thick, seed * 10 + k, tone=tones[k % len(tones)], **kw)]
    # Down the back one flow from the whorl, drifting a little to its right and back, in short locks that end at every
    # height: each lies on the next and its point shows on it. The longest part on the neck
    down = [[(102, 78, .105), (112, 60, .112), (118, 38, .098), (122, 14, .078), (117, -8, .062), (114, -24, .042), (117, -37, .026)],
            [(118, 80, .105), (130, 60, .118), (138, 36, .106), (143, 10, .086), (138, -16, .066), (133, -36, .046), (136, -51, .028)],
            [(142, 80, .105), (150, 60, .120), (158, 36, .110), (164, 8, .090), (160, -20, .070), (155, -42, .048), (158, -58, .030)],
            [(168, 80, .105), (171, 60, .122), (178, 36, .112), (186, 8, .092), (184, -22, .072), (179, -46, .048), (181, -62, .030)],
            [(196, 80, .105), (193, 60, .120), (198, 36, .110), (208, 8, .090), (207, -20, .070), (201, -42, .048), (203, -58, .030)],
            [(222, 80, .105), (214, 60, .118), (217, 36, .106), (226, 10, .086), (226, -16, .066), (221, -36, .046), (223, -50, .028)],
            [(246, 80, .105), (238, 60, .112), (236, 38, .098), (243, 14, .078), (244, -8, .062), (240, -24, .042), (240, -37, .026)]]
    # What lies under the locks reaches nearly as high as they do, or a slit between two of them looks like a hole
    low = [([(q, e, y * np.interp(e, [-30, -5, 45, 75], [.70, 1.05, 1.08, .80])) for q, e, y in r], 0, 0) for r in down]
    turned = lambda up, aside: [guide(*[(q + a, e, y * .78 + u) for (q, e, y), u, a in zip(r, up, aside)]) for r in down]
    point = dict(taper=(.5, .85, 1.0, 1.06, 1.08, 1.04, .96, .82, .62, .38, .12), m=14, rib=.16, vary=.3, roll=14)
    p = sheet(low, 22, .16, .034, 29, .86, .80)
    p += combed(turned([.0] * 5 + [.004, .012], [0] * 7), 12, .170, .040, 61, jitter=.012, length=(.82, 1.02), tone=.86, bed=.40, **point)
    p += combed(turned([0, .010, .020, .028, .036, .044, .044], [0, 0, -2, -6, -14, -20, -20]), 12, .155, .046, 65, jitter=.012, length=(.58, .78), tone=1.0, bed=.20, **point)
    p += combed(turned([.01, .028, .046, .056, .058, .058, .058], [0, 2, 5, 12, 19, 22, 22]), 12, .150, .044, 63, jitter=.012, length=(.38, .56), tone=1.12, bed=.16, **point)
    # Over the ears: the front of each side lies on the temple and hides nothing behind it
    right = [([(34, 38, .040), (48, 28, .044), (60, 15, .036), (68, 1, .030), (72, -13, .020)], .15, .0),
             ([(30, 48, .050), (52, 38, .046), (72, 22, .050), (84, 8, .054), (94, -5, .056)], .18, -.04),
             ([(32, 62, .085), (62, 50, .085), (84, 31, .082), (97, 11, .080), (103, -9, .072), (103, -25, .060)], .19, .04),
             ([(44, 72, .10), (80, 56, .105), (100, 34, .095), (112, 12, .086), (122, -8, .078), (136, -21, .078)], .17, -.05)]
    left = [([(-30, 40, .045), (-46, 30, .050), (-58, 18, .042), (-66, 3, .032), (-70, -14, .020)], .17, .0),
             ([(-26, 54, .085), (-50, 42, .090), (-68, 26, .074), (-80, 9, .064), (-88, -7, .058)], .19, .04),
             ([(-34, 68, .11), (-66, 52, .110), (-86, 32, .095), (-98, 11, .086), (-104, -12, .076), (-100, -27, .062)], .20, -.05),
             ([(-60, 78, .115), (-88, 58, .112), (-104, 35, .100), (-115, 11, .090), (-126, -8, .080), (-141, -18, .080)], .18, .05)]
    # Under a hat those that lie by the ear end where it does: what came out below it hung there on its own
    beside = lambda *lows: [l for seed, rows in ((22, right), (23, left)) for l in layer([([q for q in w if q[1] > low], *rest) for (w, *rest), low in zip(rows, lows)], .046, seed, (.90, 1.0, .92, .84))]
    tips = np.stack([polar(l["p"][-1:])[k] for l in p for k in (0, 1)]).reshape(-1, 2)
    back, p = [l for l, (a, e) in zip(p, tips) if abs(a) > 128 or e > -31], p + beside(-90, -90, -90, -90)
    # Tousled over the top: short pieces that cross each other and do not lie down
    crown = layer([([(150, 80, .115), (76, 82, .155), (34, 70, .17), (24, 56, .155), (30, 44, .125)], .13, -.05, 2),
                ([(-160, 78, .115), (-62, 84, .16), (-18, 70, .175), (-20, 55, .16), (-36, 42, .125)], .15, .06, 2),
                ([(-140, 74, .115), (-82, 76, .16), (-54, 62, .165), (-60, 46, .150), (-76, 33, .138)], .13, -.06, 2),
                ([(80, 80, .115), (62, 68, .15), (74, 52, .150), (92, 38, .140), (106, 27, .142)], .14, .07, 2),
                ([(40, 80, .12), (112, 78, .155), (140, 68, .165), (152, 54, .160), (148, 41, .152)], .13, -.08, 2),
                ([(-30, 80, .12), (-122, 78, .155), (-160, 68, .168), (-174, 55, .165), (-166, 42, .155)], .14, .08, 2),
                ([(-70, 78, .12), (-118, 66, .165), (-134, 52, .152), (-140, 39, .150)], .12, -.06, 2)], .046, 27, (1.12, 1.0, 1.06))
    p += crown
    # The fringe falls from the part to either side in locks of unlike length and lies on the brow
    aside = [([(150, 82, .10), (34, 72, .115), (36, 53, .082), (42, 35, .038), (51, 18, .026), (57, 4, .018)], .17, .02),
             ([(150, 84, .10), (20, 70, .125), (21, 53, .100), (25, 38, .052), (33, 25, .032), (43, 13, .022)], .16, .03)]
    brow = [([(165, 84, .10), (12, 69, .14), (11, 52, .125), (8, 38, .082), (2, 27, .050), (-7, 19, .030)], .13, .03),
            ([(170, 84, .10), (5, 68, .145), (2, 50, .13), (-4, 35, .084), (-13, 20, .050), (-25, 8, .030)], .20, .02, 4),
            ([(-175, 84, .10), (-6, 68, .145), (-11, 50, .13), (-18, 34, .084), (-27, 21, .052), (-34, 13, .034)], .15, -.02),
            ([(-165, 84, .10), (-16, 68, .145), (-24, 50, .125), (-32, 33, .082), (-41, 16, .050), (-50, 1, .030)], .21, .02, 4),
            ([(-150, 84, .10), (-26, 68, .135), (-38, 48, .11), (-49, 30, .072), (-57, 13, .046), (-62, -3, .028)], .18, .0)]
    # Over it a few long locks from the crown down the back, each a little across the flow, no two ending side by side
    def along(*spots):  # (which of the rows of `down`, how far down it)
        rows = np.array([[q[:2] for q in r] for r in down], float)
        return [tuple(map_coordinates(rows[..., k], [[x], [y * 6]], order=1, mode="nearest")[0] for k in (0, 1)) for x, y in spots]
    over = [(along((a, s), (a * .55 + b * .45 + c, s * .5 + e * .5), (b, e)), wide, lift) for a, s, b, e, c, wide, lift in (
        (.7, .28, .1, .84, .10, .070, .020), (5.4, .26, 6.0, .87, -.10, .072, .022), (2.1, .32, 1.4, .91, .12, .076, .020), (4.0, .30, 4.6, .94, -.12, .078, .020), (3.0, .44, 3.25, .92, .10, .068, .014),
        (1.5, .06, .8, .62, .12, .078, .022), (2.5, .05, 2.3, .72, -.14, .084, .018), (3.6, .08, 4.1, .58, .12, .074, .022), (5.0, .04, 5.3, .67, -.14, .080, .018), (.4, .02, .2, .42, .10, .064, .018))]
    # A hat keeps the brow clear: only what grows at the temple comes out from under it, and lies there
    under = back + beside(-90, 5, 5, -10) + crown + layer([([(-150, 84, .10), (-34, 66, .12), (-49, 46, .09), (-58, 28, .052), (-63, 12, .034), (-66, -5, .020)], .17, .0),
                       ([(150, 82, .10), (34, 72, .115), (42, 53, .090), (52, 34, .050), (59, 16, .032), (64, 0, .020)], .16, .0)], .038, 32, (.96,), tight=.05)
    p += sheet(aside, 7, .14, .032, 31, .80, .93) + sheet(brow, 17, .15, .034, 28, .82, .90) + layer(aside + brow, .040, 25, (1.0, .94, 1.04))
    free = lambda phi, q: .05 + .35 * np.clip((124 - np.abs(phi)) / 10, 0, 1)
    hair = Layered(full, p, size=SIZE, fill=.017, knit=.007, trim=free, over=over, flow=parted(180, -90))
    hatted = Fine(vol, under, size=SIZE, fill=.020, knit=.007, trim=free, flow=parted(180, -90))
    return {"open": dict(hair=hair, budget=(4300, 899), wisps=dict(at=.012, budget=600)), "cap": dict(hair=Under(hatted, Fit(spring=.7, **BEHIND)), budget=(1900, 418), wisps=dict(at=.012)), "hat": dict(hair=Under(hatted, Low(spring=.65, **BEFORE)), budget=(1900, 404), wisps=dict(at=.012))}

# ------------------------------------------------------------------ Waves

def swell(path, seed, size=.075, start=6.0):
    """Bends a path into long, lazy waves. Where the crests lie depends on how high one is and, a little,
    on which side of the head, so that neighbours lie into each other and a wave runs on round the head."""
    rng = np.random.default_rng(seed)
    y, a = path[:, 1], np.arctan2(path[:, 0], -(path[:, 2] + .1))
    h = np.linspace(4.0, 6.2, 89)
    turns = np.r_[0, np.cumsum(np.diff(h) / np.interp(h, [4.2, 4.8, 5.3, 5.9], [.80, .92, .98, 1.0])[1:])]  # from crest to crest
    beat = 2 * np.pi * np.interp(y, h, turns) + .9 * np.sin(2 * a + .7) + .5 * np.sin(a - .4) + rng.uniform(-.28, .28)
    amp = size * rng.uniform(.8, 1.2) * np.interp(y, [4.2, 4.6, 5.3, start - .25, start], [.75, 1, 1, .4, 0])
    out = np.stack([path[:, 0], 0 * y, path[:, 2] + .12], 1)
    out /= np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-6)
    side = np.cross(out, [0, 1.0, 0])
    return path + side * (np.sin(beat) * amp)[:, None] + out * (np.cos(beat + .5) * amp * .5)[:, None], beat


FALL = (.6, .95, 1, 1.03, 1.05, 1.04, 1, .92, .78, .60, .42, .26, .12)


def flowing(rows, count, wide, thick, seed, size=.075, ends=(.88, 1.06), m=30, vary=.18, jitter=.012, tone=1.0, turn=12, taper=FALL, start=6.0, bed=.4, groups=(), tight=.72, apart=.5, **kw):
    """`count` waving locks between rows of guide points, side by side. groups: where, from the first row (0)
    to the last (1), the hair comes apart towards its ends; what lies between two such places draws together,
    from `apart` of the way down, as firmly as `tight` says, for all or for each group."""
    rng = np.random.default_rng(seed)
    g = np.array(rows)
    s = np.linspace(0, 1, 80)

    def way(x, u):
        i = min(int(x), len(g) - 2)
        c = g[i] * (1 - (x - i)) + g[i + 1] * (x - i)
        p = spline(c[:, :3], 80)
        p = np.stack([np.interp(u, np.r_[s, 1.15], np.r_[p[:, j], p[-1, j] + (p[-1, j] - p[-4, j]) * .15 * 79 / 3]) for j in range(3)], 1)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(c[:, :3], axis=0), axis=1))]
        return p, np.interp(np.minimum(u, 1), run / run[-1], c[:, 3])
    edges = np.r_[0, groups, 1]
    reach = rng.uniform(.90, 1.06, len(edges))  # how long each group is
    out = []
    for k in range(count):
        f = np.clip((k + .5 + rng.uniform(-.2, .2)) / count, 0, 1)
        n = np.searchsorted(edges[1:-1], f)
        u = np.linspace(0, 1, m) * min(rng.uniform(*ends) * (reach[n] ** (1 - apart) if len(groups) else 1), 1.12)
        p, up = way(f * (len(g) - 1), u)
        if len(groups):
            k_ = np.broadcast_to(tight, len(edges) - 1)[n] * np.clip((u - apart) / (1 - apart), 0, 1)[:, None] ** 1.4
            p = p * (1 - k_) + way((edges[n] + edges[n + 1]) / 2 * (len(g) - 1), u)[0] * k_
        drift = np.cumsum(rng.normal(size=(5, 3)) * jitter * .7, axis=0)
        p = p + np.stack([np.interp(u, np.linspace(0, 1, 5), drift[:, j] - drift[0, j]) for j in range(3)], 1)
        p = press(p, np.maximum(up, .004))
        p, beat = swell(p, seed * 31 + k, size, start)
        w = wide * rng.uniform(1 - vary, 1 + vary)
        out.append(lock(p, w, thick * rng.uniform(.88, 1.12), taper=taper, tone=tone * rng.uniform(.93, 1.07), roll=turn * np.sin(beat + rng.uniform(-.4, .4)) * np.interp(p[:, 1], [5.4, 5.8], [1, 0]), bed=bed, seed=seed + k, **kw))
    return out


LONG = (.6, .95, 1, 1.03, 1.05, 1.05, 1.04, 1.03, 1.02, 1.0, .96, .89, .77, .60, .40, .15)


def mane(x, tall=lambda el: 1.0):
    """The locks of long hair that is parted `x` degrees off the middle, the part each belongs to and the chains
    it swings on. All round the brow it rises from its roots and falls to either side, in front of the
    shoulders and behind them. tall: how much of its body it keeps, by elevation."""
    A = lambda x, y, z: ("at", x, y, z)
    fit = lambda rows: G(*[[q if q[0] == "at" else (q[0], q[1], q[2] * tall(q[1])) for q in r] for r in rows])

    def brow(s):
        """The first hair at the forehead and the temple, that frames the face."""
        return [((x + s * 2, 29.5, .003), (s * 16, 38, .03), (s * 34, 43, .06), (s * 52, 29, .07), (s * 62, 3, .075), A(s * .385, 5.38, -.42), A(s * .39, 5.12, -.47), A(s * .39, 4.90, -.52), A(s * .37, 4.70, -.57)),
                ((s * 28, 28.4, .003), (s * 36, 35, .022), (s * 48, 32, .045), (s * 58, 16, .058), (s * 65, -4, .066), A(s * .405, 5.36, -.38), A(s * .415, 5.12, -.43), A(s * .42, 4.92, -.48), A(s * .41, 4.72, -.54)),
                ((s * 46, 21, .003), (s * 52, 21, .018), (s * 59, 13, .036), (s * 65, 0, .05), (s * 70, -12, .056), A(s * .425, 5.34, -.33), A(s * .44, 5.10, -.38), A(s * .45, 4.92, -.42), A(s * .44, 4.74, -.49))]

    def cut(end, *way):
        """The way of a length from the ear down, as far as where it is cut."""
        p = spline(np.array(way), 200)
        p = p[:np.argmax(p[:, 1] <= end) or 200]
        return [A(*q) for q in p[np.linspace(0, len(p) - 1, 5).round().astype(int)]]

    # Cut in layers: over the shoulders it ends a little above them, in front and between the shoulder blades it is
    # long, and all between that is graded. So no lock has to cross the ridge of a shoulder. A rider stands sideways
    # and looks ahead: the right shoulder is always the one that goes back under the hair, the left one comes forward
    def front(s):
        ends = (4.33, 4.46, 4.90) if s > 0 else (4.55, 4.80, 4.93)
        return [[(x + s * 1, 31, .005), (s * 17, 43, .05), (s * 38, 49, .095), (s * 56, 33, .11), (s * 65, 5, .105), *cut(ends[0], (s * .425, 5.38, -.42), (s * .41, 5.12, -.47), (s * .39, 4.86, -.53), (s * .365, 4.60, -.585), (s * .36, 4.25, -.625))],
                [(x + s * 1, 42, .010), (s * 25, 54, .09), (s * 53, 53, .125), (s * 71, 32, .125), (s * 78, 5, .125), *cut(ends[1], (s * .485, 5.36, -.30), (s * .48, 5.10, -.36), (s * .47, 4.86, -.44), (s * .445, 4.60, -.53), (s * .42, 4.25, -.60))],
                [(x + s * 1, 54, .015), (s * 38, 63, .12), (s * 73, 56, .135), (s * 90, 33, .13), (s * 95, 5, .135), *cut(ends[2], (s * .515, 5.36, -.15), (s * .51, 5.18, -.15), (s * .505, 5.02, -.16), (s * .50, 4.88, -.17))]]

    def back(s):
        ends = (4.93, 4.86, 4.60, 4.30) if s > 0 else (4.91, 4.66, 4.36, 4.24)
        return [[(x + s * 1, 62, .02), (s * 54, 69, .125), (s * 90, 58, .135), (s * 104, 34, .125), (s * 106, 4, .135), *cut(ends[0], (s * .51, 5.34, -.02), (s * .505, 5.17, .0), (s * .50, 5.02, .02), (s * .495, 4.88, .04))],
                [(x + s * 3, 73, .03), (s * 96, 73, .13), (s * 119, 57, .135), (s * 125, 33, .125), (s * 126, 3, .135), *cut(ends[1], (s * .455, 5.32, .20), (s * .46, 5.06, .27), (s * .45, 4.84, .33), (s * .415, 4.58, .40), (s * .36, 4.20, .45))],
                [(x + s * 20, 80, .04), (s * 123, 72, .135), (s * 136, 55, .138), (s * 140, 32, .13), (s * 141, 3, .137), *cut(ends[2], (s * .375, 5.31, .32), (s * .38, 5.04, .355), (s * .365, 4.80, .385), (s * .325, 4.54, .43), (s * .28, 4.15, .47))],
                [(x + s * 40, 83, .05), (s * 146, 71, .135), (s * 150, 53, .135), (s * 152, 31, .13), (s * 153, 3, .135), *cut(ends[3], (s * .255, 5.30, .385), (s * .26, 5.02, .405), (s * .25, 4.78, .42), (s * .22, 4.52, .455), (s * .19, 4.12, .49))]]
    middle = [[(-165, 87, .06), (180, 71, .135), (180, 53, .135), (180, 31, .13), (180, 3, .135), *cut(4.20, (0, 5.28, .42), (0, 5.0, .43), (0, 4.76, .44), (0, 4.5, .47), (.01, 4.10, .505))]]
    F, B, C = {s: fit(front(s)) for s in (-1, 1)}, {s: fit(back(s)) for s in (-1, 1)}, fit(middle)
    round_ = [*B[-1], C[0], *B[1][::-1]]
    # Behind the locks one sees a plain layer, so that one never looks through to the neck
    inner = lambda rows: [np.concatenate([r[3:5] - np.c_[(r[3:5, :3] - CORE) * .06, r[3:5, 3] * 0], r[5:] - np.c_[(r[5:, :3] + [0, 0, .06]) * [1, 0, 1], r[5:, 3] * 0] * .10]) for r in rows]
    locks, part = [], []

    def add(got, own):
        locks.extend(got)
        part.extend([own] * len(got))
    lay = dict(taper=LONG, m=46, tight=.66, apart=.56, tip=1.0)
    full = .070 * np.array([1, 1, 1, 1, 1, 1, 1.05, 1.2, 1.7])
    add(flowing(inner(round_), 16, .22, .055, 41, ends=(.92, .98), tone=.88, taper=(.8, 1, 1, 1, 1, 1, 1, .95, .75, .35)), 0)
    for s, seed in ((1, 42), (-1, 43)):
        add(flowing(inner(F[s]), 5, .20, .050, seed + 20, ends=(.84, .90), tone=.88, taper=(.8, 1, 1, 1, 1, 1, .95, .8, .5, .15)), s)
        add(flowing(fit(brow(s)), 7, .15, np.array([.02, .045, .06, .06, .06, .07]), seed, ends=(.80, 1.0), taper=LONG, m=40, tip=.98), s)
        add(flowing(F[s], 8, .19, full, seed + 10, ends=(.94, 1.04), groups=(.45, .80), **lay), s)
        # Over the ear and down to the shoulder the front and the back lie on each other: whichever way either swings,
        # there is hair between them. Its tips are of uneven length: level ones run together into one square block
        over = [F[s][1] * .4 + F[s][2] * .6, F[s][2], (F[s][2] + B[s][0]) / 2, B[s][0], B[s][0] * .4 + B[s][1] * .6]
        add(flowing(inner(over), 6, .20, .055, seed + 30, ends=(.86, .92), tone=.90, taper=(.8, 1, 1, 1, 1, 1, 1, .95, .7, .3)), 0)
        add(flowing(over, 10, .165, full, seed + 40, ends=(.93, 1.05), groups=(.30, .58), **{**lay, "tight": .55, "apart": .64}), 0)
    add(flowing(round_, 25, .20, full, 55, ends=(.94, 1.04), groups=(.10, .24, .40, .54, .68, .82, .92), **{**lay, "tight": (.25, .55, .66, .66, .66, .66, .55, .25)}), 0)

    def chain(row, n):
        """Down the middle of a length, as many links as it is long."""
        p = spline(row[:, :3], 200)
        p = p[p[:, 1].argmax():]
        if p[-1, 1] > LINKS[n]:
            p = np.r_[p, [p[-1] + (p[-1] - p[-12]) * (LINKS[n] - p[-1, 1]) / (p[-1, 1] - p[-12, 1])]]
        return [[float(np.interp(-y, -p[:, 1], p[:, j])) if j != 1 else y for j in range(3)] for y in LINKS[:n + 1]]
    chains = [chain((F[-1][0] * 2 + F[-1][1]) / 3, 4), chain(B[-1][0], 2), chain(B[-1][1], 4), chain(B[-1][3], 5), chain(C[0], 5), chain(B[1][3], 5), chain(B[1][1], 3), chain(B[1][0], 2), chain((F[1][0] + F[1][1] * 2) / 3, 5)]
    return locks, part, chains


def parted(x, low=15):
    """Where one strand map over the whole head may end: at x degrees, from the parting or the crown down to an elevation."""
    def cut(a, b):
        (p, el, _), q = polar(a), polar(b)[0]
        p, q = ((k - x + 180) % 360 - 180 for k in (p, q))
        return (np.abs(p) < 60) & (el > low) & (p * q < 0)
    return cut


def gathered(seed):
    """Every lock drawn back flat over the ears and down to the nape."""
    at, out = KNOT + [0, .01, .03], []
    rows = [[(178, 22), (177, 6), (176, -10), (177, -24)], [(6, 34), (62, 46), (112, 30), (146, -4)], [(24, 29), (62, 36), (106, 20), (141, -12)], [(40, 25), (68, 27), (102, 12), (136, -19)], [(51, 13), (70, 18), (100, 6), (131, -25)],
            [(60, 0), (75, 10), (99, 1), (127, -30)], [(108, -12), (118, -20), (134, -31), (150, -37)], [(120, -33), (130, -37), (143, -40), (158, -42)], [(152, -45), (158, -45), (164, -45), (170, -44)]]
    for s in (-1, 1):
        g = G(*[((s * a[0], a[1], .004), (s * b[0], b[1], .02), (s * c[0], c[1], .026), (s * d[0], d[1], .03), ("at", *(at + [s * .012, 0, 0]))) for a, b, c, d in rows])
        out += combed(g, 17, .10, .026, seed + s, jitter=.006, length=(1, 1), vary=.12, m=11, taper=(.5, 1, 1.05, 1, .8, .6, .45), bed=.5, root=.88, tip=.85)
    return out


def waves():
    """Long and loose, from a soft part a little off the middle, to below the shoulders."""
    heights = [(0, 90, .085), (10, 34, .012), (11, 48, .03), (12, 64, .05), (28, 38, .02), (-10, 38, .02), (45, 34, .025), (-32, 34, .025), (38, 50, .07), (-24, 50, .07), (45, 62, .10), (-30, 62, .10), (180, 60, .10), (180, 25, .095), (180, -10, .085), (180, -40, .055),
               (80, 45, .095), (-80, 45, .095), (80, 20, .09), (-80, 20, .09), (90, 0, .09), (-90, 0, .09), (125, 10, .095), (-125, 10, .095), (125, -25, .06), (-125, -25, .06), (58, 14, .035), (-58, 14, .035), (62, -4, .02), (-62, -4, .02)]

    def made(tall=lambda el: 1.0):
        locks, part, chains = mane(9, tall)
        return Curtain(Volume([(p, e, max(h * tall(e), .008)) for p, e, h in heights], soft=.09, seed=8), locks, size=SIZE, fill=.04, knit=.018, chains=chains, part=part, flow=parted(11))
    # Under a hat it has been pressed flat and falls straight down from the rim, with a body that comes back slowly
    low = made(lambda el: float(np.interp(el, [-30, -5, 20, 40], [.85, .72, .5, .45])))
    hang = dict(loose=.6, thick=.07, ears=True)
    # Under a helmet it is gathered low, folded up and pinned, so that nothing hangs out
    flat = Volume([(0, 90, .03), (12, 50, .012), (0, 35, .018), (180, 60, .035), (180, 20, .035), (180, -35, .016), (90, 40, .03), (-90, 40, .03), (110, 0, .024), (-110, 0, .024)], soft=.09, seed=9)
    return {"open": dict(hair=made(), opts=hang, budget=(5560, 1198), wisps=dict(at=.02, budget=2400, where=lambda p: (np.abs(polar(p)[0]) < 47) & (polar(p)[1] > 10))),
            "cap": dict(hair=Under(low, Fit(spring=.7, soft=2.2, **opening(CAP_GAP, (.33, .19, .3), 57, .03))), opts=hang, budget=(4300, 899)),
            "hat": dict(hair=Under(low, Low(spring=.8, soft=2.2, **opening((0, 5.98, -.62), (.33, .15, .3), 124, wide=16, close=.4))), opts=hang, budget=(4298, 898)),
            "lid": dict(hair=Style(flat, gathered(47), size=SIZE), budget=(1240, 240), wisps=True, tails=tucked(48, when="nape"))}
