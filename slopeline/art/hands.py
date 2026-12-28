"""Gloves, cut over the relaxed hand of the body. Modelled on the left hand in the cutting pose."""
import sys
from kit import *

B = h.BONES.index
WRIST = "LeftHand"


def here(v):
    """To the hand's own space: wrist at 0, fingers down (-y), palm to +x, thumb to -z."""
    return (v - h.POSE_P[WRIST]) @ h.POSE_R[WRIST]


def there(q):
    return np.asarray(q, float) @ h.POSE_R[WRIST].T + h.POSE_P[WRIST]


_hand = {}


def hand():
    """The bare hand and wrist, subdivided: vertices in hand space, triangles, normals, finger chains."""
    if not _hand:
        F = g.form()
        fore = g.ends(F.v, "LeftLowerArm")
        near = (np.linalg.norm(F.v - h.POSE_P[WRIST], axis=1) < 1.1) & (F.w[:, B("LeftHand")] + F.w[:, B("LeftLowerArm")] > 0.5)
        ok = near & (fore > 0.6)
        faces = [q for q in F.f if ok[list(q)].all()]
        ids, inv = np.unique(np.array(faces).ravel(), return_inverse=True)
        o = st.mesh("hand", F.v[ids], inv.reshape(-1, 4).tolist())
        m = o.modifiers.new("s", "SUBSURF")
        m.levels = 1
        c.apply(o)
        v, f = mk.of(o)
        bpy.data.objects.remove(o)
        gr = h.base()[-1]
        chain = {}
        for k in range(1, 6):
            pts = []
            for j in range(1, 5):
                r = gr[f"joint-l-finger-{k}-{j}"]
                i = np.unique(np.concatenate([np.atleast_1d(x) for x in (np.arange(r[0], r[1] + 1) if len(r) == 2 and np.ndim(r[0]) == 0 else r)]))
                pts.append(F.all[i].mean(0))
            chain[k] = here(np.array(pts))
        q = here(v)
        _hand.update(q=q, f=f, n=mk.normals(q, f), chain=chain, fore=g.ends(v, "LeftLowerArm"))
    return _hand


def smooth(v, f, rounds, amount=0.5):
    return g.smooth_weights(v, f, v, rounds) if amount == 0.5 else v


def along_finger(q):
    """Which finger a point belongs to (0 for the palm) and how far along it is, counted in joints."""
    H = hand()
    best, who, how = np.full(len(q), 9.0), np.zeros(len(q), int), np.zeros(len(q))
    for k, p in H["chain"].items():
        for j in range(3):
            a, b = p[j], p[j + 1]
            t = ((q - a) @ (b - a)) / ((b - a) @ (b - a))
            t2 = np.clip(t, 0 if j else -0.6, 1.4 if j == 2 else 1)
            d = np.linalg.norm(q - a - t2[:, None] * (b - a), axis=1)
            win = d < best
            best[win], who[win], how[win] = d[win], k, j + t2[win]
    return who, how


def skin_piece(kit, s, near, far, name, role="skin"):
    H = hand()
    v, f, n = trim((H["q"], H["f"], H["n"]), s)
    kit.pair(there(v), f, "Hand", role, "SmoothPlastic", near * 2, far, n=n @ h.POSE_R[WRIST].T, tone=np.full(len(v), 0.96), rest=False, name=name)


def glove(kit, off, cuff, soft=3, puffs=(), folds=0.0):
    """The hand's surface pushed out: nails and tendons smoothed away, foam where asked."""
    H = hand()
    q, f, n = H["q"], H["f"], H["n"]
    s = q.copy()
    for _ in range(soft):
        s = g.smooth_weights(s, f, s, 1)
    n = mk.normals(s, f)
    grow = np.full(len(q), off)
    for at, r, high in puffs:
        d = np.linalg.norm((q - at) / r, axis=1)
        grow += high * np.clip(1 - d ** 2, 0, 1) ** 0.6
    out = s + (n * grow[:, None])
    # make up for what smoothing took from the fingers
    who, how = along_finger(q)
    lost = np.einsum("ij,ij->i", q - s, n)
    out += n * np.clip(lost, 0, 0.03)[:, None]
    if folds:
        crease = np.zeros(len(q))
        for j in (1.0, 2.0):
            crease += np.exp(-((how - j) / 0.13) ** 2) * (who > 0)
        out -= n * (crease * folds)[:, None]
    return (out, f, mk.normals(out, f)), who, how


def seen_from(mesh, way):
    return mesh[2] @ way


