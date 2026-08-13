-- ============================================================
-- MALL LOCKDOWN · Voxel module isolation test
--
-- NOT a game script. Paste this ENTIRE file into Studio's
-- Command Bar in EDIT MODE (View -> Command Bar), press Enter.
--
-- WHY THIS EXISTS: we've fixed several real bugs in the integration and
-- destruction still doesn't happen. Rather than guess again, this calls
-- the voxel module DIRECTLY with zero Mall Lockdown code involved. It
-- builds its own test wall, tags it, and tries to blow a hole in it.
--
--   If this WORKS  -> the module is fine, my integration is wrong.
--   If this FAILS  -> the module/install is wrong, and the exact
--                     failing step gets printed.
--
-- It cleans up after itself except for the test wall, which it leaves
-- so you can see whether a hole actually appeared.
-- ============================================================

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

print("========== VOXEL ISOLATION TEST ==========")

-- ── STEP 1: find the module ────────────────────────────────
local NAMES = { "VoxelDestruction", "VoxelDestruct", "Shatterbox", "Demolishion", "VoxDestruct" }
local moduleScript, foundName
for _, name in ipairs(NAMES) do
	for _, root in ipairs({ ReplicatedStorage, ServerStorage, game:GetService("ServerScriptService") }) do
		local found = root:FindFirstChild(name, true)
		if found and found:IsA("ModuleScript") then
			moduleScript, foundName = found, name
			break
		end
	end
	if moduleScript then break end
end

if not moduleScript then
	warn("STEP 1 FAILED: no voxel ModuleScript found.")
	warn("  Looked for: " .. table.concat(NAMES, ", "))
	warn("  Searched: ReplicatedStorage, ServerStorage, ServerScriptService")
	warn("  >> The module isn't installed, or is named something else.")
	return
end
print(("STEP 1 OK: found '%s' at %s"):format(foundName, moduleScript:GetFullName()))

-- ── STEP 2: require it ─────────────────────────────────────
local ok, vox = pcall(require, moduleScript)
if not ok then
	warn("STEP 2 FAILED: require() errored:")
	warn("  " .. tostring(vox))
	return
end
if type(vox) ~= "table" then
	warn(("STEP 2 FAILED: module returned %s, expected a table."):format(typeof(vox)))
	return
end
print("STEP 2 OK: module required successfully")

-- ── STEP 3: inspect its API ────────────────────────────────
print("STEP 3: what the module exposes —")
local keys = {}
for k, v in pairs(vox) do
	table.insert(keys, ("    .%s = %s"):format(tostring(k), typeof(v)))
end
table.sort(keys)
for _, line in ipairs(keys) do print(line) end

local destroyFn = vox.destroy or vox.Destroy
if type(destroyFn) ~= "function" then
	warn("STEP 3 FAILED: no .destroy or .Destroy function on this module.")
	warn("  >> The API differs from what the integration expects.")
	warn("  >> Send me the list above and I'll match it exactly.")
	return
end
print(("STEP 3 OK: .%s is a function"):format(vox.destroy and "destroy" or "Destroy"))

-- ── STEP 4: read its Settings ──────────────────────────────
local settings = nil
if type(vox.Settings) == "table" then
	settings = vox.Settings
	print("STEP 4: Settings found on the module table")
else
	local child = moduleScript:FindFirstChild("Settings")
	if child and child:IsA("ModuleScript") then
		local sok, sres = pcall(require, child)
		if sok and type(sres) == "table" then
			settings = sres
			print("STEP 4: Settings found as a child ModuleScript")
		end
	end
end

local TAG = "Breakable"
if settings then
	print(("    Settings.Tag           = %s"):format(tostring(settings.Tag)))
	print(("    Settings.GreedyMeshing = %s"):format(tostring(settings.GreedyMeshing)))
	print(("    Settings.PartCache     = %s"):format(tostring(settings.PartCache)))
	print(("    Settings.OnClient      = %s"):format(tostring(settings.OnClient)))
	print(("    Settings.VoxelMinimum  = %s"):format(tostring(settings.VoxelMinimum)))
	if settings.Tag then TAG = settings.Tag end
	if settings.OnClient == true then
		warn("    >> OnClient is TRUE. Server-side destruction won't be visible.")
		warn("    >> Set Settings.OnClient = false for a server-driven game.")
	end
