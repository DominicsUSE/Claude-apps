"""Slopeline's clothes. Skate and downhill wear people really own, cut one item at a time."""
import sys
import numpy as np
import bpy
import human as h
import studio as st
import cloth as c
import make as mk

P, R = h.POSE_P, h.POSE_R
ARMS = ["LeftUpperArm", "RightUpperArm", "LeftLowerArm", "RightLowerArm"]
LEGS = ["LeftUpperLeg", "RightUpperLeg", "LeftLowerLeg", "RightLowerLeg"]
SIDES = (("Left", -1), ("Right", 1))


def along(b, *d):
    return P[b] + R[b] @ np.array(d, float)


def down(b):
    return R[b] @ np.array([0, -1.0, 0])


_forms = {}


def form(**kw):
    key = str(kw)
    if key not in _forms:
        _forms[key] = c.Form(**kw)
    return _forms[key]


def smooth_weights(v, f, w, rounds=6):
    """Spreads each joint over more cloth than skin needs."""
    n = len(v)
    e = np.r_[f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]
    e = np.r_[e, e[:, ::-1]]
    from scipy.sparse import csr_matrix
    A = csr_matrix((np.ones(len(e)), (e[:, 0], e[:, 1])), (n, n))
    A = A.multiply(1 / np.maximum(A.sum(1), 1)).tocsr()
    for _ in range(rounds):
        w = 0.4 * w + 0.6 * (A @ w)
    return w


def ends(v, bone, q=None):
    """How far along a bone each point is: 0 at its joint, 1 at the next."""
    length = {"UpperArm": 0.96, "LowerArm": 0.9, "UpperLeg": 1.3, "LowerLeg": 1.3}[bone.replace("Left", "").replace("Right", "")]
    return -((v - P[bone]) @ R[bone])[:, 1] / length


def ring(at, turn, rx, rz, rows, ribs=0, amp=0.012, power=2.0, seg=None, wave=0.0, seed=1):
    """A band of cloth round a limb. rows: (y, scale) from top to bottom, y along `turn`."""
    seg = seg or max(ribs * 3, 24)
    a = np.arange(seg) / seg * 2 * np.pi
    rib = amp * np.cos(a * ribs) if ribs else 0 * a
    rng = np.random.default_rng(seed)
    wob = wave * sum(np.cos(a * k + rng.uniform(0, 7)) / k for k in (1, 2, 3))
    k = (np.abs(np.cos(a)) ** power + np.abs(np.sin(a)) ** power) ** (-1 / power)
    v = []
    for y, s in rows:
        v.append(np.c_[(rx * s * k + rib) * np.cos(a), y + wob, (rz * s * k + rib) * np.sin(a)])
    v = np.concatenate(v) @ np.asarray(turn).T + np.asarray(at)
    f = []
    for r in range(len(rows) - 1):
        for i in range(seg):
            p, q = r * seg + i, r * seg + (i + 1) % seg
            f += [(p, p + seg, q + seg), (p, q + seg, q)]
    f = np.array(f)
    n = mk.normals(v, f)
    out = ((v - np.asarray(at)) @ np.asarray(turn)) * [1, 0, 1]
    if ((n @ np.asarray(turn)) * out).sum() < 0:
        f = f[:, ::-1]
    return v, f


def tapes(tree, pts, width=0.05, lift=0.012, step=0.06, thick=True):
    """A strip lying on a surface along a line of points: seams, zips, cords, webbing."""
    pts = np.asarray(pts, float)
    d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
    s = np.linspace(0, d[-1], max(int(d[-1] / step) + 1, 2))
    line = np.stack([np.interp(s, d, pts[:, k]) for k in range(3)], 1)
    at, nn = [], []
    from mathutils import Vector
    for p in line:
        q, n, _, _ = tree.find_nearest(Vector(p))
        at.append(q[:])
        nn.append(n[:])
    at, nn = np.array(at), np.array(nn)
    for _ in range(3):
        nn[1:-1] = nn[:-2] + nn[1:-1] * 2 + nn[2:]
        at[1:-1] = (at[:-2] + at[1:-1] * 2 + at[2:]) / 4
        nn /= np.linalg.norm(nn, axis=1, keepdims=True)
    for i, p in enumerate(at):  # smoothing cut the corners: back onto the cloth
        q, _, _, _ = tree.find_nearest(Vector(p))
        d = (np.array(q[:]) - p) @ nn[i]
        at[i] = p + nn[i] * max(d, 0)
    tan = np.gradient(at, axis=0)
    tan /= np.linalg.norm(tan, axis=1, keepdims=True)
    side = np.cross(nn, tan)
    side /= np.linalg.norm(side, axis=1, keepdims=True)
    w = np.broadcast_to(np.asarray(width, float), (len(at),))[:, None] / 2
    prof = [(-1, -0.01), (-0.8, lift), (0.8, lift), (1, -0.01)]
    v = np.concatenate([at + side * w * a + nn * b for a, b in prof])
    m, f = len(at), []
    for k in range(3):
        for i in range(m - 1):
            a, b = k * m + i, (k + 1) * m + i
            f += [(a, b, b + 1), (a, b + 1, a + 1)]
    f = np.array(f)
    if (mk.normals(v, f)[m:2 * m] * nn).sum() < 0:
        f = f[:, ::-1]
    return v, f


def tree_of(v, f):
    from mathutils.bvhtree import BVHTree
    return BVHTree.FromPolygons(np.asarray(v).tolist(), np.asarray(f).tolist())


def longer(q, F, arms=1.0, legs=1.0, body=1.0, wide=1.02):
    """The cloth as it was cut: longer than the limb it covers, so that it gathers there."""
    w = F.weights(q)
    out = q.copy()
    k = body - 1
    out[:, 1] += (q[:, 1] - 3.4) * k
    out[:, [0, 2]] *= wide
    for s, _ in SIDES:
        for a, b, by, ref in (("UpperArm", "LowerArm", arms, 0.96), ("UpperLeg", "LowerLeg", legs, 1.3)):
            ua, ub = s + a, s + b
            for bone, first in ((ua, 0.0), (ub, ref)):
                y = -((q - P[bone]) @ R[bone])[:, 1:2]
                t = np.clip(y + first, 0, 9)
                out += (w[:, [h.BONES.index(bone)]] * t * (by - 1)) * down(bone)
    return out


