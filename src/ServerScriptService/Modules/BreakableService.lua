-- ============================================================
-- MALL HEIST · Step 1: Destruction Prototype (v2)
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  BreakableService
--
-- The heart of the game.
--
-- THE PRE-FRAGMENTED CHUNK SWAP, V2 (matches the original plan doc):
-- Intact wall = ONE big visible part ("Body") you can walk into.
-- Hidden inside the model is a folder of pre-made chunks
-- ("Chunks": anchored, invisible, non-colliding).
--   * Every hit  -> Body flashes white + jiggles; a few cosmetic
--     chips burst from the impact point (real material loss needs
--     CSG/voxels — chips sell the same fantasy at zero cost).
--   * Killing hit -> Body hides and disables; the chunk grid reveals
--     in the exact footprint and bursts outward. The "swap".
--   * Respawn -> chunks re-hidden, Body restored exactly.
--
-- STEP 2 HOOK (now in use): BreakableService.OnBroken(model, position,
-- lootId, hitter). LootService subscribes to spawn drops; hitter is
-- passed for future "breaker gets first dibs" mechanics.
-- ============================================================

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

-- Optional voxel layer. Required lazily inside Init so that a missing or
-- broken voxel module can NEVER stop the core destruction loop loading.
local VoxelService = nil

local TAG = "BreakableWall"

local BreakableService = {}

local rng = Random.new()
local walls = {}            -- [tagged Instance (Model OR BasePart)] -> state table
local bodyToModel = {}      -- [BasePart] -> tagged Instance (hit resolution)
local registeredCount = 0
local skippedCount = 0
local trackedChunks = {}    -- [BasePart] -> true (live debris: chunks + chips)
local chunkQueue = {}       -- FIFO of live debris, for the perf budget
local liveCount = 0

local brokenCallbacks = {}  -- step 2 (loot) plugs in here
local damagedCallbacks = {} -- future hit-marker UI plugs in here

function BreakableService.OnBroken(callback)  table.insert(brokenCallbacks, callback) end
function BreakableService.OnDamaged(callback) table.insert(damagedCallbacks, callback) end

-- ---------------------------------------------------------
-- Debris bookkeeping
-- ---------------------------------------------------------

local function untrack(chunk)
	if trackedChunks[chunk] then
		trackedChunks[chunk] = nil
		liveCount -= 1
	end
end

local function killChunk(chunk)
	untrack(chunk)
	if chunk.Parent then
		chunk:Destroy()
	end
end

local function fadeOut(chunk)
	if not trackedChunks[chunk] or not chunk.Parent then return end
	local tween = TweenService:Create(chunk, TweenInfo.new(Config.FADE_TIME), { Transparency = 1 })
	tween:Play()
	task.delay(Config.FADE_TIME + 0.05, function() killChunk(chunk) end)
end

local function releaseChunk(state, chunk, hitPos, baseDir, speedMin, speedMax, upBias)
	chunk.Anchored = false
	chunk.CanCollide = true -- collision stays on for the WORLD; groups exclude players
	chunk.CanQuery = false  -- visual debris must never become a loot/floor raycast target
	chunk.CanTouch = false

	-- Chunks near the impact fly hardest; far chunks just pop loose.
	-- This falloff is a big part of what makes it feel physical.
	local maxDist = math.max(state.body.Size.Magnitude * 0.5, 1)
	local dist = (chunk.Position - hitPos).Magnitude
	local falloff = math.clamp(1 - (dist / maxDist) * (1 - Config.FALLOFF_MIN), Config.FALLOFF_MIN, 1)

	local jitter = Vector3.new(rng:NextNumber() - 0.5, rng:NextNumber() - 0.5, rng:NextNumber() - 0.5) * 0.6
	local dir = (baseDir + Vector3.new(0, upBias, 0) + jitter).Unit
	local speed = rng:NextNumber(speedMin, speedMax) * falloff

	chunk.AssemblyLinearVelocity = dir * speed
	chunk.AssemblyAngularVelocity = Vector3.new(
		(rng:NextNumber() - 0.5) * 2,
		(rng:NextNumber() - 0.5) * 2,
		(rng:NextNumber() - 0.5) * 2
	) * Config.SPIN_MAX

	trackedChunks[chunk] = true
	table.insert(chunkQueue, chunk)
	liveCount += 1

	-- Freeze in place after settling: stops the physics cost AND the
	-- tripping hazard, without chunks visibly sinking through the floor.
	task.delay(Config.SETTLE_TIME, function()
		if trackedChunks[chunk] and chunk.Parent then
			chunk.Anchored = true
			chunk.CanCollide = false
		end
	end)
	task.delay(Config.DESPAWN_TIME, function() fadeOut(chunk) end)
	Debris:AddItem(chunk, Config.DESPAWN_TIME + Config.FADE_TIME + 1) -- hard backstop

	-- Perf budget: cull the oldest debris instantly.
	while #chunkQueue > 0 and liveCount > Config.MAX_LIVE_CHUNKS do
		killChunk(table.remove(chunkQueue, 1))
	end
