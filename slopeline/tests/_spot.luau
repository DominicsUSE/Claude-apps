local process = require("@lune/process")
local Mock = require("./mock")
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local S = Mock.environment("server")
S.env.task.spawn(function()
	local Courses, Land, Realm = S.require(shared.Courses), S.require(shared.Land), S.require(shared.Realm)
	Realm.load()
	local course = Courses.get("Alpine")
	local ground = Land.forCourse(course, Land.Styles.Alpine)
	for _, c in { { -6804, 1532 }, { -6852, 1408 } } do
		print("around", c[1], c[2])
		for a = -3, 3 do
			local t = {}
			for b = -3, 3 do
				local x, z = c[1] + a * 4 + 2, c[2] + b * 4 + 2
				local g, e = ground(x, z)
				table.insert(t, string.format("%d/%d/%d", g, math.min(e, 9999), Realm.height(x, z)))
			end
			print("  " .. table.concat(t, "  "))
		end
	end
end)
for _, e in Mock.errors do print(e) end
process.exit(0)
