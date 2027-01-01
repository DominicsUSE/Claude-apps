-- Hair that hangs:  lune run tests/hair [style ...] [hat ...]
-- Every style with every kind of headwear is put on a rider, then the rider is thrown about: standing,
-- pushing off, 120 studs a second, hard turns, a jump, a landing, a crash, a head that whips round, and
-- the stances of the game, where the chest is bowed or turned under a head that looks ahead.
-- Hair has to keep its length, stay out of the head and the back, stay under a brim and come to rest. It bends
-- in a curve, never at one place, and the chains of one sheet stay beside each other. In the tuck, where the camera
-- looks at the back, the sheet lies along the spine, a share of it on either side, and a braid never ends up in the air.
-- And where it covers the ears, no ear of any face may look out of it.
local process = require("@lune/process")
local G = require("./session")
local Mock = G.Mock
Mock.meshApi = true
G.waitFor("boot", function() return Mock.service("ReplicatedStorage"):GetAttribute("Boot") == "Ready" end, 60)
local a = G.join("Ada", 101)
Mock.run(1, 1 / 30)
local Body, Catalog = a.C.require(G.shared.Body), a.C.require(G.shared.Catalog)
local Wardrobe, Tailor, Stock, Poser = a.mod("Wardrobe"), a.mod("Tailor"), a.mod("Stock"), a.mod("Poser")
local W = Mock.service("Workspace")
local CF, V3 = Mock.CFrame, Mock.Vector3
-- All of a slot, or those that were asked for
local function chosen(slot)
	local all, some = {}, {}
	for _, item in Catalog.Items do
		if item.slot == slot then
			table.insert(all, item.id)
			if table.find(process.args, item.id) then table.insert(some, item.id) end
		end
	end
	return if #some > 0 then some else all
end
local styles, hats = chosen("Hair"), chosen("Headwear")
local bad, tried, moved, spent, frames = 0, 0, 0, 0, 0
local swung, bent, near, strays, hangs = {}, {}, {}, {}, {}
local function fail(...) bad += 1 if bad < 30 then print("FAIL", ...) end end
local MOVES = {
	stand = function(t) return CF.new(0, 0, 0) end,
	push = function(t) return CF.new(0, 0, -(if t < 1 then 40 * t * t else 40 + 80 * (t - 1))) end,
	fast = function(t) return CF.new(math.sin(t * 3) * 0.4, math.abs(math.sin(t * 11)) * 0.1, -120 * t) * CF.Angles(-0.5, 0, 0) end,
	carve = function(t) return CF.new(math.sin(t * 2) * 30, 0, -70 * t) * CF.Angles(0, math.cos(t * 2) * -0.7, math.sin(t * 2) * 0.6) end,
	jump = function(t) local x = t % 1.6 return CF.new(0, if x < 1 then 16 * x * (1 - x) * 2 else 0, -60 * t) * CF.Angles(math.sin(t * 4) * 0.3, 0, 0) end,
	cruise = function(t) return CF.new(0, 0, 10 * math.cos(t * 2) - 80 * t) end, -- a little faster and a little slower
	spin = function(t) return CF.new(0, 0, -50 * t) * CF.Angles(0, t * 9, 0) end,
	crash = function(t) return CF.new(0, 0, -(if t < 1 then 100 * t else 100)) * CF.Angles(if t > 1 then math.min((t - 1) * 8, 1.4) else 0, 0, 0) end,
}
-- Riders stand sideways on the board and look along -X
local STANCES = {
	tuck = { "tuck", 0, 110 }, ["tuck, turning"] = { "tuck", 1, 90 }, roll = { "roll", 0, 60 }, ["roll, left"] = { "roll", -1, 60 }, ["roll, right"] = { "roll", 1, 60 },
	["roll, thrown over"] = { "roll", 0, 60 }, kick = { "push", 0, 30 }, brake = { "brake", 0, 50 }, air = { "air", 0, 70 },
}
local OVER = { V3.new(0.35, 1.19, -0.14), V3.new(0.47, 0.98, -0.27), V3.new(0.63, 0.77, -0.31), V3.new(0.86, 0.62, -0.27), V3.new(1.01, 0.65, -0.1), V3.new(1.06, 0.65, 0.2) }
local plain, posed = {}, {}
for key, limb in Body.Limbs do plain[key] = CF.new(limb[1]) end
for name, s in STANCES do
	local m = Body.rig()
	m.Parent = W
	m.PrimaryPart.Anchored = true
	m.PrimaryPart.CFrame = CF.new(0, 0, 0)
	local rig = Poser.rig(m, nil)
	rig.seed = 9.7 -- else every run sways in its own way. Of six that were tried this one is the hardest on the hair
	for k = 1, 60 do Poser.pose(rig, s[1], s[2], nil, 0, 60, 1 / 30, k / 30, 10) end
	Mock.solveJoints(m)
	posed[name] = {}
	for key in Body.Limbs do posed[name][key] = m[key].CFrame end
	m:Destroy()
	MOVES[name] = function(t) return CF.new(-s[3] * t, math.abs(math.sin(t * 11)) * 0.05, 0) end