end

-- ---------------------------------------------------------
-- Per-hit chips + wall feedback
-- ---------------------------------------------------------

local function debrisFolder()
	local folder = workspace:FindFirstChild("DebrisBin")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "DebrisBin"
		folder.Parent = workspace
	end
	return folder
end

local function spawnChips(state, hitPos, normal)
	local count = rng:NextInteger(Config.CHIPS_PER_HIT_MIN, Config.CHIPS_PER_HIT_MAX)
	for _ = 1, count do
		local s = rng:NextNumber(Config.CHIP_SIZE_MIN, Config.CHIP_SIZE_MAX)
		local jitter = 1 + (rng:NextNumber() - 0.5) * 0.15
		local base = state.color

		local chip = Instance.new("Part")
		chip.Name = "Chip"
		chip.Size = Vector3.new(s, s * rng:NextNumber(0.6, 1), s * rng:NextNumber(0.6, 1))
		chip.Color = Color3.new(
			math.clamp(base.R * jitter, 0, 1),
			math.clamp(base.G * jitter, 0, 1),
			math.clamp(base.B * jitter, 0, 1)
		)
		chip.Material = state.material
		chip.CFrame = CFrame.new(hitPos + normal * 0.4 + Vector3.new(
			rng:NextNumber() - 0.5, rng:NextNumber() - 0.5, rng:NextNumber() - 0.5) * 0.5)
		chip.Anchored = false
		chip.CanCollide = true
		chip.CanQuery = false
		chip.CanTouch = false
		chip.CollisionGroup = "HeistDebris"
		chip.Parent = debrisFolder()

		releaseChunk(state, chip, hitPos, normal,
			Config.HIT_SPEED_MIN, Config.HIT_SPEED_MAX, Config.UP_BIAS_HIT)
	end
end

-- POLISH: the jiggle is now MODEL-WIDE. Pre-polish it tweened only
-- the Body part, which looked right for one-part walls but left a
-- prop's visible "Decoration" geometry standing still. Now it drives
-- a CFrameValue whose Changed handler PivotTo()s the whole tagged
-- instance — cabinets, marquees, and all, wobble as one object.
-- The elastic ease always lands exactly on basePivot, keeping the
-- kill-swap aligned (and the kill/respawn paths hard-snap it too).
local function jiggleWall(state)
	if state.jiggleIn then state.jiggleIn:Cancel() end
	if state.jiggleOut then state.jiggleOut:Cancel() end

	local offset = Vector3.new(rng:NextNumber() - 0.5, rng:NextNumber() - 0.5, rng:NextNumber() - 0.5).Unit
		* Config.WALL_JIGGLE * rng:NextNumber(0.7, 1.3)
	local tilt = CFrame.Angles(
		(rng:NextNumber() - 0.5) * 0.04,
		(rng:NextNumber() - 0.5) * 0.04,
		(rng:NextNumber() - 0.5) * 0.04
	) -- a whisper of rotation sells the wobble on tall props

	state.jiggleIn = TweenService:Create(state.pivotValue,
		TweenInfo.new(0.06, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Value = state.basePivot * CFrame.new(offset) * tilt })
	state.jiggleOut = TweenService:Create(state.pivotValue,
		TweenInfo.new(0.35, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out),
		{ Value = state.basePivot })
	state.jiggleIn:Play()
	state.jiggleIn.Completed:Once(function() state.jiggleOut:Play() end)
end

