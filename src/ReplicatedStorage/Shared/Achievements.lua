-- ============================================================
-- MALL HEIST · Persistent milestones (data only)
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  Achievements
--
-- Definitions shared by the server authority and client presentation.
-- Unlocking is server-only (AchievementService + DataService); clients
-- receive snapshots for the MILESTONES panel and result-screen stamps.
-- ============================================================

local Achievements = {}

Achievements.Order = {
	"FirstGetaway",
	"AnnexOwner",
	"Depth5",
	"Depth10",
	"Depth15",
	"LongReturn",
	"Props100",
	"Getaways10",
	"Lifetime10K",
}

Achievements.Definitions = {
	FirstGetaway = {
		Title = "GETAWAY ARTIST",
		Description = "Bank your first clean getaway.",
		Color = Color3.fromRGB(126, 228, 140),
	},
	AnnexOwner = {
		Title = "ANNEX OWNER",
		Description = "Unlock the Endless Wing.",
		Color = Color3.fromRGB(240, 200, 105),
	},
	Depth5 = {
		Title = "DEEP RUNNER I",
		Description = "Reach depth 5.",
		Color = Color3.fromRGB(155, 220, 255),
	},
	Depth10 = {
		Title = "DEEP RUNNER II",
		Description = "Reach depth 10.",
		Color = Color3.fromRGB(185, 145, 255),
	},
	Depth15 = {
		Title = "DEEP RUNNER III",
		Description = "Reach depth 15.",
		Color = Color3.fromRGB(255, 214, 96),
	},
	LongReturn = {
		Title = "NO EASY WAY OUT",
		Description = "Make a clean return through 5 rooms.",
		Color = Color3.fromRGB(126, 228, 140),
	},
	Props100 = {
		Title = "WRECKING BALL",
		Description = "Destroy 100 props across all runs.",
		Color = Color3.fromRGB(255, 190, 90),
	},
	Getaways10 = {
		Title = "CAREER CRIMINAL",
		Description = "Bank 10 clean getaways.",
		Color = Color3.fromRGB(255, 140, 180),
	},
	Lifetime10K = {
		Title = "HIGH ROLLER",
		Description = "Bank $20,000 over your career.",
		Color = Color3.fromRGB(240, 200, 105),
	},
}

function Achievements.Get(id)
	return Achievements.Definitions[id]
end

return Achievements
