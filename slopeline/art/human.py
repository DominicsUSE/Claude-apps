"""The people under the clothes.

Starts from the MakeHuman base mesh (CC0, from the `anny` wheel), picks a build and a face with
its sculpting targets, then re-proportions it to Slopeline's skeleton (src/shared/Body.luau) and
puts it in the pose clothes are cut in: knees, hips and elbows half bent, because that is where a
rider's joints spend their time.

Body space, as in the game: studs, soles at y = 0, -Z is the front, the left side is -X.
"""
import gzip, importlib.util, json, os
import numpy as np

# The data folder of the `anny` package (pip install --no-deps anny), or a copy of it named in MPFB
DATA = os.environ.get("MPFB") or os.path.join(os.path.dirname(importlib.util.find_spec("anny").origin), "data/mpfb2")
D = np.pi / 180

# Joints of the game's skeleton (Body.Joints)
AT = {
    "Root": (0, 3.12, 0), "Waist": (0, 3.42, 0), "Neck": (0, 4.9, 0.02),
    "LeftShoulder": (-0.7, 4.6, 0), "LeftElbow": (-0.7, 3.64, 0), "LeftWrist": (-0.7, 2.74, 0),
    "LeftHip": (-0.3, 2.98, 0), "LeftKnee": (-0.3, 1.68, 0), "LeftAnkle": (-0.3, 0.38, 0),
}
for k in list(AT):
    if k.startswith("Left"):
        x, y, z = AT[k]
        AT["Right" + k[4:]] = (-x, y, z)
AT = {k: np.array(v, float) for k, v in AT.items()}

BONES = ["LowerTorso", "UpperTorso", "Head", "LeftUpperArm", "LeftLowerArm", "LeftHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
         "RightUpperArm", "RightLowerArm", "RightHand", "RightUpperLeg", "RightLowerLeg", "RightFoot"]
JOINT = {"LowerTorso": "Root", "UpperTorso": "Waist", "Head": "Neck"}
PARENT = {"UpperTorso": "LowerTorso", "Head": "UpperTorso"}
for s in ("Left", "Right"):
    JOINT.update({s + "UpperArm": s + "Shoulder", s + "LowerArm": s + "Elbow", s + "Hand": s + "Wrist",
                  s + "UpperLeg": s + "Hip", s + "LowerLeg": s + "Knee", s + "Foot": s + "Ankle"})
    PARENT.update({s + "UpperArm": "UpperTorso", s + "LowerArm": s + "UpperArm", s + "Hand": s + "LowerArm",
                   s + "UpperLeg": "LowerTorso", s + "LowerLeg": s + "UpperLeg", s + "Foot": s + "LowerLeg"})


def rot(axis, a):
    x, y, z = np.array(axis, float) / np.linalg.norm(axis)
    c, s = np.cos(a), np.sin(a)
    return np.array([[c + x * x * (1 - c), x * y * (1 - c) - z * s, x * z * (1 - c) + y * s],
                     [y * x * (1 - c) + z * s, c + y * y * (1 - c), y * z * (1 - c) - x * s],
                     [z * x * (1 - c) - y * s, z * y * (1 - c) + x * s, c + z * z * (1 - c)]])


X, Y, Z = np.eye(3)


def cutting_pose():
    """World rotation and joint place of every bone in the pose clothes are cut in."""
    R = {"LowerTorso": np.eye(3), "UpperTorso": np.eye(3), "Head": np.eye(3)}
    for s, k in (("Left", -1), ("Right", 1)):
        R[s + "UpperArm"] = rot(Z, k * 40 * D) @ rot(X, 10 * D)
        R[s + "LowerArm"] = R[s + "UpperArm"] @ rot(Y, k * -10 * D) @ rot(X, 38 * D)
        R[s + "Hand"] = R[s + "LowerArm"]
        R[s + "UpperLeg"] = rot(Z, k * 9 * D) @ rot(X, 30 * D)
        R[s + "LowerLeg"] = rot(Z, k * 4 * D) @ rot(X, -14 * D)
        R[s + "Foot"] = np.eye(3)
    P = {"LowerTorso": AT["Root"]}
    for b in BONES[1:]:
        a = PARENT[b]
        P[b] = P[a] + R[a] @ (AT[JOINT[b]] - AT[JOINT[a]])
    return R, P


POSE_R, POSE_P = cutting_pose()


