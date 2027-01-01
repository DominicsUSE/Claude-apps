"""Built things along the alpine road: tunnel, avalanche gallery, bridge, viaduct, cable car, pass
and finish.

    python sights.py <name ...>          packs these
    python sights.py --show <name ...>   draws them to $OUT instead

Long things that follow the road are built along its real line, which sights_road.luau writes to
$ROAD. Everything is in studs. In a model -Z is the way the road runs, so the side a rider sees
first is +Z.
"""
import json, os, sys
import numpy as np
from pack import piece, pack  # brings Blender in, which has to come before mathutils
import make as mk
from mathutils import Vector

UP = np.array([0., 1, 0])
rng = np.random.default_rng(1)


def rgb(h):
    return np.array([int(h[k:k + 2], 16) for k in (0, 2, 4)]) / 255


# ---------------------------------------------------------------- numbers out of places

def hashed(i):
    i = np.asarray(i).astype(np.int64)
    n = (i[..., 0] * 374761393 + i[..., 1] * 668265263 + i[..., 2] * 2147483647 // 7) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535


def noise(p, scale=1.0, seed=0):
    """Smooth noise about 0..1 at points p."""
    q = np.asarray(p, float) / scale + seed * 17.31
    i = np.floor(q)
    t = q - i
    t = t * t * (3 - 2 * t)
    out = 0
    for a in (0, 1):
        for b in (0, 1):
            for c in (0, 1):
                w = (t[..., 0] if a else 1 - t[..., 0]) * (t[..., 1] if b else 1 - t[..., 1]) * (t[..., 2] if c else 1 - t[..., 2])
                out = out + w * hashed(i + [a, b, c])
    return out


def fbm(p, scale, seed=0, octaves=3):
    out, amp, total = 0, 1.0, 0
    for k in range(octaves):
        out, total = out + amp * noise(p, scale / 2 ** k, seed + k), total + amp
        amp *= .5
    return out / total


def smooth(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


# ---------------------------------------------------------------- shapes: (points, triangles)

def turn(axis, deg):
    a = np.radians(deg)
    c, s = np.cos(a), np.sin(a)
    return np.array({"x": [[1, 0, 0], [0, c, -s], [0, s, c]], "y": [[c, 0, s], [0, 1, 0], [-s, 0, c]], "z": [[c, -s, 0], [s, c, 0], [0, 0, 1]]}[axis])


def put(m, at=(0, 0, 0), R=None, scale=1.0):
    v, f = m
    v = np.asarray(v, float) * scale
    if R is not None:
        v = v @ np.asarray(R).T
    return v + np.asarray(at, float), f


def both(*ms):
    vs, fs, base = [], [], 0
    for v, f in ms:
        vs.append(v), fs.append(np.asarray(f) + base)
        base += len(v)
    return np.concatenate(vs), np.concatenate(fs)


def mirror(m, axis=0):
    v, f = m
    v = v.copy()
    v[:, axis] *= -1
    return v, np.asarray(f)[:, ::-1]


def outward(v, f):
    """Turns every face of a convex shape to look away from its middle."""
    c = v.mean(0)
    a, b, d = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    bad = (np.cross(b - a, d - a) * ((a + b + d) / 3 - c)).sum(1) < 0
    f = f.copy()
    f[bad] = f[bad][:, ::-1]
    return f


BOX = np.array([[x, y, z] for x in (-.5, .5) for y in (-.5, .5) for z in (-.5, .5)])
BOXF = np.array([[0, 1, 3], [0, 3, 2], [4, 6, 7], [4, 7, 5], [0, 4, 5], [0, 5, 1], [2, 3, 7], [2, 7, 6], [0, 2, 6], [0, 6, 4], [1, 5, 7], [1, 7, 3]])


def box(size, at=(0, 0, 0), R=None, bevel=0.0):
    """A block, its middle at `at`; `bevel` takes its edges off."""
    size = np.asarray(size, float)
    if bevel <= 0:
        return put((BOX * size, BOXF), at, R)
    h, b = size / 2, min(bevel, size.min() * .45)
    v, ids = [], {}
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                for k in range(3):
                    p = np.array([sx, sy, sz]) * (h - b)
                    p[k] = [sx, sy, sz][k] * h[k]
                    ids[(sx, sy, sz, k)] = len(v)
                    v.append(p)
    f = []
    quad = lambda a, b_, c, d: f.extend([(a, b_, c), (a, c, d)])
    for k in range(3):
        i, j = (k + 1) % 3, (k + 2) % 3
        for s in (-1, 1):
            c = []
            for a, b_ in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                q = [0, 0, 0]
                q[k], q[i], q[j] = s, a, b_
                c.append(ids[(*q, k)])
            quad(*c)
        for a in (-1, 1):  # the edge that runs along k
            for b_ in (-1, 1):
                q0, q1 = [0, 0, 0], [0, 0, 0]
                q0[k], q0[i], q0[j] = -1, a, b_
                q1[k], q1[i], q1[j] = 1, a, b_
                quad(ids[(*q0, i)], ids[(*q1, i)], ids[(*q1, j)], ids[(*q0, j)])
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                f.append(tuple(ids[(sx, sy, sz, k)] for k in range(3)))
    v, f = np.array(v), np.array(f)
    return put((v, outward(v, f)), at, R)


def grid(P, flip=False):
    """Skin over rows of points, shape (m, n, 3)."""
    P = np.asarray(P, float)
    m, n = P.shape[:2]
    i = np.arange(m * n).reshape(m, n)
    a, b, c, d = i[:-1, :-1].ravel(), i[1:, :-1].ravel(), i[1:, 1:].ravel(), i[:-1, 1:].ravel()
    f = np.r_[np.c_[a, b, c], np.c_[a, c, d]]
    return P.reshape(-1, 3), f[:, ::-1] if flip else f


def fan(ring, flip=False):
    """Flat cover over a loop of points that a middle point can see all of."""
    ring = np.asarray(ring, float)
    v = np.r_[ring, [ring.mean(0)]]
    k = np.arange(len(ring))
    f = np.c_[k, (k + 1) % len(ring), np.full(len(ring), len(ring))]
    return v, f[:, ::-1] if flip else f


def parted(v, f, g):
    """Cuts triangles along the line where g, known at the corners, passes zero, so that two
    materials meet in a smooth line and not in the teeth of the grid. The skin above it, the skin below."""
    points, over, under = [tuple(p) for p in v], [], []
    seen = {}

    def on(a, b):
        key = (min(a, b), max(a, b))
        if key not in seen:
            seen[key] = len(points)
            points.append(tuple(v[a] + (v[b] - v[a]) * g[a] / (g[a] - g[b])))
        return seen[key]
    for tri in f:
        up = [g[k] > 0 for k in tri]
        if all(up) or not any(up):
            (over if up[0] else under).append(tuple(tri))
            continue
        k = next(k for k in range(3) if up.count(up[k]) == 1)  # the corner that is alone on its side
        a, b, c = tri[k], tri[(k + 1) % 3], tri[(k + 2) % 3]
        p, q = on(a, b), on(a, c)
        one, two = (over, under) if up[k] else (under, over)
        one.append((a, p, q))
        two += [(p, b, c), (p, c, q)]
    return np.array(points), np.array(over, int).reshape(-1, 3), np.array(under, int).reshape(-1, 3)


def ears(poly):
    """Triangles over any simple flat outline (n, 2) that runs anticlockwise."""
    from mathutils.geometry import tessellate_polygon
    f = np.array(tessellate_polygon([[Vector((x, y, 0)) for x, y in poly]]))
    p = np.asarray(poly, float)
    a, b, c = p[f[:, 0]], p[f[:, 1]], p[f[:, 2]]
    bad = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0]) < 0
    f[bad] = f[bad][:, ::-1]
    return f


def slab(poly, z0, z1, at=(0, 0, 0), R=None):
    """An outline in x, y with thickness from z0 to z1."""
    p = np.asarray(poly, float)
    if (p[:, 0] * np.roll(p[:, 1], -1) - np.roll(p[:, 0], -1) * p[:, 1]).sum() < 0:
        p = p[::-1]
    n = len(p)
    f = ears(p)
    v = np.r_[np.c_[p, np.full(n, z0)], np.c_[p, np.full(n, z1)]]
    k = np.arange(n)
    j = (k + 1) % n
    return put((v, np.r_[f[:, ::-1], f + n, np.c_[k, j, j + n], np.c_[k, j + n, k + n]]), at, R)


def sweep(profile, frames, closed=True, caps=True):
    """Carries an outline (x, y) along frames (origin, right, up)."""
    p = np.asarray(profile, float)
    P = np.array([o + p[:, :1] * r + p[:, 1:2] * u for o, r, u in frames])
    if closed:
        P = np.concatenate([P, P[:, :1]], 1)
    v, f = grid(P)
    n = P.shape[1]
    way = np.cross(frames[0][1], frames[0][2])  # back along the sweep
    if closed:
        area = (p[:, 0] * np.roll(p[:, 1], -1) - np.roll(p[:, 0], -1) * p[:, 1]).sum()
        ahead = (frames[1][0] - frames[0][0]) @ way > 0
        if (area > 0) == ahead:
            f = f[:, ::-1]
        if caps:
            t = ears(p if area > 0 else p[::-1])
            t = t if area > 0 else len(p) - 1 - t
            t0 = t if not ahead else t[:, ::-1]
            f = np.r_[f, t0, t0[:, ::-1] + (len(P) - 1) * n]
    return v, f


def tube(points, r, sides=6, caps=False):
    """A pipe, cable or rail along points."""
    P = np.asarray(points, float)
    T = np.gradient(P, axis=0)
    T /= np.linalg.norm(T, axis=1, keepdims=True)
    ref = np.array([1., 0, 0]) if abs(T[0] @ UP) > .9 else UP
    A = np.cross(T, ref)
    A /= np.linalg.norm(A, axis=1, keepdims=True)
    B = np.cross(A, T)
    a = np.arange(sides) / sides * 2 * np.pi
    r = np.broadcast_to(r, len(P))
    ring = P[:, None] + r[:, None, None] * (np.cos(a)[None, :, None] * A[:, None] + np.sin(a)[None, :, None] * B[:, None])
    v, f = grid(np.concatenate([ring, ring[:, :1]], 1))
    if caps:
        return both((v, f), fan(ring[0]), fan(ring[-1], True))
    return v, f


def toward(m, way):
    """The patch turned so its faces look along `way`."""
    v, f = m
    return (v, f if (mk.normals(v, f) @ np.asarray(way, float)).mean() > 0 else f[:, ::-1])


def beam(a, b, w, h=None, up=UP, bevel=0):
    """A square bar from a to b."""
    a, b = np.asarray(a, float), np.asarray(b, float)
    z = b - a
    long = np.linalg.norm(z)
    z = z / long
    up = np.asarray(up, float)
    if abs(z @ up) > .98:
        up = np.array([1., 0, 0])
    x = np.cross(up, z)
    x /= np.linalg.norm(x)
    y = np.cross(z, x)
    return box((w, h or w, long), (a + b) / 2, np.c_[x, y, z], bevel)


def lathe(profile, sides=12, a0=0, a1=360):
    """An outline (radius, height) spun round the upright axis; its faces look outward."""
    p = np.asarray(profile, float)
    a = np.radians(np.linspace(a0, a1, sides + 1))
    upward = ((p[1:, 0] + p[:-1, 0]) ** 2 * np.diff(p[:, 1])).sum() > 0
    return grid(np.array([np.c_[p[:, 0] * np.cos(t), p[:, 1], p[:, 0] * np.sin(t)] for t in a]), upward)


_font = {}


def text(words, size, depth, wide=1.0, round_=1, apart=1.0):
    """Raised letters in the plane z = 0, standing out toward +Z, middle at the origin."""
    import bpy
    c = bpy.data.curves.new("t", "FONT")
    c.body, c.size, c.extrude, c.align_x, c.align_y, c.resolution_u = words, size, depth / 2, "CENTER", "CENTER", round_
    c.space_character = apart
    c.offset = size * .012
    o = bpy.data.objects.new("t", c)
    bpy.context.scene.collection.objects.link(o)
    bpy.context.view_layer.update()
    me = bpy.data.meshes.new_from_object(o.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    me.calc_loop_triangles()
    v = np.array([p.co[:] for p in me.vertices])
    f = np.array([t.vertices[:] for t in me.loop_triangles])
    bpy.data.objects.remove(o)
    v[:, 0] *= wide
    v[:, 2] += depth / 2
    return v, f


# ---------------------------------------------------------------- what a model is gathered in

def crease(v, f, tone, angle=38):
    """Normals that round soft bends and keep hard edges. Points split where they must."""
    keys, weld = np.unique(np.round(v, 3), axis=0, return_inverse=True)
    weld = weld.ravel()
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    fn = np.cross(b - a, c - a)
    size = np.linalg.norm(fn, axis=1)
    keep = size > 1e-7
    f, fn, size = f[keep], fn[keep], size[keep]
    unit = fn / size[:, None]
    corner = f.ravel()
    face = np.repeat(np.arange(len(f)), 3)
    at = weld[corner]
    order = np.argsort(at, kind="stable")
    first = np.r_[0, np.flatnonzero(np.diff(at[order])) + 1]
    count = np.diff(np.r_[first, len(order)])
    n = np.zeros((len(corner), 3))
    cos = np.cos(np.radians(angle))
    for many in np.unique(count):
        rows = first[count == many][:, None] + np.arange(many)
        ids = order[rows]
        u, w = unit[face[ids]], fn[face[ids]]
        near = np.einsum("kid,kjd->kij", u, u) > cos
        n[ids] = np.einsum("kij,kjd->kid", near, w)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    t = tone[corner]
    row = np.c_[at, np.round(n * 60), np.round(t * 200)].astype(np.int64)
    _, ids, inv = np.unique(row, axis=0, return_index=True, return_inverse=True)
    return v[corner][ids], inv.reshape(-1, 3), n[ids], t[ids]


class Bag:
    """Pieces of one model, by what they are made of."""

    def __init__(self):
        self.rows = []

    def add(self, m, mat="Concrete", color="FFFFFF", tone=1.0, angle=38, **look):
        """tone: a number, one per point, or an rgb row per point. color: what it multiplies."""
        v, f = np.asarray(m[0], float), np.asarray(m[1], int)
        t = np.asarray(tone, float)
        if t.ndim == 0:
            t = np.full(len(v), float(t))
        if t.ndim == 1 and len(t) != len(v):
            t = np.tile(t, (len(v), 1))
        if t.ndim == 1:
            t = np.repeat(t[:, None], 3, 1)
        self.rows.append([v, f, t, dict(mat=mat, color=color, **look), angle])
        return self

    def moved(self, at=(0, 0, 0), R=None):
        out = Bag()
        for v, f, t, look, angle in self.rows:
            out.rows.append([put((v, f), at, R)[0], f, t, look, angle])
        return out

    def take(self, other, at=(0, 0, 0), R=None):
        self.rows += other.moved(at, R).rows
        return self

    def level(self, reach=0, deep=.5, rays=20, among=None, lift=.05):
        """The finished pieces. With `reach`, corners that see little sky within it go darker."""
        solid = None
        if reach:
            solid = [(v, f) for v, f, _, _, _ in self.rows] + (among or [])
        groups = {}
        for v, f, t, look, angle in self.rows:
            v, f, n, t = crease(v, f, t, angle)
            if solid and look["mat"] not in ("Neon",):
                t = t * mk.shade(v, n, solid, rays, reach, deep, lift)[:, None]
            groups.setdefault(json.dumps(look, sort_keys=True), []).append((v, f, n, t, look))
        out = []
        for g in groups.values():
            base, vs, fs, ns, ts = 0, [], [], [], []
            for v, f, n, t, _ in g:
                vs.append(v), fs.append(f + base), ns.append(n), ts.append(t)
                base += len(v)
            out.append(piece(np.concatenate(vs), np.concatenate(fs), np.concatenate(ns), np.clip(np.concatenate(ts), 0, 1.27), **g[0][4]))
        return out


# ---------------------------------------------------------------- stone

STONE = [rgb("8E8A81"), rgb("807D76"), rgb("968D7C"), rgb("777674"), rgb("908970"), rgb("A09A8C"), rgb("7C7364")]


def clip(c, inside):
    """The part of a four-cornered patch that lies inside, as an outline; None where hardly any does."""
    c = np.asarray(c, float)
    t = np.arange(8)[:, None] / 8
    P = np.concatenate([c[k] * (1 - t) + c[(k + 1) % 4] * t for k in range(4)])
    ok = inside(P[:, 0], P[:, 1])
    if ok.all():
        return c
    if not ok.any():
        return None
    out = []
    n = len(P)
    for k in range(n):
        if ok[k] and k % 8 == 0:
            out.append(P[k])
        if ok[k] != ok[(k + 1) % n]:
            lo, hi = (P[k], P[(k + 1) % n]) if ok[k] else (P[(k + 1) % n], P[k])
            for _ in range(10):
                m = (lo + hi) / 2
                lo, hi = (m, hi) if inside(m[:1], m[1:])[0] else (lo, m)
            out.append(lo)
    out = np.array(out)
    if len(out) < 3:
        return None
    area = abs((out[:, 0] * np.roll(out[:, 1], -1) - np.roll(out[:, 0], -1) * out[:, 1]).sum()) / 2
    whole = np.ptp(c[:, 0]) * np.ptp(c[:, 1])
    return out if area > whole * .06 else None


def masonry(bag, inside, x0, x1, y0, y1, course=2.6, long=5.2, z=0.0, proud=.5, joint=.1, mat="Rock", colors=STONE, seed=0, rough=.2, place=None, plain=False, dark=.56, wear=None):
    """Squared stones in courses, facing +Z, wherever inside(x, y) holds. `place` bends (x, y, z)
    points to where the wall really is. `plain` draws every stone as one flat face. `wear` takes
    the middle of a stone and says how much of its colour is left."""
    r = np.random.default_rng(seed)
    vs, fs, ts, base = [], [], [], 0
    place = place or (lambda p: p)
    y = y0
    while y < y1 - .05:
        h = min(course * r.uniform(.68, 1.35), y1 - y)
        if y1 - y - h < course * .45:
            h = y1 - y
        x = x0 - r.uniform(0, long)
        while x < x1:
            w = long * r.uniform(.4, 1.5)
            a, b = max(x, x0), min(x + w, x1)
            x += w
            if b - a < .5:
                continue
            c = clip([[a, y], [b, y], [b, y + h], [a, y + h]], inside)
            if c is None:
                continue
            tone = colors[r.integers(len(colors))] * r.uniform(.78, 1.16)
            if wear:
                tone = tone * wear((a + b) / 2, y + h / 2)
            out, m, n = proud + r.uniform(-rough, rough), c.mean(0), len(c)
            size = np.maximum(np.abs(c - m), .3)
            edge = m + (c - m) * np.maximum(1 - joint / 2 / size, .2)
            k = np.arange(n)
            j = (k + 1) % n
            cover = np.array([[0, q, q + 1] for q in range(1, n - 1)])
            if plain:
                vs.append(np.c_[edge, np.full(n, z + proud)])
                fs.append(cover + base)
                ts.append(np.tile(tone * .93, (n, 1)))
                base += n
                continue
            face = m + (c - m) * np.maximum(1 - (joint / 2 + .22) / size, .15)
            vs.append(np.r_[np.c_[edge, np.full(n, z)], np.c_[face, z + out + r.uniform(-.09, .09, n)]])
            fs.append(np.r_[cover + n, np.c_[k, j, j + n], np.c_[k, j + n, k + n]] + base)
            ts.append(np.r_[np.tile(tone * dark, (n, 1)), np.tile(tone, (n, 1)) * r.uniform(.94, 1.05, (n, 1))])
            base += 2 * n
        y += h
    if vs:
        o, x, y, z = place(np.array([[0., 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]]))
        f = np.concatenate(fs)
        bag.add((place(np.concatenate(vs)), f if np.cross(x - o, y - o) @ (z - o) > 0 else f[:, ::-1]), mat, tone=np.concatenate(ts), angle=20)


def icicles(bag, line, seed=0, most=3.2, every=.9, thick=.2, color="C9DCE6"):
    """Hanging in clusters along a line of points."""
    r = np.random.default_rng(seed)
    P = np.asarray(line, float)
    d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))]
    out = []
    s = r.uniform(0, every)
    while s < d[-1]:
        p = np.array([np.interp(s, d, P[:, k]) for k in range(3)])
        crowd = noise(p[None], 7, seed + 3)[0]
        if crowd > .42:
            h = most * (crowd - .3) * r.uniform(.4, 1.5)
            a = r.uniform(0, 2) + np.arange(4) * np.pi / 2
            ring = np.c_[np.cos(a) * thick, np.zeros(4), np.sin(a) * thick] * r.uniform(.6, 1.2)
            v = np.r_[ring, ring * .45 - [0, h * .55, 0], [[0, -h, 0]]] + p
            k = np.arange(4)
            j = (k + 1) % 4
            out.append((v, np.r_[np.c_[k, j, j + 4], np.c_[k, j + 4, k + 4], np.c_[k + 4, j + 4, np.full(4, 8)]]))
        s += every * r.uniform(.4, 1.6)
    if out:
        bag.add(both(*out), "Ice", color, alpha=.25, angle=60)


def snowcap(bag, line, wide, deep, seed=0, right=(0, 0, 1), ends=True, sides=7, step=3.0, color="EEF2F6", sag=.0):
    """Snow lying along the top of something: a soft, uneven roll over a line of points."""
    P = np.asarray(line, float)
    d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))]
    n = max(int(d[-1] / step), 2)
    s = np.linspace(0, d[-1], n + 1)
    C = np.array([[np.interp(x, d, P[:, k]) for k in range(3)] for x in s])
    right = np.broadcast_to(np.asarray(right, float), C.shape)
    wide = np.interp(s, d, wide) if np.ndim(wide) else np.full(len(C), float(wide))
    a = np.linspace(0, np.pi, sides)
    lump = .65 + .7 * fbm(C, 9, seed + 40)
    if ends:
        lump = lump * np.clip(np.minimum(s, d[-1] - s) / (step * .8), .12, 1)
    lean = (noise(C, 13, seed + 9) - .5) * .5
    rows = []
    for k, c in enumerate(C):
        x = -np.cos(a) * (wide[k] / 2 + .25 * lump[k]) + lean[k] * np.sin(a)
        y = np.sin(a) ** .7 * deep * lump[k] - (np.abs(np.cos(a)) > .98) * sag
        rows.append(c + x[:, None] * right[k] + y[:, None] * UP)
    v, f = grid(np.array(rows), True)
    nrm = mk.normals(v, f)
    if (nrm @ UP).mean() < 0:
        f = f[:, ::-1]
    bag.add((v, f), "Snow", color, tone=.93 + .1 * noise(v, 4, seed), angle=70)


# ---------------------------------------------------------------- the road

