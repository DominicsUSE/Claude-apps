--!nonstrict
-- Fastest riders on each course.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Showroom = require(Folder.Parent.Showroom)
local Courses = require(ReplicatedStorage.Shared.Courses)
local Rules = require(ReplicatedStorage.Shared.Rules)

local Times = {}
Times.shade = 0.92
Times.beside = true

local course = "Alpine"

function Times.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local x, y = Router.header(body, "Best times", nav.home)
	local options = {}
	for _, id in Courses.Order do
		table.insert(options, { id = id, text = Courses.ById[id].name })
	end
	local w = math.min(size.X - x * 2, 940)
	if Router.beside then
		local slab = x + w + 34
		Kit.slab(body, "left", slab, size)
		Showroom.view("Side", slab / size.X)
	end
	local panel: Frame? = nil
	local asked = 0

	local function show(id: string)
		course = id
		asked += 1
		local mine = asked
		if panel then
			panel:Destroy()
		end
		local top = y + (if compact then 54 else 74)
		local h = size.Y - top - (if compact then 14 else 44)
		local p = Kit.box(body, x, top, w, h, Kit.Tar, Kit.Round, { ClipsDescendants = true })
		panel = p
		local status = Kit.text(p, "Fetching times", 0, h / 2 - 20, w, 24, { align = Kit.C, color = Kit.Grit })
		task.spawn(function()
			local ok, view = State.ask("Times", { course = id })
			if mine ~= asked or not p.Parent then
				return
			end
			if not ok then
				status.Text = "Times did not load."
				Kit.button(p, w / 2 - 80, h / 2 + 16, 160, 50, {
					text = "Try again",
					on = function()
						show(id)
					end,
				})
				return
			end
			if #view.rows == 0 then
				status.Text = "Nobody has set a time here. Ride a race or time trial to be first."
				return
			end
			status:Destroy()
			local row = if compact then 38 else 50
			local best = State.profile.best[id]
			Kit.text(p, view.scope, 22, if compact then 7 else 13, 300, if compact then 15 else 18, { font = Kit.Strong, color = Kit.Grit })
			Kit.text(p, if best then `Yours: {Rules.time(best)}` else "You have not set a time", w - 322, if compact then 7 else 13, 300, if compact then 15 else 18, { font = Kit.Strong, color = if best then Kit.Hi else Kit.Grit, align = Kit.R })
			local head = if compact then 31 else 46
			local list = Kit.scroll(p, 0, head, w, h - head, #view.rows * row)
			for k, r in view.rows do
				local me = r.id == Players.LocalPlayer.UserId
				local line = Kit.box(list, 0, (k - 1) * row, w, row - 2, if me then Kit.Hi elseif k % 2 == 1 then Kit.Kerb else Kit.Tar)
				local ink = if me then Kit.Asphalt else Kit.Chalk
				local ts = if compact then 23 else 30
				local medal = Kit.Medal[k]
				Kit.box(line, 0, 0, if compact then 48 else 64, row - 2, medal or (if me then Kit.Hi else Kit.Line))
				Kit.text(line, tostring(k), 0, 0, if compact then 48 else 64, ts, { align = Kit.C, font = Kit.Display, color = if medal or me then Kit.Asphalt else Kit.Chalk, h = row - 2 })
				local side = row - 10
				Kit.avatar(line, if compact then 58 else 78, 4, side, r.id, r.name)
				Kit.text(line, r.name, (if compact then 68 else 92) + side, 0, w - 360, ts, { color = ink, h = row - 2 })
				Kit.text(line, Rules.time(r.ms), w - 186, 0, 164, ts, { color = ink, align = Kit.R, font = Kit.Display, h = row - 2 })
			end
		end)
	end
	local tabs = Kit.segment(body, x, y, w, if compact then 44 else 58, options, course, show, if compact then 20 else 27)
	show(course)
	return { focus = tabs.buttons[course].hit, back = nav.home }
end

return Times
