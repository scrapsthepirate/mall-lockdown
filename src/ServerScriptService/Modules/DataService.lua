-- ============================================================
-- MALL LOCKDOWN · Persistence
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  DataService
--
-- Cash persistence with a session lock that actually RELEASES.
--
-- WHAT IT DOES:
--   * Loads player data on join, creates the "Cash" leaderstat
--   * Autosaves every Config.AUTOSAVE_INTERVAL
--   * Saves on leave AND on server shutdown (BindToClose)
--   * SESSION LOCK: a live server holds a lock on each player's data so
--     the same account joining twice can't dupe or clobber. The lock is
--     EXPLICITLY RELEASED on leave/shutdown, and refreshed by a heartbeat
--     while the player is online (even when idle).
--   * VOLATILE RECOVERY: if the lock can't be taken in time we let the
--     player play on memory-only data, keep retrying in the background,
--     and MERGE their earnings into the real save once it frees.
--   * STUDIO SAFETY: without "Enable Studio API access" DataStores fail;
--     we detect that and run memory-only with ONE warning.
--
-- ── WHY THE OLD VERSION ALWAYS SAID "VOLATILE" ON REJOIN ──
-- The leave-save wrote SessionId + LockTime instead of clearing them, so
-- the lock stayed "fresh" for LOCK_TTL (120s) after you disconnected. The
-- rejoin retry loop only ever waited 1.5+3+4.5+6+7.5 = 22.5s total, which
-- can NEVER outlast a 120s lock. Rejoining inside two minutes was a
-- guaranteed volatile session. In Studio it was every single time, since
-- each Play session generates a fresh sessionId GUID and the previous
-- (dead) run's lock still looked like a live foreign server.
--
-- EXPLOIT POSTURE: there is NO remote that touches cash. The client
-- cannot ask for, set, or even imply a cash amount. Cash changes only
-- here, server-side. Extend the same rule to every future currency.
-- ============================================================

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Gear = require(Shared:WaitForChild("Gear"))

local KEY_PREFIX = "player_"
-- Receipts kept per profile before the oldest are pruned. Roblox only
-- retries a receipt for a short window, so forgetting old ids is safe.
local MAX_RECEIPTS = 200

-- Lock timing. The invariant that matters: a LIVE server must refresh its
-- lock several times inside LOCK_TTL, or a second server could decide the
-- lock is stale and steal a session that's still being played.
--   LOCK_HEARTBEAT (20s) * 3 = 60s = LOCK_TTL  -> two missed beats of margin.
local LOCK_TTL = 60          -- a lock older than this is considered abandoned
local LOCK_HEARTBEAT = 20    -- refresh cadence while online, dirty or not

-- Join-time acquisition. We only need to outlast a CRASHED server's lock,
-- because a clean exit releases immediately. Rather than make the player
-- stare at a loading screen for a full TTL, we try hard for ~25s and then
-- hand them a volatile session so they can play while recovery continues.
local LOAD_ATTEMPTS = 6
local LOAD_BACKOFF = { 1, 2, 4, 6, 6, 6 }  -- 25s total

-- Background recovery for a volatile session.
local RECOVERY_INTERVAL = 15
local RECOVERY_ATTEMPTS = 20  -- ~5 minutes of trying before giving up

local DataService = {}

-- [Player] -> {
--   Data = table, Dirty = bool, Volatile = bool,
--   Loaded = bool, Recovering = bool, Cancelled = bool,
-- }
local sessions = {}
local sessionId = HttpService:GenerateGUID(false) -- unique per server instance

local store = nil
local storeEnabled = false

