-- ============================================================
-- MALL LOCKDOWN · Security cameras
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  CameraService
--
-- The antagonist the game was missing.
--
-- ── THE PROBLEM THIS SOLVES ──
-- Before this, nothing in the mall opposed the player. Lockdown set a
-- phase, tinted the screen and started a clock — but nothing could see
-- you, chase you, or catch you. "Get caught" wasn't an event; you could
-- only run out of time. So the optimal play was always to smash
-- everything as fast as possible, and the alarm meter — which LOOKS like
-- a stealth-vs-greed dial — had no gameplay attached to it.
--
-- ── WHY CAMERAS AND NOT GUARDS ──
-- Crew bots were shelved because NPC pathfinding through procedurally
-- chained rooms full of debris was not shippable. Guards are the same
-- problem with higher stakes: a guard that wedges on a doorway is worse
-- than no guard at all.
--
-- A camera is STATIC. It has a position, a facing, a cone, and a
-- raycast. No navigation, no stuck detection, no recovery logic. It
-- cannot break in a way that ruins a run — worst case it fails to spot
-- you, which is invisible.
--
-- ── WHAT IT DOES TO THE LOOP ──
-- Standing in a cone builds alarm continuously. That means:
--   * ROUTE matters. Hugging a wall is now different from sprinting
--     down the middle of a corridor.
--   * The Muffler upgrade finally has a second job — it damps camera
--     detection exactly like it damps smashing noise.
--   * There is a reason to be careful, which is the thing the alarm
--     meter always implied but never had.
--
-- Deliberately NOT instant-fail. Getting spotted accelerates lockdown;
-- it does not end your run. An instant bust from an unseen camera in a
-- procedurally generated room would be pure frustration.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Log = require(Shared:WaitForChild("Log"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))

local CameraService = {}

local TAG = "SecurityCamera"

-- Late-bound: HeistService owns the alarm and requires half the
-- codebase, so a top-level require here risks a cycle.
local heistService = nil
local function getHeist()
	if heistService then return heistService end
	local ok, result = pcall(function()
		return require(Modules:WaitForChild("HeistService"))
	end)
	if ok then heistService = result end
	return heistService
end

-- [camera] = { Lens, Light, Base, SweepPhase, SeenBy = {player=true} }
local cameras = {}
local lastTick = 0

-- ---------------------------------------------------------
-- Building
-- ---------------------------------------------------------
local function makePart(parent, name, size, cf, color, material)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- Mounts a camera. `cf` should sit at ceiling height with LookVector
-- pointing the way it watches.
function CameraService.Spawn(parent, cf)
	if not Config.CAMERA_ENABLED then return nil end

	local model = Instance.new("Model")
	model.Name = "SecurityCamera"

	-- Wall bracket
	makePart(model, "Mount", Vector3.new(0.4, 0.4, 0.9), cf * CFrame.new(0, 0, 0.45),
		Color3.fromRGB(60, 62, 70), Enum.Material.Metal)

	-- Body. This is the part that rotates as it sweeps.
	local body = makePart(model, "Body", Vector3.new(1.1, 0.9, 1.6), cf,
		Color3.fromRGB(38, 40, 48), Enum.Material.Metal)
	model.PrimaryPart = body

	-- Lens: the read. Green = idle, red = it has you.
	local lens = makePart(model, "Lens", Vector3.new(0.45, 0.45, 0.2),
		cf * CFrame.new(0, 0, -0.8), Color3.fromRGB(90, 255, 130), Enum.Material.Neon)

	-- A visible beam so the cone is READABLE. A detection volume the
	-- player cannot see is just an unfair trap.
	local beam = makePart(model, "Beam",
		Vector3.new(0.25, 0.25, Config.CAMERA_RANGE),
		cf * CFrame.new(0, 0, -Config.CAMERA_RANGE * 0.5),
		Color3.fromRGB(90, 255, 130), Enum.Material.Neon)
	beam.Transparency = 0.82

	local light = Instance.new("SpotLight")
	light.Face = Enum.NormalId.Front
	light.Range = Config.CAMERA_RANGE
	light.Angle = Config.CAMERA_FOV
	light.Brightness = 1.2
	light.Color = Color3.fromRGB(120, 255, 150)
	light.Parent = lens

	model.Parent = parent
	CollectionService:AddTag(model, TAG)

	cameras[model] = {
		Body = body,
		Lens = lens,
		Beam = beam,
		Light = light,
		BaseCF = cf,
		-- Random phase so a corridor of cameras doesn't sweep in unison,
		-- which would create a single safe window instead of a rhythm to
		-- read.
		Phase = math.random() * math.pi * 2,
		Alerted = {},
	}
	return model
