"""Houses of the two villages and the farms between them.

A `Build` collects flat faces by look (timber, limewash, stone, glass...). The carpentry below
puts walls, windows, roofs and balconies into it, and each house at the end of the file is a
short plan that says which of them go where. `python houses.py Name ...` packs those named,
all without a name; `python houses.py show Name out.png` draws one.

Every house stands with its gable to the front (-Z) and y = 0 at its door. Walls go on down
below that, so it can be set into a slope.
"""
import sys
from contextlib import contextmanager
import bpy  # brings mathutils with it
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
import pack as pk

DEEP = -15  # how far walls reach below the door


def rgb(c):
    return np.array([int(c[k:k + 2], 16) for k in (0, 2, 4)], float) / 255 if isinstance(c, str) else np.asarray(c, float) * np.ones(3)


def mix(a, b, t):
    return rgb(a) * (1 - t) + rgb(b) * t


# How each look is drawn. Timber and paint take their colour from the server's stand-in part of
# that name, so one house can stand in several colours: their tones are shares of that colour.
# All others carry their colours in the points.
LOOKS = {
    "timber": dict(mat="Wood", role="Timber"),
    "paint": dict(mat="Wood", role="Accent"),
    "wood": dict(mat="Wood"),
    "bloom": dict(mat="Wood"),
    "petal": dict(mat="Wood", role="Petal"),  # geraniums below, fir twigs where winter is
    "lime": dict(mat="Plaster"),
    "stone": dict(mat="Cobblestone"),
    "slate": dict(mat="Slate"),
    "shingle": dict(mat="Wood"),
    "sheet": dict(mat="Slate"),
    "tin": dict(mat="Slate"),  # small ironwork rides along with the stone: one thing less to draw
    "glass": dict(mat="Glass"),
    "clear": dict(mat="Glass", alpha=.72),
    "glow": dict(mat="Neon"),  # dim: a lit room seen by day, not a lamp
    "cloth": dict(mat="Fabric"),
    "goods": dict(mat="SmoothPlastic"),
    "snow": dict(mat="Snow", only="snow"),
}
LIME, STONE, SLATE, ZINC, IRON = "DAD4C6", "8B8982", "7E807C", "959A9D", "3C3E40"
SNOW, ICE = "EEF2F6", "BFD3DE"
SPLASH, MOSS, LICHEN, SILVER = "6E675A", "5E6644", "8B8672", "8A7F73"


def grain(p, size, seed=0):
    """Smooth noise at points, about -1 to 1."""
    q = np.asarray(p, float) / size + seed * 17.31
    i = np.floor(q).astype(np.int64)
    f = q - i
    f = f * f * (3 - 2 * f)
    out = 0
    for a in (0, 1):
        for b in (0, 1):
            for c in (0, 1):
                k = i + [a, b, c]
                h = np.sin(k[..., 0] * 127.1 + k[..., 1] * 311.7 + k[..., 2] * 74.7) * 43758.5453
                w = np.prod(np.where(np.array([a, b, c]) == 1, f, 1 - f), axis=-1)
                out = out + w * ((h - np.floor(h)) * 2 - 1)
    return out


def turned(turn=0.0, lean=0.0, roll=0.0):
    a, b, c = np.radians([turn, lean, roll])
    y = np.array([[np.cos(a), 0, np.sin(a)], [0, 1, 0], [-np.sin(a), 0, np.cos(a)]])
    x = np.array([[1, 0, 0], [0, np.cos(b), -np.sin(b)], [0, np.sin(b), np.cos(b)]])
    z = np.array([[np.cos(c), -np.sin(c), 0], [np.sin(c), np.cos(c), 0], [0, 0, 1]])
    return y @ x @ z


class Build:
    def __init__(self, lod=0, seed=0, timber="6B4C38", paint="5B6B58"):
        self.lod, self.rng = lod, np.random.default_rng(seed)
        self.base = {"timber": timber, "paint": paint, "glow": "7A5C3A", "petal": "9E3B3E"}
        self.got = {}
        self.slight = False  # set while adding things too small to dim the wall behind them
        self.frames = [(np.eye(3), np.zeros(3))]

    @contextmanager
    def at(self, x=0.0, y=0.0, z=0.0, turn=0.0, lean=0.0, roll=0.0):
        r, t = self.frames[-1]
        self.frames.append((r @ turned(turn, lean, roll), r @ np.array([x, y, z], float) + t))
        yield self
        self.frames.pop()

    @contextmanager
    def small(self):
        was, self.slight = self.slight, True
        yield
        self.slight = was

    def off(self, k):
        """A number within k of 0."""
        return self.rng.uniform(-k, k)

    def add(self, look, v, f, tone, n=None):
        r, t = self.frames[-1]
        v, f = np.asarray(v, float), np.asarray(f, int)
        tone = np.asarray(rgb(tone) if isinstance(tone, str) else tone, float)
        if tone.ndim == 0:
            tone = np.full((len(v), 3), float(tone))
        elif tone.ndim == 1 and len(tone) == 3:
            tone = np.repeat(tone[None], len(v), 0)
        elif tone.ndim == 1:
            tone = np.repeat(tone[:, None], 3, 1) if len(tone) == len(v) else np.repeat(tone[None], len(v), 0)
        if n is None:
            n = pk.mk.normals(v, f)
        self.got.setdefault(look, []).append((v @ r.T + t, f, np.asarray(n) @ r.T, tone, self.slight))

    def face(self, look, pts, tone, out=None):
        """One flat face of any number of corners, bulging nowhere, turned to look toward `out`."""
        pts = np.asarray(pts, float)
        f = np.array([[0, k, k + 1] for k in range(1, len(pts) - 1)])
        n = np.cross(pts[1:-1] - pts[0], pts[2:] - pts[0]).sum(0)
        if out is not None and n @ np.asarray(out, float) < 0:
            f, n = f[:, ::-1], -n
        n = n / max(np.linalg.norm(n), 1e-9)
        self.add(look, pts, f, tone, np.repeat(n[None], len(pts), 0))

    def box(self, look, lo, hi, tone, skip="", long=0):
        """Faces named in `skip` are left out: x y z for the low side, X Y Z for the high one.
        long: cut faces longer than this along x and z, so shade can change on the way."""
        lo, hi = np.minimum(lo, hi), np.maximum(lo, hi)
        cut = lambda a, b: np.linspace(a, b, max(int(np.ceil((b - a) / long)), 1) + 1) if long else np.array([a, b])
        xs, ys, zs = cut(lo[0], hi[0]), np.array([lo[1], hi[1]]), cut(lo[2], hi[2])
        for axis, (us, vs) in enumerate(((ys, zs), (xs, zs), (xs, ys))):
            for k, letter in enumerate(("xyz"[axis], "XYZ"[axis])):
                if letter in skip:
                    continue
                out = np.zeros(3)
                out[axis] = 1 if k else -1
                u, v = np.meshgrid(us, vs, indexing="ij")
                at = np.full(u.shape, (hi if k else lo)[axis])
                p = np.stack({0: (at, u, v), 1: (u, at, v), 2: (u, v, at)}[axis], -1).reshape(-1, 3)
                w = len(vs)
                f = [t for i in range(len(us) - 1) for j in range(w - 1) for t in ((i * w + j, i * w + j + 1, (i + 1) * w + j + 1), (i * w + j, (i + 1) * w + j + 1, (i + 1) * w + j))]
                f = np.array(f)
                e = p[f[0]]
                if np.cross(e[1] - e[0], e[2] - e[0]) @ out < 0:
                    f = f[:, ::-1]
                self.add(look, p, f, tone, np.repeat(out[None], len(p), 0))

    def beam(self, look, a, b, w, h, tone, up=(0, 1, 0), skip="", long=0):
        """A squared timber from a to b, w wide and h high. Its ends are z and Z."""
        a, b = np.asarray(a, float), np.asarray(b, float)
        z = b - a
        size = np.linalg.norm(z)
        z = z / size
        x = np.cross(np.asarray(up, float), z)
        x = x / np.linalg.norm(x)
        r = np.stack([x, np.cross(z, x), z], 1)
        fr, ft = self.frames[-1]
        self.frames.append((fr @ r, fr @ a + ft))
        self.box(look, (-w / 2, -h / 2, 0), (w / 2, h / 2, size), tone, skip, long)
        self.frames.pop()

    def rod(self, look, a, b, r, n, tone, r2=None, caps=True):
        a, b = np.asarray(a, float), np.asarray(b, float)
        z = (b - a) / np.linalg.norm(b - a)
        x = np.cross(z, (0, 1, 0) if abs(z[1]) < .9 else (1, 0, 0))
        x = x / np.linalg.norm(x)
        y = np.cross(z, x)
        w = np.arange(n) / n * 2 * np.pi
        ring = np.cos(w)[:, None] * x + np.sin(w)[:, None] * y
        r2 = r if r2 is None else r2
        v = np.r_[a + ring * r, b + ring * r2]
        f = [t for k in range(n) for t in ((k, (k + 1) % n, n + (k + 1) % n), (k, n + (k + 1) % n, n + k))]
        self.add(look, v, f, tone, np.r_[ring, ring])
        if caps:
            self.face(look, a + ring * r, tone, -z)
            if r2 > 0:
                self.face(look, b + ring * r2, tone, z)

    def tube(self, look, path, r, n, tone):
        for a, b in zip(path[:-1], path[1:]):
            self.rod(look, a, b, r, n, tone, caps=False)

    def lathe(self, look, profile, n, tone, soft=True, turn=0.0):
        """profile: (radius, height) from the foot up."""
        w = np.arange(n) / n * 2 * np.pi + np.radians(turn)
        dirs = np.c_[np.cos(w), 0 * w, np.sin(w)]
        for (r0, y0), (r1, y1) in zip(profile[:-1], profile[1:]):
            slant = np.array([y1 - y0, r0 - r1])
            slant = slant / max(np.linalg.norm(slant), 1e-9)
            if soft:
                v = np.r_[dirs * r0 + [0, y0, 0], dirs * r1 + [0, y1, 0]]
                m = dirs * slant[0] + [0, slant[1], 0]
                f = [t for k in range(n) for t in ((k, n + k, n + (k + 1) % n), (k, n + (k + 1) % n, (k + 1) % n)) if r1 > 1e-6 or t[1] == n + (k + 1) % n]
                self.add(look, v, f, tone, np.r_[m, m])
            else:
                for k in range(n):
                    a, b = dirs[k], dirs[(k + 1) % n]
                    pts = [a * r0 + [0, y0, 0], a * r1 + [0, y1, 0], b * r1 + [0, y1, 0], b * r0 + [0, y0, 0]]
                    if r1 < 1e-6:
                        pts = [pts[0], pts[1], pts[3]]
                    elif r0 < 1e-6:
                        pts = pts[:3]
                    self.face(look, pts, tone, a + b + [0, slant[1] * 2, 0])

    def cutout(self, look, outline, z0, z1, tone, back=True):
        """A board sawn to an outline in x and y, from z0 (front) to z1."""
        p = np.asarray(outline, float)
        area = np.sum(p[:, 0] * np.roll(p[:, 1], -1) - np.roll(p[:, 0], -1) * p[:, 1])
        if area < 0:
            p = p[::-1]
        f = np.array(ears(p))
        m = len(p)
        self.add(look, np.c_[p, np.full(m, z0)], f[:, ::-1], tone, np.tile([0, 0, -1.0], (m, 1)))
        if back:
            self.add(look, np.c_[p, np.full(m, z1)], f, tone, np.tile([0, 0, 1.0], (m, 1)))
        for k in range(m):
            a, b = p[k], p[(k + 1) % m]
            out = (b[1] - a[1], a[0] - b[0], 0)
            self.face(look, [(*a, z0), (*a, z1), (*b, z1), (*b, z0)], tone, out)

    # ---------------------------------------------------------------- finishing

    def pieces(self, dirt=1.0, moss=0.0, sun=0.0, rays=20, reach=7.0):
        """Shades everything by how much sky it sees and by the weather, one piece for each look."""
        solid = [g for look, list_ in self.got.items() if look != "snow" for g in list_ if not g[4]]
        tree = lambda gs: BVHTree.FromPolygons([Vector(p) for g in gs for p in g[0]] + [Vector(p) for p in ((-90, 0, -90), (90, 0, -90), (90, 0, 90), (-90, 0, 90))], ground(gs))
        bare = tree(solid)
        snow = tree([g for g in self.got["snow"]] + solid) if "snow" in self.got else None
        z = (np.arange(rays) + .5) / rays
        a = np.arange(rays) * 2.39996
        ball = np.c_[np.sqrt(1 - z * z) * np.cos(a), z, np.sqrt(1 - z * z) * np.sin(a)]
        out = []
        for look, list_ in self.got.items():
            v, n = np.concatenate([g[0] for g in list_]), np.concatenate([g[2] for g in list_])
            tone, f, base = np.concatenate([g[3] for g in list_]), [], 0
            for g in list_:
                f.append(g[1] + base)
                base += len(g[0])
            f = np.concatenate(f)
            open_ = np.ones(len(v))
            if rays and look != "glow":
                t = snow if look == "snow" else bare
                seen = {}
                for k in range(len(v)):
                    key = (*np.round(v[k], 2), *np.round(n[k], 1))
                    if key not in seen:
                        lift = Vector(v[k] + n[k] * .06)
                        hid = 0
                        for r in ball:
                            d = r if r @ n[k] > 0 else r - 2 * (r @ n[k]) * n[k]
                            hit = t.ray_cast(lift, Vector(d), reach)[3]
                            if hit is not None:
                                hid += (1 - hit / reach) * (d @ n[k])
                        seen[key] = max(1 - 1.7 * hid / rays, 0)
                    open_[k] = seen[key]
            shade = .56 + .44 * open_ if look != "snow" else .72 + .28 * open_
            if look == "glass":
                shade = .7 + .3 * open_
            y = v[:, 1]
            rough = grain(v, 2.3, 3)
            if look in ("timber", "wood", "shingle"):
                # What the eaves keep dry stays brown; what the weather reaches turns silver.
                own = rgb(self.base.get(look, "FFFFFF"))
                grey = np.minimum(rgb(SILVER) * .95 / own, 1.15) if look == "timber" else rgb(SILVER)
                bleak = np.clip((open_ - .62) * 1.6 + rough * .2, 0, .55) * (1 - sun)
                tone = tone * (1 - bleak[:, None]) + bleak[:, None] * grey * tone.mean(1, keepdims=True) * (1 if look == "timber" else 1.6)
                tone = tone * (1 - sun * np.clip(open_ * .35 + rough * .12, 0, .4))[:, None]
            if look in ("lime", "stone", "timber"):
                wet = np.clip((2.6 + rough * 1.3 - y) / 2.6, 0, 1) * .62 * dirt
                own = rgb(self.base[look]) if look in self.base else 1
                tone = tone * (1 - wet[:, None]) + wet[:, None] * np.minimum(rgb(SPLASH) / own, 1) * .85
            if look == "lime":
                stain = np.clip(grain(v * [1, .22, 1], 1.9, 9) * .5 + .1, 0, 1) * .16 * dirt
                tone = tone * (1 - stain[:, None] * [.8, .95, 1.2])
            if look in ("slate", "shingle") and moss:
                green = np.clip(grain(v, 4.1, 5) * .9 + grain(v, 1.3, 7) * .5 + .15, 0, 1) * np.clip(n[:, 1], 0, 1) * moss
                tone = tone * (1 - green[:, None]) + green[:, None] * np.where((grain(v, 2.7, 13) > .1)[:, None], rgb(MOSS), rgb(LICHEN))
            how = dict(LOOKS[look])
            only = how.pop("only", None)
            p = pk.piece(v, f, n, np.clip(tone * shade[:, None], .02, 1), color=self.base.get(look, "FFFFFF"), **how)
            if only:
                p["meta"]["only"] = only
            out.append(p)
        return out


def ground(gs):
    f, base = [], 0
    for g in gs:
        f += (g[1] + base).tolist()
        base += len(g[0])
    return f + [[base, base + 2, base + 1], [base, base + 3, base + 2]]


