"""Eight people.

Each face is its own sculpt on MakeHuman's base mesh: bones first (skull, jaw, cheek, brow), then
nose, lips and lids, then the marks a life leaves. All of them share the skull above the hat line,
the place of the eyes and the ring where the neck is cut, so any hair, hat or beard fits anybody.
"""
import os, sys
import numpy as np
import bpy
import human as h
import studio as st
import cloth as c
import make as mk
from scipy.sparse import csr_matrix
from scipy.spatial import cKDTree

EYE = np.array([0.148, 5.592, -0.556])  # the right eye; the left is its mirror
BASE = dict(male=0.7, muscle=0.55, weight=0.45, ideal=0.6, caucasian=0.4, african=0.3, asian=0.3)


def both(**kw):
    """eye_scale_incr=.5 becomes the l- and r- targets of its folder."""
    out = {}
    for k, w in kw.items():
        folder, name = k.split("__")
        for s in "lr":
            out[f"{folder}/{s}-{name.replace('_', '-')}"] = w
    return out


def one(**kw):
    return {f"{k.split('__')[0]}/{k.split('__')[1].replace('_', '-')}": w for k, w in kw.items()}


FACES = {
    # Easy-going street skater, early twenties, West African roots. Long jaw, broad nose, sleepy eyes.
    "Face1": dict(macro=dict(male=0.95, muscle=0.6, weight=0.35, ideal=.8, african=1.0), set={
        **one(head__head_oval=.35, head__head_rectangular=.35, chin__chin_width_incr=.15, chin__chin_bones_incr=.45, chin__chin_prominent_incr=.45, mouth__mouth_scale_horiz_incr=.35, nose__nose_width3_incr=.1, nose__nose_width1_incr=.2, head__head_fat_decr=.5, nose__nose_point_width_incr=.2, mouth__mouth_upperlip_volume_decr=.4, mouth__mouth_lowerlip_volume_decr=.3),
        **both(cheek__cheek_bones_incr=.55, cheek__cheek_volume_decr=.35, eyes__eye_eyefold_down=.25, ears__ear_scale_decr=.2)}),
    # Racer, early thirties, Scandinavian. High cheekbones, straight nose, level stare.
    "Face2": dict(macro=dict(male=0.12, muscle=0.6, weight=0.3, ideal=.9, caucasian=1.0), set={
        **one(head__head_diamond=.5, chin__chin_bones_incr=.45, nose__nose_greek_incr=.35, nose__nose_width2_decr=.45, nose__nose_width3_decr=.4, mouth__mouth_scale_horiz_incr=.15, mouth__mouth_upperlip_volume_decr=.35, mouth__mouth_lowerlip_volume_decr=.2, head__head_fat_decr=.3),
        **both(cheek__cheek_bones_incr=.85, cheek__cheek_volume_decr=.45, eyes__eye_corner2_up=.3, eyes__eye_scale_incr=.1, ears__ear_scale_decr=.4)}),
    # Mountain man in his forties. Broken nose, square jaw, laughs a lot.
    "Face3": dict(macro=dict(male=1.0, muscle=0.7, weight=0.62, ideal=.45, caucasian=1.0), age=.5, set={
        **one(head__head_square=.6, chin__chin_width_incr=.6, chin__chin_bones_incr=.5, nose__nose_hump_incr=.6, nose__nose_width1_incr=.5, nose__nose_volume_incr=.25, nose__nose_point_width_incr=.3, mouth__mouth_laugh_lines_in=.25, mouth__mouth_upperlip_volume_decr=.55, mouth__mouth_lowerlip_volume_decr=.2, mouth__mouth_scale_horiz_incr=.25, nose__nose_trans_out=.25),
        **both(eyes__eye_bag_incr=.35, eyes__eye_eyefold_down=.3, eyes__eye_scale_decr=.1, ears__ear_scale_incr=.3)}),
    # East Asian, mid twenties. Slim jaw, straight low brow, cool as anything.
    "Face4": dict(macro=dict(male=0.8, muscle=0.45, weight=0.3, ideal=.9, asian=1.0), set={
        **one(head__head_invertedtriangular=.35, chin__chin_triangle=.25, chin__chin_bones_incr=.3, nose__nose_width1_decr=.3, nose__nose_width3_decr=.4, nose__nose_scale_depth_incr=.35, nose__nose_greek_incr=.2, head__head_fat_decr=.5, mouth__mouth_scale_horiz_incr=.1, mouth__mouth_upperlip_volume_decr=.45, mouth__mouth_lowerlip_volume_decr=.25),
        **both(cheek__cheek_bones_incr=.5, cheek__cheek_volume_decr=.2, eyes__eye_scale_incr=.6, eyes__eye_corner2_up=.2, ears__ear_wing_incr=.2)}),
    # Late twenties, East African. Long oval face, almond eyes, high cheeks, full lips.
    "Face5": dict(macro=dict(male=0.05, muscle=0.5, weight=0.25, ideal=1.0, african=.75, caucasian=.25), set={
        **one(head__head_oval=.9, nose__nose_width2_decr=.5, nose__nose_width3_decr=.45, nose__nose_point_width_decr=.3, mouth__mouth_upperlip_volume_incr=.2, mouth__mouth_cupidsbow_incr=.5, mouth__mouth_scale_horiz_decr=.15, chin__chin_width_decr=.45, chin__chin_height_incr=.25, head__head_fat_decr=.6),
        **both(cheek__cheek_bones_incr=.8, cheek__cheek_volume_decr=.45, eyes__eye_corner2_up=.5, eyes__eye_scale_incr=.3, ears__ear_scale_decr=.5)}),
    # Around thirty, Mexican-Spanish. Aquiline nose, long chin, one raised eyebrow.
    "Face6": dict(macro=dict(male=0.97, muscle=0.6, weight=0.4, ideal=.7, caucasian=.55, asian=.25, african=.2), set={
        **one(head__head_rectangular=.4, head__head_diamond=.2, nose__nose_hump_incr=.5, nose__nose_point_down=.3, nose__nose_scale_depth_incr=.25, nose__nose_width2_decr=.25, chin__chin_cleft_incr=.5, chin__chin_height_incr=.2, chin__chin_prominent_incr=.25, mouth__mouth_scale_horiz_incr=.2, mouth__mouth_upperlip_volume_decr=.45),
        **both(cheek__cheek_volume_decr=.5, cheek__cheek_bones_incr=.45, eyes__eye_eyefold_down=.15)}),
    # Twenty, South Asian. Round cheeks, big eyes, small soft chin.
    "Face7": dict(macro=dict(male=0.05, muscle=0.35, weight=0.5, ideal=.9, caucasian=.6, asian=.25, african=.15), set={
        **one(head__head_round=.6, nose__nose_volume_incr=.1, nose__nose_point_up=.2, nose__nose_scale_vert_decr=.15, mouth__mouth_lowerlip_volume_incr=.15, mouth__mouth_scale_horiz_decr=.2, mouth__mouth_dimples_in=.15, chin__chin_height_decr=.35, chin__chin_width_decr=.2),
        **both(cheek__cheek_volume_incr=.3, eyes__eye_scale_incr=.75, ears__ear_scale_decr=.3)}),
    # Eighteen, Irish. Freckles, turned-up nose, open eyes, pointed chin.
    "Face8": dict(macro=dict(male=0.2, muscle=0.4, weight=0.4, ideal=.8, caucasian=1.0), set={
        **one(chin__chin_triangle=.75, head__head_triangular=0, head__head_invertedtriangular=.3, nose__nose_point_up=.75, nose__nose_curve_concave=.6, nose__nose_scale_vert_decr=.35, nose__nose_width3_incr=.1, mouth__mouth_scale_horiz_incr=.1, mouth__mouth_upperlip_volume_decr=.35, chin__chin_height_decr=.2),
        **both(cheek__cheek_volume_incr=.15, cheek__cheek_bones_incr=.3, eyes__eye_scale_incr=.55, ears__ear_wing_incr=.35)}),
}


