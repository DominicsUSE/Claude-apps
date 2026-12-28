"""Bags. Cut to sit on somebody in a hoodie, hung from straps that go where straps go."""
import sys
from kit import *
from hats import slot2, _boxy
from scipy.ndimage import gaussian_filter as blur

B = h.BONES.index
CACHE = os.path.join(os.environ.get("S", "/tmp"), "arttry/torso.npz")
_t = {}


def hoodie():
    """The hoodie of garments.py as a surface to rest on, simulated once and kept beside the renders."""
    if "h" not in _t:
        if not os.path.exists(CACHE):
            parts, _ = g.Hoodie()
            parts = [q[0] for q in parts]
            count = np.cumsum([0] + [len(p.v) for p in parts])
            np.savez(CACHE, v=np.concatenate([p.v for p in parts]), n=np.concatenate([p.n for p in parts]),
                     f=np.concatenate([p.f + k for p, k in zip(parts, count)]), tag=np.repeat(np.arange(len(parts)), np.diff(count)))
        d = np.load(CACHE)
        _t["h"] = d["v"], d["f"], d["n"]
        _t["tag"] = d["tag"]
    return _t["h"]


class Mesh(Block):
    """Signed distance to a mesh, looked up from a grid."""

    def __init__(self, v, n, low, high, step=0.02, soft=0.7):
        tree = cKDTree(v), n
        self.low, self.step = np.asarray(low, float), step
        size = np.ceil((np.asarray(high) - self.low) / step).astype(int) + 1
        q = np.stack(np.meshgrid(*[np.arange(s) for s in size], indexing="ij"), -1).reshape(-1, 3) * step + self.low
        d, i = tree[0].query(q)
        plane = np.einsum("ij,ij->i", q - v[i], n[i])
        near = np.clip((d - 0.03) / 0.04, 0, 1)
        self.d = blur((plane * (1 - near) + np.sign(plane) * d * near).reshape(size), soft)


def torso():
    """Outside of a dressed upper body. The inside of sleeves and neck does not matter here."""
    if "t" not in _t:
        v, f, n = hoodie()
        bare = np.isin(_t["tag"], (0, 3, 6))  # body, hem and front pocket; the hood falls over the bag by itself
        m = Mesh(v[bare], n[bare], (-1.35, 2.3, -0.95), (1.35, 5.15, 0.9), 0.025, 1.0)
        rows = [(2.5, .62, .46, -.09), (2.75, .66, .47, -.07), (3.1, .68, .46, -.05), (3.7, .70, .45, -.06), (4.25, .72, .45, -.06), (4.6, .60, .36, 0), (4.95, .30, .26, .02)]
        grid = np.stack(np.meshgrid(*[np.arange(s) for s in m.d.shape], indexing="ij"), -1).reshape(-1, 3) * m.step + m.low
        core = c.trunk(grid, rows).reshape(m.d.shape)
        # Straps are pulled tight at the sides, where arms hang; the game presses the cloth in under them
        side = np.clip((np.abs(grid[:, 0]) - .42) / .28, 0, 1).reshape(m.d.shape)
        m.d = c.smin(m.d + .11 * side * side * (3 - 2 * side), core, 0.06)
        _t["t"] = m
    return _t["t"]


def press(line, off, rounds=60, hold=None):
    """Lets a line sink or rise until it lies `off` above the clothes."""
    T = torso()
    p = np.array(line, float)
    for _ in range(rounds):
        n = grad(T, p, 0.012)
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        step = n * np.clip(T(p) - off, -0.04, 0.04)[:, None] * 0.6
        if hold is not None:
            step *= hold[:, None]
        p -= step
        p[1:-1] = p[1:-1] * 0.6 + (p[:-2] + p[2:]) * 0.2
    # Stretched tight it spans hollows, but it never cuts into the cloth
    for _ in range(12):
        n = grad(T, p, 0.012)
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        out = np.clip(off * 0.9 - T(p), 0, 0.03)[:, None]
        p += n * (out if hold is None else out * hold[:, None])
    n = grad(T, p, 0.03)
    return p, n / np.linalg.norm(n, axis=1, keepdims=True)


