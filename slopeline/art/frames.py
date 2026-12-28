"""Writes src/client/Stock/Frames.luau: every frame a piece can hang from, where it stood when
the clothes were cut, and what the body types do to the space around the body."""
import base64
import numpy as np
from scipy.spatial import cKDTree
import human as h
import make as mk

LOW, HIGH, CELL = np.array([-2.25, 0.0, -1.5]), np.array([2.25, 5.25, 1.2]), 0.27

# Body types, as differences from the body everything was cut on.
BUILDS = {
    "Lean": dict(male=1.0, muscle=.45, weight=.3, torso=(.93, .92), limb=.9, shoulders=.97),
    "Strong": dict(male=1.0, muscle=.95, weight=.55, torso=(1.08, 1.05), limb=1.12, shoulders=1.09),
    "Solid": dict(male=1.0, muscle=.55, weight=.95, torso=(1.13, 1.2), limb=1.14, shoulders=1.03),
    "Slight": dict(male=0.0, muscle=.5, weight=.42, torso=(.9, .9), limb=.88, shoulders=.9),
    "Curvy": dict(male=0.0, muscle=.6, weight=.66, torso=(1.0, 1.02), limb=1.02, shoulders=.94),
}


def lua(v):
    return ", ".join(f"{x:.5g}" for x in v)


def lattice(move_at, move):
    """Spreads the body's own displacement through the space around it."""
    n = np.ceil((HIGH - LOW) / CELL).astype(int) + 1
    g = np.stack(np.meshgrid(*[LOW[k] + CELL * np.arange(n[k]) for k in range(3)], indexing="ij"), -1).reshape(-1, 3)
    d, i = cKDTree(move_at).query(g, 60)
    w = 1 / (d + .05) ** 3
    out = (move[i] * w[..., None]).sum(1) / w.sum(1, keepdims=True)
    # Fades out far from the body, above the collar and past the wrists
    out *= np.clip(1.6 - d[:, :1] / .7, 0, 1)
    out *= np.clip((4.95 - g[:, 1:2]) / .3, 0, 1)
    return n, out


def write(builds, path="../src/client/Stock/Frames.luau"):
    o = ["-- Made by art/frames.py. Do not edit.", "local V = Vector3.new", "",
         "-- Every frame, in the order the items count them. `turn` and `from`: how it stood when the",
         "-- clothes were cut. `at`: its joint on the body at rest. `up`: the limb its joint hangs from.",
         "-- `share`: how much of the joint's turn it takes. `still`: it swings with its limb and does not spin.", "local list = {"]
    for f in mk.FRAMES:
        R, P, A = mk.TURN[f]
        joint = f.split(".")[0] if "." in f else h.JOINT[f]
        child = next(b for b in h.BONES if h.JOINT[b] == joint)
        up = h.PARENT.get(child)
        up = f'"{up}"' if up in h.BONES else "nil"
        o.append(f'\t{{ name = "{f}", joint = "{joint}", up = {up}, share = {.5 if "." in f else 1}{", still = true" if f.endswith(".t") else ""}, turn = CFrame.new(0, 0, 0, {lua(R.ravel())}), from = V({lua(P)}), at = V({lua(A)}) }},')
    o += ["}", "", "local builds = {"]
    for name, (n, d) in builds.items():
        unit = np.abs(d).max() / 127
        raw = np.round(d / unit).astype(np.int8)
        text = base64.b64encode(raw.tobytes()).decode()
        o.append(f'\t{name} = {{ size = {{ {", ".join(map(str, n))} }}, from = V({lua(LOW)}), cell = {CELL}, unit = {unit:.6g}, data = "{text}" }},')
    o += ["}", "", f"return {{ unit = {mk.UNIT}, list = list, builds = builds }}", ""]
    open(path, "w").write("\n".join(o))


def shaped():
    """How each body differs from the one the clothes were cut on. Hands, feet and head stay as
    they are: gloves, shoes and faces are cut once."""
    mix = dict(ideal=.6, caucasian=.4, african=.3, asian=.3)
    body = lambda male, muscle, weight, **fit: h.fit(h.sculpt(h.macro(male, muscle, weight, **mix)), **fit)[:13380]
    base, w = body(.7, .55, .45), h.bone_weights()[:13380]
    far = [h.BONES.index(b) for b in ("LeftHand", "RightHand", "LeftFoot", "RightFoot", "Head")]
    keep = 1 - np.clip(w[:, far].sum(1, keepdims=True) * 1.6, 0, 1)
    out = {}
    for name, kw in BUILDS.items():
        out[name] = lattice(base, (body(**kw) - base) * keep)
        print(name, "moves a point by up to", round(float(np.linalg.norm(out[name][1], axis=1).max()), 3), flush=True)
    return out


if __name__ == "__main__":
    write(shaped())
