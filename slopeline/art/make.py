"""From finished shapes to what the game loads: levels of detail, shading baked into the
vertices, a cut for every joint, and one packed file per item."""
import base64, json, os, struct
import bpy, bmesh
import numpy as np
import zstandard
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from scipy.spatial import cKDTree
from scipy.spatial.transform import Rotation, Slerp
import human as h
import studio as st
import cloth as c

# Joints that get in-between frames, so a bent knee is a curve and not a hinge.
BENDS = ["UpperTorso", "Head"] + [s + b for s in ("Left", "Right") for b in ("UpperArm", "LowerArm", "UpperLeg", "LowerLeg")]
STEPS = 2  # one helper frame per joint, half way round
FRAMES = list(h.BONES) + [f"{h.JOINT[b]}.{k}" for b in BENDS for k in range(1, STEPS)]
# Limbs that spin about their own length. Beside them goes a frame that swings with the limb but
# does not spin, and the cloth goes over from one to the other along the limb.
SPINS = {s + a: s + b for s in ("Left", "Right") for a, b in (("UpperArm", "LowerArm"), ("UpperLeg", "LowerLeg"))}
FRAMES += [f"{h.JOINT[b]}.t" for b in SPINS]


def under(b):
    out = [b]
    for x in h.BONES:
        if h.PARENT.get(x) == b:
            out += under(x)
    return out


SUB = np.array([[1.0 if x in under(b) else 0.0 for x in h.BONES] for b in h.BONES])


def frame_turn(name):
    if "." not in name:
        return h.POSE_R[name], h.POSE_P[name], h.AT[h.JOINT[name]]
    joint, k = name.split(".")
    child = next(b for b in h.BONES if h.JOINT[b] == joint)
    if k == "t":
        return h.POSE_R[child], h.POSE_P[child], h.AT[joint]
    a, b = h.POSE_R[h.PARENT[child]], h.POSE_R[child]
    rel = Slerp([0, 1], Rotation.from_matrix(np.stack([np.eye(3), a.T @ b])))(int(k) / STEPS).as_matrix()
    return a @ rel, h.POSE_P[child], h.AT[joint]


TURN = {f: frame_turn(f) for f in FRAMES}


class Part:
    """One surface of an item: its own role (which dye colours it) and material.
    `w` is a weight per bone for every vertex, or the name of the one bone it is fixed to."""

    def __init__(self, v, f, w, role="main", mat="Fabric", tone=None, n=None, budget=None, far=0.25, **opts):
        self.v, self.f = np.asarray(v, float), np.asarray(f, int)
        if isinstance(w, str):
            k = np.zeros((len(self.v), len(h.BONES)))
            k[:, h.BONES.index(w)] = 1
            w = k
        self.w, self.role, self.mat = w, role, mat
        self.tone = np.ones((len(self.v), 3)) if tone is None else (np.repeat(np.asarray(tone, float)[:, None], 3, 1) if np.ndim(tone) == 1 else np.asarray(tone, float))
        self.n = normals(self.v, self.f) if n is None else n
        self.budget, self.far, self.opts = budget, far, opts
        self.levels = None


def normals(v, f, by_angle=True):
    a, b, c_ = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    fn = np.cross(b - a, c_ - a)
    n = np.zeros_like(v)
    for k in range(3):
        np.add.at(n, f[:, k], fn)
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)


def of(o):
    """Vertices and triangles of a Blender object."""
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    v = np.array([p.co[:] for p in bm.verts])
    f = np.array([[p.index for p in q.verts] for q in bm.faces])
    bm.free()
    return v, f


def fewer(v, f, count, keep_rim=True):
    """Fewer triangles, spending them where the surface bends."""
    if len(f) <= count:
        return v, f
    o = st.mesh("d", v, f)
    m = o.modifiers.new("d", "DECIMATE")
    m.ratio = count / len(f)
    m.use_collapse_triangulate = True
    c.apply(o)
    out = of(o)
    bpy.data.objects.remove(o)
    return out


