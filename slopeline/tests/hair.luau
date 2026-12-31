-- Hair that hangs:  lune run tests/hair [style ...]
-- Every style with every kind of headwear is put on a rider, then the rider is thrown about: standing,
-- pushing off, 120 studs a second, hard turns, a jump, a landing, a crash, a head that whips round.
-- Hair has to keep its length, stay out of the head and the back, stay under a brim and come to rest.
local process = require("@lune/process")
local G = require("./session")
local Mock = G.Mock
Mock.meshApi = true
G.waitFor("boot", function() return Mock.service("ReplicatedStorage"):GetAttribute("Boot") == "Ready" end, 60)
local a = G.join("Ada", 101)
Mock.run(1, 1 / 30)
local Body, Catalog = a.C.require(G.shared.Body), a.C.require(G.shared.Catalog)
local Wardrobe, Tailor, Stock = a.mod("Wardrobe"), a.mod("Tailor"), a.mod("Stock")
local W = Mock.service("Workspace")
local CF, V3 = Mock.CFrame, Mock.Vector3
local styles, hats = {}, {}
for _, item in Catalog.Items do
	if item.slot == "Hair" and (#process.args == 0 or table.find(process.args, item.id)) then table.insert(styles, item.id) end
	if item.slot == "Headwear" then table.insert(hats, item.id) end
end
local bad, tried, moved, spent, frames = 0, 0, 0, 0, 0
local swung = {}
local function fail(...) bad += 1 if bad < 30 then print("FAIL", ...) end end
local MOVES = {
	stand = function(t) return CF.new(0, 0, 0) end,
	push = function(t) return CF.new(0, 0, -(if t < 1 then 40 * t * t else 40 + 80 * (t - 1))) end,
	fast = function(t) return CF.new(math.sin(t * 3) * 0.4, math.abs(math.sin(t * 11)) * 0.1, -120 * t) * CF.Angles(-0.5, 0, 0) end,
	carve = function(t) return CF.new(math.sin(t * 2) * 30, 0, -70 * t) * CF.Angles(0, math.cos(t * 2) * -0.7, math.sin(t * 2) * 0.6) end,
	jump = function(t) local x = t % 1.6 return CF.new(0, if x < 1 then 16 * x * (1 - x) * 2 else 0, -60 * t) * CF.Angles(math.sin(t * 4) * 0.3, 0, 0) end,
	spin = function(t) return CF.new(0, 0, -50 * t) * CF.Angles(0, t * 9, 0) end,
	crash = function(t) return CF.new(0, 0, -(if t < 1 then 100 * t else 100)) * CF.Angles(if t > 1 then math.min((t - 1) * 8, 1.4) else 0, 0, 0) end,
}
local function look(style, hat)
	local r = table.clone(Catalog.unpack(Catalog.Riders[1].wear))
	r.Hair, r.Headwear = style, hat
	return r
end
for _, style in styles do
	for _, hat in hats do
		local equipped = look(style, hat)
		local covered = hat ~= "BareHead"
		local count, tails, ways = 0, 0, {}
		for _, piece in Tailor.rider(equipped) do
			if piece.garment == style or piece.garment == style .. "Under" then
				count += 1
				if (piece.garment == style .. "Under") ~= covered then fail(style, hat, "wears the wrong cut") end
				if piece.chain and not piece.link then tails += 1 end
			end
		end
		tried += 1
		if count == 0 and style ~= "Shaved" then fail(style, hat, "no hair at all") end
		if tails == 0 then continue end
		moved += 1
		local m = Body.rig()
		m.Parent = W
		local root = m.PrimaryPart
		root.Anchored = true
		local pack = Catalog.pack(equipped, {})
		m:SetAttribute("Wear", pack)
		Wardrobe.wear(m, pack, { fixed = 0, keep = true })
		G.waitFor("dressed", function() return Wardrobe.of(m).shown ~= nil end, 60)
		local d = Wardrobe.of(m)
		local head = m.Head
		for name, path in MOVES do
			local start = CF.new(0, 9000, 0)
			local far, rest = 0, 0
			local free = 0
			for _, h in d.hangs do h.strand.fresh = true free = math.max(free, h.strand.loose) end
			if free < 0.5 then free = 0 end
			-- Limbs by hand: the stand-in does not solve joints
			local own = {}
			for key, limb in d.limbs do own[key] = Body.Limbs[key][1] end
			local t = 0
			for f = 1, 300 do
				local dt = if f % 37 == 0 then 0.09 else 1 / 60 -- and a late frame now and then
				t += dt
				local at = start * path(t)
				for key, limb in d.limbs do limb.CFrame = at * CF.new(own[key]) end
				local clock = os.clock()
				Wardrobe.face(d, "set", dt, t)
				spent += os.clock() - clock
				frames += 1
				for _, h in d.hangs do
					local s = h.strand
					local last = V3.zero
					for k, p in s.p do
						if p ~= p or p.Magnitude > 9 then fail(style, hat, name, "lost", k) break end
						if math.abs((p - last).Magnitude - s.long[k]) > 0.01 then fail(style, hat, name, "stretched", k, (p - last).Magnitude, s.long[k]) end
						last = p
						local x = head.CFrame:PointToObjectSpace(head.CFrame * s.rest[1] + p) - V3.new(0, 0.2, -0.17)
						local e = V3.new(x.X / 0.52, x.Y / 0.58, x.Z / 0.58)
						if e.Magnitude < 0.97 then fail(style, hat, name, "in the head", k, e.Magnitude) end
						local b = d.limbs.UpperTorso.CFrame:PointToObjectSpace(head.CFrame * s.rest[1] + p) - V3.new(0, 0.02, 0.02)
						e = V3.new(b.X / 0.92, b.Y / 0.74, b.Z / 0.5)
						if e.Magnitude < 0.95 then fail(style, hat, name, "in the back", k, e.Magnitude) end
						b -= V3.new(0, 0.48, 0.01)
						e = V3.new(b.X, b.Y / 0.42, b.Z / 0.5)
						if e.Magnitude < 0.86 then fail(style, hat, name, "in the shoulder", k, e.Magnitude) end -- a hard landing presses it in a little
						if s.roof then
							local over = (head.CFrame:PointToObjectSpace(head.CFrame * s.rest[1] + p) - s.roof[1]):Dot(s.roof[2])
							if over > 0.03 then fail(style, hat, name, "through the brim", k, over) end
						end
					end
					local tip = head.CFrame.Rotation:Inverse() * s.p[#s.p] - (s.rest[#s.rest] - s.rest[1])
					far = math.max(far, tip.Magnitude)
					if name == "stand" and f == 300 and tip.Magnitude > 0.12 then fail(style, hat, "does not come to rest", tip.Magnitude) end
				end
			end
			swung[name] = math.max(swung[name] or 0, far)
			if name ~= "stand" and far < 0.08 * free then fail(style, hat, name, "does not move", far) end
		end
		m:Destroy()
	end
end
for _, e in Mock.errors or {} do fail(e) end
print(`{tried} looks, {moved} of them with hair that swings, {spent / math.max(frames, 1) * 1e6 // 1} us a frame here, {bad} failures`)
for name, far in swung do print(`   {name}: the tip moves up to {far * 100 // 1 / 100} studs`) end
process.exit(if bad > 0 then 1 else 0)
