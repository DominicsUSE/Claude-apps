--!nonstrict
-- The run does not stop for a menu, so this one is small and quick to leave. Anything that would
-- throw the run away asks for a second press.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local CameraRig = require(Folder.Parent.CameraRig)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local Courses = require(ReplicatedStorage.Shared.Courses)

local Pause = {}
Pause.shade = 0.45

function Pause.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local run = State.run
	local x = if compact then 34 else 56
	local w = if compact then 292 else 340
	Kit.slab(body, "left", w + x * 2, size)
	local y = if compact then 6 else 150
	local tx = if compact then 180 else x -- on phones the title sits beside the Roblox buttons
	Kit.text(body, "Paused", tx, y, w, if compact then 42 else 64, { font = Kit.Display })
	local race = run and run.mode == "Race" and #run.riders > 1
	Kit.text(body, if run and run.mode == "Free" then Courses.ById[run.course].name else "The clock is still running.", tx + 2, y + (if compact then 38 else 68), w, if compact then 14 else 19, { font = Kit.Body, color = Kit.Grit })

	local h, gap = if compact then 44 else 58, if compact then 8 else 10
	local at = y + (if compact then 66 else 118)
	local function place(): number
		local now = at
		at += h + gap
		return now
	end
	local size1 = if compact then 24 else 30
	local resume = Kit.button(body, x, place(), w, h, { kind = "primary", text = "Resume", icon = "play", size = size1, align = Kit.L, on = nav.resume })
	Kit.sure(body, x, place(), w, h, {
		text = if race then "Leave and race again" else "Restart run",
		ask = if race then "Leave this race?" else "Start over?",
		icon = "restart",
		size = size1,
		align = Kit.L,
		on = nav.restart,
	})
	local cam: any
	cam = Kit.button(body, x, place(), w, h, { text = "Camera", sub = CameraRig.mode(), icon = "camera", size = size1, align = Kit.L, on = function()
		cam.note(CameraRig.cycle())
	end })
	if State.device == "touch" then
		-- No room for a reset button among the thumbs, so it lives here.
		Kit.button(body, x, place(), w, h, { text = "Reset to the road", icon = "turn", size = size1, align = Kit.L, on = function()
			nav.resume()
			State.fire("Reset")
		end })
	end
	Kit.button(body, x, place(), w, h, { text = "Settings", icon = "gear", size = size1, align = Kit.L, on = function()
		nav.open("Settings", { back = function()
			nav.open("Pause")
		end })
	end })
	Kit.sure(body, x, place(), w, h, { kind = "danger", text = "Return to lobby", ask = "Leave this run?", icon = "home", size = size1, align = Kit.L, on = nav.leave })
	return { focus = resume.hit, back = nav.resume }
end

return Pause
