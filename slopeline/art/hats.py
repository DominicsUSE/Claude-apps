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


def clear(p, least, most=None):
    """Points moved straight out until they stand `least` off the widest of the eight heads (its ears left
    out), and with `most` also in, to lie no further off than that."""
    from hair import scalp
    q = np.array(p, float).reshape(-1, 3)
    for _ in range(4):
        d, n = scalp().near_gap(q)
        q = q + n * (np.maximum(least - d, 0) - (np.maximum(d - most, 0) if most is not None else 0))[:, None]
    return q.reshape(np.shape(p))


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
    shell = [(p.v, p.f) for p in kit if "face" not in p.opts and p.opts.get("alpha") is None]
    for face in dict.fromkeys(p.opts.get("face") for p in kit):  # what is made for one head knows nothing of the others
        finish([p for p in kit if p.opts.get("face") == face], [(F.v, tri), *(shell if face else [])], **kw)
    for p in kit:  # a part may bring its own light version, for when it is seen from afar
        if hasattr(p, "light"):
            v, f, n, tone = p.light
            w = np.zeros((len(v), len(h.BONES)))
            w[:, h.BONES.index("Head")] = 1
            tone = tone * mk.shade(v, n, [(v, f), (F.v, tri)], 12, .35, .5, .012)
            p.levels[1] = (v, f, n, np.repeat(tone[:, None], 3, 1), w)
    return kit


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


ALL_OF = 10 ** 6  # triangles: drawn at its final count, never thinned


def grid(P, columns, rows_, closed=False, e=.004):
    """A mesh over a surface P(a, t), with the normals of the surface and not of the triangles.
    rows_: for each row, a value of t for every column."""
    a, t = np.asarray(columns, float), np.asarray(rows_, float)
    a = np.broadcast_to(a, t.shape)
    v = P(a, t)
    n = np.cross(P(a, t + e) - P(a, t - e), P(a + e, t) - P(a - e, t))
    n /= np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-9)
    m, k = t.shape
    i, j = np.meshgrid(np.arange(m - 1), np.arange(k if closed else k - 1), indexing="ij")
    p, q, r, s = i * k + j, i * k + (j + 1) % k, (i + 1) * k + (j + 1) % k, (i + 1) * k + j
    f = np.concatenate([np.stack([p, q, r], -1).reshape(-1, 3), np.stack([p, r, s], -1).reshape(-1, 3)])
    v, n = v.reshape(-1, 3), n.reshape(-1, 3)
    if (n * (v - AT)).sum() < 0:
        n = -n
    return v, facing(v, f, n), n


def facing(v, f, n):
    """The triangles, turned to the side the normals are on."""
    way = np.einsum("ij,ij->i", np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), n[f].sum(1))
    return f if way.sum() > 0 else f[:, ::-1]


def swept(line, out, side, section, caps=False):
    """A section carried along a line. section: (along side, along out) for every point of it."""
    rings = [np.asarray(line) + np.asarray(side) * a + np.asarray(out) * b for a, b in section]
    v, f = loft(rings, False)
    if caps:
        k, m = len(line), len(rings)
        f = np.r_[f, [(0, i * k, (i + 1) * k) for i in range(1, m - 1)], [(k - 1, (i + 1) * k + k - 1, i * k + k - 1) for i in range(1, m - 1)]]
    n = mk.normals(v, f)
    if (n[:len(rings[0])] * out).sum() + (n[len(rings[0]):2 * len(rings[0])] * out).sum() < 0:
        f, n = f[:, ::-1], -n
    return v, f, n


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


THREAD = .62  # how dark a line of stitching is on its cloth


def threads(kit, lines, role="main", width=.007, far=0):
    """Lines of stitching. lines: (points, normals), lifted clear of the cloth."""
    m = [ribbon(np.asarray(p) + np.asarray(n) * .0045, n, width) for p, n in lines]
    kit.add(*cat(*m), "Head", role, "Fabric", ALL_OF, far, tone=np.full(sum(len(x[0]) for x in m), THREAD))


