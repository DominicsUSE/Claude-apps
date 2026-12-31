-- Writes the land beside the alpine road as numbers, for models that are fitted to it (rock.py, water.py):
--   cd slopeline; lune run art/alps/land.luau <dir>
-- land.bin: tiles of 32 x 32 heights and road distances, 2 studs apart. road.txt: the road's own points.
local fs = require("@lune/fs")
local process = require("@lune/process")
local Mock = require("../../tests/mock")
local OUT = process.args[1]
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local S = Mock.environment("server")
local done = false
S.env.task.spawn(function()
	local Land, Courses = S.require(shared.Land), S.require(shared.Courses)
	local course = Courses.get("Alpine")
	local ground, chunks = Land.forCourse(course, Land.Styles.Alpine)
	local n = 0
	for _ in chunks do n += 1 end
	local STEP, N = 2, 32
	local data, at = buffer.create(n * (8 + N * N * 8)), 0
	for _, c in chunks do
		buffer.writei32(data, at, c[1])
		buffer.writei32(data, at + 4, c[2])
		at += 8
		for i = 0, N - 1 do
			for j = 0, N - 1 do
				local h, edge = ground(c[1] * 64 + i * STEP, c[2] * 64 + j * STEP)
				buffer.writef32(data, at, h)
				buffer.writef32(data, at + 4, edge)
				at += 8
			end
		end
	end
	fs.writeFile(OUT .. "/land.bin", buffer.readstring(data, 0, at))
	local rows = {}
	for _, path in course.paths do
		for i = path.i0, path.i1 do
			local p, r = path.P[i], path.R[i]
			table.insert(rows, string.format("%d %d %.4f %.4f %.4f %.5f %.5f %.5f %.3f", if path == course.main then 0 else 1, i, p.X, p.Y, p.Z, r.X, r.Y, r.Z, path.half[i]))
		end
	end
	fs.writeFile(OUT .. "/road.txt", table.concat(rows, "\n"))
	done = true
end)
for _ = 1, 4000 do if done or #Mock.errors > 0 then break end Mock.run(1 / 30, 1 / 30) end
for _, e in Mock.errors do print("ERROR", e) end
