"""Skate and downhill shoes. Drawn for the left foot at rest (Body space), then mirrored."""
import sys
from kit import *

MID = -0.306  # the middle of the left foot
# Sole outline seen from above: x (inside of the foot is towards 0), z (toes are -z)
PLAN = [(-0.318, 0.272), (-0.405, 0.245), (-0.462, 0.15), (-0.474, 0.0), (-0.489, -0.16), (-0.522, -0.36), (-0.522, -0.5), (-0.48, -0.645), (-0.396, -0.748), (-0.28, -0.786), (-0.168, -0.742), (-0.106, -0.63), (-0.093, -0.47), (-0.115, -0.32), (-0.16, -0.17), (-0.172, -0.02), (-0.172, 0.13), (-0.228, 0.24)]


class Last:
    """The form a shoe is built on. Everything else is measured off its surface."""

    def __init__(self, toe=0.0, wide=0.0, tall=0.0, heel=0.0, shaft=0.0):
        plan = Flat(PLAN)
        zs = np.linspace(-0.782, 0.269, 160)
        xs = np.linspace(-0.62, 0, 621)
        lo, hi = [], []
        for z in zs:
            on = xs[plan(xs, np.full(len(xs), z)) < 0]
            lo.append(on.min() if len(on) else np.nan)
            hi.append(on.max() if len(on) else np.nan)
        ok = ~np.isnan(lo)
        lo, hi, zs = np.array(lo)[ok] - wide + 0.007, np.array(hi)[ok] + wide - 0.007, zs[ok] * 0.985 - 0.002
        self.plan = plan
        # Ridge height along the foot: toe box, ball, instep, then the shaft round the ankle
        z = [-0.79, -0.74, -0.66, -0.55, -0.45, -0.35, -0.25, -0.17, -0.12, -0.08, 0.3]
        y = [0.185, 0.222, 0.242, 0.256, 0.288, 0.348, 0.42, 0.5, 0.62, 1.2, 1.2]
        up = [toe * 0.8, toe, toe, toe * 0.6, tall * .5, tall, tall, tall, 0, 0, 0]
        ridge = PchipInterpolator(z, np.add(y, up))
        warp = PchipInterpolator([0, 0.08, 0.2, 0.3, 0.42, 0.52, 0.7, 1.2], [0.008, 0.002, 0, 0.014, 0.034 - heel, 0.03 - heel, 0.02, 0.02])
        slim = PchipInterpolator([0, 0.1, 0.25, 0.42, 0.55, 0.8, 1.2], [0.0, 0.0, 0.006, 0.014 - shaft, 0.016 - shaft, -0.01, -0.03])

        def raw(q):
            x, y_, z_ = q.T
            back = np.clip((z_ + 0.05) / 0.3, 0, 1) ** 1.5
            z_ = z_ + warp(np.clip(y_, 0, 1.2)) * back
            zc = np.clip(z_, zs[0], zs[-1])
            a, b = np.interp(zc, zs, lo), np.interp(zc, zs, hi)
            r = np.clip(y_ - 0.02, 0, None) / (ridge(np.clip(z_, -0.79, 0.3)) - 0.02)
            fore = np.clip((-z_ - 0.1) / 0.4, 0, 1)
            mid, half = (a + b) / 2 + 0.035 * fore * np.clip(r, 0, 1), np.maximum((b - a) / 2, 0.004) - slim(np.clip(y_, 0, 1.2))
            half = np.maximum(half, 0.003)
            k = 2.25 + 0.35 * fore
            f = (np.abs((x - mid) / half) ** k + r ** (2.1 + 1.5 * fore)) ** (1 / k) - 1
            over = np.maximum(zs[0] - z_, z_ - zs[-1])
            return np.maximum(f * np.minimum(half, 0.1), over)

        self.d = Block(raw, (-0.64, -0.02, -0.88), (0.02, 1.02, 0.4), 0.0125)
        self.mid = lambda z_: np.interp(z_, zs, (lo + hi) / 2) + 0.03 * np.clip((-z_ - 0.1) / 0.4, 0, 1)

    def on(self, pts, off=0.0):
        return settle(self.d, pts, off)


def outline(plan, grow, n, lugs=False):
    """The sole outline grown by `grow`, as n points, starting at the heel."""
    p = curve(PLAN, 240, True)
    t = np.roll(p, -1, 0) - np.roll(p, 1, 0)
    nrm = np.c_[-t[:, 1], t[:, 0]]
    nrm /= np.linalg.norm(nrm, axis=1, keepdims=True)
    nrm *= np.sign(((p + nrm * 0.01 - p.mean(0)) ** 2).sum(1).mean() - ((p - p.mean(0)) ** 2).sum(1).mean())
    # Closer points where the outline turns
    turn = np.linalg.norm(np.roll(t, -1, 0) / np.linalg.norm(np.roll(t, -1, 0), axis=1, keepdims=True) - t / np.linalg.norm(t, axis=1, keepdims=True), axis=1)
    k = np.cumsum(np.linalg.norm(t, axis=1) * 0.5 + turn * 0.25)
    want = np.arange(n) * 1.0
    if lugs:  # four points to a tread block: down, along, up, gap
        want = want // 4 * 4 + np.array([0, 0.5, 2.3, 2.8])[np.arange(n) % 4]
    i = np.interp(want / n * k[-1], np.r_[0, k], np.arange(241)) % 240
    i = i.astype(int)
    return p[i] + nrm[i] * np.broadcast_to(np.asarray(grow, float), (n,) if np.ndim(grow) else ())[..., None] if np.ndim(grow) else p[i] + nrm[i] * grow