def Beanie():
    """Rib knit. Every rib is two faces with a rounded back drawn by their normals and a sharp valley
    between it and the next; towards the crown every second valley closes, the way ribs are taken in."""
    kit = Kit()
    ribs = 36
    a = (np.arange(ribs)[:, None] + np.array([0, .5, 1])).ravel() / ribs * 2 * np.pi  # valley, back, valley
    crest = np.tile([0.0, 1, 0], ribs)
    lean = np.tile([-1.0, 0, 1], ribs)
    odd = np.repeat(np.arange(ribs) % 2, 3)
    shut = np.where((odd == 0) & (lean == 1) | (odd == 1) & (lean == -1), 1.0, 0.0)  # valleys that close

    def wool(a, crest, shut, th, off, deep, close):
        c = np.cos(th)
        d = deep * np.clip(c * 1.7, .2, 1)
        return on(a, th, off - d * (1 - crest) * (1 - shut * close) + d * .25)
    uneven = lambda a, k: wave(a, (2, .010, 1.0 + k), (3, .008, 2.2 - k), (5, .004, 3 * k))
    # Cuff: from under the edge, up the outside and rolled in again at the top. (up, out, tone)
    cuff = [(-.068, .034, .7), (-.03, .074, .97), (.10, .088, 1), (.26, .086, 1), (.375, .072, .95), (.405, .046, .7), (.36, .030, .4)]

    def turned(a, crest, shut, up, out):
        fold = (up > .2) * wave(a, (2, .022, .4), (3, .016, 2.0)) + (up < 0) * wave(a, (2, .008, 1), (3, .006, 2)) - .012 * np.sin(a) ** 2 * (up < 0)
        return wool(a, crest, shut, up + fold, out + (out > .06) * wave(a, (1, .004, 2), (4, .005, 1)), .019 if out > .035 else .004, 0)
    # Crown: more cloth than head. It stands up a little, falls to the back and folds over itself there
    crown = [.355, .48, .61, .74, .87, 1.01, 1.16, 1.33, 1.49]
    shutting = lambda th: np.clip((th - .82) / .34, 0, 1)

    def fallen(a, crest, shut, th):
        rear = .5 - .5 * np.cos(a)
        s = .5 - .5 * np.cos(np.clip(th / (np.pi / 2), 0, 1) * np.pi)
        off = .040 + .030 * np.sin(np.clip((th - .33) / .8, 0, 1) * np.pi) + .070 * s + uneven(a, th) * np.sin(np.clip((th - .3) / 1.2, 0, 1) * np.pi)
        g = lambda at, wide: np.exp(-((th - at) / wide) ** 2)
        over = np.exp(-(np.angle(np.exp(1j * (a - np.pi * 1.06))) / 1.15) ** 2)
        off = off + over * (.050 * g(.70 + .05 * np.sin(a * 2), .17) - .034 * g(1.0 + .06 * np.sin(a * 2 + 1), .10) + .02 * g(1.25, .15))
        side = np.exp(-(np.angle(np.exp(1j * (a - 1.5))) / .55) ** 2)
        off = off + side * (.016 * g(.62, .10) - .018 * g(.80, .08))
        p = wool(a, crest, shut, th, off, .018, shutting(th))
        return p + (UP * -.012 - FORE * .052) * s[..., None] if np.ndim(s) else p + (UP * -.012 - FORE * .052) * s

    def knit(rings, shut, lean):
        """Rings of ribs, (points, tone, height), with the normals and tones of wool. shut: columns whose valley closes."""
        p = np.stack([r[0] for r in rings])
        smooth_ = np.stack([np.stack([np.convolve(np.r_[q[-6:], q, q[:6]], np.ones(7) / 7, "same")[6:-6] for q in ring.T], 1) for ring in p])
        du = np.gradient(smooth_, axis=0)
        da = np.roll(smooth_, -3, 1) - np.roll(smooth_, 3, 1)
        open_ = np.stack([1 - shut * shutting(r[2]) for r in rings])
        n = unit(unit(np.cross(da, du)) + unit(da) * (lean * open_)[..., None] * 1.05)
        return p, n, np.stack([r[1] * np.ones(len(lean)) for r in rings]) * (1 - .42 * np.abs(lean) * open_)

    def tube(p, n, t, pairs, top=False):
        """pairs: which columns stand side by side; two valleys on one spot are not joined."""
        m, k, _ = p.shape
        f = []
        for i in range(m - 1):
            for x, y in pairs:
                f += [(i * k + x, i * k + y, (i + 1) * k + y), (i * k + x, (i + 1) * k + y, (i + 1) * k + x)]
        v, n, t = p.reshape(-1, 3), n.reshape(-1, 3), t.ravel()
        if top:  # drawn together, a little sunk
            last = (m - 1) * k
            f += [(last + x, last + y, len(v)) for x, y in pairs]
            v, n, t = np.r_[v, [v[last:].mean(0) - UP * .006]], np.r_[n, [UP]], np.r_[t, .55]
        f = np.array(f)
        way_ = np.einsum("ij,ij->i", np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), n[f].sum(1))
        return v, f if way_.sum() > 0 else f[:, ::-1], n, t

    def body(columns, joined, cuff, crown):
        """columns: (angle, crest, shut, lean) of each; joined: the same with every closed valley left out."""
        a, crest, shut, lean = columns
        side = lambda k: [(3 * i + j, 3 * i + j + 1) for i in range(k // 3) for j in (0, 1)]
        low = knit([(fallen(a, crest, shut, th), .62 if k == 0 else 1, th) for k, th in enumerate(crown) if th <= 1.16], shut, lean)
        top = knit([(fallen(*joined[:3], th), 1, th) for th in crown if th >= 1.16], joined[2], joined[3])
        nudge = np.tile([1e-6, 0, -1e-6], len(joined[0]) // 3)
        for fine, coarse in zip(low, top):  # where they meet, the finer row lies on the edges of the coarser one
            rows = coarse[0].reshape(len(nudge), -1)
            fine[-1] = np.stack([np.interp(a + np.tile([2e-6, 0, -2e-6], ribs), joined[0] + nudge, r, period=2 * np.pi) for r in rows.T], 1).reshape(fine[-1].shape)
        out = [tube(*knit([(turned(a, crest, shut, u, o), t, 0) for u, o, t in cuff], shut, lean), side(len(a))), tube(*low, side(len(a))), tube(*top, side(len(joined[0])), True)]
        c_ = (np.arange(ribs) + .5) / ribs * 2 * np.pi  # the inside of the cuff, plain
        ring = [clear(turned(c_, 1, 0, .07, .012), .012), clear(turned(c_, 1, 0, -.035, .014), .012), turned(c_, 1, 0, -.0665, .0335)]
        v, f = loft(ring, True)
        f = facing(v, f, AT - v)
        out.append((v, f, mk.normals(v, f), np.repeat([.45, .55, .7], ribs)))
        k = np.cumsum([0] + [len(o[0]) for o in out])
        return np.concatenate([o[0] for o in out]), np.concatenate([o[1] + q for o, q in zip(out, k)]), np.concatenate([o[2] for o in out]), np.concatenate([o[3] for o in out])
    m = ribs // 2
    two = ((np.arange(m)[:, None] + np.array([0, .5, 1])).ravel() / m * 2 * np.pi, np.tile([0.0, 1, 0], m), np.zeros(m * 3), np.tile([-1.0, 0, 1], m))
    v, f, n, t = body((a, crest, shut, lean), two, cuff, crown)
    p = kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 0, tone=t, n=n)
    m = 20
    b = np.arange(m) / m * 2 * np.pi
    round_ = [(i, (i + 1) % m) for i in range(m)]
    plain = lambda rings, top=False: tube(*knit(rings, np.zeros(m), np.zeros(m)), round_, top)
    parts = [plain([(turned(b, .6, 0, u, o), t, 0) for u, o, t in ((-.03, .016, .55), (-.03, .074, .97), (.26, .086, 1), (.405, .046, .7))]), plain([(fallen(b, .6, 0, th), .8, th) for th in (.355, .60, .83, 1.09, 1.37)], True)]
    k = len(parts[0][0])
    p.light = tuple(np.concatenate([x, y + k if i == 1 else y]) for i, (x, y) in enumerate(zip(*parts)))

    # Woven label, sewn to the cuff across one rib: it lies on the backs and dips into the valleys
    c_, w, h_, pitch = 2.5 / ribs * 2 * np.pi, .36, .16, 2 * np.pi / ribs
    x, y = np.meshgrid(np.array([-1, -.92, -pitch / w, -pitch / w / 2, 0, pitch / w / 2, pitch / w, .92, 1]), np.array([-1, -.88, 0, .88, 1]))
    rim_ = (np.abs(x) == 1) | (np.abs(y) == 1)

    def lay(x, y, o):
        q = c_ + x * w / 2
        rib = np.abs(np.asarray(x) * w / 2 / pitch)
        low = 1 - np.abs(1 - 2 * np.abs(rib - np.round(rib)))  # 0 on a back, 1 in a valley
        return on(q, .185 + y * h_ / 2, .0905 + o - .010 * low ** 1.5 + wave(q, (1, .004, 2), (4, .005, 1)))
    p = lay(x, y, np.where(rim_, -.0005, .0045))
    v, f = loft(list(p), False)
    n = mk.normals(v, f)
    if (n @ way(c_, .1)).sum() < 0:
        f, n = f[:, ::-1], -n
    kit.add(v, f, "Head", "second", "Fabric", ALL_OF, 0, n=n, tone=np.where(rim_, .75, 1).ravel())
    s = np.array([-.84, -pitch / w, 0, pitch / w, .84])
    q = [lay(s, np.full(5, k), .0045) for k in (-.72, .72)] + [lay(np.full(3, k), np.linspace(-.72, .72, 3), .0045) for k in (-.84, .84)]
    threads(kit, [(l, np.broadcast_to(way(c_, .1), l.shape)) for l in q], "second", .005)
    return kit


def cap(turn=0.0):
    """Six-panel cap. turn: where the peak points. a: the way round it, 0 at the peak; t: up from the hem."""
    kit = Kit()
    back = turn != 0
    W, H = .43, .43  # the opening behind: half its width and its height, as angles

    def P(a, t, off=0.0, sewn=.008):
        """The cloth. The two front panels are stiffened and stand up square, the rest follows the head.
        sewn: how deep the seams between the panels are."""
        a, t = np.broadcast_arrays(np.asarray(a, float), np.asarray(t, float))
        d = way(a + turn, t)
        r = radius(d.reshape(-1, 3)).reshape(a.shape)
        foot = radius(way(a + turn, np.zeros_like(a)).reshape(-1, 3)).reshape(a.shape) + .05
        fore = np.clip((np.cos(a) - .15) / .7, 0, 1)
        fore = fore * fore * (3 - 2 * fore)
        k = 2.3 + .3 * fore - .12 * np.clip(-np.cos(a), 0, 1)
        top = .522
        c, s = np.maximum(np.cos(t), 1e-6), np.maximum(np.sin(t), 0)
        form = ((c / foot) ** k + (s / top) ** k) ** (-1 / k)
        form = np.where(t <= 0, foot / np.maximum(c, .2), form)
        u = np.clip(t / 1.5, 0, 1)
        form = form + fore * .022 * np.sin(np.clip(u * 1.7, 0, 1) * np.pi)
        lie = (1 - fore) * np.sin(u * np.pi) * (.006 * np.cos(2 * a + 1 + 4 * u) + .006 * np.cos(3 * a + 2 - 5 * u) + .004 * np.cos(7 * a - 3 * u))
        r = np.maximum(form + lie, r + .04)
        # Panels are drawn in where they are sewn together
        away = np.abs((a / (np.pi / 3) + .5) % 1 - .5) * np.pi / 3 * np.maximum(c, .05) * r
        r = r - sewn * np.exp(-(away / .014) ** 2) * np.clip((1.5 - t) * 3, 0, 1)
        return AT + d * (r + off)[..., None]

    def N(a, t, e=.012):
        a, t = np.broadcast_arrays(np.asarray(a, float), np.asarray(t, float))
        n = unit(np.cross(P(a, t + e) - P(a, t - e), P(a + e, t) - P(a - e, t)))
        return n * np.sign((n * way(a + turn, t)).sum(-1, keepdims=True))

    arch = lambda d: H * np.clip(1 - np.abs(np.clip(d / W, -1, 1)) ** 2.3, 0, 1) ** (1 / 2.3)
    foot_ = -.022
    # Columns: one in every seam, one under each line of thread beside it, the arch evenly round. Threads keep
    # their distance from the seam, so towards the button these columns open out and the rest make way.
    seam = np.pi / 3
    beside = lambda t: np.minimum(.0245 / (.56 * np.maximum(np.cos(t), .01)), .2)
    half = [(0, 0, 0), (0, 0, 1)]  # (angle at the hem, angle at the top, side of a seam it keeps to)
    half += [(seam * x, seam * y, 0) for x, y in ((.24, .3), (.5, .5), (.76, .7))] + [(seam, seam, k) for k in (-1, 0, 1)]
    half += [(seam * (1 + x), seam * (1 + y), 0) for x, y in ((.27, .3), (.5, .5), (.73, .7))] + [(2 * seam, 2 * seam, k) for k in (-1, 0, 1)]
    rest = [2 * seam + .25, 2 * seam + .43, *(np.pi - W * np.array([1, .96, .82, .6, .34]))]
    half += [(a, y, 0) for a, y in zip(rest, 2 * seam + seam * np.linspace(.28, .72, len(rest)))] + [(np.pi, np.pi, -1), (np.pi, np.pi, 0)]
    every = sorted([*half, *[(-a, -y, -k) for a, y, k in half if (a, k) not in ((0, 0), (np.pi, 0))]], key=lambda c_: (c_[0], c_[2]))
    foot_a, top_a, keeps = (np.array(x) for x in zip(*every))
    cols = foot_a + keeps * beside(0)
    low = np.where(np.pi - np.abs(cols) < W, np.maximum(arch(np.pi - np.abs(cols)), foot_), foot_)
    steps = np.array([0, .10, .23, .37, .51, .65, .79, .91, 1])
    ts = low + (1.50 - low) * steps[:, None]  # to under the button
    spread = np.clip(steps, 0, 1)[:, None] ** 1.4
    way_round = foot_a + (top_a - foot_a) * spread + keeps * np.where(steps[:, None] > 0, beside(ts), beside(0))
    v, f, n = grid(P, way_round, ts, True)
    n = N(way_round, ts).reshape(-1, 3)
    away = np.abs((foot_a / seam + .5) % 1 - .5) * seam + np.abs(keeps)
    tone = np.broadcast_to(np.where(away < .01, .72, 1), ts.shape).ravel()
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 170, tone=tone, n=n)
    # The hem turns in to the head, where the sweatband meets the hair
    hem = cols[np.pi - np.abs(cols) >= W - 1e-6]
    h_ = np.full(len(hem), foot_)
    inner = lambda t, off: on(hem + turn, t, off)
    edge = P(hem, h_)
    snug = lambda off: clear(inner(foot_ - .002, off), off)
    v, f = loft([edge, clear(inner(foot_ - .016, .036), .02), snug(.012)], False)
    if (mk.normals(v, f) @ UP).sum() > 0:
        f = f[:, ::-1]
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 60, tone=np.repeat([.95, .8, .6], len(hem)))
    v, f = loft([snug(.012)[1:-1], on(hem[1:-1] + turn, .2, .02)], False)  # stops short of the opening
    if (mk.normals(v, f) * (v - AT)).sum() > 0:
        f = f[:, ::-1]
    kit.add(v, f, "Head", "second", "Fabric", ALL_OF, 0, tone=np.full(len(v), .8))

    # Peak: bent over the brow, two layers with a rounded edge between them
    U = 17
    u = np.sin(np.linspace(-1, 1, U) * np.pi / 2 * .86) / np.sin(np.pi / 2 * .86)
    wide = 58 * D
    ahead = unit(np.array([0, -.30 if back else -.13, 1.0 if back else -1.0]))
    root = P(u * wide, .022 + .088 * (1 - u ** 2), -.004 - .022 * u ** 12)
    long_ = .37 * np.clip(1 - np.abs(u) ** 2.6, 0, 1) ** .78
    bend = (.12 if back else .070) * u ** 2 * (1 - u ** 8)  # its two corners run out into the hem

    def Q(t):
        t = np.reshape(t, (-1, 1)) * np.ones(U)
        return root + ahead * (long_ * t)[..., None] + np.array([0, -1.0, 0]) * (bend * t + .016 * (1 - u ** 8) * t ** 2)[..., None] + np.array([1.0, 0, 0]) * (root[:, 0] * .07 * t)[..., None]
    lay = Q(np.linspace(0, 1, 4))
    sheet = lambda p: loft(list(p), False)
    v, f = sheet(lay)
    n = mk.normals(v, f)
    if n[:, 1].sum() < 0:
        f, n = f[:, ::-1], -n
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 48, n=n)
    up = n.reshape(4, U, 3)
    thick = .024
    v, f = sheet((lay - up * thick)[[0, 2, 3]])
    if mk.normals(v, f)[:, 1].sum() > 0:
        f = f[:, ::-1]
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 28, tone=np.full(len(v), .8))
    e = lay[-1]
    out = unit(np.gradient(e, axis=0))
    out = np.cross(out, up[-1])
    out *= np.sign((out @ ahead).sum())
    v, f, n = swept(e, up[-1], out, [(0, 0), (.008, -.006), (.007, -thick + .004), (0, -thick)])
    if (n * np.tile(out, (4, 1))).sum() < 0:
        f, n = f[:, ::-1], -n
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 30, tone=np.full(len(v), .95), n=n)
    # Its two ends: worn backwards, they stand clear of the head
    over, under = np.r_[lay, [e + out * .008 - up[-1] * .006]], np.r_[lay - up * thick, [e + out * .007 - up[-1] * (thick - .004)]]
    ends = []
    for i, j in ((0, 1), (-1, -2)):
        v, f = loft([over[:, i], under[:, i]], False)
        ends.append((v, f if (mk.normals(v, f) * (e[i] - e[j])).sum() > 0 else f[:, ::-1]))
    v, f = np.concatenate([v for v, _ in ends]), np.concatenate([ends[0][1], ends[1][1] + len(ends[0][0])])
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 4, tone=np.full(len(v), .9))
    lines = []
    for d in (.026, .070, .114, .158, .202, .246):
        ok = np.flatnonzero(long_ > d + .012)
        t = 1 - d / np.maximum(long_, 1e-3)
        p = np.stack([Q(t[i])[0][i] for i in ok])
        lines.append((p, np.stack([up[-1][i] for i in ok])))
    threads(kit, lines, width=.006)

    # Twin rows of thread beside every seam, eyelets, button
    lines, spots, ways = [], [], []
    for i in np.flatnonzero(keeps):  # on the edges of the cloth, or it would dip under
        a, t = way_round[:, i], ts[:, i]
        on_cloth = t[0] + (.02 if t[0] < 0 else .095)
        up_ = np.r_[on_cloth, t[(t > on_cloth + .03) & (t < 1.36)], 1.36]
        a = np.interp(up_, t, a)
        lines.append((P(a, up_), N(a, up_)))
    for k in range(-2, 4):
        a = (k + .5) * seam
        spots.append(P(a, .93) - N(a, .93) * .003)
        ways.append(N(a, .93))
    threads(kit, lines)
    v, f = rings_(spots, ways, .024)
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 0, tone=np.tile(np.r_[np.full(7, .72), np.full(7, .9), .2], 6))
    c0 = P(0.0, 1.5) * .5 + P(np.pi, 1.5) * .5
    ang = np.arange(10) / 10 * 2 * np.pi
    knob = lambda r, o: c0 + UP * o + r * (np.cos(ang)[:, None] * LEFT + np.sin(ang)[:, None] * FORE)
    kit.add(*loft([knob(.052, -.012), knob(.05, .012), knob(.034, .026)], True, (False, True)), "Head", "main", "Fabric", ALL_OF, 12, tone=np.r_[np.full(10, .7), np.full(21, 1.0)])

    # The opening: a band of cloth folded over its edge and sewn down
    b = np.sin(np.linspace(-1, 1, 17) * np.pi / 2) * W
    t = arch(b)
    b, t = np.r_[-W, b, W], np.r_[foot_ - .012, np.maximum(t, .03), foot_ - .012]
    p, q = P(np.pi + b, t, 0, 0), N(np.pi + b, t, .02)
    run = unit(np.gradient(p, axis=0))
    e = unit(np.cross(run, q))
    mid = P(np.pi, .2)
    e *= np.sign(((p - mid) * e).sum())
    v, f, n = swept(p, q, e, [(.036, 0), (.034, .011), (.004, .014), (-.008, .003), (-.002, -.014), (.034, -.020)], True)
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 46, n=n, tone=np.repeat([.75, 1, 1, .85, .6, .5], len(p)))
    threads(kit, [((p + e * .021 + q * .0105)[1:-1], q[1:-1])])
    # What one sees of the inside through the opening
    b = np.array([0, .16, .28, .36, .40, .425, .45, .66, 1.05])
    b = np.r_[-b[:0:-1], b]
    t = np.where(np.abs(b) < W, arch(b) + .012, foot_ + .004)
    v, f = loft([P(np.pi + b, t + (1.5 - t) * x, -.024 if x else -.015) for x in (0, .3, .66, 1)], False)
    if (mk.normals(v, f) * (v - AT)).sum() > 0:
        f = f[:, ::-1]
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 0, tone=np.full(len(v), .6))
    # The strap runs behind the border at both ends, through a buckle
    b = np.pi + np.linspace(-W - .13, W + .13, 13)

    def lie(b, t, o):
        """Between its ends it is pulled in: to the brow, or behind to the hair, which has to get out over it."""
        k = np.clip(np.cos((np.asarray(b, float) - np.pi) / (W + .10) * np.pi / 2), 0, 1)[..., None] ** (.6 if back else 1)
        off = o + (.028 + .16 * np.clip(t, 0, .2) if back else .055)  # on skin at its lower edge, on hair at its upper
        p = P(b, t, o)
        return p * (1 - k) + clear(p, off, off if back else .3) * k
    at, broad = (.092, .098) if back else (.020, .064)  # hair on its way out needs the room above it
    q = lie(b, at, -.016)

    def flat_(b):
        """The way the strap faces."""
        n = unit(np.cross(np.gradient(lie(b, at, -.016), axis=0), lie(b, at + .06, -.016) - lie(b, at - .06, -.016)))
        return n * np.sign((n * way(b + turn, at)).sum())
    v, f = band(q, flat_(b), broad, .012, [(-1, -1), (-.96, .7), (.96, .7), (1, -1)], (False, False))
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 24, tone=np.full(len(v), .9))
    seams = at - (broad - .024), at + (broad - .024)
    lines = [(lie(b, t, -.0095), flat_(b)) for t in seams]
    b = np.pi + np.linspace(-.13, .19, 5)
    q = lie(b, at, -.001)
    v, f = band(q, flat_(b), broad - .008, .012, [(-1, -1), (-.96, .7), (.96, .7), (1, -1)], (True, False))
    v, f, n = flat(v, f, 50)
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 0, n=n)
    threads(kit, lines + [(lie(np.full(4, np.pi - .105), np.linspace(*seams, 4), .0045), flat_(b)[:1].repeat(4, 0))], width=.005)
    b = np.array([np.pi + .2 - .03, np.pi + .2 + .03])
    mid = lie(b, at, -.004)
    o = flat_(b).mean(0)
    kit.add(*buckle(mid.mean(0), unit(mid[1] - mid[0]), o, .07, broad + (.026 if back else .018), .011), "Head", "third", "Metal", ALL_OF, 12, fixed="9A9DA1")
    return kit


