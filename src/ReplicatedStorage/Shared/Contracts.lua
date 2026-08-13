-- ============================================================
-- MALL LOCKDOWN · Heist contract definitions
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  Contracts
--
-- Data only. ContractService owns all selection, progress validation,
-- and payout. Clients receive presentation-safe state through HeistState.
-- ============================================================

local Contracts = {}

Contracts.Order = {
	"DeepReturn",
	"SmashQuota",
	"CircuitBreaker",
	"VaultJob",
}

Contracts.Definitions = {
	DeepReturn = {
		Id = "DeepReturn",
		Title = "DEEP RETURN",
		Description = "Reach Depth 5, then make it home.",
		Kind = "Depth",
		Target = 5,
		Bonus = 600,
		Weight = 2.0,
	},
	SmashQuota = {
		Id = "SmashQuota",
		Title = "SMASH QUOTA",
		Description = "Destroy 10 props in one run.",
		Kind = "Props",
		Target = 10,
		Bonus = 440,
		Weight = 2.0,
	},
	CircuitBreaker = {
		Id = "CircuitBreaker",
		Title = "CIRCUIT BREAKER",
		Description = "Wreck 3 electronics props.",
		Kind = "Electronics",
		Target = 3,
		Bonus = 560,
		Weight = 1.5,
	},
	VaultJob = {
		Id = "VaultJob",
		Title = "VAULT JOB",
		Description = "Destroy an ATM at Depth 5 or deeper.",
		Kind = "VaultATM",
		Target = 1,
		Bonus = 900,
		Weight = 1.0,
	},
}

function Contracts.Get(id)
	return Contracts.Definitions[id]
end

return Contracts
