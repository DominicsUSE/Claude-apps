"""Looks at every hairstyle from every side, bare and under every hat, the way an art lead would.

    python check.py bare Ponytail Curls         front, rear, sides, three-quarters, top, game camera
    python check.py worn Ponytail               the same head under all seven hats
    python check.py quick Ponytail cap Cap      a fast look while drawing: style, kind of fit, hat
    python check.py measure                     hair through hats, hats into heads, open edges, loose bits

Pictures go to $S/check. The finished pieces are kept there too, until the script that made them changes.
"""
import hashlib, os, pickle, sys
import numpy as np

ART = os.path.dirname(os.path.abspath(__file__))
OUT = os.environ.get("CHECK", f"{os.environ['S']}/check")
HAIR = ["Buzz", "Crop", "Undercut", "SidePart", "Messy", "Curls", "Afro", "Waves", "Bun", "Ponytail", "BoxBraids", "TwinBraids"]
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
    import hair as h
    return kept(name, lambda: h.hair(name), "hair", "tress", "styles")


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
        at = np.array([p.opts["pivot"]]) if p.opts.get("name") else None  # what hangs from a point moves with it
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
    H.stand(fitted([p for p in hair(who) if p.opts["when"] == ("hat" if worn else "open")], face) if who else [], d, 0, level)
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


def quick(name, fit="open", worn=None):
    """One quick look at a style that is being drawn, straight from styles.py."""
    import hair as h, studio as st, heads as H, styles
    parts = styles.build(name, [fit])
    st.clear()
    st.lights().location = (0, 2.4, 0)
    face = h.SUITS.get(name, "Face1")
    d = {**H.dyes(face), **DYES}
    H.stand(H.made(face) + fitted(parts, face) + (hat(worn) if worn else []), d, 0, 0)
    ims = shots(f"q{name}{worn or fit}", [VIEWS[k] for k in (0, 1, 2, 3, 4, 7)], (420, 460), 6)
    paste(ims, 3, f"{OUT}/quick_{name}_{worn or fit}.png")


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
    for n in names or HAIR:
        {"bare": bare, "worn": worn}[what](n)
