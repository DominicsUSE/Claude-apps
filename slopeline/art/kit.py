"""Bench tools for the hard and half-hard things: shoes, helmets, glasses, pads, bags.

Most of it is modelled as distance fields, so edges can be rounded and holes cut exactly, then
turned into a surface whose shading comes from the field itself and not from the triangles."""
import sys, os
import numpy as np
import bpy
from scipy.interpolate import CubicSpline, PchipInterpolator
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
from scipy.spatial import cKDTree
from scipy.ndimage import map_coordinates, gaussian_filter
from skimage import measure
import human as h
import studio as st
import cloth as c
import make as mk
import garments as g

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../src/client/Stock")


def smax(a, b, k=0.02):
    return -c.smin(-a, -b, k)


def smin(a, b, k=0.02):
    return c.smin(a, b, k)


def grad(field, q, e=0.004):
    out = np.empty_like(q)
    for i in range(3):
        d = np.zeros(3)
        d[i] = e
        out[:, i] = (field(q + d) - field(q - d)) / (2 * e)
    return out


def surf(field, low, high, step=0.012, snap=2, keep=None):
    """The zero surface of a field: vertices, triangles, exact normals. keep(p, n) drops triangles."""
    low, high = np.asarray(low, float), np.asarray(high, float)
    axes = [np.arange(a, b + step, step) for a, b in zip(low, high)]
    grid = np.stack(np.meshgrid(*axes, indexing="ij"), -1).reshape(-1, 3)
    d = np.concatenate([field(grid[k:k + 150000]) for k in range(0, len(grid), 150000)])
    top = np.array([a[-1] for a in axes])
    edge = np.maximum(low - grid, grid - top).max(1) + step * 0.6
    d = np.maximum(d, edge).reshape([len(a) for a in axes])
    v, f, _, _ = measure.marching_cubes(d, 0, spacing=(step,) * 3)
    v = v + low
    a, b, e = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    if np.einsum("ij,ij->i", a - v.mean(0), np.cross(b - v.mean(0), e - v.mean(0))).sum() < 0:
        f = f[:, ::-1]
    for _ in range(snap):
        n = grad(field, v)
        m = np.maximum((n * n).sum(1), 0.05)
        v = v - n * np.clip(field(v) / m, -step, step)[:, None]
    n = grad(field, v)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    f = weld(v, f, step * 0.12)
    if keep is not None:
        on = keep(v[f].mean(1), n[f].mean(1))
        f = f[on]
    return prune(v, f, n)


def weld(v, f, size):
    """Drops slivers by merging vertices that nearly touch."""
    pairs = cKDTree(v).query_pairs(size, output_type="ndarray")
    if len(pairs):
        near = coo_matrix((np.ones(len(pairs)), (pairs[:, 0], pairs[:, 1])), shape=(len(v),) * 2)
        _, group = connected_components(near, directed=False)
        first = np.full(group.max() + 1, len(v))
        np.minimum.at(first, group, np.arange(len(v)))
        f = first[group][f]
    ok = (f[:, 0] != f[:, 1]) & (f[:, 1] != f[:, 2]) & (f[:, 0] != f[:, 2])
    return f[ok]


def prune(v, f, *more):
    ids, inv = np.unique(f, return_inverse=True)
    return (v[ids], inv.reshape(-1, 3), *(m[ids] for m in more))


def trim(mesh, s, slack=1e-5):
    """Cuts a mesh along the line where s (one value per vertex) is 0 and keeps the side below."""
    v, f, n = mesh
    s = np.where(np.abs(s) < slack, -slack, s)
    low = s[f] < 0
    count = low.sum(1)
    keep = [f[count == 3]]
    nv, nn, made = [], [], {}

    def at(a, b):
        key = (min(a, b), max(a, b))
        if key not in made:
            t = s[a] / (s[a] - s[b])
            made[key] = len(v) + len(nv)
            nv.append(v[a] + (v[b] - v[a]) * t)
            m = n[a] + (n[b] - n[a]) * t
            nn.append(m / max(np.linalg.norm(m), 1e-9))
        return made[key]
    more = []
    for t in f[(count == 1) | (count == 2)]:
        k = [s[i] < 0 for i in t]
        one = k.index(sum(k) == 1)
        a, b, d = t[one], t[(one + 1) % 3], t[(one + 2) % 3]
        p, q = at(a, b), at(a, d)
        more += [(a, p, q)] if sum(k) == 1 else [(p, b, d), (p, d, q)]
    if more:
        keep.append(np.array(more))
        v, n = np.r_[v, nv], np.r_[n, nn]
    return prune(v, weld(v, np.concatenate(keep), 0.0012), n)


