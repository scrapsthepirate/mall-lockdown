-- ============================================================
-- MALL HEIST · Step 2: Loot + Cash Loop
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  LootService
--
-- Breakables die -> this turns the corpse into tangible pickups.
--
-- PICKUP MOTION (server-simulated):
--   1. Loot arcs up and out of the impact point.
--   2. It lands at a raycast-found point on the actual floor.
--   3. Once grounded, it slowly magnets toward a nearby player.
--
-- The server owns pathing, range validation, and cash. That gives the
-- "loot bag comes to me" feel without a client being able to vacuum
-- items from across the mall or claim money it never touched.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local LootTables = require(Shared:WaitForChild("LootTables"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local Gear = require(Shared:WaitForChild("Gear"))

local Modules = script.Parent
local BreakableService = require(Modules:WaitForChild("BreakableService"))
local DataService = require(Modules:WaitForChild("DataService"))
local integrityService = require(Modules:WaitForChild("IntegrityService"))
local VarietyService = require(Modules:WaitForChild("VarietyService"))

local LootService = {}

local rng = Random.new()
-- [BasePart] -> { drop, tweens, claimed, phase, launchFrom,
--                 groundPosition, launchedAt, arcHeight }
local tracked = {}
local queue = {}         -- FIFO for the perf budget
local liveCount = 0

local function lootFolder()
	local folder = workspace:FindFirstChild("LootBin")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "LootBin"
		folder.Parent = workspace
	end
	return folder
end

local function untrack(pickup)
	if tracked[pickup] then
		tracked[pickup] = nil
		liveCount -= 1
	end
end

local function cancelTweens(state)
	for _, tween in ipairs(state.tweens) do
		tween:Cancel()
	end
end

local function destroyPickup(pickup)
	local state = tracked[pickup]
	if state then
		cancelTweens(state)
	end
	untrack(pickup)
	if pickup.Parent then
		pickup:Destroy()
	end
end

local function collect(pickup, player)
	local state = tracked[pickup]
	if not state or state.claimed then return end
	state.claimed = true
	cancelTweens(state)

	-- Cash authority: server only, routed through the pluggable sink.
	LootService.CashSink(player, state.drop.Value)

	-- Personal feedback (popup + sound happens on THEIR client).
	-- Rarity rides along so the client's popup and jackpot sting key off
	-- the SAME tier the orb displayed, instead of re-deriving it from a
	-- raw cash threshold that could disagree.
	Remotes.Get(Remotes.LOOT):FireClient(player, state.drop.Name, state.drop.Value, state.drop.Rarity)

	-- Fly up + shrink, then gone.
	untrack(pickup)
	local collectAnim = TweenService:Create(pickup,
		TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.In),
		{ CFrame = pickup.CFrame + Vector3.new(0, 2, 0), Size = Vector3.one * 0.05 })
	collectAnim:Play()
	collectAnim.Completed:Once(function()
		if pickup.Parent then pickup:Destroy() end
	end)
end

-- Find ONE clean floor height for an entire break's drop batch. The
-- source prop, live rubble, and other loot are explicit exclusions —
-- loot should land on the mall floor, never a dying cabinet/chunk.
local function findLandingFloorY(origin, sourceProp)
	local ignore = { lootFolder() }
	local debrisFolder = workspace:FindFirstChild("DebrisBin")
	if debrisFolder then table.insert(ignore, debrisFolder) end
	if sourceProp then table.insert(ignore, sourceProp) end
	-- A character includes its equipped Tool. Ignore every player model
	-- so the downward floor probe cannot "land" loot on a robber or
	-- their hammer while they are standing beside the break.
	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true

	-- Start just above the break, not above the roof of a covered mall.
	local result = workspace:Raycast(origin + Vector3.new(0, 6, 0), Vector3.new(0, -40, 0), params)
	return result and result.Position.Y or (origin.Y - Config.LOOT_ORB_RADIUS)
end

-- Individual orbs choose only an X/Z scatter point. The shared floorY
-- makes a whole burst read like one coherent loot pile, even on a busy
-- destruction frame.
local function findLandingPosition(origin, floorY)
	local theta = rng:NextNumber(0, math.pi * 2)
	local distance = rng:NextNumber(Config.LOOT_SCATTER_MIN, Config.LOOT_SCATTER_MAX)
	local horizontal = Vector3.new(math.cos(theta) * distance, 0, math.sin(theta) * distance)
	local candidate = origin + horizontal
	return Vector3.new(candidate.X, floorY + Config.LOOT_ORB_RADIUS, candidate.Z)
end

-- Magnet range is now PER PLAYER (gear), so the cutoff has to be tested
-- against each player's own reach instead of one global constant.
-- Returns the player's range too, because the speed curve below needs to
-- normalize closeness against the same number that selected them.
-- CREW AS COLLECTORS.
-- CrewService registers its bots here rather than LootService requiring
-- CrewService (which would be a cycle: CrewService already needs
-- LootService). Each entry is { Root = BasePart, Owner = Player }.
local crewCollectors = {}

function LootService.RegisterCollector(root, owner)
	if root and owner then crewCollectors[root] = owner end
end

function LootService.UnregisterCollector(root)
	if root then crewCollectors[root] = nil end
end

-- Returns collectorRoot, creditPlayer, distance, range.
-- creditPlayer is who gets paid; collectorRoot is what the orb flies to.
-- For a player those are the same body; for crew they differ, which is
-- the whole point — orbs visibly stream to the nearest CREW MEMBER while
-- the cash still lands in their boss's bag.
-- Late-required so LootService never hard-depends on monetization.
local monetizationService = nil
local function magnetPassMultiplier(player)
	if monetizationService == nil then
		local ok, result = pcall(function()
			return require(Modules:WaitForChild("MonetizationService"))
		end)
		monetizationService = (ok and result) or false
	end
	if not monetizationService then return 1 end
	return monetizationService.MagnetMultiplier(player)
end

local function nearestCollector(position)
	local bestRoot, bestOwner, bestDistance, bestRange = nil, nil, math.huge, Config.LOOT_MAGNET_RANGE

	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if humanoid and humanoid.Health > 0 and root then
			local range = Gear.Value("Magnet", DataService.GetGearLevel(player, "Magnet"))
			-- Magnet Rig pass stacks multiplicatively on the gear upgrade.
			-- Convenience only: it collects loot the player already earned
			-- faster, so it cannot inflate the economy.
			range *= magnetPassMultiplier(player)
			-- Integrity tax. At Hard tier orbs barely magnet at all, so
			-- the player has to walk onto every single one. Reads as the
			-- game being janky rather than as a punishment.
			range *= integrityService.MagnetMultiplier(player)
			-- Full 3D distance: loot can follow you up/down ramps, drops,
			-- stairs, and ledges instead of pretending the mall is flat.
			local distance = (root.Position - position).Magnitude
			if distance <= range and distance < bestDistance then
				bestRoot, bestOwner, bestDistance, bestRange = root, player, distance, range
			end
		end
	end

	for root, owner in pairs(crewCollectors) do
		if root.Parent and owner.Parent then
			-- Crew inherit their boss's magnet upgrade, scaled down: they
			-- are a sweeper net, not a second player-strength vacuum.
			local range = Gear.Value("Magnet", DataService.GetGearLevel(owner, "Magnet"))
				* Config.CREW_MAGNET_SCALE
			local distance = (root.Position - position).Magnitude
			if distance <= range and distance < bestDistance then
				bestRoot, bestOwner, bestDistance, bestRange = root, owner, distance, range
			end
		else
			crewCollectors[root] = nil -- self-cleaning on despawn
		end
	end

	if not bestRoot then return nil, nil, math.huge, Config.LOOT_MAGNET_RANGE end
	return bestRoot, bestOwner, bestDistance, bestRange
end

local function spawnPickup(drop, position, floorY, multiplier)
	-- Nightly modifier + room depth pricing: orb label and payout are
	-- computed from the same server multiplier, so they cannot disagree.
	local mult = multiplier or 1
	if mult ~= 1 then
		drop = {
			Name = drop.Name,
			Color = drop.Color,
			Value = math.floor(drop.Value * mult + 0.5),
		}
	end

	local pickup = Instance.new("Part")
	pickup.Name = "Loot"
	pickup.Shape = Enum.PartType.Ball
	pickup.Size = Vector3.one * (Config.LOOT_ORB_RADIUS * 2)
	pickup.Material = Enum.Material.Neon
	pickup.Color = drop.Color
	pickup.Anchored = true
	pickup.CanCollide = false
	pickup.CanQuery = false
	pickup.CanTouch = true  -- fallback pickup detection after it lands
	pickup.CFrame = CFrame.new(position)

	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	gui.Size = UDim2.fromOffset(140, 44)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 1.7, 0)
	gui.MaxDistance = 70

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.RichText = true
	label.Font = UIStyle.FontBold
	-- Abbreviated so a big vault drop can't blow out the billboard width,
	-- and rarity is named right on the orb so the tier reads before the
	-- player commits to walking over for it.
	label.Text = ("<font size='20'>+%s</font><br /><font size='12'>%s</font>"):format(
		UIStyle.money(drop.Value), drop.Name)
	label.TextColor3 = drop.Color:Lerp(Color3.new(1, 1, 1), 0.35)
	label.TextStrokeTransparency = 0.5
	label.Parent = gui

	-- Rarity band under the name. Only from Rare upward: tagging every
	-- Soda Cup "COMMON" is noise, and the whole point of the band is that
	-- seeing one means something.
	local rarityId = drop.Rarity
	if rarityId and rarityId ~= "Common" and rarityId ~= "Uncommon" then
		gui.Size = UDim2.fromOffset(140, 58)
		local band = Instance.new("TextLabel")
		band.Name = "Rarity"
		band.AnchorPoint = Vector2.new(0.5, 1)
		band.Position = UDim2.new(0.5, 0, 1, 0)
		band.Size = UDim2.new(1, 0, 0, 14)
		band.BackgroundTransparency = 1
		band.Font = UIStyle.FontBold
		band.Text = rarityId:upper()
		band.TextColor3 = drop.RarityColor or drop.Color
		band.TextStrokeTransparency = 0.5
		band.TextScaled = true
		band.Parent = gui
		local constraint = Instance.new("UITextSizeConstraint")
		constraint.MinTextSize = 8
		constraint.MaxTextSize = 13
		constraint.Parent = band
	end

	gui.Parent = pickup

	pickup.Parent = lootFolder()

	local state = {
		drop = drop,
		tweens = {},
		claimed = false,
		phase = "Launching",
		launchFrom = position,
		groundPosition = findLandingPosition(position, floorY),
		launchedAt = os.clock(),
		arcHeight = rng:NextNumber(Config.LOOT_ARC_HEIGHT_MIN, Config.LOOT_ARC_HEIGHT_MAX),
		bobOffset = rng:NextNumber(0, math.pi * 2),
	}

	pickup.Touched:Connect(function(hit)
		local current = tracked[pickup]
		-- It must finish its visible landing first. Otherwise walking
		-- through a fresh burst makes orbs disappear mid-arc.
		if not current or current.claimed or current.phase ~= "Grounded" then return end
		local character = hit:FindFirstAncestorOfClass("Model")
		if not character then return end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then return end
		local player = Players:GetPlayerFromCharacter(character)
		if not player then return end
		-- Sanity: touched must actually be near (anti teleport-grab).
		local rootPart = character:FindFirstChild("HumanoidRootPart")
		if not rootPart or (rootPart.Position - pickup.Position).Magnitude > 12 then return end
		collect(pickup, player)
	end)

	tracked[pickup] = state
	table.insert(queue, pickup)
	liveCount += 1

	-- Lifetime: despawn if ignored; hard backstop via Debris.
	task.delay(Config.LOOT_DESPAWN, function()
		if tracked[pickup] and not tracked[pickup].claimed then
			destroyPickup(pickup)
		end
	end)
	Debris:AddItem(pickup, Config.LOOT_DESPAWN + 2)

	-- Perf budget: cull oldest pickups beyond the cap.
	while #queue > 0 and liveCount > Config.MAX_LIVE_LOOT do
		local oldest = table.remove(queue, 1)
		if tracked[oldest] and not tracked[oldest].claimed then
			destroyPickup(oldest)
		end
	end
