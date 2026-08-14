-- ============================================================
-- MALL LOCKDOWN · Crew bots
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  CrewService
--
-- Hired NPC smashers that follow their boss and wreck props.
--
-- DESIGN RULES (these are what keep crew from ruining the game):
--   * FORCE MULTIPLIER, NOT AUTOPILOT. Crew swing slower (1.5s vs your
--     0.85s) and always for 1 damage regardless of your hammer tier, so
--     upgrading your own hammer never becomes pointless.
--   * THEIR NOISE IS YOUR NOISE. Every crew hit/break routes through
--     HeistService.AddAlarm with the BOSS as the source player, so it is
--     scaled by the boss's Muffler and counts against the same meter.
--     More crew = faster progress AND faster lockdown. That is the trade.
--   * THEIR LOOT IS YOUR LOOT. Loot they break spawns normally and is
--     magneted by whoever is nearest, exactly like your own breaks. No
--     separate inventory, no dupe path.
--   * NO NEW CASH AUTHORITY. CrewService never touches DataService cash.
--     It only calls BreakableService.Damage, which already exists.
--
-- ANTI-JANK: crew use a real Humanoid + PathfindingService, are put in
-- the HeistPlayers collision group so debris ghosts through them, and
-- have a stuck-detector that re-paths rather than vibrating on a corner.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local PathfindingService = game:GetService("PathfindingService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Gear = require(Shared:WaitForChild("Gear"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))
local BreakableService = require(Modules:WaitForChild("BreakableService"))
local LootService = require(Modules:WaitForChild("LootService"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local crewStateRemote = nil

local CrewService = {}

-- ── COMMAND MODES (Payday-style) ──
-- LOOSE  : default. Work independently near the boss.
-- HOLD   : stay and work around a fixed point the boss designated.
-- FOLLOW : stop working, stick to the boss. For moving through danger.
local MODES = { LOOSE = "Loose", HOLD = "Hold", FOLLOW = "Follow" }
local crewMode = {}       -- [Player] = mode string
local holdPoint = {}      -- [Player] = Vector3 set when HOLD is issued

local crews = {}          -- [Player] = { [index] = crewRecord }
local syncing = {}        -- [Player] = true while a yielding Sync is in flight
local heistService = nil  -- late-required to avoid a circular require

-- [Player] = { Model = lastPropTheyHit, At = os.clock() }
-- Populated from BreakableService.OnDamaged so crew can steer clear of
-- whatever their boss is personally smashing.
local bossFocus = {}
local BOSS_FOCUS_TTL = 3 -- seconds a focus stays "current"

local function currentBossTarget(player)
	local focus = bossFocus[player]
	if not focus then return nil end
	if os.clock() - focus.At > BOSS_FOCUS_TTL then return nil end
	if not focus.Model or not focus.Model.Parent then return nil end
	local state = BreakableService.GetState(focus.Model)
	if not state or state.broken then return nil end
	return focus.Model
end

-- Crew look distinct from players at a glance: uniform dark jacket, a
-- colored hard hat per slot so you can tell them apart in a crowd.
local CREW_COLORS = {
	Color3.fromRGB(255, 190, 90),
	Color3.fromRGB(120, 190, 255),
	Color3.fromRGB(126, 228, 140),
	Color3.fromRGB(210, 150, 255),
	Color3.fromRGB(255, 120, 110),
}

local CREW_NAMES = { "VIC", "MARLO", "DUTCH", "SLIM", "BOOTS" }

local function crewFolder()
	local folder = workspace:FindFirstChild("CrewBin")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "CrewBin"
		folder.Parent = workspace
	end
	return folder
end

-- ---------------------------------------------------------
-- Rig construction (code-only; no external model dependency)
-- ---------------------------------------------------------
-- Crew get their OWN collision group. They still collide with the world
-- (so they walk on floors and can't clip through walls) but never with
-- players or each other — five bodies crowding one prop must never shove
-- the boss off the extraction pad or jam a doorway. Registered here
-- rather than in BreakableService because that module owns only the
-- debris rule.
local CREW_GROUP = "HeistCrew"
local groupsReady = false
local function ensureCrewCollisionGroup()
	if groupsReady then return end
	local PhysicsService = game:GetService("PhysicsService")

	-- Register every group we reference. BreakableService owns
	-- HeistPlayers/HeistDebris, but boot order isn't guaranteed and
	-- registering an already-existing group throws — so just ensure all
	-- three here. Both calls are idempotent in effect.
	for _, name in ipairs({ CREW_GROUP, "HeistPlayers", "HeistDebris" }) do
		pcall(function() PhysicsService:RegisterCollisionGroup(name) end)
	end

	-- EACH rule gets its OWN pcall. Previously all three shared one, so if
	-- the first threw (e.g. HeistDebris not registered yet) the remaining
	-- rules silently never applied — crew kept colliding with debris.
	local rules = {
		{ CREW_GROUP, "HeistPlayers" }, -- never shove the boss
		{ CREW_GROUP, CREW_GROUP },     -- never jam each other in doorways
		{ CREW_GROUP, "HeistDebris" },  -- never trip on rubble they just made
	}
	local applied = 0
	for _, rule in ipairs(rules) do
		local ok = pcall(function()
			PhysicsService:CollisionGroupSetCollidable(rule[1], rule[2], false)
		end)
		if ok then applied += 1 end
	end

	-- Only latch when the full set landed; otherwise retry on next spawn
	-- instead of permanently running with half the rules missing.
	if applied == #rules then
		groupsReady = true
	else
		warn(("[MallLockdown] Crew collision rules incomplete (%d/%d) — will retry on next crew spawn."):format(
			applied, #rules))
	end
end

local function makePart(parent, name, size, color, material)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CollisionGroup = CREW_GROUP
	part.Parent = parent
	return part
end

local function weld(a, b)
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = a, b
	w.Parent = a
	return w
end

-- YOUR authored R6 rig. Searched in the obvious places so it works
-- wherever you parked it. A real rigged model is strictly better than
-- anything built from code: it already has Motor6D joints, so the default
-- Animate/walk animations actually play instead of a statue sliding
-- around. Falls back to the code rig only if the template is missing.
local TEMPLATE_NAME = "Template"

local function findTemplate()
	-- script.Parent is Modules; check inside CrewService itself first
	-- (that's where "under CrewService" means), then the usual homes.
	local candidates = {
		script:FindFirstChild(TEMPLATE_NAME),
		Modules:FindFirstChild(TEMPLATE_NAME),
		game:GetService("ServerStorage"):FindFirstChild(TEMPLATE_NAME),
		ReplicatedStorage:FindFirstChild(TEMPLATE_NAME),
	}
	for _, candidate in ipairs(candidates) do
		if candidate and candidate:IsA("Model") then
			return candidate
		end
	end
	-- Last resort: a deep search so an odd parent still works. Explicitly
	-- NOT searching workspace — live crew clones live there, and matching
	-- one would clone a bot that's already been unanchored and modified.
	for _, root in ipairs({ script, Modules, game:GetService("ServerStorage") }) do
		local found = root:FindFirstChild(TEMPLATE_NAME, true)
		if found and found:IsA("Model") then return found end
	end
	return nil
end

local warnedNoTemplate = false

-- Clone the authored rig and make it crew-ready.
local function buildFromTemplate(template, slot, spawnCF)
	-- DEBRIS COLLISION BUGFIX: this was only called in buildCrewRig (the
	-- FALLBACK path). With a real Template — the path actually taken — the
	-- HeistCrew group was never registered, so assigning parts to it did
	-- nothing and crew collided with chunks, chips, players, each other.
	ensureCrewCollisionGroup()
	local model = template:Clone()
	model.Name = ("Crew_%s"):format(CREW_NAMES[((slot - 1) % #CREW_NAMES) + 1])

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root then
		model:Destroy()
		return nil -- not a valid rig; caller falls back
	end

	model.PrimaryPart = root
	model.Parent = crewFolder()
	model:PivotTo(spawnCF)

	-- THE "THEY JUST STAND THERE MENACINGLY" BUG.
	-- A rig authored in Studio is almost always ANCHORED, and an anchored
	-- part cannot be moved by a Humanoid no matter how correct the AI is.
	-- The bots were pathfinding perfectly and issuing MoveTo every frame
	-- into parts that physics refused to move. Unanchor everything.
	for _, descendant in ipairs(model:GetDescendants()) do
		if descendant:IsA("BasePart") then
			descendant.Anchored = false
			descendant.CollisionGroup = CREW_GROUP
			descendant.Massless = false -- a massless rig sinks/jitters
		end
	end
	root.Anchored = false

	humanoid.WalkSpeed = Config.CREW_WALK_SPEED
	humanoid.BreakJointsOnDeath = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	-- NPCs shouldn't be shoved by anything; they're stopped by geometry.
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)

	-- T-POSE FIX: a Humanoid only plays animations through an Animator.
	-- Rigs built by hand in Studio usually don't have one, which is why
	-- they slide around frozen in the default pose.
	if not humanoid:FindFirstChildOfClass("Animator") then
		Instance.new("Animator").Parent = humanoid
	end

	-- The default Animate script is what actually drives walk/idle. A
	-- hand-built rig won't have it, so run our own minimal walk cycle
	-- (see animateCrew) instead of leaving them T-posed.
	local animate = model:FindFirstChild("Animate")
	local hasAnimateScript = false
	if animate and animate:IsA("LuaSourceContainer") then
		animate.Disabled = false
		hasAnimateScript = true
	end
	model:SetAttribute("HasAnimateScript", hasAnimateScript)

	-- The SERVER must own these parts or nothing simulates them: with no
	-- player nearby to hand ownership to, an NPC can sit inert forever.
	pcall(function() root:SetNetworkOwner(nil) end)

	-- Nameplate in the slot's color so you can tell them apart.
	local head = model:FindFirstChild("Head") or root
	local accent = CREW_COLORS[((slot - 1) % #CREW_COLORS) + 1]
	if not head:FindFirstChild("CrewTag") then
		local billboard = Instance.new("BillboardGui")
		billboard.Name = "CrewTag"
		billboard.Size = UDim2.fromOffset(90, 20)
		billboard.StudsOffsetWorldSpace = Vector3.new(0, 2.6, 0)
		billboard.AlwaysOnTop = false
		billboard.MaxDistance = 70
		billboard.Parent = head
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.GothamBold
		label.TextScaled = true
		label.TextColor3 = accent
		label.TextStrokeTransparency = 0.5
		label.Text = model.Name
		label.Parent = billboard
	end

	return model, humanoid, root
end

local function buildCrewRig(slot, spawnCF)
	ensureCrewCollisionGroup()
	local accent = CREW_COLORS[((slot - 1) % #CREW_COLORS) + 1]
	local model = Instance.new("Model")
	model.Name = ("Crew_%s"):format(CREW_NAMES[((slot - 1) % #CREW_NAMES) + 1])

	-- R6-ish proportions, but a simple custom rig: a HumanoidRootPart the
	-- Humanoid drives, with cosmetic parts welded on. Far fewer moving
	-- pieces than loading a full character, and no avatar API calls.
	local root = makePart(model, "HumanoidRootPart", Vector3.new(2, 2, 1), Color3.fromRGB(40, 40, 48))
	root.Transparency = 1
	root.CFrame = spawnCF
	model.PrimaryPart = root

	local torso = makePart(model, "Torso", Vector3.new(2, 2, 1), Color3.fromRGB(28, 30, 38))
	torso.CFrame = spawnCF
	weld(root, torso)

	local head = makePart(model, "Head", Vector3.new(1.2, 1.2, 1.2), Color3.fromRGB(215, 175, 135))
	head.CFrame = spawnCF * CFrame.new(0, 1.6, 0)
	weld(root, head)

	local hat = makePart(model, "HardHat", Vector3.new(1.35, 0.45, 1.35), accent)
	hat.CFrame = spawnCF * CFrame.new(0, 2.35, 0)
	weld(root, hat)

	for _, side in ipairs({ -1, 1 }) do
		local arm = makePart(model, side < 0 and "LeftArm" or "RightArm",
			Vector3.new(0.9, 1.9, 0.9), Color3.fromRGB(28, 30, 38))
		arm.CFrame = spawnCF * CFrame.new(side * 1.45, 0, 0)
		weld(root, arm)

		local leg = makePart(model, side < 0 and "LeftLeg" or "RightLeg",
			Vector3.new(0.9, 1.9, 0.9), Color3.fromRGB(48, 44, 42))
		leg.CFrame = spawnCF * CFrame.new(side * 0.5, -1.9, 0)
		weld(root, leg)
	end

	-- A little hammer so their silhouette reads as "smasher".
	local hammer = makePart(model, "CrewHammer", Vector3.new(0.28, 2.2, 0.28), Color3.fromRGB(90, 62, 40), Enum.Material.Wood)
	hammer.CFrame = spawnCF * CFrame.new(1.45, -0.7, -0.4)
	weld(root, hammer)
	local hammerHead = makePart(model, "CrewHammerHead", Vector3.new(1.1, 0.5, 0.6), Color3.fromRGB(70, 74, 82), Enum.Material.Metal)
	hammerHead.CFrame = spawnCF * CFrame.new(1.45, 0.35, -0.4)
	weld(root, hammerHead)

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R6
	humanoid.WalkSpeed = Config.CREW_WALK_SPEED
	humanoid.MaxHealth = math.huge
	humanoid.Health = math.huge
	humanoid.BreakJointsOnDeath = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.Parent = model

	-- Nameplate so the boss can see who is theirs.
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(90, 20)
	billboard.StudsOffsetWorldSpace = Vector3.new(0, 3.1, 0)
	billboard.AlwaysOnTop = false
	billboard.MaxDistance = 70
	billboard.Adornee = head
	billboard.Parent = head
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = accent
	label.TextStrokeTransparency = 0.5
	label.Text = model.Name
	label.Parent = billboard

	if not humanoid:FindFirstChildOfClass("Animator") then
		Instance.new("Animator").Parent = humanoid
	end
	model.Parent = crewFolder()
	-- Server owns the physics; without this an NPC with no nearby player
	-- to inherit ownership can simply never simulate.
	pcall(function() root:SetNetworkOwner(nil) end)
	model:SetAttribute("HasAnimateScript", false)
	return model, humanoid, root
end

-- ---------------------------------------------------------
-- Target selection
-- ---------------------------------------------------------
local function bossRoot(player)
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart")
end

-- Pick a prop for this crew member. The leash stops them wandering into
-- a distant room; the claim table stops them stacking on each other.
--
-- CRITICAL: they also AVOID whatever the boss is currently working on.
-- Modelling showed that crew helping kill the SAME prop is worth almost
-- nothing — their damage shortens the kill but their swings add alarm to
-- the same shared meter, so it very nearly cancels out (0.92x props, and
-- one depth WORSE). Crew only earn their cost by smashing props you
-- aren't touching, turning them into parallel throughput instead of a
-- redundant dps stick.
local function findTarget(crewPosition, bossPosition, claimedBy, selfRecord, bossTarget, leash)
	local best, bestDistance = nil, Config.CREW_SEARCH_RADIUS
	local blocked = selfRecord.Blocked
	local now = os.clock()
	for _, model in ipairs(CollectionService:GetTagged("BreakableWall")) do
		if model:IsA("Model") or model:IsA("BasePart") then
			local state = BreakableService.GetState(model)
			-- Skip props this bot recently failed to reach. The entry
			-- expires, so a prop blocked by a transient rubble pile
			-- becomes available again once the debris settles/despawns.
			local blockedUntil = blocked and blocked[model]
			if blockedUntil and now >= blockedUntil then
				blocked[model] = nil
				blockedUntil = nil
			end
			if state and not state.broken and model ~= bossTarget and not blockedUntil then
				local pivot
				if model:IsA("Model") then
					local ok, cf = pcall(function() return model:GetPivot() end)
					pivot = ok and cf.Position or nil
				else
					pivot = model.Position
				end
				-- Anchor the leash to the BOSS so crew stay in the fight,
				-- but also require the prop to be in the same broad space
				-- as the crew member — a prop 3 studs away through a shop
				-- window is not actually "near".
				if pivot and (pivot - bossPosition).Magnitude <= (leash or Config.CREW_LEASH_RADIUS) then
					local claimer = claimedBy[model]
					if not claimer or claimer == selfRecord then
						-- Bias AWAY from the boss so the crew naturally
						-- fan out and clear a room in parallel rather
						-- than trailing in the player's footsteps.
						local distance = (pivot - crewPosition).Magnitude
						local bossGap = (pivot - bossPosition).Magnitude
						local score = distance - math.min(bossGap, 20) * 0.35
						if score < bestDistance then
							best, bestDistance = model, score
						end
					end
				end
			end
		end
	end
	return best
end

local function targetPosition(model)
	if model:IsA("BasePart") then return model.Position end
	local ok, cf = pcall(function() return model:GetPivot() end)
	return ok and cf.Position or nil
end

-- ---------------------------------------------------------
-- Movement
-- ---------------------------------------------------------
-- Pathfind when far, walk directly when close. Computing a path every
-- frame for a 6-stud hop is wasted work and looks worse than a straight
-- MoveTo, so this only pays for pathfinding when it actually helps.
local function moveToward(record, destination)
	local humanoid, root = record.Humanoid, record.Root
	if not humanoid or not root then return end

	local distance = (destination - root.Position).Magnitude
	if distance < 12 then
		record.Path = nil
		record.Waypoints = nil
		humanoid:MoveTo(destination)
		return
	end

	local now = os.clock()
	-- Re-path on a cadence, not every frame: PathfindingService is not
	-- free and the destination usually hasn't meaningfully moved.
	--
	-- STALL BUGFIX: ComputeAsync YIELDS. Calling it inline from the shared
	-- Heartbeat blocked every other crew member on the server for the
	-- duration, which is a large part of why they looked frozen. It now
	-- runs in its own thread and the bot keeps walking on its last known
	-- path (or straight at the goal) while the new one computes.
	local needsPath = not record.Waypoints
		or now - (record.PathAt or 0) > 1.2
		or not record.PathGoal
		or (destination - record.PathGoal).Magnitude > 8
	if needsPath and not record.PathPending then
		record.PathPending = true
		record.PathAt = now
		task.spawn(function()
			local path = PathfindingService:CreatePath({
				-- An R6 body is ~4 studs wide, so radius 2 was EXACTLY the
				-- half-width: paths were solved with zero clearance and
				-- hugged doorframes, prop corners and fresh debris until
				-- the bot physically wedged. The extra margin routes them
				-- around obstacles instead of through them.
				AgentRadius = Config.CREW_AGENT_RADIUS,
				AgentHeight = Config.CREW_AGENT_HEIGHT,
				AgentCanJump = true,
				WaypointSpacing = Config.CREW_WAYPOINT_SPACING,
			})
			-- Compute from near the FEET, not the root's centre. Solving
			-- from chest height biases the first waypoint upward and the
			-- agent tries to walk up ledges/short walls instead of around
			-- them — a well-known PathfindingService gotcha.
			local origin = root.Position - Vector3.new(0, root.Size.Y * 0.5, 0)
			local ok = pcall(function() path:ComputeAsync(origin, destination) end)
			if ok and path.Status == Enum.PathStatus.Success then
				record.Waypoints = path:GetWaypoints()
				record.WaypointIndex = 2 -- [1] is where we already stand
				record.PathGoal = destination
			else
				-- Pathfinding failed (unanchored geometry, mid-generation
				-- room, no navmesh yet). Straight-line it rather than
				-- freezing in place.
				record.Waypoints = nil
			end
			record.PathPending = false
		end)
	end

	-- No usable path yet? Keep moving anyway. A bot that walks into a wall
	-- for a moment reads far better than one that stands still.
	if not record.Waypoints then
		humanoid:MoveTo(destination)
		return
	end

	local waypoints = record.Waypoints
	if not waypoints then return end
	local index = record.WaypointIndex or 2
	if index > #waypoints then
		record.Waypoints = nil
		humanoid:MoveTo(destination)
		return
	end

	local waypoint = waypoints[index]
	if waypoint.Action == Enum.PathWaypointAction.Jump then
		humanoid.Jump = true
	end
	humanoid:MoveTo(waypoint.Position)
	if (Vector3.new(waypoint.Position.X, 0, waypoint.Position.Z)
		- Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude < 4 then
		record.WaypointIndex = index + 1
	end
end

-- ---------------------------------------------------------
-- Per-crew tick
-- ---------------------------------------------------------
-- Minimal procedural walk/swing cycle for rigs with no Animate script.
-- Real R6 rigs join limbs with Motor6D, so swinging C0 is all it takes to
-- stop them looking like frozen mannequins. Skipped entirely when the
-- template shipped with its own Animate script.
local function animateCrew(record, moving, dt)
	if record.HasAnimateScript then return end
	local model = record.Model
	if not model then return end

	-- Cache the joints once; GetDescendants every frame for 5 bots is waste.
	if record.Joints == nil then
		record.Joints = {}
		for _, name in ipairs({ "Right Shoulder", "Left Shoulder", "Right Hip", "Left Hip" }) do
			local joint = model:FindFirstChild(name, true)
			if joint and joint:IsA("Motor6D") then
				record.Joints[name] = { Motor = joint, Base = joint.C0 }
			end
		end
	end

	-- Ease the gait in/out so they don't snap between poses when they
	-- start and stop, and settle back to the base pose when idle.
	record.GaitWeight = record.GaitWeight or 0
	local targetWeight = moving and 1 or 0
	record.GaitWeight += (targetWeight - record.GaitWeight) * math.min(1, dt * 8)

	record.Gait = (record.Gait or 0) + dt * 9
	local swing = math.sin(record.Gait) * 0.55 * record.GaitWeight

	-- ── R6 JOINT AXIS FACTS (worked out, not guessed) ──
	-- Default C0 rotations are Angles(0, +pi/2, 0) on the RIGHT joints and
	-- Angles(0, -pi/2, 0) on the LEFT. Transforming the local axes through
	-- those gives:
	--     local Z -> torso +X on the RIGHT
	--     local Z -> torso -X on the LEFT
	--     local X -> torso  Z  (the FORWARD axis) on both
	-- and a positive rotation about torso X swings a hanging limb FORWARD.
	--
	-- Two consequences that were both bugs before:
	--   1. HIPS must rotate about local Z as well. The old code used local
	--      X, which spins the leg around the forward axis — that is the
	--      side-to-side splay, not a walk.
	--   2. Because the left joint's local Z points the OPPOSITE way in
	--      torso space, the SAME local angle already produces mirrored
	--      world motion. Matching signs = legs/arms alternating like a
	--      real stride. Opposite signs (the old code) = both limbs moving
	--      the same way.
	local function applyJoint(name, angle)
		local entry = record.Joints[name]
		if entry then entry.Motor.C0 = entry.Base * CFrame.Angles(0, 0, angle) end
	end

	-- Same sign left/right (mirrored by the joint frames), arms opposite
	-- to legs so the diagonal pairs match — right arm with left leg.
	applyJoint("Right Shoulder", swing)
	applyJoint("Left Shoulder", swing)
	applyJoint("Right Hip", -swing)
	applyJoint("Left Hip", -swing)

	-- Overhead chop on a landed hit.
	--
	-- NOTE THE SIGN FLIP vs the walk above. Matching signs make limbs
	-- ALTERNATE (correct for a stride). A two-handed chop is the opposite
	-- case: both arms must come forward TOGETHER, which means opposite
	-- local angles. Verified by transforming each shoulder's local Z into
	-- torso space — right needs +, left needs -.
	-- (The old -chop/+chop sent BOTH arms backward: the reported bug.)
	local since = os.clock() - (record.LastSwing or 0)
	local CHOP_TIME = 0.45
	if since < CHOP_TIME then
		local t = since / CHOP_TIME
		local raise
		if t < 0.3 then
			raise = (t / 0.3) ^ 0.7          -- wind up
		else
			raise = 1 - ((t - 0.3) / 0.7) ^ 2 -- accelerate down through the prop
		end
		local chop = raise * 2.3
		applyJoint("Right Shoulder", chop)
		applyJoint("Left Shoulder", -chop)
	end
end

-- Can this crew member actually SWING at the target, or is there a wall
-- (storefront glass, counter, railing) between them?
--
-- THE BUG THIS FIXES: reach used to be a pure distance test. A bot
-- standing outside a shop window is within 9 studs of a prop inside it,
-- so it parked and swung at the glass forever — and because being
-- "in reach" suppresses the stuck detector, it could never recover.
local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.IgnoreWater = true

local function hasLineOfSight(root, targetModel, targetPosition, crewModel)
	local origin = root.Position
	local delta = targetPosition - origin
	local distance = delta.Magnitude
	if distance < 0.1 then return true end

	-- Ignore ourselves, loose debris, loot orbs and other crew — none of
	-- those should count as "blocked".
	local ignore = { crewModel, crewFolder() }
	local debris = workspace:FindFirstChild("DebrisBin")
	if debris then table.insert(ignore, debris) end
	local loot = workspace:FindFirstChild("LootBin")
	if loot then table.insert(ignore, loot) end
	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then table.insert(ignore, player.Character) end
	end
	losParams.FilterDescendantsInstances = ignore

	local hit = workspace:Raycast(origin, delta.Unit * distance, losParams)
	if not hit then return true end
	-- Hitting the target itself (or any part of it) is a clear shot.
	if hit.Instance == targetModel or hit.Instance:IsDescendantOf(targetModel) then
		return true
	end
	return false
end

local function tickCrew(player, record, claimedBy, dt)
	local model, humanoid, root = record.Model, record.Humanoid, record.Root
	if not model.Parent or not humanoid or not root or not root.Parent then return end

	-- Drive the limb cycle from actual velocity, so they only "walk" when
	-- they're really moving. Also the cheapest possible watchdog: an
	-- anchored/stuck rig reads as not moving and gets caught below.
	animateCrew(record, root.AssemblyLinearVelocity.Magnitude > 1.5, dt)

	local boss = bossRoot(player)
	if not boss then
		-- Boss is dead/respawning: hold position rather than sprinting to
		-- the origin (0,0,0), which is what a naive MoveTo would do.
		return
	end

	local now = os.clock()
	local phase = heistService and heistService.GetPhase() or "Calm"
	local bossDistance = (boss.Position - root.Position).Magnitude

	-- STUCK DETECTION — BUGFIX.
	-- This used to compare PER-FRAME displacement against 1.5 studs. At
	-- 22 studs/sec that's 0.367 studs/frame, which is always under 1.5 —
	-- even at full sprint. So StuckFor accumulated every single frame and
	-- fired every CREW_STUCK_TIME seconds no matter what, wiping the
	-- target and path on a timer. That's why "even when they appear stuck
	-- it doesn't do anything": the signal was pure noise.
	--
	-- Now it samples over a fixed WINDOW. Across 0.6s a walking bot covers
	-- ~13 studs and a jammed one covers ~0, so the two are unambiguous.
	record.StuckSampleAt = record.StuckSampleAt or now
	if now - record.StuckSampleAt >= Config.CREW_STUCK_SAMPLE then
		local moved = (root.Position - (record.StuckAnchor or root.Position)).Magnitude
		-- Only counts as stuck if they were actually TRYING to move.
		-- CRITICAL: standing still to SWING is not being stuck, it is the
		-- job. The previous test only asked "do you have a target", which
		-- is true while working — so a crew member in reach accumulated
		-- stuck time, and strike 1 fired at 1.8s and blocklisted the very
		-- prop it was mid-way through breaking. At a 1.5s swing cooldown
		-- that allowed exactly ONE hit before wandering off, meaning crew
		-- could never finish any prop on their own.
		local wantsToMove = not record.InReach
			and (record.Target ~= nil or bossDistance > Config.CREW_FOLLOW_DISTANCE)
		if wantsToMove and moved < Config.CREW_STUCK_DISTANCE then
			record.StuckFor = (record.StuckFor or 0) + (now - record.StuckSampleAt)
		else
			record.StuckFor = 0
		end
		record.StuckAnchor = root.Position
		record.StuckSampleAt = now
	end
	record.LastPosition = root.Position

	-- Opportunistic pickup on a slow cadence, whatever else they're doing.
	-- Crew brushing past an orb should hoover it rather than ignoring it
	-- because they happen to be mid-path to a prop.
	if now - (record.LastGrab or 0) > 0.35 then
		record.LastGrab = now
		LootService.CollectNearestFor(player, root.Position, Config.CREW_PICKUP_RADIUS)
	end

	if (record.StuckFor or 0) > Config.CREW_STUCK_TIME then
		record.StuckFor = 0
		record.Waypoints = nil
		record.PathAt = 0
		record.StuckStrikes = (record.StuckStrikes or 0) + 1

		-- ESCALATING RECOVERY. Just dropping the path (what this used to
		-- do) is useless when the bot is physically wedged on rubble — it
		-- recomputes the same route into the same obstacle. Each strike
		-- tries something progressively more forceful.
		local anchoredPart = nil
		for _, descendant in ipairs(model:GetDescendants()) do
			if descendant:IsA("BasePart") and descendant.Anchored then
				descendant.Anchored = false
				anchoredPart = anchoredPart or descendant.Name
			end
		end
		if anchoredPart and not record.WarnedAnchored then
			record.WarnedAnchored = true
			warn(("[MallLockdown] Crew '%s' was ANCHORED (part '%s') — unanchored it. Anchor is off in your Template rig?"):format(
				model.Name, anchoredPart))
		end
		pcall(function() root:SetNetworkOwner(nil) end)

		if record.StuckStrikes == 1 then
			-- Strike 1: hop + abandon this target. Clears low rubble and
			-- picks a different prop, which alone solves most snags.
			humanoid.Jump = true
			if record.Target then
				if claimedBy[record.Target] == record then
					claimedBy[record.Target] = nil
				end
				-- Remember what we couldn't reach, so findTarget doesn't
				-- immediately hand back the same unreachable prop and
				-- loop us straight into the same obstacle.
				record.Blocked = record.Blocked or {}
				record.Blocked[record.Target] = now + Config.CREW_BLOCK_MEMORY
			end
			record.Target = nil
		elseif record.StuckStrikes == 2 then
			-- Strike 2: shove out of the wedge. A short sideways+up
			-- impulse breaks the contact that MoveTo can't resolve.
			humanoid.Jump = true
			local sideways = root.CFrame.RightVector * (math.random() < 0.5 and -6 or 6)
			root.AssemblyLinearVelocity = sideways + Vector3.new(0, 18, 0)
			record.Target = nil
		else
			-- Strike 3+: genuinely wedged (fell out of the room, buried
			-- under debris, no navmesh). Teleport back to the boss. This
			-- is the last resort and the only guaranteed fix.
			record.StuckStrikes = 0
			record.Target = nil
			local behind = boss.CFrame * CFrame.new(
				((record.Slot % 2 == 0) and 3.5 or -3.5), 0, 5)
			model:PivotTo(behind)
			root.AssemblyLinearVelocity = Vector3.zero
			if not record.WarnedTeleport then
				record.WarnedTeleport = true
				warn(("[MallLockdown] Crew '%s' was badly stuck — recalled to the boss. (Logged once per bot.)"):format(model.Name))
			end
		end
	elseif (record.StuckStrikes or 0) > 0 and (record.StuckFor or 0) == 0 then
		-- Moving freely again: forget the escalation so a later, unrelated
		-- snag starts over at a gentle hop instead of teleporting.
		record.StuckStrikes = 0
	end

	-- Cleared once per tick BEFORE the priority chain, so only the swing
	-- branch below can set it true. Latching it anywhere else would leave
	-- the stuck detector permanently disabled for that bot.
	record.InReach = false

	-- PRIORITY 1: stay with the boss. Too far = nothing else matters.
	-- During lockdown they stop working entirely and run home with you,
	-- which is both correct behavior and stops them adding alarm.
	-- During lockdown they STOP smashing (no more alarm, and the run is
	-- about getting out) but keep hoovering orbs on the way home, which
	-- is exactly the loot you'd otherwise abandon in the sprint.
	-- HOLD anchors work to a designated spot instead of to the boss, so
	-- crew can be parked on a room and left there while you push ahead.
	local mode = crewMode[player] or MODES.LOOSE
	local anchor = boss.Position
	local anchorRadius = Config.CREW_LEASH_RADIUS
	if mode == MODES.HOLD and holdPoint[player] then
		anchor = holdPoint[player]
		anchorRadius = Config.CREW_HOLD_RADIUS
	end
	local anchorDistance = (anchor - root.Position).Magnitude

	-- FOLLOW is an explicit order to stop working, so it outranks having
	-- a target. Lockdown forces the same behaviour regardless of mode.
	local mustCatchUp = anchorDistance > anchorRadius
	if phase ~= "Calm" or mode == MODES.FOLLOW or mustCatchUp then
		record.Target = nil
		humanoid.WalkSpeed = Config.CREW_SPRINT_SPEED
		local goal
		if mode == MODES.HOLD and phase == "Calm" and holdPoint[player] then
			-- Return to the hold point, not to the boss.
			goal = anchor + Vector3.new(
				((record.Slot % 2 == 0) and 3 or -3), 0, record.Slot * 1.5)
		else
			goal = (boss.CFrame * CFrame.new(
				((record.Slot % 2 == 0) and 3 or -3),
				0,
				Config.CREW_FOLLOW_DISTANCE * 0.35 + record.Slot * 1.5)).Position
		end
		moveToward(record, goal)
		return
	end

	humanoid.WalkSpeed = Config.CREW_WALK_SPEED

	-- PRIORITY 2: keep a live target.
	local target = record.Target
	if target then
		local state = BreakableService.GetState(target)
		if not target.Parent or not state or state.broken then
			if claimedBy[target] == record then claimedBy[target] = nil end
			target = nil
			record.Target = nil
		end
	end
	if not target then
		-- In HOLD, props are judged against the hold point so crew work
		-- the room they were parked on instead of drifting after you.
		target = findTarget(root.Position, anchor, claimedBy, record, currentBossTarget(player), anchorRadius)
		if target then
			record.Target = target
			claimedBy[target] = record
			record.Waypoints = nil
		end
	end

	-- PRIORITY 3: nothing to smash -> SCAVENGE. This is where crew
	-- actually earn their keep: collecting adds no alarm at all, while
	-- extra smashing always does (modelling capped pure-damage crew at
	-- ~1.07x). Orbs they grab are banked to the boss's bag.
	if not target then
		local grabbed = LootService.CollectNearestFor(player, root.Position, Config.CREW_PICKUP_RADIUS)
		if not grabbed and bossDistance > Config.CREW_FOLLOW_DISTANCE then
			local behind = boss.CFrame * CFrame.new(
				((record.Slot % 2 == 0) and 3 or -3), 0, Config.CREW_FOLLOW_DISTANCE * 0.4)
			moveToward(record, behind.Position)
		end
		return
	end

	-- PRIORITY 4: close in and swing.
	local position = targetPosition(target)
	if not position then
		record.Target = nil
		return
	end

	local reach = (position - root.Position).Magnitude
	local clearShot = reach <= Config.CREW_REACH
		and hasLineOfSight(root, target, position, model)

	if not clearShot then
		record.InReach = false -- travelling OR blocked: stuck check stays ON
		if reach <= Config.CREW_REACH then
			-- Close enough but something solid is in the way. Keep walking
			-- so the navmesh routes us around it; if that never resolves,
			-- the stuck detector now escalates instead of us swinging at a
			-- shop window until the run ends.
			record.BlockedShots = (record.BlockedShots or 0) + 1
			if record.BlockedShots > Config.CREW_BLOCKED_SHOT_LIMIT then
				record.BlockedShots = 0
				if claimedBy[target] == record then claimedBy[target] = nil end
				record.Blocked = record.Blocked or {}
				record.Blocked[target] = now + Config.CREW_BLOCK_MEMORY
				record.Target = nil
				return
			end
		end
		moveToward(record, position)
		return
	end
	record.BlockedShots = 0

	-- Parked and swinging. The stuck detector reads this and stops
	-- counting, so a long prop (an ATM is 12 swings / 18s) gets finished.
	record.InReach = true

	-- In range: face the prop and swing.
	--
	-- "THEY JUST STAND THERE" BUGFIX: this used to hard-set
	-- root.CFrame every frame, which fights the Humanoid's own physics —
	-- the controller keeps trying to resolve movement while something
	-- teleports the root out from under it, and the bot stalls in place.
	-- Rotate with the Humanoid instead of overriding it.
	local flat = Vector3.new(position.X, root.Position.Y, position.Z)
	if (flat - root.Position).Magnitude > 0.1 then
		-- MoveTo toward the target keeps them oriented AND lets the walk
		-- animation play; the reach check above already stops them
		-- closing further, so this is a turn, not a charge.
		humanoid:MoveTo(flat)
	end

	if now - (record.LastSwing or 0) < Config.CREW_SWING_COOLDOWN then return end
	record.LastSwing = now

	local normal = (root.Position - position)
	normal = normal.Magnitude > 0.01 and normal.Unit or Vector3.new(0, 1, 0)

	-- THE key line: hitter is the BOSS, not the bot. Alarm, contracts,
	-- milestones and loot attribution all flow to the player who paid for
	-- the crew, through the exact same code path as their own swings.
	-- byProxy=true: credit stays with the boss, but their camera won't
	-- lurch every 1.5s per crew member.
	BreakableService.Damage(target, position, normal, player, Config.CREW_DAMAGE, true)
end

-- ---------------------------------------------------------
-- Roster management
-- ---------------------------------------------------------
local function destroyCrew(record)
	if not record then return end
	-- Drop the magnet registration first, or orbs would keep flying at a
	-- destroyed bot's last position until the self-clean noticed.
	if record.Root then
		LootService.UnregisterCollector(record.Root)
	end
	if record.Model and record.Model.Parent then
		record.Model:Destroy()
	end
end

local function spawnCrewMember(player, slot)
	local boss = bossRoot(player)
	if not boss then return nil end
	local spawnCF = boss.CFrame * CFrame.new(((slot % 2 == 0) and 4 or -4), 0, 5)

	-- Prefer YOUR authored R6 Template; only synthesize parts if it's
	-- genuinely absent, and say so exactly once instead of every spawn.
	local model, humanoid, root
	local template = findTemplate()
	if template then
		model, humanoid, root = buildFromTemplate(template, slot, spawnCF)
		if not model and not warnedNoTemplate then
			warnedNoTemplate = true
			warn(("[MallLockdown] Found '%s' but it has no Humanoid + HumanoidRootPart — using the fallback rig. Make sure it's a real R6 rig."):format(TEMPLATE_NAME))
		end
	elseif not warnedNoTemplate then
		warnedNoTemplate = true
		warn(("[MallLockdown] No crew '%s' model found (looked in CrewService, Modules, ServerStorage, ReplicatedStorage) — using the fallback part rig."):format(TEMPLATE_NAME))
	end
	if not model then
		model, humanoid, root = buildCrewRig(slot, spawnCF)
	end
	-- Loot orbs now magnet to crew as well as to players. Registering the
	-- root here (instead of LootService requiring CrewService) keeps the
	-- dependency one-way: CrewService -> LootService, no cycle.
	LootService.RegisterCollector(root, player)

	return {
		Model = model, Humanoid = humanoid, Root = root, Slot = slot,
		LastSwing = 0, StuckFor = 0, LastPosition = root.Position,
		HasAnimateScript = model:GetAttribute("HasAnimateScript") == true,
	}
end

-- Reconcile the live roster against what the player owns. Called on
-- purchase, spawn, and join — it is idempotent, so calling it extra
-- times is always safe.
function CrewService.Sync(player)
	-- Master switch: shelved feature. Clear anything already out and stop.
	if not Config.CREW_ENABLED then
		CrewService.ClearFor(player)
		return
	end
	-- REJOIN BUGFIX: this used to `return` when the profile wasn't loaded
	-- yet. DataService loads ASYNC, so on join it is ALWAYS nil for the
	-- first moment — crew silently never spawned and nothing retried.
	-- Wait for the profile (and a body to spawn beside) instead.
	local deadline = os.clock() + 30
	while player.Parent and not DataService.Get(player) and os.clock() < deadline do
		task.wait(0.2)
	end
	if not player.Parent or not DataService.Get(player) then return end

	-- Need a living boss to spawn next to, or every crew member would
	-- appear at the world origin.
	while player.Parent and not bossRoot(player) and os.clock() < deadline do
		task.wait(0.2)
	end
	if not player.Parent or not bossRoot(player) then return end

	-- Sync now YIELDS, so two overlapping calls (join + CharacterAdded +
	-- purchase) could both pass the checks above and each spawn a full
	-- roster. One-at-a-time per player.
	if syncing[player] then return end
	syncing[player] = true
	local ok, err = pcall(function()

	local wanted = Gear.Value("Crew", DataService.GetGearLevel(player, "Crew"))
	local roster = crews[player]
	if not roster then
		roster = {}
		crews[player] = roster
	end

	-- Remove extras (shouldn't happen, but keeps the invariant honest).
	for slot = #roster, wanted + 1, -1 do
		destroyCrew(roster[slot])
		roster[slot] = nil
	end

	-- Add missing / replace dead ones.
	for slot = 1, wanted do
		local existing = roster[slot]
		if not existing or not existing.Model.Parent then
			if existing then destroyCrew(existing) end
			local record = spawnCrewMember(player, slot)
			if record then roster[slot] = record end
		end
	end

	-- Tell the client how many they have so the command chip shows up
	-- (and hides again if they somehow have none).
	if crewStateRemote then
		crewStateRemote:FireClient(player, crewMode[player] or MODES.LOOSE, wanted)
	end

	end)
	syncing[player] = nil
	if not ok then
		warn(("[MallLockdown] Crew sync failed for %s: %s"):format(player.Name, tostring(err)))
	end
end

-- Server-validated mode switch. The client sends only a name.
function CrewService.SetMode(player, mode)
	local valid = (mode == MODES.LOOSE or mode == MODES.HOLD or mode == MODES.FOLLOW)
	if not valid then return end
	crewMode[player] = mode

	if mode == MODES.HOLD then
		-- Hold WHERE THE BOSS STANDS when the order is given. Capturing it
		-- once (rather than tracking the player) is the whole point.
		local root = bossRoot(player)
		holdPoint[player] = root and root.Position or nil
		if not holdPoint[player] then
			crewMode[player] = MODES.LOOSE -- no body to anchor to
		end
	else
		holdPoint[player] = nil
	end

	-- Drop targets so the new order takes effect immediately instead of
	-- after each bot finishes whatever it was mid-way through.
	local roster = crews[player]
	if roster then
		for _, record in pairs(roster) do
			record.Target = nil
			record.Waypoints = nil
			record.PathAt = 0
		end
	end

	if crewStateRemote then
		crewStateRemote:FireClient(player, crewMode[player], roster and #roster or 0)
	end
end

function CrewService.GetMode(player)
	return crewMode[player] or MODES.LOOSE
end

function CrewService.ClearFor(player)
	local roster = crews[player]
	if not roster then return end
	for _, record in pairs(roster) do
		destroyCrew(record)
	end
	crews[player] = nil
end

-- Between runs: put everyone back with their boss instead of leaving
-- them standing in a room that just got deleted.
function CrewService.RegroupAll()
	for player, roster in pairs(crews) do
		local boss = bossRoot(player)
		if boss then
			for slot, record in pairs(roster) do
				record.Target = nil
				record.Waypoints = nil
				if record.Root and record.Root.Parent then
					record.Root.CFrame = boss.CFrame * CFrame.new(((slot % 2 == 0) and 4 or -4), 0, 5)
				end
			end
		end
	end
end

function CrewService.Init()
	if not Config.CREW_ENABLED then
		Log.boot("Crew", "CrewService disabled (Config.CREW_ENABLED = false) — crew shelved.")
		return
	end
	heistService = require(Modules:WaitForChild("HeistService"))

	crewStateRemote = Remotes.Get(Remotes.CREW_STATE)
	Remotes.Get(Remotes.CREW_MODE).OnServerEvent:Connect(function(player, mode)
		if typeof(mode) ~= "string" then return end
		CrewService.SetMode(player, mode)
	end)

	-- Track what each boss is personally smashing so their crew can pick
	-- DIFFERENT props. Crew hits also report the boss as hitter, so those
	-- are filtered out by checking whether any crew member currently
	-- claims that model — otherwise a crew swing would mark the prop as
	-- "the boss's" and the whole crew would abandon it.
	BreakableService.OnDamaged(function(model, _hitPos, _health, _maxHealth, hitter)
		if not hitter or not hitter:IsA("Player") then return end
		local roster = crews[hitter]
		if roster then
			for _, record in pairs(roster) do
				if record.Target == model then return end -- a crew swing, not the boss
			end
		end
		bossFocus[hitter] = { Model = model, At = os.clock() }
	end)

	-- REJOIN BUGFIX pt.2: the old code hooked CharacterAdded but never
	-- synced on JOIN itself, so a returning player with paid crew got
	-- nothing until they happened to respawn.
	local function hookPlayer(player)
		player.CharacterAdded:Connect(function()
			-- Rebuild next to the fresh body, not wherever they died.
			task.wait(0.6)
			CrewService.ClearFor(player)
			task.spawn(CrewService.Sync, player)
		end)
		task.spawn(CrewService.Sync, player) -- Sync waits for data + body
	end

	Players.PlayerAdded:Connect(hookPlayer)
	for _, player in ipairs(Players:GetPlayers()) do
		hookPlayer(player)
	end

	Players.PlayerRemoving:Connect(function(player)
		CrewService.ClearFor(player)
		bossFocus[player] = nil
		crewMode[player] = nil
		holdPoint[player] = nil
	end)

	-- One shared heartbeat for every crew member on the server. Claims are
	-- rebuilt per frame from live records so a destroyed bot can't hold a
	-- prop hostage.
	RunService.Heartbeat:Connect(function(dt)
		local claimedBy = {}
		for _, roster in pairs(crews) do
			for _, record in pairs(roster) do
				if record.Target then claimedBy[record.Target] = record end
			end
		end
		for player, roster in pairs(crews) do
			if player.Parent then
				for _, record in pairs(roster) do
					-- One bad bot must never break the others.
					local ok, err = pcall(tickCrew, player, record, claimedBy, dt)
					if not ok then
						warn(("[MallLockdown] Crew tick error: %s"):format(tostring(err)))
					end
				end
			end
		end
	end)

	Log.boot("Crew", "CrewService ready (hired NPC smashers)")
end

return CrewService
