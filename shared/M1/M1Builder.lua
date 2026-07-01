local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SkillClass = require(Shared.Modules.Skills.SkillClass)

local M1Folder = script.Parent

local M1Builder = {}

local function getComboStep(definition, combo)
	local sequence = definition.Sequence
	if type(sequence) ~= "table" then
		return {
			Type = definition.DefaultType or "Melee",
		}
	end

	return sequence[combo] or sequence[1]
end

local function callOverride(definition, hookName, service, config, context, data, step)
	local hook = definition[hookName]
	if typeof(hook) == "function" then
		return hook(service, config, context, data, step)
	end

	return nil
end

function M1Builder.new(skillName, definition)
	definition = definition or {}

	local M1 = SkillClass.new(skillName or "M1")

	M1:Connect(M1.Enum.Events.ServerStart, function(skill, service, data)
		local ComboRuntime = require(M1Folder.ComboRuntime)
		local config = skill:GetConfig()
		local context = skill:GetContext(service.Player)

		local combo = ComboRuntime.Begin(service, config, context, data)
		if not combo then return false end

		local step = getComboStep(definition, combo)
		if not step then return false end

		context.Runtime.CurrentStep = step
		context.Runtime.HitProcessed = false

		local overrideResult = callOverride(definition, "OnServerStart", service, config, context, data, step)
		if overrideResult ~= nil then
			return overrideResult
		end

		if step.Type == "Projectile" then
			local ProjectileHit = require(M1Folder.ProjectileHit)
			return ProjectileHit.ServerStart(service, config, context, data, step, definition)
		end

		return true
	end)

	M1:Connect(M1.Enum.Events.ServerInput, function(skill, service, data)
		local config = skill:GetConfig()
		local context = skill:GetContext(service.Player)
		local step = context.Runtime.CurrentStep
		if not step then return false end

		local overrideResult = callOverride(definition, "OnServerInput", service, config, context, data, step)
		if overrideResult ~= nil then
			return overrideResult
		end

		if step.Type == "Projectile" then
			local ProjectileHit = require(M1Folder.ProjectileHit)
			return ProjectileHit.ServerInput(service, config, context, data, step, definition)
		end

		return true
	end)

	M1:Connect(M1.Enum.Events.ServerHit, function(skill, service, data)
		local config = skill:GetConfig()
		local context = skill:GetContext(service.Player)
		local combo = context.Runtime.Combo or (type(data) == "table" and tonumber(data.Combo)) or 1
		local step = context.Runtime.CurrentStep or getComboStep(definition, combo)
		if not step then return false end

		local overrideResult = callOverride(definition, "OnServerHit", service, config, context, data, step)
		if overrideResult ~= nil then
			return overrideResult
		end

		if step.Type == "Melee" or step.Type == nil then
			if context.Runtime.HitProcessed then return false end

			local MeleeHit = require(M1Folder.MeleeHit)
			local result = MeleeHit.ServerHit(service, config, context, data, step, definition)
			if result then
				context.Runtime.HitProcessed = true
			end

			return result
		end

		return true
	end)

	M1:Connect(M1.Enum.Events.ServerCleanup, function(skill, service)
		local config = skill:GetConfig()
		local context = skill:GetContext(service.Player)
		local ProjectileHit = require(M1Folder.ProjectileHit)
		if ProjectileHit.ServerCleanup then
			ProjectileHit.ServerCleanup(service, config, context)
		end

		context.Runtime.CurrentStep = nil
	end)

	return M1
end

return M1Builder
