"""Knee and elbow pads and wrist guards, worn over the clothes."""
import sys
from kit import *
from hats import slot2, _boxy
from hands import hand, there

B = h.BONES.index


def weigh(n, *share):
    w = np.zeros((n, len(h.BONES)))
    for bone, k in share:
        w[:, B(bone)] = k
    return w


class Joint:
    """A bent limb with cloth over it. Local space: y up the limb, -z out of the joint, x to the side."""

    def __init__(self, upper, lower, cloth, reach, step=0.022, soft=2.2, turn=None, frame=None):
        F = g.form()
        self.upper, self.lower = upper, lower
        self.R = mk.TURN[frame or f"{h.JOINT[lower]}.1"][0]
        if turn is not None:
            self.R = self.R @ turn
        self.at = h.POSE_P[lower]
        a, b = F.region([upper], 0.4), F.region([lower], 0.4)
        raw = lambda q: c.smin(c.gap(self.out(q), a), c.gap(self.out(q), b), 0.05)
        lo, hi = np.array([-0.62, -reach, -0.62]), np.array([0.62, reach, 0.62])
        self.S = Block.__new__(Block)
        self.S.low, self.S.step = lo, step
        size = np.ceil((hi - lo) / step).astype(int) + 1
        q = np.stack(np.meshgrid(*[np.arange(s) for s in size], indexing="ij"), -1).reshape(-1, 3) * step + lo
        self.S.d = gaussian_filter(raw(q).reshape(size), soft) - cloth
        self.low, self.high = lo + 0.03, hi - 0.03

    def out(self, q):
        return q @ self.R.T + self.at

    def add(self, kit, v, f, low_share, *a, n=None, **kw):
        n = mk.normals(v, f) if n is None else n
        w = weigh(len(v), (self.upper, 1 - low_share), (self.lower, low_share))
        kit.pair(self.out(v), f, "Foot", *a, n=n @ self.R.T, rest=False, w=w, **kw)

    def piece(self, kit, region, low, high, share, *a, step=0.016, r=0.014, inner=0.35, **kw):
        """A layer over the joint: region(q) < 0 says where, low/high how far off the cloth."""
        hi = high if callable(high) else (lambda q: high)
        lo = low if callable(low) else (lambda q: low)
        S = self.S
        m = surf(lambda q: smax(np.maximum(S(q) - hi(q), lo(q) - S(q)), region(q), r), self.low, self.high, step)
        m = trim(m, lo(m[0]) + (hi(m[0]) - lo(m[0])) * inner - S(m[0]))
        if "tone" in kw:
            kw["tone"] = kw["tone"](m[0])
        self.add(kit, m[0], m[1], share, *a, n=m[2], **kw)
        return m

    def edge(self, half, high, r, inset, lift, n=33, up=0.0):
        """The outline of a rounded pad, `inset` in from its rim, lying `lift` above the cloth."""
        t = np.linspace(0, 2 * np.pi, 721)
        x, y = np.cos(t), np.sin(t)
        k = np.zeros(721) + 0.05
        for _ in range(60):
            k -= np.clip(slot2(x * k, y * k, half, high, r) + inset, -0.03, 0.03) * 0.8
        x, y = x * k, y * k
        s = np.r_[0, np.cumsum(np.hypot(np.diff(x), np.diff(y)))]
        at = np.linspace(0, s[-1], n)
        a, y = np.interp(at, s, x) / 0.30, np.interp(at, s, y) + up
        base = np.c_[np.zeros(n), y, np.full(n, 0.12)]
        ray = np.c_[np.sin(a), np.zeros(n), -np.cos(a)]
        d = np.full(n, 0.5)
        want = lift if callable(lift) else (lambda q: lift)
        for _ in range(80):
            p = base + ray * d[:, None]
            d -= np.clip(self.S(p) - want(p), -0.03, 0.03) * 0.8
        return base + ray * d[:, None], ray

    def round(self, y, off, a0=-np.pi, a1=np.pi, n=20, tilt=0.0, S=None):
        """A line round the limb at height y; angle 0 is the front of the joint, 90 the +x side.
        With S given, a closed strap pulled tight over whatever S describes."""
        taut, S = S is not None, S or self.S
        t = np.linspace(a0, a1, n)
        ray = np.c_[np.sin(t), np.zeros(n), -np.cos(t)]
        mid = np.array([0, y, 0.0])
        for _ in range(3):  # find the middle of the limb at this height
            r = np.zeros(n) + 0.6
            for _ in range(60):
                r -= np.clip(S(mid + ray * r[:, None]) - off, -0.04, 0.04) * 0.8
            p = mid + ray * r[:, None]
            mid = mid * 0.3 + np.array([p[:, 0].min() + p[:, 0].max(), 2 * y, p[:, 2].min() + p[:, 2].max()]) / 2 * 0.7
        r = np.zeros(n) + 0.6
        for _ in range(80):
            r -= np.clip(S(mid + ray * r[:, None]) - off, -0.04, 0.04) * 0.8
        if taut:
            k = np.cos(t[1] - t[0])
            for _ in range(60):
                a, b = np.r_[r[-2], r[:-1]], np.r_[r[1:], r[1]]
                r = np.maximum(r, 2 * a * b * k / (a + b))
        p = mid + ray * r[:, None]
        p[:, 1] += tilt * np.cos(t)
        return p, ray

    def strap(self, kit, y, off, wide, share, tilt=0.0, reach=262, buckle=True, side=1):
        """Elastic round the back of the limb, from one edge of the pad to the other."""
        a = reach / 2 * np.pi / 180
        p, ray = self.round(y, off, np.pi - a, np.pi + a, 11, tilt)
        self.add(kit, *tape(p, ray, wide, 0.02), share, "main", "Fabric", 999, 40, fixed="2A2C30")
        if buckle:  # hook-and-loop end folded over on the outside of the leg
            i = 2 if side > 0 else 6
            q = p[i:i + 3] + ray[i:i + 3] * 0.018
            v, f = band(q, ray[i:i + 3], wide * 0.82, 0.018, [(-1, -1), (-0.9, 1), (0.9, 1), (1, -1)])
            v, f, n = flat(v, f, 40)
            self.add(kit, v, f, share, "third", "Fabric", 60, 0, n=n)