def cloth(field, low, high, cuts, F, pins=None, step=0.05, smooth=3, puff=None, extra=None, open_=None, **kw):
    """Solid, cut, drape. Returns vertices, triangles and the starting shape."""
    v, f = c.solid(field, low, high, step)
    o = c.tidy(v, f, smooth, step)
    c.cut(o, cuts)
    if open_:  # take away where the number is below zero: an open front, a curved hem
        v, f = mk.of(o)
        z = np.zeros((len(v), 3))
        lev, gone = mk.isocut((v, f, z, z, z), open_(v))
        v, f, *_ = mk.pick(lev, ~gone)
        bpy.data.objects.remove(o)
        o = st.mesh("cloth", v, f)
    print("  cloth points", len(o.data.vertices), flush=True)
    q = c.coords(o)
    if extra:
        kw["rest"] = longer(q, F, **extra)
        kw.setdefault("grow", 0.0)
    c.drape(o, F, pin=pins(q) if pins else None, **kw)
    c.relax(o, 1, 0.4)
    v, f = mk.of(o)
    bpy.data.objects.remove(o)
    return v, f, q


def finish(parts, F, body=True, counts=None):
    """Levels of detail for a list of (Part, near triangles, far triangles, hem)."""
    solids = [(p.v, p.f) for p, *_ in parts]
    if body:
        solids.append((F.v, np.array([t for q in F.f for t in ((q[0], q[1], q[2]), (q[0], q[2], q[3]))])))
    out = []
    for p, near, far, hem in parts:
        p.levels = [mk.level(p, solids, near, hem, ready=getattr(p, "ready", None)), mk.level(p, solids, far, False, 16) if far else None]
        out += mk.blocks(p, p.fields) if getattr(p, "fields", None) else [p]
    return out


def boxy(rows, sleeves=None, blend=0.16, ease=0.07, F=None, bones=None, extra=None):
    """The field of a top: a trunk, two sleeves, never closer to the body than `ease`."""
    F = F or form()
    near = F.region(["UpperTorso", "LowerTorso"] + ARMS if sleeves else bones or ["UpperTorso", "LowerTorso"])

    def field(q):
        d = c.trunk(q, rows)
        if sleeves:
            for s, k in SIDES:
                pts, radii = [], []
                for t, r in sleeves:
                    b = s + ("UpperArm" if t <= 1 else "LowerArm")
                    pts.append(along(b, 0, -0.96 * t if t <= 1 else -0.9 * (t - 1), 0) + (np.array([-k * 0.1, -0.1, 0]) if t == 0 else 0))
                    radii.append(r)
                d = c.smin(d, c.tube(q, pts, radii), blend)
        d = np.minimum(d, c.gap(q, near) - ease)
        return extra(q, d) if extra else d
    return field


def cuff_cut(t, reach=0.55):
    """Planes that open both sleeves at t along the arm (0 shoulder, 1 elbow, 2 wrist)."""
    out = []
    for s, _ in SIDES:
        b = s + ("UpperArm" if t <= 1 else "LowerArm")
        out.append((along(b, 0, -0.96 * t if t <= 1 else -0.9 * (t - 1), 0), tuple(down(b)), reach))
    return out


def slack(widths, F, ease=0.06, blend=0.12, out=0.0, back=0.0):
    """The field of trousers. widths: (t, side radius, front radius); t is 0 hip, 1 knee, 2 ankle."""
    near = F.region(["LowerTorso", "LeftUpperLeg", "RightUpperLeg", "UpperTorso"])
    shin = F.region(["LeftLowerLeg", "RightLowerLeg"])

    def field(q):
        d = c.gap(q, near) - ease
        d = np.where(q[:, 1] < 2.0, 9.0, d)
        for s, k in SIDES:
            pts, radii = [], []
            for t, r in widths:
                b = s + ("UpperLeg" if t <= 1 else "LowerLeg")
                y = -1.3 * t if t <= 1 else -1.3 * (t - 1)
                pts.append(along(b, 0, y, 0) + np.array([k * out, 0, back]))
                radii.append(r)
            leg = c.tube(q, pts, radii)
            d = c.smin(d, np.where(q[:, 0] * k > -0.14, leg, leg + 0.4), blend)
        return np.minimum(d, c.gap(q, shin) - ease * 0.7)
    return field


def shoe_dummies():
    """Something shoe-sized for trouser legs to land on."""
    out = []
    for s, k in SIDES:
        b = s + "Foot"
        a = np.arange(12) / 12 * 2 * np.pi
        rows = []
        for z, rx, top in ((.24, .1, .3), (.2, .15, .42), (0, .17, .46), (-.25, .2, .36), (-.55, .22, .26), (-.8, .14, .18)):
            rows.append(np.c_[rx * np.cos(a), np.clip(np.sin(a), -0.6, 1) * top * .6 + top * .36, np.full(12, z)])
        v = np.concatenate(rows) - [0, .38, 0]
        v = v @ R[b].T + P[b]
        f = [(i * 12 + j, i * 12 + (j + 1) % 12, i * 12 + 12 + (j + 1) % 12, i * 12 + 12 + j) for i in range(5) for j in range(12)]
        f += [tuple(range(12)), tuple(range(60, 72))]
        out.append(st.mesh("shoe" + s, v, f))
    return out


def lower(v, by):
    """Lets trouser legs down by `by` studs, all of it below the knee."""
    v = v.copy()
    for s, k in SIDES:
        b = s + "LowerLeg"
        y = -((v - P[b]) @ R[b])[:, 1]
        t = np.clip(y / 1.25, 0, 1.1) * (v[:, 0] * k > 0)
        v += (t ** 1.4 * by)[:, None] * down(b)
    return v


def leg_cut(t, tilt=0.0, reach=0.6, by=0.0):
    out = []
    for s, _ in SIDES:
        b = s + ("UpperLeg" if t <= 1 else "LowerLeg")
        n = R[b] @ np.array([0, -np.cos(tilt), np.sin(tilt)])
        out.append((along(b, 0, -1.3 * t if t <= 1 else -1.3 * (t - 1) - by, 0), tuple(n), reach))
    return out


def waist_pin(q, y=3.02):
    return np.clip((q[:, 1] - y) / .12, 0, 1)


LENGTH = {"UpperArm": 0.96, "LowerArm": 0.9, "UpperLeg": 1.3, "LowerLeg": 1.3}


def limb_point(limb, s, t, a, tree=None, lift=0.0):
    """A point on a sleeve or trouser leg. limb: "Arm" or "Leg". t: 0 top joint, 1 middle, 2 end.
    a: 0 outside, 90 front, 180 inside, 270 back."""
    from mathutils import Vector
    k = -1 if s == "Left" else 1
    b, u = (s + "Upper" + limb, t) if t <= 1 else (s + "Lower" + limb, t - 1)
    d = R[b] @ np.array([k * np.cos(np.radians(a)), 0, -np.sin(np.radians(a))])
    at = along(b, 0, -LENGTH[b.replace("Left", "").replace("Right", "")] * u, 0)
    if tree is None:
        return at + d * 0.4
    q, n, _, _ = tree.ray_cast(Vector(at), Vector(d), 1.2)
    return at + d * 0.35 if q is None else np.array(q[:]) + d * lift


