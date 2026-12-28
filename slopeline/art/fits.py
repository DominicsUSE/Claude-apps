"""How bags press into clothes: writes src/client/Stock/Fits.luau.

For each bag, points along its underside: where it is, which way is out, and how far cloth may
stick out there. The game pushes any top it is worn over back to that (see Stock). Run it again
after changing a bag.
"""
import numpy as np
import studio as st
import bags

CELL = .085


def underside(name):
    st.clear()
    kit, T = bags.ALL[name](), bags.torso()
    q = np.concatenate([np.r_[p.v, p.v[np.asarray(p.f)].mean(1)] for p in kit])
    d = T(q)
    q, d = q[np.abs(d) < .4], d[np.abs(d) < .4]
    n = bags.grad(T, q, .03)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    foot = q - n * d[:, None]  # the spot on the clothes right under it
    spots = {}
    for k, key in enumerate(map(tuple, np.floor(foot / CELL).astype(int))):
        if key not in spots or d[k] < d[spots[key]]:
            spots[key] = k
    k = np.array(sorted(spots.values()))
    return np.c_[foot[k], n[k], np.minimum(d[k], .12)]


if __name__ == "__main__":
    out = ["-- Made by art/fits.py. Do not edit.", "-- Points under each bag: where (3), which way is out (3), how far cloth may stick out there.", "return {"]
    for name in bags.ALL:
        rows = underside(name)
        print(name, len(rows), "points,", rows[:, 6].min().round(3), "to", rows[:, 6].max().round(3))
        out.append(f"\t{name} = {{ " + ", ".join(f"{x:.3f}".rstrip("0").rstrip(".") for x in rows.ravel()) + " },")
    open("../src/client/Stock/Fits.luau", "w").write("\n".join(out + ["}", ""]))