def spring(z, much=0.05):
    """How far the toe lifts off the ground."""
    return much * np.clip((-z - 0.47) / 0.32, 0, 1) ** 1.8


def sole(rows, n=30, lift=0.05, lug=0.0, cap=True):
    """rows: (y, grow, tone) from the ground up; the first row is capped. lug: height of the tread blocks."""
    rings, tone = [], []
    for k, (y, grow, tn) in enumerate(rows):
        o = outline(None, grow, n, lug > 0)
        up = y(o[:, 1]) if callable(y) else np.full(n, float(y))
        if lug and k < 2:
            up = up + lug * np.array([1, 0, 0, 1])[np.arange(n) % 4]
        rings.append(np.c_[o[:, 0], up + spring(o[:, 1], lift) * np.clip(1 - up * 1.5, 0, 1), o[:, 1]])
        tone.append(np.full(n, tn))
    v, f = loft(rings, True, (cap, False))
    return v, f, np.r_[np.concatenate(tone), [rows[0][2]]] if cap else np.concatenate(tone)


def stripe(kit, y, grow, width, role="third", n=30, **kw):
    """A thin line of another colour round the sidewall."""
    o = outline(None, grow, n)
    line = np.c_[o[:, 0], y + spring(o[:, 1]) * 0.85, o[:, 1]]
    line = np.r_[line, line[:1]]
    out = np.cross(np.gradient(line, axis=0), [0, 1, 0])
    out *= np.sign(np.einsum("ij,ij->i", out, line - [MID, 0.1, -0.25]).sum())
    kit.pair(*ribbon(line, out, width), "Foot", role, "Rubber", n * 4, 0, **kw)


def panel(last, region, low=0.0, high=0.016, step=0.011, round_=0.008, box=None, floor=0.1):
    """A piece of leather laid on the last: `region` says where, low/high how far off it."""
    def field(q):
        return smax(np.abs(last.d(q) - (low + high) / 2) - (high - low) / 2, region(q), round_)
    lo, hi = box or ((-0.6, 0.03, -0.86), (-0.01, 1.0, 0.33))
    m = surf(field, lo, hi, step)
    m = trim(m, low + (high - low) * 0.3 - last.d(m[0]))
    return trim(m, (floor(m[0][:, 2]) if callable(floor) else floor) - m[0][:, 1])


def seat(wall, lift=0.05):
    """Where the upper meets the top edge of its sole."""
    return lambda z: wall(z) + spring(z, lift) * np.clip(1 - 1.5 * wall(z), 0, 1) - 0.01


def side(shape):
    """A pattern piece drawn from the side (z, y); lies on both sides of the shoe."""
    return lambda q: shape(q[:, 2], q[:, 1])


def thread(last, pts, off, width=0.008, n=18, close=False):
    """A stitch line through 3D points, on the surface."""
    p, nrm = last.on(curve(pts, n, close), off)
    return ribbon(p, nrm, width)


def both_edges(last, line, off, width=0.008, n=16):
    """Side-view line (z, y) stitched on the outside and on the inside of the shoe."""
    out = []
    for x in (-0.62, 0.02):
        c2 = curve(line, n)
        p = np.c_[np.full(len(c2), x), c2[:, 1], c2[:, 0]]
        # March in from the side until the surface is met
        for _ in range(60):
            d = last.d(p) - off
            p[:, 0] += np.where(x < MID, 1, -1) * np.clip(d, -0.03, 0.03) * 0.9
        nrm = grad(last.d, p)
        nrm /= np.linalg.norm(nrm, axis=1, keepdims=True)
        out.append(ribbon(p, nrm, width))
    return cat(*out)


def tongue(path, widths, thick, last, seg=5, bow=0.045):
    """A padded strip up the instep with a rounded end. path: (z, y) of its top face."""
    c2 = curve(path, len(widths))
    line = np.c_[last.mid(c2[:, 0]), c2[:, 1], c2[:, 0]]
    line[:, 0] = np.where(c2[:, 1] > 0.45, -0.312, line[:, 0])
    t, s, u = frame(line, (0, 1, -0.6))
    thick = np.broadcast_to(np.asarray(thick, float), (len(line),))
    line, s, u = np.r_[line, [line[-1] + t[-1] * thick[-1] * 0.55 - u[-1] * 0.004]], np.r_[s, s[-1:]], np.r_[u, u[-1:]]
    widths, thick = np.r_[widths, widths[-1] * 0.82], np.r_[thick, thick[-1] * 0.45]
    a = np.linspace(-1, 1, seg)
    rings, ns = [], []
    for k in range(len(line)):
        w, th = widths[k] / 2, thick[k]
        fall = -bow * np.abs(a) ** 2.2
        mid = line[k] - u[k] * th * 0.5
        top = mid + s[k] * (a * w)[:, None] + u[k] * (fall + th * 0.5 * (1 - 0.6 * np.abs(a) ** 4))[:, None]
        low = mid + s[k] * (a[::-1] * w * 0.96)[:, None] + u[k] * (fall[::-1] - th * 0.5)[:, None]
        rings.append(np.r_[top, low])
    return loft(rings, True, (False, True))


