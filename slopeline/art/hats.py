"""Hats and helmets. All of them sit on the shared line of human.above_hat, so any hat goes with any hair."""
import sys
from kit import *

UP = np.array([0, 1, 0.41]) / np.hypot(1, 0.41)  # square to the hat line
FORE = np.array([0, 0.41, -1]) / np.hypot(1, 0.41)
LEFT = np.array([-1.0, 0, 0])
AT = np.array([0, 5.62 + 0.41 * 0.18, -0.18])  # middle of the head on the hat line
D = np.pi / 180


def harmonics(d, deg=7):
    """Smooth functions over directions, for fitting the skull."""
    from scipy.special import sph_harm_y
    th, ph = np.arccos(np.clip(d @ UP, -1, 1)), np.arctan2(d @ LEFT, d @ FORE)
    out = []
    for l in range(deg + 1):
        for m in range(0, l + 1):
            y = sph_harm_y(l, m, th, ph)
            out.append(y.real)  # left and right are the same, so cosines will do
    return np.stack(out, 1)


_skull = {}


def skull():
    """Fits the bare skull above the hat line; below it the walls go straight down."""
    if "c" not in _skull:
        F = g.form()
        p = F.p[F.pw[:, h.BONES.index("Head")] > 0.6]
        p = p[h.above_hat(p) > -0.03]
        d = p - AT
        r = np.linalg.norm(d, axis=1)
        d = d / r[:, None]
        A = harmonics(d)
        reg = np.diag(1e-3 * np.repeat(np.arange(8), np.arange(1, 9)).astype(float) ** 3)
        _skull["c"] = np.linalg.solve(A.T @ A / len(A) + reg * 0.05, A.T @ r / len(A))
        err = A @ _skull["c"] - r
        print("skull fit", err.min().round(3), err.max().round(3))
    return _skull["c"]


def radius(d):
    return harmonics(d) @ skull()


def way(phi, th):
    """Direction from the middle of the head: phi 0 in front, 90 degrees at the left ear; th up from the hat line."""
    phi, th = np.broadcast_arrays(np.asarray(phi, float), np.asarray(th, float))
    return np.cos(th)[..., None] * (np.cos(phi)[..., None] * FORE + np.sin(phi)[..., None] * LEFT) + np.sin(th)[..., None] * UP


def on(phi, th, off):
    d = way(phi, th)
    flat_ = d.reshape(-1, 3)
    return AT + d * (radius(flat_).reshape(d.shape[:-1]) + off)[..., None]


def raw_skull(q):
    d = q - AT
    up = d @ UP
    below = up < 0
    d2 = d + np.where(below, -up / UP[1], 0)[:, None] * np.array([0, 1.0, 0])
    r = np.linalg.norm(d2, axis=1)
    return r - radius(d2 / np.maximum(r, 1e-6)[:, None])


def skull_block():
    if "b" not in _skull:
        b = Block(raw_skull, (-0.8, 4.7, -1.15), (0.8, 6.7, 0.85), 0.022)
        b.d = gaussian_filter(b.d, 2.6)  # no crease where the walls turn straight
        _skull["b"] = b
    return _skull["b"]


S_ = skull_block


def face_block():
    """The real head, with nose, ears and jaw."""
    if "f" not in _skull:
        F = g.form()
        reg = F.region(["Head"], 0.25)
        _skull["f"] = Block(lambda q: c.gap(q, reg) - 0.006, (-0.6, 4.75, -0.95), (0.6, 6.3, 0.5), 0.018)
    return _skull["f"]


def fin(kit, **kw):
    F = g.form()
    head = [q for q in F.f if F.w[list(q)].mean(0)[h.BONES.index("Head")] > 0.3]
    tri = np.array([(q[0], q[1], q[2]) for q in head] + [(q[0], q[2], q[3]) for q in head if len(q) > 3])
    return finish(kit, [(F.v, tri)], **kw)