def wrapped(q, centre=0.0):
    """Unrolls the front of the joint: across, up."""
    return np.arctan2(q[:, 0], -(q[:, 2] - centre)) * 0.30, q[:, 1]


def quilt(q, lines, deep=0.016, wide=0.012):
    """Grooves where the foam is stitched through."""
    a, y = wrapped(q, 0.12)
    return deep * sum(np.exp(-((y - at + bow * a ** 2) / wide) ** 2) for at, bow in lines)


def knee():
    return Joint("LeftUpperLeg", "LeftLowerLeg", 0.085, 0.56)


def groove(q, lines, wide=0.014):
    """Shade in the stitched grooves."""
    a, y = wrapped(q, 0.12)
    return 1 - 0.42 * np.clip(sum(np.exp(-((y - at + bow * a ** 2) / wide) ** 2) for at, bow in lines), 0, 1)


def Knees():
    kit = Kit()
    J = knee()
    region = lambda half, high, r, up=0.0: (lambda q: np.where(q[:, 2] < 0.14, slot2(wrapped(q, 0.12)[0], q[:, 1] - up, half, high, r), 9.0))
    shape = region(0.36, 0.37, 0.15)
    seams = [(0.275, 0.35), (0.22, 0.25), (-0.23, -0.25), (-0.285, -0.35)]
    thick = lambda q: 0.078 + 0.014 * np.clip(-shape(q) / 0.1, 0, 1) - quilt(q, seams, 0.02, 0.014)
    J.piece(kit, shape, -0.02, thick, 0.5, "main", "Fabric", 880, 110, step=0.0165, r=0.03, inner=0.1, tone=lambda q: groove(q, seams))
    # Binding tape round the edge
    p, ray = J.edge(0.36, 0.37, 0.15, 0.024, lambda q: thick(q) - 0.004, 37)
    J.add(kit, *ribbon(p, ray, 0.034, 0.0, 0.010), 0.5, "main", "Fabric", 300, 0, tone=np.full(37 * 3, 0.6)[: len(ribbon(p, ray, 0.034, 0.0, 0.010)[0])])
    cap = region(0.205, 0.185, 0.10, -0.005)
    dome = lambda q: 0.112 + 0.012 * np.clip(-cap(q) / 0.1, 0, 1)
    J.piece(kit, cap, 0.05, dome, 0.5, "second", "Leather", 280, 60, r=0.018, inner=0.45)
    p, ray = J.edge(0.205, 0.185, 0.10, 0.026, lambda q: dome(q) + 0.002, 29, -0.005)
    J.add(kit, *ribbon(p, ray, 0.0065), 0.5, "second", "Fabric", 120, 0, tone=np.full(len(ribbon(p, ray, 0.0065)[0]), 0.5))
    J.strap(kit, 0.25, 0.02, 0.10, 0.25)
    J.strap(kit, -0.27, 0.02, 0.10, 0.75)
    return kit