end

-- One server motion loop is cheaper and more deterministic than one
-- coroutine per loot orb. It also means every client sees identical
-- arcs and magneting in the future multiplayer version.
RunService.Heartbeat:Connect(function(dt)
	local active = {}
	for pickup, state in pairs(tracked) do
		table.insert(active, { pickup = pickup, state = state })
	end

	for _, entry in ipairs(active) do
		local pickup, state = entry.pickup, entry.state
		if not pickup.Parent or state.claimed then
			continue
		end

		if state.phase == "Launching" then
			local t = math.clamp((os.clock() - state.launchedAt) / Config.LOOT_ARC_TIME, 0, 1)
			local line = state.launchFrom:Lerp(state.groundPosition, t)
			-- Parabola: exact launch/landing points, highest at midpoint.
			local arc = 4 * t * (1 - t) * state.arcHeight
			pickup.CFrame = CFrame.new(line + Vector3.new(0, arc, 0))
			if t >= 1 then
				state.phase = "Grounded"
				pickup.CFrame = CFrame.new(state.groundPosition)
			end
		elseif state.phase == "Grounded" then
			-- root = what the orb flies toward (player OR crew member),
			-- player = who actually gets paid.
			local root, player, distance, range = nearestCollector(state.groundPosition)
			if player and root then
				if distance <= Config.LOOT_MAGNET_COLLECT_RADIUS then
					collect(pickup, player)
					continue
				end

				-- Deliberately slow at the edge, then sharply faster close in.
				-- Squaring closeness makes the distance difference obvious.
				-- Normalized against THIS player's range so an upgraded
				-- magnet reaches further without feeling sluggish up close.
				local closeness = math.clamp(1 - (distance / math.max(1, range)), 0, 1)
				local speed = Config.LOOT_MAGNET_SPEED_FAR
					+ (Config.LOOT_MAGNET_SPEED_NEAR - Config.LOOT_MAGNET_SPEED_FAR) * closeness * closeness
				-- Full XYZ pull rather than a ground-only slide: it follows a
				-- player down ramps/ledges too, and closes naturally into them.
				local offset = root.Position - state.groundPosition
				if offset.Magnitude > 0.01 then
					local step = math.min(offset.Magnitude, speed * dt)
					state.groundPosition += offset.Unit * step
				end
			end

			-- Tiny idle bob makes a landed orb legible without making it
			-- float away from the floor like the old implementation did.
			local bob = math.sin(os.clock() * 3.4 + state.bobOffset) * 0.08
			pickup.CFrame = CFrame.new(state.groundPosition + Vector3.new(0, bob, 0))
		end
	end
end)