def ring_at(mesh, y, tilt=0.0, n=20, off=0.0):
    """A loop round the wrist at height y, just off the glove."""
    v = mesh[0]
    s = v[np.abs(v[:, 1] + tilt * v[:, 0] - y) < 0.03]
    mid = s.mean(0)
    a = np.arange(n) / n * 2 * np.pi
    ang = np.arctan2(s[:, 2] - mid[2], s[:, 0] - mid[0])
    r = np.hypot(s[:, 2] - mid[2], s[:, 0] - mid[0])
    rr = np.array([r[np.abs(np.angle(np.exp(1j * (ang - x)))) < 0.3].max(initial=0.05) for x in a])
    rr = (np.roll(rr, 1) + rr * 2 + np.roll(rr, -1)) / 4 + off
    p = np.c_[mid[0] + np.cos(a) * rr, np.zeros(n), mid[2] + np.sin(a) * rr]
    p[:, 1] = y - tilt * p[:, 0]
    return p, mid


def wrist_strap(kit, mesh, y, wide, role="main", tab=True, near=150):
    p, mid = ring_at(mesh, y, off=0.010)
    p = np.r_[p, p[:1]]
    out = p - mid
    out[:, 1] = 0
    v, f = tape(p, out, wide, 0.022)
    kit.pair(there(v), f, "Hand", role, "Fabric", 999, 40, rest=False)
    if tab:  # hook-and-loop end on the back of the wrist
        i = len(p) // 2
        q = p[i - 2:i + 2] + out[i - 2:i + 2] / np.linalg.norm(out[i - 2:i + 2], axis=1, keepdims=True) * 0.026
        v, f = band(q, out[i - 2:i + 2], wide * 0.8, 0.018, [(-1, -1), (-0.85, 1), (0.85, 1), (1, -1)])
        v, f, m = flat(v, f, 40)
        kit.pair(there(v), f, "Hand", "third", "Fabric", 80, 0, n=m @ h.POSE_R[WRIST].T, rest=False)


def puck(at, out, up, w, l, thick, lift=0.0, n=16, power=3.2):
    """A slab of hard plastic with a bevelled edge."""
    out = out / np.linalg.norm(out)
    x = np.cross(up, out)
    x /= np.linalg.norm(x)
    y = np.cross(out, x)
    a = np.arange(n) / n * 2 * np.pi
    k = (np.abs(np.cos(a)) ** power + np.abs(np.sin(a)) ** power) ** (-1 / power)
    loop = lambda s, o: at + out * (lift + o) + (np.cos(a) * k * w * s)[:, None] * x + (np.sin(a) * k * l * s)[:, None] * y
    v, f = loft([loop(1, -0.02), loop(1, thick - 0.014), loop(0.93, thick), ], True, (False, True))
    return flat(v, f, 38)


def patch_on(mesh, at, way, up, w, l, lift, n=18, power=3.0):
    """A rounded piece of hide lying on the surface, its edge turned down to it."""
    side = np.cross(up, way)
    t = np.linspace(0, 2 * np.pi, n, endpoint=False)
    k = (np.abs(np.cos(t)) ** power + np.abs(np.sin(t)) ** power) ** (-1 / power)
    p, m = touch(mesh, at, way)
    v = [p + m * lift]
    for size, high in ((0.55, lift), (0.96, lift), (1.0, -0.004)):
        for a, r in zip(t, k):
            p, m = touch(mesh, at + side * np.cos(a) * r * w * size + up * np.sin(a) * r * l * size, way)
            v.append(p + m * high)
    f = [(0, 1 + i, 1 + (i + 1) % n) for i in range(n)]
    for j in range(2):
        a, b = 1 + j * n, 1 + (j + 1) * n
        for i in range(n):
            q = (i + 1) % n
            f += [(a + i, b + i, b + q), (a + i, b + q, a + q)]
    v, f = np.array(v), np.array(f)
    if (mk.normals(v, f)[0] @ way) < 0:
        f = f[:, ::-1]
    return v, f


def pads(kit, list_, role, mat, near, **kw):
    v, f, n, k = [], [], [], 0
    for a, b, c_ in list_:
        v.append(a), f.append(b + k), n.append(c_)
        k += len(a)
    kit.pair(there(np.concatenate(v)), np.concatenate(f), "Hand", role, mat, near, 0 if near < 150 else 60, n=np.concatenate(n) @ h.POSE_R[WRIST].T, rest=False, **kw)


