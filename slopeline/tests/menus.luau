-- Every page, every button: each has to do something. Then what a player chose has to come
-- back after they rejoin, and nobody can talk the server into tricks they did not land.
local G = require("./session")
local process = require("@lune/process")
local Mock = G.Mock
local Enum = require("@lune/roblox").Enum
local raw = Mock.raw
local fails = 0
local function check(ok, msg)
	if not ok then fails += 1 end
	print((if ok then "  ok    " else "  FAIL  ") .. msg)
	for _, e in Mock.errors do print("  ERROR " .. tostring(e):sub(1, 700)) fails += 1 end
	table.clear(Mock.errors)
end
local RS = Mock.service("ReplicatedStorage")
G.waitFor("built", function() return RS:GetAttribute("Ready_Neon") end, 200)
local a = G.join("Ada", 101)
G.waitFor("menu", function() return G.button(a, "PLAY") end, 30)
local Router, State, Kit = a.mod("UI/Router"), a.mod("State"), a.mod("UI/Kit")
local Profiles = G.server.require(G.serverScript.Profiles)
local Catalog = G.server.require(G.shared.Catalog)
local Tricks = G.server.require(G.shared.Tricks)
local net = a.C.cache[G.shared.Net].Request
local asked, invoke = 0, net.InvokeServer
net.InvokeServer = function(self, ...) asked += 1 return invoke(self, ...) end
local Sessions = G.server.require(G.serverScript.Sessions)
local data = Profiles.get(a.player).data
local STEP = 1 / 10

---------------------------------------------------------------- buttons
local function picture()
	local out = {}
	local function walk(x, path)
		for k, d in x:GetChildren() do
			local at = path .. "/" .. k
			if d:IsA("GuiObject") then
				local s, p = d.Size, d.Position
				out[at] = `{d.Name} {d.Visible} {s.X.Scale} {s.X.Offset} {s.Y.Offset} {p.X.Scale} {p.X.Offset} {p.Y.Offset} {d.BackgroundColor3:ToHex()} {if d:IsA("TextLabel") then d.Text .. d.TextColor3:ToHex() else ""}`
			end
			walk(d, at)
		end
	end
	walk(a.player.PlayerGui, "")
	local list = {}
	for id, v in State.profile.settings do table.insert(list, `{id}={v}`) end
	for slot, id in State.profile.equipped do table.insert(list, `{slot}={id}`) end
	table.sort(list)
	out.state = `{State.scene} {Router.name} {State.profile.bolts} {asked} {table.concat(list, " ")}`
	return out
end
-- What differs between two pictures, leaving out whatever moves on its own.
local function moved(x, y, skip)
	local out = {}
	for k, v in x do if y[k] ~= v and not (skip and skip[k]) then out[k] = true end end
	for k in y do if x[k] == nil and not (skip and skip[k]) then out[k] = true end end
	return out
end
local function buttons()
	local out = {}
	for _, d in a.player.PlayerGui:GetDescendants() do
		if d:IsA("TextButton") then
			local on = true
			local x = d
			while x and x:IsA("GuiObject") do on = on and x.Visible x = x.Parent end
			if on then table.insert(out, d) end
		end
	end
	return out
end
local function title(b)
	for _, l in b:GetDescendants() do if l:IsA("TextLabel") and l.Text ~= "" then return l.Text end end
	return b.Name
end
local function off(b)
	for _, l in b:GetDescendants() do if l:IsA("TextLabel") and l.Text ~= "" and l.TextColor3 == Kit.Line then return true end end
	return false
end
local UIS = Mock.service("UserInputService")
local T = Enum.UserInputType
local function at(x, y) return { UserInputType = T.Touch, KeyCode = Enum.KeyCode.Unknown, UserInputState = Enum.UserInputState.Change, Position = Mock.Vector3.new(x, y, 0) } end
-- Sliders and the covers in the layout editor are dragged, everything else is clicked.
local function drags(b)
	local spec = Profiles.Settings[b.Name]
	return b.Name:find("^Move") ~= nil and b.Name ~= "Move them" or (spec ~= nil and type(spec[1]) == "number" and spec[2] ~= math.floor(spec[2]) or b.Name == "ambience" or b.Name == "effects")