def to_rest(p, bone, n=None):
    """Points of the cutting pose, seen from `bone` as it hangs in Body space."""
    q = (p - POSE_P[bone]) @ POSE_R[bone] + AT[JOINT[bone]]
    return q if n is None else (q, n @ POSE_R[bone])


def above_hat(p):
    """Height above the line every hat and helmet sits on: over the brow, under the crown of the
    neck. All heads share the skull above it, so any hat fits any head and any hair."""
    return p[:, 1] - (5.62 - 0.41 * p[:, 2])


# ---------------------------------------------------------------- the base mesh

_cache = {}


def base():
    if "base" in _cache:
        return _cache["base"]
    v, faces, group, g = [], [], [], ""
    for line in open(DATA + "/3dobjs/base.obj"):
        w = line.split()
        if not w:
            continue
        if w[0] == "v":
            v.append([float(x) for x in w[1:4]])
        elif w[0] == "g":
            g = w[1]
        elif w[0] == "f":
            faces.append([int(x.split("/")[0]) - 1 for x in w[1:]])
            group.append(g)
    weights = json.load(open(DATA + "/rigs/standard/weights.default.json"))["weights"]
    rig = json.load(open(DATA + "/rigs/standard/rig.default.json"))
    groups = json.load(open(DATA + "/mesh_metadata/basemesh_vertex_groups.json"))
    _cache["base"] = (np.array(v), faces, np.array(group), weights, rig, groups)
    return _cache["base"]


def target(name):
    if name not in _cache:
        path = f"{DATA}/targets/{name}.target.gz"
        idx, d = [], []
        for line in gzip.open(path, "rt"):
            w = line.split()
            if len(w) == 4:
                idx.append(int(w[0]))
                d.append([float(x) for x in w[1:]])
        _cache[name] = (np.array(idx, int), np.array(d, float).reshape(-1, 3))
    return _cache[name]


def sculpt(targets):
    v = base()[0].copy()
    for name, w in targets.items():
        if abs(w) < 1e-6:
            continue
        i, d = target(name)
        v[i] += d * w
    return v


def macro(male=0.5, muscle=0.5, weight=0.5, ideal=0.6, african=0.0, asian=0.0, caucasian=0.0, cup=0.35):
    """The broad strokes: a mix of MakeHuman's universal bodies."""
    out = {}
    total = african + asian + caucasian or 1
    sexes = (("male", male), ("female", 1 - male))

    def split(x, lo, mid, hi):
        return [(lo, max(0, 1 - 2 * x)), (mid, 1 - abs(2 * x - 1)), (hi, max(0, 2 * x - 1))]

    for sex, ws in sexes:
        for race, wr in (("african", african), ("asian", asian), ("caucasian", caucasian)):
            out[f"macrodetails/{race}-{sex}-young"] = ws * wr / total
        for m, wm in split(muscle, "minmuscle", "averagemuscle", "maxmuscle"):
            for k, wk in split(weight, "minweight", "averageweight", "maxweight"):
                w = ws * wm * wk
                if w > 0:
                    out[f"macrodetails/universal-{sex}-young-{m}-{k}"] = w
                    out[f"macrodetails/proportions/{sex}-young-{m}-{k}-idealproportions"] = w * ideal
                    if sex == "female":
                        for c, wc in split(cup, "mincup", "averagecup", "maxcup"):
                            if wc > 0 and c != "averagecup":
                                out[f"breast/female-young-{m}-{k}-{c}-averagefirmness"] = w * wc
    return {k: v for k, v in out.items() if v and os.path.exists(f"{DATA}/targets/{k}.target.gz")}


def both(name, w):
    return {name.replace("*", "l"): w, name.replace("*", "r"): w}


OWNER = {}
for s, k in (("L", "Left"), ("R", "Right")):
    for b in ("upperarm01", "upperarm02"):
        OWNER[f"{b}.{s}"] = k + "UpperArm"
    for b in ("lowerarm01", "lowerarm02"):
        OWNER[f"{b}.{s}"] = k + "LowerArm"
    for b in ("wrist",) + tuple(f"metacarpal{i}" for i in range(1, 5)) + tuple(f"finger{i}-{j}" for i in range(1, 6) for j in range(1, 4)):
        OWNER[f"{b}.{s}"] = k + "Hand"
    for b in ("upperleg01", "upperleg02"):
        OWNER[f"{b}.{s}"] = k + "UpperLeg"
    for b in ("lowerleg01", "lowerleg02"):
        OWNER[f"{b}.{s}"] = k + "LowerLeg"
    for b in ("foot",) + tuple(f"toe{i}-{j}" for i in range(1, 6) for j in range(1, 4)):
        OWNER[f"{b}.{s}"] = k + "Foot"
    for b in ("clavicle", "shoulder01", "breast"):
        OWNER[f"{b}.{s}"] = "UpperTorso"
    OWNER[f"pelvis.{s}"] = "LowerTorso"