-- Hard-stop any in-flight jiggle and return the prop to rest.
-- Used by the kill swap (chunks are placed from baseCFrame, so the
-- model must be home before the reveal) and by respawn.
local function snapHome(state)
	if state.jiggleIn then state.jiggleIn:Cancel() end
	if state.jiggleOut then state.jiggleOut:Cancel() end
	state.pivotValue.Value = state.basePivot
	state.model:PivotTo(state.basePivot)
end

-- ---------------------------------------------------------
-- World feedback (server-created => everyone sees/hears it,
-- which already works for the step-10 party system later)
-- ---------------------------------------------------------

local function spawnSound(position, soundId, volume, pitch)
	local host = Instance.new("Part")
	host.Name = "SfxHost"
	host.Anchored = true
	host.Transparency = 1
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.Size = Vector3.one
	host.CFrame = CFrame.new(position)

	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.Volume = volume
	sound.PlaybackSpeed = pitch * rng:NextNumber(0.92, 1.08)
	sound.RollOffMaxDistance = 80
	sound.Parent = host

	host.Parent = workspace
	sound:Play()
	Debris:AddItem(host, 4)
end

local function burst(position, normal, count, isKill, color)
	local host = Instance.new("Part")
	host.Name = "FxHost"
	host.Anchored = true
	host.Transparency = 1
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.Size = Vector3.one
	host.CFrame = CFrame.new(position, position + normal)

	local attachment = Instance.new("Attachment")
	attachment.Parent = host

	local dust = Instance.new("ParticleEmitter")
	dust.Rate = 0
	dust.Lifetime = NumberRange.new(0.35, isKill and 1.1 or 0.7)
	dust.Speed = NumberRange.new(isKill and 10 or 6, isKill and 26 or 16)
	dust.SpreadAngle = Vector2.new(70, 70)
	dust.Acceleration = Vector3.new(0, -50, 0)
	dust.RotSpeed = NumberRange.new(-120, 120)
	dust.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, isKill and 0.5 or 0.3),
		NumberSequenceKeypoint.new(1, 0.05),
	})
	dust.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	local c = color or Config.WALL_COLOR
	dust.Color = ColorSequence.new(c, c:Lerp(Color3.new(0, 0, 0), 0.35))
	dust.Parent = attachment

	-- STEP-6 JUICE: bright sparks (prop-colored, whiter) punch out
	-- ahead of the dust — the "that hit HURT" layer. Emissive so
	-- they read even in a dark mall.
	local sparkColor = c:Lerp(Color3.new(1, 1, 1), 0.6)
	local sparks = Instance.new("ParticleEmitter")
	sparks.Name = "Sparks"
	sparks.Rate = 0
	sparks.Lifetime = NumberRange.new(0.12, 0.3)
	sparks.Speed = NumberRange.new(isKill and 26 or 14, isKill and 52 or 30)
	sparks.SpreadAngle = Vector2.new(38, 38)
	sparks.Acceleration = Vector3.new(0, -70, 0)
	sparks.LightEmission = 1
	sparks.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, isKill and 0.24 or 0.16),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparks.Color = ColorSequence.new(sparkColor)
	sparks.Parent = attachment

	-- ...and on the killing blow, one white impact flash. One frame
	-- of pure brightness = the classic "satisfying break" beat.
	local killFlash = nil
	if isKill then
		killFlash = Instance.new("ParticleEmitter")
		killFlash.Name = "Flash"
		killFlash.Rate = 0
		killFlash.Lifetime = NumberRange.new(0.12, 0.14)
		killFlash.Speed = NumberRange.new(0, 0)
		killFlash.SpreadAngle = Vector2.new(180, 180)
		killFlash.LightEmission = 1
		killFlash.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.8),
			NumberSequenceKeypoint.new(0.3, 3.2),
			NumberSequenceKeypoint.new(1, 4.2),
		})
		killFlash.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		})
		killFlash.Color = ColorSequence.new(Color3.new(1, 1, 1))
		killFlash.Parent = attachment
	end

	host.Parent = workspace
	dust:Emit(count)
	sparks:Emit(isKill and Config.BREAK_SPARKS or Config.IMPACT_SPARKS)
	if killFlash then killFlash:Emit(1) end
	Debris:AddItem(host, 3)
end

-- ---------------------------------------------------------
-- Wall registry
-- ---------------------------------------------------------