local function defaultData()
	return {
		Version = 6,          -- v6 adds anti-exploit strike tracking
		Cash = 0,
		LifetimeCash = 0,     -- never decreases; also the "first-timer" detector
		ToolTier = 1,         -- highest owned sledgehammer tier
		Wings = {},           -- [wingId] = true for unlocked mall wings
		Gear = {},            -- [lineId] = owned level (absent = level 1 baseline)
		Stats = {             -- career totals, server-mutated only
			PropsDestroyed = 0,
			CleanGetaways = 0,
		},
		Achievements = {},    -- [achievementId] = true
		Receipts = {},        -- [PurchaseId] = os.time(), for idempotency
		BoostUntil = 0,       -- absolute os.time() a cash boost expires
		BoostMult = 1,        -- the multiplier that boost grants
		DailyStreak = 0,      -- consecutive days claimed, 0 = never
		DailyLastDay = 0,     -- UTC day number of the last claim
		-- v6: anti-exploit escalation. Counts how many times this account
		-- has maxed the suspicion meter. MUST persist — the whole point is
		-- that a second offence is punished harder than the first, and a
		-- session-only counter resets the moment they rejoin.
		IntegrityStrikes = 0,
		IntegrityBannedUntil = 0, -- absolute os.time(); 0 = not banned
	}
end

-- ---------------------------------------------------------
-- Internals
-- ---------------------------------------------------------

local function keyFor(player)
	return KEY_PREFIX .. player.UserId
end

-- Bring any older/partial save up to the current schema. Runs on real
-- loads AND on merged recoveries, so there's exactly one migration path.
local function normalize(data)
	for key, value in pairs(defaultData()) do
		if data[key] == nil then
			data[key] = value
		end
	end
	if typeof(data.Stats) ~= "table" then data.Stats = {} end
	data.Stats.PropsDestroyed = data.Stats.PropsDestroyed or 0
	data.Stats.CleanGetaways = data.Stats.CleanGetaways or 0
	if typeof(data.Wings) ~= "table" then data.Wings = {} end
	if typeof(data.Achievements) ~= "table" then data.Achievements = {} end
	-- Purchase receipts. Pruned to the most recent MAX_RECEIPTS because a
	-- whale could otherwise accumulate thousands of ids and bloat the
	-- profile past the DataStore size limit. Roblox only ever retries a
	-- receipt for a short window, so old ids are safe to forget.
	if typeof(data.Receipts) ~= "table" then data.Receipts = {} end
	-- Timed boost. Stored as an ABSOLUTE timestamp, never a countdown:
	-- a countdown would pause when the player logs off, so buying a
	-- 15-minute boost and rejoining later would silently hand out extra
	-- time. Absolute expiry means the clock runs in the real world.
	data.BoostUntil = math.max(0, tonumber(data.BoostUntil) or 0)
	data.BoostMult = math.clamp(tonumber(data.BoostMult) or 1, 1, 5)
	data.DailyStreak = math.clamp(math.floor(tonumber(data.DailyStreak) or 0), 0, 7)
	data.DailyLastDay = math.max(0, math.floor(tonumber(data.DailyLastDay) or 0))
	do
		local ids = {}
		for id, when in pairs(data.Receipts) do
			if type(when) == "number" then table.insert(ids, { Id = id, When = when }) end
		end
		if #ids > MAX_RECEIPTS then
			table.sort(ids, function(a, b) return a.When > b.When end)
			local kept = {}
			for i = 1, MAX_RECEIPTS do kept[ids[i].Id] = ids[i].When end
			data.Receipts = kept
		end
	end
	-- v3 -> v4: pre-Gear profiles simply have no Gear table. An absent
	-- line reads as level 1 (the free baseline), so old saves are already
	-- correct and nothing needs to be granted retroactively.
	if typeof(data.Gear) ~= "table" then data.Gear = {} end
	for lineId, level in pairs(data.Gear) do
		local maxLevel = Gear.MaxFor(lineId)
		if typeof(level) ~= "number" or maxLevel <= 1 then
			data.Gear[lineId] = nil -- unknown/renamed line: drop it, don't crash
		else
			data.Gear[lineId] = math.clamp(math.floor(level), 1, maxLevel)
		end
	end
	data.Cash = math.max(0, math.floor(tonumber(data.Cash) or 0))
	data.LifetimeCash = math.max(0, math.floor(tonumber(data.LifetimeCash) or 0))
	data.ToolTier = math.max(1, math.floor(tonumber(data.ToolTier) or 1))
	-- v6 fields. Old saves simply arrive with no strikes, which is the
	-- correct default for an account that predates the system.
	data.IntegrityStrikes = math.max(0, math.floor(tonumber(data.IntegrityStrikes) or 0))
	data.IntegrityBannedUntil = math.max(0, tonumber(data.IntegrityBannedUntil) or 0)

	data.Version = math.max(data.Version or 1, 6)
	return data
