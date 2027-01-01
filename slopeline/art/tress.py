"""Hair as one solid thing.

A style is a volume that sits on the scalp (how far the hair stands off the head, everywhere) and
locks combed over it, each a flattened, ribbed, tapering tube along a path. The two are blended
into one solid and that is meshed, so between two locks there is a groove and never a hole, and
the edge at the hairline is one clean line that runs on under the skin.

    s = Style(volume=Volume([(phi, el, height), ...]), locks=[...])
    level0, level1 = s.mesh(4500, 1000)              # (v, f, n, tone, uv)
    level0, level1 = s.mesh(2000, 500, under=fit)    # the same hair with something on the head
"""
import numpy as np
from scipy.ndimage import gaussian_filter1d, map_coordinates, maximum_filter, minimum_filter
from scipy.spatial import cKDTree
import human as h
import make as mk
import heads as H
from hair import CORE, LINE, comb, guide, hairline, polar, scalp, spline, smooth
from heads import step

STEP = .022  # studs between two samples along a lock
GRAIN = (.26, 1.1)  # studs of hair across and along one repeat of the strand map
DEEP = -.075  # hair runs this far under the largest head's skin, so it meets the smaller ones too


# ------------------------------------------------------------------ volume

class Volume:
    """Height of the hair above the scalp, blended from heights at a few places."""

    def __init__(self, points, line=LINE, soft=.07, kappa=14, wave=.8, seed=0, least=.008, brink=(.06, .22)):
        """soft: over how many studs hair reaches its height behind the hairline, a number or a function of the angle; brink: the
        same for locks, in front and at the neck."""
        p = np.array(points, float)
        a, e = np.radians(p[:, 0]), np.radians(p[:, 1])
        w = np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], 1)
        ph, el = np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij")
        a, e = np.radians(ph), np.radians(el)
        d = np.stack([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)], -1)
        k = np.exp(kappa * (d @ w.T - 1)) + 1e-9
        high = (k * p[:, 2]).sum(-1) / k.sum(-1)
        th = np.linspace(-180, 180, 1441)
        le = hairline(th, line, wave, seed)
        rim = np.c_[np.sin(np.radians(th)) * np.cos(np.radians(le)), np.sin(np.radians(le)), -np.cos(np.radians(th)) * np.cos(np.radians(le))]
        into = cKDTree(rim).query(d.reshape(-1, 3))[0].reshape(ph.shape) * .47
        inside = el > hairline(ph, line, wave, seed)
        x = np.clip(into / (soft(np.abs(ph)) if callable(soft) else soft), 0, 1)
        self.high = high
        self.grid = np.where(inside, least + (high - least) * np.sqrt(np.clip(1 - (1 - x) ** 2, 0, 1)), np.interp(into, [0, .012, .05], [least, DEEP * .6, DEEP * 1.3]))
        self.into = np.where(inside, into, -into)
        # As high as locks may stand at the hairline: from nothing, in a soft curve, whatever their ends do
        x = np.clip(into / np.interp(np.abs(ph), [80, 130], brink), 0, 1)  # slower at the neck, where it tapers
        self.brink = np.where(inside, least * .5 + (high + .10 - least) * np.sqrt(np.clip(1 - (1 - x) ** 2, 0, 1)) * (.35 + .65 * x), self.grid)

    def _read(self, g, phi, el):
        return map_coordinates(g, [phi + 180, el + 90], order=1, mode="nearest")

    def __call__(self, phi, el):
        return self._read(self.grid, phi, el)

    def full(self, phi, el):
        return self._read(self.high, phi, el)

    def edge(self, phi, el):
        return self._read(self.brink, phi, el)


# ------------------------------------------------------------------ locks

TAPER = (.55, .9, 1, .98, .86, .56, .10)