def eyelets(last, zs, gap, off):
    """Hole positions: list of (left, right) points on the surface with normals."""
    out = []
    for z, g_ in zip(zs, gap):
        m = last.mid(z)
        p = np.array([[m - g_, 0.9, z], [m + g_, 0.9, z]])
        for _ in range(80):
            p[:, 1] -= np.clip(last.d(p) - off, -0.02, 0.02) * 0.8
        n = grad(last.d, p)
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        out.append((p, n))
    return out


def laces(last, holes, width=0.034, high=0.022, bar=True, seg=6, bow=True, puff=0.0):
    """Criss-cross laces between eyelets, lying over the tongue, tied in a flat bow."""
    parts = []
    def span(a, na, b, nb, lift):
        t = np.linspace(0, 1, seg)[:, None]
        p = a * (1 - t) + b * t
        n = na * (1 - t) + nb * t
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        up = np.array([0, 0.8, -0.6])
        p = p + (up * 0.6 + n * 0.4) * (np.sin(np.pi * t) * lift)
        return ribbon(p, n * 0.7 + up * 0.3, width, 0.004, 0.006)
    if bar:
        p, n = holes[0]
        parts.append(span(p[0], n[0], p[1], n[1], high + puff))
    for k in range(len(holes) - 1):
        (p, n), (q, m) = holes[k], holes[k + 1]
        parts.append(span(p[0], n[0], q[1], m[1], high + puff + 0.004))
        parts.append(span(p[1], n[1], q[0], m[0], high + puff + 0.015))
    if bow:
        p, n = holes[-1]
        mid = p.mean(0) + np.array([0, 0.5, -0.86]) * (high + puff + 0.028) + np.array([0, 0.012, -0.004])
        parts.append(span(p[0], n[0], p[1], n[1], high + puff + 0.012))
        for s in (-1, 1):
            loop = curve([mid, mid + [s * 0.07, 0.012, -0.045], mid + [s * 0.125, -0.055, -0.052], mid + [s * 0.12, -0.105, -0.05], mid + [s * 0.085, -0.075, -0.066], mid + [s * 0.01, -0.012, -0.03]], 11)
            t, sd, u = frame(loop, (0, 0.6, -0.8))
            parts.append(ribbon(loop, (0, 0.6, -0.8), width * 0.72, 0, 0.004))
            tail = curve([mid + [0, -0.005, -0.012], mid + [s * 0.045, -0.055, -0.05], mid + [s * 0.05, -0.125, -0.075]], 6)
            parts.append(ribbon(tail, (0, 0.55, -0.83), width * 0.72, 0.002, 0.004))
        a = np.arange(6) / 6 * 2 * np.pi
        ring_ = lambda k, r: mid + np.c_[np.cos(a) * r, np.sin(a) * r * 0.7 + k * 0.55, -np.full(6, k) + np.sin(a) * r * 0.5]
        parts.append(loft([ring_(-0.012, 0.022), ring_(0.012, 0.026), ring_(0.024, 0.014)], True, (False, True)))
    return cat(*parts)


def sock(top, ribs=22, low=0.3):
    """Ribbed knit from inside the shoe up the shin, slightly slouched."""
    q = h.to_rest(g.form().p, "LeftLowerLeg")
    q = q[g.form().pw[:, h.BONES.index("LeftLowerLeg")] > 0.4]
    ys = [low, low + 0.12, 0.52, 0.6]
    if top > 0.8:
        ys = [low, 0.44, 0.52, 0.565, 0.61, 0.66, 0.74, 0.86, 1.0, top - 0.09, top - 0.075, top]
    else:
        ys = [low, 0.44, top - 0.05, top - 0.045, top]
    seg = 28
    a = np.arange(seg) / seg * 2 * np.pi
    rings, tone = [], []
    for i, y in enumerate(ys):
        k = q[abs(q[:, 1] - max(y, 0.4)) < 0.03]
        lo_, hi_ = k[:, [0, 2]].min(0), k[:, [0, 2]].max(0)
        c_, r = (lo_ + hi_) / 2, (hi_ - lo_) / 2 + 0.02
        slouch = {0.565: 0.014, 0.52: -0.002, 0.61: 0.0, 0.66: 0.012}.get(y, 0) if top > 0.8 else 0
        cuff = 0.008 if y >= top - 0.08 and top > 0.8 or y >= top - 0.046 else 0
        rib = 0.0035 * np.cos(a * seg / 2)
        tilt = 0.012 * np.cos(a + 0.6) if 0.5 < y < 0.7 else 0
        rr = r[None] + (slouch + cuff + rib)[:, None] if np.ndim(rib) else r
        rings.append(np.c_[c_[0] + np.cos(a) * rr[:, 0], np.full(seg, y) + tilt, c_[1] + np.sin(a) * rr[:, 1]])
        base = 0.9 if (slouch < 0 or y in (top - 0.09, top - 0.05)) else 1.0
        tone.append(base * (0.93 + 0.07 * np.cos(a * seg / 2)))
    r = rings[-1]
    c_ = r.mean(0)
    rings.append(c_ + (r - c_) * [0.9, 1, 0.9] - [0, 0.004, 0])
    tone.append(np.full(seg, 0.6))
    v, f = loft(rings, True)
    return v, f, np.concatenate(tone)


def socks(kit, collar):
    v, f, t = sock(1.22)
    kit.pair(v, f, "LowerLeg", "third", "Fabric", 620, 60, tone=t, when="short")
    v, f, t = sock(collar + 0.075)
    kit.pair(v, f, "LowerLeg", "third", "Fabric", 280, 40, tone=t, when="ankle")


