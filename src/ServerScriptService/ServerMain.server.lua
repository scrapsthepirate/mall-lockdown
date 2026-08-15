-- ============================================================
-- MALL HEIST · Steps 1-3: Destruction + Loot/Cash + Heist Loop
-- CLASS: Script
-- PARENT: ServerScriptService
-- NAME:  ServerMain
--
-- Boot order matters: scene first, then services that scan it;
-- data service before anything that moves cash; HeistService last
-- (it hijacks LootService's bank rule and arms the alarm listeners).
-- ============================================================

local Modules = script.Parent:WaitForChild("Modules")
local Log = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Log"))
local PrototypeSetup = require(Modules:WaitForChild("PrototypeSetup"))
local IntegrityService = require(Modules:WaitForChild("IntegrityService"))
local VoxelService = require(Modules:WaitForChild("VoxelService"))
local BreakableService = require(Modules:WaitForChild("BreakableService"))
local CombatServer = require(Modules:WaitForChild("CombatServer"))
local DataService = require(Modules:WaitForChild("DataService"))
local AchievementService = require(Modules:WaitForChild("AchievementService"))
local ContractService = require(Modules:WaitForChild("ContractService"))
local LootService = require(Modules:WaitForChild("LootService"))
local HeistService = require(Modules:WaitForChild("HeistService"))
local VarietyService = require(Modules:WaitForChild("VarietyService"))
local WingService = require(Modules:WaitForChild("WingService"))
local ProgressionService = require(Modules:WaitForChild("ProgressionService"))
local CrewService = require(Modules:WaitForChild("CrewService"))
local C4Service = require(Modules:WaitForChild("C4Service"))
local CameraService = require(Modules:WaitForChild("CameraService"))
local MonetizationService = require(Modules:WaitForChild("MonetizationService"))
local DailyRewardService = require(Modules:WaitForChild("DailyRewardService"))

PrototypeSetup.Build()
-- Integrity first: it attaches listeners to every server->client remote,
-- and those guards should be live before any other system starts firing.
IntegrityService.Init()
VoxelService.Init()       -- must precede Breakable/Combat so they can find it
BreakableService.Init()
CombatServer.Init()
DataService.Init()
AchievementService.Init()
ContractService.Init()
LootService.Init()
HeistService.Init()
VarietyService.Init()     -- first mall roll (re-rolls happen via HeistService resets)
WingService.Init()        -- persistent generated rooms beyond EndlessWingEntrance
ProgressionService.Init()
CrewService.Init()        -- hired NPC smashers (needs HeistService + DataService up)
C4Service.Init()          -- breaching charges (needs HeistService + VoxelService up)
CameraService.Init()      -- static cone detection (needs HeistService up for AddAlarm)
MonetizationService.Init() -- passes + products (needs HeistService + C4Service up)
DailyRewardService.Init()  -- login streak (needs DataService + C4Service up)

-- ────────────────────────────────────────────────────────────
-- Current loop also includes a persistent generated wing chain:
-- hub/extraction stays put; new rooms append ahead; nothing behind
-- the player recycles until result reset. Validate depth economy/gates
-- before monetization and the final exploit/ship pass.
-- ────────────────────────────────────────────────────────────

Log.boot("Boot", "Ready: loop + progression + persistent wing online.")
