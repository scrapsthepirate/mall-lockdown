-- ============================================================
-- MALL HEIST · Step 1: Destruction Prototype
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  SledgehammerClient
--
-- Client side of the swing, tuned for RESPONSIVENESS:
-- the whoosh + hammer animation play instantly on click (no
-- waiting for the server), while the server decides what breaks.
--
-- No animation assets needed: the swing is driven by tweening the
-- Tool's Grip CFrame. NOTE: other players don't see your swing
-- (Grip is local) — acceptable for the prototype; a real replicated
-- Animation asset is part of the step-6 juice pass.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local player = Players.LocalPlayer
local swingRemote = Remotes.Get(Remotes.SWING)

local hooked = {}
local activeTool = nil
local baseGrip = nil
local lastSwing = 0
local animConnection = nil

-- easing
local function easeOutQuad(t) return 1 - (1 - t) * (1 - t) end
local function easeInQuad(t) return t * t end

local function playLocalSound(parent, soundId, volume)
	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.Volume = volume
	sound.PlaybackSpeed = 1 + (math.random() - 0.5) * 0.12
	sound.Parent = parent
	sound:Play()
	Debris:AddItem(sound, 2)
end

-- Wind up (slow) -> slam (fast) -> settle. ~0.55s total.
local function playSwingAnim(tool)
	if animConnection then animConnection:Disconnect() end
	local t0 = os.clock()
	local DURATION = 0.55
	animConnection = RunService.RenderStepped:Connect(function()
		if not tool.Parent then animConnection:Disconnect(); return end
		local t = (os.clock() - t0) / DURATION
		if t >= 1 then
			tool.Grip = baseGrip
			animConnection:Disconnect()
			animConnection = nil
			return
		end
		local angle
		if t < 0.3 then
			angle = -0.75 * easeOutQuad(t / 0.3)                 -- windup (radians)
		elseif t < 0.55 then
			angle = -0.75 + 1.75 * easeInQuad((t - 0.3) / 0.25)  -- slam
		else
			angle = 1.0 * (1 - easeOutQuad((t - 0.55) / 0.45))   -- settle
		end
		tool.Grip = baseGrip * CFrame.Angles(angle, 0, 0)
	end)
end

local buffered = false

local function doSwing()
	lastSwing = os.clock()

	-- Instant local feedback (prediction)...
	if activeTool and activeTool:FindFirstChild("Handle") then
		playLocalSound(activeTool.Handle, Config.SOUND_SWING, 0.35)
	end
	if activeTool then playSwingAnim(activeTool) end

	-- ...but the server decides what breaks.
	-- Aim goes toward the MOUSE: click the thing you want to hit.
	-- (Falls back to camera direction when pointing at the sky.)
	local direction = nil
	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	local ok, mousePos = pcall(function()
		return player:GetMouse().Hit.Position
	end)
	if ok and mousePos and head and (mousePos - head.Position).Magnitude > 0.5 then
		direction = (mousePos - head.Position).Unit
	elseif workspace.CurrentCamera then
		direction = workspace.CurrentCamera.CFrame.LookVector
	end
	if direction then
		swingRemote:FireServer(direction)
	end
end

local function onActivated()
	local now = os.clock()
	local remaining = Config.SWING_COOLDOWN - (now - lastSwing)
	if remaining <= 0 then
		doSwing()
	elseif remaining <= Config.INPUT_BUFFER and not buffered then
		-- Clicked a hair early: fire when ready instead of dropping the
		-- input — invisible fix for "I clicked but nothing happened".
		buffered = true
		task.delay(remaining, function()
			buffered = false
			if activeTool then doSwing() end
		end)
	end
end

local function hookTool(tool)
	if hooked[tool] or tool.Name ~= Config.TOOL_NAME then return end
	hooked[tool] = true

	tool.Equipped:Connect(function()
		activeTool = tool
		baseGrip = tool.Grip
	end)
	tool.Unequipped:Connect(function()
		if animConnection then animConnection:Disconnect(); animConnection = nil end
		if activeTool == tool then
			tool.Grip = baseGrip or tool.Grip
			activeTool = nil
		end
	end)
	tool.Activated:Connect(onActivated)
end

local function watchContainer(container)
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("Tool") then hookTool(child) end
	end
	container.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then hookTool(child) end
	end)
end

watchContainer(player:WaitForChild("Backpack"))
player.CharacterAdded:Connect(function(character)
	watchContainer(character)
end)
if player.Character then
	watchContainer(player.Character)
end