-- STEP-4 SUPPORT: mesh-friendly auto-fragmentation.
-- Studio-built props (real meshes!) don't come with hand-made chunk
-- grids — synthesize one from the Body's bounding box at registration.
-- Hand-authored Chunks folders still take priority whenever present.
local function synthesizeSpecs(body)
	local specs = {}
	local size = body.Size
	local target = 1.6 -- preferred chunk edge length (studs)
	local cols = math.clamp(math.round(size.X / target), 1, 10)
	local rows = math.clamp(math.round(size.Y / target), 1, 10)
	local layers = math.clamp(math.round(size.Z / target), 1, 4)
	local cw, ch, ct = size.X / cols, size.Y / rows, size.Z / layers
	for ix = 0, cols - 1 do
		for iy = 0, rows - 1 do
			for iz = 0, layers - 1 do
				local jitter = 1 + (rng:NextNumber() - 0.5) * 0.09
				table.insert(specs, {
					size = Vector3.new(cw - Config.CHUNK_SEAM, ch - Config.CHUNK_SEAM, ct - Config.CHUNK_SEAM),
					offset = CFrame.new(
						-size.X / 2 + cw * (ix + 0.5),
						-size.Y / 2 + ch * (iy + 0.5),
						-size.Z / 2 + ct * (iz + 0.5)),
					color = Color3.new(
						math.clamp(body.Color.R * jitter, 0, 1),
						math.clamp(body.Color.G * jitter, 0, 1),
						math.clamp(body.Color.B * jitter, 0, 1)),
					material = body.Material,
					-- Invisible hitbox (a model-built prop, where "Body" is
					-- only the envelope) must still burst into SOLID rubble —
					-- without this guard the swap reveals invisible chunks
					-- and the prop just vanishes.
					transparency = (body.Transparency >= 0.9) and 0 or body.Transparency,
				})
			end
		end
	end
	return specs
end

local function buildChunkInstances(body, chunksFolder, specs)
	for _, spec in ipairs(specs) do
		local chunk = Instance.new("Part")
		chunk.Name = "Chunk"
		chunk.Size = spec.size
		chunk.Color = spec.color
		chunk.Material = spec.material
		chunk.CFrame = body.CFrame * spec.offset
		chunk.Anchored = true
		chunk.Transparency = 1 -- hidden until the killing blow
		chunk:SetAttribute("RevealTransparency", spec.transparency)
		chunk.CanCollide = false
		chunk.CanQuery = false
		chunk.CanTouch = false
		chunk.CollisionGroup = "HeistDebris" -- piles on the WORLD, ghouls through PLAYERS
		chunk.Parent = chunksFolder
	end
end

-- What actually gets hit, in order of preference. Real free models
-- almost never have a part literally named "Body" — be forgiving:
--   1. The tagged instance IS a BasePart     -> it is its own body
--   2. A child named "Body"                  -> the documented contract
--   3. Model.PrimaryPart                     -> nearly free for builders
--   4. The largest BasePart inside           -> last resort, logged loudly
local function resolveBody(instance)
	if instance:IsA("BasePart") then
		return instance
	end
	local body = instance:FindFirstChild("Body")
	if body and body:IsA("BasePart") then
		return body
	end
	local primary = instance.PrimaryPart
	if primary then
		Log.verbose("Breakable", ("%s: no 'Body' part — using PrimaryPart '%s'. Rename your main part 'Body' to control this."):format(instance:GetFullName(), primary.Name))
		return primary
	end
	local biggest, biggestVolume = nil, 0
	for _, descendant in ipairs(instance:GetDescendants()) do
		if descendant:IsA("BasePart") then
			local volume = descendant.Size.X * descendant.Size.Y * descendant.Size.Z
			if volume > biggestVolume then
				biggest, biggestVolume = descendant, volume
			end
		end
	end
	if biggest then
		Log.verbose("Breakable", ("%s: no 'Body' part — using largest part '%s'. Rename the intended part 'Body' to control this."):format(instance:GetFullName(), biggest.Name))
	end
	return biggest
end

