local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FrameworkFolder = Shared:WaitForChild("Framework")
local ModulesFolder = Shared:WaitForChild("Modules")

local PoolManager = require(FrameworkFolder:WaitForChild("PoolManager"))
local CombatRules = require(FrameworkFolder:WaitForChild("CombatRules"))
local CombatPackets = require(Shared.Packets.CombatPackets)
local CharacterAnims = require(ModulesFolder:WaitForChild("CharacterAnims"))
local RagdollUtil = require(ModulesFolder:WaitForChild("RagdollUtil"))
local HitHandler = require(ModulesFolder.HitHandler)


local MeleeHit = {}

local WORLD_COLLISION_FOLDERS = { "Map", "Destructables", "Destructibles", "Destructible" }

local function buildWorldRayParams()
	local world = workspace:FindFirstChild("World")
	local roots = {}

	for _, name in WORLD_COLLISION_FOLDERS do
		local root = world and world:FindFirstChild(name)
		if root then
			table.insert(roots, root)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = roots
	params.IgnoreWater = true

	return params
end

local function hasLineOfSight(fromPosition, toPosition)
	if typeof(fromPosition) ~= "Vector3" or typeof(toPosition) ~= "Vector3" then
		return false
	end

	local delta = toPosition - fromPosition
	if delta.Magnitude <= 0.001 then
		return true
	end

	return workspace:Raycast(fromPosition, delta, buildWorldRayParams()) == nil
end

local function sendHitStop(attackerPlayer, targetPlayer, duration, weight, source)
	duration = math.clamp(tonumber(duration) or 0, 0, 0.14)
	if duration <= 0 then return end

	local payload = {
		Duration = duration,
		Weight = weight or 1,
		Source = source or "M1",
	}

	if attackerPlayer then
		CombatPackets.HitStop.sendTo(payload, attackerPlayer)
	end

	if targetPlayer and targetPlayer ~= attackerPlayer then
		CombatPackets.HitStop.sendTo(payload, targetPlayer)
	end
end

local function getTargetRewind(service, target, timestamp)
	local targetPlayer = Players:GetPlayerFromCharacter(target)
	local targetRoot = target:FindFirstChild("HumanoidRootPart")

	if targetPlayer and service.GetRewindCFrame then
		local rewindCF = service:GetRewindCFrame(targetPlayer, timestamp, 0.2)
		return rewindCF, targetPlayer
	end

	if targetRoot then
		return targetRoot.CFrame, targetPlayer
	end

	return nil, targetPlayer
end

local function applyDoTEffects(attackerPlayer, targetPlayer)
	if not attackerPlayer or not targetPlayer then return end

	local attackerPool = PoolManager:GetPool(attackerPlayer.Name .. "_Character")
	local targetPool = PoolManager:GetPool(targetPlayer.Name .. "_Character")
	if not attackerPool or not targetPool then return end

	local attackerStatus = attackerPool:GetClass("CharacterStatus")
	local traitService = attackerPool:GetClass("TraitService")
	local dotHandler = targetPool:GetClass("DoTHandler")

	if not dotHandler or not traitService or not attackerStatus then
		return
	end

	local TraitsConfig = require(Shared.Config.TraitsConfig)
	local canStackDot = attackerStatus.StatsRegistry:GetStat("DoTStackable") > 0

	if traitService.Applied then
		for _, traitId in traitService:GetTraits() do
			local traitData = TraitsConfig.Traits[traitId]
			if not traitData or not traitData.DoT then
				continue
			end

			local dot = traitData.DoT
			dotHandler:ApplyDoT(dot.Type, dot.Damage, dot.Duration, dot.Interval, canStackDot)
		end
	end
end