def loft(rings, close=True, caps=(False, False)):
    """Joins rings of equal length. close: each ring is a loop."""
    n = len(rings[0])
    v = np.concatenate(rings)
    f = []
    for r in range(len(rings) - 1):
        for i in range(n if close else n - 1):
            a, b = r * n + i, r * n + (i + 1) % n
            f += [(a, b, b + n), (a, b + n, a + n)]
    v = list(v)
    for end, r in ((0, 0), (1, len(rings) - 1)):
        if caps[end]:
            v.append(rings[r].mean(0))
            k = len(v) - 1
            for i in range(n):
                a, b = r * n + i, r * n + (i + 1) % n
                f.append((k, b, a) if end == 0 else (k, a, b))
    v, f = np.array(v), np.array(f)
    return outward(v, f) if close else (v, f)


def outward(v, f):
    m = v.mean(0)
    if np.einsum("ij,ij->i", v[f[:, 0]] - m, np.cross(v[f[:, 1]] - m, v[f[:, 2]] - m)).sum() < 0:
        f = f[:, ::-1]
    return v, f


def curve(pts, n=20, close=False):
    """A smooth line through points, evenly spaced."""
    p = np.asarray(pts, float)
    if close:
        p = np.r_[p, p[:1]]
    t = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1) ** 0.5)]
    s = CubicSpline(t, p, bc_type="periodic" if close else "natural")
    q = s(np.linspace(0, t[-1], n * 12))
    d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(q, axis=0), axis=1))]
    e = np.linspace(0, d[-1], n + 1 if close else n)
    out = np.stack([np.interp(e, d, q[:, k]) for k in range(q.shape[1])], 1)
    return out[:-1] if close else out


def frame(line, up):
    """Tangent, side and up along a line. up: one direction, or one per point."""
    t = np.gradient(line, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    u = np.broadcast_to(np.asarray(up, float), line.shape).copy()
    u -= t * np.einsum("ij,ij->i", u, t)[:, None]
    u /= np.maximum(np.linalg.norm(u, axis=1, keepdims=True), 1e-9)
    return t, np.cross(u, t), u


def band(line, up, width, thick, profile=None, caps=(True, True)):
    """Sweeps a flat, rounded section along a line: webbing, laces, temples."""
    line = np.asarray(line, float)
    _, s, u = frame(line, up)
    w = np.broadcast_to(np.asarray(width, float), (len(line),))[:, None] / 2
    t = np.broadcast_to(np.asarray(thick, float), (len(line),))[:, None] / 2
    prof = profile or [(-1, -0.4), (-0.86, 1), (0.86, 1), (1, -0.4), (0.8, -1), (-0.8, -1)]
    rings = [line + s * w * a + u * t * b for a, b in prof]
    return loft([np.stack([r[i] for r in rings]) for i in range(len(line))], True, caps)


def ribbon(line, up, width, lift=0.0, arch=0.0):
    """One layer only, for thread and tape: nobody sees the underside."""
    line = np.asarray(line, float)
    _, s, u = frame(line, up)
    w = np.broadcast_to(np.asarray(width, float), (len(line),))[:, None] / 2
    rows = [line - s * w + u * lift, line + s * w + u * lift]
    if arch:
        rows.insert(1, line + u * (lift + arch))
    v = np.concatenate(rows)
    m, f = len(line), []
    for r in range(len(rows) - 1):
        for i in range(m - 1):
            a, b = r * m + i, (r + 1) * m + i
            f += [(a, b, b + 1), (a, b + 1, a + 1)]
    f = np.array(f)
    if np.einsum("ij,ij->i", mk.normals(v, f)[:m], u).sum() < 0:
        f = f[:, ::-1]
    return v, f


def tape(line, up, width, thick):
    """Webbing lying on something: a face and two edges, no underside. Drawn at its final count, never decimated."""
    v, f = band(line, up, width, thick, [(-1, -1), (-0.94, 1), (0.94, 1), (1, -1)], (False, False))
    under = np.isin(f % 4, (0, 3)).all(1)
    return v, f[~under]


def settle(field, pts, off=0.0, rounds=6):
    """Moves points onto a field's surface (raised by off). Returns them with the normals there."""
    p = np.array(pts, float)
    for _ in range(rounds):
        n = grad(field, p)
        p -= n * ((field(p) - off) / np.maximum((n * n).sum(1), 0.05))[:, None]
    n = grad(field, p)
    return p, n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)


def cat(*meshes):
    vs, fs, k = [], [], 0
    for v, f in meshes:
        vs.append(v)
        fs.append(np.asarray(f) + k)
        k += len(v)
    return np.concatenate(vs), np.concatenate(fs)