local function registerWall(instance)
	if walls[instance] then return end

	local body = resolveBody(instance)
	if not body then
		skippedCount += 1
		warn(("[MallHeist] SKIPPED %s — tagged BreakableWall but there's no part inside at all."):format(instance:GetFullName()))
		return
	end

	-- A building is not a prop. Refuse, loudly, with the reason why.
	local maxDim = math.max(body.Size.X, body.Size.Y, body.Size.Z)
	if maxDim > Config.MAX_BREAKABLE_SIZE then
		skippedCount += 1
		warn(("[MallHeist] SKIPPED %s — '%s' is %.0f studs long (max %.0f). Tag individual props (displays, racks, TVs, registers), not whole structures."):format(instance:GetFullName(), body.Name, maxDim, Config.MAX_BREAKABLE_SIZE))
		return
	end

	local chunksFolder = instance:FindFirstChild("Chunks")
	local authored = chunksFolder ~= nil and #chunksFolder:GetChildren() > 0
	local specs = {}
	if authored then
		-- Snapshot every hidden chunk so the wall can be rebuilt exactly.
		for _, chunk in ipairs(chunksFolder:GetChildren()) do
			if chunk:IsA("BasePart") then
				chunk.CollisionGroup = "HeistDebris" -- same no-player-collision rule
				table.insert(specs, {
					size = chunk.Size,
					offset = body.CFrame:ToObjectSpace(chunk.CFrame),
					color = chunk.Color,
					material = chunk.Material,
					transparency = chunk:GetAttribute("RevealTransparency") or 0,
				})
			end
		end
	else
		-- No chunks authored: make the hidden swap-grid ourselves.
		if not chunksFolder then
			chunksFolder = Instance.new("Folder")
			chunksFolder.Name = "Chunks"
			chunksFolder.Parent = instance
		end
		specs = synthesizeSpecs(body)
		buildChunkInstances(body, chunksFolder, specs)
	end

	-- There is deliberately NO server DamageFlash Highlight here.
	-- Highlights cannot stack on one prop: the local gold guidance
	-- outline is now also the white hit flash, so one client-owned
	-- Highlight changes color instead of two fighting for the same model.

	-- Glass case windows and neon trims are Decorations with their OWN
	-- transparency. Snapshot it once (DTrans) or respawns would rebuild
	-- every decoration fully opaque. (Pre-polish bug, now impossible.)
	for _, descendant in ipairs(instance:GetDescendants()) do
		if descendant:IsA("BasePart") and descendant.Name == "Decoration"
			and descendant:GetAttribute("DTrans") == nil then
			descendant:SetAttribute("DTrans", descendant.Transparency)
		end
	end

	-- Model-wide jiggle driver (see jiggleWall). The Changed handler
	-- moves the WHOLE tagged instance so decorations wobble too.
	local pivotValue = Instance.new("CFrameValue")
	pivotValue.Name = "JigglePivot"
	pivotValue.Value = instance:GetPivot()
	pivotValue.Parent = instance

	walls[instance] = {
		model = instance, -- the tagged thing (Model or BasePart)
		body = body,
		baseCFrame = body.CFrame,
		basePivot = instance:GetPivot(),
		pivotValue = pivotValue,
		baseTransparency = body.Transparency,
		color = body.Color,       -- chips/dust match the prop, not a global
		material = body.Material,
		chunksFolder = chunksFolder,
		specs = specs,
		maxHealth = instance:GetAttribute("MaxHealth") or Config.WALL_HP,
		health = instance:GetAttribute("MaxHealth") or Config.WALL_HP,
		respawnTime = instance:GetAttribute("RespawnTime") or Config.RESPAWN_TIME,
		lootId = instance:GetAttribute("LootId") or "none", -- read by step 2
		broken = false,
	}
	pivotValue.Changed:Connect(function()
		local state = walls[instance]
		if state and not state.broken and instance.Parent then
			instance:PivotTo(pivotValue.Value)
		end
	end)
	-- Public liveness flag (replicated). Clients read this to aim
	-- highlights/guidance at props that can still be broken.
	instance:SetAttribute("Broken", false)

	bodyToModel[body] = instance
	registeredCount += 1
end