class Road:
    def __init__(self, path):
        d = json.load(open(path))
        self.F, self.half_, self.land = np.array(d["frames"]), np.array(d["half"]), np.array(d["land"])
        self.outs, self.zones, self.branch = np.array(d["outs"], float), d["zones"], d["branch"]

    def frame(self, s):
        """Middle of the road at s, its right, its own up."""
        x = np.clip(np.asarray(s, float) / 4, 0, len(self.F) - 1.001)
        i = x.astype(int)
        t = (x - i)[..., None]
        q = self.F[i] * (1 - t) + self.F[i + 1] * t
        return q[..., :3], q[..., 6:9], q[..., 9:12]

    def half(self, s):
        return np.interp(np.asarray(s, float) / 4, np.arange(len(self.half_)), self.half_)

    def at(self, s, lat, h=0.0):
        """A point beside or above the road."""
        o, r, u = self.frame(s)
        return o + np.asarray(lat, float)[..., None] * r + np.asarray(h, float)[..., None] * u

    def plumb(self, s):
        """Origin and turn of an upright model that stands on the road's middle at s, as
        Common.plumb places it: columns are right, up and back."""
        o, _, _ = self.frame(s)
        t = self.F[int(s // 4)][3:6] * (1 - s % 4 / 4) + self.F[int(s // 4) + 1][3:6] * (s % 4 / 4)
        z = -np.array([t[0], 0, t[2]]) / np.hypot(t[0], t[2])
        return o, np.c_[np.cross(UP, z), UP, z]

    def local(self, p, s):
        """World points as a model at plumb(s) has them."""
        o, R = self.plumb(s)
        return (np.asarray(p, float) - o) @ R

    def on(self, s, about):
        """(lat, h) beside the road at s -> points of a model that stands at Track.point(about)."""
        o, r, u = self.frame(about)
        R = np.c_[r, u, np.cross(r, u)]
        return lambda lat, h, at=s: (self.at(at, lat, h) - o) @ R

    def ground(self, s, lat):
        """Height of the land, in the world."""
        x = np.clip(np.asarray(s, float) / 12, 0, len(self.land) - 1.001)
        y = np.clip((np.asarray(lat, float) - self.outs[0]) / (self.outs[1] - self.outs[0]), 0, len(self.outs) - 1.001)
        i, j = x.astype(int), y.astype(int)
        a, b = x - i, y - j
        L = self.land
        return (L[i, j] * (1 - a) + L[i + 1, j] * a) * (1 - b) + (L[i, j + 1] * (1 - a) + L[i + 1, j + 1] * a) * b


road = Road(os.environ["ROAD"]) if os.environ.get("ROAD") else None
MODELS = {}


def model(fn):
    """Marks a function that returns (variants, reach)."""
    MODELS[fn.__name__] = fn
    return fn


def lighter(v, f, share):
    return mk.fewer(v, f, max(int(len(f) * share), 4))


# ---------------------------------------------------------------- Kettle tunnel

# The bore, seen the way you ride: half its outline from the walkway to the crown.
TUBE_FOOT, TUBE_A, TUBE_B, TUBE_Y = 26.5, 26.9, 20.6, 8.2


def tube_line(n, a=TUBE_A, b=TUBE_B, foot=TUBE_FOOT, y0=.5, low=5):
    """Points from the right foot up over the crown and down to the left foot."""
    y = np.linspace(y0, TUBE_Y, low, endpoint=False)
    side = np.c_[foot + (a - foot) * (y - y0) / (TUBE_Y - y0), y]
    t = np.linspace(0, np.pi, n)
    top = np.c_[a * np.cos(t), TUBE_Y + b * np.sin(t)]
    return np.r_[side, top, (side * [-1, 1])[::-1]]


def seep(z, y, seed, high=28.0):
    """How wet the lining is: threads that start at joints high up and run down the wall."""
    p = np.c_[z, np.zeros_like(z), np.zeros_like(z)]
    fine, wide = noise(p, 1.7, seed), noise(p, 13, seed + 5)
    run = smooth((fine - .46) / .2) * smooth((wide - .36) / .22)
    start = high * (.35 + .65 * noise(p, 5, seed + 8))
    return run * smooth((start - y) / 5) * (.35 + .65 * smooth(y / 9))


def lamplight(v, n):
    """What the row of lamps throws on the lining, about 0 to 1."""
    e = 0
    for z in range(-108, 109, 24):
        to = np.array([LAMP_X, LAMP_Y - .4, z]) - v
        d = np.linalg.norm(to, axis=1)
        l = to / d[:, None]
        e = e + np.maximum((n * l).sum(1), 0) * (.12 + .88 * smooth(l[:, 1] / .5)) / (d * d + 30)
    return np.clip(e / .0032, 0, 1.15)


def lining(bag, line, zs, seed, soot=.24, sheen=True, off=lambda x, y, z: None):
    """The skin of the bore between zs, painted pale to head height, sooty above."""
    bands = [(-1, 7.4, rgb("DCD7C8")), (7.4, 7.95, rgb("8A7446")), (7.95, 99, rgb("BDB9B0"))]
    y = line[:, 1]
    top = y.argmax()
    for low, high, c in bands:
        for half in (line[:top + 1], line[top:][::-1]):
            ys = half[:, 1]
            keep = (ys > low + 1e-6) & (ys < high - 1e-6)
            ends = [low if low > 0 else ys[0], high if high < 90 else ys.max()]
            xs = lambda q: np.interp(q, ys, half[:, 0])
            pts = np.r_[[[xs(ends[0]), ends[0]]], half[keep], [[half[ys.argmax(), 0] if high > 90 else xs(ends[1]), ends[1]]]]
            P = np.array([np.c_[pts, np.full(len(pts), z)] for z in zs])
            v, f = grid(P, half[0, 0] > 0)
            if (np.cross(v[f[0, 1]] - v[f[0, 0]], v[f[0, 2]] - v[f[0, 0]]) @ (np.array([0, 9, v[f[0, 0], 2]]) - v[f[0, 0]])) < 0:
                f = f[:, ::-1]
            mid = v[f].mean(1)
            cut = off(mid[:, 0], mid[:, 1], mid[:, 2])
            if cut is not None:
                f = f[~cut]
            wet = seep(v[:, 2] + np.sign(v[:, 0]) * 90, v[:, 1], seed) if sheen else np.zeros(len(v))
            grime = .9 + .2 * (fbm(v, 7, seed) - .5) * 2 - soot * smooth((v[:, 1] - 11) / 17) - (.22 * smooth((3 - v[:, 1]) / 2.6) if low < 0 else 0)
            t = c * grime[:, None]
            t = t * (1 - .62 * wet[:, None] * [1, .97, .92])
            t += .06 * (smooth((noise(v, 3.1, seed + 3) - .62) / .2) * (v[:, 1] > 8))[:, None]
            lit = lamplight(v, mk.normals(v, f))[:, None]
            t *= (.78 + .3 * lit) * (1 + lit * [.04, 0, -.07])
            bag.add((v, f), "Concrete", tone=t, angle=50)


def rib(line, z, wide=1.2, proud=.85, along=None):
    """A band round the bore, standing in from the lining."""
    d = np.gradient(line, axis=0)
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    n = np.c_[-d[:, 1], d[:, 0]]  # inward, for a line that runs from right to left over the top
    rows = [np.c_[line - n * .6, np.full(len(line), z + wide)], np.c_[line + n * proud, np.full(len(line), z + wide * .62)],
            np.c_[line + n * proud, np.full(len(line), z - wide * .62)], np.c_[line - n * .6, np.full(len(line), z - wide)]]
    return grid(np.array(rows), True)


def bore(seed, lod, niche=0, fans=False):
    """48 studs of Kettle tunnel, in the slope of the road."""
    b = Bag()
    L = 24
    line = tube_line([25, 13, 9][lod], low=[5, 3, 2][lod])
    zs = np.linspace(L, -L, [21, 7, 2][lod])
    def hole(x, y, z):
        return (np.sign(x) == niche) & (y < 10.6) & (np.abs(z + 12) < 5.2) if niche and lod < 2 else None
    if niche and lod < 2:
        zs = np.unique(np.r_[zs[np.abs(zs + 12) > 6], -12 + np.linspace(-5, 5, 5 if lod == 0 else 2)])[::-1]
        for s in (1, -1):
            k = np.argmin(np.abs(line[:, 1] - 10.4) + (np.sign(line[:, 0]) != s) * 99)
            line[k, 1] = 10.4
            line[k, 0] = s * TUBE_A * np.sqrt(1 - ((10.4 - TUBE_Y) / TUBE_B) ** 2)
    lining(b, line, zs, seed, off=hole)
    if True:
        for z in (24, 0) if lod < 2 else (24,):  # one covers the joint with the stretch before
            low = line[(line[:, 1] > 0)]
            v, f = rib(low, z)
            g = .95 - .3 * smooth((v[:, 1] - 11) / 17) + .1 * (noise(v, 4, seed + 7) - .5)
            lit = lamplight(v, mk.normals(v, f))[:, None]
            b.add((v, f), "Concrete", tone=rgb("B6B2A8") * g[:, None] * (.8 + .3 * lit) * (1 + lit * [.04, 0, -.07]), angle=30)
    # The walk along each side: a kerb-high slab, a channel under a grating, and the foot of the wall.
    for s in (1, -1):
        prof = np.array([[22.2, .3], [22.3, .6], [24.9, .6], [24.9, .42], [25.8, .42], [25.8, .56], [27, .56]]) * [s, 1]
        if lod == 2:
            prof = prof[[1, 6]]
        zw = np.linspace(L, -L, [17, 5, 2][lod])
        v, f = grid(np.array([np.c_[prof, np.full(len(prof), z)] for z in zw]), s < 0)
        b.add((v, f), "Concrete", tone=rgb("8C8A85") * (.8 + .3 * fbm(v, 5, seed + 11))[:, None], angle=20)
        if lod == 0:
            n = 40
            for k in range(n):
                z = L - (k + .5) * 48 / n
                q = np.array([[s * 24.95, .5, z + .33], [s * 25.75, .5, z + .33], [s * 25.75, .5, z - .33], [s * 24.95, .5, z - .33]])
                b.add((q, np.array([[0, 1, 2], [0, 2, 3]])[:, :: s]), "Metal", tone=rgb("4C4E50"), angle=20)
    if lod < 2:  # trays of cable on the right and left, a fire main on the left
        for s in (1, -1):
            x = TUBE_A * np.sqrt(1 - ((15.6 - TUBE_Y) / TUBE_B) ** 2)
            for dx, y, w, h in ((-1.4, 15.4, 1.8, .1), (-2.3, 15.65, .1, .6), (-.5, 15.65, .1, .6)):
                b.add(box((w, h, 48), (s * (x + dx), y, 0)), "Metal", tone=rgb("8A8F93") * .9, angle=20)
            if lod == 0:
                for k, (dx, r) in enumerate([(-.85, .17), (-1.25, .13), (-1.6, .2), (-2.0, .12)]):
                    pts = [[s * (x + dx), 15.55 + r + .03 * np.sin(z * .8 + k), z] for z in (L, 8, -8, -L)]
                    b.add(tube(pts, r, 5), "Rubber", tone=rgb(["2A2C2E", "35373A", "26282A", "5A3A32"][k]))
                for z in np.arange(-20, 21, 8.0):
                    b.add(box((2.6, .22, .3), (s * (x - 1.1), 15.28, z)), "Metal", tone=rgb("777C80"))
                    b.add(beam([s * (x - .1), 13.9, z], [s * (x - 2), 15.2, z], .18), "Metal", tone=rgb("777C80"))
        y = 9.7
        x = -TUBE_A * np.sqrt(1 - ((y - TUBE_Y) / TUBE_B) ** 2) + .85
        red = rgb("7E4038")
        if niche != -1:
            b.add(tube([[x, y, L], [x, y, -L]], .4, 8 if lod == 0 else 5), "Metal", tone=red)
            if lod == 0:
                for z in (-18, -6, 6, 18):
                    b.add(put(lathe([(.4, -.2), (.68, -.2), (.68, .2), (.4, .2)], 8), (x, y, z), turn("x", 90)), "Metal", tone=red * .8, angle=30)
                    b.add(box((1.1, .3, .4), (x - .5, y - .5, z + 3)), "Metal", tone=rgb("777C80"))
        # Lamp cases under the crown; their glass is a part of the server's, so it can light.
        for z in (12, -12):
            hang = TUBE_Y + TUBE_B * np.sqrt(1 - (LAMP_X / TUBE_A) ** 2)
            b.add(box((1.7, .8, 6.2), (LAMP_X, LAMP_Y + .55, z), bevel=.18 if lod == 0 else 0), "Metal", tone=rgb("6D7174"))
            if lod == 0:
                for dz in (-2, 2):
                    b.add(box((.25, hang - LAMP_Y - .7, .25), (LAMP_X, (hang + LAMP_Y + .9) / 2, z + dz)), "Metal", tone=rgb("5A5E61"))
        if fans:
            for x in (3.2, 9.6):
                y = 24.3
                r = 2.05
                k = 14 if lod == 0 else 8
                out = [(r * .86, -5.6), (r * 1.06, -5.6), (r, -5), (r, -2.4), (r * 1.05, -2.3), (r * 1.05, -2.1), (r, -2), (r, 2), (r * 1.05, 2.1), (r * 1.05, 2.3), (r, 2.4), (r, 5), (r * 1.06, 5.6), (r * .86, 5.6)] if lod == 0 else [(r, -5.6), (r, 5.6)]
                b.add(put(lathe(out, k), (x, y, 0), turn("x", 90)), "Metal", tone=rgb("8D9296"), angle=30)
                b.add(put(lathe([(r * .86, -5.6), (r * .8, 0), (r * .86, 5.6)], k), (x, y, 0), turn("x", 90) @ np.diag([-1, 1, 1.])), "Metal", tone=rgb("2C2E30"), angle=60)
                if lod == 0:
                    for sgn in (1, -1):
                        b.add(put(lathe([(0, 1.0), (.5, .8), (.62, 0), (.62, -.6)][::-1], 8), (x, y, sgn * 3.4), turn("x", 90 * sgn)), "Metal", tone=rgb("55595C"))
                        for a in range(6):
                            b.add(box((.62, r * 1.62, .1), (x, y, sgn * 3), turn("z", a * 60) @ turn("y", 28)), "Metal", tone=rgb("3C3F42"))
                    for z in (-3.6, 3.6):
                        top = TUBE_Y + TUBE_B * np.sqrt(1 - (x / TUBE_A) ** 2)
                        for dx in (-1.5, 1.5):
                            b.add(beam((x + dx, y + 1.3, z), (x + dx * .7, top + .2, z), .22), "Metal", tone=rgb("5A5E61"))
    if niche and lod < 2:  # a refuge in the wall: door, telephone, extinguishers
        s, first = niche, len(b.rows)
        deep, w, h, foot = 4.6, 10, 9.9, TUBE_FOOT
        q = lambda a, b_, c, d: (np.array([a, b_, c, d], float), np.array([[0, 1, 2], [0, 2, 3]]))
        x0, x1 = s * (foot - .15), s * (foot + deep)
        y0, z0 = .55, w / 2
        faces = [q((x1, y0, z0), (x1, y0, -z0), (x1, h, -z0), (x1, h, z0)), q((x0, y0, z0), (x1, y0, z0), (x1, h, z0), (x0, h, z0)),
                 q((x1, y0, -z0), (x0, y0, -z0), (x0, h, -z0), (x1, h, -z0)), q((x0, h, z0), (x1, h, z0), (x1, h, -z0), (x0, h, -z0)), q((x0, y0, z0), (x0, y0, -z0), (x1, y0, -z0), (x1, y0, z0))]
        for k, (v, f) in enumerate(faces):
            n = np.cross(v[1] - v[0], v[2] - v[0])
            if n @ (np.array([s * foot, 5, 0]) - v.mean(0)) < 0:
                f = f[:, ::-1]
            b.add((v, f), "Concrete", tone=rgb("C9C4B4") * [.92, .8, .8, .55, .5][k], angle=20)
        # A frame of steel round the mouth
        for z in (-z0 - .25, z0 + .25):
            b.add(box((.9, h + .3, .7), (s * (foot - .05), h / 2 + .4, z)), "Metal", tone=rgb("5E6A5C"))
        b.add(box((.9, .8, w + 1.2), (s * (foot + .05), h + .5, 0)), "Metal", tone=rgb("5E6A5C"))
        if lod == 0:
            b.add(box((.3, 7.4, 4.2), (x1 - s * .1, 4.3, -2), bevel=.08), "Metal", tone=rgb("3F5A4A"))
            b.add(box((.35, .25, .9), (x1 - s * .35, 4.2, -.5)), "Metal", tone=rgb("A8ADB0"))
            b.add(box((.9, 2.6, 2), (x1 - s * .4, 4.9, 3), bevel=.12), "SmoothPlastic", tone=rgb("A5642F"))
            for z in (1.0, 1.9):
                b.add(put(lathe([(.0, 0), (.36, 0), (.36, 1.7), (.16, 2.1), (0, 2.15)], 8), (x1 - s * .7, .55, z)), "SmoothPlastic", tone=rgb("8C2F2A"))
        for row in b.rows[first:]:
            row[0] = row[0] + [0, 0, -12]
    return b.level([9, 9, 0][lod], .55)


LAMP_X, LAMP_Y = -8.5, 25.2


@model
def KettleBore():
    kinds = [dict(seed=1), dict(seed=2, niche=1), dict(seed=3, fans=True), dict(seed=4, niche=-1), dict(seed=5)]
    return [[bore(lod=k, **o) for k in range(3)] for o in kinds], (120, 330, 900)


def stone(bag, quad, z0, z1, tone, bevel=.22, mat="Rock", dark=.45):
    """One dressed stone: a four-cornered face in x, y brought forward from z0 to z1."""
    c = np.asarray(quad, float)
    if (c[:, 0] * np.roll(c[:, 1], -1) - np.roll(c[:, 0], -1) * c[:, 1]).sum() < 0:
        c = c[::-1]
    m = c.mean(0)
    size = np.linalg.norm(c - m, axis=1, keepdims=True)
    edge, face = m + (c - m) * (1 - .1 / size), m + (c - m) * (1 - (bevel + .1) * 1.4 / size)
    v = np.r_[np.c_[edge, np.full(4, z0)], np.c_[edge, np.full(4, z1 - bevel)], np.c_[face, np.full(4, z1)]]
    k = np.arange(4)
    j = (k + 1) % 4
    f = np.r_[[[8, 9, 10], [8, 10, 11]], np.c_[k, j, j + 4], np.c_[k, j + 4, k + 4], np.c_[k + 4, j + 4, j + 8], np.c_[k + 4, j + 8, k + 8]]
    t = np.r_[np.tile(tone * dark, (4, 1)), np.tile(tone * .85, (4, 1)), np.tile(tone, (4, 1))]
    bag.add((v, f), mat, tone=t, angle=20)


def shifted(line, out):
    """The bore's outline moved outward."""
    d = np.gradient(line, axis=0)
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    return line + np.c_[d[:, 1], -d[:, 0]] * out


def mouth(x, y, out):
    """Whether x, y lies in the opening of the bore grown by `out`."""
    x, y = np.abs(x), np.asarray(y, float)
    return np.where(y < TUBE_Y, x < TUBE_A + out, (x / (TUBE_A + out)) ** 2 + ((y - TUBE_Y) / (TUBE_B + out)) ** 2 < 1)


ASHLAR = [rgb("9A958A"), rgb("8F8C84"), rgb("A39C8C"), rgb("88867F"), rgb("979078")]
DRIFT = "EEF2F6"


@model
def KettlePortalUpper():
    """The old mouth of 1912: rough courses, a ring of dressed stones, and winter on top of it."""
    def level(lod):
        b, r = Bag(), np.random.default_rng(12)
        ring, inner = 4.4, -.5
        crown, high = 47.0, 41.0  # top of the wall in the middle, and the cornice under its parapet
        steps = [(-66, 25), (-52, 36), (-38, crown), (38, crown), (52, 38), (66, 30), (80, 22), (93, 14)]
        left, right = -66.0, 92.0

        def top(x):
            x = np.asarray(x, float)
            return np.select([x < -52, x < -38, x <= 38, x <= 52, x <= 66, x <= 80], [27, 37, crown, 39, 31, 23], 15)

        def bend(p):  # the wings come forward to hold the cutting
            p = p.copy()
            far = np.maximum(np.abs(p[:, 0]) - 38, 0)
            a = np.radians(24)
            z = p[:, 2].copy()
            p[:, 0] = np.sign(p[:, 0]) * (np.minimum(np.abs(p[:, 0]), 38) + far * np.cos(a) - z * (far > 0) * np.sin(a))
            p[:, 2] = z * np.where(far > 0, np.cos(a), 1) + far * np.sin(a)
            p[:, 2] -= .035 * p[:, 1] * (far > 0)  # and lean back
            return p

        wall = lambda x, y: (y < top(x) - .05) & ~mouth(x, y, ring - .3)
        if lod < 2:
            masonry(b, wall, left, right, -14, crown, course=2.7, long=5.6, colors=STONE, seed=4, place=bend, plain=lod == 1, wear=lambda x, y: (1 - .3 * smooth((y - float(top(x)) + 9) / 9) * (noise(np.array([[x, 0, 0]]), 6, 3)[0] + .2)) * (1 - .28 * smooth((4 - y) / 8)))
        # The body behind the stones, so there is no way to look past them.
        arch = shifted(tube_line(15 if lod < 2 else 9), .2)[::-1]
        arch = np.r_[[[arch[0, 0], -14]], arch, [[arch[-1, 0], -14]]]
        body = np.r_[[[-38, -14], [-38, crown - .2], [38, crown - .2], [38, -14]][::1], arch[::-1]]
        b.add(slab(body, -8, 0 if lod < 2 else .5), "Rock", tone=rgb("77746E") * (.6 if lod < 2 else 1.1), angle=20)
        for x0, x1, h in [(-66, -52, 27), (-52, -38, 37), (38, 52, 39), (52, 66, 31), (66, 80, 23), (80, 92, 15)]:
            v, f = box((x1 - x0 + .02, h + 14 - .2, 4), ((x0 + x1) / 2, (h - 14 - .2) / 2, -2.1 if lod < 2 else -1.5))
            b.add((bend(v), f), "Rock", tone=rgb("77746E") * (.6 if lod < 2 else 1.1), angle=20)
        # The ring
        line = tube_line(49, low=4, y0=-8)
        d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(line, axis=0), axis=1))]
        n = 42 if lod < 2 else 13
        at = lambda q, out: np.array([np.interp(q, d, shifted(line, out)[:, k]) for k in (0, 1)])
        if lod < 2:
            for k in range(n):
                key = k == n // 2 - 1  # the keystone takes two places
                if k == n // 2:
                    continue
                a, c = d[-1] * k / n, d[-1] * (k + 1 + key) / n
                far = ring + (1.5 if key else (.5 if k % 2 else -.2))
                t = ASHLAR[r.integers(5)] * r.uniform(.93, 1.1) * (1.12 if key else 1)
                stone(b, [at(a, inner), at(c, inner), at(c, far), at(a, far)], -.6, 1.7 if key else 1.15 + r.uniform(-.07, .07), t, .24 if lod == 0 else .02)
        # Inside the ring the vault goes on in stone until the lining takes over, in the slope of the road.
        rows = [1.0, -2, -5, -8, -11] if lod == 0 else [1, -11]
        m = n if lod == 0 else 15
        for j in range(len(rows) - 1):
            for k in range(m):
                a, c = d[-1] * k / m, d[-1] * (k + 1) / m
                p, q = at(a, inner), at(c, inner)
                y = lambda z: .13 * z
                quad = np.array([[*p, rows[j]], [*q, rows[j]], [*q, rows[j + 1]], [*p, rows[j + 1]]])
                quad[:, 1] += .13 * np.minimum(quad[:, 2], 0)
                t = ASHLAR[r.integers(5)] * r.uniform(.8, 1.0) * (.92 - .12 * j)
                b.add((quad, np.array([[0, 2, 1], [0, 3, 2]])), "Rock", tone=t, angle=12)
        # Buttresses, cornice, parapet
        for s in (-1, 1):
            if lod == 0:
                y = -14.0
                while y < high - .5:
                    h = min(3.1 * r.uniform(.9, 1.1), high - y)
                    b.add(box((6.2 + r.uniform(-.1, .1), h - .14, 3.6), (s * 34.6, y + h / 2, .7), bevel=.22), "Rock", tone=ASHLAR[r.integers(5)] * r.uniform(.9, 1.08), angle=20)
                    y += h
                b.add(box((7.4, 1.4, 4.6), (s * 34.6, high - 1.1, .9), bevel=.25), "Rock", tone=ASHLAR[2] * 1.05, angle=20)
            else:
                b.add(box((6.2, high + 14, 3.6), (s * 34.6, (high - 14) / 2, .7)), "Rock", tone=ASHLAR[1], angle=20)
        n = 14 if lod == 0 else 1
        for k in range(n):
            w = 78 / n
            b.add(box((w - .1, 1.5, 3.4), (-39 + (k + .5) * w, high + .3, .4), bevel=.3 if lod == 0 else 0), "Rock", tone=ASHLAR[r.integers(5)] * 1.06, angle=20)
        if lod == 0:  # blocks that carry the cornice
            for x in np.linspace(-30, 30, 21):
                b.add(box((1.1, 1.5, 1.7), (x, high - 1.1, .9), bevel=.12), "Rock", tone=ASHLAR[r.integers(5)] * .95, angle=20)
        # Copings, and the snow on them
        runs = [(-38.6, 38.6, crown)] + [(-66.5, -52.2, 27), (-52, -38.6, 37), (38.6, 52, 39), (52.2, 66, 31), (66.2, 80, 23), (80.2, 92.5, 15)]
        for x0, x1, h in runs:
            k = max(int((x1 - x0) / 6.5), 1) if lod == 0 else 1
            for q in range(k):
                w = (x1 - x0) / k
                v, f = box((w - .12, 1.1, 4.6), (x0 + (q + .5) * w, h + .5, -1.4), bevel=.2 if lod == 0 else 0)
                b.add((bend(v), f), "Rock", tone=ASHLAR[r.integers(5)] * r.uniform(.95, 1.08), angle=20)
            p = np.array([[x, h + 1.0, -1.5] for x in np.linspace(x0 + .4, x1 - .4, 9)])
            q = bend(p)
            side = bend(p + [0, 0, 1]) - q
            if lod < 2:
                snowcap(b, q, 4.4, 2.6 if h == crown else 2.0, seed=int(h), right=np.array([side[0]] * (max(int(np.linalg.norm(q[-1] - q[0]) / (3 if lod == 0 else 7)), 2) + 1)), sides=7 if lod == 0 else 4, step=3 if lod == 0 else 7)
            else:
                v, f = box((x1 - x0, 1.8, 4.6), ((x0 + x1) / 2, h + 1.9, -1.4))
                b.add((bend(v), f), "Snow", DRIFT, tone=.96)
        if lod == 0:
            icicles(b, [[-38, high - .4, 2.0], [38, high - .4, 2.0]], 5, 3.4)
            for x0, x1, h in runs[1:]:
                icicles(b, bend(np.array([[x0, h, .95], [x1, h, .95]])), int(h), 2.6)
            low = shifted(tube_line(41), .45)
            low = low[np.abs(low[:, 0]) < 17]
            icicles(b, np.c_[low, np.full(len(low), 1.05)], 9, 2.4, every=.7, thick=.15)
        # The name, cut proud on a dressed slab, and the year on the keystone
        if lod < 2:
            b.add(box((37, 5.2, .9), (0, 37.0, .55), bevel=.2 if lod == 0 else 0), "Rock", tone=rgb("A8A294"), angle=20)
            b.add(put(text("KETTELTUNNEL", 3.6, .35, 1.08), (0, 37.0, .98)), "Rock", tone=rgb("3E3C38"), angle=20)
        if lod == 0:
            b.add(put(text("1912", 1.7, .22), (0, TUBE_Y + TUBE_B + 2.5, 1.7)), "Rock", tone=rgb("3E3C38"), angle=20)
            for s in (-1, 1):  # old iron lanterns; their glass is the server's
                b.add(both(beam((s * 34.6, 22.6, 2.4), (s * 34.6, 23.4, 5.2), .3), beam((s * 34.6, 20.2, 2.5), (s * 34.6, 23.2, 4.9), .22), box((1, 3.4, .35), (s * 34.6, 21.6, 2.65), bevel=.08)), "Metal", tone=rgb("2B2D2F"))
                b.add(put(lathe([(0, 1.15), (.5, .85), (1.05, .5), (1.05, .35), (.8, .3)][::-1], 6), (s * 34.6, 22.6, 5.2)), "Metal", tone=rgb("2B2D2F"), angle=20)
                b.add(put(lathe([(0, -2.2), (.6, -2.1), (.72, -1.75), (.6, -1.7)], 6), (s * 34.6, 22.6, 5.2)), "Metal", tone=rgb("2B2D2F"), angle=20)
                for a in range(6):
                    x, z = np.cos(a * np.pi / 3) * .76, np.sin(a * np.pi / 3) * .76
                    b.add(beam((s * 34.6 + x, 20.8, 5.2 + z), (s * 34.6 + x, 23.0, 5.2 + z), .1), "Metal", tone=rgb("2B2D2F"))
        return b.level([14, 14, 0][lod], .5, 18)
    return [[level(0), level(1), level(2)]], (230, 520, 1200)