PADDED = [(-1, -0.8), (-1, 0.2), (-0.86, 0.9), (0.86, 0.9), (1, 0.2), (1, -0.8)]
WEB = [(-1, -0.6), (-1, 1), (1, 1), (1, -0.6)]


def mirrored(v, f, n=None):
    n = mk.normals(v, f) if n is None else n
    k = len(v)
    return np.r_[v, v * FLIP], np.r_[f, f[:, ::-1] + k], np.r_[n, n * FLIP]


def wall(field, step, low, high, soft):
    """The bag as a mesh with folds: the pattern pushed out by what is inside, sagging a little."""
    v, f, n = surf(field, low, high, step, snap=1)
    return v, f


def inflate(field, low, high, back, press_=1.2, frames=22, size=0.045, grow=0.05, gravity=0.6, stiff=12):
    """Blows a cloth bag up from a flat-sided pattern so it creases at its seams. back(p): how firmly the back is held."""
    F = g.form()
    v, f = c.solid(field, low, high, size)
    o = c.tidy(v, f, 2, size)
    p = c.coords(o)
    o = c.drape(o, F, frames=frames, pin=back(p), grow=grow, stiff=stiff, bend=0.6, mass=0.25, gravity=gravity, press=press_, gap_=0.01)
    v, f = mk.of(o)
    bpy.data.objects.remove(o)
    v = g.smooth_weights(v, f, v, 1)
    n = mk.normals(v, f)
    if ((v - v.mean(0)) * n).sum() < 0:
        f, n = f[:, ::-1], -n
    return v, f, n


def box(q, at, half, r):
    x = np.abs(q - at) - np.asarray(half) + r
    return np.linalg.norm(np.maximum(x, 0), axis=1) + np.minimum(x.max(1), 0) - r


def zip_(kit, S, pts, bone, wide=0.05, n=22, pull=None, off=0.004, near=(80, 60)):
    """Tape, teeth and a slider with its pull, laid on surface S through pts."""
    p, m = settle(S, curve(pts, n), off)
    kit.add(*ribbon(p, m, wide, 0.0, 0.0), bone, "third", "Fabric", near[0], 0, fixed="1F2023")
    kit.add(*ribbon(p, m, wide * 0.34, 0.004, 0.008), bone, "third", "Metal", near[1] + 40, 0, fixed="55585C")
    if pull is not None:
        i = int(pull * (n - 1))
        i = min(max(i, 1), n - 2)
        t = (p[i + 1] - p[i - 1]) / np.linalg.norm(p[i + 1] - p[i - 1])
        vs = [_boxy(np.array([p[i] - t * 0.022, p[i] + t * 0.022]) + m[i] * 0.02, m[i], 0.036, 0.02)]
        down_ = np.array([0, -1.0, 0]) - m[i] * -m[i][1] * 1.0
        down_ = down_ - m[i] * (down_ @ m[i])
        down_ /= max(np.linalg.norm(down_), 1e-6)
        a = p[i] + m[i] * 0.03
        vs.append(_boxy(np.array([a, a + down_ * 0.04 + m[i] * 0.004]), m[i], 0.014, 0.008))
        vs.append(_boxy(np.array([a + down_ * 0.035 + m[i] * 0.004, a + down_ * 0.115 + m[i] * 0.002]), m[i], 0.026, 0.016))
        v, f = cat(*vs)
        v, f, k = flat(v, f, 40)
        kit.add(v, f, bone, "second", "SmoothPlastic", 80, 0, n=k, fixed="2B2D31")


