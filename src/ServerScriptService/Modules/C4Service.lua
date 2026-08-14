-- ============================================================
-- MALL LOCKDOWN · C4 breaching charges
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  C4Service
--
-- Plant a charge on any surface, it beeps down, then detonates: 8 damage
-- to every breakable in radius plus a large multi-point voxel crater.
--
-- DESIGN: charges are a PER-RUN RESOURCE, not a permanent buff. You buy
-- how many you carry (Gear line "Charges"), they're consumed on use, and
-- they refill on run reset. That keeps C4 a decision — "do I blow the
-- vault now or save it for the way out" — rather than a strictly better
-- hammer.
--
-- THE COST IS NOISE. Config.C4_ALARM is large on purpose: C4 clears a
-- room instantly, so the trade is that lockdown arrives much sooner.
-- Without that it would dominate the hammer outright.
--
-- SERVER AUTHORITY: the client sends only an aim direction. Range, charge
-- count, phase, cooldown and damage are all decided here. There is no
-- path where a client names a position, a damage number, or a charge.
-- ============================================================

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Gear = require(Shared:WaitForChild("Gear"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))
local integrityService = require(Modules:WaitForChild("IntegrityService"))
local BreakableService = require(Modules:WaitForChild("BreakableService"))

local C4Service = {}

local heistService = nil   -- late-required (HeistService pulls in a lot)
local voxelService = nil   -- optional

local remaining = {}       -- [Player] = charges left this run
local planting = {}        -- [Player] = true while a plant is resolving
local liveCharges = {}     -- [Model] = true, for cleanup on reset

local function chargesFor(player)
	return Gear.Value("Charges", DataService.GetGearLevel(player, "Charges"))
end

local function sendState(player)
	local max = chargesFor(player)
	Remotes.Get(Remotes.C4_STATE):FireClient(player, remaining[player] or max, max)
end

function C4Service.Refill(player)
	remaining[player] = chargesFor(player)
	sendState(player)
end

-- Developer product grant. Adds ON TOP of the per-run allowance rather
-- than setting it, so buying a pack mid-run never REDUCES what you had.
-- Works even at Charges gear level 1 (0 owned) — that's how a player
-- discovers C4 exists without buying the gear line first.
function C4Service.AddCharges(player, count)
	if type(count) ~= "number" or count <= 0 then return false end
	if remaining[player] == nil then C4Service.Refill(player) end
	remaining[player] = (remaining[player] or 0) + math.floor(count)
	sendState(player)
	-- Make sure they actually have the tool to use them with.
	local ok, PrototypeSetup = pcall(function()
		return require(Modules:WaitForChild("PrototypeSetup"))
	end)
	if ok and PrototypeSetup and PrototypeSetup.GiveC4 then
		PrototypeSetup.GiveC4(player, true)
	end
	return true
end

function C4Service.RefillAll()
	for _, player in ipairs(Players:GetPlayers()) do
		C4Service.Refill(player)
	end
end

-- ---------------------------------------------------------
-- The charge model
-- ---------------------------------------------------------
local function buildCharge(cframe)
	local model = Instance.new("Model")
	model.Name = "PlantedC4"

	local body = Instance.new("Part")
	body.Name = "Body"
	body.Size = Vector3.new(1.6, 0.5, 1.1)
	body.CFrame = cframe
	body.Color = Color3.fromRGB(58, 58, 64)
	body.Material = Enum.Material.SmoothPlastic
	body.Anchored = true
	body.CanCollide = false
	body.CanQuery = false -- never let it block the hammer's own raycast
	body.CanTouch = false
	body.Parent = model
	model.PrimaryPart = body

	-- Blinking light: the only readable countdown at a glance.
	local light = Instance.new("Part")
	light.Name = "Light"
	light.Size = Vector3.new(0.28, 0.28, 0.28)
	light.CFrame = cframe * CFrame.new(0.5, 0.3, 0)
	light.Color = Color3.fromRGB(255, 60, 50)
	light.Material = Enum.Material.Neon
	light.Anchored = true
	light.CanCollide = false
	light.CanQuery = false
	light.CanTouch = false
	light.Parent = model

	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(255, 70, 60)
	glow.Range = 8
	glow.Brightness = 2
	glow.Parent = light

	-- Taped-on look so it reads as stuck to the surface, not floating.
	local strap = Instance.new("Part")
	strap.Name = "Strap"
	strap.Size = Vector3.new(1.75, 0.12, 1.25)
	strap.CFrame = cframe * CFrame.new(0, -0.2, 0)
	strap.Color = Color3.fromRGB(210, 190, 90)
	strap.Material = Enum.Material.SmoothPlastic
	strap.Anchored = true
	strap.CanCollide = false
	strap.CanQuery = false
	strap.CanTouch = false
	strap.Parent = model

	model.Parent = workspace
	return model, body, light
