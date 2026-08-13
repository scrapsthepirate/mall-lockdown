-- ============================================================
-- MALL LOCKDOWN · C4 client
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  C4Client
--
-- Equip the C4 tool and click to plant. The client sends ONLY an aim
-- direction; the server validates range, charges, and phase, and owns
-- detonation entirely.
--
-- Also draws the blast: screen shake that falls off with distance, a
-- flash, and a debris puff. All of it is local so it costs the server
-- nothing and can't be spoofed into affecting anyone else.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local UIImages = require(Shared:WaitForChild("UIImages"))

local C = UIStyle.Colors
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local remaining, maxCharges = 0, 0
local hooked = {}

-- ---------- charge counter ----------
local gui = Instance.new("ScreenGui")
gui.Name = "C4UI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 5
gui.Parent = playerGui
UIStyle.responsive(gui)

-- Bottom-left, above the crew chip's slot so they never collide.
local chip = UIStyle.pill(gui, {
	name = "C4Chip", size = UDim2.new(0.15, 0, 0, 38),
	pos = UDim2.new(0, 12, 1, -180), anchor = Vector2.new(0, 1),
	bg = C.Panel, corner = 4, stroke = C.Bad, strokeTransparency = 0.3,
	clamp = { 130, 34, 220, 42 },
})
chip.Visible = false

local accent = Instance.new("Frame")
accent.Size = UDim2.new(0, 3, 1, 0)
accent.BackgroundColor3 = C.Bad
accent.BorderSizePixel = 0
accent.Parent = chip

-- Optional C4 glyph. When it's present the label drops the redundant
-- "C4" prefix and just shows the count, so the chip doesn't say the same
-- thing twice.
local icon = UIImages.Make(chip, UIImages.C4Icon, {
	size = UDim2.fromOffset(22, 22), pos = UDim2.new(0, 12, 0.5, 0),
	anchor = Vector2.new(0, 0.5),
})
local labelX = icon and 40 or 12

local label = UIStyle.label(chip, {
	text = "C4  0", size = UDim2.new(1, -labelX - 6, 1, 0), pos = UDim2.new(0, labelX, 0, 0),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Text, min = 10, max = 15,
})

local function render()
	chip.Visible = maxCharges > 0
	label.Text = icon
		and ("%d/%d"):format(remaining, maxCharges)
		or ("C4  %d/%d"):format(remaining, maxCharges)
	-- Dim when spent so it's obvious at a glance.
	local out = remaining <= 0
	label.TextColor3 = out and C.Dim or C.Text
	accent.BackgroundColor3 = out and C.Stroke or C.Bad
	if icon then
		icon.ImageColor3 = out and C.Stroke or Color3.new(1, 1, 1)
		icon.ImageTransparency = out and 0.4 or 0
	end
end

Remotes.Get(Remotes.C4_STATE).OnClientEvent:Connect(function(left, max)
	if typeof(left) == "number" then remaining = left end
	if typeof(max) == "number" then maxCharges = max end
	render()
end)

-- ---------- planting ----------
local function aimDirection()
	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	local ok, mousePos = pcall(function()
		return player:GetMouse().Hit.Position
	end)
	if ok and mousePos and head and (mousePos - head.Position).Magnitude > 0.5 then
		return (mousePos - head.Position).Unit
	end
	local camera = workspace.CurrentCamera
	return camera and camera.CFrame.LookVector or nil
end

local function hookTool(tool)
	if hooked[tool] or tool.Name ~= Config.C4_TOOL_NAME then return end
	hooked[tool] = true
	tool.Activated:Connect(function()
		local direction = aimDirection()
		if direction then
			Remotes.Get(Remotes.PLANT_C4):FireServer(direction)
		end
	end)
end

local function watch(container)
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("Tool") then hookTool(child) end
	end
	container.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then hookTool(child) end
	end)
end

watch(player:WaitForChild("Backpack"))
player.CharacterAdded:Connect(function(character) watch(character) end)
if player.Character then watch(player.Character) end

-- ---------- blast FX ----------
local shakeTrauma = 0
local punchTrauma = 0 -- fast-decaying directional jolt, layered on top