-- ---------------------------------------------------------
-- Public API
-- ---------------------------------------------------------

-- Spawn a list of pre-rolled drops ({ Name, Value, Color }) at a position.
-- Public so future systems (Dynamite Pack, vault rewards, bot deliveries)
-- can spawn loot without knowing how pickups work.
function LootService.SpawnDrops(drops, position, sourceProp)
	-- One raycast for the whole batch: all drop arcs share the same
	-- ground plane instead of each independently finding debris/trim.
	local floorY = findLandingFloorY(position, sourceProp)
	local depthMultiplier = sourceProp and sourceProp:GetAttribute("LootMultiplier") or 1
	local multiplier = (VarietyService.LootMult or 1) * (depthMultiplier or 1)
	for _, drop in ipairs(drops) do
		spawnPickup(drop, position, floorY, multiplier)
	end
end

-- THE BANK RULE, pluggable. Default = instant bank (step-2 behavior).
-- HeistService hijacks this at Init so pickups fill the CARRIED bag
-- instead and cash only becomes real at extraction (step 3).
LootService.CashSink = function(player, amount)
	return DataService.AddCash(player, amount)
end

-- CREW SUPPORT: hand a nearby grounded orb to a crew member's boss.
-- This is how crew earn their cost — collecting adds ZERO alarm, whereas
-- smashing more props always does. Modelling showed extra crew damage
-- caps out around 1.07x because alarm scales with everything destroyed;
-- pickup value has no such ceiling.
--
-- Returns the collected pickup (or nil). Cash still flows through the
-- normal CashSink, credited to the BOSS, so there is no new cash path.
function LootService.CollectNearestFor(player, position, radius)
	local bestPickup, bestDistance = nil, radius
	for pickup, state in pairs(tracked) do
		if pickup.Parent and not state.claimed and state.phase == "Grounded" then
			local distance = (pickup.Position - position).Magnitude
			if distance < bestDistance then
				bestPickup, bestDistance = pickup, distance
			end
		end
	end
	if bestPickup then
		collect(bestPickup, player)
		return bestPickup
	end
	return nil
end

-- Wipe every live pickup. HeistService calls this between runs so
-- uncollected loot doesn't carry into the next heist.
function LootService.ClearAll()
	for pickup in pairs(tracked) do
		destroyPickup(pickup)
	end
	table.clear(queue)
end

function LootService.Init()
	-- THE step-2 wiring: every breakable death drops its table's loot.
	BreakableService.OnBroken(function(model, position, lootId, _hitter)
		-- Pass the dead prop as an explicit raycast exclusion. Its visual
		-- pieces and just-released chunks cannot contaminate the floor read.
		LootService.SpawnDrops(LootTables.Roll(lootId), position, model)
	end)
	Log.boot("Loot", "LootService ready (arc + ground magnet pickups)")
end

return LootService