CAST = rgb("A5A29B")


def formwork(bag, inside, x0, x1, y0, y1, w=8.0, h=6.0, z=0.0, seed=0, place=None, color=CAST, stain=.35, fine=True, tops=None):
    """Cast concrete facing +Z: boards' joints, the holes of the ties, water that ran down it."""
    place = place or (lambda p: p)
    r = np.random.default_rng(seed)
    nx, ny = max(round((x1 - x0) / w), 1), max(round((y1 - y0) / h), 1)
    w, h = (x1 - x0) / nx, (y1 - y0) / ny
    vs, fs, ts, base = [], [], [], 0
    dots = []
    for i in range(nx):
        for j in range(ny):
            g = .06
            a, b, c, d = x0 + i * w + g, x0 + (i + 1) * w - g, y0 + j * h + g, y0 + (j + 1) * h - g
            q = clip([[a, c], [b, c], [b, d], [a, d]], inside)
            if q is None:
                continue
            whole = len(q) == 4 and np.allclose(q, [[a, c], [b, c], [b, d], [a, d]])
            if whole:
                k = 3 if fine else 1
                u, w_ = np.meshgrid(np.linspace(a, b, k + 1), np.linspace(c, d, k + 1))
                v, f = grid(np.dstack([u, w_, np.full(u.shape, z)]), True)
            else:
                v, f = fan(np.c_[q, np.full(len(q), z)])
            tone = color * r.uniform(.93, 1.06)
            high = tops(v[:, 0]) if tops else y1
            line = noise(np.c_[v[:, 0], np.zeros((len(v), 2))], 2.3, seed + 2)
            run = smooth((line - .45) / .3) * smooth(1 - (high - v[:, 1]) / 26)
            t = tone * (1 - stain * run)[:, None] * (.92 + .16 * fbm(v, 6, seed))[:, None]
            vs.append(v), fs.append(f + base), ts.append(t)
            base += len(v)
            if fine and whole:
                dots += [(a + w * .25, c + h * .5), (a + w * .75, c + h * .5)]
    if vs:
        bag.add((place(np.concatenate(vs)), np.concatenate(fs)), "Concrete", tone=np.concatenate(ts), angle=20)
    for x, y in dots:
        a = np.arange(5) / 5 * 2 * np.pi
        v, f = fan(np.c_[x + .14 * np.cos(a), y + .14 * np.sin(a), np.full(5, z + .02)])
        bag.add((place(v), f), "Concrete", tone=color * .5)


@model
def KettlePortalLower():
    """The mouth of the sixties: cast concrete, wing walls, and a roof on columns against slides.
    Seen from inside as you leave, so the open side of the roof is what counts."""
    long, X, H = 40.0, 27.6, 29.2

    def level(lod):
        b = Bag()
        turned = turn("y", 180)  # its face looks down the road, toward -Z
        out = lambda p: p @ turned.T
        high = 50.0
        top = lambda x: np.where(np.abs(x) < 36, high, np.maximum(high - 1 - (np.abs(x) - 36) * .78, 3))

        def bend(p):
            p = p.copy()
            far = np.maximum(np.abs(p[:, 0]) - 36, 0)
            a = np.radians(28)
            p[:, 0], p[:, 2] = np.sign(p[:, 0]) * (np.minimum(np.abs(p[:, 0]), 36) + far * np.cos(a)), p[:, 2] + far * np.sin(a) - .05 * p[:, 1] * np.minimum(far / 6, 1)
            return out(p)

        face = lambda x, y: (y < top(x)) & ~mouth(x, y, -.1)
        for k, (x0, x1) in enumerate(((-92, -36.01), (-36, 36), (36.01, 92))):
            formwork(b, face, x0, x1, -16, 50, w=9.2 if lod < 2 else 23, h=6 if lod < 2 else 16, z=.1, seed=2 + k, place=bend, fine=lod == 0, tops=top)
        arch = tube_line(17 if lod < 2 else 9)[::-1]
        arch = np.r_[[[arch[0, 0], -16]], arch, [[arch[-1, 0], -16]]]
        wing = [[36, high], [94, top(np.array(94.))], [94, -16]]
        for x0, x1 in ((-94, -36), (36, 94)):
            n = 6 if lod == 0 else 2
            xs = np.linspace(x0, x1, n + 1)
            for k in range(n):
                y = top(xs[k:k + 2])
                q = np.array([[xs[k], -16, -4], [xs[k + 1], -16, -4], [xs[k + 1], y[1], -4], [xs[k], y[0], -4], [xs[k], -16, 0], [xs[k + 1], -16, 0], [xs[k + 1], y[1], 0], [xs[k], y[0], 0]])
                f = np.array([[0, 3, 2], [0, 2, 1], [4, 5, 6], [4, 6, 7], [3, 7, 6], [3, 6, 2], [0, 4, 7], [0, 7, 3], [1, 2, 6], [1, 6, 5]])
                b.add((bend(q), f), "Concrete", tone=CAST * .55, angle=20)
                c = np.array([[xs[k], y[0], -4.6], [xs[k + 1], y[1], -4.6], [xs[k + 1], y[1], .7], [xs[k], y[0], .7]])
                up = c + [0, 1.1, 0]
                b.add((bend(np.r_[c, up]), np.array([[4, 7, 6], [4, 6, 5], [3, 2, 6], [3, 6, 7], [1, 0, 4], [1, 4, 5], [0, 1, 2], [0, 2, 3]])), "Concrete", tone=CAST * 1.02, angle=20)
        body = np.r_[[[-36, -16], [-36, high], [36, high], [36, -16]], arch[::-1]]
        v, f = slab(body, -7, 0)
        b.add((out(v), f), "Concrete", tone=CAST * .55, angle=20)
        b.add(box((73.4, 1.2, 8.4), (0, high + .5, 3.0), bevel=.15 if lod == 0 else 0), "Concrete", tone=CAST * 1.03, angle=20)
        if lod < 2:
            snowcap(b, [[-36, high + 1, 3], [36, high + 1, 3]], 7.6, 2.4, seed=4, step=4 if lod == 0 else 10, sides=6 if lod == 0 else 4)

        # The roof against slides, 40 studs of it. The road slopes away under it, and it with the road.
        fall = .13
        slope = lambda v: np.c_[v[:, 0], v[:, 1] + fall * np.minimum(v[:, 2], 0), v[:, 2]]
        zs = np.linspace(0, -long, 9 if lod == 0 else 3 if lod == 1 else 2)
        prof = np.array([[-X - 2.6, H + 2.4], [-X - 2.6, H], [-X, H], [-X, H - 1.6], [-X + 1.6, H], [X - 1.8, H], [X - .4, H - 1.3], [X + 3.4, H - 1.3], [X + 3.4, H - 1.0], [X + 4.2, H - 1.0], [X + 4.2, H + 4.4], [X + 3.0, H + 4.4], [X + 3.0, H + 2.4]])
        v, f = sweep(prof, [(np.array([0, fall * z, z]), np.array([1., 0, 0]), UP) for z in zs])
        g = .78 + .3 * fbm(v, 5, 6)
        b.add((v, f), "Concrete", tone=CAST * (g * np.where(v[:, 1] - fall * v[:, 2] < H + .1, .86, 1))[:, None], angle=20)
        # Hill side: a wall. Valley side: columns with splayed heads.
        nz = 5 if lod == 0 else 1
        for k in range(nz):
            z0, z1 = -long * k / nz, -long * (k + 1) / nz
            for j in range(4 if lod == 0 else 1):
                m = 4 if lod == 0 else 1
                y0, y1 = -8 + (H + 7.6) * j / m, -8 + (H + 7.6) * (j + 1) / m
                q = np.array([[-X, y0, z0 - .06], [-X, y0, z1 + .06], [-X, y1 - .1, z1 + .06], [-X, y1 - .1, z0 - .06]])
                t = CAST * (.86 + .14 * np.random.default_rng(k * 9 + j).uniform()) * np.array([.8, .8, 1, 1])[:, None] ** (j == 0)
                b.add((slope(q), np.array([[0, 1, 2], [0, 2, 3]])), "Concrete", tone=t, angle=20)
        b.add((slope(box((2.4, H + 8, long), (-X - 1.25, H / 2 - 4, -long / 2))[0]), BOXF), "Concrete", tone=CAST * .8, angle=20)
        for z in (-13.0, -26.5, -38.6):
            y = fall * z
            w = 1.5
            head = np.array([[X - .2, -14], [X - .2, 18.5], [X - 1.0, H - 1.3], [X + 3.4, H - 1.3], [X + 3.2, 18.5], [X + 3.2, -14]])
            v, f = slab(head, -w, w, (0, y, z))
            b.add((v, f), "Concrete", tone=CAST * (.72 + .3 * smooth((v[:, 1] + 1) / 10))[:, None], angle=20)
            if lod == 0:  # splay along the road too
                for sg in (-1, 1):
                    q = slab([[0, 21], [0, H - 1.3], [sg * 3.2, H - 1.3]], X - .9, X + 3.3)
                    v = np.c_[q[0][:, 2], q[0][:, 1] + y, q[0][:, 0] + z + sg * (w - .05)]
                    b.add((v, q[1] if sg < 0 else q[1]), "Concrete", tone=CAST * .9, angle=20)
        # Earth and snow behind the upstand
        P = []
        for x in np.linspace(-X - 2.4, X + 2.9, 9 if lod == 0 else 4):
            P.append([[x, 0, z] for z in np.linspace(1, -long + .3, 9 if lod == 0 else 3)])
        P = np.array(P, float)
        q = P.reshape(-1, 3)
        q[:, 1] = H + 3.0 + 4.2 * smooth((q[:, 2] + 34) / 30) + 3 * smooth((-q[:, 0] - 4) / 24) + 1.6 * fbm(q, 11, 3) + fall * q[:, 2] - 1.2 * smooth((-long + 4 - q[:, 2] + 4) / 5)
        v, f = grid(q.reshape(P.shape))
        f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
        b.add((v, f), "Snow", DRIFT, tone=.93 + .08 * noise(v, 5, 2), angle=70)
        for rim in (q.reshape(P.shape)[:, -1], q.reshape(P.shape)[0], q.reshape(P.shape)[-1]):  # down to the slab at its open edges
            low = rim.copy()
            low[:, 1] = H + 2.2 + fall * low[:, 2]
            b.add(toward(grid(np.array([low, rim])), rim.mean(0) - P.reshape(-1, 3).mean(0)), "Snow", DRIFT, tone=.92)
        if lod == 0:
            icicles(b, [[X + 4.1, H - 1.0, -2], [X + 4.1, H - 1.0 - fall * long, -long + .5]], 21, 2.4)
            b.add(put(both(*[box((.25, 3.6, .25), (x, 1.8, 0)) for x in np.linspace(-34, 34, 18)], box((70, .22, .22), (0, 3.6, 0)), box((70, .16, .16), (0, 1.9, 0))), (0, high + 1, -.6)), "Metal", tone=rgb("8D9296"))
        return b.level([14, 0, 0][lod], .5, 16)
    return [[level(0), level(1), level(2)]], (200, 480, 1200)


# ---------------------------------------------------------------- the avalanche gallery

BAY = 24.5
MIDDLE = 4668.5  # the road bends and falls evenly all along here, so one stretch fits everywhere


def carried(lat, h, s, about=MIDDLE):
    """Points beside the road at distances s, in a model that stands on the road at `about`."""
    o, r, u = road.frame(about)
    return (road.at(np.asarray(s, float), np.asarray(lat, float), np.asarray(h, float)) - o) @ np.c_[r, u, np.cross(r, u)]


def along(profile, s, about=MIDDLE):
    """An outline (lat, h) drawn along the road, as rows of points."""
    p = np.asarray(profile, float)
    return np.array([carried(p[:, 0], p[:, 1], np.full(len(p), x), about) for x in s])


def strip(bag, profile, s, tone, mat="Concrete", about=MIDDLE, flip=False, angle=25, inside=None):
    """A skin of that outline. `tone` takes (lat, h, s) of every point."""
    p = np.asarray(profile, float)
    v, f = grid(along(p, s, about), flip)
    lat, h, d = np.tile(p[:, 0], len(s)), np.tile(p[:, 1], len(s)), np.repeat(s, len(p))
    bag.add((v, f), mat, tone=tone(lat, h, d) if callable(tone) else tone, angle=angle)


def laid(bag, m, about=MIDDLE, **look):
    """A shape given in (lat, h, distance from `about` down the road)."""
    v, f = m
    bag.add((carried(v[:, 0], v[:, 1], about - v[:, 2], about), f), **look)


def gallery(seed, lod, fill=(1, 1)):
    """Two bays of the gallery: slab, beams, columns to the valley, a wall to the mountain. `fill`
    says how far the slope has been filled up against it, at the upper and the lower end."""
    b = Bag()
    s0, s1 = MIDDLE - BAY, MIDDLE + BAY
    s = np.linspace(s0, s1, [17, 7, 3][lod])
    V, W = -28.6, 27.6  # the line of the columns and the face of the wall
    under = lambda lat: 25.8 + (lat - V) * .046
    P3 = lambda lat, h, d: np.c_[lat, h, d + seed * 211]
    def cast(k=1.0, c=CAST):
        return lambda lat, h, d: c * k * (.84 + .3 * fbm(P3(lat, h, d), 7, seed))[:, None]
    # Underside, in the shade of itself, with soot along the joints and lime where water came through
    xs = np.linspace(V + 1.4, W, [9, 4, 2][lod])
    def soffit(lat, h, d):
        t = cast(.8)(lat, h, d)
        leak = smooth((noise(P3(lat * .25, h * 0, d), 2.4, seed + 4) - .62) / .2) * smooth((noise(P3(lat * .1, h * 0, d), 9, seed + 6) - .5) / .3)
        return t * (1 - .42 * leak)[:, None]
    strip(b, np.c_[xs, under(xs)], s, soffit, flip=True)
    # Edge beam: drip groove, upstand against the snow, and the streaks that run down its face
    edge = np.array([[V + 1.4, under(V)], [V + 1.4, 24.2], [V - 1.5, 24.2], [V - 1.5, 24.45], [V - 1.8, 24.45], [V - 1.8, 24.2], [V - 2.6, 24.2], [V - 2.6, 31.4], [V - 1.2, 31.4], [V - 1.2, 28]])
    if lod:
        edge = edge[[0, 1, 6, 7, 8, 9]]
    def face(lat, h, d):
        run = smooth((noise(P3(lat * 0, h * 0, d), 1.5, seed + 2) - .45) / .25)
        return CAST * 1.04 * ((.86 + .22 * fbm(P3(lat, h, d), 6, seed)) * (1 - .4 * run * smooth((h - 23) / 8) * (lat < V - 2)))[:, None]
    strip(b, edge, s, face, flip=True)
    if lod < 2:
        laid(b, box((1.7, .7, 5.4), (-6, under(-6) - .5, 0), bevel=.15 if lod == 0 else 0), mat="Metal", tone=rgb("6D7174"))
    # The wall, in panels, with a dark damp foot
    hs = np.array([-5, 1.2, 7.2, 13.2, 19.2, under(W) + .05])
    cols = 6 if lod == 0 else 2
    for i in range(cols):
        for j in range(len(hs) - 1):
            a, c = s0 + (s1 - s0) * i / cols + .05, s0 + (s1 - s0) * (i + 1) / cols - .05
            k = 3 if lod == 0 else 1
            hh = np.linspace(hs[j], hs[j + 1] - .1, k + 1)
            r = hashed(np.array([i + seed * 7, j, 5]))
            def damp(lat, h, d):
                run = smooth((noise(P3(lat * 0, h * 0, d), 2.0, seed + 9) - .47) / .25) * smooth((noise(P3(lat * 0, h * 0, d), 11, seed + 1) - .35) / .3)
                t = CAST * (.92 + .1 * r) * (.86 + .24 * fbm(P3(lat, h, d), 8, seed + 3))[:, None]
                return t * (1 - .5 * run * smooth((h - 2) / 20))[:, None] * (1 - .35 * smooth((4 - h) / 6))[:, None]
            strip(b, np.c_[np.full(k + 1, W), hh], np.linspace(a, c, k + 1), damp, flip=False)
    back = np.array([[W + .15, -5], [W + .15, under(W)]])
    strip(b, back, s, CAST * .4)
    outer = [[W + 2.6, under(W) + (3.6 if min(fill) == 0 else 0)], [W + 2.6, -12]]
    strip(b, outer, s, cast(.94))
    # Verges: a cast channel either side, behind the rails of the road
    strip(b, [[W, -.6], [W - 1.3, -.9], [W - 1.9, -.35], [22.8, -.3]], s, cast(.72), flip=False)
    strip(b, [[-22.8, -.3], [-26.0, -.5], [V + 1.5, -.3], [V + 1.5, 2.2], [V + 1.1, 2.7], [V - 1.5, 2.7], [V - 2, 2.2], [V - 2, -20]], s, lambda lat, h, d: cast(.9)(lat, h, d) * np.where(h < 0, .78, 1)[:, None])
    for k in (-1, 1):  # a bay's column, beam and the brackets between them
        d = -k * BAY / 2
        w = 1.55
        grey = CAST * (.95 + .07 * hashed(np.array([seed, k, 3])))
        shade = lambda v: grey * (.8 + .22 * smooth((v[:, 1] - 1) / 8) - .1 * noise(v, 3, seed + 7))[:, None]
        c = .32 if lod == 0 else 0
        out = [[-1.35, -w + c], [-1.35 + c, -w], [1.35 - c, -w], [1.35, -w + c], [1.35, w - c], [1.35 - c, w], [-1.35 + c, w], [-1.35, w - c]] if lod == 0 else [[-1.35, -w], [1.35, -w], [1.35, w], [-1.35, w]]
        out = np.array(out)
        # Bevelled head: it widens along the road over the last studs, and leans back into the beam.
        rows = []
        for h, wide, lean in ((2.6, 1.12, -.9), (3.6, 1, -.85), (19.4, 1, -.1), (22.2, 1.7, 0), (24.4, 2.9, 0)):
            rows.append(np.c_[V + lean + out[:, 0] * (1.12 if h < 3 else 1), np.full(len(out), h), d + out[:, 1] * wide])
        m = np.array(rows)
        v, f = grid(np.concatenate([m, m[:, :1]], 1), True)
        laid(b, (v, f), mat="Concrete", tone=shade(v), angle=20)
        beam_ = np.array([[V + 1.2, under(V) - 3.4], [V + 5, under(V + 5) - 1.9], [W - 5, under(W - 5) - 1.9], [W, under(W) - 4.6], [W, under(W)], [V + 1.2, under(V)]])
        v, f = slab(beam_, d - 1.0, d + 1.0)
        laid(b, (v, f), mat="Concrete", tone=grey * .86, angle=20)
        if lod < 2:  # pilaster on the wall, and a downpipe beside every other one
            laid(b, box((1.3, 27, 2.2), (W - .5, 13.4 - 2, d), bevel=.2 if lod == 0 else 0), mat="Concrete", tone=grey * .92, angle=20)
            if k == 1 and lod == 0:
                laid(b, tube([[W - .5, h, d + 2.2] for h in (-.4, 12, 25.4)], .32, 7), mat="Metal", tone=rgb("6E6A63"))
                for h in (4, 12, 20):
                    laid(b, box((.9, .3, .9), (W - .4, h, d + 2.2)), mat="Metal", tone=rgb("55524D"))
    # What lies on the roof. It fills the pocket behind the wall and runs out onto the slope.
    share = lambda d: fill[0] + (fill[1] - fill[0]) * smooth((d - s0) / (s1 - s0))
    def top(lat, much):
        out = W + 1.3 + 17 * much
        fall = smooth((lat - W) / max(out - W, 1)) * 8.9 * much
        return under(np.minimum(lat, W)) + 3.3 - fall + 1.4 * smooth((lat + 24) / 30) * much
    n = [15, 6, 3][lod]
    G = []
    for d in np.linspace(s0, s1, n):
        much = share(d)
        lat = np.linspace(V - 1.1, W + 1.3 + 17 * much, [12, 6, 4][lod])
        q = np.c_[lat, np.zeros_like(lat), np.full(len(lat), d)]
        seam = smooth(min(d - s0, s1 - d) / 6)  # neighbours meet at the same height
        lump = (fbm(q + [0, seed * 77, 0], 13, seed) - .45) * 4.4 * seam
        h = top(lat, much) + 1.0 + lump * smooth((lat - V) / 6)
        h[0] = 31.3 + .35 * seam * noise(q[:1], 5, seed)[0]
        lat, h = np.r_[lat, lat[-1] + 1 + 4 * much], np.r_[h, h[-1] - (1.5 + 18 * smooth(much * 3))]
        G.append(carried(lat, h, np.full(len(lat), d)))
    v, f = grid(np.array(G), False)
    f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
    dirt = smooth((fbm(v + seed * 31, 9, seed + 12) - .56) / .12)[:, None]
    b.add((v, f), "Snow", DRIFT, tone=(1 - dirt) * (.92 + .09 * noise(v, 5, seed))[:, None] + dirt * [.74, .71, .66], angle=70)
    if lod < 2:  # the snow hangs over the edge here and there
        sag = np.array([carried([V - 2.0], [31.35], [d])[0] for d in np.linspace(s0 + 1, s1 - 1, 9)])
        snowcap(b, sag, 1.9, 1.5, seed=seed + 30, right=(1, 0, 0), sides=6 if lod == 0 else 4, step=3 if lod == 0 else 8)
    if lod == 0:
        r = np.random.default_rng(seed)
        if min(fill) == 1:  # blocks the last slide left
            for _ in range(7):
                x, d = r.uniform(-20, 34), r.uniform(-20, 20)
                q = r.uniform(1.2, 3.6)
                v, f = box((q * 1.5, q * .7, q), bevel=.3 * q)
                v = v @ turn("y", r.uniform(0, 180)).T @ turn("z", r.uniform(-25, 25)).T * r.uniform(.8, 1.2, (len(v), 1))
                v += [x, float(top(np.array([x]), 1)[0]) + 1.2, d]
                laid(b, (v, f), mat="Slate", tone=rgb("63676C") * r.uniform(.85, 1.15), angle=20)
        icicles(b, [carried([V - 2.2], [24.25], [d])[0] for d in np.linspace(s0, s1, 14)], seed + 50, 2.6)
    return b.level([12, 12, 0][lod], .5, 16)


@model
def KettleGallery():
    kinds = [dict(seed=1), dict(seed=2), dict(seed=3), dict(seed=4, fill=(0, 0)), dict(seed=5, fill=(0, 0)), dict(seed=6, fill=(0, 1)), dict(seed=7, fill=(1, 0))]
    return [[gallery(lod=k, **o) for k in range(3)] for o in kinds], (140, 380, 900)


