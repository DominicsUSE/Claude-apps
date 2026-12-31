"""Looks at every hairstyle from every side, bare and under every hat, the way an art lead would.

    python check.py bare Ponytail Curls         front, rear, sides, three-quarters, top, game camera
    python check.py worn Ponytail               the same head under all seven hats
    python check.py quick Ponytail cap Cap      a fast look while drawing: style, kind of fit, hat
    python check.py measure Ponytail            hair through hats, hats into heads, open edges, loose bits

Pictures go to $CHECK, or $S/check. The finished pieces are kept there too, until the script that made them changes.
"""
import hashlib, os, pickle, sys
import numpy as np

ART = os.path.dirname(os.path.abspath(__file__))
OUT = os.environ.get("CHECK", f"{os.environ['S']}/check")
HAIR = ["Buzz", "Crop", "Undercut", "SidePart", "Messy", "Curls", "Afro", "Waves", "Bun", "Ponytail", "BoxBraids", "TwinBraids"]
FIT = {"Cap": "cap", "SkateLid": "lid", "Aero": "lid", "FullFace": "lid"}  # as in shared/Catalog; "hat" for the rest
ROWS = {"BoxBraids"}  # styles that are many rows with skin between: there a loose bit is one without roots in the skin
SEEN = {("Curls", False), ("Curls", True), ("Messy", False)}  # styles, bare or under a hat, whose hidden faces were left out: there an open edge only counts where one looks through it
HATS = ["Cap", "CapBack", "Beanie", "Bucket", "SkateLid", "Aero", "FullFace"]


def key(*files):
    d = hashlib.md5()
    for f in files:
        d.update(open(f"{ART}/{f}.py", "rb").read())
    return d.hexdigest()[:10]


def kept(name, make, *files):
    at = f"{OUT}/kept/{name}-{key(*files)}.pkl"
    if not os.path.exists(at):
        os.makedirs(os.path.dirname(at), exist_ok=True)
        got = make()
        pickle.dump(got, open(at, "wb"))
    return pickle.load(open(at, "rb"))


def hair(name):
    import hair as h, styles
    own = "styles_" + styles.FILES.get(name, "")
    return kept(name, lambda: h.hair(name), "hair", "tress", "styles", *([own] if os.path.exists(f"{ART}/{own}.py") else []))


def cut(name, worn=None):
    """The pieces of a style that show with this hat, chosen the way client/Tailor does."""
    parts = hair(name)
    way = FIT.get(worn, "hat") if worn else "open"
    if way not in {p.opts["when"] for p in parts}:
        way = "hat"
    parts = [p for p in parts if p.opts.get("map") != "wisps"]  # nothing but a picture: it has no thickness, and Blender would show it as plates
    return [p for p in parts if p.opts["when"] == way or p.opts["when"] == "nape" and way == "lid" and worn != "FullFace"]


def hat(name):
    import hats
    return kept("hat" + name, lambda: hats.fin(hats.ALL[name]()), "hats")


VIEWS = [("front", 0, .1), ("left 3/4", 42, .5), ("left", 90, .1), ("rear 3/4", 140, .6), ("rear", 180, .2), ("right", -90, .1), ("right 3/4", -42, .5), ("top", 180, 7.6)]
DYES = {"main": "3E5C76", "second": "C9A227", "third": "2B2E33"}


def eye(a, up, dist, to):
    a = np.radians(a)
    return tuple(np.array(to) + [-np.sin(a) * dist, up, -np.cos(a) * dist])