def touch(mesh, at, way):
    """First point of the glove met from outside along -way, with its normal."""
    v, f, n = mesh
    tree = mk.BVHTree.FromPolygons(v.tolist(), f.tolist())
    p, _, i, _ = tree.ray_cast(mk.Vector(at + way * 0.5), mk.Vector(-way), 1.0)
    p = np.array(p)
    near = np.linalg.norm(v - p, axis=1) < 0.05
    m = n[near].mean(0)
    return p, m / np.linalg.norm(m)


def lay(kit, mesh, s, role, mat, near, far, tone=None, hem=None):
    """Adds the part of the glove where every value in s is below 0, cut one line at a time."""
    s = np.stack(s, 1) if isinstance(s, (list, tuple)) else s[:, None]
    t = (np.c_[mesh[0], s], mesh[1], mesh[2])
    for k in range(s.shape[1]):
        t = trim(t, t[0][:, 3 + k])
    t = (t[0][:, :3], t[1], t[2])
    tn = None if tone is None else tone[cKDTree(mesh[0]).query(t[0])[1]]
    kit.pair(there(t[0]), t[1], "Hand", role, mat, near * 2, far, n=t[2] @ h.POSE_R[WRIST].T, tone=tn, rest=False, hem=hem or False)


def between(mesh):
    """Below 0 on the palm side: the seam runs along the sides of the fingers."""
    n = g.smooth_weights(mesh[2], mesh[1], mesh[2], 5)
    who, how = along_finger(mesh[0])
    way = np.tile([1.0, 0.1, 0.0], (len(who), 1))
    for k, p in hand()["chain"].items():
        for j in range(3):
            d = p[j + 1] - p[j]
            d = d / np.linalg.norm(d)
            pal = np.array([0.7, 0.0, 0.7] if k == 1 else [1.0, 0.35, 0.0])
            pal = pal - d * (pal @ d)
            way[(who == k) & (np.clip(how, 0, 2.99).astype(int) == j)] = pal / np.linalg.norm(pal)
    way = g.smooth_weights(mesh[0], mesh[1], way, 10)
    way /= np.linalg.norm(way, axis=1, keepdims=True)
    # The palm leather folds over the fingertips
    tip = g.smooth_weights(mesh[0], mesh[1], np.clip((how - 2.3) / 0.6, 0, 1)[:, None], 3)[:, 0]
    return -(n * way).sum(1) - 0.02 - 0.55 * tip


def simpler(mesh, count, *values):
    """Fewer triangles first, seams cut afterwards: both sides of a seam then share the same edge."""
    v, f = mk.fewer(mesh[0], mesh[1], count)
    v, f = prune(v, np.asarray(f))
    cols = [x[:, None] if x.ndim == 1 else x for x in values]
    n, *out = mk.onto(mesh[0], mesh[1], v, mesh[2], *cols)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    return (v, f, n), [o[:, 0] if x.ndim == 1 else o for o, x in zip(out, values)]


def Slide():
    kit = Kit()
    C = hand()["chain"]
    knuckles = [(C[k][0] + [-0.05, 0.0, 0], [0.09, 0.075, 0.05], 0.02) for k in (2, 3, 4, 5)]
    m, who, how = glove(kit, 0.021, 0, puffs=knuckles, folds=0.006)
    top = m[0][:, 1] - 0.085
    palm = between(m)
    tone = 1 - 0.12 * np.exp(-(palm / 0.18) ** 2)
    full = m
    m, (palm, top, tone) = simpler(m, 520, palm, top, tone)
    lay(kit, m, [palm, top], "second", "Leather", 900, 90, tone)
    lay(kit, m, [-palm, top], "main", "Fabric", 900, 100, tone, hem=dict(thick=0.02, deep=0.05, where=lambda p: here(p[None] * [np.sign(-p[0]), 1, 1])[0][1] > 0.04))
    m = full
    wrist_strap(kit, m, 0.035, 0.085)
    at, out = touch(m, np.array([0.02, -0.235, 0.055]), np.array([1.0, 0, 0]))
    big = puck(at, out, np.array([0, 1.0, 0]), 0.105, 0.115, 0.05, n=14)
    small = []
    for k, w, l in ((1, 0.036, 0.048), (2, 0.032, 0.04), (3, 0.032, 0.04)):
        a, b = C[k][2], C[k][3]
        way = np.array([0.55, 0.0, 0.8]) if k == 1 else np.array([0.35, 0.95, 0.0])
        way = way - (b - a) * (way @ (b - a)) / ((b - a) @ (b - a))
        way /= np.linalg.norm(way)
        p, _ = touch(m, a * 0.35 + b * 0.65, way)
        small.append(puck(p, way, b - a, w, l, 0.015, n=10, power=2.8))
    pads(kit, [big, *small], "third", "SmoothPlastic", 460)
    skin_piece(kit, np.maximum(0.045 - hand()["q"][:, 1], 0.7 - hand()["fore"]), 60, 20, "wrist")
    return kit


