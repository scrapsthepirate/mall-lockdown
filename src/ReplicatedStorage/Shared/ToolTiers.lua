-- ============================================================
-- MALL LOCKDOWN · Armory ladder
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  ToolTiers
--
-- DATA ONLY. The complete tool progression lives here; server validates
-- it and PrototypeSetup renders the matching silhouette. Old saves keep
-- their owned tier and simply see the next tiers as locked purchases.
-- ============================================================

local ToolTiers = {}

ToolTiers.Max = 5

ToolTiers.Tiers = {
	[1] = {
		Name = "Sledgehammer",
		Damage = 1,
		Cost = 0,
		HeadColor = Color3.fromRGB(72, 76, 84),
		HeadSize = Vector3.new(2.2, 0.68, 0.90),
		HeadMaterial = Enum.Material.Metal,
		HandleColor = Color3.fromRGB(122, 83, 48),
		HandleLength = 3.8,
		HandleThickness = 0.30,
		AccentColor = Color3.fromRGB(150, 154, 166),
		Blurb = "A plain steel head. Honest work.",
	},
	[2] = {
		Name = "Heavy Sledge",
		Damage = 2,
		Cost = 1500,
		HeadColor = Color3.fromRGB(38, 86, 164),
		HeadSize = Vector3.new(2.55, 0.82, 1.02),
		HeadMaterial = Enum.Material.Metal,
		HandleColor = Color3.fromRGB(82, 53, 33),
		HandleLength = 4.15,
		HandleThickness = 0.33,
		AccentColor = Color3.fromRGB(110, 205, 255),
		Blurb = "Reinforced blue steel. Twice the bite.",
	},
	[3] = {
		Name = "The Wrecker",
		Damage = 3,
		Cost = 4000,
		HeadColor = Color3.fromRGB(196, 144, 43),
		HeadSize = Vector3.new(2.9, 0.96, 1.15),
		HeadMaterial = Enum.Material.DiamondPlate,
		HandleColor = Color3.fromRGB(47, 36, 30),
		HandleLength = 4.45,
		HandleThickness = 0.36,
		AccentColor = Color3.fromRGB(255, 222, 100),
		Blurb = "Plated head. Built for shutters.",
	},
	[4] = {
		Name = "Breach Hammer",
		Damage = 4,
		Cost = 12000,
		HeadColor = Color3.fromRGB(136, 49, 43),
		HeadSize = Vector3.new(3.2, 1.08, 1.28),
		HeadMaterial = Enum.Material.Metal,
		HandleColor = Color3.fromRGB(33, 30, 32),
		HandleLength = 4.8,
		HandleThickness = 0.39,
		AccentColor = Color3.fromRGB(255, 115, 85),
		Blurb = "Emergency-grade. Doors fear it.",
	},
	[5] = {
		Name = "Lockbreaker",
		Damage = 5,
		Cost = 30000,
		HeadColor = Color3.fromRGB(42, 46, 56),
		HeadSize = Vector3.new(3.6, 1.18, 1.42),
		HeadMaterial = Enum.Material.DiamondPlate,
		HandleColor = Color3.fromRGB(24, 24, 28),
		HandleLength = 5.1,
		HandleThickness = 0.43,
		AccentColor = Color3.fromRGB(255, 88, 70),
		Blurb = "Final notice for every locked door.",
	},
}

function ToolTiers.Get(tier)
	return ToolTiers.Tiers[math.clamp(tier or 1, 1, ToolTiers.Max)]
end

return ToolTiers
