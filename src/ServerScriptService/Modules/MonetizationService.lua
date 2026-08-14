-- ============================================================
-- MALL LOCKDOWN · Monetization
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  MonetizationService
--
-- Game passes + developer products. Direct Robux, no premium currency.
--
-- ── THE PART THAT MUST NOT BE WRONG: ProcessReceipt ──
-- Roblox calls ProcessReceipt possibly MORE THAN ONCE for the same
-- purchase (server restarts, network retries). The contract is:
--
--   return PurchaseGranted  -> Roblox marks it handled, never calls again
--   return NotProcessedYet  -> Roblox WILL call again later
--
-- Two failure modes, both real money:
--   * Grant then fail to save   -> player gets it again free next join
--   * Return Granted on error   -> player paid and got NOTHING
--
-- So: every receipt is recorded in the player's SAVED profile by its
-- unique PurchaseId. We check that first (idempotency), grant second,
-- and only return PurchaseGranted once the grant is safely in the
-- session. If anything is missing we return NotProcessedYet so Roblox
-- retries rather than eating the purchase.
-- ============================================================

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Monetization = require(Shared:WaitForChild("Monetization"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))

local MonetizationService = {}

local heistService = nil
local c4Service = nil

-- [Player] = { [passKey] = true }. Cached because MarketplaceService
-- calls are web requests — checking on every loot pickup would be
-- catastrophic for both latency and rate limits.
local ownedPasses = {}

-- ---------------------------------------------------------
-- Price cache
-- ---------------------------------------------------------
-- The shop shows the real Robux price so a player knows the cost BEFORE
-- the purchase prompt appears. Prices live on the dashboard, not in our
-- catalog, so they have to be fetched — but GetProductInfo is a WEB CALL.
--
-- Fetching per catalog send would mean a round trip every single time
-- anyone opens the shop, which is both slow and a rate-limit risk. So
-- each asset is fetched once and reused for the life of the server.
--
-- Deliberately NOT hardcoded in Monetization.lua: if you change a price
-- on the dashboard, a hardcoded number would silently lie to players.
local priceCache = {}     -- [id] = number
local priceFailedAt = {}  -- [id] = os.clock() of last failed attempt
local PRICE_RETRY = 60    -- seconds before retrying a failed lookup

local function fetchPrice(id, infoType)
	if type(id) ~= "number" or id <= 0 then return nil end
	local cached = priceCache[id]
	if cached ~= nil then return cached end

	-- Back off after a failure rather than hammering the endpoint every
	-- time the shop opens during an outage.
	local failedAt = priceFailedAt[id]
	if failedAt and (os.clock() - failedAt) < PRICE_RETRY then return nil end

	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(id, infoType)
	end)
	if ok and type(info) == "table" and type(info.PriceInRobux) == "number" then
		priceCache[id] = info.PriceInRobux
		priceFailedAt[id] = nil
		return info.PriceInRobux
	end

	-- A nil price is not an error state for the UI: the row simply shows
	-- BUY without a number rather than showing a wrong one.
	priceFailedAt[id] = os.clock()
	return nil
end

-- Warm every price in the catalog. Runs off the main boot path so a slow
-- web call can never delay the game starting.
local function prefetchPrices()
	task.spawn(function()
		for _, pass in ipairs(Monetization.Passes) do
			if Monetization.IsConfigured(pass) then
				fetchPrice(pass.Id, Enum.InfoType.GamePass)
			end
		end
		for _, product in ipairs(Monetization.Products) do
			if Monetization.IsConfigured(product) then
				fetchPrice(product.Id, Enum.InfoType.Product)
			end
		end
		for _, deal in ipairs(Monetization.Deals) do
			for _, tier in ipairs(deal.Tiers) do
				if Monetization.IsConfigured(tier) then
					fetchPrice(tier.Id, Enum.InfoType.Product)
				end
			end
		end
	end)
end

-- ---------------------------------------------------------
-- Pass ownership
-- ---------------------------------------------------------
local function refreshPasses(player)
	local owned = {}
	for _, pass in ipairs(Monetization.Passes) do
		if Monetization.IsConfigured(pass) then
			local ok, result = pcall(function()
				return MarketplaceService:UserOwnsGamePassAsync(player.UserId, pass.Id)
			end)
			-- On a failed web call, assume NOT owned. Erring the other way
			-- would hand out paid perks to everyone during an outage.
			owned[pass.Key] = (ok and result) == true
		end
	end
	ownedPasses[player] = owned
	return owned
