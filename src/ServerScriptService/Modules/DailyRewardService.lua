-- ============================================================
-- MALL LOCKDOWN · Daily login rewards
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  DailyRewardService
--
-- Grants the daily streak reward. The client can ASK to claim; the
-- server decides whether they're eligible, what day they're on, and
-- exactly what that's worth. Nothing about the reward comes from the
-- client, so there is no "claim day 7 repeatedly" exploit.
--
-- Streak arithmetic lives in DataService (it's persisted state). This
-- module owns only the grant and the messaging.
-- ============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local DailyRewards = require(Shared:WaitForChild("DailyRewards"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))

local DailyRewardService = {}

local c4Service = nil
-- Late-required in Init to avoid a require cycle: MonetizationService
-- owns the boost chip broadcast, and a day-7 boost needs to show up
-- immediately rather than on the next periodic sync.
local monetizationService = nil
local claiming = {} -- re-entrancy guard: the remote can be spammed

local function lifetimeOf(player)
	local snapshot = DataService.GetAchievementSnapshot(player)
	return snapshot and snapshot.LifetimeCash or 0
end

local function sendState(player)
	local canClaim, day = DataService.GetDailyState(player)
	local lifetime = lifetimeOf(player)
	Remotes.Get(Remotes.DAILY_STATE):FireClient(player, {
		CanClaim = canClaim,
		Day = day,
		Week = DailyRewards.Week(lifetime),
		SecondsUntilNext = DataService.SecondsUntilNextDaily(player),
	})
end

DailyRewardService.SendState = sendState

local function onClaim(player)
	if claiming[player] then return end
	claiming[player] = true

	local ok, err = pcall(function()
		if not DataService.Get(player) then return end

		-- Commit FIRST. If we granted before committing, a crash between
		-- the two would let the same day be claimed again.
		local day = DataService.CommitDailyClaim(player)
		if not day then
			sendState(player) -- refresh their (stale) UI
			return
		end

		local contents = DailyRewards.Contents(day, lifetimeOf(player))
		local parts = {}

		if contents.Cash > 0 then
			DataService.AddCash(player, contents.Cash)
			table.insert(parts, ("$%d"):format(contents.Cash))
		end
		if contents.Charges > 0 and c4Service then
			c4Service.AddCharges(player, contents.Charges)
			table.insert(parts, ("%d C4"):format(contents.Charges))
		end
		if contents.BoostSeconds > 0 and contents.BoostMultiplier > 1 then
			DataService.GrantBoost(player, contents.BoostMultiplier, contents.BoostSeconds)
			table.insert(parts, ("%.1fx cash %dm"):format(
				contents.BoostMultiplier, math.floor(contents.BoostSeconds / 60)))
			-- The boost chip is owned by MonetizationService. Without this
			-- push, a day-7 boost stayed invisible until the next 10s
			-- periodic sync — so the reward looked like it did nothing.
			if monetizationService and monetizationService.SendBoostState then
				monetizationService.SendBoostState(player)
			end
		end

		Remotes.Get(Remotes.NOTICE):FireClient(player,
			("%s CLAIMED  ·  %s"):format(contents.Label, table.concat(parts, "  ·  ")))
		Log.event("Daily", ("%s claimed daily day %d"):format(player.Name, day))
		sendState(player)
	end)

	claiming[player] = nil
	if not ok then
		warn(("[MallLockdown] Daily claim failed for %s: %s"):format(player.Name, tostring(err)))
	end
end

function DailyRewardService.Init()
	local ok, result = pcall(function()
		return require(Modules:WaitForChild("C4Service"))
	end)
	if ok then c4Service = result end

	-- Late require (see the declaration above). DailyRewardService inits
	-- AFTER MonetizationService in ServerMain, so this always resolves.
	local okMon, monResult = pcall(function()
		return require(Modules:WaitForChild("MonetizationService"))
	end)
	if okMon then monetizationService = monResult end

	Remotes.Get(Remotes.DAILY_CLAIM).OnServerEvent:Connect(onClaim)

	local function hookPlayer(player)
		task.spawn(function()
			-- Wait for the profile: sending state before it loads would
			-- show "Day 1 available" to someone mid-streak.
			while player.Parent and not DataService.Get(player) do task.wait(0.2) end
			if player.Parent then sendState(player) end
		end)
	end
	Players.PlayerAdded:Connect(hookPlayer)
	for _, player in ipairs(Players:GetPlayers()) do hookPlayer(player) end

	Players.PlayerRemoving:Connect(function(player)
		claiming[player] = nil
	end)

	-- Roll over at UTC midnight without needing a rejoin.
	task.spawn(function()
		while true do
			task.wait(60)
			for _, player in ipairs(Players:GetPlayers()) do
				if DataService.Get(player) then sendState(player) end
			end
		end
	end)

	Log.boot("Daily", "DailyRewardService ready")
end

return DailyRewardService