end

-- Accelerating beep + blink. Reading the fuse should be possible from
-- across the room without a UI element.
local function runFuse(model, body, light, fuse)
	task.spawn(function()
		local elapsed = 0
		while elapsed < fuse and model.Parent do
			-- Interval shrinks from ~0.45s down to ~0.08s.
			local progress = elapsed / fuse
			local interval = 0.45 - (0.37 * progress)

			light.Material = Enum.Material.Neon
			light.Color = Color3.fromRGB(255, 60, 50)
			local pointLight = light:FindFirstChildOfClass("PointLight")
			if pointLight then pointLight.Brightness = 6 end

			local sound = Instance.new("Sound")
			sound.SoundId = Config.C4_SOUND_BEEP
			sound.Volume = 0.5
			sound.PlaybackSpeed = 1 + progress * 0.8 -- pitch climbs
			sound.Parent = body
			sound:Play()
			Debris:AddItem(sound, 1)

			task.wait(interval * 0.35)
			if not model.Parent then return end
			light.Color = Color3.fromRGB(90, 25, 22)
			if pointLight then pointLight.Brightness = 0.6 end
			task.wait(interval * 0.65)

			elapsed += interval
		end
	end)
end

-- ---------------------------------------------------------
-- Detonation
-- ---------------------------------------------------------
local function detonate(model, body, owner, damageMult, radiusMult)
	if not model.Parent then return end
	-- Demo Expert pass makes ONE charge per run double-strength. The
	-- multipliers are resolved at PLANT time and carried here, so the
	-- charge is spent even if the pass state changes mid-fuse.
	damageMult = damageMult or 1
	radiusMult = radiusMult or 1
	local position = body.Position
	liveCharges[model] = nil
	model:Destroy()

	-- FX for everyone; the client owns shake/particles.
	Remotes.Get(Remotes.C4_BLAST):FireAllClients(position)

	local boom = Instance.new("Sound")
	boom.SoundId = Config.C4_SOUND_BOOM
	boom.Volume = 1
	boom.PlaybackSpeed = 0.5
	boom.RollOffMaxDistance = 250
	local host = Instance.new("Part")
	host.Size = Vector3.one
	host.CFrame = CFrame.new(position)
	host.Anchored = true
	host.CanCollide = false
	host.CanQuery = false
	host.Transparency = 1
	host.Parent = workspace
	boom.Parent = host
	boom:Play()
	Debris:AddItem(host, 4)

	-- ── DAMAGE EVERY BREAKABLE IN RADIUS ──
	-- Iterate the tag rather than a spatial query so a prop whose body is
	-- nested inside a model still resolves correctly.
	local hitCount = 0
	for _, tagged in ipairs(CollectionService:GetTagged("BreakableWall")) do
		local state = BreakableService.GetState(tagged)
		if state and not state.broken then
			local bodyPart = state.body
			if not bodyPart and tagged:IsA("BasePart") then bodyPart = tagged end
			if bodyPart and bodyPart.Parent then
				local distance = (bodyPart.Position - position).Magnitude
				if distance <= Config.C4_DAMAGE_RADIUS * radiusMult then
					local normal = bodyPart.Position - position
					normal = normal.Magnitude > 0.01 and normal.Unit or Vector3.yAxis
					-- byProxy = true: the blast shouldn't rattle the
					-- planter's camera once per prop destroyed.
					BreakableService.Damage(tagged, bodyPart.Position, normal,
						owner, math.floor(Config.C4_DAMAGE * damageMult), true)
					hitCount += 1
				end
			end
		end
	end

	-- ── THE CRATER ──
	-- Several offset carves instead of one huge sphere: a single carve
	-- reads as a suspiciously perfect ball, while scattered points look
	-- like an actual explosion tore through.
	if voxelService and voxelService.Available then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local ignore = {}
		for _, name in ipairs({ "DebrisBin", "LootBin", "VoxelDebris", "VoxelCache",
			"CrewBin", "__Destruction", "Entities", "HitboxDebug" }) do
			local found = workspace:FindFirstChild(name)
			if found then table.insert(ignore, found) end
		end
		for _, other in ipairs(Players:GetPlayers()) do
			if other.Character then table.insert(ignore, other.Character) end
		end
		params.FilterDescendantsInstances = ignore

		-- One explosion = one hit against each wall's surface budget, even
		-- though it fires several carves at the same wall.
		if voxelService.BeginBatch then voxelService.BeginBatch() end

		local rng = Random.new()
		for i = 1, Config.C4_CARVE_POINTS do
			-- First point is dead centre; the rest scatter around it.
			local offset = Vector3.zero
			if i > 1 then
				offset = Vector3.new(
					(rng:NextNumber() - 0.5) * 2,
					(rng:NextNumber() - 0.5) * 2,
					(rng:NextNumber() - 0.5) * 2
				).Unit * (rng:NextNumber() * Config.C4_CARVE_SPREAD)
			end
			local point = position + offset

			-- Find real geometry near this point to carve. Casting from
			-- the blast centre outward means we only carve surfaces that
			-- actually face the explosion.
			local direction = (point - position)
			if direction.Magnitude < 0.1 then direction = Vector3.new(0, -1, 0) end
			local result = workspace:Raycast(position,
				direction.Unit * Config.C4_CARVE_RADIUS * radiusMult, params)
			if result and result.Instance then
				-- MUST pass the radius explicitly. Carve() otherwise falls
				-- back to the per-swing hammer radius, which is why the C4
				-- crater came out exactly hammer-sized.
				--
				-- Centre point gets the full radius; outer points taper so
				-- the crater has a deep middle and ragged edges instead of
				-- being one uniform blob.
				local pointRadius = (i == 1)
					and Config.C4_BLAST_CARVE_RADIUS * radiusMult
					or Config.C4_BLAST_CARVE_RADIUS * radiusMult * rng:NextNumber(0.45, 0.8)
				voxelService.Carve(result.Instance, result.Position, nil, pointRadius)
			end
		end

		if voxelService.EndBatch then voxelService.EndBatch() end
	end

	-- ── ALARM ──
	-- Charged to the planter so their Muffler applies, same as a swing.
	if heistService then
		heistService.AddAlarm(Config.C4_ALARM, owner)
	end

	-- ── SELF DAMAGE ──
	-- Standing in your own blast should hurt. Not lethal from full health,
	-- but enough that you learn to back off.
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if humanoid and root and humanoid.Health > 0 then
			local distance = (root.Position - position).Magnitude
			if distance <= Config.C4_DAMAGE_RADIUS then
				local falloff = 1 - (distance / Config.C4_DAMAGE_RADIUS)
				humanoid:TakeDamage(Config.C4_SELF_DAMAGE * falloff)
			end
		end
	end

	if Config.DEBUG_HITS then
		Log.verbose("C4", ("C4 detonated: %d prop(s) in radius"):format(hitCount))
	end