end

-- Is this lock somebody else's, and still being actively refreshed?
local function lockedByOther(old, now)
	return old ~= nil
		and old.SessionId ~= nil
		and old.SessionId ~= sessionId
		and (now - (old.LockTime or 0)) < LOCK_TTL
end

-- ONE attempt to take the lock. Returns:
--   data          -> acquired, authoritative
--   nil, "locked" -> a live foreign server holds it (retry later)
--   nil, "error"  -> DataStore threw (retry later)
local function tryAcquire(player)
	local now = os.time()
	local success, result = pcall(function()
		return store:UpdateAsync(keyFor(player), function(old)
			-- Returning nil CANCELS the write, so a held lock is never
			-- overwritten. The caller distinguishes the two cases below.
			if lockedByOther(old, now) then
				return nil
			end
			local data = normalize(old or defaultData())
			data.SessionId = sessionId
			data.LockTime = now
			return data
		end)
	end)

	if not success then
		warn(("[MallLockdown] DataStore load error for %s: %s"):format(player.Name, tostring(result)))
		return nil, "error"
	end
	if result and result.SessionId == sessionId then
		return result
	end
	return nil, "locked"
end

local function acquireWithRetry(player)
	if not storeEnabled then return nil, "disabled" end

	local lastReason = "locked"
	for attempt = 1, LOAD_ATTEMPTS do
		if not player.Parent then return nil, "left" end

		local data, reason = tryAcquire(player)
		if data then
			if attempt > 1 then
				Log.verbose("Data", ("Session lock acquired for %s on attempt %d."):format(player.Name, attempt))
			end
			return data
		end
		lastReason = reason

		if attempt < LOAD_ATTEMPTS then
			task.wait(LOAD_BACKOFF[attempt] or 6)
		end
	end
	return nil, lastReason
end

-- Release is the half the old code was missing. Clearing SessionId means
-- the next server takes the lock on its FIRST attempt instead of waiting
-- out a TTL for a session that is already over.
local function saveData(player, closing)
	local session = sessions[player]
	if not session or session.Volatile or not storeEnabled then return end
	if not session.Dirty and not closing then return end

	local now = os.time()
	local payload = session.Data

	local success, result = pcall(function()
		return store:UpdateAsync(keyFor(player), function(old)
			if lockedByOther(old, now) then
				return nil -- lost the lock; refuse to clobber newer data
			end
			if closing then
				payload.SessionId = nil  -- RELEASE
				payload.LockTime = 0
			else
				payload.SessionId = sessionId
				payload.LockTime = now
			end
			return payload
		end)
	end)

	if success and result ~= nil then
		session.Dirty = false
		return true
	elseif not success then
		warn(("[MallLockdown] DataStore save failed for %s: %s"):format(player.Name, tostring(result)))
	end
	return false
end

-- Keep an ONLINE player's lock warm even when nothing changed. The old
-- build refreshed the lock only inside a dirty save, so an idle player's
-- lock silently expired after the TTL and became stealable mid-session.
local function heartbeatLock(player)
	local session = sessions[player]
	if not session or session.Volatile or not storeEnabled then return end
	if session.Dirty then return end -- a real save is about to refresh it anyway

	local now = os.time()
	pcall(function()
		store:UpdateAsync(keyFor(player), function(old)
			if lockedByOther(old, now) then return nil end
			local data = old or session.Data
			data.SessionId = sessionId
			data.LockTime = now
			return data
		end)
	end)
end

local function ensureLeaderstats(player)
	local leaderstats = player:FindFirstChild("leaderstats")
	if not leaderstats then
		leaderstats = Instance.new("Folder")
		leaderstats.Name = "leaderstats"
		leaderstats.Parent = player
	end
	local cashValue = leaderstats:FindFirstChild("Cash")
	if not cashValue then
		cashValue = Instance.new("IntValue")
		cashValue.Name = "Cash"
		cashValue.Value = 0
		cashValue.Parent = leaderstats
	end
	return cashValue
end

local function updateCashLeaderstat(player)
	local session = sessions[player]
	if not session then return end
	local leaderstats = player:FindFirstChild("leaderstats")
	local cash = leaderstats and leaderstats:FindFirstChild("Cash")
	if cash then
		cash.Value = session.Data.Cash
	end