def upper(last, collar, slot, thick=0.034, high=0.0, soft=0.02, step=0.011, extra=None):
    """The shell with its opening. collar(z): height of the top edge. slot(z): half the throat gap."""
    def field(q):
        x, y, z = q.T
        d = last.d(q) - high
        if extra is not None:
            d = d - extra(q)
        shell = np.maximum(d, -(d + thick))
        cut = y - collar(z)
        s = slot(z)
        cut = np.maximum(cut * 0.85, np.minimum(s - np.abs(x - last.mid(z)), y - 0.16) * (s > 0) - (s <= 0) * 1.0)
        return smax(shell, cut, soft)
    m = surf(field, (-0.6, 0.05, -0.86), (-0.01, 0.95, 0.34), step)
    s = lambda v: -thick * 0.7 - (last.d(v) - high - (extra(v) if extra is not None else 0))
    return trim(m, s(m[0])), trim(trim(m, -s(m[0])), 0.24 - trim(m, -s(m[0]))[0][:, 1])


shell_y = lambda m: m[0][:, 1]


def drop(mesh, region, margin=0.03):
    """Removes what a panel covers for good."""
    return trim(mesh, -margin - region(mesh[0]))


def show_shoes(name, kit, when="ankle", level=0, dyes=None):
    F = g.form()
    foot = [h.BONES.index(b) for b in ("LeftFoot", "RightFoot")]
    skin = lambda p, w: p[1] < 2.2 and w[foot].sum() < 0.6
    to = h.POSE_P["LeftFoot"] + [0.02, -0.33, -0.22]
    # One foot on the floor of the studio
    drop_ = h.POSE_P["LeftFoot"][1] - 0.38
    F2 = c.Form.__new__(c.Form)
    F2.v, F2.f, F2.w = F.v, F.f, F.w
    st_lights = st.lights

    def lights():
        o = st_lights()
        o.location = (0, drop_, 0)
        return o
    st.lights = lights
    shots = [((to[0] - 2.6, to[1] + 0.9, to[2] - 2.6), tuple(to), 110), ((to[0] - 3.7, to[1] + 0.35, to[2]), tuple(to), 110), ((to[0] + 0.25, to[1] + 3.3, to[2] - 1.6), tuple(to), 105),
             ((to[0] - 1.9, to[1] + 0.8, to[2] + 3.1), tuple(to), 110), ((to[0] + 0.4, to[1] + 0.5, to[2] - 3.7), tuple(to), 105), ((-1.6, 2.6, -6.4), (0, 0.55, -0.45), 95)]
    try:
        show(kit, f"{os.environ['S']}/art/gear_{name}.png", shots, F2, skin, dyes, only=when, level=level, samples=12)
    finally:
        st.lights = st_lights


def low_cut(back=0.43, dip=0.352, front=0.392, top=0.475):
    """Height of the collar along the shoe: heel, under the ankle bone, last eyelet."""
    return PchipInterpolator([-0.9, -0.16, -0.11, -0.03, 0.08, 0.17, 0.21, 0.3], [top, top, top, front, dip, (back + dip) / 2 + 0.002, back - 0.012, back])


def roll(collar, much, wide=0.035, down=0.045):
    """Foam in the collar."""
    return lambda q: much * np.exp(-((q[:, 1] - collar(q[:, 2]) + down) / wide) ** 2) * np.clip((q[:, 2] + 0.13) / 0.06, 0, 1)


THROAT = PchipInterpolator([-0.9, -0.44, -0.41, -0.37, -0.2, -0.08, 0.3], [-0.03, -0.03, 0.0, 0.04, 0.05, 0.058, 0.07])
SHUT = lambda z: np.full(np.shape(z), -0.05)


def beside(last, slot, less=0.004):
    return lambda q: slot(q[:, 2]) - np.abs(q[:, 0] - last.mid(q[:, 2])) + less


def over(*regions):
    return lambda q: np.max([r(q) for r in regions], 0)


def below(collar, gap):
    return lambda q: q[:, 1] - collar(q[:, 2]) + gap


def toe_line(at, bend):
    """In front of a curved seam across the toes."""
    return lambda last: (lambda q: q[:, 2] - at + bend * (q[:, 0] - last.mid(q[:, 2])) ** 2)


def across(last, at, bend, off, wide=0.16, n=9):
    """A stitch row that follows toe_line."""
    x = np.linspace(-wide, wide, n)
    return thread(last, np.c_[last.mid(at) + x, 0.4 - 0.6 * np.abs(x), at - bend * x ** 2], off, n=n + 3)


