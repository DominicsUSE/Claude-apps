"""The mountains round the alpine course, as one piece of country.

The road only shapes the land a couple of hundred studs either side of it (src/shared/Land.luau).
Everything beyond is made here: crests and valleys are laid out by hand so that each part of the
ride has something to look at, water and frost then carve them, and snow, wood and scree settle
where they would. The result is cut into tiles that join without a seam, fine where a rider can
see them close and coarse where nobody can, and packed as src/client/Alps/Massif*.luau. The
plain stand-ins for Low graphics are cut from the same country and written into Horizon.luau.

    python peaks.py [stage]     shape, skin, sight, mesh: run from that stage on, the ones before from their files
"""
import glob, os, subprocess, sys, time
import numpy as np
from numba import njit, prange
from scipy import ndimage as nd, sparse
from scipy.sparse.linalg import spsolve
import scipy.sparse.csgraph

HERE = os.path.dirname(os.path.abspath(__file__))
GAME = os.path.normpath(os.path.join(HERE, "../.."))
WORK = os.environ.get("ALPS_WORK", os.path.join("/tmp", "alps_peaks"))
STEP = 12.0  # studs between points of the country
X0, Z0, NX, NZ = -10400.0, -8800.0, 705, 1321
SUN = np.array([.809, .509, .294])  # morning, from the east and a little behind the rider

# x, z, height. The road runs from (-6000, 4200) at 1500 to (-5970, -4400) at 484, towards -Z.
CRESTS = {
    # Pale limestone in a long wall across the valley from the pass village and the high wood.
    "chain": [(-7100, 6700, 1700), (-7900, 5700, 1880), (-8250, 4900, 1980), (-8330, 4350, 1840), (-8420, 3800, 2060), (-8300, 3250, 1890), (-8500, 2700, 2010), (-8430, 2150, 1800), (-8650, 1550, 1720), (-8350, 1000, 1610)],
    # A broad dome under snow over the larch wood.
    "dome": [(-8350, 1000, 1610), (-7980, 620, 1760), (-7700, 330, 1770), (-7820, -120, 1640), (-8250, -650, 1420), (-8700, -1350, 1500)],
    "far west": [(-8700, -1350, 1500), (-8950, -2100, 1640), (-8750, -2800, 1520), (-8800, -3500, 1400), (-8350, -4000, 1380)],
    # The Weisskogel: the landmark. A long shoulder to the south, the summit, a steep north side.
    "white": [(-8350, -4000, 1380), (-7980, -4180, 1500), (-7830, -4480, 1530), (-7860, -4800, 1700), (-7800, -5050, 1800), (-7700, -5330, 1600), (-7560, -5800, 1290), (-7250, -6350, 1130), (-6850, -6900, 1210)],
    "north": [(-6850, -6900, 1210), (-6250, -7300, 1390), (-5700, -7450, 1290), (-5150, -7550, 1450), (-4650, -7250, 1240), (-4100, -6900, 1160), (-3500, -6300, 1210)],
    "east wood": [(-3500, -6300, 1210), (-3350, -5400, 1080), (-3150, -4600, 1190), (-3300, -3800, 1060), (-3150, -3100, 1150)],
    # A dark horn over the gorge, against the morning light.
    "horn": [(-3150, -3100, 1150), (-3420, -2550, 1330), (-3600, -2150, 1720), (-3680, -2000, 1840), (-3640, -1820, 1700), (-3480, -1350, 1400), (-3300, -800, 1290)],
    "east": [(-3300, -800, 1290), (-3380, -200, 1440), (-3700, 350, 1690), (-3620, 850, 1560), (-3860, 1350, 1810), (-4000, 1850, 1640), (-4350, 2350, 1600), (-4600, 2850, 1880), (-4750, 3350, 2010), (-4900, 3900, 1900), (-5050, 4600, 1950), (-5500, 5400, 1830), (-6200, 6200, 1900), (-7100, 6700, 1700)],
    # Arms that come down from the crests towards the valleys.
    "chain arm 1": [(-8420, 3800, 2060), (-8050, 3700, 1560), (-7750, 3780, 1230)],
    "chain arm 2": [(-8500, 2700, 2010), (-8100, 2620, 1520), (-7800, 2450, 1250)],
    "chain arm 3": [(-8250, 4900, 1980), (-7850, 4750, 1500), (-7600, 4800, 1260)],
    "dome east": [(-7700, 330, 1770), (-7250, 420, 1480), (-6900, 560, 1330)],
    "dome south": [(-7820, -120, 1640), (-7400, -420, 1180), (-7050, -560, 900)],
    "white shoulder": [(-7850, -4640, 1600), (-7620, -4490, 1520), (-7380, -4330, 1360), (-7200, -4150, 1080), (-7060, -3960, 700)],
    "white east": [(-7800, -5050, 1800), (-7560, -5110, 1590), (-7360, -5080, 1430), (-7140, -4980, 1080), (-6950, -4880, 680)],
    "white north": [(-7560, -5800, 1290), (-7200, -5780, 980), (-6850, -5850, 720)],
    "horn west": [(-3680, -2000, 1840), (-3930, -1960, 1420), (-4180, -1990, 1130), (-4450, -1900, 900)],
    "horn south": [(-3640, -1820, 1700), (-3860, -1560, 1240), (-4080, -1300, 960)],
    "horn north": [(-3600, -2150, 1720), (-3850, -2500, 1210), (-4080, -2820, 840)],
    "east arm 1": [(-3700, 350, 1690), (-4050, 260, 1280), (-4300, 120, 1010)],
    "east arm 2": [(-3860, 1350, 1810), (-4250, 1150, 1400), (-4500, 1080, 1130)],
    "kettle": [(-4750, 3350, 2010), (-5150, 3250, 1850)],
    "kettle south": [(-4600, 2850, 1880), (-5000, 2550, 1620), (-5450, 2350, 1420)],
    "quarry arm": [(-5400, 100, 1330), (-5200, -330, 1220), (-4990, -720, 1020)],
    "quarry hill": [(-5760, 120, 1330), (-5560, 260, 1370), (-5330, 330, 1250), (-5100, 260, 1060)],
    "bend hill": [(-5880, -2280, 880), (-5980, -2620, 1010), (-6080, -3050, 1110), (-6190, -3500, 1130), (-6320, -3920, 940), (-6450, -4200, 680)],
    "east foot 1": [(-3150, -3100, 1150), (-3700, -3250, 890), (-4300, -3300, 640)],
    "east foot 2": [(-3150, -4600, 1190), (-3800, -4550, 880), (-4500, -4500, 600)],
    "north arm": [(-5150, -7550, 1450), (-5250, -6950, 960), (-5350, -6450, 640)],
    "west foot": [(-8950, -2100, 1640), (-8350, -2150, 1210), (-7850, -2250, 860)],
    "west foot 2": [(-8700, -1350, 1500), (-8150, -1300, 1120), (-7700, -1400, 850)],
}
STREAMS = {
    "west": [(-7450, 1250, 1130), (-7350, 1900, 1000), (-7280, 2700, 930), (-7200, 3600, 870), (-7050, 4500, 800), (-6750, 5600, 700), (-6500, 7000, 600)],
    "kettle": [(-5700, 1650, 1060), (-5250, 1350, 1000), (-4850, 900, 930), (-4720, 300, 875), (-4600, -300, 840), (-4480, -780, 812), (-4540, -1170, 787), (-4770, -1400, 765)],
    "gorge": [(-5520, -1250, 545), (-6000, -1420, 510), (-6500, -1700, 480), (-6880, -2300, 445), (-7000, -3000, 405), (-6880, -3700, 372), (-6780, -4350, 345), (-6600, -5000, 325), (-6350, -5700, 300), (-6000, -6300, 280), (-5400, -6100, 270), (-4600, -5700, 240)],
    "meadow": [(-4750, -2450, 640), (-4780, -2900, 470), (-4900, -3500, 390), (-5150, -4300, 350), (-5400, -5100, 320), (-5750, -5800, 296), (-6000, -6300, 280)],
    "gallery": [(-6750, 100, 900), (-6640, -500, 700), (-6550, -1100, 560), (-6500, -1700, 480)],
    "out west": [(-7700, -900, 900), (-7450, -1400, 640), (-7150, -1950, 490), (-6880, -2300, 445)],
}


def grid():
    return np.meshgrid(X0 + np.arange(NX) * STEP, Z0 + np.arange(NZ) * STEP, indexing="ij")


