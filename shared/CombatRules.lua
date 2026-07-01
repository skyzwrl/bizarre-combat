local CombatRules = {}

local ACTION_LOCK_STATUSES = {
	Stunned = true,
	HitStun = true,
	SelfLock = true,
	Casting = true,
	Recovery = true,
	Knockback = true,
	BlockBroken = true,
	Ragdoll = true,
}

local MOVEMENT_LOCK_STATUSES = {
	Stunned = true,
	HitStun = true,
	SelfLock = true,
	Casting = true,
	Recovery = true,
	Knockback = true,
	Ragdoll = true,
	BlockBroken = true,
}

local BLOCK_LOCK_STATUSES = {
	Stunned = true,
	HitStun = true,
	SelfLock = true,
	Casting = true,
	Recovery = true,
	Knockback = true,
	Ragdoll = true,
	BlockBroken = true,
}

local DASH_LOCK_STATUSES = {
	Stunned = true,
	HitStun = true,
	SelfLock = true,
	Casting = true,
	Recovery = true,
	Knockback = true,
	Ragdoll = true,
	BlockBroken = true,
}

function CombatRules.GetStatus(registry, name)
	if not registry or not name then return 0 end
	if registry.GetStatus then
		return registry:GetStatus(name) or 0
	end
	return 0
end

function CombatRules.HasStatus(registry, name)
	return CombatRules.GetStatus(registry, name) > 0
end

function CombatRules.HasAnyStatus(registry, statusMap)
	if not registry then return false end
	for name in statusMap do
		if CombatRules.HasStatus(registry, name) then
			return true
		end
	end
	return false
end

function CombatRules.IsActionLocked(registry)
	return CombatRules.HasAnyStatus(registry, ACTION_LOCK_STATUSES)
end

function CombatRules.IsMovementLocked(registry)
	return CombatRules.HasAnyStatus(registry, MOVEMENT_LOCK_STATUSES)
end

function CombatRules.CanBlock(registry)
	return not CombatRules.HasAnyStatus(registry, BLOCK_LOCK_STATUSES)
end

function CombatRules.CanDash(registry)
	return not CombatRules.HasAnyStatus(registry, DASH_LOCK_STATUSES)
end

function CombatRules.HasIFrame(registry)
	return CombatRules.HasStatus(registry, "IFrame")
end

function CombatRules.HasArmor(registry)
	return CombatRules.HasStatus(registry, "Armor")
end

function CombatRules.HasMeleeImmunity(registry)
	return CombatRules.HasStatus(registry, "MeleeImmunity")
end

function CombatRules.IsCombatBusy(stateManager, combatController)
	if stateManager then
		if stateManager.CurrentState == "Combat" or stateManager.ProcessedHeldKeys["Combat"] then
			return true
		end
	end
	return combatController and combatController.CanAttack == false or false
end

function CombatRules.IsM1CancelOpen(combatController, config, now)
	if not combatController or not config or config.CanCancelFromM1 ~= true then return false end
	now = now or os.clock()
	if combatController.M1CancelOpenUntil and now <= combatController.M1CancelOpenUntil then
		return true
	end
	local startedAt = combatController.M1StartedAt
	local window = tonumber(config.CancelWindow or config.M1CancelWindow) or 0.2
	return startedAt ~= nil and now <= startedAt + window
end

function CombatRules.CanCancelM1IntoSkill(config, combatController, now)
	return CombatRules.IsM1CancelOpen(combatController, config, now)
end

function CombatRules.CanActivateSkill(config, registry, stateManager, combatController)
	if CombatRules.IsActionLocked(registry) then
		return false, "ActionLocked"
	end
	local combatBusy = CombatRules.IsCombatBusy(stateManager, combatController)
	if combatBusy and not config.Extender and not CombatRules.CanCancelM1IntoSkill(config, combatController) then
		return false, "CombatBusy"
	end
	return true
end

function CombatRules.CanUseSkill(config, registry, stateManager, combatController)
	return CombatRules.CanActivateSkill(config, registry, stateManager, combatController)
end

function CombatRules.CanUseM1(registry, activeSkillConfig)
	if CombatRules.IsActionLocked(registry) then
		return false, "ActionLocked"
	end
	if activeSkillConfig and activeSkillConfig.AllowM1DuringActive ~= true then
		return false, "SkillActive"
	end
	return true
end

function CombatRules.CanRecastActiveSkill(config)
	return config and config.AllowRecastDuringActive == true
end