end

function MonetizationService.OwnsPass(player, passKey)
	local owned = ownedPasses[player]
	if not owned then return false end
	return owned[passKey] == true
end

-- ── Gameplay hooks. Each returns a neutral value when unowned, so
-- callers can multiply/add unconditionally without branching. ──

-- Combined payout multiplier: permanent VIP pass x any active timed
-- boost. Multiplicative on purpose — a player who owns VIP and buys a
-- boost should feel both, otherwise the boost is a worse deal for the
-- people most likely to buy it.
function MonetizationService.CashMultiplier(player)
	local multiplier = 1
	local pass = Monetization.PassByKey("VIP")
	if pass and MonetizationService.OwnsPass(player, "VIP") then
		multiplier *= (pass.CashMultiplier or 1)
	end
	multiplier *= DataService.GetBoostMultiplier(player)
	return multiplier
end

-- ── DEMO EXPERT: one double-strength charge per run ──
-- Tracked per run, not per session, so it refreshes with everything else
-- on reset. Consumed on use so it stays a decision about WHICH wall.
local ultraRemaining = {}

function MonetizationService.HasUltraCharge(player)
	if not MonetizationService.OwnsPass(player, "UltraC4") then return false end
	return (ultraRemaining[player] or 0) > 0
end

-- Returns damageMult, radiusMult and consumes the charge if available.
function MonetizationService.ConsumeUltraCharge(player)
	if not MonetizationService.HasUltraCharge(player) then return 1, 1 end
	local pass = Monetization.PassByKey("UltraC4")
	ultraRemaining[player] = (ultraRemaining[player] or 0) - 1
	Remotes.Get(Remotes.NOTICE):FireClient(player, "SHAPED CHARGE ARMED")
	return pass.UltraDamageMult or 2, pass.UltraRadiusMult or 2
end

function MonetizationService.RefillUltra(player)
	local pass = Monetization.PassByKey("UltraC4")
	if pass and MonetizationService.OwnsPass(player, "UltraC4") then
		ultraRemaining[player] = pass.UltraCharges or 1
	else
		ultraRemaining[player] = 0
	end
end

function MonetizationService.RefillUltraAll()
	for _, player in ipairs(Players:GetPlayers()) do
		MonetizationService.RefillUltra(player)
	end
end

function MonetizationService.MagnetMultiplier(player)
	local pass = Monetization.PassByKey("AutoLoot")
	if pass and MonetizationService.OwnsPass(player, "AutoLoot") then
		return pass.MagnetMultiplier or 1
	end
	return 1
end

-- Push the live boost timer so the HUD can count it down.
local function sendBoostState(player)
	Remotes.Get(Remotes.BOOST_STATE):FireClient(player,
		DataService.GetBoostMultiplier(player),
		DataService.GetBoostRemaining(player))
end

-- ---------------------------------------------------------
-- Product grants
-- ---------------------------------------------------------
-- Returns true only if the effect actually landed. A false return means
-- ProcessReceipt must NOT consume the receipt.
local function grantProduct(player, product)
	if product.Charges then
		if not c4Service then return false end
		local added = c4Service.AddCharges(player, product.Charges)
		if not added then return false end
		Remotes.Get(Remotes.NOTICE):FireClient(player,
			("+%d C4 charges"):format(product.Charges))
		return true
	end

	if product.CashMultiplier and product.BoostSeconds then
		local ok = DataService.GrantBoost(player, product.CashMultiplier, product.BoostSeconds)
		if not ok then return false end
		Remotes.Get(Remotes.NOTICE):FireClient(player,
			("%.1fx CASH for %d minutes"):format(product.CashMultiplier,
				math.floor(product.BoostSeconds / 60)))
		sendBoostState(player)
		return true
	end

	if product.RecoverBag then
		if not heistService then return false end
		local recovered = heistService.RecoverLostBag(player)
		if not recovered or recovered <= 0 then
			Remotes.Get(Remotes.NOTICE):FireClient(player,
				"Nothing to recover — not charged.")
			return false
		end
		Remotes.Get(Remotes.NOTICE):FireClient(player,
			("Recovered $%d"):format(recovered))
		return true
	end

	return false
end