# Ice: the middle of each glacier, how high its surface stands and how far it reaches to either side.
ICE = {
    "white": [(-7700, -4870, 1500, 110), (-7590, -4810, 1400, 170), (-7450, -4730, 1270, 170), (-7320, -4650, 1110, 120), (-7220, -4580, 950, 80), (-7130, -4520, 820, 45)],
    "dome": [(-7640, 380, 1735, 230), (-7470, 240, 1640, 230), (-7320, 120, 1500, 170), (-7210, 30, 1370, 110), (-7130, -40, 1260, 50)],
    "horn": [(-3790, -2130, 1500, 70), (-3880, -2210, 1390, 95), (-3970, -2280, 1260, 80), (-4040, -2330, 1150, 40)],
}


# ---------------------------------------------------------------- the land by the road

SAMPLE = """
local fs, process = require("@lune/fs"), require("@lune/process")
local L = require("%s/tests/loader")
local a = process.args
local course = L.require(a[1] .. "/src/shared/Courses").get("Alpine")
local Land = L.require(a[1] .. "/src/shared/Land")
local ground = Land.forCourse(course, Land.Styles.Alpine)
local x0, z0, nx, nz, step = tonumber(a[3]), tonumber(a[4]), tonumber(a[5]), tonumber(a[6]), tonumber(a[7])
local b = buffer.create(nx * nz * 8)
for i = 0, nx - 1 do
	for j = 0, nz - 1 do
		local h, edge = ground(x0 + i * step, z0 + j * step)
		buffer.writef32(b, (i * nz + j) * 8, math.max(h, -1e5))
		buffer.writef32(b, (i * nz + j) * 8 + 4, math.min(edge, 1e5))
	end
end
fs.writeFile(a[2], b)
local road = {}
for i = 1, course.n, 5 do
	local p = course.main.P[i]
	table.insert(road, string.format("%%.1f %%.1f %%.1f", p.X, p.Y, p.Z))
end
fs.writeFile(a[2] .. ".road", table.concat(road, "\\n"))
"""


def land():
    """Height of the game's own land on our grid, how far that is from the road, and the road."""
    script, out = os.path.join(WORK, "sample.luau"), os.path.join(WORK, "land.bin")
    with open(script, "w") as f:
        f.write(SAMPLE % os.path.relpath(GAME, WORK))
    subprocess.run(["lune", "run", script, GAME, out, str(X0), str(Z0), str(NX), str(NZ), str(STEP)], check=True)
    b = np.fromfile(out, "<f4").reshape(NX, NZ, 2)
    return b[..., 0].astype(float), b[..., 1].astype(float), np.loadtxt(out + ".road")


# ---------------------------------------------------------------- noise

@njit(cache=True)
def _grad(i, j, seed):
    h = (i * 374761393 + j * 668265263 + seed * 974711) & 0x7fffffff
    h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
    a = (h ^ (h >> 16)) % 4096 / 4096 * 6.283185307
    return np.cos(a), np.sin(a)


@njit(parallel=True, cache=True)
def perlin(x, z, seed):
    """Smooth noise, about -1 to 1, at arrays of places."""
    out = np.empty_like(x)
    fx, fz, fo = x.ravel(), z.ravel(), out.ravel()
    for k in prange(len(fx)):
        i, j = int(np.floor(fx[k])), int(np.floor(fz[k]))
        a, b = fx[k] - i, fz[k] - j
        u, v = a * a * a * (a * (a * 6 - 15) + 10), b * b * b * (b * (b * 6 - 15) + 10)
        g = _grad(i, j, seed); p = g[0] * a + g[1] * b
        g = _grad(i + 1, j, seed); q = g[0] * (a - 1) + g[1] * b
        g = _grad(i, j + 1, seed); r = g[0] * a + g[1] * (b - 1)
        g = _grad(i + 1, j + 1, seed); s = g[0] * (a - 1) + g[1] * (b - 1)
        fo[k] = ((p + (q - p) * u) * (1 - v) + (r + (s - r) * u) * v) * 1.5
    return out


def fbm(x, z, size, seed, octaves=4, gain=.5):
    out, high, total = 0, 1, 0
    for k in range(octaves):
        f = 2.03 ** k / size
        out = out + perlin(x * f + k * 17.7, z * f - k * 9.2, seed + k) * high
        total += high
        high *= gain
    return out / total


def ridged(x, z, size, seed, octaves=5, gain=.5):
    """Sharp crests that carry their detail on top and leave the hollows calm, 0 to 1."""
    out, high, total, weight = 0, 1, 0, 1
    for k in range(octaves):
        f = 2.07 ** k / size
        fold = (1 - np.minimum(np.abs(perlin(x * f + k * 13.1, z * f - k * 5.3, seed + k)) * 1.7, 1)) ** 2 * weight
        out = out + fold * high
        total += high
        weight = np.minimum(fold * 2, 1)
        high *= gain
    return out / total


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- laying it out

def trace(lines, step):
    """Points every few studs along polylines: x, z, height, and which line."""
    out = []
    for k, line in enumerate(lines):
        p = np.array(line, float)
        for a, b in zip(p[:-1], p[1:]):
            n = max(int(np.hypot(*(b - a)[:2]) / step), 1)
            out.append(np.c_[a + (b - a) * np.linspace(0, 1, n, endpoint=False)[:, None], np.full(n, k)])
        out.append(np.r_[p[-1], k][None])
    return np.concatenate(out)


def envelope(near, edge):
    """A skin stretched over the crests, down into the valleys and onto the land by the road."""
    m = 4
    nx, nz = (NX - 1) // m + 1, (NZ - 1) // m + 1
    s = STEP * m
    fixed = np.full((nx, nz), np.nan)

    def pin(points, wander):
        x, z = points[:, 0], points[:, 1]
        x = x + fbm(x, z, 420, 71, 2) * wander
        z = z + fbm(x, z, 420, 83, 2) * wander
        i, j = np.round((x - X0) / s).astype(int), np.round((z - Z0) / s).astype(int)
        ok = (i >= 0) & (j >= 0) & (i < nx) & (j < nz)
        return i[ok], j[ok], points[ok, 2]
    for lines, wander in ((STREAMS, 90), (CRESTS, 70)):
        i, j, h = pin(trace(lines.values(), s * .6), wander)
        fixed[i, j] = h
    e, h = edge[::m, ::m], near[::m, ::m]
    by = (e < 226) & (h > -9e4)
    fixed[by] = h[by]
    clear = (e >= 226) & (e < 226 + s * 1.5)  # nothing pinned right against the road's land
    fixed[clear] = np.nan
    fixed[0], fixed[-1] = 900, 700
    fixed[:, 0], fixed[:, -1] = 500, 1100
    ids = np.arange(nx * nz).reshape(nx, nz)
    known = ~np.isnan(fixed)
    rows, cols, vals, rhs = [], [], [], np.where(known, fixed, 0).ravel()
    rows.append(ids[known]), cols.append(ids[known]), vals.append(np.ones(known.sum()))
    free = ~known
    count = np.zeros(free.sum())
    for a, b in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        i, j = np.nonzero(free)
        rows.append(ids[free]), cols.append(ids[i + a, j + b]), vals.append(np.full(len(i), -1.0))
        count += 1
    rows.append(ids[free]), cols.append(ids[free]), vals.append(count)
    A = sparse.csr_matrix((np.concatenate(vals), (np.concatenate(rows), np.concatenate(cols))), shape=(nx * nz,) * 2)
    out = spsolve(A.tocsc(), rhs).reshape(nx, nz)
    return np.clip(nd.zoom(out, (NX / nx, NZ / nz), order=1, grid_mode=False)[:NX, :NZ], 150, 2400)


# ---------------------------------------------------------------- water and frost

