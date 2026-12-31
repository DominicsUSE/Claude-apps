local fs = require("@lune/fs")
local Loader = require("./loader")
local Courses = Loader.require("src/shared/Courses")
local Land = Loader.require("src/shared/Land")
local course = Courses.get("Alpine")
local ground = Land.forCourse(course, Land.Styles.Alpine)
local out = {}
for i = 1, course.n do local p, r = course.main.P[i], course.main.R[i] out[i] = string.format("%.1f,%.1f,%.1f,%.3f,%.3f,%.1f", p.X, p.Y, p.Z, r.X, r.Z, course.main.half[i]) end
fs.writeFile("/home/claude/realm/road.csv", table.concat(out, "\n"))
local zs = {}
for _, z in course.zones do table.insert(zs, string.format("%s,%d,%d,%s", z.kind, z.s0, z.s1, tostring(z.side))) end
fs.writeFile("/home/claude/realm/zones.csv", table.concat(zs, "\n"))
local lo, hi = {math.huge, math.huge}, {-math.huge, -math.huge}
for i = 1, course.n do local p = course.main.P[i] lo[1] = math.min(lo[1], p.X) lo[2] = math.min(lo[2], p.Z) hi[1] = math.max(hi[1], p.X) hi[2] = math.max(hi[2], p.Z) end
print("box", lo[1], lo[2], hi[1], hi[2], "top", course.top, "bottom", course.bottom, "n", course.n, "len", course.length, "branches", #course.branches)
local G = 8
local x0, z0 = math.floor((lo[1] - 320) / G) * G, math.floor((lo[2] - 320) / G) * G
local x1, z1 = hi[1] + 320, hi[2] + 320
local rows = {}
for z = z0, z1, G do
	local row = {}
	for x = x0, x1, G do
		local h, e = ground(x, z)
		if e < 262 then table.insert(row, string.format("%.1f:%.0f", h, e)) else table.insert(row, "") end
	end
	table.insert(rows, table.concat(row, ","))
end
fs.writeFile("/home/claude/realm/near.csv", string.format("%d,%d,%d\n", x0, z0, G) .. table.concat(rows, "\n"))