local function respawnWall(state)
	-- Old burst chunks may still be fading out; untrack before clearing
	-- so the perf-budget counter stays honest.
	for _, chunk in ipairs(state.chunksFolder:GetChildren()) do
		untrack(chunk)
	end
	state.chunksFolder:ClearAllChildren()

	for _, spec in ipairs(state.specs) do
		local chunk = Instance.new("Part")
		chunk.Name = "Chunk"
		chunk.Size = spec.size
		chunk.Color = spec.color
		chunk.Material = spec.material
		chunk.CFrame = state.baseCFrame * spec.offset
		chunk.Anchored = true
		chunk.Transparency = 1     -- hidden until the next killing blow
		chunk:SetAttribute("RevealTransparency", spec.transparency)
		chunk.CanCollide = false
		chunk.CanQuery = false
		chunk.CanTouch = false
		chunk.CollisionGroup = "HeistDebris"
		chunk.Parent = state.chunksFolder
	end

	snapHome(state) -- ends any jiggle AND puts body + decorations home
	state.body.CFrame = state.baseCFrame -- belt-and-braces for bare tagged parts
	state.body.Transparency = state.baseTransparency
	state.body.CanCollide = true
	state.body.CanQuery = true

	-- Decorations return with the prop, each at its SNAPSHOT
	-- transparency (DTrans) — glass stays glass — and its recorded
	-- solidity (DCollide attr: was it solid?)
	for _, part in ipairs(state.model:GetDescendants()) do
		if part:IsA("BasePart") and part.Name == "Decoration" then
			part.Transparency = part:GetAttribute("DTrans") or 0
			part.CanCollide = part:GetAttribute("DCollide") == true
		end
	end

	state.health = state.maxHealth
	state.broken = false
	state.model:SetAttribute("Broken", false)
	burst(state.body.Position, Vector3.yAxis, 12, false, state.color) -- soft dust so it doesn't pop in
end

-- ---------------------------------------------------------
-- Public API
-- ---------------------------------------------------------

-- HeistService calls this between runs: rebuild only what was hurt
-- (a cracked wall never carries into the next run), skip pristine
-- props — including just-rolled slot props, no dust-spam rebuild.
function BreakableService.RespawnAll()
	for _, state in pairs(walls) do
		if state.broken or state.health < state.maxHealth then
			respawnWall(state)
		end
	end
end

-- byProxy = a CREW bot swung this, not the player themselves. The hitter
-- is still the boss (alarm, contracts, loot credit all flow to them), but
-- the client must be able to tell the difference or every crew swing
-- would shake the boss's camera at full own-hit strength.
function BreakableService.Damage(model, hitPos, normal, hitter, amount, byProxy)
	local state = walls[model]
	if not state or state.broken then return end

	-- amount = per-swing damage from the hitter's tool tier (step 5).
	amount = math.max(1, math.floor(amount or 1))
	state.health -= amount
	local isKill = state.health <= 0

	-- Client-owned PropTracker listens for this replicated stamp and
	-- changes its own gold outline white for the impact pulse.
	model:SetAttribute("LastHit", workspace:GetServerTimeNow())

	-- VOXEL CHIP on non-lethal hits: carve a real hole where the hammer
	-- landed so damage is visible before the prop dies. On the killing
	-- blow we skip this and let the existing chunk-swap run, which is
	-- both cheaper and a bigger visual payoff than N more voxels.
	if VoxelService and VoxelService.Available and not isKill then
		VoxelService.Carve(state.body or model, hitPos)
	end

	if isKill then
		-- Home first: chunks were placed relative to baseCFrame, so a
		-- mid-jiggle kill must snap the model back BEFORE the reveal.
		state.broken = true -- also silences the jiggle Changed handler
		model:SetAttribute("Broken", true)
		snapHome(state)

		-- THE SWAP: reveal the hidden chunk grid and burst it all at once.
		for _, chunk in ipairs(state.chunksFolder:GetChildren()) do
			if chunk:IsA("BasePart") then
				chunk.Transparency = chunk:GetAttribute("RevealTransparency") or 0
				chunk.CanCollide = true
				releaseChunk(state, chunk, hitPos, normal,
					Config.KILL_SPEED_MIN, Config.KILL_SPEED_MAX, Config.UP_BIAS_KILL)
			end
		end
		state.body.Transparency = 1
		state.body.CanCollide = false
		state.body.CanQuery = false
		state.broken = true

		-- Props with decorative parts (vending machine screens, crate
		-- stack lids...) take them down with the ship. Convention:
		-- any descendant part named "Decoration".
		for _, part in ipairs(state.model:GetDescendants()) do
			if part:IsA("BasePart") and part.Name == "Decoration" then
				part.Transparency = 1
				part.CanCollide = false
			end
		end

		spawnSound(hitPos, Config.SOUND_BREAK, 0.7, 0.8)
		spawnSound(hitPos, Config.SOUND_HIT, 0.6, 0.6)
		spawnSound(hitPos, Config.SOUND_HIT_BASS, 0.8, 0.5) -- step-6 layer: the floor-feel thud
		burst(hitPos, normal, Config.BREAK_PARTICLES, true, state.color)

		for _, cb in ipairs(brokenCallbacks) do
			task.spawn(cb, model, hitPos, state.lootId, hitter)
		end
		Log.verbose("Breakable", ("%s destroyed (loot id: %s)"):format(model.Name, state.lootId))

		if state.respawnTime > 0 then
			task.delay(state.respawnTime, function()
				if walls[model] == state then respawnWall(state) end
			end)
		end
	else
		-- REGULAR HIT: the player's one local prop Highlight performs
		-- the white flash; the server provides jiggle, chips, sound, and burst.
		jiggleWall(state)
		spawnChips(state, hitPos, normal)

		spawnSound(hitPos, Config.SOUND_HIT, 0.55, 1.0)
		spawnSound(hitPos, Config.SOUND_HIT_BASS, 0.4, 0.9) -- step-6 layer under the crack
		burst(hitPos, normal, Config.IMPACT_PARTICLES, false, state.color)

		-- hitter is appended LAST so every pre-existing listener keeps its
		-- original signature; only callers that want it need to read it.
		for _, cb in ipairs(damagedCallbacks) do
			task.spawn(cb, model, hitPos, state.health, state.maxHealth, hitter)
		end
	end

	-- Camera shake / FOV punch / hit-stop live on the client.
	-- byProxy rides along so a crew swing is treated as someone ELSE's
	-- hit (distance-attenuated) rather than the boss's own.
	Remotes.Get(Remotes.IMPACT):FireAllClients(hitPos, normal, isKill, hitter, byProxy)
