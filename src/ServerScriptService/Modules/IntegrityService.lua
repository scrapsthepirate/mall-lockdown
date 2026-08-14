-- ============================================================
-- MALL LOCKDOWN · Integrity (silent anti-exploit)
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  IntegrityService
--
-- Detects clients doing things a real client cannot do, and quietly
-- makes the game worse for them instead of kicking or banning.
--
-- ── WHY NOT JUST BAN ──
-- A ban is a receipt. The moment you kick someone they know EXACTLY
-- which action tripped the wire, and they iterate on an alt until they
-- find the edge of the detection. Degrading silently means the exploit
-- appears to "work" while producing nothing, and there's no clean signal
-- telling them what to change.
--
-- ── WHY NOT PUNISH ON FIRST OFFENCE ──
-- Lag, rejoins, and Studio hot-reloads all produce weird-looking traffic
-- from entirely innocent clients. Everything here is threshold-based over
-- a rolling window, so one bad packet costs nothing. A player has to be
-- persistently wrong to accumulate suspicion.
--
-- ── WHAT COUNTS AS PROOF ──
-- Three tiers, deliberately distinguished:
--
--   IMPOSSIBLE  A real client literally cannot produce this. There is no
--               UI path to it. Weighted heavily.
--               e.g. firing a SERVER->CLIENT remote back at the server.
--
--   RATE        The action is legitimate but the rate is not humanly or
--               mechanically reachable. Weighted moderately.
--               e.g. 20 swings in a second when cooldown is 0.85s.
--
--   MALFORMED   Wrong argument type or out-of-range value. Usually a
--               probe. Weighted lightly, because an old client during a
--               hot-reload can genuinely do this.
--
-- Suspicion DECAYS. Someone who trips once during a lag spike returns to
-- clean within a few minutes. Someone hammering a remote climbs fast.
-- ============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Log = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Log"))

local IntegrityService = {}

-- ---------------------------------------------------------
-- Tuning
-- ---------------------------------------------------------
local WEIGHTS = {
	-- Equal to MAX_SUSPICION on purpose: ONE forbidden remote is
	-- unambiguous proof of an executor, so it maxes the meter instantly
	-- and triggers removal on the spot. There is no innocent path to it.
	Impossible = 300,
	Rate = 5,
	Malformed = 2,
}

-- Aggressive decay. At 8/sec a full meter clears in ~38 seconds, and the
-- light weights mean a player must SUSTAIN a high flag rate to climb at
-- all: Rate needs >1.6 flags/sec just to break even against decay,
-- Malformed needs >4/sec. Honest traffic can never keep that up.
local DECAY_PER_SECOND = 8

-- Thresholds. Penalties stack as suspicion climbs.
local TIER_WATCH = 90    -- logged only, no gameplay change
local TIER_SOFT = 125    -- reduced payouts, faster alarm
local TIER_HARD = 180    -- payouts near zero, loot stops magneting

-- Hard ceiling so a determined spammer's score doesn't run to infinity
-- and take an hour to decay back down after they stop.
local MAX_SUSPICION = 300

-- ---------------------------------------------------------
-- Escalation: kick on the first max-out, ban on any after
-- ---------------------------------------------------------
-- Deliberately quiet wording. The kick message names no system, no
-- remote, and no threshold, so it gives an exploiter nothing to iterate
-- against — it reads like a generic connection drop.
local KICK_MESSAGE = "Disconnected. Please rejoin."
local BAN_MESSAGE = "You are temporarily unable to join this experience."

-- Second offence and beyond. Escalates but stays temporary: a permanent
-- ban on an automated heuristic is how you lose a legitimate player
-- forever to a bad network day.
local BAN_DURATIONS = { 3600, 86400, 604800 } -- 1 hour, 1 day, 1 week
local BAN_DURATION_MAX = 2592000              -- 30 days, the ceiling

-- Guards against a burst of flags in one frame firing removal twice.
local removing = {}

-- [Player] = { Score, LastTick, Events = { [tag] = { times } } }
local records = {}

local function recordFor(player)
	local record = records[player]
	if not record then
		record = { Score = 0, LastTick = os.clock(), Events = {} }
		records[player] = record
	end
	return record
end

-- Apply decay lazily on read rather than running a heartbeat loop over
-- every player. Costs nothing when nobody is being suspicious.
local function currentScore(player)
	local record = records[player]
	if not record then return 0 end
	local now = os.clock()
	local elapsed = now - record.LastTick
	if elapsed > 0 then
		record.Score = math.max(0, record.Score - elapsed * DECAY_PER_SECOND)
		record.LastTick = now
	end
	return record.Score
end