def onto(v, f, q, *values):
    """Reads per-vertex values of (v, f) at the nearest surface points to q."""
    tree = BVHTree.FromPolygons(v.tolist(), f.tolist())
    idx, bary = np.empty(len(q), int), np.empty((len(q), 3))
    for k, p in enumerate(q):
        at, _, i, _ = tree.find_nearest(Vector(p))
        idx[k] = i
        a, b, d = v[f[i, 0]], v[f[i, 1]], v[f[i, 2]]
        T = np.array([b - a, d - a]).T
        s, *_ = np.linalg.lstsq(T, np.array(at) - a, rcond=None)
        w = np.clip([1 - s.sum(), s[0], s[1]], 0, 1)
        bary[k] = w / w.sum()
    return [np.einsum("ij,ijk->ik", bary, x[f[idx]]) for x in values]


def shade(v, n, solids, rays=28, reach=1.1, deep=0.42, lift=0.035, seed=3):
    """How open the sky is above each point: 1 in the open, `deep` in the bottom of a fold."""
    vs, fs, base = [], [], 0
    for a, b in solids:
        vs += a.tolist()
        fs += (np.asarray(b) + base).tolist()
        base += len(a)
    tree = BVHTree.FromPolygons(vs, fs)
    rng = np.random.default_rng(seed)
    d = rng.normal(size=(rays, 3))
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    out = np.empty(len(v))
    for k in range(len(v)):
        way = d + n[k] * 1.05
        way /= np.linalg.norm(way, axis=1, keepdims=True)
        at = Vector(v[k] + n[k] * lift)
        light = 0
        for w in way:
            hit = tree.ray_cast(at, Vector(w), reach)
            light += 1 if hit[3] is None else min(hit[3] / reach, 1) ** 0.8 * 0.85
        out[k] = light / rays
    return deep + (1 - deep) * np.clip(out * 1.08, 0, 1)


def rim(v, f, w, n, tone, thick=0.035, deep=0.1, where=None):
    """Turns every open edge under, so cloth has a thickness where you can see into it."""
    e = {}
    for t in f:
        for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
            e[(a, b)] = 1
    edge = [(a, b) for (a, b) in e if (b, a) not in e]
    if where is not None:
        edge = [(a, b) for a, b in edge if where(v[a]) and where(v[b])]
    ids = sorted({i for q in edge for i in q})
    if not ids:
        return v, f, w, n, tone
    m = len(v)
    pos = {i: k for k, i in enumerate(ids)}
    # Which way the cloth runs back from its edge
    back = np.zeros((len(ids), 3))
    for a, b in edge:
        d = v[b] - v[a]
        for i in (a, b):
            back[pos[i]] += np.cross(n[i], d)
    back /= np.maximum(np.linalg.norm(back, axis=1, keepdims=True), 1e-9)
    ni = n[ids]
    ends = np.array([(pos[a], pos[b]) for a, b in edge])
    for _ in range(5):  # neighbours agree, so a crease at the edge does not fold the hem out
        for row in (back, ni):
            add = row.copy()
            np.add.at(add, ends[:, 0], row[ends[:, 1]])
            np.add.at(add, ends[:, 1], row[ends[:, 0]])
            row[:] = add / np.maximum(np.linalg.norm(add, axis=1, keepdims=True), 1e-9)
    outer = v[ids]
    inner = outer - ni * thick
    up = inner + back * deep - ni * .02
    tree = BVHTree.FromPolygons(v.tolist(), np.asarray(f).tolist())
    for row, least in ((inner, .02), (up, .04)):  # and it stays behind the cloth where that curves in
        for i, p in enumerate(row):
            at, out, _, _ = tree.find_nearest(Vector(p))
            if at is not None and .1 > (Vector(p) - at).dot(out) > -least:
                row[i] = np.array(at - out * least)
    v2 = np.r_[v, outer, inner, inner, up]
    k = len(ids)
    n2 = np.r_[n, -back, -back, -ni, -ni]
    t2 = np.r_[tone, tone[ids] * 0.92, tone[ids] * 0.8, tone[ids] * 0.62, tone[ids] * 0.45]
    w2 = np.r_[w, w[ids], w[ids], w[ids], w[ids]]
    q = []
    for a, b in edge:
        a, b = pos[a] + m, pos[b] + m
        q += [(b, a, a + k), (b, a + k, b + k), (b + 2 * k, a + 2 * k, a + 3 * k), (b + 2 * k, a + 3 * k, b + 3 * k)]
    return v2, np.r_[f, np.array(q)], w2, n2, t2