end

-- Fold what the player earned during a volatile session into the real
-- save. Additive for currency/stats, union for unlocks, max for tier —
-- so recovery can only ever restore progress, never delete it.
local function mergeVolatileInto(real, volatile)
	real = normalize(real)

	real.Cash += math.max(0, volatile.Cash or 0)
	real.LifetimeCash += math.max(0, volatile.LifetimeCash or 0)
	real.ToolTier = math.max(real.ToolTier or 1, volatile.ToolTier or 1)

	for wingId, owned in pairs(volatile.Wings or {}) do
		if owned then real.Wings[wingId] = true end
	end
	-- Gear takes the HIGHER of the two, same rule as ToolTier: a recovery
	-- must never revoke a level the player paid for in either timeline.
	-- Receipts are a UNION: forgetting one during recovery would let the
	-- same purchase be granted a second time.
	-- Keep whichever boost runs longer; recovery must never shorten
	-- something the player paid for.
	-- Daily streak: keep the FURTHEST progress. A recovery must never
	-- reset a streak the player actually earned.
	if (tonumber(volatile.DailyLastDay) or 0) > (tonumber(real.DailyLastDay) or 0) then
		real.DailyLastDay = volatile.DailyLastDay
		real.DailyStreak = volatile.DailyStreak
	end
	-- Strikes take the HIGHER of the two, always. A volatile session must
	-- never be able to launder away a strike earned in the real profile.
	real.IntegrityStrikes = math.max(tonumber(real.IntegrityStrikes) or 0,
		tonumber(volatile.IntegrityStrikes) or 0)
	real.IntegrityBannedUntil = math.max(tonumber(real.IntegrityBannedUntil) or 0,
		tonumber(volatile.IntegrityBannedUntil) or 0)
	real.BoostUntil = math.max(tonumber(real.BoostUntil) or 0, tonumber(volatile.BoostUntil) or 0)
	real.BoostMult = math.max(tonumber(real.BoostMult) or 1, tonumber(volatile.BoostMult) or 1)
	if typeof(real.Receipts) ~= "table" then real.Receipts = {} end
	for id, when in pairs(volatile.Receipts or {}) do
		if real.Receipts[id] == nil then real.Receipts[id] = when end
	end
	if typeof(real.Gear) ~= "table" then real.Gear = {} end
	for lineId, level in pairs(volatile.Gear or {}) do
		if type(level) == "number" then
			real.Gear[lineId] = math.max(real.Gear[lineId] or 1, level)
		end
	end
	for achievementId, owned in pairs(volatile.Achievements or {}) do
		if owned then real.Achievements[achievementId] = true end
	end
	for statName, amount in pairs(volatile.Stats or {}) do
		if type(amount) == "number" then
			real.Stats[statName] = (real.Stats[statName] or 0) + amount
		end
	end
	return real
end

-- A volatile session isn't a life sentence. Keep knocking; when the lock
-- frees, adopt the real profile and re-apply everything earned meanwhile.
local function startRecovery(player)
	local session = sessions[player]
	if not session or session.Recovering or not storeEnabled then return end
	session.Recovering = true

	task.spawn(function()
		for _ = 1, RECOVERY_ATTEMPTS do
			task.wait(RECOVERY_INTERVAL)

			local current = sessions[player]
			if not current or current.Cancelled or not current.Volatile then return end
			if not player.Parent then return end

			local real = tryAcquire(player)
			if real then
				local merged = mergeVolatileInto(real, current.Data)
				current.Data = merged
				current.Volatile = false
				current.Dirty = true
				updateCashLeaderstat(player)
				saveData(player, false)
				Log.event("Data", ("Recovered %s's saved profile — volatile progress merged (Cash $%d)."):format(
					player.Name, merged.Cash))
				return
			end
		end

		local current = sessions[player]
		if current and current.Volatile and not current.Cancelled then
			warn(("[MallLockdown] Gave up reclaiming %s's save. This session stays memory-only."):format(player.Name))
		end
	end)
end

