local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ModulesFolder = Shared:WaitForChild("Modules")

local ProjectileHandler = require(ModulesFolder:WaitForChild("ProjectileHandler"))

local ProjectileHit = {}

local EXTRA_PROJECTILE_KEYS = {
	"BulletPath",
	"BulletPrefix",
	"BulletCount",
	"BulletIndex",
	"MinVisualTime",
	"VisualLinger",
	"VisualDisableDelay",
	"EmitOnCreate",
	"ProjectileTargets",
	"CanHitProjectiles",
	"ImpactDuration",
}

local function getEffectService()
	return require(ServerScriptService.Server.Framework.EffectService)
end

local function getProjectileConfig(config, step, definition)
	local key = step.ProjectileConfigKey or definition.ProjectileConfigKey or "M1Projectile"
	return step.Projectile or definition.Projectile or (key and config[key])
end

local function shouldUseProjectileDestruction(destructionConfig, combo, maxCombo)
	if not destructionConfig or destructionConfig == false then return false end
	if type(destructionConfig) ~= "table" then return true end
	if destructionConfig.Enabled == false then return false end

	if destructionConfig.LastOnly or destructionConfig.OnlyLastCombo then
		return combo == maxCombo
	end

	if destructionConfig.Combo == "Last" then
		return combo == maxCombo
	end

	if type(destructionConfig.Combo) == "number" then
		return combo == destructionConfig.Combo
	end

	if type(destructionConfig.Combos) == "table" then
		if destructionConfig.Combos[combo] == true then return true end
		return table.find(destructionConfig.Combos, combo) ~= nil
	end

	return true
end

local function copyProjectileConfig(projectileConfig, step, definition)
	local copy = {}

	for key, value in projectileConfig do
		copy[key] = value
	end

	copy.Behavior = step.Behavior or definition.Behavior or copy.Behavior
	copy.Duration = copy.Duration or copy.BulletDuration

	return copy
end

local function getDamage(config, projectileConfig, step, combo)
	if type(step.Damage) == "number" then
		return step.Damage
	end

	if type(projectileConfig.Damage) == "number" then
		return projectileConfig.Damage
	end

	local damageTable = step.Damage or config.Damage or {}
	return damageTable[combo] or damageTable[1] or 5
end

local function getStunDuration(config, projectileConfig, step, service)
	if step.StunDuration then
		return step.StunDuration
	end

	if projectileConfig.StunDuration then
		return projectileConfig.StunDuration
	end

	local attackSpeed = 1
	local pool = service.GetCharacterPool and service:GetCharacterPool()
	local status = pool and pool:GetClass("CharacterStatus")

	if status then
		attackSpeed = status.StatsRegistry:GetStat("AttackSpeed") or 1
	end

	return ((config.AttackCooldown or 0.45) / attackSpeed)
		* (config.HitStunMultiplier or 1.2)
		+ (config.HitStunBonus or 0.05)
end

local function buildExtra(config, projectileConfig, step, definition, combo, service)
	local extra = {}

	for _, key in EXTRA_PROJECTILE_KEYS do
		if projectileConfig[key] ~= nil then
			extra[key] = projectileConfig[key]
		end
	end

	for key, value in definition.ExtraData or {} do
		extra[key] = value
	end

	for key, value in step.ExtraData or {} do
		extra[key] = value
	end

	local maxCombo = config.MaxCombo or 1
	local isLast = step.Finisher == true or combo == maxCombo

	extra.Combo = combo
	extra.Damage = getDamage(config, projectileConfig, step, combo)
	extra.IsLastCombo = isLast
	extra.StunDuration = getStunDuration(config, projectileConfig, step, service)
	extra.HitStopDuration = step.HitStopDuration or projectileConfig.HitStopDuration
	extra.RagdollDuration = step.RagdollDuration or projectileConfig.RagdollDuration
	extra.M1HitEffect = step.M1HitEffect or config.M1HitEffect or projectileConfig.M1HitEffect

	if shouldUseProjectileDestruction(projectileConfig.Destruction, combo, maxCombo) then
		extra.Destruction = projectileConfig.Destruction
	end

	return extra
