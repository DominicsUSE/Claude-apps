--!nonstrict
-- Character, skateboard and shop: one screen in three trims. Categories on the left, your rider
-- in the middle, what there is to put on them on the right. All of it comes from the catalogue,
-- so a new item or a whole new slot shows up here by itself.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Showroom = require(Folder.Parent.Showroom)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Catalog = require(Shared.Catalog)
local Rules = require(Shared.Rules)

local Locker = {}

local TITLES = { Rider = "Character", Board = "Skateboard", Shop = "Shop" }
local SHOP = {
	{ id = "Everything", all = true },
	{ id = "Clothing", from = "RiderTabs" },
	{ id = "Skateboard", from = "BoardTabs" },
}

local tabOf: { [string]: number } = {} -- each trim remembers where you were
local partOf = 1

local function forBoard(slot: string): boolean
	for _, tab in Catalog.BoardTabs do
		if table.find(tab.slots, slot) then
			return true
		end
	end
	return false
end

local function tabsFor(kind: string): { any }
	if kind == "Shop" then
		return SHOP
	end
	local tabs = table.clone(if kind == "Rider" then Catalog.RiderTabs else Catalog.BoardTabs) :: { any }
	if kind == "Rider" and (Catalog :: any).Riders then
		table.insert(tabs, 1, { id = "Riders", riders = true })
	end
	return tabs
end