def buckle(at, along, out, wide, high, thick=.014, bar=True):
    """A rounded wire frame with a bar across its middle, lying on webbing that runs `along`."""
    up = np.cross(out, along)
    a = np.array([[-1, -.7], [-1, .7], [-.6, 1], [.6, 1], [1, .7], [1, -.7], [.6, -1], [-.6, -1]])
    ring = lambda k, o: at + (a * [wide / 2 - k, high / 2 - k]) @ np.array([along, up]) + out * o
    m = [loft([ring(-.002, -.006), ring(.0, thick), ring(.013, thick), ring(.015, -.006)], True)]
    if bar:
        m.append(band(np.array([at - up * high * .45, at + up * high * .45]) + out * (thick * .35), out, .013, thick, [(-1, -1), (-1, 1), (1, 1), (1, -1)], (False, False)))
    v, f, n = flat(*cat(*m), 50)
    return v, f


def Cap():
    return cap(0.0)


def CapBack():
    return cap(np.pi)


def Bucket():
    """Six pieces of cotton twill: a soft crown with a sewn-in top and a stitched brim, turned up behind."""
    kit = Kit()

    def made(n, walls):
        a = np.arange(n) / n * 2 * np.pi
        rear = np.clip(-np.cos(a), 0, 1) ** 1.5
        fore = np.clip(np.cos(a), 0, 1) ** 1.3
        base = on(a, .0, .052)
        flat_ = unit((base - AT) * [1, 0, 1])
        limp = wave(a, (2, .5, .7), (3, .8, 1.9), (5, .45, .4)) * (1 - .85 * rear)
        steep = np.radians(44 - 20 * fore - 50 * rear + 7 * limp)  # how far the brim hangs
        wide = .255 - .012 * fore - .03 * rear + .008 * limp

        def brim(t, under=0.0):
            t = np.reshape(t, (-1, 1))
            u = (wide * t)[..., None]
            curl = steep * (1.18 - .32 * t)
            return base + u * (flat_ * np.cos(curl)[..., None] + np.array([0, -1.0, 0]) * np.sin(curl)[..., None]) - UP * np.reshape(under, (-1, 1, 1))
        # Crown: rings on the way up, the seam of the top standing proud
        sag = lambda s, k: wave(a, (2, .012, k), (3, .012, 1 + 2 * k), (5, .007, 3 - 2 * k)) * s
        ring_ = lambda high, scale, dent=0.0: AT + (base - AT) * np.reshape(scale * (1 + np.asarray(dent)), (-1, 1)) + UP * np.reshape(high, (-1, 1))
        slope = -.045 * np.cos(a) + .008 * np.cos(2 * a + 1)  # the top lies flatter than the hat line
        up = [ring_(h_ + slope * h_ / .4 * min(s_ / .9, 1), s_ * (1 + .012 * fore), sag(k_, i * .7)) for i, (h_, s_, k_) in enumerate(walls)]
        return a, base, flat_, brim, ring_, sag, up
    walls = [(-.01, 1.0, 0), (.09, .988, 1), (.19, .965, 1.9), (.28, .935, 1.7), (.355, .895, .8), (.378, .884, .6), (.390, .870, .6), (.388, .852, .6), (.418, .785, .6), (.458, .57, .5), (.474, .28, .3)]
    n = 40
    a, base, flat_, brim, ring_, sag, up = made(n, walls)
    # Brim: an upper and an under cloth with a rounded edge
    top, low = brim([-.03, .3, .65, .97]), brim([.0, .5, .965], .021)
    edge = brim([1.0], .010)
    inside = [on(a, .10, .014), clear(on(a, -.02, .012), .012), clear(on(a, -.045, .035), .022)]
    under_ = [*inside, *low[1:], edge[0]]
    v, f = loft(under_, True)
    kit.add(*turned_to(v, f, -UP), "Head", "main", "Fabric", ALL_OF, 0, tone=np.repeat([.45, .6, .75, .82, .85, .95], n))
    v, f = loft([edge[0], *top[::-1]], True)
    kit.add(*turned_to(v, f, UP), "Head", "main", "Fabric", ALL_OF, 0, tone=np.repeat([.95, 1, 1, 1, .72], n))
    v, f = loft(up, True, (False, True))
    tn = [.72, 1, 1, 1, 1, .8, .95, .72, 1, 1, 1]
    kit.add(v, f, "Head", "main", "Fabric", ALL_OF, 0, tone=np.r_[np.repeat(tn, n), 1])
    loop = lambda p: np.r_[p, p[:1]]
    lines = []
    for t in (.14, .31, .48, .65, .82, .95):
        p, q = brim([t])[0], brim([t + .03])[0] - brim([t - .03])[0]
        o = unit(np.cross(np.roll(p, -1, 0) - np.roll(p, 1, 0), q))
        lines.append((loop(p), loop(o * np.sign((o @ UP).sum()))))
    wall = unit(up[4] - AT - UP * ((up[4] - AT) @ UP)[:, None])
    lines.append((loop(up[4] * .9 + up[3] * .1), loop(wall)))
    # Side seams, sewn twice, and brass eyelets
    spots, ways = [], []
    for s in (n // 4, 3 * n // 4):
        lines.append((np.stack([u[s] for u in up[:5]]), np.stack([wall[s]] * 5)))
        for d in (-3, 3):
            spots.append(up[2][s + d] * .7 + up[1][s + d] * .3)
            ways.append(wall[s + d])
    threads(kit, lines, width=.0065)
    kit.add(*rings_(spots, ways, .021), "Head", "third", "Metal", ALL_OF, 0, fixed="8E8B80")
    # Seen from afar
    m = 24
    a, base, flat_, brim, ring_, sag, up = made(m, [(.0, 1.0, 0), *[walls[k] for k in (2, 4, 7, 9)]])
    top, edge, low = brim([0, .97]), brim([1.0], .008), brim([.5], .032)
    v, f = loft([on(a, -.02, .012), low[0], edge[0], top[1], *up], True, (False, True))
    kit[2].light = (v, f, mk.normals(v, f), np.r_[np.repeat([.6, .8, .95, 1, .72, 1, 1, .85, 1], m), 1])
    return kit


def turned_to(v, f, way_):
    return (v, f) if (mk.normals(v, f) @ way_).sum() > 0 else (v, f[:, ::-1])


def rings_(spots, ways, r, sides=7):
    """Eyelets: a raised ring round a hole."""
    ang = np.arange(sides) / sides * 2 * np.pi
    out = []
    for p, q in zip(spots, ways):
        x = unit(np.cross(q, UP + FORE * .1))
        y = np.cross(q, x)
        c_ = lambda r, o: p + q * o + r * (np.cos(ang)[:, None] * x + np.sin(ang)[:, None] * y)
        v, f = loft([c_(r, 0), c_(r * .68, .009)], True, (False, True))
        v[-1] -= q * .01
        out.append((v, f))
    return cat(*out)


def slot2(a, b, ha, hb, r):
    """Rounded box in the plane."""
    x, y = np.abs(a) - ha + r, np.abs(b) - hb + r
    return np.hypot(np.maximum(x, 0), np.maximum(y, 0)) + np.minimum(np.maximum(x, y), 0) - r


def shell(kit, solid, low, high, step, near, far, role="main", mat="SmoothPlastic", keep=None, **kw):
    m = surf(solid, low, high, step)
    if keep is not None:
        m = trim(m, keep(m[0]))
    return kit.add(m[0], m[1], "Head", role, mat, near, far, n=m[2], **kw)


# ------------------------------------------------------------------ helmets

class Husk:
    """The outside of a helmet, looked at from a point within: a field, and where it lies in any direction."""

    def __init__(self, field, middle):
        self.field, self.middle = field, np.asarray(middle, float)

    def cast(self, start, d, far=1.35):
        """From start outwards along d (one of each per point), the outermost place on the shell."""
        start, d = np.broadcast_arrays(np.asarray(start, float), unit(np.asarray(d, float)))
        s, d = start.reshape(-1, 3), d.reshape(-1, 3)
        r = np.linspace(far, .05, 53)
        k = (self.field((s[:, None] + d[:, None] * r[None, :, None]).reshape(-1, 3)).reshape(len(s), -1) < 0).argmax(1)
        lo, hi = r[k], r[np.maximum(k - 1, 0)]
        for _ in range(12):
            m = (lo + hi) / 2
            got = self.field(s + d * m[:, None]) < 0
            lo, hi = np.where(got, m, lo), np.where(got, hi, m)
        return (s + d * lo[:, None]).reshape(start.shape)

    def normal(self, p):
        return unit(grad(self.field, np.reshape(p, (-1, 3)), .02)).reshape(np.shape(p))

    def across(self, a, y, axis=-.12):
        """Unrolled about an upright line: a studs round from the middle of the face, y studs up."""
        a, y = np.broadcast_arrays(np.asarray(a, float), np.asarray(y, float))
        w = a / .62
        return self.cast(np.stack([0 * w, y, 0 * w + axis], -1), np.stack([-np.sin(w), 0 * w, -np.cos(w)], -1))

    def hem(self, edge, n, low=-1.45):
        """The loop where the shell ends: as high as edge(z) says."""
        phi = np.arange(n) / n * 2 * np.pi
        d = lambda t: np.stack([-np.sin(phi) * np.cos(t), np.sin(t), -np.cos(phi) * np.cos(t)], 1)
        lo, hi = np.full(n, low), np.full(n, .75)
        for _ in range(22):
            m = (lo + hi) / 2
            p = self.cast(self.middle, d(m))
            up = p[:, 1] > edge(p[:, 2])
            lo, hi = np.where(up, lo, m), np.where(up, m, hi)
        return self.cast(self.middle, d(hi))

    def skin(self, loops, size, even=False):
        """The shell as triangles of about one size, that keep to the loops: the first is the hem, the
        others are holes. Even points are strewn between them and joined as neighbours on a ball.
        even: closer together where the shell is far from its middle and bends more."""
        ball = [unit(q - self.middle) for q in loops]
        own = np.concatenate([np.full(len(q), i) for i, q in enumerate(ball)])
        fixed = np.concatenate(ball)
        phi = lambda d: np.arctan2(-d[:, 0], -d[:, 2])
        lat = lambda d: np.arcsin(np.clip(d[:, 1], -1, 1))
        o = np.argsort(phi(ball[0]))
        rim_ = lambda d: lat(d) - np.interp(phi(d), phi(ball[0])[o], lat(ball[0])[o], period=2 * np.pi)
        m = 9000
        k = np.arange(m) + .5
        y, g_ = 1 - 2 * k / m, np.pi * (1 + 5 ** .5) * k
        d = np.stack([np.cos(g_) * np.sqrt(1 - y * y), y, np.sin(g_) * np.sqrt(1 - y * y)], 1)
        d = d[(d[:, 0] <= 0) & (rim_(d) > 0)]
        for b in ball[1:]:  # not in a hole
            c_ = unit(b.mean(0))
            x = unit(np.cross(c_, [0, 1, 0.0]))
            y = np.cross(x, c_)
            pol = np.stack([(b @ x) / (b @ c_), (b @ y) / (b @ c_)], 1)
            q = np.stack([(d @ x) / np.maximum(d @ c_, .05), (d @ y) / np.maximum(d @ c_, .05)], 1)
            d = d[~(measure.points_in_poly(q, pol) & (d @ c_ > .05))]
        dense = 1
        if even:
            dense = np.linalg.norm(self.cast(self.middle, d) - self.middle, axis=1)
            dense = np.maximum(dense / np.median(dense), .9) ** 1.7
        gap = cKDTree(fixed).query(d)[0] / .8 * dense
        extra = []
        while True:
            i = gap.argmax()
            if gap[i] < size:
                break
            p = d[i]
            both_ = [unit(p * [0, 1, 1])] if abs(p[0]) < size * .45 else [p, p * [-1, 1, 1]]
            extra += both_
            for p in both_:
                gap = np.minimum(gap, np.linalg.norm(d - p, axis=1) * dense)
            gap[i] = 0
        d = np.concatenate([fixed, extra])
        own = np.r_[own, np.full(len(extra), -1)]
        from scipy.spatial import ConvexHull
        f = ConvexHull(d).simplices
        same = (own[f] == own[f[:, :1]]).all(1) & (own[f[:, 0]] >= 0)
        inside = same & (own[f[:, 0]] == 0) & (rim_(unit(d[f].mean(1))) > .004)
        f = f[~same | inside]
        v = np.concatenate([np.concatenate(loops), self.cast(self.middle, np.array(extra))])
        n = self.normal(v)
        way = np.einsum("ij,ij->i", np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), n[f].sum(1))
        f = np.where((way > 0)[:, None], f, f[:, ::-1])
        return v, f, n

    def edge(self, loop, hole=False):
        """For every point of a loop: which way is out of the shell and which way is off its edge."""
        n = self.normal(loop)
        e = unit(np.cross(np.roll(loop, -1, 0) - np.roll(loop, 1, 0), n))
        return n, e * np.sign(((loop.mean(0) - (loop if hole else self.middle)) * e).sum())