def show_head(name, kit, level=0, dyes=None, extra=(), lower=5.0, hair=True, prefix="gear", near=False, when=None):
    F = g.form()
    H = h.BONES.index("Head")
    to = np.array([0, 5.66, -0.2])
    more = list(extra)
    if hair:  # a close-cropped stand-in for the hat hair
        a, t = np.meshgrid(np.linspace(0, 2 * np.pi, 49)[:-1], np.linspace(-0.28, np.pi / 2, 14))
        low_ = np.interp(np.cos(a[0]), [-1, 0.1, 0.55, 1], [-0.7, -0.45, 0.02, 0.06])
        th = low_ + (np.pi / 2 - low_) * np.linspace(0, 1, 14)[:, None]
        more.append((*loft([p for p in on(a, th, 0.035)], True), (38, 28, 24)))
    d = 5.4
    shots = [((to[0] - d * .62, to[1] + 0.5, to[2] - d * .78), tuple(to), 118), ((-d, to[1] + 0.25, to[2]), tuple(to), 118), ((0, to[1] + 0.2, to[2] - d), tuple(to), 118),
             ((-d * .55, to[1] + 1.0, to[2] + d * .8), tuple(to), 118), ((0.6, to[1] + 0.3, to[2] + d), tuple(to), 118), ((1.6, to[1] - 1.5, to[2] - 4.8), tuple(to), 118)]
    if near:
        to = np.array([0, 5.58, -0.45])
        shots = [((-2.6, 5.9, -3.6), tuple(to), 150), ((-4.4, 5.75, -0.45), tuple(to), 130), ((0, 5.7, -4.6), tuple(to), 150),
                 ((-2.2, 7.4, -2.9), tuple(to), 150), ((-2.8, 6.2, 3.4), (0, 5.6, -0.2), 125), ((1.6, 4.9, -3.6), tuple(to), 150)]
    old = st.lights

    def lights():
        o = old()
        o.location = (0, 3.2, 0)
        return o
    st.lights = lights
    try:
        show(kit, f"{os.environ['S']}/art/{prefix}_{name}.png", shots, F, lambda p, w: p[1] > 4.3 and abs(p[0]) < 0.9, dyes, more, level=level, samples=12, only=when)
    finally:
        st.lights = old


def wave(phi, *terms):
    """Slow uneven waves round a hem: (times round, size, start)."""
    return sum(a * np.cos(phi * k + s) for k, a, s in terms)


def rows(rings, tones, near, far, kit, role="main", mat="Fabric", caps=(False, False), **kw):
    v, f = loft(rings, True, caps)
    t = np.concatenate([np.broadcast_to(np.asarray(x, float), (len(rings[0]),)) for x in tones] + [np.asarray(tones[0 if not k else -1]).reshape(-1)[:1] for k, on_ in enumerate(caps) if on_])
    return kit.add(v, f, "Head", role, mat, near, far, tone=t, **kw)


def Beanie():
    kit = Kit()
    ribs = 27
    n = ribs * 2
    a = np.arange(n) / n * 2 * np.pi
    peak = np.arange(n) % 2 == 0
    rib = np.where(peak, 0.011, -0.007)
    knit = np.where(peak, 1.0, 0.6)
    slack = lambda th: 0.5 - 0.5 * np.cos(np.clip(th / (np.pi / 2), 0, 1) * np.pi)
    back = 0.5 - 0.5 * np.cos(a)
    rings, tones = [], []
    # Folded cuff: from inside the edge, round it, up the outside and back in at the top
    drop_ = -0.05 - 0.01 * np.sin(a) ** 2 + wave(a, (2, 0.006, 1), (3, 0.005, 2))
    for th, off, tn in ((0.05, 0.026, 0.45), (-0.012, 0.03, 0.6), (-0.02, 0.066, 0.95), (0.12, 0.083, 1), (0.27, 0.085, 1), (0.355, 0.078, 0.95), (0.35, 0.05, 0.55)):
        rings.append(on(a, th + drop_, off + rib * (off > 0.04) * 1.15))
        tones.append(tn * knit)
    # Crown: more cloth than head, so it stands up and sinks a little to the back
    for k, th in enumerate((0.36, 0.52, 0.72, 0.94, 1.15, 1.33, 1.46)):
        s = slack(th)
        off = 0.058 + 0.018 * np.sin(np.clip((th - 0.34) / 0.5, 0, 1) * np.pi) + 0.085 * s + 0.03 * s * back
        off = off + wave(a, (2, 0.012, 0.6 + k * 0.5), (3, 0.010, 2.0 - k * 0.35), (5, 0.005, k * 0.9)) * np.sin(np.clip(th / 1.5, 0, 1) * np.pi)
        p = on(a, th, off + rib * np.clip(1.2 - s, 0.35, 1))
        p = p + np.array([0, -0.012, 0.045]) * s
        rings.append(p)
        tones.append(knit * (0.94 if k else 0.7) + (0.12 * s))
    top = rings[-1].mean(0)
    rings.append(top + (rings[-1] - top) * 0.35 - UP * 0.008)
    tones.append(0.8 * knit)
    rows(rings, tones, 1700, 230, kit, caps=(False, True))
    # Woven tab, folded over the cuff
    phi = 0.62
    q = np.stack([on(np.full(2, phi + d), np.array([0.06, 0.2]) - 0.03, 0.104) for d in (-0.075, 0.075)])
    out = way(phi, 0.1)
    mid = q.reshape(-1, 3).mean(0)
    side_ = (q[1] - q[0]).mean(0)
    up_ = (q[:, 1] - q[:, 0]).mean(0)
    line = [mid - up_ * 0.5, mid - up_ * 0.42 + out * 0.004, mid + up_ * 0.42 + out * 0.004, mid + up_ * 0.5]
    v, f = band(np.array(line), out, np.linalg.norm(side_), 0.012, [(-1, -1), (-1, 1), (1, 1), (1, -1)])
    v, f, m = flat(v, f, 50)
    kit.add(v, f, "Head", "second", "Fabric", 60, 0, n=m)
    return kit