@model
def KettleGalleryHead():
    """The frame at either end. The first carries the name and the nose that parts the two roads."""
    def head(lod, first):
        b = Bag()
        L, R = -33.0, 31.6
        under = lambda x: 24.4 + (x + 27) * .046
        top = lambda x: 34.2 + (x - L) * .046
        hole = lambda x, y: (x > -26.8) & (x < 27.0) & (y < under(x))
        inside = lambda x, y: (y < top(x)) & ~hole(x, y)
        nose = 1 if first else -1
        way = None if first else turn("y", 180)
        out = (lambda p: p) if first else (lambda p: p * [1, 1, -1])
        for x0, x1, y0, y1 in ((L, -26.8, -14, 24.4), (27.0, R, -14, 26.9)):
            formwork(b, lambda x, y: np.ones_like(x, bool), x0, x1, y0, y1, w=6, h=6.4 if lod == 0 else 20, z=2.02, seed=int(x1) + 40, place=None if first else (lambda p: p * [1, 1, -1]), fine=lod == 0)
        slant = lambda p: np.c_[p[:, 0], p[:, 1] + 24.4 + (p[:, 0] + 27) * .046, p[:, 2]] * [1, 1, 1 if first else -1]
        formwork(b, lambda x, y: np.ones_like(x, bool), L, R, 0, 10.1, w=9.2 if lod == 0 else 16, h=5 if lod == 0 else 10, z=2.02, seed=9, place=slant, fine=lod == 0, stain=.45)
        if not first:  # it was laid out looking the other way
            for row in b.rows:
                row[1] = np.asarray(row[1])[:, ::-1]
        v, f = slab([[L, -14], [L, top(L)], [R, top(R)], [R, -14], [27.0, -14], [27.0, under(27.0)], [26.0, under(26) - 0.0], [-25.4, under(-25.4)], [-26.8, 23.0], [-26.8, -14]], -2, 2)
        b.add((v, f), "Concrete", tone=CAST * (.7 + .2 * fbm(v, 7, 3))[:, None], angle=20)
        v, f = slab([[L - .5, top(L)], [L - .5, top(L) + 1], [R + .5, top(R) + 1], [R + .5, top(R)]], -2.4, 2.6)
        b.add((v, f), "Concrete", tone=CAST * 1.03, angle=20)
        # A fin that props it on the valley side
        v, f = slab([[L + .2, -20], [L + .2, 21], [L - 7.5, -20]], -1.4, 1.4)
        b.add((v, f), "Concrete", tone=CAST * (.72 + .3 * smooth((v[:, 1] + 20) / 40))[:, None], angle=20)
        xs = np.linspace(L, R, 12)
        if lod < 2:
            snowcap(b, np.c_[xs, top(xs) + 1, np.zeros(12)], 4.6, 2.1, seed=3 + first, sides=7 if lod == 0 else 4, step=3 if lod == 0 else 9)
        if first and lod < 2:
            m = put(text("KETTELGALERIE", 3.7, .35, 1.1), (0, 0, 2.05))
            m = (np.c_[m[0][:, 0] - 4, m[0][:, 1] + 30.4 + (m[0][:, 0] - 4) * .046, m[0][:, 2]], m[1])
            b.add(m, "Metal", tone=rgb("33363A"), angle=20)
        if first and lod == 0:
            m = put(text("1958", 2.2, .3), (0, 0, 2.05))
            m = (np.c_[m[0][:, 0] + 24, m[0][:, 1] + 30.4 + 24 * .046, m[0][:, 2]], m[1])
            b.add(m, "Metal", tone=rgb("33363A"), angle=20)
            icicles(b, [[-26, under(-26) - .05, 1.9], [26.5, under(26.5) - .05, 1.9]], 77, 1.7, thick=.14)
        if first:
            a = np.linspace(-90, 90, 9 if lod == 0 else 5)
            ring = np.c_[29.3 + 2.3 * np.sin(np.radians(a)), 3.4 + 2.6 * np.cos(np.radians(a)) - 1.4]
            hs = [-10, .3, 2.0, 3.7, 5.4, 7.1, 8.2]
            for k in range(6):
                P = np.array([np.c_[ring[:, 0], np.full(len(ring), h), ring[:, 1]] for h in hs[k:k + 2]])
                v, f = grid(P, True)
                c = CAST * .85 if k in (0, 5) else (rgb("B08D3A") if k % 2 else rgb("35363A"))
                b.add((v, f), "Concrete", tone=c * (.82 + .3 * noise(v, 1.3, 5))[:, None], angle=30)
            v, f = fan(np.c_[ring[:, 0], np.full(len(ring), 8.2), ring[:, 1]])
            f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
            b.add((v + [0, .02, 0], f), "Snow", DRIFT)
            if lod == 0:
                snowcap(b, [[27.2, 8.1, 2.8], [31.4, 8.1, 2.8]], 4.6, 1.6, seed=8, step=1.2)
        return b.level([12, 0, 0][lod], .55, 16)
    return [[head(k, first) for k in range(3)] for first in (True, False)], (200, 480, 1100)


# ---------------------------------------------------------------- the gorge bridge

SPAN = 192.0
PIERS = [5608.0, 5800.0, 5992.0, 6184.0, 6376.0]  # between these the road bends and falls evenly
ZINC = rgb("9DA3A8")


def hung(lat, h, s, about):
    """Points straight above or below the road, in an upright model at `about`. Whatever lies past
    the edge moves with the width of the road."""
    lat, s = np.asarray(lat, float), np.asarray(s, float)
    lat = lat + np.where(np.abs(lat) > 25, np.sign(lat) * (road.half(s) - 26), 0)
    p = road.at(s, lat, np.zeros_like(lat))
    p[..., 1] += h
    return road.local(p, about)


def ribbon(bag, about, profile, s, tone, mat="Concrete", flip=False, angle=25, lift=None):
    """An outline (lat, h) drawn along the road. `lift` adds to the height by distance."""
    p = np.asarray(profile, float)
    s = np.asarray(s, float)
    lat, h, d = np.tile(p[:, 0], len(s)), np.tile(p[:, 1], len(s)), np.repeat(s, len(p))
    v = hung(lat, h + (lift(d) if lift else 0), d, about).reshape(len(s), len(p), 3)
    v, f = grid(v, flip)
    bag.add((v, f), mat, tone=tone(lat, h, d) if callable(tone) else tone, angle=angle)


def hang(bag, about, m, **look):
    """A shape given in (lat, h, s)."""
    v, f = m
    v = np.asarray(v, float)
    bag.add((hung(v[:, 0], v[:, 1], v[:, 2], about), np.asarray(f)[:, ::-1]), **look)


def weathered(seed, k=1.0, c=CAST, streak=.0, under=0.0):
    """Tone of old concrete by place: clouds, and dark runs that start under the edge at h=under."""
    def tone(lat, h, s):
        q = np.c_[lat, h, s]
        t = .84 + .3 * fbm(q, 9, seed)
        if streak:
            run = smooth((noise(np.c_[lat * 0, h * 0, s], 1.7, seed + 5) - .46) / .22)
            t = t * (1 - streak * run * np.exp(-np.maximum(under - h, 0) / 5))
        return c * k * t[:, None]
    return tone


def standard(bag, about, s, side, lod, foot=.9, tall=17.0):
    """A lamp standard on the footway, its arm out over the rail."""
    x = lambda q: side * q
    if lod == 0:
        line = [(32.0, foot), (32.0, foot + 2), (32.0, tall * .6), (31.8, tall), (31.2, tall + 2), (30.0, tall + 3), (27.6, tall + 3.4)]
        P = np.array([hung(x(a), h, s, about) for a, h in line])
        bag.add(tube(P, .26, 6), "Metal", tone=rgb("7B8286"))
        hang(bag, about, lathe_at((x(32.0), foot, s), [(.62, 0), (.62, 1.7), (.4, 2.2), (.0, 2.2)], 8), mat="Metal", tone=rgb("666C70"))
        hang(bag, about, box((3.4, .5, 1.2), (x(26.6), tall + 3.4, s), bevel=.15), mat="Metal", tone=rgb("6A7074"))
        hang(bag, about, box((2.6, .12, .9), (x(26.6), tall + 3.12, s)), mat="SmoothPlastic", tone=rgb("D9DBD6"))
    else:
        P = np.array([hung(x(a), h, s, about) for a, h in ((32.0, foot), (31.8, tall + 1), (26, tall + 3.4))])
        bag.add(tube(P, .3, 3), "Metal", tone=rgb("7B8286"))


def lathe_at(at, profile, sides):
    return put(lathe(profile, sides), at)