def limb_line(tree, limb, s, a, t0, t1, n=14):
    a = np.broadcast_to(a, (n,)) if np.ndim(a) == 0 else np.linspace(a[0], a[1], n)
    return np.array([limb_point(limb, s, t, x, tree) for t, x in zip(np.linspace(t0, t1, n), a)])


def slice_ring(v, f, at, n, reach=0.75, back=0.0):
    """Where a plane cuts through a tube of cloth, as a closed line. back: how far short of it."""
    at, n = np.asarray(at, float), np.asarray(n, float)
    at = at - n * back
    d = (v - at) @ n
    out = []
    for a, b in ((0, 1), (1, 2), (2, 0)):
        i, j = f[:, a], f[:, b]
        on = d[i] * d[j] < 0
        t = (d[i] / (d[i] - d[j] + 1e-12))[on][:, None]
        out.append(v[i][on] * (1 - t) + v[j][on] * t)
    p = np.concatenate(out)
    p = p[(np.linalg.norm(p - at, axis=1) < reach) & (p[:, 0] * at[0] >= 0)]  # not the other leg
    u = np.cross(n, (1, 0, .2))
    u /= np.linalg.norm(u)
    c_ = p.mean(0)
    a = np.arctan2((p - c_) @ np.cross(n, u), (p - c_) @ u)
    bins = np.linspace(-np.pi, np.pi, 29)
    ring = [p[(a >= lo) & (a < hi)].mean(0) for lo, hi in zip(bins, bins[1:]) if ((a >= lo) & (a < hi)).any()]
    return np.array(ring + ring[:1])


def contour(v, f, y, mid, want):
    """How far a trunk of cloth stands from its middle at a height, in each wanted direction."""
    d = v[:, 1] - y
    out = []
    for a, b in ((0, 1), (1, 2), (2, 0)):
        i, j = f[:, a], f[:, b]
        on = d[i] * d[j] < 0
        t = (d[i] / (d[i] - d[j] + 1e-12))[on][:, None]
        out.append(v[i][on] * (1 - t) + v[j][on] * t)
    p = np.concatenate(out) - mid
    p = p[np.abs(p[:, 0]) < 1.0]
    r, a = np.hypot(p[:, 0], p[:, 2]), np.arctan2(p[:, 2], p[:, 0])
    keep = r > .3
    r, a = r[keep], a[keep]
    o = np.argsort(a)
    return np.interp(want, np.r_[a[o] - 2 * np.pi, a[o], a[o] + 2 * np.pi], np.tile(r[o], 3))


def hem_pin(q, planes, hold=1.0, wide=0.1):
    """Keeps the last bit of a leg or sleeve in its ring, so the length above it has to gather."""
    p = np.zeros(len(q))
    for at, n, reach in planes:
        d = (q - np.asarray(at)) @ np.asarray(n)
        near = np.linalg.norm(q - np.asarray(at), axis=1) < reach
        p = np.maximum(p, np.where(near, hold * np.clip(1 + d / wide, 0, 1), 0))
    return p


def Jeans(F=None):
    """Baggy jeans with a long leg that stacks on the shoe."""
    F = F or form()
    ends_ = leg_cut(1.93, -.45, .7)
    field = slack([(.12, .35), (.5, .4), (1, .37), (1.5, .37), (2.15, .39)], F, out=.05, back=.02)
    shoes = shoe_dummies()
    v, f, q = cloth(field, (-1.2, .05, -1.35), (1.2, 3.5, .7), [((0, 3.2, 0), (0, 1, 0)), *ends_], F,
                    lambda q: np.maximum(waist_pin(q), hem_pin(q, ends_)), step=.058, frames=26, bend=5, stiff=25, mass=.5, extra=dict(legs=1.34, wide=1.0), colliders=shoes)
    for o in shoes:
        bpy.data.objects.remove(o)
    v = tucked(lower(v, .22), F)
    ends_ = leg_cut(1.93, -.45, .8, .22)
    # Worn pale where the cloth rubs, dark inside the leg
    tone = np.full(len(v), .84)
    for s, _ in SIDES:
        u = ends(v, s + "UpperLeg")
        loc = (v - P[s + "UpperLeg"]) @ R[s + "UpperLeg"]
        on = np.exp(-((u - .55) / .3) ** 2) * np.exp(-(loc[:, 0] / .2) ** 2) * np.clip(-loc[:, 2] * 4, 0, 1) * (np.linalg.norm(loc[:, [0, 2]], axis=1) < .6)
        low = (v - P[s + "LowerLeg"]) @ R[s + "LowerLeg"]
        on += .9 * np.exp(-((low[:, 1] + .02) / .22) ** 2) * np.exp(-(low[:, 0] / .2) ** 2) * np.clip(-low[:, 2] * 4, 0, 1) * (np.linalg.norm(low[:, [0, 2]], axis=1) < .6)
        tone += .2 * np.clip(on, 0, 1)
    seat = np.exp(-((v[:, 1] - 2.75) / .22) ** 2) * np.clip(v[:, 2] * 5, 0, 1)
    tone += .12 * seat
    g = Garment(v, f, F, near=3400, far=560, hem={"where": lambda p: p[1] < 1.0}, soft=8, tone=np.clip(tone, 0, 1.02))
    lines = [limb_line(g.tree, "Leg", s, 4, .05, 1.95) for s, _ in SIDES]
    g.seam(lines, .05, .012, tone=.72)
    g.seam([limb_line(g.tree, "Leg", s, 176, .42, 1.95, 13) for s, _ in SIDES], .04, .01, tone=.74)
    # Back pockets, with the two rows of stitching everybody knows
    for s, k in SIDES:
        at = (k * .26, 2.84, .3)
        shape = [(-.15, .15), (.15, .15), (.15, -.1), (0, -.19), (-.15, -.1)]
        g.patch(shape, at, (1, 0, 0), role="main", tone=.9, far=0, lift=.018)
        arc = lambda y: [np.array(at) + (x, y - .035 * np.cos(x * 21), .2) for x in np.linspace(-.13, .13, 7)]
        g.seam([arc(.02), arc(-.015)], .013, .034, "second", tone=1, step=.06)
        # Front pocket mouths
        g.seam([(k * .17, 3.12, -.6), (k * .24, 2.98, -.6), (k * .38, 2.9, -.6), (k * .5, 2.9, -.5)], .02, .016, "second", tone=1)
    hems = [slice_ring(*g.parts[0][0].ready, at, n, r, .06) for at, n, r in ends_]
    g.seam(hems, .014, .012, "second", tone=.95)
    return g.parts, F


NECK = ((0, 4.93, 0.03), (0, 0.95, -0.32))


