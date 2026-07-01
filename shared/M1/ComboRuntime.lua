local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatPackets = require(Shared.Packets.CombatPackets)

local ComboRuntime = {}

function ComboRuntime.Begin(service, config, context, data)
	local player = service.Player
	local character = player and player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		return nil
	end

	local requestedCombo = if type(data) == "table" then tonumber(data.Combo) else nil
	if not requestedCombo or requestedCombo < 1 or requestedCombo > (config.MaxCombo or 1) then
		return nil
	end

	local runtime = context.Runtime
	local now = workspace:GetServerTimeNow()

	local attackSpeed = 1
	local pool = service.GetCharacterPool and service:GetCharacterPool()
	if pool then
		local status = pool:GetClass("CharacterStatus")
		if status then
			attackSpeed = status.StatsRegistry:GetStat("AttackSpeed") or 1
		end
	end

	local cooldown = (config.AttackCooldown or 0.45) / attackSpeed
	if runtime.LastM1Time and now - runtime.LastM1Time < cooldown * 0.7 then
		return nil
	end

	if not runtime.LastM1Time or now - runtime.LastM1Time > (config.ComboResetTime or 1.2) then
		runtime.Combo = 0
	end

	runtime.LastM1Time = now
	runtime.Combo = (runtime.Combo or 0) + 1
	if runtime.Combo > (config.MaxCombo or 1) then
		runtime.Combo = 1
	end

	local combo = runtime.Combo

	CombatPackets.M1Animation.sendToAll({
		Character = character,
		Combo = combo,
	})

	return combo
end

return ComboRuntime
