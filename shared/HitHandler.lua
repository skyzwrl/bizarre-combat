local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FrameworkFolder = Shared.Framework
local ModulesFolder = Shared.Modules

local PoolManager = require(FrameworkFolder.PoolManager)
local CombatRules = require(FrameworkFolder.CombatRules)
local CombatPackets = require(Shared.Packets.CombatPackets)
local RagdollUtil = require(ModulesFolder.RagdollUtil)

local Players = game:GetService("Players")

export type HitData = {
	Target: Model,
	Attacker: Model,
	Damage: number,
	HitStun: number?,
	HitSourceTag: string?,
	CanHitCritical: boolean?,
	BlockBreakTag: string?,

	--- opt
	Knockback: {
		Direction: (vector | Vector3),
		Force: number,
		Duration: number,
		StatusTag: string?,
		TagTime: number?,
	}
}

export type ResultData = {
	Blocked: boolean,
	Dismissed: boolean,
	BlockBroken: boolean,
	PlayReaction: boolean,

	FinalDamage: number,
}

local HitHandler = {}

function HitHandler:GetPlayerStatus(Player: Player | Model)
	if not Player then return end

	if Player:IsA("Model") then
		Player = Players:GetPlayerFromCharacter(Player)
		if not Player then return end
	end

	local attackerPool = PoolManager:GetPool(Player.Name .. "_Character")

	if attackerPool then
		return attackerPool:GetClass("CharacterStatus")
	end
end

function HitHandler:GetBlockingStatus(Target: Model, Attacker: Model?, FoV: number?): (boolean, boolean)
	if not Target then
		return false
	end

	local TargetStatus = HitHandler:GetPlayerStatus()
	local AttributeBlock = Target:GetAttribute("Blocking") == true
	local IsBlocking = (AttributeBlock and TargetStatus and not CombatRules.CanBlock(TargetStatus.StatusRegistry)) or AttributeBlock
	local behindAttack = false

	if IsBlocking and Attacker then
		local targetRoot = Target:FindFirstChild("HumanoidRootPart")
		local attackerRoot = Attacker:FindFirstChild("HumanoidRootPart")
		if not targetRoot or not attackerRoot then
			return
		end

		local toAttacker = attackerRoot.Position - targetRoot.Position
		if toAttacker.Magnitude < 0 then
			return
		end

		local dot = toAttacker.Unit:Dot(targetRoot.CFrame.LookVector)
		if dot < (FoV or -0.3) then
			behindAttack = true
		end
	end

	return behindAttack
end

function HitHandler:ProcessBlocking(Target: Model, Attacker: Model, BlockBreakSource: string?): (boolean, boolean)
	local TargetPlayer = Players:GetPlayerFromCharacter(Target)
	local TargetStatus = HitHandler:GetPlayerStatus(TargetPlayer)
	local IsBlocking, BehindAttack = HitHandler:GetBlockingStatus(Target, Attacker)
	local BlockBroken = false

	if IsBlocking and BehindAttack then
		Target:SetAttribute("Blocking", false)
		if TargetPlayer then
			CombatPackets.BlockBroken.sendTo(nil, TargetPlayer)
		end

		if TargetStatus then
			CombatRules.AddTimedStatus(TargetStatus.StatusRegistry, "BlockBroken", 0.5, BlockBreakSource or "BlockBreak")
		end

		BlockBroken = true
	end

	return IsBlocking and not BehindAttack, BlockBroken
end

function HitHandler:DealDamage(Target: Model, Attacker: Model, Damage: number, CanHitCritical: boolean): number
	if not Target then
		return 0
	end

	local AttackerStatus = HitHandler:GetPlayerStatus(Attacker)
	local TargetStatus = HitHandler:GetPlayerStatus(Target)

	local AttackerDamageMult = AttackerStatus and AttackerStatus.StatsRegistry:GetStat("DamageMultiplier") or 1
	local CriticalChance = AttackerStatus and AttackerStatus.StatsRegistry:GetStat("CritChance") or 0
	local CriticalMultiplier = AttackerStatus and AttackerStatus.StatsRegistry:GetStat("CritMultiplier") or 1.5

	local FinalDamage = Damage * AttackerDamageMult
	if TargetStatus then
		local reduction = math.clamp(TargetStatus.StatsRegistry:GetStat("DamageReduction"), 0, 99)
		FinalDamage *= 1 - reduction / 100
	end

	if CanHitCritical and (math.random(100) < CriticalChance) then
		FinalDamage *= CriticalMultiplier
	end

	local Humanoid = Target:FindFirstChildOfClass("Humanoid")
	Humanoid:TakeDamage(FinalDamage)

	return FinalDamage