class Path:
    """A polygon that can say what is inside it."""

    def __init__(self, ring):
        self.a, self.b = np.asarray(ring, float), np.roll(ring, -1, 0)

    def contains_points(self, p):
        p = np.asarray(p, float)[:, None]
        a, b = self.a[None], self.b[None]
        span = (a[..., 1] > p[..., 1]) != (b[..., 1] > p[..., 1])
        with np.errstate(divide="ignore", invalid="ignore"):
            x = a[..., 0] + (p[..., 1] - a[..., 1]) * (b[..., 0] - a[..., 0]) / (b[..., 1] - a[..., 1])
        return (span & (p[..., 0] < x)).sum(1) % 2 == 1

    def contains_point(self, p, radius=0):
        return bool(self.contains_points([p])[0])


def onto_limb(w):
    """Cloth goes with the shin and the forearm, never with a foot or a hand."""
    B = h.BONES.index
    w = w.copy()
    for s, _ in SIDES:
        for end, limb in (("Foot", "LowerLeg"), ("Hand", "LowerArm")):
            w[:, B(s + limb)] += w[:, B(s + end)]
            w[:, B(s + end)] = 0
    return w


def sleeve_head(v, s, side):
    """How far down the arm each point is, in studs, and how much it lies on top (1) or under (-1)."""
    at, down = h.POSE_P[s + "UpperArm"], h.POSE_P[s + "LowerArm"] - h.POSE_P[s + "UpperArm"]
    down = down / np.linalg.norm(down)
    top = np.array([side, .45, 0]) - down * (np.array([side, .45, 0]) @ down)
    d = v - at
    along = d @ down
    d = d - along[:, None] * down
    return along, d @ top / np.linalg.norm(top) / np.maximum(np.linalg.norm(d, axis=1), 1e-6)


def shoulders(v, f, w):
    """On top, a sleeve hands over to the body along a hand's width, so its head hangs round."""
    wide = smooth_weights(v, f, w, 90)
    for s, side in SIDES:
        along, over = sleeve_head(v, s, side)
        k = np.clip(1.9 - np.linalg.norm(v - h.POSE_P[s + "UpperArm"], axis=1) / .4, 0, 1) * np.clip(over * 1.5 + .4, 0, 1)
        w = w + (wide - w) * k[:, None]
    return w


def ironed(v, f, F):
    """The creases a half raised arm leaves on top of a sleeve would stand out as a corner once the
    arm hangs, so they are ironed out."""
    for s, side in SIDES:
        along, over = sleeve_head(v, s, side)
        far = np.sqrt(np.maximum(((v - h.POSE_P[s + "UpperArm"]) ** 2).sum(1) - along ** 2, 0))
        k = np.clip(1.33 - np.abs(along - .2) / .75, 0, 1) * np.clip(over * 1.6 + .5, 0, 1) * np.clip(3 - far / .25, 0, 1)
        flat_ = between(smooth_weights(v, f, v, 60), F, [s + "UpperArm", "UpperTorso"], least=lambda p: .035)
        v = v + (flat_ - v) * (k * k * (3 - 2 * k))[:, None]
    return v


def between(v, F, bones, least=None, most=None):
    """Keeps cloth at a distance from the body. least, most: studs, as functions of the points."""
    tree, n = F.region(bones)
    for _ in range(2):
        d, i = tree.query(v, k=6)
        k = 1 / (d + .02)
        k /= k.sum(1, keepdims=True)
        m = (n[i] * k[..., None]).sum(1)
        m /= np.linalg.norm(m, axis=1, keepdims=True)
        at = (tree.data[i] * k[..., None]).sum(1)
        far = ((v - at) * m).sum(1)
        want = far
        if least is not None:
            want = np.maximum(want, least(v))
        if most is not None:
            want = np.minimum(want, np.maximum(most(v), 0.02))
        near = d[:, 0] < .6
        v = v + m * np.where(near, want - far, 0)[:, None]
    return v


HIPS = ["LowerTorso", "UpperTorso", "LeftUpperLeg", "RightUpperLeg"]


def tucked(v, F):
    """Trousers lie close to the body wherever a top will hang over them."""
    return between(v, F, HIPS, most=lambda p: .045 + np.clip(2.3 - p[:, 1], 0, 9) * .9 + np.clip(np.abs(p[:, 0]) - .5, 0, 1) * .3)


def clear(v, F, least=.14, chest=.03):
    """A top hangs clear of the trousers under it, and `chest` off whatever is worn under it."""
    return between(v, F, HIPS, least=lambda p: np.where(p[:, 1] < 3.3, least + .1 * np.clip(2.85 - p[:, 1], 0, .4), chest))


def decal(tree, outline, at, right, up, lift=0.02, step=0.09, tuck=0.012, holes=()):
    """A patch of cloth sewn onto a surface. outline: corners in studs about `at`, seen from
    outside with `right` to the right and `up` upward. Its edge folds down to the surface."""
    from mathutils import Vector, geometry
    right, up = np.asarray(right, float), np.asarray(up, float)
    out = np.cross(right, up)

    def rail(poly):
        p = np.asarray(poly, float)
        q = []
        for a, b in zip(p, np.roll(p, -1, 0)):
            k = max(int(np.linalg.norm(b - a) / step), 1)
            q += [a + (b - a) * i / k for i in range(k)]
        return np.array(q)

    rings = [rail(p) for p in (outline, *holes)]
    pts, edges, base = [], [], 0
    for r in rings:
        n = len(r)
        pts += r.tolist()
        edges += [(base + i, base + (i + 1) % n) for i in range(n)]
        base += n
    low, high = rings[0].min(0), rings[0].max(0)
    path, gone = Path(rings[0]), [Path(r) for r in rings[1:]]
    for k, y in enumerate(np.arange(low[1] + step * 0.6, high[1], step * 0.87)):
        for x in np.arange(low[0] + (k % 2) * step / 2, high[0], step):
            if path.contains_point((x, y), radius=0) and not any(g.contains_point((x, y)) for g in gone):
                if min(np.linalg.norm(r - (x, y), axis=1).min() for r in rings) > step * 0.45:
                    pts.append([x, y])
    v2, _, f, *_ = geometry.delaunay_2d_cdt([Vector(p) for p in pts], edges, [], 0, 1e-5)
    v2 = np.array([p[:] for p in v2])
    f = np.array([t for q in f for t in ((q[0], q[k], q[k + 1]) for k in range(1, len(q) - 1))])
    mid = v2[f].mean(1)
    ok = path.contains_points(mid)
    for g in gone:
        ok &= ~g.contains_points(mid)
    f = f[ok]
    p3 = np.asarray(at) + v2[:, :1] * right + v2[:, 1:] * up
    v, n = np.empty_like(p3), np.empty_like(p3)
    for i, p in enumerate(p3):
        q, m, _, _ = tree.ray_cast(Vector(p + out * 1.2), Vector(-out), 2.4)
        if q is None:
            q, m, _, _ = tree.find_nearest(Vector(p))
        v[i], n[i] = q[:], m[:]
    for _ in range(2):
        acc, cnt = np.zeros_like(n), np.zeros(len(n))
        for k in range(3):
            np.add.at(acc, f[:, k], n[f[:, (k + 1) % 3]])
            np.add.at(cnt, f[:, k], 1)
        n = n + acc
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    v = v + n * lift
    if tuck is None:
        return v, f, n
    # The edge, folded down
    e = {}
    for t in f:
        for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
            e[(a, b)] = 1
    edge = [(a, b) for (a, b) in e if (b, a) not in e]
    ids = sorted({i for q in edge for i in q})
    pos = {i: len(v) + k for k, i in enumerate(ids)}
    side = np.zeros((len(ids), 3))
    for a, b in edge:
        for i in (a, b):
            side[pos[i] - len(v)] += np.cross(v[b] - v[a], n[i])
    side /= np.maximum(np.linalg.norm(side, axis=1, keepdims=True), 1e-9)
    low_ = v[ids] + side * 0.008 - n[ids] * (lift + tuck)
    m = np.r_[n, side]
    m[ids] = n[ids] * 0.7 + side * 0.5
    m[ids] /= np.linalg.norm(m[ids], axis=1, keepdims=True)
    f = np.r_[f, [(b, a, pos[a]) for a, b in edge], [(b, pos[a], pos[b]) for a, b in edge]]
    return np.r_[v, low_], f, m


