-- ============================================================
-- MALL HEIST · Step 1: Destruction Prototype (v2)
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  CombatServer
--
-- Server-authoritative hit detection. The client predicts its own
-- swing visuals for responsiveness; the SERVER decides what breaks.
--
-- V2 FIX — the "sometimes nothing registers" bug:
-- The old build used a swept SPHERE cast. Swept-shape casts in Roblox
-- do NOT report parts they already overlap at the start position.
-- Hug the wall (exactly when you expect a guaranteed hit) and the
-- starting sphere overlapped the wall -> silent miss. Replaced with
-- a REGION check (GetPartBoundsInBox): a box of space in front of the
-- character. Overlap queries cannot miss what they touch, at any range.
--
-- EXPLOIT GUARDS (cheap ones Day 1; full hardening is step 8 QA):
--   * Swing rate enforced server-side per player.
--   * Aim direction must be a sane unit-ish vector.
--   * The detection region is built from the character's position —
--     a spoofed aim direction can only rotate it, not teleport it.
--   * The sledgehammer must actually be equipped.
-- ============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local ToolTiers = require(Shared:WaitForChild("ToolTiers"))

local Modules = script.Parent
local BreakableService = require(Modules:WaitForChild("BreakableService"))
local DataService = require(Modules:WaitForChild("DataService"))
-- Safe as a top-level require: IntegrityService pulls in nothing from
-- Modules, so it cannot create a cycle.
local integrityService = require(Modules:WaitForChild("IntegrityService"))

local CombatServer = {}

local lastSwing = {} -- [Player] -> os.clock()

-- Optional voxel layer, resolved in Init. Kept nil-safe so a missing
-- module degrades to "swings at walls do nothing", never an error.
local VoxelService = nil

-- Listeners for structure chips (HeistService subscribes to add alarm).
local surfaceCallbacks = {}
function CombatServer.OnSurfaceChipped(callback)
	table.insert(surfaceCallbacks, callback)
end

-- Closest point on a box part to a world position (for FX + debris origin).
local function closestPointOnPart(part, worldPoint)
	local localPoint = part.CFrame:PointToObjectSpace(worldPoint)
	local half = part.Size * 0.5
	local clamped = Vector3.new(
		math.clamp(localPoint.X, -half.X, half.X),
		math.clamp(localPoint.Y, -half.Y, half.Y),
		math.clamp(localPoint.Z, -half.Z, half.Z)
	)
	return part.CFrame:PointToWorldSpace(clamped)
end

