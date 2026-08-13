-- ============================================================
-- MALL HEIST · Step 1: Destruction Prototype
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  Remotes
--
-- Single source of truth for RemoteEvents.
-- Server creates them on demand; clients wait for them.
-- ============================================================

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = {}

-- Event names (never hardcode these strings elsewhere):
Remotes.SWING  = "Swing"      -- client -> server : (aimDirection: Vector3)
Remotes.IMPACT = "Impact"     -- server -> all    : (position, normal, isKillBlow, hitter)
Remotes.LOOT   = "LootPickup" -- server -> one    : (itemName, value) — feedback only, never cash requests

-- Step 3 (run loop). All server -> client; the client never drives game state.
Remotes.HEIST_STATE  = "HeistState"      -- -> all : { Phase, Alarm, TimeLeft }
Remotes.CARRIED      = "Carried"         -- -> one : carriedValue (unbanked bag)
Remotes.HEIST_RESULT = "HeistResult"     -- -> one : (won, amount, reason, summary)
Remotes.EXTRACT      = "ExtractProgress" -- -> one : channel fraction 0..1

-- Step 5 (progression)
Remotes.BUY_TIER     = "BuyToolTier"     -- client -> server : (tierIndex) — server validates everything
Remotes.TIER_OWNED   = "ToolTierOwned"   -- server -> one    : (equippedTier, cash)
Remotes.NOTICE       = "Notice"          -- server -> one    : (text) — generic center-banner messages
Remotes.PLAYER_FLAGS = "PlayerFlags"     -- server -> one    : { FirstTimer = bool }
Remotes.ACHIEVEMENTS = "Achievements"    -- server -> one    : { Unlocked = {}, Stats = {} }

-- Gear ladder (second progression axis). Same posture as BUY_TIER: the
-- client only ever names a line, the server owns cost/sequence/payment.
Remotes.BUY_GEAR     = "BuyGear"         -- client -> server : (lineId: string)
Remotes.GEAR_STATE   = "GearState"       -- server -> one    : ({ [lineId] = level }, cash)

-- Crew command modes (Payday-style). The client only ever names a mode;
-- the server validates it against a known list and owns all behaviour.
Remotes.CREW_MODE    = "CrewMode"        -- client -> server : (mode: string)
Remotes.CREW_STATE   = "CrewState"       -- server -> one    : (mode, crewCount)

-- C4. Client asks to plant at where it's aiming; the SERVER validates
-- range, charge count, and phase, and owns detonation entirely.
Remotes.PLANT_C4     = "PlantC4"         -- client -> server : (aimDirection: Vector3)
Remotes.C4_STATE     = "C4State"         -- server -> one    : (remaining, maxCharges)
Remotes.C4_BLAST     = "C4Blast"         -- server -> all    : (position) for FX/shake

-- Monetization. The client can only ASK to open a Roblox purchase
-- prompt; Roblox itself handles payment and the server grants via
-- ProcessReceipt. No remote can grant an item.
Remotes.SHOP_STATE   = "ShopState"       -- server -> one : (passes, products)
Remotes.SHOP_REFRESH = "ShopRefresh"     -- client -> server : () re-check ownership
Remotes.BOOST_STATE  = "BoostState"      -- server -> one : (multiplier, secondsLeft)

-- Daily login streak. The client only ASKS to claim; the server decides
-- eligibility, which day, and what it's worth.
Remotes.DAILY_STATE  = "DailyState"      -- server -> one : { CanClaim, Day, Week, ... }
Remotes.DAILY_CLAIM  = "DailyClaim"      -- client -> server : ()

-- DEBUG ONLY. Server -> one: the exact swing box it just evaluated, so
-- the visualizer draws real data rather than a client-side guess.
-- Gated behind Config.DEBUG_SHOW_HITBOX; never fires in a shipped build.
Remotes.DEBUG_HITBOX = "DebugHitbox"     -- -> one : (cframe, size, result, carvePos, carveRadius)

local function getFolder()
	if RunService:IsServer() then
		local folder = ReplicatedStorage:FindFirstChild("Remotes")
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = "Remotes"
			folder.Parent = ReplicatedStorage
		end
		return folder
	else
		return ReplicatedStorage:WaitForChild("Remotes")
	end
end

function Remotes.Get(name)
	local folder = getFolder()
	if RunService:IsServer() then
		local remote = folder:FindFirstChild(name)
		if not remote then
			remote = Instance.new("RemoteEvent")
			remote.Name = name
			remote.Parent = folder
		end
		return remote
	else
		return folder:WaitForChild(name)
	end
end

return Remotes