-- Adaptive deal bundles. Contents are resolved SERVER-SIDE from the
-- player's own saved stats at redemption time — the client never says
-- which tier it thinks it bought, so it can't claim a richer one.
local function grantDealTier(player, deal, tier)
	local snapshot = DataService.GetAchievementSnapshot(player)
	local contents = Monetization.TierContents(tier, {
		LifetimeCash = snapshot and snapshot.LifetimeCash or 0,
	})

	local parts = {}
	if contents.Cash > 0 then
		DataService.AddCash(player, contents.Cash)
		table.insert(parts, ("$%d"):format(contents.Cash))
	end
	if contents.Charges > 0 and c4Service then
		c4Service.AddCharges(player, contents.Charges)
		table.insert(parts, ("%d C4"):format(contents.Charges))
	end
	if contents.BoostSeconds > 0 then
		DataService.GrantBoost(player, contents.BoostMultiplier, contents.BoostSeconds)
		table.insert(parts, ("%.1fx for %dm"):format(contents.BoostMultiplier,
			math.floor(contents.BoostSeconds / 60)))
		sendBoostState(player)
	end

	if #parts == 0 then return false end
	Remotes.Get(Remotes.NOTICE):FireClient(player,
		("%s: %s"):format(contents.Label, table.concat(parts, "  ·  ")))
	return true
end

-- ---------------------------------------------------------
-- ProcessReceipt
-- ---------------------------------------------------------
local function processReceipt(receiptInfo)
	local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	if not player then
		-- They left mid-purchase. Retry when they return; do NOT consume.
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	-- Profile must be loaded, or we can't record the receipt and would
	-- risk granting the same purchase repeatedly.
	local profile = DataService.Get(player)
	if not profile then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	-- IDEMPOTENCY. If this exact PurchaseId is already recorded, the
	-- grant happened on a previous call and Roblox is just retrying.
	-- Say granted so it stops asking; do NOT grant twice.
	if DataService.HasReceipt(player, receiptInfo.PurchaseId) then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	-- Deal tiers are separate products, so check those first.
	local deal, tier = Monetization.DealTierById(receiptInfo.ProductId)
	if deal and tier then
		local okDeal, grantedDeal = pcall(grantDealTier, player, deal, tier)
		if not okDeal then
			warn(("[MallLockdown] Deal grant errored: %s"):format(tostring(grantedDeal)))
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		if not grantedDeal then
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		DataService.RecordReceipt(player, receiptInfo.PurchaseId)
		Log.event("Shop", ("%s purchased %s/%s"):format(player.Name, deal.Key, tier.Key))
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local product = Monetization.ProductById(receiptInfo.ProductId)
	if not product then
		-- Unknown product id. Almost always a dashboard entry we haven't
		-- added to the catalog. Refusing means the player keeps their
		-- Robux rather than paying for a no-op.
		warn(("[MallLockdown] Unknown product id %s — refusing receipt."):format(
			tostring(receiptInfo.ProductId)))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local ok, granted = pcall(grantProduct, player, product)
	if not ok then
		warn(("[MallLockdown] Grant errored for %s: %s"):format(product.Key, tostring(granted)))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if not granted then
		-- Conditions weren't met (e.g. no lockdown running). We already
		-- told the player why and did NOT take their money.
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	-- Record BEFORE returning granted, so a crash between the two can
	-- only ever cost us a duplicate grant, never the player's Robux.
	DataService.RecordReceipt(player, receiptInfo.PurchaseId)

	Log.event("Shop", ("%s purchased %s"):format(player.Name, product.Key))
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