@njit(cache=True)
def drain(h, fixed, eps, seed):
    """Order in which water would fill the country from its outlets, and where each cell drains.
    A little chance in which way it takes keeps streams from running along the grid."""
    np.random.seed(seed)
    nx, nz = h.shape
    n = nx * nz
    H = h.ravel().copy()
    seen = np.zeros(n, np.uint8)
    rec = np.arange(n)
    order = np.empty(n, np.int64)
    heap_h, heap_i = np.empty(n + 1), np.empty(n + 1, np.int64)
    size = 0
    count = 0
    DI, DJ = (1, 1, 0, -1, -1, -1, 0, 1), (0, 1, 1, 1, 0, -1, -1, -1)
    for i in range(nx):
        for j in range(nz):
            if fixed[i, j] or i == 0 or j == 0 or i == nx - 1 or j == nz - 1:
                k = i * nz + j
                seen[k] = 1
                size += 1
                c = size
                while c > 1 and heap_h[c >> 1] > H[k]:
                    heap_h[c], heap_i[c] = heap_h[c >> 1], heap_i[c >> 1]
                    c >>= 1
                heap_h[c], heap_i[c] = H[k], k
    while size > 0:
        top, k = heap_h[1], heap_i[1]
        lh, li = heap_h[size], heap_i[size]
        size -= 1
        c = 1
        while True:
            d = c * 2
            if d > size:
                break
            if d < size and heap_h[d + 1] < heap_h[d]:
                d += 1
            if heap_h[d] >= lh:
                break
            heap_h[c], heap_i[c] = heap_h[d], heap_i[d]
            c = d
        heap_h[c], heap_i[c] = lh, li
        order[count] = k
        count += 1
        i, j = k // nz, k % nz
        for q in range(8):
            a, b = i + DI[q], j + DJ[q]
            if a < 0 or b < 0 or a >= nx or b >= nz:
                continue
            m = a * nz + b
            if seen[m]:
                continue
            seen[m] = 1
            rec[m] = k
            if H[m] <= top:
                H[m] = top + eps
            size += 1
            c = size
            while c > 1 and heap_h[c >> 1] > H[m]:
                heap_h[c], heap_i[c] = heap_h[c >> 1], heap_i[c >> 1]
                c >>= 1
            heap_h[c], heap_i[c] = H[m], m
    # Where the land really slopes, water takes the steepest way.
    for i in range(1, nx - 1):
        for j in range(1, nz - 1):
            k = i * nz + j
            if rec[k] == k:
                continue
            best, to = 0.0, rec[k]
            for q in range(8):
                m = (i + DI[q]) * nz + j + DJ[q]
                s = (H[k] - H[m]) * (0.70710678 if q % 2 else 1.0) * (0.55 + 0.9 * np.random.random())
                if s > best:
                    best, to = s, m
            rec[k] = to
    return order, rec, H.reshape(nx, nz)


