--!nonstrict
-- Best times per course. Global through ordered stores; if those are out of
-- reach, the board says so and shows this server's times instead.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage").Shared
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Rules = require(Shared.Rules)

local D = Config.Data
local SHOWN = 50
local WALL_ROWS = 8

export type Row = { id: number, name: string, ms: number }

local Times = {}

local stores: { [string]: OrderedDataStore } = {}
local global: { [string]: { Row }? } = {}
local here: { [string]: { [number]: Row } } = {}
local names: { [number]: string } = {}
local faces: { [string]: SurfaceGui } = {}

for _, id in Courses.Order do
	here[id] = {}
end

local function storeFor(courseId: string): OrderedDataStore?
	if not stores[courseId] then
		pcall(function()
			stores[courseId] = DataStoreService:GetOrderedDataStore(D.TimesPrefix .. courseId)
		end)
	end
	return stores[courseId]
end

local function nameOf(id: number): string
	if not names[id] then
		local player = Players:GetPlayerByUserId(id)
		if player then
			names[id] = player.DisplayName
		else
			local ok, name = pcall(function()
				return Players:GetNameFromUserIdAsync(id)
			end)
			if not ok then
				return "Rider " .. id % 10000 -- not cached, so the next refresh tries again
			end
			names[id] = name
		end
	end
	return names[id]
end

local function sorted(rows: { Row }): { Row }
	table.sort(rows, function(a, b)
		return a.ms < b.ms
	end)
	return rows
end

-- Global rows with this server's fresher results folded in.
function Times.view(courseId: string): { scope: string, rows: { Row } }
	local rows: { Row } = {}
	local seen: { [number]: Row } = {}
	local base = global[courseId]
	for _, row in base or {} do
		local copy = table.clone(row)
		seen[row.id] = copy
		table.insert(rows, copy)
	end
	for id, row in here[courseId] do
		if seen[id] then
			seen[id].ms = math.min(seen[id].ms, row.ms)
		else
			table.insert(rows, table.clone(row))
		end
	end
	sorted(rows)
	return { scope = if base then "All riders" else "This server", rows = table.move(rows, 1, math.min(#rows, SHOWN), 1, {}) }
end

local function label(parent: Instance, text: string, x: number, w: number, y: number, align: Enum.TextXAlignment, color: Color3)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Position, t.Size = UDim2.fromScale(x, y), UDim2.fromScale(w, 0.062)
	t.Font = Enum.Font.Highway
	t.Text = text
	t.TextScaled = true
	t.TextColor3 = color
	t.TextXAlignment = align
	t.TextTruncate = Enum.TextTruncate.AtEnd
	t.Parent = parent
end

local function paint(courseId: string)
	local gui = faces[courseId]
	if not gui then
		return
	end
	gui:ClearAllChildren()
	local chalk, grit, hi = Color3.fromRGB(243, 241, 234), Color3.fromRGB(150, 158, 168), Color3.fromRGB(214, 242, 30)
	label(gui, Courses.ById[courseId].name, 0.07, 0.86, 0.05, Enum.TextXAlignment.Left, chalk)
	local view = Times.view(courseId)
	label(gui, view.scope, 0.07, 0.6, 0.125, Enum.TextXAlignment.Left, grit)
	if #view.rows == 0 then
		label(gui, "No times yet. Set the first.", 0.07, 0.86, 0.3, Enum.TextXAlignment.Left, grit)
	end
	for k = 1, math.min(WALL_ROWS, #view.rows) do
		local row = view.rows[k]
		local y = 0.215 + (k - 1) * 0.092
		local color = if k == 1 then hi else chalk
		label(gui, tostring(k), 0.07, 0.07, y, Enum.TextXAlignment.Left, color)
		label(gui, row.name, 0.16, 0.48, y, Enum.TextXAlignment.Left, color)
		label(gui, Rules.time(row.ms), 0.65, 0.28, y, Enum.TextXAlignment.Right, color)
	end
end

function Times.wall(parts: { [string]: BasePart })
	for id, part in parts do
		local gui = Instance.new("SurfaceGui")
		gui.Name = "Wall"
		gui.Face = Enum.NormalId.Front
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 40
		gui.LightInfluence = 0
		gui.MaxDistance = 220
		gui.Parent = part
		faces[id] = gui
		paint(id)
	end
end

function Times.submit(player: Player, courseId: string, ms: number, saving: boolean)
	local id = player.UserId
	names[id] = player.DisplayName
	local mine = here[courseId][id]
	if not mine or ms < mine.ms then
		here[courseId][id] = { id = id, name = player.DisplayName, ms = ms }
		paint(courseId)
	end
	local store = storeFor(courseId)
	if not saving or not store then
		return
	end
	task.spawn(function()
		for attempt = 1, 3 do
			local ok, err = pcall(function()
				store:UpdateAsync(tostring(id), function(old: any)
					if type(old) == "number" and old <= ms then
						return nil
					end
					return ms
				end)
			end)
			if ok then
				return
			end
			if attempt == 3 then
				warn("Slopeline: best time not recorded:", err)
			else
				task.wait(2 ^ attempt)
			end
		end
	end)
end

local function refresh(courseId: string)
	local store = storeFor(courseId)
	if not store then
		return
	end
	local ok, page = pcall(function()
		return store:GetSortedAsync(true, SHOWN):GetCurrentPage()
	end)
	if not ok then
		return -- keep showing what we had
	end
	local rows: { Row } = {}
	for _, entry in page do
		local id = tonumber(entry.key)
		if id then
			table.insert(rows, { id = id, name = nameOf(id), ms = entry.value })
		end
	end
	global[courseId] = rows
	paint(courseId)
end

function Times.start()
	task.spawn(function()
		while true do
			for _, id in Courses.Order do
				refresh(id)
				task.wait(2)
			end
			task.wait(D.LeaderboardRefresh)
		end
	end)
end

return Times