function CombatRules.GetOutcomeEndlag(config, outcome, fallback)
	if not config then return fallback or 0 end
	if outcome == "Hit" then
		return tonumber(config.EndlagOnHit or config.EndLag) or fallback or 0
	elseif outcome == "Block" then
		return tonumber(config.EndlagOnBlock or config.EndLag) or fallback or 0
	elseif outcome == "Miss" then
		return tonumber(config.EndlagOnMiss or config.EndLag) or fallback or 0
	end
	return tonumber(config.EndLag) or fallback or 0
end

function CombatRules.GetBlockMode(config)
	if not config then return "Blockable" end
	if config.BlockMode then return config.BlockMode end
	if config.Blockable == false then return "Unblockable" end
	if config.BlockBypass == true then return "Bypass" end
	return "Blockable"
end

function CombatRules.IsBehindBlock(attackerPosition, targetRoot, targetLook)
	if typeof(attackerPosition) ~= "Vector3" or not targetRoot then return false end
	local look = targetLook or targetRoot.CFrame.LookVector
	local toAttacker = attackerPosition - targetRoot.Position
	if toAttacker.Magnitude <= 0.001 then return false end
	return toAttacker.Unit:Dot(look) < -0.3
end

function CombatRules.GetM1HitboxCFrame(rootPart, config)
	if not rootPart or not config then return nil end
	local size = config.HitboxSize or Vector3.new(5, 5, 5)
	local offset = tonumber(config.HitboxOffset) or (size.Z * 0.5)
	local overlap = tonumber(config.HitboxBackOverlap) or 1
	local centerDistance = math.max(0, offset - overlap)
	return rootPart.CFrame * CFrame.new(0, 0, -centerDistance)
end

function CombatRules.IsPointInM1Hitbox(rootPart, targetPosition, config, tolerance)
	local hitboxCF = CombatRules.GetM1HitboxCFrame(rootPart, config)
	if not hitboxCF or typeof(targetPosition) ~= "Vector3" then return false end
	local size = config.HitboxSize or Vector3.new(5, 5, 5)
	tolerance = tonumber(tolerance) or 2
	local localPoint = hitboxCF:PointToObjectSpace(targetPosition)
	if math.abs(localPoint.X) > size.X * 0.5 + tolerance then return false end
	if math.abs(localPoint.Y) > size.Y * 0.5 + tolerance then return false end
	if math.abs(localPoint.Z) > size.Z * 0.5 + tolerance then return false end

	local toTarget = targetPosition - rootPart.Position
	local flat = Vector3.new(toTarget.X, 0, toTarget.Z)
	if flat.Magnitude <= (config.CloseHitBypassDistance or 2.5) then return true end
	local forward = CombatRules.FlattenLookVector(rootPart.CFrame.LookVector)
	return not forward or flat.Unit:Dot(forward) >= (config.HitboxMinDot or 0.1)
end

function CombatRules.GetHitStopDuration(config, outcome, isLastHit)
	if not config then return 0.045 end
	local durations = config.HitStopDurations
	if type(durations) == "table" then
		if isLastHit and durations.Final then return durations.Final end
		if outcome and durations[outcome] then return durations[outcome] end
	end
	if isLastHit then return tonumber(config.FinalHitStopDuration) or 0.075 end
	return tonumber(config.HitStopDuration) or 0.045
end

function CombatRules.AddTimedStatus(registry, name, duration, source)
	if not registry or not name then return nil end
	duration = tonumber(duration) or 0
	if duration <= 0 then return nil end
	if registry.AddTimedStatus then
		return registry:AddTimedStatus(name, duration, source)
	end
	if registry.AddStatus then
		registry:AddStatus(name)
		task.delay(duration, function()
			if registry and registry.RemoveStatus then
				registry:RemoveStatus(name)
			end
		end)
		return name .. ":fallback"
	end
	if registry.AddStatusLocal then
		registry:AddStatusLocal(name)
		task.delay(duration, function()
			if registry and registry.RemoveStatusLocal then
				registry:RemoveStatusLocal(name)
			end
		end)
		return name .. ":fallback"
	end
	return nil
end

function CombatRules.FlattenLookVector(vector)
	if typeof(vector) ~= "Vector3" then return nil end
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude <= 0.001 then return nil end
	return flat.Unit
end

function CombatRules.SnapRootToLook(rootPart, lookVector)
	local flat = CombatRules.FlattenLookVector(lookVector)
	if not rootPart or not flat then return false end
	rootPart.CFrame = CFrame.lookAt(rootPart.Position, rootPart.Position + flat)
	return true
end

function CombatRules.GetCameraLookFallback(rootPart)
	local camera = workspace.CurrentCamera
	if camera then
		local flat = CombatRules.FlattenLookVector(camera.CFrame.LookVector)
		if flat then return flat end
	end
	return rootPart and CombatRules.FlattenLookVector(rootPart.CFrame.LookVector) or Vector3.new(0, 0, -1)
end

return CombatRules