-- What a tab shows, in blocks of { heading, items }.
local function blocksFor(tab: any): { any }
	local out = {}
	if tab.riders then
		return out
	elseif tab.slots then
		for _, slot in tab.slots do
			table.insert(out, { Catalog.SlotNames[slot] or slot, Catalog.BySlot[slot] or {} })
		end
		return out
	end
	local list = {}
	for _, from in if tab.all then { "RiderTabs", "BoardTabs" } else { tab.from } do
		for _, t in (Catalog :: any)[from] do
			for _, slot in t.slots do
				for _, item in Catalog.BySlot[slot] or {} do
					if not State.profile.owned[item.id] then
						table.insert(list, item)
					end
				end
			end
		end
	end
	local level = Rules.level(State.profile.xp)
	table.sort(list, function(a, b)
		-- What you could wear today first, then by what it costs.
		local x, y = a.level <= level, b.level <= level
		if x ~= y then
			return x
		end
		return if a.price ~= b.price then a.price < b.price else a.name < b.name
	end)
	return { { if #list > 0 then `{#list} you do not own yet` else "You own everything in the shop", list } }
end

-- The colours that say what an item is, for its tile.
local function tones(item: any): { Color3 }
	if item.base then
		return { item.base, item.ink }
	elseif item.from then
		return { item.from, item.to }
	elseif item.color then
		return { item.color }
	elseif Catalog.Dyes[item.slot] and item.dye then
		local a, b = Catalog.colors(item, State.profile.dyes)
		return if #Catalog.Dyes[item.slot].parts > 1 then { a, b } else { a }
	end
	return {}
end

function Locker.build(body: Frame, _: any, nav: any, kind: string): any
	local compact = Stage.compact
	local size = Stage.size
	local tabs = tabsFor(kind)
	local tabIndex = math.clamp(tabOf[kind] or 1, 1, #tabs)
	local chosen: string? = nil
	local look: any = nil -- a whole rider being tried on
	local busy = false

	local x = if compact then 34 else 56
	local lw = if compact then 156 else 216
	local rw = if compact then 306 else 368
	local edge = if compact then 34 else 48
	local slabL, slabR = x + lw + (if compact then 14 else 24), rw + edge + (if compact then 16 else 24)
	Kit.slab(body, "left", slabL, size)
	Kit.slab(body, "right", slabR, size)
	if compact then
		-- The title sits right of the Roblox buttons here, out over the rider
		Kit.box(body, slabL, -60, 180 + 44 + 14 + Kit.width(TITLES[kind], 38, Kit.Display) + 18 - slabL, 60 + 62, Kit.Asphalt, 0, { ZIndex = 0 })
	end
	local _, y = Router.header(body, TITLES[kind], nav.home, 46)
	local rx = size.X - edge - rw
	local setPurse = Router.purse(body, edge)
	setPurse(State.profile.bolts)
	local middle = (slabL + (size.X - slabL - slabR) / 2) / size.X * 2 - 1

	local shelf: ScrollingFrame? = nil
	local kept = 0
	local palette: Frame? = nil
	local detail: Frame = nil :: any
	local tabButtons: { any } = {}
	local drawAll: () -> ()
	local drawTiles: () -> ()
	local first: GuiObject? = nil

	local function item(): any
		return chosen and Catalog.Items[chosen]
	end

	-- What the rider in the middle should be wearing now.
	local function tryOn(dyes: any?)
		if look then
			local wear, colours = Catalog.unpack(look.wear)
			local all = table.clone(State.profile.equipped)
			for slot, id in wear do
				all[slot] = id
			end
			local mixed = table.clone(State.profile.dyes)
			for id, dye in colours do
				mixed[id] = dye
			end
			Showroom.preview(all, mixed)
			Showroom.view("Full", middle)
			return
		end
		local now = item()
		if now then
			local wear = table.clone(State.profile.equipped)
			wear[now.slot] = now.id
			Showroom.preview(wear, dyes or State.profile.dyes)
			Showroom.view(Showroom.For[now.slot] or "Full", middle)
		else
			Showroom.preview(nil, nil)
			local slots = tabs[tabIndex].slots
			Showroom.view(if slots then Showroom.For[slots[1]] or "Full" elseif kind == "Board" then "Board" else "Full", middle)
		end
	end

	local function send(action: string, arg: any, done: ((any) -> ())?)
		task.spawn(function()
			local ok, result = State.ask(action, arg)
			if ok then
				if done then
					done(result)
				end
			else
				State.fire("Toast", result or "That did not work. Try again.", "bad")
			end
			if body.Parent then
				busy = false
				drawAll()
			end
		end)
	end

	-- Colours, along the bottom under the rider
	local function drawPalette()
		if palette then
			palette:Destroy()
			palette = nil
		end
		local now = item()
		local spec = now and Catalog.Dyes[now.slot]
		if look or not spec or not now.dye or not State.profile.owned[now.id] then
			return
		end
		local count = #spec.colors
		local room = size.X - slabL - slabR - (if compact then 24 else 60)
		local cell, gap = if compact then 28 else 32, if compact then 5 else 7
		local cols = math.min(math.floor((room - 24 + gap) / (cell + gap)), math.ceil(count / 2))
		local rows = math.ceil(count / cols)
		local pw = cols * (cell + gap) - gap + 28
		local th = if compact then 34 else 42
		local ph = th + rows * (cell + gap) + 16
		local f = Kit.panel(body, slabL + (size.X - slabL - slabR - pw) / 2, size.Y - ph - (if compact then 12 else 32), pw, ph, { Active = true, Name = "Palette" })
		palette = f
		partOf = math.min(partOf, #spec.parts)
		local own = State.profile.dyes[now.id] or now.dye
		local pair = { own[1] or 1, own[2] or own[1] or 1 }
		local marks = {}
		local function paint()
			for n, m in marks do
				m.Visible = pair[partOf] == n
			end
		end
		if #spec.parts > 1 then
			local options = {}
			for n, name in spec.parts do
				options[n] = { id = tostring(n), text = name }
			end
			Kit.segment(f, 0, 0, pw, th, options, tostring(partOf), function(id)
				partOf = tonumber(id) or 1
				paint()
			end, if compact then 17 else 20)
		else
			Kit.text(f, spec.parts[1], 14, 4, pw - 28, if compact then 18 else 21, { h = th - 8 })
		end
		for n, color in spec.colors do
			local cx, cy = 14 + (n - 1) % cols * (cell + gap), th + 10 + (n - 1) // cols * (cell + gap)
			local hit = Kit.make("TextButton", { Name = "Dye" .. n, Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(cx, cy), Size = UDim2.fromOffset(cell, cell), BackgroundColor3 = color }, f)
			Kit.make("UICorner", { CornerRadius = UDim.new(0, 3) }, hit)
			local mark = Kit.box(hit, -3, -3, cell + 6, cell + 6, nil, 5, { Name = "Mark" })
			Kit.stroke(mark, Kit.Chalk, 2.5)
			marks[n] = mark
			hit.Activated:Connect(function()
				if pair[partOf] == n then
					return
				end
				pair[partOf] = n
				Audio.play("click")
				paint()
				local dyes = table.clone(State.profile.dyes)
				dyes[now.id] = { pair[1], pair[2] }
				State.profile.dyes = dyes -- shown at once; the server's copy follows
				tryOn()
				drawTiles()
				task.spawn(function()
					local ok, err = State.ask("Dye", { id = now.id, main = pair[1], second = pair[2] })
					if not ok then
						State.fire("Toast", err or "That colour did not stick. Try again.", "bad")
					end
				end)
			end)
		end
		paint()
	end

	-- What is picked, and the one thing you can do about it
	local function drawDetail()
		detail:ClearAllChildren()
		local dw, dh = rw, detail.Size.Y.Offset
		local bh = if compact then 46 else 60
		local by = dh - bh
		local now = item()
		if look then
			Kit.text(detail, look.name, 0, 0, dw, if compact then 24 else 32)
			Kit.text(detail, look.blurb or "", 0, if compact then 26 else 38, dw, if compact then 14 else 17, { font = Kit.Body, color = Kit.Grit, wrap = true, h = 42 })
			local b = Kit.button(detail, 0, by, dw, bh, { kind = "primary", text = "Wear this rider", size = if compact then 24 else 30, enabled = not busy, on = function()
				if busy then
					return
				end
				busy = true
				local id = look.id
				send("Wear", { id = id }, function(missing)
					look = nil
					State.fire("Toast", if missing == 0 then "Dressed." else `Dressed, apart from {missing} {if missing == 1 then "piece" else "pieces"} you do not own yet.`, "good")
				end)
			end })
			first = b.hit
			return
		end
		if not now then
			local text = if kind == "Shop" then "Pick something to see it on your rider before you buy it." elseif tabs[tabIndex].riders then "Pick a rider to try the whole look on." else ""
			Kit.text(detail, text, 0, 6, dw, if compact then 15 else 18, { font = Kit.Body, color = Kit.Grit, wrap = true, h = 60 })
			return
		end
		local owned = State.profile.owned[now.id] == true
		local worn = State.profile.equipped[now.slot] == now.id
		Kit.text(detail, now.name, 0, 0, dw - (if owned then 0 else 100), if compact then 24 else 32)
		if not owned then
			Kit.nut(detail, dw - 82, if compact then 14 else 18, if compact then 18 else 22)
			Kit.text(detail, Rules.commas(now.price), dw - 70, 0, 70, if compact then 24 else 30, { align = Kit.R })
		end
		if not compact or not owned then
			Kit.text(detail, now.blurb, 0, if compact then 26 else 38, dw, if compact then 14 else 17, { font = Kit.Body, color = Kit.Grit, wrap = not compact, h = if compact then 18 else 42 })
		end
		local level = Rules.level(State.profile.xp)
		if owned then
			local b = Kit.button(detail, 0, by, dw, bh, { kind = if worn then "plain" else "primary", text = if not worn then "Put it on" elseif now.slot == "Board" then "Riding it" elseif forBoard(now.slot) then "On your board" elseif now.name == "Nothing" then "Going without" else "Wearing it", icon = if worn then "check" else nil, align = Kit.C, size = if compact then 22 else 28, enabled = not worn and not busy, on = function()
				if not busy then
					busy = true
					send("Equip", { id = now.id })
				end
			end })
			if worn then
				b.label.TextColor3 = Kit.Grit
			end
		else
			local short = now.price - State.profile.bolts
			local text, open = "Buy it", true
			if level < now.level then
				text, open = `Opens at level {now.level}`, false
			elseif short > 0 then
				text, open = `{Rules.commas(short)} bolts short`, false
			end
			local b
			b = Kit.button(detail, 0, by, dw, bh, { kind = "primary", text = text, size = if compact then 24 else 32, enabled = open and not busy, on = function()
				if busy then
					return
				end
				busy = true
				b.enable(false)
				b.set("Buying")
				send("Buy", { id = now.id }, function()
					Audio.play("buy")
					State.fire("Toast", `{now.name} is yours, and on.`, "good")
				end)
			end })
		end
	end

	local function choose(id: string)
		chosen, look = id, nil
		local now = Catalog.Items[id]
		tryOn()
		-- Your own things go straight on. There is nothing to confirm.
		if State.profile.owned[id] and State.profile.equipped[now.slot] ~= id and not busy then
			busy = true
			State.profile.equipped = table.clone(State.profile.equipped)
			State.profile.equipped[now.slot] = id
			send("Equip", { id = id })
		end
		drawTiles()
		drawDetail()
		drawPalette()
	end

	function drawTiles()
		local at = if shelf then shelf.CanvasPosition else Vector2.new(0, kept)
		if shelf then
			shelf:Destroy()
		end
		local tab = tabs[tabIndex]
		local top = y + (if compact then 0 else 4)
		local h = detail.Position.Y.Offset - top - (if compact then 8 else 18)
		local list = Kit.scroll(body, rx - 4, top, rw + 14, h, 0)
		shelf = list
		local ly = 2
		if tab.riders then
			for _, r in (Catalog :: any).Riders do
				local ch = if compact then 50 else 66
				local c = Kit.choice(list, 4, ly, rw, ch, r.id, function()
					look, chosen = r, nil
					tryOn()
					drawTiles()
					drawDetail()
					drawPalette()
				end)
				Kit.text(c.plate, r.name, 14, if compact then 4 else 7, rw - 28, if compact then 22 else 28)
				Kit.text(c.plate, r.blurb or "", 14, if compact then 27 else 37, rw - 20, if compact then 13 else 15, { font = Kit.Body, color = Kit.Grit })
				c.set(look == r, true)
				ly += ch + 8
			end
		end
		local level = Rules.level(State.profile.xp)
		local blocks = blocksFor(tab)
		for _, block in blocks do
			local items = block[2]
			Kit.text(list, block[1], 6, ly, rw - 12, if compact then 17 else 21, { color = Kit.Grit })
			ly += if compact then 23 else 30
			local plain = #items > 0
			for _, i in items do
				plain = plain and i.color ~= nil and i.blurb == ""
			end
			if plain then
				-- Skin: nothing to read, only to see
				local cols = 8
				local gap = if compact then 5 else 7
				local cell = (rw - gap * (cols - 1)) / cols
				for k, i in items do
					local hit = Kit.make("TextButton", { Name = i.id, Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(4 + (k - 1) % cols * (cell + gap), ly + (k - 1) // cols * (cell + gap)), Size = UDim2.fromOffset(cell, cell), BackgroundColor3 = i.color }, list)
					Kit.make("UICorner", { CornerRadius = UDim.new(0, 3) }, hit)
					if State.profile.equipped[i.slot] == i.id then
						Kit.stroke(Kit.box(hit, 0, 0, cell, cell, nil, 3), Kit.Hi, 3)
					end
					hit.Activated:Connect(function()
						Audio.play("click")
						choose(i.id)
					end)
				end
				ly += math.ceil(#items / cols) * (cell + gap) + 12
				continue
			end
			local gap = if compact then 6 else 8
			local cw, ch = (rw - gap) / 2, if compact then 48 else 62
			for k, i in items do
				local owned = State.profile.owned[i.id] == true
				local worn = State.profile.equipped[i.slot] == i.id
				local c = Kit.choice(list, 4 + (k - 1) % 2 * (cw + gap), ly + (k - 1) // 2 * (ch + gap), cw, ch, i.id, function()
					choose(i.id)
				end)
				local on = if chosen then chosen == i.id else worn and kind ~= "Shop"
				c.set(on, true)
				local paints = tones(i)
				for n, color in paints do
					Kit.box(c.plate, 0, (n - 1) * (ch / #paints), if compact then 9 else 12, ch / #paints, color, 0, { ZIndex = 2 })
				end
				local left = if compact then 18 else 24
				Kit.text(c.plate, i.name, left, if compact then 5 else 8, cw - left - 6, if compact then 17 else 20)
				local sy, ss = if compact then 25 else 34, if compact then 13 else 15
				if worn then
					Kit.text(c.plate, "On", left, sy, 80, ss, { font = Kit.Strong, color = Kit.Hi })
				elseif owned then
					Kit.text(c.plate, "Owned", left, sy, 80, ss, { font = Kit.Strong, color = Kit.Grit })
				else
					Kit.nut(c.plate, left + 6, sy + ss * 0.55, ss - 2, Kit.Chalk)
					Kit.text(c.plate, Rules.commas(i.price), left + 17, sy, 60, ss, { font = Kit.Strong })
					if level < i.level then
						Kit.text(c.plate, `Level {i.level}`, cw - 76, sy, 68, ss, { font = Kit.Strong, color = Kit.Grit, align = Kit.R })
					end
				end
				if on then
					first = c.hit
				end
			end
			ly += math.ceil(#items / 2) * (ch + gap) + (if compact then 6 else 10)
		end
		list.CanvasSize = UDim2.fromOffset(0, ly)
		list.ScrollBarThickness = if ly > h then 5 else 0
		list.CanvasPosition = Vector2.new(at.X, math.clamp(at.Y, 0, math.max(ly - h, 0)))
	end

	function drawAll()
		setPurse(State.profile.bolts)
		drawTiles()
		drawDetail()
		drawPalette()
		tryOn()
	end

	local function openTab(k: number)
		tabIndex = k
		tabOf[kind] = k
		for n, b in tabButtons do
			b.label.TextColor3 = if n == k then Kit.Chalk else Kit.Grit
			Kit.tween(b.mark, 0.14, { Size = UDim2.fromOffset(4, if n == k then b.h else 0) })
		end
		look, chosen = nil, nil
		if shelf then
			shelf.CanvasPosition = Vector2.zero
		end
		-- Start on what you have on, so its colours are there straight away.
		local slots = tabs[k].slots
		if slots then
			for _, slot in slots do
				local worn = Catalog.worn(State.profile.equipped, slot)
				if Catalog.Dyes[slot] and worn.dye then
					chosen = worn.id
					break
				end
			end
			chosen = chosen or Catalog.worn(State.profile.equipped, slots[1]).id
		end
		drawAll()
	end

	local dh = if compact then 98 else 154
	detail = Kit.box(body, rx, size.Y - dh - (if compact then 14 else 36), rw, dh, nil, nil, { Name = "Detail" })

	local step = math.min(if compact then 46 else 56, (size.Y - y - 16) / #tabs)
	for k, tab in tabs do
		local h = step - 5
		local b: any = Kit.button(body, x, y + (k - 1) * step + (if compact then 0 else 4), lw, h, {
			kind = "ghost",
			text = tab.id,
			align = Kit.L,
			size = if compact then 21 else 26,
			on = function()
				if tabIndex ~= k then
					openTab(k)
				end
			end,
		})
		b.mark = Kit.box(b.hit, 0, 0, 4, 0, Kit.Hi, 0, { ZIndex = 3 })
		b.h = h
		b.hit.MouseLeave:Connect(function()
			b.label.TextColor3 = if tabIndex == k then Kit.Chalk else Kit.Grit
		end)
		tabButtons[k] = b
	end
	if not compact and kind ~= "Shop" then
		local hint = if State.device == "touch" then "Drag to turn" else "Drag to turn, scroll to zoom"
		local hw = Kit.width(hint, 16, Kit.Body) + 28
		local tag = Kit.panel(body, slabL + (size.X - slabL - slabR - hw) / 2, 60, hw, 32, { Name = "Hint" })
		Kit.text(tag, hint, 0, 0, hw, 16, { font = Kit.Body, align = Kit.C, h = 32 })
	end
	openTab(tabIndex)

	return {
		focus = first or tabButtons[tabIndex].hit,
		back = nav.home,
		update = function()
			if not busy then
				drawAll()
			end
		end,
		closed = function()
			Showroom.preview(nil, nil)
			task.spawn(State.ask, "Refit")
		end,
	}
end

return Locker
