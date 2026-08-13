-- ============================================================
-- MALL LOCKDOWN · Daily login rewards
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  DailyRewards
--
-- DATA ONLY. A 7-day streak that resets if you miss a day.
--
-- WHY THIS EXISTS: it's the single biggest retention lever a Roblox game
-- has, and retention is what makes monetization worth anything. A player
-- who logs in seven days running is a player who might buy something.
--
-- DESIGN NOTES:
-- * Cash rewards SCALE with lifetime earnings, same reasoning as the
--   adaptive deals: a flat $500 is a fortune on day one and an insult at
--   $200k. Percentages are clamped so neither end is silly.
-- * Day 7 gives a cash BOOST rather than a big lump, because a boost
--   only pays out if you actually play — it buys a session, not a login.
-- * Nothing here grants hammer tiers or gear levels. Same rule as
--   monetization: the ladder is the game.
-- ============================================================

local DailyRewards = {}

DailyRewards.STREAK_LENGTH = 7

-- Cash is expressed as a PERCENT of lifetime earnings with a floor and
-- ceiling, so the reward stays meaningful at every stage of the economy.
DailyRewards.Days = {
	{ Day = 1, Label = "DAY 1", CashPercent = 0.04, CashMin = 800,  CashMax = 12000 },
	{ Day = 2, Label = "DAY 2", CashPercent = 0.05, CashMin = 1200,  CashMax = 16000 },
	{ Day = 3, Label = "DAY 3", CashPercent = 0.06, CashMin = 1800,  CashMax = 22000,
		Charges = 1 },
	{ Day = 4, Label = "DAY 4", CashPercent = 0.07, CashMin = 2600, CashMax = 30000 },
	{ Day = 5, Label = "DAY 5", CashPercent = 0.09, CashMin = 3600, CashMax = 40000,
		Charges = 2 },
	{ Day = 6, Label = "DAY 6", CashPercent = 0.11, CashMin = 4800, CashMax = 52000 },
	{ Day = 7, Label = "DAY 7", CashPercent = 0.15, CashMin = 8000, CashMax = 80000,
		Charges = 3,
		-- The payoff day. A boost rewards PLAYING, not just logging in.
		BoostMultiplier = 1.5,
		BoostSeconds = 20 * 60,
	},
}

function DailyRewards.ForDay(day)
	day = math.clamp(math.floor(tonumber(day) or 1), 1, DailyRewards.STREAK_LENGTH)
	return DailyRewards.Days[day]
end

-- Resolve a day's entry into concrete amounts for this specific player.
function DailyRewards.Contents(day, lifetimeCash)
	local entry = DailyRewards.ForDay(day)
	lifetimeCash = math.max(0, tonumber(lifetimeCash) or 0)
	local cash = math.clamp(
		math.floor(lifetimeCash * (entry.CashPercent or 0)),
		entry.CashMin or 0,
		entry.CashMax or math.huge)
	return {
		Day = entry.Day,
		Label = entry.Label,
		Cash = cash,
		Charges = entry.Charges or 0,
		BoostMultiplier = entry.BoostMultiplier or 0,
		BoostSeconds = entry.BoostSeconds or 0,
	}
end

-- Preview the whole week so the UI can show what's coming. Seeing day 7
-- is most of why a streak works at all.
function DailyRewards.Week(lifetimeCash)
	local week = {}
	for day = 1, DailyRewards.STREAK_LENGTH do
		table.insert(week, DailyRewards.Contents(day, lifetimeCash))
	end
	return week
end

return DailyRewards