def level(part, solids, count, hem=True, rays=28, ready=None):
    """A copy of `part` with about `count` triangles, shaded and hemmed."""
    v, f = ready or fewer(part.v, part.f, count)
    n, tone, w = onto(part.v, part.f, v, part.n, part.tone, part.w)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    if solids is not None:
        tone = tone * shade(v, n, solids, rays)[:, None]
    if hem:
        kw = hem if isinstance(hem, dict) else {}
        v, f, w, n, tone = rim(v, f, w, n, tone, **kw)
    return v, f, n, tone, w


def isocut(lev, s, snap=1e-5):
    """Cuts triangles where `s`, a number per vertex, passes zero. Points within `snap` of zero
    count as being on the line. Returns the level and whether each face is below zero."""
    v, f, n, tone, w = lev
    side = np.where(np.abs(s) <= snap, 0, np.sign(s)).astype(int)
    cross = (side[f] > 0).any(1) & (side[f] < 0).any(1)
    if not cross.any():
        return lev, side[f].sum(1) < 0
    new, made, faces = {}, [], []
    base = len(v)

    def mid(a, b):
        k = (min(a, b), max(a, b))
        if k not in new:
            new[k] = base + len(made)
            made.append((k[0], k[1], s[k[0]] / (s[k[0]] - s[k[1]])))
        return new[k]

    for t in f[cross]:
        up = side[t]
        if (up == 0).any():  # the line goes in at a corner
            k = int(np.argmax(up == 0))
            a, b, d = t[k], t[(k + 1) % 3], t[(k + 2) % 3]
            p = mid(b, d)
            faces += [(a, b, p), (a, p, d)]
            continue
        k = int(np.argmax(up)) if (up > 0).sum() == 1 else int(np.argmin(up))
        a, b, d = t[k], t[(k + 1) % 3], t[(k + 2) % 3]
        p, q = mid(a, b), mid(a, d)
        faces += [(a, p, q), (p, b, d), (p, d, q)]
    i, j, t = np.array([m[0] for m in made]), np.array([m[1] for m in made]), np.array([m[2] for m in made])[:, None]
    v, n, tone, w = (np.r_[x, x[i] * (1 - t) + x[j] * t] for x in (v, n, tone, w))
    n = n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    side = np.r_[side, np.zeros(len(made), int)]
    f = np.r_[f[~cross], np.array(faces, f.dtype)]
    return (v, f, n, tone, w), side[f].sum(1) < 0


def pick(lev, on):
    """Some faces of a level."""
    v, f, n, tone, w = lev
    ids, inv = np.unique(f[on].ravel(), return_inverse=True)
    return (v[ids], inv.reshape(-1, 3), n[ids], tone[ids], w[ids]) if on.any() else None


def join(levels):
    levels = [x for x in levels if x is not None]
    if not levels:
        return None
    base, out = 0, [[], [], [], [], []]
    for v, f, n, tone, w in levels:
        for k, x in enumerate((v, f + base, n, tone, w)):
            out[k].append(x)
        base += len(v)
    return tuple(np.concatenate(x) for x in out)


def blocks(part, fields):
    """Colour blocking. fields: (number at points, role, material), later ones on top. Returns
    one Part per role, cut along the lines where the numbers pass zero."""
    out = {}
    for k, lev in enumerate(part.levels):
        if lev is None:
            continue
        for fn, *_ in fields:
            for snap in (1e-5, .008, .012):  # a curved line needs a second look
                lev, _ = isocut(lev, fn(lev[0]), snap)
        mid = lev[0][lev[1]].mean(1)
        who = np.zeros(len(mid), int)
        for i, (fn, *_) in enumerate(fields):
            who[fn(mid) < 0] = i + 1
        looks = [(part.role, part.mat)] + [(r, m or part.mat) for _, r, m in fields]
        for i, look in enumerate(looks):
            got = pick(lev, who == i)
            if got:
                p = out.setdefault(look, [[], []])
                p[k].append(got)
    made = []
    for (role, mat), levs in out.items():
        q = Part(part.v[:3], [[0, 1, 2]], part.w[:3], role, mat, **part.opts)
        q.levels = [join(levs[0]), join(levs[1])]
        made.append(q)
    return made