def shell_pad(kit, J, half, high, foam, near):
    """Hard cap on a foam cup, with a strap above and below the joint."""
    unroll = lambda q: wrapped(q, 0.12)
    front = lambda w_, h_, r, up=0.0: (lambda q: np.where(q[:, 2] < 0.14, slot2(unroll(q)[0], q[:, 1] - up, w_, h_, r), 9.0))
    pad = front(half * 1.42, high * 1.32, 0.13)
    J.piece(kit, pad, -0.02, lambda q: foam - quilt(q, [(high * 1.08, 0.5), (-high * 1.08, -0.5)]), 0.5, "main", "Fabric", near[0], 90, r=0.03, inner=0.1, tone=lambda q: groove(q, [(high * 1.08, 0.5), (-high * 1.08, -0.5)]))
    cap = front(half, high, 0.115)

    def dome(q):
        a, y = unroll(q)
        inside = np.clip(-cap(q) / 0.1, 0, 1)
        ridge = 0.022 * np.exp(-(np.maximum(np.abs(a) - half * 0.34, 0) / 0.022) ** 2)
        return foam + 0.028 + (0.022 + ridge) * inside ** 0.6
    m = J.piece(kit, cap, foam - 0.03, dome, 0.5, "second", "SmoothPlastic", near[1], 70, step=0.0145, r=0.014, inner=0.35)
    M = m
    # Rivets at the four corners
    a = np.array([-1, 1, -1, 1]) * half * 0.80 / 0.30
    y = np.array([1, 1, -1, -1]) * high * 0.72
    p = np.c_[np.sin(a) * 0.6, y, 0.12 - np.cos(a) * 0.6]
    base = np.c_[np.zeros(4), y, np.full(4, 0.12)]
    r_ = (p - base) / np.linalg.norm(p - base, axis=1, keepdims=True)
    for _ in range(80):
        p -= r_ * np.clip(J.S(p) - dome(p), -0.03, 0.03)[:, None] * 0.8
    J.add(kit, *blobs(p, r_, 0.02, 0.008, 6), 0.5, "third", "Metal", 60, 0, fixed="8B8E93")


def Full():
    kit = Kit()
    J = knee()
    shell_pad(kit, J, 0.25, 0.25, 0.075, (340, 360))
    J.strap(kit, 0.25, 0.02, 0.10, 0.25)
    J.strap(kit, -0.26, 0.02, 0.10, 0.75)
    # An elbow points backwards: the local frame is turned about the arm
    E = Joint("LeftUpperArm", "LeftLowerArm", 0.085, 0.42, turn=np.diag([-1.0, 1, -1]))
    shell_pad(kit, E, 0.17, 0.175, 0.06, (220, 240))
    E.strap(kit, 0.17, 0.02, 0.08, 0.25, reach=305)
    E.strap(kit, -0.17, 0.02, 0.08, 0.75, reach=305)
    guards(kit)
    return kit


def guards(kit):
    """Wrist guards: a thin sleeve open at the thumb, a skid under the palm, a splint on the back, two straps.
    Slim enough to go up a sleeve."""
    J = Joint("LeftLowerArm", "LeftHand", 0.0, 0.42, 0.013, 1.3, frame="LeftHand")
    S = J.S
    thumb = hand()["chain"][1]

    def hole(q):
        """Distance to the thumb."""
        d = np.full(len(q), 9.0)
        for a, b, r in ((thumb[1], thumb[2], 0.098), (thumb[2], thumb[3], 0.098)):
            t = np.clip(((q - a) @ (b - a)) / ((b - a) @ (b - a)), 0, 1)
            d = np.minimum(d, np.linalg.norm(q - a - t[:, None] * (b - a), axis=1) - r)
        return d
    sleeve = lambda q: smax(np.maximum(q[:, 1] - 0.125, -0.235 + 0.03 * np.clip(q[:, 0] / 0.1, 0, 1) - q[:, 1]), -hole(q), 0.04)
    J.piece(kit, sleeve, -0.012, 0.022, 1.0, "main", "Fabric", 460, 60, step=0.0135, r=0.008, inner=0.3)
    skid = lambda q: np.where(q[:, 0] > 0.0, slot2(q[:, 2] - 0.05, q[:, 1] + 0.055, 0.052, 0.155, 0.045), 9.0)
    under = lambda q: 0.042 + 0.030 * np.clip((-q[:, 1] - 0.10) / 0.09, 0, 1) ** 1.5 + 0.006 * np.clip(-skid(q) / 0.03, 0, 1)
    J.piece(kit, skid, 0.014, under, 1.0, "second", "SmoothPlastic", 170, 24, step=0.0115, r=0.010, inner=0.2)
    back = lambda q: np.where(q[:, 0] < 0.0, slot2(q[:, 2] - 0.015, q[:, 1] + 0.05, 0.046, 0.15, 0.04), 9.0)
    over = lambda q: 0.036 + 0.007 * np.clip(-back(q) / 0.03, 0, 1)
    J.piece(kit, back, 0.014, over, 1.0, "second", "SmoothPlastic", 150, 20, step=0.0115, r=0.010, inner=0.2)
    top = lambda q: np.minimum(S(q) - 0.022, np.minimum(np.maximum(S(q) - under(q), skid(q)), np.maximum(S(q) - over(q), back(q))))
    for y, wide in ((0.072, 0.066), (-0.036, 0.062)):
        p, ray = J.round(y, 0.006, n=15, S=top)
        J.add(kit, *tape(p, ray, wide, 0.012), 1.0, "main", "Fabric", 999, 30, fixed="2A2C30")
        # Pull tab on the back of the wrist
        i = 2
        v, f = band(p[i:i + 3] + ray[i:i + 3] * 0.012, ray[i:i + 3], wide * 0.8, 0.012, [(-1, -1), (-0.9, 1), (0.9, 1), (1, -1)])
        v, f, n = flat(v, f, 40)
        J.add(kit, v, f, 1.0, "third", "Fabric", 60, 0, n=n)


