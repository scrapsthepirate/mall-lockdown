-- ============================================================
-- MALL LOCKDOWN · Voxel destruction tuning
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  VoxelConfig
--
-- THE CORE PROBLEM THIS SOLVES:
-- Your rooms NEVER recycle — extraction is back at the hub, so the run
-- home has to exist. That means destroyed geometry accumulates for the
-- WHOLE run. Modelling it:
--
--   voxel size | parts/room | at depth 10 | at depth 30
--   1-stud     |      2,880 |      28,800 |      86,400
--   2-stud     |        360 |       3,600 |      10,800
--
-- Practical Roblox budget is ~15-20k parts. Naively voxelizing everything
-- dies around depth 5-10. Voxel Destruct 2 doesn't hit this because it's
-- a sandbox that resets; you can't reset.
--
-- THE FIX IS THREE TIERS, not one global setting:
--
--   FULL    — props. Fully destructible, they disappear entirely.
--             Bounded because a prop is small and gets removed.
--   SURFACE — walls, floors, storefronts, structure. You can chip real
--             voxel holes in them, but each surface has a HARD per-part
--             budget and never structurally collapses. This is what lets
--             "break everything" be true without unbounded cost.
--   NONE    — markers, extraction pad, doorframes. Excluded because
--             destroying them breaks the game, not because of perf.
--
-- Everything here is data only. VoxelService owns behaviour.
-- ============================================================

local VoxelConfig = {}

-- Master switch. false = the existing pre-fragmented chunk system runs
-- exactly as it does today, with zero behaviour change.
VoxelConfig.ENABLED = true

-- Where the VoxelDestruct module is expected to live. VoxelService
-- searches these in order and degrades gracefully if none are found.
-- NOTE: the Creator Store model is named "VoxelDestruction", while the
-- forum post calls it VoxelDestruct — both spellings are accepted.
VoxelConfig.MODULE_NAMES = {
	"VoxelDestruction", "VoxelDestruct", "Shatterbox", "Demolishion", "VoxDestruct",
}

-- The tag the MODULE itself scans for. VoxelDestruct 2.1 defaults to
-- "Breakable". This is deliberately different from our own gameplay tag
-- "BreakableWall", so tagging for voxels never registers a fake prop.
-- If you changed Settings.Tag inside the module, change this to match.
VoxelConfig.MODULE_TAG = "Breakable"

-- Hard ceiling on pieces spawned by a SINGLE swing, independent of the
-- global live-debris budget. Stops one hit on a huge wall from eating
-- the entire allowance in one frame.
VoxelConfig.MAX_DEBRIS_PER_HIT = 25

-- ── TIERS ──────────────────────────────────────────────────
VoxelConfig.Tier = {
	None = "None",
	Surface = "Surface",
	Full = "Full",
}

-- CollectionService tags a builder can apply to force a tier by hand.
VoxelConfig.TAG_FULL = "VoxelFull"
VoxelConfig.TAG_SURFACE = "VoxelSurface"
VoxelConfig.TAG_NONE = "VoxelNone"

-- ── VOXEL SIZING ───────────────────────────────────────────
-- Bigger voxels = chunkier look, far cheaper. 1.5-2.0 is the sweet spot
-- where holes still read as holes but a deep run stays affordable.
VoxelConfig.PROP_VOXEL_SIZE = 1      -- props: finer, they're small
VoxelConfig.SURFACE_VOXEL_SIZE = 1   -- walls/floors: chunkier, they're huge
-- Glass gets its own size, but NOT as fine as instinct suggests: at 1.0
-- a single swing produced ~113 voxels, by far the most expensive case in
-- the game. 1.4 keeps shards looking sharp at roughly a third the cost.
VoxelConfig.GLASS_VOXEL_SIZE = 1

-- Radius of the sphere carved per swing. LAZY VOXELIZATION: a part stays
-- ONE part until struck, and only the hit region is ever subdivided, so
-- you never pay for geometry nobody touched.
VoxelConfig.HIT_RADIUS = 4
VoxelConfig.HIT_RADIUS_SURFACE = 4   -- smaller bite out of structure

-- ── BUDGETS (the part that keeps a depth-30 run alive) ─────
-- Live physics debris allowed at once, server-wide. Beyond this, new
-- voxels spawn already-anchored: you still see the hole, you just don't
-- pay the solver for it.
VoxelConfig.MAX_LIVE_DEBRIS = 180

-- Seconds before settled debris re-anchors and leaves the physics solver.
VoxelConfig.DEBRIS_SETTLE_TIME = 3.0

-- ── DEBRIS FEEL ────────────────────────────────────────────
-- The module returns debris sitting perfectly still, which reads as the
-- wall quietly deleting itself. These give it an actual blast.
VoxelConfig.DEBRIS_BLAST_MIN = 40   -- studs/sec outward, minimum
VoxelConfig.DEBRIS_BLAST_MAX = 70   -- ...and maximum, randomized per piece
VoxelConfig.DEBRIS_BLAST_LIFT = 30  -- upward kick so it arcs instead of sliding
VoxelConfig.DEBRIS_SPIN = 14        -- angular velocity; static cubes look fake