def flat(v, f, limit=35):
    """Splits vertices along hard edges. Returns vertices, triangles, normals."""
    fn = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    area = np.linalg.norm(fn, axis=1, keepdims=True)
    un = fn / np.maximum(area, 1e-12)
    at = [[] for _ in v]
    for i, t in enumerate(f):
        for a in t:
            at[a].append(i)
    cos = np.cos(np.radians(limit))
    nv, nn, nf = [], [], f.copy()
    for a, faces in enumerate(at):
        left = list(faces)
        while left:
            seed = [left.pop(0)]
            grew = True
            while grew:
                grew = False
                for i in list(left):
                    if any(un[i] @ un[j] > cos for j in seed):
                        seed.append(i)
                        left.remove(i)
                        grew = True
            nv.append(v[a])
            s = fn[seed].sum(0)
            nn.append(s / max(np.linalg.norm(s), 1e-12))
            for i in seed:
                nf[i][f[i] == a] = len(nv) - 1
    return np.array(nv), nf, np.array(nn)


def blobs(pts, normals, r, high, sides=6):
    """Small domed discs: eyelets, rivets, screw heads."""
    vs, fs = [], []
    for p, n in zip(pts, normals):
        x = np.cross(n, [0.3, 1, 0.2])
        x /= np.linalg.norm(x)
        y = np.cross(n, x)
        a = np.arange(sides) / sides * 2 * np.pi
        ring = p + r * (np.cos(a)[:, None] * x + np.sin(a)[:, None] * y)
        k = sum(len(v) for v in vs)
        vs.append(np.r_[ring, [p + n * high]])
        fs += [(k + i, k + (i + 1) % sides, k + sides) for i in range(sides)]
    return np.concatenate(vs), np.array(fs)


def place(v, bone, n=None):
    """From a bone hanging at rest (Body space) to the cutting pose."""
    p = (np.asarray(v, float) - h.AT[h.JOINT[bone]]) @ h.POSE_R[bone].T + h.POSE_P[bone]
    return p if n is None else (p, n @ h.POSE_R[bone].T)


FLIP = np.array([-1.0, 1, 1])


class Kit(list):
    """The parts of one item, with their triangle budgets."""

    def add(self, v, f, w, role="main", mat="Fabric", near=300, far=60, tone=None, n=None, hem=False, **opts):
        fixed = opts.pop("fixed", None)
        if fixed:
            opts["color"] = fixed
            role = "fixed"
        p = mk.Part(v, f, w, role, mat, tone, n, **opts)
        p.count = (near, far)
        p.hem = hem
        self.append(p)
        return p

    def pair(self, v, f, bone, *a, n=None, tone=None, rest=True, w=None, **kw):
        """Left side as modelled, right side mirrored. Joined into one part."""
        L, R = "Left" + bone, "Right" + bone
        v = np.asarray(v, float)
        n = mk.normals(v, f) if n is None else n
        a1, n1 = place(v, L, n) if rest else (v, n)
        a2, n2 = a1 * FLIP, n1 * FLIP
        k = len(v)
        if w is None:
            W = np.zeros((2 * k, len(h.BONES)))
            W[:k, h.BONES.index(L)] = 1
            W[k:, h.BONES.index(R)] = 1
        else:
            swap = [h.BONES.index(b.replace("Left", "@").replace("Right", "Left").replace("@", "Right")) for b in h.BONES]
            W = np.r_[w, w[:, swap]]
        tone = None if tone is None else np.r_[tone, tone]
        return self.add(np.r_[a1, a2], np.r_[f, np.asarray(f)[:, ::-1] + k], W, *a, n=np.r_[n1, n2], tone=tone, **kw)


def finish(kit, solids=(), rays=26, reach=0.35, deep=0.5):
    """Levels, shaded against the whole item and whatever `solids` it sits on."""
    every = [(p.v, p.f) for p in kit if p.opts.get("alpha") is None]
    out = []
    for p in kit:
        near, far = p.count
        p.levels = []
        for count, r in ((near, rays), (far, 12)):
            if not count:
                p.levels.append(None)
                continue
            v, f = p.v, p.f
            if len(f) > count:
                v, f = mk.fewer(v, f, count)
                v, f = prune(v, np.asarray(f))
                n, tone, w = mk.onto(p.v, p.f, v, p.n, p.tone, p.w)
                n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
            else:
                n, tone, w = p.n, p.tone, p.w
            tone = tone * mk.shade(v, n, [*every, *solids], r, reach, deep, 0.012)[:, None]
            if p.hem and count == near:
                v, f, w, n, tone = mk.rim(v, f, w, n, tone, **(p.hem if isinstance(p.hem, dict) else {}))
            p.levels.append((v, f, n, tone, w))
        out.append(p)
    return out


DYES = {"main": (52, 60, 72), "second": (222, 216, 202), "third": (236, 236, 230), "skin": (176, 124, 92), "hair": (40, 30, 26)}


