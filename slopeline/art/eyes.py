"""Glasses and goggles. The front sits on the bridge of the nose; the arms reach the ears."""
import sys
from kit import *
import hats
from hats import S_, face_block, slot2, shell, fin, show_head, on, way, D

SIDES_ = np.array([[1.0, 1, 1], [-1, 1, 1]])


def both(v, f, n=None):
    """The same piece on the other side of the face."""
    n = mk.normals(v, f) if n is None else n
    k = len(v)
    return np.r_[v, v * SIDES_[1]], np.r_[f, f[:, ::-1] + k], np.r_[n, n * SIDES_[1]]


def arms(kit, start, tall, thick, role="main", mat="SmoothPlastic", tip=None, near=200):
    """Temples: out past the cheekbone, over the ear and down behind it. Points for the +x side."""
    pts = [start, (0.349, start[1] * 0.62 + 5.63 * 0.38, -0.5), (0.364, start[1] * 0.25 + 5.63 * 0.75, -0.32), (0.374, 5.628, -0.18), (0.368, 5.612, -0.1), (0.352, 5.56, -0.05), (0.334, 5.49, -0.03)]
    p = curve(pts, 11)
    t = np.linspace(0, 1, 11)
    out = np.tile([1.0, 0, 0.0], (11, 1))
    v, f = band(p, out, np.interp(t, [0, 0.3, 0.7, 1], tall), np.interp(t, [0, 0.4, 1], thick), [(-1, -0.7), (-1, 0.7), (-0.7, 1), (0.7, 1), (1, 0.7), (1, -0.7), (0.7, -1), (-0.7, -1)])
    v, f, n = both(v, f)
    if tip:
        m = v[f][:, :, 2].mean(1) > -0.2
        for sel, (r, mt, kw) in ((~m, (role, mat, {})), (m, tip)):
            a, b, c_ = prune(v, f[sel], n)
            kit.add(a, b, "Head", r, mt, near, 30, n=c_, **kw)
    else:
        kit.add(v, f, "Head", role, mat, near * 2, 40, n=n)


def front(z0, bend, bend4=0.0):
    """How far in front of the lens sheet a point is, and the sheet's own coordinates."""
    def go(q):
        x = q[:, 0]
        slope = 2 * bend * x + 4 * bend4 * x ** 3
        return (z0 + bend * x ** 2 + bend4 * x ** 4 - q[:, 2]) / np.sqrt(1 + slope ** 2)
    return go


def pane(w, inside, across, count, height, rows=4):
    """A lens in even columns, so that what it mirrors runs smoothly across it. w is the sheet it lies in."""
    out, ys = [], np.linspace(-0.2, 0.2, 600)
    mid, half = (across[0] + across[1]) / 2, (across[1] - across[0]) / 2
    for x in mid + np.sin(np.linspace(-1, 1, count) * np.pi / 2) * half:
        ok = ys[inside(np.c_[np.full(600, x), ys + height, np.full(600, -0.7)]) < 0.002]
        q = np.c_[np.full(rows, x), np.linspace(ok[0], ok[-1], rows) + height, np.full(rows, -0.6)]
        for _ in range(40):
            q[:, 2] -= w(q) * np.sign(w(q + [0, 0, 0.01]) - w(q)) * 0.8
        out.append(q)
    v = np.concatenate(out)
    f = np.array([t for i in range(count - 1) for k in range(rows - 1) for a in [i * rows + k] for t in ((a, a + 1, a + rows + 1), (a, a + rows + 1, a + rows))])
    n = mk.normals(v, f)
    return (v, f[:, ::-1], -n) if n[:, 2].mean() > 0 else (v, f, n)