end

-- ---------------------------------------------------------
-- Planting
-- ---------------------------------------------------------
local function onPlant(player, aimDirection)
	if typeof(aimDirection) ~= "Vector3" then
		integrityService.FlagMalformed(player, "C4_TYPE")
		return
	end
	if aimDirection.Magnitude ~= aimDirection.Magnitude then
		integrityService.FlagMalformed(player, "C4_NAN")
		return
	end
	if aimDirection.Magnitude < 0.5 or aimDirection.Magnitude > 1.5 then
		integrityService.FlagMalformed(player, "C4_MAGNITUDE")
		return
	end
	aimDirection = aimDirection.Unit

	-- Charges are hard-capped per run, so spamming this can't mint C4 —
	-- but it CAN burn server raycasts. 12 in 10s is far above any real
	-- loadout (max is 5 charges/run).
	integrityService.CheckRate(player, "C4_RATE", 12, 10)
	-- At Hard tier the plant is dropped outright. A degraded explosion
	-- makes no sense, and the charge is silently not consumed either.
	if integrityService.ShouldDrop(player) then return end

	if planting[player] then return end -- one plant at a time
	if not DataService.Get(player) then return end

	-- Charges are consumed per run; refill happens on reset.
	if remaining[player] == nil then C4Service.Refill(player) end
	if (remaining[player] or 0) <= 0 then
		Remotes.Get(Remotes.NOTICE):FireClient(player, "No charges left this run.")
		return
	end

	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not head or not humanoid or humanoid.Health <= 0 then return end

	-- Must be holding the C4 tool. Same posture as the hammer check.
	if not character:FindFirstChild(Config.C4_TOOL_NAME) then return end

	planting[player] = true

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = {}
	for _, name in ipairs({ "DebrisBin", "LootBin", "VoxelDebris", "VoxelCache",
		"CrewBin", "__Destruction", "Entities", "HitboxDebug" }) do
		local found = workspace:FindFirstChild(name)
		if found then table.insert(ignore, found) end
	end
	for _, other in ipairs(Players:GetPlayers()) do
		if other.Character then table.insert(ignore, other.Character) end
	end
	params.FilterDescendantsInstances = ignore

	local result = workspace:Raycast(head.Position,
		aimDirection * Config.C4_PLANT_RANGE, params)

	if not result or not result.Instance then
		planting[player] = false
		Remotes.Get(Remotes.NOTICE):FireClient(player, "Aim at a surface to plant.")
		return
	end

	-- Sit flush on the surface, oriented to its normal.
	local plantCF = CFrame.lookAt(result.Position + result.Normal * 0.3,
		result.Position + result.Normal * 1.3) * CFrame.Angles(math.rad(90), 0, 0)

	remaining[player] = remaining[player] - 1
	sendState(player)

	-- Spend the Demo Expert charge now, so the player sees the notice at
	-- plant time rather than being surprised by the blast size.
	local damageMult, radiusMult = 1, 1
	do
		local okM, Monetization = pcall(function()
			return require(Modules:WaitForChild("MonetizationService"))
		end)
		if okM and Monetization and Monetization.ConsumeUltraCharge then
			damageMult, radiusMult = Monetization.ConsumeUltraCharge(player)
		end
	end

	local model, body, light = buildCharge(plantCF)
	liveCharges[model] = true
	runFuse(model, body, light, Config.C4_FUSE)

	planting[player] = false

	task.delay(Config.C4_FUSE, function()
		detonate(model, body, player, damageMult, radiusMult)
	end)

	if Config.DEBUG_HITS then
		Log.verbose("C4", ("%s planted C4 on %s (%d left)"):format(
			player.Name, result.Instance.Name, remaining[player]))
	end