end

function BreakableService.GetState(model)
	return walls[model]
end

-- Hit resolution for CombatServer: "which breakable does THIS part
-- belong to?" Works for any body shape/name, tagged part or model.
function BreakableService.GetWall(bodyPart)
	return bodyToModel[bodyPart]
end

function BreakableService.Init()
	-- Optional voxel layer. pcall'd so a missing module degrades to the
	-- pre-fragmented chunk system rather than breaking destruction.
	local ok, result = pcall(function()
		return require(script.Parent:WaitForChild("VoxelService"))
	end)
	if ok then VoxelService = result end

	-- Chunks keep real collision with the WORLD, but never collide with
	-- players. The current PhysicsService API is RegisterCollisionGroup
	-- followed by CollisionGroupSetCollidable.
	-- Registering an existing group throws, which is normal after a
	-- Studio restart, so the protected call intentionally ignores that.
	local function ensureGroup(name)
		pcall(function()
			PhysicsService:RegisterCollisionGroup(name)
		end)
	end
	ensureGroup("HeistPlayers")
	ensureGroup("HeistDebris")
	PhysicsService:CollisionGroupSetCollidable("HeistPlayers", "HeistDebris", false)

	local function tagPart(part)
		if part:IsA("BasePart") then
			part.CollisionGroup = "HeistPlayers"
		end
	end
	local function tagCharacter(character)
		for _, descendant in ipairs(character:GetDescendants()) do
			tagPart(descendant)
		end
		character.DescendantAdded:Connect(tagPart) -- accessories etc. landing later
	end
	local function hookPlayer(player)
		player.CharacterAdded:Connect(tagCharacter)
		if player.Character then
			tagCharacter(player.Character)
		end
	end
	Players.PlayerAdded:Connect(hookPlayer)
	for _, player in ipairs(Players:GetPlayers()) do
		hookPlayer(player)
	end

	for _, instance in ipairs(CollectionService:GetTagged(TAG)) do
		registerWall(instance)
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(registerWall)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(instance)
		local state = walls[instance]
		if state then
			bodyToModel[state.body] = nil
		end
		walls[instance] = nil
	end)
	Log.boot("Breakable", ("BreakableService live: %d breakable(s), %d skipped"):format(registeredCount, skippedCount))
	if skippedCount > 0 then
		warn(("[MallHeist] %d tagged thing(s) were skipped — scroll up, each one says why."):format(skippedCount))
	end
end

return BreakableService
