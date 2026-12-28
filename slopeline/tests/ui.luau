-- Plays to each screen and writes what is on it, so it can be drawn and looked
-- at: lune run tests/ui.luau <outdir> <WxH> <touch|keyboard> <set>
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local V2 = require("@lune/roblox").Vector2
local OUT, DIM, DEVICE, SET = process.args[1], process.args[2] or "1280x720", process.args[3] or "keyboard", process.args[4] or "menu"
local W, H = DIM:match("(%d+)x(%d+)")
require("./mock").viewport = V2.new(tonumber(W), tonumber(H))
local G = require("./session")
local Mock = G.Mock
Mock.raw[Mock.camera].props.ViewportSize = Mock.viewport
local writes = {}

local function u2(u) return { u.X.Scale, u.X.Offset, u.Y.Scale, u.Y.Offset } end
local function curve(seq, value, plain) if not seq then return { { 0, plain }, { 1, plain } } end local o = {} for _, k in seq.Keypoints do table.insert(o, { k.Time, value(k.Value) }) end return o end
local function solid(part, list)
	if part.Transparency >= 1 then return end
	local c = { part.CFrame:GetComponents() }
	local shape = if part.ClassName == "WedgePart" then "Wedge" elseif part.ClassName == "Part" then if part.Shape.Name == "CornerWedge" then "Corner" else part.Shape.Name else "Block"
	table.insert(list, { c = c, s = { part.Size.X, part.Size.Y, part.Size.Z }, h = part.Color:ToHex(), m = part.Material.Name, a = part.Transparency, k = shape })
end
local function dump(g)
	local n = { c = g.ClassName, n = g.Name, k = {} }
	if g:IsA("GuiObject") then
		if not g.Visible then return nil end
		n.p, n.s, n.a = u2(g.Position), u2(g.Size), { g.AnchorPoint.X, g.AnchorPoint.Y }
		n.bg, n.bt, n.r, n.z = g.BackgroundColor3:ToHex(), g.BackgroundTransparency, g.Rotation, g.ZIndex
		n.clip = g.ClipsDescendants or g.ClassName == "ScrollingFrame"
		if g:IsA("TextLabel") or g:IsA("TextButton") then
			n.t, n.f, n.ts, n.tc, n.tt = g.Text, g.Font.Name, g.TextSize, g.TextColor3:ToHex(), g.TextTransparency
			n.tx, n.ty, n.w = g.TextXAlignment.Name, g.TextYAlignment.Name, g.TextWrapped
		end
		if g.ClassName == "ViewportFrame" then
			n.parts = {}
			for _, d in g:GetDescendants() do if d:IsA("BasePart") then solid(d, n.parts) end end
			n.cam = { g.CurrentCamera.CFrame:GetComponents() }
			n.fov = g.CurrentCamera.FieldOfView
		end
	end
	for _, d in g:GetChildren() do
		if d.ClassName == "UICorner" then n.corner = { d.CornerRadius.Scale, d.CornerRadius.Offset }
		elseif d.ClassName == "UIStroke" then n.stroke = { d.Color:ToHex(), d.Thickness or 1, d.Transparency or 0, if d.ApplyStrokeMode then d.ApplyStrokeMode.Name else "Contextual" }
		elseif d.ClassName == "UIScale" then n.scale = d.Scale
		elseif d.ClassName == "UIGradient" then n.grad = { r = d.Rotation or 0, t = curve(d.Transparency, function(v) return v end, 0), c = curve(d.Color, function(v) return v:ToHex() end, "ffffff") }
		elseif d:IsA("GuiObject") then table.insert(n.k, dump(d)) end
	end
	return n
end
local function shot(c, name, world)
	local parts = {}
	for _, cl in G.clients do
		if cl.player.Character then
			Mock.solveJoints(cl.player.Character)
			for _, d in cl.player.Character:GetDescendants() do if d:IsA("BasePart") then solid(d, parts) end end
		end
	end
	local scatter = Mock.service("Workspace"):FindFirstChild("SlopelineScatter")
	for _, d in if scatter then scatter:GetChildren() else {} do if d.Position.Y < 10000 then solid(d, parts) end end
	local screens = {}
	for _, s in c.player.PlayerGui:GetChildren() do if s:IsA("ScreenGui") then table.insert(screens, dump(s)) end end
	table.insert(writes, { `{OUT}/{name}.json`, serde.encode("json", { size = { tonumber(W), tonumber(H) }, world = world, cam = { Mock.camera.CFrame:GetComponents() }, fov = Mock.camera.FieldOfView, parts = parts, gui = screens }) })
	print("shot", name)
