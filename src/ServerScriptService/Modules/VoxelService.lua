-- ============================================================
-- MALL LOCKDOWN · Voxel destruction integration
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  VoxelService
--
-- Wraps a third-party voxel module (VoxelDestruct / Shatterbox / etc)
-- and enforces the budget rules that make it survivable in a game whose
-- ROOMS NEVER RECYCLE.
--
-- WHY A WRAPPER INSTEAD OF CALLING THE MODULE DIRECTLY:
--   1. GRACEFUL ABSENCE. If the module isn't installed, everything falls
--      back to the existing pre-fragmented chunk system. The game never
--      hard-depends on a Creator Store asset.
--   2. BUDGETS. The module will happily voxelize until the server dies.
--      Every budget in VoxelConfig is enforced HERE, not there.
--   3. TIERS. Props vanish; walls only chip. The module has no concept
--      of that distinction — this layer supplies it.
--   4. ONE SWAP POINT. Changing modules later means editing callVoxelize
--      and nothing else.
--
-- SERVER AUTHORITY: the client never requests destruction. This is only
-- ever called from CombatServer/BreakableService after a validated hit.
-- ============================================================

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local VoxelConfig = require(Shared:WaitForChild("VoxelConfig"))
local Config = require(Shared:WaitForChild("Config")) -- for DEBUG_HITS

local VoxelService = {
	Available = false,   -- did we find a working voxel module?
	Reason = "not initialized",
	-- Set from the module's own Settings during Init. Controls whether we
	-- wait for its cleanup or run ours immediately.
	ModuleHandlesDebris = false,
	ModuleDebrisReset = 10,
	-- Mirrors of the module's geometry settings, read during Init.
	ModuleGridLock = false,
	ModuleCutoutSize = 1,
	ModuleVoxelMinimum = 1,
}

local voxelModule = nil
local moduleScriptRef = nil -- the ModuleScript itself, for finding its Settings child

-- Budget bookkeeping
local liveDebris = 0
local totalVoxelParts = 0
local surfaceHits = setmetatable({}, { __mode = "k" }) -- [BasePart] = hits
local roomHits = setmetatable({}, { __mode = "k" })    -- [Model] = hits

-- ---------------------------------------------------------
-- Module discovery
-- ---------------------------------------------------------
local function findVoxelModule()
	for _, name in ipairs(VoxelConfig.MODULE_NAMES) do
		for _, root in ipairs({ ReplicatedStorage, ServerStorage, script.Parent }) do
			local found = root:FindFirstChild(name, true)
			if found and found:IsA("ModuleScript") then
				local ok, result = pcall(require, found)
				if ok and type(result) == "table" then
					moduleScriptRef = found
					return result, name
				else
					warn(("[MallLockdown] Found '%s' but require failed: %s"):format(
						name, tostring(result)))
				end
			end
		end
	end
	return nil, nil
end

-- ---------------------------------------------------------
-- Tier classification
-- ---------------------------------------------------------
-- Explicit tags always win over name heuristics, so a builder can
-- override any guess this makes.
function VoxelService.TierOf(part)
	if CollectionService:HasTag(part, VoxelConfig.TAG_NONE) then
		return VoxelConfig.Tier.None
	end
	if CollectionService:HasTag(part, VoxelConfig.TAG_FULL) then
		return VoxelConfig.Tier.Full
	end
	if CollectionService:HasTag(part, VoxelConfig.TAG_SURFACE) then
		return VoxelConfig.Tier.Surface
	end

	local name = part.Name
	if VoxelConfig.NameMatches(name, VoxelConfig.NEVER_DESTROY) then
		return VoxelConfig.Tier.None
	end
	-- Anything inside a registered breakable prop is FULL by default:
	-- props are meant to be destroyed outright.
	if CollectionService:HasTag(part, "BreakableWall") then
		return VoxelConfig.Tier.Full
	end
	local model = part:FindFirstAncestorOfClass("Model")
	if model and CollectionService:HasTag(model, "BreakableWall") then
		return VoxelConfig.Tier.Full
	end
	if VoxelConfig.NameMatches(name, VoxelConfig.SURFACE_NAMES)
		or VoxelConfig.NameMatches(name, VoxelConfig.GLASS_NAMES) then
		return VoxelConfig.Tier.Surface
	end

	-- ALREADY-CARVED GEOMETRY.
	--
	-- THE "HOLES SOMETIMES DON'T APPEAR" BUG:
	-- After one successful carve the module runs
	--     wall.CanCollide = false; wall.Transparency = 1
	-- on the ORIGINAL wall, and from then on the visible surface is the
	-- "…Piece" clones it parents inside. The original stays tagged and
	-- stays queryable, so a later raycast can easily land on it.
	--
	-- The size fallback below requires CanCollide and Transparency < 1,
	-- so a carved wall failed both and returned None — Carve() bailed
	-- with no hole and no error. Whether a swing landed on the invisible
	-- original or on a visible piece decided if anything happened, which
	-- is exactly why it felt random and only after the first hit.
	--
	-- Anything the module has already touched is by definition
	-- destructible, so short-circuit to Surface before the size test.
	if part:HasTag(VoxelConfig.MODULE_TAG)
		or part:HasTag(VoxelConfig.MODULE_TAG .. "Piece")
		or part:GetAttribute("__" .. VoxelConfig.MODULE_TAG) ~= nil then
		return VoxelConfig.Tier.Surface
	end

	-- SIZE FALLBACK. Name lists only recognise geometry we authored. A
	-- free-model mall is full of parts called "Part", "Union", "Wall12"
	-- that match nothing, which is precisely why nothing broke. Anything
	-- big, anchored and solid is structure regardless of what it's named.
	if VoxelConfig.AUTO_SURFACE_BY_SIZE and part:IsA("BasePart") then
		local largest = math.max(part.Size.X, part.Size.Y, part.Size.Z)
		if part.Anchored
			and part.CanCollide
			and part.Transparency < 1
			and largest >= VoxelConfig.AUTO_SURFACE_MIN_SIZE
			and largest <= VoxelConfig.AUTO_SURFACE_MAX_SIZE then
			return VoxelConfig.Tier.Surface
		end
	end

	-- Anything else stays NONE, so tiny decorations and oversized
	-- baseplates are both left alone.
	return VoxelConfig.Tier.None