local function onPlayerAdded(player)
	-- Show the leaderboard entry immediately; the real value lands the
	-- moment the profile resolves. Nobody stares at a missing stat.
	ensureLeaderstats(player)

	local data, reason = acquireWithRetry(player)

	-- They disconnected while we were loading: never create a session
	-- (and never write) for a player who is already gone.
	if not player.Parent then return end

	if data then
		sessions[player] = {
			Data = normalize(data), Dirty = false, Volatile = false,
			Loaded = true, Recovering = false, Cancelled = false,
		}
	else
		-- Keep them playing (memory-only) rather than kicking, but NEVER
		-- save over their real data with this fresh state.
		sessions[player] = {
			Data = normalize(defaultData()), Dirty = false, Volatile = true,
			Loaded = true, Recovering = false, Cancelled = false,
		}
		if storeEnabled then
			if reason == "locked" then
				warn(("[MallLockdown] %s's save is still locked by a previous session — playing VOLATILE while recovery retries in the background."):format(player.Name))
			else
				warn(("[MallLockdown] Load failed for %s (%s) — playing VOLATILE while recovery retries in the background."):format(player.Name, tostring(reason)))
			end
			startRecovery(player)
		end
	end

	updateCashLeaderstat(player)
end

local function onPlayerRemoving(player)
	local session = sessions[player]
	if session then
		session.Cancelled = true -- stop any in-flight recovery loop
	end
	saveData(player, true)       -- final save RELEASES the lock
	sessions[player] = nil
end

-- ---------------------------------------------------------
-- Public API
-- ---------------------------------------------------------

function DataService.Get(player)
	local session = sessions[player]
	return session and session.Data or nil
end

function DataService.GetCash(player)
	local session = sessions[player]
	return session and session.Data.Cash or 0
end

-- True while this player's progress is memory-only (lock never acquired).
function DataService.IsVolatile(player)
	local session = sessions[player]
	return session ~= nil and session.Volatile == true
end

-- Convenience for callers that must not act on a half-loaded profile.
function DataService.WaitForSession(player, timeout)
	local deadline = os.clock() + (timeout or 30)
	while player.Parent and not sessions[player] and os.clock() < deadline do
		task.wait(0.1)
	end
	return sessions[player] and sessions[player].Data or nil
end

-- THE ONLY ways cash changes. Server-side callers only.
-- Cash is the one value worth corrupting, so it gets belt-and-braces
-- validation even though no remote can reach it. A NaN or inf slipping in
-- from ANY server-side bug would persist to the DataStore and be
-- unrecoverable — `nan ~= nan`, so it poisons every later comparison and
-- the number displays as "nan" forever.
local MAX_CASH = 1e12

local function sanitizeAmount(amount, label)
	if type(amount) ~= "number" then
		warn(("[MallLockdown] %s got a non-number (%s) — ignored."):format(label, typeof(amount)))
		return nil
	end
	if amount ~= amount then -- NaN is the only value not equal to itself
		warn(("[MallLockdown] %s got NaN — ignored."):format(label))
		return nil
	end
	if amount == math.huge or amount == -math.huge then
		warn(("[MallLockdown] %s got infinity — ignored."):format(label))
		return nil
	end
	return math.floor(amount)
end

function DataService.AddCash(player, amount)
	local session = sessions[player]
	if not session then return 0 end

	amount = sanitizeAmount(amount, "AddCash")
	if not amount then return session.Data.Cash end

	-- Clamped at both ends: never negative, never past a value that would
	-- lose integer precision in a double.
	session.Data.Cash = math.clamp(session.Data.Cash + amount, 0, MAX_CASH)
	if amount > 0 then
		session.Data.LifetimeCash = math.clamp(session.Data.LifetimeCash + amount, 0, MAX_CASH)
	end
	session.Dirty = true
	updateCashLeaderstat(player)
	return session.Data.Cash
end

-- Validated spending (shop, wing gates). Returns true only if paid.
function DataService.SpendCash(player, amount)
	local session = sessions[player]
	if not session then return false end

	amount = sanitizeAmount(amount, "SpendCash")
	if not amount then return false end

	-- A NEGATIVE amount would pass the affordability check below and then
	-- ADD money via the subtraction. Nothing currently passes a negative
	-- cost, but "no caller does this today" is not a security guarantee —
	-- one future free-item priced at -100 would mint cash.
	if amount < 0 then
		warn("[MallLockdown] SpendCash got a negative amount — refused.")
		return false
	end
	if amount == 0 then return true end -- free is fine, just a no-op

	if session.Data.Cash < amount then return false end

	session.Data.Cash = math.max(0, session.Data.Cash - amount)
	session.Dirty = true
	updateCashLeaderstat(player)
	return true
