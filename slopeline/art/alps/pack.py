"""Packs models of the mountain world into src/client/Alps/<Name>.luau for the game to unpack.

A model has one or more variants; a variant has two to four levels of detail, near first; a
level is a list of pieces. Each piece is drawn in one Roblox material and one colour, and its
points carry shades: numbers that multiply that colour, 1 as plain.

    pack("Spruce", [variant, variant], reach=(90, 260, 700))
    variant = [level0, level1, level2];  level = [piece(...), ...]

Units are studs; +Y is up, -Z is the front, and y = 0 is where the thing meets the ground.
`reach`: how far away each level is still used, for something of scale 1. The last level goes
on as far as the game shows the thing at all.
"""
import base64, json, os, struct, sys
import numpy as np
import zstandard

ART = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ART)
import make as mk

OUT = os.path.join(ART, "../src/client/Alps")
MATERIALS = {"Rock", "Slate", "Basalt", "Granite", "Limestone", "Snow", "Ice", "Glacier", "Grass", "LeafyGrass", "Ground", "Mud", "Wood", "WoodPlanks", "Cobblestone", "Brick", "Concrete", "Plaster",
             "Metal", "CorrodedMetal", "DiamondPlate", "RoofShingles", "ClayRoofTiles", "Fabric", "Glass", "SmoothPlastic", "Neon", "Asphalt", "Pavement", "Pebble", "Marble", "Sand", "Rubber", "Leather"}


def piece(v, f, n=None, tone=1.0, color="FFFFFF", mat="SmoothPlastic", uv=None, skin=None, snowy=None, role=None, flex=0.0, rate=1.0, alpha=0.0, soft=True):
    """v: points. f: triangles. n: normals (worked out when left out; soft=False gives flat faces).
    tone: a number, one per point, or an rgb row per point, about .3 to 1. color: hex, the lightest it gets.
    uv: per point, only with `skin`, the name of a map in client/Paint; `snowy` is the map used where it snows.
    role: name of the server's stand-in part to take colour and material from instead.
    flex, rate: how far and how fast wind bends it. alpha: see-through share, for glass."""
    v, f = np.asarray(v, float), np.asarray(f, int)
    assert mat in MATERIALS, mat
    tone = np.asarray(tone, float)
    if tone.ndim == 0:
        tone = np.full(len(v), float(tone))
    if not soft:
        tone = tone[f.ravel()]
        uv = None if uv is None else np.asarray(uv)[f.ravel()]
        v, f, n = v[f.ravel()], np.arange(f.size).reshape(-1, 3), None
    if n is None:
        n = mk.normals(v, f)
    ids, inv = np.unique(f.ravel(), return_inverse=True)  # only what is used
    f = inv.reshape(-1, 3)
    v, n, tone, uv = v[ids], np.asarray(n, float)[ids], tone[ids], None if uv is None else np.asarray(uv, float)[ids]
    return dict(v=v, f=f, n=n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9), tone=tone, uv=uv,
                meta={k: x for k, x in dict(color=color, mat=mat, skin=skin, snowy=snowy, role=role, flex=flex, rate=rate, alpha=alpha).items() if x})


def join(pieces):
    """Several pieces of the same look as one: fewer things to draw."""
    out, base = {"v": [], "f": [], "n": [], "tone": [], "uv": []}, 0
    for p in pieces:
        out["v"].append(p["v"]), out["n"].append(p["n"]), out["f"].append(p["f"] + base)
        t = p["tone"]
        out["tone"].append(t if t.ndim > 1 else np.repeat(t[:, None], 3, 1))
        if p["uv"] is not None:
            out["uv"].append(p["uv"])
        base += len(p["v"])
    return dict(v=np.concatenate(out["v"]), f=np.concatenate(out["f"]), n=np.concatenate(out["n"]), tone=np.concatenate(out["tone"]),
                uv=np.concatenate(out["uv"]) if out["uv"] else None, meta=pieces[0]["meta"])


def merge(pieces):
    """Joins every set of pieces that would be drawn alike."""
    groups = {}
    for p in pieces:
        groups.setdefault(json.dumps(p["meta"], sort_keys=True), []).append(p)
    return [join(g) if len(g) > 1 else g[0] for g in groups.values()]


def tris(level):
    return sum(len(p["f"]) for p in level)


def pack(name, variants, reach=(110, 420), folder=OUT, by="", **extra):
    """Writes the module. extra goes into the item as it is."""
    blob, head = bytearray(), []
    for variant in variants:
        assert len(variant) == len(reach), f"{name}: {len(variant)} levels but {len(reach)} distances"
        levels = []
        for level in variant:
            row = []
            for p in merge(level):
                f = mk.stroll(p["f"])
                ids, inv = np.unique(f.ravel(), return_inverse=True)
                order, seq = np.full(len(ids), -1), []
                for i in inv:
                    if order[i] < 0:
                        order[i] = len(seq)
                        seq.append(i)
                ids, f = ids[seq], order[inv]
                v, n, tone = p["v"][ids], p["n"][ids], p["tone"][ids]
                assert len(v) < 60000 and len(f) // 3 <= 20000, f"{name}: too big for one mesh, {len(f) // 3} triangles"
                low, size = v.min(0), np.maximum(np.ptp(v, 0), 1e-4)
                unit = max(size.max() / 16000, 1 / 512)
                if tone.ndim > 1 and np.allclose(tone, tone[:, :1], atol=1 / 90):
                    tone = tone[:, 0]
                t8 = np.clip(np.round(tone.reshape(len(v), -1) * 200), 0, 255).astype(np.int64)
                top = np.maximum.accumulate(f) + 1
                back = np.r_[0, top[:-1]] - f
                meta = {**p["meta"], "points": len(v), "faces": len(f) // 3, "tones": t8.shape[1], "low": [round(float(x), 4) for x in low], "unit": round(float(unit), 8)}
                blob += mk.planes(np.round((v - low) / unit).astype(np.int64)) + mk.bytes_of(mk.oct8(n)) + mk.bytes_of(t8)
                if p["uv"] is not None:
                    uv = p["uv"][ids]
                    lo, span = uv.min(0), max(float(np.ptp(uv, 0).max()), 1e-6)
                    meta["uv"] = [round(float(lo[0]), 5), round(float(lo[1]), 5), span / 30000]
                    blob += mk.planes(np.round((uv - lo) / span * 30000).astype(np.int64))
                blob += (back & 255).astype(np.uint8).tobytes() + (back >> 8).astype(np.uint8).tobytes()
                row.append(meta)
            levels.append(row)
        head.append(levels)
    meta = json.dumps({"variants": head, "reach": list(reach), **extra}, separators=(",", ":")).encode()
    raw = struct.pack("<I", len(meta)) + meta + bytes(blob)
    text = base64.b64encode(zstandard.ZstdCompressor(level=19).compress(raw)).decode()
    assert len(text) < 190000, f"{name}: {len(text)} characters is more than one script may hold; split it"
    os.makedirs(folder, exist_ok=True)
    with open(f"{folder}/{name}.luau", "w") as out:
        out.write(f'-- Made by art/alps/{by or os.path.basename(sys.argv[0])}. Do not edit.\nreturn "{text}"\n')
    print(f"{name}: {len(variants)} variants, " + " / ".join(str(max(tris(v[k]) for v in variants)) for k in range(len(variants[0]))) + f" triangles, {len(text) // 1024} KB", flush=True)