end

local function voxelSizeFor(part, tier)
	if VoxelConfig.NameMatches(part.Name, VoxelConfig.GLASS_NAMES) then
		return VoxelConfig.GLASS_VOXEL_SIZE
	end
	if tier == VoxelConfig.Tier.Full then
		return VoxelConfig.PROP_VOXEL_SIZE
	end
	return VoxelConfig.SURFACE_VOXEL_SIZE
end

-- ---------------------------------------------------------
-- Budget gates
-- ---------------------------------------------------------
local function roomOf(part)
	local current = part
	while current and current.Parent do
		if current:IsA("Model") and current:GetAttribute("WingDepth") ~= nil then
			return current
		end
		current = current.Parent
	end
	return nil
end

-- Returns allowed, reason. Every rejection still lets the caller play
-- normal impact FX, so a capped surface feels solid rather than broken.
-- These caps exist to protect a long run, but hitting one must never
-- feel like the game stopped working. Each returns a REASON so the caller
-- can log it once instead of the player silently swinging at nothing.
local warnedCap = {}
-- A carved wall spawns "…Piece" clones parented to itself, so a later
-- raycast may land on either the original or one of its pieces. Those are
-- different Instances, so budget tracking would silently split between
-- them and each piece would get its own fresh allowance. Resolve pieces
-- back to the wall that owns them so one surface means one budget.
local function budgetKey(part)
	if part and part:HasTag(VoxelConfig.MODULE_TAG .. "Piece") then
		local owner = part.Parent
		if owner and owner:IsA("BasePart") then return owner end
	end
	return part
end

local function checkBudget(part, tier)
	part = budgetKey(part) -- pieces share their parent wall's allowance
	if totalVoxelParts >= VoxelConfig.TOTAL_VOXEL_PARTS then
		if not warnedCap.global then
			warnedCap.global = true
			warn(("[MallLockdown] Voxel: global cap of %d parts reached — further " ..
				"carving is disabled for this run. Raise TOTAL_VOXEL_PARTS if this " ..
				"happens during normal play."):format(VoxelConfig.TOTAL_VOXEL_PARTS))
		end
		return false, "global cap"
	end
	if tier == VoxelConfig.Tier.Surface then
		local hits = (surfaceHits[part] or 0)
		if hits >= VoxelConfig.SURFACE_HITS_PER_PART then
			-- Per-part cap: this specific wall is spent. Expected and
			-- fine — the player can hit a different surface. Logged once
			-- per part so it's visible while tuning.
			if not warnedCap[part] then
				warnedCap[part] = true
				if Config and Config.DEBUG_HITS then
					Log.verbose("Voxel", ("Voxel: '%s' hit its %d-carve limit."):format(
						part.Name, VoxelConfig.SURFACE_HITS_PER_PART))
				end
			end
			return false, "part cap"
		end
		local room = roomOf(part)
		if room then
			local rHits = (roomHits[room] or 0)
			if rHits >= VoxelConfig.SURFACE_HITS_PER_ROOM then
				if not warnedCap[room] then
					warnedCap[room] = true
					warn(("[MallLockdown] Voxel: room '%s' hit its %d-carve limit. " ..
						"Raise SURFACE_HITS_PER_ROOM if players notice."):format(
						room.Name, VoxelConfig.SURFACE_HITS_PER_ROOM))
				end
				return false, "room cap"
			end
		end
	end
	return true, nil
end

-- Set by BeginBatch/EndBatch. While a batch is open, every Carve on the
-- same part counts as ONE hit against the surface budget. An explosion
-- fires ~7 carves at one wall; without this a few charges would exhaust
-- that wall's 30-hit budget and it would stop responding to the hammer.
local batchHits = nil