def lipped(loop, n, e, section):
    """A closed edge with this section, listed from the outside inwards: (off the edge, out of the shell)."""
    v, f = loft([loop + e * a + n * b for a, b in section], True)
    k = len(loop)
    out = np.concatenate([np.repeat(n * (c_[0] - a[0]) - e * (c_[1] - a[1]), 2, 0) for a, c_ in zip(section, section[1:])])
    if (np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]) * out).sum() < 0:
        f = f[:, ::-1]
    return v, f, mk.normals(v, f)


def pill(husk, mid, across, up, wide, high):
    """A slot with round ends on a shell. across, up: its axes at mid."""
    long_ = wide - high
    t = np.array([-1, -.33, .33, 1]) * np.pi / 2
    end = np.stack([long_ + high * np.cos(t), high * np.sin(t)], 1)
    side = np.array([[long_ * .33, high], [-long_ * .33, high]])
    p = np.r_[end, side, -end, -side]
    p = mid + p[:, :1] * across + p[:, 1:] * up
    return husk.cast(husk.middle, p - husk.middle)


def slots(kit, husk, loops, deep=.05, role="second", mat="Fabric", tone=.75, **kw):
    """The walls of vents, and the padding at the bottom of them."""
    walls, floors = [], []
    for q in loops:
        n, e = husk.edge(q, True)
        n = np.broadcast_to(unit(n.mean(0)), n.shape)
        c_ = q.mean(0)
        walls.append(lipped(q, n, e, [(0, 0), (.004, -.007), (.007, -deep - .004)]))
        low = q + e * .005 - n * deep
        k = len(q)
        v = np.r_[low, [low.mean(0)]]
        f = np.array([(i, (i + 1) % k, k) for i in range(k)])
        floors.append((v, facing(v, f, np.r_[n, n[:1]])))
    v, f = cat(*[(a, b) for a, b, _ in walls])
    kit.add(v, f, "Head", "main", "SmoothPlastic", ALL_OF, 0, n=np.concatenate([c for _, _, c in walls]), tone=np.tile(np.repeat([1, .8, .5], len(loops[0])), len(loops)))
    v, f = cat(*floors)
    kit.add(v, f, "Head", role, mat, ALL_OF, 0, tone=np.full(len(v), tone), **kw)