def buckle(kit, at, along, up, wide, bone, near=70):
    """Side-release buckle: body, two prongs' shoulders, and the bar the webbing turns round."""
    along = along / np.linalg.norm(along)
    vs = [_boxy(np.array([at - along * 0.055, at + along * 0.01]), up, wide * 1.3, 0.036), _boxy(np.array([at + along * 0.018, at + along * 0.06]), up, wide * 1.18, 0.03)]
    v, f = cat(*vs)
    v, f, n = flat(v, f, 40)
    kit.add(v, f, bone, "third", "SmoothPlastic", near, 0, n=n, fixed="1D1F22")


def ladder(at, along, up, wide):
    along = along / np.linalg.norm(along)
    v, f = cat(_boxy(np.array([at - along * 0.034, at - along * 0.012]), up, wide * 1.3, 0.03), _boxy(np.array([at + along * 0.008, at + along * 0.03]), up, wide * 1.3, 0.036))
    return v, f


def patch(S, region, low, high, step=0.016, r=0.012, at=None):
    """A layer sewn to surface S where region is below 0, from low to high above it."""
    hi = high if callable(high) else (lambda q: high)
    field = lambda q: smax(np.maximum(S(q) - hi(q), low - S(q)), region(q), r)
    m = surf(field, *at, step)
    return trim(m, (low + 0.006) - S(m[0]))