def cap(turn=0.0):
    """Six-panel cap. turn: where the peak points."""
    kit = Kit()
    n, m = 96, 26
    a = np.arange(n) / n * 2 * np.pi
    b = a - turn  # 0 at the peak
    seam = np.abs(((b / (2 * np.pi) * 6) % 1) - 0)
    seam = np.minimum(seam, 1 - seam) * 6  # in columns-ish units: 0 on a seam
    front = np.clip((np.cos(b) - 0.2) / 0.8, 0, 1)
    stiff = np.where(turn == 0, 1.0, 0.75)
    rings, tones = [], []
    ths = np.r_[-0.015, 0.03, np.linspace(0.08, 1.5, m)]
    for th in ths:
        s = np.clip(th / 1.5, 0, 1)
        off = 0.052 + 0.035 * np.sin(s * np.pi) + 0.05 * s + stiff * front * 0.05 * np.sin(np.clip(s * 1.25, 0, 1) * np.pi)
        off = off + 0.007 * np.clip(seam, 0, 0.6) / 0.6 * np.cos(s * np.pi / 2) ** 0.5
        off = off + (1 - front) * wave(a, (2, 0.006, s * 3), (3, 0.005, 2 + s * 4)) * np.sin(s * np.pi)
        rings.append(on(a, th, off))
        tones.append(np.where(seam < 0.12, 0.8, 1.0) * np.ones(n))
    v, f = loft(rings, True, (False, True))
    tone = np.r_[np.concatenate(tones), 1]
    nrm = mk.normals(v, f)
    # The gap over the strap at the back
    bb = np.r_[np.tile(b, len(ths)), 0]
    tt = np.r_[np.repeat(ths, n), 1.5]
    away = np.angle(np.exp(1j * (bb - np.pi)))
    hole = lambda grow: np.maximum(np.hypot(away / (0.46 + grow), np.clip(tt - 0.13, 0, 9) / (0.27 + grow)) - 1, -(tt - 0.13) * 9)
    s = np.minimum(1e9, hole(0))
    v2, f2, n2 = trim((v, f, nrm), -s)
    t2 = tone[cKDTree(v).query(v2)[1]]
    kit.add(v2, f2, "Head", "main", "Fabric", 720, 130, tone=t2, n=n2, hem=dict(thick=0.016, deep=0.05))
    # Peak
    U = 17
    u = np.linspace(-1, 1, U)
    wide = 58 * D
    ahead = np.cos(turn) * np.array([0, 0, -1.0]) + np.sin(turn) * LEFT
    ahead = ahead + np.array([0, -0.16 if turn == 0 else -0.42, 0])
    ahead /= np.linalg.norm(ahead)
    root = on(u * wide + turn, 0.03, 0.05)
    ext = 0.385 * np.clip(1 - np.abs(u) ** 2.4, 0, 1) ** 0.62
    vs = np.linspace(0, 1, 7)
    x = root[:, 0:1]
    top_ = np.stack([root + ahead * (ext * t)[:, None] + np.array([0, -1.0, 0]) * (0.085 * (np.abs(u) ** 1.7) * t + 0.012 * t ** 2)[:, None] + np.array([1.0, 0, 0]) * x * 0.10 * t for t in vs])
    lipd = np.array([0, -0.02, 0])

    def sheet_(p, down_):
        w = p.shape[0]
        fs = []
        for i in range(w - 1):
            for j in range(U - 1):
                q0, q1, q2, q3 = i * U + j, i * U + j + 1, (i + 1) * U + j + 1, (i + 1) * U + j
                fs += [(q0, q1, q2), (q0, q2, q3)]
        fs = np.array(fs)
        v_ = p.reshape(-1, 3)
        if (mk.normals(v_, fs)[:, 1].mean() > 0) == down_:
            fs = fs[:, ::-1]
        return v_, fs
    v1, f1 = sheet_(top_, False)
    kit.add(v1, f1, "Head", "main", "Fabric", 150, 40)
    v1, f1 = sheet_(top_ + lipd, True)
    kit.add(v1, f1, "Head", "main", "Fabric", 100, 30, tone=np.full(len(v1), 0.82))
    rim_ = top_[-1]
    e = loft([rim_, rim_ + ahead * 0.007 + lipd * 0.5, rim_ + lipd], False)
    nn = mk.normals(*e)
    if (nn @ ahead).mean() < 0:
        e = (e[0], e[1][:, ::-1])
    kit.add(*e, "Head", "main", "Fabric", 70, 0, tone=np.full(len(e[0]), 0.9))
    rows_ = []
    for t in (0.34, 0.5, 0.66, 0.82, 0.94):
        i = t * 6
        k = int(i)
        line = top_[k] * (1 - i + k) + top_[min(k + 1, 6)] * (i - k)
        rows_.append(ribbon(line[2:-2] if t < 0.9 else line[1:-1], (0, 1, 0), 0.006, 0.0045))
    kit.add(*cat(*rows_), "Head", "main", "Fabric", 150, 0, tone=np.full(sum(len(r[0]) for r in rows_), 0.66))
    # Double stitching beside the panel seams, button, eyelets
    lines, spots, ways = [], [], []
    for k in range(6):
        for d in (-0.035, 0.035):
            p0 = turn + k * np.pi / 3
            if k == 3 and False:
                continue
            ths_ = np.linspace(0.42 if k == 3 else 0.05, 1.42, 7)
            i = np.array([np.argmin(np.hypot(np.angle(np.exp(1j * (bb - k * np.pi / 3 - d / np.maximum(np.cos(t), 0.12)))) * np.cos(t), tt - t)) for t in ths_])
            q = v[i]
            lines.append(ribbon(q + nrm[i] * 0.0075, nrm[i], 0.006))
        i = np.argmin(np.hypot(np.angle(np.exp(1j * (bb - (k + 0.5) * np.pi / 3))) * 0.6, tt - 0.86))
        spots.append(v[i] + nrm[i] * 0.003)
        ways.append(nrm[i])
    kit.add(*cat(*lines), "Head", "main", "Fabric", 150, 0, tone=np.full(sum(len(r[0]) for r in lines), 0.68))
    kit.add(*blobs(spots, ways, 0.017, 0.004, 6), "Head", "main", "Fabric", 60, 0, tone=np.full(42, 0.55))
    k = len(v) - 1
    t = np.arange(10) / 10 * 2 * np.pi
    knob = lambda r, o: v[k] + UP * o + r * (np.cos(t)[:, None] * LEFT + np.sin(t)[:, None] * FORE)
    kit.add(*loft([knob(0.042, -0.02), knob(0.042, 0.012), knob(0.028, 0.026)], True, (False, True)), "Head", "main", "Fabric", 60, 0, tone=np.r_[np.full(20, 0.8), np.ones(11)])
    # Sweatband, seen from below and through the gap
    aa = np.arange(32) / 32 * 2 * np.pi
    v3, f3 = loft([on(aa, -0.01, 0.034), on(aa, 0.12, 0.034)], True)
    kit.add(v3, f3[:, ::-1] if (mk.normals(v3, f3) * (v3 - AT)).sum() > 0 else f3, "Head", "second", "Fabric", 64, 0, tone=np.full(64, 0.8))
    # Strap across the gap
    bs = turn + np.pi + np.linspace(-0.62, 0.62, 11)
    q = on(bs, 0.055, 0.052)
    v4, f4 = band(q, q - AT - UP * ((q - AT) @ UP)[:, None], 0.072, 0.012, [(-1, 1), (1, 1), (1, -1), (-1, -1)])
    kit.add(v4, f4, "Head", "main", "Fabric", 100, 0, tone=np.full(len(v4), 0.9))
    q = on(turn + np.pi + np.linspace(0.12, 0.3, 3), 0.055, 0.067)
    v5, f5 = band(q, q - AT, 0.09, 0.014, [(-1, -1), (-0.8, 1), (0.8, 1), (1, -1)])
    v5, f5, n5 = flat(v5, f5, 40)
    kit.add(v5, f5, "Head", "third", "Metal", 40, 0, n=n5, fixed="9A9DA1")
    return kit