function MeleeHit.ServerHit(service, config, context, data, step, definition)
	if type(data) ~= "table" or type(data.Targets) ~= "table" then
		return false
	end

	local player = service.Player
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not humanoid or humanoid.Health <= 0 or not rootPart then
		return false
	end

	local pool = service.GetCharacterPool and service:GetCharacterPool()
	local attackerStatus = pool and pool:GetClass("CharacterStatus")
	if not attackerStatus then
		return false
	end

	if CombatRules.IsActionLocked(attackerStatus.StatusRegistry) then
		return false
	end

	local attackSpeed = attackerStatus.StatsRegistry:GetStat("AttackSpeed") or 1
	local combo = context.Runtime.Combo or tonumber(data.Combo) or 1
	local timestamp = service.ClampTimestamp and service:ClampTimestamp(data.Timestamp, 0.2) or data.Timestamp

	local knockbackMultiplier = attackerStatus.StatsRegistry:GetStat("KnockbackStrength") or 1
	local damageMultiplier = attackerStatus.StatsRegistry:GetStat("DamageMultiplier") or 1
	local criticalChance = attackerStatus.StatsRegistry:GetStat("CritChance") or 0
	local criticalMultiplier = attackerStatus.StatsRegistry:GetStat("CritMultiplier") or 1.5

	for _, target in data.Targets do
		if target == character or not target:IsA("Model") then
			continue
		end

		local targetHumanoid = target:FindFirstChildOfClass("Humanoid")
		local targetRoot = target:FindFirstChild("HumanoidRootPart")
		if not targetHumanoid or targetHumanoid.Health <= 0 or not targetRoot then
			continue
		end

		local rewindCF, targetPlayer = getTargetRewind(service, target, timestamp)
		if not rewindCF then
			continue
		end

		local distance = (rootPart.Position - rewindCF.Position).Magnitude
		if distance > (config.MaxHitDistance or 15) then
			continue
		end

		local targetStatus = nil
		if targetPlayer then
			local targetPool = PoolManager:GetPool(targetPlayer.Name .. "_Character")
			targetStatus = targetPool and targetPool:GetClass("CharacterStatus")
		end

		local rayOrigin = rootPart.Position + Vector3.new(0, 1.5, 0)
		local rayTarget = rewindCF.Position + Vector3.new(0, 1.5, 0)

		if not CombatRules.IsPointInM1Hitbox(rootPart, rewindCF.Position, config, 2)
			or not hasLineOfSight(rayOrigin, rayTarget) then
			continue
		end

		local IsLast = combo == config.MaxCombo
		local DamageTable = step.Damage or config.Damage or {}
		local BaseDamage = DamageTable[combo] or DamageTable[1] or 5
		local StunDuration = ((config.AttackCooldown or 0.45) / attackSpeed)
			* (config.HitStunMultiplier or 1.2)
			+ (config.HitStunBonus or 0.05)

		local KnockbackData = if IsLast then {
			Force = (30 + combo * 5) * knockbackMultiplier,
			Direction = HitHandler:V3NormalizeOrDefault(targetRoot.Position - rootPart.Position, rootPart.CFrame.LookVector),
			Duration = config.FinalRagdollDuration,
			SourceTag = "M1Knockback",
			TagTime = 0.3,
		} else nil

		local Success, Result = HitHandler:ProcessHit({
			Target = target,
			Attacker = character,
			Damage = BaseDamage,
			HitStun = StunDuration,
			BlockBreakTag = "M1BlockBreak",
			CanHitCritical = true,
		})


		if Result.Blocked then
			sendHitStop(player, targetPlayer, CombatRules.GetHitStopDuration(config, "Block", false), 1, "M1Block")

			continue
		elseif not Success then
			continue
		end

		if service.PlayM1HitEffect then
			service:PlayM1HitEffect(config.M1HitEffect, target)
		end

		sendHitStop(
			player,
			targetPlayer,
			CombatRules.GetHitStopDuration(config, "Hit", combo == config.MaxCombo),
			combo == config.MaxCombo and 3 or 2,
			"M1Hit"
		)

		if Result.PlayReaction then
			CharacterAnims.PlayHitReaction(target, combo)

			if targetPlayer then
				CombatPackets.M1Stunned.sendTo(combo, targetPlayer)
			end
		end

		applyDoTEffects(player, targetPlayer)
	end

	return true
end

return MeleeHit