def fitted(parts, face):
    """The hair moved in to this head's neck."""
    import copy, hair as h
    out = []
    for p in parts:
        q = copy.copy(p)
        at = np.array([p.opts["pivot"]]) if p.opts.get("pivot") else None  # what hangs from a point moves with it
        if p.opts.get("near"):  # clipped hair: its shade says how much skin shows, and it follows the head all over
            import heads as H, studio as st
            d, lin = H.dyes(face), lambda c: (np.asarray(c, float) / 255) ** 2.2
            skin, dye = (np.array(H.rgb(d[k]), float) for k in ("skin", "hair"))
            q.levels = [lev and (h.neared(lev[0], face), *lev[1:3], lin(skin + (dye - skin) * lev[3][:, 1:2]) * lev[3][:, :1] ** 2.2 / lin(dye), *lev[4:]) for lev in p.levels]
            out.append(q)
            continue
        q.levels = [lev and (lev[0] + (h.slimmed(at, face) - at) if at is not None else h.slimmed(lev[0], face), *lev[1:]) for lev in p.levels]
        out.append(q)
    return out

def head(face, who, worn=None, level=0, body=True):
    import human as h, studio as st, heads as H
    st.clear()
    floor = st.lights()
    floor.location = (0, 2.4, 0)
    d = {**H.dyes(face), **DYES}
    H.stand(H.made(face), d, 0, level)
    H.stand(fitted(cut(who, worn), face) if who else [], d, 0, level)
    if worn:
        H.stand([p for p in hat(worn)], d, 0, level)
    if body:
        import garments as g
        F = g.form()
        keep = [q for q in h.body_faces() if not H.NECK_CUT(F.v[q].mean(0) - [0, .05, 0])[0] and F.v[q][:, 1].min() > 3.6 and abs(F.v[q][:, 0]).max() < 1.25]
        st.paint(st.mesh("body", F.v[:13380] + F.n[:13380] * .09 * H.step(4.95 - F.v[:13380, 1:2], 0, .1), keep), (150, 160, 150), .9)


def label(im, text):
    from PIL import ImageDraw
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, 8 + 6 * len(text), 15], fill=(20, 22, 26))
    d.text((4, 2), text, fill=(240, 240, 240))
    return im


def shots(tag, views, size=(360, 400), samples=8, zoom=128, at=(0, 5.42, -.1), dist=7.2):
    from PIL import Image
    import studio as st
    ims = []
    for name, a, up in views:
        p = f"{OUT}/{tag}.{len(ims)}.png"
        st.shoot(p, eye(a, up, dist if name != "top" else 1.2, at), at, *size, zoom, samples)
        ims.append(label(Image.open(p).convert("RGB"), name))
        os.remove(p)
    return ims


def game(name, tag):
    """The way it is seen in play: from behind and above, a dozen studs off."""
    from PIL import Image
    import studio as st
    p = f"{OUT}/g{name}{tag}.png"
    st.shoot(p, (2.6, 8.4, 9.2), (0, 5.4, -.1), 420, 460, 105, 8)
    im = label(Image.open(p).convert("RGB"), "in play")
    os.remove(p)
    return im