# Where a strap runs: a line pulled tight round the widest jaw, that every head draws in to its own.
# (x, y, z), the rider's right side. Under the chin it runs through the corner of the throat, where
# the eight are within .03 of each other.
JOIN = (.330, 5.266, -.228)
CHEEK = [(.379, 5.60, -.405), (.386, 5.47, -.338), (.372, 5.36, -.282)]
CHIN = [(.312, 5.175, -.242), (.298, 5.103, -.272), (.256, 5.034, -.307), (.170, 4.977, -.337), (.075, 4.932, -.360), (0, 4.923, -.365)]


def root(husk, hem, z, deep=.075):
    """Where webbing leaves the padding above the hem, at this z on the rider's right."""
    q = hem[np.argmin(np.abs(hem[:, 2] - z) + (hem[:, 0] < .1))]
    return q - husk.normal(q[None])[0] * deep + [0, .08, 0]


def jaws(face=None):
    """One of the eight heads as sculpted, ears and all, or all of them: to measure from."""
    if "jaws" not in _skull:
        import heads
        from mathutils.bvhtree import BVHTree
        net = heads.net()
        _skull["jaws"] = {k: BVHTree.FromPolygons((net.map @ heads.sculpt(k)[:13380]).tolist(), net.f.tolist()) for k in heads.FACES}
    return [_skull["jaws"][face]] if face else list(_skull["jaws"].values())


def off_skin(x, face=None):
    """How far a point is off the nearest of these heads, and the way out of it there."""
    near = []
    for t in jaws(face):
        at, n, _, r = t.find_nearest(x.tolist())
        # Nothing worn goes deep. Further off, the side of the nearest face says nothing about in or out
        near.append((r if r > .06 or (x - np.array(at)) @ np.array(n) > 0 else -r, tuple(n)))
    d, n = min(near)
    return d, np.array(n)


def off_jaws(p, least, face=None):
    """Points moved out until no skin is nearer than `least`."""
    out, least = np.array(p, float), np.broadcast_to(least, len(p))
    for i in range(len(out)):
        for _ in range(5):
            d, n = off_skin(out[i], face)
            if d >= least[i]:
                break
            out[i] += n * (least[i] - d)
    return out


def drawn_in(p, way_, least, face):
    """How far each point can go against its `way_` before it is this near to the skin."""
    room = np.zeros(len(p))
    for i in range(len(p)):
        for _ in range(12):
            d = off_skin(p[i] - way_[i] * room[i], face)[0] - least[i]
            if d < .001 or room[i] > .14:
                break
            room[i] += d * .8
    return room


