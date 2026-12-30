"""Pictures of models before they are packed.

    show([variant, variant], "/tmp/spruce.png", views=(20, 140), size=(500, 700))

One row per variant and level, one column per view. Pieces with a `skin` are drawn with the
picture `maps[skin]` (a PNG with alpha) when it is given, else in their plain colour.
"""
import os, sys
import numpy as np
import bpy

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import studio as st

ROUGH = {"Snow": .9, "Metal": .4, "Glass": .1, "Ice": .2, "SmoothPlastic": .5}


def put(level, at=(0, 0, 0), maps=None):
    for p in level:
        m = p["meta"]
        o = st.mesh(m["mat"], p["v"] + np.array(at), p["f"])
        o.data.normals_split_custom_set_from_vertices(p["n"].tolist())
        c = m.get("color", "FFFFFF")
        st.paint(o, tuple(int(c[k:k + 2], 16) for k in (0, 2, 4)), ROUGH.get(m["mat"], .85), np.minimum(p["tone"], 1), metal=.7 if m["mat"] == "Metal" else 0)
        if maps and m.get("skin") in maps and p["uv"] is not None:
            uv = o.data.uv_layers.new(name="uv")
            corners = np.zeros(len(o.data.loops), int)
            o.data.loops.foreach_get("vertex_index", corners)
            flip = p["uv"][corners] * [1, -1] + [0, 1]
            uv.data.foreach_set("uv", flip.astype(np.float32).ravel())
            t = o.data.materials[0].node_tree
            tex = t.nodes.new("ShaderNodeTexImage")
            tex.image = bpy.data.images.load(maps[m["skin"]], check_existing=True)
            b = t.nodes["Principled BSDF"]
            t.links.new(tex.outputs[0], b.inputs["Base Color"])
            t.links.new(tex.outputs[1], b.inputs["Alpha"])


def show(variants, path, views=(25, 115, 205), up=.18, size=(480, 480), levels=None, maps=None, samples=10, lens=70, room=1.0, eyes=None):
    """views: degrees round it, 0 the front. up: eye height as a share of the distance.
    room: more is further back. eyes: own [(eye, target)] in place of views."""
    from PIL import Image
    rows = []
    for variant in variants:
        for k, level in enumerate(variant):
            if levels is not None and k not in levels:
                continue
            st.clear()
            floor = st.lights()
            put(level, maps=maps)
            v = np.concatenate([p["v"] for p in level])
            low, high = v.min(0), v.max(0)
            mid, r = (low + high) / 2, np.linalg.norm(high - low) / 2
            floor.location = (0, min(low[1], 0), 0)
            s = max(r / 3, 1)
            for o in bpy.data.objects:  # the lamps were set for something a person tall
                if o.type == "LIGHT":
                    o.location = o.location * s
                    o.data.energy *= s * s
                    o.data.size *= s
            floor.scale = (s * 3,) * 3
            d = r * 2.35 * room * lens / 70 * 1.6
            shots = [(tuple(e), tuple(t), lens) for e, t in eyes] if eyes else [((mid[0] - np.sin(np.radians(a)) * d, mid[1] + d * up, mid[2] - np.cos(np.radians(a)) * d), tuple(mid), lens) for a in views]
            rows.append(f"{path}.{len(rows)}.png")
            bpy.context.scene.render.film_transparent = False
            st.sheet(rows[-1], shots, *size, samples=samples)
    ims = [Image.open(r).convert("RGB") for r in rows]
    out = Image.new("RGB", (max(i.width for i in ims), sum(i.height for i in ims)))
    y = 0
    for r, im in zip(rows, ims):
        out.paste(im, (0, y))
        y += im.height
        os.remove(r)
    out.save(path)
    print(path, flush=True)