@njit(cache=True)
def carve(h, target, hard, fixed, order, rec, step, K, m, hold):
    """One age of rivers: every cell cuts down towards the one it drains to, the more the more
    water passes, while the rock rises back towards its crest."""
    nx, nz = h.shape
    n = nx * nz
    H, T, R, F = h.ravel(), target.ravel(), hard.ravel(), fixed.ravel()
    A = np.ones(n)
    for c in range(n - 1, -1, -1):
        k = order[c]
        if rec[k] != k and not F[k]:
            A[rec[k]] += A[k]
    for c in range(n):
        k = order[c]
        r = rec[k]
        if r == k or F[k]:
            continue
        up = H[k] + (T[k] - H[k]) * hold
        far = step * (1.41421356 if (k // nz != r // nz and k % nz != r % nz) else 1.0)
        f = K * R[k] * (A[k] * step * step) ** m / far
        H[k] = (up + f * H[r]) / (1 + f) if up > H[r] else up
    return A.reshape(nx, nz)


@njit(cache=True)
def slump(h, limit, fixed, step, turns):
    """Anything steeper than its rock can stand comes down and lies at the foot."""
    nx, nz = h.shape
    moved = np.zeros((nx, nz))
    for t in range(turns):
        for ii in range(1, nx - 1):
            i = ii if t % 2 else nx - 1 - ii
            for jj in range(1, nz - 1):
                j = jj if (t // 2) % 2 else nz - 1 - jj
                worst, a, b = 0.0, 0, 0
                for di in (-1, 0, 1):
                    for dj in (-1, 0, 1):
                        if di or dj:
                            far = step * (1.41421356 if di and dj else 1.0)
                            over = h[i, j] - h[i + di, j + dj] - limit[i, j] * far
                            if over > worst:
                                worst, a, b = over, di, dj
                if worst > 0:
                    give = worst * 0.3
                    if not fixed[i, j]:
                        h[i, j] -= give
                        moved[i, j] -= give
                    if not fixed[i + a, j + b]:
                        h[i + a, j + b] += give
                        moved[i + a, j + b] += give
    return moved


def slope_of(h, step=STEP):
    gx, gz = np.gradient(h, step)
    return gx, gz, np.hypot(gx, gz)


def beds(h, x, z, n):
    """How strong the rock is at a height, 0 to 1: beds tens of studs thick, dipping to the east."""
    dip = h + x * .12 - z * .08 + n * 70
    return smooth(.5 + 1.1 * perlin(dip / 74, np.full_like(dip, 3.3), 7) + .35 * perlin(dip / 27, np.full_like(dip, 8.1), 9))


def ages(h, target, hard, rocky, fixed, x, z, n, step, turns, K, m, hold):
    """Rivers and rockfall by turns. Strong beds stand as cliffs, weak ones lie back as ledges."""
    for t in range(turns):
        order, rec, _ = drain(h, fixed, step * 1e-3, t + 1)
        area = carve(h, target, hard, fixed, order, rec, step, K, m, hold)
        soft = nd.gaussian_filter(h, 1.0)
        h += np.where(fixed, 0, (soft - h) * (1 - rocky) * .35)
        limit = mix1(.62 + .16 * hard, 1.1 + 1.5 * beds(h, x, z, n), rocky)
        slump(h, limit, fixed, step, 2)
    return area


def mix1(a, b, t):
    return a + (b - a) * t


def shape():
    near, edge, road = land()
    x, z = grid()
    fixed = (edge < 224) & (near > -9e4)
    target = envelope(near, edge)
    away = smooth((edge - 226) / 260)  # so that nothing here disagrees with the land by the road
    _, _, lean = slope_of(nd.gaussian_filter(target, 6))
    rough = ridged(x + fbm(x, z, 500, 5, 2) * 160, z + fbm(x, z, 500, 9, 2) * 160, 760, 21, 5) - .3
    target = target + rough * 330 * smooth(lean / .7) * away + fbm(x, z, 260, 33, 4) * 45 * away
    target[fixed] = near[fixed]
    hard = np.exp(fbm(x, z, 300, 55, 3) * .8)  # some rock gives way sooner
    target = glaciers(target, x, z, False)[0]
    n = fbm(x, z, 420, 61, 2)

    # Bare rock from halfway up what stands high over its valley; soil and wood on the rest.
    wide = target[::8, ::8]
    lo, hi = (nd.gaussian_filter(f(wide, 17), 5) for f in (nd.minimum_filter, nd.maximum_filter))
    lo, hi = (nd.zoom(a, (NX / a.shape[0], NZ / a.shape[1]), order=1, grid_mode=False)[:NX, :NZ] for a in (lo, hi))
    chain, horn = regions(x, z)
    rocky = smooth(((target - lo) / np.maximum(hi - lo, 1) - .5 + n * .25 + .22 * chain + .2 * horn) / .26) * smooth((hi - lo - 330) / 330)

    m = 2
    c = lambda a: a[::m, ::m].copy()
    h, F = c(target), c(fixed)
    t0 = time.time()
    ages(h, c(target), c(hard), c(rocky), F, c(x), c(z), c(n), STEP * m, 80, .0125, .46, .02)
    print("coarse", round(time.time() - t0, 1), flush=True)
    fine = nd.zoom(h, (NX / h.shape[0], NZ / h.shape[1]), order=1, grid_mode=False)[:NX, :NZ]
    h = np.where(fixed, near, fine + fbm(x, z, 60, 77, 3) * 9 * away)
    area = ages(h, np.maximum(target, h), hard, rocky, fixed, x, z, n, STEP, 14, .0125, .46, .02)
    # Last, runnels: short, sharp and in the weak seams only.
    seams = np.exp(2.2 * fbm(x, z, 44, 191, 2)) * rocky
    for t in range(5):
        order, rec, _ = drain(h, fixed, STEP * 1e-3, 100 + t)
        carve(h, h, seams, fixed, order, rec, STEP, .05, .36, 0)
    h += ridged(x, z, 62, 211, 3) * 13 * rocky * away
    slump(h, mix1(np.full(h.shape, .8), 1.5 + 1.6 * beds(h, x, z, n), rocky), fixed, STEP, 2)
    h, ice = glaciers(h, x, z, True)
    print("fine", round(time.time() - t0, 1), flush=True)
    np.savez(os.path.join(WORK, "shape.npz"), h=h, near=near, edge=edge, road=road, target=target, area=area, rocky=rocky, n=n, ice=ice)


def glaciers(h, x, z, settle):
    """Digs the troughs glaciers lie in, steep at the head and the sides, and fills them with ice.
    `settle`: lets the ice down to where the ground has got to since."""
    ice = np.zeros_like(h)
    for line in ICE.values():
        p = np.array(line, float)
        if settle:
            low = [np.percentile(h[np.hypot(x - a[0], z - a[1]) < a[3]], 30) + 14 for a in p]
            p[:, 2] = np.minimum.accumulate(np.minimum(low, p[:, 2] + 40))
        best, top, wide = np.full(h.shape, 1e9), np.zeros(h.shape), np.zeros(h.shape)
        for a, b in zip(p[:-1], p[1:]):
            dx, dz = b[:2] - a[:2]
            t = np.clip(((x - a[0]) * dx + (z - a[1]) * dz) / (dx * dx + dz * dz), 0, 1)
            d = np.hypot(x - a[0] - dx * t, z - a[1] - dz * t)
            on = d < best
            best = np.where(on, d, best)
            top, wide = np.where(on, a[2] + (b[2] - a[2]) * t, top), np.where(on, a[3] + (b[3] - a[3]) * t, wide)
        wide = wide * (1 + fbm(x, z, 170, 131, 3) * .5)
        out = np.maximum(best - wide, 0)
        h = np.minimum(h, np.maximum(top - 30 + out * 1.5, h - smooth(1 - out / 260) * 400))
        full = top + 20 * (1 - np.minimum(best / np.maximum(wide, 1), 1.6) ** 2)
        # It breaks into steps where its bed is steep.
        full = full + fbm(x, z, 46, 141, 3) * 11
        here = (full > h) & (best < wide * 1.25)
        h = np.where(here, full, h)
        ice = np.maximum(ice, here * smooth((full - h + 1) / 1))
    return h, nd.gaussian_filter(ice, .6)


def regions(x, z):
    """Where the pale wall over the high valley and the dark horn over the gorge are, 0 to 1."""
    return smooth((-7000 - x) / 400) * smooth((z - 900) / 500), smooth((x + 4500) / 300) * smooth((-300 - z) / 500) * smooth((z + 3400) / 500)


# ---------------------------------------------------------------- what lies on it

def rgb(h):
    return np.array([int(h[k:k + 2], 16) / 255 for k in (0, 2, 4)])


def mix(a, b, t):
    t = np.asarray(t)[..., None]
    return a + (b - a) * t


TOP, BOTTOM = 1500.0, 484.4


def crisp(a, by=.5):
    """Draws a soft edge together."""
    return smooth((a - .5) / by + .5)


def skin():
    d = np.load(os.path.join(WORK, "shape.npz"))
    h, edge, area, rocky, ice = d["h"], d["edge"], d["area"], d["rocky"], d["ice"]
    x, z = grid()
    gx, gz, s = slope_of(nd.gaussian_filter(h, .6))
    big = [nd.gaussian_filter(h, r) - h for r in (2, 5, 14)]  # how far below its surroundings, near and wide
    sunny = -(gx * .94 + gz * .34) / np.sqrt(1 + s * s)
    high = (h - BOTTOM) / (TOP - BOTTOM)
    n1, n2, n3 = fbm(x, z, 300, 101, 4), fbm(x, z, 70, 111, 3), fbm(x, z, 30, 121, 2)
    chain, horn = regions(x, z)

    # Rock: beds of a lighter and a darker stone, dipping; pale over the high valley, dark in the horn.
    bed = np.clip(beds(h, x, z, d["n"]) * .75 + n3 * .3 + n2 * .25 + .05, 0, 1)
    rock = mix(rgb("5F636A"), rgb("7C7F83"), bed)
    rock = mix(rock, mix(rgb("77756F"), rgb("9A978E"), bed), chain * .9)
    rock = mix(rock, mix(rgb("474B52"), rgb("63676D"), bed), horn * .9)
    rock = mix(rock, rgb("8B8672"), np.clip(n2 * .9 + .05 - high * .3, 0, .4))
    # Broken rock lies where it is steep enough to come down and not to hang.
    scree = crisp(smooth(1 - np.abs(s - .68) / .3) * smooth((big[2] + 4) / 14) * smooth(.7 + n2 * 1.3) * smooth(rocky * 3 + .1), .6)
    col = mix(rock, mix(rgb("73716C"), rgb("88857D"), np.clip(.5 + n3, 0, 1)), scree * .9)

    # Turf wherever soil can lie: spring green low down, straw-coloured higher up.
    turf = mix(mix(rgb("5F7046"), rgb("768150"), np.clip(.5 + n2, 0, 1)), rgb("8C855E"), smooth((high - .25) / .4))
    soil = crisp((1 - smooth((s - .9 - n2 * .3 + rocky * .2) / .3)) * (1 - scree))

    # Spruce up to the tree line, thinning out at its edge, never in the runs of the big avalanches.
    line = 1130 + 310 * smooth((z + 1700) / 3300) + n1 * 190 + sunny * 90 - 70 * chain
    flow = nd.gaussian_filter(np.where(area > 45, np.minimum(np.sqrt(area), 30), 0), 1.1)
    runs = smooth((flow - 5.5 - n1 * 5) / 2.5) * smooth((s - .4) / .2)
    wood = smooth((line - h) / 150 + .25 + n3 * .5) * (1 - smooth((s - 1.12 - n2 * .3) / .25)) * (1 - runs) * smooth((n1 * 1.2 + n2 * .55 + .36 + s * .55) / .2) * (1 - scree * .8)
    wood = crisp(wood * smooth((s - .12) / .15))  # flat ground is meadow and field
    leaf = mix(rgb("26352B"), rgb("3D4C3B"), np.clip(.45 + n3 * 1.1 + n2 * .4, 0, 1))
    leaf = mix(leaf, rgb("65724A"), smooth((n2 - .3) / .1) * (1 - smooth((high - .75) / .2)) * .5)  # larch

    # Snow, as Land.snow has it: gone from sunny slopes first, kept by hollows, shed by steep rock.
    season = high + n2 * .09 + n1 * .07 - sunny * .15 + np.clip(big[0] * .02 + big[1] * .006, -.08, .14) + n3 * .04
    steep = .98 + np.clip(high - .8, 0, 1) * .22 + np.clip(big[0] * .07 + big[1] * .012, -.3, .5) + n3 * .25
    # High up it also lies along the ledges that the weak beds make across a face.
    steep = steep + .42 * smooth((.42 - beds(h, x, z, d["n"])) / .3) * rocky * smooth((high - .62 + n2 * .12) / .15)
    snow = crisp(smooth((season - .36) / .13)) * (1 - smooth((s - steep) / .16))
    # It lies long in the couloirs, where avalanches have packed it between the ribs.
    gully = smooth((flow - 2.6) / 1.4) * smooth((high - .62 + n2 * .1) / .12) * rocky * (1 - smooth((s - 2.1) / .4))
    snow = np.maximum(snow, crisp(gully))
    white = mix(rgb("DCE4EB"), rgb("EEF2F6"), np.clip(.6 + n2 * .5, 0, 1))
    # Ice shows blue-grey where a glacier is steep enough to break up, and is snowed over elsewhere.
    bare = np.clip((s - .5) * 1.6 + n2 * 1.1 + (.95 - high) * 1.2, 0, 1)
    split = smooth(.5 + 2.2 * perlin(h / 21 + n2 * 1.5, x / 260, 171))  # crevasses run across the fall of the ice
    white = mix(white, mix(rgb("E6ECF1"), mix(rgb("7F99A7"), rgb("C3D3DB"), split), crisp(bare)), ice)
    snow = np.maximum(snow, ice)

    leaf = mix(leaf, white, snow * .34 * np.clip(.7 + n3, 0, 1))

    # Folds are darker than backs.
    fold = np.clip(big[0] * .018 + big[1] * .009 + big[2] * .0025, -.14, .32)[..., None]
    np.savez(os.path.join(WORK, "skin.npz"), rock=np.clip(col * (1 - fold), 0, 1), turf=np.clip(turf * (1 - fold), 0, 1), soil=soil, white=np.clip(white * (1 - fold * .4), 0, 1),
             leaf=np.clip(leaf * (1 - fold * .8), 0, 1), snow=snow, wood=wood * (1 - ice), ice=ice, rocky=smooth((s - .55) / .3))


# ---------------------------------------------------------------- who sees what

@njit(parallel=True, cache=True)
def nearest_view(h, eyes, step, lift):
    """How far away the nearest eye is that sees each point; 1e9 where none does."""
    nx, nz = h.shape
    out = np.full((nx, nz), 1e9)
    for i in prange(nx):
        for j in range(nz):
            top = h[i, j] + lift
            for e in range(len(eyes)):
                dx, dy, dz = eyes[e, 0] - i, eyes[e, 1] - top, eyes[e, 2] - j
                far = (dx * dx + dz * dz) ** .5
                d = ((far * step) ** 2 + dy * dy) ** .5
                if d >= out[i, j]:
                    continue
                n = max(int(far), 1)
                clear = True
                for k in range(1, n):
                    t = k / n
                    x, z = i + dx * t, j + dz * t
                    a, b = int(x), int(z)
                    u, v = x - a, z - b
                    g = (h[a, b] * (1 - u) + h[a + 1, b] * u) * (1 - v) + (h[a, b + 1] * (1 - u) + h[a + 1, b + 1] * u) * v
                    if g > top + dy * t:
                        clear = False
                        break
                if clear:
                    out[i, j] = d
    return out


@njit(parallel=True, cache=True)
def shade(h, step, sx, sy, sz):
    """How much of each point another mountain keeps the morning sun from, 0 to 1."""
    nx, nz = h.shape
    out = np.zeros((nx, nz))
    flat = (sx * sx + sz * sz) ** .5
    for i in prange(nx):
        for j in range(nz):
            deep = -1e9
            for k in range(3, 400):
                x, z = i + sx / flat * k, j + sz / flat * k
                if x < 0 or z < 0 or x >= nx - 1 or z >= nz - 1:
                    break
                deep = max(deep, (h[int(x), int(z)] - h[i, j] - sy / flat * k * step) / (30 + k * step * .05))
            out[i, j] = min(max(deep + .5, 0), 1)
    return out


def sight():
    d = np.load(os.path.join(WORK, "shape.npz"))
    h, road = d["h"], d["road"]
    m = 2
    eyes = road[::11] + [0, 9, 0]
    eyes = np.c_[(eyes[:, 0] - X0) / STEP / m, eyes[:, 1], (eyes[:, 2] - Z0) / STEP / m]
    seen = nearest_view(h[::m, ::m].copy(), eyes, STEP * m, 14.0)
    seen = nd.minimum_filter(seen, 5)  # what is only just hidden may show from the next bend
    x, z = np.minimum(np.arange(NX) // m, seen.shape[0] - 1), np.minimum(np.arange(NZ) // m, seen.shape[1] - 1)
    np.savez(os.path.join(WORK, "sight.npz"), seen=seen[np.ix_(x, z)], shade=nd.gaussian_filter(shade(h, STEP, *SUN), 1.2))


# ---------------------------------------------------------------- cutting it up

def cuts(n, count):
    """Grid lines where tiles meet."""
    return np.round(np.linspace(0, n - 1, count + 1)).astype(int)


def surface():
    """The surface the meshes follow: under the game's own land near the road, over it from where that ends."""
    d = np.load(os.path.join(WORK, "shape.npz"))
    h, near, edge, road = d["h"], d["near"], d["edge"], d["road"]
    x, z = grid()
    low = np.where(near > -9e4, near, h)
    # Close to the road nothing may stand higher than the road, so that no tunnel or cutting is blocked.
    i, j = np.nonzero(edge < 90)
    gap = (x[i, j][:, None] - road[:, 0]) ** 2 + (z[i, j][:, None] - road[:, 2]) ** 2
    level = np.full(h.shape, 1e9)
    level[i, j] = road[np.argmin(gap, 1), 1]
    low = np.where(edge < 45, np.minimum(low, level - 3), low)
    floor = nd.minimum_filter(low, 3)  # cliffs drop a long way between two points of the grid
    under = np.where(edge < 150, nd.minimum_filter(low, 5), floor) - 5
    t = smooth((edge - 203) / 18)
    top = np.where(edge < 224, under + (h + 1.5 - under) * t, h + 1.5 * (1 - smooth((edge - 240) / 60)))
    roof = np.where(edge < 205, np.where(edge < 195, floor, low) - 1.5, 1e9)
    return top, roof, edge


# A triangulation being built: points px, pz; triangles tv; tn[t, k] is the triangle across the
# edge opposite corner k, or -1; err and spot say how far off each triangle is and where; count
# holds the number of points and of triangles.

@njit(cache=True)
def _turn(px, pz, a, b, c):
    return (px[b] - px[a]) * (pz[c] - pz[a]) - (pz[b] - pz[a]) * (px[c] - px[a])


@njit(cache=True)
def _cost(px, pz, a, b, c, value, tall, edge, fine, room):
    """The worst error in a triangle, where it is, and the sum of the squares over it."""
    area = _turn(px, pz, a, b, c)
    worst, wi, wj, total = 0.0, -1, -1, 0.0
    if area <= 0:
        return 1e18, -1, -1, 1e18
    for i in range(min(px[a], px[b], px[c]), max(px[a], px[b], px[c]) + 1):
        for j in range(min(pz[a], pz[b], pz[c]), max(pz[a], pz[b], pz[c]) + 1):
            u = (px[b] - i) * (pz[c] - j) - (pz[b] - j) * (px[c] - i)
            v = (px[c] - i) * (pz[a] - j) - (pz[c] - j) * (px[a] - i)
            w = area - u - v
            if u < 0 or v < 0 or w < 0:
                continue
            e = 0.0
            for k in range(value.shape[2]):
                o = (u * value[px[a], pz[a], k] + v * value[px[b], pz[b], k] + w * value[px[c], pz[c], k]) / area - value[i, j, k]
                if k == 0:
                    e = max(abs(o) / tall[i, j], (o - room[i, j]) * 2 + 1)
                elif k < 4:  # only which side of the border between two kinds of ground a point is on
                    if (o + value[i, j, k] > .5) != (value[i, j, k] > .5):
                        e = max(e, abs(o) / edge[i, j])
                else:
                    e = max(e, abs(o) / fine[i, j])
            total += e * e
            if e > worst and u < area and v < area and w < area:
                worst, wi, wj = e, i, j
    return worst, wi, wj, total


@njit(cache=True)
def _link(tn, t, old, new):
    if t >= 0:
        for k in range(3):
            if tn[t, k] == old:
                tn[t, k] = new
                return


@njit(cache=True)
def _across(tn, t, k):
    """The triangle beyond the edge opposite corner k, and which of its corners lies opposite."""
    o = tn[t, k]
    if o >= 0:
        for q in range(3):
            if tn[o, q] == t:
                return o, q
    return -1, 0


@njit(cache=True)
def _swap(tv, tn, t, k):
    """Turns the edge opposite corner k of a triangle to join k with the point beyond."""
    o, q = _across(tn, t, k)
    a, b, c, e = tv[t, k], tv[t, (k + 1) % 3], tv[t, (k + 2) % 3], tv[o, q]
    ca, ab, eb, ce = tn[t, (k + 1) % 3], tn[t, (k + 2) % 3], tn[o, (q + 1) % 3], tn[o, (q + 2) % 3]
    tv[t], tn[t] = (a, b, e), (eb, o, ab)
    tv[o], tn[o] = (a, e, c), (ce, ca, t)
    _link(tn, eb, o, t)
    _link(tn, ca, t, o)
    return o


@njit(cache=True)
def _add(px, pz, tv, tn, err, spot, count, i, j, value, tall, edge, fine, room):
    """Puts a point in, keeping triangles as round as can be (Delaunay)."""
    t = count[1] - 1
    walking = True
    while walking:
        walking = False
        for k in range(3):
            a, b = tv[t, (k + 1) % 3], tv[t, (k + 2) % 3]
            if (px[b] - px[a]) * (j - pz[a]) - (pz[b] - pz[a]) * (i - px[a]) < 0:
                t = tn[t, k]
                walking = True
                break
    p = count[0]
    px[p], pz[p] = i, j
    count[0] += 1
    on = -1
    for k in range(3):
        if _turn(px, pz, tv[t, (k + 1) % 3], tv[t, (k + 2) % 3], p) == 0:
            on = k
    stack, dirty = np.empty(512, np.int64), np.empty(2048, np.int64)
    m, n, new = 0, 0, count[1]
    if on < 0:
        a, b, c = tv[t]
        A, B, C = tn[t]
        count[1] += 2
        tv[t], tn[t] = (p, b, c), (A, new, new + 1)
        tv[new], tn[new] = (p, c, a), (B, new + 1, t)
        tv[new + 1], tn[new + 1] = (p, a, b), (C, t, new)
        _link(tn, B, t, new)
        _link(tn, C, t, new + 1)
        stack[0], stack[1], stack[2] = t, new, new + 1
        m = 3
    else:
        o, q = _across(tn, t, on)
        a, b, c = tv[t, on], tv[t, (on + 1) % 3], tv[t, (on + 2) % 3]
        ca, ab = tn[t, (on + 1) % 3], tn[t, (on + 2) % 3]
        other = -1
        count[1] += 1
        if o >= 0:
            e, eb, ce = tv[o, q], tn[o, (q + 1) % 3], tn[o, (q + 2) % 3]
            other = new + 1
            count[1] += 1
            tv[o], tn[o] = (p, e, c), (ce, new, other)
            tv[other], tn[other] = (p, b, e), (eb, o, t)
            _link(tn, eb, o, other)
            stack[0], stack[1] = o, other
            m = 2
        tv[t], tn[t] = (p, a, b), (ab, other, new)
        tv[new], tn[new] = (p, c, a), (ca, t, o)
        _link(tn, ca, t, new)
        stack[m], stack[m + 1] = t, new
        m += 2
    while m > 0:
        m -= 1
        t = stack[m]
        dirty[n] = t
        n += 1
        o, q = _across(tn, t, 0)
        if o < 0:
            continue
        a, b, c, d = tv[t, 0], tv[t, 1], tv[t, 2], tv[o, q]
        ax, az, bx, bz, cx, cz = px[a] - px[d], pz[a] - pz[d], px[b] - px[d], pz[b] - pz[d], px[c] - px[d], pz[c] - pz[d]
        if (ax * ax + az * az) * (bx * cz - bz * cx) - (bx * bx + bz * bz) * (ax * cz - az * cx) + (cx * cx + cz * cz) * (ax * bz - az * bx) > 0:
            stack[m], stack[m + 1] = t, _swap(tv, tn, t, 0)
            m += 2
    for k in range(n):
        t = dirty[k]
        err[t], spot[t, 0], spot[t, 1], _ = _cost(px, pz, tv[t, 0], tv[t, 1], tv[t, 2], value, tall, edge, fine, room)


@njit(cache=True)
def follow(value, tall, edge, fine, room, rim, most):
    """Triangles over the grid that stay within the errors allowed: the worst point is added again
    and again (Garland and Heckbert), then edges are turned to lie along ridges and snow edges.
    value: height, shares of snow, wood and soil, then colour. tall, edge, fine: how far off each
    may be. room: how far up there is before something is hit. rim: border points that must be in it."""
    ni, nj = value.shape[:2]
    cap = most + len(rim) * 2 + 64
    tv, tn = np.full((cap, 3), -1, np.int64), np.full((cap, 3), -1, np.int64)
    err, spot = np.zeros(cap), np.zeros((cap, 2), np.int64)
    px, pz = np.empty(cap, np.int64), np.empty(cap, np.int64)
    count = np.array([4, 2])
    px[0], px[1], px[2], px[3] = 0, ni - 1, ni - 1, 0
    pz[0], pz[1], pz[2], pz[3] = 0, 0, nj - 1, nj - 1
    tv[0], tn[0] = (0, 1, 2), (-1, 1, -1)
    tv[1], tn[1] = (0, 2, 3), (-1, -1, 0)
    for r in range(len(rim)):
        _add(px, pz, tv, tn, err, spot, count, rim[r, 0], rim[r, 1], value, tall, edge, fine, room)
    for t in range(count[1]):
        err[t], spot[t, 0], spot[t, 1], _ = _cost(px, pz, tv[t, 0], tv[t, 1], tv[t, 2], value, tall, edge, fine, room)
    while count[1] < most:
        t = np.argmax(err[:count[1]])
        if err[t] <= 1 or spot[t, 0] < 0:
            break
        _add(px, pz, tv, tn, err, spot, count, spot[t, 0], spot[t, 1], value, tall, edge, fine, room)
    for _ in range(4):
        turned = 0
        for t in range(count[1]):
            for k in range(3):
                o, q = _across(tn, t, k)
                if o < t:
                    continue
                a, b, c, e = tv[t, k], tv[t, (k + 1) % 3], tv[t, (k + 2) % 3], tv[o, q]
                thin = min(_turn(px, pz, a, b, e), _turn(px, pz, a, e, c)) * 6
                if thin <= 0 or thin < (px[a] - px[e]) ** 2 + (pz[a] - pz[e]) ** 2:
                    continue
                now = _cost(px, pz, a, b, c, value, tall, edge, fine, room)[3] + _cost(px, pz, e, c, b, value, tall, edge, fine, room)[3]
                if _cost(px, pz, a, b, e, value, tall, edge, fine, room)[3] + _cost(px, pz, a, e, c, value, tall, edge, fine, room)[3] < now * .93:
                    _swap(tv, tn, t, k)
                    turned += 1
                    break
        if turned == 0:
            break
    return np.stack((px[:count[0]], pz[:count[0]]), 1), tv[:count[1]].copy()


def rimmed(value, tall, edge, fine, room):
    """Which points of a border line to keep: the same for both tiles it belongs to."""
    n = len(value)
    keep = [0, n - 1]
    while True:
        keep.sort()
        at = np.stack([np.interp(np.arange(n), keep, value[keep, k]) for k in range(value.shape[1])], 1)
        off = at - value
        crossed = np.abs(off[:, 1:4]) * ((at[:, 1:4] > .5) != (value[:, 1:4] > .5)) / edge[:, None]
        off = np.max([np.abs(off[:, 0]) / tall, (off[:, 0] - room) * 2 + 1, crossed.max(1), np.abs(off[:, 4:]).max(1) / fine], 0)
        add = []
        for a, b in zip(keep[:-1], keep[1:]):
            if b - a > 1:
                k = a + 1 + int(np.argmax(off[a + 1:b]))
                if off[k] > 1:
                    add.append(k)
        if not add:
            return keep
        keep += add


def split(p, f, k):
    """Cuts triangles where column k of their points crosses .5. Gives the points and both sides."""
    up = p[:, k] > .5
    n = up[f].sum(1)
    whole = (n == 0) | (n == 3)
    a_side, b_side = [f[n == 3]], [f[n == 0]]
    g = f[~whole]
    if len(g):
        lone = up[g] == (n[~whole] == 1)[:, None]  # the corner that is alone on its side
        turn = np.argmax(lone, 1)
        g = np.take_along_axis(g, (turn[:, None] + np.arange(3)) % 3, 1)
        ends = np.sort(np.r_[g[:, [0, 1]], g[:, [0, 2]]], 1)
        ends, inv = np.unique(ends, axis=0, return_inverse=True)
        a, b = p[ends[:, 0]], p[ends[:, 1]]
        t = np.clip((.5 - a[:, k]) / (b[:, k] - a[:, k]), .06, .94)[:, None]
        new = a + (b - a) * t
        new[:, k] = .5
        inv = inv.ravel() + len(p)
        p = np.r_[p, new]
        q, r = inv[:len(g)], inv[len(g):]
        tip = np.c_[g[:, 0], q, r]
        rest = np.r_[np.c_[q, g[:, 1], g[:, 2]], np.c_[q, g[:, 2], r]]
        on = up[g[:, 0]]
        a_side += [tip[on], rest[np.r_[~on, ~on]]]
        b_side += [tip[~on], rest[np.r_[on, on]]]
    return p, np.concatenate(a_side), np.concatenate(b_side)


def facets(v, f, n, hard):
    """Splits points where the ground breaks sharply, so that rock shows faces and edges. hard: which points may."""
    w = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    u = w / np.maximum(np.linalg.norm(w, axis=1, keepdims=True), 1e-9)
    m = len(f)
    corner = np.arange(3 * m).reshape(m, 3)
    e = np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]])
    c = np.concatenate([corner[:, [0, 1]], corner[:, [1, 2]], corner[:, [2, 0]]])
    turn = e[:, 0] > e[:, 1]
    e[turn], c[turn] = e[turn][:, ::-1], c[turn][:, ::-1]
    order = np.lexsort((e[:, 1], e[:, 0]))
    e, c = e[order], c[order]
    same = np.nonzero((e[1:] == e[:-1]).all(1))[0]
    way = facing(u)
    flat = ((u[c[same, 0] // 3] * u[c[same + 1, 0] // 3]).sum(1) > CREASE) & (way[c[same, 0] // 3] == way[c[same + 1, 0] // 3])
    a, b = c[same[flat]].ravel(), c[same[flat] + 1].ravel()
    soft = ~hard[f.ravel()]
    s = np.nonzero(soft)[0]
    key = f.ravel()[s] * 3 + way[s // 3]
    _, first, at = np.unique(key, return_index=True, return_inverse=True)
    a, b = np.r_[a, s], np.r_[b, s[first][at.ravel()]]
    _, group = sparse.csgraph.connected_components(sparse.csr_matrix((np.ones(len(a)), (a, b)), shape=(3 * m, 3 * m)), directed=False)
    ids = np.zeros(group.max() + 1, int)
    ids[group] = f.ravel()
    total = np.zeros((len(ids), 3))
    np.add.at(total, group, np.repeat(w, 3, 0))
    total /= np.maximum(np.linalg.norm(total, axis=1, keepdims=True), 1e-9)
    ways = np.zeros(len(ids), int)
    ways[group] = np.repeat(way, 3)
    return ids, group.reshape(m, 3), np.where(hard[ids][:, None], total, n[ids]), ways


def facing(u):
    """0 for ground that lies flat, 1 for faces that look east or west, 2 for north or south."""
    return np.where(u[:, 1] > .8, 0, np.where(np.abs(u[:, 0]) > np.abs(u[:, 2]), 1, 2))


CREASE = np.cos(np.radians(24))
MOST = 9000  # triangles in one tile, before it is cut into snow, wood and bare ground
REACH = (1500, 3300)  # how far away the first two levels are used
TILES = (7, 11)
TALL = (.0060, .0084, .0120)  # how far off, as a share of the distance, the ground may be, level by level
HUE = (.18, .24, .32)  # and how far off its colour
BLUR = (.5, 1.0, 1.9)  # cells the colours are averaged over
PATCH = (1.0, 2.0, 3.4)  # and the outlines of snow and wood
ISLAND = (16, 60, 160)  # patches and gaps of fewer cells are left out
CANOPY = 34.0  # how high the woods stand


def clean(a, least):
    """Fills in patches and gaps too small to draw."""
    on = a > .5
    for side in (True, False):
        ids, n = nd.label(on == side)
        small = np.bincount(ids.ravel()) < least
        small[0] = False
        on = np.where(small[ids], not side, on)
    return np.where(on == (a > .5), a, np.where(on, .75, .25))


def mesh():
    from pack import pack, piece, tris
    top, roof, edge = surface()
    d, s = np.load(os.path.join(WORK, "skin.npz")), np.load(os.path.join(WORK, "sight.npz"))
    dark = 1 - (s["shade"] * smooth((edge - 230) / 300))[..., None] * np.array([.40, .36, .28])
    seen = s["seen"]
    x, z = grid()
    X, Z = cuts(NX, TILES[0]), cuts(NZ, TILES[1])
    tiles, total = {}, np.zeros(3, int)
    looks = []
    for r, wide, least in zip(BLUR, PATCH, ISLAND):
        soft = lambda a: nd.gaussian_filter(a, (r, r) + (0,) * (a.ndim - 2))
        whole = lambda a: nd.gaussian_filter(clean(nd.gaussian_filter(a, wide), least), .7)
        gx, gz, _ = slope_of(nd.gaussian_filter(top, r + .2))
        looks.append(dict(snow=whole(d["snow"]), wood=whole(d["wood"]), soil=whole(d["soil"]), rock=soft(d["rock"] * dark), turf=soft(d["turf"] * dark), white=soft(d["white"] * dark), leaf=soft(d["leaf"] * dark), gx=gx, gz=gz, rocky=soft(d["rocky"])))
    stand = CANOPY * smooth((edge - 240) / 90) * (.8 + .5 * perlin(x / 31, z / 31, 301) + .35 * perlin(x / 90, z / 90, 302))
    for a in range(TILES[0]):
        for b in range(TILES[1]):
            i0, i1, j0, j1 = X[a], X[a + 1] + 1, Z[b], Z[b + 1] + 1
            cell = (slice(i0, i1), slice(j0, j1))
            closest = seen[cell].min()
            if closest > 1e8:
                continue
            first = sum(closest > r for r in REACH)

            def cut(k, ease):
                """The tile at level k, its inside coarser by `ease`. Its border never changes, so tiles always meet."""
                look = looks[k]
                view = np.maximum(np.where(seen > 1e8, 9000, seen), REACH[k - 1] if k else 260)[cell]
                # Under the game's own land only height matters, and further off it may lie deeper.
                buried = edge[cell] < 203
                sink = (0, 14, 30)[k] * smooth((203 - edge[cell]) / 40)
                here = top[cell] - sink
                tall = np.where(buried, 9 + sink, np.where(edge[cell] < 250, np.minimum(view * TALL[k], 3), view * TALL[k]))
                border = np.where(buried, 9, EDGE[k] * np.clip(view / 1000, 1, 5))
                bare = (look["snow"][cell] < .5) & (look["wood"][cell] < .5) & (look["soil"][cell] < .5)
                icy = d["ice"][cell] > .5
                fine = np.where(buried | ~(bare | icy), 9, HUE[k] * np.clip(view / 1400, 1, 2.5))
                value = np.concatenate([here[..., None], *(look[q][cell][..., None] for q in ("snow", "wood", "soil")), np.where(icy[..., None], look["white"][cell], look["rock"][cell])], -1)
                room = roof[cell] - here
                rim = set()
                for side in ((slice(None), 0), (slice(None), -1), (0, slice(None)), (-1, slice(None))):
                    for q in rimmed(value[side], tall[side], border[side], fine[side], room[side]):
                        rim.add((q if side[0] == slice(None) else side[0] % value.shape[0], q if side[1] == slice(None) else side[1] % value.shape[1]))
                corners = {(p, q) for p in (0, value.shape[0] - 1) for q in (0, value.shape[1] - 1)}
                pts, f = follow(value, tall * ease, border * ease, fine * ease, room, np.array(sorted(rim - corners)).reshape(-1, 2), MOST)
                return tile(np.c_[pts + [i0, j0], value[pts[:, 0], pts[:, 1], :4]].astype(float), f, (i0, i1 - 1, j0, j1 - 1), look, stand, piece)
            levels, ease = [cut(k, 1) for k in range(first, 3)], 1
            while weigh(levels) > ROOM:  # more than a module holds
                ease *= 1.12
                levels = [cut(k, ease) for k in range(first, 3)]
            for k, level in enumerate(levels):
                total[first + k] += tris(level)
            tiles[a, b] = (first, levels, closest)
            print(a, b, int(closest), [tris(q) for q in levels], round(ease, 2), flush=True)
    print("triangles per level", total)
    np.save(os.path.join(WORK, "tiles.npy"), np.array([tiles], dtype=object), allow_pickle=True)
    plain(write(tiles, pack), top, roof, np.where(d["wood"][..., None] > .5, d["leaf"], np.where(d["snow"][..., None] > .5, d["white"], mix(d["rock"], d["turf"], d["soil"]))) * dark, d["snow"], d["wood"], seen)


EDGE = (.30, .33, .36)  # how far a border between snow, wood and bare ground may be off, in shares of a cell or so


def tile(p, f, box, look, stand, piece):
    """Meshes of one tile. p: grid place, height, shares of snow, wood and soil."""
    a, b, c = p[f[:, 0]], p[f[:, 1]], p[f[:, 2]]
    down = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0]) > 0
    f = np.where(down[:, None], f[:, ::-1], f)
    p, trees, rest = split(p, f, 4)
    p, white, rest = split(p, rest, 3)
    p, grass, bare = split(p, rest, 5)
    out = []
    for f, colour, mat in ((bare, "rock", "Rock"), (grass, "turf", "Grass"), (white, "white", "Snow"), (trees, "leaf", "LeafyGrass")):
        if not len(f):
            continue
        ids, f = np.unique(f.ravel(), return_inverse=True)
        f, q = f.reshape(-1, 3), p[ids]
        read = lambda a: nd.map_coordinates(a, q[:, :2].T, order=1)
        v = np.c_[X0 + q[:, 0] * STEP, q[:, 2], Z0 + q[:, 1] * STEP]
        n = np.c_[-read(look["gx"]), np.ones(len(q)), -read(look["gz"])]
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        tone = np.stack([read(look[colour][..., k]) for k in range(3)], 1)
        # Edges that only one triangle has: the border of the tile, or of this kind of ground.
        e = np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]])
        key = np.sort(e, 1)
        _, inv, count = np.unique(key, axis=0, return_inverse=True, return_counts=True)
        e = e[count[inv.ravel()] == 1]
        on = lambda k, at: np.abs(q[e][:, :, k] - at).max(1) < 1e-6
        outer = on(0, box[0]) | on(0, box[1]) | on(1, box[2]) | on(1, box[3])
        drop = np.full(len(q), 45.0)
        if colour == "leaf":
            lift = read(stand)
            lift[np.unique(e[~outer])] *= .6  # lower and younger at the edge
            v[:, 1] += lift
            tone = tone * (.82 + .3 * np.random.default_rng(7).random(len(q)))[:, None]
            drop += lift
            hang = np.ones(len(e), bool)  # the woods end in a wall of trunks and boughs
        else:
            hang = outer
        if colour == "rock":
            ids, f, n, ways = facets(v, f, n, read(look["rocky"]) > .5)
            where = np.zeros(len(q), int)
            where[ids] = np.arange(len(ids))
            e, v, tone, drop = where[e], v[ids], tone[ids], drop[ids]
        e = e[hang]
        if len(e):
            u, i = np.unique(e.ravel(), return_inverse=True)
            i = i.reshape(-1, 2) + len(v)
            f = np.r_[f, np.c_[e[:, 1], e[:, 0], i[:, 0]], np.c_[e[:, 1], i[:, 0], i[:, 1]]]
            v, n, tone = np.r_[v, v[u] - drop[u][:, None] * [0, 1, 0]], np.r_[n, n[u]], np.r_[tone, tone[u] * (.6 if colour == "leaf" else 1)]
        if colour in ("white", "turf"):
            out.append(piece(v, f, n, tone, "FFFFFF", mat))
            continue
        # The maps are grey: about three quarters as bright as what they lie on.
        if colour == "leaf":
            uv = v[:, [0, 2]] / 190
            if len(e):  # down the wall the crowns go on outwards
                side = (v[e[:, 1]] - v[e[:, 0]])[:, [2, 0]] * [1, -1]
                way = np.zeros((len(v), 2))
                np.add.at(way, i.ravel(), np.repeat(side / np.maximum(np.linalg.norm(side, axis=1, keepdims=True), 1e-9), 2, 0))
                uv = uv - way / np.maximum(np.linalg.norm(way, axis=1, keepdims=True), 1e-9) * .25
        else:
            ways = np.r_[ways, ways[u]] if len(e) else ways
            # The beds dip and roll. No two faces show the same part of the map.
            up = v[:, 1] + v[:, 0] * .12 - v[:, 2] * .08 + fbm(v[:, 0], v[:, 2], 420, 61, 2) * 70
            uv = np.where((ways == 0)[:, None], v[:, [0, 2]], np.c_[np.where(ways == 1, v[:, 2], v[:, 0] + 170), -up]) / 330
        out.append(piece(v, f, n, tone / .74, "FFFFFF", mat, uv=uv, skin="over_crag" if colour == "rock" else "over_canopy"))
    return out