end
local function finish()
	for _, e in Mock.errors do print("ERROR", e) end
	for _, w in writes do fs.writeFile(w[1], w[2]) end
	process.exit(#Mock.errors)
end

local UIS = Mock.service("UserInputService")
G.waitFor("boot", function() return Mock.service("ReplicatedStorage"):GetAttribute("Boot") == "Ready" end, 60)
local a = G.join("Ridge_Runner", 101)
Mock.run(1, 1 / 30)
if DEVICE == "touch" then a.mod("State").device = "touch" a.mod("State").fire("Device", "touch") end
G.waitFor("menu", function() return G.button(a, "Drop in") ~= nil end, 30)
G.waitFor("courses", function() return Mock.service("ReplicatedStorage"):GetAttribute("Ready_Neon") end, 200)
local Profiles = G.server.require(G.serverScript.Profiles)
local Router = a.mod("UI/Router")
local function fill()
	local d = Profiles.get(a.player).data
	d.bolts, d.xp = 2480, 5200
	d.best.Alpine, d.best.Coastal = 101730, 112480
	Profiles.touch(Profiles.get(a.player))
	Mock.run(0.5, 1 / 30)
end
fill()
local function open(name, args) G.call(function() Router.show(name, args) end) Mock.run(0.7, 1 / 30) end

if SET == "menu" then
	open("Home") shot(a, "home", "Hub")
	open("Courses") shot(a, "courses", "Hub")
	open("Garage") Mock.run(1.2, 1 / 30) shot(a, "garage", "Hub")
	local d = Profiles.get(a.player).data
	local daily = Profiles.daily(d)
	local goals = G.server.require(G.shared.Catalog).goalsForDay(daily.day)
	daily.progress[goals[1].stat] = goals[1].target
	daily.progress[goals[2].stat] = math.floor(goals[2].target * 0.4)
	Profiles.touch(Profiles.get(a.player))
	open("Goals") shot(a, "goals", "Hub")
	open("Settings") shot(a, "settings", "Hub")
	local Times = G.server.require(G.serverScript.Times)
	Times.view = function() return { scope = "All riders, all time", rows = { { id = 1, name = "mountaincat", ms = 95210 }, { id = 2, name = "Juno_K", ms = 97880 }, { id = 3, name = "sidewinder99", ms = 98140 }, { id = 101, name = "Ridge_Runner", ms = 101730 }, { id = 5, name = "a_very_long_username", ms = 104900 }, { id = 6, name = "pebble", ms = 111020 } } } end
	open("Times") shot(a, "times", "Hub")
	G.call(a.mod("UI/Router").nav.walk)
	Mock.run(1, 1 / 30)
	for k, n in { "Juno_K", "pebble", "sidewinder99" } do G.join(n, 300 + k) end
	Mock.run(4, 1 / 30)
	for _, c in G.clients do c.nav("play", "Coastal", "Race") end
	G.click(G.clients[2], "Go now")
	Mock.run(1, 1 / 30)
	shot(a, "lobby", "Hub")
	finish()
else
	local course, mode = SET:match("(%a+)_(%a+)")
	if mode == "Race" then
		for k, n in { "Juno_K", "pebble", "sidewinder99" } do G.join(n, 300 + k) end
		Mock.run(4, 1 / 30)
		G.call(function() a.mod("State").profile.tutorialDone = true end)
	end
	for k, c in G.clients do
		G.autopilot(c, { lat = ({ -4, 9, -13, 3 })[k], tricks = k == 1 })
		c.nav("play", course, mode)
	end
	if mode == "Race" then for _, c in G.clients do G.click(c, "Go now") end end
	-- Only the first client's camera is the real one.
	for name in Mock.binds do if name:find("Camera") and not name:find("^Ridge") then Mock.binds[name] = nil end end
	local Ride, State = a.mod("Ride"), a.mod("State")
	G.waitFor("ride", function() return State.scene == "ride" end, 30)
	G.waitFor("beat", function() return a.player.PlayerGui:FindFirstChild("Beat", true) ~= nil and Mock.workspaceNow() > State.run.startAt - 1.6 end, 12)
	Mock.run(0.35, 1 / 60)
	shot(a, `{SET}_count`, course)
	G.waitFor("live", function() return Ride.phase == "live" end, 12)
	Mock.run(4, 1 / 60)
	shot(a, `{SET}_start`, course)
	Mock.run(14, 1 / 60)
	shot(a, `{SET}_mid`, course)
	G.waitFor("air", function() return Ride.st.mode == "air" and Ride.st.airTime > 0.35 end, 60)
	shot(a, `{SET}_air`, course)
	G.waitFor("said", function() return G.says(a, "landing") end, 60)
	Mock.run(0.3, 1 / 60)
	shot(a, `{SET}_trick`, course)
	State.fire("Pause")
	Mock.run(0.5, 1 / 60)
	shot(a, `{SET}_pause`, course)
	G.click(a, "Keep riding")
	G.waitFor("results", function() return State.scene == "results" end, 200)
	Mock.run(2, 1 / 30)
	shot(a, `{SET}_results`, course)
	finish()
end
