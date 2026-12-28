--!nonstrict
-- Three things to do today, and what they pay.

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Showroom = require(Folder.Parent.Showroom)
local Rules = require(game:GetService("ReplicatedStorage").Shared.Rules)

local Goals = {}
Goals.shade = 0.92
Goals.beside = true

function Goals.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local x, y = Router.header(body, "Today's goals", nav.home)
	local w = math.min(size.X - x * 2, 900)
	if Router.beside then
		local slab = x + w + 34
		Kit.slab(body, "left", slab, size)
		Showroom.view("Side", slab / size.X)
	end
	local setPurse = Router.purse(body, size.X - x - w)
	local h, gap = if compact then 86 else 124, if compact then 10 else 14
	local f = Kit.make("Frame", { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, 3 * (h + gap) + 40), BackgroundTransparency = 1 }, body)
	local first: GuiObject? = nil

	local function draw()
		f:ClearAllChildren()
		first = nil
		setPurse(State.profile.bolts)
		for k, goal in State.profile.goals do
			local done = goal.progress >= goal.target
			local card = Kit.box(f, 0, (k - 1) * (h + gap), w, h, Kit.Tar, Kit.Round, { ClipsDescendants = true })
			if done and not goal.claimed then
				Kit.box(card, 0, 0, 5, h, Kit.Hi)
			end
			local bw = if compact then 172 else 224
			local tw = w - bw - 76
			Kit.text(card, goal.text, 26, if compact then 10 else 18, tw, if compact then 26 else 34, { color = if goal.claimed then Kit.Grit else Kit.Chalk })
			local my = h - (if compact then 27 else 38)
			Kit.meter(card, 26, my, tw - 120, 7, goal.progress / goal.target, if goal.claimed then Kit.Grit else Kit.Hi)
			Kit.text(card, `{Rules.commas(goal.progress)} of {Rules.commas(goal.target)}`, tw - 82, my - 8, 120, if compact then 17 else 20, { font = Kit.Strong, color = Kit.Grit })
			local bh = if compact then 52 else 64
			if goal.claimed then
				Kit.icon(card, "check", w - bw - 24 + 24, h / 2, if compact then 22 else 28, Kit.Grit)
				Kit.text(card, "Collected", w - bw - 24 + 48, 0, bw - 48, if compact then 22 else 28, { color = Kit.Grit, h = h })
			elseif done then
				local b: any
				b = Kit.button(card, w - bw - 24, (h - bh) / 2, bw, bh, {
					kind = "primary",
					text = `Collect {goal.reward}`,
					size = if compact then 26 else 34,
					on = function()
						b.enable(false)
						local ok, result = State.ask("Claim", { id = goal.id })
						if ok then
							Audio.play("buy")
							State.fire("Toast", `{result} bolts collected.`, "good")
						else
							State.fire("Toast", result or "That did not work. Try again.", "bad")
							b.enable(true)
						end
					end,
				})
				first = first or b.hit
			else
				Kit.nut(card, w - 24 - bw + 40, h / 2, if compact then 26 else 32)
				Kit.text(card, tostring(goal.reward), w - 24 - bw + 66, 0, 100, if compact then 32 else 42, { h = h })
			end
		end
		local left = 86400 - os.time() % 86400
		Kit.text(f, `New goals in {left // 3600} h {left % 3600 // 60} min. Collect finished ones before then.`, 2, 3 * (h + gap) + 2, w, if compact then 16 else 19, { font = Kit.Body, color = Kit.Grit })
	end
	draw()
	return { focus = first, back = nav.home, update = draw }
end

return Goals