end

-- External systems mutate session fields (Wings, ToolTier) through
-- these helpers so the autosave knows the data changed.
function DataService.MarkDirty(player)
	local session = sessions[player]
	if session then session.Dirty = true end
end

function DataService.GetToolTier(player)
	local session = sessions[player]
	return (session and session.Data.ToolTier) or 1
end

function DataService.SetToolTier(player, tier)
	local session = sessions[player]
	if session then
		session.Data.ToolTier = tier
		session.Dirty = true
	end
end

-- Gear ladder. Absent line = level 1 baseline, so every gameplay caller
-- can read a value without first checking whether anything was bought.
function DataService.GetGearLevel(player, lineId)
	local session = sessions[player]
	if not session then return 1 end
	local level = session.Data.Gear and session.Data.Gear[lineId]
	return math.clamp(math.floor(tonumber(level) or 1), 1, Gear.MaxFor(lineId))
end

function DataService.SetGearLevel(player, lineId, level)
	local session = sessions[player]
	if not session then return false end
	if typeof(session.Data.Gear) ~= "table" then session.Data.Gear = {} end
	session.Data.Gear[lineId] = math.clamp(math.floor(level), 1, Gear.MaxFor(lineId))
	session.Dirty = true
	return true
end

-- Snapshot for the client UI: every line, whether bought or not.
function DataService.GetGearSnapshot(player)
	local snapshot = {}
	for _, lineId in ipairs(Gear.Order) do
		snapshot[lineId] = DataService.GetGearLevel(player, lineId)
	end
	return snapshot
end

-- Purchase receipts. MonetizationService uses these to make
-- ProcessReceipt idempotent: Roblox can legitimately call it more than
-- once for the same purchase, and without a persisted record the player
-- would be granted the item repeatedly for one payment.
-- Timed cash boost. Returns 1 when inactive so callers can multiply
-- unconditionally without branching.
-- ── DAILY LOGIN STREAK ──
-- Measured in whole UTC DAYS, not elapsed seconds.
--
-- Using "24 hours since last claim" is the classic mistake: it punishes
-- a player who logs in at 8pm then 7pm the next evening, because only 23
-- hours passed. Calendar days match how players actually think about
-- "daily", and UTC keeps it consistent regardless of timezone travel.
local function utcDayNumber(timestamp)
	return math.floor((timestamp or os.time()) / 86400)
end

DataService.UtcDayNumber = utcDayNumber

-- Returns canClaim, streakDay.
-- streakDay is the day the player would be claiming (1..7).
function DataService.GetDailyState(player)
	local session = sessions[player]
	if not session then return false, 1 end
	local today = utcDayNumber()
	local lastDay = tonumber(session.Data.DailyLastDay) or 0
	local streak = math.clamp(math.floor(tonumber(session.Data.DailyStreak) or 0), 0, 7)

	if lastDay == today then
		-- Already claimed today. Show what they got, not what's next.
		return false, math.max(1, streak)
	end

	local nextDay
	if lastDay == today - 1 then
		nextDay = streak + 1          -- consecutive: continue the streak
		if nextDay > 7 then nextDay = 1 end -- completed a week, loop
	else
		nextDay = 1                   -- missed a day (or first ever)
	end
	return true, nextDay
end

-- Commits the claim. Returns the day claimed, or nil if not eligible.
-- Server-only: no remote reaches this.
function DataService.CommitDailyClaim(player)
	local session = sessions[player]
	if not session then return nil end
	local canClaim, day = DataService.GetDailyState(player)
	if not canClaim then return nil end

	session.Data.DailyStreak = day
	session.Data.DailyLastDay = utcDayNumber()
	session.Dirty = true
	return day
end

