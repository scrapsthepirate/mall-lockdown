-- ============================================================
-- MALL LOCKDOWN · Crew command wheel
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  CrewCommandUI
--
-- Payday-style crew orders. Press C (or tap the chip) to cycle:
--
--   LOOSE  — default. Crew work independently near you.
--   HOLD   — crew park at the spot you were standing and work THAT room
--            while you push deeper. This is the order that makes them
--            feel like a crew rather than ducklings.
--   FOLLOW — crew stop working and stick to you. For moving through
--            danger, or dragging them out of a bad room.
--
-- The client only ever NAMES a mode; the server validates it against a
-- known list and owns every behavioural consequence. Same trust posture
-- as every other remote in this game.
--
-- The chip hides itself entirely when you own no crew, so a solo player
-- never sees UI for a system they haven't bought.
-- ============================================================

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Gear = require(Shared:WaitForChild("Gear"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))

local C = UIStyle.Colors
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local MODES = { "Loose", "Hold", "Follow" }
local MODE_INFO = {
	Loose  = { Label = "LOOSE",  Hint = "working near you",     Color = C.Text },
	Hold   = { Label = "HOLD",   Hint = "holding this room",    Color = C.Gold },
	Follow = { Label = "FOLLOW", Hint = "sticking to you",      Color = C.Good },
}

local currentMode = "Loose"
local crewCount = 0

local gui = Instance.new("ScreenGui")
gui.Name = "CrewCommandUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 5
gui.Parent = playerGui
UIStyle.responsive(gui)

-- Bottom-left, clear of the objective feed and the extraction bar.
local chip = UIStyle.pill(gui, {
	name = "CrewChip", size = UDim2.new(0.19, 0, 0, 42),
	pos = UDim2.new(0, 12, 1, -132), anchor = Vector2.new(0, 1),
	bg = C.Panel, corner = 4, stroke = C.Stroke, strokeTransparency = 0.3,
	clamp = { 150, 38, 260, 46 },
})
chip.Visible = false

local accent = Instance.new("Frame")
accent.Name = "Accent"
accent.Size = UDim2.new(0, 3, 1, 0)
accent.BackgroundColor3 = C.Text
accent.BorderSizePixel = 0
accent.Parent = chip

local title = UIStyle.label(chip, {
	text = "CREW · LOOSE", size = UDim2.new(1, -18, 0, 16), pos = UDim2.new(0, 12, 0, 5),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Text, min = 9, max = 13,
})
local hint = UIStyle.label(chip, {
	text = "[C] working near you", size = UDim2.new(1, -18, 0, 13), pos = UDim2.new(0, 12, 0, 22),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 7, max = 10,
})

-- Whole chip is tappable so this works on mobile without a keyboard.
local button = Instance.new("TextButton")
button.Name = "CycleButton"
button.Size = UDim2.fromScale(1, 1)
button.BackgroundTransparency = 1
button.Text = ""
button.Parent = chip

local function render()
	local info = MODE_INFO[currentMode] or MODE_INFO.Loose
	title.Text = ("CREW · %s"):format(info.Label)
	title.TextColor3 = info.Color
	accent.BackgroundColor3 = info.Color
	hint.Text = ("[C] %s"):format(info.Hint)
	-- No crew owned = no UI at all.
	chip.Visible = crewCount > 0
end

local function pulse()
	chip.Size = UDim2.new(0.19, 0, 0, 46)
	TweenService:Create(chip, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = UDim2.new(0.19, 0, 0, 42) }):Play()
end

local function cycle()
	if crewCount <= 0 then return end
	local index = table.find(MODES, currentMode) or 1
	local nextMode = MODES[(index % #MODES) + 1]
	-- Optimistic local update so the chip feels instant; the server
	-- echoes back the authoritative value a moment later.
	currentMode = nextMode
	render()
	pulse()
	Remotes.Get(Remotes.CREW_MODE):FireServer(nextMode)
end

button.MouseButton1Click:Connect(cycle)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end -- don't steal C while they're typing
	if input.KeyCode == Enum.KeyCode.C then
		cycle()
	end
end)

Remotes.Get(Remotes.CREW_STATE).OnClientEvent:Connect(function(mode, count)
	if typeof(mode) == "string" then currentMode = mode end
	if typeof(count) == "number" then crewCount = count end
	render()
end)

-- Crew count also arrives with the gear snapshot, so the chip appears the
-- moment you buy your first crew member without needing a mode change.
Remotes.Get(Remotes.GEAR_STATE).OnClientEvent:Connect(function(levels)
	if typeof(levels) ~= "table" then return end
	crewCount = Gear.Value("Crew", levels.Crew or 1)
	render()
end)

render()
