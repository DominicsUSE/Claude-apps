-- Writes the line of the alpine road, and the land beside it, for sights.py to build along:
--   lune run art/alps/sights_road.luau <out.json>
-- Run it again, and then sights.py, whenever the course or the shape of its land changes.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Mock = require("../../tests/mock")
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local S = Mock.environment("server")
local Track, Land = S.require(shared.Track), S.require(shared.Land)
local course = S.require(shared.Courses).get("Alpine")
local ground = Land.forCourse(course, Land.Styles.Alpine)
local function round(n: number): number return math.floor(n * 1e4 + 0.5) / 1e4 end

local out = { length = course.length, finish = course.finishS, start = course.startS, top = course.top, bottom = course.bottom, half = {}, frames = {}, land = {}, outs = {}, zones = {} }
for _, z in course.zones do table.insert(out.zones, { z.kind, z.s0, z.s1, z.side }) end
for i = 1, course.n do
	local p, t, r, u = course.main.P[i], course.main.T[i], course.main.R[i], course.main.U[i]
	table.insert(out.half, round(course.main.half[i]))
	table.insert(out.frames, { round(p.X), round(p.Y), round(p.Z), round(t.X), round(t.Y), round(t.Z), round(r.X), round(r.Y), round(r.Z), round(u.X), round(u.Y), round(u.Z) })
end
-- Land every 12 studs of road: height above the road at these distances from its middle.
for lat = -232, 232, 8 do table.insert(out.outs, lat) end
for s = 0, course.length - 4, 12 do
	local row = {}
	for _, lat in out.outs do
		local p = Track.point(course.main, s, lat, 0).Position
		table.insert(row, round(math.max(ground(p.X, p.Z), -1e4)))
	end
	table.insert(out.land, row)
end
local b = course.branches[1]
out.branch = { i0 = b.i0, i1 = b.i1, half = b.half[b.i0 + 60], P = {} }
for i = b.i0, b.i1 do table.insert(out.branch.P, { round(b.P[i].X), round(b.P[i].Y), round(b.P[i].Z) }) end
fs.writeFile(process.args[1], serde.encode("json", out))
print(`{course.n} samples, {course.length} studs`)
