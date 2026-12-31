-- A whole game in one process: the real server scripts plus any number of
-- real clients, joined by the mock remotes. Bots steer through Input.read.
local Mock = require("./mock")
local G = { Mock = Mock }
Mock.virtualServerClock = true

G.shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
G.serverScript = Mock.mount(Mock.service("ServerScriptService"), Mock.ROOT .. "/src/server", "Server")
G.server = Mock.environment("server")
-- The high country takes half a minute to lay and has a test of its own, tests/highland. HIGH=1 lays it here too.
if not require("@lune/process").env.HIGH then G.server.cache[G.serverScript.Highlands] = { build = function() end } end
G.server.run(G.serverScript)

function G.join(name, id)
	local player = Mock.addPlayer(name, id)
	local script = Mock.mount(player.PlayerScripts, Mock.ROOT .. "/src/client", "Client")
	local C = Mock.environment("client", player)
	local real = C.require(G.shared.Net)
	local function listen(remote)
		Mock.currentPlayer = player
		return { OnClientEvent = remote.OnClientEvent }
	end
	C.cache[G.shared.Net] = {
		Event = listen(real.Event),
		Standings = listen(real.Standings),
		Pose = { FireServer = function(_, ...) Mock.currentPlayer = player real.Pose:FireServer(...) end },
		Request = { InvokeServer = function(_, ...) Mock.currentPlayer = player return real.Request:InvokeServer(...) end },
	}
	local c = { player = player, script = script, C = C, name = name }
	function c.mod(path)
		local at = script
		for part in path:gmatch("[^/]+") do at = at:FindFirstChild(part) assert(at, "no module " .. path) end
		return C.require(at)
	end
	function c.ask(action, arg) return G.call(function() return C.cache[G.shared.Net].Request:InvokeServer(action, arg) end) end
	function c.nav(name, ...) return G.call(c.mod("UI/Router").nav[name], ...) end
	C.run(script)
	table.insert(G.clients, c)
	return c
end
G.clients = {}

-- Replaces the player's hands. `opts.lat` keeps riders apart.
function G.autopilot(c, opts)
	local Input, Ride = c.mod("Input"), c.mod("Ride")
	local Track = c.C.require(G.shared.Track)
	opts = opts or {}
	Input.read = function(out)
		out.steer, out.push, out.brake, out.tuck, out.jump, out.trick, out.grab = 0, false, false, false, false, nil, false
		local st = Ride.st
		if not Input.enabled or not st or opts.idle then return end
		out.push = true
		local v = st.vel.Magnitude
		local want = opts.lat or 0
		for _, o in st.course.obstacles do
			if o.path == st.path and o.s > st.s and o.s < st.s + v * 1.5 then
				local ol = Track.obstacleLat(o, (st.clock or 0) + (o.s - st.s) / math.max(v, 20))
				if math.abs(want - ol) < o.hl + 4 then
					local half = st.path.half[st.i] - 5
					want = math.clamp(if ol > 0 then ol - o.hl - 5 else ol + o.hl + 5, -half, half)
				end
			end
		end
		local to = Track.point(st.path, math.min(st.s + math.clamp(v * 0.55, 18, 70), st.course.length - 20), want).Position - st.pos
		local moving = if v < 5 then st.yaw else math.atan2(st.vel.X, -st.vel.Z)
		local err = (math.atan2(to.X, -to.Z) - moving + math.pi) % (2 * math.pi) - math.pi
		out.steer = math.clamp(err * 4, -1, 1)
		out.tuck = math.abs(err) < 0.12
		out.brake = v > 80 and math.abs(err) > 0.25
		if opts.tricks and st.mode == "air" and st.airTime > 0.1 and not st.trick and st.height > 3.5 and st.vel.Y > -8 then out.trick = "Kickflip" end
	end
end

-- Runs something that may yield, stepping the clock until it returns.
function G.call(fn, ...)
	local out
	Mock.spawn(function(...) out = table.pack(fn(...)) end, ...)
	local t = 0
	while not out and t < 20 and #Mock.errors == 0 do Mock.step(1 / 30) t += 1 / 30 end
	assert(out, `call did not return: {Mock.errors[1] or "still waiting"}`)
	return table.unpack(out, 1, out.n)
end

function G.waitFor(what, test, limit)
	local t = 0
	while not test() do
		Mock.step(1 / 30)
		t += 1 / 30
		if t > limit then return false end
	end
	return true, t
end

-- Clicks a button by the text on it, the way a player would find it. Ones with only a picture
-- go by their name.
function G.button(c, text)
	for _, d in c.player.PlayerGui:GetDescendants() do
		if d:IsA("TextButton") then
			if d.Text == text then return d end
			for _, l in d:GetDescendants() do if l:IsA("TextLabel") and l.Text == text then return d end end
		end
	end
	for _, d in c.player.PlayerGui:GetDescendants() do if d:IsA("TextButton") and d.Name == text then return d end end
	return nil
end
function G.click(c, text)
	local b = G.button(c, text)
	assert(b, "no button says " .. text)
	Mock.signalOf(b, "Activated"):Fire()
	Mock.run(0.5, 1 / 30)
end
function G.says(c, text)
	for _, d in c.player.PlayerGui:GetDescendants() do
		if d:IsA("TextLabel") and d.Text:find(text, 1, true) then return true end
	end
	return false
end
return G