def Cap():
    return cap(0.0)


def CapBack():
    return cap(np.pi)


def Bucket():
    kit = Kit()
    n = 44
    a = np.arange(n) / n * 2 * np.pi
    base = on(a, 0.0, 0.055) - AT
    fore = np.clip(np.cos(a), 0, 1)
    limp = wave(a, (2, 0.012, 0.4), (3, 0.010, 1.9), (5, 0.006, 0.2))

    def ring_(high, scale, dent=0.0):
        return AT + base * np.reshape(scale, (-1, 1)) * (1 + np.reshape(dent, (-1, 1))) + UP * high
    rings = [ring_(0.05, 0.93), ring_(-0.02, 0.96)]
    tones = [0.45, 0.6]
    out = base / np.linalg.norm(base, axis=1, keepdims=True)
    fall = (0.215 - 0.05 * fore + limp * 1.4)[:, None]
    brim = lambda t, down_=0.0: AT + base * 1.0 + out * (0.185 * t + limp[:, None] * 0.5 * t) - np.array([0, 1, 0]) * (fall * t ** 0.85 * 0.9 + fall * 0.1 * t ** 3 + down_) + UP * 0.0
    rings += [brim(0.45, 0.018), brim(0.97, 0.018), brim(1.0, 0.004), brim(0.97, -0.006), brim(0.66, -0.004), brim(0.33, -0.002), brim(0.04, -0.004)]
    tones += [0.72, 0.8, 0.95, 1, 1, 0.98, 0.78]
    sag = lambda s, k: wave(a, (2, 0.014 * s, k), (3, 0.013 * s, 1 + 2 * k), (4, 0.008 * s, 3 - k))
    for high, sc, dn, tn in ((0.02, 1.0, 0, 0.92), (0.11, 0.985, sag(1, 0.3), 1), (0.21, 0.955, sag(1.6, 1.0), 1), (0.31, 0.915, sag(1.5, 1.9), 1), (0.385, 0.87, sag(0.8, 2.3), 1), (0.408, 0.855, sag(0.5, 2.3), 0.8), (0.426, 0.825, sag(0.5, 2.3), 0.84), (0.462, 0.7, 0, 1), (0.492, 0.42, 0, 1), (0.494, 0.15, 0, 0.97)):
        rings.append(ring_(high, sc, dn))
        tones.append(tn)
    rows(rings, tones, 1500, 220, kit, caps=(False, True))
    lines = []
    for t in (0.2, 0.4, 0.6, 0.8, 0.93):
        q = brim(t, -0.008)
        q = np.r_[q, q[:1]][::2]
        lines.append(ribbon(q, UP, 0.006))
    kit.add(*cat(*lines), "Head", "main", "Fabric", 240, 0, tone=np.full(sum(len(r[0]) for r in lines), 0.68))
    # Side seams and brass eyelets
    spots, ways = [], []
    for s in (-1, 1):
        for d in (-0.13, 0.13):
            i = int(round((s * np.pi / 2 + d) % (2 * np.pi) / (2 * np.pi) * n)) % n
            p = ring_(0.145, 0.976, sag(1.2, 0.5))[i]
            o = out[i]
            spots.append(p + o * 0.004)
            ways.append(o)
    kit.add(*blobs(spots, ways, 0.017, 0.004, 7), "Head", "third", "Metal", 40, 0, fixed="8E8B80")
    return kit