def Vulc():
    kit, L = Kit(), Last()
    # A flat slab of rubber wrapped in one strip, higher at the toe
    wall = lambda z: 0.118 + 0.016 * np.clip((-z - 0.55) / 0.2, 0, 1)
    v, f, t = sole([(0.0, -0.01, 0.8), (0.01, 0.01, 0.92), (0.03, 0.014, 1), (lambda z: wall(z) - 0.006, 0.012, 1), (lambda z: wall(z) + 0.002, -0.025, 0.75)])
    kit.pair(v, f, "Foot", "second", "Rubber", 640, 110, tone=t)
    stripe(kit, 0.088, 0.0155, 0.013)
    collar = low_cut()
    shell, lining = upper(L, collar, THROAT, extra=roll(collar, 0.014))
    cap = toe_line(-0.515, -0.9)(L)
    cap = (lambda q: q[:, 2] + 0.515 + 0.9 * (q[:, 0] - L.mid(q[:, 2])) ** 2)
    low_edge = seat(wall, 0.05)
    m = panel(L, cap, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 230, 50, n=m[2], tone=np.full(len(m[0]), 0.96))
    stay = over(side(Flat([(-0.6, 0.262), (-0.36, 0.262), (-0.25, 0.32), (-0.15, 0.395), (-0.075, 0.42), (-0.02, 0.56), (-0.2, 0.75), (-0.6, 0.6)])),
                beside(L, THROAT), below(collar, 0.012), lambda q: -0.455 - q[:, 2] + 2.2 * (q[:, 0] - L.mid(q[:, 2])) ** 2)
    m = panel(L, stay, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 230, 0, n=m[2])
    heel = side(Flat([(0.40, 0.0), (0.12, 0.0), (0.135, 0.13), (0.178, 0.22), (0.19, 0.34), (0.19, 0.6), (0.4, 0.6)]))
    m = panel(L, over(heel, below(collar, 0.006)), 0.0, 0.018, floor=low_edge)
    kit.pair(*m[:2], "Foot", "second", "Leather", 130, 40, n=m[2])
    shell = drop(drop(drop(shell, cap), heel), lambda q: q[:, 1] - 0.07)
    kit.pair(*shell[:2], "Foot", "main", "Leather", 460, 130, n=shell[2])
    kit.pair(*lining[:2], "Foot", "third", "Fabric", 140, 0, n=lining[2], tone=np.full(len(lining[0]), 0.62))
    v, f = tongue([(-0.43, 0.262), (-0.33, 0.342), (-0.22, 0.43), (-0.168, 0.505), (-0.17, 0.565), (-0.192, 0.605)], [0.13, 0.15, 0.17, 0.19, 0.2, 0.185], 0.03, L)
    kit.pair(v, f, "Foot", "main", "Fabric", 230, 50, tone=np.full(len(v), 0.92))
    holes = eyelets(L, [-0.375, -0.315, -0.255, -0.195, -0.138], [0.068, 0.076, 0.08, 0.083, 0.086], 0.017)
    punched(kit, holes)
    kit.pair(*laces(L, holes), "Foot", "second", "Fabric", 460, 60)
    kit.pair(*cat(across(L, -0.527, 0.9, 0.0175), across(L, -0.545, 0.9, 0.0175)), "Foot", "second", "Fabric", 100, 0)
    kit.pair(*both_edges(L, [(-0.41, 0.275), (-0.34, 0.287), (-0.24, 0.343), (-0.14, 0.415), (-0.085, 0.436)], 0.0185, n=10), "Foot", "second", "Fabric", 80, 0)
    socks(kit, 0.43)
    return kit


def punched(kit, holes, r=0.013, **kw):
    p, n = np.concatenate([p for p, _ in holes]), np.concatenate([n for _, n in holes])
    kit.pair(*blobs(p, n, r, 0.004, 5), "Foot", "third", "Metal", 200, 0, **{"fixed": "2B2B2E", **kw})


def Cup():
    kit, L = Kit(), Last(toe=0.012, wide=0.008, tall=0.01)
    wall = lambda z: 0.15 + 0.03 * np.clip((z + 0.25) / 0.35, 0, 1) + 0.012 * np.clip((-z - 0.6) / 0.15, 0, 1)
    half = lambda z: wall(z) * 0.5
    v, f, t = sole([(0.0, 0.0, 0.8), (0.014, 0.022, 0.95), (lambda z: half(z) - 0.008, 0.026, 1), (half, 0.017, 0.55), (lambda z: half(z) + 0.008, 0.025, 1), (lambda z: wall(z) - 0.008, 0.02, 1), (lambda z: wall(z), -0.02, 0.75)], n=30)
    kit.pair(v, f, "Foot", "second", "Rubber", 999, 120, tone=t)
    collar = low_cut(0.475, 0.385, 0.42, 0.5)
    shell, lining = upper(L, collar, THROAT, thick=0.045, extra=roll(collar, 0.026, 0.042, 0.05), soft=0.028)
    mid = lambda q: q[:, 0] - L.mid(q[:, 2])
    # Mudguard: round the toe and back along the side
    guard = lambda q: smin(q[:, 2] + 0.53 + 0.75 * mid(q) ** 2, np.maximum(q[:, 1] - 0.212 + 0.12 * np.clip((q[:, 2] + 0.5), 0, 1), q[:, 2] + 0.2), 0.03)
    low_edge = seat(wall, 0.05)
    m = panel(L, guard, 0, 0.018, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 330, 60, n=m[2])
    stay = over(side(Flat([(-0.6, 0.25), (-0.38, 0.262), (-0.26, 0.312), (-0.14, 0.336), (-0.06, 0.375), (-0.035, 0.45), (-0.02, 0.6), (-0.2, 0.8), (-0.6, 0.65)])),
                beside(L, THROAT), below(collar, 0.012), lambda q: -0.45 - q[:, 2] + 2.0 * mid(q) ** 2)
    m = panel(L, stay, 0, 0.022, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 270, 0, n=m[2])
    heel = side(Flat([(0.40, 0.0), (0.02, 0.0), (0.03, 0.17), (0.09, 0.275), (0.15, 0.33), (0.165, 0.37), (0.4, 0.38)]))
    m = panel(L, heel, 0, 0.022, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 200, 50, n=m[2])
    tab = side(Flat([(0.40, 0.36), (0.185, 0.36), (0.195, 0.44), (0.205, 0.6), (0.4, 0.6)]))
    m = panel(L, over(tab, below(collar, 0.006)), 0.012, 0.034, floor=low_edge)
    kit.pair(*m[:2], "Foot", "third", "Leather", 120, 0, n=m[2])
    shell = drop(drop(drop(shell, guard), heel), lambda q: q[:, 1] - 0.095)
    kit.pair(*shell[:2], "Foot", "second", "Leather", 420, 130, n=shell[2])
    kit.pair(*lining[:2], "Foot", "main", "Fabric", 140, 0, n=lining[2], tone=np.full(len(lining[0]), 0.62))
    v, f = tongue([(-0.43, 0.27), (-0.33, 0.358), (-0.23, 0.446), (-0.18, 0.52), (-0.188, 0.6), (-0.215, 0.65)], [0.13, 0.16, 0.19, 0.215, 0.225, 0.2], [0.03, 0.04, 0.05, 0.06, 0.065, 0.055], L)
    kit.pair(v, f, "Foot", "second", "Fabric", 240, 50, tone=np.full(len(v), 0.95))
    holes = eyelets(L, [-0.375, -0.315, -0.255, -0.195, -0.142], [0.07, 0.078, 0.083, 0.087, 0.09], 0.023)
    punched(kit, holes)
    kit.pair(*laces(L, holes, 0.042, 0.03, puff=0.006), "Foot", "third", "Fabric", 460, 60)
    kit.pair(*cat(across(L, -0.545, 0.75, 0.0215)), "Foot", "second", "Fabric", 60, 0)
    kit.pair(*both_edges(L, [(0.045, 0.19), (0.1, 0.262), (0.155, 0.318), (0.2, 0.355)], 0.0235, n=8), "Foot", "second", "Fabric", 60, 0)
    socks(kit, 0.475)
    return kit


