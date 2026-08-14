-- ============================================================
-- MALL HEIST · Step 5: Progression
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  ProgressionService
--
-- Two progression systems, one owner:
--
--   TOOL TIERS — the upgrade ladder (see Shared/ToolTiers). Client
--   fires BuyToolTier; the SERVER validates sequence (next tier
--   only), funds (banked cash), and deducts — then re-issues the
--   hammer with the new tier's look and damage. Purchases persist
--   through DataService like everything else.
--
--   WING GATES — map-placed doors. A builder tags any anchored Part
--   "WingGate" (attributes: WingId, Cost — both optional, defaults
--   apply) and this module slaps a ProximityPrompt purchase on it.
--   Unlock is permanent and saved. Solo-correct shortcut: the door
--   opens for everyone in the server; per-player gating arrives with
--   instanced runs in the phase-2 party work.
-- ============================================================

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local ToolTiers = require(Shared:WaitForChild("ToolTiers"))
local Gear = require(Shared:WaitForChild("Gear"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))
local integrityService = require(Modules:WaitForChild("IntegrityService"))
local PrototypeSetup = require(Modules:WaitForChild("PrototypeSetup"))
local WingService = require(Modules:WaitForChild("WingService"))
local AchievementService = require(Modules:WaitForChild("AchievementService"))

local ProgressionService = {}

local TAG = "WingGate"
local ENDLESS_GATE_TAG = "EndlessWingGate"
local ENDLESS_WING_ID = "endless_annex"
local buyTierRemote, tierOwnedRemote, noticeRemote
local buyGearRemote, gearStateRemote
local endlessUnlockedThisServer = false

-- Set by ProgressionService.Init so gear purchases can apply instantly
-- (walkspeed) without those modules requiring ProgressionService back.
local applyGearHooks = {}

function ProgressionService.OnGearChanged(callback)
	table.insert(applyGearHooks, callback)
end

local function notice(player, text)
	noticeRemote:FireClient(player, text)
end

-- ---------------------------------------------------------
-- Tool tiers
-- ---------------------------------------------------------

local function sendOwned(player)
	while not DataService.Get(player) do
		task.wait(0.5) -- data loads async; wait for it
	end
	tierOwnedRemote:FireClient(player, DataService.GetToolTier(player), DataService.GetCash(player))
end

local function onBuyTier(player, wantTier)
	if typeof(wantTier) ~= "number" then
		integrityService.FlagMalformed(player, "BUYTIER_TYPE")
		return
	end
	-- NaN/inf would survive math.floor and reach the comparisons below.
	if wantTier ~= wantTier or wantTier == math.huge or wantTier == -math.huge then
		integrityService.FlagMalformed(player, "BUYTIER_NAN")
		return
	end
	wantTier = math.floor(wantTier)

	-- THE MISSING RATE LIMIT. The client has a 1s debounce but an
	-- exploiter ignores it. SpendCash can't be raced (no yield between
	-- the check and the deduct), so this can't mint money — but it can
	-- burn server CPU and flood Output. 6 purchases in 5s is far above
	-- any real player.
	if integrityService.CheckRate(player, "BUY_RATE", 6, 5) then return end

	local current = DataService.GetToolTier(player)
	if wantTier ~= current + 1 or wantTier > ToolTiers.Max then
		return -- sequence enforcement: buy the NEXT tier, nothing else
	end

	local def = ToolTiers.Get(wantTier)
	if not DataService.Get(player) then return end
	if not DataService.SpendCash(player, def.Cost) then
		notice(player, ("Need $%d more for %s — go extract."):format(def.Cost - DataService.GetCash(player), def.Name))
		return
	end

	DataService.SetToolTier(player, wantTier)
	PrototypeSetup.GiveTool(player, true) -- rebuild hammer at the new tier
	tierOwnedRemote:FireClient(player, wantTier, DataService.GetCash(player))
	notice(player, ("Equipped: %s — damage x%d"):format(def.Name, def.Damage))
	Log.event("Progression", ("%s upgraded to tier %d (%s)"):format(player.Name, wantTier, def.Name))
