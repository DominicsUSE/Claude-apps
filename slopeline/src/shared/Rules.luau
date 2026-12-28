--!strict
-- Levels, payouts and number formatting. Pure functions, shared by both sides.

local Config = require(script.Parent.Config)
local W = Config.Rewards

local Rules = {}

-- Total xp needed to REACH a level.
function Rules.xpFor(level: number): number
	return 60 * (level - 1) * (level + 2)
end

function Rules.level(xp: number): number
	local level = 1
	while level < 99 and xp >= Rules.xpFor(level + 1) do
		level += 1
	end
	return level
end

export type Result = {
	finished: boolean,
	place: number,
	riders: number,
	timeMs: number,
	previousBest: number?,
	pickups: number,
	trickScore: number,
	mode: string,
}

export type Payout = { bolts: number, xp: number, lines: { { text: string, bolts: number } }, best: boolean, firstClear: boolean }

function Rules.payout(r: Result): Payout
	local out: Payout = { bolts = 0, xp = 0, lines = {}, best = false, firstClear = false }
	local function add(text: string, bolts: number, xp: number)
		if bolts > 0 then
			table.insert(out.lines, { text = text, bolts = bolts })
		end
		out.bolts += bolts
		out.xp += xp
	end
	add("Bolts collected", r.pickups * W.BoltsPerPickup, 0)
	if r.mode == "Free" or not r.finished then
		return out
	end
	add("Finished", W.FinishBolts, W.FinishXp)
	add("Tricks", math.min(r.trickScore // W.TrickScorePerBolt, W.TrickBoltsCap), math.min(r.trickScore // 40, 60))
	if r.riders >= 2 and W.PlaceBolts[r.place] then
		add("Podium", W.PlaceBolts[r.place], 20)
	end
	if r.previousBest == nil then
		out.firstClear, out.best = true, true
		add("First time down", W.FirstClearBolts, W.FirstClearXp)
	elseif r.timeMs < r.previousBest then
		out.best = true
		add("New best time", W.PersonalBestBolts, W.PersonalBestXp)
	end
	return out
end

function Rules.time(ms: number?): string
	if not ms then
		return "--:--.--"
	end
	local cs = math.floor(math.max(ms, 0) / 10)
	return string.format("%d:%02d.%02d", cs // 6000, cs // 100 % 60, cs % 100)
end

function Rules.delta(ms: number): string
	local cs = math.floor(math.abs(ms) / 10 + 0.5)
	return string.format("%s%d.%02d", if ms < 0 then "−" else "+", cs // 100, cs % 100)
end

function Rules.commas(n: number): string
	local text = tostring(math.floor(n))
	local out = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

function Rules.ordinal(n: number): string
	local tens = n % 100
	if tens >= 11 and tens <= 13 then
		return n .. "th"
	end
	return n .. (({ "st", "nd", "rd" })[n % 10] or "th")
end

return Rules