def Work():
    kit = Kit()
    m, who, how = glove(kit, 0.024, 0, soft=4, folds=0.009)
    v = m[0].copy()
    # Gathered at the wrist, then a short flared cuff
    y = v[:, 1]
    mid = v[np.abs(y - 0.02) < 0.05].mean(0)
    r = v - mid
    r[:, 1] = 0
    flare = 0.034 * np.clip((y - 0.02) / 0.12, 0, 1) - 0.012 * np.exp(-((y + 0.005) / 0.022) ** 2)
    ang = np.arctan2(r[:, 2], r[:, 0])
    flare += 0.005 * np.sin(ang * 9) * np.exp(-((y + 0.005) / 0.05) ** 2)
    v += r / np.maximum(np.linalg.norm(r, axis=1, keepdims=True), 1e-6) * flare[:, None] * (y > -0.12)[:, None]
    m = (v, m[1], mk.normals(v, m[1]))
    palm = between(m)
    seam = np.exp(-(palm / 0.1) ** 2)
    tone = (1 - 0.22 * seam) * (1 - 0.4 * np.exp(-((y + 0.005) / 0.014) ** 2))
    top = v[:, 1] - 0.13
    full = m
    m, (palm, top, tone) = simpler(m, 520, palm, top, tone)
    lay(kit, m, [palm, top], "main", "Leather", 900, 100, tone, hem=dict(thick=0.022, deep=0.07, where=lambda p: here(p[None] * [np.sign(-p[0]), 1, 1])[0][1] > 0.1))
    lay(kit, m, [-palm, top], "main", "Leather", 900, 100, tone * 0.97, hem=dict(thick=0.022, deep=0.07, where=lambda p: here(p[None] * [np.sign(-p[0]), 1, 1])[0][1] > 0.1))
    # A second hide over the palm
    H = hand()["chain"]
    m = full
    v2, f2 = patch_on(m, np.array([0.02, -0.235, 0.045]), np.array([1.0, 0, 0]), np.array([0, 1.0, 0]), 0.112, 0.118, 0.016)
    kit.pair(there(v2), f2, "Hand", "second", "Leather", 400, 0, rest=False)
    # Hem band and wrist gather
    p, mid2 = ring_at(m, 0.112, n=22, off=0.004)
    p = np.r_[p, p[:1]]
    out = p - mid2
    out[:, 1] = 0
    kit.pair(*(lambda a: (there(a[0]), a[1]))(ribbon(p, out, 0.03, 0.004)), "Hand", "second", "Fabric", 100, 30, rest=False)
    # Backs of the fingers: three rows of welted seams towards the wrist
    lines = []
    tree_v, tree_f, tree_n = m
    for k in (2, 3, 4):
        a = (H[k][0] + H[k + 1][0]) / 2 if k < 4 else (H[4][0] + H[5][0]) / 2
        q = np.linspace(a + [0, 0.02, 0], a * [1, 0.45, 0.72] + [0, 0.0, 0.0], 6)
        pts = [touch(m, x, np.array([-1.0, 0, 0])) for x in q]
        lines.append(ribbon(np.array([x[0] for x in pts]), np.array([x[1] for x in pts]), 0.012, 0.002, 0.007))
    v3, f3 = cat(*lines)
    kit.pair(there(v3), f3, "Hand", "main", "Leather", 130, 0, rest=False, tone=np.full(len(v3), 0.9))
    skin_piece(kit, np.maximum(0.09 - hand()["q"][:, 1], 0.7 - hand()["fore"]), 50, 20, "wrist")
    return kit


def slot2_(a, b, ha, hb, r):
    x, y = np.abs(a) - ha + r, np.abs(b) - hb + r
    return np.hypot(np.maximum(x, 0), np.maximum(y, 0)) + np.minimum(np.maximum(x, y), 0) - r