def Daypack():
    kit = Kit()
    T = torso()
    bone = "UpperTorso"
    DROP = np.array([0, -0.09, 0])  # drawn a little high, hung a little lower
    low, high = np.array([-0.62, 3.05, 0.2]), np.array([0.62, 4.95, 1.25])

    def sack(q):
        """Pattern: narrower at the top, deepest a third of the way up."""
        t = np.clip((q[:, 1] - 3.28) / 1.32, 0, 1)
        half = np.interp(t, [0, 0.3, 0.8, 1], [0.40, 0.425, 0.385, 0.33])
        deep = np.interp(t, [0, 0.25, 0.7, 1], [0.215, 0.245, 0.195, 0.13])
        deep = deep + 0.045  # reaches into the hollow of the back, where the clothes cut it off
        x = np.stack([np.abs(q[:, 0]) / half * 0.4, (q[:, 1] - 3.94) / 0.66 * 0.66, (q[:, 2] - 0.38 - deep) / deep * 0.22], 1)
        k = np.abs(x) - [0.4, 0.66, 0.22] + 0.13
        d = np.linalg.norm(np.maximum(k, 0), axis=1) + np.minimum(k.max(1), 0) - 0.13
        return smax(d, 0.012 - T(q + DROP), 0.03)
    v, f, n = inflate(sack, low, high, lambda p: np.clip(0.95 - np.clip(p[:, 2] - 0.50, 0, 1) * 7, 0.0, 1) + 0.25 * (p[:, 1] < 3.36), press_=1.6)
    S = Mesh(v, n, low - 0.1, high + 0.1, 0.02, 0.8)
    zone = (low - 0.05, high + 0.05)
    front = lambda q: q[:, 2] > 0.62
    # Reinforced bottom
    foot = lambda q: q[:, 1] - 3.50 - 0.02 * np.cos(q[:, 0] * 5)
    base = patch(S, foot, -0.006, 0.014, 0.02, at=zone)
    kit.add(base[0], base[1], bone, "second", "Leather", 190, 40, n=base[2])
    # Front pocket: gusseted, fuller at the bottom
    pocket = lambda q: np.where(front(q), slot2(q[:, 0], q[:, 1] - 3.735, 0.30, 0.235, 0.09), 9)
    fat = lambda q: 0.105 * np.clip(-pocket(q) / 0.10, 0, 1) ** 0.55 * np.interp(q[:, 1], [3.5, 3.65, 3.97], [1, 1, 0.7])
    m = patch(S, pocket, -0.01, fat, 0.018, 0.012, zone)
    P = Mesh(m[0], m[2], low - 0.1, high + 0.1, 0.02, 0.6)
    rest = trim((v, f, n), -0.035 - foot(v))
    rest = trim(rest, -0.03 - pocket(rest[0]))
    kit.add(rest[0], rest[1], bone, "main", "Fabric", 560, 150, n=rest[2])
    kit.add(m[0], m[1], bone, "main", "Fabric", 260, 50, n=m[2], tone=np.full(len(m[0]), 0.97))
    out = lambda q: np.minimum(S(q), P(q))
    zp = [(-0.255, 3.80, 1.05), (-0.235, 3.90, 1.05), (-0.15, 3.925, 1.08), (0, 3.93, 1.08), (0.15, 3.925, 1.08), (0.235, 3.90, 1.05), (0.255, 3.80, 1.05)]
    zip_(kit, P, zp, bone, 0.045, 16, 0.82)
    # Main zip over the top, down to the pockets on both sides
    zs = lambda y: np.interp(y, [3.9, 4.3, 4.55], [0.74, 0.70, 0.64])
    arch = [(-0.50, 3.95, 0.74), (-0.50, 4.25, 0.71), (-0.42, 4.53, 0.66), (-0.2, 4.70, 0.63), (0, 4.73, 0.62), (0.2, 4.70, 0.63), (0.42, 4.53, 0.66), (0.50, 4.25, 0.71), (0.50, 3.95, 0.74)]
    zip_(kit, S, arch, bone, 0.055, 26, 0.6, off=0.010)
    # Piping where the front panel meets the sides
    pipe = [(-0.47, 3.30, 0.86), (-0.47, 3.7, 0.90), (-0.44, 4.15, 0.84), (-0.36, 4.47, 0.75), (-0.18, 4.60, 0.72), (0, 4.63, 0.71)]
    p, nn = settle(S, curve(pipe, 16), 0.006)
    p[-1, 0] = nn[-1, 0] = 0  # the two halves meet in the middle
    v1, f1, n1 = mirrored(*band(p, nn, 0.022, 0.022, [(-1, -0.6), (0, 1), (1, -0.6)], (False, False)))
    kit.add(v1, f1, bone, "second", "Fabric", 190, 0, n=n1)
    # Side pockets: stretch cloth with a bound edge
    sides = lambda q: np.maximum(np.maximum(q[:, 1] - 3.86 - 0.25 * (q[:, 2] - 0.65), 3.36 - q[:, 1]), np.maximum(np.abs(q[:, 2] - 0.67) - 0.17, 0.30 - np.abs(q[:, 0])))
    bulge = lambda q: 0.012 + 0.05 * np.clip(-sides(q) / 0.12, 0, 1) ** 0.7
    m = patch(S, sides, -0.004, bulge, 0.018, 0.014, zone)
    kit.add(m[0], m[1], bone, "second", "Fabric", 200, 40, n=m[2], tone=np.full(len(m[0]), 0.82))
    # Haul loop
    p = curve([(-0.085, 4.60, 0.50), (-0.08, 4.72, 0.50), (0, 4.765, 0.50), (0.08, 4.72, 0.50), (0.085, 4.60, 0.50)], 9)
    v1, f1 = band(p, np.cross(np.gradient(p, axis=0), [0, 0, 1.0]), 0.06, 0.022, WEB, (False, False))
    kit.add(v1, f1, bone, "second", "Fabric", 70, 0)
    for part in kit:
        part.v = part.v + DROP
    # Shoulder straps: foam from the top of the back panel to the chest, webbing on round to the bottom corner
    path = [(-0.20, 4.47, 0.55), (-0.25, 4.70, 0.47), (-0.295, 4.93, 0.18), (-0.325, 4.93, -0.16), (-0.36, 4.70, -0.42), (-0.41, 4.40, -0.55), (-0.47, 4.10, -0.58), (-0.55, 3.86, -0.52)]
    line = curve(path, 17)
    hold = np.clip(np.arange(17) / 3, 0, 1)
    p, nn = press(line, 0.030, hold=hold)
    lean = np.clip(1 - np.arange(17) / 4.5, 0, 1)[:, None]
    nn = nn * (1 - lean) + np.array([0, 0.63, 0.78]) * lean
    nn /= np.linalg.norm(nn, axis=1, keepdims=True)
    wide = np.interp(np.arange(17), [0, 3, 10, 15, 16], [0.15, 0.17, 0.165, 0.13, 0.10])
    v1, f1, n1 = mirrored(*band(p, nn, wide, 0.052, PADDED))
    kit.add(v1, f1, bone, "main", "Fabric", 420, 90, n=n1, tone=np.full(len(v1), 0.94))
    edge = []
    t_, s_, u_ = frame(p, nn)
    for k in (-1, 1):
        edge.append(ribbon(p[1:-1] + s_[1:-1] * k * wide[1:-1, None] * 0.40 + u_[1:-1] * 0.026, nn[1:-1], 0.010))
    v1, f1, n1 = mirrored(*cat(*edge))
    kit.add(v1, f1, bone, "second", "Fabric", 120, 0, n=n1)
    end, way = p[-1], p[-1] - p[-2]
    lower = curve([end, (-0.68, 3.66, -0.34), (-0.80, 3.52, 0.0), (-0.70, 3.38, 0.34), (-0.40, 3.30, 0.56)], 12)
    hold = np.ones(12)
    hold[0] = hold[-1] = 0
    q, qn = press(lower, 0.030, hold=hold)
    v1, f1, n1 = mirrored(*tape(q, qn, 0.066, 0.012))
    kit.add(v1, f1, bone, "third", "Fabric", 200, 50, n=n1, fixed="26282C")
    v1, f1 = ladder(end + nn[-1] * 0.012, way, nn[-1], 0.066)
    v1, f1, n1 = flat(v1, f1, 40)
    v1, f1, n1 = mirrored(v1, f1, n1)
    kit.add(v1, f1, bone, "third", "SmoothPlastic", 100, 0, n=n1, fixed="1D1F22")
    # Loose end of the webbing hanging from the adjuster
    tail = curve([end + nn[-1] * 0.03, end + nn[-1] * 0.045 + [0.0, -0.10, 0], end + nn[-1] * 0.03 + [0.02, -0.26, 0.02]], 5)
    v1, f1, n1 = mirrored(*band(tail, nn[-1], 0.06, 0.010, WEB, (False, True)))
    kit.add(v1, f1, bone, "third", "Fabric", 80, 0, n=n1, fixed="26282C")
    # Sternum strap: joins the two
    i = 11
    a = p[i] + nn[i] * 0.03
    chest = curve([a, (a * [0.45, 1, 1]) + [0, -0.012, -0.03], (0, a[1] - 0.016, a[2] - 0.035), (a * [-0.45, 1, 1]) + [0, -0.012, -0.03], a * FLIP], 9)
    q, qn = press(chest, 0.05, 14, np.r_[0, np.ones(7), 0])
    kit.add(*tape(q, qn, 0.045, 0.012), bone, "third", "Fabric", 70, 0, fixed="26282C")
    buckle(kit, q[4] + qn[4] * 0.01, np.array([1.0, 0, 0]), qn[4], 0.05, bone)
    return kit


