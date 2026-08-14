-- ============================================================
-- MALL LOCKDOWN · Optional heist contracts
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  ContractService
--
-- One optional job per player per run. Progress advances only from
-- server-confirmed depth and destruction events; bonuses are paid by
-- HeistService only after a completed clean extraction.
-- ============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Contracts = require(Shared:WaitForChild("Contracts"))

local ContractService = {}

local rng = Random.new()
local active = {} -- [Player] = { Definition, Progress, Completed, Resolved }

local function chooseContract()
	local total = 0
	for _, id in ipairs(Contracts.Order) do
		total += Contracts.Get(id).Weight or 1
	end
	local roll = rng:NextNumber() * total
	for _, id in ipairs(Contracts.Order) do
		local def = Contracts.Get(id)
		roll -= def.Weight or 1
		if roll <= 0 then return def end
	end
	return Contracts.Get(Contracts.Order[#Contracts.Order])
end

local function stateFor(player)
	return active[player]
end

local function publicState(state)
	if not state then return nil end
	local def = state.Definition
	return {
		Id = def.Id,
		Title = def.Title,
		Description = def.Description,
		Progress = state.Progress,
		Target = def.Target,
		Bonus = def.Bonus,
		Completed = state.Completed,
		Resolved = state.Resolved,
	}
end

local function clampProgress(state)
	state.Progress = math.clamp(state.Progress, 0, state.Definition.Target)
	state.Completed = state.Progress >= state.Definition.Target
end

function ContractService.StartRun()
	for _, player in ipairs(Players:GetPlayers()) do
		active[player] = {
			Definition = chooseContract(),
			Progress = 0,
			Completed = false,
			Resolved = false,
		}
	end
end

function ContractService.StartForPlayer(player)
	active[player] = {
		Definition = chooseContract(),
		Progress = 0,
		Completed = false,
		Resolved = false,
	}
end

function ContractService.GetClientState(player)
	return publicState(stateFor(player))
end

-- HeistService calls this while broadcasting personal depth state.
function ContractService.RecordDepth(player, depth)
	local state = stateFor(player)
	if not state or state.Resolved or state.Definition.Kind ~= "Depth" then return false end
	local before = state.Progress
	state.Progress = math.max(state.Progress, math.floor(depth or 0))
	clampProgress(state)
	return state.Progress ~= before
end

-- HeistService calls this ONLY from BreakableService.OnBroken, which
-- means model attributes and hitter identity are already server-proven.
function ContractService.RecordBreak(player, model)
	local state = stateFor(player)
	if not state or state.Resolved or not model then return false end

	local kind = state.Definition.Kind
	local before = state.Progress
	if kind == "Props" then
		state.Progress += 1
	elseif kind == "Electronics" then
		if model:GetAttribute("LootId") == "electronics_store" then
			state.Progress += 1
		end
	elseif kind == "VaultATM" then
		local depth = model:GetAttribute("WingDepth") or 0
		if model:GetAttribute("LootId") == "atm" and depth >= 5 then
			state.Progress = state.Definition.Target
		end
	end
	clampProgress(state)
	return state.Progress ~= before
end

-- Resolve returns a receipt-safe object. It never changes cash; Heist
-- Service adds PaidBonus only after calling this with a clean getaway.
function ContractService.Resolve(player, won)
	local state = stateFor(player)
	if not state then return nil end
	state.Resolved = true
	local def = state.Definition
	local paidBonus = (won and state.Completed) and def.Bonus or 0
	return {
		Id = def.Id,
		Title = def.Title,
		Description = def.Description,
		Progress = state.Progress,
		Target = def.Target,
		Completed = state.Completed,
		Bonus = def.Bonus,
		PaidBonus = paidBonus,
		Failed = not (won and state.Completed),
	}
end

function ContractService.Init()
	Players.PlayerAdded:Connect(ContractService.StartForPlayer)
	Players.PlayerRemoving:Connect(function(player) active[player] = nil end)
	Log.boot("Contracts", "ContractService ready (one optional job per run).")
end

return ContractService
