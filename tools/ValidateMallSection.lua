-- ============================================================
-- MALL HEIST · Step 4 tool: map validator (v2 — matches the
-- forgiving registration rules: tag Models OR single Parts)
--
-- NOT a game script — do NOT put this in ServerScriptService.
-- HOW TO USE: in Roblox Studio EDIT mode, open View -> Command Bar,
-- paste this ENTIRE file, press Enter. It audits your hand-built
-- mall and prints every problem it finds to the Output window.
-- ============================================================

local CollectionService = game:GetService("CollectionService")

local MAX_BREAKABLE_SIZE = 60 -- must match Config.MAX_BREAKABLE_SIZE

local problems = 0
local checked = 0
local function complain(fmt, ...)
	problems += 1
	print(("      ⚠ " .. fmt):format(...))
end

-- same fallback order as BreakableService.resolveBody
local function resolveBody(instance)
	if instance:IsA("BasePart") then return instance, "self" end
	local body = instance:FindFirstChild("Body")
	if body and body:IsA("BasePart") then return body, "named" end
	if instance.PrimaryPart then return instance.PrimaryPart, "primary" end
	local biggest, vol = nil, 0
	for _, d in ipairs(instance:GetDescendants()) do
		if d:IsA("BasePart") then
			local v = d.Size.X * d.Size.Y * d.Size.Z
			if v > vol then biggest, vol = d, v end
		end
	end
	return biggest, biggest and "largest" or nil
end

print("== Mall Heist map audit ==")

for _, instance in ipairs(CollectionService:GetTagged("BreakableWall")) do
	checked += 1
	print(("  Checking: %s (%s)"):format(instance:GetFullName(), instance.ClassName))

	local body, how = resolveBody(instance)
	if not body then
		complain("no parts inside at all — cannot be breakable")
	else
		if how == "primary" then
			print(("      · using PrimaryPart '%s' as Body (rename it 'Body' to be explicit)"):format(body.Name))
		elseif how == "largest" then
			print(("      · using largest part '%s' as Body — is that the right one?"):format(body.Name))
		end
		if not body.Anchored then complain("Body '%s' must be Anchored", body.Name) end
		if not body.CanQuery then complain("Body '%s' CanQuery must be true (hammer can't see it)", body.Name) end

		local maxDim = math.max(body.Size.X, body.Size.Y, body.Size.Z)
		if maxDim > MAX_BREAKABLE_SIZE then
			complain("'%s' is %.0f studs — the game REFUSES structures this big. Tag props inside the mall, not the mall.", body.Name, maxDim)
		end
	end

	for _, attr in ipairs({ "MaxHealth", "LootId", "AlarmValue" }) do
		if instance:GetAttribute(attr) == nil then
			complain("missing attribute: %s", attr)
		end
	end
	if instance:GetAttribute("LootId") == nil then
		print("      · valid LootIds: atm, display_case, drywall_scrap, electronics_store,")
		print("        jewelry_store, clothing_store, food_court, storefront_glass")
	end

	local chunks = instance:FindFirstChild("Chunks")
	if not chunks or #chunks:GetChildren() == 0 then
		print("      · no authored Chunks — auto-fragmentation handles it ✓")
	end
end

if checked == 0 then
	complain("nothing tagged 'BreakableWall' found — tag the PROPS inside your mall (cases, racks, TVs, registers)")
end

-- Wing gates (step 5): purchase doors into richer areas
for _, gate in ipairs(CollectionService:GetTagged("WingGate")) do
	print(("  WingGate: %s"):format(gate:GetFullName()))
	if not gate:IsA("BasePart") then
		complain("WingGate must be a Part, got %s", gate.ClassName)
	elseif not gate.Anchored then
		complain("WingGate must be Anchored")
	end
	print(("      · will sell '%s' for $%s"):format(
		gate:GetAttribute("WingId") or "north_wing", gate:GetAttribute("Cost") or 2500))
end

-- Prop slots (run variety): where rerolled props appear each run
local slots = CollectionService:GetTagged("PropSlot")
print(("  PropSlots: %d found"):format(#slots))
for _, slot in ipairs(slots) do
	if not slot:IsA("BasePart") then
		complain("PropSlot must be a Part: %s", slot:GetFullName())
	elseif not slot.Anchored then
		complain("PropSlot must be Anchored: %s", slot:GetFullName())
	end
end
if #slots == 0 then
	print("      · no PropSlots — every run will look identical. Scatter some markers.")
end

if #CollectionService:GetTagged("ExtractionZone") == 0 then
	complain("no ExtractionZone — the game will spawn a temporary pad near spawn")
end
if #CollectionService:GetTagged("HeistSpawn") == 0 then
	complain("no HeistSpawn — insert a SpawnLocation (auto-tags) or tag one yourself")
end
if not workspace:FindFirstChild("MallSection") then
	complain("workspace.MallSection not found — the gray-box test scene will build instead of yours")
end

-- Free-model malware sweep: scripts don't belong in decoration.
local mallSection = workspace:FindFirstChild("MallSection")
if mallSection then
	for _, inst in ipairs(mallSection:GetDescendants()) do
		if inst:IsA("LuaSourceContainer") then
			complain("SCRIPT inside your map: %s — free-model hitchhiker? DELETE IT.", inst:GetFullName())
		end
	end
end

print(("== Audit done: %d tagged prop(s), %d problem(s) =="):format(checked, problems))
if problems == 0 then
	print("All clear — press Play.")
end
