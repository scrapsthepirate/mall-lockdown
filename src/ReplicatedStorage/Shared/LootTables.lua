-- ============================================================
-- MALL HEIST · Step 2: Loot + Cash Loop
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  LootTables
--
-- DATA-DRIVEN DROPS. Every breakable prop has a LootId attribute;
-- this module maps LootId -> what falls out. Adding a new prop to
-- the mall = add an entry here. NO code changes, ever.
--
-- Table shape:
--   Rolls = {min, max}      how many items drop
--   Items = list of {
--     Name   = display name (shown in pickup popup)
--     Value  = {min, max}    cash rolled per drop (server-side)
--     Weight = relative odds
--     Color  = pickup looks (neon ball + label)
--   }
-- ============================================================

local LootTables = {}
local rng = Random.new()

local FALLBACK_TABLE = "drywall_junk" -- used if a prop forgets its LootId

-- ============================================================
-- RARITY
--
-- ONE definition, derived from VALUE. Rarity is deliberately NOT authored
-- per item: a hand-tagged list would silently drift out of sync the
-- moment a value is retuned, and you'd get a "LEGENDARY" worth $8.
--
-- Everything downstream reads this — prop labels, orb colour, the pickup
-- popup, the jackpot sting, the collection index later. Change a Value
-- range and the whole presentation follows automatically.
--
-- Thresholds are tuned to the actual loot curve: junk sits at $1-20,
-- store goods $20-80, jewellery $80-150, and the vault chase items
-- ($200-450 Gold Bar / Emerald) stand alone at the top.
-- ============================================================
-- Thresholds move WITH the loot values. They were doubled alongside the
-- 2x economy pass — leaving them put would have promoted every item one
-- tier and made "Legendary" meaningless overnight.
LootTables.Rarities = {
	{ Id = "Common",    Min = 0,   Color = Color3.fromRGB(176, 180, 192), Weight = 0 },
	{ Id = "Uncommon",  Min = 40,  Color = Color3.fromRGB(120, 205, 130), Weight = 1 },
	{ Id = "Rare",      Min = 110, Color = Color3.fromRGB(95,  175, 255), Weight = 2 },
	{ Id = "Epic",      Min = 200, Color = Color3.fromRGB(190, 130, 255), Weight = 3 },
	{ Id = "Legendary", Min = 400, Color = Color3.fromRGB(255, 190, 70),  Weight = 4 },
}

-- Resolve a cash value to its rarity entry. Walks backwards so the
-- HIGHEST matching threshold wins.
function LootTables.RarityOf(value)
	value = tonumber(value) or 0
	for index = #LootTables.Rarities, 1, -1 do
		local tier = LootTables.Rarities[index]
		if value >= tier.Min then return tier end
	end
	return LootTables.Rarities[1]
end

-- Rarity of an ITEM DEFINITION, judged on its average roll rather than a
-- lucky high roll. Otherwise a Smartphone reading $40 one break and $20
-- the next would change rarity between identical props.
function LootTables.RarityOfItem(item)
	local lo, hi = item.Value[1], item.Value[2]
	return LootTables.RarityOf((lo + hi) * 0.5)
end

-- What a PROP is worth, for the in-world label: the expected total of one
-- break (average rolls x weighted average item value), plus the best
-- rarity the prop can actually produce.
--
-- Expected value, not maximum: labelling a shelf "$450" because Emerald
-- exists at 0.4 weight would be a lie that trains players to distrust
-- every label.
function LootTables.PropSummary(lootId)
	local table_ = LootTables.Tables[lootId] or LootTables.Tables[FALLBACK_TABLE]
	if not table_ then return nil end

	local totalWeight, weightedValue = 0, 0
	local best = LootTables.Rarities[1]
	for _, item in ipairs(table_.Items) do
		totalWeight += item.Weight
		weightedValue += ((item.Value[1] + item.Value[2]) * 0.5) * item.Weight
		local tier = LootTables.RarityOfItem(item)
		if tier.Weight > best.Weight then best = tier end
	end
	if totalWeight <= 0 then return nil end

	local averageRolls = (table_.Rolls[1] + table_.Rolls[2]) * 0.5
	return {
		Expected = math.floor((weightedValue / totalWeight) * averageRolls + 0.5),
		Rarity = best,
	}
end