end

-- ---------------------------------------------------------
-- Gear ladder
-- ---------------------------------------------------------

-- Boots are the only gear line with a live character effect, so
-- ProgressionService owns applying it: on spawn, and again the instant a
-- purchase lands (no relog, no respawn).
-- Late-bound to avoid a require cycle: HeistService owns carried[] and
-- already requires half the codebase. Resolved on first use.
local heistService = nil
local function getHeist()
	if heistService then return heistService end
	local ok, result = pcall(function()
		return require(Modules:WaitForChild("HeistService"))
	end)
	if ok then heistService = result end
	return heistService
end

-- How much the bag is slowing this player down, 0..1.
--
-- Hyperbolic decay so the FIRST loot is nearly free and the curve
-- asymptotes at the floor — a rich player is slow, never stuck. See the
-- comment block on Config.WEIGHT_ENABLED for why this exists at all.
function ProgressionService.WeightMultiplier(player)
	if not Config.WEIGHT_ENABLED then return 1 end
	local heist = getHeist()
	if not heist or not heist.GetCarried then return 1 end

	local carried = heist.GetCarried(player) or 0
	carried -= Config.WEIGHT_FREE_VALUE
	if carried <= 0 then return 1 end

	local floor = Config.WEIGHT_MIN_MULTIPLIER
	local half = Config.WEIGHT_HALF_VALUE
	return 1 - (1 - floor) * (carried / (carried + half))
end

local function applyWalkSpeed(player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then return end
	if not DataService.Get(player) then return end
	local base = Gear.Value("Boots", DataService.GetGearLevel(player, "Boots"))
	humanoid.WalkSpeed = base * ProgressionService.WeightMultiplier(player)
end

-- Exposed so HeistService can re-apply the moment carried[] changes.
ProgressionService.ApplyWalkSpeed = applyWalkSpeed

local function watchBoots(player)
	player.CharacterAdded:Connect(function(character)
		-- Wait for the Humanoid rather than assuming it exists yet;
		-- CharacterAdded can fire before descendants replicate.
		local humanoid = character:WaitForChild("Humanoid", 10)
		if not humanoid then return end
		while player.Parent and not DataService.Get(player) do task.wait(0.2) end
		if player.Parent then applyWalkSpeed(player) end
	end)
	if player.Character then
		task.spawn(function()
			while player.Parent and not DataService.Get(player) do task.wait(0.2) end
			if player.Parent then applyWalkSpeed(player) end
		end)
	end
end

local function sendGear(player)
	while player.Parent and not DataService.Get(player) do
		task.wait(0.25)
	end
	if not player.Parent then return end
	gearStateRemote:FireClient(player, DataService.GetGearSnapshot(player), DataService.GetCash(player))
end

-- Same trust posture as onBuyTier: the client sends ONLY a line id. The
-- server decides which level is next, what it costs, and whether the
-- player can afford it. There is no client-supplied level or price.
local function onBuyGear(player, lineId)
	if typeof(lineId) ~= "string" then
		integrityService.FlagMalformed(player, "BUYGEAR_TYPE")
		return
	end
	local line = Gear.Get(lineId)
	if not line then
		-- Asking for a gear line that doesn't exist is a probe: the UI
		-- can only ever send ids from Gear.Order.
		integrityService.FlagMalformed(player, "BUYGEAR_UNKNOWN")
		return
	end
	if integrityService.CheckRate(player, "BUY_RATE", 6, 5) then return end
	if not DataService.Get(player) then return end

	local current = DataService.GetGearLevel(player, lineId)
	local nextLevel = current + 1
	if nextLevel > Gear.MaxFor(lineId) then
		notice(player, ("%s is already maxed."):format(line.Name))
		return
	end

	local cost = Gear.CostOf(lineId, nextLevel)
	if not DataService.SpendCash(player, cost) then
		notice(player, ("Need $%d more for %s."):format(cost - DataService.GetCash(player), line.Name))
		return
	end

	DataService.SetGearLevel(player, lineId, nextLevel)
	if lineId == "Boots" then
		applyWalkSpeed(player) -- felt immediately, no respawn required
	elseif lineId == "Charges" then
		-- Issue/refresh the C4 tool and top the player up immediately, so
		-- a purchase is usable this run rather than the next one.
		PrototypeSetup.GiveC4(player)
		local okC4, C4Service = pcall(function()
			return require(Modules:WaitForChild("C4Service"))
		end)
		if okC4 and C4Service then task.spawn(C4Service.Refill, player) end
	elseif lineId == "Crew" then
		-- Late require: CrewService requires HeistService, which requires
		-- plenty else. Pulling it in on demand keeps the boot graph flat.
		local ok, CrewService = pcall(function()
			return require(Modules:WaitForChild("CrewService"))
		end)
		if ok and CrewService then
			task.spawn(CrewService.Sync, player) -- new hire walks in now
		end
	end
	for _, hook in ipairs(applyGearHooks) do
		task.spawn(hook, player, lineId, nextLevel)
	end

	gearStateRemote:FireClient(player, DataService.GetGearSnapshot(player), DataService.GetCash(player))
	notice(player, ("%s → %s"):format(line.Name, line.Format(Gear.Value(lineId, nextLevel))))
	Log.event("Progression", ("%s bought %s level %d for $%d"):format(player.Name, lineId, nextLevel, cost))
end

-- ---------------------------------------------------------
-- Wing gates
-- ---------------------------------------------------------

local function openGate(gate)
	if not gate.Parent then return end
	local prompt = gate:FindFirstChildOfClass("ProximityPrompt")
	if prompt then prompt.Enabled = false end
	gate.CanCollide = false
	gate.Color = Color3.fromRGB(80, 160, 90) -- red-locked -> green-open, no art needed
	TweenService:Create(gate, TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Transparency = 0.75,
		Position = gate.Position + Vector3.new(0, gate.Size.Y * 0.9, 0),
	}):Play()
