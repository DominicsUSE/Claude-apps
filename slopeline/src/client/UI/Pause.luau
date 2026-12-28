--!strict
-- The run keeps going behind this. It says so.

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)

local Pause = {}
Pause.shade = 0.55

function Pause.build(body: Frame, _: any, nav: any): any
	local size = Stage.size
	local compact = Stage.compact
	local w = if compact then 360 else 420
	local h = if compact then 60 else 72
	local gap = if compact then 12 else 16
	local x = (size.X - w) / 2
	local y = (size.Y - (h + gap) * 4 - 90) / 2
	Kit.text(body, "Paused", x, y, w, if compact then 46 else 60, { align = Kit.C })
	Kit.text(body, "The clock is still running.", x, y + (if compact then 54 else 72), w, if compact then 17 else 20, { font = Kit.Body, color = Kit.Grit, align = Kit.C })
	y += if compact then 88 else 116
	local first = Kit.button(body, x, y, w, h, { kind = "primary", text = "Keep riding", on = nav.resume })
	Kit.button(body, x, y + h + gap, w, h, {
		text = "Reset to the road",
		on = function()
			nav.resume()
			State.fire("Reset")
		end,
	})
	Kit.button(body, x, y + (h + gap) * 2, w, h, {
		text = "Settings",
		on = function()
			nav.open("Settings", {
				back = function()
					nav.open("Pause")
				end,
			})
		end,
	})
	Kit.button(body, x, y + (h + gap) * 3, w, h, { kind = "danger", text = "Quit this run", on = nav.leave })
	return { focus = first.hit, back = nav.resume }
end

return Pause