def ears(p):
    """Triangles of a simple outline that runs counterclockwise."""
    left, out = list(range(len(p))), []
    cross = lambda a, b, c: (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    while len(left) > 3:
        for k in range(len(left)):
            i, j, m = left[k - 1], left[k], left[(k + 1) % len(left)]
            if cross(p[i], p[j], p[m]) <= 1e-9:
                continue
            if any(cross(p[i], p[j], p[q]) >= -1e-9 and cross(p[j], p[m], p[q]) >= -1e-9 and cross(p[m], p[i], p[q]) >= -1e-9 for q in left if q not in (i, j, m)):
                continue
            out.append((i, j, m))
            left.pop(k)
            break
        else:
            break
    return out + [tuple(left)]


# -------------------------------------------------------------------- carpentry
# Everything on a wall is drawn as seen from outside: x along it, y up, and -Z out of it.

SIDES = {"front": 0, "right": -90, "back": 180, "left": 90}  # `right` is +X


@contextmanager
def side(b, name, half, z0, z1):
    """The frame of one wall of a house that is 2 * half wide and runs from z0 to z1."""
    x, z = {"front": (0, z0), "back": (0, z1), "right": (half, (z0 + z1) / 2), "left": (-half, (z0 + z1) / 2)}[name]
    with b.at(x, 0, z, SIDES[name]):
        yield


def hole(o):
    """The part of the wall an opening takes away: left, right, foot, head."""
    grow = o.get("flare", 0)
    return o["x"] - o["w"] / 2 - grow, o["x"] + o["w"] / 2 + grow, o["y"] - grow * .8, o["y"] + o["h"] + grow * .35


def boards(b, look, x0, x1, y0, y1, holes=(), rise=0, tone=.82, step=1.05, lap=.14, jitter=.09, reach=7.0, mid=None):
    """Logs or boards laid level, each leaning out a little over the one below. rise: how much
    higher the wall goes in the middle, under a gable. Openings must begin and end on a joint."""
    mid = (x0 + x1) / 2 if mid is None else mid
    if b.lod == 2:
        pts = [(x0, y0, 0), (x0, y1, 0)] + ([(mid, y1 + rise, 0)] if rise else []) + [(x1, y1, 0), (x1, y0, 0)]
        b.face(look, pts, np.array([tone * .96, tone * .9] + ([tone * .85] if rise else []) + [tone * .9, tone * .96]), (0, 0, -1))
        return
    if b.lod == 1:
        step, lap, reach, holes = step * 3, 0, 12, ()
    n = max(int(round((y1 - y0) / step)), 1)
    lines = [y0 + (y1 - y0) * k / n for k in range(n + 1)]
    if rise:
        m = max(int(round(rise / step)), 2)
        lines += [y1 + rise * k / m for k in range(1, m + 1)]
    ends = lambda y: (x0, x1) if y <= y1 else (x0 + (mid - x0) * (y - y1) / rise, x1 + (mid - x1) * (y - y1) / rise)
    drift = b.off(9)
    for low, high in zip(lines[:-1], lines[1:]):
        t = tone * (1 + b.off(jitter)) * (1 + .05 * np.sin(low * .9 + drift))
        cuts = sorted((h[0], h[1]) for h in holes if h[2] < high - .05 and h[3] > low + .05)
        (la, ra), (lb, rb) = ends(low), ends(high)
        at = la
        for c0, c1 in cuts + [(ra, ra)]:
            if c0 > at + .02:
                n = max(int(np.ceil((c0 - at) / reach)), 1)
                xs = np.linspace(at, c0, n + 1)
                for p, q in zip(xs[:-1], xs[1:]):
                    pu, qu = np.clip([p, q], lb, rb)
                    if p == la:
                        pu = lb
                    if q == ra:
                        qu = rb
                    if lap:
                        b.face(look, [(p, low + lap * .9, -lap), (pu, high, 0), (qu, high, 0), (q, low + lap * .9, -lap)], t, (0, 0, -1))
                        b.face(look, [(p, low, 0), (p, low + lap * .9, -lap), (q, low + lap * .9, -lap), (q, low, 0)], t * .5, (0, -1, -.6))
                    else:
                        b.face(look, [(p, low, 0), (pu, high, 0), (qu, high, 0), (q, low, 0)], t, (0, 0, -1))
            at = max(at, c1)


def planks(b, look, x0, x1, y0, y1, holes=(), rise=0, tone=.82, wide=1.1, jitter=.12, mid=None, base=0.0):
    """Boards on end, every second one nailed over the gaps."""
    mid = (x0 + x1) / 2 if mid is None else mid
    if b.lod == 2:
        return boards(b, look, x0, x1, y0, y1, rise=rise, tone=tone, mid=mid)
    if b.lod == 1:
        wide, holes = wide * 3, ()
    n = max(int(round((x1 - x0) / wide)), 2)
    xs = np.linspace(x0, x1, n + 1)
    head = lambda x: y1 + (rise * (1 - abs(x - mid) / ((x1 - x0) / 2)) if rise else 0)
    for k, (p, q) in enumerate(zip(xs[:-1], xs[1:])):
        t = tone * (1 + b.off(jitter))
        z = -.12 if k % 2 and b.lod == 0 else 0
        if z:
            p, q = p - .08, q + .08
        cuts = sorted((h[2], h[3]) for h in holes if h[0] < q - .1 and h[1] > p + .1)
        at = y0
        for c0, c1 in cuts + [(None, None)]:
            tops = (c0, c0) if c0 is not None else (head(p), head(q))
            if min(tops) > at + .02:
                foot = [(p, at + base, z), (q, at + base, z)]
                b.face(look, [foot[0], (p, tops[0], z), (q, tops[1], z), foot[1]], t, (0, 0, -1))
                if z:
                    b.face(look, [(p, at, z), (p, tops[0], z), (p, tops[0], 0), (p, at, 0)], t * .6, (-1, 0, 0))
                    b.face(look, [(q, at, z), (q, tops[1], z), (q, tops[1], 0), (q, at, 0)], t * .6, (1, 0, 0))
            at = c1


def masonry(b, look, x0, x1, y0, y1, holes=(), rise=0, tone=LIME, mid=None, wobble=.02, step=5.0):
    """A rendered or rubble wall, cut into fields so damp and shade have something to hold on to."""
    mid = (x0 + x1) / 2 if mid is None else mid
    tone = rgb(tone)
    if b.lod:
        step, holes = (14, ()) if b.lod == 1 else (99, ())
    def lines(a, c, own):
        got = sorted({round(k, 3) for k in [a, c] + [k for k in own if a < k < c]})
        out = [got[0]]
        for k in got[1:]:
            n = max(int(np.ceil((k - out[-1]) / step)), 1)
            out += list(np.linspace(out[-1], k, n + 1)[1:])
        return out
    xs = lines(x0, x1, [k for h in holes for k in h[:2]] + ([mid] if rise else []))
    ys = lines(y0, y1, [k for h in holes for k in h[2:]] + ([0, 2.2] if b.lod == 0 else [0]))
    inside = lambda x, y: any(h[0] < x < h[1] and h[2] < y < h[3] for h in holes)
    for p, q in zip(xs[:-1], xs[1:]):
        for low, high in zip(ys[:-1], ys[1:]):
            if not inside((p + q) / 2, (low + high) / 2):
                b.face(look, [(p, low, 0), (p, high, 0), (q, high, 0), (q, low, 0)], tone * (1 + b.off(wobble)), (0, 0, -1))
        if rise:
            head = lambda x: y1 + rise * (1 - abs(x - mid) / (mid - x0 if x < mid else x1 - mid))
            own = lines(y1, max(head(p), head(q)), [k for h in holes for k in h[2:]])
            for low, high in zip(own[:-1], own[1:]):
                if inside((p + q) / 2, (low + high) / 2):
                    continue
                # Under the slope a field keeps the part of itself that is still wall.
                pts, line = [], [(p, low), (p, high), (q, high), (q, low)]
                over = lambda c: c[1] - head(c[0])
                for c, d in zip(line, line[1:] + line[:1]):
                    if over(c) <= 1e-6:
                        pts.append(c)
                    if (over(c) > 1e-6) != (over(d) > 1e-6):
                        s = over(c) / (over(c) - over(d))
                        pts.append((c[0] + (d[0] - c[0]) * s, c[1] + (d[1] - c[1]) * s))
                if len(pts) > 2:
                    b.face(look, [(*c, 0) for c in pts], tone * (1 + b.off(wobble)), (0, 0, -1))


def quoins(b, x, y0, y1, way, tone="9A968C", look="stone"):
    """Dressed stones up a corner, long and short by turns. way: 1 when the wall is at +x of it."""
    if b.lod:
        return
    y, k = y0, 0
    while y < y1 - .4:
        h = min(b.rng.uniform(1.1, 1.7), y1 - y)
        w, d = (2.3, 1.3) if k % 2 else (1.3, 2.3)
        b.box(look, (x - way * .12, y + .04, -.12), (x + way * w, y + h - .04, d), rgb(tone) * (1 + b.off(.12)), skip="Z" + ("X" if way > 0 else "x"))
        y += h
        k += 1


DAY = ("6A757C", "49535A", "3A4248")     # a pane by daylight: head, middle, foot
LAMP = ("8A5F38", "A97845", "5E432C")    # with a lamp on
DRAPE, DRAPE_LIT = ("B9B2A5", "9C958A"), ("C79C68", "9A7148")


def pane(b, x0, x1, y0, y1, z, lit=False, drape=.3, drawn=False):
    """Glass with a room behind it: curtains to either side of a dim middle, all in the glass."""
    look = "glass"
    head, middle, foot = (rgb(c) * (1 + b.off(.08)) for c in (LAMP if lit else DAY))
    c0, c1 = (rgb(c) for c in (DRAPE_LIT if lit else DRAPE))
    w, h = x1 - x0, y1 - y0
    if b.lod == 2:
        b.face(look, [(x0, y0, z), (x0, y1, z), (x1, y1, z), (x1, y0, z)], middle, (0, 0, -1))
        return
    levels = [(0, .85), (.38, .55), (1, 1.25)] if b.lod == 0 else [(0, .7), (1, 1.1)]
    tones = {0: foot, .38: middle, 1: head}
    for (v0, s0), (v1, s1) in zip(levels[:-1], levels[1:]):
        a, c = y0 + h * v0, y0 + h * v1
        l0, l1 = min(drape * s0, .5) * w, min(drape * s1, .5) * w
        if drawn:
            l0 = l1 = w / 2
        t0, t1 = tones[v0], tones[v1]
        k0, k1 = c1 + (c0 - c1) * v0, c1 + (c0 - c1) * v1
        for m in (1, -1):
            e = x0 if m > 0 else x1
            fold = .82 if b.lod == 0 else 1
            b.face(look, [(e, a, z), (e, c, z), (e + m * l1 * .5, c, z), (e + m * l0 * .5, a, z)], np.array([k0, k1, k1 * fold, k0 * fold]), (0, 0, -1))
            b.face(look, [(e + m * l0 * .5, a, z), (e + m * l1 * .5, c, z), (e + m * l1, c, z), (e + m * l0, a, z)], np.array([k0 * fold, k1 * fold, k1, k0]), (0, 0, -1))
        if not drawn:
            b.face(look, [(x0 + l0, a, z), (x0 + l1, c, z), (x1 - l1, c, z), (x1 - l0, a, z)], np.array([t0, t1, t1, t0]), (0, 0, -1))


def ring(b, look, outer, inner, z, tone, zi=None):
    """The flat band between two upright rectangles (left, right, foot, head)."""
    zi = z if zi is None else zi
    c = lambda r, d: [(r[0], r[2], d), (r[0], r[3], d), (r[1], r[3], d), (r[1], r[2], d)]
    o, i = c(outer, z), c(inner, zi)
    mid = np.array([(outer[0] + outer[1]) / 2, (outer[2] + outer[3]) / 2, 0])
    for k in range(4):
        m = (k + 1) % 4
        way = np.array([0, 0, -1.0]) if abs(zi - z) < 1e-6 or inner[1] - inner[0] < outer[1] - outer[0] - .02 else mid - (np.array(o[k]) + o[m]) / 2 * [1, 1, 0]
        b.face(look, [o[k], o[m], i[m], i[k]], tone, way)


def window(b, x, y, w, h, trim="wood", trimtone="D9D2C4", reveal="lime", revealtone=LIME, depth=.35, casing=.32, proud=.16, shut=None, lit=False, rows=2, sill=None, drape=.3, flare=0,
           drawn=False, box=False, plain=False, **_):
    """A casement window. x is its middle and y its sill. flare: how far the opening widens
    outward through a thick wall. shut: colour share of its shutters. plain: less carving, for the
    sides of a house nobody gets close to."""
    x0, x1, y0, y1 = x - w / 2, x + w / 2, y, y + h
    out = (x0 - flare, x1 + flare, y0 - flare * .8, y1 + flare * .35)
    if b.lod == 2:
        with b.at(z=-.14):
            pane(b, x0 - .1, x1 + .1, y0, y1, 0, False)
        return
    if b.lod == 1:
        if flare:
            ring(b, reveal, (out[0], out[1], out[2], out[3]), (x0, x1, y0, y1), -.1, rgb(revealtone) * np.array([.72, .62, .74, .86])[:, None])
        elif casing:
            ring(b, trim, (x0 - casing, x1 + casing, y0 - casing, y1 + casing), (x0, x1, y0, y1), -.12, trimtone)
        with b.at(z=-.12):
            pane(b, x0, x1, y0, y1, 0, lit, drape, drawn)
            b.face(trim, [(x - .09, y0, -.03), (x - .09, y1, -.03), (x + .09, y1, -.03), (x + .09, y0, -.03)], trimtone, (0, 0, -1))
        if shut:
            for m in (-1, 1):
                e = x + m * (w / 2 + casing + .04)
                b.face("paint", [(e, y0 - .1, -.2), (e, y1 + .1, -.2), (e + m * w * .5, y1 + .1, -.2), (e + m * w * .5, y0 - .1, -.2)], shut, (0, 0, -1))
        if box:
            flowers(b, x0 - .2, x1 + .2, y0 - .3, -.5)
        return
    d = depth
    # Reveals, then the frame at the back of them.
    c = lambda r, z: [(r[0], r[2], z), (r[0], r[3], z), (r[1], r[3], z), (r[1], r[2], z)]
    o, i = c(out, 0), c((x0, x1, y0, y1), d)
    for k, way in enumerate(((1, 0, 0), (0, -1, 0), (-1, 0, 0), (0, 1, 0))):
        m = (k + 1) % 4
        b.face(reveal, [o[k], o[m], i[m], i[k]], rgb(revealtone) * (1.0 if k == 3 else .92), np.array(way) - [0, 0, .01 if not flare else .6])
    if plain:
        if casing:
            ring(b, trim, (x0 - casing, x1 + casing, y0 - casing, y1 + casing), (x0, x1, y0, y1), -.15, trimtone)
        f = .2
        ring(b, trim, (x0, x1, y0, y1), (x0 + f, x1 - f, y0 + f, y1 - f), d - .1, rgb(trimtone) * .95)
        pane(b, x0 + f, x1 - f, y0 + f, y1 - f, d, lit, drape, drawn)
        b.face(trim, [(x - .13, y0 + f, d - .1), (x - .13, y1 - f, d - .1), (x + .13, y1 - f, d - .1), (x + .13, y0 + f, d - .1)], trimtone, (0, 0, -1))
        b.box((sill or (trim, 0))[0], (out[0] - .3, out[2] - .26, -.42), (out[1] + .3, out[2] + .02, .05), (sill or (0, trimtone))[1], "ZxX")
        b.face("snow", [(out[0] - .2, out[2] + .16, -.38), (out[0] - .2, out[2] + .2, .02), (out[1] + .2, out[2] + .2, .02), (out[1] + .2, out[2] + .16, -.38)], SNOW, (0, 1, 0))
        if shut:
            for m in (-1, 1):
                shutter(b, x + m * (w / 2 + casing + .06), y0 - .12, m * (w / 2), h + .24, shut)
        return
    if casing:
        for lo, hi, skip in (((x0 - casing, y0 - .02, -proud), (x0, y1, .02), "ZyY"), ((x1, y0 - .02, -proud), (x1 + casing, y1, .02), "ZyY"), ((x0 - casing - .1, y1, -proud - .06), (x1 + casing + .1, y1 + casing * 1.15, .02), "Z")):
            b.box(trim, lo, hi, rgb(trimtone) * (1 + b.off(.05)), skip)
    f = .2
    ring(b, trim, (x0, x1, y0, y1), (x0 + f, x1 - f, y0 + f, y1 - f), d - .1, rgb(trimtone) * .95)
    pane(b, x0 + f, x1 - f, y0 + f, y1 - f, d, lit, drape, drawn)
    b.box(trim, (x - .13, y0 + f, d - .14), (x + .13, y1 - f, d), trimtone, "ZyY")
    for k in range(1, rows):
        at = y0 + h * k / rows
        b.box(trim, (x0 + f, at - .06, d - .06), (x1 - f, at + .06, d), trimtone, "ZxX")
    ledge = sill or (trim, trimtone)
    b.box(ledge[0], (out[0] - .3, out[2] - .26, -.42), (out[1] + .3, out[2] + .02, .05), ledge[1], "Z")
    b.box("snow", (out[0] - .2, out[2], -.38), (out[1] + .2, out[2] + .22, .02), SNOW, "Zy")
    if shut:
        for m in (-1, 1):
            shutter(b, x + m * (w / 2 + casing + .06), y0 - .12, m * (w / 2), h + .24, shut)
    if box:
        flowers(b, x0 - .3, x1 + .3, y0 - .35, -.95)


def shutter(b, x, y, w, h, tone, z=-.22):
    """An open shutter against the wall: framed boards, two fields. w is negative to the left."""
    x0, x1 = min(x, x + w), max(x, x + w)
    b.box("paint", (x0, y, z), (x1, y + h, z + .14), tone, "Z")
    e = .2
    for low, high in ((.06, .47), (.53, .94)):
        b.face("paint", [(x0 + e, y + h * low, z - .01), (x0 + e, y + h * high, z - .01), (x1 - e, y + h * high, z - .01), (x1 - e, y + h * low, z - .01)], np.array([tone * .82, tone * .62, tone * .62, tone * .82]), (0, 0, -1))


def door(b, x, y, w, h, trim="timber", trimtone=.6, leaf="paint", leaftone=.8, glazed=True, steps=5, depth=.5, lit=False, hood=False, steptone="96928A", casing=.42, **_):
    """A door in its frame, up as many steps as the slope asks for. Each step goes back to the wall and rests on the next."""
    x0, x1, y1 = x - w / 2, x + w / 2, y + h
    if b.lod:
        z = -.12
        ring(b, trim, (x0 - casing, x1 + casing, y, y1 + casing), (x0, x1, y, y1), z, trimtone)
        b.face(leaf, [(x0, y, z), (x0, y1, z), (x1, y1, z), (x1, y, z)], leaftone, (0, 0, -1))
        if hood and b.lod == 1:
            hoods(b, x, y1 + 1.0, w + 2.2)
        if steps and b.lod == 1:
            b.box("slate", (x0 - .7, y - 4, -2.2), (x1 + .7, y, 0), steptone, "Zy")
        return
    d = depth
    for lo, hi, skip in (((x0 - casing, y - .1, -.2), (x0, y1, d), "Zy"), ((x1, y - .1, -.2), (x1 + casing, y1, d), "Zy"), ((x0 - casing - .15, y1, -.28), (x1 + casing + .15, y1 + casing * 1.2, d), "Z")):
        b.box(trim, lo, hi, rgb(trimtone) * (1 + b.off(.05)), skip)
    # The leaf is boards on end, with a small light in it.
    n = 5
    glass = (x - w * .27, x + w * .27, y + h * .58, y + h * .86) if glazed else None
    with b.at(z=d):
        for k in range(n):
            p, q = x0 + w * k / n, x0 + w * (k + 1) / n
            b.face(leaf, [(p + .03, y, 0), (p + .03, y1, 0), (q - .03, y1, 0), (q - .03, y, 0)], rgb(leaftone) * (1 + b.off(.1)), (0, 0, -1))
        for low in (.12, .5):
            b.box(leaf, (x0 + .1, y + h * low, -.1), (x1 - .1, y + h * low + .45, 0), rgb(leaftone) * .8, "Z")
        if glazed:
            ring(b, trim, (glass[0] - .16, glass[1] + .16, glass[2] - .16, glass[3] + .16), glass, -.12, rgb(trimtone) * .9)
            with b.at(z=-.1):
                pane(b, glass[0], glass[1], glass[2], glass[3], 0, lit, .2)
        b.box("tin", (x1 - .55, y + h * .44, -.26), (x1 - .38, y + h * .5, 0), "6E6A62", "Z")
    for k in range(steps):
        b.box("slate", (x0 - .7, y - (k + 1) * .72, -1.5 - k * 1.05), (x1 + .7, y - k * .72, .1), rgb(steptone) * (1 + b.off(.07)), "yZ" if k else "y")
    if hood:
        hoods(b, x, y1 + 1.0, w + 2.2)


def hoods(b, x, y, w, deep=3.0):
    """A little roof over a door, on two braces."""
    if b.lod == 0:
        for m in (-1, 1):
            e = x + m * (w / 2 - .5)
            b.beam("timber", (e, y - 2.4, -.1), (e, y - .15, -deep + .6), .3, .34, .55)
            b.beam("timber", (e, y + .55, 0), (e, y - .2, -deep + .2), .3, .36, .6)
    b.face("timber", [(x - w / 2, y + .8, 0), (x - w / 2, y - .1, -deep), (x + w / 2, y - .1, -deep), (x + w / 2, y + .8, 0)], .5, (0, -1, 0))
    b.face("slate", [(x - w / 2, y + 1.15, 0), (x - w / 2, y + .2, -deep - .1), (x + w / 2, y + .2, -deep - .1), (x + w / 2, y + 1.15, 0)], SLATE, (0, 1, 0))
    b.face("timber", [(x - w / 2, y - .1, -deep), (x - w / 2, y + .2, -deep - .1), (x + w / 2, y + .2, -deep - .1), (x + w / 2, y - .1, -deep)], .7, (0, 0, -1))
    for m in (-1, 1):
        e = x + m * w / 2
        b.face("timber", [(e, y + .8, 0), (e, y + 1.15, 0), (e, y + .2, -deep - .1), (e, y - .1, -deep)], .6, (m, 0, 0))
    lump(b, x - w / 2 - .05, x + w / 2 + .05, -deep - .25, 0, lambda px, pz: y + 1.15 + .95 * pz / deep, .8)


def lump(b, x0, x1, z0, z1, floor, t, look="snow"):
    """Snow on something small: a soft-edged slab. floor: height of what it lies on."""
    if b.lod == 2:
        return
    e = min(.45, (x1 - x0) * .3, (z1 - z0) * .3)
    k = 1 if b.lod else 2
    xs, zs = [x0, x0 + e] + list(np.linspace(x0 + e, x1 - e, k + 1)[1:-1]) + [x1 - e, x1], [z0, z0 + e, z1 - e, z1]
    fx, fz = [0] + [1] * (len(xs) - 2) + [0], [0, 1, 1, 0]
    v = np.array([(px, floor(px, pz) + t * (a * c * (.85 + .15 * np.sin(px * 1.7 + pz)) + .0), pz) for px, a in zip(xs, fx) for pz, c in zip(zs, fz)])
    m = len(zs)
    f = np.array([q for i in range(len(xs) - 1) for j in range(m - 1) for q in ((i * m + j, i * m + j + 1, (i + 1) * m + j + 1), (i * m + j, (i + 1) * m + j + 1, (i + 1) * m + j))])
    b.add(look, v, f, SNOW)


def flowers(b, x0, x1, y, z):
    """Geraniums in a box, hanging a little over its edge."""
    b.box("timber", (x0, y - .1, z - .35), (x1, y + .55, z + .35), .62, "Z")
    if b.lod:
        b.face("bloom", [(x0, y - .1, z - .45), (x0, y + .5, z - .4), (x1, y + .5, z - .4), (x1, y - .1, z - .45)], "4F5E38", (0, 0, -1))
        b.face("petal", [(x0, y + .5, z - .4), (x0, y + 1.0, z - .2), (x1, y + 1.0, z - .2), (x1, y + .5, z - .4)], .95, (0, 0, -1))
        return
    n = max(int((x1 - x0) / 1.0), 2)
    for k in range(n):
        c = np.array([x0 + (x1 - x0) * (k + .5) / n + b.off(.1), y + .62 + b.off(.1), z - .12 + b.off(.1)])
        r = np.array([.62, .42, .5]) * b.rng.uniform(.85, 1.2)
        tip = [(1, 0, 0), (0, 0, 1), (-1, 0, 0), (0, 0, -1)]
        for i in range(4):
            p, q = np.array(tip[i]) * r, np.array(tip[(i + 1) % 4]) * r
            b.face("bloom", [c + p, c + [0, r[1], 0], c + q], np.array([rgb("44542F"), rgb("66783F"), rgb("4C5C34")]), p + q + [0, .3, 0])
        b.face("bloom", [c + [-r[0], 0, -r[2] * .3], c + [r[0], 0, -r[2] * .3], c + [b.off(.3), -.75, -r[2] * 1.1]], rgb("4A5A33"), (0, 0, -1))
        for _ in range(4):
            a = b.rng.uniform(0, 6.28)
            p = c + [np.cos(a) * r[0] * .7, b.rng.uniform(-.1, .5), -abs(np.sin(a)) * r[2] * .9 - .1]
            s = b.rng.uniform(.2, .3)
            b.face("petal", [p + [-s, -s * .6, 0], p + [0, s, .05], p + [s, -s * .6, 0]], 1 + b.off(.2), (0, .4, -1))


def baluster(w, h, kind):
    """Half outline of a sawn balcony board, foot to head, as (share of width, share of height)."""
    shapes = {"waist": [(1, 0), (1, .1), (.5, .28), (.95, .5), (.5, .74), (1, .9), (1, 1)], "vase": [(1, 0), (.45, .14), (.98, .42), (.42, .76), (1, .92), (1, 1)], "plain": [(1, 0), (1, 1)], "back": [(1, 0), (.62, .5), (1, 1)]}[kind]
    return [(x * w / 2, y * h) for x, y in shapes] + [(-x * w / 2, y * h) for x, y in shapes[::-1]]


def rail(b, x0, x1, y, z, h=3.3, kind="waist", gap=.95, tone=.72, back=True):
    """A balcony's balustrade along x at z, sawn boards between two rails."""
    if b.lod == 2:
        b.face("timber", [(x0, y, z), (x0, y + h, z), (x1, y + h, z), (x1, y, z)], tone * .8, (0, 0, -1))
        return
    b.box("timber", (x0, y + h - .16, z - .26), (x1, y + h + .16, z + .22), tone * 1.12, long=8 if b.lod == 0 else 0)
    if b.lod == 1:
        b.face("timber", [(x0, y + .2, z), (x0, y + h - .1, z), (x1, y + h - .1, z), (x1, y + .2, z)], tone * .78, (0, 0, -1))
        b.face("timber", [(x0, y + .2, z + .1), (x0, y + h - .1, z + .1), (x1, y + h - .1, z + .1), (x1, y + .2, z + .1)], tone * .6, (0, 0, 1))
        return
    b.box("timber", (x0, y + .28, z - .14), (x1, y + .52, z + .14), tone, "xX")
    n = max(int(round((x1 - x0) / gap)), 1)
    shape, plain = np.array(baluster(gap * .8, h - .62, kind)), np.array(baluster(gap * .8, h - .62, "plain" if kind == "plain" else "back"))
    f, g = np.array(ears(shape)), np.array(ears(plain))
    for k in range(n):
        at = x0 + (x1 - x0) * (k + .5) / n
        with b.at(at, y + .48, z):
            t = tone * (1 + b.off(.09))
            b.add("timber", np.c_[shape, np.full(len(shape), -.07)], f[:, ::-1], t, np.tile([0, 0, -1.0], (len(shape), 1)))
            if back:
                b.add("timber", np.c_[plain, np.full(len(plain), .07)], g, t * .7, np.tile([0, 0, 1.0], (len(plain), 1)))


def balcony(b, x0, x1, y, deep=3.6, h=3.3, kind="waist", tone=.72, posts=None, ends=(True, True), joists=5.0, pots=False, under=True):
    """A balcony on the wall: y is its floor. posts: height of posts that go on up to the roof."""
    if b.lod == 2:
        b.box("timber", (x0, y - .5, -deep), (x1, y + h, 0), tone * .8, "ZY")
        return
    b.box("timber", (x0, y - .3, -deep), (x1, y, 0), tone * .85, "Z", long=7 if b.lod == 0 else 0)
    if b.lod == 0:
        n = max(int(round((x1 - x0) / joists)), 1)
        for k in range(n + 1):
            e = x0 + .35 + (x1 - x0 - .7) * k / n
            b.box("timber", (e - .3, y - .95, -deep - .25), (e + .3, y - .28, 0), tone * .8, "ZY")
            if under:
                b.beam("timber", (e, y - 3.2, 0), (e, y - .95, -deep * .62), .34, .4, tone * .75, skip="zZ")
        b.box("timber", (x0, y - .34, -deep - .12), (x1, y + .06, -deep + .1), tone, "Z", long=8)
    rail(b, x0, x1, y, -deep + .12, h, kind, tone=tone)
    for m, on in ((x0, ends[0]), (x1, ends[1])):
        if on:
            s = 1 if m == x0 else -1
            with b.at(m, 0, 0, 90 if s > 0 else -90):
                rail(b, 0 if s < 0 else -deep, deep if s < 0 else 0, y, .12, h, kind, tone=tone)
    n = max(int(round((x1 - x0) / 7.5)), 1)
    for k in range(n + 1):
        e = x0 + .22 + (x1 - x0 - .44) * k / n
        top = posts(e) if posts else y + h + .25
        b.box("timber", (e - .24, y, -deep - .04), (e + .24, top, -deep + .4), tone * 1.02, "yY" if posts else "y")
    lump(b, x0 - .05, x1 + .05, -deep - .22, -deep + .36, lambda px, pz: y + h + .14, .42)
    if pots:
        n = max(int(round((x1 - x0) / 7.5)), 1)
        for k in range(n):
            p, q = x0 + (x1 - x0) * k / n, x0 + (x1 - x0) * (k + 1) / n
            flowers(b, p + .5, q - .5, y + h - .5, -deep - .5)


def firewood(b, x0, x1, y, h, deep=1.7):
    """Split logs stacked against a wall, cut ends out."""
    if b.lod == 2:
        return
    b.box("wood", (x0, y - 3, -deep + .2), (x1, y + h - .1, 0), "3E3028", "Z")
    if b.lod == 1:
        b.face("wood", [(x0, y, -deep), (x0, y + h, -deep), (x1, y + h, -deep), (x1, y, -deep)], "8A7258", (0, 0, -1))
        return
    r = .42
    row = 0
    at = y + r * .8
    while at < y + h - r * .3:
        e = x0 + r + (r * .9 if row % 2 else 0)
        while e < x1 - r * .6:
            c, turn, s = (e + b.off(.05), at + b.off(.05), -deep + b.off(.14)), b.rng.uniform(0, 6), r * b.rng.uniform(.82, 1.08)
            k = 6 if b.rng.random() < .45 else 4 if b.rng.random() < .5 else 3
            a = turn + np.arange(k) / k * 2 * np.pi
            b.face("wood", [(c[0] + np.cos(q) * s, c[1] + np.sin(q) * s, c[2]) for q in a], mix("A78B69", "7C654C", b.rng.random()) * b.rng.uniform(.8, 1.1), (0, 0, -1))
            e += r * 1.86
        at += r * 1.62
        row += 1
    lump(b, x0 - .1, x1 + .1, -deep - .2, .0, lambda px, pz: y + h - .25, .7)


def chimney(b, x, z, w, d, foot, top, look="lime", tone="CFC9BC"):
    """top: height of the shaft above y = 0."""
    b.box(look, (x - w / 2, foot, z - d / 2), (x + w / 2, top, z + d / 2), tone, "yY")
    if b.lod == 2:
        b.box("slate", (x - w / 2 - .2, top, z - d / 2 - .2), (x + w / 2 + .2, top + .9, z + d / 2 + .2), SLATE, "y")
        return
    if b.lod == 0:
        b.box("slate", (x - w / 2 - .18, top - .02, z - d / 2 - .18), (x + w / 2 + .18, top + .22, z + d / 2 + .18), "77746C")
        b.box("slate", (x - w / 2 + .3, top + .22, z - d / 2 + .3), (x + w / 2 - .3, top + .26, z + d / 2 - .3), "221F1D", "xXyzZ")
        for m in (-1, 1):
            for k in (-1, 1):
                b.box("slate", (x + m * (w / 2 - .3) - .22, top + .2, z + k * (d / 2 - .3) - .22), (x + m * (w / 2 - .3) + .22, top + 1.1, z + k * (d / 2 - .3) + .22), "88847B", "yY")
        b.box("slate", (x - w / 2 - .45, top + 1.1, z - d / 2 - .4), (x + w / 2 + .4, top + 1.42, z + d / 2 + .45), SLATE)
    else:
        b.box("slate", (x - w / 2 - .4, top + .7, z - d / 2 - .4), (x + w / 2 + .4, top + 1.3, z + d / 2 + .4), SLATE, "")
    lump(b, x - w / 2 - .5, x + w / 2 + .45, z - d / 2 - .45, z + d / 2 + .5, lambda px, pz: top + 1.35, 1.0)


class Roof:
    """A gable roof over walls 2 * half wide from z0 to z1, whose undersides meet the outer face of
    the walls at `eave`. pitch: rise over run. over: how far it reaches out at the eaves; ends: the
    same at the front and the back gable. top(x) is the height of its covering."""

    def __init__(self, half, z0, z1, eave, pitch, over=4.0, ends=(4.0, 3.0), x=0.0):
        self.half, self.z0, self.z1, self.eave, self.pitch, self.over, self.x = half, z0 - ends[0], z1 + ends[1], eave, pitch, over, x
        self.w0, self.w1 = z0, z1
        self.c = 1 / np.hypot(1, pitch)
        self.s = pitch * self.c
        self.rise = half * pitch
        self.ridge = eave + self.rise
        self.long = (half + over) / self.c

    def at(self, m, a, h, z):
        """a: down the slope from the ridge. h: out of it. m: which side."""
        return np.array([self.x + m * (a * self.c + h * self.s), self.ridge - a * self.s + h * self.c, z])

    def under(self, x):
        return self.ridge - abs(x - self.x) * self.pitch

    def top(self, x):
        return self.under(x) + .55 / self.c

    def build(self, b, cover="slate", tone=SLATE, timber=.55, course=2.7, purlins=(0, .52, 1), guard=True, gutter=True, barge=.75, stones=False):
        P, L, z0, z1, wall = self.at, self.long, self.z0, self.z1, self.half / self.c
        for m in (-1, 1):
            down, up = -P(m, 0, 1, 0) + P(m, 0, 0, 0), P(m, 0, 1, 0) - P(m, 0, 0, 0)
            if b.lod == 2:
                b.face(cover, [P(m, 0, .5, z0), P(m, L, .5, z0), P(m, L, .5, z1), P(m, 0, .5, z1)], rgb(tone), up)
                b.face("timber", [P(m, 0, 0, z0), P(m, L, 0, z0), P(m, L, 0, z1), P(m, 0, 0, z1)], timber * .6, down)
                for z, way in ((z0, -1), (z1, 1)):
                    b.face("timber", [P(m, 0, -.5, z), P(m, 0, .5, z), P(m, L, .5, z), P(m, L, -.5, z)], barge, (0, 0, way))
                b.face("timber", [P(m, L, -.1, z0), P(m, L, .5, z0), P(m, L, .5, z1), P(m, L, -.1, z1)], barge * .8, (m, 0, 0))
                continue
            cut = lambda p, q, s: np.linspace(p, q, max(int(np.ceil((q - p) / (s if b.lod == 0 else s * 3))), 1) + 1)
            # The boarding one sees from below, where the roof stands out over the walls.
            zs = cut(z0, z1, 6)
            for p, q in zip(zs[:-1], zs[1:]):
                b.face("timber", [P(m, wall - .3, 0, p), P(m, L, 0, p), P(m, L, 0, q), P(m, wall - .3, 0, q)], timber * (1 + b.off(.06)), down)
            for p, q in ((z0, self.w0 + .2), (self.w1 - .2, z1)):
                rows = cut(0, wall - .3, 5)
                for u, v in zip(rows[:-1], rows[1:]):
                    b.face("timber", [P(m, u, 0, p), P(m, v, 0, p), P(m, v, 0, q), P(m, u, 0, q)], timber * (1 + b.off(.06)), down)
            for z, way in ((z0, 1), (z1, -1)):  # bargeboards
                b.beam("timber", P(m, -.05, -.18, z + way * .12), P(m, L + .1, -.18, z + way * .12), 1.25 if b.lod == 0 else 1.3, .2, barge, up=(0, 0, 1), long=8 if b.lod == 0 else 0)
                if b.lod == 0:
                    b.beam("timber", P(m, .2, -.32, z + way * .75), P(m, L - .1, -.32, z + way * .75), .4, .6, timber * 1.1, up=up, skip="Y")
            if b.lod == 0:
                n = int((z1 - z0 - 2) / 2.9)
                for k in range(n + 1):  # rafters
                    z = z0 + 1.6 + (z1 - z0 - 3.2) * k / n
                    b.beam("timber", P(m, wall - .3, -.28, z), P(m, L - .18, -.28, z), .42, .56, timber * 1.25 * (1 + b.off(.08)), up=up, skip="zY")
            self.cover(b, m, cover, tone, course, stones)
            if guard and b.lod == 0:
                b.rod("wood", P(m, L - 2.4, 1.0, z0 + .8), P(m, L - 2.4, 1.0, z1 - .8), .24, 6, "6A5948")
                for z in cut(z0 + 2, z1 - 2, 6):
                    b.beam("tin", P(m, L - 2.75, .4, z), P(m, L - 2.0, 1.25, z), .12, .16, "4A4A4A", up=(0, 0, 1))
            if gutter:
                with b.small():
                    self.gutter(b, m)
        for x in [k * m for k in purlins for m in ((1, -1) if k else (1,))]:
            # Purlins carry the overhang: a long one, and a shorter one under it with a sawn nose.
            e = self.x + x * (self.half - (.45 if abs(x) == 1 else 0))
            y = self.under(e) - (.62 if abs(x) < 1 else .5) - (.35 if x == 0 else 0)
            for z, way, out in ((self.w0, -1, self.w0 - z0 - .45), (self.w1, 1, z1 - self.w1 - .45)):
                if out < 1:
                    continue
                if b.lod == 1:
                    b.box("timber", (e - .42, y - .9, z), (e + .42, y + .25, z + way * out), timber * 1.3, "Yz" if way > 0 else "YZ")
                elif b.lod == 0:
                    b.box("timber", (e - .42, y - .5, z), (e + .42, y + .5, z + way * out), timber * 1.45, "Yz" if way > 0 else "YZ")
                    b.box("timber", (e - .38, y - 1.3, z), (e + .38, y - .5, z + way * out * .62), timber * 1.3, "Yz" if way > 0 else "YZ")
                    b.box("timber", (e - .34, y - 1.95, z), (e + .34, y - 1.3, z + way * out * .32), timber * 1.15, "Yz" if way > 0 else "YZ")

    def cover(self, b, m, look, tone, course, stones):
        P, L, z0, z1 = self.at, self.long, self.z0 - .12, self.z1 + .12
        up = P(m, 0, 1, 0) - P(m, 0, 0, 0)
        down = P(m, 1, 0, 0) - P(m, 0, 0, 0)
        tone = rgb(tone)
        rows = max(int(round(L / (course if b.lod == 0 else course * 2.6))), 2)
        thick = .3
        if look == "sheet":  # long sheets with standing seams
            n = int((z1 - z0) / (2.4 if b.lod == 0 else 9))
            for k in range(n):
                p, q = z0 + (z1 - z0) * k / n, z0 + (z1 - z0) * (k + 1) / n
                t = tone * (1 + b.off(.05))
                for u, v in ((0, L * .55), (L * .55, L + .25)):
                    b.face(look, [P(m, u, .4, p), P(m, v, .4, p), P(m, v, .4, q), P(m, u, .4, q)], t, up)
                b.face(look, [P(m, L + .25, .4, p), P(m, L + .25, 0, p), P(m, L + .25, 0, q), P(m, L + .25, .4, q)], t * .6, down)
                if b.lod == 0:
                    b.beam(look, P(m, .3, .46, p), P(m, L + .2, .46, p), .12, .22, t * .9, up=up, skip="yz")
            rows = 0
        for k in range(rows):
            u, v = L * k / rows, L * (k + 1) / rows + (.3 if k == rows - 1 else 0)
            at = z0
            shade = 1 + b.off(.05)
            while at < z1 - .01:
                w = b.rng.uniform(3.2, 6.2) if b.lod == 0 else 11
                q = z1 if z1 - at - w < 1.2 else at + w
                t = tone * shade * (1 + b.off(.13)) * (1 + np.array([.03, 0, -.03]) * b.off(1))
                e = b.off(.13) if b.lod == 0 and look != "tin" else 0
                b.face(look, [P(m, max(u - .35, 0), .26, at), P(m, v + e, .26 + thick, at), P(m, v + e, .26 + thick, q), P(m, max(u - .35, 0), .26, q)], np.array([t * .8, t, t, t * .8]), up)
                b.face(look, [P(m, v + e, .26 + thick, at), P(m, v + e, .2 if k < rows - 1 else -.05, at), P(m, v + e, .2 if k < rows - 1 else -.05, q), P(m, v + e, .26 + thick, q)], t * .62, down)
                at = q
        for z, way in ((z0, -1), (z1, 1)):  # the ends of the slabs, over the bargeboard
            b.face(look, [P(m, 0, .1, z), P(m, 0, .56, z), P(m, L + .2, .56, z), P(m, L + .2, .1, z)], tone * .7, (0, 0, way))
        n = max(int((z1 - z0) / (3.2 if b.lod == 0 else 12)), 1)
        for k in range(n):  # ridge
            p, q = z0 + (z1 - z0) * k / n, z0 + (z1 - z0) * (k + 1) / n
            t = tone * (.95 + b.off(.12))
            h = .8 + (k % 2) * .12 * (b.lod == 0)
            b.face(look, [P(m, -.0, h, p), P(m, .95, h - .06, p), P(m, .95, h - .06, q), P(m, 0, h, q)], t, up)
            b.face(look, [P(m, .95, h - .06, p), P(m, .95, .3, p), P(m, .95, .3, q), P(m, .95, h - .06, q)], t * .6, down)
        if stones and b.lod == 0:  # laid on so the wind does not take the shingles
            for row in (.28, .62, .93):
                for z in np.arange(z0 + 2, z1 - 1, 5.2):
                    pebble(b, P(m, L * row, .75, z + b.off(1.2)), b.rng.uniform(.4, .72))

    def gutter(self, b, m):
        z0, z1 = self.z0 + .2, self.z1 - .2
        edge = self.at(m, self.long, 0, 0)
        c = edge + [m * .22, -.12, 0]
        r = .42
        if b.lod:
            b.box("tin", (c[0] - r, c[1] - r, z0), (c[0] + r, c[1] + .1, z1), ZINC, "Y" + ("x" if m > 0 else "X"))
            return
        w = np.linspace(np.pi, 2 * np.pi, 6)
        pts = np.c_[c[0] + np.cos(w) * r, c[1] + np.sin(w) * r]
        cut = np.linspace(z0, z1, 5)
        for p, q in zip(pts[:-1], pts[1:]):
            n = np.array([(p[0] + q[0]) / 2 - c[0], (p[1] + q[1]) / 2 - c[1], 0])
            for u, v in zip(cut[:-1], cut[1:]):
                b.face("tin", [(*p, u), (*q, u), (*q, v), (*p, v)], ZINC, n)
            b.face("tin", [(*p, z0), (*q, z0), (*q, z1), (*p, z1)], rgb(ZINC) * .6, -n)
        for z, way in ((z0, -1), (z1, 1)):
            b.face("tin", [(*p, z) for p in pts], ZINC, (0, 0, way))
        # Down at the back corner, close to the wall.
        x, z = self.x + m * (self.half + .55), self.w1 - 1.0
        b.tube("tin", [(c[0], c[1] - r, z), (c[0], c[1] - r - .8, z), (x, self.eave - 2.6 - abs(c[0] - x) * .5, z), (x, .3, z), (x + m * .5, -.1, z)], .24, 5, rgb(ZINC) * .92)

    def snow(self, b, deep=1.7, melt=(), bare=None, seed=0, icicles=16, cells=2.7):
        """What has settled on the roof: thick, creeping over the eaves, thawed round chimneys
        (x, z, reach). bare: (side, z, width) where a slab of it has already gone."""
        X = self.half + self.over
        def lay(x, z, edge):
            t = deep * (1 + .16 * grain(np.array([x, 0, z]), 7, seed) + .07 * grain(np.array([x, 0, z]), 2.6, seed + 1)) * (1 + .3 * (abs(x) / X) ** 3)
            for cx, cz, r in melt:
                d = np.hypot(x - cx, z - cz) - r
                t *= np.clip(d / 1.5, -.25, 1) if d < 1.5 else 1
            if bare:
                g, cz, w = bare
                if x * g > 0:
                    far = np.clip((abs(x) / X - .34 - .1 * grain(np.array([z, 0, 0]), 3, seed + 5)) * 6, 0, 1)
                    near = np.clip((w / 2 - abs(z - cz) + .8 * grain(np.array([x, 1, 0]), 2, seed + 6)) / .9, 0, 1)
                    t *= 1 - 1.12 * far * near
            return t * edge if t > .12 else -.35
        if b.lod == 2:
            for m in (-1, 1):
                p = lambda a, h, z: self.at(m, a, h, z)
                L, z0, z1, t = self.long + .2, self.z0 - .1, self.z1 + .1, .6 + deep * .85
                up = p(0, 1, 0) - p(0, 0, 0)
                b.face("snow", [p(0, t, z0), p(L, t, z0), p(L, t, z1), p(0, t, z1)], SNOW, up)
                b.face("snow", [p(L, .4, z0), p(L, t, z0), p(L, t, z1), p(L, .4, z1)], rgb(SNOW) * .85, (m, 0, 0))
                for z, way in ((z0, -1), (z1, 1)):
                    b.face("snow", [p(0, .4, z), p(0, t, z), p(L, t, z), p(L, .4, z)], rgb(SNOW) * .88, (0, 0, way))
            return
        rim = [(.2, 0), (-.28, .45), (.4, 1)] if b.lod == 0 else [(.1, 0), (-.1, .6), (.8, 1)]
        size = cells if b.lod == 0 else cells * 2.6
        def line(a, c):
            k = rim[-1][0]
            n = max(int(round((c - a - 2 * k) / size)), 2)
            inner = np.linspace(a + k, c - k, n + 1)[1:-1]
            return [(a + o, h) for o, h in rim] + [(e, 1) for e in inner] + [(c - o, h) for o, h in rim[::-1]]
        xs, zs = line(-X - .35, X + .35), line(self.z0 - .3, self.z1 + .3)
        if not any(abs(x) < .01 for x, _ in xs):
            xs = sorted(xs + [(0.0, 1)], key=lambda e: e[0]) if b.lod == 0 else xs
        v = []
        for x, fx in xs:
            for z, fz in zs:
                soft = np.sqrt(x * x + 1.1) - .35 if abs(x) < 6 else abs(x) - .3
                floor = self.ridge - max(soft, 0) * self.pitch + .55 / self.c
                t = lay(x, z, fx * fz)
                droop = .5 * np.clip((abs(x) - X + .6) / 1.0, 0, 1) if t > 0 else 0
                v.append((self.x + x, floor + t / self.c - droop, z))
        w = len(zs)
        f = [t for i in range(len(xs) - 1) for j in range(w - 1) for t in ((i * w + j, i * w + j + 1, (i + 1) * w + j + 1), (i * w + j, (i + 1) * w + j + 1, (i + 1) * w + j))]
        v = np.array(v)
        b.add("snow", v, np.array(f), rgb(SNOW) * (1 - .05 * np.clip(grain(v, 3, 4), 0, 1))[:, None])
        if b.lod == 0:
            for _ in range(icicles):
                m = 1 if b.rng.random() < .5 else -1
                z = b.rng.uniform(self.z0 + .5, self.z1 - .5)
                if bare and m == bare[0] and abs(z - bare[1]) < bare[2] / 2 + .5:
                    continue
                for k in range(b.rng.integers(1, 4)):
                    p = np.array([self.x + m * (X + .32), self.ridge - (X + .3) * self.pitch - .1, z + k * .4])
                    n, r = b.rng.uniform(.5, 2.3) / (1 + k * .4), b.rng.uniform(.09, .16)
                    b.rod("snow", p, p - [0, n, 0], r, 3, ICE, r2=0, caps=False)


def pebble(b, c, r):
    w = np.arange(5) / 5 * 2 * np.pi + b.rng.uniform(0, 1)
    t = mix(STONE, SLATE, b.rng.random())
    foot = [c + [np.cos(a) * r, -.25, np.sin(a) * r * .8] for a in w]
    tip = c + [0, r * .4, 0]
    for k in range(5):
        p, q = foot[k], foot[(k + 1) % 5]
        b.face("slate", [p, tip, q], t, (p + q) / 2 - c + [0, .3, 0])


def core(b, half, z0, z1, top, inset=1.2, foot=0):
    """Something dark inside, so nobody looks through a joint and out at the other side."""
    if b.lod == 0:
        b.box("timber", (-half + inset, foot, z0 + inset), (half - inset, top, z1 - inset), .18, "y")


def joints(b, half, z0, z1, y0, y1, step, out=.75, tone=.86, thick=.62):
    """Log ends that cross at the corners of a wall, one way and then the other."""
    if b.lod:
        return
    n = max(int(round((y1 - y0) / step)), 1)
    for k in range(n):
        low, high = y0 + (y1 - y0) * k / n + .08, y0 + (y1 - y0) * (k + 1) / n - .03
        for mx in (-1, 1):
            for mz, z in ((-1, z0), (1, z1)):
                t = tone * (1 + b.off(.14))
                if k % 2:
                    b.box("timber", (mx * half, low, z + (0 if mz < 0 else -thick)), (mx * (half + out), high, z + (thick if mz < 0 else 0)), t, "x" if mx > 0 else "X")
                else:
                    b.box("timber", (mx * half - (thick if mx > 0 else 0), low, z), (mx * half + (thick if mx < 0 else 0), high, z + mz * out), t, "Z" if mz < 0 else "z")


def wall(b, kind, x0, x1, y0, y1, wins=(), doors=(), rise=0, look=None, tone=None, step=1.05, foot=None, **more):
    """One wall and all its openings. kind: logs, planks or masonry. foot: how far down it goes on."""
    wins, doors = [dict(o) for o in wins], [dict(o) for o in doors]
    if kind == "logs":  # openings begin and end on a joint
        n = max(int(round((y1 - y0) / step)), 1)
        s = (y1 - y0) / n
        r = rise / max(int(round(rise / step)), 2) if rise else 1
        snap = lambda y: y0 + round((y - y0) / s) * s if y <= y1 + s / 2 else y1 + round((y - y1) / r) * r
        for o in wins:
            top = snap(o["y"] + o["h"])
            o["y"] = snap(o["y"])
            o["h"] = top - o["y"]
    holes = [hole(o) for o in wins + doors]
    low = y0 if foot is None else foot
    if kind == "logs":
        boards(b, look or "timber", x0, x1, y0, y1, holes, rise, tone or .82, step, **more)
    elif kind == "planks":
        planks(b, look or "timber", x0, x1, y0, y1, holes, rise, tone or .82, **more)
    else:
        masonry(b, look or "lime", x0, x1, low, y1, holes, rise, tone or LIME, **more)
    with b.small():
        for o in wins:
            window(b, **o)
    for o in doors:
        door(b, **o)


def row(xs, y, w, h, **how):
    return [dict(x=x, y=y, w=w, h=h, **how) for x in xs]


def arch(x, y, w, h, n=7):
    """The outline of a round-headed opening, from the left foot over the top to the right one."""
    r = w / 2
    a = np.linspace(np.pi, 0, n)
    return [(x - r, y)] + [(x + np.cos(q) * r, y + h - r + np.sin(q) * r) for q in a] + [(x + r, y)]


def arched(b, x, y, w, h, look="lime", tone=LIME, depth=.9, fill="door", leaf=.75, band=None, steps=5, lit=False, leads="4A4F50"):
    """What goes into the square hole of an opening with a round head: the wall in its corners,
    the reveal, and a boarded door or a leaded window."""
    pts = np.array(arch(x, y, w, h, 7 if b.lod == 0 else 5))
    d = depth if b.lod == 0 else -.1
    if b.lod == 0:
        m = len(pts) // 2
        for corner, own in (((x - w / 2, y + h), pts[1:m + 1]), ((x + w / 2, y + h), pts[m:-1])):
            for p, q in zip(own[:-1], own[1:]):
                b.face(look, [(*corner, 0), (*p, 0), (*q, 0)], tone, (0, 0, -1))
        for p, q in zip(pts[:-1], pts[1:]):
            inward = np.array([x - (p[0] + q[0]) / 2, y + h * .5 - (p[1] + q[1]) / 2, 0])
            b.face(look, [(*p, 0), (*q, 0), (*q, d), (*p, d)], rgb(tone) * .86, inward)
        b.face(look, [(x - w / 2, y, 0), (x + w / 2, y, 0), (x + w / 2, y, d), (x - w / 2, y, d)], rgb(tone) * .8, (0, 1, 0))
    if band is not None:
        big = np.array(arch(x, y, w + 1.3, h + .65, len(pts) - 2))
        for k in range(len(pts) - 1):
            b.face(look, [(*big[k], -.07), (*big[k + 1], -.07), (*pts[k + 1], -.07), (*pts[k], -.07)], rgb(band) * (1 + (.06 if k % 2 else -.06)), (0, 0, -1))
    if fill == "door":
        n = 8 if b.lod == 0 else 2
        crown = lambda e: y + h - w / 2 + np.sqrt(max((w / 2) ** 2 - (e - x) ** 2, 0))
        for k in range(n):
            p, q = x - w / 2 + w * k / n, x - w / 2 + w * (k + 1) / n
            top = [(q, crown(q), d), (p, crown(p), d)]
            if b.lod:
                top = [(q, crown(q), d), ((p + q) / 2, crown((p + q) / 2), d), (p, crown(p), d)]
            b.face("timber", [(p, y, d), (q, y, d)] + top, leaf * (1 + b.off(.1)), (0, 0, -1))
        if b.lod == 0:
            b.box("timber", (x - .14, y, d - .12), (x + .14, y + h - .3, d), leaf * .7, "ZyY")
            for low in (.16, .56):
                b.box("tin", (x - w / 2 + .1, y + (h - w / 2) * low, d - .06), (x + w / 2 - .1, y + (h - w / 2) * low + .22, d), "45423E", "ZxX")
            for k in range(steps):
                b.box("slate", (x - w / 2 - .5, y - (k + 1) * .72, -1.3 - k * 1.05), (x + w / 2 + .5, y - k * .72, .1), rgb("96928A") * (1 + b.off(.07)), "yZ")
        return
    look = "glass"
    head, foot = (rgb(c) for c in ((LAMP[1], LAMP[2]) if lit else ("5F6E78", "3C464D")))
    b.face(look, [(*p, d) for p in pts], np.array([foot + (head - foot) * np.clip((p[1] - y) / h, 0, 1) for p in pts]), (0, 0, -1))
    if b.lod == 0:
        b.box("tin", (x - .07, y, d - .08), (x + .07, y + h - .1, d), leads, "ZyY")
        for k in range(1, int(h / 1.6)):
            b.box("tin", (x - w / 2, y + k * 1.6 - .04, d - .06), (x + w / 2, y + k * 1.6 + .04, d), leads, "ZxX")
        b.box("slate", (x - w / 2 - .25, y - .22, -.35), (x + w / 2 + .25, y + .02, .1), "8F8B82", "Z")


def ashlar(b, x, y0, y1, way, light="D2C5A8", dark="978663"):
    """Corner stones scratched into the plaster, cut like diamonds: the old Engadine way."""
    if b.lod == 2:
        return
    n = max(int((y1 - y0) / 1.7), 1)
    for k in range(n):
        low, high = y0 + (y1 - y0) * k / n + .06, y0 + (y1 - y0) * (k + 1) / n - .06
        w = 2.6 if k % 2 else 1.7
        a, c = sorted((x, x + way * w))
        if b.lod:
            b.face("lime", [(a, low, -.06), (a, high, -.06), (c, high, -.06), (c, low, -.06)], mix(light, dark, .5), (0, 0, -1))
            continue
        m = ((a + c) / 2, (low + high) / 2, -.05)
        r = [(a, low, -.05), (a, high, -.05), (c, high, -.05), (c, low, -.05)]
        for i, s in enumerate((.35, 0, .65, 1)):
            b.face("lime", [r[i], r[(i + 1) % 4], m], mix(light, dark, s), (0, 0, -1))


def frieze(b, x0, x1, y, h=1.1, light="D2C5A8", dark="978663"):
    """A scratched band of standing diamonds between two lines."""
    if b.lod == 2:
        return
    for low, high in ((y, y + .14), (y + h - .14, y + h)):
        b.face("lime", [(x0, low, -.05), (x0, high, -.05), (x1, high, -.05), (x1, low, -.05)], dark, (0, 0, -1))
    if b.lod:
        return
    n = int((x1 - x0) / 1.5)
    for k in range(n):
        c, r = x0 + (x1 - x0) * (k + .5) / n, (x1 - x0) / n / 2
        for m in (-1, 1):
            b.face("lime", [(c, y + .2, -.05), (c + m * r, y + h / 2, -.05), (c, y + h - .2, -.05)], mix(light, dark, .25 if m > 0 else .9), (0, 0, -1))


def awning(b, x0, x1, y, deep=4.4, drop=1.7, colors=("6B7F6C", "D8D0BE")):
    """Striped cloth on a frame, sagging a little between its ribs, with a scalloped edge."""
    n = max(int(round((x1 - x0) / (1.0 if b.lod == 0 else 4))), 2)
    m = 3 if b.lod == 0 else 1
    at = lambda k, j: np.array([x0 + (x1 - x0) * k / n, y - drop * j / m - (.22 * np.sin(np.pi * j / m) + .12 * np.sin(np.pi * ((k * 3 / n) % 1)) * j / m if b.lod == 0 else 0), -deep * j / m])
    for k in range(n):
        t = rgb(colors[k % 2]) if b.lod == 0 else mix(*colors, .5)
        for j in range(m):
            q = [at(k, j), at(k, j + 1), at(k + 1, j + 1), at(k + 1, j)]
            b.face("cloth", q[:3], t, (0, 1, -.3)), b.face("cloth", [q[0], q[2], q[3]], t, (0, 1, -.3))
            b.face("cloth", q[:3], t * .55, (0, -1, .3)), b.face("cloth", [q[0], q[2], q[3]], t * .55, (0, -1, .3))
        p, q = at(k, m), at(k + 1, m)
        hem = [p, p - [0, .7, 0], (p + q) / 2 - [0, .95, 0], q - [0, .7, 0], q]
        b.face("cloth", hem, t * .95, (0, 0, -1)), b.face("cloth", hem, t * .6, (0, 0, 1))
    if b.lod == 0:
        b.rod("tin", at(0, m), at(n, m), .09, 5, IRON)
        for e in (x0, x1):
            b.rod("tin", (e, y - 2.6, 0), (e, y - drop + .02, -deep + .05), .08, 4, IRON)


def shopfront(b, x0, x1, y0, y1, doorx, goods, frame=.62, deep=2.6, look="timber"):
    """Show windows either side of a glazed door, with a lit room and wares behind the glass."""
    h = y1 - y0
    if b.lod:
        z = -.12
        b.face(look, [(x0, y0, z), (x0, y1, z), (x1, y1, z), (x1, y0, z)], frame, (0, 0, -1))
        for p, q in ((x0 + .4, doorx - 2.2), (doorx - 1.6, doorx + 1.6), (doorx + 2.2, x1 - .4)):
            if q - p > 1:
                door = p < doorx < q
                low = y0 + (.8 if door else 1.6)
                b.face("glow", [(p, low, z - .05), (p, y1 - .6, z - .05), (q, y1 - .6, z - .05), (q, low, z - .05)], np.array([.42, .72, .72, .42]), (0, 0, -1))
                if b.lod == 1:  # what is in the window, as flat shapes before the light
                    if not door:
                        goods(b, p + .3, q - .3, y0 + 1.82)
                    middle, bar = (p + q) / 2, y0 + (h * .45 if door else h * .74)
                    for u, v, m, n in ((middle - .1, middle + .1, low, y1 - .6), (p, q, bar, bar + .2)):
                        b.face(look, [(u, m, z - .1), (u, n, z - .1), (v, n, z - .1), (v, m, z - .1)], frame, (0, 0, -1))
        return
    # The room.
    b.face("glow", [(x0, y0 + 1.5, deep), (x0, y1, deep), (x1, y1, deep), (x1, y0 + 1.5, deep)], np.array([.62, 1.0, 1.0, .62]), (0, 0, -1))
    b.face("timber", [(x0, y1, 0), (x1, y1, 0), (x1, y1, deep), (x0, y1, deep)], .5, (0, -1, 0))
    for e, way in ((x0, 1), (x1, -1)):
        b.face("timber", [(e, y0, 0), (e, y1, 0), (e, y1, deep), (e, y0, deep)], .5, (way, 0, 0))
    b.face("slate", [(x0, y0, 0), (x1, y0, 0), (x1, y0, deep), (x0, y0, deep)], "6F6A62", (0, 1, 0))
    posts = [x0 + .25, doorx - 1.95, doorx + 1.95, x1 - .25]
    for p, q in ((x0 + .4, doorx - 2.2), (doorx + 2.2, x1 - .4)):
        if q - p < 1:
            continue
        b.box(look, (p, y0 - .1, -.12), (q, y0 + 1.7, .1), frame * .92, "ZyY")  # riser
        for k in range(max(int((q - p) / 2.4), 1)):
            n = max(int((q - p) / 2.4), 1)
            u, v = p + (q - p) * k / n + .3, p + (q - p) * (k + 1) / n - .3
            b.face(look, [(u, y0 + .35, -.14), (u, y0 + 1.4, -.14), (v, y0 + 1.4, -.14), (v, y0 + .35, -.14)], frame * .72, (0, 0, -1))
        b.box("timber", (p, y0 + 1.6, -.2), (q, y0 + 1.82, deep), frame * 1.15, "Zy")
        b.box(look, ((p + q) / 2 - .1, y0 + 1.8, -.1), ((p + q) / 2 + .1, y1 - .5, .1), frame, "ZyY")
        b.box(look, (p, y0 + h * .74, -.1), (q, y0 + h * .74 + .18, .1), frame, "ZxX")
        b.face("clear", [(p, y0 + 1.8, .06), (p, y1 - .4, .06), (q, y1 - .4, .06), (q, y0 + 1.8, .06)], "A9BBC2", (0, 0, -1))
        goods(b, p + .3, q - .3, y0 + 1.82)
    for e in posts:
        b.box(look, (e - .28, y0 - .1, -.24), (e + .28, y1, .2), frame * 1.05, "ZyY")
    b.box(look, (x0 - .2, y1 - .5, -.3), (x1 + .2, y1 + .1, .1), frame * 1.1, "Z")
    # The door stands back a step.
    x, z = doorx, .9
    ring(b, look, (x - 1.7, x + 1.7, y0, y1 - .4), (x - 1.15, x + 1.15, y0 + 1.6, y1 - 1.6), z, frame * .95)
    b.face(look, [(x - 1.15, y0, z - .02), (x - 1.15, y0 + 1.6, z - .02), (x + 1.15, y0 + 1.6, z - .02), (x + 1.15, y0, z - .02)], frame * .85, (0, 0, -1))
    b.face("clear", [(x - 1.15, y0 + 1.6, z + .03), (x - 1.15, y1 - 1.6, z + .03), (x + 1.15, y1 - 1.6, z + .03), (x + 1.15, y0 + 1.6, z + .03)], "A9BBC2", (0, 0, -1))
    b.box("tin", (x + 1.25, y0 + 2.7, z - .3), (x + 1.4, y0 + 4.2, z), "8A8378", "Z")
    for k in range(4):
        b.box("slate", (x - 2.0, y0 - (k + 1) * .72, -1.4 - k * 1.05), (x + 2.0, y0 - k * .72, .1), rgb("96928A") * (1 + b.off(.07)), "yZ")


def flat(b, x, y, w, h, tone):
    """One of the wares from far off."""
    b.face("goods", [(x - w / 2, y, -.2), (x - w / 2, y + h, -.2), (x + w / 2, y + h, -.2), (x + w / 2, y, -.2)], tone, (0, 0, -1))


def bread(b, x0, x1, y):
    if not b.lod:
        b.box("wood", (x0, y + 1.7, 1.2), (x1, y + 1.85, 2.2), "6B5138", "ZxX")
    for shelf, z in ((y, .9), (y + 1.85, 1.7)):
        e = x0 + .5
        while e < x1 - .4:
            r, tone = b.rng.uniform(.34, .5), mix("8F6236", "B98A52", b.rng.random())
            if b.lod:
                flat(b, e, shelf, r * 1.9, r, tone)
            else:
                with b.at(e, shelf, z + b.off(.15), b.rng.uniform(0, 90)):
                    b.lathe("goods", [(r * .8, 0), (r, r * .45), (r * .55, r * .95), (0, r * 1.05)], 6, tone)
            e += r * 2 + .15


def cheese(b, x0, x1, y):
    if not b.lod:
        b.box("wood", (x0, y + 1.8, 1.1), (x1, y + 1.95, 2.3), "6B5138", "ZxX")
    for shelf, z in ((y, 1.0), (y + 1.95, 1.7)):
        e = x0 + .7
        while e < x1 - .5:
            r, high = b.rng.uniform(.5, .72), b.rng.integers(1, 3)
            for k in range(high):
                tone = mix("B5894C", "8E6A3E", b.rng.random())
                if b.lod:
                    flat(b, e, shelf + k * .46, r * 2, .43, tone)
                else:
                    b.rod("goods", (e, shelf + k * .46, z), (e, shelf + k * .46 + .43, z), r, 9, tone)
            e += r * 2 + .3


def skis(b, x0, x1, y):
    e = x0 + .4
    while e < x1 - .3:
        t = ("8A3B36", "3E5468", "C9C2B2", "4F6350", "B08A48")[b.rng.integers(5)]
        if b.lod:
            flat(b, e + .3, y, .56, 3.9, t)
        for s in () if b.lod else (0, .34):
            b.box("goods", (e + s, y, 1.1), (e + s + .26, y + 3.9 + b.off(.3), 1.2), t)
        e += b.rng.uniform(1.0, 1.7)
    for k in range(0 if b.lod else max(int((x1 - x0) / 1.8), 1)):
        c = x0 + .8 + k * 1.8
        b.box("goods", (c - .28, y, .35), (c + .28, y + .3, .95), "3A3D42")
        b.box("goods", (c - .24, y + .3, .6), (c + .24, y + .95, .95), ("8A3B36", "3E5468", "4B4F55")[k % 3])


# ----------------------------------------------------------------------- plans

WHITE = dict(trim="lime", trimtone="CFC9BB", reveal="timber", revealtone=.6, depth=.4, casing=.3)
DEEPSET = dict(trim="wood", trimtone="7A6857", reveal="lime", revealtone="A19C90", depth=1.0, casing=0, sill=("slate", "8E8A80"))
RENDER = dict(trim="lime", trimtone="D3CDBF", reveal="lime", revealtone="CFC8B8", depth=.75, casing=0, sill=("slate", "97938A"))


def walser(lod, timber="7C5840", seed=1, gallery=1, H=14, z0=-16, z1=16, back=6, floors=2, bare=(-1, 7, 13)):
    """A tall narrow house of the high valleys: squared larch logs, burnt dark by the sun, on a
    rubble ground floor, under slabs of stone. The kitchen at the back is walled to the eaves."""
    b = Build(lod, seed, timber=timber)
    base = 8.6
    levels = [base + 8 * k for k in range(floors)]
    eave = base + 8 * floors - .2
    r = Roof(H, z0, z1, eave, .52, over=4.2, ends=(4.6, 3))
    core(b, H, z0, z1, eave)
    with side(b, "front", H, z0, z1):
        wall(b, "masonry", -H, H, 0, base, row([H * .6], 3.4, 2.4, 2.4, **DEEPSET) + row([-H * .67], 3.4, 2.2, 2.2, **DEEPSET), [dict(x=0, y=0, w=4.4, h=6.4, trim="wood", trimtone="77644F", leaf="wood", leaftone="6F5843", glazed=False, depth=.7, steps=6)], look="stone", tone="A8A398", foot=DEEP)
        sets = ([-7.2, -3.4, .4, 7.4], [-6.4, 0, 3.7, 7.4], [-5, 0, 5])
        for k, y in enumerate(levels):
            top = eave if k == floors - 1 else levels[k + 1]
            wins = row([x * H / 14 for x in sets[(k + seed) % 3 if floors == 1 else k]], y + 2.5, 2.5, 3.3, **{**WHITE, "drape": (.3, .42)[k % 2]})
            if k == 1:
                wins[1]["lit"] = True
            attic = row([-1.7, 1.7], eave + 2.1, 2.0, 2.4, **WHITE) if k == floors - 1 else []
            wall(b, "logs", -H, H, y, top, wins + attic, rise=r.rise if attic else 0)
            # The sill beam of each floor, notched along its lower edge.
            b.box("timber", (-H - .3, y - .45, -.5), (H + .3, y + .45, .1), .8, "Z", long=8 if lod == 0 else 0)
            if lod == 0:
                n = int(H * 1.35)
                for q in range(n):
                    e = -H + .7 + q * (2 * H - .7) / n
                    b.box("timber", (e, y - .75, -.42), (e + .7, y - .44, .1), .66, "ZY")
        quoins(b, -H, -5, base - .4, 1)
        quoins(b, H, -5, base - .4, -1)
    mid = (z0 + z1) / 2
    for name, m in (("right", 1), ("left", -1)):
        with side(b, name, H, z0, z1):
            e = m * (back - mid)  # where the logs meet the kitchen's wall
            far = (z1 - z0) / 2
            a, c = (-far, e) if m > 0 else (e, far)
            k, l = (e, far) if m > 0 else (-far, e)
            w = c - a
            wall(b, "masonry", a, c, 0, base, row([(a + c) / 2 - w * .22, (a + c) / 2 + w * .24], 3.8, 2.2, 2.2, **DEEPSET), look="stone", tone="A29D92", foot=DEEP)
            wall(b, "masonry", k, l, 0, eave, row([(k + l) / 2], base + 3.4, 1.9, 2.6, **{**DEEPSET, "depth": 1.2}), tone="CFC8BA", foot=DEEP)
            for q, y in enumerate(levels):
                top = eave if q == floors - 1 else levels[q + 1]
                own = m == gallery and q == floors - 1
                wall(b, "logs", a, c, y, top, row([(a + c) / 2 + w * f for f in ((-.24, .2) if q == 0 or own else (0,))], y + 2.5, 2.5, 3.3, **WHITE))
                if own:  # a gallery under the eaves
                    balcony(b, a + 1.2, c - .6, y + .3, 3.2, kind="plain", tone=.66, posts=lambda x: eave - .8, joists=6)
            if m != gallery:
                firewood(b, a + 1.5, a + min(13, w * .6), .2, 5.4)
    with side(b, "back", H, z0, z1):
        wall(b, "masonry", -H, H, 0, eave, row([-6, 6], base + 3, 2.2, 2.8, **DEEPSET) + row([0], base + 10, 2.2, 2.8, **DEEPSET), [dict(x=-3.2, y=0, w=3.4, h=6.6, trim="wood", trimtone="77644F", leaf="wood", leaftone="6F5843", glazed=False, depth=.9)], rise=r.rise, tone="CBC4B6", foot=DEEP)
        quoins(b, -H, -5, eave - 2, 1)
        quoins(b, H, -5, eave - 2, -1)
        firewood(b, 1.5, H - 2, .2, 4.6)
    joints(b, H, z0, back, base + .5, eave - 1, 1.05)
    cx, cz = 4.6, z1 - 5.5
    chimney(b, cx, cz, 3.4, 3.0, r.under(cx) - 1, r.ridge + 2.8)
    r.build(b)
    r.snow(b, 1.8, melt=[(cx, cz, 2.5)], bare=bare, seed=seed)
    return b.pieces(moss=.35, sun=.3)


def tyrol(lod, timber="8A6446", paint="55684F", seed=3, H=20, z0=-20, z1=28, barn=8, plaster=LIME, bell=True, pots=True):
    """A broad farmhouse of the lower valleys, dwelling and barn under one low roof: limewashed
    below, timber above, balconies across the gable under very deep eaves."""
    b = Build(lod, seed, timber=timber, paint=paint)
    base, eave = 9.6, 18.4
    f = H / 20
    farm = barn < z1 - 2  # the back part is a barn
    r = Roof(H, z0, z1, eave, .37, over=5.2, ends=(6.6, 3.4))
    core(b, H, z0, z1, eave)
    low = dict(RENDER, w=2.9, h=3.9, shut=.95, rows=3)
    high = dict(WHITE, w=2.8, h=4.1, shut=.95, rows=3)
    with side(b, "front", H, z0, z1):
        holes = [dict(low, x=x, y=2.9) for x in (-14.6 * f, -7.6 * f, 8.2 * f, 14.9 * f)]
        masonry(b, "lime", -H, H, DEEP, base, [hole(o) for o in holes] + ([(-2.4, 2.4, .3, 8.0)] if lod == 0 else []), tone=plaster)
        with b.small():
            for o in holes:
                window(b, **o)
        arched(b, 0, .3, 4.8, 7.7, tone=plaster, band="B8AE9A", leaf=.7, depth=.8)
        wall(b, "logs", -H, H, base, eave, [dict(high, x=x, y=base + 2.6, lit=k == 1) for k, x in enumerate((-14.6 * f, -7.6 * f, 7.6 * f, 14.6 * f))], [dict(x=0, y=base + .4, w=3.4, h=6.6, trimtone=.62, leaf="timber", leaftone=.75, steps=0, depth=.4)], rise=0)
        rise = r.rise
        attic = [dict(WHITE, x=x, y=eave + 1.6, w=2.2, h=2.9) for x in (-4.6, 4.6)]
        planks(b, "timber", -H, H, eave, eave + .02, [hole(o) for o in attic] + [(-1.5, 1.5, eave, eave + 5.2)], rise, tone=.8)
        with b.small():
            for o in attic:
                window(b, **o)
            door(b, 0, eave, 3.0, 5.2, trimtone=.62, leaf="timber", leaftone=.7, steps=0, depth=.3)
        b.box("timber", (-H - .2, eave - .4, -.45), (H + .2, eave + .3, .05), .8, "Z", long=8 if lod == 0 else 0)
        balcony(b, -H - .2, H + .2, base + .3, 4.2, kind="waist", tone=.78, pots=pots, posts=(lambda x: r.under(x) - .9) if lod == 0 else None)
        balcony(b, -8.6, 8.6, eave - .1, 3.4, kind="vase", tone=.74, pots=pots, under=False)
    mid = (z0 + z1) / 2
    for name, m in (("right", 1), ("left", -1)):
        with side(b, name, H, z0, z1):
            e, far = m * (barn - mid), (z1 - z0) / 2
            a, c = (-far, e) if m > 0 else (e, far)
            k, l = (e, far) if m > 0 else (-far, e)
            wall(b, "masonry", a, c, 0, base, [dict(low, x=(a + c) / 2 + x, y=2.9, plain=True) for x in (-8, 0, 8)], tone=plaster, foot=DEEP)
            wall(b, "logs", a, c, base, eave, [dict(high, x=(a + c) / 2 + x, y=base + 2.6, plain=True) for x in (-6, 5)])
            if not farm:
                continue
            # The barn: rubble for the beasts, boards for the hay.
            big = dict(x=(k + l) / 2 + m * 1, y=.2, w=7.6, h=8.4, trimtone=.6, leaf="timber", leaftone=.68, glazed=False, steps=0, depth=.6) if m > 0 else None
            wall(b, "masonry", k, l, 0, base - 1.4, row([(k + l) / 2 - 5, (k + l) / 2 + 5], 3.6, 2.4, 1.8, **DEEPSET) if m < 0 else (), look="lime", tone="C9C1B1", foot=DEEP)
            wall(b, "planks", k, l, base - 1.4, eave, tone=.86)
            if big:
                with b.at(z=-.5):
                    door(b, **{**big, "depth": .1})
                    if lod == 0:
                        b.box("timber", (big["x"] - .2, .2, -.12), (big["x"] + .2, 8.6, .1), .5, "ZyY")
            else:
                firewood(b, a + 1, a + 9, .2, 5)
    with side(b, "back", H, z0, z1):
        if not farm:
            wall(b, "masonry", -H, H, 0, base, [dict(low, x=x, y=2.9, plain=True) for x in (-9, 0, 9)], tone=plaster, foot=DEEP)
            wall(b, "logs", -H, H, base, eave, [dict(high, x=x, y=base + 2.6, plain=True) for x in (-9, 9)], rise=rise)
        else:
            wall(b, "masonry", -H, H, 0, base - 1.4, row([-12, -4, 4, 12], 3.6, 2.4, 1.8, **DEEPSET), look="lime", tone="C9C1B1", foot=DEEP)
            wall(b, "planks", -H, H, base - 1.4, eave, rise=rise, tone=.86)
            with b.at(z=-.2):
                door(b, 0, base + .6, 7, 7.6, trimtone=.55, leaf="timber", leaftone=.64, glazed=False, steps=0, depth=.1)
    joints(b, H, z0, barn, base + .4, eave - .9, 1.05, out=.6)
    cx, cz = -5.5, 1
    chimney(b, cx, cz, 3.2, 3.2, r.under(cx) - 1, r.ridge + 3)
    r.build(b, cover="shingle", tone="7B7268", purlins=(0, .36, .7, 1), stones=True, timber=.6)
    melt = [(cx, cz, 2.5)]
    if bell and lod < 2:
        turret(b, 0, z0 + 3.5, r.ridge)
        melt.append((0, z0 + 3.5, 1.6))
    r.snow(b, 1.7, melt=melt, seed=seed)
    return b.pieces(moss=.55, sun=.1)


def turret(b, x, z, y, s=1.25, tall=4.6, tone="6F655A"):
    """A bell under its own small roof, riding on the ridge."""
    for mx in (-1, 1):
        for mz in (-1, 1):
            b.box("timber", (x + mx * s - .2, y - 1, z + mz * s - .2), (x + mx * s + .2, y + tall, z + mz * s + .2), .8, "yY")
    b.box("timber", (x - s - .1, y - 1, z - s - .1), (x + s + .1, y + 1.5, z + s + .1), .7, "y")
    top, w = y + tall, s + .75
    tip = (x, top + 3.6, z)
    ring_ = [(x - w, top, z - w), (x + w, top, z - w), (x + w, top, z + w), (x - w, top, z + w)]
    for k in range(4):
        p, q = np.array(ring_[k]), np.array(ring_[(k + 1) % 4])
        out = (p + q) / 2 - [x, top, z]
        b.face("shingle", [p, tip, q], np.array([rgb(tone) * .85, rgb(tone), rgb(tone) * .85]), out + [0, 1, 0])
    b.face("timber", ring_, .5, (0, -1, 0))
    if b.lod == 0:
        with b.at(x, y + 2.1, z):
            b.lathe("tin", [(.62, 0), (.5, .35), (.36, 1.0), (.2, 1.3), (0, 1.35)], 7, "7A6A48")
        b.rod("tin", tip, (x, top + 5, z), .06, 4, IRON)


def engadine(lod, seed=5, plaster="DDCDAE", timber="7A6048", paint="6B5A48", H=16.5, z0=-17, z1=19, mirror=1, oriel=True):
    """Metre-thick limewashed walls under a shallow stone roof, windows sunk in funnels, a gate wide
    enough for the hay cart, and ornament scratched into the plaster."""
    b = Build(lod, seed, timber=timber, paint=paint)
    eave = 20.5
    r = Roof(H, z0, z1, eave, .44, over=2.0, ends=(2.0, 1.4))
    core(b, H, z0, z1, eave, inset=2.4)
    deep = dict(trim="wood", trimtone="CFC8BA", reveal="lime", revealtone=mix(plaster, "FFFFFF", .25), depth=1.7, casing=0, flare=1.0, sill=("slate", "8E897E"), rows=2)
    M, f, long = mirror, H / 16.5, (z1 - z0) / 2
    with side(b, "front", H, z0, z1):
        gate = (-7.8 * M * f, .3, 7.6, 8.8)
        wins = [dict(deep, x=3.2 * M * f, y=4.2, w=2.0, h=2.6), dict(deep, x=10.4 * M * f, y=4.0, w=2.4, h=3.0)]
        wins += [dict(deep, x=x * M * f, y=13.6, w=2.3, h=3.2, lit=k == 0) for k, x in enumerate((-10.6, -4.2, 2.6) if oriel else (-10.6, -4.2, 2.6, 10))]
        wins += [dict(deep, x=x, y=21.8, w=1.7, h=2.2, flare=.7) for x in (-3.2, 3.2)]
        masonry(b, "lime", -H, H, DEEP, eave, [hole(o) for o in wins] + ([(gate[0] - 3.8, gate[0] + 3.8, .3, 9.1)] if lod == 0 else []), r.rise, tone=plaster)
        with b.small():
            for o in wins:
                window(b, **o)
                if lod < 2 and o["y"] > 12:
                    h = hole(o)
                    ring(b, "lime", (h[0] - .7, h[1] + .7, h[2] - .6, h[3] + .9), (h[0] - .1, h[1] + .1, h[2] - .1, h[3] + .1), -.05, "A89C86")
        arched(b, gate[0], gate[1], gate[2], gate[3], tone=plaster, depth=1.3, band="A89C86", leaf=.9)
        ashlar(b, -H, .6, eave - .3, 1), ashlar(b, H, .6, eave - .3, -1)
        frieze(b, -H + 2.8, H - 2.8, 10.6)
        if oriel:
            bay(b, 9.6 * M * f, 11.9, 5.6, 7.0, plaster)
        if lod == 0:  # a bench by the gate
            b.box("wood", (1.2 * M - 2.6, 1.7, -1.5), (1.2 * M + 2.6, 1.95, -.2), "8A7862")
            for e in (-2.1, 2.1):
                b.box("slate", (1.2 * M + e - .3, -2, -1.3), (1.2 * M + e + .3, 1.7, -.3), "8E8A80", "yY")
    for name in ("right", "left"):
        with side(b, name, H, z0, z1):
            wins = [dict(deep, x=x * long / 18, y=y, w=2.1, h=2.8) for x, y in ((-10, 13.6), (-1, 13.6), (9, 13.6), (-9, 4.2), (6, 4.2))]
            wall(b, "masonry", -long, long, 0, eave, wins, tone=plaster, foot=DEEP)
            ashlar(b, -long, .6, eave - .3, 1), ashlar(b, long, .6, eave - .3, -1)
            frieze(b, 2.8 - long, long - 2.8, 10.6)
    with side(b, "back", H, z0, z1):
        wall(b, "masonry", -H, H, 0, eave, [dict(deep, x=x, y=y, w=2.0, h=2.6) for x, y in ((-9, 13.6), (0, 13.6), (9, 13.6), (8, 4.4))], [dict(x=-5, y=.2, w=3.6, h=6.8, trim="wood", trimtone="7A6857", leaf="wood", leaftone="6F5843", depth=1.2, glazed=False)], rise=r.rise, tone=plaster, foot=DEEP)
    chimney(b, 5, 6, 4, 3.4, r.under(5) - 1, r.ridge + 3.4, tone=plaster)
    r.build(b, purlins=(0, .52, 1), barge=.62, guard=True)
    r.snow(b, 1.8, melt=[(5, 6, 2.8)], bare=(1, -8, 11), seed=seed)
    return b.pieces(moss=.45)


def bay(b, x, y, w, h, plaster, deep=2.4):
    """An oriel: three narrow windows leaning out over the street on a tapered foot."""
    k = w / 2
    s = 1.5
    foot = [(x - k, 0), (x - k + s, -deep), (x + k - s, -deep), (x + k, 0)]
    for p, q in zip(foot[:-1], foot[1:]):
        out = np.array([q[1] - p[1], 0, p[0] - q[0]])
        out = out if out[2] < 0 or abs(out[2]) < 1e-6 else -out
        if out @ np.array([(p[0] + q[0]) / 2 - x, 0, (p[1] + q[1]) / 2]) < 0:
            out = -out
        a, c = np.array([p[0], y, p[1]]), np.array([q[0], y, q[1]])
        up = lambda e, v: e + [0, v, 0]
        b.face("lime", [a, up(a, 1.6), up(c, 1.6), c], plaster, out)
        b.face("lime", [up(a, 5.2), up(a, h), up(c, h), up(c, 5.2)], plaster, out)
        inset = lambda t: a + (c - a) * t
        for t0, t1 in ((0, .16), (.84, 1)):
            b.face("lime", [up(inset(t0), 1.6), up(inset(t0), 5.2), up(inset(t1), 5.2), up(inset(t1), 1.6)], plaster, out)
        n = out / np.linalg.norm(out)
        e, g = inset(.16) - n * .2, inset(.84) - n * .2
        b.face("glass", [up(e, 1.6), up(e, 5.2), up(g, 5.2), up(g, 1.6)], np.array([rgb(DAY[2]), rgb(DAY[0]), rgb(DAY[0]), rgb(DAY[2])]), out)
        if b.lod == 0:
            b.beam("lime", up((e + g) / 2, 1.6), up((e + g) / 2, 5.2), .2, .3, "CFC8BA", up=out, skip="zZ")
            b.beam("lime", up(e, 3.6), up(g, 3.6), .2, .16, "CFC8BA", skip="zZ")
        tip = np.array([x + (p[0] - x) * .3, y - 2.6, 0]), np.array([x + (q[0] - x) * .3, y - 2.6, 0])
        b.face("lime", [tip[0], a, c, tip[1]], rgb(plaster) * .85, out + [0, -1.5, 0])
        o = 1.12
        lip = [np.array([x + (f[0] - x) * o, y + h, f[1] * o]) for f in (p, q)]
        crown = np.array([x, y + h + 2.4, 0])
        b.face("slate", [lip[0], crown, lip[1]], SLATE, out + [0, 2, 0])
        b.face("lime", [a + [0, h, 0], lip[0], lip[1], c + [0, h, 0]], rgb(plaster) * .6, (0, -1, 0))


def inn(lod, seed=7, plaster="DDD6C6", timber="76543B", paint="7A4238", H=22, z0=-17, z1=19):
    """The big house of the village: vaulted ground floor, two floors of rooms behind balconies, a
    boarded gable."""
    b = Build(lod, seed, timber=timber, paint=paint)
    base, first, eave = 10.6, 19.6, 28.4
    r = Roof(H, z0, z1, eave, .42, over=5.4, ends=(6.2, 4))
    core(b, H, z0, z1, eave)
    room = dict(RENDER, w=2.9, h=4.3, shut=.95, rows=3)
    with side(b, "front", H, z0, z1):
        arcs = [(-16.6, 1.8, 4.2, 6.6), (-10, 1.8, 4.2, 6.6), (10, 1.8, 4.2, 6.6), (16.6, 1.8, 4.2, 6.6)]
        holes = [(x - w / 2, x + w / 2, y, y + h) for x, y, w, h in arcs] + [(-3, 3, .3, 8.6)]
        masonry(b, "lime", -H, H, DEEP, base, holes if lod == 0 else [], tone=plaster)
        for k, (x, y, w, h) in enumerate(arcs):
            arched(b, x, y, w, h, tone=plaster, fill="glass", band="B3A893", lit=k in (1, 2), depth=.8)
        arched(b, 0, .3, 6, 8.3, tone=plaster, band="B3A893", leaf=.85, depth=1.0)
        wall(b, "masonry", -H, H, base, first, [dict(room, x=x, y=base + 2.4, plain=True) for x in (-18, -10.8, -3.6, 3.6, 10.8, 18)], tone=plaster)
        wall(b, "logs", -H, H, first, eave, [dict(WHITE, x=x, y=first + 2.4, w=2.9, h=4.3, rows=3, shut=.95, lit=x == 18) for x in (-18, -10.8, -3.6, 3.6, 10.8, 18)])
        rise = r.rise
        attic = [dict(WHITE, x=x, y=eave + 1.8, w=2.4, h=3.2) for x in (-7, 0, 7)]
        planks(b, "timber", -H, H, eave, eave + .02, [hole(o) for o in attic], rise, tone=.8)
        with b.small():
            for o in attic:
                window(b, **o)
        b.box("timber", (-H - .2, eave - .4, -.45), (H + .2, eave + .3, .05), .8, "Z")
        balcony(b, -H + 1.6, H - 1.6, base + .2, 4.0, kind="vase", tone=.8, joists=7)
        balcony(b, -H + 1.6, H - 1.6, first + .2, 4.0, kind="vase", tone=.8, joists=7, posts=None)
    for name in ("right", "left"):
        with side(b, name, H, z0, z1):
            wall(b, "masonry", -18, 18, 0, base, [dict(room, x=x, y=3.2, shut=0, plain=True) for x in (-12, -4, 4, 12)], tone=plaster, foot=DEEP)
            wall(b, "masonry", -18, 18, base, first, [dict(room, x=x, y=base + 2.4, plain=True) for x in (-12, -4, 4, 12)], tone=plaster)
            wall(b, "logs", -18, 18, first, eave, [dict(WHITE, x=x, y=first + 2.4, w=2.9, h=4.3, rows=3, shut=.95, plain=True) for x in (-12, -4, 4, 12)])
    with side(b, "back", H, z0, z1):
        wall(b, "masonry", -H, H, 0, first, [dict(room, x=x, y=y, shut=0, plain=True) for y in (3.2, base + 2.4) for x in (-15, -5, 5, 15)], tone=plaster, foot=DEEP)
        wall(b, "logs", -H, H, first, eave, [dict(WHITE, x=x, y=first + 2.4, w=2.9, h=4.0, plain=True) for x in (-15, -5, 5, 15)], rise=rise)
    chimney(b, 7, 2, 4.2, 3.4, r.under(7) - 1, r.ridge + 3.4)
    chimney(b, -9, 9, 3.2, 3.2, r.under(9) - 1, r.ridge + 1.6)
    r.build(b, purlins=(0, .34, .68, 1), tone="565A60")
    r.snow(b, 1.9, melt=[(7, 2, 2.9), (-9, 9, 2.5)], seed=seed, cells=3.2)
    return b.pieces(moss=.35)


def shop(lod, seed=9, goods=bread, cloth=("6B7F6C", "D8D0BE"), timber="8A6446", paint="5B6B58", plaster=LIME, H=11.5, z0=-12, z1=13, doorx=0, upper="logs", eaves=False, pitch=.62):
    """A shop with rooms over it. eaves: the long side with the eaves looks at the street, not the gable."""
    b = Build(lod, seed, timber=timber, paint=paint)
    base, eave = 9.8, 18.2
    with b.at(turn=90 if eaves else 0):
        r = Roof(H, z0, z1, eave, pitch, over=3.4, ends=(3.8, 2.8))
        core(b, H, z0, z1, eave, inset=3.4 if lod == 0 else 1.2, foot=base)
        rise = r.rise
        front = "right" if eaves else "front"
        kind = dict(WHITE, w=2.7, h=3.9, shut=.95) if upper == "logs" else dict(RENDER, w=2.7, h=3.9, shut=.95)
        for name in SIDES:
            with side(b, name, H, z0, z1):
                w = H if name in ("front", "back") else (z1 - z0) / 2
                gable = rise if name in ("front", "back") else 0
                attic = [dict(kind, x=0, y=eave + 1.9, w=2.2, h=2.8, shut=0)] if gable else []
                if name == front:
                    a, c = -w + 1.4, w - 1.4
                    masonry(b, "lime", -w, w, DEEP, base, [(a, c, .3, 8.0)] if lod == 0 else [], tone=plaster)
                    shopfront(b, a, c, .3, 8.0, doorx, goods, look="paint", frame=.9)
                    b.box("timber", (a - .4, 8.2, -.42), (c + .4, 9.5, .05), .6, "Z")  # the board its name goes on
                    awning(b, a - .2, c + .2, 8.15, colors=cloth)
                    xs = (-w * .55, 0, w * .55) if w > 11.6 else (-w * .45, w * .45)
                else:
                    wall(b, "masonry", -w, w, 0, base, [dict(RENDER, x=x, y=3.4, w=2.4, h=3.2) for x in (-w * .45, w * .45)], tone=plaster, foot=DEEP)
                    xs = (-w * .45, w * .45)
                wall(b, upper, -w, w, base, eave, [dict(kind, x=x, y=base + 2.4, box=name == front and not gable) for x in xs] + attic, rise=gable, **({"tone": plaster} if upper == "masonry" else {}))
                if upper != "masonry":
                    b.box("timber", (-w - .1, base - .4, -.35), (w + .1, base + .4, .05), .75, "Z")
        chimney(b, 4, 4, 2.8, 2.8, r.under(4) - 1, r.ridge + 2.4)
        r.build(b, guard=True)
        r.snow(b, 1.6, melt=[(4, 4, 2.3)], seed=seed)
    return b.pieces(moss=.35)


def barn(lod, seed=11, timber="7F6A56", H=13, z0=-14, z1=14):
    """A stable of rubble with a hay loft of round logs laid with gaps, so the hay can breathe."""
    b = Build(lod, seed, timber=timber)
    base, eave = 8.2, 18.2
    r = Roof(H, z0, z1, eave, .5, over=3.8, ends=(4.4, 3.2))
    core(b, H, z0, z1, base - .5)
    if lod == 0:  # hay, seen through the gaps
        b.box("cloth", (-H + .8, base, z0 + .8), (H - .8, eave - 1.5, z1 - .8), "7D6F48", "y")
    rise = r.rise
    for name in SIDES:
        with side(b, name, H, z0, z1):
            w = H if name in ("front", "back") else (z1 - z0) / 2
            gable = name in ("front", "back")
            doors = [dict(x=-3.6, y=0, w=4.0, h=6.4, trim="wood", trimtone="6E5F50", leaf="wood", leaftone="75604A", glazed=False, depth=.8, steps=3)] if name == "front" else []
            wall(b, "masonry", -w, w, 0, base, row([5.4] if name == "front" else [-w * .5, w * .5], 3.8, 2.4, 1.6, **DEEPSET), doors, look="stone", tone="98938A", foot=DEEP)
            loft = (-3.4, 3.4, base + .6, base + 8.2) if gable else None
            logs(b, -w, w, base, eave, loft if name == "front" else None)
            if gable:
                planks(b, "timber", -w, w, eave, eave + .02, (), rise, tone=.74, wide=1.3)
                b.box("timber", (-w - .5, eave - .4, -.5), (w + .5, eave + .35, .1), .8, "Z")
            if name == "front":
                with b.at(z=-.35):
                    door(b, 0, base + .6, 6.4, 7.4, trimtone=.66, leaf="timber", leaftone=.7, glazed=False, steps=0, depth=.1)
                    if lod == 0:
                        for m in (-1, 1):
                            b.beam("timber", (m * .3, base + 1.0, -.06), (m * 2.9, base + 7.4, -.06), .5, .14, .55, up=(0, 0, 1))
            if name == "left":
                firewood(b, -w + 1, w - 6, .2, 4.4)
    joints(b, H, z0, z1, base + .2, eave, 1.25, out=1.0, thick=.8)
    r.build(b, cover="shingle", tone="7A7166", stones=True, gutter=False, guard=False, timber=.62)
    r.snow(b, 1.8, bare=(1, 4, 12), seed=seed)
    return b.pieces(moss=.7)


def logs(b, x0, x1, y0, y1, gap=None, step=1.25, r=.5, tone=.84):
    """Round logs with a hand's breadth between them."""
    if b.lod:
        return boards(b, "timber", x0, x1, y0, y1, tone=tone * .86)
    n = int(round((y1 - y0) / step))
    a = np.radians([-80, -25, 25, 80])
    for k in range(n):
        y = y0 + (y1 - y0) * (k + .5) / n
        spans = [(x0, x1)] if not gap or not gap[2] < y < gap[3] else [(x0, gap[0]), (gap[1], x1)]
        t = tone * (1 + b.off(.12))
        for p, q in spans:
            xs = np.linspace(p, q, max(int((q - p) / 9), 1) + 1)
            v = np.array([(x, y + np.sin(w) * r, r - .1 - np.cos(w) * r) for x in xs for w in a])
            nn = np.array([(0, np.sin(w), -np.cos(w)) for x in xs for w in a])
            f = [t_ for i in range(len(xs) - 1) for j in range(3) for t_ in ((i * 4 + j, i * 4 + j + 1, i * 4 + j + 5), (i * 4 + j, i * 4 + j + 5, i * 4 + j + 4))]
            b.add("timber", v, np.array(f), t, nn)


def stadel(lod, seed=13, timber="6E503B", H=8, z0=-8.5, z1=8.5):
    """A granary on stone discs, so no mouse gets at the bread. Black with age."""
    b = Build(lod, seed, timber=timber)
    foot, base, eave = 4.4, 7.0, 16.6
    for name in SIDES:
        with side(b, name, H - .4, z0 + .4, z1 - .4):
            w = (H if name in ("front", "back") else (z1 - z0) / 2) - .4
            wall(b, "logs", -w, w, -.2, foot, tone=.8, doors=[dict(x=-2, y=-.2, w=2.8, h=3.9, trimtone=.6, leaf="timber", leaftone=.62, glazed=False, steps=0, depth=.3)] if name == "front" else ())
            wall(b, "masonry", -w - .3, w + .3, DEEP, -.2, look="stone", tone="8F8B82")
    for x in (-H + 1.4, H - 1.4):
        for z in (z0 + 1.4, 0, z1 - 1.4):
            if lod == 2:
                continue
            with b.at(x, foot, z):
                b.lathe("timber", [(.55, 0), (.36, 1.75)], 6 if lod == 0 else 4, .8, soft=lod == 0)
                b.lathe("slate", [(1.45, 1.75), (1.6, 2.0), (1.5, 2.3), (0, 2.35)] if lod == 0 else [(1.5, 1.75), (1.5, 2.3)], 9 if lod == 0 else 5, "8C897F", soft=False)
                b.face("slate", [(np.cos(a) * 1.45, 1.75, np.sin(a) * 1.45) for a in np.arange(9) / 9 * 2 * np.pi], "6B6860", (0, -1, 0))
    b.box("timber", (-H + .4, foot - .3, z0 + .4), (H - .4, foot, z1 - .4), .5, "y")
    b.box("timber", (-H - .1, base - .3, z0 - .1), (H + .1, base + .35, z1 + .1), .62, "")
    core(b, H, z0, z1, eave, inset=.9, foot=base + .4)
    r = Roof(H, z0, z1, eave, .5, over=3.0, ends=(3.6, 2.6))
    for name in SIDES:
        with side(b, name, H, z0, z1):
            w = H if name in ("front", "back") else (z1 - z0) / 2
            gable = r.rise if name in ("front", "back") else 0
            wall(b, "logs", -w, w, base + .3, eave, rise=gable, tone=.84, doors=[dict(x=0, y=base + .5, w=3, h=5.6, trimtone=.6, leaf="timber", leaftone=.66, glazed=False, steps=0, depth=.3)] if name == "front" else ())
            if name == "front":
                b.box("timber", (-H + .4, base - .1, -3), (H - .4, base + .15, 0), .7, "Z")
                if lod == 0:  # a ladder to it
                    for m in (-1, 1):
                        b.beam("timber", (4 + m * .8, -2.5, -5.6), (4 + m * .8, base + 1, -2.8), .24, .3, .8)
                    for k in range(9):
                        f = k / 9
                        b.beam("timber", (3.2, -2 + 9.4 * f, -5.45 + 2.75 * f), (4.8, -2 + 9.4 * f, -5.45 + 2.75 * f), .22, .22, .75, skip="zZ")
    joints(b, H, z0, z1, base + .4, eave, 1.05, out=.95)
    r.build(b, gutter=False, guard=False, purlins=(0, .5, 1))
    r.snow(b, 1.6, seed=seed, cells=2.2)
    return b.pieces(moss=.6, sun=.4)


def spire(b, x, z, y, w, tall, tone="6A635B", flare=1.25):
    """An eight-sided shingled spire on a square tower: flared at the foot, needle-thin above."""
    turn = np.pi / 8
    n = 8 if b.lod < 2 else 4
    a = np.arange(n) / n * 2 * np.pi + (turn if n == 8 else np.pi / 4)
    # Its foot is square like the tower and turns into eight sides over the first few feet.
    square = np.array([np.array([np.cos(q), np.sin(q)]) / max(abs(np.cos(q)), abs(np.sin(q))) for q in a]) * w / 2 * flare
    rows = 16 if b.lod == 0 else 5 if b.lod == 1 else 1
    prev, at = square, y
    body = np.c_[np.cos(a), np.sin(a)] * w * .5 / (np.cos(np.pi / 8) if n == 8 else np.cos(np.pi / 4))
    neck = y + tall * .13
    levels = [(neck, body * .88)] + [(neck + (tall * .87) * ((k + 1) / rows), body * .88 * (1 - (k + 1) / rows)) for k in range(rows)]
    for k, (top, ring_) in enumerate(levels):
        t = rgb(tone) * (1 + b.off(.1))
        lip = .22 if b.lod == 0 else 0
        for i in range(n):
            j = (i + 1) % n
            p, q = prev[i] * (1 + lip / max(np.linalg.norm(prev[i]), .4)), prev[j] * (1 + lip / max(np.linalg.norm(prev[j]), .4))
            u, v = ring_[i], ring_[j]
            out = np.array([p[0] + q[0], .3, p[1] + q[1]])
            pts = [(x + p[0], at, z + p[1]), (x + u[0], top, z + u[1]), (x + v[0], top, z + v[1]), (x + q[0], at, z + q[1])]
            s = t * (1 + b.off(.07))
            if np.linalg.norm(u) < .02:
                pts = pts[:2] + pts[3:]
            b.face("shingle", pts, np.array([s * 1.04, s * .84, s * .84, s * 1.04])[:len(pts)] if len(pts) == 4 else np.array([s * 1.04, s * .84, s * 1.04]), out)
            if lip and k:
                b.face("shingle", [(x + prev[i][0], at, z + prev[i][1]), (x + p[0], at, z + p[1]), (x + q[0], at, z + q[1]), (x + prev[j][0], at, z + prev[j][1])], s * .5, (0, -1, 0))
        prev, at = ring_, top
    b.face("shingle", [(x + p[0], y, z + p[1]) for p in square * 1.02], rgb(tone) * .5, (0, -1, 0))
    tip = y + tall
    if b.lod < 2:
        with b.at(x, tip - .8, z):
            b.lathe("tin", [(.5, 0), (.62, .6), (.3, 1.1), (0, 1.3)] if b.lod == 0 else [(.6, 0), (0, 1.3)], 7 if b.lod == 0 else 4, "A08A52")
        b.box("tin", (x - .1, tip, z - .1), (x + .1, tip + 4.4, z + .1), "A08A52")
        b.box("tin", (x - 1.1, tip + 2.7, z - .1), (x + 1.1, tip + 2.95, z + .1), "A08A52")


def clock(b, x, y, r=2.5, hands=(10, 9)):
    """A painted dial in the frame of a wall."""
    n = 16 if b.lod == 0 else 8
    a = np.arange(n) / n * 2 * np.pi
    disc = lambda s, z: [(x + np.cos(q) * s, y + np.sin(q) * s, z) for q in a]
    b.face("lime", disc(r, -.1), "4B5560", (0, 0, -1))
    if b.lod == 2:
        return
    b.face("lime", disc(r * .84, -.14), "D8D0BC", (0, 0, -1))
    if b.lod == 0:
        for k in range(12):
            with b.at(x, y, -.18, roll=k * 30):
                b.face("lime", [(-.09, r * .66, 0), (-.09, r * .8, 0), (.09, r * .8, 0), (.09, r * .66, 0)], "3A3F46", (0, 0, -1))
    # Seen from outside, clockwise runs toward -X.
    for turn, size, w in ((hands[0] * 30 + hands[1] / 2, .5, .2), (hands[1] * 6, .76, .13)):
        with b.at(x, y, -.22, roll=turn):
            b.face("lime", [(-w, -r * .1, 0), (-w * .5, r * size, 0), (w * .5, r * size, 0), (w, -r * .1, 0)], "2C3036", (0, 0, -1))


def church(lod, seed=17, plaster="E2DCCE", H=12, z0=-15, z1=20):
    """The parish church: white nave under a steep shingled roof, a slim tower, a needle of a spire."""
    b = Build(lod, seed, timber="6F5743")
    eave, pitch = 17.5, 1.02
    r = Roof(H, z0, z1, eave, pitch, over=1.3, ends=(.9, .6))
    core(b, H, z0, z1, eave)
    with side(b, "front", H, z0, z1):
        masonry(b, "lime", -H, H, DEEP, eave, [(-2.5 + 2, 2.5 + 2, .5, 9.5)] if lod == 0 else [], H * pitch, tone=plaster)
        arched(b, 2, .5, 5, 9, tone=plaster, band="A9A091", leaf=.8, depth=1.2)
        with b.small():
            n = 12 if lod == 0 else 6
            a = np.arange(n) / n * 2 * np.pi
            c = (2, 16.5)
            b.face("lime", [(c[0] + np.cos(q) * 2.1, c[1] + np.sin(q) * 2.1, -.06) for q in a], "A9A091", (0, 0, -1))
            b.face("glass", [(c[0] + np.cos(q) * 1.6, c[1] + np.sin(q) * 1.6, -.1) for q in a], "46525B", (0, 0, -1))
    for name in ("right", "left"):
        with side(b, name, H, z0, z1):
            xs = (-11, -3.6, 3.8, 11.2)
            masonry(b, "lime", -17.5, 17.5, DEEP, eave, [(x - 1.5, x + 1.5, 5.4, 13.6) for x in xs] if lod == 0 else [], tone=plaster)
            for x in xs:
                arched(b, x, 5.4, 3, 8.2, tone=plaster, fill="glass", band="C3BAA8", depth=1.1)
            b.box("lime", (-17.7, DEEP, -.35), (17.7, 1.4, .1), "ABA598", "Zy", long=7 if lod == 0 else 0)
    # The choir, five sides of eight, under its own low roof.
    w = H * .78
    a = np.radians([0, 45, 90, 135, 180])
    pts = [(np.cos(q) * w, z1 + 2 + np.sin(q) * w) for q in a]
    pts = [(w, z1 - .2)] + pts + [(-w, z1 - .2)]
    for p, q in zip(pts[:-1], pts[1:]):
        out = np.array([(p[0] + q[0]) / 2, 0, 0 if abs(p[0] - q[0]) < .01 else (p[1] + q[1]) / 2 - z1])
        for low, high in ((DEEP, 2.2), (2.2, 8), (8, eave - 1)):
            b.face("lime", [(p[0], low, p[1]), (p[0], high, p[1]), (q[0], high, q[1]), (q[0], low, q[1])], plaster, out)
        b.face("shingle", [(p[0] * 1.08, eave - 1.2, z1 + (p[1] - z1) * 1.08), (0, eave + H * pitch * .72, z1 - .1), (q[0] * 1.08, eave - 1.2, z1 + (q[1] - z1) * 1.08)], np.array([rgb("6A635B"), rgb("7A7268"), rgb("6A635B")]), out + [0, 8, 0])
    r.build(b, cover="shingle", tone="6E665D", guard=False, gutter=True, purlins=(), barge=.6, course=1.9)
    # The tower stands beside the porch.
    s, tall = 5.6, 47
    tx, tz = -H - s + 2.2, z0 + s - 1.4
    with b.at(tx, 0, tz):
        for name in SIDES:
            with side(b, name, s, -s, s):
                bells = [(-2.9, -.7, 38.6, 44.4), (.7, 2.9, 38.6, 44.4)]
                masonry(b, "lime", -s, s, DEEP, tall, bells if lod == 0 else [], tone=plaster, step=7)
                for x0, x1, y0, y1 in bells:
                    if lod == 0:
                        for q in range(5):  # louvres
                            y = y0 + .2 + q * 1.15
                            b.face("wood", [(x0, y, .1), (x0, y + .95, .8), (x1, y + .95, .8), (x1, y, .1)], "6A5B4C", (0, 1, -1))
                        b.face("wood", [(x0, y0, 1), (x0, y1, 1), (x1, y1, 1), (x1, y0, 1)], "2B2724", (0, 0, -1))
                        for e, m in ((x0, 1), (x1, -1)):
                            b.face("lime", [(e, y0, 0), (e, y1, 0), (e, y1, 1), (e, y0, 1)], rgb(plaster) * .85, (m, 0, 0))
                        b.face("lime", [(x0, y0, 0), (x1, y0, 0), (x1, y0, 1), (x0, y0, 1)], rgb(plaster) * .9, (0, 1, 0))
                        b.face("lime", [(x0, y1, 0), (x1, y1, 0), (x1, y1, 1), (x0, y1, 1)], rgb(plaster) * .7, (0, -1, 0))
                    else:
                        b.face("wood", [(x0, y0, -.1), (x0, y1, -.1), (x1, y1, -.1), (x1, y0, -.1)], "4A4038", (0, 0, -1))
                with b.small():
                    for y in (13, 23, 35.4, tall - .9):  # string courses
                        if lod < 2:
                            b.box("lime", (-s - .22, y, -.24), (s + .22, y + .55, .05), "BDB4A3", "Z")
                    clock(b, 0, 30.6)
                    if lod < 2:
                        for y in (8, 18):
                            b.box("glass", (-.45, y, -.06), (.45, y + 3, .1), "3E474D", "Z")
                    ashlar(b, -s, .6, 13, 1, "CBC2B0", "9C9280"), ashlar(b, s, .6, 13, -1, "CBC2B0", "9C9280")
        spire(b, 0, 0, tall, s * 2, 48)
    r.snow(b, 1.1, seed=seed, icicles=0)
    return b.pieces(moss=.3, rays=16)


def chapel(lod, seed=19, plaster="DED7C8", H=6.2, z0=-7.5, z1=8):
    """A wayside chapel: one room, a porch roof on two posts, a bell on the ridge."""
    b = Build(lod, seed, timber="7A5F49")
    eave, pitch = 10.4, .95
    r = Roof(H, z0, z1, eave, pitch, over=1.7, ends=(4.6, .8))
    core(b, H, z0, z1, eave)
    with side(b, "front", H, z0, z1):
        masonry(b, "lime", -H, H, DEEP, eave, [(-1.9, 1.9, .4, 7.4)] if lod == 0 else [], H * pitch, tone=plaster)
        arched(b, 0, .4, 3.8, 7, tone=plaster, band="A9A091", leaf=.9, depth=.9)
        with b.small():
            a = np.arange(8) / 8 * 2 * np.pi
            b.face("glass", [(np.cos(q) * .9, 11.4 + np.sin(q) * .9, -.06) for q in a], "4A565E", (0, 0, -1))
        for m in (-1, 1):  # the porch
            b.box("timber", (m * (H - .4) - .32, -3, -4.2), (m * (H - .4) + .32, eave - .2, -3.56), .85, "yY")
            if lod == 0:
                b.beam("timber", (m * (H - .4), 7.4, -3.9), (m * (H - 3.2), 10.4, -3.9), .3, .4, .8)
                b.box("wood", (m * 4.2 - 1.6, 1.7, -1.5), (m * 4.2 + 1.6, 1.95, -.2), "8A7862")
        b.box("timber", (-H - .5, eave - .3, -4.25), (H + .5, eave + .4, -3.5), .8, "")
        b.box("slate", (-H - .3, -3, -4.8), (H + .3, .1, 0), "8E8A80", "Zy")
    for name in ("right", "left"):
        with side(b, name, H, z0, z1):
            f = (z1 - z0) / 2
            masonry(b, "lime", -f, f, DEEP, eave, [(-4.1, -2.1, 4, 8.2), (2.1, 4.1, 4, 8.2)] if lod == 0 else [], tone=plaster)
            for x in (-3.1, 3.1):
                arched(b, x, 4, 2, 4.2, tone=plaster, fill="glass", band="C3BAA8", depth=.8)
    with side(b, "back", H, z0, z1):
        wall(b, "masonry", -H, H, 0, eave, rise=H * pitch, tone=plaster, foot=DEEP)
    r.build(b, cover="shingle", tone="756C61", guard=False, gutter=False, purlins=(), barge=.7, course=1.7)
    turret(b, 0, z0 + 1.2, r.ridge, s=1.05, tall=4.4)
    r.snow(b, 1.4, melt=[(0, z0 + 1.2, 1.3)], seed=seed, cells=2.2, icicles=8)
    return b.pieces(moss=.4)


def gate(b, x, y, w, h, tone=.8, look="paint", trim="lime", trimtone="A9A296", lights=True):
    """A lifting door of level panels, with a row of small panes."""
    x0, x1 = x - w / 2, x + w / 2
    if b.lod:
        z = -.12
        b.face(look, [(x0, y, z), (x0, y + h, z), (x1, y + h, z), (x1, y, z)], tone, (0, 0, -1))
        return
    d = .7
    ring(b, trim, (x0 - .5, x1 + .5, y - .02, y + h + .5), (x0, x1, y, y + h), -.06, trimtone)
    for p, q, way in (((x0, y), (x0, y + h), (1, 0, 0)), ((x0, y + h), (x1, y + h), (0, -1, 0)), ((x1, y + h), (x1, y), (-1, 0, 0))):
        b.face(trim, [(*p, -.06), (*q, -.06), (*q, d), (*p, d)], rgb(trimtone) * .8, way)
    n = max(int(round(h / 1.7)), 2)
    for k in range(n):
        low, high = y + h * k / n, y + h * (k + 1) / n
        t = tone * (1 + b.off(.04))
        b.face(look, [(x0, low + .1, d - .1), (x0, high, d), (x1, high, d), (x1, low + .1, d - .1)], t, (0, 0, -1))
        b.face(look, [(x0, low, d), (x0, low + .1, d - .1), (x1, low + .1, d - .1), (x1, low, d)], t * .5, (0, -1, -.5))
        if lights and k == n - 2:
            m = max(int(w / 2.2), 2)
            for q in range(m):
                a, c = x0 + w * (q + .16) / m, x0 + w * (q + .84) / m
                b.face("glass", [(a, low + .4, d - .13), (a, high - .3, d - .13), (c, high - .3, d - .13), (c, low + .4, d - .13)], np.array([rgb(DAY[2]), rgb(DAY[0]), rgb(DAY[0]), rgb(DAY[2])]), (0, 0, -1))


def depot(lod, seed=21, paint="5F6B62", timber="8A7762", plaster="C9C4B8", H=15, z0=-20, z1=20):
    """The road service's yard building: three gates, a boarded upper wall, a sheet roof, and beside
    it a silo of staves for the grit."""
    b = Build(lod, seed, timber=timber, paint=paint)
    base, eave = 11.4, 15.6
    with b.at(turn=90):
        r = Roof(H, z0, z1, eave, .3, over=3.6, ends=(2.6, 2.6))
        core(b, H, z0, z1, eave, inset=1.6)
        rise = r.rise
        for name in SIDES:
            with side(b, name, H, z0, z1):
                gable = name in ("front", "back")
                w = H if gable else 20
                gates = [(-13, .1, 9.4, 9.8), (-1.6, .1, 9.4, 9.8), (9.8, .1, 9.4, 9.8)] if name == "right" else []
                wins = [dict(RENDER, x=x, y=4.4, w=3.4, h=2.6, rows=1, plain=True) for x in ((-7, 7) if gable else (-12, 0, 12))] if not gates else []
                doors = [dict(x=17.4, y=.1, w=3, h=6.6, trim="lime", trimtone="A9A296", leaf="paint", leaftone=.7, steps=2)] if gates else []
                holes = [hole(o) for o in wins + doors] + [(x - w_ / 2, x + w_ / 2, y, y + h) for x, y, w_, h in gates]
                masonry(b, "lime", -w, w, DEEP, base, holes if lod == 0 else [], tone=plaster)
                for g in gates:
                    gate(b, *g)
                with b.small():
                    for o in wins:
                        window(b, **o)
                    for o in doors:
                        door(b, **o)
                planks(b, "timber", -w, w, base, eave, (), rise if gable else 0, tone=.85, wide=1.4)
                b.box("timber", (-w - .15, base - .3, -.4), (w + .15, base + .2, .05), .7, "Z")
        r.build(b, cover="sheet", tone="8A9094", guard=True, gutter=True, purlins=(0, .5, 1), stones=False)
        r.snow(b, 1.6, bare=(1, 3, 14), seed=seed, cells=3.2, icicles=12)
    # The silo, at the uphill end.
    with b.at(-28.5, 0, 1):
        n = 14 if lod == 0 else 8 if lod == 1 else 6
        for x in (-2.8, 2.8):
            for z in (-2.8, 2.8):
                b.box("tin", (x - .3, DEEP, z - .3), (x + .3, 12.5, z + .3), "767B7E", "yY")
                if lod == 0:
                    b.rod("tin", (x, 3, z), (-x, 11.5, z), .12, 4, "767B7E", caps=False)
        for k in range(n):
            a, c = 2 * np.pi * k / n, 2 * np.pi * (k + 1) / n
            p, q = np.array([np.cos(a), 0, np.sin(a)]), np.array([np.cos(c), 0, np.sin(c)])
            t = .85 * (1 + b.off(.12))
            up = np.array([0, 1.0, 0])
            for low, high in ((12, 19), (19, 26)):
                b.face("timber", [p * 4.6 + up * low, p * 4.6 + up * high, q * 4.6 + up * high, q * 4.6 + up * low], t, p + q)
            b.face("tin", [p * 4.6 + up * 12, q * 4.6 + up * 12, q * .7 + up * 7.4, p * .7 + up * 7.4], "7F8588", p + q - up)
            b.face("tin", [p * 5 + up * 25.8, up * 28.4, q * 5 + up * 25.8], "8A9094", p + q + up * 2)
        if lod == 0:
            for y in (13.6, 17, 20.6, 24.2):
                b.lathe("tin", [(4.68, y), (4.68, y + .3)], n, "5E6366", soft=False)
            b.rod("tin", (0, 7.6, 0), (0, 5.2, 0), .7, 7, "6E7376")
        lump(b, -3.2, 3.2, -3.2, 3.2, lambda x, z: 28.3 - .52 * np.hypot(x, z), .7)
    return b.pieces(moss=.15)


def firehouse(lod, seed=23, paint="8E3B34", timber="8A6F58", plaster="D8D2C4", H=13, z0=-12, z1=14):
    """The fire brigade's house: two red gates and a tower to hang the hoses in."""
    b = Build(lod, seed, timber=timber, paint=paint)
    eave = 15.4
    r = Roof(H, z0, z1, eave, .5, over=3, ends=(3.2, 2.4))
    core(b, H, z0, z1, eave, inset=1.6)
    rise = r.rise
    for name in SIDES:
        with side(b, name, H, z0, z1):
            gable = name in ("front", "back")
            w = H if gable else 13
            gates = [(-6.1, .1, 9, 9.6), (6.1, .1, 9, 9.6)] if name == "front" else []
            wins = [] if gates else [dict(RENDER, x=x, y=4, w=2.8, h=3.4, plain=True) for x in (-6.5, 0, 6.5)]
            holes = [hole(o) for o in wins] + [(x - w_ / 2, x + w_ / 2, y, y + h) for x, y, w_, h in gates]
            masonry(b, "lime", -w, w, DEEP, eave, holes if lod == 0 else [], 0, tone=plaster)
            for g in gates:
                gate(b, *g)
            with b.small():
                for o in wins:
                    window(b, **o)
            if gable:
                attic = [dict(WHITE, x=0, y=eave + .8, w=3.2, h=2.8)]
                planks(b, "timber", -w, w, eave, eave + .02, [hole(o) for o in attic], rise, tone=.82)
                b.box("timber", (-w - .15, eave - .3, -.4), (w + .15, eave + .25, .05), .72, "Z")
                with b.small():
                    window(b, **attic[0])
    r.build(b, guard=True)
    r.snow(b, 1.6, melt=[(H - 3, z1 - 3.4, 3.6)], seed=seed)
    # The hose tower, at the back corner.
    s, tall = 3.6, 36
    with b.at(H - 3, 0, z1 - 3.4):
        for name in SIDES:
            with side(b, name, s, -s, s):
                masonry(b, "lime", -s, s, 0, tall - 7, [], tone=plaster, step=7)
                planks(b, "timber", -s - .15, s + .15, tall - 7, tall, (), 0, tone=.8, wide=1.0)
                for k in range(4 if lod == 0 else 0):
                    b.face("wood", [(-1.6, tall - 5.4 + k * 1.1, -.25), (-1.6, tall - 4.6 + k * 1.1, -.02), (1.6, tall - 4.6 + k * 1.1, -.02), (1.6, tall - 5.4 + k * 1.1, -.25)], "5B4B3E", (0, .6, -1))
        tip = np.array([0, tall + 4, 0])
        e = s + 1.3
        ring_ = [np.array(c, float) for c in ((-e, tall - .2, -e), (e, tall - .2, -e), (e, tall - .2, e), (-e, tall - .2, e))]
        for k in range(4):
            p, q = ring_[k], ring_[(k + 1) % 4]
            out = (p + q) / 2 - [0, tall, 0]
            b.face("slate", [p, tip, q], rgb(SLATE) * (.9 + .06 * k), out + [0, 3, 0])
            b.face("timber", [p, q, q - [0, .5, 0], p - [0, .5, 0]], .7, out)
            b.face("snow", [p * .94 + [0, 2.0, 0], tip + [0, .8, 0], q * .94 + [0, 2.0, 0]], SNOW, out + [0, 3, 0])
            b.face("snow", [p * .94 + [0, 2.0, 0], q * .94 + [0, 2.0, 0], q, p], rgb(SNOW) * .92, out)
        b.face("timber", [c - [0, .5, 0] for c in ring_], .4, (0, -1, 0))
    return b.pieces(moss=.3)


def station(lod, seed=25, timber="85705B", paint="5B6B72", H=12, z0=-15, z1=15):
    """The foot of a chairlift: a boarded hall on concrete, open where the rope runs out round its wheel."""
    b = Build(lod, seed, timber=timber, paint=paint)
    base, eave = 5, 17
    r = Roof(H, z0, z1, eave, .42, over=3, ends=(6.5, 2.4))
    rise = r.rise
    mouth = (-8, 8, .4, 13.6)
    with side(b, "front", H, z0, z1):
        masonry(b, "lime", -H, H, DEEP, base, [mouth] if lod == 0 else [], tone="A5A6A2")
        planks(b, "timber", -H, H, base, eave, [mouth] if lod == 0 else [], rise, tone=.84, wide=1.5)
        if lod:
            b.face("timber", [(-8, .4, -.12), (-8, 13.6, -.12), (8, 13.6, -.12), (8, .4, -.12)], .24, (0, 0, -1))
        else:
            for e, m in ((-8, 1), (8, -1)):
                b.box("timber", (e - .5, .4, -.3), (e + .5, 13.6, .5), .7, "yY")
            b.box("timber", (-8.6, 13.4, -.35), (8.6, 14.4, .5), .7, "Z")
    if lod == 0:  # the hall inside
        with b.at(0, 0, z0):
            b.face("timber", [(-8, .4, 11), (-8, 13.6, 11), (8, 13.6, 11), (8, .4, 11)], .95, (0, 0, -1))
            for e, m in ((-8, 1), (8, -1)):
                b.face("timber", [(e, .4, 0), (e, 13.6, 0), (e, 13.6, 11), (e, .4, 11)], .95, (m, 0, 0))
            b.face("timber", [(-8, 13.6, 0), (8, 13.6, 0), (8, 13.6, 11), (-8, 13.6, 11)], .7, (0, -1, 0))
            b.face("slate", [(-8, .4, -3), (8, .4, -3), (8, .4, 11), (-8, .4, 11)], "8D8E8A", (0, 1, 0))
            b.box("slate", (-8, -6, -3), (8, .4, 0), "8D8E8A", "YZ")
            with b.at(0, 11.4, 1.2):  # the wheel the rope turns on
                b.lathe("tin", [(4.7, 0), (4.9, .35), (4.7, .7)], 18, "7D8286", soft=False)
                b.lathe("tin", [(4.1, .7), (4.1, 0)], 18, "5E6366", soft=False)
                for k in range(6):
                    a = k * np.pi / 6
                    b.beam("tin", (np.cos(a) * 4.3, .35, np.sin(a) * 4.3), (-np.cos(a) * 4.3, .35, -np.sin(a) * 4.3), .35, .3, "6C7175", skip="zZ")
                b.rod("tin", (0, -1.2, 0), (0, 2.2, 0), .8, 8, "5A5F62")
            b.box("tin", (-1.2, 12, -.6), (1.2, 13.6, 7), "6E7478")
            b.box("paint", (3.4, .4, 5), (7.2, 5.6, 9), .9, "y")
    core(b, H, z0 + 11 if lod == 0 else z0, z1, eave, inset=.8)
    for name in ("right", "left", "back"):
        with side(b, name, H, z0, z1):
            w = H if name == "back" else 15
            masonry(b, "lime", -w, w, DEEP, base, [], tone="A5A6A2")
            wins = [dict(WHITE, x=x, y=base + 3.6, w=3.4, h=3.6, casing=.35, plain=True) for x in ((-5, 5) if name == "back" else (4, 10) if name == "right" else (-10, -4))]
            planks(b, "timber", -w, w, base, eave, [hole(o) for o in wins], rise if name == "back" else 0, tone=.84, wide=1.5)
            with b.small():
                for o in wins:
                    window(b, **o)
            if name == "right":
                with b.at(z=-.05):
                    door(b, -2, .4, 3.2, 6.8, trimtone=.7, leaf="paint", leaftone=.85, steps=3, depth=.15)
    r.build(b, cover="sheet", tone="8A9094", gutter=True)
    r.snow(b, 1.7, seed=seed, cells=3, bare=(-1, 2, 12))
    return b.pieces()


def hut(lod, seed=27, paint="93403A", timber="7D6A58", H=12.5, z0=-11, z1=12):
    """A club hut high on the mountain: rubble below, shingles above, a steep roof, red and white shutters."""
    b = Build(lod, seed, timber=timber, paint=paint)
    base, eave = 8.8, 16.4
    r = Roof(H, z0, z1, eave, .78, over=2.4, ends=(2.6, 1.8))
    core(b, H, z0, z1, eave)
    rise = r.rise
    pane_ = dict(WHITE, w=2.4, h=3.1, trimtone="CFC9BB", shut=.95, reveal="wood", revealtone="6B5B4C")
    low = dict(DEEPSET, w=2.4, h=2.9, shut=.95, trimtone="CFC9BB")
    for name in SIDES:
        with side(b, name, H, z0, z1):
            gable = name in ("front", "back")
            w = H if gable else 11.5
            doors = [dict(x=0, y=.3, w=3.8, h=6.8, trim="wood", trimtone="7A6857", leaf="paint", leaftone=.8, hood=True, depth=.8)] if name == "front" else []
            wins = [dict(low, x=x, y=3.2) for x in ((-8, 7.6) if name == "front" else (-6, 5))]
            wall(b, "masonry", -w, w, 0, base, wins, doors, look="stone", tone="A09B91", foot=DEEP)
            ups = [dict(pane_, x=x, y=base + 2) for x in ((-7, 0, 7) if gable else (-5.5, 5.5))]
            attic = [dict(pane_, x=x, y=eave + 1.6) for x in (-3.4, 3.4)] if gable else []
            shingles(b, -w, w, base, eave, [hole(o) for o in ups + attic], rise if gable else 0)
            with b.small():
                for o in ups + attic:
                    window(b, **o)
            for x, m in ((-w, 1), (w, -1)):
                quoins(b, x, -5, base - .3, m)
            b.box("timber", (-w - .3, base - .35, -.45), (w + .3, base + .3, .05), .7, "Z")
            if name == "left":
                firewood(b, -9, 1.6, .2, 5.2)
    chimney(b, 4, 3, 3, 3, r.under(4) - 1, r.ridge + 2.4, look="stone", tone="A09B91")
    r.build(b, cover="shingle", tone="77706A", purlins=(0, .55, 1), course=2.4, guard=True, gutter=False)
    if lod < 2:  # panels for the hut's lamps
        L = r.long
        for z in (-6.6, -2.4):
            q = [r.at(1, L * .36, 1.0, z - 2), r.at(1, L * .7, 1.0, z - 2), r.at(1, L * .7, 1.0, z + 2), r.at(1, L * .36, 1.0, z + 2)]
            b.face("glass", q, "2F3A48", (1, 1.2, 0))
            b.face("tin", [q[1], q[2], q[2] - [0, .7, 0], q[1] - [0, .7, 0]], "8A9094", (1, 0, 0))
    r.snow(b, 1.5, melt=[(4, 3, 2.3)], bare=(1, -4.4, 11), seed=seed)
    return b.pieces(moss=.5)


def shingles(b, x0, x1, y0, y1, holes=(), rise=0, tone=.86):
    """A wall hung with small shingles: like boards, but broken into short lengths."""
    boards(b, "timber", x0, x1, y0, y1, holes, rise, tone, step=1.3, lap=.12, jitter=.16, reach=3.4)


def keeper(lod, seed=29, plaster="9C5B4C", timber="6F5B4A", paint="59645A", H=12, z0=-14, z1=14):
    """The road-keeper's house every pass has: dull red render, pale corners, a cart shed under
    the same roof, and the height above the sea on a white panel."""
    b = Build(lod, seed, timber=timber, paint=paint)
    eave = 19
    pale = "CFC6B4"
    r = Roof(H, z0, z1, eave, .55, over=2.2, ends=(2.2, 1.6))
    rise = r.rise
    win = dict(trim="wood", trimtone="CFC9BB", reveal="lime", revealtone=pale, depth=.7, casing=0, sill=("slate", "97938A"), shut=.95, w=2.6, h=4.0)
    with b.at(turn=90):
        core(b, H, z0, z1, eave, inset=1.8)
        for name in SIDES:
            with side(b, name, H, z0, z1):
                gable = name in ("front", "back")
                w = H if gable else 14
                street = name == "right"
                xs = (-6, 6) if gable else (-9.5, 0, 9.5)
                wins = [dict(win, x=x, y=12, plain=not street) for x in xs]
                wins += [dict(win, x=x, y=3.4, plain=not street) for x in ((-9.5,) if street else xs)]
                doors = [dict(x=-2.6, y=.3, w=3.6, h=7, trim="wood", trimtone="CFC9BB", leaf="paint", leaftone=.75, depth=.7)] if street else []
                shed = [(7.4, .1, 8.4, 8.6)] if street else []
                holes = [hole(o) for o in wins + doors] + [(x - w_ / 2, x + w_ / 2, y, y + h) for x, y, w_, h in shed]
                masonry(b, "lime", -w, w, DEEP, eave, holes if lod == 0 else [], rise if gable else 0, tone=plaster, wobble=.04)
                with b.small():
                    for o in wins:
                        window(b, **o)
                        if lod < 2 and o["y"] > 1:
                            h = hole(o)
                            ring(b, "lime", (h[0] - .45, h[1] + .45, h[2] - .45, h[3] + .45), h, -.05, pale)
                    for o in doors:
                        door(b, **o)
                    for g in shed:
                        gate(b, *g, trimtone=pale, lights=False)
                    b.box("lime", (-w - .06, 9.9, -.14), (w + .06, 10.7, .05), pale, "Z")
                    b.box("stone", (-w - .1, DEEP, -.25), (w + .1, 1.7, .05), "9A958B", "Zy")
                    if lod == 0:
                        y = 1.8
                        k = 0
                        while y < eave - 1.4:
                            for x, m in ((-w, 1), (w, -1)):
                                b.box("lime", (x - m * .08, y, -.08), (x + m * (2.2 if k % 2 else 1.4), y + 1.25, .3), rgb(pale) * (1 + b.off(.05)), "Z" + ("X" if m > 0 else "x"))
                            y += 1.4
                            k += 1
                if name == "back" and lod < 2:
                    firewood(b, -8, 4, .2, 4.4)
        chimney(b, 3.4, -5, 3, 3, r.under(3.4) - 1, r.ridge + 2.2, tone=pale)
        chimney(b, -3.4, 7, 2.6, 2.6, r.under(3.4) - 1, r.ridge + 1.8, tone=pale)
        r.build(b, purlins=(0, .52, 1), barge=.62)
        r.snow(b, 1.6, melt=[(3.4, -5, 2.3), (-3.4, 7, 2.1)], bare=(1, 7, 9), seed=seed)
    return b.pieces(moss=.4)


def cabin(lod, seed=31, timber="7B634D", paint="5B6B58", H=9, z0=-9, z1=9):
    """The forester's hut: one floor of logs on a stone footing, a porch, a stove pipe."""
    b = Build(lod, seed, timber=timber, paint=paint)
    foot, eave = 1.4, 10.2
    r = Roof(H, z0, z1, eave, .62, over=2.8, ends=(7, 2.2))
    core(b, H, z0, z1, eave)
    rise = r.rise
    for name in SIDES:
        with side(b, name, H, z0, z1):
            w = 9
            gable = name in ("front", "back")
            front = name == "front"
            wins = [dict(WHITE, x=x, y=4.4, w=2.6, h=3.0, shut=.95) for x in ((-5.4, 5.4) if front else (-3.6, 3.6) if not gable else (0,))]
            doors = [dict(x=0, y=foot, w=3.4, h=6.6, trimtone=.66, leaf="timber", leaftone=.75, steps=4, depth=.35)] if front else []
            masonry(b, "stone", -w - .3, w + .3, DEEP, foot, (), tone="98938A")
            attic = [dict(WHITE, x=0, y=eave + 1.4, w=2.2, h=2.2)] if gable else []
            wall(b, "logs", -w, w, foot, eave, wins + attic, doors, rise=rise if gable else 0, step=1.1)
            if front:
                b.box("timber", (-w, foot - .5, -5.4), (w, foot, 0), .66, "Z", long=7 if lod == 0 else 0)
                b.box("stone", (-w + .3, DEEP, -5.1), (w - .3, foot - .5, 0), "8C877D", "ZyY")
                for x in (-w + .5, -2.8, 2.8, w - .5):
                    b.box("timber", (x - .3, foot, -5.2), (x + .3, r.under(x) - .3, -4.6), .8, "yY")
                for p, q in ((-w + .5, -2.8), (2.8, w - .5)):
                    rail(b, p, q, foot, -4.9, h=3.0, kind="plain", gap=1.3)
            if name == "left":
                firewood(b, -7, 5, foot, 4.6)
    joints(b, H, z0, z1, foot, eave - .8, 1.1, out=.9)
    r.build(b, cover="shingle", tone="77706A", stones=False, gutter=False, guard=False, purlins=(0, .55, 1))
    b.rod("tin", (4, r.under(4), 3), (4, r.ridge + 2.4, 3), .42, 7 if lod == 0 else 4, "4A4C4E")
    if lod < 2:
        with b.at(4, r.ridge + 2.3, 3):
            b.lathe("tin", [(.85, .3), (0, .95)], 7 if lod == 0 else 4, "4A4C4E")
    r.snow(b, 1.6, melt=[(4, 3, 1.0)], seed=seed, cells=2.4)
    return b.pieces(moss=.7)


HOUSES = {
    "Walser": dict(make=[(walser, {}), (walser, dict(seed=2, gallery=-1, H=12, z0=-14, z1=13, back=4, floors=1, bare=None))], reach=(110, 430, 1500)),
    "Tyrol": dict(make=[(tyrol, {})], reach=(120, 450, 1500)),
    "Dwelling": dict(make=[(tyrol, dict(seed=4, H=16.5, z0=-15, z1=17, barn=17, bell=False, plaster="D9CDB4"))], reach=(110, 430, 1500)),
    "Engadine": dict(make=[(engadine, {}), (engadine, dict(seed=6, mirror=-1, oriel=False, plaster="CDB89B", H=14.5, z0=-15, z1=17))], reach=(110, 430, 1500)),
    "Inn": dict(make=[(inn, {})], reach=(120, 480, 1600)),
    "Shop": dict(make=[(shop, {}), (shop, dict(seed=10, goods=skis, cloth=("7A4A42", "D5CCBA"), H=11, z0=-14, z1=14, eaves=True, upper="masonry", plaster="D6C7A6", pitch=.55, doorx=6)), (shop, dict(seed=12, goods=cheese, cloth=("8C7A4E", "D8D0BE"), H=13, z0=-11, z1=15, pitch=.46, doorx=-6, plaster="D8CCB2"))], reach=(120, 400, 1500)),
    "Stable": dict(make=[(barn, {})], reach=(120, 400, 1500)),
    "Stadel": dict(make=[(stadel, {})], reach=(110, 380, 1500)),
    "Church": dict(make=[(church, {})], reach=(170, 650, 2500)),
    "Chapel": dict(make=[(chapel, {})], reach=(110, 380, 1500)),
    "Depot": dict(make=[(depot, {})], reach=(110, 430, 1500)),
    "Firehouse": dict(make=[(firehouse, {})], reach=(120, 420, 1500)),
    "Liftstation": dict(make=[(station, {})], reach=(120, 420, 1500)),
    "Clubhut": dict(make=[(hut, {})], reach=(120, 400, 1500)),
    "Keeper": dict(make=[(keeper, {})], reach=(120, 420, 1500)),
    "Forester": dict(make=[(cabin, {})], reach=(110, 380, 1500)),
}


def variants(name):
    return [[make(lod, **how) for lod in range(3)] for make, how in HOUSES[name]["make"]]


if __name__ == "__main__":
    args = sys.argv[1:]
    if args and args[0] == "show":
        import show
        bare = "bare" in args
        lods = [int(a) for a in args if a.isdigit()] or [0]
        got = [[make(lod, **how) for lod in lods] for make, how in HOUSES[args[1]]["make"]]
        for v in got:
            print([pk.tris(level) for level in v], [[(p["meta"]["mat"], len(p["f"])) for p in level] for level in v])
        if bare:
            got = [[[p for p in level if p["meta"].get("only") != "snow"] for level in v] for v in got]
        show.show(got, args[2], views=(28, 118, 208, 330), up=.12, size=(760, 640), samples=12, room=.62)
    else:
        for name in args or HOUSES:
            pk.pack(name, variants(name), reach=HOUSES[name]["reach"], by="houses.py")
