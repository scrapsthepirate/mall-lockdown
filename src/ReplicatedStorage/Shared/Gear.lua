-- ============================================================
-- MALL LOCKDOWN · Gear ladder (second progression axis)
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  Gear
--
-- DATA ONLY. Hammers answer "how fast do I break things"; GEAR answers
-- "how deep can I get, how fast do I move, how much is it worth".
--
-- WHY THIS EXISTS: playtest showed a hard depth ceiling. Modelling the
-- alarm budget for one room found that PASSIVE alarm (0.4/sec, just
-- existing) was ~57% of the entire run budget, so walking deeper was
-- punished as hard as smashing. Hammer tiers only reduced swing COUNT,
-- which barely touched that. The Muffler line attacks the dominant term
-- directly, which is what actually moves the depth ceiling.
--
-- LEVEL INDEXING: level 1 is the free baseline everyone owns, so Cost=0
-- and the Value is the neutral/no-op value. Buying is strictly
-- sequential (level N+1 only), exactly like ToolTiers.
-- ============================================================

local Gear = {}

Gear.MaxLevel = 6 -- baseline + 5 purchasable steps

-- Order here IS the display order in the ARMORY panel.
-- Crew is SHELVED for now: the NPC pathfinding isn't shippable yet and a
-- visibly janky feature reads worse than a missing one. Removing it from
-- Order hides the whole line from the Armory — the definition below stays
-- intact, CrewService still works, and anyone who already bought levels
-- keeps them. Re-add "Crew" here to turn it back on with zero migration.
Gear.Order = { "Muffler", "Boots", "Duffel", "Magnet", "Charges" }