for b in ("root", "spine05"):
    OWNER[b] = "LowerTorso"
for b in ("spine04", "spine03", "spine02", "spine01"):
    OWNER[b] = "UpperTorso"


def bone_weights():
    if "w" not in _cache:
        v, _, _, weights, _, _ = base()
        W = np.zeros((len(v), len(BONES)))
        for name, list_ in weights.items():
            k = BONES.index(OWNER.get(name, "Head"))
            for i, w in list_:
                W[i, k] += w
        # Half of the lowest neck bone belongs to the shoulders, so a turned head twists the neck.
        W /= np.maximum(W.sum(1, keepdims=True), 1e-9)
        _cache["w"] = W
    return _cache["w"]


def joints(v):
    """MakeHuman's joints on this sculpt, already in our axes."""
    _, faces, group, _, _, _ = base()
    out = {}
    for g in np.unique(group):
        if g.startswith("joint-"):
            idx = sorted({i for f, h in zip(faces, group) if h == g for i in f}) if g not in _cache else _cache[g]
            _cache[g] = idx
            out[g[6:]] = v[idx].mean(0)
    return out


def turn_to(a, b):
    """The smallest rotation taking direction a to b."""
    a, b = a / np.linalg.norm(a), b / np.linalg.norm(b)
    axis = np.cross(a, b)
    s = np.linalg.norm(axis)
    return np.eye(3) if s < 1e-8 else rot(axis, np.arctan2(s, a @ b))


def fit(v, limb=1.0, torso=1.0, head=1.42, hand=1.2, curl=24, shoulders=1.0):
    """Moves a sculpt onto our skeleton, in the cutting pose. Returns every vertex, in studs."""
    v = v * np.array([-1, 1, -1])  # MakeHuman looks along +Z with its left at +X
    J = joints(v)
    W = bone_weights()
    names = base()[3]
    H = v[:13380, 1].max() - v[:13380, 1].min()
    g = 6.05 / H  # studs per decimetre, before we enlarge anything
    v = curl_fingers(v, J, curl)
    A = {}

    def limbfit(bone, a, b, end, girth):
        """a, b: the bone's ends in the source. end: the joint it reaches for."""
        d = b - a
        L = np.linalg.norm(d)
        want = AT[end] - AT[JOINT[bone]]
        R1 = turn_to(d, want)
        u = d / L
        S = girth * g * np.eye(3) + (np.linalg.norm(want) / L - girth * g) * np.outer(u, u)
        A[bone] = (POSE_R[bone] @ R1 @ S, a, POSE_P[bone])

    for s, k in (("Left", "l"), ("Right", "r")):
        limbfit(s + "UpperArm", J[k + "-shoulder"], J[k + "-elbow"], s + "Elbow", limb * 1.04)
        limbfit(s + "LowerArm", J[k + "-elbow"], J[k + "-hand"], s + "Wrist", limb * 1.06)
        # Turn the palm to face the thigh: half of it in the forearm, all of it in the hand.
        side = -1 if s == "Left" else 1
        want = np.array([-side, 0, 0.35])
        to_down = turn_to(J[k + "-finger-3-1"] - J[k + "-hand"], np.array([0, -1.0, 0]))
        p = to_down @ palm_of(J, k)
        twist = np.arctan2(p[2] * want[0] - p[0] * want[2], p[0] * want[0] + p[2] * want[2]) * -1
        M, a, to = A[s + "LowerArm"]
        A[s + "LowerArm"] = (POSE_R[s + "LowerArm"] @ rot(Y, twist * 0.5) @ POSE_R[s + "LowerArm"].T @ M, a, to)
        A[s + "Hand"] = (POSE_R[s + "Hand"] @ rot(Y, twist) @ to_down * g * hand, J[k + "-hand"], POSE_P[s + "Hand"])
        limbfit(s + "UpperLeg", J[k + "-upper-leg"], J[k + "-knee"], s + "Knee", limb)
        limbfit(s + "LowerLeg", J[k + "-knee"], J[k + "-ankle"], s + "Ankle", limb * 1.04)
        ankle = J[k + "-ankle"]
        sole = v[:13380, 1].min()
        toe = J[k + "-foot-1"] - ankle if k + "-foot-1" in J else np.array([0, 0, -1.0])
        yaw = np.arctan2(toe[0], -toe[2])
        S = np.diag([g * 1.05, (AT[s + "Ankle"][1] - 0.07) / (ankle[1] - sole), g * 1.0])
        A[s + "Foot"] = (S @ rot(Y, yaw), ankle, POSE_P[s + "Foot"])
    hips = (J["l-upper-leg"] + J["r-upper-leg"]) / 2
    neck = J["neck"]
    tall = (AT["Neck"][1] - AT["LeftHip"][1]) / (neck[1] - hips[1])
    wide_s = AT["RightShoulder"][0] * shoulders / ((J["r-shoulder"][0] - J["l-shoulder"][0]) / 2)
    wide_h = AT["RightHip"][0] / ((J["r-upper-leg"][0] - J["l-upper-leg"][0]) / 2)
    mid = np.array([0, AT["LeftHip"][1], 0])
    broad, deep = torso if isinstance(torso, tuple) else (1.0, torso)
    A["LowerTorso"] = (np.diag([wide_h * broad, tall, g * deep * 1.05]), hips, mid)
    A["UpperTorso"] = (np.diag([wide_s * (1 + broad) / 2, tall, g * deep * 1.05]), neck, AT["Neck"])
    A["Head"] = (np.eye(3) * g * head, neck, AT["Neck"] - np.array([0, 0.02, 0]))
    out = np.zeros_like(v)
    for k, b in enumerate(BONES):
        M, a, to = A[b]
        w = W[:, k:k + 1]
        on = w[:, 0] > 0
        out[on] += w[on] * ((v[on] - a) @ M.T + to)
    return out


