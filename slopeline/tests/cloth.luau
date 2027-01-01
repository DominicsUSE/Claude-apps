-- Cuts every item in the catalogue at both levels of detail and checks the geometry is sound:
--   lune run tests/cloth
local process = require("@lune/process")
local G = require("./session")
local a = G.join("Ada", 101)
local Tailor, Catalog = a.mod("Tailor"), a.C.require(G.shared.Catalog)
local fails, n, most = 0, 0, 0
local seen = {}
local function check(pieces, what)
	for _, p in pieces do
		for level = 0, 1 do
			local key = p.key .. "#" .. level
			if seen[key] then continue end
			seen[key] = true
			n += 1
			local ok, s = pcall(p.make, level)
			local why
			if not ok then why = tostring(s) else
				if #s.f == 0 and not p.fine then why = "is empty" end
				if #s.f / 3 > 20000 or #s.p > 60000 then why = "is too big for one mesh" end
				for k, v in s.p do
					if v ~= v or v.Magnitude > 9 then why = "has a broken point " .. tostring(v) break end
					local m = s.n[k]
					if m ~= m or math.abs(m.Magnitude - 1) > 0.01 then why = "has a broken normal " .. tostring(m) break end
				end
				-- Clipped hair wears specks that let the skin through: the map gets the dye, and thins out with the cut
				if p.map == "stubble" then
					local lo, hi = 1, 0
					for _, t in s.t do lo, hi = math.min(lo, t.Y), math.max(hi, t.Y) end
					if not p.dye then why = "has no dye for its map" elseif lo < 0 or hi > 1 or lo > 0.1 or hi < 0.37 then why = string.format("does not fade: %.2f to %.2f", lo, hi) end
				-- A surface map hides the colours a mesh has in itself. Shades of grey are only its shading, and may go.
				elseif p.map then
					for _, c in s.c or {} do
						local r, g, b = c // 65536, c // 256 % 256, c % 256
						if math.max(r, g, b) - math.min(r, g, b) > 24 then why = "wears the map " .. p.map .. " over its own colours" break end
					end
				end
			end
			if why then fails += 1 print("  FAIL  " .. key .. " " .. why) end
		end
	end
end
for slot, list in Catalog.BySlot do
	for _, item in list do
		local wear = table.clone(Catalog.Default)
		wear[slot] = item.id
		check(Tailor.rider(wear), item.id)
		check(Tailor.board(wear), item.id)
		-- What is left out under something else, and what each build does to the cut
		if slot == "Hair" then for _, hat in { "Beanie", "FullFace" } do wear.Headwear = hat check(Tailor.rider(wear), item.id .. " and " .. hat) end end
		if slot == "Eyewear" then wear.Headwear = "SkateLid" check(Tailor.rider(wear), item.id .. " over a helmet") end
		-- Clothes give way to what is strapped over them, and pads close up on bare skin
		if slot == "Back" or slot == "Pads" then
			for _, top in Catalog.BySlot.Top do wear.Top = top.id check(Tailor.rider(wear), item.id .. " and " .. top.id) end
			for _, bottom in Catalog.BySlot.Bottom do wear.Bottom = bottom.id check(Tailor.rider(wear), item.id .. " and " .. bottom.id) end
		end
		if slot == "Shoes" then wear.Bottom = "Shorts" check(Tailor.rider(wear), item.id .. " and shorts") end
		if slot == "Build" then for _, top in Catalog.BySlot.Top do wear.Top = top.id check(Tailor.rider(wear), item.id .. " and " .. top.id) end end
	end
end
local tally = {}
for _, p in Tailor.rider(Catalog.unpack("Skin3 Average Face1 Crop Hoodie Chinos Vulc BareHead BareEyes Slide NoBag")) do local k = p.key:match("^[^/]+") tally[k] = (tally[k] or 0) + #p.make(0).f // 3 tally.far = (tally.far or 0) + (if p.fine then 0 else #p.make(1).f // 3) end
for _, p in Tailor.board(Catalog.unpack("Street Bolt Collage")) do local k = p.key:gsub("[%d%-]+$", "") tally[k] = (tally[k] or 0) + #p.make(0).f // 3 tally.farBoard = (tally.farBoard or 0) + (if p.fine then 0 else #p.make(1).f // 3) end
for k, v in tally do print("  triangles", v, k) end
print(n .. " pieces cut")
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