end

-- ---------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------
-- Run reset: clear unexploded charges and refill everyone.
function C4Service.ResetRun()
	for model in pairs(liveCharges) do
		if model and model.Parent then model:Destroy() end
	end
	table.clear(liveCharges)
	C4Service.RefillAll()
	local okM, Monetization = pcall(function()
		return require(Modules:WaitForChild("MonetizationService"))
	end)
	if okM and Monetization and Monetization.RefillUltraAll then
		Monetization.RefillUltraAll()
	end
end

function C4Service.Init()
	heistService = require(Modules:WaitForChild("HeistService"))
	local ok, result = pcall(function()
		return require(Modules:WaitForChild("VoxelService"))
	end)
	if ok then voxelService = result end

	Remotes.Get(Remotes.PLANT_C4).OnServerEvent:Connect(onPlant)

	local function hookPlayer(player)
		task.spawn(function()
			while player.Parent and not DataService.Get(player) do task.wait(0.2) end
			if player.Parent then C4Service.Refill(player) end
		end)
		player.CharacterAdded:Connect(function()
			task.wait(0.5)
			if player.Parent then sendState(player) end
		end)
	end
	Players.PlayerAdded:Connect(hookPlayer)
	for _, player in ipairs(Players:GetPlayers()) do hookPlayer(player) end

	Players.PlayerRemoving:Connect(function(player)
		remaining[player] = nil
		planting[player] = nil
	end)

	Log.boot("C4", "C4Service ready (breaching charges)")
end

return C4Service
