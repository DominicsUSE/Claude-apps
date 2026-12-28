--!strict
-- Three goals a day, the same for everyone. No streaks to keep up.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Rules = require(ReplicatedStorage.Shared.Rules)

local Goals = {}
Goals.shade = 0.8

function Goals.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local x, y = Router.header(body, "Today's goals", nav.home)
	local setPurse = Router.purse(body)
	local w = math.min(size.X - x * 2, 860)
	local left = (size.X - w) / 2
	local h = if compact then 86 else 116
	local gap = if compact then 12 else 18
	local holder: Frame? = nil
	local first: GuiObject? = nil

	local function draw()
		setPurse(State.profile.bolts)
		if holder then
			holder:Destroy()
		end
		first = nil
		local f = Kit.box(body, left, y, w, 520)
		holder = f
		for k, goal in State.profile.goals do
			local done = goal.progress >= goal.target
			local card = Kit.box(f, 0, (k - 1) * (h + gap), w, h, Kit.Tar, 14)
			if done and not goal.claimed then
				Kit.stroke(card, Kit.Hi, 3)
			end
			local bw = if compact then 150 else 190
			local tw = w - bw - 80
			Kit.text(card, goal.text, 26, if compact then 12 else 20, tw, if compact then 23 else 29, { color = if goal.claimed then Kit.Grit else Kit.Chalk })
			Kit.meter(card, 26, h - (if compact then 32 else 42), tw - 110, if compact then 8 else 10, goal.progress / goal.target, if goal.claimed then Kit.Line else Kit.Hi)
			Kit.text(card, `{Rules.commas(goal.progress)} of {Rules.commas(goal.target)}`, tw - 74, h - (if compact then 40 else 50), 110, if compact then 16 else 18, { font = Kit.Strong, color = Kit.Grit })
			if goal.claimed then
				Kit.text(card, "Collected", w - bw - 24, 0, bw, if compact then 21 else 25, { color = Kit.Grit, align = Kit.C, h = h })
			elseif done then
				local b: any
				b = Kit.button(card, w - bw - 24, (h - (if compact then 50 else 60)) / 2, bw, if compact then 50 else 60, {
					kind = "primary",
					text = `Collect {goal.reward}`,
					size = if compact then 21 else 26,
					on = function()
						b.enable(false)
						local ok, result = State.ask("Claim", { id = goal.id })
						if ok then
							Audio.play("buy")
							State.fire("Toast", `{result} bolts collected.`, "good")
						else
							State.fire("Toast", result, "bad")
							b.enable(true)
						end
					end,
				})
				first = first or b.hit
			else
				Kit.nut(card, w - bw + 34, h / 2, if compact then 26 else 32)
				Kit.text(card, tostring(goal.reward), w - bw + 58, 0, 90, if compact then 28 else 34, { h = h })
			end
		end
		local left24 = 86400 - os.time() % 86400
		Kit.text(f, `New goals in {left24 // 3600} h {left24 % 3600 // 60} min. Collect finished ones before then.`, 4, 3 * (h + gap) + 2, w, if compact then 16 else 18, { font = Kit.Body, color = Kit.Grit })
	end
	draw()
	return { focus = first, back = nav.home, update = draw }
end

return Goals