def show(kit, path, shots, F=None, body=None, dyes=None, extra=(), w=460, h_=420, samples=18, level=0, only=None):
    """extra: finished parts of other items worn with this one, or (v, f, colour)."""
    st.clear()
    st.lights()
    dyes = {**DYES, **(dyes or {})}
    if F is not None:
        faces = F.f if body is None else [q for q in F.f if body(F.v[list(q)].mean(0), F.w[list(q)].mean(0))]
        b = st.mesh("b", F.v, faces)
        m = b.modifiers.new("s", "SUBSURF")
        m.levels = m.render_levels = 1
        st.paint(b, dyes["skin"], .55)
    for k, p in enumerate([*kit, *extra]):
        if isinstance(p, tuple):
            o = st.mesh(f"x{k}", p[0], p[1])
            st.paint(o, p[2], .9)
            continue
        if only and p.opts.get("when") not in (None, only):
            continue
        lev = p.levels[level]
        if lev is None:
            continue
        v, f, n, tone, _ = lev
        o = st.mesh(f"p{k}", v, f)
        o.data.normals_split_custom_set_from_vertices([tuple(map(float, x)) for x in n])
        rough, sheen = {"Fabric": (.93, .25), "Carpet": (.95, .4), "SmoothPlastic": (.35, 0), "Plastic": (.5, 0), "Leather": (.55, 0), "Rubber": (.75, 0), "Metal": (.32, 0), "Glass": (.05, 0)}.get(p.mat, (.8, 0))
        col = p.opts.get("color")
        col = tuple(int(col[i:i + 2], 16) for i in (0, 2, 4)) if col else dyes.get(p.role, (90, 90, 95))
        st.paint(o, col, rough, tone, sheen, 1.0 if p.mat == "Metal" else 0, 0.6 if p.mat in ("SmoothPlastic", "Glass") else 0)
        if p.opts.get("alpha"):
            m = o.data.materials[0]
            m.node_tree.nodes["Principled BSDF"].inputs["Alpha"].default_value = 1 - p.opts["alpha"]
    st.sheet(path, shots, w, h_, samples=samples, cols=3 if len(shots) > 4 else None)


def orbit(to, dist, angles, up=0.3, lens=85):
    return [((to[0] - np.sin(np.radians(a)) * dist, to[1] + (u if isinstance(u, (int, float)) else up), to[2] - np.cos(np.radians(a)) * dist), tuple(to), lens) for a, u in ((x if isinstance(x, tuple) else (x, up)) for x in angles)]


def tris(kit, level=0):
    return sum(len(p.levels[level][1]) for p in kit if p.levels[level] is not None)


class Flat:
    """Signed distance to a closed shape drawn on paper (two coordinates)."""

    def __init__(self, pts, smooth=True, step=0.004, room=0.5):
        p = curve(pts, 400, True) if smooth else np.asarray(pts, float)
        q = np.r_[p, p[:1]]
        d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(q, axis=0), axis=1))]
        e = np.arange(0, d[-1], 0.0015)
        line = np.stack([np.interp(e, d, q[:, k]) for k in (0, 1)], 1)
        self.line, self.low, self.step = p, p.min(0) - room, step
        size = np.ceil((p.max(0) + room - self.low) / step).astype(int) + 1
        g = np.stack(np.meshgrid(*[np.arange(s) for s in size], indexing="ij"), -1).reshape(-1, 2)
        far, _ = cKDTree(line).query(g * step + self.low)
        inside = measure.grid_points_in_poly(size, (p - self.low) / step).ravel()
        self.d = np.where(inside, -far, far).reshape(size)

    def __call__(self, a, b):
        q = (np.stack([a, b]) - self.low[:, None]) / self.step
        return map_coordinates(self.d, q, order=1, mode="nearest")


class Block:
    """Turns any inside-outside function into true signed distance, looked up from a grid."""

    def __init__(self, field, low, high, step=0.012):
        self.low, self.step = np.asarray(low, float), step
        size = np.ceil((np.asarray(high) - self.low) / step).astype(int) + 1
        g = np.stack(np.meshgrid(*[np.arange(s) for s in size], indexing="ij"), -1).reshape(-1, 3) * step + self.low
        raw = np.concatenate([field(g[k:k + 150000]) for k in range(0, len(g), 150000)])
        v, _, _ = surf(field, low, high, step * 0.8, snap=3)
        n = grad(field, v, 0.003)
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        far, i = cKDTree(v).query(g)
        plane = np.einsum("ij,ij->i", g - v[i], n[i])
        near = np.clip((far - 0.02) / 0.03, 0, 1)
        self.d = gaussian_filter((plane * (1 - near) + np.sign(raw) * far * near).reshape(size), 0.6)

    def __call__(self, q):
        t = (np.asarray(q, float) - self.low).T / self.step
        return map_coordinates(self.d, t, order=1, mode="nearest")