-- Seconds until the next claim unlocks, for the UI countdown.
function DataService.SecondsUntilNextDaily(player)
	local session = sessions[player]
	if not session then return 0 end
	local canClaim = DataService.GetDailyState(player)
	if canClaim then return 0 end
	local nextMidnight = (utcDayNumber() + 1) * 86400
	return math.max(0, nextMidnight - os.time())
end

function DataService.GetBoostMultiplier(player)
	local session = sessions[player]
	if not session then return 1 end
	local until_ = tonumber(session.Data.BoostUntil) or 0
	if until_ <= os.time() then return 1 end
	return math.clamp(tonumber(session.Data.BoostMult) or 1, 1, 5)
end

function DataService.GetBoostRemaining(player)
	local session = sessions[player]
	if not session then return 0 end
	return math.max(0, (tonumber(session.Data.BoostUntil) or 0) - os.time())
end

-- Buying a boost while one is active EXTENDS it rather than replacing
-- it, so a player can never lose time they paid for. If the new boost is
-- stronger, the multiplier upgrades too.
function DataService.GrantBoost(player, multiplier, seconds)
	local session = sessions[player]
	if not session then return false end
	multiplier = math.clamp(tonumber(multiplier) or 1, 1, 5)
	seconds = math.max(0, math.floor(tonumber(seconds) or 0))
	if seconds <= 0 then return false end

	local now = os.time()

	-- ORDER MATTERS. Read the CURRENT effective multiplier BEFORE touching
	-- BoostUntil. The old code assigned BoostUntil first and then called
	-- GetBoostMultiplier, which re-reads BoostUntil — so an EXPIRED boost
	-- had just been made "active" again by the line above, and its stale
	-- multiplier got carried into the new one. A player whose 1.5x had
	-- long run out would get 1.5x from a 1.2x purchase, forever, because
	-- each grant re-seeded the stale value.
	local activeMult = DataService.GetBoostMultiplier(player)

	local current = math.max(now, tonumber(session.Data.BoostUntil) or 0)
	session.Data.BoostUntil = current + seconds
	-- Stacking rule: TIME always adds (never lose what you paid for), and
	-- the multiplier takes the better of the two rather than averaging.
	session.Data.BoostMult = math.max(multiplier, activeMult)
	session.Dirty = true
	return true
end

-- ---------------------------------------------------------
-- Anti-exploit strikes (see IntegrityService)
-- ---------------------------------------------------------
function DataService.GetIntegrityStrikes(player)
	local session = sessions[player]
	if not session then return 0 end
	return tonumber(session.Data.IntegrityStrikes) or 0
end

-- Returns the NEW strike count. Marks dirty so it survives the session
-- even if the player is removed immediately afterwards.
function DataService.AddIntegrityStrike(player)
	local session = sessions[player]
	if not session then return 0 end
	local next_ = (tonumber(session.Data.IntegrityStrikes) or 0) + 1
	session.Data.IntegrityStrikes = next_
	session.Dirty = true
	return next_
end

-- 0 = not banned. Otherwise an absolute os.time() the ban lifts at.
function DataService.GetIntegrityBanUntil(player)
	local session = sessions[player]
	if not session then return 0 end
	return tonumber(session.Data.IntegrityBannedUntil) or 0
end

function DataService.SetIntegrityBan(player, seconds)
	local session = sessions[player]
	if not session then return false end
	session.Data.IntegrityBannedUntil = os.time() + math.max(0, math.floor(seconds or 0))
	session.Dirty = true
	return true
end

function DataService.HasReceipt(player, purchaseId)
	local session = sessions[player]
	if not session or purchaseId == nil then return false end
	if typeof(session.Data.Receipts) ~= "table" then return false end
	return session.Data.Receipts[tostring(purchaseId)] ~= nil
end

function DataService.RecordReceipt(player, purchaseId)
	local session = sessions[player]
	if not session or purchaseId == nil then return false end
	if typeof(session.Data.Receipts) ~= "table" then session.Data.Receipts = {} end
	session.Data.Receipts[tostring(purchaseId)] = os.time()
	session.Dirty = true
	return true
end

function DataService.HasWing(player, wingId)
	local session = sessions[player]
	return session ~= nil and session.Data.Wings ~= nil and session.Data.Wings[wingId] == true
end

function DataService.UnlockWing(player, wingId)
	local session = sessions[player]
	if session then
		session.Data.Wings[wingId] = true
		session.Dirty = true
	end