def paste(ims, cols, path):
    from PIL import Image
    w, h = ims[0].size
    out = Image.new("RGB", (w * cols, h * -(-len(ims) // cols)))
    for k, im in enumerate(ims):
        out.paste(im, (k % cols * w, k // cols * h))
    out.save(path)
    print(path)


def bare(name, level=0):
    import hair as h
    head(h.SUITS.get(name, "Face1"), name, level=level)
    paste(shots("t" + name, VIEWS), 4, f"{OUT}/bare_{name}{'_far' if level else ''}.png")


def welded(v, f):
    """The mesh with points that share a place made one."""
    _, ids, inv = np.unique(np.round(v * 4000).astype(np.int64), axis=0, return_index=True, return_inverse=True)
    f = inv.ravel()[f]
    return v[ids], f[(f[:, 0] != f[:, 1]) & (f[:, 1] != f[:, 2]) & (f[:, 2] != f[:, 0])]


def looked_into(v, f, others, many=6000, seed=1):
    """How much of what one sees of a mesh from outside is the back of a face, which the game does not draw: a share of
    the places that catch the eye from anywhere but below the feet. others: what else is in the way."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    vs, fs, base = [], [], 0
    for a, b in [(v, f), *others]:
        vs += np.asarray(a).tolist()
        fs += (np.asarray(b) + base).tolist()
        base += len(a)
    tree = BVHTree.FromPolygons(vs, fs)
    rng = np.random.default_rng(seed)
    d = rng.normal(size=(many, 3))
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    d[:, 1] = np.where(d[:, 1] < -.7, -d[:, 1], d[:, 1])
    aim = v[f[rng.integers(len(f), size=many)]].mean(1)
    seen, back = 0, []
    for x, w in zip(aim, d):
        at, n, i, _ = tree.ray_cast(Vector(x + w * 3), Vector(-w), 4)
        if at is not None and i < len(f):
            seen += 1
            if n.dot(Vector(w)) < -.02:
                back.append(np.array(at))
    return len(back) / max(seen, 1), back


def measure(name, hats=HATS):
    """What a picture may hide. Every number in the last column has to be nought."""
    import hair as h, human
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    bad = 0

    def say(where, what, count, note=""):
        nonlocal bad
        if count:
            bad += 1
            print(f"  BAD {name:11}{where:10}{what}: {count} {note}", flush=True)

    for worn in [None, *hats]:
        where = worn or "bare"
        lid = None
        if worn:
            v, f, o = [], [], 0
            for p in hat(worn):
                v.append(p.levels[0][0])
                f.append(p.levels[0][1] + o)
                o += len(v[-1])
            v = np.concatenate(v)
            lidded = v, np.concatenate(f)
            lid = BVHTree.FromPolygons(v.tolist(), lidded[1].tolist())
        parts = cut(name, worn)
        long_ = [p.levels[0] for p in parts if p.role == "hair" and not p.opts.get("near") and not p.opts.get("name")]
        for p in parts:
            who = p.opts.get("name", "hair")
            for level, lev in enumerate(p.levels):
                if lev is None:
                    continue
                v, f = welded(lev[0], lev[1])
                e = np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), 1)
                e, many = np.unique(e, axis=0, return_counts=True)
                rim = human.above_hat(v)
                if p.role == "hair" and level == 0:
                    edge = e[many == 1]
                    if who == "hair":  # an edge that is buried in the skin is where hair grows out of it
                        edge = edge[h.scalp().near_gap(v)[0][edge].max(1) > -.02]
                    if worn and who == "hair":  # hair was left out where the hat hides it: only there may it be open
                        edge = edge[rim[edge].min(1) < .03]
                    if p.opts.get("near"):  # clipped hair may end under longer hair, if that covers all of its edge
                        over = [BVHTree.FromPolygons(l[0].tolist(), l[1].tolist()) for l in long_]
                        ways = [(Vector(x), Vector((x - h.CORE) / np.linalg.norm(x - h.CORE))) for x in v[edge].mean(1)]
                        edge = edge[[not any(o.ray_cast(x + w * .001, w, .5)[0] for o in over) for x, w in ways]] if len(edge) else edge
                    if (name, worn is not None) in SEEN:
                        share, back = looked_into(v, f, [(h.scalp().v, h.scalp().f)] + ([(lidded[0], lidded[1])] if worn else []))
                        print(f"      {where}: {share:.2%} of what one sees is the back of a face", flush=True)
                        edge = edge[:0]
                        say(where, f"{who}: looks through it, per mille", int(share * 1000) if share > .004 else 0, np.round(back[:3], 2).tolist())
                    say(where, f"{who}: open edges in sight", len(edge), v[edge[:3]].mean(1).round(2).tolist() if len(edge) else "")
                    say(where, f"{who}: edges with three faces", int((many > 2).sum()) if (many > 2).sum() > len(e) * .002 else 0)
                    import trimesh
                    body = trimesh.Trimesh(v, f, process=False).split(only_watertight=False)
                    if who == "hair" and worn is None:
                        free = [b for b in body if h.scalp().near_gap(np.array(b.vertices))[0].min() > -.02] if name in ROWS else body[1:]
                        if (name, worn is not None) in SEEN:  # many locks: loose is one that touches no other
                            own = [(np.array(b.vertices), np.array(b.faces)) for b in body] + [(h.scalp().v, h.scalp().f)]
                            trees = [BVHTree.FromPolygons(a.tolist(), b.tolist()) for a, b in own]
                            free = [k for k, (a, _) in enumerate(own[:-1]) if not any(t.find_nearest(Vector(p), .03)[0] for j, t in enumerate(trees) if j != k for p in a)]
                        say(where, "loose bits beside the hair", len(free))
                    size = np.linalg.norm(np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), axis=1)
                    say(where, f"{who}: faces of no size", int((size < 1e-7).sum()))
                if lid and level == 0:
                    if who == "hair":
                        # Hair outside a hat: from there one sees the hat between it and the skull
                        q = v[f].mean(1)
                        q = q[human.above_hat(q) > .01]
                        out = []
                        for x in q:
                            way = x - h.CORE
                            far = np.linalg.norm(way)
                            hit = lid.ray_cast(Vector(x), Vector(-way / far), far)
                            if hit[0] is not None and hit[3] > .012 and scalp_gap(hit[0]) > .004:
                                if lid.ray_cast(Vector(x), Vector(way / far), .6)[0] is None:
                                    out.append(x)
                        say(where, "hair through the hat, faces", len(out), np.round(out[:3], 2).tolist())
                    else:
                        met = lid.overlap(BVHTree.FromPolygons(v.tolist(), f.tolist()))
                        say(where, f"{who} cuts into the hat, faces", len({b for _, b in met}), v[f[sorted({b for _, b in met})[:3]]].mean(1).round(2).tolist() if met else "")
        if worn and name == HAIR[0]:  # the hat against the head itself, once
            v = np.concatenate([p.levels[0][0] for p in hat(worn)])
            v = v[human.above_hat(v) > -.02]
            d = np.array([scalp_gap(x) for x in v])
            say(worn, "points of the hat inside the head", int((d < -.006).sum()), f"deepest {d.min():.3f}")
    print(f"{name}: {'%d things to mend' % bad if bad else 'clean'}")
    return bad


def scalp_gap(x):
    import hair as h
    return h.scalp().near_gap(np.asarray(x, float)[None])[0][0]


def quick(name, fit="open", worn=None):
    """One quick look at a style that is being drawn, straight from styles.py."""
    import hair as h, studio as st, heads as H, styles
    parts = styles.build(name, [fit])
    st.clear()
    st.lights().location = (0, 2.4, 0)
    face = h.SUITS.get(name, "Face1")
    d = {**H.dyes(face), **DYES}
    H.stand(H.made(face) + fitted(parts, face) + (hat(worn) if worn else []), d, 0, 0)
    ims = shots(f"q{name}{worn or fit}", [VIEWS[k] for k in (0, 1, 2, 3, 4, 7)], (420, 460), 5)
    ims = ims[:5] + [game(name, worn or fit)] + ims[5:]
    paste(ims, 4, f"{OUT}/quick_{name}_{worn or fit}.png")


def worn(name, hats=HATS, level=0):
    import hair as h
    rows = []
    for w in hats:
        head(h.SUITS.get(name, "Face1"), name, w, level)
        ims = shots(f"w{name}{w}", [VIEWS[i] for i in (0, 1, 2, 3, 4)], (300, 330), 6)
        label(ims[0], w)
        rows += ims
    paste(rows, 5, f"{OUT}/worn_{name}.png")


if __name__ == "__main__":
    what, names = sys.argv[1], sys.argv[2:]
    os.makedirs(OUT, exist_ok=True)
    if what == "quick":
        sys.exit(quick(*names))
    if what == "measure":
        sys.exit(sum(measure(n) for n in names or HAIR) and 1)
    for n in names or HAIR:
        {"bare": bare, "worn": worn}[what](n)
