-- ============================================================
-- MALL LOCKDOWN · Monetization catalog
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  Monetization
--
-- DATA ONLY. Every product/pass and what it does. MonetizationService
-- owns behaviour; the client only ever reads this for display.
--
-- ── DESIGN RULES ──
-- 1. DIRECT ROBUX ONLY. No premium currency, no "gems", no conversion
--    layer. Players see a real price and get a real thing.
-- 2. NOTHING SKIPS THE GAME. No pass grants a hammer tier or gear level.
--    Selling progression outright kills the loop that makes people play,
--    and the ladder ($300k+ of upgrades) is the retention.
-- 3. PASSES ARE MULTIPLIERS AND COMFORT. Products are consumables that
--    save a run in progress. Both make a good player better; neither
--    makes a bad player good.
-- 4. NO PASS TOUCHES THE ALARM RATE. That's the core tension of the
--    game. Selling "less alarm" would sell away the actual gameplay.
--
-- ── SETUP (you must do this in Studio, IDs can't be invented) ──
-- Create each pass/product on the Creator Dashboard, then paste its
-- numeric ID below. Anything left at 0 is treated as NOT CONFIGURED and
-- is hidden from the shop instead of erroring.
-- ============================================================

local Monetization = {}

-- ── GAME PASSES (one-time, permanent) ──
Monetization.Passes = {
	{
		Key = "VIP",
		Id = 1938510315, -- <<< paste your Game Pass ID
		Name = "INSIDE MAN",
		Blurb = "+25% cash on every extraction, forever.",
		Detail = "Someone on the inside takes a smaller cut.",
		Accent = Color3.fromRGB(240, 200, 105),
		-- Applied at payout. Deliberately NOT applied to the stay bonus
		-- or contract bonus, so it can't silently multiply future reward
		-- sources that get added to that line later.
		CashMultiplier = 1.25,
	},
	{
		Key = "UltraC4",
		Id = 1935700987, -- <<< paste your Game Pass ID
		Name = "DEMO EXPERT",
		Blurb = "Your first charge each run is a MONSTER. Double blast.",
		Detail = "One shaped charge per job. Make it count.",
		Accent = Color3.fromRGB(255, 92, 82),
		-- Double damage AND double crater on ONE charge per run. Capping
		-- it at one is what keeps it a decision rather than a strict
		-- upgrade — you choose which wall deserves it.
		UltraCharges = 1,
		UltraDamageMult = 2,
		UltraRadiusMult = 2,
	},
	{
		Key = "AutoLoot",
		Id = 1939202261, -- <<< paste your Game Pass ID
		Name = "MAGNET RIG",
		Blurb = "Loot flies to you from way further out.",
		Detail = "Stacks on top of your Pocket Magnet upgrade.",
		Accent = Color3.fromRGB(210, 150, 255),
		-- Pure convenience: it collects loot you already earned faster.
		-- It cannot create loot, so it can't inflate the economy.
		MagnetMultiplier = 2.5,
	},
}

-- ── DEVELOPER PRODUCTS (repeatable, consumable) ──
Monetization.Products = {
	{
		Key = "ChargePack",
		Id = 3625937431, -- <<< paste your Developer Product ID
		Name = "CHARGE PACK",
		Blurb = "+3 C4 charges, right now.",
		Accent = Color3.fromRGB(255, 92, 82),
		Charges = 3,
		-- Usable even if the player never bought the Charges gear line;
		-- this is how they discover C4 exists.
	},
	{
		Key = "CashBoost",
		Id = 3625964466, -- <<< paste your Developer Product ID
		Name = "FENCE CONNECTION",
		Blurb = "1.5x cash on everything you extract for 15 minutes.",
		Accent = Color3.fromRGB(240, 200, 105),
		CashMultiplier = 1.5,
		BoostSeconds = 15 * 60,
		-- Timed boosts must survive rejoining or they feel like theft:
		-- the expiry is stored as an absolute os.time() in the profile,
		-- not as a countdown that dies with the session.
	},
	{
		Key = "SecondChance",
		Id = 3625952724, -- <<< paste your Developer Product ID
		Name = "SECOND CHANCE",
		Blurb = "Busted? Recover the bag you just lost.",
		Accent = Color3.fromRGB(255, 190, 90),
		-- The classic loss-aversion purchase, and the fairest version of
		-- it: it returns loot the player genuinely earned rather than
		-- inventing new cash. Server caps it to the ACTUAL lost amount.
		RecoverBag = true,
	},
}


-- ── ADAPTIVE DEALS ──
-- One "deal slot" whose OFFER changes with player progression. Each tier
-- is its own Developer Product with its own dashboard price, so both the
-- price AND the contents scale — a starter pack is genuinely cheap, a
-- veteran pack is priced for an economy where $2,500 is pocket change.
--
-- Tiers are evaluated top-down and the FIRST match wins, so they must
-- stay ordered richest-first.
--
-- NOT a dark pattern: no countdown timer, no fake "was X now Y", and
-- crucially the price never RISES for the same contents. A veteran pays
-- more because they receive proportionally more, and the tier name is
-- shown plainly in the shop.
Monetization.Deals = {
	{
		Key = "SupplyDrop",
		Name = "SUPPLY DROP",
		Blurb = "A care package sized to your operation.",
		Accent = Color3.fromRGB(126, 228, 140),
		Tiers = {
			{
				Key = "Veteran",
				Id = 3625982140, -- <<< Developer Product, suggested 199 R$
				Label = "VETERAN CRATE",
				MinLifetimeCash = 300000,
				Charges = 10,
				CashPercent = 0.18, -- scales with their own economy
				-- MUST be >= Established's 60000 ceiling. At the 300k gate
				-- 18% is only 54000, so without this floor a player would
				-- get LESS the moment they qualified for the better tier.
				-- (The 2x economy pass reintroduced exactly this bug.)
				CashMin = 60000,
				CashMax = 180000,
				BoostMultiplier = 1.5,
				BoostSeconds = 25 * 60,
			},
			{
				Key = "Established",
				Id = 3625979573, -- <<< Developer Product, suggested 149 R$
				Label = "OPERATOR CRATE",
				MinLifetimeCash = 80000,
				Charges = 6,
				CashPercent = 0.22,
				CashMin = 24000, -- must exceed Rising's 12000 cap
				CashMax = 60000,
				BoostMultiplier = 1.5,
				BoostSeconds = 20 * 60,
			},
			{
				Key = "Rising",
				Id = 3625975981, -- <<< Developer Product, suggested 99 R$
				Label = "FIELD CRATE",
				MinLifetimeCash = 16000,
				Charges = 4,
				CashPercent = 0.30,
				-- Floor MUST exceed the Starter tier's flat 2500, or a
				-- player who progresses gets a WORSE deal than a brand
				-- new one. Ratchet, never regress.
				CashMin = 8000,
				CashMax = 24000,
				BoostMultiplier = 1.5,
				BoostSeconds = 15 * 60,
			},
			{
				Key = "Starter",
				Id = 3625971038, -- <<< Developer Product, suggested 49 R$
				Label = "STARTER CRATE",
				MinLifetimeCash = 0,
				Charges = 3,
				-- Flat, not a percentage: a share of nearly nothing IS
				-- nothing, and this is the tier that has to feel generous.
				CashFlat = 5000,
				BoostMultiplier = 1.5,
				BoostSeconds = 15 * 60,
			},
		},
	},
}

-- Which tier a player qualifies for. Pure function of their stats, so
-- the server and the shop UI can never disagree about the offer.
function Monetization.ResolveDealTier(deal, stats)
	stats = stats or {}
	local lifetime = tonumber(stats.LifetimeCash) or 0
	for _, tier in ipairs(deal.Tiers) do
		if lifetime >= (tier.MinLifetimeCash or 0) then
			return tier
		end
	end
	return deal.Tiers[#deal.Tiers]
end

-- Exact contents for a tier. Percentages are clamped at both ends so a
-- payout can never be absurd or insulting.
function Monetization.TierContents(tier, stats)
	local lifetime = tonumber((stats or {}).LifetimeCash) or 0
	local cash = tier.CashFlat
	if not cash and tier.CashPercent then
		cash = math.clamp(math.floor(lifetime * tier.CashPercent),
			tier.CashMin or 0, tier.CashMax or math.huge)
	end
	return {
		TierKey = tier.Key,
		Label = tier.Label,
		Charges = tier.Charges or 0,
		Cash = math.floor(cash or 0),
		BoostMultiplier = tier.BoostMultiplier or 1,
		BoostSeconds = tier.BoostSeconds or 0,
	}
end

-- Find the deal + tier that owns a purchased product id.
function Monetization.DealTierById(id)
	if type(id) ~= "number" or id == 0 then return nil, nil end
	for _, deal in ipairs(Monetization.Deals) do
		for _, tier in ipairs(deal.Tiers) do
			if tier.Id == id then return deal, tier end
		end
	end
	return nil, nil
end

-- ── lookups ──
function Monetization.PassByKey(key)
	for _, pass in ipairs(Monetization.Passes) do
		if pass.Key == key then return pass end
	end
	return nil
end

function Monetization.ProductById(id)
	for _, product in ipairs(Monetization.Products) do
		if product.Id == id and product.Id ~= 0 then return product end
	end
	return nil
end

-- An entry with Id 0 hasn't been created on the dashboard yet. Treating
-- that as "hidden" rather than "broken" means the shop works correctly
-- while you're still setting IDs up, and no player can click a dead item.
function Monetization.IsConfigured(entry)
	return type(entry.Id) == "number" and entry.Id > 0
end

function Monetization.AnyConfigured()
	for _, list in ipairs({ Monetization.Passes, Monetization.Products }) do
		for _, entry in ipairs(list) do
			if Monetization.IsConfigured(entry) then return true end
		end
	end
	for _, deal in ipairs(Monetization.Deals) do
		for _, tier in ipairs(deal.Tiers) do
			if Monetization.IsConfigured(tier) then return true end
		end
	end
	return false
end

return Monetization