def soften(w, v):
    """Weights per bone become weights per frame: wherever a limb shares a vertex with the limb it
    hangs from, the frame half way between them takes over, so a sharp bend keeps its volume; and
    the spin of an upper arm or a thigh comes in bit by bit on the way down.
    At most four frames a vertex, summing to 255."""
    out = np.zeros((len(w), len(FRAMES)))
    out[:, :len(h.BONES)] = w
    for b in BENDS:
        i, j = h.BONES.index(b), h.BONES.index(h.PARENT[b])
        m = np.minimum(out[:, i], out[:, j])
        out[:, FRAMES.index(f"{h.JOINT[b]}.1")] += 2 * m
        out[:, i] -= m
        out[:, j] -= m
    for b, end in SPINS.items():
        line = h.POSE_P[end] - h.POSE_P[b]
        t = np.clip(((v - h.POSE_P[b]) @ line / (line @ line) - .02) / .86, 0, 1)
        still = out[:, h.BONES.index(b)] * (1 - t * t * (3 - 2 * t))
        out[:, FRAMES.index(f"{h.JOINT[b]}.t")] += still
        out[:, h.BONES.index(b)] -= still
    order = np.argsort(-out, 1)[:, :4]
    top = np.take_along_axis(out, order, 1)
    top[top < .03] = 0
    top = np.round(top / top.sum(1, keepdims=True) * 255).astype(np.int64)
    top[:, 0] += 255 - top.sum(1)
    order[top == 0] = 0
    return order, top


def stroll(f):
    """Faces in an order where each shares an edge with one just drawn: it packs far smaller."""
    if len(f) < 3:
        return f
    by = {}
    for k, t in enumerate(f):
        for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
            by.setdefault((min(a, b), max(a, b)), []).append(k)
    seen, out = np.zeros(len(f), bool), []
    for s in range(len(f)):
        if seen[s]:
            continue
        stack = [s]
        seen[s] = True
        while stack:
            k = stack.pop()
            out.append(k)
            t = f[k]
            for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
                for q in by[(min(a, b), max(a, b))]:
                    if not seen[q]:
                        seen[q] = True
                        stack.append(q)
    return f[out]


def oct8(n):
    n = n / np.maximum(np.abs(n).sum(1, keepdims=True), 1e-9)
    x, y = n[:, 0].copy(), n[:, 1].copy()
    low = n[:, 2] < 0
    a, b = (1 - np.abs(y)) * np.where(x >= 0, 1, -1), (1 - np.abs(x)) * np.where(y >= 0, 1, -1)
    x, y = np.where(low, a, x), np.where(low, b, y)
    return np.round(np.c_[x, y] * 127).astype(np.int64) + 127


UNIT = 1024  # steps in a stud


def planes(q):
    """Whole numbers (n, k) as differences from the row before, zigzagged, low bytes then high."""
    d = np.diff(np.r_[np.zeros((1, q.shape[1]), np.int64), q], axis=0)
    z = np.where(d >= 0, d * 2, -d * 2 - 1)
    assert z.max() < 65536
    z = z.T
    return (z & 255).astype(np.uint8).tobytes() + (z >> 8).astype(np.uint8).tobytes()


def bytes_of(q):
    """The same for numbers that fit in a byte, wrapping round."""
    d = np.diff(np.r_[np.zeros((1, q.shape[1]), np.int64), q], axis=0)
    return (d & 255).astype(np.uint8).T.tobytes()