end
local far = 0
local function press(b)
	if drags(b) then
		far = 60 - far -- there, and next time back
		local finger = at(400, 200)
		Mock.signalOf(b, "InputBegan"):Fire(finger)
		finger.Position = Mock.Vector3.new(400 - far, 200 - far, 0)
		Mock.signalOf(UIS, "InputChanged"):Fire(finger)
		Mock.signalOf(UIS, "InputEnded"):Fire(finger)
	else
		Mock.signalOf(b, "Activated"):Fire()
	end
end
local STATUS = { ["Wearing it"] = true, ["On your board"] = true, ["Riding it"] = true, ["Going without"] = true }

-- `open` puts the page up; `few` caps how many shop tiles are tried on one page.
local function sweep(name, open, few)
	local dead, tried, shut = {}, 0, 0
	open()
	Mock.run(1, STEP)
	local count = #buttons()
	local tiles = 0
	for k = 1, count do
		local b = buttons()[k]
		if not b then break end
		if Catalog.Items[b.Name] then
			tiles += 1
			if tiles > (few or 3) then continue end
		end
		if off(b) or STATUS[title(b)] then shut += 1 continue end
		if b.Parent:FindFirstChild("Move" .. b.Parent.Name) and b.Name:sub(1, 4) ~= "Move" then continue end -- under a cover in the layout editor
		local label = title(b)
		local function try(again: boolean?)
			local rest = picture()
			Mock.run(0.6, STEP)
			local now = picture()
			local drift = moved(rest, now)
			b = buttons()[k]
			if again then -- a page may have more or fewer buttons with something else picked
				for _, other in buttons() do if title(other) == label then b = other break end end
			end
			press(b)
			Mock.run(0.6, STEP)
			return next(moved(now, picture(), drift)) ~= nil
		end
		tried += 1
		local did = try()
		if not did then
			-- Perhaps it was already picked. Pick its neighbour first, then this one.
			for _, near in { k + 1, k - 1 } do
				open()
				Mock.run(1, STEP)
				local n = buttons()[near]
				if n and n.Parent == buttons()[k].Parent then
					press(n)
					Mock.run(0.8, STEP)
					if #buttons() >= k and try(true) then did = true break end
				end
			end
		end
		if not did then table.insert(dead, label) end
		open()
		Mock.run(0.8, STEP)
	end
	check(#dead == 0 and tried > 0, `{name}: {tried} buttons tried, {shut} switched off{if #dead > 0 then ", nothing happens on: " .. table.concat(dead, ", ") else ""}`)
end
local function page(name, args)
	return function()
		if name ~= "Pause" and (Sessions.of(a.player) or State.scene ~= "menu") then
			G.call(Router.nav.leave)
			Mock.run(1.5, STEP)
			G.call(Router.nav.home)
		end
		G.call(function()
			Router.show(name, if args then table.clone(args) else nil)
		end)
	end
end
local only = process.args[1]
local function group(name, fn) if not only or only == name then fn() end end

group("pages", function()
	data.bolts = 5000
	Profiles.touch(Profiles.get(a.player))
	sweep("Home", page("Home"))
	sweep("Play", page("Play"))
	sweep("Courses", page("Courses"))
	sweep("Goals", page("Goals"))
	sweep("Times", page("Times"))
	for _, tab in { "Sound", "Graphics", "Camera", "Riding", "Display", "Touch" } do sweep("Settings, " .. tab, page("Settings", { tab = tab })) end
	sweep("Controls", page("Controls"))
end)
group("wardrobe", function()
	data.bolts, data.xp = 900, 90000
	Profiles.touch(Profiles.get(a.player))
	for name, tabs in { Character = Catalog.RiderTabs, Skateboard = Catalog.BoardTabs, Shop = { { id = "Everything" }, { id = "Clothing" }, { id = "Skateboard" } } } do
		for _, tab in tabs do
			sweep(`{name}, {tab.id}`, function()
				page(name)()
				for _, b in buttons() do if title(b) == tab.id then press(b) break end end
			end, 2)
		end
	end
end)
group("ride", function()
	a.nav("play", "Alpine", "Free")
	G.waitFor("live", function() return a.mod("Ride").phase == "live" end, 20)
	Mock.run(1, STEP)
	sweep("Pause", page("Pause"))
	Router.close()
	G.call(Router.nav.leave)
	Mock.run(2, STEP)
	check(State.scene == "menu", `and leaving goes back to the menu ({State.scene} {Router.name})`)
end)

---------------------------------------------------------------- what is kept
group("kept", function()
	data.bolts, data.xp = 90000, 90000
	Profiles.touch(Profiles.get(a.player))
	Mock.run(1, STEP)
	local want = {}
	for name, spec in Profiles.Settings do
		local first, low, high = spec[1], spec[2], spec[3]
		want[name] = if type(first) == "boolean" then not first elseif type(first) == "number" then (if first == high then low else high) else nil
	end
	want.weather, want.steering = "Sunset", "Buttons"
	for name, v in want do State.set(name, v) end
	Mock.run(2, STEP)
	-- One of everything, bought where it has to be, and dyed where it can be.
	local worn, dyed = {}, {}
	for slot, items in Catalog.BySlot do
		local pick = items[#items]
		if Catalog.Dyes[slot] then for _, i in items do if i.dye then pick = i end end end
		if not State.profile.owned[pick.id] then a.ask("Buy", { id = pick.id }) end
		a.ask("Equip", { id = pick.id })
		worn[slot] = pick.id
		if Catalog.Dyes[slot] and pick.dye then
			local n = #Catalog.Dyes[slot].colors
			if a.ask("Dye", { id = pick.id, main = n, second = 2 }) then dyed[pick.id] = n end
		end
		Mock.run(0.6, STEP)
	end
	Mock.removePlayer(a.player)
	Mock.run(4, STEP)
	table.remove(G.clients, table.find(G.clients, a))
	a = G.join("Ada", 101)
	G.waitFor("menu again", function() return G.button(a, "PLAY") end, 30)
	local p = a.mod("State").profile
	local lost, n = {}, 0
	for name, v in want do n += 1 if p.settings[name] ~= v then table.insert(lost, `{name} {p.settings[name]}`) end end
	check(#lost == 0, `{n} settings come back after rejoining {table.concat(lost, ", ")}`)
	lost, n = {}, 0
	for slot, id in worn do n += 1 if p.equipped[slot] ~= id then table.insert(lost, `{slot} {p.equipped[slot]} not {id}`) end end
	check(#lost == 0, `{n} slots come back wearing what was chosen {table.concat(lost, ", ")}`)
	lost, n = {}, 0
	for id, main in dyed do
		n += 1
		local got = p.dyes[id]
		if not got or (type(got) == "table" and got[1] ~= main) then table.insert(lost, id) end
	end
	check(#lost == 0 and n > 0, `{n} colours come back {table.concat(lost, ", ")}`)
end)

---------------------------------------------------------------- what cannot be faked
group("fair", function()
	local st = a.mod("State")
	data = Profiles.get(a.player).data
	check(not a.ask("Wear", { id = "Nobody" }) and not a.ask("Wear", 4) and not a.ask("Wear"), "a rider that does not exist cannot be worn")
	if Catalog.Riders then
		local dear = table.clone(data.owned)
		a.ask("Wear", { id = Catalog.Riders[#Catalog.Riders].id })
		for slot, id in data.equipped do check(dear[id] == true, `{slot} from a whole rider is only worn if owned`) end
	end
	Mock.run(3, STEP)
	a.ask("Join", { course = "Alpine", mode = "Race", weather = "Meteors" })
	Mock.run(1, STEP)
	local lobby = RS:GetAttribute("Lobby_Alpine")
	check(lobby ~= nil and lobby:match("|(%a+)$") == "Live", "weather that does not exist turns into the live sky")
	a.nav("leave")
	Mock.run(2, STEP)
	a.ask("Join", { course = "Alpine", mode = "Race", weather = "Sunset" })
	local z = G.join("Zed", 404)
	G.waitFor("second", function() return z.mod("State").profile ~= nil end, 30)
	Mock.run(1, STEP)
	z.ask("Join", { course = "Alpine", mode = "Race", weather = "Foggy" })
	Mock.run(0.5, STEP)
	lobby = RS:GetAttribute("Lobby_Alpine")
	check(lobby ~= nil and lobby:match("^2|") ~= nil and lobby:match("|(%a+)$") == "Sunset", "the first rider in decides the weather, the second joins it")
	Mock.removePlayer(z.player)
	table.remove(G.clients, table.find(G.clients, z))
	a.nav("leave")
	Mock.run(2, STEP)

	local Ride = a.mod("Ride")
	local ollies = 0
	local seen = {}
	st.on("TrickScore", function(ids, r) table.insert(seen, { ids = ids, r = r }) if #ids == 0 or ids[1] == "Ollie" then ollies += 1 end end)
	G.autopilot(a, { tricks = true })
	a.nav("play", "Alpine", "Time")
	check(not a.ask("Trick", { ids = { "Kickflip" }, clean = true }), "no tricks before the start")
	G.waitFor("live", function() return Ride.phase == "live" end, 20)
	Mock.run(2, 1 / 60)
	local rider = Sessions.of(a.player)
	check(rider.score == 0 and Ride.st.mode ~= "air", "on the road with nothing scored")
	check(not a.ask("Trick", { ids = { "Kickflip", "Shove", "Grab", "Spin" }, clean = true }), "four tricks from the ground are refused")
	Mock.run(1, 1 / 60)
	check(not a.ask("Trick", { ids = {}, clean = true }), "so is an ollie that never left the road")
	check(rider.score == 0 and rider.landed == 0, "and neither scored")
	Mock.run(1.5, 1 / 60)
	-- A real jump, with everything in the book claimed for it
	local tries = 0
	repeat
		tries += 1
		G.waitFor("air", function() return Ride.st.mode == "air" and Ride.st.airTime > 0.35 and Ride.st.airTime < 0.45 end, 80)
		local ok = a.ask("Trick", { ids = { "Spin", "Spin", "Spin", "Spin", "Spin", "Spin" }, clean = true })
		local air = rider.air
		check(not ok, string.format("four spins in the first %.2f s of a jump are refused", air))
		Mock.run(1, 1 / 60)
	until tries >= 1
	G.waitFor("trick", function() return #seen >= 1 end, 60)
	G.autopilot(a, {}) -- and then just jumps
	G.waitFor("ollie", function() return ollies >= 1 end, 60)
	check(ollies >= 1 and #seen > ollies, `{#seen} landings scored, {ollies} of them plain jumps`)
	local last = seen[#seen].r
	check(last.total == rider.score and last.count == rider.landed, `the display shows the server's total, {rider.score} points for {rider.landed} tricks`)
	local sum = 0
	for _, s in seen do sum += s.r.score end
	check(math.abs(sum - rider.score) <= 0, "which is the sum of what each landing was worth")
	local score = rider.score
	a.ask("Trick", { ids = { "Kickflip" }, clean = true })
	check(rider.score == score, "one jump cannot be cashed in twice")
	-- The sums themselves
	local one = Tricks.score({ "Kickflip" }, 0.6, true, {})
	local two, times = Tricks.score({ "Kickflip", "Shove" }, 0.6, true, {})
	check(times == 2 and two == math.floor((120 + 100) * 2 * 1.25 + 0.5) and one == 150, "two tricks in one jump count double")
	local twelve = Tricks.score({ "Spin", "Spin", "Spin", "Spin", "Spin", "Spin", "Spin", "Spin" }, 3, true, {})
	local four, most = Tricks.score({ "Spin", "Spin", "Spin", "Spin" }, 3, true, {})
	check(most == 4 and twelve == four, "and past four nothing more is counted")
end)
local said = {}
for _, w in Mock.warnings do if not said[w] then said[w] = true print("  warn: " .. w:sub(1, 200)) end end
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