LootTables.Tables = {
	-- Weak, everywhere loot. Walls are the tutorial, not the payday.
	drywall_scrap = {
		Rolls = { 2, 3 },
		Items = {
			{ Name = "Drywall Scrap", Value = { 6, 16 },   Weight = 3,   Color = Color3.fromRGB(150, 140, 130) },
			{ Name = "Steel Rebar",   Value = { 12, 24 },  Weight = 2,   Color = Color3.fromRGB(120, 120, 128) },
			{ Name = "Copper Wiring", Value = { 20, 40 }, Weight = 1.5, Color = Color3.fromRGB(184, 115, 51) },
		},
	},

	-- Mid-tier store loot. Feels worth cracking.
	display_case = {
		Rolls = { 3, 5 },
		Items = {
			{ Name = "Smartphone", Value = { 40, 80 }, Weight = 2,   Color = Color3.fromRGB(90, 170, 220) },
			{ Name = "Earbuds",    Value = { 44, 64 }, Weight = 2,   Color = Color3.fromRGB(240, 240, 245) },
			{ Name = "Smartwatch", Value = { 70, 110 }, Weight = 1.2, Color = Color3.fromRGB(160, 120, 220) },
		},
	},

	-- The jackpot prop. Rare weight spike makes Gold Card a moment.
	atm = {
		Rolls = { 5, 7 },
		Items = {
			{ Name = "Cash Stack",  Value = { 50, 120 },   Weight = 3,   Color = Color3.fromRGB(85, 170, 85) },
			{ Name = "Receipt Roll",Value = { 4, 10 },     Weight = 1.5, Color = Color3.fromRGB(220, 220, 220) },
			{ Name = "Gold Card",   Value = { 200, 360 }, Weight = 0.6, Color = Color3.fromRGB(212, 175, 55) },
		},
	},

	-- Safety net for unmapped LootIds (never leave a break empty).
	drywall_junk = {
		Rolls = { 1, 2 },
		Items = {
			{ Name = "Junk", Value = { 4, 16 }, Weight = 1, Color = Color3.fromRGB(130, 130, 130) },
		},
	},

	-- Wing crates and benches. This table WAS MISSING: PropModels asks
	-- for "large_crate" on the Wing profile of both MallBench and
	-- CrateStack, so every crate and bench in the endless wing silently
	-- fell through to drywall_junk and paid $4. Since the wing is where
	-- players spend most of their time, that was the single biggest
	-- source of "props with no label".
	-- ── CRATE LADDER ──
	-- Four escalating crate grades. Author's tuning: the payoff is in the
	-- ROLL COUNT as much as the per-item value — an ultra_crate spraying
	-- 13-15 pickups reads as a jackpot in a way three big orbs never do.
	-- (Values doubled to match the 2x economy pass; roll counts are item
	-- COUNTS, not currency, so those are untouched.)
	crate = {
		Rolls = { 2, 3 },
		Items = {
			{ Name = "Wood Fragments", Value = { 2, 8 },   Weight = 3, Color = Color3.fromRGB(77, 52, 17) },
			{ Name = "Rusty Nails",    Value = { 10, 14 }, Weight = 2, Color = Color3.fromRGB(88, 88, 94) },
			{ Name = "Sliver Scraps",  Value = { 14, 26 }, Weight = 1, Color = Color3.fromRGB(175, 184, 168) },
		},
	},

	-- Wing crates and benches. PropModels asks for this on the Wing
	-- profile of both MallBench and CrateStack.
	large_crate = {
		Rolls = { 5, 8 },
		Items = {
			{ Name = "Wood Fragments", Value = { 2, 8 },   Weight = 3, Color = Color3.fromRGB(77, 52, 17) },
			{ Name = "Rusty Nails",    Value = { 10, 14 }, Weight = 2, Color = Color3.fromRGB(88, 88, 94) },
			{ Name = "Sliver Scraps",  Value = { 14, 26 }, Weight = 1, Color = Color3.fromRGB(175, 184, 168) },
		},
	},

	mega_crate = {
		Rolls = { 8, 9 },
		Items = {
			{ Name = "Silver Fragments", Value = { 8, 18 },  Weight = 3,   Color = Color3.fromRGB(65, 65, 65) },
			{ Name = "Nails",            Value = { 16, 22 }, Weight = 2,   Color = Color3.fromRGB(164, 164, 175) },
			{ Name = "Quartz",           Value = { 40, 56 }, Weight = 0.5, Color = Color3.fromRGB(255, 233, 233) },
		},
	},

	ultra_crate = {
		Rolls = { 13, 15 },
		Items = {
			{ Name = "Diamond Fragments", Value = { 44, 70 }, Weight = 1,   Color = Color3.fromRGB(63, 165, 202) },
			{ Name = "Iron Nails",        Value = { 30, 46 }, Weight = 2,   Color = Color3.fromRGB(173, 173, 173) },
			{ Name = "Quartz",            Value = { 40, 56 }, Weight = 0.5, Color = Color3.fromRGB(255, 233, 233) },
		},
	},

	-- ---------------------------------------------------------
	-- STEP 4: store-themed tables for the first real mall section.
	-- Value ladder (quiet & cheap -> loud & rich), deep end pays most.
	-- ---------------------------------------------------------
	food_court = { -- joke loot, near-zero stakes, pure smash joy
		Rolls = { 5, 7 },
		Items = {
			{ Name = "Fry Carton",      Value = { 16, 30 }, Weight = 3,   Color = Color3.fromRGB(230, 200, 90) },
			{ Name = "Soda Cup",        Value = { 8, 12 }, Weight = 3,   Color = Color3.fromRGB(220, 80, 80) },
			{ Name = "Mystery Pretzel", Value = { 18, 36 }, Weight = 1.5, Color = Color3.fromRGB(180, 140, 90) },
		},
	},
	clothing_store = { -- mid loot, medium noise
		Rolls = { 2, 3 },
		Items = {
			{ Name = "Sunglasses",        Value = { 36, 70 }, Weight = 2,   Color = Color3.fromRGB(40, 40, 45) },
			{ Name = "Designer Sneakers", Value = { 50, 90 }, Weight = 2,   Color = Color3.fromRGB(230, 90, 90) },
			{ Name = "Designer Jacket",   Value = { 60, 110 }, Weight = 1.2, Color = Color3.fromRGB(90, 60, 140) },
		},
	},
	electronics_store = { -- good loot, loud
		Rolls = { 4, 6 },
		Items = {
			{ Name = "Smartphone",   Value = { 40, 80 }, Weight = 2,   Color = Color3.fromRGB(90, 170, 220) },
			{ Name = "Earbuds",      Value = { 44, 64 }, Weight = 1.5, Color = Color3.fromRGB(240, 240, 245) },
			{ Name = "Smart TV",     Value = { 70, 140 }, Weight = 2,   Color = Color3.fromRGB(60, 80, 100) },
			{ Name = "Game Console", Value = { 90, 160 }, Weight = 1.6, Color = Color3.fromRGB(120, 90, 200) },
		},
	},
	jewelry_store = { -- jackpot store, LOUDEST, goes deepest in the mall
		Rolls = { 3, 5 },
		Items = {
			{ Name = "Pearl Necklace", Value = { 80, 140 },   Weight = 1.5, Color = Color3.fromRGB(240, 235, 220) },
			{ Name = "Gold Watch",     Value = { 100, 180 },   Weight = 2,   Color = Color3.fromRGB(212, 175, 55) },
			{ Name = "Gold Chain",     Value = { 160, 280 },  Weight = 1.2, Color = Color3.fromRGB(225, 190, 80) },
			{ Name = "Diamond Ring",   Value = { 300, 520 }, Weight = 0.5, Color = Color3.fromRGB(200, 230, 255) },
		},
	},
	storefront_glass = { -- the windows themselves: break-in payoff
		Rolls = { 1, 2 },
		Items = {
			{ Name = "Tempered Glass", Value = { 8, 18 },   Weight = 2, Color = Color3.fromRGB(170, 200, 220) },
			{ Name = "Window Display", Value = { 30, 50 }, Weight = 1, Color = Color3.fromRGB(200, 200, 230) },
		},
	},

	-- STEP 5: the gated wing. Must visibly out-pay wing 1, or the gate
	-- is decoration. Emerald is the chase item.
	luxury_vault = {
		Rolls = { 3, 5 },
		Items = {
			{ Name = "Bearer Bonds", Value = { 240, 400 }, Weight = 2,   Color = Color3.fromRGB(140, 120, 90) },
			{ Name = "Gold Bar",     Value = { 400, 640 }, Weight = 1.2, Color = Color3.fromRGB(212, 175, 55) },
			{ Name = "Emerald",      Value = { 1200, 1900 }, Weight = 0.4, Color = Color3.fromRGB(60, 200, 140) },
		},
	},
}