def backed_off(ring, way_, least=.010, most=.12):
    """A ring of points moved along `way_` until it is clear of all eight heads, ears and all."""
    ring, way_ = np.array(ring, float), unit(np.broadcast_to(way_, np.shape(ring)))
    go, least = np.zeros(len(ring)), np.broadcast_to(least, len(ring))
    for i in range(len(ring)):
        inside = [t for t in np.arange(0, most, .006) if off_skin(ring[i] + way_[i] * t)[0] < least[i]]
        go[i] = inside[-1] + .006 if inside else 0
    go = np.maximum(go, np.maximum(np.roll(go, 1), np.roll(go, -1)) * .75)  # an ear is thinner than the ring is fine
    return ring + way_ * go[:, None]


def seat(line, up, wide, thick, face, ends=(1, 0)):
    """A strap lifted until neither its edges nor the stretches between its points are in the skin.
    ends: how many points at each end keep their place."""
    line, flip = np.array(line, float), np.array([-1.0, 1, 1])
    k = len(line)
    wide, thick = np.broadcast_to(wide, k), np.broadcast_to(thick, k)
    done = np.zeros(k)
    for _ in range(5):
        _, s, u = frame(line, up)
        low = np.stack([line + s * wide[:, None] * t - u * thick[:, None] for t in (-.5, 0, .5)])
        between = (low[:, 1:] + low[:, :-1]) / 2
        need = lambda q: np.array([max(.003 - off_skin(x * m, face)[0] for x in q[:, i] for m in (np.ones(3), flip)) for i in range(q.shape[1])])
        a, b = need(low), need(between)
        push = np.clip(np.max([a, np.r_[b, 0], np.r_[0, b]], 0), 0, .04 - done)  # more would be an ear, not a cheek
        push[:ends[0]] = 0
        push[k - ends[1]:] = 0
        if push.max() < .001:
            break
        line += u * push[:, None]
        done += push
    return line


def straps(kit, front=None, behind=None, faces=(None,)):
    """Webbing down both cheeks from the shell (front and behind are where it leaves it), through a
    slider under the ear, and as one padded band under the chin, with a buckle at the jaw. With no
    front it is the strap of a full helmet, that comes out of the cheek padding.
    faces: for each of these heads a strap of its own, that only shows on that head. None stands for
    all of them: a strap that clears the widest jaw, and hangs a little loose on a slim one."""
    for face in faces:
        _strap(kit, front, behind, face, {"face": face} if face else {})


def _strap(kit, front, behind, face, only):
    flip = np.array([-1.0, 1, 1])
    side = curve([front, *CHEEK, JOIN], 8) if front is not None else np.linspace(CHEEK[-1], JOIN, 3)
    half = curve([JOIN, *CHIN], 9)
    k = len(side) - 1
    path = np.r_[side[:-1], half]
    under = lambda q: unit(q - [0, 5.25, -.24] + np.array([0, 0, -.24]) * np.clip(1 - np.abs(q[:, :1]) / .3, 0, 1))
    away = np.r_[unit(side[:-1] * [1, 0, 0] + [.02, -.01, -.03]), under(half)]
    least = np.r_[np.full(k, .010), np.full(len(half), .014)]
    if front is not None:
        least[1:4] = .032, .030, .020  # over the hair at the temples
    hung = int(front is not None)  # its upper end stays in the padding
    path[hung:] = off_jaws(path[hung:], least[hung:], face)
    if face:
        room = drawn_in(path, away, least, face)
        room[:hung] = 0
        path = path - away * gaussian_filter(np.minimum(room, np.minimum(np.r_[room[1:], room[-1]], np.r_[room[0], room[:-1]])), .8, mode="nearest")[:, None]
        path[hung:] = off_jaws(path[hung:], least[hung:], face)
    path = seat(path, away, np.r_[np.full(k, .062), np.full(len(half), .078)], np.r_[np.full(k, .0065), np.full(len(half), .0085)], face, (hung, 0))
    path[-1, 0] = 0
    join, half = path[k], path[k:]
    if front is not None:
        rear = np.linspace(behind, join, 4)
        rear[1:3] = off_jaws(rear[1:3], [.058, .036] if face else [.012, .012], face)  # over the hair behind the ear, which all eight ears together leave no room for
        rear = seat(rear, unit(rear * [1, 0, 0] + [.02, -.01, .08]), .062, .0065, face, (1, 1))
    bands = []
    for s in (1, -1):
        for q, lean in ((path[:k + 1], -.03), (rear, .08)) if front is not None else ((path[:k + 1], .08),):
            o = unit(q * [1, 0, 0] + [.02, -.01, lean])
            m = flip if s < 0 else np.ones(3)
            bands.append(band(q * m, o * m, .062, .013, [(-1, -1), (-1, 1), (1, 1), (1, -1)], (False, False)))
    loop = np.r_[half, half[-2::-1] * flip]
    out = under(loop)
    v, f = cat(*bands)
    v, f, n = flat(v, f, 50)
    kit.add(v, f, "Head", "third", "Fabric", ALL_OF, 60 if front is not None else 0, n=n, fixed="2A2C30", **only)
    v, f = band(loop, out, np.r_[.05, np.full(15, .078), .05], np.r_[.016, np.full(15, .024), .016], [(-1, -.7), (-1, .3), (-.8, 1), (.8, 1), (1, .3), (1, -.7)], (False, False))
    kit.add(v, f, "Head", "third", "Fabric", ALL_OF, 40, fixed="2A2C30", **only)
    # Sliders, and the buckle: two halves with the clips showing between them
    bits = []
    for m in (np.ones(3), flip) if front is not None else ():
        o, d = unit(np.array([1, -.12, -.1])), unit(half[1] - half[0])
        bits.append(_boxy(np.array([join - d * .036, join + d * .030]) * m + o * m * .014, o * m, .078, .024))
    p, o = loop[4] * .5 + loop[3] * .5, unit(out[3] + out[4])
    d = unit(loop[4] - loop[3])
    line = lambda a, b, lift=.016: np.array([p + d * a, p + d * b]) + o * lift
    bits += [_boxy(line(-.055, .005), o, .092, .034), _boxy(line(.018, .058), o, .092, .032), _boxy(line(-.01, .03, .012), o, .066, .026)]
    v, f = cat(*bits)
    v, f, n = flat(v, f, 40)
    kit.add(v, f, "Head", "third", "SmoothPlastic", ALL_OF, 0, n=n, fixed="1D1F22", **only)


def _boxy(line, up, width, thick):
    return band(line, up, width, thick, [(-1, -1), (-1, .5), (-.8, 1), (.8, 1), (1, .5), (1, -1)])


def SkateLid(faces=(None,)):
    """A round shell with a rolled edge, a dozen slots, and foam that fills it out to the head."""
    kit = Kit()
    S = skull_block()
    husk = Husk(lambda q: S(q) - .15 + .4 * np.clip(5.68 - q[:, 1], 0, .5) ** 1.6 * np.clip(q[:, 2] / .3, 0, 1), AT)  # drawn in at the nape
    edge = PchipInterpolator([-1.2, -.72, -.52, -.36, -.22, -.06, .07, .2, .36, .8], [5.90, 5.885, 5.825, 5.725, 5.66, 5.645, 5.585, 5.48, 5.42, 5.40])
    hem = husk.hem(edge, 40)
    holes = []
    for phi, th, ln, wd in ((14, 24, .085, .026), (17, 52, .075, .026), (58, 40, .075, .025), (64, 66, .055, .024), (112, 40, .075, .025), (160, 32, .085, .026), (160, 60, .07, .026)):
        for s in (-1, 1):
            m = husk.cast(AT, way(s * phi * D, th * D)[None])[0]
            n = husk.normal(m[None])[0]
            up = unit(np.array([0, 1, 0]) - n * n[1]) if th < 50 else unit(np.array([0, 0, 1.0]) - n * n[2])
            holes.append(pill(husk, m, up, np.cross(n, up), ln, wd))
    v, f, n = husk.skin([hem, *holes], .19)
    p = kit.add(v, f, "Head", "main", "SmoothPlastic", ALL_OF, 0, n=n)
    slots(kit, husk, holes)
    n, e = husk.edge(hem)
    v, f, m = lipped(hem, n, e, [(0, 0), (.012, .009), (.027, 0), (.020, -.036)])
    kit.add(v, f, "Head", "main", "SmoothPlastic", ALL_OF, 0, n=m, tone=np.repeat([1, 1, .9, .7], len(hem)))
    v, f, _ = lipped(hem, n, e, [(.016, -.030), (.036, -.058), (.032, -.108), (-.02, -.139)])
    v[-2 * len(hem):] = np.r_[clear(v[-2 * len(hem):-len(hem)], .022), clear(v[-len(hem):], .008, .016)]
    kit.add(v, f, "Head", "second", "Fabric", ALL_OF, 60, tone=np.repeat([.7, 1, .95, .7], len(hem)))
    straps(kit, root(husk, hem, -.47), root(husk, hem, .15), faces)
    q, m = settle(husk.field, np.array([[-.5, 5.86, -.42], [-.5, 5.66, .16], [.5, 5.86, -.42], [.5, 5.66, .16]]))
    kit.add(*blobs(q, m, .024, .011, 8), "Head", "third", "Metal", ALL_OF, 0, fixed="6E7277")
    small = husk.hem(edge, 20)
    v, f, n = husk.skin([small], .36)
    n2, e = husk.edge(small)
    v2, f2, m = lipped(small, n2, e, [(0, 0), (.025, -.002), (.018, -.036)])
    p.light = (np.r_[v, v2], np.r_[f, f2 + len(v)], np.r_[n, m], np.r_[np.ones(len(v)), np.repeat([1, .9, .7], 20)])
    return kit