def flat(tree, pts):
    """Lines given well in front of or behind the body are laid on it straight, along z."""
    from mathutils import Vector
    pts = np.asarray(pts, float)
    z = pts[:, 2]
    if np.abs(z).min() < .55 or np.ptp(np.sign(z)):
        return pts
    d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
    s = np.linspace(0, d[-1], max(int(d[-1] / .05) + 1, 2))
    line = np.stack([np.interp(s, d, pts[:, k]) for k in range(3)], 1)
    to = np.sign(z[0])
    out = []
    for p in line:
        hit, _, _, _ = tree.ray_cast(Vector((p[0], p[1], to * 3)), Vector((0, 0, -to)))
        hit = hit[:] if hit is not None else tree.find_nearest(Vector(p))[0][:]
        if out and abs(hit[2] - out[-1][2]) > .3:  # over the top and on to the far side
            break
        out.append(hit)
    return np.array(out)


def split(v, f, size, touched, rounds=8):
    """Halves edges longer than `size` on the triangles that `touched` picks, and closes up to their
    neighbours. New points lie on the old triangles, so that nothing sewn on earlier comes loose."""
    v, f = np.asarray(v, float), np.asarray(f, int)
    for _ in range(rounds):
        side = np.sort(np.stack([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]], 1), 2)  # side k starts at corner k
        long = np.linalg.norm(v[side[..., 0]] - v[side[..., 1]], axis=2) > size
        cut = np.unique(side[touched(v[f])[:, None] & long], axis=0)
        if not len(cut):
            break
        new = {(a, b): len(v) + k for k, (a, b) in enumerate(cut.tolist())}
        v = np.r_[v, v[cut].mean(1)]
        faces = []
        for t, s in zip(f.tolist(), side.tolist()):
            m = [new.get(tuple(e)) for e in s]
            n = sum(x is not None for x in m)
            if n == 0:
                faces.append(t)
            elif n == 3:
                faces += [(t[0], m[0], m[2]), (m[0], t[1], m[1]), (m[2], m[1], t[2]), tuple(m)]
            else:
                k = next(k for k in range(3) if m[k] is not None and (n == 1 or m[(k + 1) % 3] is not None))
                a, b, c, p, q = t[k], t[(k + 1) % 3], t[(k + 2) % 3], m[k], m[(k + 1) % 3]
                faces += [(a, p, c), (p, b, c)] if n == 1 else [(p, b, q), (a, p, q), (a, q, c)]
        f = np.array(faces)
    return v, f


class Garment:
    """An item being sewn: the main shell, then what is stitched to it."""

    def __init__(self, v, f, F, role="main", mat="Fabric", near=3800, far=760, hem=True, soft=6, tone=None):
        self.F, self.parts = F, []
        v = ironed(v, f, F)
        self.v, self.f = v, f
        self.w = shoulders(v, f, smooth_weights(v, f, onto_limb(F.weights(v, 40)), soft))
        shell = mk.Part(v, f, self.w, role, mat, tone=tone)
        shell.ready = mk.fewer(v, f, near)  # what will be seen, so what is sewn on lies on that
        self.tree = tree_of(*shell.ready)
        self.parts.append((shell, near, far, hem))

    def fine(self, at, right, up, wide, high, size=.1):
        """Small triangles on the shell where a print goes, `wide` by `high` about `at`. A large one
        lies across a bending back like a board, and the print follows the hollow behind it."""
        right, up = np.asarray(right, float), np.asarray(up, float)
        out, shell = np.cross(right, up), self.parts[0][0]

        def touched(t):
            q = t - np.asarray(at)
            x, y, z = q @ right, q @ up, q @ out
            return (x.min(1) < wide / 2) & (x.max(1) > -wide / 2) & (y.min(1) < high / 2) & (y.max(1) > -high / 2) & (np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]) @ out > 0) & (z.max(1) > -.6)

        shell.ready = split(*shell.ready, size, touched)
        self.tree = tree_of(*shell.ready)

    def add(self, v, f, role="main", mat="Fabric", n=None, far=0, near=None, w=None, tone=None, hem=False, **opts):
        if w is None:  # goes with the very triangle of the shell it lies on
            on, faces = self.parts[0][0].ready
            w, = mk.onto(on, faces, v, *mk.onto(self.v, self.f, on, self.w))
        w = onto_limb(w)
        p = mk.Part(v, f, w, role, mat, tone=tone, n=n, **opts)
        self.parts.append((p, near or len(f), far, hem))
        return p

    def block(self, *fields):
        """Colour blocks on the shell: (number at points, role, material or None)."""
        self.parts[0][0].fields = fields

    def seam(self, pts, width=0.045, lift=0.012, role="main", mat="Fabric", tone=0.86, step=0.09, far=0, **o):
        """One tape, or several in one list of lists."""
        many = pts if np.ndim(pts[0]) == 2 else [pts]
        vs, fs, base = [], [], 0
        for p in many:
            p = flat(self.tree, p)
            v, f = tapes(self.tree, p, width, lift, step)
            vs.append(v)
            fs.append(f + base)
            base += len(v)
        v = np.concatenate(vs)
        return self.add(v, np.concatenate(fs), role, mat, tone=np.full(len(v), tone), far=far, **o)

    def patch(self, outline, at, right=(1, 0, 0), up=(0, 1, 0), role="main", mat="Fabric", lift=0.02, tone=1.0, far=0, **o):
        holes, step, tuck = o.pop("holes", ()), o.pop("step", 0.1), o.pop("tuck", 0.012)
        v, f, n = decal(self.tree, outline, at, right, up, lift, step, tuck, holes)
        return self.add(v, f, role, mat, n=n, tone=np.full(len(v), float(tone)), far=far, **o)

    def cord(self, pts, r=0.022, role="second", mat="Fabric", sides=6, lift=None, tone=0.95, **o):
        """A round cord lying on the cloth, or hanging where `pts` say when lift is False."""
        from mathutils import Vector
        pts = np.asarray(pts, float)
        d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
        s = np.linspace(0, d[-1], max(int(d[-1] / 0.08) + 1, 3))
        line = np.stack([np.interp(s, d, pts[:, k]) for k in range(3)], 1)
        if lift is not False:
            for i, p in enumerate(line):
                q, n, _, _ = self.tree.find_nearest(Vector(p))
                line[i] = np.array(q[:]) + np.array(n[:]) * (r * 0.8 if lift is None else lift)
            low = line.copy()
            for _ in range(6):  # a cord hangs in a curve and does not follow every fold
                line[1:-1] = (line[:-2] + line[1:-1] * 2 + line[2:]) / 4
            line += np.maximum(0, np.einsum("ij,ij->i", low - line, [np.array(self.tree.find_nearest(Vector(p))[1][:]) for p in low]))[:, None] * np.array([self.tree.find_nearest(Vector(p))[1][:] for p in low])
        v, f = rope(line, r, sides)
        return self.add(v, f, role, mat, tone=np.full(len(v), tone), **o)


