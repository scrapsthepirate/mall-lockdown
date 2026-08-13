-- ============================================================
-- MALL HEIST · Step 1: Destruction Prototype
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  CameraEffects
--
-- Personal juice: camera shake (trauma-based), FOV punch, and a
-- micro hit-stop on killing blows. Driven by the server's Impact
-- event — so YOUR hits feel earned and nearby destruction rumbles
-- you at distance. Sounds/particles are handled server-side so
-- everyone experiences the same break; this script is only what
-- YOUR body feels.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local player = Players.LocalPlayer

local trauma = 0      -- 0..1, decays over time (shake = trauma^2)
local fovPunch = 0    -- 0..1, decays fast
local baseFov = 70

-- Freeze your animation tracks for a blink on the killing blow.
-- (Light v1 hit-stop: with real smash animations in step 6 this
-- reads as a true impact frame.)
local function hitStop(seconds)
	local character = player.Character
	if not character then return end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then return end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then return end

	local frozen = {}
	for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
		track:AdjustSpeed(0)
		table.insert(frozen, track)
	end
	task.delay(seconds, function()
		for _, track in ipairs(frozen) do
			pcall(function() track:AdjustSpeed(1) end)
		end
	end)
end

Remotes.Get(Remotes.IMPACT).OnClientEvent:Connect(function(position, _normal, isKillBlow, hitter, byProxy)
	local camera = workspace.CurrentCamera
	if not camera then return end

	-- A CREW hit reports the boss as hitter (so alarm/loot credit them),
	-- but it is NOT the boss swinging. Without this check every crew
	-- member rattled the owner's camera at full strength every 1.5s and
	-- fired the kill FOV punch + hit-stop on props they never touched.
	local isOwnSwing = (hitter == player) and not byProxy

	local base = isKillBlow and Config.SHAKE_ON_KILL or Config.SHAKE_ON_HIT
	local scale
	if isOwnSwing then
		scale = 1 -- your own hits land at full strength
	else
		local distance = (position - camera.CFrame.Position).Magnitude
		scale = math.clamp(1 - distance / Config.NEARBY_SHAKE_RADIUS, 0, 1)
		-- Crew work right next to you constantly, so even the
		-- distance-attenuated shake would be a permanent rumble.
		if byProxy then scale = scale * Config.CREW_SHAKE_SCALE end
	end
	trauma = math.min(1, trauma + base * scale)

	if isOwnSwing and isKillBlow then
		fovPunch = 1
		hitStop(Config.HITSTOP_KILL)
	end
end)

RunService:BindToRenderStep("MallHeistShake", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	-- --- trauma shake: offset = trauma^2 * smooth noise ---
	trauma = math.max(0, trauma - dt * 1.3)
	local shake = trauma * trauma
	if humanoid then
		if shake > 0.001 then
			local t = os.clock() * 26
			humanoid.CameraOffset = Vector3.new(
				math.noise(t, 7.3),
				math.noise(t, 17.7),
				math.noise(t, 27.1)
			) * (1.1 * shake)
		elseif humanoid.CameraOffset.Magnitude > 0 then
			humanoid.CameraOffset = Vector3.zero
		end
	end

	-- --- FOV punch on killing blows ---
	local camera = workspace.CurrentCamera
	if camera then
		if camera.FieldOfView > 0 and fovPunch <= 0.001 and camera.FieldOfView ~= baseFov then
			baseFov = camera.FieldOfView -- track external changes instead of clobbering
		end
		fovPunch = math.max(0, fovPunch - dt * 4)
		camera.FieldOfView = baseFov - Config.FOV_PUNCH_KILL * (fovPunch * fovPunch)

		-- --- STEP-6: rotational shake ---
		-- Position shake (CameraOffset) alone reads as "vibration";
		-- a few degrees of roll/pitch noise reads as IMPACT. Applied
		-- post-camera-update (this binding runs after it) so we never
		-- fight the camera script — it resets the CFrame every frame
		-- and we just tilt what it produced.
		if shake > 0.001 then
			local rt = os.clock() * 21
			camera.CFrame = camera.CFrame * CFrame.Angles(
				math.noise(rt, 91.3) * shake * Config.SHAKE_ROT_MAX,
				math.noise(rt, 127.7) * shake * Config.SHAKE_ROT_MAX,
				math.noise(rt, 157.1) * shake * Config.SHAKE_ROT_MAX * 1.5 -- favor roll
			)
		end
	end
end)