local flash = Instance.new("Frame")
flash.Size = UDim2.fromScale(1, 1)
flash.BackgroundColor3 = Color3.fromRGB(255, 220, 180)
flash.BackgroundTransparency = 1
flash.BorderSizePixel = 0
flash.ZIndex = 0
flash.Parent = gui

Remotes.Get(Remotes.C4_BLAST).OnClientEvent:Connect(function(position)
	if typeof(position) ~= "Vector3" then return end
	local camera = workspace.CurrentCamera
	if not camera then return end

	-- Distance falloff: a blast across the mall shouldn't rattle you the
	-- same as one at your feet.
	local distance = (position - camera.CFrame.Position).Magnitude
	local strength = math.clamp(1 - distance / Config.C4_SHAKE_RADIUS, 0, 1)
	if strength <= 0.01 then return end

	shakeTrauma = math.min(1, shakeTrauma + strength)
	punchTrauma = math.min(1, punchTrauma + strength)

	flash.BackgroundTransparency = 1 - (0.45 * strength)
	TweenService:Create(flash, TweenInfo.new(0.5), { BackgroundTransparency = 1 }):Play()

	-- Dust/spark puff at the blast site.
	local host = Instance.new("Part")
	host.Size = Vector3.one
	host.CFrame = CFrame.new(position)
	host.Anchored = true
	host.CanCollide = false
	host.CanQuery = false
	host.Transparency = 1
	host.Parent = workspace.CurrentCamera -- client-only, never replicates

	local smoke = Instance.new("ParticleEmitter")
	smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
	smoke.Lifetime = NumberRange.new(0.7, 1.6)
	smoke.Speed = NumberRange.new(18, 44)
	smoke.Rate = 0
	smoke.SpreadAngle = Vector2.new(180, 180)
	smoke.Size = NumberSequence.new(6)
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Color = ColorSequence.new(Color3.fromRGB(90, 88, 84))
	smoke.Parent = host
	smoke:Emit(40)

	local sparks = Instance.new("ParticleEmitter")
	sparks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparks.Lifetime = NumberRange.new(0.3, 0.7)
	sparks.Speed = NumberRange.new(35, 75)
	sparks.Rate = 0
	sparks.SpreadAngle = Vector2.new(180, 180)
	sparks.Size = NumberSequence.new(1.4)
	sparks.Color = ColorSequence.new(Color3.fromRGB(255, 180, 90))
	sparks.Parent = host
	sparks:Emit(50)

	Debris:AddItem(host, 3)
end)

-- Trauma-squared shake, same language as CameraEffects so blasts and
-- hammer impacts feel like they belong to one game.
RunService:BindToRenderStep("C4Shake", Enum.RenderPriority.Camera.Value + 2, function(dt)
	if shakeTrauma <= 0.001 and punchTrauma <= 0.001 then return end
	shakeTrauma = math.max(0, shakeTrauma - dt * Config.C4_SHAKE_DECAY)
	-- The punch decays much faster than the rattle: it's a single jolt
	-- that lands and is gone, layered over the sustained shaking.
	punchTrauma = math.max(0, punchTrauma - dt * 6)

	local camera = workspace.CurrentCamera
	if not camera then return end

	-- trauma^FALLOFF. The classic curve is ^2, but that makes anything
	-- past half-radius feel like nothing (0.5^2 = 0.25). A lower exponent
	-- keeps mid-range blasts meaty.
	local shake = shakeTrauma ^ Config.C4_SHAKE_FALLOFF
	local t = os.clock() * Config.C4_SHAKE_FREQUENCY

	-- Directional punch: a hard shove away from the blast on the first
	-- frames. This is what actually reads as force — random noise alone
	-- feels like a vibration, not an explosion.
	local punch = punchTrauma * punchTrauma * Config.C4_SHAKE_PUNCH

	camera.CFrame = camera.CFrame * CFrame.new(
		math.noise(t, 0) * shake * Config.C4_SHAKE_POSITION,
		math.noise(t, 14) * shake * Config.C4_SHAKE_POSITION,
		punch -- pushes the view backward, then settles
	) * CFrame.Angles(
		math.noise(t, 41) * shake * Config.C4_SHAKE_ROTATION + punch * 0.05,
		math.noise(t, 77) * shake * Config.C4_SHAKE_ROTATION,
		math.noise(t, 93) * shake * Config.C4_SHAKE_ROLL
	)
end)

render()