end

-- Persistent milestone helpers. AchievementService is the only caller;
-- no remote exposes these mutations to a client.
function DataService.GetStats(player)
	local session = sessions[player]
	if not session then return { PropsDestroyed = 0, CleanGetaways = 0 } end
	return session.Data.Stats
end

function DataService.AddStat(player, statName, amount)
	local session = sessions[player]
	if not session or typeof(statName) ~= "string" then return 0 end
	amount = math.max(0, math.floor(amount or 0))
	session.Data.Stats[statName] = (session.Data.Stats[statName] or 0) + amount
	session.Dirty = true
	return session.Data.Stats[statName]
end

function DataService.HasAchievement(player, achievementId)
	local session = sessions[player]
	return session ~= nil and session.Data.Achievements[achievementId] == true
end

function DataService.UnlockAchievement(player, achievementId)
	local session = sessions[player]
	if not session or session.Data.Achievements[achievementId] then return false end
	session.Data.Achievements[achievementId] = true
	session.Dirty = true
	return true
end

function DataService.GetAchievementSnapshot(player)
	local session = sessions[player]
	if not session then
		return { Unlocked = {}, Stats = { PropsDestroyed = 0, CleanGetaways = 0 }, LifetimeCash = 0 }
	end
	local unlocked = {}
	for id, value in pairs(session.Data.Achievements) do
		if value then unlocked[id] = true end
	end
	return {
		Unlocked = unlocked,
		Stats = {
			PropsDestroyed = session.Data.Stats.PropsDestroyed or 0,
			CleanGetaways = session.Data.Stats.CleanGetaways or 0,
		},
		LifetimeCash = session.Data.LifetimeCash or 0,
	}
end

-- ---------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------

function DataService.Init()
	local ok = pcall(function()
		store = DataStoreService:GetDataStore(Config.DATASTORE_NAME)
	end)
	if ok then
		-- Probe: GetDataStore succeeds even in locked-down Studio; calls don't.
		storeEnabled = pcall(function() return store:GetAsync("mallheist_probe") end)
	end
	if not storeEnabled then
		warn("[MallLockdown] DataStores unavailable (Studio without API access?) — running MEMORY-ONLY, nothing will save. Enable: Game Settings → Security → Enable Studio Access to API Services.")
	end

	Players.PlayerAdded:Connect(function(player)
		task.spawn(onPlayerAdded, player)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(onPlayerAdded, player)
	end

	Players.PlayerRemoving:Connect(onPlayerRemoving)

	-- Shutdown: release every lock in PARALLEL and wait for them. Serial
	-- saves can blow past Roblox's shutdown budget on a full server and
	-- leave the last players' locks stuck until they age out.
	game:BindToClose(function()
		local pending = 0
		for _, player in ipairs(Players:GetPlayers()) do
			pending += 1
			task.spawn(function()
				pcall(saveData, player, true) -- one bad save can't block the rest
				pending -= 1
			end)
		end
		local deadline = os.clock() + 25
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)

	-- Both loops below snapshot the player list before yielding. saveData
	-- and heartbeatLock yield on UpdateAsync, and a player leaving during
	-- that yield sets sessions[player] = nil — mutating a table mid-pairs()
	-- traversal is undefined behavior in Lua. Snapshot, then re-check.
	local function activeSessionPlayers()
		local list = {}
		for player in pairs(sessions) do
			table.insert(list, player)
		end
		return list
	end

	-- Autosave: persists dirty profiles.
	task.spawn(function()
		while true do
			task.wait(Config.AUTOSAVE_INTERVAL)
			for _, player in ipairs(activeSessionPlayers()) do
				if sessions[player] then
					saveData(player, false)
				end
			end
		end
	end)

	-- Lock heartbeat: keeps ONLINE sessions un-stealable while idle.
	task.spawn(function()
		while true do
			task.wait(LOCK_HEARTBEAT)
			for _, player in ipairs(activeSessionPlayers()) do
				if sessions[player] then
					heartbeatLock(player)
				end
			end
		end
	end)

	Log.boot("Data", "DataService ready" .. (storeEnabled and "" or " (memory-only)"))
end

return DataService