function CombatServer.Init()
	-- pcall so a broken/absent voxel module can never stop combat loading.
	local ok, result = pcall(function()
		return require(Modules:WaitForChild("VoxelService"))
	end)
	if ok then VoxelService = result end

	local swingRemote = Remotes.Get(Remotes.SWING)

	swingRemote.OnServerEvent:Connect(function(player, aimDirection)
		-- --- shape checks ---
		if typeof(aimDirection) ~= "Vector3" then
			if integrityService then integrityService.FlagMalformed(player, "SWING_TYPE") end
			return
		end
		-- NaN check: NaN fails every comparison, so it would slip past the
		-- magnitude bounds below and poison the CFrame math downstream.
		if aimDirection.Magnitude ~= aimDirection.Magnitude then
			if integrityService then integrityService.FlagMalformed(player, "SWING_NAN") end
			return
		end
		if aimDirection.Magnitude < 0.5 or aimDirection.Magnitude > 1.5 then
			if integrityService then integrityService.FlagMalformed(player, "SWING_MAGNITUDE") end
			return
		end
		aimDirection = aimDirection.Unit

		-- --- rate limit (0.85 fudge for latency, tighter gets false-bans) ---
		local now = os.clock()
		if now - (lastSwing[player] or 0) < Config.SWING_COOLDOWN * 0.85 then
			-- The cooldown above already DROPS the extra swing, which is
			-- correct. But dropping it silently records nothing, so a
			-- client hammering the remote 30x/sec looks identical to one
			-- clicking slightly early. This layer watches the PATTERN.
			--
			-- The allowance is deliberately generous: a legitimate player
			-- at a 0.85s cooldown fires ~7 swings in 6s even with input
			-- buffering and lag. 25 is far past anything reachable by hand.
			if integrityService then
				integrityService.CheckRate(player, "SWING_RATE", 25, 6)
			end
			return
		end
		lastSwing[player] = now

		-- --- character + tool checks ---
		local character = player.Character
		if not character then return end
		local head = character:FindFirstChild("Head")
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not head or not humanoid or humanoid.Health <= 0 then return end
		if not character:FindFirstChild(Config.TOOL_NAME) then return end

		-- --- region hit detection ---
		-- Box starts 1 stud BEHIND the head (point-blank can't miss) and
		-- extends REACH studs along the aim. Width/height add forgiveness.
		local origin = head.Position
		local boxCFrame = CFrame.lookAt(origin, origin + aimDirection)
			* CFrame.new(0, 0, -(Config.REACH * 0.5) - 1)
		local boxSize = Vector3.new(Config.HIT_BOX_WIDTH, Config.HIT_BOX_HEIGHT, Config.REACH + 2)

		local overlap = OverlapParams.new()
		overlap.FilterType = Enum.RaycastFilterType.Include
		overlap.FilterDescendantsInstances = CollectionService:GetTagged("BreakableWall")

		-- Debug visualizer: report the box we ACTUALLY tested. Declared
		-- here so every exit path below can report its own result.
		-- carveCF/carveSize are the REAL volume the module removes — a
		-- box, GridLock-rounded, CutoutSize-scaled. Sending the finished
		-- geometry (rather than a radius the client re-derives) is the
		-- only way the drawing can't drift from what actually happened.
		local function showHitbox(result, carveCF, carveSize)
			if not Config.DEBUG_SHOW_HITBOX then return end
			Remotes.Get(Remotes.DEBUG_HITBOX):FireClient(
				player, boxCFrame, boxSize, result, carveCF, carveSize)
		end

		local bestWall, bestBody, bestDist = nil, nil, math.huge
		for _, part in ipairs(workspace:GetPartBoundsInBox(boxCFrame, boxSize, overlap)) do
			local wallInstance = BreakableService.GetWall(part)
			if wallInstance then
				local state = BreakableService.GetState(wallInstance)
				local body = state and state.body or part
				local dist = (body.Position - origin).Magnitude
				if dist < bestDist then
					bestWall, bestBody, bestDist = wallInstance, body, dist
				end
			end
		end

		if not bestWall then
			-- NO REGISTERED PROP HIT — but the swing may still have
			-- connected with plain world geometry (a wall, floor, pillar,
			-- storefront). THIS is what makes "break everything" true:
			-- structure isn't a breakable prop, it just takes voxel chips.
			if VoxelService and VoxelService.Available then
				local params = RaycastParams.new()
				params.FilterType = Enum.RaycastFilterType.Exclude
				-- EVERY runtime container must be excluded or the swing
				-- hits an invisible artifact instead of the wall.
				--
				-- __Destruction is the big one: with RecordDestruction on,
				-- the module clones each hitbox in there — invisible,
				-- non-collidable, but CanQuery = TRUE. The raycast hit
				-- those ghosts, TierOf rejected them (no CanCollide), and
				-- the swing registered as a miss. That's the "misses every
				-- other try" bug.
				local ignore = {}
				for _, name in ipairs({
					"DebrisBin", "LootBin", "VoxelDebris", "VoxelCache",
					"CrewBin", "__Destruction", "Entities", "HitboxDebug",
				}) do
					local found = workspace:FindFirstChild(name)
					if found then table.insert(ignore, found) end
				end
				for _, other in ipairs(Players:GetPlayers()) do
					if other.Character then table.insert(ignore, other.Character) end
				end
				params.FilterDescendantsInstances = ignore
				-- Belt and braces: module pieces are tagged, so skip them
				-- even if they end up parented somewhere unexpected.
				params.IgnoreWater = true

				local result = workspace:Raycast(origin, aimDirection.Unit * Config.REACH, params)
				if result and result.Instance then
					local carved = VoxelService.Carve(result.Instance, result.Position)
					if carved then
						-- Structure chips make noise like anything else,
						-- so wailing on a wall still raises the alarm.
						Remotes.Get(Remotes.IMPACT):FireAllClients(
							result.Position, result.Normal, false, player, false)
						for _, cb in ipairs(surfaceCallbacks) do
							task.spawn(cb, result.Instance, result.Position, player)
						end
						if Config.DEBUG_HITS then
							Log.verbose("Combat", ("%s chipped %s"):format(player.Name, result.Instance.Name))
						end
						-- Report the carve volume too, so you can see the
						-- destruction region, not just the swing box.
						local carveCF, carveSize =
							VoxelService.CarveVolumeFor(result.Instance, result.Position)
						showHitbox("chip", carveCF, carveSize)
						return
					end
				end
			end
			if Config.DEBUG_HITS then
				Log.verbose("Combat", ("%s swung: miss"):format(player.Name))
			end
			showHitbox("miss")
			return
		end

		local hitPos = closestPointOnPart(bestBody, origin)

		-- Debris/particles fly back toward the player, like the old
		-- surface-normal behavior. Fall back to aim if point-blank.
		local normal = origin - hitPos
		if normal.Magnitude < 0.25 then
			normal = -aimDirection
		end
		normal = normal.Unit

		if Config.DEBUG_HITS then
			Log.verbose("Combat", ("%s swung: HIT %s (%.1f studs)"):format(player.Name, bestWall.Name, bestDist))
		end

		-- Tool tier sets per-swing damage (step 5). Read from the
		-- authoritative session data, never from the client.
		local damage = ToolTiers.Get(DataService.GetToolTier(player)).Damage
		-- Only draw a carve volume if one will actually happen: the
		-- killing blow uses the chunk-swap instead of voxels.
		local carveCF, carveSize
		if VoxelService and VoxelService.Available and VoxelService.CarveVolumeFor then
			local state = BreakableService.GetState(bestWall)
			local willCarve = state and state.health and state.health - damage > 0
			if willCarve then
				carveCF, carveSize = VoxelService.CarveVolumeFor(bestBody, hitPos)
			end
		end
		showHitbox("hit", carveCF, carveSize)
		BreakableService.Damage(bestWall, hitPos, normal, player, damage)
	end)

	Players.PlayerRemoving:Connect(function(player)
		lastSwing[player] = nil
	end)
end

return CombatServer
