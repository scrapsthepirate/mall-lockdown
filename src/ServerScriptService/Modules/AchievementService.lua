-- ============================================================
-- MALL HEIST · Persistent milestones
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  AchievementService
--
-- Server-only authority for achievement unlocks. DataService persists
-- totals/unlocks; this module evaluates actual gameplay events and sends
-- a read-only snapshot to the client for the MILESTONES panel/receipt.
-- ============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local AchievementData = require(Shared:WaitForChild("Achievements"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))

local AchievementService = {}

local snapshotRemote

local function publicDefinition(id)
	local def = AchievementData.Get(id)
	if not def then return nil end
	return {
		Id = id,
		Title = def.Title,
		Description = def.Description,
		Color = def.Color,
	}
end

function AchievementService.SendSnapshot(player)
	if not snapshotRemote or not player.Parent then return end
	snapshotRemote:FireClient(player, DataService.GetAchievementSnapshot(player))
end

-- Returns the presentation-safe definition only when this is a NEW
-- unlock. Repeated calls are harmless and cannot re-award a milestone.
function AchievementService.Award(player, id)
	if not AchievementData.Get(id) then
		warn(("[MallHeist] Unknown achievement id '%s'"):format(tostring(id)))
		return nil
	end
	if not DataService.UnlockAchievement(player, id) then return nil end

	local unlocked = publicDefinition(id)
	AchievementService.SendSnapshot(player)
	Log.event("Achievements", ("%s unlocked milestone: %s"):format(player.Name, unlocked.Title))
	return unlocked
end

function AchievementService.RecordPropDestroyed(player)
	if not player then return nil end
	local total = DataService.AddStat(player, "PropsDestroyed", 1)
	if total >= 100 then
		return AchievementService.Award(player, "Props100")
	end
	return nil
end

function AchievementService.RecordAnnexOwner(player)
	return AchievementService.Award(player, "AnnexOwner")
end

-- Called only after a successful bank. Returns ALL new stamps earned in
-- this one run, so the receipt can make the achievement moment visible.
function AchievementService.RecordCleanGetaway(player, summary)
	DataService.AddStat(player, "CleanGetaways", 1)
	local stats = DataService.GetStats(player)
	local data = DataService.Get(player) or {}
	local newUnlocks = {}

	local function award(id)
		local unlocked = AchievementService.Award(player, id)
		if unlocked then table.insert(newUnlocks, unlocked) end
	end

	award("FirstGetaway")
	if (summary.FurthestDepth or 0) >= 5 then award("Depth5") end
	if (summary.FurthestDepth or 0) >= 10 then award("Depth10") end
	if (summary.FurthestDepth or 0) >= 15 then award("Depth15") end
	if (summary.RoomsReturned or 0) >= 5 then award("LongReturn") end
	if (stats.PropsDestroyed or 0) >= 100 then award("Props100") end
	if (stats.CleanGetaways or 0) >= 10 then award("Getaways10") end
	if (data.LifetimeCash or 0) >= 20000 then award("Lifetime10K") end

	return newUnlocks
end

function AchievementService.Init()
	snapshotRemote = Remotes.Get(Remotes.ACHIEVEMENTS)

	local function syncWhenLoaded(player)
		task.spawn(function()
			while player.Parent and not DataService.Get(player) do task.wait(0.15) end
			if player.Parent then AchievementService.SendSnapshot(player) end
		end)
	end
	Players.PlayerAdded:Connect(syncWhenLoaded)
	for _, player in ipairs(Players:GetPlayers()) do
		syncWhenLoaded(player)
	end

	Log.boot("Achievements", "AchievementService ready (persistent milestones).")
end

return AchievementService
