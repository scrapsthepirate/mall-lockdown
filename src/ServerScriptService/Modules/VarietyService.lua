-- ============================================================
-- MALL HEIST · Run variety (prop slots + nightly modifiers)
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  VarietyService
--
-- The answer to "every run feels the same".
--
-- PROP SLOTS: builders place thin marker parts tagged "PropSlot".
-- At every run reset, each slot asks the central PropModels catalog
-- for a Hub prop and an actual MODEL lands there (ATM, arcade cabinet,
-- jewelry case...). PropModels owns its builder, loot, HP, alarm, and odds.
-- Each prop uses an invisible "Body" hitbox
-- with real "Decoration" geometry on it. Auto-fragmentation
-- still does the chunk work; the decoration convention still
-- hides/restore the visuals. Hand-tagged static props in the
-- map are untouched and respawn normally between runs.
--
-- NIGHTLY MODIFIERS: one rolled per run, bannered at run start
-- and pinned under the HUD alarm bar all run. Multipliers are
-- read by LootService (loot values) and HeistService (alarm).
--
-- Only nightly modifiers live here. Prop tuning lives exclusively in PropModels.
-- ============================================================

local CollectionService = game:GetService("CollectionService")

local Modules = script.Parent
local PropModels = require(Modules:WaitForChild("PropModels"))
local Log = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Log"))

local VarietyService = {
	-- read by LootService + HeistService every run:
	LootMult = 1,
	AlarmMult = 1,
	ModifierName = nil,   -- "RICH PICKINGS" or nil
	ModifierBanner = nil, -- ready-to-show banner line or nil
	ModifierRoll = 0,     -- increments EVERY reroll, even same modifier twice
}

local TAG = "PropSlot"
local rng = Random.new()

-- ---------------------------------------------------------
-- Modifier pool (roll one per run)
-- ---------------------------------------------------------
local MODIFIERS = {
	{ Id = "none", Banner = nil, Weight = 4, LootMult = 1, AlarmMult = 1 },
	{ Id = "rich", Name = "RICH PICKINGS", Desc = "the registers are full tonight (+30% loot)",
		Weight = 2.5, LootMult = 1.3, AlarmMult = 1 },
	{ Id = "heavy", Name = "HEAVY SECURITY", Desc = "touchy sensors (+35% alarm)",
		Weight = 2.5, LootMult = 1, AlarmMult = 1.35 },
	{ Id = "quiet", Name = "SKELETON CREW", Desc = "quiet guards (-25% alarm), slim pickings (-15% loot)",
		Weight = 1.5, LootMult = 0.85, AlarmMult = 0.75 },
	{ Id = "blackfriday", Name = "BLACK FRIDAY", Desc = "+50% loot and +50% alarm. Good luck.",
		Weight = 1, LootMult = 1.5, AlarmMult = 1.5 },
}

-- ---------------------------------------------------------
-- Internals
-- ---------------------------------------------------------
local spawned = {} -- everything this run put down (props + scenery)

local function pickWeighted(pool)
	local total = 0
	for _, entry in ipairs(pool) do
		total += entry.Weight
	end
	local pick = rng:NextNumber() * total
	for _, entry in ipairs(pool) do
		pick -= entry.Weight
		if pick <= 0 then
			return entry
		end
	end
	return pool[#pool]
end

local function runPropsFolder()
	local folder = workspace:FindFirstChild("RunProps")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "RunProps"
		folder.Parent = workspace
	end
	return folder
end

local function clearSpawned()
	for _, inst in ipairs(spawned) do
		if inst.Parent then
			inst:Destroy()
		end
	end
	table.clear(spawned)
end

local function normalizeSlot(slot)
	-- markers exist for the builder, not the game: invisible + inert
	slot.Transparency = 1
	slot.CanCollide = false
	slot.CanQuery = false
	slot.CanTouch = false
end

-- ---------------------------------------------------------
-- Public API
-- ---------------------------------------------------------

-- Called by HeistService at every run reset (and once at boot).
function VarietyService.RerollMall()
	clearSpawned()
	-- A string alone is not a run identity: RICH PICKINGS can roll
	-- twice in a row and still deserves its big "new night" banner.
	VarietyService.ModifierRoll += 1

	local modifier = pickWeighted(MODIFIERS)
	VarietyService.LootMult = modifier.LootMult
	VarietyService.AlarmMult = modifier.AlarmMult
	VarietyService.ModifierName = modifier.Name
	VarietyService.ModifierBanner = modifier.Name
		and ("%s — %s"):format(modifier.Name, modifier.Desc)
		or nil

	local parent = runPropsFolder()
	local propCount = 0
	for _, slot in ipairs(CollectionService:GetTagged(TAG)) do
		if slot:IsA("BasePart") then
			normalizeSlot(slot)
			-- Contract: the slot's TOP face is where the prop stands;
			-- its facing controls the prop facing. All prop identity/stats
			-- live in PropModels; Variety only asks for a Hub roll.
			local baseCF = slot.CFrame * CFrame.new(0, slot.Size.Y / 2, 0)
			local propId = PropModels.PickHubId(rng)
			local definition = PropModels.GetDefinition(propId)
			local model = PropModels.SpawnHubProp(propId, baseCF, parent)
			if model then
				table.insert(spawned, model)
				if definition and not definition.Scenery then propCount += 1 end
			end
			-- Empty hub entry intentionally leaves the slot bare this run.
		end
	end

	Log.verbose("Variety", ("Mall rerolled: %d slot props, modifier: %s"):format(
		propCount, VarietyService.ModifierName or "plain night"))
end

function VarietyService.Init()
	for _, slot in ipairs(CollectionService:GetTagged(TAG)) do
		if slot:IsA("BasePart") then
			normalizeSlot(slot)
		end
	end
	VarietyService.RerollMall()
	Log.boot("Variety", "VarietyService ready (prop slots + nightly modifiers)")
end

return VarietyService