def slot2(a, b, ha, hb, r):
    """Rounded box in the plane."""
    x, y = np.abs(a) - ha + r, np.abs(b) - hb + r
    return np.hypot(np.maximum(x, 0), np.maximum(y, 0)) + np.minimum(np.maximum(x, y), 0) - r


def polar(q, about=None):
    d = q - (AT if about is None else about)
    r = np.linalg.norm(d, axis=1)
    return np.arctan2(d @ LEFT, d @ FORE), np.arcsin(np.clip(d @ UP / np.maximum(r, 1e-6), -1, 1)), r


def vents(q, holes, size=0.55):
    """holes: (phi, th, half length, half width, tilt) in degrees and studs; negative inside a hole."""
    ph, th, _ = polar(q)
    out = np.full(len(q), 9.0)
    for p, t, ln, wd, tilt in holes:
        a = np.angle(np.exp(1j * (ph - p * D))) * np.cos(t * D) * size
        b = (th - t * D) * size
        k, s = np.cos(tilt * D), np.sin(tilt * D)
        out = np.minimum(out, slot2(a * k + b * s, b * k - a * s, wd, ln, wd * 0.95))
    return out


def straps(kit, front, back, join, chin, width=0.05, sides=(-1, 1)):
    """Webbing from the shell to a point below the ear and on under the chin. Points for the left side."""
    F = face_block()
    vs = []
    under = []
    for s in sides:
        m = np.array([-s, 1, 1.0])
        for line in (front, back):
            p, nn = settle(F, curve(np.array([*line, join]) * [1, 1, 1], 7), 0.012)
            vs.append(band(p * m, nn * m, width * 0.8, 0.012, [(-1, -0.6), (-1, 1), (1, 1), (1, -0.6)], (False, False)))
        p, nn = settle(F, curve([join, *chin], 7), 0.014)
        vs.append(band(p * m, nn * m, width * 0.8, 0.012, [(-1, -0.6), (-1, 1), (1, 1), (1, -0.6)], (False, False)))
        under.append((p, nn))
    v, f = cat(*vs)
    kit.add(v, f, "Head", "third", "Fabric", 330, 0, fixed="2A2C30")
    # Slider where the webbing meets
    p, nn = settle(F, np.array([join]), 0.022)
    for s in sides:
        m = np.array([-s, 1, 1.0])
        line = np.array([p[0] + [0, 0.035, 0.004], p[0] - [0, 0.035, -0.0]])
        kit.add(*_boxy(line * m, nn[0] * m, 0.062, 0.018), "Head", "third", "SmoothPlastic", 30, 0, fixed="1D1F22")
    # Buckle beside the chin
    q, qn = under[0]
    line = q[[3, 4]]
    kit.add(*_boxy(np.array([line[0], line.mean(0), line[1]]) * [1, 1, 1] + qn[3] * 0.012, qn[3], 0.075, 0.03), "Head", "third", "SmoothPlastic", 40, 0, fixed="1D1F22")