end

function HitHandler:TryKnockback(
	Target: Model,
	Attacker: Model,
	Direction: Vector3,
	Force: number,
	Duration: number,
	UpForce: Vector3?,
	SourceTag: string?,
	TagTime: number?
): boolean?
	local AttackerStatus = HitHandler:GetPlayerStatus(Attacker)
	local TargetStatus = HitHandler:GetPlayerStatus(Target)

	local Armoured = TargetStatus and CombatRules.HasArmor(TargetStatus.StatusRegistry)
	local MeleeImmune = TargetStatus and CombatRules.HasMeleeImmunity(TargetStatus.StatusRegistry)
	if Armoured or MeleeImmune then
		return false
	end

	local knockMult = AttackerStatus.StatsRegistry:GetStat("KnockbackStrength") or 1

	local launchVelocity = Direction * Force + (UpForce or Vector3.new(0, 10, 0))

	if TargetStatus then
		CombatRules.AddTimedStatus(TargetStatus.StatusRegistry, "Knockback", TagTime or 0.3, SourceTag or "Knockback")
	end

	RagdollUtil.RagdollTarget(Target, Duration, launchVelocity, Vector3.zero)

	return true
end

function HitHandler:GetKnockbackForce(Target: Model)
	local TargetStatus = HitHandler:GetPlayerStatus(Target)
end

function HitHandler:V3NormalizeOrDefault(Given: Vector3, Default: Vector3)
	local UnitVector = Given.Unit;
	if UnitVector ~= UnitVector then
		return Default
	end

	return UnitVector
end

function HitHandler:ProcessHit(Data: HitData): (boolean, ResultData)
	if not Data.Target then
		return
	end

	local TargetStatus = HitHandler:GetPlayerStatus(Data.Target)
	local TargetHumanoid = Data.Target:FindFirstChildOfClass("Humanoid")

	if not TargetHumanoid or TargetHumanoid.Health <= 0 then
		return
	end

	local HasIframe = TargetStatus and CombatRules.HasIFrame(TargetStatus.StatusRegistry)
	local Armoured = TargetStatus and CombatRules.HasArmor(TargetStatus.StatusRegistry)
	local MeleeImmune = TargetStatus and CombatRules.HasMeleeImmunity(TargetStatus.StatusRegistry)

	if HasIframe then
		return false, {
			Dismissed = true,
			Blocked = false,
			BlockBroken = false,
			PlayReaction = false,
			FinalDamage = 0,
		}
	end

	local Blocked, BlockBroken = HitHandler:ProcessBlocking(Data.Target, Data.Attacker, Data.HitSource)
	if Blocked then
		return false, {
			Dismissed = false,
			Blocked = true,
			BlockBroken = false,
			PlayReaction = false,
			FinalDamage = 0,
		}
	end

	local KnockbackApplied = false
	if Data.Knockback then
		local KnockbackData = Data.Knockback
		KnockbackApplied = HitHandler:TryKnockback(
			Data.Target,
			Data.Attacker,
			KnockbackData.Direction,
			KnockbackData.Force,
			KnockbackData.Duration,
			KnockbackData.SourceTag,
			KnockbackData.TagTime
		)
	end

	local FinalDamage = 0;
	if typeof(Data.Damage) == 'number' and Data.Damage > 0 then
		FinalDamage = HitHandler:DealDamage(Data.Target, Data.Attacker, Data.Damage)
	end

	if typeof(Data.HitStun) == 'number' and TargetStatus then
		CombatRules.AddTimedStatus(TargetStatus.StatusRegistry, "HitStun", Data.HitStun, Data.HitSourceTag or "M1Projectile")
	end

	return true, {
		Dismissed = false,
		Blocked = false,
		BlockBroken = BlockBroken,
		PlayReaction = not (Armoured or MeleeImmune or BlockBroken),
		FinalDamage = FinalDamage,
	}
end


return HitHandler
