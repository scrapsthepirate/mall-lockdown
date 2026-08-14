-- ============================================================
-- MALL LOCKDOWN · Logging
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  Log
--
-- One switch for every diagnostic print in the game.
--
-- WHY THIS EXISTS: there were 67 bare print() calls across the server.
-- Some fire per swing, per prop break, and per loot roll. On a live
-- server with 20 players that is thousands of string allocations a
-- minute — every one of them formatting a message nobody reads.
--
-- Deleting them outright would be worse: several were genuinely useful
-- while debugging the voxel carve and the DataStore lock retry. So they
-- are gated instead, and you can turn a category back on for one session
-- without hunting through files.
--
-- ── LEVELS ──
--   0  SILENT   nothing but warn()/error(). Ship with this.
--   1  BOOT     one line per service at startup. Confirms load order.
--   2  EVENT    meaningful one-offs: purchases, extractions, unlocks.
--   3  VERBOSE  per-swing, per-break, per-carve. Debugging only.
--
-- warn() is deliberately NOT gated anywhere. A warning means something
-- is actually wrong and should always surface.
-- ============================================================

local Log = {}

Log.SILENT = 0
Log.BOOT = 1
Log.EVENT = 2
Log.VERBOSE = 3

-- SHIP SETTING. Raise to 1 while wiring up a new service, 3 only when
-- chasing a specific bug.
Log.Level = Log.SILENT

-- Per-category overrides, so you can debug ONE system without drowning
-- in the rest. nil = use Log.Level.
--   Log.Categories.Voxel = Log.VERBOSE
Log.Categories = {}

local function allowed(level, category)
	local threshold = (category and Log.Categories[category]) or Log.Level
	return level <= threshold
end

-- Internal. Formats lazily: if the level is off we never build the
-- string, which is the whole point — string.format on a hot path costs
-- real time even when the result is discarded.
local function emit(level, category, message, ...)
	if not allowed(level, category) then return end
	if select("#", ...) > 0 then
		message = message:format(...)
	end
	print(("[%s] %s"):format(category or "MallLockdown", message))
end

-- One line per service at startup.
function Log.boot(category, message, ...)
	emit(Log.BOOT, category, message, ...)
end

-- Meaningful one-offs. Purchases, extractions, wing unlocks.
function Log.event(category, message, ...)
	emit(Log.EVENT, category, message, ...)
end

-- Per-frame / per-action spam. Off unless you are actively debugging.
function Log.verbose(category, message, ...)
	emit(Log.VERBOSE, category, message, ...)
end

-- Never gated. Something is wrong and you want to know.
function Log.warn(category, message, ...)
	if select("#", ...) > 0 then
		message = message:format(...)
	end
	warn(("[%s] %s"):format(category or "MallLockdown", message))
end

return Log