end

local function forget(model)
	cameras[model] = nil
end

-- ---------------------------------------------------------
-- Detection
-- ---------------------------------------------------------
local function canSee(state, root)
	local origin = state.Lens.Position
	local delta = root.Position - origin
	local distance = delta.Magnitude
	if distance > Config.CAMERA_RANGE then return false end

	-- Cone test before the raycast: dot product is nearly free, a
	-- raycast is not, and most players most frames are out of the cone.
	local facing = state.Body.CFrame.LookVector
	local cosAngle = facing:Dot(delta.Unit)
	if cosAngle < math.cos(Config.CAMERA_FOV * 0.5) then return false end

	-- Line of sight. Walls, shutters and props all block — which is what
	-- makes hugging cover meaningful.
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {
		root.Parent,                       -- the player's own character
		workspace:FindFirstChild("Entities") or root,
	}
	local hit = workspace:Raycast(origin, delta, params)
	return hit == nil
end

-- ---------------------------------------------------------
-- Tick
-- ---------------------------------------------------------
local function step(dt)
	local heist = getHeist()
	if not heist then return end

	-- Cameras only matter during the CALM phase. Once lockdown starts
	-- the alarm is already full and being spotted means nothing — at
	-- that point the run is a footrace, not a stealth problem.
	local calm = heist.GetPhase and heist.GetPhase() == "Calm"

	local players = Players:GetPlayers()
	local now = os.clock()

	for model, state in pairs(cameras) do
		if not model.Parent then
			forget(model)
		else
			-- Sweep. Purely cosmetic in that it changes WHERE the cone
			-- points, which is the whole gameplay: a camera that never
			-- moves is a wall you learn once and ignore forever.
			if Config.CAMERA_SWEEP_ARC > 0 then
				local angle = math.sin(now * Config.CAMERA_SWEEP_SPEED + state.Phase)
					* Config.CAMERA_SWEEP_ARC
				local swept = state.BaseCF * CFrame.Angles(0, angle, 0)
				state.Body.CFrame = swept
				state.Lens.CFrame = swept * CFrame.new(0, 0, -0.8)
				state.Beam.CFrame = swept * CFrame.new(0, 0, -Config.CAMERA_RANGE * 0.5)
			end

			local spottedAnyone = false
			for _, player in ipairs(players) do
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				if root and humanoid and humanoid.Health > 0 and calm then
					if canSee(state, root) then
						spottedAnyone = true
						-- Alarm scales with dt so it's framerate-independent.
						-- Muffler is applied downstream by AddAlarm, so a
						-- kitted player is genuinely stealthier.
						heist.AddAlarm(Config.CAMERA_ALARM_PER_SECOND * dt, player)

						if not state.Alerted[player] then
							state.Alerted[player] = true
							Remotes.Get(Remotes.NOTICE):FireClient(player, "SPOTTED")
							Log.verbose("Camera", "%s spotted by %s", player.Name, model.Name)
						end
					else
						state.Alerted[player] = nil
					end
				else
					state.Alerted[player] = nil
				end
			end

			-- Lens colour is the feedback loop. Red means "you are
			-- actively being watched right now."
			local tint = spottedAnyone and Color3.fromRGB(255, 70, 60)
				or Color3.fromRGB(90, 255, 130)
			state.Lens.Color = tint
			state.Beam.Color = tint
			-- Light is optional: a hand-placed Studio camera adopted in
			-- Init may have no SpotLight at all, and indexing nil here
			-- would throw every tick and silently kill the whole loop.
			if state.Light then state.Light.Color = tint end
			state.Beam.Transparency = spottedAnyone and 0.62 or 0.82
		end
	end