end

local function decorateGate(gate)
	if not gate:IsA("BasePart") then
		warn(("[MallHeist] WingGate must be a Part, got %s"):format(gate:GetFullName()))
		return
	end
	if gate:FindFirstChildOfClass("ProximityPrompt") then return end

	local wingId = gate:GetAttribute("WingId") or "north_wing"
	local cost = gate:GetAttribute("Cost") or Config.WING_DEFAULT_COST

	-- Read as locked even before systems think about it (no art needed).
	gate.Color = Color3.fromRGB(140, 60, 55)

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Unlock"
	prompt.ObjectText = ("%s · $%d"):format(wingId, cost)
	prompt.HoldDuration = 0.6
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = gate

	prompt.Triggered:Connect(function(player)
		if DataService.HasWing(player, wingId) then return end
		if not DataService.Get(player) then return end -- data still loading
		if DataService.SpendCash(player, cost) then
			DataService.UnlockWing(player, wingId)
			openGate(gate)
			notice(player, ("%s unlocked — go get rich."):format(wingId))
			Log.event("Progression", ("%s unlocked wing '%s' for $%d"):format(player.Name, wingId, cost))
		else
			notice(player, ("Need $%d more to unlock %s"):format(cost - DataService.GetCash(player), wingId))
		end
	end)

	-- Owners joining a server where the gate is still shut: open it
	-- as soon as their data finishes loading.
	task.spawn(function()
		for _, player in ipairs(Players:GetPlayers()) do
			while not DataService.Get(player) do
				task.wait(0.5)
			end
			if DataService.HasWing(player, wingId) then
				openGate(gate)
			end
		end
	end)
end