end
local function look(style, hat)
	local r = table.clone(Catalog.unpack(Catalog.Riders[1].wear))
	r.Hair, r.Headwear, r.Build = style, hat, "Average" -- the build whose trunk is measured below
	return r
end
for _, style in styles do
	for _, hat in hats do
		local equipped = look(style, hat)
		local covered = hat ~= "BareHead"
		local count, tails, sheet = 0, 0, false
		for _, piece in Tailor.rider(equipped) do
			if piece.garment == style or piece.garment == style .. "Under" then
				count += 1
				if (piece.garment == style .. "Under") ~= covered then fail(style, hat, "wears the wrong cut") end
				if piece.chain and not piece.link then tails += 1 end
				if piece.chains then tails, sheet = tails + #piece.chains, true end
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
		local dressings = 0
		Wardrobe.wear(m, pack, { fixed = 0, keep = true, ready = function() dressings += 1 end })
		G.waitFor("dressed", function() return Wardrobe.of(m).shown ~= nil end, 60)
		local d = Wardrobe.of(m)
		local head = m.Head
		for name, path in MOVES do
			local start = CF.new(0, 9000, 0)
			local far, rest = 0, 0
			local free = 0
			for _, h in d.hangs do h.strand.fresh, h.strand.beat = true, 0 free = math.max(free, h.strand.loose) end
			-- Limbs by hand: the stand-in does not solve joints. Into a stance one goes from rolling
			local pose = posed[name]
			local wrong = {} -- what, for how many points, the worst of them
			-- The chest changes stance in 0.3 seconds here, with a late frame in the middle of it, and comes up under the hair. So
			-- much as this may slip into the rider while it does, and nothing before or after
			local slips, t = {}, 0
			local function note(what, k, x, way)
				if pose and t > 0.5 and t < 0.9 and what:sub(1, 7) == "in the " then
					slips[what] = (slips[what] or 0) + 1
					if slips[what] <= 4 then return end
				end
				local w = wrong[what] or { 0, x, k }
				wrong[what] = { w[1] + 1, if x * way > w[2] * way then x else w[2], if x * way > w[2] * way then k else w[3] }
			end
			local aside, left, right, counted = 0, 0, 0, 0
			for f = 1, if pose then 150 else 300 do
				local dt = if f % 37 == 0 then 0.09 else 1 / 60 -- and a late frame now and then
				t += dt
				local at = start * path(t)
				for key, limb in d.limbs do
					local own = plain[key]
					if pose then own = own:Lerp(posed.roll[key], math.min(t / 0.3, 1)):Lerp(pose[key], math.clamp((t - 0.5) / 0.3, 0, 1)) end
					limb.CFrame = at * own
				end
				if name == "roll, thrown over" and f == 30 then -- as a gust lays a braid out over the arm: it may not catch there
					local trunk = d.limbs.UpperTorso.CFrame
					for _, h in d.hangs do
						local s = h.strand
						if sheet or s.lay[#s.lay] >= 0 then continue end
						local tie, last = head.CFrame * s.rest[1], V3.zero
						for k in s.p do
							local q = OVER[math.min(k, #OVER)]
							last += (trunk * V3.new(q.X * math.sign(s.rest[1].X), q.Y, q.Z) - tie - last).Unit * s.long[k]
							s.p[k], s.v[k] = last, V3.zero
						end
					end
				end
				local clock = os.clock()
				Wardrobe.face(d, "set", dt, t + 20000) -- nobody starts to ride when their computer does
				spent += os.clock() - clock
				frames += 1
				local sum, back, least, most = 0, 0, 9, -9
				for _, h in d.hangs do
					local s = h.strand
					local last = V3.zero
					if pose and t > 1.3 then
						local tip, n = s.p[#s.p], #s.p
						local x = d.limbs.UpperTorso.CFrame:PointToObjectSpace(head.CFrame * s.rest[1] + tip).X
						if sheet and s.lay[n] > 0.5 then -- how far from the spine this part of the sheet lies
							sum, back, least, most = sum + x, back + 1, math.min(least, x), math.max(most, x)
						elseif not sheet and s.lay[n] < 0 and math.abs(x) > 0.6 then
							-- A braid from the front that got out over the arm: how much of its height it still hangs down. By the
							-- neck a short one may lie on the shoulder
							local down = tip.Y / (s.rest[n + 1].Y - s.rest[1].Y)
							hangs[name] = math.min(hangs[name] or 9, down)
							if down < 0.6 then note("ends up in the air", n, down, -1) end
						end
					end
					for k, p in s.p do
						if p ~= p or p.Magnitude > 9 then fail(style, hat, name, "lost", k) break end
						if math.abs((p - last).Magnitude - s.long[k]) > 0.01 then note("stretched", k, math.abs((p - last).Magnitude - s.long[k]), 1) end
						last = p
						local x = head.CFrame:PointToObjectSpace(head.CFrame * s.rest[1] + p) - V3.new(0, 0.2, -0.17)
						local e = V3.new(x.X / 0.52, x.Y / 0.58, x.Z / 0.58)
						if e.Magnitude < 0.97 then note("in the head", k, e.Magnitude, -1) end
						-- The trunk as it was measured in a shirt
						local b = d.limbs.UpperTorso.CFrame:PointToObjectSpace(head.CFrame * s.rest[1] + p) - V3.new(0, -0.26, -0.03)
						local deep = (math.abs(b.X / 0.79) ^ 3 + math.abs(b.Y / 0.98) ^ 3 + math.abs(b.Z / 0.48) ^ 3) ^ (1 / 3)
						if deep < 0.98 then note("in the back", k, deep, -1) end
						b -= V3.new(0, 0.68, 0.04)
						e = V3.new(b.X / 1.03, b.Y / 0.34, b.Z / 0.38)
						if e.Magnitude < 0.72 then note("in the shoulder", k, e.Magnitude, -1) end -- for a frame, where it slips over the ridge
						if s.roof then
							local off = head.CFrame:PointToObjectSpace(head.CFrame * s.rest[1] + p) - s.roof[1]
							local over = off:Dot(s.roof[2])
							over -= math.max((off - s.roof[2] * over).Magnitude - 0.75, 0) -- brims end there
							if over > 0.03 then note("through the brim", k, over, 1) end
						end
					end
					local before, drawn = nil, nil
					for k = 1, #s.p do
						local way, own = (s.p[k] - (s.p[k - 1] or V3.zero)).Unit, (s.rest[k + 1] - s.rest[k]).Unit
						if before then
							local bend = math.acos(math.clamp(way:Dot(before), -1, 1)) - math.acos(math.clamp(own:Dot(drawn), -1, 1))
							bent[name] = math.max(bent[name] or 0, bend)
							if bend > 1.15 then note("bends at one place", k, bend, 1) end
						end
						before, drawn = way, own
					end
					for _, b in s.beside or {} do
						local k = math.min(#s.p, #b.s.p)
						local apart = (s.p[k] + head.CFrame.Rotation * (s.rest[1] - b.s.rest[1]) - b.s.p[k]).Magnitude / (s.rest[k + 1] - b.s.rest[k + 1]).Magnitude
						near[name] = math.min(near[name] or 9, apart)
						if apart < 0.6 then note("loses its width", k, apart, -1) end
					end
					local tip = head.CFrame.Rotation:Inverse() * s.p[#s.p] - (s.rest[#s.rest] - s.rest[1])
					far = math.max(far, tip.Magnitude)
					if name == "cruise" and f > 60 then h.low, h.high = math.min(h.low or 9, tip.X), math.max(h.high or -9, tip.X) end
					if name == "cruise" and f == 300 and s.loose >= 1 and h.high - h.low < 0.7 then fail(style, hat, "trembles where it should stream", h.high - h.low) end
					-- A tail comes to rest as it was drawn, a sheet of hair on the shoulders
					if name == "stand" and f == 300 and tip.Magnitude > (if sheet then 0.45 else 0.12) then fail(style, hat, "does not come to rest", tip.Magnitude) end
					if name == "stand" and f == 240 then h.was = s.p[#s.p] end
					if name == "stand" and f == 300 and (s.p[#s.p] - h.was).Magnitude > 0.04 then fail(style, hat, "never lies still", (s.p[#s.p] - h.was).Magnitude) end
				end
				if back > 0 then aside, left, right, counted = aside + sum / back, left + least, right + most, counted + 1 end
			end
			if counted > 0 then
				aside, left, right = aside / counted, left / counted, right / counted
				strays[name] = math.max(strays[name] or 0, math.abs(aside))
				if name:find("tuck") and (math.abs(aside) > (if name == "tuck" then 0.28 else 0.45) or name == "tuck" and (left > -0.1 or right < 0.1)) then
					fail(style, hat, name, string.format("lies to one side of the back: %.2f studs off the spine, from %.2f to %.2f", aside, left, right))
				end
			end
			for what, w in wrong do
				-- The sheet may touch the back for three frames in a turn, no deeper than this: it gives in to the shirt rather than fold
				if what == "in the back" and w[1] <= 3 and w[2] > 0.95 then continue end
				-- It swings round for a few frames: a braid up to a quarter of a second. By where the flutter stands it is none to 11 frames
				if what == "loses its width" and w[1] <= 12 or what == "ends up in the air" and w[1] <= 15 then continue end
				fail(style, hat, name, what, `{w[1]} times, at worst {w[2] * 1000 // 1 / 1000} at link {w[3]}`)
			end
			swung[name] = math.max(swung[name] or 0, far)
			-- Hair that is one with the head's gives way little, but it is not frozen
			if name ~= "stand" and far < (if free < 0.5 then 0.02 else 0.08 * free) then fail(style, hat, name, "does not move", far) end
		end
		Mock.run(0.5, 1 / 30)
		if dressings ~= 1 then fail(style, hat, "was dressed", dressings, "times") end
		m:Destroy()
	end
end
-- Straight out from every point of an ear there has to be hair, or the hat, with a little to spare for
-- hair that swings
local home, seen = Body.Limbs.Head[1], 0
for _, item in Catalog.Items do
	if item.slot ~= "Face" then continue end
	for _, style in styles do
		for _, hat in hats do
			local cut = style .. (if hat == "BareHead" then "" else "Under")
			local kinds = { Cap = "cap", BareHead = "open", SkateLid = "lid", Aero = "lid", FullFace = "lid" }
			if style == "Shaved" or not Stock.covers(cut, kinds[hat] or "hat") then continue end
			local equipped, ear, over = look(style, hat), {}, {}
			equipped.Face = item.id
			for _, piece in Tailor.rider(equipped) do
				if piece.garment == item.id and piece.skin and not piece.name then
					for _, p in piece.make(0).p do
						if math.abs(p.X) > 0.33 and p.Y > 5.32 and p.Y < 5.67 and p.Z > -0.34 and p.Z < -0.05 then table.insert(ear, p) end
					end
				elseif piece.garment == cut or piece.garment == hat then
					local s = piece.make(0)
					local at = if piece.skin then V3.zero else home
					for k = 1, #s.f, 3 do
						local p, q, r = s.p[s.f[k]] + at, s.p[s.f[k + 1]] + at, s.p[s.f[k + 2]] + at
						if math.max(math.abs(p.X), math.abs(q.X), math.abs(r.X)) > 0.3 and math.max(p.Y, q.Y, r.Y) > 5.3 and math.min(p.Y, q.Y, r.Y) < 5.7 then table.insert(over, { p, q, r }) end
					end
				end
			end
			if #ear < 20 then fail(style, hat, item.id, "has no ears to look at") end
			seen += 1
			local out, where = 0, nil
			for _, e in ear do
				local way, hid = math.sign(e.X), false
				for _, t in over do
					local p, q, r = t[1], t[2], t[3]
					local whole = (q.Y - p.Y) * (r.Z - p.Z) - (r.Y - p.Y) * (q.Z - p.Z)
					local u = ((e.Y - p.Y) * (r.Z - p.Z) - (r.Y - p.Y) * (e.Z - p.Z)) / whole
					local v = ((q.Y - p.Y) * (e.Z - p.Z) - (e.Y - p.Y) * (q.Z - p.Z)) / whole
					if u >= 0 and v >= 0 and u + v <= 1 and (p.X + (q.X - p.X) * u + (r.X - p.X) * v) * way > math.abs(e.X) + 0.006 then hid = true break end
				end
				if not hid then out, where = out + 1, e end
			end
			if out > 0 then fail(style, hat, item.id, out, "points of the ears look out of the hair", where) end
		end
	end
end
-- Where Roblox will not bend meshes, hair that hangs still has to be in its own place. Another face, for hair nobody wears yet
for _, style in styles do
	local equipped = look(style, "BareHead")
	equipped.Face = "Face3"
	a.mod("Shapes").stiff, Mock.stiff = false, true
	local m = Body.rig()
	m.Parent = W
	m.PrimaryPart.Anchored = true
	Wardrobe.wear(m, Catalog.pack(equipped, {}), { fixed = 0, keep = true })
	G.waitFor("stiff", function() return Wardrobe.of(m).shown ~= nil end, 60)
	for _, w in Wardrobe.of(m).shown do
		if not (w.g.chain or w.g.chains) or #w.g.pieces > 1 then continue end
		local s = w.g.pieces[1].make(0)
		local low, high = s.p[1], s.p[1]
		for _, p in s.p do low, high = low:Min(p), high:Max(p) end
		if (w.at.Position - (low + high) / 2).Magnitude > 0.01 then fail(style, "lies", (w.at.Position - (low + high) / 2).Magnitude, "studs off where meshes do not bend") end
	end
	m:Destroy()
end
-- Whoever is dressed while there is no room for meshes gets them when there is
do
	local equipped = look(styles[1], "BareHead")
	equipped.Face = "Face4"
	a.mod("Shapes").stiff, Mock.stiff, Mock.room = false, false, 0
	local m = Body.rig()
	m.Parent = W
	m.PrimaryPart.Anchored = true
	Wardrobe.wear(m, Catalog.pack(equipped, {}), { fixed = 0, keep = true })
	Mock.run(70, 1 / 4)
	Mock.room = 8
	local function boxes() local n = 0 for _, w in Wardrobe.of(m).shown or {} do if not w.part:IsA("MeshPart") then n += 1 end end return n end
	G.waitFor("first", function() return Wardrobe.of(m).shown ~= nil end, 60)
	local first = boxes()
	G.waitFor("all", function() return boxes() == 0 end, 60)
	if first == 0 or boxes() > 0 then fail("short of room", first, "stand-ins at first and", boxes(), "in the end") end
	m:Destroy()
end
for _, e in Mock.errors or {} do fail(e) end
print(`{tried} looks, {moved} of them with hair that swings, {seen} with the ears under it, {spent / math.max(frames, 1) * 1e6 // 1} us a frame here, {bad} failures`)
for name, far in swung do
	print(`   {name}: the tip moves up to {far * 100 // 1 / 100} studs, no link turns more than {math.deg(bent[name] or 0) // 1} degrees from the one before` .. (if near[name] then `, a sheet keeps {near[name] * 100 // 1} % of its width` else "") .. (if strays[name] then `, its middle {strays[name] * 100 // 1 / 100} studs off the spine` else "") .. (if hangs[name] then `, a braid hangs down at least {hangs[name] * 100 // 1} % of its height` else ""))
end
process.exit(if bad > 0 then 1 else 0)