def _boxy(line, up, width, thick):
    v, f = band(line, up, width, thick, [(-1, -1), (-1, 0.5), (-0.8, 1), (0.8, 1), (1, 0.5), (1, -1)])
    return v, f


def shell(kit, solid, low, high, step, near, far, role="main", mat="SmoothPlastic", keep=None, **kw):
    m = surf(solid, low, high, step)
    if keep is not None:
        m = trim(m, keep(m[0]))
    return kit.add(m[0], m[1], "Head", role, mat, near, far, n=m[2], **kw)


def SkateLid():
    kit = Kit()
    S = skull_block()
    edge = PchipInterpolator([-1.2, -0.72, -0.5, -0.3, -0.15, 0.05, 0.3, 0.8], [5.87, 5.855, 5.78, 5.65, 5.55, 5.46, 5.39, 5.35])
    holes = [(s * 13, 30, 0.085, 0.032, 0) for s in (-1, 1)] + [(s * 17, 58, 0.07, 0.03, 0) for s in (-1, 1)] + [(s * 58, 44, 0.075, 0.03, s * 12) for s in (-1, 1)] + \
            [(s * 104, 46, 0.065, 0.028, 0) for s in (-1, 1)] + [(s * 158, 36, 0.07, 0.03, 0) for s in (-1, 1)] + [(s * 150, 62, 0.055, 0.028, 0) for s in (-1, 1)]
    low, high = (-0.62, 5.2, -0.95), (0.62, 6.4, 0.58)
    out = lambda q: S(q) - 0.15 + 0.012 * np.exp(-((q[:, 1] - edge(q[:, 2]) - 0.012) / 0.02) ** 2)

    def solid(q):
        s = S(q)
        d = smax(np.maximum(out(q), 0.085 - s), edge(q[:, 2]) - q[:, 1], 0.02)
        return smax(d, -vents(q, holes), 0.014)
    shell(kit, solid, low, high, 0.0145, 1000, 170, keep=lambda v: 0.092 - S(v))
    # Foam under the shell: its edge shows below, and it is the floor of the vents
    foam = lambda q: smax(np.maximum(S(q) - 0.088, 0.045 - S(q)), edge(q[:, 2]) - 0.026 - q[:, 1], 0.02)
    shell(kit, foam, low, high, 0.02, 260, 50, "second", "Fabric", keep=lambda v: np.where(S(v) < 0.07, v[:, 1] - edge(v[:, 2]) - 0.05, -1), tone=None)
    F = face_block()
    straps(kit, [(-0.42, 5.80, -0.44), (-0.40, 5.5, -0.35)], [(-0.42, 5.58, 0.12), (-0.38, 5.34, -0.05)], (-0.31, 5.2, -0.24), [(-0.24, 5.08, -0.38), (-0.1, 5.0, -0.48), (0.0, 4.98, -0.5)])
    # Rivets that hold the webbing
    p, nn = settle(lambda q: S(q) - 0.15, np.array([[-0.5, 5.72, -0.4], [-0.5, 5.6, 0.1], [0.5, 5.72, -0.4], [0.5, 5.6, 0.1]]))
    kit.add(*blobs(p, nn, 0.022, 0.01, 8), "Head", "third", "Metal", 40, 0, fixed="6E7277")
    return kit