Gear.Lines = {
	-- THE depth unlock. Multiplies every alarm source, including passive.
	Muffler = {
		Id = "Muffler",
		Name = "SOUND MUFFLER",
		Blurb = "Dampens the noise you make. Go deeper before lockdown.",
		Accent = Color3.fromRGB(120, 190, 255),
		Unit = "ALARM",
		-- Displayed as a reduction: 1.0 -> "-0%", 0.60 -> "-40%"
		Format = function(value) return ("−%d%% ALARM"):format(math.floor((1 - value) * 100 + 0.5)) end,
		Levels = {
			{ Cost = 0,     Value = 1.00 },
			{ Cost = 1800,   Value = 0.92 },
			{ Cost = 4400,  Value = 0.84 },
			{ Cost = 9600,  Value = 0.76 },
			{ Cost = 19000,  Value = 0.68 },
			{ Cost = 36000, Value = 0.60 },
		},
	},

	-- Speed is a depth stat too: less time in the mall = less passive
	-- alarm, AND a realistic sprint home once lockdown starts.
	-- BUFFED: the old ladder ran 16->26, which topped out only 62% above
	-- Roblox's default and barely changed the sprint home. Now baseline is
	-- itself a perk (18 > default 16) and max is 34 — a 112% gain that you
	-- can actually feel when lockdown hits. Kept under ~36 because past
	-- that the default character controller gets slidey on corners.
	Boots = {
		Id = "Boots",
		Name = "GRIP BOOTS",
		Blurb = "Move faster. Less time inside, quicker run home.",
		Accent = Color3.fromRGB(126, 228, 140),
		Unit = "SPEED",
		Format = function(value) return ("%d WALKSPEED"):format(value) end,
		Levels = {
			{ Cost = 0,     Value = 18 },
			{ Cost = 1200,   Value = 21 },
			{ Cost = 3000,  Value = 24 },
			{ Cost = 6400,  Value = 27 },
			{ Cost = 13000,  Value = 30 },
			{ Cost = 24000, Value = 34 },
		},
	},

	-- Pure economy. Makes a deep run pay off harder without touching risk.
	Duffel = {
		Id = "Duffel",
		Name = "LINED DUFFEL",
		Blurb = "Everything you bag is worth more on extraction.",
		Accent = Color3.fromRGB(240, 200, 105),
		Unit = "VALUE",
		Format = function(value) return ("+%d%% LOOT VALUE"):format(math.floor((value - 1) * 100 + 0.5)) end,
		Levels = {
			{ Cost = 0,     Value = 1.00 },
			{ Cost = 1600,   Value = 1.08 },
			{ Cost = 4000,  Value = 1.16 },
			{ Cost = 9000,  Value = 1.26 },
			{ Cost = 18000,  Value = 1.38 },
			{ Cost = 34000, Value = 1.55 },
		},
	},

	-- CREW: hired NPC smashers. Deliberately a Gear line so it reuses the
	-- same server-authoritative purchase/persistence/UI path as everything
	-- else rather than inventing a parallel shop.
	--
	-- Value = how many crew follow you. Level 1 = 0 (solo, the default),
	-- so nothing changes for a player who never buys in.
	Crew = {
		Id = "Crew",
		Name = "CREW MEMBERS",
		Blurb = "Hired smashers tag along and wreck props for you.",
		Accent = Color3.fromRGB(255, 190, 90),
		Unit = "CREW",
		Format = function(value)
			if value <= 0 then return "SOLO JOB" end
			return ("%d CREW"):format(value)
		end,
		Levels = {
			{ Cost = 0,     Value = 0 },
			{ Cost = 7000,  Value = 1 },
			{ Cost = 18000,  Value = 2 },
			{ Cost = 40000, Value = 3 },
			{ Cost = 76000, Value = 4 },
			{ Cost = 130000, Value = 5 },
		},
	},

	-- C4. Bought as a per-run CHARGE COUNT rather than a permanent stat,
	-- so it stays a resource you spend rather than a passive buff. Level 1
	-- is 0 charges, meaning a player who never buys in sees no change.
	--
	-- Deliberately loud (see Config.C4_ALARM): it clears a room instantly,
	-- so the cost is that lockdown arrives much sooner. Speed for noise.
	Charges = {
		Id = "Charges",
		Name = "BREACHING CHARGES",
		Blurb = "Plant C4 on anything. Huge blast, huge noise.",
		Accent = Color3.fromRGB(255, 92, 82),
		Unit = "C4",
		Format = function(value)
			if value <= 0 then return "NONE PACKED" end
			return ("%d PER RUN"):format(value)
		end,
		Levels = {
			{ Cost = 0,     Value = 0 },
			{ Cost = 2400,  Value = 1 },
			{ Cost = 6000,  Value = 2 },
			{ Cost = 14000,  Value = 3 },
			{ Cost = 28000, Value = 4 },
			{ Cost = 52000, Value = 5 },
		},
	},

	-- Quality of life: fewer orbs missed while sprinting out.
	Magnet = {
		Id = "Magnet",
		Name = "POCKET MAGNET",
		Blurb = "Pulls loot in from further out. Grab and keep moving.",
		Accent = Color3.fromRGB(210, 150, 255),
		Unit = "RANGE",
		Format = function(value) return ("%d STUD PULL"):format(value) end,
		Levels = {
			{ Cost = 0,     Value = 35 },
			{ Cost = 1000,   Value = 45 },
			{ Cost = 2800,  Value = 56 },
			{ Cost = 6000,  Value = 68 },
			{ Cost = 12000,  Value = 82 },
			{ Cost = 22000, Value = 100 },
		},
	},
}

function Gear.Get(lineId)
	return Gear.Lines[lineId]
end

-- Clamped so a corrupt/forward-version save can never index out of range.
function Gear.LevelData(lineId, level)
	local line = Gear.Lines[lineId]
	if not line then return nil end
	local index = math.clamp(math.floor(level or 1), 1, #line.Levels)
	return line.Levels[index]
end

-- The one function every gameplay system calls. Unknown line or bad
-- level always resolves to the neutral baseline rather than erroring.
function Gear.Value(lineId, level)
	local data = Gear.LevelData(lineId, level)
	if not data then
		local line = Gear.Lines[lineId]
		return line and line.Levels[1].Value or 1
	end
	return data.Value
end

function Gear.CostOf(lineId, level)
	local data = Gear.LevelData(lineId, level)
	return data and data.Cost or 0
end

function Gear.MaxFor(lineId)
	local line = Gear.Lines[lineId]
	return line and #line.Levels or 1
end

return Gear