def HipBag():
    kit = Kit()
    T = torso()
    bone = "LowerTorso"
    low, high = np.array([-0.75, 2.75, 0.1]), np.array([0.75, 3.6, 1.0])
    Y = 3.13
    unroll = lambda q: np.arctan2(q[:, 0], q[:, 2] + 0.35) * 0.80

    def shape(q, grow=0.0):
        return np.where(q[:, 2] > 0, slot2(unroll(q), q[:, 1] - Y - 0.03 * np.abs(unroll(q)) ** 2, 0.46 + grow, 0.205 + grow, 0.17 + grow), 9.0)

    def sack(q):
        e = np.clip(-shape(q) / 0.17, 0, 1)
        fat = 0.02 + 0.24 * e ** 0.5 * np.interp(q[:, 1], [2.95, 3.05, 3.33], [0.95, 1, 0.72])
        return smax(np.maximum(T(q) - fat, 0.012 - T(q)), shape(q), 0.03)
    v, f, n = inflate(sack, low, high, lambda p: np.clip(1 - np.clip(T(p) - 0.05, 0, 1) * 9, 0, 1), press_=1.0, size=0.036, frames=18, grow=0.04, gravity=0.4)
    S = Mesh(v, n, low - 0.1, high + 0.1, 0.018, 0.7)
    zone = (low - 0.05, high + 0.05)
    # Front pocket, low and wide
    pocket = lambda q: np.where(T(q) > 0.08, slot2(unroll(q), q[:, 1] - Y + 0.055, 0.27, 0.105, 0.07), 9)
    fat = lambda q: 0.055 * np.clip(-pocket(q) / 0.06, 0, 1) ** 0.6
    m = patch(S, pocket, -0.01, fat, 0.014, 0.01, zone)
    P = Mesh(m[0], m[2], low - 0.1, high + 0.1, 0.018, 0.5)
    rest = trim((v, f, n), -0.025 - pocket(v))
    kit.add(rest[0], rest[1], bone, "main", "Fabric", 480, 120, n=rest[2])
    kit.add(m[0], m[1], bone, "second", "Fabric", 240, 50, n=m[2])
    R = lambda a, y, r: (np.sin(a / 0.8) * r, y, np.cos(a / 0.8) * r - 0.35)
    zip_(kit, P, [R(a, Y + 0.022, 1.12) for a in (-0.23, -0.12, 0, 0.12, 0.23)], bone, 0.04, 11, 0.15)
    zip_(kit, S, [R(a, Y + 0.115 + 0.02 * (1 - (a / 0.38) ** 2), 1.0 if abs(a) > 0.3 else 1.05) for a in (-0.38, -0.25, -0.1, 0.1, 0.25, 0.38)], bone, 0.05, 18, 0.84)
    # Wings that hug the hips, then webbing to a buckle in front
    ring_ = lambda a, y: np.c_[np.sin(a) * 0.95, y, np.cos(a) * 0.85]
    a = np.linspace(26, 92, 9) * D_
    p, nn = press(ring_(a, Y + np.linspace(0, 0.03, 9)), 0.026)
    wide = np.interp(np.arange(9), [0, 2, 8], [0.30, 0.25, 0.10])
    v1, f1, n1 = mirrored(*band(p, nn, wide, 0.04, PADDED))
    kit.add(v1, f1, bone, "main", "Fabric", 200, 50, n=n1, tone=np.full(len(v1), 0.92))
    a = np.linspace(86, 180, 12) * D_
    p, nn = press(ring_(a, Y + 0.03 - 0.05 * np.clip((a - 1.5) / 1.6, 0, 1)), 0.034)
    v1, f1, n1 = mirrored(*tape(p, nn, 0.085, 0.014))
    kit.add(v1, f1, bone, "third", "Fabric", 200, 60, n=n1, fixed="26282C")
    buckle(kit, p[-1] + nn[-1] * 0.014, np.array([1.0, 0, 0]), nn[-1], 0.09, bone, 90)
    k = 8
    t = np.array([p[k], p[k + 1], p[k + 2]]) + nn[k:k + 3] * 0.016
    v1, f1 = ladder(p[k] + nn[k] * 0.008, p[k + 1] - p[k], nn[k], 0.085)
    v1, f1, n1 = flat(v1, f1, 40)
    kit.add(v1, f1, bone, "third", "SmoothPlastic", 60, 0, n=n1, fixed="1D1F22")
    tail = curve([p[k] + nn[k] * 0.02, p[k] + nn[k] * 0.035 + [0.05, -0.08, 0], p[k] + nn[k] * 0.02 + [0.06, -0.22, 0.01]], 5)
    kit.add(*band(tail, nn[k], 0.075, 0.010, WEB, (False, True)), bone, "third", "Fabric", 40, 0, fixed="26282C")
    return kit