def Knit():
    kit = Kit()
    m, who, how = glove(kit, 0.018, 0, soft=2)
    H = hand()
    # Fingers end after the first joint, the thumb a little later
    end = np.where(who == 1, how - 1.55, how - 0.98)
    end = np.where(who > 0, end * 0.3, -0.3)
    end = g.smooth_weights(m[0], m[1], end[:, None], 2)[:, 0]
    top = m[0][:, 1] - 0.10
    # Ribbing: fine on the hand, deep at the wrist
    y = m[0][:, 1]
    wr = m[0][np.abs(y) < 0.05].mean(0)
    ang = np.arctan2(m[0][:, 2] - wr[2], m[0][:, 0] - wr[0])
    tone = np.where(y > -0.06, 0.86 + 0.14 * np.cos(ang * 22), 0.95 + 0.05 * np.cos(m[0][:, 2] * 2 * np.pi / 0.03))
    tone = tone * (1 - 0.18 * np.exp(-((y + 0.06) / 0.012) ** 2))
    tone = tone * (1 - 0.15 * np.exp(-((end + 0.035) / 0.01) ** 2))
    full = m
    m, (end, top, y, tone) = simpler(m, 450, end, top, y, tone)
    lay(kit, m, [end, top, y + 0.052], "main", "Fabric", 900, 130, tone, hem=dict(thick=0.018, deep=0.03))
    # Ribbed cuff
    n = 32
    rib = np.where(np.arange(n) % 2 == 0, 0.007, -0.003)
    rings, tn = [], []
    for y0, off, t0 in ((-0.066, -0.02, 0.7), (-0.05, -0.006, 1), (0.0, -0.001, 1), (0.05, 0.001, 1), (0.098, 0.006, 1), (0.1, -0.012, 0.5), (0.05, -0.014, 0.35)):
        p, mid = ring_at(full, min(y0, 0.09), n=n)
        d = p - mid
        d[:, 1] = 0
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        p = p + d * (off + rib)[:, None]
        p[:, 1] = y0
        rings.append(p)
        tn.append(t0 * np.where(rib > 0, 1, 0.66))
    v, f = loft(rings, True)
    kit.pair(there(v), f, "Hand", "main", "Fabric", 900, 50, tone=np.concatenate(tn), rest=False)
    who2, how2 = who, how
    s = np.where(who2 == 1, 1.35 - how2, 0.8 - how2)
    s = np.where(who2 > 0, s, 1.0)
    skin_piece(kit, g.smooth_weights(H["q"], H["f"], s[:, None], 2)[:, 0], 230, 90, "fingers")
    skin_piece(kit, np.maximum(0.06 - H["q"][:, 1], 0.7 - H["fore"]), 50, 20, "wrist")
    # Woven label at the wrist
    p, mid = ring_at(full, 0.03, n=20, off=0.013)
    i = 10
    out = p[i - 1:i + 2] - mid
    out[:, 1] = 0
    v, f = band(p[i - 1:i + 2], out, 0.045, 0.008, [(-1, -1), (-1, 1), (1, 1), (1, -1)])
    v, f, n = flat(v, f, 40)
    kit.pair(there(v), f, "Hand", "second", "Fabric", 60, 0, n=n @ h.POSE_R[WRIST].T, rest=False)
    return kit


def show_hands(name, kit, level=0, dyes=None):
    F = g.form()
    c_ = there(np.array([0.08, -0.25, 0.04]))
    R = h.POSE_R[WRIST]
    eye = lambda *d: tuple(c_ + R @ np.array(d, float))
    shots = [(eye(2.8, 0.3, 0.2), tuple(c_), 110), (eye(-2.8, 0.3, 0.2), tuple(c_), 110), (eye(-1.6, 0.5, -2.3), tuple(c_), 110),
             (eye(1.6, -0.9, 2.2), tuple(c_), 110), (eye(1.9, 0.6, -2.0), tuple(c_), 110), ((-3.4, 4.6, -6.0), (-0.6, 3.6, -0.5), 90)]
    skin = lambda p, w: p[1] > 2.3 and (np.linalg.norm(p * [-np.sign(p[0]), 1, 1] - h.POSE_P[WRIST]) > 1.1 or g.ends((p * [-np.sign(p[0]), 1, 1])[None], "LeftLowerArm")[0] < 0.74)
    show(kit, f"{os.environ['S']}/art/gear_{name}.png", shots, F, skin, dyes, level=level, samples=12)


ALL = {k: globals()[k] for k in ("Slide", "Work", "Knit")}

if __name__ == "__main__":
    import time
    os.environ["ART_FROM"] = "art/hands.py"
    for name in sys.argv[1:] or list(ALL):
        t = time.time()
        st.clear()
        kit = finish(ALL[name](), reach=0.3)
        print(name, tris(kit), tris(kit, 1), [(p.role, p.mat, len(p.levels[0][1]), p.opts.get("name")) for p in kit])
        if "KEEP" in os.environ:
            mk.pack(name, kit, OUT)
        print("made", round(time.time() - t, 1))
        show_hands(name, kit)
        print("shown", round(time.time() - t, 1))