def lock(path, wide, thick, taper=TAPER, tone=1.0, up=None, roll=0.0, rib=.16, root=.8, tip=1.1, seed=0, bed=.35, free=False):
    """One lock. path: points on the head or in space; wide, thick: full size of its section;
    up: which way its back faces (worked out from the head when left out); rib: depth of its ridges;
    bed: how far it is sunk into what it lies on, as a share of its thickness;
    free: it may leave the hairline where the style is trimmed."""
    p = np.asarray(path, float)
    run = np.linalg.norm(np.diff(p, axis=0), axis=1).sum()
    m = max(int(run / STEP) + 1, 6)
    p = spline(p, m)
    u = np.linspace(0, 1, m)
    t = np.gradient(p, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    if up is None:
        d, n = scalp().gap(p)
        away = p * [1, 0, 1] + [0, 0, .12]
        away /= np.maximum(np.linalg.norm(away, axis=1, keepdims=True), 1e-6)
        k = step(np.maximum(d - .18, (5.3 - p[:, 1]) * .8), 0, .14)[:, None]
        n = n * (1 - k) + away * k
    else:
        up = np.asarray(up, float)
        n = np.broadcast_to(up, p.shape).copy() if up.ndim == 1 else np.stack([np.interp(u, np.linspace(0, 1, len(up)), up[:, k]) for k in range(3)], 1)
    n = smooth(n, 4)
    n = n - (n * t).sum(1, keepdims=True) * t
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    side = np.cross(t, n)
    if np.any(roll):
        a = np.radians(np.interp(u, np.linspace(0, 1, np.size(roll) + (np.size(roll) == 1)), np.r_[0, roll] if np.size(roll) == 1 else roll))[:, None]
        n, side = n * np.cos(a) + side * np.sin(a), side * np.cos(a) - n * np.sin(a)
    k = np.interp(u, np.linspace(0, 1, len(taper)), taper)
    size = lambda x: np.interp(u, np.linspace(0, 1, np.size(x)), np.atleast_1d(x))
    a = np.maximum(size(wide) * k / 2, .004)
    b = np.maximum(size(thick) * np.maximum(k, .1) ** .7 / 2, .003)
    p = p + n * (b * (1 - 2 * bed))[:, None]
    rng = np.random.default_rng(int(abs(p[:3].sum()) * 1e5) % 2 ** 31 + seed)
    tone = tone * np.interp(u, [0, .2, .7, 1], [root, .95, 1.0, tip])
    return dict(p=p, t=t, n=n, s=side, a=a, b=b, tone=tone, u=u * run, rib=np.full(m, rib), beat=np.full(m, rng.uniform(1.1, 1.9)), ph=np.full(m, rng.uniform(0, 6.28)), off=np.full(m, rng.uniform(0, 1)), free=np.full(m, bool(free)))


def combed(guides, count, wide, thick, seed=1, vary=.16, tone=1.0, **kw):
    """Locks side by side between guides: hair.comb with lock() for every path."""
    own = {k: kw.pop(k) for k in ("taper", "rib", "root", "tip", "bed", "up", "free") if k in kw}
    roll = kw.pop("roll", 0)
    out = []

    def make(path, rng, a_):
        out.append(lock(path, np.array(wide) * rng.uniform(1 - vary, 1 + vary), np.array(thick) * rng.uniform(1 - vary, 1 + vary), tone=tone * rng.uniform(.93, 1.07), roll=roll * rng.uniform(-1, 1), **own))
        return []
    comb(guides, count, 1, 1, seed, make=make, vary=vary, **kw)
    return out


class Style:
    def __init__(self, volume=None, locks=(), size=.013, knit=.014, fill=.03, low=None, high=None, cut=None, trim=None, apart=(), flow=False):
        """trim: the locks end at the hairline in one clean line, or, where it is a function of phi and the place, that far above the skin they may cross it.
        apart: locks that stand clear of the head, a knot or the way to a tie, which no hat presses.
        flow: one strand map over all of it instead of one for every lock, for long sheets of many locks."""
        self.volume, self.size, self.knit, self.fill, self.cut, self.trim, self.flow = volume, size, knit, fill, cut, trim, flow
        self.locks = list(locks)
        self.apart = Style(None, apart, size, knit, 0) if apart else None
        keys = [k for k in self.locks[0] if k != "free"] if self.locks else []
        L = {k: np.concatenate([l[k] for l in self.locks]) for k in keys} if self.locks else None
        if L:  # locks made elsewhere need not say it
            L["free"] = np.concatenate([l.get("free", np.zeros(len(l["p"]), bool)) for l in self.locks])
        self.L = L
        if L:
            L["id"] = np.concatenate([np.full(len(l["p"]), i) for i, l in enumerate(self.locks)])
            self.tree = cKDTree(L["p"])
        box = [np.array([-.62, 5.05, -.80]), np.array([.62, 6.42, .50])] if volume else [np.full(3, 9.0), np.full(3, -9.0)]
        if L:
            r = np.maximum(L["a"], L["b"])[:, None] + .03
            box = [np.minimum(box[0], (L["p"] - r).min(0)), np.maximum(box[1], (L["p"] + r).max(0))]
        if apart:
            box = [np.minimum(box[0], self.apart.low), np.maximum(box[1], self.apart.high)]
        self.low, self.high = box[0] if low is None else np.array(low), box[1] if high is None else np.array(high)

    def base(self, q):
        """Distance to the volume alone."""
        if self.volume is None:
            return np.full(len(q), 9.0)
        phi, el, _ = polar(q)
        return np.maximum(scalp().near_gap(q)[0] - self.volume(phi, el), 5.06 - q[:, 1])

    def _locks(self, q, K=20):
        L = self.L
        _, j = self.tree.query(q, k=min(K, len(L["p"])), workers=2)
        r = q[:, None] - L["p"][j]
        x, y, z = ((r * L[k][j]).sum(2) for k in "snt")
        a, b = L["a"][j], L["b"][j]
        y = y - b * L["rib"][j] * np.cos(np.pi * L["beat"][j] * x / a + L["ph"][j]) * np.clip(1.2 - np.abs(x / a), 0, 1)
        k, g = np.hypot(x / a, y / b), np.hypot(x / a ** 2, y / b ** 2)
        d = np.where(k < .05, -np.minimum(a, b) * (1 - k), k * (k - 1) / np.maximum(g, 1e-9))
        return np.maximum(d, np.abs(z) - STEP * .75), j, x, z

    def field(self, q, under=None):
        shrink, there = 1.0, q
        if under is not None:
            q, shrink, wall = under.open_up(self, q)
        a = self.base(q)
        L = self.L
        if L:
            b = np.full(len(q), 9.0)
            near = self.tree.query(q, distance_upper_bound=.22, workers=2)[0] < 9
            if near.any():
                d, j, _, _ = self._locks(q[near])
                if self.trim:
                    out = L["free"][j]
                    loose = np.full(len(q), 9.0)
                    loose[near] = np.where(out, d, 9).min(1)
                    d = np.where(out, 9, d)
                b[near] = d.min(1)
            a = self._knit(a, b)
            if self.trim:
                phi, el, _ = polar(q)
                a = np.maximum(a, scalp().near_gap(q)[0] - self.volume.edge(phi, el) - (self.trim(phi, q) if callable(self.trim) else 0))
                if near.any():
                    a = self._knit(a, loose)
        if self.cut is not None:
            a = np.maximum(a, self.cut(q))
        a = a / shrink
        if under is not None:
            a = np.maximum(a, wall)
        return self._knit(a, self.apart.field(there)) if self.apart else a

    def _knit(self, a, b):
        e = np.clip(.5 + .5 * (a - b) / self.knit, 0, 1)
        return a * (1 - e) + b * e - self.knit * e * (1 - e)

    def mesh(self, near, far, under=None, soften=1):
        import trimesh
        v, f = self._solid(under)
        if soften:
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
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        v, f = v[ids], inv.reshape(-1, 3)
        n = mk.normals(v, f)
        out = []
        for many in (near, far):
            a, b = mk.fewer(v, f, many)
            nn, = mk.onto(v, f, a, n)
            nn /= np.maximum(np.linalg.norm(nn, axis=1, keepdims=True), 1e-9)
            out.append(self._dress(a, b, nn, under))
        return out

    def _solid(self, under):
        """Marching cubes over the field. A coarse look first tells where the surface is, and only
        that neighbourhood is worked out finely. Of a head of hair the biggest piece is kept, so no
        speck floats beside it."""
        import trimesh
        from skimage import measure
        size, C = self.size, 4
        n = np.ceil((self.high - self.low + size * 6) / (size * C)).astype(int) + 1
        low = self.low - size * 3
        at = lambda shape, step_: np.stack(np.meshgrid(*[np.arange(k) * step_ + o for k, o in zip(shape, low)], indexing="ij"), -1).reshape(-1, 3)
        many = lambda q: np.concatenate([self.field(q[k:k + 150000], under) for k in range(0, len(q), 150000)]) if len(q) else np.zeros(0)
        rough = many(at(n, size * C)).reshape(n)
        near = np.abs(rough) < size * C * 1.9
        for ax in range(3):  # a sign that changes between neighbours is a surface too
            d = np.diff(np.sign(rough), axis=ax) != 0
            pad = [(0, 0)] * 3
            pad[ax] = (0, 1)
            near |= np.pad(d, pad)
            pad[ax] = (1, 0)
            near |= np.pad(d, pad)
        fine = (n - 1) * C + 1
        idx = np.stack(np.meshgrid(*[np.arange(k) for k in fine], indexing="ij"), -1)
        close = near[tuple(((idx + C // 2) // C).reshape(-1, 3).T)]
        d = map_coordinates(rough, (idx.reshape(-1, 3) / C).T, order=1)
        d[close] = many(low + idx.reshape(-1, 3)[close] * size)
        d = d.reshape(fine)
        if self.fill:  # pits and slits narrower than this are closed, as combing would
            r = max(int(round(self.fill / size)), 1)
            ball = np.sum(np.stack(np.meshgrid(*[np.arange(-r, r + 1)] * 3)) ** 2, 0) <= r * r + 1
            d = maximum_filter(minimum_filter(d, footprint=ball), footprint=ball)
            if self.cut is not None:  # but a parting stays open
                q = low + idx.reshape(-1, 3)[close] * size
                d.reshape(-1)[close] = np.maximum(d.reshape(-1)[close], self.cut(q if under is None else under.open_up(self, q)[0]))
        for ax in range(3):  # closed at the edge of the box
            i = [slice(None)] * 3
            for i[ax] in (0, -1):
                d[tuple(i)] = np.maximum(d[tuple(i)], size)
        v, f, _, _ = measure.marching_cubes(d, 0, spacing=(size,) * 3)
        v = v + low
        if np.einsum("ij,ij->i", v[f[:, 0]], np.cross(v[f[:, 1]], v[f[:, 2]])).sum() < 0:
            f = f[:, ::-1]
        if self.volume is not None:
            m = max(trimesh.Trimesh(v, f, process=False).split(only_watertight=False), key=lambda m: len(m.vertices))
            v, f = np.array(m.vertices), np.array(m.faces)
        return v, f

    def _dress(self, v, f, n, under):
        """Shades, and texture coordinates that run along the locks. Points on a border between two
        locks are doubled, with the same normal, so the strands of each keep their own direction."""
        sky = mk.shade(v, n, [(v, f), (scalp().v, scalp().f)], rays=26, reach=.42, deep=.34, lift=.008)
        if not self.L:
            return v, f, n, sky, None
        at = v if under is None else under.open_up(self, v)[0]
        mid = at[f].mean(1)
        d, j, _, _ = self._locks(mid, 16)
        own, way = self.L["id"][j[np.arange(len(j)), d.argmin(1)]], self.L["t"][j[np.arange(len(j)), d.argmin(1)]]
        if self.apart:
            clear = v[f].mean(1)
            e, j, _, _ = self.apart._locks(clear, 16)
            own = np.where(e.min(1) < d.min(1), self.apart.L["id"][j[np.arange(len(j)), e.argmin(1)]] + len(self.locks), own)
        # A triangle on its own among others follows them
        e = np.sort(np.r_[f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]], 1)
        key = e[:, 0] * len(v) + e[:, 1]
        o = np.argsort(key, kind="stable")
        same = key[o][:-1] == key[o][1:]
        pair = np.stack([o[:-1][same] % len(f), o[1:][same] % len(f)], 1)
        nb = np.full((len(f), 3), -1)
        fill = np.zeros(len(f), int)
        for a, b in np.r_[pair, pair[:, ::-1]]:
            if fill[a] < 3:
                nb[a, fill[a]] = b
                fill[a] += 1
        for _ in range(2):
            x = np.where(nb >= 0, own[nb], -1)
            two = np.where((x[:, 0] == x[:, 1]) | (x[:, 0] == x[:, 2]), x[:, 0], np.where(x[:, 1] == x[:, 2], x[:, 1], -1))
            own = np.where((two >= 0) & (two != own) & ~(x == own[:, None]).any(1), two, own)
        corner = np.stack([f.ravel(), np.repeat(own, 3)], 1)
        ids, inv = np.unique(corner, axis=0, return_inverse=True)
        inv = inv.ravel()
        q, w = at[ids[:, 0]], ids[:, 1]
        q[w >= len(self.locks)] = v[ids[w >= len(self.locks), 0]]
        every = self.locks + (self.apart.locks if self.apart else [])
        uv, tone = np.zeros((len(ids), 2)), np.ones(len(ids))
        for i in np.unique(w):
            k = np.flatnonzero(w == i)
            l = every[i]
            r = q[k][:, None] - l["p"][None]
            best = (r ** 2).sum(2).argmin(1)
            r = r[np.arange(len(k)), best]
            x, z = (r * l["s"][best]).sum(1), (r * l["t"][best]).sum(1)
            uv[k] = np.c_[x / GRAIN[0] + l["off"][0], (l["u"][best] + z) / GRAIN[1] + l["off"][0] * 7 % 1]
            tone[k] = l["tone"][best]
        # The strands change at a border between two locks, the shade does not: it would show every triangle
        tone = np.bincount(ids[:, 0], tone, len(v)) / np.maximum(np.bincount(ids[:, 0], minlength=len(v)), 1)
        if self.flow:
            uv, point, g = strands(v, f, way, self.flow)
            ids, inv = point[:, None], g.ravel()
        # Roots darker, tips lighter, and darkest where one lock lies against the next
        d, j, _, _ = self._locks(at, 16)
        i = self.L["id"][j]
        first = d.min(1)
        near = np.where(i == i[np.arange(len(i)), d.argmin(1)][:, None], 9, d).min(1) - first
        deep = np.exp(-np.maximum(near, 0) / .010)
        e = np.r_[f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]
        deep = deep * .6 + .4 * np.bincount(e[:, 0], deep[e[:, 1]], len(v)) / np.maximum(np.bincount(e[:, 0], minlength=len(v)), 1)
        tone = (tone ** 1.25 * (1 - .24 * deep))[ids[:, 0]] * 1.15  # as light on the whole as before
        shade = tone * sky[ids[:, 0]]
        return v[ids[:, 0]], inv.reshape(-1, 3), n[ids[:, 0]], (shade ** 4 + .50 ** 4) ** .25, uv  # never so dark that it reads as a hole


def strands(v, f, way, cut=None, turn=.35, firm=1.5):
    """Texture coordinates for hair that is one solid of many locks: one map over all of it, drawn so that its strands follow
    the way of the hair on every face. Laid lock by lock the strands break off at each border, as in carved wood.
    way: the direction on each face. turn: where it turns more sharply from one face to the next (as a cosine), at a parting or
    round the tips, the map is cut, and between two places where cut(one, other) says so: hair that falls to all sides from
    one parting goes full circle round it, which no map can without an end somewhere. For the same reason what faces the head has a map
    of its own. firm: strands rather stand closer or wider than leave the way.
    Answers the coordinates, the point each one belongs to, and the faces."""
    from scipy.sparse import coo_matrix, identity
    from scipy.sparse.csgraph import connected_components
    from scipy.sparse.linalg import spsolve
    F, unit = len(f), lambda x: x / np.maximum(np.linalg.norm(x, axis=1, keepdims=True), 1e-9)
    n = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    area, n = np.linalg.norm(n, axis=1) / 2, unit(n)
    flat = lambda t: unit(t - n * (t * n).sum(1, keepdims=True))
    t = flat(way)
    # Faces side by side, and the frame of the edge between them, in which a direction goes over from one to the other
    face, a, b = np.tile(np.arange(F), 3), np.r_[f[:, 0], f[:, 1], f[:, 2]], np.r_[f[:, 1], f[:, 2], f[:, 0]]
    key = np.minimum(a, b) * len(v) + np.maximum(a, b)
    o = np.argsort(key, kind="stable")
    k = np.flatnonzero(key[o][:-1] == key[o][1:])
    x, y = o[k], o[k + 1]
    A, B, along = face[x], face[y], unit(v[b[x]] - v[a[x]])
    sideA, sideB = np.cross(n[A], along), np.cross(n[B], along)
    over = lambda t, i, side, other: along * (t[i] * along).sum(1, keepdims=True) + other * (t[i] * side).sum(1, keepdims=True)
    for _ in range(12):
        ab, ba = over(t, A, sideA, sideB), over(t, B, sideB, sideA)
        like = np.maximum((ab * t[B]).sum(1), 0)[:, None] ** 2
        s = t * 1.0
        np.add.at(s, B, ab * like), np.add.at(s, A, ba * like)
        t = flat(s)
    mid = v[f].mean(1)
    free = ~cut(mid[A], mid[B]) if callable(cut) else np.ones(len(A), bool)
    m = n * 1.0
    for _ in range(4):  # in the large, so that the line between the two sides runs smoothly
        s = m * 1.0
        np.add.at(s, B, m[A]), np.add.at(s, A, m[B])
        m = unit(s)
    inner = (m * unit(mid - np.c_[mid[:, 0] * 0, np.minimum(mid[:, 1], CORE[1]), mid[:, 0] * 0 + CORE[2] + .1])).sum(1) < -.4
    for _ in range(2):  # no patches of a few faces
        same = inner[A] == inner[B]
        part = connected_components(coo_matrix((np.ones(same.sum()), (A[same], B[same])), (F, F)), directed=False)[1]
        inner = inner ^ (np.bincount(part)[part] < 40)
    free &= inner[A] == inner[B]
    kept = free & ((over(t, A, sideA, sideB) * t[B]).sum(1) > turn)
    for _ in range(4):  # nor a scrap of the picture on a few faces by themselves: they go the way of those they lie by
        part = connected_components(coo_matrix((np.ones(kept.sum()), (A[kept], B[kept])), (F, F)), directed=False)[1]
        few = np.bincount(part)[part] < 12
        for i, j, its, his in ((A, B, sideA, sideB), (B, A, sideB, sideA)):
            k = np.flatnonzero(free & few[i] & ~few[j])
            t[i[k]] = over(t, j, his, its)[k]
        kept = free & ((over(t, A, sideA, sideB) * t[B]).sum(1) > turn)
    corner = lambda i, p: i + F * (f[i] == p[:, None]).argmax(1)
    i, j = np.r_[corner(A, a[x]), corner(A, b[x])][np.r_[kept, kept]], np.r_[corner(B, a[x]), corner(B, b[x])][np.r_[kept, kept]]
    N, at = connected_components(coo_matrix((np.ones(len(i)), (i, j)), (3 * F, 3 * F)), directed=False)
    g = at.reshape(3, F).T
    # On each face the slope of a coordinate along two directions, by its three corners
    p, q = v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]
    pp, pq, qq = (p * p).sum(1), (p * q).sum(1), (q * q).sum(1)
    det = np.maximum(pp * qq - pq ** 2, 1e-12)

    def slope(d):
        dp, dq = (d * p).sum(1), (d * q).sum(1)
        x, y = (qq * dp - pq * dq) / det, (pp * dq - pq * dp) / det
        return coo_matrix((np.r_[-x - y, x, y], (np.tile(np.arange(F), 3), np.r_[g[:, 0], g[:, 1], g[:, 2]])), (F, N)).tocsr()
    w = np.sqrt(np.maximum(area, 1e-8) * (pp * qq > 0))
    D, C = slope(t), slope(np.cross(n, t))
    uv = np.zeros((N, 2))
    for c, (one, none) in enumerate(((C, D), (D, C))):
        M, H = one.multiply(w[:, None]).tocsr(), none.multiply(firm * w[:, None] if c == 0 else w[:, None]).tocsr()
        uv[:, c] = spsolve((M.T @ M + H.T @ H + identity(N) * 1e-9).tocsc(), M.T @ w) / GRAIN[c]
    sheet = connected_components(coo_matrix((np.ones(2 * F), (np.r_[g[:, 0], g[:, 1]], np.r_[g[:, 1], g[:, 2]])), (N, N)), directed=False)[1]
    uv += np.random.default_rng(3).uniform(0, 1, (sheet.max() + 1, 2))[sheet]
    point = np.zeros(N, int)
    point[g.ravel()] = f.ravel()
    return uv, point, g


# ------------------------------------------------------------------ single hairs at an edge

def meets(v, f, at=.004, least=.5):
    """The lines where a mesh of hair goes into the skin, each as (points, way into the hair, closed), longest first."""
    ids, inv = np.unique(np.round(v, 4), axis=0, return_inverse=True)
    f = inv.reshape(-1)[f]
    f = f[(f[:, 0] != f[:, 1]) & (f[:, 1] != f[:, 2]) & (f[:, 2] != f[:, 0])]
    g = scalp().near_gap(ids)[0] - at
    links, spots, into = {}, {}, {}
    high = g[f] > 0
    for t in f[high.any(1) & ~high.all(1)]:
        cut = [tuple(sorted((t[i], t[(i + 1) % 3]))) for i in range(3) if (g[t[i]] > 0) != (g[t[(i + 1) % 3]] > 0)]
        a, b, c = ids[t]
        e1, e2 = b - a, c - a
        m = np.array([[e1 @ e1, e1 @ e2], [e1 @ e2, e2 @ e2]])
        x = np.linalg.solve(m + np.eye(2) * 1e-12, [g[t[1]] - g[t[0]], g[t[2]] - g[t[0]]])
        for k in cut:
            spots[k] = ids[k[0]] + (ids[k[1]] - ids[k[0]]) * (g[k[0]] / (g[k[0]] - g[k[1]]))
            into[k] = into.get(k, 0) + e1 * x[0] + e2 * x[1]
        for p, q in (cut, cut[::-1]):
            links.setdefault(p, []).append(q)
    out, left = [], set(links)
    while left:
        start = next((k for k in left if len(links[k]) == 1), None) or next(iter(left))
        row = [start]
        left.discard(start)
        while True:
            on = next((k for k in links[row[-1]] if k in left), None)
            if on is None:
                break
            row.append(on)
            left.discard(on)
        closed = len(row) > 3 and row[0] in links[row[-1]]
        p, w = np.array([spots[k] for k in row]), np.array([into[k] for k in row])
        if np.linalg.norm(np.diff(p, axis=0), axis=1).sum() > least:
            out.append((p, w, closed))
    return sorted(out, key=lambda x: -len(x[0]))


OUTER = ((0, .055), (40, .055), (60, .060), (72, .055), (80, .030), (104, .030), (116, .060), (180, .100))  # how far hairs run out over the skin, by angle


def wisps(style, near, under=None, outer=OUTER, inner=.050, seed=1, budget=600, lines=None, lean=1.1, where=None, at=.004, fade=False):
    """Single hairs along the edge of a style, for the map "wisps": strips that start on the hair, lie down on the
    skin and run out there, in the direction the locks have at that place. Near level only.
    style: gives the locks; near: its mesh, as mesh() answers it; outer: how far they reach by angle round the head, inner:
    how far back in the hair they begin; lines: edges of its own instead of the hairline, as meets() answers them;
    lean: how much they may slant; where(points): nought where there should be none; at: how high over the skin the edge is
    looked for: hair that rises in a roll has its edge a little further out than it touches the head; fade: where a strip
    stops on its way it runs out to nothing, or its end stands there as an upright line."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    rng, S = np.random.default_rng(seed), scalp()
    v, f, _, tone = near[:4]
    tree = BVHTree.FromPolygons(v.tolist(), f.tolist())
    shade, tone = cKDTree(v), np.asarray(tone, float).reshape(len(v), -1)[:, 0]
    unit = lambda x: x / np.maximum(np.linalg.norm(x, axis=1, keepdims=True), 1e-9)

    def onto(p, n, up):  # up onto whatever is there, hair or skin
        out, way, hair = [], [], []
        for q, m in zip(p, n):
            hit = tree.ray_cast(Vector(q + m * .3), Vector(-m), .33)
            out.append(np.array(hit[0]) if hit[0] is not None else q)
            way.append(np.array(hit[1]) if hit[0] is not None else m)
            hair.append(hit[0] is not None)
        way = np.array(way)
        return np.array(out) + unit(n + way * .5) * up, unit(n * 1.2 + way), np.array(hair)
    every = lines if lines is not None else meets(v, f, at)
    total = sum(np.linalg.norm(np.diff(p, axis=0), axis=1).sum() for p, _, _ in every)
    V, F, N, T, U, o = [], [], [], [], [], 0
    for sheet, (rows, share, first, last) in enumerate((((-1, -.5, 0, 1), .62, .01, .49), ((-.45, 0, 1), .38, .51, .99))):
        gap = max(total / (budget * share / (2 * len(rows) - 2)), .03)
        for p, w, closed in every:
            # Evenly spaced and without the corners of the mesh
            run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(np.r_[p, p[:1]] if closed else p, axis=0), axis=1))]
            fine = np.arange(0, run[-1], .008)
            mode = "wrap" if closed else "nearest"
            even = lambda a, s: gaussian_filter1d(np.stack([np.interp(fine, run, np.r_[x, x[:1]] if closed else x) for x in a.T], 1), s, axis=0, mode=mode)
            line, into = even(p, 2.5), even(unit(w), 4)
            many = max(int(run[-1] / gap), 3)
            j = np.round(np.linspace(0, len(fine) - 1, many + 1)).astype(int) if not closed else np.round(np.arange(many + 1) / many * len(fine)).astype(int) % len(fine)
            along = unit(np.roll(line, -3, 0) - np.roll(line, 3, 0))[j]
            e, into = line[j], into[j]
            n = S.gap(e)[1]
            into = unit(into - n * (into * n).sum(1, keepdims=True))
            # The way the hair lies there, turned to point out of it
            at = e if under is None else under.open_up(style, e)[0]
            d, k = style.tree.query(at, k=8)
            t = (style.L["t"][k] / (d[..., None] + .01)).sum(1)
            t = unit(t - n * (t * n).sum(1, keepdims=True))
            t = np.where((t * into).sum(1, keepdims=True) > 0, -t, t)
            across = np.clip((t * along).sum(1) / np.maximum(-(t * into).sum(1), .15), -lean, lean)
            across = gaussian_filter1d(across, 1.2, mode=mode) + (rng.uniform(-.15, .15) if sheet else 0)
            way = unit(-into + along * across[:, None])
            phi = np.abs(np.degrees(np.arctan2(e[:, 0], -(e[:, 2] + .19))))
            far = np.interp(phi, *np.array(outer, float).T) * (1.55 if sheet else 1) * rng.uniform(.85, 1.15, len(e))
            if closed:
                far[-1] = far[0]
            back = inner * (1 + .3 * sheet)
            q, m, z = [], [], []
            for r in rows:
                x = e + way * (far if r > 0 else back)[..., None] * r if r > 0 else e + way * back * r
                g, nn = S.gap(x)
                x = x - nn * g[:, None]
                if r <= 0:
                    x, nn, _ = onto(x, nn, .005 + .003 * sheet)
                    q.append(x), m.append(nn), z.append(np.full(len(x), .5 if r == 0 else 0))
                else:
                    lies = onto(x, nn, 0)[2]
                    q.append(x + nn * (.006 + .003 * sheet)), m.append(nn), z.append(np.ones(len(x)))
            q, m, z = np.stack(q, 1), np.stack(m, 1), np.stack(z, 1)
            ok = np.ones(len(e)) if where is None else np.asarray(where(e), float)
            ok = (ok > .5) & ~lies  # where hair lies beyond the line, too, it is no edge
            if under is not None:
                ok &= under.rim(q[:, -2]) < .02
            c = gaussian_filter1d(tone[shade.query(q[:, 0])[1]], 2, mode=mode)  # as light as the hair they come out of
            length = np.r_[0, np.cumsum(np.linalg.norm(np.diff(e, axis=0), axis=1))]
            turns = max(round(length[-1] / .5), 1) if closed else length[-1] / .5
            u = length / length[-1] * turns + sheet * .37
            down = np.array([(r + 1) * back if r <= 0 else back + np.mean(far) for r in rows])
            down = (down - down[0]) / (down[-1] - down[0])
            R = len(rows)
            V.append(q.reshape(-1, 3)), N.append(m.reshape(-1, 3))
            T.append(np.c_[np.repeat(c, R), z.reshape(-1), z.reshape(-1) * 0])
            deep = np.tile(first + (last - first) * down, (len(e), 1))
            if fade:  # the map is empty at its end
                near_ = np.roll(ok, 1) & np.roll(ok, -1) if closed else np.r_[True, ok[:-1]] & np.r_[ok[1:], True]
                deep[~(ok & near_)] = last
            U.append(np.c_[np.repeat(u, R), deep.reshape(-1)])
            for i in range(len(e) - 1):
                if ok[i] and ok[i + 1]:
                    for r in range(R - 1):
                        a, b = o + i * R + r, o + (i + 1) * R + r
                        F += [(a, b, a + 1), (b, b + 1, a + 1)]
            o += len(e) * R
    if not F:
        return None
    v, f, n = np.concatenate(V), np.array(F), np.concatenate(N)
    g = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    f = np.where(((g * n[f].sum(1)).sum(1) < 0)[:, None], f[:, ::-1], f)
    ids, inv = np.unique(f.ravel(), return_inverse=True)
    return v[ids], inv.reshape(-1, 3), n[ids], np.concatenate(T)[ids], np.concatenate(U)[ids]


# ------------------------------------------------------------------ under a hat

class Fit:
    """What something on the head does to the hair. rim(p): height above its lower edge, negative
    below. room: how thick hair may be right under it, a number or a function of p. Hair under it is pressed flat and keeps its
    locks; below the edge it springs back over `spring` studs. Hair more than `keep` above the edge is
    left out, except where bare(p) says one can look in. soft: how hard the bend is where it has its
    full height again; 2 makes one long slope of it."""

    def __init__(self, rim=h.above_hat, room=.02, spring=1.1, wall=None, keep=.09, bare=None, soft=9):
        self.rim, self.room, self.spring, self.wall, self.keep, self.bare, self.soft = rim, room, spring, wall, keep, bare, soft

    def limit(self, p):
        a = self.rim(p)
        return (self.room(p) if callable(self.room) else self.room) + self.spring * np.maximum(-.015 - a, 0) ** 1.15

    def open_up(self, style, q):
        d, n = scalp().near_gap(q)
        phi, el, _ = polar(q)
        tall = np.maximum(style.volume.full(phi, el), 0) + .03 if style.volume is not None else np.full(len(q), .03)
        r = (1 + np.minimum(tall / np.maximum(self.limit(q), .004), 60) ** self.soft) ** (1 / self.soft)
        r = np.where(self.rim(q) < -.45, 1, r)
        d = np.maximum(d, 0)
        lift = d * (r - 1)
        if getattr(style.volume, "floor", 0):  # what lies underneath keeps its share, or the skin shows through it
            v = np.maximum(style.volume(phi, el), 1e-4)
            b = np.maximum(np.minimum(style.volume.floor * tall / r, v), v / r)
            lift = np.where(d < b, d * v / b, v + (d - b) * (tall - v) / np.maximum(tall / r - b, 1e-4)) - d
        wall = np.full(len(q), -9.0) if self.wall is None else self.wall(q)
        return q + n * np.minimum(lift, .4)[:, None], np.maximum(r * .7, 1), wall

    def sink(self, v):
        """From afar a hat has few faces, and they cut its corners: what it covers goes down to the scalp."""
        d, n = scalp().near_gap(v)
        down = np.maximum(d - .004, 0) * .9 * np.clip((self.rim(v) + .03) / .03, 0, 1)
        if self.bare:  # a little where one can look in
            down = np.where(self.bare(v), np.minimum(down, .012), down)
        return v - n * down[:, None]

    def hides(self, p):
        gone = self.rim(p) > self.keep
        return gone & ~self.bare(p) if self.bare else gone