-- ---------------------------------------------------------
-- Persistent endless-annex gate
-- ---------------------------------------------------------
-- Existing WingGate is generic static-wing progression. This dedicated
-- tag is the meaningful first goal: it unlocks the generated annex and
-- writes the existing DataService.Wings flag "endless_annex".
local function openEndlessAnnex()
	if not endlessUnlockedThisServer then
		endlessUnlockedThisServer = true
		WingService.SetAccess(true) -- builds persistent room 1 immediately
	end
	for _, gate in ipairs(CollectionService:GetTagged(ENDLESS_GATE_TAG)) do
		if gate:IsA("BasePart") then openGate(gate) end
	end
end

local function restoreEndlessAccess(player)
	task.spawn(function()
		while player.Parent and not DataService.Get(player) do task.wait(0.2) end
		if player.Parent and DataService.HasWing(player, ENDLESS_WING_ID) then
			AchievementService.RecordAnnexOwner(player) -- retroactive for owners before milestones shipped
			openEndlessAnnex()
		end
	end)
end

local function decorateEndlessGate(gate)
	if not gate:IsA("BasePart") then
		warn(("[MallHeist] EndlessWingGate must be a Part, got %s"):format(gate:GetFullName()))
		return
	end
	if gate:FindFirstChildOfClass("ProximityPrompt") then return end

	local cost = gate:GetAttribute("Cost") or Config.ENDLESS_WING_GATE_COST
	gate.Color = Color3.fromRGB(110, 68, 48) -- distinct warm locked annex gate

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Unlock Annex"
	prompt.ObjectText = ("ENDLESS WING  ·  $%d"):format(cost)
	prompt.HoldDuration = 0.75
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Parent = gate

	prompt.Triggered:Connect(function(player)
		if not DataService.Get(player) then return end
		if DataService.HasWing(player, ENDLESS_WING_ID) then
			openEndlessAnnex()
			return
		end
		if not DataService.SpendCash(player, cost) then
			notice(player, ("Need $%d more for the Endless Wing."):format(cost - DataService.GetCash(player)))
			return
		end

		DataService.UnlockWing(player, ENDLESS_WING_ID)
		AchievementService.RecordAnnexOwner(player)
		openEndlessAnnex()
		notice(player, "Endless Wing unlocked — depth pays, but you still have to make it home.")
		Log.event("Progression", ("%s unlocked the Endless Wing for $%d"):format(player.Name, cost))
	end)

	-- If this server already has a returning owner, reflect it as soon
	-- as their profile arrives; no re-purchase / no first-run lockout.
	for _, player in ipairs(Players:GetPlayers()) do
		restoreEndlessAccess(player)
	end
end

-- ---------------------------------------------------------
-- Init
-- ---------------------------------------------------------

function ProgressionService.Init()
	buyTierRemote = Remotes.Get(Remotes.BUY_TIER)
	tierOwnedRemote = Remotes.Get(Remotes.TIER_OWNED)
	noticeRemote = Remotes.Get(Remotes.NOTICE)
	buyGearRemote = Remotes.Get(Remotes.BUY_GEAR)
	gearStateRemote = Remotes.Get(Remotes.GEAR_STATE)

	buyTierRemote.OnServerEvent:Connect(onBuyTier)
	buyGearRemote.OnServerEvent:Connect(onBuyGear)

	for _, gate in ipairs(CollectionService:GetTagged(TAG)) do
		decorateGate(gate)
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(decorateGate)

	for _, gate in ipairs(CollectionService:GetTagged(ENDLESS_GATE_TAG)) do
		decorateEndlessGate(gate)
	end
	CollectionService:GetInstanceAddedSignal(ENDLESS_GATE_TAG):Connect(decorateEndlessGate)

	Players.PlayerAdded:Connect(function(player)
		task.spawn(sendOwned, player)
		task.spawn(sendGear, player)
		watchBoots(player)
		restoreEndlessAccess(player)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(sendOwned, player)
		task.spawn(sendGear, player)
		watchBoots(player)
		restoreEndlessAccess(player)
	end

	Log.boot("Progression", "ProgressionService ready (hammers + gear + wing gates)")
end

return ProgressionService