-- Seconds the dissolve takes. Popping out of existence is jarring; a
-- short fade reads as dust settling.
VoxelConfig.DEBRIS_FADE_TIME = 0.8

-- Seconds before anchored debris is returned to the module's part cache.
-- Keeps a long run from drowning in rubble it will never look at again.
-- NOTE: VoxelDestruct ships DebrisDefaultBehavior = false, so debris has
-- no automatic cleanup — VoxelService must call .cleanup() itself.
VoxelConfig.DEBRIS_DESPAWN_TIME = 5

-- Seconds until a CARVED HOLE repairs itself. This is the module's
-- `reset` parameter, completely separate from debris lifetime.
--
-- Holes should last the whole run — a wall healing behind you during the
-- sprint home would feel broken. But the module's own scale is
-- ResetMinimum=3 / ResetDefault=60, so an absurd value like 100000 sits
-- far outside what its internals expect and risks nil arithmetic.
-- 1800s (30 min) comfortably outlives any run while staying sane.
VoxelConfig.HOLE_REPAIR_TIME = 1800

-- HARD CAP per SURFACE part. Once a wall has absorbed this many hits it
-- stops voxelizing and just plays impact FX. Without this, one player
-- parked on one wall could grind the server down.
VoxelConfig.SURFACE_HITS_PER_PART = 30

-- HARD CAP per room. Rooms persist, so this is the number that actually
-- protects a deep run.
VoxelConfig.SURFACE_HITS_PER_ROOM = 60

-- Global ceiling across every room in the run. Backstop for the case
-- where a player methodically chews through 20 rooms.
VoxelConfig.TOTAL_VOXEL_PARTS = 6000

-- ── AUTO-CLASSIFICATION ────────────────────────────────────
-- Name fragments that force a tier when no tag is present. Checked
-- lowercase against the part's name. Order: None wins, then Surface.
--
-- NONE is a SAFETY list, not a perf list. Every entry here would break
-- the game if destroyed: room-chaining markers, the extraction pad, and
-- the doorframes/headers the pathfinding navmesh depends on.
VoxelConfig.NEVER_DESTROY = {
	"wingentrance", "wingexit", "wingpropslot",  -- room chain contract
	"extraction", "extractzone", "pad",           -- the win condition
	"spawn", "heistspawn",                        -- where players appear
	"doorframe", "doorheader",                    -- navmesh depends on these
	"roomsign", "nextwingstrip", "deeperprompt",  -- signage/guidance
	"boundsmarker", "gate",                       -- progression gates
}

-- Structure: chip-able but never removed.
VoxelConfig.SURFACE_NAMES = {
	"floor", "ceiling", "sidewall", "endwall", "wall",
	"pillar", "balcony", "bayback", "monitorbank", "vaultframe",
	"fountainbase", "escalatorrun", "desk", "servrack", "serverrack",
}

-- Thin/brittle: gets the finer glass voxel size and shatters outright.
VoxelConfig.GLASS_NAMES = {
	"glass", "window", "storefront", "screen", "monitor", "display",
}

-- Top-level workspace containers to sweep at startup.
VoxelConfig.WORLD_CONTAINERS = {
	"MallSection", "MallPrototype", "RunRooms", "RunProps", "Map", "Mall", "Build",
}

-- Runtime bins that must NEVER be swept — tagging these would let the
-- module chew up loot orbs, crew rigs, or its own debris.
VoxelConfig.SKIP_CONTAINERS = {
	"lootbin", "debrisbin", "voxeldebris", "voxelcache", "crewbin",
	"__destruction", "terrain", "camera", "runprops",
}

-- FALLBACK CLASSIFICATION.
-- Name lists only catch geometry we authored. A free-model mall uses
-- names like "Part", "Union", "Wall12" that match nothing — which is
-- exactly why nothing broke. So anything big, anchored and solid that
-- ISN'T on the protected list becomes SURFACE by size instead of name.
VoxelConfig.AUTO_SURFACE_BY_SIZE = true

-- A part must be at least this big on its largest axis to auto-qualify.
-- Keeps small decorations from being voxelized into dust.
VoxelConfig.AUTO_SURFACE_MIN_SIZE = 6

-- ...and no bigger than this, so a 2000-stud baseplate is never carved.
VoxelConfig.AUTO_SURFACE_MAX_SIZE = 300

function VoxelConfig.NameMatches(name, list)
	local lower = string.lower(name)
	for _, fragment in ipairs(list) do
		if string.find(lower, fragment, 1, true) then return true end
	end
	return false
end

return VoxelConfig