def palm_of(J, k):
    """The way a palm faces, on the sculpt: the side the thumb is on."""
    ahead = J[k + "-finger-3-1"] - J[k + "-hand"]
    n = np.cross(ahead, J[k + "-finger-5-1"] - J[k + "-finger-2-1"])
    n /= np.linalg.norm(n)
    return n * np.sign(n @ (J[k + "-finger-1-4"] - J[k + "-finger-2-1"]))


def curl_fingers(v, J, degrees):
    """Relaxed hands: each knuckle a little bent, the little finger most."""
    weights = base()[3]
    v = v.copy()
    for s, k in (("L", "l"), ("R", "r")):
        palm = palm_of(J, k)
        middle = J[k + "-finger-3-1"] + palm * 0.3
        for f in range(1, 6):
            for j in (1, 2, 3):
                here = J[f"{k}-finger-{f}-{j}"]
                along = J[f"{k}-finger-{f}-{j + 1}"] - here
                along /= np.linalg.norm(along)
                if f == 1:
                    if j == 1:
                        continue
                    goal, amount = middle - here, 0.6
                else:
                    goal, amount = palm, (0.7, 1.15, 0.8)[j - 1] * (0.8 + 0.16 * (f - 2))
                R = rot(np.cross(along, goal), amount * degrees * D)
                acc = np.zeros(len(v))
                for m in range(j, 4):
                    for i, w in weights[f"finger{f}-{m}.{s}"]:
                        acc[i] += w
                on = acc > 0
                p = v[on]
                v[on] = p + acc[on][:, None] * ((p - here) @ R.T + here - p)
                for m in range(j + 1, 5):
                    J[f"{k}-finger-{f}-{m}"] = (J[f"{k}-finger-{f}-{m}"] - here) @ R.T + here
    return v


def body_faces(keep=None):
    _, faces, group, _, _, _ = base()
    return [f for f, g in zip(faces, group) if g == "body" and (keep is None or keep(f))]


if __name__ == "__main__":
    v = sculpt(macro(0.8, 0.55, 0.45, caucasian=1))
    J = joints(v)
    for k in sorted(J):
        if "toe" not in k and "tongue" not in k:
            print(k, np.round(J[k], 2))
    p = fit(v)
    b = p[:13380]
    print(b.min(0), b.max(0))