def rope(line, r, sides=6):
    """A closed round cord through points. r may change along it."""
    line = np.asarray(line, float)
    r = np.broadcast_to(np.asarray(r, float), (len(line),))
    t = np.gradient(line, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    u = np.cross(t[0], (0.3, 0.9, 0.2))
    u /= np.linalg.norm(u)
    rows = []
    a = np.arange(sides) / sides * 2 * np.pi
    for i in range(len(line)):
        u = u - t[i] * (u @ t[i])
        u /= np.linalg.norm(u)
        w = np.cross(t[i], u)
        rows.append(line[i] + r[i] * (np.cos(a)[:, None] * u + np.sin(a)[:, None] * w))
    v = np.concatenate([*rows, line[:1], line[-1:]])
    f, m = [], len(line)
    for i in range(m - 1):
        for k in range(sides):
            a, b = i * sides + k, i * sides + (k + 1) % sides
            f += [(a, b, b + sides), (a, b + sides, a + sides)]
    for k in range(sides):
        f += [(m * sides, (k + 1) % sides, k), (m * sides + 1, (m - 1) * sides + k, (m - 1) * sides + (k + 1) % sides)]
    f = np.array(f)
    if ((v[f[0]].mean(0) - line[:2].mean(0)) @ np.cross(v[f[0][1]] - v[f[0][0]], v[f[0][2]] - v[f[0][0]])) < 0:
        f = f[:, ::-1]
    return v, f


def loft(rows, close=False):
    """A surface through rows of points, all rows as long as each other."""
    rows = np.asarray(rows, float)
    m, n = rows.shape[:2]
    f = []
    for i in range(m - 1):
        for j in range(n if close else n - 1):
            a, b = i * n + j, i * n + (j + 1) % n
            f += [(a, b, b + n), (a, b + n, a + n)]
    return rows.reshape(-1, 3), np.array(f)


def outward(v, f, centre):
    """Turns a surface to face away from a point or an axis point per vertex."""
    n = mk.normals(v, f)
    return f if ((v - centre) * n).sum() > 0 else f[:, ::-1]


def thick(v, f, t=0.03):
    """A sheet given a back, for collars and hoods that show both sides."""
    o = st.mesh("t", v, f)
    m = o.modifiers.new("s", "SOLIDIFY")
    m.thickness, m.offset = t, -1
    c.apply(o)
    out = mk.of(o)
    bpy.data.objects.remove(o)
    return out


def neck_ring(v, f, plane=None, n=40):
    """The neckline of a finished top, front first, going round by the rider's left."""
    at, nn = NECK if plane in (None, "edge") else plane
    if plane == "edge":  # the very edge of the cloth, where it sags away from the plane it was cut on
        e = np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), 1)
        e, n_ = np.unique(e, axis=0, return_counts=True)
        ring = v[np.unique(e[n_ == 1])]
        ring = ring[ring[:, 1] > 4.5]
    else:
        ring = slice_ring(v, f, at, nn, 1.0, .012)[:-1]
    a = np.arctan2(ring[:, 0] - ring[:, 0].mean(), -(ring[:, 2] - ring[:, 2].mean()))  # 0 at the front
    o = np.argsort(a)
    a, ring = a[o], ring[o]
    want = np.linspace(-np.pi, np.pi, n, endpoint=False)
    return want, np.stack([np.interp(want, np.r_[a - 2 * np.pi, a, a + 2 * np.pi], np.r_[ring[:, k], ring[:, k], ring[:, k]]) for k in range(3)], 1)


KNIT = (.8, 1.03)  # shade between ribs, and on them


def about_neck(a, y, wide=.385, deep=.335):
    """A ring round the neck itself, a finger's width off it, at the angles `neck_ring` gives."""
    return np.c_[wide * np.sin(a), np.broadcast_to(y, a.shape), -.055 - deep * np.cos(a)]


def sewn_down(g, pts, lift=.014):
    """Where a line of points comes to lie on the shell."""
    from mathutils import Vector
    out = []
    for p in pts:
        q, n, _, _ = g.tree.find_nearest(Vector(p))
        out.append(np.array(q[:]) + np.array(n[:]) * lift)
    return np.array(out)


