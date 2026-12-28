--!strict
-- Fastest riders on each course.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Courses = require(ReplicatedStorage.Shared.Courses)
local Rules = require(ReplicatedStorage.Shared.Rules)

local Times = {}
Times.shade = 0.8

local course = "Alpine"

function Times.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local x, y = Router.header(body, "Best times", nav.home)
	local options = {}
	for _, id in Courses.Order do
		table.insert(options, { id = id, text = Courses.ById[id].name })
	end
	local w = math.min(size.X - x * 2, 860)
	local left = (size.X - w) / 2
	local panel: Frame? = nil
	local asked = 0

	local function show(id: string)
		course = id
		asked += 1
		local mine = asked
		if panel then
			panel:Destroy()
		end
		local top = y + (if compact then 60 else 78)
		local h = size.Y - top - (if compact then 16 else 52)
		local p = Kit.box(body, left, top, w, h, Kit.Tar, 14)
		panel = p
		local status = Kit.text(p, "Fetching times", 0, h / 2 - 20, w, 22, { align = Kit.C, color = Kit.Grit })
		task.spawn(function()
			local ok, view = State.ask("Times", { course = id })
			if mine ~= asked or not p.Parent then
				return
			end
			if not ok then
				status.Text = "Times did not load."
				Kit.button(p, w / 2 - 70, h / 2 + 16, 140, 46, {
					text = "Try again",
					size = 21,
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
			local row = if compact then 38 else 48
			Kit.text(p, view.scope, 24, if compact then 8 else 14, 300, if compact then 15 else 17, { font = Kit.Strong, color = Kit.Grit })
			local best = State.profile.best[id]
			Kit.text(p, if best then `Yours: {Rules.time(best)}` else "You have not set a time", w - 324, if compact then 8 else 14, 300, if compact then 15 else 17, { font = Kit.Strong, color = if best then Kit.Hi else Kit.Grit, align = Kit.R })
			local head = if compact then 34 else 48
			local list = Kit.scroll(p, 0, head, w, h - head - 10, #view.rows * row)
			for k, r in view.rows do
				local me = r.id == Players.LocalPlayer.UserId
				local line = Kit.box(list, 12, (k - 1) * row, w - 24, row - 4, if me then Kit.Hi else Kit.Kerb, 8, { BackgroundTransparency = if me then 0 elseif k % 2 == 1 then 0.55 else 1 })
				local ink = if me then Kit.Asphalt else Kit.Chalk
				local ts = if compact then 21 else 26
				local ty = (row - 4 - ts * 1.22) / 2
				Kit.text(line, tostring(k), 14, ty, 60, ts, { color = if me then ink elseif k <= 3 then Kit.Hi else Kit.Grit })
				Kit.text(line, r.name, 74, ty, w - 260, ts, { color = ink })
				Kit.text(line, Rules.time(r.ms), w - 184, ty, 146, ts, { color = ink, align = Kit.R })
			end
		end)
	end
	local tabs = Kit.segment(body, left, y, w, if compact then 46 else 56, options, course, show, if compact then 19 else 24)
	show(course)
	return { focus = tabs.buttons[course].hit, back = nav.home }
end

return Times