# Lash weight, lash wing, brow (x from the nose, height above the eye at nose/peak/temple, thickness), skin colour
FINISH = {
    "Face1": dict(lash=0.0055, wing=0, fold=.7, brow=dict(x=(.060, .262), y=(.090, .114, .080), fat=.036, locks=9), tone=dict(lips=(.90, .75, .79), cheek=.5, stubble=.25)),
    "Face2": dict(lash=0.0085, wing=.009, fold=1, brow=dict(x=(.060, .262), y=(.096, .128, .100), fat=.028, locks=9), tone=dict(lips=(.92, .67, .69))),
    "Face3": dict(lash=0.004, wing=0, fold=.8, brow=dict(x=(.052, .274), y=(.082, .102, .066), fat=.044, locks=10, thick=1.3), tone=dict(lips=(.95, .76, .74), nose=1.4, cheek=1.3, stubble=.9),
                  lines=[(((.082, 5.405), (.150, 5.335), (.182, 5.245)), .010, .026), (((.085, 5.515), (.150, 5.488), (.215, 5.515)), .005, .018)],
                  mouth=dict(MouthEasy={"mouth-corner-puller": .5})),
    "Face4": dict(calm=True, lash=0.0055, wing=.002, fold=.12, brow=dict(x=(.060, .272), y=(.092, .106, .092), fat=.032, locks=9), tone=dict(lips=(.95, .74, .73), cheek=.6),
                  mouth=dict(MouthEasy={"mouth-corner-puller": .2})),
    "Face5": dict(lash=0.009, wing=.012, fold=1, brow=dict(x=(.060, .262), y=(.098, .134, .098), fat=.027, locks=9), tone=dict(lips=(1.12, .74, .76), cheek=.6),
                  mouth=dict(MouthEasy={"mouth-corner-puller": .3})),
    "Face6": dict(lash=0.005, wing=0, fold=.9, brow=dict(x=(.054, .272), y=(.084, .112, .074), odd=(0, .016, .008), fat=.039, locks=10, thick=1.1), tone=dict(lips=(.98, .76, .74), stubble=.7),
                  lines=[(((.080, 5.40), (.140, 5.34), (.168, 5.27)), .005, .024)], smirk=.5),
    "Face7": dict(lash=0.009, wing=.008, fold=1, brow=dict(x=(.056, .264), y=(.094, .124, .086), fat=.034, locks=9), tone=dict(lips=(1.02, .68, .70), cheek=1.1),
                  mouth=dict(MouthEasy={"mouth-corner-puller": .6})),
    "Face8": dict(budget=(2135, 850, 600), lash=0.0075, wing=.005, fold=.8, brow=dict(x=(.064, .258), y=(.100, .126, .096), fat=.028, locks=9), tone=dict(lips=(.92, .66, .66), cheek=1.5, nose=1.5), freckles=True,
                  mouth=dict(MouthEasy={"mouth-corner-puller": .55})),
}
for _k, _v in FINISH.items():
    FACES[_k].update(_v)


