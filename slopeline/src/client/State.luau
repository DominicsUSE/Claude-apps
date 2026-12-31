--!strict
-- What the client knows: the player's profile, settings, input device and
-- where we are in the game. Plus one tiny event bus.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Net"))

local State = {}

State.profile = nil :: any
State.device = "keyboard" -- "keyboard" | "gamepad" | "touch"
State.scene = "loading" -- "menu" | "walk" | "ride" | "results" | "watch"
State.run = nil :: any -- the server's Start payload for the current run

local listeners: { [string]: { (...any) -> () } } = {}

function State.on(name: string, fn: (...any) -> ()): () -> ()
	local list = listeners[name] or {}
	listeners[name] = list
	table.insert(list, fn)
	return function()
		local k = table.find(list, fn)
		if k then
			table.remove(list, k)
		end
	end
end

function State.fire(name: string, ...: any)
	for _, fn in table.clone(listeners[name] or {}) do
		task.spawn(fn, ...)
	end
end

-- Whether the clock of a run is going. Work that can wait takes less of each frame then.
function State.racing(): boolean
	return State.scene == "ride" and State.run ~= nil and workspace:GetServerTimeNow() > State.run.startAt - 1
end

function State.setting(name: string): any
	return if State.profile then State.profile.settings[name] else nil
end

local pending: { [string]: any } = {}
local sending = false

-- Applies at once here; the server hears about it in batches.
function State.set(name: string, value: any)
	if not State.profile then
		return
	end
	State.profile.settings[name] = value
	pending[name] = value
	State.fire("Setting", name, value)
	if not sending then
		sending = true
		task.delay(0.8, function()
			sending = false
			local batch = pending
			pending = {}
			State.ask("Settings", batch)
		end)
	end
end

function State.ask(action: string, arg: any?): (boolean, any)
	local ok, good, result = pcall(function()
		return Net.Request:InvokeServer(action, arg)
	end)
	if not ok then
		return false, "Could not reach the server. Try again."
	end
	return good, result
end

function State.go(scene: string)
	if State.scene ~= scene then
		local from = State.scene
		State.scene = scene
		State.fire("Scene", scene, from)
	end
end

return State