local function noteHit(part, tier)
	if tier ~= VoxelConfig.Tier.Surface then return end
	part = budgetKey(part)
	-- Inside a batch, only the first carve on this part counts.
	if batchHits then
		if batchHits[part] then return end
		batchHits[part] = true
	end
	surfaceHits[part] = (surfaceHits[part] or 0) + 1
	local room = roomOf(part)
	if room then
		roomHits[room] = (roomHits[room] or 0) + 1
	end
end

-- ---------------------------------------------------------
-- Debris lifecycle
-- ---------------------------------------------------------
local function debrisFolder()
	local folder = workspace:FindFirstChild("VoxelDebris")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "VoxelDebris"
		folder.Parent = workspace
	end
	return folder
end

-- Anchor-on-settle is the single most important optimisation here: a
-- static part costs rendering only, while a dynamic one stays in the
-- physics solver forever.
-- NOTE: debris parts come from the module's PART CACHE. We must not
-- reparent them out of its hierarchy, and must never :Destroy() them —
-- the module recycles them via .cleanup() and its own `reset` timer,
-- which we already pass in. Destroying a cached part corrupts the pool.
-- So this only tunes physics/collision and tracks budget.
local function manageVoxel(voxel, impulseFrom)
	totalVoxelParts += 1
	pcall(function()
		voxel.CollisionGroup = "HeistDebris" -- ghosts through players
		voxel.CanQuery = false
		voxel.CanTouch = false
	end)

	if liveDebris < VoxelConfig.MAX_LIVE_DEBRIS then
		liveDebris += 1

		-- BLAST OUT. The module hands back debris sitting still, which
		-- reads as the wall quietly deleting itself. A real outward
		-- impulse is most of what makes destruction feel violent.
		pcall(function()
			voxel.Anchored = false -- must be free before velocity applies
			voxel.CanCollide = true
			local away = Vector3.new(0, 1, 0)
			if impulseFrom then
				local delta = voxel.Position - impulseFrom
				if delta.Magnitude > 0.01 then away = delta.Unit end
			end
			-- Scatter so pieces don't fly as one rigid sheet.
			local jitter = Vector3.new(
				(math.random() - 0.5) * 0.7,
				(math.random() - 0.5) * 0.4,
				(math.random() - 0.5) * 0.7)
			local speed = VoxelConfig.DEBRIS_BLAST_MIN
				+ math.random() * (VoxelConfig.DEBRIS_BLAST_MAX - VoxelConfig.DEBRIS_BLAST_MIN)
			voxel.AssemblyLinearVelocity = (away + jitter).Unit * speed
				+ Vector3.new(0, VoxelConfig.DEBRIS_BLAST_LIFT, 0)
			-- Tumble. Static-looking cubes are the giveaway that this is
			-- a physics trick rather than real destruction.
			voxel.AssemblyAngularVelocity = Vector3.new(
				(math.random() - 0.5) * 2, (math.random() - 0.5) * 2, (math.random() - 0.5) * 2
			) * VoxelConfig.DEBRIS_SPIN
		end)

		-- Anchor once settled so it leaves the physics solver. This is the
		-- single biggest win for a game whose rooms never recycle.
		task.delay(VoxelConfig.DEBRIS_SETTLE_TIME, function()
			if voxel and voxel.Parent then
				pcall(function() voxel.Anchored = true end)
			end
			liveDebris = math.max(0, liveDebris - 1)
		end)
	else
		-- Over budget: the hole still appears, it just doesn't tumble.
		pcall(function() voxel.Anchored = true end)
	end

	-- CLEANUP — the "debris never disappears" fix.
	--
	-- The module's automatic cleanup is CLIENT-driven (its own comment
	-- says "allows for automatic cleanup on client"). Running server-side
	-- destruction means that path never fires, so debris just sits there
	-- forever. Two cases:
	--
	--   ModuleHandlesDebris = true  -> it MIGHT clean up; we wait for its
	--       own DebrisReset window plus a grace period, then sweep any
	--       part it left behind. Harmless if it already got there first.
	--   ModuleHandlesDebris = false -> nothing else will ever touch it,
	--       so we cleanup on our own timer.
	local wait = VoxelConfig.DEBRIS_DESPAWN_TIME
	if VoxelService.ModuleHandlesDebris then
		wait = math.max(wait, (VoxelService.ModuleDebrisReset or 10) + 3)
	end
	-- ── CLEANUP: THE MODULE OWNS IT, NOT US ──
	-- Your Settings have DebrisDefaultBehavior = true and DebrisReset = 10,
	-- so the module already runs its own countdown and calls Cleanup().
	--
	-- MY BUG: I ran a SECOND cleanup at 25s. By then the module had long
	-- since recycled that Instance through PartCache and handed it out as
	-- a NEW voxel. My stale timer then faded a live piece and returned it
	-- to cache mid-countdown, wiping its Timer attribute. The module's
	-- countdown then hit:
	--     debri:SetAttribute(Tag.."Timer", debri:GetAttribute(...) - 1)
	-- with a nil attribute -> "attempt to perform arithmetic (sub) on nil".
	-- That is the VoxelDestruct:775 error, caused by my code.
	--
	-- So: never touch a pooled part after handing it off. We only fade it
	-- slightly BEFORE the module's own reset, and guard with an identity
	-- check so a recycled Instance is left alone.
	if VoxelService.ModuleHandlesDebris then
		local resetAt = VoxelService.ModuleDebrisReset or 10
		local fadeStart = math.max(0.1, resetAt - VoxelConfig.DEBRIS_FADE_TIME)
		-- Stamp this specific use of the Instance. If the cache reissues
		-- it, the stamp changes and our stale timer aborts.
		local stamp = os.clock()
		pcall(function() voxel:SetAttribute("MLVoxelStamp", stamp) end)

		task.delay(fadeStart, function()
			if not voxel or not voxel.Parent then return end
			-- Recycled into a different voxel? Leave it alone.
			local ok, current = pcall(function() return voxel:GetAttribute("MLVoxelStamp") end)
			if not ok or current ~= stamp then return end
			pcall(function()
				TweenService:Create(voxel,
					TweenInfo.new(VoxelConfig.DEBRIS_FADE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ Transparency = 1 }):Play()
			end)
		end)

		-- Only untrack our own counter; the module frees the actual part.
		task.delay(resetAt + 1, function()
			totalVoxelParts = math.max(0, totalVoxelParts - 1)
		end)
	else
		-- Module cleanup is OFF, so nothing else will ever free this part.
		-- Now it is genuinely ours to fade and release.
		task.delay(VoxelConfig.DEBRIS_DESPAWN_TIME, function()
			if voxel and voxel.Parent then
				pcall(function()
					voxel.CanCollide = false
					TweenService:Create(voxel,
						TweenInfo.new(VoxelConfig.DEBRIS_FADE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
						{ Transparency = 1 }):Play()
				end)
				task.delay(VoxelConfig.DEBRIS_FADE_TIME + 0.1, function()
					if voxel and voxel.Parent then
						VoxelService.Cleanup(voxel)
					end
				end)
			end
			totalVoxelParts = math.max(0, totalVoxelParts - 1)
		end)
	end
end

-- ---------------------------------------------------------
-- THE SWAP POINT
-- ---------------------------------------------------------
-- VoxelDestruct 2.1's real signature (verified against its docs):
--
--   breaker.destroy(focus, parameters, voxelSize, debrisCount, reset)
--     focus       : Part/MeshPart whose shape+size+position IS the carve
--     parameters  : OverlapParams? for include/exclude filtering
--     voxelSize   : number? detail level
--     debrisCount : number? how many pieces actually become debris
--     reset       : number? seconds until it cleans itself up
--   -> returns (debris, walls)
--
-- MY EARLIER BUG: I passed a CALLBACK as the 3rd argument, where the
-- module expects voxelSize (a number). Inside it tried `voxelSize < n`
-- and blew up with "attempt to compare function < number". There is no
-- per-voxel handler in this API at all — it hands back a debris TABLE.
--
-- It also uses cache-backed parts, so debris must be released with
-- .cleanup(), never :Destroy(), or the cache corrupts.
local function callVoxelize(hitbox, voxelSize, debrisCount, reset)
	if not voxelModule then return nil end

	local destroyFn = voxelModule.destroy or voxelModule.Destroy
	if type(destroyFn) ~= "function" then return nil end

	local ok, debris, walls = pcall(destroyFn, hitbox, nil, voxelSize, debrisCount, reset)
	if not ok then
		warn(("[MallLockdown] Voxel destroy failed: %s"):format(tostring(debris)))
		return nil
	end
	return debris, walls
end

-- Release debris through the module so cached parts return to the pool.
function VoxelService.Cleanup(parts)
	if not voxelModule then return end
	local cleanupFn = voxelModule.cleanup or voxelModule.Cleanup
	if type(cleanupFn) == "function" then
		pcall(cleanupFn, parts)
	end
end

-- ---------------------------------------------------------
-- Public API
-- ---------------------------------------------------------
-- The carve radius used for a given part. Exposed so the debug
-- visualizer can draw the real destruction volume, and so the radius
-- rule lives in exactly one place.
function VoxelService.CarveRadiusFor(part, tier)
	if not part then return VoxelConfig.HIT_RADIUS end
	tier = tier or VoxelService.TierOf(part)
	if tier == VoxelConfig.Tier.Surface then
		return VoxelConfig.HIT_RADIUS_SURFACE
	end
	return VoxelConfig.HIT_RADIUS
end

-- The EXACT carve volume for a part, as (cframe, size).
--
-- Returning a radius was wrong twice over:
--   1. THE CARVE IS A BOX, NOT A SPHERE. In the module's engulf(), a Ball
--      hitbox only sets finalSize = Size/2; Intersect() then slices the
--      wall along three axis-aligned plane pairs. The ball shape only
--      influences which walls GetPartsInPart finds — the removed region
--      is an axis-aligned box.
--   2. GridLock (on in the shipped Settings) rounds both the hitbox
--      CFrame position and its Size to whole studs, so a 2.4 radius
--      becomes size 4.8 which rounds to 5.
--
-- This reproduces both so the visualizer draws the real thing.
function VoxelService.CarveVolumeFor(part, worldPosition, tier)
	tier = tier or (part and VoxelService.TierOf(part)) or VoxelConfig.Tier.Full
	local radius = VoxelService.CarveRadiusFor(part, tier)

	local cframe = CFrame.new(worldPosition)
	local size = Vector3.one * (radius * 2)

	-- Mirror the module's GridLock behaviour exactly.
	if VoxelService.ModuleGridLock then
		cframe = cframe.Rotation + Vector3.new(
			math.round(cframe.Position.X),
			math.round(cframe.Position.Y),
			math.round(cframe.Position.Z))
		size = Vector3.new(math.round(size.X), math.round(size.Y), math.round(size.Z))
	end

	-- DO NOT apply CutoutSize here. Reading the module's order of
	-- operations, Intersect() cuts the hole using the UNSCALED hitbox,
	-- and only afterwards does it run
	--     part.Size = part.Size * Settings.CutoutSize
	-- to build the reference volume for the voxelize step. CutoutSize
	-- therefore never changes the size of the hole.
	--
	-- Multiplying by it drew a box CutoutSize times too big — at the
	-- shipped CutoutSize = 8 that's a 64-stud box around an 8-stud hole.
	return cframe, size
end

-- Carve a hole at a world position. Returns true if voxelization ran.
-- BreakableService calls this; if it returns false the caller falls back
-- to the existing chunk-swap behaviour, so nothing ever silently no-ops.
-- radiusOverride lets a caller request a BIGGER carve than the default
-- swing size — C4 needs a crater, not a hammer chip. Without this every
-- caller got CarveRadiusFor()'s value and explosions looked identical to
-- a single hammer hit.
-- Group a burst of carves so the surface budget sees them as one hit.
function VoxelService.BeginBatch()
	batchHits = {}
end

function VoxelService.EndBatch()
	batchHits = nil
end

function VoxelService.Carve(part, worldPosition, tier, radiusOverride)
	if not VoxelService.Available or not VoxelConfig.ENABLED then return false end
	if not part or not part.Parent then return false end

	tier = tier or VoxelService.TierOf(part)
	if tier == VoxelConfig.Tier.None then
		-- Silent bails here cost hours to diagnose (the "holes sometimes
		-- don't appear" bug lived in exactly this branch). Say which part
		-- was refused so the next one is obvious immediately.
		if Config.DEBUG_HITS then
			Log.verbose("Voxel", ("Voxel: '%s' is tier None — not carveable. " ..
				"Tag it 'VoxelSurface' if it should be."):format(part.Name))
		end
		return false
	end

	local allowed, reason = checkBudget(part, tier)
	if not allowed then
		if Config.DEBUG_HITS then
			Log.verbose("Voxel", ("Voxel: '%s' refused (%s)."):format(part.Name, tostring(reason)))
		end
		return false
	end

	local radius = radiusOverride or VoxelService.CarveRadiusFor(part, tier)
	local voxelSize = voxelSizeFor(part, tier)

	-- A big carve at a small voxel size explodes the part count: volume
	-- scales with radius^3, so a 3x radius is 27x the voxels. Scale the
	-- voxel size with the radius to keep a crater affordable, clamped to
	-- the module's VoxelMinimum (below which it silently clamps anyway).
	if radiusOverride then
		local scale = radiusOverride / math.max(0.01, VoxelService.CarveRadiusFor(part, tier))
		if scale > 1 then
			voxelSize = math.max(VoxelService.ModuleVoxelMinimum or 1, voxelSize * scale * 0.5)
		end
	end

	-- The hitbox defines the carve volume. Non-colliding and non-query so
	-- it can't disturb physics or be seen by the hammer's own raycast.
	local hitbox = Instance.new("Part")
	hitbox.Shape = Enum.PartType.Ball
	hitbox.Size = Vector3.one * (radius * 2)
	hitbox.CFrame = CFrame.new(worldPosition)
	hitbox.Anchored = true
	hitbox.CanCollide = false
	hitbox.CanQuery = false
	hitbox.CanTouch = false
	hitbox.Transparency = 1
	hitbox.Parent = workspace

	-- debrisCount caps how many pieces the module physically spawns.
	--
	-- CRITICAL: THE HOLE IS ALWAYS CUT. debrisCount only controls how many
	-- flying pieces spawn — Intersect() removes the geometry regardless.
	--
	-- MY BUG: when the live-debris budget ran out I returned false and
	-- skipped the carve entirely. With MAX_DEBRIS_PER_HIT = 80 and debris
	-- freeing only after 3s while swings come every 0.85s, the cap was hit
	-- by the third swing and every swing after that silently became a
	-- MISS. That's why a wall couldn't be hit twice.
	--
	-- Now the budget throttles DEBRIS, never destruction: over budget we
	-- still carve, just with the minimum of 1 flying piece. Never 0 —
	-- that's undefined in this module and causes nil arithmetic.
	local room = math.max(0, VoxelConfig.MAX_LIVE_DEBRIS - liveDebris)
	local debrisCount = math.clamp(room, 1, VoxelConfig.MAX_DEBRIS_PER_HIT)

	-- `reset` is the time until the DESTRUCTION ITSELF is undone (the wall
	-- repairs). NOT the debris lifetime — that's handled in manageVoxel.
	-- Holes must persist for the whole run: a wall healing behind you
	-- while you sprint home would be both confusing and unfair. Rooms are
	-- deleted wholesale on run reset instead.
	local debris = callVoxelize(hitbox, voxelSize, debrisCount, VoxelConfig.HOLE_REPAIR_TIME)

	hitbox:Destroy()

	if not debris then return false end

	-- The module returns a TABLE of parts; it has no per-voxel callback.
	if type(debris) == "table" then
		for _, voxel in pairs(debris) do
			if typeof(voxel) == "Instance" and voxel:IsA("BasePart") then
				manageVoxel(voxel, worldPosition)
			end
		end
	end

	noteHit(part, tier)
	return true
end

-- Tag a whole model's parts so the voxel module will consider them.
-- Called by WingService/PrototypeSetup as rooms come into existence.
function VoxelService.RegisterModel(model)
	if not VoxelService.Available or not VoxelConfig.ENABLED then return 0 end
	if not model then return 0 end
	local tagged = 0
	for _, descendant in ipairs(model:GetDescendants()) do
		if descendant:IsA("BasePart") then
			local tier = VoxelService.TierOf(descendant)
			if tier ~= VoxelConfig.Tier.None then
				-- VoxelDestruct 2.1's default tag is "Breakable" (NOT
				-- "Destroyable" — that's Demolishion's). Distinct from our
				-- own "BreakableWall" prop tag, so no collision.
				CollectionService:AddTag(descendant, VoxelConfig.MODULE_TAG)
				tagged += 1
			end
		end
	end
	return tagged
end

-- Sweep the WHOLE world once at startup and tag everything eligible.
--
-- THE BUG THIS FIXES: RegisterModel was only ever called from WingService
-- for generated wing rooms. The HUB — your actual mall, the graybox, and
-- anything hand-built — was never tagged, so the module had nothing to
-- carve there. Hitboxes registered, __Destruction filled with GUIDs, and
-- absolutely nothing happened, because zero tagged parts intersected.
--
-- Scans containers by name so we never walk all of workspace (which
-- would include debris bins, crew rigs and loot orbs).
function VoxelService.RegisterWorld()
	if not VoxelService.Available or not VoxelConfig.ENABLED then return 0 end

	local total = 0
	local containers = {}

	-- Named containers this game creates or expects.
	for _, name in ipairs(VoxelConfig.WORLD_CONTAINERS) do
		local found = workspace:FindFirstChild(name)
		if found then table.insert(containers, found) end
	end

	-- Plus any loose top-level Model/Folder that isn't a runtime bin.
	for _, child in ipairs(workspace:GetChildren()) do
		if (child:IsA("Model") or child:IsA("Folder"))
			and not VoxelConfig.NameMatches(child.Name, VoxelConfig.SKIP_CONTAINERS) then
			local already = false
			for _, existing in ipairs(containers) do
				if existing == child then already = true break end
			end
			if not already then table.insert(containers, child) end
		end
	end

	for _, container in ipairs(containers) do
		total += VoxelService.RegisterModel(container)
	end

	-- Bare BaseParts sitting directly in workspace (common in free models
	-- and in the graybox floor) are missed by the model walk above.
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("BasePart") then
			local tier = VoxelService.TierOf(child)
			if tier ~= VoxelConfig.Tier.None then
				CollectionService:AddTag(child, VoxelConfig.MODULE_TAG)
				total += 1
			end
		end
	end

	Log.boot("Voxel", ("Voxel: tagged %d parts as destructible."):format(total))
	if total == 0 then
		warn("[MallLockdown] Voxel: NOTHING was tagged — nothing will visibly break. " ..
			"Your mall geometry probably doesn't match VoxelConfig.SURFACE_NAMES. " ..
			"Add the 'VoxelSurface' tag to parts you want chippable, or add name " ..
			"fragments to VoxelConfig.SURFACE_NAMES.")
	end
	return total
end

-- Called on run reset. Rooms are being deleted anyway; this clears the
-- accumulated budget so the next run starts from zero.
function VoxelService.ResetRun()
	local folder = workspace:FindFirstChild("VoxelDebris")
	if folder then folder:ClearAllChildren() end
	liveDebris = 0
	totalVoxelParts = 0
	surfaceHits = setmetatable({}, { __mode = "k" })
	roomHits = setmetatable({}, { __mode = "k" })
	warnedCap = {} -- so cap notices can fire again next run
end

function VoxelService.GetStats()
	return {
		Available = VoxelService.Available,
		LiveDebris = liveDebris,
		TotalParts = totalVoxelParts,
		Reason = VoxelService.Reason,
	}
end

function VoxelService.Init()
	if not VoxelConfig.ENABLED then
		VoxelService.Reason = "disabled in VoxelConfig"
		Log.boot("Voxel", "VoxelService disabled — using pre-fragmented chunks.")
		return
	end

	-- The module's Settings does:
	--   DebrisContainer = workspace:WaitForChild("Entities"):WaitForChild("Debris")
	-- with NO timeout. If those don't exist the require() hangs forever and
	-- the whole voxel system silently never loads. Create them first.
	local entities = workspace:FindFirstChild("Entities")
	if not entities then
		entities = Instance.new("Folder")
		entities.Name = "Entities"
		entities.Parent = workspace
	end
	if not entities:FindFirstChild("Debris") then
		local debrisFolderInstance = Instance.new("Folder")
		debrisFolderInstance.Name = "Debris"
		debrisFolderInstance.Parent = entities
	end

	local found, name = findVoxelModule()
	if not found then
		VoxelService.Available = false
		VoxelService.Reason = "module not installed"
		warn("[MallLockdown] No voxel module found. Install VoxelDestruct (or Shatterbox) " ..
			"into ReplicatedStorage and restart. Falling back to pre-fragmented chunks — " ..
			"the game works fine, destruction is just the old chunk-swap.")
		return
	end

	voxelModule = found
	VoxelService.Available = true
	VoxelService.Reason = ("using %s"):format(name)

	-- ── SETTINGS: READ, DON'T WRITE ──
	-- Earlier this forced DebrisDefaultBehavior = false, which disabled
	-- the module's OWN debris cleanup. Combined with server-side
	-- destruction (OnClient=false / OnServer=true), that left debris with
	-- nothing to clean it up at all — the "they don't disappear" bug.
	--
	-- The module manages its cached parts better than we can from
	-- outside, so now we only READ its settings and warn about
	-- mismatches. Edit the module's Settings file by hand; this just
	-- tells you when something's wrong.
	-- VoxelDestruct 2.2 exposes its settings table as `_Settings` (with a
	-- leading underscore), NOT `.Settings`. Checking only `.Settings`
	-- silently failed, so ModuleHandlesDebris defaulted to false and our
	-- redundant cleanup ran — which is what caused the nil-arithmetic
	-- crash. Check the underscore form first.
	local settings = nil
	if type(found._Settings) == "table" then
		settings = found._Settings
	elseif type(found.Settings) == "table" then
		settings = found.Settings
	else
		-- Only look INSIDE the module. A broad search could bind to some
		-- unrelated "Settings" module elsewhere in the game.
		local child = moduleScriptRef and moduleScriptRef:FindFirstChild("Settings")
		if child and child:IsA("ModuleScript") then
			local ok, result = pcall(require, child)
			if ok and type(result) == "table" then settings = result end
		end
	end

	if type(settings) == "table" then
		if settings.Tag ~= nil and settings.Tag ~= VoxelConfig.MODULE_TAG then
			warn(("[MallLockdown] Voxel tag mismatch: module uses '%s' but VoxelConfig " ..
				"expects '%s'. Set VoxelConfig.MODULE_TAG to match."):format(
				tostring(settings.Tag), VoxelConfig.MODULE_TAG))
		end
		if settings.OnClient == true and settings.OnServer ~= true then
			warn("[MallLockdown] Voxel: OnClient=true with OnServer=false means " ..
				"server-side carves are invisible. Set OnClient=false, OnServer=true.")
		end
		if settings.GreedyMeshing == false then
			warn("[MallLockdown] Voxel: GreedyMeshing is OFF — part counts will be much higher.")
		end
		-- Remember whether the module cleans up after itself, so
		-- manageVoxel doesn't double-handle the same parts.
		VoxelService.ModuleHandlesDebris = (settings.DebrisDefaultBehavior == true)
		VoxelService.ModuleDebrisReset = tonumber(settings.DebrisReset) or 10
		-- Needed to reproduce the real carve volume for the visualizer:
		-- GridLock rounds the hitbox CFrame/Size to whole studs, and
		-- CutoutSize scales it before voxelizing.
		VoxelService.ModuleGridLock = (settings.GridLock == true)
		VoxelService.ModuleCutoutSize = tonumber(settings.CutoutSize) or 1
		VoxelService.ModuleVoxelMinimum = tonumber(settings.VoxelMinimum) or 1

		-- Warn about settings that silently misbehave rather than error.
		-- These cost hours to find by hand because nothing crashes.
		local cutout = VoxelService.ModuleCutoutSize
		if cutout > 1.05 then
			warn(("[MallLockdown] Voxel: CutoutSize = %s. The module's docs say keep " ..
				"this at 1 (0.75-0.9 for finer detail). Above 1 the voxelize step uses " ..
				"a volume much larger than the hole actually cut, so debris no longer " ..
				"matches the damage."):format(tostring(cutout)))
		end

		-- Any requested voxel size below VoxelMinimum is silently clamped,
		-- so tiny values in VoxelConfig do nothing at all.
		local minimum = VoxelService.ModuleVoxelMinimum
		local requested = {
			{ "PROP_VOXEL_SIZE", VoxelConfig.PROP_VOXEL_SIZE },
			{ "SURFACE_VOXEL_SIZE", VoxelConfig.SURFACE_VOXEL_SIZE },
			{ "GLASS_VOXEL_SIZE", VoxelConfig.GLASS_VOXEL_SIZE },
		}
		for _, entry in ipairs(requested) do
			if entry[2] and entry[2] < minimum then
				warn(("[MallLockdown] Voxel: VoxelConfig.%s = %s but the module's " ..
					"VoxelMinimum = %s, so it is clamped UP to %s. Lower VoxelMinimum " ..
					"in the module's Settings if you really want finer voxels — but " ..
					"note part counts scale cubically as voxel size shrinks."):format(
					entry[1], tostring(entry[2]), tostring(minimum), tostring(minimum)))
			end
		end
		Log.boot("Voxel", ("Voxel settings: tag='%s' OnClient=%s OnServer=%s " ..
			"DebrisDefaultBehavior=%s DebrisReset=%s"):format(
			tostring(settings.Tag), tostring(settings.OnClient), tostring(settings.OnServer),
			tostring(settings.DebrisDefaultBehavior), tostring(settings.DebrisReset)))
	else
		VoxelService.ModuleHandlesDebris = false
		warn("[MallLockdown] Voxel: Settings not reachable. Verify by hand that " ..
			"Settings.Tag = '" .. VoxelConfig.MODULE_TAG .. "'.")
	end

	Log.boot("Voxel", ("VoxelService ready (%s) — props FULL, structure SURFACE-only."):format(name))

	-- Tag the existing world NOW. Without this only generated wing rooms
	-- were ever registered, so the hub produced hitboxes and zero holes.
	-- Deferred one frame so PrototypeSetup.Build() has finished.
	task.defer(function()
		VoxelService.RegisterWorld()
	end)
end

-- Print exactly why destruction is or isn't working. Run from the
-- Command Bar: require(game.ServerScriptService.Modules.VoxelService).Diagnose()
-- Deliberately uses raw print(): this is a command YOU run from the
-- Command Bar to inspect the voxel system. Gating it behind Log.Level
-- would mean running the diagnostic and getting nothing back.
function VoxelService.Diagnose()
	print("===== VOXEL DIAGNOSTIC =====")
	print(("  module found      : %s"):format(tostring(VoxelService.Available)))
	print(("  status            : %s"):format(VoxelService.Reason))
	print(("  config enabled    : %s"):format(tostring(VoxelConfig.ENABLED)))

	local tagged = CollectionService:GetTagged(VoxelConfig.MODULE_TAG)
	print(("  parts tagged '%s' : %d"):format(VoxelConfig.MODULE_TAG, #tagged))
	if #tagged == 0 then
		warn("  >> NOTHING IS TAGGED. That is why nothing breaks.")
		warn("  >> Run VoxelService.RegisterWorld() or tag parts 'VoxelSurface'.")
	else
		print("  sample tagged parts:")
		for i = 1, math.min(5, #tagged) do
			local p = tagged[i]
			print(("    - %s  size %s  anchored=%s"):format(
				p:GetFullName(), tostring(p.Size), tostring(p.Anchored)))
		end
	end

	if voxelModule then
		local hasDestroy = type(voxelModule.destroy or voxelModule.Destroy) == "function"
		local hasCleanup = type(voxelModule.cleanup or voxelModule.Cleanup) == "function"
		print(("  .destroy present  : %s"):format(tostring(hasDestroy)))
		print(("  .cleanup present  : %s"):format(tostring(hasCleanup)))
		local settings = type(voxelModule.Settings) == "table" and voxelModule.Settings or nil
		if settings then
			print(("  Settings.Tag      : %s  (must be '%s')"):format(
				tostring(settings.Tag), VoxelConfig.MODULE_TAG))
			print(("  GreedyMeshing     : %s"):format(tostring(settings.GreedyMeshing)))
			print(("  PartCache         : %s"):format(tostring(settings.PartCache)))
		else
			warn("  >> Settings table not reachable — set Settings.Tag = '"
				.. VoxelConfig.MODULE_TAG .. "' inside the module by hand.")
		end
	end

	print(("  live debris       : %d / %d"):format(liveDebris, VoxelConfig.MAX_LIVE_DEBRIS))
	print(("  total voxel parts : %d / %d"):format(totalVoxelParts, VoxelConfig.TOTAL_VOXEL_PARTS))
	print("============================")
end

return VoxelService