end

local function fireProjectile(service, config, context, originOverride, directionOverride, step, definition)
	local runtime = context.Runtime
	local combo = runtime.Combo or 1

	local projectileConfig = getProjectileConfig(config, step, definition)
	if not projectileConfig then return false end

	local player = service.Player
	local character = player and player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if not character or not rootPart or not humanoid or humanoid.Health <= 0 then
		return false
	end

	local projectileCopy = copyProjectileConfig(projectileConfig, step, definition)

	local payload = {
		Origin = originOverride,
		Direction = directionOverride,
	}

	local origin = ProjectileHandler.GetPayloadOrigin(
		payload,
		character,
		projectileCopy.MuzzlePath or config.MuzzlePath or {},
		rootPart,
		projectileCopy.MaxClientOriginDistance or projectileCopy.MaxOriginDistance or 12,
		projectileCopy.MuzzleOffset
	)

	local direction = ProjectileHandler.GetPayloadDirection(payload, rootPart.CFrame.LookVector)
	if direction.Magnitude <= 0.001 then
		return false
	end

	local extra = buildExtra(config, projectileCopy, step, definition, combo, service)
	local projectile, projectileService = ProjectileHandler.Fire(service, projectileCopy, origin, direction, extra)

	runtime.ActiveProjectile = projectile
	runtime.ProjectileService = projectileService

	return projectile ~= nil
end

function ProjectileHit.ServerStart(service, config, context, data, step, definition)
	local projectileConfig = getProjectileConfig(config, step, definition)
	if not projectileConfig then return false end

	local player = service.Player
	local character = player and player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if not character or not humanoid or humanoid.Health <= 0 then
		return false
	end

	local runtime = context.Runtime
	local pending = {
		Combo = runtime.Combo or 1,
		Character = character,
		Fired = false,
		StartedAt = workspace:GetServerTimeNow(),
		Step = step,
		Definition = definition,
	}

	runtime.PendingProjectile = pending

	task.delay(projectileConfig.ServerFallbackTime or step.ServerFallbackTime or 0.35, function()
		if runtime.PendingProjectile ~= pending or pending.Fired then return end

		pending.Fired = true
		runtime.PendingProjectile = nil

		fireProjectile(service, config, context, nil, nil, step, definition)
	end)

	return true
end

function ProjectileHit.ServerInput(service, config, context, data, step, definition)
	if type(data) ~= "table" or data.InputType ~= "Effect" then
		return false
	end

	local payload = data.Payload
	if type(payload) ~= "table" then
		return false
	end

	local runtime = context.Runtime
	local pending = runtime.PendingProjectile

	if not pending or pending.Fired then
		return false
	end

	if payload.Combo and pending.Combo ~= payload.Combo then
		return false
	end

	local effectCasted = getEffectService():HandleM1Effect(service.Player, payload, config)
	if not effectCasted then
		return false
	end

	pending.Fired = true
	runtime.PendingProjectile = nil

	return fireProjectile(service, config, context, payload.Origin, payload.Direction, step, definition)
end

function ProjectileHit.ServerCleanup(service, config, context)
	local runtime = context.Runtime
	if not runtime then return end

	runtime.PendingProjectile = nil

	if runtime.DestroyProjectileOnCleanup
		and runtime.ActiveProjectile
		and runtime.ActiveProjectile.Alive
		and runtime.ProjectileService then
		runtime.ProjectileService:DestroyProjectile(runtime.ActiveProjectile.Id, runtime.ActiveProjectile.Position, true)
	end

	runtime.ActiveProjectile = nil
	runtime.ProjectileService = nil
end

return ProjectileHit
