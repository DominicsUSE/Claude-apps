-- A stand-in Roblox runtime for Lune. Every class, property and method the game
-- touches is checked against Roblox's published API dump (api.json), so a typo'd
-- property or a removed member fails here the way it would in Studio.
-- Time is virtual: mock.step(dt) advances one frame.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")
local process = require("@lune/process")

local ROOT = process.cwd:gsub("/$", "")
local API = serde.decode("json", fs.readFile(ROOT .. "/tests/api.json"))
local Mock = { barred = { LightingStyle = true, PrioritizeLightingQuality = true, Decoration = true, RoughnessMapContent = true, NormalMapContent = true }, unpacking = 0, clock = 1000, errors = {}, warnings = {}, created = 0, viewport = roblox.Vector2.new(1280, 720), sounds = {} }
local typeOf = typeof
local V3, V2, CF = roblox.Vector3, roblox.Vector2, roblox.CFrame

---------------------------------------------------------------- scheduler
local queue = {}
local function report(err)
	table.insert(Mock.errors, tostring(err) .. "\n" .. debug.traceback())
end
local function resume(co, ...)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		table.insert(Mock.errors, tostring(err) .. "\n" .. debug.traceback(co))
	end
end
local mtask = {}
function mtask.spawn(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	resume(co, ...)
	return co
end
function mtask.delay(t, f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	table.insert(queue, { at = Mock.clock + math.max(t or 0, 0), co = co, args = table.pack(...) })
	return co
end
function mtask.defer(f, ...) return mtask.delay(0, f, ...) end
function mtask.wait(t)
	local from = Mock.clock
	table.insert(queue, { at = Mock.clock + math.max(t or 0, 0.0001), co = coroutine.running(), args = table.pack() })
	coroutine.yield()
	return Mock.clock - from
end
function mtask.cancel(co)
	for k = #queue, 1, -1 do if queue[k].co == co then table.remove(queue, k) end end
	pcall(coroutine.close, co)
end
local function pump()
	for _ = 1, 50 do
		local due = {}
		for k = #queue, 1, -1 do
			if queue[k].at <= Mock.clock then table.insert(due, 1, table.remove(queue, k)) end
		end
		if #due == 0 then break end
		for _, job in due do
			if coroutine.status(job.co) == "suspended" then resume(job.co, table.unpack(job.args, 1, job.args.n)) end
		end
	end
end

---------------------------------------------------------------- signals
local Signal = {}
Signal.__index = Signal
function Signal.new(name) return setmetatable({ list = {}, waiting = {}, name = name }, Signal) end
function Signal:Connect(f)
	assert(type(f) == "function", "Connect needs a function")
	local c = { Connected = true, f = f }
	local list = self.list
	function c.Disconnect(s)
		s.Connected = false
		local k = table.find(list, s)
		if k then table.remove(list, k) end
	end
	table.insert(list, c)
	c.__conn = true
	return c
end
function Signal:Once(f)
	local c
	c = self:Connect(function(...) c:Disconnect() f(...) end)
	return c
end
function Signal:Wait()
	table.insert(self.waiting, coroutine.running())
	return coroutine.yield()
end
function Signal:Fire(...)
	for _, c in table.clone(self.list) do
		if c.Connected then mtask.spawn(c.f, ...) end
	end
	local w = self.waiting
	self.waiting = {}
	for _, co in w do resume(co, ...) end
end
Mock.Signal = Signal

---------------------------------------------------------------- instances
local memberCache = {}
local function member(class, name)
	local key = class .. "." .. name
	local hit = memberCache[key]
	if hit ~= nil then return hit or nil end
	local c = class
	while c and c ~= "" and API[c] do
		local a = API[c]
		if a.p[name] then hit = { kind = "p", info = a.p[name] } break end
		if table.find(a.f, name) then hit = { kind = "f" } break end
		if table.find(a.e, name) then hit = { kind = "e" } break end
		if table.find(a.c, name) then hit = { kind = "c" } break end
		c = a.s
	end
	memberCache[key] = hit or false
	return hit
end
local isaCache = {}
local function isA(class, want)
	local key = class .. ">" .. want
	if isaCache[key] == nil then
		assert(API[want] or want == "Instance", "IsA on unknown class " .. want)
		local c, r = class, false
		while c and c ~= "" do if c == want then r = true break end c = API[c] and API[c].s end
		isaCache[key] = r
	end
	return isaCache[key]
end

local U2, C3 = roblox.UDim2, roblox.Color3
local function font(f) return f end
local DEFAULTS = {
	Instance = { Archivable = true },
	BasePart = { Size = V3.new(4, 1.2, 2), CFrame = CF.new(), Color = C3.fromRGB(163, 162, 165), Transparency = 0, Reflectance = 0, Anchored = false, CanCollide = true, CanTouch = true, CanQuery = true, CastShadow = true, Massless = false, AssemblyLinearVelocity = V3.zero, AssemblyAngularVelocity = V3.zero, CollisionGroup = "Default", LocalTransparencyModifier = 0, Material = roblox.Enum.Material.Plastic },
	Part = { Shape = roblox.Enum.PartType.Block },
	GuiObject = { Size = U2.new(), Position = U2.new(), AnchorPoint = V2.zero, Visible = true, BackgroundTransparency = 0, BackgroundColor3 = C3.fromRGB(163, 162, 165), Rotation = 0, ZIndex = 1, LayoutOrder = 0, ClipsDescendants = false, Active = false, AutomaticSize = roblox.Enum.AutomaticSize.None, Selectable = false },
	GuiButton = { Selectable = true, AutoButtonColor = true, Active = true },
	TextLabel = { Text = "Label", TextSize = 14, TextTransparency = 0, TextColor3 = C3.new(), TextWrapped = false, TextScaled = false, Font = roblox.Enum.Font.Legacy, TextXAlignment = roblox.Enum.TextXAlignment.Center, TextYAlignment = roblox.Enum.TextYAlignment.Center, RichText = false },
	TextButton = { Text = "Button", TextSize = 14, TextTransparency = 0, TextColor3 = C3.new(), TextWrapped = false, TextScaled = false, Font = roblox.Enum.Font.Legacy, TextXAlignment = roblox.Enum.TextXAlignment.Center, TextYAlignment = roblox.Enum.TextYAlignment.Center, RichText = false },
	CanvasGroup = { GroupTransparency = 0, GroupColor3 = C3.new(1, 1, 1) },
	ScrollingFrame = { CanvasPosition = V2.zero, CanvasSize = U2.new(0, 0, 2, 0), ScrollBarThickness = 12, AutomaticCanvasSize = roblox.Enum.AutomaticSize.None, ScrollingDirection = roblox.Enum.ScrollingDirection.XY },
	ScreenGui = { Enabled = true, DisplayOrder = 0, ResetOnSpawn = true, IgnoreGuiInset = false },
	UIScale = { Scale = 1 },
	UIStroke = { Thickness = 1, Color = C3.new(), Transparency = 0, Enabled = true },
	UICorner = { CornerRadius = roblox.UDim.new(0, 8) },
	UIGradient = { Rotation = 0, Enabled = true },
	UIPadding = { PaddingTop = roblox.UDim.new(), PaddingBottom = roblox.UDim.new(), PaddingLeft = roblox.UDim.new(), PaddingRight = roblox.UDim.new() },
	UIListLayout = { Padding = roblox.UDim.new(), FillDirection = roblox.Enum.FillDirection.Vertical, HorizontalAlignment = roblox.Enum.HorizontalAlignment.Left, VerticalAlignment = roblox.Enum.VerticalAlignment.Top, Wraps = false, HorizontalFlex = roblox.Enum.UIFlexAlignment.None },
	UIGridLayout = { CellSize = U2.fromOffset(100, 100), CellPadding = U2.fromOffset(5, 5) },
	Humanoid = { HipHeight = 2, WalkSpeed = 16, AutoRotate = true, PlatformStand = false, RigType = roblox.Enum.HumanoidRigType.R15, Health = 100, MaxHealth = 100, EvaluateStateMachine = true },
	Sound = { Volume = 0.5, PlaybackSpeed = 1, Looped = false, Playing = false, SoundId = "", IsLoaded = true, TimeLength = 1, TimePosition = 0 },
	SoundGroup = { Volume = 0.5 },
	Camera = { CFrame = CF.new(), FieldOfView = 70, ViewportSize = V2.new(1280, 720), CameraType = roblox.Enum.CameraType.Custom },
	Weld = { C0 = CF.new(), C1 = CF.new() },
	Motor6D = { C0 = CF.new(), C1 = CF.new(), Transform = CF.new() },
	Attachment = { CFrame = CF.new(), Position = V3.zero }, Bone = { CFrame = CF.new(), Transform = CF.new() },
	ParticleEmitter = { Enabled = true, Rate = 20 },
	Trail = { Enabled = true },
	SurfaceAppearance = { Color = C3.new(1, 1, 1) },
	PointLight = { Enabled = true },
	Model = { WorldPivot = CF.new() },
	Lighting = { ClockTime = 14 }, Players = { RespawnTime = 5, CharacterAutoLoads = true },
	Workspace = { Gravity = 196.2 },
	ValueBase = {},
	NumberValue = { Value = 0 }, IntValue = { Value = 0 }, StringValue = { Value = "" }, BoolValue = { Value = false },
	BlurEffect = { Size = 24, Enabled = true }, ColorCorrectionEffect = { Brightness = 0, Contrast = 0, Saturation = 0, Enabled = true },
	ProximityPrompt = { Enabled = true },
	Atmosphere = {}, UserInputService = { TouchEnabled = false, KeyboardEnabled = true, GamepadEnabled = false, MouseEnabled = true },
	GuiService = {}, Path2D = {},
}
local function default(class, name)
	local c = class
	while c and c ~= "" do
		local d = DEFAULTS[c]
		if d and d[name] ~= nil then return d[name] end
		c = API[c] and API[c].s
	end
	return nil
end

local ALIAS = { bool = "boolean", string = "string", float = "number", double = "number", int = "number", int64 = "number", ContentId = "string", Content = "string", BinaryString = "string", ProtectedString = "string" }
local Inst = {}
local Methods = {}
local EnumLib
Mock.Methods = Methods
local raw = setmetatable({}, { __mode = "k" })
Mock.raw = raw
local WORLD = {}

local function check(self, name, value, info, class)
	local cat, want = info[1], info[2]
	if cat == "Enum" then
		if typeOf(value) ~= "EnumItem" or tostring(value):split(".")[2] ~= want then
			error(`{class}.{name} expects Enum.{want}, got {tostring(value)}`, 4)
		end
	elseif cat == "Class" then
		if value ~= nil and not (raw[value] and isA(raw[value].class, want)) then
			error(`{class}.{name} expects a {want}, got {tostring(value)}`, 4)
		end
	else
		local t = typeOf(value)
		if want == "Content" then
			if not (type(value) == "table" and value.__content) then error(`{class}.{name} expects Content, got {t}`, 4) end
			return
		end
		local expect = ALIAS[want] or (want:match("^Optional") and want:sub(9)) or want
		if value == nil and (want:match("^Optional") or want:match("%?$")) then return end
		if t ~= expect and not (want == "Font") then
			error(`{class}.{name} expects {want}, got {t} ({tostring(value)})`, 4)
		end
		if t == "number" and value ~= value then error(`{class}.{name} set to NaN`, 4) end
		if (t == "Vector3" or t == "CFrame") then
			local p = if t == "CFrame" then value.Position else value
			if p.X ~= p.X or p.Y ~= p.Y or p.Z ~= p.Z then error(`{class}.{name} set to NaN`, 4) end
			if name == "Size" and isA(class, "BasePart") and (math.max(p.X, p.Y, p.Z) > 2048.01 or math.min(p.X, p.Y, p.Z) <= 0) then
				error(`{class}.Size out of range: {tostring(value)}`, 4)
			end
		end
	end
end

local function sig(r, name)
	local s = r.signals[name]
	if not s then s = Signal.new(name) r.signals[name] = s end
	return s
end

-- Tells CollectionService's listeners when tagged things enter or leave the world.
local function announce(self, event)
	local r = raw[self]
	for t in r.tags do
		local s = Mock.tagSignals[event .. t]
		if s then s:Fire(self) end
	end
	for _, c in table.clone(r.children) do announce(c, event) end
end
Mock.tagSignals = {}
local function inGame(x)
	while x do
		if x == Mock.game then return true end
		x = raw[x].parent
	end
	return false
end
local function setParent(self, r, parent)
	local old = r.parent
	if old == parent then return end
	if r.destroyed and parent then error("The Parent property of " .. r.props.Name .. " is locked", 3) end
	if old then
		local list = raw[old].children
		local k = table.find(list, self)
		if k then table.remove(list, k) end
		sig(raw[old], "ChildRemoved"):Fire(self)
	end
	local was, will = inGame(old), inGame(parent)
	r.parent = parent
	if was and not will then announce(self, "-") end
	if parent then
		local pr = raw[parent]
		assert(pr, "Parent must be an Instance")
		table.insert(pr.children, self)
		if pr.signals.ChildAdded then pr.signals.ChildAdded:Fire(self) end
	end
	if will and not was then announce(self, "+") end
	if r.signals.AncestryChanged then r.signals.AncestryChanged:Fire(self, parent) end
end

local meta = {
	__index = function(self, name)
		local r = raw[self]
		if name == "Parent" then return r.parent end
		if name == "ClassName" then return r.class end
		if name == "Name" then return r.props.Name end
		local m = member(r.class, name)
		if m then
			if m.kind == "p" then
				local v = r.props[name]
				if v ~= nil then return v end
				if name == "Position" and r.props.CFrame and isA(r.class, "BasePart") then return r.props.CFrame.Position end
				if name == "AbsoluteSize" or name == "AbsolutePosition" or name == "AbsoluteContentSize" or name == "TextBounds" or name == "AbsoluteCanvasSize" then return Mock.layout(self, name) end
				if name == "CurrentCamera" then return Mock.camera end
				return default(r.class, name)
			elseif m.kind == "e" then
				return sig(r, name)
			elseif m.kind == "c" then
				return nil
			end
			local f = Methods[name]
			if not f then error(`mock: method {r.class}:{name} not implemented`, 2) end
			return f
		end
		for _, child in r.children do
			if raw[child].props.Name == name then return child end
		end
		error(`{name} is not a valid member of {r.class} "{r.props.Name}"`, 2)
	end,
	__newindex = function(self, name, value)
		local r = raw[self]
		if name == "Parent" then return setParent(self, r, value) end
		local m = member(r.class, name)
		if not m then error(`{name} is not a valid member of {r.class} "{r.props.Name}"`, 2) end
		if m.kind == "c" then r.callbacks[name] = value return end
		if m.kind ~= "p" then error(`{name} of {r.class} cannot be assigned`, 2) end
		if m.info[4] then error(`{r.class}.{name} is read-only`, 2) end
		if m.info[5] ~= "None" then error(`{r.class}.{name} cannot be written by scripts ({m.info[5]})`, 2) end
		if Mock.barred[name] then error(`{r.class}.{name} cannot be written by a running game`, 2) end
		check(self, name, value, m.info, r.class)
		if name == "Position" and isA(r.class, "BasePart") then
			r.props.CFrame = CF.new(value) * (r.props.CFrame or CF.new()).Rotation
			return
		end
		if name == "CFrame" and Mock.onMove then Mock.onMove(self, r, value) end
		local before = r.props[name]
		r.props[name] = value
		if name == "Font" then r.props.FontFace = nil end
		if before ~= value then
			local s = r.changed[name]
			if s then s:Fire() end
			if r.signals.Changed then r.signals.Changed:Fire(if isA(r.class, "ValueBase") then value else name) end
		end
	end,
	__tostring = function(self) return raw[self].props.Name end,
}

local ABSTRACT = {}
function Inst.new(class, parent)
	local info = API[class]
	if not info then error("Unable to create an Instance of type " .. tostring(class), 2) end
	if table.find(info.t, "NotCreatable") then error("Cannot create " .. class, 2) end
	return Mock.make(class, class, parent)
end
function Mock.make(class, name, parent)
	assert(API[class], "unknown class " .. tostring(class))
	local self = setmetatable({}, meta)
	raw[self] = { class = class, props = { Name = name or class }, children = {}, attrs = {}, tags = {}, signals = {}, changed = {}, attrChanged = {}, callbacks = {} }
	Mock.created += 1
	if parent then setParent(self, raw[self], parent) end
	return self
end

function Methods.IsA(self, c) return isA(raw[self].class, c) end
function Methods.GetChildren(self) return table.clone(raw[self].children) end
function Methods.GetDescendants(self)
	local out = {}
	local function walk(x) for _, c in raw[x].children do table.insert(out, c) walk(c) end end
	walk(self)
	return out
end
function Methods.FindFirstChild(self, name, deep)
	for _, c in raw[self].children do if raw[c].props.Name == name then return c end end
	if deep then for _, c in raw[self].children do local f = Methods.FindFirstChild(c, name, true) if f then return f end end end
	return nil
end
function Methods.FindFirstChildOfClass(self, class) for _, c in raw[self].children do if raw[c].class == class then return c end end return nil end
function Methods.FindFirstChildWhichIsA(self, class, deep)
	for _, c in raw[self].children do if isA(raw[c].class, class) then return c end end
	if deep then for _, c in raw[self].children do local f = Methods.FindFirstChildWhichIsA(c, class, true) if f then return f end end end
	return nil
end
function Methods.FindFirstAncestorOfClass(self, class) local p = raw[self].parent while p do if raw[p].class == class then return p end p = raw[p].parent end return nil end
function Methods.WaitForChild(self, name, timeout)
	local started = Mock.clock
	while true do
		local c = Methods.FindFirstChild(self, name)
		if c then return c end
		if timeout and Mock.clock - started > timeout then return nil end
		if Mock.clock - started > 60 then error("Infinite yield possible on WaitForChild " .. name, 2) end
		mtask.wait(0.03)
	end
end
function Methods.IsDescendantOf(self, other) local p = raw[self].parent while p do if p == other then return true end p = raw[p].parent end return false end
function Methods.GetFullName(self) local n, p = raw[self].props.Name, raw[self].parent while p do n = raw[p].props.Name .. "." .. n p = raw[p].parent end return n end
function Methods.Destroy(self)
	local r = raw[self]
	if r.destroyed then return end
	if r.signals.Destroying then r.signals.Destroying:Fire() end
	for _, c in table.clone(r.children) do Methods.Destroy(c) end
	setParent(self, r, nil)
	r.destroyed = true
	if r.class == "EditableMesh" then Mock.open -= 1 end
	for _, s in r.signals do for _, c in table.clone(s.list) do c:Disconnect() end end
end
function Methods.ClearAllChildren(self) for _, c in table.clone(raw[self].children) do Methods.Destroy(c) end end
function Methods.Clone(self)
	local map = {}
	local function copy(x)
		local n = Mock.make(raw[x].class, raw[x].props.Name)
		map[x] = n
		for k, v in raw[x].props do raw[n].props[k] = v end
		raw[n].attrs = table.clone(raw[x].attrs)
		for _, c in raw[x].children do copy(c).Parent = n end
		return n
	end
	local out = copy(self)
	for _, n in map do for k, v in raw[n].props do if map[v] then raw[n].props[k] = map[v] end end end
	return out
end
function Methods.SetAttribute(self, k, v)
	local r = raw[self]
	local t = typeOf(v)
	assert(v == nil or t == "number" or t == "string" or t == "boolean" or t == "Color3" or t == "Vector3" or t == "CFrame" or t == "UDim2" or t == "Vector2", "bad attribute type " .. t)
	if r.attrs[k] == v then return end
	r.attrs[k] = v
	if r.attrChanged[k] then r.attrChanged[k]:Fire() end
	if r.signals.AttributeChanged then r.signals.AttributeChanged:Fire(k) end
end
function Methods.GetAttribute(self, k) return raw[self].attrs[k] end
function Methods.GetAttributes(self) return table.clone(raw[self].attrs) end
function Methods.GetAttributeChangedSignal(self, k) local r = raw[self] r.attrChanged[k] = r.attrChanged[k] or Signal.new(k) return r.attrChanged[k] end
function Methods.GetPropertyChangedSignal(self, k)
	local r = raw[self]
	assert(member(r.class, k), k .. " is not a property of " .. r.class)
	r.changed[k] = r.changed[k] or Signal.new(k)
	return r.changed[k]
end
function Methods.GetPivot(self)
	local r = raw[self]
	if isA(r.class, "Model") then
		if r.props.PrimaryPart then return r.props.PrimaryPart.CFrame end
		for _, d in Methods.GetDescendants(self) do if isA(raw[d].class, "BasePart") then return d.CFrame end end
		return CF.new()
	end
	return r.props.CFrame or CF.new()
end
function Methods.BulkMoveTo(self, parts, places, mode)
	assert(#parts == #places and typeOf(mode) == "EnumItem", "BulkMoveTo needs matching lists and a mode")
	for k, p in parts do assert(typeOf(places[k]) == "CFrame", "BulkMoveTo needs CFrames") p.CFrame = places[k] end
end
function Methods.PivotTo(self, cf)
	assert(typeOf(cf) == "CFrame", "PivotTo needs a CFrame")
	if isA(raw[self].class, "BasePart") then self.CFrame = cf return end
	local delta = cf * Methods.GetPivot(self):Inverse()
	for _, d in Methods.GetDescendants(self) do
		if isA(raw[d].class, "BasePart") then d.CFrame = delta * (raw[d].props.CFrame or CF.new()) end
	end
end
function Methods.ScaleTo(self, s)
	local base = Methods.GetPivot(self)
	for _, d in Methods.GetDescendants(self) do
		if isA(raw[d].class, "BasePart") then
			local rel = base:ToObjectSpace(d.CFrame)
			raw[d].props.Size = (raw[d].props.Size or V3.new(4, 1.2, 2)) * s
			raw[d].props.CFrame = base * (CF.new(rel.Position * s) * rel.Rotation)
		end
	end
end
function Methods.GetExtentsSize(self) return V3.new(6, 2, 6) end
function Methods.GetBoundingBox(self) return Methods.GetPivot(self), V3.new(6, 2, 6) end
function Methods.SetNetworkOwner(self, p) raw[self].owner = p end
function Methods.GetPlayers(self) local out = {} for _, c in raw[self].children do if raw[c].class == "Player" then table.insert(out, c) end end return out end
function Methods.GetPlayerByUserId(self, id) for _, p in Methods.GetPlayers(self) do if p.UserId == id then return p end end return nil end
function Methods.GetPlayerFromCharacter(self, ch) for _, p in Methods.GetPlayers(self) do if p.Character == ch then return p end end return nil end
function Methods.GetUserThumbnailAsync() return "rbxasset://textures/ui/GuiImagePlaceholder.png", true end
function Methods.Kick(self, m) table.insert(Mock.warnings, "KICK " .. tostring(m)) end
function Methods.RequestStreamAroundAsync() mtask.wait(Mock.streamTime or 0.1) end
-- Whom a model is always loaded for. Roblox refuses it for any other way of streaming.
function Methods.AddPersistentPlayer(self, p)
	assert(self.ModelStreamingMode == roblox.Enum.ModelStreamingMode.PersistentPerPlayer, "AddPersistentPlayer: not PersistentPerPlayer")
	raw[self].riders = raw[self].riders or {}
	raw[self].riders[p] = true
end
function Methods.RemovePersistentPlayer(self, p) if raw[self].riders then raw[self].riders[p] = nil end end
function Methods.GetPersistentPlayers(self) local out = {} for p in raw[self].riders or {} do table.insert(out, p) end return out end
function Methods.LoadCharacter(self) Mock.spawnCharacter(self) end
Methods.LoadCharacterAsync = Methods.LoadCharacter
function Methods.ChangeState() end
function Methods.SetStateEnabled() end
function Methods.GetState() return roblox.Enum.HumanoidStateType.Running end
function Methods.GetPlayingAnimationTracks() return {} end
function Methods.Play(self) table.insert(Mock.sounds, raw[self].props.SoundId or raw[self].class) raw[self].props.Playing = true end
function Methods.Stop(self) raw[self].props.Playing = false end
Methods.Resume = Methods.Play
Methods.Pause = Methods.Stop
function Methods.Emit() end
function Methods.Clear() end
local LAND, SQUARES = {}, {} -- materials by number and back; the last written squares of 64 studs
function Methods.WriteVoxels(self, region, res, mats, occs)
	assert(typeOf(region) == "Region3" and res == 4, "WriteVoxels arguments")
	Mock.voxels = (Mock.voxels or 0) + #mats * #mats[1] * #mats[1][1]
	if Mock.onVoxels then Mock.onVoxels(region, mats, occs) end
	-- Kept small, two bytes a cell, so that a square can be read again.
	local o, ny = region.CFrame.Position - region.Size / 2, #mats[1]
	assert(o.X % 4 == 0 and o.Y % 4 == 0 and o.Z % 4 == 0 and region.Size.X == #mats * 4 and region.Size.Y == ny * 4 and region.Size.Z == #mats[1][1] * 4, "the region is off the grid of the voxels")
	if #mats == 16 and #mats[1][1] == 16 and o.X % 64 == 0 and o.Z % 64 == 0 then
		local b, k = buffer.create(ny * 512), 0
		for a = 1, 16 do for y = 1, ny do for c = 1, 16 do
			local m = mats[a][y][c]
			if not LAND[m] then table.insert(LAND, m) LAND[m] = #LAND end
			buffer.writeu8(b, k, LAND[m]) buffer.writeu8(b, k + 1, math.round(occs[a][y][c] * 255)) k += 2
		end end end
		SQUARES[(o.X / 64) * 65536 + o.Z / 64] = { y = o.Y / 4, ny = ny, b = b }
	end
end
function Methods.ReadVoxels(self, region, res)
	assert(typeOf(region) == "Region3" and res == 4, "ReadVoxels arguments")
	local o, ny = region.CFrame.Position - region.Size / 2, region.Size.Y / 4
	assert(region.Size.X == 64 and region.Size.Z == 64 and o.X % 64 == 0 and o.Z % 64 == 0 and ny % 1 == 0 and o.Y % 4 == 0, "only whole squares are kept here")
	local q = SQUARES[(o.X / 64) * 65536 + o.Z / 64]
	local air = roblox.Enum.Material.Air
	local mats, occs = table.create(16), table.create(16)
	for a = 1, 16 do
		mats[a], occs[a] = table.create(ny), table.create(ny)
		for y = 1, ny do
			local mx, ox = table.create(16, air), table.create(16, 0)
			local from = if q then o.Y / 4 + y - 1 - q.y else -1
			if q and from >= 0 and from < q.ny then
				for c = 1, 16 do
					local k = (((a - 1) * q.ny + from) * 16 + c - 1) * 2
					mx[c], ox[c] = LAND[buffer.readu8(q.b, k)], buffer.readu8(q.b, k + 1) / 255
				end
			end
			mats[a][y], occs[a][y] = mx, ox
		end
	end
	return mats, occs
end
function Methods.SetMaterialColor(self, m, c) assert(typeOf(c) == "Color3") end
function Methods.Raycast(self, from, dir) if Mock.raycast then return Mock.raycast(from, dir) end return nil end
function Methods.GetTextSize(self, text, size, f, frame) assert(typeOf(f) == "EnumItem" and typeOf(frame) == "Vector2") return V2.new(#text * size * 0.48, size) end
function Methods.GetServerTimeNow() return Mock.clock end
function Methods.WorldToViewportPoint(self, p) return V3.new(640, 360, 10), true end
Methods.WorldToScreenPoint = Methods.WorldToViewportPoint
function Methods.RegisterCollisionGroup(self, n) Mock.groups = Mock.groups or { Default = true } Mock.groups[n] = true end
function Methods.CollisionGroupSetCollidable(self, a, b, v) assert(Mock.groups[a] and Mock.groups[b], "unknown collision group") end
Mock.tagged = {}
function Methods.AddTag(self, t)
	if raw[self].tags[t] then return end
	raw[self].tags[t] = true
	Mock.tagged[t] = Mock.tagged[t] or setmetatable({}, { __mode = "k" })
	Mock.tagged[t][self] = true
	local s = Mock.tagSignals["+" .. t]
	if s and inGame(self) then s:Fire(self) end
end
function Methods.GetTagged(self, t)
	local out = {}
	for x in Mock.tagged[t] or {} do if inGame(x) then table.insert(out, x) end end
	return out
end
local function tagSignal(event) return function(self, t)
	Mock.tagSignals[event .. t] = Mock.tagSignals[event .. t] or Signal.new(t)
	return Mock.tagSignals[event .. t]
end end
Methods.GetInstanceAddedSignal, Methods.GetInstanceRemovedSignal = tagSignal("+"), tagSignal("-")
function Methods.GetSunDirection(self)
	local a, lat = (self.ClockTime - 6) / 12 * math.pi, math.rad(self.GeographicLatitude)
	return V3.new(math.cos(a), math.sin(a) * math.cos(lat), math.sin(a) * math.sin(lat))
end
function Methods.FillBlock(self, cf, size, m)
	assert(typeOf(cf) == "CFrame" and typeOf(size) == "Vector3" and typeOf(m) == "EnumItem", "FillBlock arguments")
	Mock.water = Mock.water or {}
	table.insert(Mock.water, { cf.Position, size })
end

-- Meshes and images made in the game. `Mock.meshApi` is the owner's experience setting.
-- What real Studio refused on 31 December 2026, though the list of its members says nothing of it:
-- the names in `Mock.barred`, a skin made of anything but open images, and many open meshes at once.
Mock.meshApi = false
Mock.meshes, Mock.images = 0, 0
-- One enum newer than Lune's copy of Roblox's.
local MADE = { Name = "Success", Value = 1 }
local ATTRIBUTE = { Vertex = "v", Normal = "n", UV = "t", Color = "c", Face = "f" }
EnumLib = setmetatable({ CreateContentResult = { Success = MADE }, MeshAttribute = ATTRIBUTE, CompressionAlgorithm = { Zstd = "Enum.CompressionAlgorithm.Zstd" } }, { __index = function(_, k) return roblox.Enum[k] end })
local ContentLib = { fromObject = function(o) assert(raw[o], "Content.fromObject needs an object") return { __content = true, object = o } end }
Mock.ContentLib = ContentLib
local function api(name) if not Mock.meshApi then error(name .. " is not available: Mesh / Image APIs are not enabled for this experience", 3) end end
function Methods.CreateEditableImage(self, o)
	api("CreateEditableImage")
	assert(typeOf(o.Size) == "Vector2" and math.max(o.Size.X, o.Size.Y) <= 1024, "EditableImage size")
	local i = Mock.make("EditableImage", "EditableImage")
	raw[i].size = o.Size
	Mock.images += 1
	return i
end
function Methods.WritePixelsBuffer(self, at, size, b)
	assert(typeOf(at) == "Vector2" and size == raw[self].size and buffer.len(b) == size.X * size.Y * 4, "WritePixelsBuffer arguments")
	raw[self].pixels = b
end
Mock.open, Mock.crowd, Mock.room = 0, 0, 8 -- meshes open for editing now, the most there were, and how many Roblox has room for
function Methods.CreateEditableMesh(self)
	api("CreateEditableMesh")
	if Mock.open >= Mock.room then return nil end
	local m = Mock.make("EditableMesh", "EditableMesh")
	raw[m].v, raw[m].n, raw[m].t, raw[m].f = {}, {}, {}, {}
	Mock.meshes += 1
	Mock.open += 1
	Mock.crowd = math.max(Mock.crowd, Mock.open)
	return m
end
local NORMAL, UV, COLOR = 1e6, 2e6, 3e6 -- an id tells what kind of thing it belongs to
function Methods.AddVertex(self, p) assert(typeOf(p) == "Vector3" and p.X == p.X) table.insert(raw[self].v, p) assert(#raw[self].v <= 60000) return #raw[self].v end
function Methods.AddNormal(self, n) assert(typeOf(n) == "Vector3" and math.abs(n.Magnitude - 1) < 0.01, "normal is not a unit vector: " .. tostring(n)) table.insert(raw[self].n, n) return NORMAL + #raw[self].n end
function Methods.AddUV(self, t) assert(typeOf(t) == "Vector2" and t.X == t.X and t.Y == t.Y) table.insert(raw[self].t, t) return UV + #raw[self].t end
function Methods.SetUV(self, id, t) id -= UV assert(raw[self].t[id] and typeOf(t) == "Vector2" and t.X == t.X) raw[self].t[id] = t end
function Methods.AddTriangle(self, a, b, c) assert(raw[self].v[a] and raw[self].v[b] and raw[self].v[c], "unknown vertex") table.insert(raw[self].f, { a, b, c }) assert(#raw[self].f <= 20000) return #raw[self].f end
local function corners(list, ids, from)
	assert(#ids == 3)
	local out = {}
	for q, k in ids do assert(list[k - from], "an id of another kind") out[q] = k - from end
	return out
end
function Methods.SetFaceNormals(self, f, ids) raw[self].f[f].n = corners(raw[self].n, ids, NORMAL) end
local SIX = { [61] = 0 }
for k = 1, 64 do SIX[("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"):byte(k)] = k - 1 end
function Methods.AddColor(self, c, alpha) assert(typeOf(c) == "Color3" and alpha >= 0 and alpha <= 1) local list = raw[self].c or {} raw[self].c = list table.insert(list, c) return COLOR + #list end
function Methods.SetFaceColors(self, f, ids) raw[self].f[f].c = corners(raw[self].c, ids, COLOR) end
-- The same in bunches, as Roblox announced them. `Mock.bunches` = false plays an engine without.
Mock.bunches = true
local ADD = { v = "AddVertex", n = "AddNormal", t = "AddUV" }
function Methods.BatchAdd(self, kind, list)
	assert(Mock.bunches, "BatchAdd is not a valid member of EditableMesh")
	local out = {}
	for k, x in list do
		out[k] = if kind == "f" then Methods.AddTriangle(self, x[1], x[2], x[3]) else Methods[ADD[kind]](self, x)
	end
	return out
end
function Methods.BatchSetFaceAttributes(self, faces, sets)
	assert(#faces == #sets)
	for k, f in faces do
		local id = sets[k][1]
		Methods[if id > COLOR then "SetFaceColors" elseif id > UV then "SetFaceUVs" else "SetFaceNormals"](self, f, sets[k])
	end
end
function Methods.GetFaceVertices(self, f) local x = raw[self].f[f] return { x[1], x[2], x[3] } end
function Methods.GetFaceNormals(self, f) local out = {} for q, k in raw[self].f[f].n do out[q] = k + NORMAL end return out end
-- Bones, and points tied to them. `Mock.stiff` plays an engine that ignores them.
Mock.stiff = false
function Methods.AddBone(self, o)
	local list = raw[self].b or {} raw[self].b = list
	assert(type(o.Name) == "string" and typeOf(o.CFrame) == "CFrame" and (o.ParentId == nil or list[o.ParentId]), "AddBone arguments")
	for _, b in list do assert(b.name ~= o.Name, "bone name in use: " .. o.Name) end
	table.insert(list, { name = o.Name, parent = o.ParentId, cf = o.CFrame })
	return #list
end
function Methods.SetVertexBones(self, v, ids) assert(raw[self].v[v] and #ids >= 1 and #ids <= 4) for _, i in ids do assert(raw[self].b[i]) end local j = raw[self].j or {} raw[self].j = j j[v] = ids end
function Methods.SetVertexBoneWeights(self, v, w) local s = 0 for _, x in w do s += x end assert(#w == #raw[self].j[v] and math.abs(s - 1) < 0.01, "weights add up to " .. s) local l = raw[self].w or {} raw[self].w = l l[v] = w end
-- What a MeshPart looks like once its bones have moved, in its own space.
function Mock.posed(part)
	local d = Mock.contentData(raw[part].props._mesh)
	if not d.b then return d end
	local world = part.CFrame
	local move = {}
	for i, b in d.b do
		local bone = part:FindFirstChild(b.name, true)
		assert(bone and bone.ClassName == "Bone", "no Bone called " .. b.name)
		local cf, x = CF.new(), bone
		while x ~= part do cf = x.CFrame * x.Transform * cf x = x.Parent end
		move[i] = cf * b.cf:Inverse()
	end
	local v, n = {}, {}
	for k, p in d.v do
		local q, m = V3.zero, V3.zero
		for z, i in d.j[k] do q += move[i] * p * d.w[k][z] m += move[i].Rotation * d.n[k] * d.w[k][z] end
		v[k], n[k] = q, m.Unit
	end
	return { v = v, n = n, t = d.t, f = d.f, c = d.c, posed = true }
end
function Methods.Base64Decode(self, b)
	assert(type(b) == "buffer")
	local n = buffer.len(b)
	local out = buffer.create(n // 4 * 3)
	for k = 0, n // 4 - 1 do
		local v = 0
		for q = 0, 3 do v = v * 64 + SIX[buffer.readu8(b, k * 4 + q)] end
		buffer.writeu8(out, k * 3, v // 65536) buffer.writeu8(out, k * 3 + 1, v // 256 % 256) buffer.writeu8(out, k * 3 + 2, v % 256)
	end
	local cut = 0
	while n > cut and buffer.readu8(b, n - 1 - cut) == 61 do cut += 1 end
	return buffer.fromstring(buffer.readstring(out, 0, buffer.len(out) - cut))
end
-- Lune may do this on another thread and yield until it is done, so a step waits for it.
function Methods.DecompressBuffer(self, b, how)
	assert(type(b) == "buffer" and tostring(how):find("Zstd"))
	Mock.unpacking += 1
	local out = buffer.fromstring(serde.decompress("zstd", buffer.tostring(b)))
	Mock.unpacking -= 1
	return out
end
function Methods.SetFaceUVs(self, f, ids) raw[self].f[f].t = corners(raw[self].t, ids, UV) end
function Methods.CreateDataModelContentAsync(self, content)
	assert(content.__content, "needs Content")
	mtask.wait(0.01)
	local o = raw[content.object]
	assert(not o.destroyed, "object was destroyed")
	return MADE, { __content = true, fixed = { pixels = o.pixels, size = o.size, v = o.v, n = o.n, t = o.t, f = o.f, c = o.c, b = o.b, j = o.j, w = o.w } }
end
local function data(content) return content.fixed or raw[content.object] end
Mock.contentData = data
function Methods.CreateMeshPartAsync(self, content, o)
	api("CreateMeshPartAsync")
	assert(content.__content and (o == nil or type(o) == "table"))
	mtask.wait(0.01)
	local d = data(content)
	local low, high = d.v[1], d.v[1]
	for _, p in d.v do low, high = low:Min(p), high:Max(p) end
	local part = Mock.make("MeshPart", "MeshPart")
	raw[part].props.Size = V3.new(math.max(high.X - low.X, 0.05), math.max(high.Y - low.Y, 0.05), math.max(high.Z - low.Z, 0.05))
	raw[part].props._mesh = content
	raw[part].props._size = raw[part].props.Size
	raw[part].props.HasSkinnedMesh = d.b ~= nil and not Mock.stiff
	return part
end
function Methods.CreateSurfaceAppearanceAsync(self, maps)
	api("CreateSurfaceAppearanceAsync")
	for k, c in maps do assert(table.find({ "ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap", "EmissiveMask" }, k) and c.__content, "surface map " .. k) assert(c.object and raw[c.object].class == "EditableImage" and not raw[c.object].destroyed, "a skin takes open images only") end
	mtask.wait(0.01)
	local sa = Mock.make("SurfaceAppearance", "SurfaceAppearance")
	raw[sa].props._maps = maps
	return sa
end
-- Skins worn in the world whose images are gone: Roblox shows those blank.
function Mock.blank()
	local list = {}
	for _, d in Methods.GetDescendants(Mock.service("Workspace")) do
		for _, c in raw[d].props._maps or {} do
			if raw[c.object].destroyed then table.insert(list, raw[raw[d].parent].props.Name) break end
		end
	end
	return list
end
function Methods.HasTag(self, t) return raw[self].tags[t] == true end
function Methods.RemoveTag(self, t) raw[self].tags[t] = nil if Mock.tagged[t] then Mock.tagged[t][self] = nil end end
function Methods.AddItem(self, i, t) mtask.delay(t, function() Methods.Destroy(i) end) end
function Methods.GetGuiInset() return V2.new(0, 58), V2.zero end
function Methods.IsTenFootInterface() return false end
function Methods.GetFocusedTextBox() return Mock.focusedTextBox end
function Methods.IsKeyDown(self, k) return Mock.keys[k] == true end
function Methods.IsGamepadButtonDown() return false end
function Methods.GetConnectedGamepads() return {} end
function Methods.GetLastInputType() return roblox.Enum.UserInputType.Keyboard end
function Methods.GetMouseLocation() return V2.new(640, 360) end
function Methods.SetCore() end
function Methods.SetCoreGuiEnabled() end
function Methods.PreloadAsync() end
function Methods.RemoveDefaultLoadingScreen() end
function Methods.IsLoaded() return true end
function Methods.BindToClose(self, f) Mock.onClose = f end
function Methods.GenerateGUID() return "guid" .. math.random(1, 1e9) end
function Methods.JSONEncode(self, v) return serde.encode("json", v) end
function Methods.JSONDecode(self, v) return serde.decode("json", v) end
function Methods.IsMotorSupported() return false end
function Methods.SetMotor() end
Mock.keys = {}

---- run service
Mock.binds = {}
function Methods.BindToRenderStep(self, name, pri, f) Mock.binds[name] = { pri = pri, f = f } end
function Methods.UnbindFromRenderStep(self, name) Mock.binds[name] = nil end

---- tweens
local tweens = {}
function Methods.Create(self, target, info, goals)
	assert(raw[target], "tween target")
	assert(info and info.__tweeninfo, "TweenInfo expected")
	for k, v in goals do
		local m = member(raw[target].class, k)
		if not m or m.kind ~= "p" then error(`TweenService: no property {k} on {raw[target].class}`, 2) end
		check(target, k, v, m.info, raw[target].class)
	end
	local t = Mock.make("Tween", "Tween")
	raw[t].tween = { target = target, info = info, goals = goals }
	return t
end
local function mix(a, b, x)
	if type(a) == "number" then return a + (b - a) * x end
	return if a == nil then b else a:Lerp(b, x)
end
Methods.Play = (function(sound)
	return function(self)
		local r = raw[self]
		if r.tween then
			local from = {}
			for k in r.tween.goals do from[k] = r.tween.target[k] end
			r.tween.from, r.tween.at = from, Mock.clock + r.tween.info.delay
			for k = #tweens, 1, -1 do
				local o = raw[tweens[k]].tween
				if o.target == r.tween.target then for g in r.tween.goals do o.goals = table.clone(o.goals) o.goals[g] = nil end end
			end
			if not table.find(tweens, self) then table.insert(tweens, self) end
		else sound(self) end
	end
end)(Methods.Play)
function Methods.Cancel(self) local k = table.find(tweens, self) if k then table.remove(tweens, k) end end
local function stepTweens()
	for k = #tweens, 1, -1 do
		local r = raw[tweens[k]]
		local t = r.tween
		if raw[t.target].destroyed then table.remove(tweens, k) continue end
		local x = math.clamp((Mock.clock - t.at) / math.max(t.info.time, 0.001), 0, 1)
		if Mock.clock >= t.at then
			for g, v in t.goals do if t.from[g] ~= nil or x >= 1 then t.target[g] = mix(t.from[g], v, x) end end
		end
		if x >= 1 and t.info.repeats == 0 then
			table.remove(tweens, k)
			if r.signals.Completed then r.signals.Completed:Fire(roblox.Enum.PlaybackState.Completed) end
		elseif x >= 1 then t.at = Mock.clock end
	end
end

---- remotes
local function wire(v, seen)
	-- Only what Roblox can serialise survives; functions and mixed tables are bugs.
	local t = typeOf(v)
	if t == "function" or t == "thread" then error("cannot send a " .. t .. " through a remote") end
	if type(v) == "table" and not raw[v] then
		local out, numeric, named = {}, false, false
		for k, x in v do
			if type(k) == "number" then numeric = true else named = true end
			out[k] = wire(x)
		end
		assert(not (numeric and named), "mixed table through a remote")
		if numeric then
			local n = 0 for _ in v do n += 1 end
			assert(n == #v, "sparse array through a remote")
		end
		return out
	end
	return v
end
local function pack(...) local a = table.pack(...) for k = 1, a.n do a[k] = wire(a[k]) end return a end
function Methods.FireClient(self, player, ...) local a = pack(...) local s = raw[self] s.client = s.client or {} local target = s.client[player] if target then target:Fire(table.unpack(a, 1, a.n)) end end
function Methods.FireAllClients(self, ...) for _, p in Methods.GetPlayers(Mock.services.Players) do Methods.FireClient(self, p, ...) end end

---- datastores
local stores = {}
Mock.stores = stores
Mock.storeFail = false
local function store(name)
	stores[name] = stores[name] or {}
	return stores[name]
end
local function makeStore(name, class) local s = Mock.make(class, name) raw[s].store = store(name) return s end
function Methods.GetDataStore(self, name) return makeStore(name, "DataStore") end
function Methods.GetOrderedDataStore(self, name) return makeStore(name, "OrderedDataStore") end
local function deep(v) if type(v) ~= "table" then return v end local o = {} for k, x in v do o[k] = deep(x) end return o end
function Methods.UpdateAsync(self, key, f)
	if Mock.storeFail then error("502: API Services rejected request") end
	mtask.wait(Mock.storeDelay or 0.05)
	local s = raw[self].store
	local new = f(deep(s[key]))
	if new ~= nil then
		serde.encode("json", new)
		if raw[self].class == "OrderedDataStore" then assert(type(new) == "number" and new % 1 == 0, "ordered stores hold integers") end
		s[key] = deep(new)
	end
	return new
end
function Methods.GetAsync(self, key) if Mock.storeFail then error("502") end mtask.wait(0.05) return deep(raw[self].store[key]) end
function Methods.SetAsync(self, key, v) raw[self].store[key] = deep(v) end
function Methods.GetSortedAsync(self, asc, size)
	if Mock.storeFail then error("502") end
	mtask.wait(0.05)
	local list = {}
	for k, v in raw[self].store do table.insert(list, { key = k, value = v }) end
	table.sort(list, function(a, b) if asc then return a.value < b.value end return a.value > b.value end)
	local page = Mock.make("DataStorePages", "Pages")
	raw[page].page = table.move(list, 1, math.min(size, #list), 1, {})
	return page
end
function Methods.GetCurrentPage(self) return raw[self].page end
function Methods.GetRequestBudgetForRequestType() return 100 end

---- layout: rough absolute sizes for code that asks
function Mock.layout(self, name)
	local r = raw[self]
	if name == "TextBounds" then return V2.new(#(r.props.Text or "") * (r.props.TextSize or 14) * 0.5, r.props.TextSize or 14) end
	if name == "AbsoluteContentSize" or name == "AbsoluteCanvasSize" then return V2.new(300, 300) end
	if name == "AbsolutePosition" then return V2.zero end
	if isA(r.class, "LayerCollector") or not r.parent then return Mock.viewport end
	if not isA(r.class, "GuiObject") then return Mock.viewport end
	local p = if isA(raw[r.parent].class, "GuiBase2d") then Mock.layout(r.parent, "AbsoluteSize") else Mock.viewport
	local s = r.props.Size or U2.new()
	return V2.new(p.X * s.X.Scale + s.X.Offset, p.Y * s.Y.Scale + s.Y.Offset)
end

---------------------------------------------------------------- the tree
local game = Mock.make("DataModel", "Game")
raw[game].props.JobId = "job-1"
raw[game].props.PlaceId = 0
Mock.game = game
Mock.services = {}
local function service(name)
	if not Mock.services[name] then
		assert(API[name], "no such service " .. name)
		Mock.services[name] = Mock.make(name, name, game)
	end
	return Mock.services[name]
end
Mock.service = service
for _, n in { "Workspace", "Players", "ReplicatedStorage", "ReplicatedFirst", "ServerScriptService", "ServerStorage", "StarterGui", "StarterPlayer", "Lighting", "SoundService", "TweenService", "UserInputService", "GuiService", "RunService", "DataStoreService", "HttpService", "PhysicsService", "ContentProvider", "Debris", "CollectionService", "ContextActionService", "HapticService", "TextService", "ProximityPromptService", "AssetService", "EncodingService" } do service(n) end
Mock.camera = Mock.make("Camera", "Camera", service("Workspace"))
raw[Mock.camera].props.ViewportSize = Mock.viewport
raw[service("Workspace")].props.Terrain = Mock.make("Terrain", "Terrain", service("Workspace"))
Mock.make("StarterPlayerScripts", "StarterPlayerScripts", service("StarterPlayer"))

---------------------------------------------------------------- environments
local Env = {}
-- Lune 0.10.4 returns the transpose from CFrame.lookAt; Roblox does not.
local function lookAt(from, to, up)
	local back = (from - to).Unit
	local right = (up or V3.yAxis):Cross(back)
	right = if right.Magnitude < 1e-5 then V3.xAxis else right.Unit
	return CF.fromMatrix(from, right, back:Cross(right), back)
end
local CFrameLib = setmetatable({ lookAt = lookAt, lookAlong = function(from, dir, up) return lookAt(from, from + dir, up) end }, { __index = CF })
local TweenInfoLib = { new = function(t, style, dir, repeats, reverses, delay)
	assert(style == nil or typeOf(style) == "EnumItem", "TweenInfo style")
	return { __tweeninfo = true, time = t or 1, style = style, dir = dir, repeats = repeats or 0, reverses = reverses, delay = delay or 0 }
end }
local RandomLib = { new = function(seed)
	local state = (seed or math.random(1, 2 ^ 30)) % 2147483647
	if state <= 0 then state += 2147483646 end
	local r = { __random = true }
	local function nextState() state = state * 48271 % 2147483647 return state / 2147483647 end
	for _ = 1, 5 do nextState() end
	function r.NextNumber(_, a, b) a, b = a or 0, b or 1 return a + (b - a) * nextState() end
	function r.NextInteger(_, a, b) assert(a <= b, "NextInteger range") return math.min(a + math.floor(nextState() * (b - a + 1)), b) end
	return r
end }

local function proxy(target, overrides)
	-- A per-side view of a service (RunService and Players answer differently on client and server).
	return setmetatable({}, {
		__index = function(_, k)
			if overrides[k] ~= nil then return overrides[k] end
			local v = target[k]
			if type(v) == "function" then return function(_, ...) return v(target, ...) end end
			return v
		end,
		__newindex = function(_, k, v) target[k] = v end,
	})
end

-- Two numbers make a ramp in Roblox; the library here reads the first and forgets the other.
local Ramp = setmetatable({
	new = function(from, to)
		if type(to) ~= "number" then return roblox.NumberSequence.new(from) end
		return roblox.NumberSequence.new({ roblox.NumberSequenceKeypoint.new(0, from), roblox.NumberSequenceKeypoint.new(1, to) })
	end,
}, { __index = roblox.NumberSequence })

function Mock.environment(side, player)
	local env = {}
	for _, k in { "Vector3", "Vector2", "CFrame", "Color3", "UDim", "UDim2", "Region3", "NumberRange", "NumberSequence", "ColorSequence", "NumberSequenceKeypoint", "ColorSequenceKeypoint", "Rect", "Font", "Enum", "PhysicalProperties" } do env[k] = roblox[k] end
	env.NumberSequence = Ramp
	env.CFrame = CFrameLib
	env.Enum = EnumLib
	env.Instance = Inst
	env.TweenInfo = TweenInfoLib
	env.Random = RandomLib
	env.Content = Mock.ContentLib
	env.RaycastParams = { new = function() return {} end }
	env.OverlapParams = env.RaycastParams
	env.task = mtask
	env.typeof = function(v)
		if raw[v] then return "Instance" end
		if type(v) == "table" then
			if v.__conn then return "RBXScriptConnection" end
			if v.__random then return "Random" end
		end
		return typeOf(v)
	end
	env.print = function(...) if Mock.verbose then print(side, ...) end end
	env.warn = function(...) local a = {} for _, x in { ... } do table.insert(a, tostring(x)) end table.insert(Mock.warnings, table.concat(a, " ")) end
	env.tick = function() return Mock.clock end
	env.time = function() return Mock.clock end
	env.os = { clock = if side == "server" then os.clock else function() return Mock.clock end, time = function() return math.floor(Mock.epoch or os.time()) end, date = os.date, difftime = os.difftime }
	if Mock.virtualServerClock then env.os.clock = function() return Mock.clock end end
	local views = {}
	views.RunService = proxy(service("RunService"), { IsServer = function() return side == "server" end, IsClient = function() return side == "client" end, IsStudio = function() return Mock.studio ~= false end, IsRunning = function() return true end,
		BindToRenderStep = function(_, name, pri, f) Mock.binds[(if player then player.Name else side) .. name] = { pri = pri, f = f } end })
	views.Players = if side == "server" then service("Players") else proxy(service("Players"), { LocalPlayer = player })
	local g = proxy(game, { GetService = function(_, n) return views[n] or service(n) end, Loaded = Signal.new("Loaded") })
	env.game = g
	env.workspace = service("Workspace")
	local cache = {}
	local pending = {}
	local function load(inst)
		local r = raw[inst]
		assert(r and r.file, "not a script: " .. tostring(inst))
		local e = table.clone(env)
		e.script = inst
		return luau.load(r.source, { debugName = r.file:sub(#ROOT + 2), environment = e, injectGlobals = true, codegenEnabled = true })
	end
	env.require = function(inst)
		assert(raw[inst], "require needs a ModuleScript")
		if cache[inst] == nil then
			assert(not pending[inst], "cyclic require of " .. raw[inst].props.Name)
			pending[inst] = true
			local v = load(inst)()
			assert(v ~= nil, "module returned nothing: " .. raw[inst].props.Name)
			cache[inst] = v
			pending[inst] = nil
		end
		return cache[inst]
	end
	env.__side = side
	-- Remotes behave differently per side.
	local function remote(self) return raw[self] end
	env.Instance = Inst
	Env[env] = true
	return { env = env, cache = cache, require = env.require, run = function(inst) mtask.spawn(load(inst)) end, player = player }
end

-- Client half of remotes: `OnClientEvent` and `FireServer` need to know who is asking.
Mock.currentPlayer = nil
local baseIndex = meta.__index
meta.__index = function(self, name)
	local r = raw[self]
	if name == "OnClientEvent" then
		local who = Mock.currentPlayer
		assert(who, "OnClientEvent used outside a client boot")
		r.client = r.client or {}
		r.client[who] = r.client[who] or Signal.new(name)
		return r.client[who]
	end
	return baseIndex(self, name)
end
function Methods.FireServer(self, ...) local a = pack(...) sig(raw[self], "OnServerEvent"):Fire(Mock.currentPlayer, table.unpack(a, 1, a.n)) end
function Methods.InvokeServer(self, ...)
	local a = pack(...)
	local who = Mock.currentPlayer
	mtask.wait(0.04)
	local f = raw[self].callbacks.OnServerInvoke
	assert(f, "OnServerInvoke is not set")
	local out = table.pack(f(who, table.unpack(a, 1, a.n)))
	Mock.currentPlayer = who
	return table.unpack(out, 1, out.n)
end

---------------------------------------------------------------- project tree and characters
-- With PLACE=SLOPELINE.rbxl the game comes out of the built place, so the build is tested too.
local PLACES = { ["src/shared"] = { "ReplicatedStorage", "Shared" }, ["src/server"] = { "ServerScriptService", "Server" }, ["src/client"] = { "StarterPlayer", "StarterPlayerScripts", "Client" }, ["src/first"] = { "ReplicatedFirst" } }
local place = if process.env.PLACE then roblox.deserializePlace(fs.readFile(ROOT .. "/" .. process.env.PLACE)) else nil
local function copy(parent, from, name, path)
	local isScript = from:IsA("LuaSourceContainer")
	local node = Mock.make(if isScript then from.ClassName else "Folder", name, parent)
	if isScript then raw[node].file = path .. ".luau" raw[node].source = from.Source end
	for _, c in from:GetChildren() do copy(node, c, c.Name, path .. "/" .. c.Name) end
	return node
end
function Mock.mount(parent, dir, name)
	if place then
		local at = place
		for k, n in PLACES[dir:match("src/%a+$")] do at = if k == 1 then at:GetService(n) else at:FindFirstChild(n) end
		return copy(parent, at, name, dir)
	end
	-- Same rules as build.luau: init.* makes the folder itself a script.
	local entry
	for _, f in fs.readDir(dir) do if f:match("^init%.") then entry = f end end
	local class = if entry and entry:match("%.server%.") then "Script" elseif entry and entry:match("%.client%.") then "LocalScript" elseif entry then "ModuleScript" else "Folder"
	local node = Mock.make(class, name, parent)
	if entry then raw[node].file = dir .. "/" .. entry raw[node].source = fs.readFile(raw[node].file) end
	for _, f in fs.readDir(dir) do
		if f ~= entry then
			if fs.isDir(dir .. "/" .. f) then Mock.mount(node, dir .. "/" .. f, f)
			else
				local base = f:gsub("%.luau$", "")
				local c = if base:match("%.client$") then "LocalScript" elseif base:match("%.server$") then "Script" else "ModuleScript"
				local s = Mock.make(c, (base:gsub("%.client$", ""):gsub("%.server$", "")), node)
				raw[s].file = dir .. "/" .. f
				raw[s].source = fs.readFile(raw[s].file) -- read now: file reads yield to Lune, not to our clock
			end
		end
	end
	return node
end
Mock.ROOT = ROOT
Mock.CFrame = CF
Mock.Vector3 = V3
Mock.workspaceNow = function() return Mock.clock end
Mock.spawn = mtask.spawn

function Mock.spawnCharacter(player)
	if player.Character then player.Character:Destroy() end
	-- What Roblox does: clone StarterPlayer.StarterCharacter, name it, add the Animate script.
	local rig = Methods.FindFirstChild(service("StarterPlayer"), "StarterCharacter")
	assert(rig, "no StarterCharacter: the player would get a Roblox avatar")
	local ch = Methods.Clone(rig)
	ch.Name = player.Name
	Mock.make("LocalScript", "Animate", ch)
	ch.Parent = service("Workspace")
	raw[player].props.Character = ch
	sig(raw[player], "CharacterAdded"):Fire(ch)
	return ch
end
function Mock.addPlayer(name, id)
	local p = Mock.make("Player", name)
	raw[p].props.UserId = id
	raw[p].props.DisplayName = name
	Mock.make("PlayerGui", "PlayerGui", p)
	Mock.make("PlayerScripts", "PlayerScripts", p)
	p.Parent = service("Players")
	sig(raw[service("Players")], "PlayerAdded"):Fire(p)
	return p
end
function Mock.removePlayer(p)
	sig(raw[service("Players")], "PlayerRemoving"):Fire(p)
	if p.Character then Methods.Destroy(p.Character) end
	setParent(p, raw[p], nil)
end
-- Resolves Motor6D/Weld chains so exports show real poses.
function Mock.solveJoints(character)
	local done = {}
	local joints = {}
	for _, d in Methods.GetDescendants(character) do
		if raw[d].class == "Motor6D" or raw[d].class == "Weld" then table.insert(joints, d) end
	end
	for _ = 1, 8 do
		for _, j in joints do
			local a, b = j.Part0, j.Part1
			if a and b then
				local t = if raw[j].class == "Motor6D" then j.Transform else CF.new()
				raw[b].props.CFrame = a.CFrame * j.C0 * t * j.C1:Inverse()
			end
		end
	end
end

function Mock.fire(serviceName, signal, ...) sig(raw[service(serviceName)], signal):Fire(...) end
function Mock.signalOf(inst, name) return sig(raw[inst], name) end
function Mock.step(dt)
	while Mock.unpacking > 0 do require("@lune/task").wait() end
	Mock.clock += dt
	if Mock.epoch then Mock.epoch += dt end
	pump()
	local rs = raw[service("RunService")]
	local order = {}
	for n, b in Mock.binds do table.insert(order, b) end
	table.sort(order, function(a, b) return a.pri < b.pri end)
	for _, b in order do mtask.spawn(b.f, dt) end
	for _, n in { "PreRender", "RenderStepped" } do sig(rs, n):Fire(dt) end
	for _, n in { "PreAnimation", "PreSimulation" } do sig(rs, n):Fire(dt) end
	sig(rs, "Stepped"):Fire(Mock.clock, dt)
	for _, n in { "PostSimulation", "Heartbeat" } do sig(rs, n):Fire(dt) end
	stepTweens()
end
function Mock.run(seconds, dt)
	dt = dt or 1 / 60
	for _ = 1, math.ceil(seconds / dt) do Mock.step(dt) end
end
return Mock