-- ---------------------------------------------------------
-- Client-facing
-- ---------------------------------------------------------
local function sendCatalog(player)
	local passes = {}
	for _, pass in ipairs(Monetization.Passes) do
		if Monetization.IsConfigured(pass) then
			table.insert(passes, {
				Key = pass.Key, Id = pass.Id, Name = pass.Name,
				Blurb = pass.Blurb, Detail = pass.Detail, Accent = pass.Accent,
				Owned = MonetizationService.OwnsPass(player, pass.Key),
				-- Real dashboard price. nil is fine: the button just
				-- reads BUY instead of BUY 149 R$.
				Price = fetchPrice(pass.Id, Enum.InfoType.GamePass),
			})
		end
	end
	local products = {}
	for _, product in ipairs(Monetization.Products) do
		if Monetization.IsConfigured(product) then
			table.insert(products, {
				Key = product.Key, Id = product.Id, Name = product.Name,
				Blurb = product.Blurb, Accent = product.Accent,
				Price = fetchPrice(product.Id, Enum.InfoType.Product),
			})
		end
	end
	-- Resolve the deal tier from the player's OWN stats. The client is
	-- told what it's being offered; it never gets to choose.
	local deals = {}
	local snapshot = DataService.GetAchievementSnapshot(player)
	local lifetime = snapshot and snapshot.LifetimeCash or 0
	for _, deal in ipairs(Monetization.Deals) do
		local tier = Monetization.ResolveDealTier(deal, { LifetimeCash = lifetime })
		if tier and Monetization.IsConfigured(tier) then
			local contents = Monetization.TierContents(tier, { LifetimeCash = lifetime })
			table.insert(deals, {
				Key = deal.Key, Name = deal.Name, Blurb = deal.Blurb,
				Accent = deal.Accent, Id = tier.Id,
				-- The shop picks a per-tier crate icon from this. Purely
				-- cosmetic: the server already resolved the tier above and
				-- the client cannot influence which one it was offered.
				TierKey = contents.TierKey,
				Price = fetchPrice(tier.Id, Enum.InfoType.Product),
				Label = contents.Label,
				Cash = contents.Cash,
				Charges = contents.Charges,
				BoostMinutes = math.floor(contents.BoostSeconds / 60),
				BoostMultiplier = contents.BoostMultiplier,
			})
		end
	end

	Remotes.Get(Remotes.SHOP_STATE):FireClient(player, passes, products, deals)
end

MonetizationService.SendCatalog = sendCatalog
-- Exposed so DailyRewardService can refresh the boost chip the instant a
-- day-7 boost lands, instead of waiting on the 10s periodic sync.
MonetizationService.SendBoostState = sendBoostState

function MonetizationService.Init()
	heistService = require(Modules:WaitForChild("HeistService"))
	local ok, result = pcall(function()
		return require(Modules:WaitForChild("C4Service"))
	end)
	if ok then c4Service = result end

	MarketplaceService.ProcessReceipt = processReceipt

	-- Warm the price cache so the first player to open the shop sees
	-- numbers immediately instead of a bare BUY.
	prefetchPrices()

	-- A pass bought mid-session should work immediately, not next join.
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, wasPurchased)
		if not wasPurchased then return end
		task.spawn(function()
			refreshPasses(player)
			sendCatalog(player)
			for _, pass in ipairs(Monetization.Passes) do
				if pass.Id == passId then
					Remotes.Get(Remotes.NOTICE):FireClient(player,
						("%s unlocked!"):format(pass.Name))
					break
				end
			end
		end)
	end)

	-- Client can ask us to re-check ownership (e.g. after closing a
	-- prompt). Rate-limited: UserOwnsGamePassAsync is a web call.
	local lastRefresh = {}
	Remotes.Get(Remotes.SHOP_REFRESH).OnServerEvent:Connect(function(player)
		local now = os.clock()
		if now - (lastRefresh[player] or 0) < 3 then return end
		lastRefresh[player] = now
		task.spawn(function()
			refreshPasses(player)
			sendCatalog(player)
		end)
	end)

	local function hookPlayer(player)
		task.spawn(function()
			while player.Parent and not DataService.Get(player) do task.wait(0.2) end
			if not player.Parent then return end
			refreshPasses(player)
			MonetizationService.RefillUltra(player)
			sendCatalog(player)
			sendBoostState(player)
		end)
	end
	Players.PlayerAdded:Connect(hookPlayer)
	for _, player in ipairs(Players:GetPlayers()) do hookPlayer(player) end

	Players.PlayerRemoving:Connect(function(player)
		ownedPasses[player] = nil
		ultraRemaining[player] = nil
	end)

	-- Boost is a real-world timer, so the HUD needs periodic sync (a
	-- client-side countdown would drift and could be spoofed anyway).
	task.spawn(function()
		while true do
			task.wait(10)
			for _, player in ipairs(Players:GetPlayers()) do
				if DataService.Get(player) then sendBoostState(player) end
			end
		end
	end)

	if not Monetization.AnyConfigured() then
		warn("[MallLockdown] Monetization: no pass/product IDs set yet. " ..
			"Create them on the Creator Dashboard and paste the IDs into " ..
			"Shared/Monetization. The shop stays hidden until then.")
	else
		Log.boot("Shop", "MonetizationService ready")
	end
end

return MonetizationService