def rib_collar(g, high=0.13, out=0.03, role="second", ribs=30, plane=None):
    a, ring = neck_ring(g.v, g.f, plane, ribs * 2)
    mid = ring.mean(0)
    d = ring - mid
    d[:, 1] = 0
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    wave = 0.007 * np.where(np.arange(len(a)) % 2, 1, -1)[:, None]
    up = np.array([0, 1.0, 0])
    lean = .2 * (1 - np.cos(a))[:, None]
    edge = ring * (1 - lean) + about_neck(a, ring[:, 1]) * lean + up * high  # leans in toward the neck behind
    rows = [sewn_down(g, ring + d * .075 - up * .05, -.004), sewn_down(g, ring + d * .06 - up * .03, .02) + d * wave, ring + d * (.012 + wave) + up * high * .5,
            edge, edge - d * .03 - up * .012, ring - d * .06 - up * .03]
    v, f = loft(rows, True)
    f = outward(v, f, mid + np.array([0, .02, 0]))
    g.add(v, f, role, tone=np.repeat([.85, 1, 1, .95, .7, .5], len(a)) * np.tile(KNIT, len(v) // 2), far=90)


def hood(g, F, role="main", fall=0.62, size=1.0, mat="Fabric"):
    """A hood lying on the back. It is built standing open behind the neck and then falls."""
    a, ring = neck_ring(g.v, g.f, "edge", 48)
    ring = np.r_[ring[24:], ring[:25]]  # from the middle of the front, round the back, to the front again
    a = np.linspace(0, 2 * np.pi, 49)
    u = a / (2 * np.pi)
    # Both edges start at the throat and rise from there, which leaves a V between them
    rise = np.clip(np.minimum(a, 2 * np.pi - a) / .75, 0, 1)[:, None] ** .7
    mid = ring.mean(0)
    d = ring - mid
    d[:, 1] = 0
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    arch = np.sin(u * np.pi)[:, None]
    rows = [np.array(sewn_down(g, ring + d * .05 - [0, .05, 0], .008))]  # sewn on a little below the edge
    for t in np.linspace(0, 1, 15):
        # Up beside the neck, out over the shoulders, and back in to the opening
        r = np.sin(t * np.pi * .92) ** .8
        full = (.45 + .55 * arch ** .8) * rise
        lift = .1 * rise * np.sin(min(t * 3, 1) * np.pi / 2) + .16 * r * full * (1 - .3 * arch) - .3 * t * arch * fall
        back = np.array([0, 0, 1.0]) * arch * (.62 * r + .1 * t) * size
        wide = d * (.02 + .03 * rise + .16 * r * full) * (1 - .3 * arch)
        rows.append(ring + wide + back + np.array([0, 1.0, 0]) * lift)
    # the opening's edge turns in toward the neck
    v, f = loft(rows)
    f = outward(v, f, mid + np.array([0, -.1, .15]))
    o = st.mesh("hood", v, f)
    m = o.modifiers.new("s", "SUBSURF")
    m.levels = m.render_levels = 1
    c.apply(o)
    q = c.coords(o)
    from scipy.spatial import cKDTree
    drawn = q.copy()
    pin = np.clip(1.15 - cKDTree(ring).query(q)[0] / .1, 0, 1)
    top = st.mesh("top", *mk.fewer(g.v, g.f, 1500))
    c.drape(o, F, 20, pin, grow=.08, stiff=22, bend=7, mass=.45, gap_=.03, colliders=[top], quality=5)
    bpy.data.objects.remove(top)
    c.relax(o, 2, .5)
    v, f = mk.of(o)
    bpy.data.objects.remove(o)
    # At the throat it stays as drawn, or the free edges would shrink away from each other
    calm = np.clip(1.7 - np.linalg.norm(drawn - ring[0], axis=1) / .3, 0, 1)[:, None]
    v = v + (drawn - v) * calm * calm * (3 - 2 * calm)
    v, f = thick(v, f, .03)
    n = len(v)
    w = np.zeros((n, len(h.BONES)))
    w[:, h.BONES.index("UpperTorso")] = 1
    g.add(v, f, role, mat, near=1100, far=170, w=w)
    return a, ring


def ribbed(g, F, wrist=(.185, .175), hem=2.75, role="second", deep=.24):
    """Knitted cuffs and hem that hold the cloth in."""
    for s, _ in SIDES:
        b = s + "LowerArm"
        v, f = ring_(along(b, 0, 0, 0), R[b], *wrist, [(-.735, 1.0), (-.76, 1.05), (-.8, 1.1), (-.94, .96), (-.95, .82), (-.9, .72)], 18, .01, seg=36)
        v[:36], v[36:72] = sewn_down(g, v[:36], .008), sewn_down(g, v[36:72], .018)
        g.add(v, f, role, w=F.weights(v, 40), far=60, tone=np.tile(KNIT, len(v) // 2))
    if hem:
        mid = np.array([0, 0, -.08])
        want = np.linspace(-np.pi, np.pi, 88, endpoint=False)
        turn = np.c_[np.cos(want), np.zeros(88), np.sin(want)]
        near = [contour(*g.parts[0][0].ready, hem + y, mid, want) for y in (.09, .06, .03, .01)]
        far = np.max(near, 0)
        far = np.max([np.roll(far, k) for k in (-1, 0, 1)], 0)
        soft = lambda x: np.convolve(np.r_[x[-3:], x, x[:3]], np.ones(7) / 7, "valid")
        far = np.maximum(soft(far), np.max(near[2:], 0)) + .012
        # and where the trousers under it need the room
        for y in (0, -deep):
            q = mid + turn * far[:, None] + (0, hem + y, 0)
            far = np.maximum(far, soft(np.linalg.norm((clear(q, F, .13) - mid) * [1, 0, 1], axis=1)))
        wave = .009 * np.where(np.arange(88) % 2, 1, -1)
        row = lambda y, x: mid + turn * x[:, None] + (0, hem + y, 0)
        rows = [row(.075, near[0] - .02), row(.06, np.maximum(near[1], far - .02) + .006), row(.03, far + .012 + wave), row(-deep * .5, far * .99 + .012 + wave),
                row(-deep, far * .975 + wave), row(-deep - .02, far * .975 - .03), row(-deep + .06, far * .975 - .05)]
        v, f = loft(rows, True)
        f = outward(v, f, v * [0, 1, 0] + mid)
        g.add(v, f, role, w=smooth_weights(v, f, F.weights(v, 40)), far=120, tone=np.tile(KNIT, len(v) // 2))


ring_ = ring


def cuffs_in(q, t=.84, wide=.03):
    """Holds sleeves where a knitted cuff grips them."""
    p = np.zeros(len(q))
    for s, _ in SIDES:
        near = np.linalg.norm(q - P[s + "Hand"], axis=1) < .6
        p = np.maximum(p, np.where(near, np.clip((ends(q, s + "LowerArm") - t) / wide, 0, 1), 0))
    return p


def armholes(g, x=.72, lean=.1, tone=.8, **o):
    """The seams where sleeves are set in."""
    rings = [slice_ring(*g.parts[0][0].ready, (k * x, 4.35, 0), (k, lean, 0), .8) for _, k in SIDES]
    g.seam(rings, .035, .01, tone=tone, **o)


def Hoodie(F=None):
    """Oversized pullover: dropped shoulders, sleeves that gather, a proper hood."""
    F = F or form()
    rows = [(2.4, .66, .6, -.14), (2.75, .7, .6, -.13), (3.1, .75, .57, -.09), (3.7, .79, .53, -.05), (4.25, .82, .5, -.05), (4.6, .67, .4, 0), (4.95, .34, .3, .02)]
    field = boxy(rows, [(0, .27), (.5, .3), (1, .29), (1.5, .275), (2.1, .2)], F=F, ease=.08)
    v, f, _ = cloth(field, (-2.2, 2.2, -1.6), (2.2, 5.3, .9), [((0, 2.74, 0), (0, -1, 0)), NECK, *cuff_cut(1.88)], F,
                    lambda q: np.max([np.clip((q[:, 1] - 4.72) / .2, 0, 1), np.clip((2.79 - q[:, 1]) / .04, 0, 1), cuffs_in(q)], 0),
                    step=.06, frames=24, bend=2.5, stiff=18, mass=.35, extra=dict(arms=1.42, body=1.2, wide=1.03))
    g = Garment(clear(v, F), f, F, near=3600, far=720, hem=False)
    ribbed(g, F)
    a, ring = hood(g, F)
    armholes(g)
    # Front pocket: one piece, open at the slanted sides
    g.patch([(-.36, -.3), (.36, -.3), (.36, -.1), (.2, .24), (-.2, .24), (-.36, -.1)], (0, 3.12, -.6), (-1, 0, 0), lift=.035, tone=.97, step=.12, far=0)
    g.seam([[(k * .36, 2.85, -.8), (k * .36, 3.02, -.8), (k * .2, 3.36, -.8)] for _, k in SIDES], .02, .05, tone=.7)
    # Drawcords
    for k, low in ((-1, 3.98), (1, 3.88)):
        g.cord([(k * .1, 4.84, -.5), (k * .16, 4.6, -.7), (k * .16, 4.25, -.7), (k * .18, low + .06, -.7)], .02, "third")
        g.cord([(k * .18, low + .07, -.7), (k * .182, low, -.7), (k * .184, low - .07, -.7)], .03, "third", tone=.8)
    return g.parts, F


def show(parts, F, path, dyes, shots=None, skin=(176, 124, 92), extra=(), w=460, h_=560, samples=8):
    """Draws finished levels on the form, as they will be packed."""
    st.clear()
    st.lights()
    b = st.mesh("b", F.v, F.f)
    m = b.modifiers.new("s", "SUBSURF")
    m.levels = m.render_levels = 1
    st.paint(b, skin, .55)
    for k, p in enumerate(parts):
        v, f, n, tone, _ = p.levels[0]
        o = st.mesh(f"p{k}", v, f)
        o.data.normals_split_custom_set_from_vertices([tuple(x) for x in n])
        look = {"Fabric": (.92, .25), "SmoothPlastic": (.5, 0), "Leather": (.45, 0), "Rubber": (.7, 0), "Metal": (.35, 0)}.get(p.mat, (.8, 0))
        st.paint(o, dyes.get(p.role, (90, 90, 95)), look[0], tone, look[1], 1.0 if p.mat == "Metal" else 0)
    st.sheet(path, shots or st.around((0, 3.2, 0), 13, .9, (20, 70, 180), 72), w, h_, samples=samples)


def Skin(F=None):
    """The body itself, where clothes leave it bare."""
    F = F or form()
    import importlib
    try:
        neck = importlib.import_module("heads").NECK_CUT
        cut = lambda p: neck(p - [0, .2, 0])  # reaches up inside the head's neck, so a turned head opens no gap
    except (ImportError, AttributeError):
        cut = lambda p: p[:, 1] > 5.0
    v, f = F.v, np.array([t for q in F.f for t in ((q[0], q[1], q[2]), (q[0], q[2], q[3]))])
    ids, inv = np.unique(f.ravel(), return_inverse=True)
    v, f, w = v[ids], inv.reshape(-1, 3), F.w[ids]
    n = mk.normals(v, f)
    # Nobody sees the root of the neck; drawn in, it stays inside every collar
    low = np.clip((.1 - (v - NECK[0]) @ np.array(NECK[1])) / .1, 0, 1) * (v[:, 1] > 4.3)
    inside = np.mean([neck(v - [0, y, 0]) for y in (-.03, 0, .03, .06)], 0) if "neck" in locals() else 0
    v = v - n * (.04 * low + .055 * inside * (v[:, 1] > 4.3))[:, None]
    # a little redder where blood is near the surface
    tone = np.ones((len(v), 3)) * [.97, .95, .94]
    for s, _ in SIDES:
        for b, r in ((s + "Hand", .5), (s + "LowerLeg", .3)):
            warm = np.exp(-(np.linalg.norm(v - P[b], axis=1) / r) ** 2)[:, None]
            tone -= warm * [0, .05, .06]
    B = h.BONES.index
    arm = sum(w[:, B(s + x)] for s, _ in SIDES for x in ("UpperArm", "LowerArm", "Hand"))
    hand = sum(w[:, B(s + "Hand")] for s, _ in SIDES)
    leg = sum(w[:, B(s + x)] for s, _ in SIDES for x in ("UpperLeg", "LowerLeg", "Foot"))
    head = cut(v)
    mid = lambda x: x[f].mean(1)
    y = v[:, 1]
    up = np.max([ends(v, s + "UpperArm") * (v[:, 0] * k > .3) for s, k in SIDES], 0)
    fore = np.max([np.where(np.linalg.norm(v - P[s + "Hand"], axis=1) < 1.1, ends(v, s + "LowerArm"), -9) for s, _ in SIDES], 0)
    shin = np.max([np.where(v[:, 0] * k > 0, ends(v, s + "LowerLeg"), -9) for s, k in SIDES], 0)
    parts = []

    def give(on, near, far, when=None):
        ids, inv = np.unique(f[on].ravel(), return_inverse=True)
        o = {"when": when} if when else {}
        p = mk.Part(v[ids], inv.reshape(-1, 3), w[ids], "skin", "SmoothPlastic", tone=tone[ids], n=n[ids], **o)
        parts.append((p, near, far, False))
    give((np.linalg.norm(v[f].mean(1)[:, [0, 2]], axis=1) < .42) & (mid(y) > 4.45) & ~(mid(head.astype(float)) > .5), 420, 90)
    give((mid(arm) > .5) & (mid(up) > .35) & (mid(fore) < .8), 900, 130, "arms")
    give(mid(fore) > .72, 2200, 260, "hands")
    give((mid(leg) > .5) & (mid(y) < 2.1) & (mid(shin) < .75), 700, 130, "legs")
    return parts, F


LOOKS = {"Skin": {"skin": (196, 146, 112)}, "Hoodie": {"main": (92, 108, 94), "second": (80, 95, 82), "third": (222, 214, 196)}, "Jeans": {"main": (72, 88, 114), "second": (196, 142, 78)}}
LOW_WEAR = {"Jeans", "Chinos", "Cargos", "Shorts", "Track", "Race"}