D_ = np.pi / 180


def Sling():
    kit = Kit()
    T = torso()
    bone = "UpperTorso"
    # The bag lies across the back, along a line from the right shoulder to the left hip
    a, b = np.array([0.33, 4.93]), np.array([-0.78, 3.42])
    way = (b - a) / np.linalg.norm(b - a)
    over = np.array([-way[1], way[0]])
    at = np.array([-0.10, 4.09])
    low, high = np.array([-0.75, 3.35, 0.15]), np.array([0.6, 4.85, 1.0])

    def uv(q):
        d = q[:, :2] - at
        return d @ way, d @ over

    def shape(q):
        u, w = uv(q)
        half = np.interp(u, [-0.56, -0.2, 0.3, 0.55], [0.14, 0.25, 0.275, 0.22])
        return np.where(q[:, 2] > 0, slot2(u, w / half * 0.26, 0.56, 0.26, 0.15), 9.0)

    def sack(q):
        e = np.clip(-shape(q) / 0.13, 0, 1)
        fat = 0.02 + 0.27 * e ** 0.5 * np.interp(uv(q)[0], [-0.5, -0.1, 0.3], [0.55, 0.95, 1])
        return smax(np.maximum(T(q) - fat, 0.012 - T(q)), shape(q), 0.03)
    v, f, n = inflate(sack, low, high, lambda p: np.clip(1 - np.clip(T(p) - 0.05, 0, 1) * 9, 0, 1), press_=1.0, size=0.038, frames=18, grow=0.04, gravity=0.4)
    S = Mesh(v, n, low - 0.1, high + 0.1, 0.018, 0.7)
    zone = (low - 0.05, high + 0.05)
    P3 = lambda u, w, z=1.0: (*(at + way * u + over * w), z)

    def pocket(q):
        u, w = uv(q)
        return np.where(T(q) > 0.08, slot2(u - 0.16, w, 0.26, 0.18, 0.08), 9)
    fat = lambda q: 0.05 * np.clip(-pocket(q) / 0.06, 0, 1) ** 0.6
    m = patch(S, pocket, -0.01, fat, 0.015, 0.01, zone)
    P = Mesh(m[0], m[2], low - 0.1, high + 0.1, 0.018, 0.5)
    rest = trim((v, f, n), -0.025 - pocket(v))
    kit.add(rest[0], rest[1], bone, "main", "Fabric", 480, 120, n=rest[2])
    kit.add(m[0], m[1], bone, "second", "Fabric", 230, 50, n=m[2])
    zip_(kit, P, [P3(-0.03, -0.135, 0.765), P3(-0.035, 0.0, 0.80), P3(-0.03, 0.135, 0.80)], bone, 0.04, 9, 0.8, off=0.008)
    zip_(kit, S, [P3(0.38, -0.235, 0.7), P3(0.1, -0.245, 0.72), P3(-0.2, -0.21, 0.7), P3(-0.43, -0.11, 0.66), P3(-0.48, 0.0, 0.64), P3(-0.43, 0.11, 0.66), P3(-0.2, 0.21, 0.7)], bone, 0.05, 20, 0.3)
    # One strap all the way round: padded over the shoulder, webbing below
    mid = np.array([-0.20, 4.18, -0.05])
    d3, z3 = np.array([*way, 0]), np.array([0, 0, 1.0])

    def round_(t0, t1, n_, off):
        """From behind the shoulder (t 0) over it and down the front to the hip (t 1) and back."""
        t = np.linspace(t0, t1, n_)
        ray = -np.cos(t)[:, None] * d3 + (np.sin(t) * -1)[:, None] * z3
        r = np.full(n_, 1.9)
        for _ in range(90):
            r -= np.clip(T(mid + ray * r[:, None]) - off, -0.05, 0.05) * 0.8
        p = mid + ray * r[:, None]
        for _ in range(3):
            p[1:-1] = p[1:-1] * 0.5 + (p[:-2] + p[2:]) * 0.25
        for _ in range(12):
            p += ray * np.clip(off * 0.9 - T(p), 0, 0.03)[:, None]
        nn = grad(T, p, 0.03)
        return p, nn / np.linalg.norm(nn, axis=1, keepdims=True)
    p, nn = round_(-0.9, 1.35, 17, 0.032)
    wide = np.interp(np.arange(17), [0, 3, 12, 16], [0.15, 0.185, 0.175, 0.10])
    v1, f1 = band(p, nn, wide, 0.05, PADDED)
    kit.add(v1, f1, bone, "main", "Fabric", 220, 60, tone=np.full(len(v1), 0.93))
    _, s_, u_ = frame(p, nn)
    v1, f1 = cat(*[ribbon(p[1:-1] + s_[1:-1] * k * wide[1:-1, None] * 0.4 + u_[1:-1] * 0.026, nn[1:-1], 0.010) for k in (-1, 1)])
    kit.add(v1, f1, bone, "second", "Fabric", 60, 0)
    q, qn = round_(1.30, 4.15, 18, 0.032)
    kit.add(*tape(q, qn, 0.085, 0.013), bone, "third", "Fabric", 130, 40, fixed="26282C")
    buckle(kit, q[2] + qn[2] * 0.014, q[3] - q[1], qn[2], 0.088, bone, 90)
    v1, f1 = ladder(p[-1] + nn[-1] * 0.012, p[-1] - p[-2], nn[-1], 0.085)
    v1, f1, n1 = flat(v1, f1, 40)
    kit.add(v1, f1, bone, "third", "SmoothPlastic", 60, 0, n=n1, fixed="1D1F22")
    tail = curve([p[-1] + nn[-1] * 0.03, p[-1] + nn[-1] * 0.05 + [0.01, -0.09, 0], p[-1] + nn[-1] * 0.03 + [0.02, -0.24, 0.0]], 5)
    kit.add(*band(tail, nn[-1], 0.075, 0.010, WEB, (False, True)), bone, "third", "Fabric", 40, 0, fixed="26282C")
    return kit


