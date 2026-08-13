-- ============================================================
-- MALL LOCKDOWN · CoreGui coexistence
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  CoreGuiLayout
--
-- Custom HUD uses full-screen coordinates (IgnoreGuiInset=true). Keep
-- Roblox's top bar, remove PlayerList, and deliberately anchor the new
-- TextChat window in the lower-left so HUB/STAMPS remain readable.
-- ============================================================

local StarterGui = game:GetService("StarterGui")
local TextChatService = game:GetService("TextChatService")

local function configure()
	-- Keep top bar/menu/chat buttons; only remove the player leaderboard.
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
	end)

	-- Legacy chat fallback. It is ignored by modern TextChatService, but
	-- safely covers an experience/account still using the old core chat.
	pcall(function()
		StarterGui:SetCore("ChatWindowPosition", UDim2.new(0, 10, 1, -250))
	end)
	pcall(function()
		StarterGui:SetCore("ChatWindowSize", UDim2.fromOffset(390, 210))
	end)

	-- THIS is the path your screenshot uses: Roblox's modern text chat.
	-- It has alignment/scales, not arbitrary Position. Bottom + Left gives
	-- the desired lower-left chat layout and keeps it below the HUD.
	pcall(function()
		local window = TextChatService.ChatWindowConfiguration
		window.Enabled = true
		window.HorizontalAlignment = Enum.HorizontalAlignment.Left
		window.VerticalAlignment = Enum.VerticalAlignment.Bottom
		window.WidthScale = 0.30
		window.HeightScale = 0.26
		window.BackgroundTransparency = 0.18
	end)
	pcall(function()
		local input = TextChatService.ChatInputBarConfiguration
		input.Enabled = true
		input.BackgroundTransparency = 0.12
	end)
end

-- Core configuration may not exist in the first frame. Retry long enough
-- for both legacy and TextChat CoreScripts to initialize, then stop.
task.spawn(function()
	for _ = 1, 16 do
		configure()
		task.wait(0.35)
	end
end)
