"""Makes the packs the game reads, src/client/Stock/*.luau, by name:

    python stock.py Hoodie Vulc Face3     these
    python stock.py all                   every one of them, and the frames they hang from

Each takes 10 to 40 seconds. Two or three of these can run side by side on different names.
"""
import os
import sys
import time
import studio as st
import make as mk

STOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../src/client/Stock")


def sewn(name):
    import bottoms, garments, tops
    make = next(getattr(m, name) for m in (tops, bottoms, garments) if hasattr(m, name))
    parts, F = make()
    checked = [p for p, *_ in parts if getattr(p, "woven", False)]
    parts = garments.finish(parts, F, body=name != "Skin")
    for p in checked:
        tops.checks(p)
    return parts


def shoe(name):
    import shoes
    return shoes.finish(shoes.ALL[name](), rays=22)


def hat(name):
    import hats
    return hats.fin(hats.whole(name))


def eyewear(name):
    import eyes
    return eyes.fin(eyes.ALL[name](), reach=.2)


def glove(name):
    import hands
    return hands.finish(hands.ALL[name](), reach=.3)


def bag(name):
    import bags
    kit = bags.ALL[name]()
    v, f, _ = bags.hoodie()
    return bags.finish(kit, [(v, f)], reach=.45, rays=20)


def pad(name):
    import pads
    return pads.finish(pads.ALL[name](), [], reach=.3, rays=20)


def head(name):
    import heads
    return heads.head(name)


def hair(name):
    import hair as m
    return m.pack(name)  # writes its own files, one for bare heads and one for under hats


ITEMS = [
    (sewn, "Skin Hoodie Tee Sweat Flannel Coach Denim Wind Fleece Gilet Shell Leathers Jeans Chinos Cargos Shorts Track Race"),
    (shoe, "Vulc Cup Slip Mid Race"), (hat, "Beanie Cap CapBack Bucket SkateLid FullFace Aero"), (eyewear, "Shades Sport Goggles"),
    (glove, "Slide Work Knit"), (pad, "Knees Full"), (bag, "Daypack HipBag Sling"),
    (head, "Face1 Face2 Face3 Face4 Face5 Face6 Face7 Face8"),
    (hair, "Crop SidePart Messy Curls Afro Buzz Undercut Ponytail Bun Waves BoxBraids TwinBraids Beard Moustache"),
]
MAKE = {}
for how, names in ITEMS:
    for name in names.split():
        MAKE["RaceLegs" if how is sewn and name == "Race" else name] = (how, name)

if __name__ == "__main__":
    names = sys.argv[1:]
    if names == ["all"]:
        import frames
        frames.write(frames.shaped())
        names = list(MAKE)
    for name in names:
        t = time.time()
        st.clear()
        how, inside = MAKE[name]
        parts = how(inside)
        if parts:
            mk.pack(name, parts, STOCK)
        print(name, "made in", round(time.time() - t, 1), flush=True)