def weigh(levels):
    """About how many characters a tile takes up once packed."""
    return sum(len(p["v"]) * (14.5 if p["uv"] is None else 17) for level in levels for p in level)


def write(tiles, pack):
    """Packs tiles that need the same levels together, as many to a module as fit. Gives module, variant and box of each."""
    for old in glob.glob(os.path.join(GAME, "src/client/Alps/Massif*.luau")):
        os.remove(old)
    places, count = [], 0
    for first in range(3):
        group, weight = [], 0
        for key in [k for k in sorted(tiles) if tiles[k][0] == first] + [None]:
            size = 0 if key is None else weigh(tiles[key][1])
            if group and (key is None or weight + size > ROOM):
                count += 1
                variants = []
                for q in group:
                    low = np.min([p["v"].min(0) for p in tiles[q][1][0]], 0)
                    high = np.max([p["v"].max(0) for p in tiles[q][1][0]], 0)
                    mid = np.round([(low[0] + high[0]) / 2, low[1], (low[2] + high[2]) / 2])
                    variants.append([[{**p, "v": p["v"] - mid} for p in level] for level in tiles[q][1]])
                    places.append((f"Massif{count}", len(variants), mid, np.ceil(high - low), q))
                pack(f"Massif{count}", variants, reach=(*REACH, 9000)[first:])
                group, weight = [], 0
            if key is not None:
                group.append(key)
                weight += size
    return places