def show_bag(name, kit, level=0, dyes=None, to=(0, 3.95, 0.1)):
    F = g.form()
    v, f, n = hoodie()
    to = np.array(to)
    if name == "HipBag":
        to = np.array([0, 3.25, 0.1])
    d = 8.2
    e = lambda a, u, k=1.0: ((to[0] - np.sin(a * D_) * d * k, to[1] + u, to[2] - np.cos(a * D_) * d * k), tuple(to), 100)
    shots = [e(180, 0.6), e(145, 0.9), e(90, 0.3), e(35, 0.5), e(0, 0.3), (e(158, 1.6, 0.62)[0], tuple(to + [0, 0.05, 0.4]), 110)]
    show(kit, f"{os.environ['S']}/art/gear_{name}.png", shots, F, None, {"main": (74, 88, 78), "second": (120, 98, 72), **(dyes or {})}, [(v, f, (150, 146, 138))], level=level, samples=12, h_=480)


ALL = {k: globals()[k] for k in ("Daypack", "HipBag", "Sling")}

if __name__ == "__main__":
    import time
    os.environ["ART_FROM"] = "bags.py"
    for name in sys.argv[1:] or list(ALL):
        t = time.time()
        st.clear()
        kit = ALL[name]()
        print("built", round(time.time() - t, 1))
        hv, hf, _ = hoodie()
        kit = finish(kit, [(hv, hf)], reach=0.45, rays=20)
        print(name, tris(kit), tris(kit, 1), [(p.role, p.mat, len(p.levels[0][1])) for p in kit])
        if "KEEP" in os.environ:
            mk.pack(name, kit, OUT)
        print("made", round(time.time() - t, 1))
        show_bag(name, kit)
        print("shown", round(time.time() - t, 1))