def footway(bag, about, s0, s1, lod, seed, snow=False, rails=True, sides=(-1, 1), step=8.0):
    """What a rider sees beside the road: the drain, a raised footway, the edge beam, the railing."""
    n = max(int(round((s1 - s0) / step)), 1)
    s = np.linspace(s0, s1, (n if lod == 0 else max(n // 4, 1) if lod == 1 else 1) + 1)
    for side in sides:
        flip = side > 0
        inner = np.array([[25.6, -.3], [27.7, -.42], [27.7, .85], [28.0, .95], [33.0, .8], [33.0, 1.45], [33.7, 1.45]]) if lod < 2 else np.array([[25.6, -.3], [27.7, .9], [33.7, 1.4]])
        ribbon(bag, about, inner * [side, 1], s, weathered(seed + side, .98), flip=not flip)
        if lod == 0:  # panels of the edge beam, with open joints between them
            for k in range(n):
                a, b = s[k] + .05, s[k + 1] - .05
                r = hashed(np.array([k + seed, side, 11]))
                ribbon(bag, about, np.array([[33.7, 1.45], [33.7, -.6], [33.7, -2.7], [33.2, -2.7], [33.2, -2.45], [32.7, -2.45]]) * [side, 1], [a, (a + b) / 2, b], weathered(seed + side, .96 + .1 * r, streak=.42, under=1.4), flip=not flip)
            ribbon(bag, about, np.array([[33.5, 1.3], [33.5, -2.6]]) * [side, 1], [s0, s1], CAST * .3, flip=not flip)
        else:
            ribbon(bag, about, np.array([[33.7, 1.45], [33.7, -2.7], [32.7, -2.45]]) * [side, 1], s, weathered(seed, .98), flip=not flip)
        if rails:
            x = side * 33.35
            many = np.linspace(s0, s1, n + 1)
            if lod == 0:
                for q in many[:-1] + step / 2:
                    hang(bag, about, box((.22, 3.9, .5), (x, 3.35, q)), mat="Metal", tone=ZINC * .88)
                    hang(bag, about, box((.6, .12, .9), (x, 1.5, q)), mat="Metal", tone=ZINC * .7)
                for h, r in ((2.25, .1), (2.95, .1), (3.65, .1), (4.35, .1), (5.25, .21)):
                    bag.add(tube(np.array([hung(x, h, q, about) for q in s]), r, 6 if r > .15 else 4), "Metal", tone=ZINC)
            elif lod == 1:
                for q in many[:-1:2] + step / 2:
                    hang(bag, about, box((.25, 3.9, .5), (x, 3.35, q)), mat="Metal", tone=ZINC * .88)
                for h in (3.0, 5.2):
                    bag.add(tube(np.array([hung(x, h, q, about) for q in s]), .2, 3), "Metal", tone=ZINC)
        if snow and lod < 2:
            q = np.linspace(s0, s1, 7 if lod == 0 else 3)
            w = 1.6 + 2.4 * noise(np.c_[q, q * 0, q * 0], 11, seed + side)
            P = np.array([hung(side * (32.9 - a / 2), .8, b, about) for a, b in zip(w, q)])
            snowcap(bag, P, w, .75, seed=seed + 5 + side, right=(1, 0, 0), ends=False, sides=5, step=8)


def deck(bag, about, s0, s1, lod, seed, beams=()):
    """The slab under the road, its cantilevered brackets and cross beams."""
    s = np.linspace(s0, s1, [9, 3, 2][lod])
    ribbon(bag, about, [[-32.7, -2.45], [-22, -4.6], [22, -4.6], [32.7, -2.45]], s, weathered(seed, .82), flip=False)
    if lod < 2:
        for q in beams:
            m = slab([[-32.6, -2.5], [-32.6, -3.2], [-20.5, -7.7], [20.5, -7.7], [32.6, -3.2], [32.6, -2.5], [22, -4.5], [-22, -4.5]], q - .8, q + .8)
            v, f = m
            hang(bag, about, (v, f), mat="Concrete", tone=CAST * .86, angle=20)


CROWN, RISE = -10.6, 40.0
RIB = 15.0


def half_span(lod, way, snow, seed):
    """From a pier to the crown of the arch (way 1), or from the crown to the next pier (-1)."""
    b = Bag()
    pier, crown = (PIERS[1], PIERS[1] + SPAN / 2) if way > 0 else (PIERS[2], PIERS[2] - SPAN / 2)
    s0, s1 = min(pier, crown), max(pier, crown)
    about = (s0 + s1) / 2
    top = lambda x: CROWN - RISE * (x / 96) ** 2.0
    thick = lambda x: 3.4 + 3.0 * (x / 96) ** 2
    xs = [8, 24, 40, 56, 72]
    stand = [crown - way * x for x in xs]
    footway(b, about, s0 + (7 if way > 0 else 0), s1 - (0 if way > 0 else 7), lod, seed, snow)
    deck(b, about, s0, s1, lod, seed, stand + [crown - way * 88])
    x = np.linspace(0, 96, [17, 8, 5][lod])
    for lat in (-RIB, RIB):
        w = 3.2
        c = .5 if lod == 0 else 0
        rows = []
        for q in x:
            slope = np.arctan(2 * RISE * q / 96 ** 2)
            t, u = top(q), thick(q)
            if lod == 0:
                ring = [(-w + c, 0), (w - c, 0), (w, -c), (w, -u + c), (w - c, -u), (-w + c, -u), (-w, -u + c), (-w, -c)]
            else:
                ring = [(-w, 0), (w, 0), (w, -u), (-w, -u)]
            rows.append([hung(lat + a, t + h * np.cos(slope), crown - way * (q + h * np.sin(slope) * -1), about) for a, h in ring])
        R = np.array(rows)
        v, f = grid(np.concatenate([R, R[:, :1]], 1), way < 0)
        r = np.repeat(x, R.shape[1] + 1)
        q = np.c_[r / 3, v[:, 1] * 0, v[:, 0] * 2]
        t = (.84 + .16 * noise(np.c_[r, v[:, 0], v[:, 1] * .4], 5, seed) + .14 * (hashed(np.c_[(r // 6).astype(int), np.zeros(len(r), int), np.full(len(r), seed)]) - .5))
        b.add((v, f), "Concrete", tone=CAST * 1.02 * t[:, None], angle=25)
    for q, at in zip(xs, stand):
        low, high = top(q) - .6, -7.4
        for lat in (-RIB, RIB):
            if lod == 0:
                v, f = box((3.0, high - low, 2.2), (0, 0, 0), bevel=.28)
            else:
                v, f = box((3.0, high - low, 2.2))
            v = v + [lat, (high + low) / 2, at]
            hang(b, about, (v, f), mat="Concrete", tone=CAST * (.9 + .12 * smooth((v[:, 1] - low) / 10) - .2 * smooth((v[:, 1] - high + 5) / 5) * noise(v, 1.1, seed))[:, None], angle=20)
        if q in (40, 72) and lod < 2:
            hang(b, about, box((2 * RIB - 6, 2.2, 2.0), (0, top(q) - thick(q) / 2, at)), mat="Concrete", tone=CAST * .84, angle=20)
        if q == 72 and lod < 2:
            hang(b, about, box((2 * RIB - 2.8, 1.6, 1.5), (0, -20, at)), mat="Concrete", tone=CAST * .86, angle=20)
    if lod == 0:  # a water main and cables slung under the left footway
        for lat, h, r, c in ((-27.4, -4.9, .55, rgb("6F7A72")), (-25.6, -4.9, .28, rgb("55595C"))):
            b.add(tube(np.array([hung(lat, h, q, about) for q in np.linspace(s0, s1, 9)]), r, 7), "Metal", tone=c)
    for side in (-1, 1):
        if lod < 2:
            standard(b, about, pier + way * 64, side, lod)
    return b.level([14, 14, 0][lod], .55, 14)


@model
def KettleBridge():
    kinds = [(1, True, 3), (-1, True, 5), (1, False, 7), (-1, False, 9)]
    return [[half_span(k, *o) for k in range(3)] for o in kinds], (170, 480, 1200)


@model
def KettleBridgePier():
    """Where two arches meet: twin shafts on a granite foot, a bearing shelf, and a refuge on
    either side of the road where walkers stand clear of the traffic."""
    def pier(lod, snow):
        b = Bag()
        about = PIERS[2]
        S = lambda z: about - z
        grey = lambda v, k=1.0: CAST * k * (.84 + .28 * fbm(v, 8, 3))[:, None]
        for lat in (-RIB, RIB):
            steps = ((9.6, 9.0, -46, -28), (8.4, 6.6, -28, -9)) if lod < 2 else ((9.2, 7.0, -46, -9),)
            for w, d, y0, y1 in steps:
                v, f = box((w, y1 - y0, d), (0, 0, 0), bevel=.45 if lod == 0 else 0)
                run = (noise(v * [1, .05, 1], 1.3, 8) - .4) * smooth((v[:, 1] + 8) / 12)
                v = v + [lat, (y0 + y1) / 2, about]
                hang(b, about, (v, f), mat="Concrete", tone=grey(v) * (1 - .4 * np.clip(run, 0, 1))[:, None], angle=20)
        if lod < 2:
            hang(b, about, box((2 * RIB - 7, 15, 3.4), (0, -36, about)), mat="Concrete", tone=CAST * .84, angle=20)
            hang(b, about, box((2 * RIB - 7, 4, 3.4), (0, -20, about), bevel=.2 if lod == 0 else 0), mat="Concrete", tone=CAST * .84, angle=20)
        # Granite foot, standing on the rock
        for w, d, y0, y1 in ((46, 19, -80, -52), (42, 15.5, -52, -46)):
            v, f = box((w, y1 - y0, d), (0, (y0 + y1) / 2, 0), bevel=.6 if lod == 0 else 0)
            b.add((v, f), "Rock", tone=rgb("7C7972") * (.7 + .3 * noise(v, 5, 2))[:, None], angle=20)
            if lod == 0:
                for yaw, wide, deep in ((0, w, d), (180, w, d), (90, d, w), (270, d, w)):
                    R = turn("y", yaw)
                    masonry(b, lambda x, y: np.ones_like(x, bool), -wide / 2, wide / 2, max(y0, -66), y1, course=3.6, long=7, z=deep / 2, proud=.55, joint=.14, seed=yaw + int(w), place=lambda p, R=R: p @ R.T)
        # Head: a beam as wide as the deck, corbelled out to carry the refuges
        head = [[-33.6, -2.4], [-39.4, -2.4], [-39.4, -4.2], [-20.8, -11.6], [20.8, -11.6], [39.4, -4.2], [39.4, -2.4], [33.6, -2.4]]
        hang(b, about, slab(head, about - 3.9, about + 3.9), mat="Concrete", tone=CAST * .93, angle=20)
        for side in (-1, 1):
            x = lambda q: side * q
            # floor and parapet of the refuge, five sides of an octagon
            ring = [(33.0, -7), (36.6, -7), (40.2, -3.6), (40.2, 3.6), (36.6, 7), (33.0, 7)]
            poly = np.array([[x(a), c] for a, c in ring])
            v, f = slab(poly if side > 0 else poly[::-1], -2.6, .9)
            v = np.c_[v[:, 0], v[:, 2], about + v[:, 1]]
            hang(b, about, (v, f[:, ::-1]), mat="Concrete", tone=grey(v, .95), angle=20)
            inner = [(33.0, -5.9), (36.1, -5.9), (39.1, -3.1), (39.1, 3.1), (36.1, 5.9), (33.0, 5.9)]
            for k in range(5):
                q = [ring[k], ring[k + 1], inner[k + 1], inner[k]]
                q = np.array([[x(a), c] for a, c in q])
                for y0, y1, grow, c in ((.8, 4.3, 0, grey), (4.3, 5.0, .22, lambda v: rgb("8E8A81") * (.85 + .25 * noise(v, 2, 5))[:, None])):
                    m = q.mean(0)
                    w = q + np.sign(q - m) * grow
                    v, f = slab(w if side > 0 else w[::-1], y0, y1)
                    v = np.c_[v[:, 0], v[:, 2], about + v[:, 1]]
                    hang(b, about, (v, f[:, ::-1]), mat="Concrete" if grow == 0 else "Granite", tone=c(v), angle=20)
            for end in (-1, 1):  # stone posts where the railing stops
                hang(b, about, box((1.7, 5.4, 1.7), (x(33.3), 3.6, about + end * 6.7), bevel=.15 if lod == 0 else 0), mat="Granite", tone=rgb("8E8A81"), angle=20)
            standard(b, about, about, side, min(lod, 1), foot=.9)
            if lod == 0:  # a downpipe on the shaft
                hang(b, about, tube([[x(RIB + 4.5), h, about + 2] for h in (-11, -28, -46)], .4, 7), mat="Metal", tone=rgb("6E6A63"))
                if snow:
                    P = [[x(a), 5.0, about + c] for a, c in [((ring[k][0] + inner[k][0]) / 2, (ring[k][1] + inner[k][1]) / 2) for k in range(6)]]
                    snowcap(b, [hung(*p, about) for p in P], 1.7, .8, seed=side + 4, right=(1, 0, 0), sides=5, step=3)
                    v = np.array([hung(x(a), .95 + h, about + c, about) for a, h, c in ((33, .5, -5.7), (39, 1.3, -3), (39, 1.2, 3), (33, .3, 5.7), (30, .02, 0))])
                    v, f = fan(v)
                    f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
                    b.add((v, f), "Snow", DRIFT)
        if lod < 2:  # the joint in the road: two steel combs over a dark gap
            teeth = 36 if lod == 0 else 1
            lat = np.linspace(-25.4, 25.4, teeth * 2 + 1)
            z = np.where(np.arange(len(lat)) % 2 == 0, -.28, .28) if lod == 0 else np.zeros(len(lat))
            for end in (-1, 1):
                rows = np.array([hung(lat, np.full(len(lat), .07), about + (end * 1.1), about), hung(lat, np.full(len(lat), .07), about + z + end * .14, about)])
                v, f = grid(rows)
                f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
                b.add((v, f), "DiamondPlate", tone=rgb("6A6D6F") * (.8 + .3 * noise(v, 2, 3))[:, None])
            v, f = grid(np.array([hung(lat, np.full(len(lat), .045), about - .6, about), hung(lat, np.full(len(lat), .045), about + .6, about)]))
            f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
            b.add((v, f), "Metal", tone=rgb("17181A"))
        return b.level([12, 12, 0][lod], .55, 14)
    return [[pier(k, snow) for k in range(3)] for snow in (True, False)], (190, 480, 1200)


def pylon(bag, about, s, side, lod, words=None, snow=True, y0=-24):
    """A square granite pylon that marks the head of the bridge. It stands beside the abutment."""
    o = hung(side * 39.0, 0, s, about)
    p = Bag()
    w, tall = 7.4, 25.0
    for ww, a, b in ((w + 1.6, y0, 1.6), (w, 1.6, tall)):
        v, f = box((ww, b - a, ww), (0, (a + b) / 2, 0))
        p.add((v, f), "Granite", tone=rgb("77746D"), angle=20)
        if lod < 2:
            for yaw in (0, 90, 180, 270):
                R = turn("y", yaw)
                masonry(p, lambda x, y: np.ones_like(x, bool), -ww / 2, ww / 2, max(a, -9), b, course=2.5, long=4.6, z=ww / 2, proud=.3, joint=.1, seed=yaw + int(a) + 40 * side + 100, place=lambda q, R=R: q @ R.T, plain=lod == 1, rough=.08, mat="Granite", colors=ASHLAR)
    for ww, a, b in ((w + 1.9, tall, tall + 1.5), (w + .7, tall + 1.5, tall + 2.6)):
        p.add(box((ww, b - a, ww), (0, (a + b) / 2, 0), bevel=.2 if lod == 0 else 0), "Granite", tone=rgb("918C82"), angle=20)
    if words and lod < 2:
        p.add(box((w - .5, 7.6, .4), (0, 15.6, w / 2 + .35), bevel=.1), "Metal", tone=rgb("4F4A3C"))
        for k, (word, size) in enumerate(words):
            p.add(put(text(word, size, .22, 1.0), (0, 17.1 - 2.5 * k, w / 2 + .55)), "Metal", tone=rgb("B9A878"), angle=20)
    if not words and lod < 2:  # a shield: the peak and the kettle hole below it
        rim = np.array([[-2.2, 2.6], [-2.2, -.4], [-1.5, -2.0], [0, -3.1], [1.5, -2.0], [2.2, -.4], [2.2, 2.6]])
        p.add(put(slab(rim, 0, .55), (0, 15.4, w / 2 + .25)), "Granite", tone=rgb("A8A294"), angle=20)
        p.add(put(slab([[-1.5, -.6], [-.1, 1.8], [.5, .8], [.8, 1.1], [1.6, -.6]], 0, .3), (0, 15.4, w / 2 + .75)), "Granite", tone=rgb("77746D"), angle=20)
        p.add(put(slab([[-1.1, -1.2], [1.1, -1.2], [.6, -2.0], [-.6, -2.0]], 0, .3), (0, 15.4, w / 2 + .75)), "Granite", tone=rgb("77746D"), angle=20)
    if snow and lod < 2:
        snowcap(p, [[-w / 2 - .2, tall + 2.6, 0], [w / 2 + .2, tall + 2.6, 0]], w + .4, 1.9, seed=int(s) + side, sides=7 if lod == 0 else 4, step=1.6)
    bag.take(p, o)


def bridge_end(upper):
    """One end of the bridge, between the hillside and the nearest pier."""
    def end(lod, upper):
        b = Bag()
        edge, pier = (5538.0, PIERS[0]) if upper else (6438.0, PIERS[4])
        way = 1 if upper else -1
        about = (edge + pier) / 2
        back = edge - way * 34  # how far the wing walls reach into the hill
        s0, s1 = min(edge, pier), max(edge, pier)
        a, c = sorted((pier - way * 7, edge - way * 6))
        footway(b, about, a, c, lod, 21, upper, step=(c - a) / round((c - a) / 8))
        # Over the wing walls the edge is stone, not steel
        a, c = sorted((edge - way * 6, back))
        footway(b, about, a, c, lod, 23, upper, rails=False, step=(c - a) / 4)
        for side in (-1, 1):
            q = np.linspace(a, c, 4 if lod == 0 else 2)
            ribbon(b, about, np.array([[32.6, 1.3], [32.6, 5.0], [32.3, 5.0], [32.3, 5.8], [34.5, 5.8], [34.5, 5.0], [34.2, 5.0], [34.2, 1.3]]) * [side, 1], q, lambda lat, h, d: rgb("86827A") * (.8 + .34 * fbm(np.c_[lat, h, d], 5, 4))[:, None], mat="Granite", flip=side > 0)
            for d in (a, c):
                m = slab([[side * 32.5, 1.0], [side * 32.5, 5.8], [side * 34.4, 5.8], [side * 34.4, 1.0]], d - .1, d + .1)
                hang(b, about, m, mat="Granite", tone=rgb("86827A") * .95)
            if upper and lod < 2:
                snowcap(b, [hung(side * 33.4, 5.8, d, about) for d in np.linspace(a, c, 5)], 2.2, 1.1, seed=side + 60, right=(1, 0, 0), sides=6 if lod == 0 else 4, step=4)
            # wing wall, in stone, down into the slope
            q = np.linspace(min(back, edge + way * 5), max(back, edge + way * 5), 5 if lod == 0 else 2)
            ribbon(b, about, np.array([[33.9, 1.3], [33.9, -20], [33.9, -56]]) * [side, 1], q, lambda lat, h, d: rgb("7E7B74") * (.7 + .3 * fbm(np.c_[lat, h, d], 5, 9))[:, None], mat="Rock", flip=side < 0)
            if lod == 0 and side < 0:
                line = lambda x, y, z: hung(side * (34 + z), y, np.clip(edge + side * -way * 0 + x, 0, 9999), about)
                lo, hi = q[0] - edge, q[-1] - edge
                turnaround = lambda p: hung(np.full(len(p), -33.9) - p[:, 2], p[:, 1], edge + p[:, 0], about)
                masonry(b, lambda x, y: np.ones_like(x, bool), lo, hi, -40, 1.0, course=3.2, long=6.2, z=0, proud=.4, seed=31, place=turnaround)
        # the front of the abutment
        f0 = edge + way * 5
        m = grid(np.array([[hung(x, h, f0, about) for x in np.linspace(-34, 34, 9)] for h in (-4, -56)]), upper)
        b.add(m, "Rock", tone=rgb("7E7B74") * .8)
        if lod == 0:
            face = lambda p: hung(p[:, 0], p[:, 1], f0 + way * p[:, 2], about)
            masonry(b, lambda x, y: np.ones_like(x, bool), -34, 34, -44, -5, course=3.2, long=6.2, z=0, proud=.4, seed=33, place=face)
        beams = np.arange(min(f0, pier) + 6, max(f0, pier) - 6, 16.0)
        deck(b, about, min(f0 - way, pier), max(f0 - way, pier), lod, 25, beams)
        for d in (f0 + way * 22, f0 + way * 43):
            if (pier - d) * way < 12:
                continue
            for lat in (-RIB, RIB):
                v, f = box((3.4, 46, 2.8), (0, 0, 0), bevel=.28 if lod == 0 else 0)
                v = v + [lat, -7.4 - 23, d]
                hang(b, about, (v, f), mat="Concrete", tone=CAST * (.86 + .2 * noise(v, 5, 8))[:, None], angle=20)
        for side in (-1, 1):
            pylon(b, about, edge - way * 14, side, lod, (("KETTEL", 1.75), ("BRÜCKE", 1.75), ("1958", 1.5)) if upper and side > 0 else None, upper)
        return b.level([12, 12, 0][lod], .55, 14)
    return [[end(k, upper) for k in range(3)]], (230, 520, 1200)


@model
def KettleBridgeHead():
    return bridge_end(True)


@model
def KettleBridgeFoot():
    return bridge_end(False)


# ---------------------------------------------------------------- the railway in the gorge

ARCH = 56.0
RAIL = [rgb("9A9282"), rgb("8C8678"), rgb("A59C89"), rgb("847F75"), rgb("938A72"), rgb("ABA392")]


def ring_of(bag, r0, r1, n, z0, z1, centre, colors, seed, key=0.0, a0=0.0, a1=180.0, joint=.012):
    """The cut stones of a round arch, facing +Z."""
    rnd = np.random.default_rng(seed)
    for k in range(n):
        a, b = np.radians(a0 + (a1 - a0) * k / n) + joint, np.radians(a0 + (a1 - a0) * (k + 1) / n) - joint
        middle = k == n // 2
        out = r1 + (key if middle else 0) + (.35 if k % 2 else 0)
        q = np.array([[np.cos(t) * r, np.sin(t) * r] for r, t in ((r0, a), (out, a), (out, b), (r0, b))]) + centre
        stone(bag, q, z0, z1 + (.25 if middle else 0) + rnd.uniform(-.08, .08), colors[rnd.integers(len(colors))] * rnd.uniform(.9, 1.1), .16)


@model
def KettleViaduct():
    """One bay of the old line across the gorge, half a pier either side of a round arch."""
    H, R, SPRING, W = ARCH / 2, 23.6, -29.0, 5.0

    def bay(seed, lod):
        b = Bag()
        face = Bag()
        ring = 2.5
        inside = lambda x, y: np.hypot(x, y - SPRING) > R + ring * .6
        if lod < 2:
            masonry(face, inside, -H, H, SPRING, -1.3, course=2.9, long=5.4, z=0, proud=.28, joint=.13, seed=seed, colors=RAIL, plain=lod == 1, rough=.12, dark=.5)
            ring_of(face, R, R + ring, 29 if lod == 0 else 15, 0, .62, (0, SPRING), RAIL, seed + 3, key=1.0)
            a = np.radians(np.linspace(0, 180, 25 if lod == 0 else 13))
            low = np.c_[np.cos(a) * R, np.sin(a) * R + SPRING, 0 * a - .02]
            high = np.c_[np.linspace(H, -H, len(a)), np.full(len(a), -1.3), 0 * a - .02]
            high[0], high[-1] = [H, SPRING, -.02], [-H, SPRING, -.02]
            face.add(grid(np.array([low, high])), "Rock", tone=rgb("6B665D"), angle=20)
            face.rows[-1][1] = face.rows[-1][1] if (mk.normals(*face.rows[-1][:2])[:, 2]).mean() > 0 else face.rows[-1][1][:, ::-1]
        else:
            a = np.radians(np.linspace(0, 180, 9))
            low = np.c_[np.cos(a) * R, np.sin(a) * R + SPRING, 0 * a + .3]
            high = np.c_[np.linspace(H, -H, len(a)), np.full(len(a), -1.3), 0 * a + .3]
            high[0], high[-1] = [H, SPRING, .3], [-H, SPRING, .3]
            v, f = grid(np.array([low, high]))
            f = f if mk.normals(v, f)[:, 2].mean() > 0 else f[:, ::-1]
            face.add((v, f), "Rock", tone=rgb("8C8678"), angle=20)
        # String course, parapet and its coping
        for x0, x1, y0, y1, z, c, mat in ((-H, H, -1.4, -.5, .75, "A19885", "Rock"), (-H, H, -.5, 2.3, .2, "8F8878", "Rock"), (-H, H, 2.3, 2.95, .5, "A8A08D", "Rock")):
            if lod == 0:
                k = 9 if y1 - y0 < 1 else 0
                if k:
                    for q in range(k):
                        u0, u1 = x0 + (x1 - x0) * q / k + .04, x0 + (x1 - x0) * (q + 1) / k - .04
                        face.add(box((u1 - u0, y1 - y0, 1.4 + z), ((u0 + u1) / 2, (y0 + y1) / 2, z / 2 - .7), bevel=.1), mat, tone=rgb(c) * (.92 + .14 * hashed(np.array([q, seed, int(y0 * 3)]))), angle=20)
                else:
                    masonry(face, lambda x, y: np.ones_like(x, bool), x0, x1, y0, y1, course=1.4, long=3.6, z=z - .25, proud=.25, joint=.1, seed=seed + 9, colors=RAIL, rough=.08)
                    face.add(box((x1 - x0, y1 - y0, 1.0), (0, (y0 + y1) / 2, z - .78)), mat, tone=rgb(c) * .75)
            else:
                face.add(box((x1 - x0, y1 - y0, 1.2), ((x0 + x1) / 2, (y0 + y1) / 2, z - .6)), mat, tone=rgb(c))
        b.take(face, (W, 0, 0), turn("y", 90)).take(face, (-W, 0, 0), turn("y", -90))
        # The barrel, stained where the lime comes through
        a = np.radians(np.linspace(0, 180, 25 if lod == 0 else 13 if lod == 1 else 9))
        xs = np.linspace(-W, W, 4 if lod == 0 else 2)
        P = np.array([np.c_[xs, np.full(len(xs), np.sin(t) * R + SPRING), np.full(len(xs), np.cos(t) * R)] for t in a])
        v, f = grid(P)
        f = f if (mk.normals(v, f) * (np.array([0, SPRING, 0]) - v)).sum(1).mean() > 0 else f[:, ::-1]
        t = .62 + .2 * noise(v * [.3, 1, 1], 3, seed) + .3 * smooth((noise(v, 5, seed + 8) - .62) / .15)
        b.add((v, f), "Rock", tone=rgb("8C8678") * t[:, None], angle=40)
        # Ballast, sleepers, rails; the mast and its wire
        v, f = grid(np.array([[[x, y, z] for x, y in ((-4.3, 0), (-2.9, .25), (2.9, .25), (4.3, 0))] for z in np.linspace(H, -H, 9 if lod == 0 else 2)]))
        f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
        b.add((v, f), "Ground", tone=rgb("6E675C") * (.8 + .4 * noise(v, 2, seed))[:, None])
        if lod == 0:
            for z in np.arange(-H + 1.4, H, 2.8):
                b.add(box((5.4, .4, 1.0), (0, .3, z)), "Wood", tone=rgb("4E4338") * (.85 + .3 * hashed(np.array([int(z * 5), seed, 1]))))
        for x in (-1.75, 1.75):
            if lod < 2:
                b.add(box((.3, .55, ARCH), (x, .7, 0)), "Metal", tone=rgb("77706A"))
        if lod == 0:  # the rack the engine climbs by
            for x in (-.2, .2):
                b.add(box((.12, .5, ARCH), (x, .74, 0)), "Metal", tone=rgb("625C56"))
            b.add(box((.3, .3, ARCH), (0, .7, 0)), "Metal", tone=rgb("3E3A37"))
        if lod < 2:
            b.add(box((.6, 15.5, .6), (-6.1, 6.4, H)), "Metal", tone=rgb("5E655F"))
            b.add(beam((-6.1, 13.2, H), (.9, 13.6, H), .28), "Metal", tone=rgb("5E655F"))
            b.add(beam((-6.1, 11, H), (-.4, 13.3, H), .2), "Metal", tone=rgb("5E655F"))
            b.add(box((2.2, 1.4, 1.6), (-5.6, -1.6, H)), "Rock", tone=rgb("8F8878"))
        if lod == 0:
            t = np.linspace(-1, 1, 7)
            b.add(tube(np.c_[0 * t, 11.9 + 0 * t, t * H], .09, 3), "Metal", tone=rgb("3A3C3E"))
            b.add(tube(np.c_[0 * t, 12.2 + 1.3 * t * t, t * H], .09, 3), "Metal", tone=rgb("3A3C3E"))
        return b.level([14, 0, 0][lod], .55, 12)
    return [[bay(seed, k) for k in range(3)] for seed in (3, 11, 19)], (240, 560, 1500)


def storey(TOP, LOW, wide, batter, seeds, stone):
    """One storey of the piers from TOP down to LOW."""
    def pier(seed, lod):
        b = Bag()
        hx = lambda y: wide[0] + (TOP - y) / batter[0]
        hz = lambda y: wide[1] + (TOP - y) / batter[1]
        for yaw, own, other in ((0, hx, hz), (180, hx, hz), (90, hz, hx), (270, hz, hx)):
            R = turn("y", yaw)
            place = lambda p, R=R, other=other: np.c_[p[:, 0], p[:, 1], other(p[:, 1]) + p[:, 2]] @ R.T
            if lod < 2:
                masonry(b, lambda x, y, own=own: np.abs(x) < own(y), -own(LOW), own(LOW), LOW, TOP, course=stone[0], long=stone[1], z=0, proud=.3, joint=.14, seed=seed + yaw, colors=RAIL, place=place, plain=lod == 1, rough=.14, dark=.5, wear=lambda x, y: 1 - .22 * noise(np.array([[x, 0, 0]]), 3, seed)[0])
            q = np.array([[[u * own(y), y, -.02 if lod < 2 else .3] for u in (-1, 1)] for y in (LOW, TOP)])
            v, f = grid(q)
            f = f if mk.normals(v, f)[:, 2].mean() > 0 else f[:, ::-1]
            b.add((place(v), f), "Rock", tone=rgb("6B665D") if lod < 2 else rgb("8C8678"), angle=20)
        for y, grow, c in ((TOP - .5, .8, "A8A08D"), (TOP - 50, .9, "9A9282")):  # the impost, and an offset half way
            b.add(box((2 * hx(y) + 2 * grow, 1.5, 2 * hz(y) + 2 * grow), (0, y, 0), bevel=.2 if lod == 0 else 0), "Rock", tone=rgb(c), angle=20)
        return b.level([10, 0, 0][lod], .5, 10)
    return [[pier(seed, k) for k in range(3)] for seed in seeds], (240, 560, 1500)


@model
def KettleViaductPier():
    """From where the arches spring down into the rock. It stands as deep as the gorge asks."""
    return storey(-29.0, -142.0, (5.3, 4.4), (26, 30), (5, 8), (3.4, 5.8))


@model
def KettleViaductFoot():
    """The lower storey, for the piers in the middle of the gorge. It starts where the upper one ends."""
    return storey(-141.0, -255.0, (10.4, 8.9), (60, 60), (5,), (4.6, 7.8))


def knoll(b, lod, snowy):
    """The hill the line comes out of: beds of rock with turf or snow on their ledges, flat against the portal."""
    around, rows = [(54, 26), (26, 13), (13, 6)][lod]
    P = np.zeros((rows + 1, around + 1, 3))
    a = np.linspace(0, 2 * np.pi, around + 1)
    rim = 1 + .55 * (noise(np.c_[np.cos(a), np.sin(a), 0 * a], .55, 31) - .5)
    for i, t in enumerate(np.linspace(0, 1, rows + 1) ** .8):
        x, z = 54 * t * rim * np.cos(a), -14 - 46 * t * rim * np.sin(a)
        y = 24 - 38 * t ** 1.6 - 34 * max(t - .8, 0) / .2 + 9 * (noise(np.c_[x, 0 * a, z], 17, 32) - .5)
        bed = (y + 40 + .12 * x) / 6.5
        step = np.floor(bed) + smooth((bed % 1 - .5) / .34)
        y += (step - bed) * 6.5 * .85
        out = 1 + .1 * (noise(np.c_[x, y * 2, z], 5, 33) - .5)
        P[i] = np.c_[x * out, y + 1.2 * (noise(np.c_[x, y, z], 4, 35) - .5), np.minimum(z * out, -4.7 + .5 * np.maximum(np.abs(x) - 17, 0))]
    v, f = toward(grid(P), [0, 1, 0])
    c = v[f]
    n = np.zeros_like(v)
    for k in range(3):
        np.add.at(n, f[:, k], np.cross(c[:, 1] - c[:, 0], c[:, 2] - c[:, 0]))
    level = n[:, 1] / (np.linalg.norm(n, axis=1) + 1e-9)
    v, ledge, bare = parted(v, f, level + .16 * (noise(v, 7, 37) - .5) - (.66 if snowy else .76))
    grain = noise(v, 4, 34)[:, None]
    b.add((v, ledge), "Snow" if snowy else "Grass", tone=(rgb("E3E8EE") * (.94 + .08 * grain) if snowy else rgb("59683B") * (.74 + .46 * grain)), angle=60)
    b.add((v, bare), "Rock", tone=rgb("77756F") * (.55 + .8 * grain) * (.86 + .22 * noise(v * [.2, 1, .2], 2.4, 36))[:, None], angle=20)


@model
def KettleViaductMouth():
    """Where the line leaves the hill. The train comes out toward +Z. In the meadow, and up in the snow."""
    def make(lod, snowy):
        b = Bag()
        knoll(b, lod, snowy)
        r, spring = 5.7, 7.0
        inside = lambda x, y: ~((np.abs(x) < r + .4) & (y < spring) & (y > -.4)) & (np.hypot(x, y - spring) > r + 1.3)
        if lod < 2:
            masonry(b, inside, -17, 17, -34, 19.5, course=2.6, long=5, z=0, proud=.35, joint=.12, seed=4, colors=RAIL, plain=lod == 1, rough=.12)
            ring_of(b, r, r + 2.1, 15 if lod == 0 else 9, 0, .8, (0, spring), RAIL, 6, key=.9)
            for side in (-1, 1):
                for k in range(3):
                    stone(b, np.array([[side * r, k * 2.34], [side * (r + 2.1 - .4 * (k % 2)), k * 2.34], [side * (r + 2.1 - .4 * (k % 2)), k * 2.34 + 2.24], [side * r, k * 2.34 + 2.24]])[:: side], 0, .8, RAIL[k], .16)
        a = np.radians(np.linspace(0, 180, 13))
        hole = np.r_[[[r, -.4]], np.c_[np.cos(a) * r, np.sin(a) * r + spring], [[-r, -.4]]]
        tube_ = np.array([np.c_[hole, np.full(len(hole), z)] for z in (.3, -16)])
        v, f = grid(tube_)
        f = f if (mk.normals(v, f) * (np.array([0, 5, 0]) - v)).sum(1).mean() > 0 else f[:, ::-1]
        b.add((v, f), "Rock", tone=np.where(v[:, 2] > 0, .5, .06)[:, None] * rgb("9A9282"))
        v, f = fan(np.c_[hole, np.full(len(hole), -15.9)])
        b.add((v, f if mk.normals(v, f)[:, 2].mean() > 0 else f[:, ::-1]), "Rock", tone=.03)
        side = lambda s_: np.array([[s_ * r, -34], [s_ * 17, -34], [s_ * 17, 19.5], [0, 19.5], [0, spring + r], *[[s_ * np.cos(t) * r, spring + np.sin(t) * r] for t in np.radians((60, 30, 0))]])
        for s_ in (-1, 1):
            q = side(s_)
            v, f = slab(q if s_ > 0 else q[::-1], -5, -.05)
            b.add((v, f), "Rock", tone=rgb("7C766A"), angle=20)
        b.add(box((2 * r + .2, 33, 4), (0, -17, -2.1)), "Rock", tone=rgb("7C766A"))
        b.add(box((35.4, 1.3, 6.4), (0, 20.1, -2.4), bevel=.2 if lod == 0 else 0), "Rock", tone=rgb("A8A08D"))
        return b.level([10, 0, 0][lod], .5, 12)
    return [[make(k, snowy) for k in range(3)] for snowy in (False, True)], (240, 560, 1500)


# ---------------------------------------------------------------- the cable car

STEEL = rgb("87908F")


@model
def KettlePylon():
    """A lattice mast, hung from its head so its legs reach whatever ground there is. The cables
    lie in the shoes at the ends of the arm, at y = 0."""
    def mast(lod, snow):
        b = Bag()
        half = lambda y: 2.3 + (-3 - y) * .052  # from the middle to a leg
        ys = [-3.0]
        while ys[-1] > -150:
            ys.append(ys[-1] - 2.35 * half(ys[-1]))
        sides = [5, 3, 3][lod]
        corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for cx, cz in corners:
            b.add(tube([[cx * half(y), y, cz * half(y)] for y in (ys if lod == 0 else [ys[0], ys[-1]])], .42 if lod < 2 else .6, sides), "Metal", tone=STEEL)
        for k in range(len(ys) - 1):
            y0, y1 = ys[k], ys[k + 1]
            for q in range(4):
                (ax, az), (bx, bz) = corners[q], corners[(q + 1) % 4]
                A, B = half(y0), half(y1)
                p = lambda x, z, y, w: [x * w, y, z * w]
                if lod < 2:
                    b.add(tube([p(ax, az, y0, A), p(bx, bz, y1, B)], .17, [4, 3][lod]), "Metal", tone=STEEL * .92)
                    b.add(tube([p(bx, bz, y0, A), p(ax, az, y1, B)], .17, [4, 3][lod]), "Metal", tone=STEEL * .92)
                    if lod == 0:
                        b.add(tube([p(ax, az, y0, A), p(bx, bz, y0, A)], .17, 4), "Metal", tone=STEEL * .96)
                elif (k + q) % 2 == 0:
                    b.add(tube([p(ax, az, y0, A), p(bx, bz, y1, B)], .3, 3), "Metal", tone=STEEL * .92)
        # Head and arm
        arm = 9.85  # no further: the arm a cabin hangs by passes outside it
        for z in (-1.5, 1.5):
            b.add(beam((-arm, -1.9, z), (arm, -1.9, z), .55, .8), "Metal", tone=STEEL)
            if lod < 2:
                for side in (-1, 1):
                    b.add(beam((side * 2.2, -6.4, z), (side * (arm - 1.4), -2.3, z), .4), "Metal", tone=STEEL * .95)
                    b.add(beam((side * 5.6, -4.8, z), (side * 6.4, -2.2, z), .26), "Metal", tone=STEEL * .95)
        for side in (-1, 1):
            x = side * 9.5
            t = np.linspace(-1, 1, 9 if lod == 0 else 3)
            line = np.c_[np.full(len(t), x), -.55 - .9 * t * t, t * 4.6]
            b.add(tube(line, .42, 6 if lod == 0 else 3), "Metal", tone=rgb("5B6063"))
            if lod == 0:
                for q in t[::2]:
                    b.add(put(lathe([(0, -.25), (.62, -.25), (.42, 0), (.62, .25), (0, .25)], 9), (x, -.5 - .9 * q * q, q * 4.2), turn("z", 90)), "Metal", tone=rgb("44484B"))
                b.add(beam((x, -1.6, -1.5), (x, -.9, 0), .3), "Metal", tone=STEEL * .8)
                b.add(beam((x, -1.6, 1.5), (x, -.9, 0), .3), "Metal", tone=STEEL * .8)
        if lod < 2:  # a gangway along the arm with a rail, and the ladder up to it
            b.add(box((2 * arm, .18, 2.5), (0, -1.35, 0)), "DiamondPlate", tone=rgb("7C8180"))
        if lod == 0:
            for z in (-1.6, 1.6):
                for h in (.6, 1.9):
                    b.add(tube([[-6.5, h, z], [6.5, h, z]], .1, 4), "Metal", tone=STEEL)
                for x in np.linspace(-6.5, 6.5, 6):
                    b.add(box((.16, 3.2, .16), (x, .3, z)), "Metal", tone=STEEL)
            for y in np.arange(-3, -120, -1.6):
                w = half(y)
                b.add(box((1.3, .12, .12), (0, y, w + .25)), "Metal", tone=STEEL * .85)
            for x in (-.65, .65):
                b.add(tube([[x, y, half(y) + .25] for y in (-1.5, -120)], .1, 3), "Metal", tone=STEEL * .85)
            b.add(box((2.6, 1.8, .16), (0, -9.4, half(-9.4) + .6)), "Metal", tone=rgb("D8D6CC"))
            if snow:
                snowcap(b, [[-arm, -1.2, 0], [-7, -1.2, 0]], 2.4, .8, seed=3, sides=5, step=2)
                snowcap(b, [[7, -1.2, 0], [arm, -1.2, 0]], 2.4, .8, seed=4, sides=5, step=2)
        return b.level(0)
    return [[mast(k, snow) for k in range(3)] for snow in (True, False)], (210, 560, 1600)


@model
def KettleStation():
    """Valley and summit house of the cable car. The cables come in from -Z at y = 23, 9.5 either
    side of the middle; the floor of the hall is at y = 8.6."""
    def house(lod, snow):
        b = Bag()
        W, D, F, T = 17.0, 20.0, 8.0, 31.0
        plaster = lambda v, k=1.0: rgb("CFC8B8") * k * (.86 + .2 * fbm(v, 7, 4) - .2 * smooth((F + 3 - v[:, 1]) / 3) * (v[:, 1] > F))[:, None]
        # Base: stone, well into the slope, with a garage door and two windows
        for yaw, w, d in ((0, W, D), (180, W, D), (90, D, W), (270, D, W)):
            R = turn("y", yaw)
            hole = lambda x, y, yaw=yaw: ~((np.abs(x) < 4.2) & (y < 6.4) & (y > 0)) if yaw == 0 else np.ones_like(x, bool)
            if lod < 2:
                masonry(b, hole, -w, w, -12, F, course=2.1, long=4.4, z=d, proud=.35, joint=.11, seed=yaw + 2, place=lambda p, R=R: p @ R.T, plain=lod == 1, colors=RAIL)
        b.add(box((2 * W, F + 14, 2 * D), (0, (F - 14) / 2, 0)), "Rock", tone=rgb("6B665D"))
        if lod < 2:
            b.add(box((8.4, 6.4, .5), (0, 3.2, D + .15)), "WoodPlanks", tone=rgb("4C4236"))
            b.add(box((9.6, 1.1, 1.1), (0, 6.9, D + .3), bevel=.12), "Rock", tone=rgb("A8A08D"))
            for x in np.arange(-3.6, 4, 1.2):
                b.add(box((.12, 6.2, .1), (x, 3.2, D + .43)), "Wood", tone=rgb("332C25"))
        b.add(box((2 * W + 1.6, .9, 2 * D + 3), (0, F + .3, -.4), bevel=.15 if lod == 0 else 0), "Concrete", tone=CAST * .95)
        # Hall: rendered walls, a wide open mouth to the ropes, glazing to the sides
        wall = .9
        def side_wall(x):
            s_ = np.sign(x)
            holes = [(-13, -5), (-3.5, 4.5), (6, 14)]
            zs = [-D] + [q for h in holes for q in h] + [D]
            for k in range(0, len(zs), 2):
                v, f = box((wall, T - F, zs[k + 1] - zs[k]), (x, (T + F) / 2, (zs[k] + zs[k + 1]) / 2))
                b.add((v, f), "Plaster", tone=plaster(v), angle=20)
            for z0, z1 in holes:
                for y0, y1 in ((F, F + 4.5), (F + 14.5, T)):
                    v, f = box((wall, y1 - y0, z1 - z0), (x, (y0 + y1) / 2, (z0 + z1) / 2))
                    b.add((v, f), "Plaster", tone=plaster(v), angle=20)
                b.add(box((.15, 10, z1 - z0), (x - s_ * .1, F + 9.5, (z0 + z1) / 2)), "Glass", tone=rgb("5F7480"), alpha=.15)
                if lod < 2:
                    for q in np.linspace(z0, z1, 4):
                        b.add(box((.5, 10, .4), (x, F + 9.5, q)), "Wood", tone=rgb("5A4030"))
                    for y in (F + 4.5, F + 10.8, F + 14.5):
                        b.add(box((.55, .4, z1 - z0 + .4), (x, y, (z0 + z1) / 2)), "Wood", tone=rgb("5A4030"))
        side_wall(-W + .45), side_wall(W - .45)
        v, f = box((2 * W - 2 * wall, T - F, wall), (0, (T + F) / 2, D - .5))
        b.add((v, f), "Plaster", tone=plaster(v), angle=20)
        if lod < 2:
            for x in (-10.4, 0, 10.4):
                b.add(box((5.4, 7.4, .5), (x, F + 9.6, D - .1)), "Wood", tone=rgb("5A4030"))
                for dx in (-1.25, 1.25):
                    b.add(box((2.1, 6.4, .2), (x + dx, F + 9.6, D + .12)), "Glass", tone=rgb("53646E"))
                b.add(box((6.2, .5, 1.2), (x, F + 5.6, D + .1)), "Rock", tone=rgb("A8A08D"))
        for x in (-W + 1.6, 0, W - 1.6):
            b.add(box((2.2 if x else 1.6, T - F, 2.2), (x, (T + F) / 2, -D + 1.0), bevel=.2 if lod == 0 else 0), "Concrete", tone=CAST * .9, angle=20)
        b.add(box((2 * W - .3, 3.2, 2.4), (0, T - 1.7, -D + 1.05)), "Concrete", tone=CAST * .95, angle=20)
        # The wheel the ropes go round, hung from a beam, and the island people step on from. A cabin
        # passes the mouth on one side, goes round behind the island and out on the other.
        if lod < 2:
            n = 28 if lod == 0 else 14
            rim = lathe([(9.1, -.3), (9.75, -.36), (9.55, 0), (9.75, .36), (9.1, .3), (9.1, -.3)], n)
            b.add(put(rim, (0, 23, 4)), "Metal", tone=rgb("6A5648"), angle=30)
            for deg in range(0, 180, 30 if lod == 0 else 60):
                a = np.radians(deg)
                b.add(beam((9.2 * np.cos(a), 23, 4 + 9.2 * np.sin(a)), (-9.2 * np.cos(a), 23, 4 - 9.2 * np.sin(a)), .4, .5), "Metal", tone=rgb("6A5648"))
            b.add(put(lathe([(0, -.8), (1.2, -.8), (1.2, .9), (.6, 1.1), (.6, 5.4), (0, 5.4)], 12 if lod == 0 else 6), (0, 23, 4)), "Metal", tone=rgb("4E5356"), angle=30)
            b.add(box((2 * W - 1.6, 1.4, 1.3), (0, 28.9, 4)), "Metal", tone=rgb("5A6064"))
            b.add(box((3.6, 2.2, 3.2), (0, 27.4, 4), bevel=.15 if lod == 0 else 0), "Metal", tone=rgb("4C5D52"))
        bend = np.radians(np.linspace(0, 180, 13 if lod == 0 else 7))
        edge = lambda r: np.r_[[[r, -17.0]], np.c_[r * np.cos(bend), 4 + r * np.sin(bend)], [[-r, -17.0]]]
        v, f = slab(edge(5.9), F + .75, F + 1.95)  # drawn lying: x, z and then height
        b.add((v[:, [0, 2, 1]], f[:, ::-1]), "Concrete", tone=CAST, angle=30)
        if lod == 0:
            strip = np.array([np.c_[e[:, 0], np.full(len(e), F + 1.97), e[:, 1]] for e in (edge(5.6), edge(5.2))])
            b.add(toward(grid(strip), UP), "Concrete", tone=rgb("B79A4C"))
            for z in (-14, -7.5, -1):  # a rail down the middle keeps the two queues apart
                b.add(box((.16, 2.6, .16), (0, F + 3.2, z)), "Metal", tone=STEEL)
            b.add(tube([[0, F + 4.5, -14.2], [0, F + 4.5, -.8]], .1, 5, True), "Metal", tone=STEEL)
        # Roof: a shallow gable of standing-seam sheet on timber
        ridge, eave, over = T + 8.2, T + .4, 3.4
        X = W + over
        for s_ in (-1, 1):
            q = np.array([[0, ridge], [s_ * X, eave - over * .3], [s_ * X, eave - over * .3 - 1.0], [0, ridge - 1.0]])
            v, f = slab(q if s_ < 0 else q[::-1], -D - over, D + over)
            b.add((v, f), "Metal", tone=rgb("6D6A66") * (.85 + .25 * noise(v, 6, 2))[:, None], angle=20)
            if lod == 0:
                for z in np.arange(-D - 2, D + 3, 2.6):
                    b.add(beam((s_ * .4, ridge + .05, z), (s_ * X, eave - over * .3 + .1, z), .16, .34), "Metal", tone=rgb("5F5C58"))
                for z in np.arange(-D - 1.5, D + 3, 4.8):
                    b.add(beam((s_ * (W - 1), eave - .3, z), (s_ * (X - .3), eave - over * .3 - 1.2, z), .6, .8), "Wood", tone=rgb("5A4030"))
        for z in (-D + .2, D - .2):
            v, f = slab([[-W, T], [W, T], [0, ridge - 1]], z - .4, z + .4)
            b.add((v, f), "WoodPlanks", tone=rgb("6B4D38") * (.8 + .3 * noise(v, 3, 5))[:, None], angle=20)
        if lod < 2:
            b.add(box((21, 4.2, .5), (0, T + 2.7, D + .4), bevel=.1), "Metal", tone=rgb("ECE8DC"))
            b.add(put(text("KETTELBAHN", 2.5, .2, 1.05), (0, T + 2.7, D + .75)), "Metal", tone=rgb("7B2F2A"))
            b.add(box((21, 4.2, .5), (0, T + 2.7, -D - .4), bevel=.1), "Metal", tone=rgb("ECE8DC"))
            b.add(put(text("KETTELBAHN", 2.5, .2, 1.05), (0, T + 2.7, -D - .75), turn("y", 180)), "Metal", tone=rgb("7B2F2A"))
        if snow:
            for s_ in (-1, 1):
                n = [12, 5, 2][lod]
                xs, zs = np.linspace(0, X + .5, max(n // 2, 2) + 1), np.linspace(-D - over - .2, D + over + .2, n + 1)
                G = np.array([[[s_ * x, ridge - (ridge - eave + over * .3) * x / X + 2.0 - .5 * (x / X) + (.9 * (noise(np.array([[x * s_, 0, z]]), 7, 5)[0] - .5) if lod < 2 else 0), z] for x in xs] for z in zs])
                skirt = G[:, -1:].copy() - [0, 2.0, 0]
                G = np.concatenate([G, skirt], 1)
                v, f = grid(G)
                f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
                b.add((v, f), "Snow", DRIFT, tone=.93 + .08 * noise(v, 5, 2), angle=70)
                for row in (G[0], G[-1]):
                    low = row.copy()
                    low[:, 1] = np.minimum(low[:, 1], ridge - (ridge - eave + over * .3) * np.abs(low[:, 0]) / X)
                    b.add(toward(grid(np.array([low, row])), [0, 0, np.sign(row[0, 2])]), "Snow", DRIFT, tone=.9)
        return b.level([12, 0, 0][lod], .5, 12)
    return [[house(k, snow) for k in range(3)] for snow in (True, False)], (230, 520, 1300)


# ---------------------------------------------------------------- places to stop

LARCH, GREY_WOOD, BRONZE = rgb("5A4030"), rgb("7A6A5A"), rgb("6A5B3C")
LAYING = [rgb("8A8880"), rgb("7B7A74"), rgb("949086"), rgb("827E74")]


def grain(v, k=1.0, c=GREY_WOOD, seed=0):
    return c * k * (.8 + .36 * noise(np.asarray(v) * [1.6, .25, 1.6], 1, seed))[:, None]


def layby(b, lod, about, s0, s1, out, deep, snow, seed):
    """A small paved terrace on the left of the road, held up by a stone wall, with a parapet."""
    wide = out - 25.6
    level = -.35
    P = lambda s_, lat, h: hung(np.full(np.shape(s_), -1.0) * lat, h, s_, about)
    n = 5 if lod == 0 else 2
    # Paving
    base = np.array([[P(d, x, level - .06) for x in (25.4, out)] for d in np.linspace(s0, s1, n)])
    b.add(toward(grid(base), UP), "Slate", tone=rgb("5F5E5A") if lod < 2 else rgb("85827A"))
    if lod == 0:
        masonry(b, lambda x, y: np.ones_like(x, bool), s0, s1, 25.8, out - 1.2, course=2.6, long=3.6, z=0, proud=.07, joint=.12, seed=seed, colors=LAYING, rough=.03, mat="Slate", dark=.7, place=lambda p: P(p[:, 0], p[:, 1], level + p[:, 2]))
        b.rows[-1][1] = b.rows[-1][1] if (mk.normals(*b.rows[-1][:2]) @ UP).mean() > 0 else b.rows[-1][1][:, ::-1]
    # Outer wall and the two returns: masonry over a plain back, a parapet with a coping
    def run(place, a, c, way):
        if lod < 2:
            masonry(b, lambda x, y: np.ones_like(x, bool), a, c, -deep, 2.7, course=2.0, long=4.2, z=0, proud=.35, joint=.12, seed=seed + int(way[0] * 3) + 9, colors=RAIL, place=lambda p: place(p[:, 0], p[:, 1], p[:, 2]), plain=lod == 1)
            b.rows[-1][1] = toward(b.rows[-1][:2], way)[1]
        x = np.linspace(a, c, n)
        for z, h0, h1, face, c_ in ((.0 if lod < 2 else .3, -deep, 2.7, way, "6B665D"), (-1.5, level - .3, 2.7, -np.asarray(way), "8C8678")):
            b.add(toward(grid(np.array([place(x, np.full(n, h), np.full(n, z)) for h in (h0, h1)])), face), "Rock", tone=rgb(c_ if lod < 2 or z < 0 else "8C8678"))
        k = max(int((c - a) / 4.4), 1) if lod == 0 else 1
        for q in range(k):
            u = np.linspace(a + (c - a) * q / k + .04, a + (c - a) * (q + 1) / k - .04, 2)
            ring = [(-1.9, 2.65), (.6, 2.65), (.6, 3.3), (.3, 3.45), (-1.6, 3.45), (-1.9, 3.3)]
            R = np.array([place(np.full(6, d), np.array([h for _, h in ring]), np.array([z for z, _ in ring])) for d in u])
            v, f = grid(np.concatenate([R, R[:, :1]], 1))
            caps = [fan(R[0]), fan(R[1], True)]
            v, f = both((v, f), *caps)
            mid = v.mean(0)
            f = f if ((v[f].mean(1) - mid) * np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])).sum(1).mean() > 0 else f[:, ::-1]
            b.add((v, f), "Granite", tone=rgb("97938A") * (.9 + .16 * hashed(np.array([q, seed, 7]))), angle=20)
        if snow and lod < 2:
            x = np.linspace(a, c, max(int((c - a) / 4), 3))
            snowcap(b, place(x, np.full(len(x), 3.4), np.full(len(x), -.65)), 2.3, 1.1, seed=seed + int(way[2]), right=np.asarray(way), sides=6 if lod == 0 else 4, step=3 if lod == 0 else 7)
    left = hung(-1.0, 0, about, about) - hung(0.0, 0, about, about)
    left = left / np.linalg.norm(left)
    down = np.cross(left, UP)
    down = down if down[2] < 0 else -down
    run(lambda x, h, z: P(x, out + z, h), s0, s1, left)
    run(lambda x, h, z: P(s0 - z, x, h), 27.2, out - 1.5, -down)
    run(lambda x, h, z: P(s1 + z, x, h), 27.2, out - 1.5, down)
    for d in (s0 - .75, s1 + .75):  # a post ends the wall at the road
        o = P(np.float64(d), 28.1, 0)
        b.add(box((2.9, deep + 3.6, 2.9), o + [0, 1.8 - deep / 2, 0], bevel=.2 if lod == 0 else 0), "Rock", tone=rgb("827D73"))
        b.add(box((3.5, .7, 3.5), o + [0, 3.9, 0], bevel=.14 if lod == 0 else 0), "Granite", tone=rgb("97938A"))
        if snow and lod < 2:
            snowcap(b, o + np.array([[0, 4.2, -1.5], [0, 4.2, 1.5]]), 3.2, .9, seed=int(d), sides=6 if lod == 0 else 4, step=.8)
    return lambda d, lat, h=0.0: P(np.float64(d), lat, level + h)


def board(b, at, words, wide, high, lod, yaw=0, up=5.4, ink="E9E2D0", back="4B3B2E", roof=True, snow=False, stone=False):
    """A carved board between two posts. It faces +Z."""
    m = Bag()
    legs = wide / 2 + (1.0 if stone else .45)
    for x in (-legs, legs):
        if stone:
            v, f = box((2.2, up + high + 7, 2.2), (x, (up + high - 5) / 2, 0), bevel=.12 if lod == 0 else 0)
            m.add((v, f), "Rock", tone=rgb("77736A"))
            if lod < 2:
                for y in (0, 90, 180, 270):
                    R = turn("y", y)
                    masonry(m, lambda a, c: np.ones_like(a, bool), -1.1, 1.1, -3, up + high + 1, course=1.4, long=1.9, z=1.1, proud=.22, joint=.09, seed=y + int(x) + 50, colors=RAIL, place=lambda p, R=R, x=x: p @ R.T + [x, 0, 0], plain=lod == 1)
        else:
            m.add(box((.75, up + high + 5.5, .75), (x, (up + high - 3.5) / 2, 0), bevel=.08 if lod == 0 else 0), "Wood", tone=LARCH)
    n = 4 if lod == 0 else 1
    for k in range(n):
        v, f = box((wide, high / n - .05, .45), (0, up + high * (k + .5) / n, 0), bevel=.06 if lod == 0 else 0)
        m.add((v, f), "Wood", tone=grain(v[:, [1, 0, 2]], 1, rgb(back), k))
    if lod < 2:
        y = up + high
        total = sum(q[1] for q in words)
        gap = (high - total) / (len(words) + 1)
        for word, size in words:
            y -= gap + size
            m.add(put(text(word, size, .16, 1.0), (0, y + size / 2, .3)), "Wood", tone=rgb(ink), angle=20)
    if roof:
        for s_ in (-1, 1):
            q = np.array([[0, up + high + 2.4], [s_ * (legs + 1.5), up + high + .7], [s_ * (legs + 1.5), up + high + .35], [0, up + high + 2.0]])
            m.add(slab(q if s_ < 0 else q[::-1], -1.5, 1.5), "Wood", tone=rgb("5E5348"), angle=20)
            if snow:
                q = q + [[0, .05 + .9], [0, .05 + .7], [0, .37], [0, .42]]
                m.add(slab(q if s_ < 0 else q[::-1], -1.6, 1.6), "Snow", DRIFT, angle=60)
    b.take(m, at, turn("y", yaw))


def bench(b, at, lod, yaw=0, long=9.0):
    m = Bag()
    for x in (-long * .36, long * .36):
        m.add(box((1.1, 1.6, 1.8), (x, .75, 0), bevel=.12 if lod == 0 else 0), "Rock", tone=rgb("85817A"))
        m.add(box((.4, 3.4, .35), (x, 2.4, 1.15), turn("x", 10)), "Wood", tone=LARCH)
    for z in (-.55, .1, .75):
        v, f = box((long, .32, .58), (0, 1.75, z), bevel=.05 if lod == 0 else 0)
        m.add((v, f), "Wood", tone=grain(v[:, [1, 0, 2]], 1, seed=int(z * 9) + 9))
    for y in (2.9, 3.7):
        v, f = box((long, .6, .26), (0, y, 1.15 + (y - 2.4) * .17), turn("x", 10), bevel=.05 if lod == 0 else 0)
        m.add((v, f), "Wood", tone=grain(v[:, [1, 0, 2]], 1, seed=int(y * 9)))
    b.take(m, at, turn("y", yaw))


def cross(b, at, tall, lod, seed=0):
    """A larch cross on a cairn of stones, stayed with iron."""
    m = Bag()
    v, f = box((1.05, tall, .95), (0, tall / 2, 0), bevel=.1 if lod == 0 else 0)
    m.add((v, f), "Wood", tone=grain(v, 1, rgb("6B5443"), seed))
    v, f = box((tall * .52, .95, .85), (0, tall * .74, .1), bevel=.1 if lod == 0 else 0)
    m.add((v, f), "Wood", tone=grain(v[:, [1, 0, 2]], 1, rgb("6B5443"), seed + 1))
    if lod == 0:
        m.add(box((1.5, 1.5, .12), (0, tall * .74, .62)), "Metal", tone=rgb("3E3B37"))
        for a, c in ((-1, 1), (1, 1), (0, -1)):
            m.add(tube([[0, tall * .45, 0], [a * 3.4, .1, c * 2.6]], .09, 4), "Metal", tone=rgb("4A4743"))
    heap(m, (0, 0, 0), 2.6, 1.9, 26 if lod == 0 else 9, seed + 3, lod)
    b.take(m, at)


def heap(b, at, r, tall, count, seed, lod, tip=.16):
    """Stones laid by hand into a cone. From far off the cone is all there is to see."""
    rnd = np.random.default_rng(seed)
    if lod == 2:
        v, f = put(lathe([(0, -1), (r, -1), (r, tall * .04), (r * .62, tall * .42), (r * tip * 1.2, tall), (0, tall)], 9), at)
        b.add((v, f), "Rock", tone=STONE[1] * .8 * rnd.uniform(.8, 1.15, len(v))[:, None], angle=24)
        return 0
    done = 0
    y = 0.0
    while y < tall:
        t = y / tall
        ring = r * (1 - t) + r * tip * t
        size = r * .42 * (1 - .45 * t)
        n = max(int(2 * np.pi * ring / (size * 1.12)), 1)
        turnby = rnd.uniform(0, 6)
        for k in range(n):
            a = turnby + 2 * np.pi * k / n + rnd.uniform(-.1, .1)
            w = size * rnd.uniform(.85, 1.25)
            h = size * rnd.uniform(.45, .62)
            v, f = box((w * 1.15, h, w), bevel=h * .24 if lod == 0 else 0)
            v = v * rnd.uniform(.86, 1.14, v.shape)
            v = v @ turn("x", rnd.uniform(-9, 9)).T @ turn("y", 90 - np.degrees(a)).T
            q = max(ring - w * .45, 0)
            b.add((v + np.asarray(at) + [np.cos(a) * q, y + h * .45, np.sin(a) * q], f), "Rock", tone=STONE[rnd.integers(len(STONE))] * rnd.uniform(.8, 1.12), angle=24)
            done += 1
        y += size * .5
    b.add(put(lathe([(0, -1), (r * .8, -1), (r * tip * .6, tall * .92), (0, tall)], 8), at), "Rock", tone=rgb("4A4843"))
    return done


def leaflet(b, at, lod, yaw=0, snow=False):
    """An information board: a map of the pass and its valley behind glass, under a little roof."""
    m = Bag()
    board(m, (0, 0, 0), (), 7.6, 4.8, lod, up=3.0, back="5A4838", snow=snow)
    if lod < 2:
        m.add(box((6.9, 4.2, .1), (0, 5.4, .28)), "SmoothPlastic", tone=rgb("D9D2C0"))
    if lod == 0:
        rnd = np.random.default_rng(5)
        for pts, c in (([[-3, 3.6], [-3, 5.6], [-1.6, 6.9], [-.4, 5.8], [.6, 6.6], [.6, 3.6]], "8FA08C"), ([[-3, 5.6], [-1.6, 6.9], [-.4, 5.8], [-1.4, 5.4]], "F0F0EC"), ([[-3, 3.6], [-3, 4.4], [.6, 4.0], [.6, 3.6]], "6D8478")):
            v, f = fan(np.array([[x, y, .345 + .004 * len(pts)] for x, y in pts]))
            m.add(toward((v, f), [0, 0, 1]), "SmoothPlastic", tone=rgb(c))
        m.add(tube([[-2.6, 6.2, .37], [-1.6, 5.6, .37], [-2.2, 5.0, .37], [-.9, 4.6, .37], [-1.5, 4.2, .37], [.2, 3.9, .37]], .05, 3), "SmoothPlastic", tone=rgb("9A3B30"))
        m.add(put(text("KETTELPASS", .5, .03), (2.05, 6.9, .36)), "SmoothPlastic", tone=rgb("3A3A38"))
        for y in np.arange(6.2, 3.6, -.3):
            m.add(box((2.2 * rnd.uniform(.7, 1), .1, .02), (2.05, y, .36)), "SmoothPlastic", tone=rgb("77736A"))
    b.take(m, at, turn("y", yaw))


def telescope(b, at, lod, yaw=0, tip=-7):
    """A coin telescope on its iron post. It looks along +X."""
    m = Bag()
    n = [14, 8, 5][lod]
    enamel, iron, brass = rgb("41544B"), rgb("4B4F50"), rgb("9A8250")
    m.add(lathe([(0, -.4), (1.0, -.4), (1.0, .12), (.55, .3), (.3, .55), (.24, 3.5), (.34, 3.7), (0, 3.7)][::-1], n), "Metal", tone=iron, angle=30)
    m.add(box((.75, .75, .62), (0, 3.95, 0), bevel=.08 if lod == 0 else 0), "Metal", tone=enamel)
    if lod < 2:
        m.add(box((.3, .34, .08), (-.1, 3.98, .34)), "Metal", tone=brass)  # where the coin goes
        for z in (-.42, .42):  # the fork that carries it
            m.add(beam((0, 4.15, z), (0, 5.0, z), .12, .3), "Metal", tone=iron)
    R = turn("z", -90 + tip)
    body = [(0, -1.35), (.2, -1.35), (.22, -1.0), (.3, -.95), (.32, -.5), (.44, -.4), (.46, 1.3), (.56, 1.34), (.56, 1.85), (.46, 1.85), (.42, 1.6), (0, 1.55)]
    m.add(put(lathe(body[::-1], n), (0, 5.0, 0), R), "Metal", tone=enamel, angle=30)
    if lod == 0:
        for y in (-.5, .2, 1.3):
            m.add(put(lathe([(.47, y), (.5, y), (.5, y + .1), (.47, y + .1)][::-1], n), (0, 5.0, 0), R), "Metal", tone=brass, angle=30)
        m.add(put(lathe([(0, 1.62), (.42, 1.62)], n), (0, 5.0, 0), R), "Glass", tone=rgb("2E3A44"))
    b.take(m, at, turn("y", yaw))


def viewpoint(about, out, deep, snow):
    """A lay-by over the valley with somewhere to sit and a table that names the peaks."""
    def view(lod):
        b = Bag()
        at = layby(b, lod, about, about - 23, about + 23, out, deep, snow, 5 if snow else 8)
        bench(b, at(about - 9, out - 5.2), lod, 90)
        bench(b, at(about + 5, out - 5.2), lod, 90)
        # The orientation table: a drum of granite with a bronze plate, tipped toward the reader
        o = at(about - 2, out - 4.2)
        b.add(put(lathe([(0, 3.2), (1.7, 3.2), (1.7, 2.7), (1.25, 2.5), (1.25, .4), (1.6, .4), (1.6, -.5)][::-1], 14 if lod == 0 else 8), o), "Granite", tone=rgb("918D84"), angle=30)
        b.add(put(lathe([(1.55, -.06), (1.55, .06), (0, .08)], 14 if lod == 0 else 8), o + [0, 3.35, 0], turn("z", -6)), "Metal", tone=BRONZE)
        if lod == 0:
            for a in range(0, 360, 24):  # lines cut toward the peaks
                b.add(put(box((.95, .03, .05), (.85, .12, 0)), o + [0, 3.35, 0], turn("z", -6) @ turn("y", a)), "Metal", tone=rgb("B09A68"))
        leaflet(b, at(about - 18.5, 33), lod, -20, snow)
        if snow:
            cross(b, at(about + 17.5, out - 5.5), 12.5, lod, 4)
            telescope(b, at(about + 11.6, out - 3.9), lod, 160)
            if lod == 0:
                for d, x, w in ((about - 14, 28.5, 4), (about + 10, 29, 5.5), (about + 1, 27.4, 3)):
                    heapsnow(b, at(d, x), w, .5, 3)
        else:  # a trough cut from one trunk, filled by a spout
            o = at(about + 15, 33.5)
            v, f = slab([[-1.5, 0], [-1.7, 1.6], [-1.2, 1.7], [-.9, .7], [.9, .7], [1.2, 1.7], [1.7, 1.6], [1.5, 0]], -5.5, 5.5)
            b.add((v + o, f), "Wood", tone=grain(v[:, [1, 2, 0]], .95, seed=6), angle=20)
            for z in (-5.2, 5.2):
                b.add(put(box((2.8, 1.5, .5), (0, .85, z)), o), "Wood", tone=GREY_WOOD * .9)
            b.add(put(box((2.1, .05, 10), (0, 1.35, 0)), o), "Glass", tone=rgb("4E626A"), alpha=.25)
            b.add(put(box((.9, 5, .9), (0, 2.4, -6.3), bevel=.1), o), "Wood", tone=GREY_WOOD)
            b.add(put(tube([[0, 3.5, -6.2], [0, 3.4, -4.6], [0, 3.1, -4.3]], .16, 6), o), "Metal", tone=rgb("6E6A63"))
            if lod == 0:
                b.add(put(tube([[0, 3.1, -4.3], [0, 1.4, -4.1]], .07, 4), o), "Glass", tone=rgb("C9DCE6"), alpha=.35)
        return b.level([10, 0, 0][lod], .5, 14)
    return [[view(k) for k in range(3)]], (190, 430, 900)


@model
def KettleViewGorge():
    """At the lip of the gorge, before the bridge, with a telescope and a memorial cross."""
    return viewpoint(5330.0, 42.5, 18, True)


@model
def KettleViewAlm():
    """Over the first meadows after the bridge, with a trough of spring water."""
    return viewpoint(6642.0, 41.0, 13, False)


def heapsnow(b, at, wide, deep, seed):
    """A low patch of trodden snow, thin at its rim."""
    a = np.linspace(0, 2 * np.pi, 11)[:-1]
    rows = []
    for r, h in ((1, 0), (.7, .55), (.3, .95)):
        q = np.c_[np.cos(a), 0 * a, np.sin(a)] * wide * r * (.75 + .5 * noise(np.c_[np.cos(a), np.sin(a), 0 * a], .8, seed + int(at[0] * 7)))[:, None]
        q[:, 1] = deep * h
        rows.append(np.r_[q, q[:1]])
    v, f = both(grid(np.array(rows)), fan(rows[-1][:-1]))
    b.add(toward((v + np.asarray(at), f), UP), "Snow", DRIFT, angle=70)


def emblem(across, foot, head):
    return across, np.broadcast_to(foot, across.shape), np.broadcast_to(head, across.shape)


def waves(y):
    a = np.linspace(.18, .84, 13)
    crest = y + .07 * np.cos((a - .18) / .66 * 6 * np.pi)
    return emblem(a, crest + .1, crest)


# What a flag shows, as strips across the cloth: where along it, and how far down they end and begin.
EMBLEMS = {
    "peak": [emblem(np.linspace(.22, .82, 9), .8, np.interp(np.linspace(.22, .82, 9), [.22, .42, .5, .6, .82], [.8, .3, .46, .22, .8]))],
    "sea": [waves(.32), waves(.62)],
    "city": [emblem(np.array([x, x + w]), .82, top) for x, w, top in ((.2, .12, .5), (.35, .1, .2), (.48, .15, .38), (.66, .16, .58))],
}


@model
def KettleFlag():
    """A flag at its pole, half way out in the wind."""
    def flag(lod, color, sign, tall=21.0):
        b = Bag()
        b.add(tube([[0, y, 0] for y in (-6, tall)], .2, [7, 5, 3][lod]), "Metal", tone=rgb("C8CACA"))
        if lod == 0:
            b.add(put(lathe([(0, 0), (.38, .3), (0, .7)], 8), (0, tall, 0)), "Metal", tone=rgb("B09A68"))
            b.add(put(lathe([(.7, -.4), (.7, .5), (.3, .8), (0, .8)], 8), (0, 0, 0)), "Concrete", tone=CAST)
        nx, ny = [(12, 7), (6, 3), (3, 1)][lod]
        W, H = 8.4, 5.6
        u, w = np.meshgrid(np.linspace(0, 1, nx + 1), np.linspace(0, 1, ny + 1))
        x = u * W * .93
        z = .75 * np.sin(u * 7.5 + w * 1.2) * u ** .7 + .3 * np.sin(u * 13 + 2)
        y = tall - .7 - w * H - 1.1 * u ** 1.6 - .25 * np.sin(u * 7.5 + 1)
        v, f = grid(np.dstack([x + .2, y, z]))
        uu, ww = u.ravel(), w.ravel()
        t = np.tile(rgb(color), (len(v), 1)) * (.86 + .2 * np.cos(uu * 7.5 + ww * 1.2))[:, None]
        b.add((v, f), "Fabric", tone=t, angle=80, flex=.03, rate=1.4)
        if sign and lod < 2:  # the emblem, on both sides of the cloth
            def cloth(a, c, off):
                q = lambda k: .75 * np.sin(k * 7.5 + c * 1.2) * k ** .7 + .3 * np.sin(k * 13 + 2)
                return np.c_[a * W * .93 + .2, tall - .7 - c * H - 1.1 * a ** 1.6 - .25 * np.sin(a * 7.5 + 1), q(a) + off]
            for a, foot, head in EMBLEMS[sign]:
                for off in (.06, -.06):
                    m = grid(np.array([cloth(a, foot, off), cloth(a, head, off)]))
                    b.add(toward(m, [0, 0, off]), "Fabric", tone=rgb("E6E1D3"), flex=.03, rate=1.4)
        return b.level(0)
    kinds = [("4C6072", "peak"), ("8C3F37", None), ("D8D1BF", None), ("A08A4C", None), ("B8643C", "sea"), ("6A5488", "city")]
    return [[flag(k, *o) for k in range(3)] for o in kinds], (150, 380, 800)


@model
def KettlePass():
    """The top of the pass: its name between two stone piers, and room to stand and look back."""
    about, out = 408.0, 45.0
    def summit(lod):
        b = Bag()
        at = layby(b, lod, about, about - 15, about + 17, out, 18, True, 3)
        board(b, at(about - 8, 35.4), (("KETTELPASS", 2.0), ("2143 M", 1.5)), 14.5, 5.6, lod, up=5.2, back="4A3A2D", snow=True, stone=True)
        if lod == 0:
            for d, x, w, h in ((-6, 40, 4.5, .8), (-11, 30, 3.6, .6), (10, 41, 4.0, .9), (12, 30.5, 3.0, .5)):
                heapsnow(b, at(about + d, x), w, h, int(x))
        return b.level([10, 0, 0][lod], .5, 14)
    return [[summit(k) for k in range(3)]], (230, 480, 1000)


@model
def KettleCairn():
    """Stones carried up by everyone who crossed, with the snow of last night on them."""
    def cairn(lod):
        b = Bag()
        heap(b, (0, -.3, 0), 5.2, 12.0, 0, 12, lod)
        if lod < 2:
            snowcap(b, [[-.9, 11.6, 0], [.9, 11.6, 0]], 1.8, .9, seed=2, sides=6, step=.7)
        if lod == 0:
            rnd = np.random.default_rng(3)
            for k in range(7):
                a = k * .9 + rnd.uniform(-.2, .2)
                heapsnow(b, np.array([np.cos(a) * 5.0, -.1, np.sin(a) * 5.0]), rnd.uniform(1.2, 2.4), rnd.uniform(.5, 1.0), k)
        return b.level([6, 0, 0][lod], .5, 10)
    return [[cairn(k) for k in range(3)]], (150, 340, 800)


# ---------------------------------------------------------------- machines and sheds

@model
def KettlePlough():
    """The pass road's snow plough, parked with its blade down. Its nose is toward -Z."""
    def truck(lod):
        b = Bag()
        paint, dark = rgb("A65B2E"), rgb("2C2E30")
        fine = lod == 0
        wheel = lambda x, z, w: b.add(put(lathe([(0, -w), (1.0, -w), (1.15, -w * .8), (1.95, -w), (2.15, -w * .6), (2.15, w * .6), (1.95, w), (1.15, w * .8), (1.0, w), (0, w)], 16 if fine else 8), (x, 2.1, z), turn("z", 90)), "Rubber", tone=dark, angle=30)
        for z, w in ((-6.6, .75), (4.4, 1.35), (9.2, 1.35)):
            for x in (-3.6, 3.6):
                wheel(x, z, w)
                if fine:
                    b.add(put(lathe([(0, .0), (.95, 0), (.7, .25), (.3, .5), (0, .5)][::-1], 10), (x + np.sign(x) * w * .8, 2.1, z), turn("z", -90 * np.sign(x))), "Metal", tone=rgb("8A8C8C"))
        b.add(box((3.4, 1.2, 25), (0, 2.8, .4)), "Metal", tone=dark)
        # Cab and bonnet
        cab = np.array([[-7.2, 3.2], [-7.2, 6.6], [-6.4, 7.1], [-5.2, 11.4], [.2, 11.4], [.2, 3.2]])  # z, y
        v, f = slab(cab, -4.0, 4.0)
        b.add(toward_out((np.c_[v[:, 2], v[:, 1], v[:, 0]], f)), "Metal", tone=paint, angle=25)
        v, f = box((7.4, 3.2, 3.6), (0, 4.9, -8.6), bevel=.45 if fine else 0)
        b.add((v, f), "Metal", tone=paint * .97, angle=25)
        if lod < 2:
            for x in (-4.03, 4.03):
                q = np.array([[-5.9, 7.5], [-5.0, 10.6], [-.9, 10.6], [-.9, 7.5]])
                b.add(toward(fan(np.array([[x, y, z] for z, y in q])), [x, 0, 0]), "Glass", tone=rgb("33404A"))
            q = np.array([[-3.5, 7.45, -6.38], [3.5, 7.45, -6.38], [3.4, 11.0, -5.38], [-3.4, 11.0, -5.38]])
            b.add(toward(fan(q + [0, 0, -.06]), [0, .3, -1]), "Glass", tone=rgb("33404A"))
            b.add(box((7.9, .9, .5), (0, 3.7, -10.5)), "Metal", tone=dark)
            for x in (-2.8, 2.8):
                b.add(put(lathe([(0, .16), (.5, .12), (.55, -.2)][::-1], 10), (x, 5.4, -10.45), turn("x", -90)), "SmoothPlastic", tone=rgb("DDD9C8"))
                b.add(box((.6, 1.9, .9), (x * 1.72, 9.2, -6.3)), "Metal", tone=dark)
        if fine:
            for y in (4.4, 5.0, 5.6):
                b.add(box((4.2, .22, .2), (0, y, -10.42)), "Metal", tone=dark)
            b.add(put(lathe([(.5, 0), (.5, .9), (.3, 1.15), (0, 1.2)], 10), (-2.4, 11.4, -3.6)), "SmoothPlastic", tone=rgb("C07A2C"))
            b.add(tube([[4.2, 3.4, 1.0], [4.2, 12.4, 1.0], [4.2, 12.9, 1.5]], .28, 7), "Metal", tone=rgb("77736E"))
            for x in (-4.05, 4.05):
                b.add(box((.1, .16, 1.0), (x, 7.0, -1.6)), "Metal", tone=dark)
                b.add(box((1.2, .2, 2.4), (x, 3.0, -3.0)), "DiamondPlate", tone=rgb("6A6D6F"))
        # Hopper with grit, and the spreader behind it
        hop = np.array([[-4.2, 10.0], [-4.2, 9.2], [-2.0, 4.0], [2.0, 4.0], [4.2, 9.2], [4.2, 10.0]])
        v, f = slab(hop, 1.4, 11.8)
        b.add(toward_out((v, f)), "Metal", tone=paint * .9 * (.86 + .2 * noise(v, 3, 2))[:, None], angle=25)
        if lod < 2:
            for z in (1.6, 5.0, 8.4, 11.6):
                for s_ in (-1, 1):
                    b.add(beam((s_ * 4.25, 9.6, z), (s_ * 2.1, 4.0, z), .3), "Metal", tone=paint * .8)
            v, f = grid(np.array([[[x, 10.0 + 1.0 * np.cos(x / 4.2 * 1.5) * np.sin((z - 1.4) / 10.4 * np.pi), z] for x in np.linspace(-4, 4, 5)] for z in np.linspace(1.6, 11.6, 5)]))
            b.add(toward((v, f), UP), "Ground", tone=rgb("7A7468"))
            b.add(put(lathe([(0, 0), (1.9, 0), (1.9, .25), (0, .25)], 12), (0, 1.6, 13.4)), "Metal", tone=rgb("6A6D6F"))
            b.add(box((1.4, 3, 1.4), (0, 3.4, 12.8)), "Metal", tone=dark)
            for x in (-3.4, 3.4):
                b.add(box((1.0, .6, .2), (x, 3.4, 12.6)), "SmoothPlastic", tone=rgb("8A2F2A"))
        # Blade: a curved sheet set across the nose, with ribs and a worn steel edge
        a = np.radians(np.linspace(-62, 58, 8 if fine else 4))
        prof = np.c_[-np.cos(a) * 3.0 + 1.0, 2.9 + np.sin(a) * 3.0]  # z, y
        rows = np.array([np.c_[np.full(len(a), x), prof[:, 1] + .12 * (x + 7) / 7, prof[:, 0]] for x in np.linspace(-7, 7, 5 if fine else 2)])
        R = turn("y", 14)
        for off, c in ((0, paint * .92), (.22, dark)):
            v, f = grid(rows + [0, 0, off])
            m = toward((v, f), [0, 0, -1 if off == 0 else 1])
            b.add(put((m[0], m[1]), (0, 0, -13.4), R), "Metal", tone=c if off else c * (.8 + .3 * noise(v, 2.2, 7))[:, None])
        b.add(put(box((14, .7, .35), (0, .3, -.35)), (0, 0, -13.4), R), "Metal", tone=rgb("9C9C98"))
        if lod < 2:
            for x in (-6.8, 6.8):
                b.add(put(tube([[x, 5.4, -.6], [x, 9.4, -.6]], .14, 5), (0, 0, -13.4), R), "SmoothPlastic", tone=rgb("C9B24A"))
            for x in (-2, 2):
                b.add(beam((x, 3.2, -10.4), (x * 1.1, 2.4, -12.6), .6), "Metal", tone=dark)
        # Snow still lying on it
        if lod < 2:
            snowcap(b, [[0, 11.4, -4.9], [0, 11.4, .1]], 7.6, .8, seed=8, right=(1, 0, 0), sides=6 if fine else 4, step=1.6)
            snowcap(b, [[0, 6.5, -10.2], [0, 6.5, -7.2]], 7.0, .55, seed=9, right=(1, 0, 0), sides=6 if fine else 4, step=1.2)
        return b.level([7, 0, 0][lod], .5, 14)
    return [[truck(k) for k in range(3)]], (150, 340, 800)


def toward_out(m):
    """A closed shape with its faces turned outward, whichever way it was drawn."""
    v, f = m
    vol = np.einsum("ij,ij->i", v[f[:, 0]] - v.mean(0), np.cross(v[f[:, 1]] - v.mean(0), v[f[:, 2]] - v.mean(0))).sum()
    return (v, f if vol > 0 else f[:, ::-1])


RUST = rgb("7A4E38")


def rusty(v, seed=0, c=RUST):
    t = fbm(v, 2.4, seed)
    return c * (.7 + .6 * t)[:, None] + np.array([.05, .02, 0]) * smooth((t - .55) / .1)[:, None]


@model
def KettleDerrick():
    """The quarry's derrick, long out of use: a mast stayed by two legs along the ridge, a boom out
    over the cut, a block still hanging from it, the winch at its foot. The boom points to +X."""
    def crane(lod):
        b = Bag()
        k = [6, 4, 3][lod]
        mast, tip = np.array([0, 40.0, 0]), np.array([38.0, 33.0, 0])
        def lattice(p, q, w0, w1, bays, r):
            p, q = np.asarray(p, float), np.asarray(q, float)
            d = (q - p) / np.linalg.norm(q - p)
            x = np.cross(UP if abs(d[1]) < .9 else np.array([0, 0, 1.0]), d)
            x /= np.linalg.norm(x)
            y = np.cross(d, x)
            at = lambda t, c: p + (q - p) * t + (x * c[0] + y * c[1]) * (w0 + (w1 - w0) * np.sin(t * np.pi)) / 2
            cs = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
            for c in cs:
                line = np.array([at(t, c) for t in np.linspace(0, 1, 7 if lod == 0 else 3)])
                b.add(tube(line, r, k), "CorrodedMetal", tone=rgb("8A5A41"))
            if lod < 2:
                n = bays if lod == 0 else bays // 2
                for i in range(n):
                    for j in range(4):
                        a, c = cs[j], cs[(j + 1) % 4]
                        if i % 2:
                            a, c = c, a
                        b.add(tube([at(i / n, a), at((i + 1) / n, c)], r * .5, 3), "CorrodedMetal", tone=RUST)
        lattice((0, 1.5, 0), mast, 1.4, 2.6, 14, .24)
        lattice((1.2, 5.0, 0), tip, 1.0, 2.8, 14, .22)
        for z in (-1, 1):  # the two stiff legs and their sill
            b.add(beam((0, 39.2, z * .6), (-5, 1, z * 21), .9), "CorrodedMetal", tone=RUST)
            b.add(beam((0, 1.6, z * .8), (-5, 1, z * 21), .8), "Wood", tone=GREY_WOOD * .8)
            if lod < 2:
                b.add(box((4.4, 9, 4.4), (-5, -2.8, z * 21), bevel=.2 if lod == 0 else 0), "Rock", tone=rgb("77736A"))
        b.add(box((5.4, 12, 5.4), (0, -4.8, 0), bevel=.3 if lod == 0 else 0), "Rock", tone=rgb("77736A"))
        ropes = [((0, 40.6, 0), tip), ((-6.5, 5.4, 0), (0, 40.6, 0)), (tip, tip - [0, 17, 0]), (tip + [.5, 0, 0], tip + [.5, -17, 0])]
        for p, q in ropes:
            b.add(tube([p, q], .1 if lod < 2 else .14, 3), "Metal", tone=rgb("3A3836"))
        if lod < 2:
            for at_, r in ((mast + [0, .6, 0], 1.3), (tip, 1.2), (tip - [-.25, 17.8, 0], 1.0)):
                b.add(put(lathe([(0, -.28), (r, -.3), (r * .82, 0), (r, .3), (0, .28)], 12 if lod == 0 else 7), at_, turn("x", 90)), "CorrodedMetal", tone=RUST * .9)
            # The hook holds a sling round one last block of slate
            o = tip - [-.25, 25.5, 0]
            for dx in (-1.9, 1.9):
                b.add(tube([tip - [-.25, 18.8, 0], o + [dx, 1.3, .95], o + [dx, -1.2, .95]], .09, 3), "Metal", tone=rgb("3A3836"))
                b.add(tube([tip - [-.25, 18.8, 0], o + [dx, 1.3, -.95], o + [dx, -1.2, -.95]], .09, 3), "Metal", tone=rgb("3A3836"))
            v, f = box((6.4, 2.4, 1.7), bevel=.15)
            b.add((v * (1 + .05 * noise(v, 1, 3)[:, None]) + o, f), "Slate", tone=rgb("5C6268"), angle=20)
            # Winch: a drum between two frames, a boiler-plate cover
            for z in (-2.2, 2.2):
                b.add(slab([[-9.4, .6], [-9.4, 1.6], [-7.2, 6.2], [-5.8, 6.2], [-3.6, 1.6], [-3.6, .6]], z - .25, z + .25), "CorrodedMetal", tone=RUST * .95, angle=20)
            v, f = put(lathe([(0, -2.1), (2.0, -2.1), (2.0, -1.8), (1.3, -1.7), (1.3, 1.7), (2.0, 1.8), (2.0, 2.1), (0, 2.1)], 14 if lod == 0 else 8), (-6.5, 4.0, 0), turn("x", 90))
            b.add((v, f), "CorrodedMetal", tone=rusty(v, 4), angle=30)
            b.add(put(lathe([(0, -.3), (3.0, -.3), (3.0, .3), (0, .3)], 18 if lod == 0 else 9), (-6.5, 4.0, 3.0), turn("x", 90)), "CorrodedMetal", tone=RUST * .8, angle=30)
        b.add(box((9, 7, 7.4), (-6.5, -2.9, .2), bevel=.2 if lod == 0 else 0), "Concrete", tone=CAST * .8)
        return b.level([8, 0, 0][lod], .5, 10)
    return [[crane(k) for k in range(3)]], (220, 480, 1100)


@model
def KettleSlabs():
    """Sawn and split slate, stacked on bearers to be taken away and never fetched."""
    def stack(seed, lod):
        r = np.random.default_rng(seed)
        b = Bag()
        if lod == 2:  # one block of the size and colour of the stack
            if seed == 3:
                v, f = slab([[-5.4, 0], [-3.4, 5.2], [3.4, 5.2], [5.4, 0]], -4.6, 4.6)
                v = v[:, [2, 1, 0]]
            else:
                v, f = box((10.4, 5.2 if seed == 1 else 3.2, 4.1), (0, 3.1 if seed == 1 else 2.1, 0))
            b.add(toward_out((v, f)), "Slate", tone=rgb("646A6F") * .95, angle=20)
            return b.level(0)
        if seed == 3:  # standing slabs leaning on an A-frame
            for x in (-5, 0, 5):
                for s_ in (-1, 1):
                    b.add(beam((x, .2, s_ * 2.6), (x, 6.4, s_ * .2), .5), "Wood", tone=GREY_WOOD * .85)
            b.add(box((11.4, .5, .6), (0, 6.3, 0)), "Wood", tone=GREY_WOOD * .85)
            for s_ in (-1, 1):
                for k in range(7 if lod == 0 else 3):
                    t = .3 if lod == 0 else .8
                    v, f = box((r.uniform(5, 9.5), r.uniform(4.2, 6.2), t), bevel=.05 if lod == 0 else 0)
                    v = v * r.uniform(.96, 1.04, v.shape)
                    v[:, 1] -= v[:, 1].min()
                    v = v @ turn("x", -s_ * 21).T + [r.uniform(-1.2, 1.2), .3, s_ * (2.75 + k * (t + .06))]
                    b.add((v, f), "Slate", tone=rgb("646A6F") * r.uniform(.82, 1.16), angle=20)
        else:
            for x in (-4, 4):
                b.add(box((.8, .7, 4.8), (x, .2, 0)), "Wood", tone=GREY_WOOD * .75)
            y = .55
            while y < (5.6 if seed == 1 else 3.6):
                h = r.uniform(.45, .8) if lod == 0 else 1.3
                long, wide = r.uniform(9, 12), r.uniform(3.6, 4.5)
                n = 2 if r.uniform() < .45 else 1
                for q in range(n):
                    w = long / n - .1
                    v, f = box((w, h * .94, wide), bevel=.07 if lod == 0 else 0)
                    v = v * [1, 1, 1] + r.uniform(-.09, .09, v.shape) * [1, .3, 1]
                    v = v @ turn("y", r.uniform(-2.5, 2.5)).T + [(q - (n - 1) / 2) * (w + .15) + r.uniform(-.3, .3), y + h / 2, r.uniform(-.25, .25)]
                    b.add((v, f), "Slate", tone=rgb("646A6F") * r.uniform(.8, 1.18) + (np.array([.05, .03, 0]) if r.uniform() < .25 else 0), angle=20)
                y += h
            if lod == 0:
                for _ in range(6):
                    v, f = box((r.uniform(1, 2.6), .4, r.uniform(.8, 1.8)))
                    v = v * r.uniform(.8, 1.2, v.shape) @ turn("z", r.uniform(-25, 25)).T @ turn("y", r.uniform(0, 180)).T
                    b.add((v + [r.uniform(-6, 6), .3, r.choice([-1, 1]) * r.uniform(2.5, 3.3)], f), "Slate", tone=rgb("646A6F") * r.uniform(.75, 1.1), angle=20)
        return b.level([5, 0, 0][lod], .5, 12)
    return [[stack(seed, k) for k in range(3)] for seed in (1, 2, 3)], (110, 260, 600)


@model
def KettleTinshed():
    """The quarrymen's shed: corrugated iron on a frame, rust running down from the nails."""
    def shed(lod):
        b = Bag()
        L, W, H, B = 9.0, 4.0, 7.2, 8.6
        def sheet(p, q, r_, seed, way):
            """Corrugated from p along q, r_ up it."""
            p, q, r_ = (np.asarray(x, float) for x in (p, q, r_))
            n = np.cross(q, r_)
            n /= np.linalg.norm(n)
            wide = np.linalg.norm(q)
            k = max(int(wide / .32), 2) if lod == 0 else 2
            u = np.linspace(0, 1, k + 1)
            wave = .09 * np.where(np.arange(k + 1) % 2 == 0, 1, -1) if lod == 0 else np.zeros(k + 1)
            hs = np.linspace(0, 1, 5 if lod == 0 else 2)
            v, f = grid(np.array([[p + q * a + r_ * h + n * w for a, w in zip(u, wave)] for h in hs]))
            t = np.repeat(hs, k + 1)
            streak = smooth((noise(np.c_[np.tile(u * wide, len(hs)), 0 * t, 0 * t], .9, seed) - .42) / .25) * (.4 + .6 * t)
            c = rgb("8B8F8E") * (1 - streak[:, None]) + rgb("7D5038") * streak[:, None]
            m = toward((v, f), way)
            b.add(m, "CorrodedMetal", tone=c * (.86 + .2 * noise(v, 2.2, seed))[:, None], angle=15)
            if lod < 2:
                b.add((v - np.asarray(way) * .12, m[1][:, ::-1]), "CorrodedMetal", tone=rgb("4A3A30"), angle=15)
        sheet((-L, 0, W), (5.5, 0, 0), (0, H, 0), 1, (0, 0, 1))
        sheet((-.2, 0, W), (L + .2, 0, 0), (0, H, 0), 2, (0, 0, 1))
        sheet((-L, 0, -W), (2 * L, 0, 0), (0, B, 0), 3, (0, 0, -1))
        for x, way in ((-L, -1), (L, 1)):
            sheet((x, 0, -W), (0, 0, 2 * W), (0, H, 0), 4 + way, (way, 0, 0))
            b.add(toward(fan(np.array([[x, H, -W], [x, H, W], [x, B, -W]])), [way, 0, 0]), "CorrodedMetal", tone=rgb("77695E"))
        sheet((-L - .7, B + .2, -W - .6), (2 * L + 1.4, 0, 0), (0, H - B - .1, 2 * W + 1.6), 9, (0, 1, .17))
        # The door hangs open; planks and a window beside it
        b.add(box((3.4, 6.8, .1), (-1.85, 3.4, W - .5)), "Wood", tone=.06)
        if lod < 2:
            b.add(put(box((3.2, 6.6, .25), (1.6, 3.3, 0)), (-3.5, 0, W + .1), turn("y", -64)), "WoodPlanks", tone=GREY_WOOD * .8)
            b.add(box((3.4, 2.4, .3), (4.4, 4.6, W + .05)), "Wood", tone=GREY_WOOD * .7)
            b.add(box((2.8, 1.8, .35), (4.4, 4.6, W + .06)), "Glass", tone=rgb("3E4A50"))
        if lod == 0:
            b.add(tube([[-6, B - .2, -1.4], [-6, B + 3.6, -1.4]], .4, 8), "CorrodedMetal", tone=RUST)
            b.add(put(lathe([(.1, .7), (.9, .15), (.9, 0), (0, 0)][::-1], 8), (-6, B + 3.9, -1.4)), "CorrodedMetal", tone=RUST)
            for k, x in enumerate((6.4, 7.2, 8.0)):
                b.add(beam((x, .2, W + 1.9), (x - .3, 6.0, W + .25), .5, .16), "Wood", tone=GREY_WOOD * (.8 + .1 * k))
        b.add(box((2 * L + .4, 6, 2 * W + .4), (0, -2.9, 0)), "Concrete", tone=CAST * .8)
        return b.level([6, 0, 0][lod], .5, 14)
    return [[shed(k) for k in range(3)]], (140, 320, 700)


# ---------------------------------------------------------------- the finish

def printed(words, size, wide=1.0):
    """The same letters without thickness, as ink on a board."""
    v, f = text(words, size, .02, wide, 3, 1.06)
    n = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    f = f[n[:, 2] > .5 * np.linalg.norm(n, axis=1)]
    ids, f = np.unique(f, return_inverse=True)
    return v[ids] * [1, 1, 0], f.reshape(-1, 3)


def disc(r, n, x=0.0, y=0.0):
    a = np.linspace(0, 2 * np.pi, n + 1)[:-1]
    return fan(np.c_[x + r * np.cos(a), y + r * np.sin(a), 0 * a])


def emblem(kind):
    """A sponsor's mark, about two across, as shapes in ink (1) and in the board's own colour (0)."""
    poly = lambda *q: (np.c_[np.array(q, float), np.zeros(len(q))], ears(np.array(q, float)))
    spin = lambda m, a: put(m, (0, 0, 0), turn("z", a))
    if kind == "peak":
        return [(poly((-1.2, -.8), (-.3, .8), (.08, .2), (.36, .52), (1.2, -.8)), 1), (poly((-.62, .0), (-.3, .58), (.0, .1), (-.2, -.12), (-.34, .08), (-.5, -.1)), 0)]
    if kind == "deck":
        a = np.linspace(-np.pi / 2, np.pi / 2, 7)
        ring = [(.95 + .32 * np.cos(t), .32 * np.sin(t)) for t in a] + [(-.95 - .32 * np.cos(t), -.32 * np.sin(t)) for t in a]
        return [(spin(poly(*ring), 24), 1)] + [(spin(disc(.1, 8, x, 0), 24), 0) for x in (-.8, -.6, .6, .8)]
    if kind == "drop":
        a = np.radians(np.linspace(-215, 35, 13))
        return [(poly(*[(.68 * np.cos(t), -.3 + .68 * np.sin(t)) for t in a], (0, 1.05)), 1), (poly((-.42, -.3), (-.3, -.62), (-.05, -.74), (-.22, -.5), (-.28, -.24)), 0)]
    if kind == "gear":
        q = [((1.0 if k % 4 < 2 else .78) * np.cos(t), (1.0 if k % 4 < 2 else .78) * np.sin(t)) for k, t in enumerate(np.linspace(0, 2 * np.pi, 41)[:-1])]
        return [(fan(np.c_[np.array(q), np.zeros(40)]), 1), (disc(.5, 14), 0), (poly((-.3, .18), (-.22, -.24), (.16, -.24), (.24, .18)), 1)]
    if kind == "flake":
        arm = [((-.07, 0), (.07, 0), (.07, 1.0), (-.07, 1.0)), ((0, .5), (.34, .78), (.27, .87), (0, .66)), ((0, .5), (0, .66), (-.27, .87), (-.34, .78))]
        return [(spin(poly(*q), a), 1) for a in range(0, 360, 60) for q in arm]
    if kind == "bearing":
        return [(disc(1.0, 20), 1), (disc(.8, 20), 0)] + [(disc(.16, 8, .62 * np.cos(t), .62 * np.sin(t)), 1) for t in np.linspace(0, 2 * np.pi, 10)[:-1]] + [(disc(.4, 14), 1), (disc(.24, 12), 0)]
    if kind == "pine":
        half = [(.1, -.95), (.1, -.62), (.8, -.62), (.3, -.1), (.6, -.1), (.22, .38), (.42, .38)]
        return [(poly(*half, (0, 1.05), *[(-x, y) for x, y in half[::-1]]), 1)]
    return [(poly((x - .55, -.85), (x - .2, -.85), (x + .55, .85), (x + .2, .85)), 1) for x in (-.6, 0, .6)]


SPONSORS = [("KETTELPASS", "peak", "3C4B58", "E4DCC8"), ("HALDEN BOARDS", "deck", "D3CAB6", "2F3438"), ("NORTHFALL WAX", "drop", "3F5146", "E4DCC8"), ("OXBOW BEARINGS", "bearing", "34383C", "C2A66C"),
            ("THIRD GEAR TEA", "gear", "78423A", "E9E0CB"), ("FROSTLINE", "flake", "9FADB4", "2A3640"), ("PINEGAP RADIO", "pine", "C6BCA4", "3D5146"), ("SLOPELINE", "slash", "2E4350", "D9B777")]


@model
def KettleBoards():
    """Sixteen studs of the fence at the finish: a printed board in a frame of steel tube, stayed
    from behind. The print looks to -Z, and the foot of the board is on y = 0."""
    def boards(k, lod):
        name, sign, ground, ink = SPONSORS[k]
        b = Bag()
        L, y0, y1 = 7.9, .3, 3.74
        steel, tube_ = rgb("8D9396"), [6, 4, 3][lod]
        nx, ny = [(14, 4), (4, 2), (1, 1)][lod]
        # Cloth stretched in the frame, a little slack, splashed along its foot
        P = np.array([[[x, y, -.05 * np.sin((x / L + 1) * np.pi * 2) * np.sin((y - y0) / (y1 - y0) * np.pi)] for x in np.linspace(-L + .1, L - .1, nx + 1)] for y in np.linspace(y0, y1, ny + 1)])
        v, f = toward(grid(P), [0, 0, -1])
        dirt = smooth((1.25 - v[:, 1] + .7 * (noise(v, 1.7, k) - .5)) / 1.1)[:, None] if lod < 2 else np.zeros((len(v), 1)) + .08
        b.add((v, f), "SmoothPlastic", tone=(rgb(ground) * (1 - .3 * dirt) + rgb("6E675B") * .3 * dirt) * (.95 + .08 * noise(v, 3, k + 4))[:, None], angle=60)
        b.add((v + [0, 0, .09], f[:, ::-1]), "SmoothPlastic", tone=rgb("8F8B82"), angle=60)
        if lod < 2:
            word, m = printed(name, 2.1), emblem(sign)
            wide = np.ptp(word[0][:, 0])
            fit = min(10.6 / wide, 1.12)
            total = wide * fit + 3.2
            face = turn("y", 180)
            mid = (y0 + y1) / 2 + .08
            b.add(put((word[0] * [fit, min(fit, 1) ** .4, 1], word[1]), (total / 2 - 3.2 - wide * fit / 2, mid, -.09), face), "SmoothPlastic", tone=rgb(ink), angle=5)
            for q, (shape, inked) in enumerate(m):
                b.add(put((shape[0] * [1.12, 1.12, 1], shape[1]), (total / 2 - 1.2, mid, -.09 - .006 * q), face), "SmoothPlastic", tone=rgb(ink if inked else ground), angle=5)
        for y in (y0 - .06, y1 + .06) if lod < 2 else (y1 + .06,):
            b.add(tube([[-L, y, .02], [L, y, .02]], .09 if y < 1 else .12, tube_), "Metal", tone=steel)
        for x in (-L, 0, L):
            b.add(box((.17, 4.6, .17), (x, 1.62, .2)), "Metal", tone=steel * .95)
            if lod < 2:
                b.add(beam((x, 3.2, .3), (x, .1, 2.0), .12), "Metal", tone=steel * .85)
                b.add(box((.8, .5, .9), (x, .1, 2.0), bevel=.06 if lod == 0 else 0), "Concrete", tone=CAST * .9)
        return b.level([3, 0, 0][lod], .7, 10)
    return [[boards(k, lod) for lod in range(3)] for k in range(8)], (110, 320, 700)


@model
def KettleFinishArch():
    """The arch over the finish: two bows of glued larch, braced to each other, on stone feet."""
    X, Y = 42.5, 47.0
    def arch(lod):
        b = Bag()
        n = [28, 14, 8][lod]
        t = np.linspace(-1, 1, n + 1)
        line = np.c_[X * t * (1 - .06 * (1 - t * t)), Y * (1 - np.abs(t) ** 3.3), 0 * t]
        d = np.gradient(line, axis=0)
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        nrm = np.c_[-d[:, 1], d[:, 0], 0 * t]
        deep = 1.5 + 1.3 * np.abs(t) ** 1.5
        for z in (-3.0, 3.0):
            w = .6
            R = np.array([[line[k] + nrm[k] * s_ * deep[k] / 2 + [0, 0, z + q * w] for s_, q in ((-1, -1), (-1, 1), (1, 1), (1, -1), (-1, -1))] for k in range(n + 1)])
            v, f = toward_out(grid(R))
            along_ = np.repeat(np.arange(n + 1), 5)
            tone = rgb("8A6A4C") * (.86 + .22 * noise(np.c_[along_ * .4, v[:, 1] * 0, np.tile(np.arange(5), n + 1)], 1, 4))[:, None]
            b.add((v, f), "Wood", tone=tone, angle=30)
            if lod == 0:  # the glue lines
                for off in (-.25, .25):
                    for face in (-1, 1):
                        L_ = line + nrm * deep[:, None] * off + [0, 0, z + face * (w + .012)]
                        q = np.array([L_ - nrm * .035, L_ + nrm * .035])
                        b.add(toward(grid(q), [0, 0, face]), "Wood", tone=rgb("4F3A2A"))
        for k in range(1, n, 2 if lod == 0 else 2):
            b.add(beam(line[k] + [0, 0, -3], line[k] + [0, 0, 3], .55), "Wood", tone=rgb("7A5C42"))
            if lod == 0 and k + 2 <= n - 1:
                b.add(tube([line[k] + [0, 0, -2.6], line[k + 2] + [0, 0, 2.6]], .1, 4), "Metal", tone=rgb("5E6262"))
                b.add(tube([line[k] + [0, 0, 2.6], line[k + 2] + [0, 0, -2.6]], .1, 4), "Metal", tone=rgb("5E6262"))
        for s_ in (-1, 1):
            foot = Bag()
            foot.add(box((6.4, 12, 11.5), (0, -2.6, 0), bevel=.25 if lod == 0 else 0), "Rock", tone=rgb("6B665D"))
            if lod < 2:
                for yaw, w, dd in ((0, 3.2, 5.75), (180, 3.2, 5.75), (90, 5.75, 3.2), (270, 5.75, 3.2)):
                    R = turn("y", yaw)
                    masonry(foot, lambda x, y: np.ones_like(x, bool), -w, w, -4, 3.4, course=1.6, long=2.8, z=dd, proud=.25, joint=.1, seed=yaw + 3, colors=RAIL, place=lambda p, R=R: p @ R.T, plain=lod == 1)
                foot.add(box((7.2, .7, 12.4), (0, 3.7, 0), bevel=.12 if lod == 0 else 0), "Rock", tone=rgb("A8A08D"))
                for z in (-3, 3):
                    foot.add(box((3.4, 2.4, 1.7), (0, 4.6, z)), "Metal", tone=rgb("4B4F52"))
            b.take(foot, (s_ * X, 0, 0))
        # Frame of the board, and the lines it hangs from
        for y in (25.6, 34.6):
            b.add(box((50, .8, .9), (0, y, 3.4)), "Wood", tone=rgb("6B5039"))
        b.add(box((49.4, 8.4, .5), (0, 30.1, 3.4)), "Wood", tone=rgb("33424A"))
        b.add(put(text("FINISH", 5.0, .3, 1.12, 1 if lod < 2 else 0), (0, 31.0, 3.75)), "Wood", tone=rgb("E9E2D0"), angle=20)
        if lod < 2:
            b.add(put(text("UNTERKETTEL", 1.35, .2, 1.1), (0, 26.9, 3.75)), "Wood", tone=rgb("C9BFA8"), angle=20)
        for x in (-25, 25):
            b.add(box((.8, 9.6, .9), (x, 30.1, 3.4)), "Wood", tone=rgb("6B5039"))
            top = Y * (1 - np.abs(x / X) ** 3.3) - .8
            if lod < 2:
                b.add(tube([[x, 34.8, 3.2], [x, top, 3.0]], .14, 4), "Metal", tone=rgb("4B4F52"))
        return b.level([8, 0, 0][lod], .45, 12)
    return [[arch(k) for k in range(3)]], (240, 560, 1300)


@model
def KettleStand():
    """A timber grandstand, 60 wide, five rows, for the meadow at the finish. It looks to -Z from
    its front edge at z = 0, as Kit.stand does."""
    def stand(lod):
        b = Bag()
        W, rows = 30.0, 5
        for row in range(1, rows + 1):
            y, z = row * 2.1, row * 3.4
            n = 6 if lod == 0 else 1
            for k in range(n):
                a, c = -W + 2 * W * k / n + .03, -W + 2 * W * (k + 1) / n - .03
                v, f = box((c - a, .35, 3.3), ((a + c) / 2, y - .17, z))
                b.add((v, f), "WoodPlanks", tone=grain(v[:, [1, 0, 2]], .95, rgb("8A7862"), k + row))
                v, f = box((c - a, .3, 1.3), ((a + c) / 2, y + 1.5, z + .7), bevel=.05 if lod == 0 else 0)
                b.add((v, f), "Wood", tone=grain(v[:, [1, 0, 2]], 1, rgb("A08D72"), k * 3 + row))
            if lod < 2:
                b.add(box((2 * W, 1.5, .25), (0, y - 1.0, z - 1.65)), "Wood", tone=rgb("4F4234"))
                for x in np.arange(-W + 2, W, 5.6 if lod == 0 else 14):
                    b.add(box((.3, 1.4, 1.0), (x, y + .7, z + .7)), "Wood", tone=rgb("5A4030"))
        back, high = rows * 3.4 + 2.2, rows * 2.1
        # Frame: posts, braces, the open underside with its planking behind
        for x in np.linspace(-W, W, 6):
            for z, top in ((1.6, high + 13.2), (back, high + 9.4)):
                b.add(box((.85, top + 8, .85), (x, top / 2 - 4, z), bevel=.07 if lod == 0 else 0), "Wood", tone=LARCH)
            if lod < 2:
                b.add(beam((x, high + 9.6, 1.6), (x, high + 13.2, 5.4), .5), "Wood", tone=LARCH)
                b.add(beam((x, high + 7.0, back), (x, high + 10.0, back - 3), .5), "Wood", tone=LARCH)
            b.add(beam((x, high + 13.7, -1.6), (x, high + 9.6, back + 1.8), .6, .9), "Wood", tone=LARCH)
        n = 40 if lod == 0 else 1
        for k in range(n):
            x0, x1 = -W + 2 * W * k / n + .02, -W + 2 * W * (k + 1) / n - .02
            r = hashed(np.array([k, 3, 1]))
            b.add(toward(fan(np.array([[x0, -5, back + .1], [x1, -5, back + .1], [x1, high + 5.5 - .3 * r, back + .1], [x0, high + 5.5 - .3 * r, back + .1]])), [0, 0, 1]), "Wood", tone=rgb("6E5B48") * (.84 + .3 * r))
            b.add(toward(fan(np.array([[x0, high, back - .1], [x1, high, back - .1], [x1, high + 5.5, back - .1], [x0, high + 5.5, back - .1]])), [0, 0, -1]), "Wood", tone=rgb("6E5B48") * (.7 + .3 * r))
        for s_ in (-1, 1):  # boarded ends under the steps
            pts = [[s_ * W, -5, 1.7]] + [[s_ * W, q * 2.1, q * 3.4 + d] for q in range(1, rows + 1) for d in (-1.7, 1.7)] + [[s_ * W, high, back], [s_ * W, -5, back]]
            v = np.array(pts)
            poly = np.c_[v[:, 2], v[:, 1]]
            q, f = slab(poly if s_ < 0 else poly[::-1], -.08, .08)
            b.add(toward_out((np.c_[q[:, 2] + s_ * W, q[:, 1], q[:, 0]], f)), "Wood", tone=rgb("5F4F3F"), angle=20)
            for h in (2.2, 3.6):
                b.add(beam((s_ * W, h + 2.1, 3.4), (s_ * W, h + high, back - 1.5), .25), "Wood", tone=LARCH)
        # Roof: boards under slate-grey sheet, a fascia with scallops cut into it
        tilt = np.degrees(np.arctan2(4.1, back + 3.4))
        o = np.array([0, high + 12.3, back / 2])
        R = turn("x", tilt)
        b.add(put(box((2 * W + 5, .3, back + 5.2), (0, .1, 0)), o, R), "WoodPlanks", tone=rgb("6E5B48"))
        v, f = put(box((2 * W + 5.4, .3, back + 5.6), (0, .45, 0)), o, R)
        b.add((v, f), "Metal", tone=rgb("5C6063"))
        if lod == 0:
            for x in np.arange(-W - 2, W + 2.5, 3.1):
                b.add(put(box((.16, .3, back + 5.6), (x, .75, 0)), o, R), "Metal", tone=rgb("51555A"))
        b.add(put(box((2 * W + 5.4, 1.5, .3), (0, -.3, -(back + 5.6) / 2 - .1)), o, R), "Wood", tone=LARCH)
        return b.level([12, 0, 0][lod], .5, 12)
    return [[stand(k) for k in range(3)]], (170, 400, 900)


@model
def KettleShelter():
    """Where riders wait at the top: an open larch shelter on a stone footing, a bench along its
    back, skis' racks at its ends, a winter of snow on the roof. It is open toward -Z."""
    def shelter(lod):
        b = Bag()
        W, F, K = 8.5, -3.4, 5.2
        b.add(box((2 * W + 1.4, 6, K - F + 1.4), (0, -2.6, (K + F) / 2), bevel=.2 if lod == 0 else 0), "Rock", tone=rgb("77736A"))
        n = 14 if lod == 0 else 1
        for k in range(n):  # floor and back wall, board by board
            x0, x1 = -W + 2 * W * k / n + .03, -W + 2 * W * (k + 1) / n - .03
            t = .86 + .26 * hashed(np.array([k, 5, 2]))
            b.add(box((x1 - x0, .25, K - F), ((x0 + x1) / 2, .52, (K + F) / 2)), "WoodPlanks", tone=GREY_WOOD * t)
            b.add(box((x1 - x0, 9.6, .3), ((x0 + x1) / 2, 5.4, K)), "Wood", tone=rgb("6B4C39") * t)
        for s_ in (-1, 1):
            for z, h in ((F, 11.6), (K, 9.9)):
                b.add(box((.85, h, .85), (s_ * W, .5 + h / 2, z), bevel=.08 if lod == 0 else 0), "Wood", tone=LARCH)
            for k in range(5 if lod == 0 else 1):  # low side wall
                h = .84 if lod == 0 else 4.4
                b.add(box((.28, h, K - F), (s_ * W, .5 + (k + .5) * .9 if lod == 0 else 2.8, (K + F) / 2)), "Wood", tone=rgb("6B4C39") * (.86 + .24 * hashed(np.array([k, 9, s_ + 2]))))
            if lod < 2:
                b.add(beam((s_ * W, 8.6, F), (s_ * (W - 3), 11.6, F), .5), "Wood", tone=LARCH)
                b.add(beam((s_ * W, 5.0, F + .6), (s_ * W, 5.0, K), .4, .5), "Wood", tone=LARCH)
        if lod < 2:
            b.add(box((2 * W + 1.6, .9, .8), (0, 11.9, F)), "Wood", tone=LARCH)
            for x in np.linspace(-W, W, 5):
                b.add(beam((x, 13.2, F - 2.3), (x, 10.2, K + 1.4), .45, .7), "Wood", tone=LARCH)
        slope = np.degrees(np.arctan2(3.0, K - F + 3.7))
        o, R = np.array([0, 12.05, (K + F) / 2 - .45]), turn("x", slope)
        b.add(put(box((2 * W + 3, .35, K - F + 4.4)), o, R), "Wood", tone=rgb("5E5348"))
        b.add(put(box((2 * W + 3.3, .8, .3), (0, -.1, -(K - F + 4.4) / 2)), o, R), "Wood", tone=LARCH)
        if lod < 2:
            line = np.array([put((np.array([[0, .15, z]]), None), o, R)[0][0] for z in np.linspace(-(K - F + 4.6) / 2, (K - F + 4.4) / 2, 7)])
            snowcap(b, line, 2 * W + 3.6, 1.7, seed=4, right=(1, 0, 0), sides=8 if lod == 0 else 5, step=1.2 if lod == 0 else 3)
        else:
            b.add(put(box((2 * W + 3.4, 1.3, K - F + 4.4), (0, .7, 0)), o, R), "Snow", DRIFT, angle=70)
        bench(b, (0, .65, K - 1.7), lod, 0, 14)
        return b.level([8, 0, 0][lod], .5, 10)
    return [[shelter(k) for k in range(3)]], (120, 300, 700)


@model
def KettlePodium():
    """Three steps of larch before a boarded wall with the evening's winners still to be written up."""
    def podium(lod):
        b = Bag()
        for x, h, n in ((0, 3.4, "1"), (-5.1, 2.4, "2"), (5.1, 1.7, "3")):
            k = max(int(h / .85), 1) if lod == 0 else 1
            for q in range(k):
                v, f = box((4.9, h / k - .05, 4.4), (x, h * (q + .5) / k, 0), bevel=.05 if lod == 0 else 0)
                b.add((v, f), "Wood", tone=grain(v[:, [1, 0, 2]], 1, rgb("8A6A4C"), q + int(x) + 6))
            b.add(box((5.1, .25, 4.7), (x, h + .1, 0)), "WoodPlanks", tone=GREY_WOOD)
            if lod < 2:
                b.add(put(text(n, 1.2 if h < 2 else 1.6, .16), (x, h / 2, -2.28), turn("y", 180)), "Wood", tone=rgb("E9E2D0"), angle=20)
        for x in (-12, -4, 4, 12):
            b.add(box((.8, 19, .8), (x, 5.5, 5.2), bevel=.07 if lod == 0 else 0), "Wood", tone=LARCH)
        n = 12 if lod == 0 else 1
        for q in range(n):
            v, f = box((25, 11 / n - .05, .3), (0, 2.6 + 11 * (q + .5) / n, 4.7))
            b.add((v, f), "Wood", tone=grain(v[:, [1, 0, 2]], 1, rgb("5F6B70"), q))
        if lod < 2:
            b.add(put(text("KETTELPASS", 2.0, .2, 1.1), (0, 11.2, 4.46), turn("y", 180)), "Wood", tone=rgb("E9E2D0"), angle=20)
            b.add(put(text("UNTERKETTEL", 1.3, .2, 1.1), (0, 8.8, 4.46), turn("y", 180)), "Wood", tone=rgb("C9BFA8"), angle=20)
        for s_ in (-1, 1):  # a little roof keeps the rain off
            b.add(put(box((27.4, .3, 2.9), (0, 0, s_ * 1.2)), (0, 15.5, 5.0), turn("x", s_ * 24)), "Wood", tone=rgb("5E5348"))
        return b.level([6, 0, 0][lod], .5, 10)
    return [[podium(k) for k in range(3)]], (130, 300, 700)


if __name__ == "__main__":
    drawn = "--show" in sys.argv
    for name in [a for a in sys.argv[1:] if a[0] != "-"]:
        variants, reach, *more = MODELS[name]()
        print(name, [[(sum(len(p["f"]) for p in lev), len(lev)) for lev in v] for v in variants], reach, flush=True)
        if drawn:
            from show import show
            o = json.loads(os.environ.get("LOOK", "{}"))
            o = o.get(name, o)
            show([variants[k] for k in o.pop("variants", range(len(variants)))], f"{os.environ['OUT']}/{name}.png", **o)
        else:
            pack(name, variants, reach, by="sights.py", **(more[0] if more else {}))