def Shades():
    kit = Kit()
    w = front(-0.728, 0.52)
    lean = lambda q: q[:, 1] - 5.592

    def eye(q, grow):
        x, y = np.abs(q[:, 0]) - 0.17, lean(q)
        return slot2(x - 0.10 * y, y, 0.122 + grow + 0.22 * np.clip(y, -0.1, 0.1), 0.09 + grow, 0.05 + grow * 0.6)

    def frame_(q):
        y = lean(q)
        rim_ = eye(q, 0.027)
        brow = slot2(np.abs(q[:, 0]) - 0.17, y - 0.082 - 0.10 * np.abs(q[:, 0]), 0.17, 0.02, 0.018)
        bridge = slot2(q[:, 0], y - 0.052 + 0.5 * q[:, 0] ** 2, 0.06, 0.021, 0.018)
        flat_ = smin(smin(rim_, brow, 0.02), bridge, 0.03)
        flat_ = smax(flat_, -eye(q, 0.0), 0.006)
        body = smax(np.abs(w(q)) - 0.019, flat_, 0.009)
        # Pads that rest on the nose
        pad = np.linalg.norm((q - np.where(q[:, :1] > 0, 1, -1) * [0.05, 0, 0] - [0, 5.555, -0.70]) / [0.6, 1.3, 1.2], axis=1) - 0.026
        return smin(body, pad, 0.012)
    low, high = (-0.37, 5.44, -0.78), (0.37, 5.76, -0.6)
    shell(kit, frame_, low, high, 0.0075, 400, 60)
    a, b = (pane(w, lambda q: eye(q, 0.006), x, 9, 5.592, 3) for x in ((-0.293, -0.045), (0.045, 0.293)))
    kit.add(np.r_[a[0], b[0]], np.r_[a[1], b[1] + len(a[0])], "Head", "third", "Glass", 400, 16, n=np.r_[a[2], b[2]], fixed="16191C", alpha=0.15, shine=0.25)
    arms(kit, (0.335, 5.668, -0.672), [0.062, 0.05, 0.042, 0.03], [0.026, 0.022, 0.018])
    # Two rivets at each hinge
    p = np.array([[s * 0.313, 5.672 + d, -0.70] for s in (-1, 1) for d in (-0.011, 0.011)])
    p[:, 2] = -0.728 + 0.52 * p[:, 0] ** 2 - 0.019
    kit.add(*blobs(p, np.tile([0, 0, -1.0], (4, 1)), 0.0065, 0.004, 5), "Head", "third", "Metal", 30, 0, fixed="B9BCC0")
    return kit


def Sport():
    kit = Kit()
    w = front(-0.752, 0.75, 2.6)
    y_ = lambda q: q[:, 1] - 5.592

    def lens2(q, grow=0.0):
        x = np.abs(q[:, 0])
        top = y_(q) - 0.098 + 0.35 * np.clip(x - 0.1, 0, 1) ** 1.5
        bottom = -(y_(q) + 0.108 - 1.3 * np.clip(x - 0.19, 0, 1) ** 1.35)
        nose = -(np.hypot(x / 0.075, (y_(q) + 0.15) / 0.14) - 1) * 0.075
        return smax(smax(smax(top, bottom, 0.05), x - 0.325, 0.03), nose, 0.02) - grow
    low, high = (-0.39, 5.44, -0.8), (0.39, 5.74, -0.38)
    v, f, n = pane(w, lens2, (-0.3245, 0.3245), 23, 5.592)
    kit.add(v, f, "Head", "third", "Glass", 400, 50, n=n, fixed="1B242C", alpha=0.12, shine=0.3)
    # Half frame: a bar along the top edge that turns into the arms
    bar = lambda q: smax(np.abs(w(q) - 0.001) - 0.016, np.maximum(np.abs(lens2(q) + 0.004) - 0.013, 0.02 - y_(q) - 0.0), 0.007)
    shell(kit, bar, low, high, 0.0075, 260, 40)
    # Nose piece
    pad = lambda q: np.linalg.norm((q - np.where(q[:, :1] > 0, 1, -1) * [0.062, 0, 0] - [0, 5.535, -0.715]) / [0.55, 1.6, 1.3], axis=1) - 0.024
    shell(kit, pad, low, high, 0.0085, 60, 0, "second", "Rubber")
    arms(kit, (0.316, 5.648, -0.652), [0.058, 0.05, 0.042, 0.036], [0.024, 0.02, 0.022], tip=("second", "Rubber", {}), near=100)
    return kit