else
	warn("STEP 4: no Settings table reachable — assuming tag 'Breakable'")
end

-- ── STEP 5: build a clean test wall ────────────────────────
local old = workspace:FindFirstChild("__VoxelTestWall")
if old then old:Destroy() end

local wall = Instance.new("Part")
wall.Name = "__VoxelTestWall"
wall.Size = Vector3.new(24, 14, 2)
wall.Position = Vector3.new(0, 7, 0)
wall.Anchored = true
wall.CanCollide = true
wall.Color = Color3.fromRGB(200, 80, 80)
wall.Material = Enum.Material.Concrete
wall.Parent = workspace
CollectionService:AddTag(wall, TAG)
print(("STEP 5 OK: built __VoxelTestWall at (0, 7, 0), tagged '%s'"):format(TAG))

-- ── STEP 6: confirm the tag registered ─────────────────────
local taggedCount = #CollectionService:GetTagged(TAG)
print(("STEP 6: %d part(s) now carry the '%s' tag"):format(taggedCount, TAG))
if taggedCount == 0 then
	warn("STEP 6 FAILED: tagging didn't stick. That should be impossible.")
	return
end

-- ── STEP 7: build the carve volume ─────────────────────────
-- Deliberately plain: anchored, visible, collidable, queryable. If the
-- carve works here but not in-game, the difference is in these flags.
local hitbox = Instance.new("Part")
hitbox.Name = "__VoxelTestHitbox"
hitbox.Shape = Enum.PartType.Ball
hitbox.Size = Vector3.new(8, 8, 8)
hitbox.Position = Vector3.new(0, 7, 0) -- dead centre of the wall
hitbox.Anchored = true
hitbox.CanCollide = false
hitbox.Transparency = 0.5
hitbox.Color = Color3.fromRGB(80, 200, 255)
hitbox.Parent = workspace
print("STEP 7 OK: carve sphere placed at the wall's centre")

-- ── STEP 8: THE ACTUAL CALL ────────────────────────────────
print("STEP 8: calling destroy(hitbox, nil, 2, nil, 100000) ...")
local callOk, debris, walls = pcall(destroyFn, hitbox, nil, 2, nil, 100000)

if not callOk then
	warn("STEP 8 FAILED: destroy() threw:")
	warn("  " .. tostring(debris))
	warn("  >> This is the real error. Send me this line.")
	hitbox:Destroy()
	return
end

print("STEP 8 OK: destroy() returned without error")
print(("    debris = %s"):format(typeof(debris)))
if type(debris) == "table" then
	local n = 0
	for _ in pairs(debris) do n += 1 end
	print(("    debris count = %d"):format(n))
end
print(("    walls  = %s"):format(typeof(walls)))
if type(walls) == "table" then
	local n = 0
	for _ in pairs(walls) do n += 1 end
	print(("    walls affected = %d"):format(n))
end

hitbox:Destroy()

-- ── VERDICT ────────────────────────────────────────────────
print("========== VERDICT ==========")
local debrisCount = 0
if type(debris) == "table" then
	for _ in pairs(debris) do debrisCount += 1 end
end
local wallCount = 0
if type(walls) == "table" then
	for _ in pairs(walls) do wallCount += 1 end
end

if debrisCount > 0 or wallCount > 0 then
	print("MODULE WORKS. Look at __VoxelTestWall — it should have a hole.")
	print("  => The module and install are fine.")
	print("  => The bug is in my integration. Tell me it passed and I'll")
	print("     find the difference between this call and the in-game one.")
else
	warn("MODULE RAN BUT CARVED NOTHING (0 debris, 0 walls).")
	warn("  The call succeeds but the module isn't finding the tagged wall.")
	warn("  Most likely causes, in order:")
	warn("   1. Settings.Tag doesn't match the tag actually applied")
	warn(("      (test used '%s')"):format(TAG))
	warn("   2. Settings.OnClient = true, so nothing happens server-side")
	warn("   3. This module version needs a different call signature")
	warn("  >> Send me this whole Output and the STEP 3 API list.")
end
print("=============================")
print("Leaving __VoxelTestWall in place so you can inspect it.")
print("Delete it manually when done.")