-- ---------------------------------------------------------
-- Reporting
-- ---------------------------------------------------------
-- kind: "Impossible" | "Rate" | "Malformed"
-- tag:  short label for the log, e.g. "SWING_RATE"
function IntegrityService.Flag(player, kind, tag)
	if not player or not player.Parent then return end
	local weight = WEIGHTS[kind]
	if not weight then return end

	local record = recordFor(player)
	currentScore(player) -- force a decay pass before adding
	record.Score = math.min(MAX_SUSPICION, record.Score + weight)

	-- Log once per tier crossing, not per event, or a spammer floods the
	-- server console as effectively as they'd flood anything else.
	local tier = IntegrityService.TierOf(player)
	if tier ~= record.LastLoggedTier then
		record.LastLoggedTier = tier
		if tier ~= "Clean" then
			warn(("[Integrity] %s -> %s (%s / %s, score %.0f)")
				:format(player.Name, tier, kind, tag, record.Score))
		end
	end

	-- Meter pinned: this is no longer "suspicious", it's conclusive.
	if record.Score >= MAX_SUSPICION then
		IntegrityService.Escalate(player, tag)
	end
end

-- ---------------------------------------------------------
-- Removal
-- ---------------------------------------------------------
-- First max-out kicks. Every one after that bans, for progressively
-- longer. The strike count lives in the SAVED profile, so rejoining does
-- not reset it — which is the entire point of escalating.
function IntegrityService.Escalate(player, tag)
	if removing[player] then return end
	removing[player] = true

	-- DataService is required lazily: IntegrityService is loaded by five
	-- other modules and must stay dependency-free at load time.
	local ok, DataService = pcall(function()
		return require(script.Parent:WaitForChild("DataService"))
	end)
	if not ok or not DataService then
		-- No profile access: kick rather than do nothing, but never ban
		-- on a guess.
		player:Kick(KICK_MESSAGE)
		removing[player] = nil
		return
	end

	-- No loaded profile means we cannot record the strike. Kick only —
	-- banning an account we can't write to would be unrecoverable for a
	-- legitimate player caught by a DataStore outage.
	if not DataService.Get(player) then
		warn(("[Integrity] %s maxed with no profile loaded — kick only (%s)")
			:format(player.Name, tostring(tag)))
		player:Kick(KICK_MESSAGE)
		removing[player] = nil
		return
	end

	local strikes = DataService.AddIntegrityStrike(player)

	if strikes <= 1 then
		-- First offence: kick. Genuinely possible to hit this via a
		-- catastrophic desync, so the account survives it.
		warn(("[Integrity] %s KICKED — strike 1 (%s)"):format(player.Name, tostring(tag)))
		player:Kick(KICK_MESSAGE)
	else
		local index = math.min(strikes - 1, #BAN_DURATIONS)
		local duration = BAN_DURATIONS[index]
		if strikes - 1 > #BAN_DURATIONS then duration = BAN_DURATION_MAX end

		DataService.SetIntegrityBan(player, duration)
		warn(("[Integrity] %s BANNED %ds — strike %d (%s)")
			:format(player.Name, duration, strikes, tostring(tag)))
		player:Kick(BAN_MESSAGE)
	end

	removing[player] = nil
end

-- Called on join. Returns true if the player was turned away.
function IntegrityService.EnforceBanOnJoin(player)
	local ok, DataService = pcall(function()
		return require(script.Parent:WaitForChild("DataService"))
	end)
	if not ok or not DataService then return false end
	if not DataService.Get(player) then return false end

	local until_ = DataService.GetIntegrityBanUntil(player)
	if until_ > os.time() then
		player:Kick(BAN_MESSAGE)
		return true
	end
	return false
end

-- Convenience: call this from a remote handler that should NEVER receive
-- client traffic. Firing one is unambiguous proof of an executor.
function IntegrityService.FlagForbiddenRemote(player, remoteName)
	IntegrityService.Flag(player, "Impossible", "FORBIDDEN:" .. tostring(remoteName))
end

-- Rolling-window rate check. Returns true if the caller EXCEEDED the
-- allowance (and flags them); false if they're within it.
--
-- This is deliberately separate from the per-feature cooldowns already in
-- CombatServer/C4Service. Those silently drop the extra calls, which is
-- correct behaviour but records nothing. This layer notices the PATTERN.
function IntegrityService.CheckRate(player, tag, maxEvents, windowSeconds)
	if not player or not player.Parent then return true end
	local record = recordFor(player)
	local now = os.clock()

	local bucket = record.Events[tag]
	if not bucket then
		bucket = {}
		record.Events[tag] = bucket
	end

	-- Drop timestamps that have aged out of the window.
	local cutoff = now - windowSeconds
	local kept = 0
	for index = 1, #bucket do
		if bucket[index] >= cutoff then
			kept += 1
			bucket[kept] = bucket[index]
		end
	end
	for index = #bucket, kept + 1, -1 do
		bucket[index] = nil
	end

	table.insert(bucket, now)

	if #bucket > maxEvents then
		IntegrityService.Flag(player, "Rate", tag)
		return true
	end
	return false
end

function IntegrityService.FlagMalformed(player, tag)
	IntegrityService.Flag(player, "Malformed", tag)
end

-- ---------------------------------------------------------
-- Consequences
-- ---------------------------------------------------------
function IntegrityService.TierOf(player)
	local score = currentScore(player)
	if score >= TIER_HARD then return "Hard" end
	if score >= TIER_SOFT then return "Soft" end
	if score >= TIER_WATCH then return "Watch" end
	return "Clean"
end

-- THE PAYOUT TAX.
--
-- This is the main consequence and the reason the whole system is worth
-- having: an exploiter who doubles their smashing rate earns LESS than an
-- honest player, so the exploit is actively counterproductive rather than
-- merely blocked. Nothing on their screen explains why.
function IntegrityService.CashMultiplier(player)
	local tier = IntegrityService.TierOf(player)
	if tier == "Hard" then return 0.05 end
	if tier == "Soft" then return 0.35 end
	return 1
end

-- Noise tax. A flagged player trips lockdown sooner, so their run ends
-- early. Reads exactly like bad luck.
function IntegrityService.AlarmMultiplier(player)
	local tier = IntegrityService.TierOf(player)
	if tier == "Hard" then return 2.5 end
	if tier == "Soft" then return 1.6 end
	return 1
end

-- Loot magnet range tax. At Hard, orbs barely come to them and they have
-- to walk onto every single one — which feels like the game is janky
-- rather than like a punishment.
function IntegrityService.MagnetMultiplier(player)
	local tier = IntegrityService.TierOf(player)
	if tier == "Hard" then return 0.15 end
	if tier == "Soft" then return 0.6 end
	return 1
end

-- Should this player's action be dropped outright? Used for the actions
-- where a degraded result makes no sense (planting C4, claiming daily).
function IntegrityService.ShouldDrop(player)
	return IntegrityService.TierOf(player) == "Hard"
end

function IntegrityService.ScoreOf(player)
	return currentScore(player)
end

-- ---------------------------------------------------------
-- Forbidden remotes
-- ---------------------------------------------------------
-- Every remote in Remotes.lua that is documented "server -> client".
-- A real client has no code path that fires these; the only way one
-- arrives is an executor probing the remote list.
--
-- Guarding them costs nothing and produces the cleanest possible signal.
local SERVER_ONLY_REMOTES = {
	"Impact", "LootPickup", "HeistState", "Carried", "HeistResult",
	"ExtractProgress", "ToolTierOwned", "Notice", "PlayerFlags",
	"Achievements", "GearState", "CrewState", "C4State", "C4Blast",
	"ShopState", "BoostState", "DailyState", "DebugHitbox",
}

function IntegrityService.Init()
	local Remotes = require(game:GetService("ReplicatedStorage")
		:WaitForChild("Shared"):WaitForChild("Remotes"))

	-- Attach a listener to every server->client remote. If a client ever
	-- fires one, that is not a bug or lag — it's an executor.
	for _, name in ipairs(SERVER_ONLY_REMOTES) do
		local ok, remote = pcall(Remotes.Get, name)
		if ok and remote then
			remote.OnServerEvent:Connect(function(player)
				IntegrityService.FlagForbiddenRemote(player, name)
			end)
		end
	end

	-- Enforce bans on join. The profile loads asynchronously, so we wait
	-- for it rather than reading a nil and letting a banned account in.
	local function checkJoin(player)
		task.spawn(function()
			local ok, DataService = pcall(function()
				return require(script.Parent:WaitForChild("DataService"))
			end)
			if not ok or not DataService then return end
			-- Bounded wait: if the profile never loads we let them play
			-- rather than kicking someone over a DataStore outage.
			local deadline = os.clock() + 15
			while player.Parent and not DataService.Get(player) and os.clock() < deadline do
				task.wait(0.25)
			end
			if player.Parent then
				IntegrityService.EnforceBanOnJoin(player)
			end
		end)
	end
	Players.PlayerAdded:Connect(checkJoin)
	for _, player in ipairs(Players:GetPlayers()) do checkJoin(player) end

	Players.PlayerRemoving:Connect(function(player)
		records[player] = nil
		removing[player] = nil
	end)

	Log.boot("Integrity", ("IntegrityService watching %d server-only remotes")
		:format(#SERVER_ONLY_REMOTES))
end

return IntegrityService