def clothes(leg=0.075):
    """Stand-ins for trousers and sleeves, so the pads are judged over cloth."""
    F = g.form()
    out = []
    for bones in (["LeftUpperLeg", "LeftLowerLeg", "RightUpperLeg", "RightLowerLeg"], ["LeftUpperArm", "LeftLowerArm", "RightUpperArm", "RightLowerArm"]):
        on_ = F.w[:, [B(b) for b in bones]].sum(1) > 0.5
        fs = [q for q in F.f if on_[list(q)].all()]
        n = mk.normals(F.v, np.array([(q[0], q[1], q[2]) for q in F.f] + [(q[0], q[2], q[3]) for q in F.f if len(q) > 3]))
        out.append((F.v + n * leg, fs, (92, 98, 112)))
    return out


def show_pads(name, kit, level=0):
    F = g.form()
    k = h.POSE_P["LeftLowerLeg"] + np.array([0, 0, 0.05])
    e = h.POSE_P["LeftLowerArm"]
    w = there(np.array([0.05, -0.08, 0.03]))
    R = h.POSE_R["LeftHand"]
    shots = [((k[0] - 2.4, k[1] + 0.5, k[2] - 3.6), tuple(k), 125), ((k[0] - 4.3, k[1] + 0.3, k[2]), tuple(k), 125), ((k[0], k[1] + 0.3, k[2] - 4.3), tuple(k), 125),
             ((k[0] - 2.6, k[1] + 0.6, k[2] + 3.4), tuple(k), 125)]
    if name == "Full":
        shots += [((e[0] - 2.6, e[1] + 0.6, e[2] + 3.2), tuple(e), 125), ((e[0] - 4.0, e[1] + 0.8, e[2] - 0.8), tuple(e), 115),
                  (tuple(w + R @ np.array([1.5, -0.5, 0.9])), tuple(w), 62), (tuple(w + R @ np.array([-2.8, 0.3, 0.2])), tuple(w), 120), (tuple(w + R @ np.array([-1.2, -0.4, -2.5])), tuple(w), 120)]
    shots += [((-3.6, 3.2, -7.6), (0, 2.3, -0.2), 75)]
    show(kit, f"{os.environ['S']}/art/gear_{name}.png", shots, F, None, {"main": (60, 64, 70), "second": (196, 92, 54)}, clothes(), level=level, samples=12)


ALL = {k: globals()[k] for k in ("Knees", "Full")}

if __name__ == "__main__":
    import time
    os.environ["ART_FROM"] = "art/pads.py"
    for name in sys.argv[1:] or list(ALL):
        t = time.time()
        st.clear()
        kit = ALL[name]()
        print("built", round(time.time() - t, 1))
        kit = finish(kit, [], reach=0.3, rays=20)
        print(name, tris(kit), tris(kit, 1), [(p.role, p.mat, len(p.levels[0][1])) for p in kit])
        if "KEEP" in os.environ:
            mk.pack(name, kit, OUT)
        print("made", round(time.time() - t, 1))
        show_pads(name, kit)
        print("shown", round(time.time() - t, 1))