def lining(husk, loops, size, deep):
    """The dark inside of a helmet: a coarse skin set in from the shell, seen from within."""
    v, f, n = husk.skin(loops, size)
    return v - n * deep, f[:, ::-1], -n


def behind(sheet, off):
    """The back of a visor, seen from the rear."""
    husk_n = unit(sheet - [0, 5.6, -.1])
    v, f = loft(list(sheet + husk_n * off), False)
    return v, facing(v, f, -husk_n.reshape(-1, 3))


def pads(spots, face, n=8):
    """Cushions between shell and cheek: domes that rise from the shell towards the face."""
    parts = []
    for mid, up, along, high, long_ in spots:
        a = np.arange(n) / n * 2 * np.pi
        ring = lambda k, c_: mid * (1 - c_) + face(mid) * c_ + up * (np.sin(a) * high * k)[:, None] + along * (np.cos(a) * long_ * k)[:, None]
        v, f = loft([ring(1, 0), ring(.95, .6), ring(.62, .97)], True, (False, True))
        v[-n - 1:] = clear(v[-n - 1:], .008)
        for r in (slice(n, 2 * n), slice(2 * n, 3 * n), slice(3 * n, None)):
            v[r] = backed_off(v[r], mid - face(mid))
        parts.append(turned_to(v, f, face(mid) - mid))
    return cat(*parts)


def FullFace(faces=(None,)):
    """A road helmet: one shell with a chin bar, slots with mesh behind them, a visor on two pivots."""
    kit = Kit()
    S = skull_block()
    mid = np.array([0, 5.31, -.43])

    def body(q):
        # Drawn in below the ears, but roomy at the nape, where long hair is folded up
        d = S(q) - .165 + .42 * np.clip(5.52 - q[:, 1], 0, .7) ** 1.5 * np.clip((q[:, 2] + .7) / .4, 0, 1)
        e = (q - mid) / [.475, .36, .545]
        chin = (np.linalg.norm(e, axis=1) - 1) * .42
        tail = (np.linalg.norm((q - [0, 5.70, -.02]) / [.46, .42, .555], axis=1) - 1) * .42
        nape = (np.linalg.norm((q - [0, 5.36, 0]) / [.39, .33, .475], axis=1) - 1) * .42
        return smin(smin(smin(d, chin, .13), tail, .1), nape, .08)
    husk = Husk(Block(body, (-.8, 4.75, -1.25), (.8, 6.6, .85), .022), (0, 5.55, -.2))
    edge = PchipInterpolator([-1.3, -.92, -.6, -.2, .1, .32, .9], [5.09, 5.06, 5.035, 5.10, 5.20, 5.26, 5.27])
    dark = dict(role="third", fixed="24262A")

    def port(grow=0.0, k=4, sides=10):
        """The opening for the face, unrolled: rounded corners, the upper edge bowed over the brow."""
        w, u, r = .775 + grow, .195 + grow, .12 + grow
        c_ = np.linspace(0, np.pi / 2, k)
        arc = [np.stack([x * (w - r) + r * np.cos(c_ + t), y * (u - r) + r * np.sin(c_ + t)], 1) for x, y, t in ((1, 1, 0), (-1, 1, np.pi / 2), (-1, -1, np.pi), (1, -1, 1.5 * np.pi))]
        side = lambda m, y: np.stack([np.linspace(1, -1, m + 2)[1:-1] * (w - r) * y, np.full(m, u * y)], 1)
        p = np.r_[arc[0], side(sides, 1), arc[1], arc[2], side(sides, -1), arc[3]]
        lift = 5.65 + .035 * np.cos(np.clip(p[:, 0] / .62, -1.6, 1.6))
        return p[:, 0], p[:, 1] + lift
    door = husk.across(*port())
    hem = husk.hem(edge, 40, -1.3)

    def slot(a, y, wide, high, turn=0.0):
        m = husk.across(a, y)
        n = husk.normal(m[None])[0]
        x = unit(husk.across(a + .02, y) - husk.across(a - .02, y))
        up = np.cross(x, n) * (1 if np.cross(x, n)[1] > 0 else -1)
        k, s = np.cos(turn), np.sin(turn)
        return pill(husk, m, x * k + up * s, up * k - x * s, wide, high)
    holes = []
    for s in (-1, 1):
        holes += [slot(s * .175, 5.315, .115, .023, s * .14), slot(s * .165, 5.245, .092, .021, s * .14), slot(s * .15, 6.03, .08, .02, -s * .12)]
        m = husk.cast(AT, way(s * 157 * D, 33 * D)[None])[0]
        n = husk.normal(m[None])[0]
        up = unit(np.array([0, 1, 0]) - n * n[1])
        holes.append(pill(husk, m, up, np.cross(n, up), .085, .022))
    v, f, n = husk.skin([hem, door, *holes], .154)
    p = kit.add(v, f, "Head", "main", "SmoothPlastic", ALL_OF, 0, n=n)
    slots(kit, husk, holes, **dark)
    n, e = husk.edge(hem)
    v, f, m = lipped(hem, n, e, [(0, 0), (.012, .008), (.026, -.002), (.018, -.045)])
    kit.add(v, f, "Head", "main", "SmoothPlastic", ALL_OF, 0, n=m, tone=np.repeat([1, 1, .9, .7], len(hem)))
    # Dark cloth: the neck roll, and the lining with cushions at brow and cheeks
    v, f, m = lipped(hem, n, e, [(.012, -.040), (.028, -.066), (.012, -.115), (-.10, -.135)])
    kit.add(v, f, "Head", dark["role"], "Fabric", ALL_OF, 40, n=m, tone=np.repeat([.7, 1, .9, .6], len(hem)), fixed=dark["fixed"])
    thin_ = hem[::2]
    v, f, n = lining(husk, [thin_, husk.across(*port(0, 3, 8))], .42, .075)
    kit.add(v, f, "Head", dark["role"], "Fabric", ALL_OF, 60, n=n, tone=np.full(len(v), .7), fixed=dark["fixed"])
    n, e = husk.edge(door, True)
    cheek = lambda q: np.array([np.sign(q[0]) * .375, q[1], q[2] + .02])
    spots = [(husk.across(s * .84, 5.38) * [.87, 1, 1], unit(np.array([0, 1.0, -.15])), unit(np.array([0, .15, 1.0])), .17, .17) for s in (-1, 1)]
    v, f = pads(spots, cheek)
    kit.add(v, f, "Head", dark["role"], "Fabric", ALL_OF, 0, tone=np.full(len(v), .95), fixed=dark["fixed"])
    top = np.linspace(-1.36, 1.36, 14)
    rim_ = husk.across(top * .62, 5.862 + .02 * np.cos(top))
    brow = [rim_ - husk.normal(rim_) * .05,
            on(top, .02, .09), on(top, .0, .012), on(top, .16, .02)]
    v, f = loft(brow, False)
    v, f = turned_to(v, f, -UP)
    kit.add(v, f, "Head", dark["role"], "Fabric", ALL_OF, 0, tone=np.full(len(v), .9), fixed=dark["fixed"])
    straps(kit, faces=faces)
    # Rubber round the opening: covers the cut edge of the shell
    v, f, m = lipped(door, n, e, [(-.016, .002), (-.010, .012), (.010, .012), (.018, 0), (.026, -.088), (-.03, -.10)])
    kit.add(v, f, "Head", "third", "Rubber", ALL_OF, 54, n=m, fixed="191A1C")

    # Visor: one curved sheet over the opening, that narrows to an arm on each side and turns on a pivot
    a = np.array([-1.07, -1.05, -1.0, -.94, -.88, -.80, -.66, -.5, -.33, -.165, 0])
    a = np.r_[a, -a[-2::-1]]
    b = np.abs(a)
    high = np.interp(b, [0, .74, .80, .88, .94, 1.0, 1.05, 1.07], [.236, .236, .222, .150, .092, .058, .04, .014])
    y0 = 5.65 + .035 * np.cos(np.clip(a / .62, -1.6, 1.6))
    sheet = np.stack([husk.across(a, y0 + high * t) for t in (1, .45, -.45, -1)])
    m = husk.normal(sheet)
    v, f = loft(list(sheet + m * .026), False)
    f = facing(v, f, m.reshape(-1, 3))
    kit.add(v, f, "Head", "third", "Glass", ALL_OF, 50, n=m.reshape(-1, 3), fixed="1C2126", alpha=.35)
    kit.add(*behind(sheet[:, 2:-2:2], .013), "Head", "third", "Glass", ALL_OF, 0, fixed="1C2126", alpha=.35)
    around = np.r_[sheet[0], sheet[1:3, -1], sheet[3][::-1], sheet[2:0:-1, 0]]
    m = husk.normal(around)
    _, e = husk.edge(around, True)
    e = -e if (e * (around - around.mean(0))).sum() < 0 else e
    walls = []  # its inner side, that shows through the glass where an arm is seen end on
    for run in (np.arange(14, 30), np.r_[np.arange(37, 46), np.arange(7)]):
        v, f = loft([around[run] + m[run] * h_ for h_ in (.023, -.006)], False)
        walls.append((v, facing(v, f, np.r_[-e[run], -e[run]])))
    kit.add(*cat(*walls), "Head", "third", "SmoothPlastic", ALL_OF, 0, fixed="1C2126")
    v, f, n = lipped(around, m, e, [(-.016, .0275), (.004, .024), (.003, -.006)])  # down to the shell
    kit.add(v, f, "Head", "third", "SmoothPlastic", ALL_OF, 0, n=n, fixed="1C2126")
    vs, plain = [], []
    for s in (-1, 1):
        q = husk.across(s * 1.02, 5.652)
        n0 = husk.normal(q[None])[0]
        x = unit(np.cross(n0, [0, 1, 0.0]))
        y = np.cross(n0, x)
        def disc(r, o, m=10):
            t = np.arange(m) / m * 2 * np.pi
            return q + n0 * o + r * (np.cos(t)[:, None] * x + np.sin(t)[:, None] * y)
        vs.append(loft([disc(.075, -.025), disc(.072, .040), disc(.060, .048), disc(.036, .040)], True, (False, True)))
        plain.append(turned_to(*loft([disc(.075, -.02, 6), disc(.068, .045, 6)], True, (False, True)), n0))
        vs.append(_boxy(np.array([q - x * .036, q + x * .036]) + n0 * .044, n0, .016, .012))
    v, f = cat(*vs)
    v, f, m = flat(v, f, 40)
    knob = kit.add(v, f, "Head", "second", "SmoothPlastic", ALL_OF, 0, n=m)
    v, f = cat(*plain)
    v, f, m = flat(v, f, 40)
    knob.light = (v, f, m, np.ones(len(v)))
    # From afar
    small, gate = husk.hem(edge, 20, -1.3), husk.across(*port(0, 2, 5))
    v, f, n = husk.skin([small, gate], .36)
    n2, e = husk.edge(small)
    v2, f2, m = lipped(small, n2, e, [(0, 0), (.025, -.002), (.016, -.05)])
    p.light = (np.r_[v, v2], np.r_[f, f2 + len(v)], np.r_[n, m], np.r_[np.ones(len(v)), np.repeat([1, .9, .7], 20)])
    return kit