-- Server-authoritative roll: returns a list of { Name, Value, Color }.
-- (Clients never call this — cash amounts must never be client-decided.)
function LootTables.Roll(lootId)
	local table_ = LootTables.Tables[lootId]
	if not table_ then
		warn(("[MallHeist] No loot table for LootId '%s' — falling back to '%s'"):format(
			tostring(lootId), FALLBACK_TABLE))
		table_ = LootTables.Tables[FALLBACK_TABLE]
	end

	local totalWeight = 0
	for _, item in ipairs(table_.Items) do
		totalWeight += item.Weight
	end

	local drops = {}
	local count = rng:NextInteger(table_.Rolls[1], table_.Rolls[2])
	for _ = 1, count do
		local pick = rng:NextNumber() * totalWeight
		for _, item in ipairs(table_.Items) do
			pick -= item.Weight
			if pick <= 0 then
				-- Rarity comes from the ITEM's average, not this roll, so
				-- a Diamond Ring is Legendary even on a low roll and a
				-- Soda Cup never sneaks into Rare on a high one.
				local tier = LootTables.RarityOfItem(item)
				table.insert(drops, {
					Name = item.Name,
					Value = rng:NextInteger(item.Value[1], item.Value[2]),
					Color = item.Color,
					Rarity = tier.Id,
					RarityColor = tier.Color,
				})
				break
			end
		end
	end
	return drops
end

return LootTables