def Goggles():
    kit = Kit()
    F = face_block()
    w = front(-0.80, 0.42, 1.2)
    y_ = lambda q: q[:, 1] - 5.60

    def shape(q, grow=0.0):
        x = np.abs(q[:, 0])
        box = slot2(q[:, 0], y_(q) + 0.10 * x ** 2, 0.285 + grow, 0.135 + grow, 0.085 + grow)
        nose = (1 - np.hypot(q[:, 0] / (0.085 - grow), (y_(q) + 0.17) / (0.105 - grow))) * 0.08
        return smax(box, nose, 0.03)
    low, high = (-0.44, 5.38, -0.88), (0.44, 5.82, -0.36)
    # Frame: a ring in front of the lens and a skirt that runs back to the foam
    ring_ = lambda q: smax(smax(np.abs(w(q) + 0.028) - 0.04, shape(q, 0.03), 0.014), -shape(q, -0.004), 0.01)
    shell(kit, ring_, low, high, 0.0095, 430, 70)
    foam = lambda q: smax(smax(smax(shape(q, 0.018), -shape(q, -0.022), 0.012), w(q) + 0.05, 0.01), -F(q) + 0.004, 0.012)
    shell(kit, foam, low, high, 0.011, 220, 30, "third", "Fabric", keep=lambda v: np.minimum(-0.004 - shape(v, 0), 0.02 - F(v)), fixed="2A2B2E")
    v, f, n = pane(w, lambda q: shape(q, 0.004), (-0.286, 0.286), 17, 5.60, 3)
    kit.add(v, f, "Head", "third", "Glass", 400, 20, n=n, fixed="20282E", alpha=0.18, shine=0.3)

    def strap(off, when, rise):
        """Woven band round the back of the head, from outrigger to outrigger."""
        n = 27
        a = np.linspace(-1, 1, n) * 124 * D
        S = S_()
        back = np.pi + a
        z = -0.18 + np.cos(back + np.pi) * 0.55
        q = np.c_[np.sin(back) * -0.62, np.interp(np.abs(a) / D, [0, 60, 100, 124], [5.60 + rise, 5.62 + rise, 5.62 + rise * 0.5, 5.60]), -0.15 - np.cos(back) * 0.62]
        for _ in range(40):
            c_ = np.c_[np.zeros(n), q[:, 1], np.full(n, -0.18)]
            r = q - c_
            q = q - r / np.linalg.norm(r, axis=1, keepdims=True) * np.clip(S(q) - off, -0.05, 0.05)[:, None] * 0.8
        # Last stretch leaves the head and reaches the frame
        for s, k in ((0, 1), (-1, -1)):
            end = np.array([np.sign(q[s, 0]) * 0.345, 5.595, -0.60])
            q[s] = end
            q[s + k] = (end + q[s + 2 * k]) / 2 + np.array([np.sign(end[0]) * 0.012, 0, 0])
        c_ = np.c_[np.zeros(n), q[:, 1], np.full(n, -0.18)]
        up = q - c_
        v, f = band(q, up, 0.105, 0.014, [(-1, -1), (-1, 0.6), (1, 0.6), (1, -1)], (False, False))
        kit.add(v, f, "Head", "main", "Fabric", 230, 50, when=when)
        lines = [ribbon(q + (q - c_) / np.linalg.norm(q - c_, axis=1, keepdims=True) * 0.006 + [0, d, 0], up, 0.009) for d in (-0.024, 0.024)]
        kit.add(*cat(*lines), "Head", "second", "Rubber", 110, 0, when=when)
        k = 5
        v, f = band(q[[k - 1, k]] * 0.5 + q[[k, k + 1]] * 0.5, up[[k, k]], 0.125, 0.028, [(-1, -1), (-1, 0.5), (-0.9, 1), (0.9, 1), (1, 0.5), (1, -1)])
        v, f, m = flat(v, f, 35)
        kit.add(v, f, "Head", "third", "SmoothPlastic", 40, 0, n=m, when=when, fixed="1D1F22")
    strap(0.05, "bare", -0.02)
    strap(0.165, "helmet", 0.06)
    # Outriggers: what the strap loops through
    p = np.array([(0.29, 5.6, -0.72), (0.33, 5.6, -0.655), (0.35, 5.597, -0.60), (0.356, 5.595, -0.575)])
    v, f = band(p, np.array([(0.5, 0, -0.8), (0.8, 0, -0.5), (1, 0, -0.3), (1, 0, -0.2)]), [0.15, 0.14, 0.13, 0.125], [0.03, 0.028, 0.026, 0.02], [(-1, -1), (-1, 0.5), (-0.9, 1), (0.9, 1), (1, 0.5), (1, -1)])
    v, f, n = both(v, f)
    kit.add(v, f, "Head", "main", "SmoothPlastic", 100, 20, n=n)
    return kit


ALL = {k: globals()[k] for k in ("Shades", "Sport", "Goggles")}

if __name__ == "__main__":
    import time
    os.environ["ART_FROM"] = "art/eyes.py"
    for name in sys.argv[1:] or list(ALL):
        t = time.time()
        st.clear()
        kit = fin(ALL[name](), reach=0.2)
        print(name, tris(kit), tris(kit, 1), [(p.role, p.mat, len(p.levels[0][1]), p.opts.get("when")) for p in kit])
        if "KEEP" in os.environ:
            mk.pack(name, kit, OUT)
        print("made", round(time.time() - t, 1))
        show_head(name, kit, near=True, when="bare")
        print("shown", round(time.time() - t, 1))