def FullFace():
    kit = Kit()
    S = skull_block()
    mid = np.array([0, 5.3, -0.44])

    def body(q):
        """Outside of the whole helmet."""
        d = S(q) - 0.165 + 0.3 * np.clip(5.52 - q[:, 1], 0, 0.7) ** 1.5 * np.clip((q[:, 2] + 0.55) / 0.4, 0, 1)
        e = (q - mid) / [0.475, 0.37, 0.55]
        r = np.linalg.norm(e, axis=1)
        chin = (r - 1) * 0.42
        tail = (np.linalg.norm((q - [0, 5.72, 0.02]) / [0.46, 0.4, 0.56], axis=1) - 1) * 0.42
        return smin(smin(d, chin, 0.13), tail, 0.1)
    B = Block(body, (-0.8, 4.75, -1.25), (0.8, 6.6, 0.85), 0.022)
    edge = PchipInterpolator([-1.3, -0.95, -0.6, -0.2, 0.2, 0.5, 0.9], [5.08, 5.04, 5.0, 5.09, 5.2, 5.3, 5.36])

    def face(q):
        """The opening unrolled: across, up."""
        a = np.arctan2(-q[:, 0], -(q[:, 2] + 0.12))
        return a * 0.62, q[:, 1] - 5.635 - 0.03 * np.cos(np.clip(a, -1.6, 1.6)) - 0.05 * np.abs(a) ** 2 * 0
    port = lambda q, grow=0.0: np.where(q[:, 2] < -0.1, slot2(*face(q), 0.79 + grow, 0.195 + grow, 0.11 + grow), 9.0)
    # Air: two slots in the chin bar each side of the middle, two in the brow, two at the back
    def air(q):
        a, b = face(q)
        out = np.full(len(q), 9.0)
        for s in (-1, 1):
            k, m = np.cos(s * 0.12), np.sin(s * 0.12)
            for x, y, w_, h_ in ((0.17, -0.335, 0.115, 0.022), (0.165, -0.405, 0.095, 0.02), (0.13, 0.335, 0.075, 0.018)):
                u, v = a - s * x, b - y
                out = np.minimum(out, np.where(q[:, 2] < -0.1, slot2(u * k + v * m, v * k - u * m, w_, h_, h_ * 0.95), 9))
        return np.minimum(out, vents(q, [(s * 158, 30, 0.02, 0.085, 0) for s in (-1, 1)]))
    low, high = (-0.72, 4.88, -1.12), (0.72, 6.5, 0.72)

    def solid(q):
        d = B(q)
        s = smax(np.maximum(d, -(d + 0.055)), edge(q[:, 2]) - q[:, 1], 0.025)
        s = smax(s, -port(q), 0.016)
        return smax(s, -air(q), 0.01)
    shell(kit, solid, low, high, 0.016, 1280, 170, keep=lambda v: -0.048 - B(v))
    # Dark lining: floor of the vents, cheek pads, neck roll
    def lining(q):
        d = B(q) + 0.05
        s = np.maximum(d, -(d + 0.05))
        s = smax(s, edge(q[:, 2]) - 0.018 - q[:, 1], 0.03)
        return smax(s, -port(q, -0.03), 0.02)
    shell(kit, lining, low, high, 0.024, 210, 40, "third", "Fabric", keep=lambda v: np.where(B(v) < -0.075, np.minimum(v[:, 1] - edge(v[:, 2]) - 0.12, port(v) - 0.12), -1), fixed="24262A")
    # Rubber seal round the opening
    seal = lambda q: smax(np.abs(B(q) - 0.001) - 0.0115, np.abs(port(q, 0.004)) - 0.018, 0.008)
    shell(kit, seal, low, high, 0.0115, 170, 0, "third", "Rubber", keep=lambda v: -0.006 - B(v), fixed="191A1C")
    # Visor: one curved sheet over the opening, reaching back to pivots at the temples
    arm = lambda q: np.where(q[:, 2] < 0.05, slot2(np.abs(face(q)[0]) - 0.84, q[:, 1] - 5.655, 0.12, 0.06, 0.058), 9.0)
    visor = lambda q: smax(np.abs(B(q) - 0.017) - 0.0105, smin(port(q, 0.036), arm(q), 0.05), 0.006)
    shell(kit, visor, low, high, 0.0115, 220, 50, "third", "Glass", keep=lambda v: 0.018 - B(v), fixed="1C2126", alpha=0.35)
    pivots = np.array([[-0.62, 5.655, -0.06], [0.62, 5.655, -0.06]])
    p, nn = settle(B, pivots, 0.014)
    vs = []
    for q0, n0 in zip(p, nn):
        x = np.cross(n0, [0, 1, 0.0])
        x /= np.linalg.norm(x)
        y = np.cross(n0, x)
        t = np.arange(10) / 10 * 2 * np.pi
        disc = lambda r, o: q0 + n0 * o + r * (np.cos(t)[:, None] * x + np.sin(t)[:, None] * y)
        vs.append(loft([disc(0.07, -0.022), disc(0.07, 0.018), disc(0.06, 0.025), disc(0.03, 0.018)], True, (False, True)))
    v, f = cat(*vs)
    v, f, m = flat(v, f, 40)
    kit.add(v, f, "Head", "second", "SmoothPlastic", 160, 30, n=m)
    return kit