def pack(name, parts, folder, extra=None):
    """parts: Part with .levels = [level0, level1] as returned by level(). Writes one ModuleScript.

    A chunk is one mesh of one level: positions (3 low planes, 3 high), normals (2 planes), tone
    (1 or 3 planes), skin (a frame plane and a weight plane per influence), texture coordinates
    (2 low planes, 2 high; only where the chunk's record says how to scale them), then faces as steps
    back from the newest vertex (low plane, high plane). What sits on one limb is stored in that
    limb's own space without skin; cloth and skin stay in the pose they were cut in."""
    head, blob = [], bytearray()
    tris = [0, 0]

    def put(row, frame, v, f, n, tone, w, uv=None, grip=None):
        f = stroll(f)
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        order, seq = np.full(len(ids), -1), []  # first used, first stored: small steps pack better
        for i in inv:
            if order[i] < 0:
                order[i] = len(seq)
                seq.append(i)
        ids, f = ids[seq], order[inv]
        v, n, tone = v[ids], n[ids], tone[ids]
        if frame is not None:
            R, P, A = TURN[frame]
            v, n = (v - P) @ R + A, n @ R
        grey = np.allclose(tone, tone[:, :1], atol=1 / 90)
        t8 = np.clip(np.round(tone * 200), 0, 255).astype(np.int64)
        many = 0
        skin = b""
        if frame is None:
            which, much = soften(w[ids], v)
            many = int((much > 0).sum(1).max())
            skin = bytes_of(np.c_[which[:, :many], much[:, :many]])
        elif grip is not None:  # hair that hangs from the head: which links of its own chains move it
            which, much = grip[0][ids], grip[1][ids]
            many = int((much > 0).sum(1).max())
            skin = bytes_of(np.c_[which[:, :many], much[:, :many]])
        top = np.maximum.accumulate(f) + 1
        back = np.r_[0, top[:-1]] - f
        assert back.min() >= 0 and len(v) < 65536
        nonlocal blob
        step = 1 if uv is None else 2  # hair has no need of thousandths
        blob += planes(np.round(v * UNIT / step).astype(np.int64) * step) + bytes_of(oct8(n)) + bytes_of(t8[:, :1] if grey else t8) + skin
        more = []
        if uv is not None:
            uv = uv[ids]
            lo, unit = np.floor(uv.min(0) * 512), max(1, float(np.ptp(uv, 0).max()) * 512 / 30000)
            blob += planes(np.round((uv * 512 - lo) / unit).astype(np.int64))  # to a 512th of the map
            more = [round(float(lo[0]) / 512, 6), round(float(lo[1]) / 512, 6), round(unit / 512, 8)]
        blob += (back & 255).astype(np.uint8).tobytes() + (back >> 8).astype(np.uint8).tobytes()
        row.append([-1 if frame is None else FRAMES.index(frame), len(v), len(f) // 3, 1 if grey else 3, many, *more])

    for p in parts:
        rec = {"role": p.role, "mat": p.mat, **p.opts, "lod": []}
        w = next(lev[4] for lev in p.levels if lev is not None)
        fixed = "name" in p.opts or (w.max(1) / np.maximum(w.sum(1), 1e-9)).min() > .97
        for k, lev in enumerate(p.levels):
            row = []
            if lev is not None and len(lev[1]):
                v, f, n, tone, w = lev[:5]
                uv = lev[5] if len(lev) > 5 else None
                w = w / np.maximum(w.sum(1, keepdims=True), 1e-9)
                hard = w[f].mean(1).argmax(1)
                if fixed:
                    for b in np.unique(hard):
                        put(row, h.BONES[b], v, f[hard == b], n, tone, w, uv, getattr(p, "grip", None) if k == 0 else None)
                else:
                    put(row, None, v, f, n, tone, w)
                tris[k] += len(f)
            rec["lod"].append(row)
        head.append(rec)
    meta = json.dumps({"parts": head, **(extra or {})}, separators=(",", ":")).encode()
    raw = struct.pack("<I", len(meta)) + meta + bytes(blob)
    text = base64.b64encode(zstandard.ZstdCompressor(level=19).compress(raw)).decode()
    os.makedirs(folder, exist_ok=True)
    assert len(text) < 190000, f"{name}: {len(text)}"
    with open(f"{folder}/{name}.luau", "w") as out:
        out.write(f'-- Made by art/{os.environ.get("ART_FROM", "garments.py")}. Do not edit.\nreturn "{text}"\n')
    print(f"{name}: {tris[0]} / {tris[1]} triangles, {len(text) // 1024} KB", flush=True)