def step(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


# A slanted cut through the neck, a little below its middle: true for what the head keeps.
NECK_AT, NECK_UP = np.array([0, 4.93, 0.0]), np.array([0, 0.94, 0.0])


def NECK_CUT(p):
    p = np.atleast_2d(p)
    return (p[:, 1] - 4.95 - 0.42 * p[:, 2] > 0) & (np.abs(p[:, 0]) < 0.6)


_c = {}


def common():
    """The head everybody shares where they must be the same."""
    if "common" not in _c:
        _c["common"] = h.fit(h.sculpt(h.macro(**BASE)))
    return _c["common"]


def sculpt(name, extra=None, grow=True):
    """A face on the shared skull and neck, every vertex of the base mesh, in studs."""
    spec = FACES[name]
    k = dict(ideal=0.6)
    k.update(spec["macro"])
    t = h.macro(**k)
    if spec.get("age"):
        for a, b in list(t.items()):
            if "-young" in a and a.startswith("macrodetails/") and "universal" not in a:
                t[a] = b * (1 - spec["age"])
                t[a.replace("-young", "-old")] = b * spec["age"]
    t.update({a: b for a, b in spec["set"].items() if b})
    for a, b in (extra or {}).items():
        t[a] = t.get(a, 0) + b
    v0 = h.sculpt(h.macro(**BASE))
    v = h.sculpt(t)
    # Same height of head, eyes in the same place
    eyes = lambda q: (q[14598:14670].mean(0), q[14670:14742].mean(0))
    a, b = eyes(v0), eyes(v)
    v = v + (a[0] + a[1]) / 2 - (b[0] + b[1]) / 2
    q = common()
    # The bases line up now, so the difference of two fits is the face itself.
    g = _c.setdefault("g", np.linalg.norm(q[14598:14670].mean(0) - q[14670:14742].mean(0)) / np.linalg.norm(a[0] - a[1]))
    d = (v - v0) * np.array([-1, 1, -1]) * g
    y = h.above_hat(q)
    m = (1 - step(y, -0.13, 0.03)) * step(q[:, 1] - 4.95 - 0.42 * q[:, 2], 0.05, 0.26)
    out = q + d * m[:, None]
    for s, (i, j) in ((-1, (14598, 14670)), (1, (14670, 14742))):
        at = EYE * [s, 1, 1]
        off = at - out[i:j].mean(0)
        near = np.exp(-(np.linalg.norm(q - at, axis=1) / 0.17) ** 4)
        out += off * near[:, None]
    return out




def grow_eyes(out, by=1.28):
    """Game faces read from far away, so everybody's eyes are a quarter larger than life."""
    for s in (-1, 1):
        d = out - EYE * [s, 1, 1]
        r = np.linalg.norm(d * [1, 1.15, 0.8], axis=1)
        out = out + d * ((by - 1) * (1 - step(r, 0.075, 0.2)))[:, None] * [1, 1.1, 1]
    return out


def crease(q, out, spec):
    """The fold above each lid and the lines of a lived-in face: how deep, and how dark, at each vertex."""
    dark = np.zeros(len(q))
    for s in (-1, 1):
        d = out - EYE * [s, 1, 1]
        r = np.linalg.norm(d, axis=1)
        tall = np.degrees(np.arctan2(d[:, 1], -d[:, 2]))
        at = 47 - 60 * np.abs(d[:, 0]) - 120 * (d[:, 0] * s - .02).clip(0)
        here = np.exp(-((tall - at) / 7.5) ** 2) * (1 - step(np.abs(d[:, 0] - s * .008), .055, .105)) * (r < .17) * spec.get("fold", 1)
        plate = np.exp(-((tall - at + 15) / 8) ** 2) * (1 - step(np.abs(d[:, 0]), .05, .1)) * (r < .15)
        out = out + d / np.maximum(r, 1e-6)[:, None] * (.0035 * plate - .011 * here)[:, None]
        dark = np.maximum(dark, here * .8)
    for path, deep, wide in spec.get("lines", ()):
        path = np.array(path)
        u = np.linspace(0, 1, 40)
        a, b, c_ = path
        pts = ((1 - u) ** 2)[:, None] * a + (2 * u * (1 - u))[:, None] * (2 * b - (a + c_) / 2) + (u ** 2)[:, None] * c_
        m = np.abs(q[:, :2] * [1, 1] - [0, 0])
        m[:, 1] = q[:, 1]
        gap = np.linalg.norm(m[:, None] - pts[None], axis=2)
        k = gap.argmin(1)
        run = np.sin(np.pi * np.clip(u[k] * .86 + .07, 0, 1)) ** .7
        g = np.exp(-(gap.min(1) / wide) ** 2 * 2) * run * (q[:, 2] < -.35)
        out = out + np.array([0, 0, 1.0]) * (g * deep)[:, None]
        dark = np.maximum(dark, g * min(1, deep / .008))
    return out, dark


# ------------------------------------------------------------------ the net of the head

LIP_OUT = [362, 357, 356, 355, 5334, 5364, 5340, 375, 363, 368, 5339, 369, 361, 5338, 373, 371, 370, 5335, 5336, 5337]


class Net:
    """The part of the base mesh that is a head: its faces, who is next to whom, what is lip."""

    def __init__(self):
        q = common()
        W = h.bone_weights()[:13380]
        quads = [f for f in h.body_faces() if W[f][:, h.BONES.index("Head")].mean() > .05]
        side = q[:, 1] - 4.95 - 0.42 * q[:, 2]
        rows, cols, vals, n = [], [], [], 0
        self.ids, cutv, tris = {}, {}, []

        def keep(i):
            if i not in self.ids:
                self.ids[i] = len(self.ids)
                rows.append(self.ids[i]), cols.append(i), vals.append(1.0)
            return self.ids[i]

        def cross(a, b):
            k = (min(a, b), max(a, b))
            if k not in cutv:
                cutv[k] = self.ids[("cut", k)] = len(self.ids)
                t = side[k[0]] / (side[k[0]] - side[k[1]])
                rows.extend([cutv[k]] * 2), cols.extend(k), vals.extend([1 - t, t])
            return cutv[k]

        for f in quads:
            if (side[f] <= 0).all() or abs(q[f][:, 0]).max() > .6:
                continue
            poly = []
            for a, b in zip(f, f[1:] + f[:1]):
                if side[a] > 0:
                    poly.append(keep(a))
                if (side[a] > 0) != (side[b] > 0):
                    poly.append(cross(a, b))
            for k in range(1, len(poly) - 1):
                tris.append((poly[0], poly[k], poly[k + 1]))
        self.n = len(self.ids)
        self.map = csr_matrix((vals, (rows, cols)), shape=(self.n, 13380))
        self.f = np.array(tris)
        self.q = self.map @ q[:13380]
        self.w = np.zeros((self.n, len(h.BONES)))
        self.w[:] = self.map @ W
        self.ring = np.zeros(self.n, bool)
        self.ring[list(cutv.values())] = True
        e = np.unique(np.sort(np.r_[self.f[:, [0, 1]], self.f[:, [1, 2]], self.f[:, [2, 0]]], 1), axis=0)
        self.e = e
        a = csr_matrix((np.ones(len(e)), (e[:, 0], e[:, 1])), shape=(self.n, self.n))
        self.adj = (a + a.T).tocsr()
        self.near = self.adj.multiply(1 / np.maximum(np.asarray(self.adj.sum(1)), 1)).tocsr()
        # Everything inside the ring drawn around the mouth
        tree = cKDTree(self.q)
        right = [self.ids[i] for i in LIP_OUT]
        fence = set(right) | set(tree.query(self.q[right] * [-1, 1, 1])[1].tolist())
        lips, todo = set(), [self.ids[474], self.ids[494]]
        while todo:
            i = todo.pop()
            if i in lips or i in fence:
                continue
            lips.add(i)
            todo += self.adj.indices[self.adj.indptr[i]:self.adj.indptr[i + 1]].tolist()
        self.lips = np.zeros(self.n, bool)
        self.lips[list(lips)] = True
        self.hop = np.zeros(self.n, int)
        ring = self.lips & (self.adj @ np.isin(np.arange(self.n), list(fence)).astype(float) > 0)
        left, k = self.lips.copy(), 1
        while ring.any():
            self.hop[ring] = k
            left &= ~ring
            ring, k = left & (self.adj @ ring.astype(float) > 0), k + 1
        # Mouth patch: how far a mouth shape may move each vertex (0 on its border)
        x, y, z = self.q.T
        d = np.hypot(x / .3, (y - 5.2) / np.where(y > 5.2, .19, .25))
        d = np.where((z > -.3) & ~self.lips, 9, d)
        self.free = 1 - step(d, .45, .97)
        self.free[self.lips] = 1
        self.patch = ((d < 1) | self.lips)[self.f].any(1)
        # The mouth is a stiff piece that turns with the head: the skin it meets must not follow the
        # neck, or a slit opens under the jaw. From its edge down the neck takes over again
        edge = self.q[np.unique(self.f[self.patch])]
        k = 1 - step(np.sqrt(((self.q[:, None] - edge[None]) ** 2).sum(2)).min(1), .01, .14)
        H = h.BONES.index("Head")
        self.w = self.w / self.w.sum(1, keepdims=True)
        self.w = self.w * (1 - k)[:, None]
        self.w[:, H] += k

    def simple(self, v):
        """The same head with quiet ears and nostrils, to be seen from far away."""
        x, y, z = np.abs(self.q[:, 0]), self.q[:, 1], self.q[:, 2]
        ear = step(x, .30, .335) * step(y, 5.24, 5.32) * step(z, -.42, -.34) * (1 - step(z, .02, .10))
        nose = bump(self.q, (0, 5.375, -.70), (.10, .035, .10))
        k = np.maximum(ear, nose)[:, None]
        return v * (1 - k) + self.soft(v, 7) * k

    def marks(self, faces):
        """The corners a face is known by, the same on both sides: they stay in the far level."""
        used = np.zeros(self.n, bool)
        used[self.f[faces].ravel()] = True
        skin = used & (self.hop == 0) & (self.q[:, 2] < .1)
        lip, line = used & (self.hop > 0) & (self.hop < 3), used & (self.hop > 2) & (self.hop < 9)
        out = np.zeros(self.n, bool)

        def mark(on, *points):
            for p in points:
                for s in ((1, -1) if p[0] else (1,)):
                    d = np.linalg.norm(self.q - np.array(p) * [s, 1, 1], axis=1) + 9 * ~on
                    out[d.argmin()] = True

        mark(skin, (0, 5.415, -.80), (.062, 5.395, -.70), (0, 5.36, -.72), (0, 5.50, -.74), (0, 5.60, -.68), (.035, 5.60, -.64),  # nose
             (.075, 5.585, -.58), (.225, 5.597, -.54), (.148, 5.630, -.63), (.148, 5.556, -.62), (.150, 5.70, -.66),  # eye
             (0, 5.135, -.70), (.09, 5.14, -.65), (.26, 5.25, -.38), (.25, 5.47, -.52), (.13, 5.32, -.66),  # chin, jaw, cheek
             (.37, 5.62, -.16), (.36, 5.42, -.22), (.33, 5.52, -.30))  # ear
        ring = np.flatnonzero(used & (self.hop == 1))
        p = self.q[ring]
        top, end = p[:, 1].max(), np.abs(p[:, 0]).max()
        mark(used & (self.hop == 1), (end, p[np.abs(p[:, 0]).argmax(), 1], -.62), (.028, top, -.72), (0, top - .008, -.72), (0, p[:, 1].min(), -.71), (.06, p[:, 1].min() + .012, -.69))
        mark(line, (0, 5.235, -.72), (.055, 5.235, -.70))
        return out

    def soft(self, a, times):
        for _ in range(times):
            a = a * .4 + (self.near @ a) * .6
        return a


def net():
    if "net" not in _c:
        _c["net"] = Net()
    return _c["net"]


def visible(v, f, solids, rays=48, only=None):
    """Faces that somebody outside could see, and their neighbours."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    vs, fs, base = [], [], 0
    for a, b in [(v, f)] + solids:
        vs += a.tolist()
        fs += (b + base).tolist()
        base += len(a)
    tree = BVHTree.FromPolygons(vs, fs)
    rng = np.random.default_rng(1)
    d = rng.normal(size=(rays, 3))
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    a, b, c_ = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    n = np.cross(b - a, c_ - a)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    mid = (a + b + c_) / 3
    see = np.zeros(len(f), bool)
    for k in range(len(f)) if only is None else np.flatnonzero(only):
        at = Vector(mid[k] + n[k] * .0015)
        for w in d:
            w = w if w @ n[k] > 0 else -w
            if tree.ray_cast(at, Vector(w), 4)[3] is None:
                see[k] = True
                break
    on = np.zeros(len(v), bool)
    on[f[see].ravel()] = True
    return on[f].any(1), on


def thin(v, f, count, lock, weight, tone):
    """Fewer triangles by walking vertices onto a neighbour. Those that stay keep their exact
    place, normal and colour; locked ones always stay."""
    import heapq
    nv = len(v)
    f = [list(map(int, t)) for t in f]
    a, b, c_ = v[[t[0] for t in f]], v[[t[1] for t in f]], v[[t[2] for t in f]]
    n = np.cross(b - a, c_ - a)
    area = np.linalg.norm(n, axis=1)
    n = n / np.maximum(area, 1e-12)[:, None]
    Q = np.zeros((nv, 4, 4))
    plane = np.c_[n, -(n * a).sum(1)]
    K = plane[:, :, None] * plane[:, None, :] * area[:, None, None]
    of = [set() for _ in range(nv)]
    for k, t in enumerate(f):
        for i in t:
            Q[i] += K[k]
            of[i].add(k)
    count_e = {}
    for k, t in enumerate(f):
        for i, j in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
            count_e.setdefault((min(i, j), max(i, j)), []).append(k)
    rim = set()
    for (i, j), ks in count_e.items():
        if len(ks) == 1:
            rim |= {i, j}
            d = v[j] - v[i]
            m = np.cross(d, n[ks[0]])
            m /= max(np.linalg.norm(m), 1e-12)
            p = np.r_[m, -m @ v[i]]
            for q in (i, j):
                Q[q] += np.outer(p, p) * (d @ d) * 8
    alive = [True] * len(f)
    left = len(f)
    stamp = [0] * nv
    ring = lambda i: {j for k in of[i] for j in f[k]} - {i}

    def cost(i, j):
        p = np.r_[v[j], 1]
        d = v[j] - v[i]
        l2 = d @ d
        return (p @ Q[i] @ p + 2e-3 * l2 * l2 + .012 * l2 * np.abs(tone[i] - tone[j]).sum() ** 2) * weight[i]

    heap = []

    def push(i):
        if lock[i]:
            return
        for j in ring(i):
            if i in rim and (j not in rim):
                continue
            heapq.heappush(heap, (cost(i, j), i, j, stamp[i], stamp[j]))

    for i in range(nv):
        push(i)
    gone = [False] * nv
    while left > count and heap:
        _, i, j, si, sj = heapq.heappop(heap)
        if gone[i] or gone[j] or stamp[i] != si or stamp[j] != sj:
            continue
        ri, rj = ring(i), ring(j)
        both_ = [k for k in of[i] if j in f[k]]
        if len(ri & rj) != len(both_):
            continue
        ok = True
        for k in of[i]:
            if k in both_:
                continue
            t = f[k]
            p = [v[x] for x in t]
            q = [v[j] if x == i else v[x] for x in t]
            n0, n1 = np.cross(p[1] - p[0], p[2] - p[0]), np.cross(q[1] - q[0], q[2] - q[0])
            l0, l1 = np.linalg.norm(n0), np.linalg.norm(n1)
            if l1 < 1e-9 or n0 @ n1 < .35 * l0 * l1:
                ok = False
                break
            longest = max(((q[x] - q[x - 1]) ** 2).sum() for x in range(3))
            if l1 < .07 * longest and l1 / longest < .7 * l0 / max(((p[x] - p[x - 1]) ** 2).sum() for x in range(3)):
                ok = False
                break
        if not ok:
            continue
        for k in both_:
            alive[k] = False
            left -= 1
            for x in f[k]:
                if x != i:
                    of[x].discard(k)
        for k in of[i]:
            if alive[k]:
                f[k][f[k].index(i)] = j
                of[j].add(k)
        of[i] = set()
        gone[i] = True
        Q[j] += Q[i]
        for x in {j} | ring(j):
            stamp[x] += 1
        for x in {j} | ring(j):
            push(x)
    out = np.array([t for t, a_ in zip(f, alive) if a_])
    ids, inv = np.unique(out.ravel(), return_inverse=True)
    return ids, inv.reshape(-1, 3)


# ------------------------------------------------------------------ eyes, lids, lashes, brows

BALL = 0.086  # the eyeball
IRIS_WIDE = 0.56  # half its angle
SIDES = ((-1, "Left"), (1, "Right"))


def dome(r, a, seg, rings, at=0.0, start=0.0, turn=0.0):
    """A cap of a ball looking along -Z: rings from the angle `start` to `a`. Returns v, f, k in 0..1."""
    v, f, k = [], [], []
    if start == 0:
        v.append((0, 0, -r)), k.append(0)
    for i in range(1 if start == 0 else 0, rings + 1):
        t = start + (a - start) * i / rings
        for j in range(seg):
            u = 2 * np.pi * (j + .5) / seg + turn
            v.append((r * np.sin(t) * np.cos(u), r * np.sin(t) * np.sin(u), -r * np.cos(t)))
            k.append(i / rings)
    first = 1 if start == 0 else 0
    if start == 0:
        f += [(0, 1 + (j + 1) % seg, 1 + j) for j in range(seg)]
    for i in range(rings - (1 if start == 0 else 0)):
        a0, b0 = first + i * seg, first + (i + 1) * seg
        for j in range(seg):
            j1 = (j + 1) % seg
            f += [(a0 + j, a0 + j1, b0 + j1), (a0 + j, b0 + j1, b0 + j)]
    return np.array(v), np.array(f), np.array(k)


def outward(v, f, c_):
    n = v - c_
    n = n / np.linalg.norm(n, axis=1, keepdims=True)
    g = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    bad = (g * n[f].mean(1)).sum(1) < 0
    f = f.copy()
    f[bad] = f[bad][:, ::-1]
    return f, n


def lay(level0, level1, role, mat="SmoothPlastic", **opts):
    """A part whose levels are given outright: each (v, f, n, tone) or (v, f, n, tone, uv)."""
    p = mk.Part(level0[0], level0[1], "Head", role=role, mat=mat, **opts)
    done = []
    for lev in (level0, level1):
        if lev is None:
            done.append(None)
            continue
        v, f, n, tone, *uv = lev
        tone = np.asarray(tone, float)
        if tone.ndim == 1:
            tone = np.repeat(tone[:, None], 3, 1)
        w = np.zeros((len(v), len(h.BONES)))
        w[:, h.BONES.index("Head")] = 1
        done.append((v, f, n, tone, w, *uv))
    p.levels = done
    return p


def join(chunks):
    v, f, n, t, base = [], [], [], [], 0
    for a, b, c_, d in chunks:
        d = np.asarray(d, float)
        d = np.repeat(d[:, None], 3, 1) if d.ndim == 1 else d
        v.append(a), f.append(np.asarray(b) + base), n.append(c_), t.append(d)
        base += len(a)
    return tuple(np.concatenate(x) for x in (v, f, n, t))


def slit(tree, s, steps=17):
    """The open part of an eye as seen from the front: (x, low y, high y) around the eyeball's middle."""
    from mathutils import Vector
    c_ = EYE * [s, 1, 1]
    out = []
    for x in np.linspace(-.098, .098, 57):
        open_ = []
        for y in np.linspace(-.075, .075, 121):
            r2 = BALL ** 2 - x * x - y * y
            if r2 <= 0:
                continue
            z = -np.sqrt(r2)
            hit = tree.ray_cast(Vector(c_ + [x, y, -1]), Vector((0, 0, 1)), 1 + z)
            if hit[3] is None:
                open_.append(y)
        if open_:
            out.append((x, min(open_), max(open_)))
    out = np.array(out)
    x = np.linspace(out[0, 0], out[-1, 0], steps)
    fit = lambda k: np.polyval(np.polyfit(out[:, 0], out[:, k], 5), x)
    return np.c_[x, fit(1), fit(2)]


def eyes(tree, spec):
    """White, iris, pupil and glint, the lids that blink with their lash line, both levels."""
    from mathutils import Vector
    ball, iris, pupil, glint, lids, bits = [], [], [], [], [], []
    far, wings, shut = [[], []], [], []
    for s, side in SIDES:
        c_ = EYE * [s, 1, 1]
        gap = slit(tree, s)
        # The shadow of the upper lid lies on the ball; the iris fills the hole in its middle
        v, f, k = dome(BALL, 1.22, 18, 3, start=IRIS_WIDE)
        f, n = outward(v, f, 0)
        top = np.interp(v[:, 0], gap[:, 0], gap[:, 2])
        dark = .62 + .38 * step(top - v[:, 1], -.004, .034)
        dark *= 1 - .25 * step(np.abs(v[:, 0]), .045, .08)
        tone = dark[:, None] * np.array([1, .985, .975]) ** (1 + 5 * step(np.abs(v[:, 0]), .04, .08))[:, None]
        ball.append((v + c_, f, n, tone))
        look = np.zeros(3)
        R = BALL
        v, f, k = dome(R, IRIS_WIDE, 18, 3)
        f, n = outward(v, f, 0)
        shade_ = np.interp(k, [0, .34, .67, 1], [1.15, 1.2, 1.05, .32])
        shade_ = shade_ * (1 - .45 * step(v[:, 1], -.012, .03)) * (1 + .15 * step(-v[:, 1], 0, .035) * (k < .85))
        iris.append((v + c_ + look, f, n, shade_))
        v, f, k = dome(R + .0015, .27, 12, 1)
        f, n = outward(v, f, 0)
        pupil.append((v + c_ + look, f, n, np.ones(len(v))))
        g = []
        for a, u, r in ((.30, 2.25, .105), (.33, -.75, .05)):
            v, f, k = dome(R + .0026, r, 7, 1)
            ca, sa = np.cos(a), np.sin(a)
            d = np.array([sa * np.cos(u), sa * np.sin(u), -ca])
            z = -d
            x = np.cross([0, 1, 0], z)
            x /= np.linalg.norm(x)
            y = np.cross(z, x)
            v = v @ np.array([x, y, z])
            f, n = outward(v, f, 0)
            g.append((v + c_ + look, f, n, np.ones(len(v))))
        glint += g
        # Far away an eye is a light spot with a dark one in it
        v, f, k = dome(BALL, 1.0, 8, 2)
        f, n = outward(v, f, 0)
        far[0].append((v + c_, f, n, np.full(len(v), .85)))
        v, f, k = dome(R + .001, .52, 8, 1)
        f, n = outward(v, f, 0)
        far[1].append((v + c_, f, n, np.full(len(v), .5)))

        # Lid: a shell that waits behind the crease and swings down over the ball
        rs = BALL + .0045
        x = np.linspace(gap[0, 0] - .004, gap[-1, 0] + .004, 13)
        up = np.interp(x, gap[:, 0], gap[:, 2]) + .001
        rho = np.sqrt(np.maximum(rs ** 2 - x ** 2, 1e-5))
        a0 = np.arcsin(np.clip(up / rho, -.95, .95))
        v, f = [], []
        m = 5
        for i in range(m + 1):
            a = a0 + 1.42 * i / m
            v += np.c_[x, rho * np.sin(a), -rho * np.cos(a)].tolist()
        for i in range(m):
            for j in range(len(x) - 1):
                a, b = i * len(x) + j, (i + 1) * len(x) + j
                f += [(a, b, b + 1), (a, b + 1, a + 1)]
        v, f = np.array(v), np.array(f)
        f, n = outward(v, f, 0)
        pivot = [round(float(t), 4) for t in c_]
        # How far it turns until its edge meets the lower lid
        low = np.interp(0, gap[:, 0], gap[:, 1])
        shut.append(float(a0[6] - np.arcsin(low / rs)) - .07)
        lids.append(lay((v + c_, f, n, np.full((len(v), 3), [.93, .86, .85])), None, "skin", name="Lid" + side, pivot=pivot))
        # Lash line: from the ball over the rim onto the lid, thickest towards the outer corner, ending in a small wing
        out_ = x * s  # grows towards the temple
        t = (out_ - out_.min()) / (out_.max() - out_.min())
        fat = spec["lash"] * (.30 + .75 * np.sin(np.pi * np.clip(t * .80 + .06, 0, 1)))
        lift = spec["lash"] * (.45 + 1.1 * t ** 2) * step(t, 0, .15) * (.4 + .6 * step(1 - t, 0, .12))

        def lid(up_, off):
            p, n = np.empty((len(x), 3)), np.empty((len(x), 3))
            for i in range(len(x)):
                hit = tree.ray_cast(Vector(c_ + [x[i], up[i] + up_[i], -1]), Vector((0, 0, 1)), 2)
                m_ = np.array(hit[1]) if hit[0] is not None else np.array([0, 0, -1.0])
                n[i] = m_ if m_[2] < 0 else -m_
                p[i] = np.array(hit[0]) - c_ if hit[0] is not None else [x[i], up[i] + up_[i], -rs]
            return p + n * np.reshape(off, (-1, 1)), n

        dirs = np.c_[x / rs, np.sin(a0) * rho / rs, -np.cos(a0) * rho / rs]
        edge = dirs * (rs - .002) - [0, .002, 0]
        rim_, n1 = lid(np.full(len(x), .0025), .0035)
        rim_[:, 1] -= .002
        tip, n2 = lid(.003 + fat * .45, .003 + lift)
        tip += np.c_[0 * x, lift * .35, 0 * x]
        base, n3 = lid(.003 + fat, .0006)
        v = np.r_[edge, rim_, tip, base]
        k = len(x)
        f = []
        for j in range(k - 1):
            for a, b in ((0, k), (k, 2 * k), (2 * k, 3 * k)):
                f += [(a + j, b + j, b + j + 1), (a + j, b + j + 1, a + j + 1)]
        f = np.array(f)
        f, _ = outward(v, f, 0)
        n = np.r_[dirs - [0, .6, 0], n1 - [0, .4, 0], n2, n3 + [0, .5, 0]]
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        near_ = (v + c_, f, n, np.ones(len(v)))
        # The little wing at the outer corner stays where it is when the lid comes down
        if spec["wing"]:
            o_ = np.argsort(t)[-4:]
            w_ = spec["wing"] * np.array([0, .2, .6, 1.15])
            a_, b_ = base[o_] + n3[o_] * .001, tip[o_] + [0, 0, -.001]
            b_ = b_ + np.c_[s * w_ * 1.1, w_, .3 * w_]
            a_ = a_ - np.c_[0 * w_, [.001, .002, .003, .004], 0 * w_]
            v3 = np.r_[a_, b_]
            f3 = np.array([q for j in range(3) for q in ((j, j + 4, j + 5), (j, j + 5, j + 1))])
            f3, n_ = outward(v3, f3, 0)
            wings.append((v3 + c_, f3, n_, np.ones(8)))
        # A lighter line for far away
        pick = [0, 4, 8, 12]
        v2 = np.r_[edge[pick] - [0, 0, .010], tip[pick] + [0, .004, -.004]]
        f2 = np.array([q for j in range(3) for q in ((j, j + 4, j + 5), (j, j + 5, j + 1))])
        f2, n2 = outward(v2, f2, 0)
        lids.append(lay(near_, (v2 + c_, f2, n2, np.ones(8)), "lash", name="Lid" + side, pivot=pivot, color="1A1210"))
    J = join
    for p in lids:
        p.opts["shut"] = -round(sum(shut) / 2, 3)
    if wings:
        lids.append(lay(J(wings), None, "lash", color="1A1210"))
    return [
        lay(J(ball), J(far[0]), "eye", color="EFE9E1"),
        lay(J(iris), J(far[1]), "iris"),
        lay(J(pupil), None, "pupil", color="0B0809"),
        lay(J(glint), None, "glint", color="FFFFFF"),
        *lids,
    ]


def brows(tree, far, spec):
    """Seven to nine overlapping locks a side, standing up near the nose and lying down towards the temple."""
    from mathutils import Vector
    b = spec["brow"]
    out = []
    for s, side in SIDES:
        k = 1 if s > 0 else 0
        rise = np.array(b["y"]) + np.array(b.get("odd", [0, 0, 0])) * k
        mid = lambda t: np.array([np.interp(t, [0, 1], b["x"]), np.polyval(np.polyfit([0, b.get("peak", .62), 1], rise, 2), t)])
        wide = lambda t: np.interp(t, [0, .12, .6, 1], [b["fat"] * .8, b["fat"], b["fat"] * .8, b["fat"] * .22])

        def skin(x, y, up):
            at = Vector((s * x, EYE[1] + y, -2))
            p, n, _, _ = tree.ray_cast(at, Vector((0, 0, 1)), 3)
            if p is None:
                p, n, _, _ = tree.find_nearest(Vector((s * x, EYE[1] + y, -.5)))
            n = np.array(n)
            n = n if n[2] < 0 else -n
            return np.array(p) + n * up, n

        chunks = []
        m = b.get("locks", 8)
        rng = np.random.default_rng(int(b["fat"] * 1e5) + k)
        for j in range(m):
            t0 = (j - .25) / m * .9
            t1 = min(t0 + 2.9 / m, 1.04)
            root, tip = mid(max(t0, 0)), mid(t1)
            fan = np.interp(j / (m - 1), [0, .3, 1], [1, .45, -.1])
            low = root + [t0 * .0 + min(t0, 0) * .05, -wide(max(t0, 0)) * .55 + rng.normal() * .001]
            high = tip + [0, wide(t1) * fan * .22 + rng.normal() * .0009]
            low = low + [-.004 * (j == 0), 0]
            bend = (low + high) / 2 + [-.005 * fan, wide(t0 + .1) * .22]
            v, n, tone, f = [], [], [], []
            w0 = wide((t0 + t1) / 2) * .74
            for i, u in enumerate((0, .3, .68, 1)):
                c0 = (1 - u) ** 2 * low + 2 * u * (1 - u) * bend + u * u * high
                d = 2 * (1 - u) * (bend - low) + 2 * u * (high - bend)
                d /= np.linalg.norm(d)
                across = np.array([-d[1], d[0]])
                half = w0 * (.5, 1, .75, .06)[i] * .5
                lift = (.002, .0095, .008, .002)[i] * b.get("thick", 1)
                for e, up in ((-1, -.002), (0, lift + .0007 * (j % 3)), (1, -.002)):
                    p = c0 + across * half * e
                    p, nn = skin(p[0], p[1], up)
                    a3 = np.array([across[0] * s, across[1], 0]) * e * .8
                    v.append(p), n.append((nn + a3) / np.linalg.norm(nn + a3))
                    tone.append((.62, .80, .88, .95)[i] * (1 if e == 0 else .84))
            for i in range(3):
                for e in range(2):
                    a = i * 3 + e
                    f += [(a, a + 3, a + 4), (a, a + 4, a + 1)]
            v, n, f = np.array(v), np.array(n), np.array(f)
            g = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
            bad = (g * n[f].mean(1)).sum(1) < 0
            f[bad] = f[bad][:, ::-1]
            chunks.append((v, f, n, np.array(tone)))
        # Far: one flat stroke
        v, n = [], []
        for t in (0, .33, .66, 1):
            for e in (-1, 1):
                p = mid(t) + [0, e * wide(t) * .55]
                p, nn = skin(p[0], p[1], 0)
                hit = far.ray_cast(Vector((p[0], p[1], -2)), Vector((0, 0, 1)), 3)[0]
                if hit is not None:  # the far skin has its own, flatter planes
                    p[2] = min(p[2], hit[2])
                v.append(p - [0, 0, .010]), n.append(nn)
        f = np.array([t_ for j in (0, 2, 4) for t_ in ((j, j + 2, j + 3), (j, j + 3, j + 1))])
        v, n = np.array(v), np.array(n)
        g = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
        bad = (g * n[f].mean(1)).sum(1) < 0
        f[bad] = f[bad][:, ::-1]
        p, _ = skin(*mid(.4), 0)
        out.append(lay(join(chunks), (v, f, n, np.full(8, .8)), "hair", "Fabric", name="Brow" + side, pivot=[round(float(t), 4) for t in p]))
    return out


# ------------------------------------------------------------------ skin

EXPR = "expression/units/caucasian/"


def mouths(spec):
    """Three shapes one mouth can take, as targets."""
    e = {
        "MouthEasy": {"mouth-corner-puller": .42, "mouth-retraction": .1},
        "MouthSet": {"mouth-compression": .3, "mouth-retraction": .12, "mouth-depression": .06},
        "MouthOpen": {"mouth-open": .27, "mouth-corner-puller": .5, "mouth-upward-retraction": .35, "mouth-retraction": .25},
    }
    for k, more in spec.get("mouth", {}).items():
        e[k].update(more)
    return {k: {EXPR + a: b for a, b in t.items()} for k, t in e.items()}


def bump(q, at, r):
    """Soft spot of size r around a place and its mirror."""
    at = np.array(at, float)
    d = np.minimum(np.linalg.norm((q - at) / r, axis=1), np.linalg.norm((q - at * [-1, 1, 1]) / r, axis=1))
    return np.exp(-d ** 2 * 1.4)


def complexion(spec):
    """Colour of the skin over the head, as a multiplier that suits light and dark skin alike."""
    N = net()
    q = N.q
    t = np.ones((N.n, 3))
    c_ = spec.get("tone", {})

    def put(m, tint):
        t[:] = t * (1 + np.asarray(m, float)[:, None] * (np.array(tint) - 1))

    # Cheeks, nose and ears carry the blood, the brow and the jaw do not
    put(bump(q, (.21, 5.40, -.58), (.12, .085, .16)) * c_.get("cheek", 1), (1.03, .85, .84))
    put(bump(q, (0, 5.43, -.78), (.07, .06, .1)) * c_.get("nose", 1) * .75, (1.03, .84, .82))
    put(step(np.abs(q[:, 0]), .37, .43) * c_.get("ear", 1), (1.03, .82, .79))
    put(bump(q, (.148, 5.60, -.6), (.105, .055, .12)) * c_.get("lid", .6), (.90, .80, .81))
    put(bump(q, (.15, 5.50, -.62), (.09, .028, .12)) * c_.get("under", .6), (.90, .84, .87))
    put(step(q[:, 1], 5.66, 5.9) * .6, (1.03, 1.03, 1.01))
    put((1 - step(q[:, 1], 4.95, 5.12)) * .5, (.95, .92, .91))
    if c_.get("stubble"):
        zone = (1 - step(np.hypot(q[:, 0] / .4, (q[:, 1] - 5.16) / .20), .62, 1.05)) * (q[:, 2] < -.1)
        zone = zone * (1 - .8 * bump(q, (.17, 5.37, -.62), (.09, .07, .2)))
        put(zone * c_["stubble"], (.80, .82, .86))
    t[N.lips] = np.array(c_.get("lips", (.98, .74, .74)))
    return t


def clear_ball(v):
    """Skin may not touch the eyeball: room for the lid shell above, a wet edge below."""
    v = v.copy()
    for s, _ in SIDES:
        c_ = EYE * [s, 1, 1]
        d = v - c_
        r = np.linalg.norm(d, axis=1)
        need = BALL + .0015 + .005 * step(d[:, 1], -.01, .014)
        # Squeezed, not flattened: what was in front of its neighbour stays in front
        k = np.clip((r - need + .016) / .032, 0, 1)
        hit = (r < need + .016) & (d[:, 2] < 0) & (r > BALL * .5)
        v[hit] = c_ + (d / np.maximum(r, 1e-6)[:, None] * (need + .016 * k)[:, None])[hit]
    return v


def skins(name, folds=False):
    """The skin of a face at rest and with each of its mouths."""
    spec = FACES[name]
    N = net()
    q = N.q
    rest, fold = crease(q, N.map @ sculpt(name)[:13380], spec)
    rest = clear_ball(rest)
    k = (bump(q, (.105, 5.235, -.66), (.045, .04, .08)) * (N.hop < 3))[:, None]
    rest = rest * (1 - k) + N.soft(rest, 3) * k
    if spec.get("calm"):  # one clean fold instead of the crumple beside the nose
        k = bump(q, (.092, 5.640, -.62), (.045, .035, .08))[:, None]
        rest = clear_ball(rest * (1 - k) + N.soft(rest, 6) * k)
    shapes = {}
    for k, t in mouths(spec).items():
        d = N.map @ (h.sculpt(t)[:13380] - h.base()[0][:13380]) * np.array([-1, 1, -1]) * _c["g"]
        # Skin follows the lips as one sheet, without crumpling at the corners
        d = np.where(N.hop[:, None] > 0, d, N.soft(d, 6) * step(N.free, 0, .2)[:, None] + d * (1 - step(N.free, 0, .2)[:, None]))
        d *= 1 + spec.get("smirk", 0) * np.tanh(q[:, :1] / .06) * (k == "MouthEasy")
        shapes[k] = rest + d * N.free[:, None]
        shapes[k][:, 2] += step(N.hop, 7, 11) * .05  # the hollow of the mouth stays inside
    return (rest, shapes, fold) if folds else (rest, shapes)


def head(name):
    """All parts of one person."""
    from mathutils.bvhtree import BVHTree
    spec = FACES[name]
    N = net()
    q = N.q
    rest, shapes, fold = skins(name, True)
    balls = []
    for s, _ in SIDES:
        v, f, _ = dome(BALL, 3.1, 12, 10)
        balls.append((v + EYE * [s, 1, 1], f))
    tone = complexion(spec) * (1 - np.outer(fold, (.20, .30, .30)))
    w = N.w / N.w.sum(1, keepdims=True)
    n_rest = mk.normals(rest, N.f)

    def lit(v, n, solid, on=slice(None)):
        a = np.ones(N.n)
        a[on] = mk.shade(v[on], n[on], [(solid, N.f)] + balls, rays=36, reach=.8, deep=.3, lift=.012)
        return N.soft(a, 1)

    ao = lit(rest, n_rest, shapes["MouthEasy"])
    # What each vertex is worth when triangles run out
    worth = .35 + step(-q[:, 2], .1, .45) * (1 - step(h.above_hat(q), -.02, .1))
    worth += 5 * bump(q, (.148, 5.59, -.6), (.13, .075, .2)) + 3.5 * bump(q, (0, 5.41, -.7), (.10, .10, .2)) + 4 * bump(q, (0, 5.21, -.7), (.16, .08, .2))
    worth += .7 * (np.abs(q[:, 0]) > .37)
    worth[h.above_hat(q) > .02] *= .45
    worth += 1.6 * bump(q, (0, 5.09, -.68), (.13, .06, .15))
    worth[N.hop > 8] *= .12
    worth += 9 * bump(q, (.105, 5.235, -.66), (.035, .03, .06)) * (N.hop < 8)
    inside, outside = np.zeros(N.n, bool), np.zeros(N.n, bool)
    inside[N.f[N.patch].ravel()] = True
    outside[N.f[~N.patch].ravel()] = True
    border = inside & outside
    seen, _ = visible(rest, N.f, balls)

    def cut(v, n, t, faces, many, lock, weight):
        ids, f = thin(v, faces, many, lock, weight, t)
        return v[ids], f, n[ids], t[ids], w[ids]

    budget = spec.get("budget", (2270, 850, 600))
    skin = mk.Part(rest, N.f, w, role="skin", mat="SmoothPlastic")
    parts = [skin]
    first = cut(rest, n_rest, tone * ao[:, None], N.f[seen & ~N.patch], budget[0], N.ring | border, worth)
    for k, v in shapes.items():
        n = mk.normals(v, N.f)
        mix = step(N.free, 0, .25)
        a = lit(v, n, v, N.free > 0) * mix + ao * (1 - mix)
        n = n * mix[:, None] + n_rest * (1 - mix[:, None])
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        t = tone * a[:, None]
        see, _ = visible(v, N.f, balls, only=N.patch)
        deep = step(N.hop, 6, 9.5)[:, None]  # behind the lips it is dark
        t = t * (1 - deep) + np.array([.42, .15, .14]) * a[:, None] * deep
        part = mk.Part(v, N.f, w, role="skin", mat="SmoothPlastic", name=k)
        part.levels = [cut(v, n, t, N.f[see & N.patch], budget[1], border, worth), None]
        parts.append(part)
        if k == "MouthEasy":
            all_ = (see & N.patch) | (seen & ~N.patch)
            u = N.simple(v)
            # The outline of the lips takes the colour of the skin, or it would run across the big triangles
            bare = N.adj @ (N.hop == 0).astype(float)
            t = np.where(((N.hop == 1) & (bare > 0))[:, None], (N.adj @ (t * (N.hop == 0)[:, None])) / np.maximum(bare, 1)[:, None], t)
            skin.levels = [first, cut(u, mk.normals(u, N.f), t, N.f[all_], budget[2], N.ring | N.marks(all_), worth ** .7)]
    # Everything that lies on the skin lies on the skin the game will show
    a, b = first, parts[1].levels[0]
    tree = BVHTree.FromPolygons(np.r_[a[0], b[0]].tolist(), np.r_[a[1], b[1] + len(a[0])].tolist())
    far_tree = BVHTree.FromPolygons(skin.levels[1][0].tolist(), skin.levels[1][1].tolist())
    parts += eyes(tree, spec) + brows(tree, far_tree, spec) + [teeth(name)]
    if spec.get("freckles"):
        parts.append(freckles(tree))
    return parts


def freckles(tree):
    """Real spots, each a little different, thickest over the nose and thinning out on the cheeks."""
    from mathutils import Vector
    rng = np.random.default_rng(12)
    chunks, spots = [], []
    while len(spots) < 46:
        x, y = rng.normal() * .15, 5.47 + rng.normal() * .035
        y -= .25 * max(abs(x) - .1, 0) * .4
        if abs(x) > .31 or not 5.405 < y < 5.53 or np.hypot(abs(x) - .148, (y - 5.592) * 1.3) < .085:
            continue
        if spots and min(np.hypot(x - a, y - b) for a, b in spots) < .021:
            continue
        spots.append((x, y))
        p, n, _, _ = tree.ray_cast(Vector((x, y, -2)), Vector((0, 0, 1)), 3)
        n = np.array(n) * (1 if n[2] < 0 else -1)
        a = np.cross([0, 1, 0], n)
        a /= np.linalg.norm(a)
        b = np.cross(n, a)
        r = rng.uniform(.0034, .0066) * (1 - .4 * abs(x) / .3)
        u = np.arange(5) * 2 * np.pi / 5 + rng.uniform(0, 6)
        k = r * rng.uniform(.75, 1.2, 5)
        v = np.array(p) + n * .0016 + np.outer(k * np.cos(u) * 1.15, a) + np.outer(k * np.sin(u), b)
        f = np.array([(0, 1, 2), (0, 2, 3), (0, 3, 4)])
        if np.cross(v[1] - v[0], v[2] - v[0]) @ n < 0:
            f = f[:, ::-1]
        chunks.append((v, f, np.tile(n, (5, 1)), np.tile(np.array([.86, .66, .56]) * rng.uniform(.92, 1.08), (5, 1))))
    return lay(join(chunks), None, "skin", name="Freckles")


def teeth(name):
    """The upper row, seen only when the mouth opens."""
    _, faces, group, *_ = h.base()
    p = sculpt(name, grow=False)
    fs = [f for f, k in zip(faces, group) if k == "helper-upper-teeth"]
    ids = sorted({i for f in fs for i in f})
    at = {i: k for k, i in enumerate(ids)}
    v = p[ids] * [1, 1, 1] + [0, -.016, .004]
    f = np.array([(at[q[0]], at[q[a]], at[q[a + 1]]) for q in fs for a in (1, 2)])
    n = mk.normals(v, f)
    f = f[n[f].mean(1)[:, 2] < .25]
    ids, inv = np.unique(f.ravel(), return_inverse=True)
    v, n, f = v[ids], n[ids], inv.reshape(-1, 3)
    tone = .72 + .52 * (1 - step(np.abs(v[:, 0]), .05, .13))
    return lay((v, f, n, tone), None, "teeth", name="MouthOpen", color="F1EBE0")


# ---- looking at it

SKINS = {"Face1": "5C3A28", "Face2": "E8BFA3", "Face3": "D8A37F", "Face4": "E3B894", "Face5": "7A4E36", "Face6": "C08A62", "Face7": "A87150", "Face8": "F0CDB6"}
HAIRS = {"Face1": "17110F", "Face2": "C9A56B", "Face3": "5B4636", "Face4": "14110F", "Face5": "1B1310", "Face6": "2A1B14", "Face7": "1E1411", "Face8": "A34A22"}
IRIS = {"Face1": "6B4327", "Face2": "6E93AE", "Face3": "6B7F72", "Face4": "5A3A24", "Face5": "6E4222", "Face6": "6A4524", "Face7": "63391F", "Face8": "5E8A5A"}
STOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../src/client/Stock")


def rgb(x):
    return tuple(int(x[i:i + 2], 16) for i in (0, 2, 4))


def stand(parts, dyes, x=0.0, level=0, mouth="MouthEasy", skip=(), shut=0.0):
    for p in parts:
        name = p.opts.get("name", "")
        if (name.startswith("Mouth") and name != mouth) or p.role in skip or p.levels[level] is None:
            continue
        v, f, n, tone, _, *uv = p.levels[level]
        if name.startswith("Lid") and shut:
            a = p.opts["shut"] * (shut if shut is not True else 1)
            R = np.array([[1, 0, 0], [0, np.cos(a), -np.sin(a)], [0, np.sin(a), np.cos(a)]])
            v, n = (v - p.opts["pivot"]) @ R.T + p.opts["pivot"], n @ R.T
        o = st.mesh(name or p.role, v + [x, 0, 0], f)
        o.data.normals_split_custom_set_from_vertices((n / np.linalg.norm(n, axis=1, keepdims=True)).tolist())
        st.paint(o, rgb(p.opts.get("color") or dyes[p.role]), {"skin": .55, "eye": .25, "iris": .5, "pupil": .4, "hair": .7}.get(p.role, .6), tone)
        if uv and uv[0] is not None:
            st.strands(o, uv[0])


def dyes(name):
    return {"skin": SKINS[name], "hair": HAIRS[name], "iris": IRIS[name]}


def count(parts, level=0):
    return sum(len(p.levels[level][1]) for p in parts if p.levels[level] is not None and p.opts.get("name") not in ("MouthSet", "MouthOpen"))


def made(name):
    """head(), kept on disk while its script stays the same."""
    import hashlib, pickle
    key = hashlib.md5(open(os.path.abspath(__file__), "rb").read().split(b"# ---- looking")[0]).hexdigest()[:10]
    at = f"{os.environ['S']}/arttry/cache/{name}-{key}.pkl"
    if not os.path.exists(at):
        os.makedirs(os.path.dirname(at), exist_ok=True)
        pickle.dump(head(name), open(at, "wb"))
    return pickle.load(open(at, "rb"))


def look(names, path, angles=(0, 40, 90), mouths_=("MouthEasy",), level=0, size=(420, 480), samples=14, zoom=230, at=(0, 5.52, -.2), shut=0.0):
    st.clear()
    st.lights()
    cols = [(n, m) for n in names for m in mouths_]
    built = {n: made(n) for n in names}
    for k, (n, m) in enumerate(cols):
        if m == mouths_[0]:
            print(n, count(built[n]), "/", count(built[n], 1), flush=True)
        stand(built[n], dyes(n), k * 2.4, level, m, shut=shut)
    from PIL import Image
    every, rows = [o for o in bpy.data.objects if o.type == "MESH" and o.name != "floor"], []
    for k in range(len(cols)):
        for o in every:
            o.hide_render = bool(abs(np.mean([q[0] for q in o.bound_box]) - k * 2.4) > 1.1)
        rows.append(f"{path}.{k}.png")
        st.sheet(rows[-1], [st.around((k * 2.4 + at[0], at[1], at[2]), 7, .05, (a,), zoom)[0] for a in angles], *size, cols=1, samples=samples)
    ims = [Image.open(r).convert("RGB") for r in rows]
    out = Image.new("RGB", (sum(i.width for i in ims), ims[0].height))
    for k, im in enumerate(ims):
        out.paste(im, (k * im.width, 0))
        os.remove(rows[k])
    out.save(path)


if __name__ == "__main__":
    names = sys.argv[1:] or list(FACES)
    st.clear()
    for n in names:
        mk.pack(n, head(n), STOCK)