def Aero():
    kit = Kit()
    S = skull_block()

    def body(q):
        d = S(q) - 0.15
        tail = (np.linalg.norm((q - [0, 5.74, 0.06]) / [0.43, 0.36, 0.6], axis=1) - 1) * 0.4
        return smin(d, tail, 0.12)
    B = Block(body, (-0.8, 4.9, -1.15), (0.8, 6.6, 0.95), 0.022)
    edge = PchipInterpolator([-1.2, -0.75, -0.55, -0.42, -0.3, -0.1, 0.1, 0.35, 0.7], [5.945, 5.94, 5.88, 5.66, 5.40, 5.30, 5.33, 5.42, 5.5])
    air = lambda q: vents(q, [(s * 11, 34, 0.09, 0.02, 0) for s in (-1, 1)] + [(s * 160, 26, 0.02, 0.07, 0) for s in (-1, 1)])
    low, high = (-0.68, 5.15, -1.0), (0.68, 6.45, 0.78)

    def solid(q):
        d = B(q)
        s = smax(np.maximum(d, -(d + 0.05)), edge(q[:, 2]) - q[:, 1], 0.022)
        return smax(s, -air(q), 0.012)
    shell(kit, solid, low, high, 0.0155, 800, 150, keep=lambda v: -0.044 - B(v))
    foam = lambda q: smax(np.maximum(B(q) + 0.046, -(B(q) + 0.1)), edge(q[:, 2]) - 0.02 - q[:, 1], 0.03)
    shell(kit, foam, low, high, 0.022, 240, 40, "second", "Fabric", keep=lambda v: np.where(B(v) < -0.07, v[:, 1] - edge(v[:, 2]) - 0.08, -1))

    def wrap(q):
        a = np.arctan2(-q[:, 0], -(q[:, 2] + 0.12))
        return a * 0.62, q[:, 1]
    lens = lambda q: np.where(q[:, 2] < -0.1, slot2(wrap(q)[0], wrap(q)[1] - 5.75, 0.8, 0.24, 0.15), 9)
    visor = lambda q: smax(np.abs(B(q) - 0.0165) - 0.0105, lens(q), 0.006)
    shell(kit, visor, low, high, 0.012, 240, 50, "third", "Glass", keep=lambda v: 0.017 - B(v), fixed="20262B", alpha=0.35)
    # Visor carrier along the brow, with the snaps that hold it
    rail = lambda q: smax(np.abs(B(q) - 0.018) - 0.014, np.where(q[:, 2] < -0.05, slot2(wrap(q)[0], q[:, 1] - 5.985 + 0.03 * np.abs(wrap(q)[0]) ** 2, 0.86, 0.021, 0.02), 9), 0.01)
    shell(kit, rail, low, high, 0.012, 180, 30, "third", "SmoothPlastic", keep=lambda v: 0.004 - B(v), fixed="1D1F22")
    straps(kit, [(-0.42, 5.6, -0.42), (-0.38, 5.38, -0.35)], [(-0.42, 5.44, 0.02), (-0.37, 5.30, -0.08)], (-0.31, 5.2, -0.24), [(-0.24, 5.08, -0.38), (-0.1, 5.0, -0.48), (0.0, 4.98, -0.5)])
    return kit


ALL = {k: globals()[k] for k in ("Beanie", "Cap", "CapBack", "Bucket", "SkateLid", "FullFace", "Aero")}

if __name__ == "__main__":
    import time
    os.environ["ART_FROM"] = "art/hats.py"
    for name in sys.argv[1:] or list(ALL):
        t = time.time()
        st.clear()
        kit = fin(ALL[name]())
        print(name, tris(kit), tris(kit, 1), [(p.role, p.mat, len(p.levels[0][1])) for p in kit])
        if "KEEP" in os.environ:
            mk.pack(name, kit, OUT)
        print("made", round(time.time() - t, 1))
        show_head(name, kit)
        print("shown", round(time.time() - t, 1))
