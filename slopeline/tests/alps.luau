-- Unpacks every model in src/client/Alps and bakes it:  lune run tests/alps [name ...]
-- "1/3" takes every third model, starting with the first, so that parts can run side by side.
local fs = require("@lune/fs")
local process = require("@lune/process")
local Mock = require("./mock")
Mock.meshApi = true
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local client = Mock.mount(Mock.service("Workspace"), Mock.ROOT .. "/src/client", "Client")
local C = Mock.environment("client")
local Alps, Shapes = C.require(client.Alps), C.require(client.Shapes)
local bad, total, text = 0, 0, 0
local function check(ok, why) if not ok then bad += 1 print("BAD", why) end end
local names = {}
for _, f in fs.readDir(Mock.ROOT .. "/src/client/Alps") do
	local n = f:match("^(%w+)%.luau$")
	if n and n ~= "init" and (#process.args == 0 or table.find(process.args, n)) then table.insert(names, n) end
end
table.sort(names)
local part, parts = (process.args[1] or ""):match("^(%d+)/(%d+)$")
if part then
	names = {}
	for _, f in fs.readDir(Mock.ROOT .. "/src/client/Alps") do
		local n = f:match("^(%w+)%.luau$")
		if n and n ~= "init" then table.insert(names, n) end
	end
	table.sort(names)
	local own = {}
	for k, n in names do if k % tonumber(parts) == tonumber(part) % tonumber(parts) then table.insert(own, n) end end
	names = own
end
for _, name in names do text += #fs.readFile(`{Mock.ROOT}/src/client/Alps/{name}.luau`) end
local done = false
C.env.task.spawn(function()
for _, name in names do
	local item = Alps.item(name)
	local line = {}
	for v, levels in item.variants do
		check(#levels == #item.reach, `{name}: {#levels} levels, {#item.reach} distances`)
		local before = math.huge
		for k, level in levels do
			local tris = 0
			for q, piece in level do
				local s = Alps.shape(item, piece)
				local at = `{name} variant {v} level {k} piece {q}`
				check(#s.p == piece.points and #s.f == piece.faces * 3, at .. ": wrong size")
				check(piece.faces <= 20000 and piece.points <= 60000, at .. ": too big for Roblox")
				for _, i in s.f do if i < 1 or i > #s.p then check(false, at .. ": loose corner") break end end
				for i = 1, #s.p, 37 do if math.abs(s.n[i].Magnitude - 1) > 0.02 then check(false, at .. ": bad normal") break end end
				check(piece.color == nil or #piece.color == 6, at .. ": colour")
				tris += piece.faces
				if not table.find({ "0" }, process.env.BAKE or "") and v == 1 then
					local part = Shapes.bake(s)
					check(part ~= nil, at .. ": not baked")
				end
			end
			check(tris < before, `{name} level {k} is no lighter than the one before`)
			before = tris
			if v == 1 then table.insert(line, `{tris} in {#level}`) end
			total += tris
		end
	end
	print(name, #item.variants .. " variants", table.concat(line, " / "))
end
do -- a mesh is the same whether the engine takes it in bunches or not
	local function made()
		-- A player who has just joined: once bunches have worked, the game stays with them.
		local fresh = Mock.environment("client")
		local alps, shapes = fresh.require(client.Alps), fresh.require(client.Shapes)
		local item = alps.item(names[1])
		local part = shapes.bake(alps.shape(item, item.variants[1][1][1]))
		return Mock.contentData(Mock.raw[part].props._mesh)
	end
	local a = made()
	Mock.bunches = false
	local b = made()
	Mock.bunches = true
	local same = #a.v == #b.v and #a.f == #b.f and #a.f > 0
	for k, f in a.f do
		for q = 1, 3 do
			for _, list in { "v", "n", "t", "c" } do
				if a[list] then
					local x, y = if list == "v" then f else f[list], if list == "v" then b.f[k] else b.f[k][list]
					same = same and a[list][x[q]] == b[list][y[q]]
				end
			end
		end
	end
	check(same, "in bunches and one by one: not the same mesh")
end
print(#names, "models", total, "triangles", text // 1024, "KB", bad, "bad")
done = true
end)
for _ = 1, 400000 do if done or #Mock.errors > 0 then break end Mock.run(1 / 30, 1 / 30) end
for _, e in Mock.errors do print("ERROR", e) end
check(done, "never finished")
for _, e in Mock.errors do print("ERROR", e) end
process.exit(if bad + #Mock.errors > 0 then 1 else 0)