def plain(places, top, roof, col, white, wood, seen):
    """The same country in a few hundred big triangles, for where meshes are not allowed. Goes into Horizon.luau."""
    m = 8
    at = (np.arange(NX)[::m], np.arange(NZ)[::m])
    pick = lambda a, f=None: (a if f is None else f(a, m))[np.ix_(*at)]
    h = pick(nd.minimum_filter(top, 5)) * .35 + pick(top) * .65
    room = pick(roof, nd.minimum_filter)
    h = np.minimum(h, room - 6)
    view = np.clip(pick(seen, nd.minimum_filter), 700, 6000)
    crest = smooth((h - nd.gaussian_filter(h, 5)) / 130)  # what stands against the sky counts most
    tall = view * .05 * (1.5 - 1.15 * crest)
    pts, f = follow(h[..., None], tall, tall, tall, np.where(room < 1e8, room - h, 1e6), np.zeros((0, 2), np.int64), PLAIN)
    x, z, y = X0 + pts[:, 0] * m * STEP, Z0 + pts[:, 1] * m * STEP, h[pts[:, 0], pts[:, 1]]
    looks, rows = [], []
    for a, b, c in f:
        # What most of the ground under it is: snow, wood, or whatever colour it has.
        w = np.random.default_rng(1).dirichlet((1, 1, 1), 60)
        q = (w @ pts[[a, b, c]] * m).round().astype(int)
        q = np.minimum(q, [NX - 1, NZ - 1])
        if (seen[q[:, 0], q[:, 1]] > 1e8).all():
            continue
        cx, cz = q.mean(0)
        home = next((k for k, place in enumerate(places) if within(place, X0 + cx * STEP, Z0 + cz * STEP)), None)
        if home is None:
            continue
        kind = 1 if white[q[:, 0], q[:, 1]].mean() > .55 else 2 if wood[q[:, 0], q[:, 1]].mean() > .5 else 3
        tone = "".join(f"{int(v * 255):02X}" for v in np.clip(col[q[:, 0], q[:, 1]].mean(0), 0, 1))
        rows.append(f"{home + 1} {a + 1} {b + 1} {c + 1} {kind} {tone}")
    tiles = ",".join(f"{name} {variant} " + " ".join(str(int(v)) for v in (*mid, *size)) for name, variant, mid, size, _ in places)
    data = f'local COUNTRY = {{\n\ttiles = "{tiles}",\n\tpoints = "' + ",".join(f"{int(a)} {int(b)} {int(c)}" for a, b, c in zip(x, y, z)) + f'",\n\tfaces = "{",".join(rows)}",\n}}\n'
    path = os.path.join(GAME, "src/server/World/Horizon.luau")
    text = open(path).read()
    a = text.index("local COUNTRY = {")
    b = text.index("\n}\n", a) + 3
    with open(path, "w") as out:
        out.write(text[:a] + data + text[b:])
    print(len(rows), "plain triangles", len(data) // 1024, "KB")


def within(place, x, z):
    _, _, mid, size, _ = place
    return abs(x - mid[0]) <= size[0] / 2 + 1 and abs(z - mid[2]) <= size[2] / 2 + 1


PLAIN = 720  # triangles in the plain version of it all
ROOM = 180000  # characters that go into one module


if __name__ == "__main__":
    os.makedirs(WORK, exist_ok=True)
    stages = [shape, skin, sight, mesh]
    first = sys.argv[1] if len(sys.argv) > 1 else "shape"
    for stage in stages[[q.__name__ for q in stages].index(first):]:
        t = time.time()
        stage()
        print(stage.__name__, round(time.time() - t, 1), "s", flush=True)