end

-- ---------------------------------------------------------
-- Init
-- ---------------------------------------------------------
function CameraService.Init()
	if not Config.CAMERA_ENABLED then
		Log.boot("Camera", "CameraService disabled (Config.CAMERA_ENABLED = false)")
		return
	end

	-- Adopt any cameras placed by hand in Studio.
	for _, model in ipairs(CollectionService:GetTagged(TAG)) do
		if not cameras[model] and model.PrimaryPart then
			cameras[model] = {
				Body = model.PrimaryPart,
				Lens = model:FindFirstChild("Lens") or model.PrimaryPart,
				Beam = model:FindFirstChild("Beam") or model.PrimaryPart,
				Light = model:FindFirstChildWhichIsA("SpotLight", true),
				BaseCF = model.PrimaryPart.CFrame,
				Phase = math.random() * math.pi * 2,
				Alerted = {},
			}
		end
	end
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(forget)

	Players.PlayerRemoving:Connect(function(player)
		for _, state in pairs(cameras) do
			state.Alerted[player] = nil
		end
	end)

	-- Throttled: detection at 10Hz is indistinguishable from per-frame
	-- to a player, and costs a fraction of the raycasts.
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		local dt = now - lastTick
		if dt < Config.CAMERA_TICK then return end
		lastTick = now
		step(dt)
	end)

	Log.boot("Camera", "CameraService ready (static cone detection)")
end

-- ---------------------------------------------------------
-- Diagnostics
-- ---------------------------------------------------------
-- Command Bar tool. Deliberately raw print() like VoxelService.Diagnose
-- so it works with Log.Level = SILENT, which is the ship setting — you
-- should never have to edit config just to answer "is it on?".
--
--   require(game.ServerScriptService.Modules.CameraService).Diagnose()
--
function CameraService.Diagnose()
	print("---- CameraService ----")
	print(("  CAMERA_ENABLED     : %s"):format(tostring(Config.CAMERA_ENABLED)))
	print(("  CAMERA_MIN_DEPTH   : %s"):format(tostring(Config.CAMERA_MIN_DEPTH)))
	print(("  CAMERA_ROOM_CHANCE : %s"):format(tostring(Config.CAMERA_ROOM_CHANCE)))
	print(("  CAMERA_RANGE       : %s"):format(tostring(Config.CAMERA_RANGE)))

	local tracked = 0
	for _ in pairs(cameras) do tracked += 1 end
	local tagged = #CollectionService:GetTagged(TAG)
	print(("  tracked in memory  : %d"):format(tracked))
	print(("  tagged in Workspace: %d"):format(tagged))

	if tagged == 0 then
		print("  >> No cameras exist. They spawn per wing room, so:")
		print(("     - you must be at wing depth >= %d"):format(Config.CAMERA_MIN_DEPTH))
		print(("     - each qualifying room rolls a %d%% chance"):format(
			math.floor(Config.CAMERA_ROOM_CHANCE * 100)))
		print("     Walk 3-4 rooms deep, then run this again.")
	else
		for model, state in pairs(cameras) do
			local where = model.Parent and model.Parent:GetFullName() or "<orphaned>"
			print(("     %s @ %s  pos=%s"):format(
				model.Name, where, tostring(state.Body.Position)))
		end
	end

	local heist = getHeist()
	if not heist then
		print("  >> HeistService NOT reachable — cameras cannot add alarm.")
	else
		local phase = heist.GetPhase and heist.GetPhase() or "?"
		print(("  heist phase        : %s%s"):format(phase,
			phase == "Calm" and "" or "   (cameras only fire during Calm)"))
	end
	print("-----------------------")
end

return CameraService