def Aero(faces=(None,)):
    """An open-face shell drawn out behind, with a short visor that wraps round to the temples."""
    kit = Kit()
    S = skull_block()

    def body(q):
        d = S(q) - .154 + .28 * np.clip(5.62 - q[:, 1], 0, .6) ** 1.5  # the lobe of an ear needs room
        tail = (np.linalg.norm((q - [0, 5.735, .02]) / [.42, .37, .60], axis=1) - 1) * .4
        return smin(d, tail, .14)
    husk = Husk(Block(body, (-.8, 4.9, -1.15), (.8, 6.6, .95), .022), (0, 5.72, -.15))
    edge = PchipInterpolator([-1.2, -.76, -.62, -.50, -.40, -.30, -.18, -.02, .14, .3, .7], [5.955, 5.95, 5.915, 5.80, 5.62, 5.46, 5.375, 5.345, 5.365, 5.42, 5.47])
    hem = husk.hem(edge, 40)
    holes = []
    for phi, th, ln, wd in ((12, 30, .09, .021), (24, 34, .075, .019), (150, 27, .08, .022)):
        for s in (-1, 1):
            m = husk.cast(AT, way(s * phi * D, th * D)[None])[0]
            n = husk.normal(m[None])[0]
            up = unit(np.array([0, 1, 0]) - n * n[1])
            up = unit(up + np.cross(n, up) * (-s * .25 if phi < 90 else s * .5))
            holes.append(pill(husk, m, up, np.cross(n, up), ln, wd))
    v, f, n = husk.skin([hem, *holes], .19, True)
    p = kit.add(v, f, "Head", "main", "SmoothPlastic", ALL_OF, 0, n=n)
    slots(kit, husk, holes)
    n, e = husk.edge(hem)
    v, f, m = lipped(hem, n, e, [(0, 0), (.010, .008), (.025, .0), (.018, -.034)])
    kit.add(v, f, "Head", "main", "SmoothPlastic", ALL_OF, 0, n=m, tone=np.repeat([1, 1, .9, .7], len(hem)))
    # Foam from the shell to the head, whatever is between them there
    deep = np.maximum(S(hem) - .012, .05)[:, None]
    low = 1 - .7 * np.clip(hem[:, 2:] / .3, 0, 1)  # under the tail it stays within the lip
    rings = [hem + e * .014 - n * .028, hem + e * .032 * low - n * .055, clear(hem + e * .026 * low - n * (deep * .5 + .03), .022), clear(hem - e * .02 - n * deep, .008, .016), clear(hem - e * np.where(hem[:, 1:2] < 5.6, .12, .20) - n * (deep + .02), .004, .010)]  # the last lies deep, so that no shell shows past it on a slim head
    rings[1:] = [backed_off(q, n, np.where(hem[:, 1] < 5.6, .010, .003), .066) for q in rings[1:]]
    for i in (4, 3, 2, 1):  # where an ear pushes it back it stays inside the shell, and does not fold over itself
        out = ((rings[i] - hem) * n).sum(1)
        rings[i] -= n * np.maximum(0, out + .028 + .003 * i)[:, None]
    for i in (3, 2, 1):
        rings[i] += n * np.maximum(0, ((rings[i + 1] - rings[i]) * n).sum(1) + .003)[:, None]
    v, f = loft(rings, True)
    v, f = turned_to(v, f, -UP)
    kit.add(v, f, "Head", "second", "Fabric", ALL_OF, 60, tone=np.repeat([.7, 1, .95, .7, .5], len(hem)))
    straps(kit, root(husk, hem, -.40), root(husk, hem, .02), faces)
    # Visor, under a carrier along the brow that is held by a snap at each temple
    a = np.linspace(-1, 1, 19) * .80
    b = np.abs(a)
    line = 5.995 - .10 * (b / .8) ** 2.2
    low = 5.50 + .26 * np.clip((b - .42) / .38, 0, 1) ** 2
    sheet = np.stack([husk.across(a, line * (1 - t) + low * t) for t in (0, .33, .67, 1)])
    m = husk.normal(sheet)
    v, f = loft(list(sheet + m * .024), False)
    f = facing(v, f, m.reshape(-1, 3))
    kit.add(v, f, "Head", "third", "Glass", ALL_OF, 50, n=m.reshape(-1, 3), fixed="20262B", alpha=.35)
    kit.add(*behind(sheet[[0, 2, 3]][:, ::2], .012), "Head", "third", "Glass", ALL_OF, 0, fixed="20262B", alpha=.35)
    q, m = sheet[-1], m[-1]
    down = unit(np.cross(np.gradient(q, axis=0), m))
    v, f, n = swept(q, m, down * np.sign(-down[:, 1:2].sum()), [(-.012, .026), (.004, .023), (-.003, .009), (-.012, .0235)])
    kit.add(v, f, "Head", "third", "SmoothPlastic", ALL_OF, 0, n=n, fixed="20262B")
    c_ = np.linspace(-1, 1, 17) * .84
    q = husk.across(c_, 6.0 - .105 * (np.abs(c_) / .8) ** 2.2)
    m = husk.normal(q)
    v, f = band(q + m * .014, m, np.r_[.03, np.full(15, .046), .03], .034, [(-1, -1), (-.9, .6), (-.45, 1), (.45, 1), (.9, .6), (1, -1)], (True, True))
    kit.add(v, f, "Head", "third", "SmoothPlastic", ALL_OF, 40, fixed="1D1F22")
    q, m = q[[1, -2]], m[[1, -2]]
    kit.add(*blobs(q + m * .029, m, .026, .012, 8), "Head", "third", "Metal", ALL_OF, 0, fixed="6E7277")
    small = husk.hem(edge, 22)
    v, f, n = husk.skin([small], .36)
    n2, e = husk.edge(small)
    v2, f2, m = lipped(small, n2, e, [(0, 0), (.025, -.002), (.018, -.036)])
    p.light = (np.r_[v, v2], np.r_[f, f2 + len(v)], np.r_[n, m], np.r_[np.ones(len(v)), np.repeat([1, .9, .7], 22)])
    return kit


ALL = {k: globals()[k] for k in ("Beanie", "Cap", "CapBack", "Bucket", "SkateLid", "FullFace", "Aero")}


def whole(name):
    """A hat for the pack. A helmet has a strap for every head in it, and the game shows the one that fits."""
    if name not in ("SkateLid", "FullFace", "Aero"):
        return ALL[name]()
    import heads
    return ALL[name](tuple(heads.FACES))


if __name__ == "__main__":
    import time
    os.environ["ART_FROM"] = "hats.py"
    for name in sys.argv[1:] or list(ALL):
        t = time.time()
        st.clear()
        kit = fin(ALL[name]())
        print(name, tris(kit), tris(kit, 1), [(p.role, p.mat, len(p.levels[0][1])) for p in kit])
        if "KEEP" in os.environ:
            mk.pack(name, fin(whole(name)), OUT)
        print("made", round(time.time() - t, 1))
        show_head(name, kit)
        print("shown", round(time.time() - t, 1))