def Slip():
    kit, L = Kit(), Last(tall=-0.012)
    wall = lambda z: 0.118 + 0.014 * np.clip((-z - 0.55) / 0.2, 0, 1)
    v, f, t = sole([(0.0, -0.01, 0.8), (0.01, 0.01, 0.92), (0.03, 0.014, 1), (lambda z: wall(z) - 0.006, 0.012, 1), (lambda z: wall(z) + 0.002, -0.025, 0.75)])
    kit.pair(v, f, "Foot", "second", "Rubber", 640, 110, tone=t)
    stripe(kit, 0.088, 0.0155, 0.013)
    collar = low_cut(0.415, 0.342, 0.39, 0.465)
    shell, lining = upper(L, collar, SHUT, extra=roll(collar, 0.016, 0.03, 0.036))
    # Elastic wedges between vamp and quarter, ribbed
    wedge = side(Flat([(-0.145, 0.24), (-0.128, 0.245), (-0.06, 0.4), (-0.05, 0.5), (-0.2, 0.55), (-0.175, 0.42)]))
    low_edge = seat(wall, 0.05)
    m = panel(L, over(wedge, below(collar, 0.02)), -0.004, 0.007, floor=low_edge)
    rib = 0.75 + 0.2 * np.cos((m[0][:, 1] + m[0][:, 2] * 0.35) * 2 * np.pi / 0.028)
    kit.pair(*m[:2], "Foot", "third", "Fabric", 230, 40, n=m[2], tone=rib)
    vamp = lambda q: np.maximum(side(Flat([(-0.9, 0.0), (-0.2, 0.0), (-0.165, 0.2), (-0.14, 0.27), (-0.172, 0.42), (-0.195, 0.6), (-0.9, 0.6)], False))(q), below(collar, 0.004)(q))
    m = panel(L, vamp, 0, 0.014, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Fabric", 420, 90, n=m[2])
    heel = side(Flat([(0.40, 0.0), (0.15, 0.0), (0.165, 0.13), (0.195, 0.22), (0.203, 0.34), (0.205, 0.6), (0.4, 0.6)]))
    m = panel(L, over(heel, below(collar, 0.006)), 0.0, 0.017, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 110, 40, n=m[2], tone=np.full(len(m[0]), 0.9))
    shell = drop(drop(drop(shell, vamp), heel), lambda q: q[:, 1] - 0.07)
    kit.pair(*shell[:2], "Foot", "main", "Fabric", 340, 90, n=shell[2])
    kit.pair(*lining[:2], "Foot", "third", "Fabric", 150, 0, n=lining[2], tone=np.full(len(lining[0]), 0.62))
    # Collar binding
    edge = [(-0.1, 0.44), (-0.05, 0.4), (0.02, 0.365), (0.09, 0.348), (0.16, 0.375), (0.2, 0.4)]
    kit.pair(*both_edges(L, [(z, collar(z) - 0.028) for z, _ in edge], 0.016, 0.009, 10), "Foot", "second", "Fabric", 80, 0)
    kit.pair(*cat(across(L, -0.215, -1.4, 0.0195, 0.11), across(L, -0.237, -1.4, 0.0195, 0.11)), "Foot", "second", "Fabric", 100, 0)
    socks(kit, 0.42)
    return kit


def Mid():
    kit, L = Kit(), Last(toe=0.012, wide=0.004, tall=0.008, shaft=0.012)
    v, f, t = sole([(0.0, 0.012, 0.75), (0.014, 0.03, 0.9), (0.064, 0.034, 1), (0.08, 0.018, 0.8)], n=48, lug=0.034, lift=0.06)
    fv, ff, fn = flat(v, f, 40)
    near = cKDTree(v).query(fv)[1]
    kit.pair(fv, ff, "Foot", "third", "Rubber", 740, 90, tone=t[near], n=fn, fixed="27282A")
    wall = lambda z: 0.142 + 0.024 * np.clip((z + 0.2) / 0.35, 0, 1)
    v, f, t = sole([(0.066, 0.012, 0.6), (0.078, 0.024, 0.95), (lambda z: wall(z) - 0.012, 0.018, 1), (wall, -0.02, 0.75)], cap=False, lift=0.06)
    kit.pair(v, f, "Foot", "second", "Rubber", 360, 60, tone=t)
    collar = PchipInterpolator([-0.9, -0.16, -0.08, 0.0, 0.08, 0.16, 0.21, 0.3], [0.62, 0.62, 0.63, 0.6, 0.585, 0.63, 0.655, 0.665])
    slot = PchipInterpolator([-0.9, -0.44, -0.41, -0.37, -0.2, -0.08, 0.3], [-0.03, -0.03, 0.0, 0.04, 0.052, 0.06, 0.06])
    pad = lambda q: roll(collar, 0.022, 0.03, 0.036)(q) + 0.018 * np.exp(-((q[:, 1] - collar(q[:, 2]) + 0.115) / 0.03) ** 2) * np.clip((q[:, 2] + 0.1) / 0.06, 0, 1)
    shell, lining = upper(L, collar, slot, thick=0.045, extra=pad, soft=0.024)
    mid = lambda q: q[:, 0] - L.mid(q[:, 2])
    # Rubber rand over the toes
    rand = lambda q: np.maximum(q[:, 1] - 0.218 + 0.3 * np.clip(q[:, 2] + 0.66, 0, 1), q[:, 2] + 0.4)
    low_edge = seat(wall, 0.06)
    m = panel(L, rand, 0, 0.018, floor=low_edge)
    kit.pair(*m[:2], "Foot", "third", "Rubber", 200, 50, n=m[2], fixed="27282A")
    stay = over(side(Flat([(-0.6, 0.255), (-0.38, 0.262), (-0.27, 0.32), (-0.16, 0.4), (-0.09, 0.44), (-0.055, 0.52), (-0.05, 0.7), (-0.2, 0.9), (-0.6, 0.7)])),
                beside(L, slot), below(collar, 0.014), lambda q: -0.45 - q[:, 2] + 2.0 * mid(q) ** 2)
    m = panel(L, stay, 0, 0.022, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 280, 0, n=m[2])
    heel = side(Flat([(0.40, 0.0), (-0.02, 0.0), (0.0, 0.18), (0.08, 0.27), (0.14, 0.36), (0.165, 0.45), (0.4, 0.46)]))
    m = panel(L, heel, 0, 0.022, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Leather", 200, 50, n=m[2])
    shell = drop(drop(drop(shell, rand), heel), lambda q: q[:, 1] - 0.09)
    # Suede below, padded cloth round the ankle
    line = lambda q: q[:, 1] - np.interp(q[:, 2], [-0.3, -0.1, 0.0, 0.1, 0.2], [0.6, 0.5, 0.43, 0.415, 0.45])
    low, up = trim(shell, line(shell[0])), trim(shell, -line(shell[0]) - 0.006)
    kit.pair(*low[:2], "Foot", "main", "Leather", 380, 120, n=low[2], tone=np.full(len(low[0]), 0.93))
    kit.pair(*up[:2], "Foot", "second", "Fabric", 300, 50, n=up[2])
    kit.pair(*lining[:2], "Foot", "second", "Fabric", 130, 0, n=lining[2], tone=np.full(len(lining[0]), 0.6))
    v, f = tongue([(-0.43, 0.27), (-0.33, 0.355), (-0.23, 0.446), (-0.178, 0.53), (-0.185, 0.64), (-0.205, 0.72), (-0.23, 0.76)], [0.13, 0.16, 0.185, 0.2, 0.205, 0.205, 0.18], [0.03, 0.035, 0.04, 0.045, 0.05, 0.05, 0.04], L)
    kit.pair(v, f, "Foot", "second", "Fabric", 260, 50, tone=np.full(len(v), 0.95))
    holes = eyelets(L, [-0.375, -0.315, -0.255, -0.2, -0.15], [0.07, 0.078, 0.083, 0.086, 0.09], 0.023)
    punched(kit, holes, 0.015, fixed="8C8F94")
    kit.pair(*laces(L, holes, 0.03, 0.026, puff=0.004), "Foot", "third", "Fabric", 460, 60)
    # Webbing loop to pull the heel on
    q = np.array([[MID - 0.012, y, 0.32] for y in (0.55, 0.64, 0.7)])
    for _ in range(80):
        q[:, 2] -= np.clip(L.d(q) - 0.02, -0.02, 0.02) * 0.8
    top = q[2] + [0, 0.045, -0.01]
    p = curve([q[0], q[1], q[2] + [0, 0, 0.022], top, q[2] + [0, 0.0, -0.028], q[1] + [0, 0.0, -0.03]], 9)
    kit.pair(*band(p, np.cross(np.gradient(p, axis=0), [1, 0, 0]), 0.045, 0.01, [(-1, 1), (1, 1), (1, -1), (-1, -1)]), "Foot", "third", "Fabric", 140, 0)
    kit.pair(*cat(both_edges(L, [(0.015, 0.2), (0.085, 0.262), (0.14, 0.34), (0.172, 0.43)], 0.0235, n=8),
                  both_edges(L, [(-0.4, 0.278), (-0.27, 0.338), (-0.16, 0.418), (-0.1, 0.455), (-0.072, 0.52), (-0.068, 0.59)], 0.0235, n=12)), "Foot", "second", "Fabric", 120, 0)
    socks(kit, 0.665)
    return kit


def Race():
    kit, L = Kit(), Last(toe=-0.006, wide=0.004, tall=0.0)
    # Brake sole: a slab of its own, glued under the shoe and worn off by foot braking
    v, f, t = sole([(0.0, 0.004, 0.78), (0.008, 0.02, 0.9), (0.05, 0.02, 1), (0.056, 0.006, 0.6)], lift=0.045)
    t = t * np.where(v[:, 1] < 0.02, 0.82, 1)
    kit.pair(v, f, "Foot", "third", "Rubber", 480, 80, tone=t)
    wall = lambda z: 0.142 + 0.006 * np.clip((-z - 0.5) / 0.2, 0, 1)
    v, f, t = sole([(0.054, 0.004, 0.45), (0.064, 0.014, 0.9), (lambda z: wall(z) - 0.01, 0.016, 1), (wall, -0.02, 0.8)], cap=False, lift=0.045)
    kit.pair(v, f, "Foot", "third", "Rubber", 360, 60, tone=t, fixed="232426")
    collar = low_cut(0.43, 0.365, 0.4, 0.48)
    shell, lining = upper(L, collar, THROAT, thick=0.034, extra=roll(collar, 0.014, 0.03))
    mid = lambda q: q[:, 0] - L.mid(q[:, 2])
    toe = lambda q: q[:, 2] + 0.6 + 1.1 * mid(q) ** 2
    low_edge = seat(wall, 0.045)
    m = panel(L, toe, 0, 0.018, floor=low_edge)
    kit.pair(*m[:2], "Foot", "third", "Rubber", 200, 50, n=m[2], fixed="232426")
    # Moulded heel cup, reaching forward along the sole
    cup = side(Flat([(0.40, 0.0), (-0.24, 0.0), (-0.22, 0.17), (-0.08, 0.195), (0.04, 0.24), (0.1, 0.31), (0.155, 0.37), (0.4, 0.385)]))
    m = panel(L, cup, 0, 0.022, floor=low_edge)
    kit.pair(*m[:2], "Foot", "second", "SmoothPlastic", 330, 70, n=m[2])
    shell = drop(drop(drop(shell, toe), cup), lambda q: q[:, 1] - 0.09)
    kit.pair(*shell[:2], "Foot", "main", "Leather", 480, 130, n=shell[2])
    kit.pair(*lining[:2], "Foot", "main", "Fabric", 140, 0, n=lining[2], tone=np.full(len(lining[0]), 0.55))
    v, f = tongue([(-0.43, 0.262), (-0.33, 0.342), (-0.22, 0.43), (-0.168, 0.505), (-0.17, 0.57), (-0.192, 0.612)], [0.13, 0.15, 0.17, 0.19, 0.2, 0.185], 0.034, L)
    kit.pair(v, f, "Foot", "main", "Fabric", 220, 50, tone=np.full(len(v), 0.85))
    holes = eyelets(L, [-0.385, -0.33, -0.275], [0.066, 0.074, 0.078], 0.002)
    punched(kit, holes, 0.012)
    kit.pair(*laces(L, holes, 0.03, 0.02, bow=False), "Foot", "second", "Fabric", 200, 40)
    # Lace cover: a broad strap over the instep, closed with hook and loop on the outside
    along_ = lambda q: q[:, 2] + 0.195 + 0.42 * (q[:, 1] - 0.42)
    cover = lambda q: np.maximum(np.abs(along_(q)) - 0.062, 0.17 - q[:, 1])
    m = panel(L, lambda q: np.maximum(cover(q), below(collar, -0.03)(q)), 0.018, 0.036, floor=low_edge)
    kit.pair(*m[:2], "Foot", "main", "Fabric", 330, 60, n=m[2])
    end = lambda q: np.maximum(np.maximum(np.abs(along_(q)) - 0.047, q[:, 0] - L.mid(q[:, 2]) + 0.075), np.maximum(0.25 - q[:, 1], q[:, 1] - 0.36))
    m = panel(L, end, 0.03, 0.05, floor=low_edge)
    kit.pair(*m[:2], "Foot", "third", "Fabric", 60, 0, n=m[2])
    socks(kit, 0.43)
    return kit


ALL = {k: v for k, v in list(globals().items()) if k in ("Vulc", "Cup", "Slip", "Mid", "Race")}

if __name__ == "__main__":
    import time
    os.environ["ART_FROM"] = "art/shoes.py"
    for name in sys.argv[1:] or list(ALL):
        t = time.time()
        st.clear()
        kit = finish(ALL[name](), rays=22)
        w = lambda k, l: sum(len(p.levels[l][1]) for p in k if p.levels[l] is not None and p.opts.get('when') != 'short')
        print(name, w(kit, 0), w(kit, 1), [(p.role, p.mat, len(p.levels[0][1])) for p in kit])
        if "KEEP" in os.environ:
            mk.pack(name, kit, OUT)
        print("made", round(time.time() - t, 1))
        show_shoes(name, kit)
        print("shown", round(time.time() - t, 1))
