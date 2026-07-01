local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StandlessConfig = require(Shared.Config:WaitForChild("StandlessConfig"))
local FrameworkFolder = Shared:WaitForChild("Framework")
local PoolManager = require(FrameworkFolder:WaitForChild("PoolManager"))
local CombatRules = require(FrameworkFolder:WaitForChild("CombatRules"))
local CombatPackets = require(Shared.Packets.CombatPackets)
local EffectModule = require(Shared.Modules:WaitForChild("EffectModule"))
local ProjectileHandler = require(Shared.Modules:WaitForChild("ProjectileHandler"))
local AnimationEndSlowdown = require(Shared.Modules:WaitForChild("AnimationEndSlowdown"))
local StandData = require(Shared.Modules:WaitForChild("StandData"))
local EffectsRoot = ReplicatedStorage.Assets.Effects

local Debris = game:GetService("Debris")
local LocalPlayer = Players.LocalPlayer
local VisualsContainer = workspace:WaitForChild("World"):WaitForChild("Visuals")

local ProjectileController = require(script.Parent.ProjectileController)

ProjectileController.RegisterVFX("EmperorM1Bullet", {
	OnCreate = function(proj)
		local extra = proj.ExtraData or {}
		local pathNames = extra.BulletPath or {"Emperor","Shared","Projectiles"}
		local prefix = extra.BulletPrefix or "Bullet"
		local count = extra.BulletCount or 1
		local combo = extra.Combo or 1
		local index = ((combo - 1) % count) + 1
		local folder = EffectsRoot
		for _, name in pathNames do
			if not folder then break end
			folder = folder:FindFirstChild(name)
		end
		if not folder then return nil end
		local template = folder:FindFirstChild(prefix .. index) or folder:FindFirstChild(prefix .. "1")
		if not template then return nil end
		local clone = template:Clone()
		local origin = proj.Origin
		local endPos = proj.EndPosition
		local orient = CFrame.Angles(0, math.rad(-90), 0)
		local lookCF
		if (endPos - origin).Magnitude > 0.01 then
			lookCF = CFrame.lookAt(origin, endPos) * orient
		else
			lookCF = CFrame.new(origin) * orient
		end
		if clone:IsA("BasePart") then
			clone.Anchored = true
			clone.CanCollide = false
			clone.CanQuery = false
			clone.CanTouch = false
			clone.CFrame = lookCF
		elseif clone:IsA("Model") then
			clone:PivotTo(lookCF)
		end
		for _, d in clone:GetDescendants() do
			if d:IsA("ParticleEmitter") then
				d.Enabled = true
				local rate = d.Rate
				local life = d.Lifetime.Max
				d:Emit(math.max(1, math.ceil(rate * life)))
			elseif d:IsA("Trail") or d:IsA("Beam") then
				d.Enabled = true
			end
		end
		clone.Parent = VisualsContainer
		return clone
	end,
	OnUpdate = function(proj, cf, t)
		local effect = proj.Effect
		if not effect then return end
		local oriented = cf * CFrame.Angles(0, math.rad(-90), 0)
		if effect:IsA("BasePart") then
			effect.CFrame = oriented
		elseif effect:IsA("Model") then
			effect:PivotTo(oriented)
		end
	end,
	OnDestroy = function(proj, hitPos, canceled, targetHit)
		local effect = proj.Effect
		if not effect then return end
		local extra = proj.ExtraData or {}
		local position = hitPos or proj.EndPosition
		local direction = proj.EndPosition - proj.Origin
		local orient = CFrame.Angles(0, math.rad(-90), 0)
		local cf
		if direction.Magnitude > 0.01 then
			cf = CFrame.lookAt(position, position + direction.Unit) * orient
		else
			cf = CFrame.new(position) * orient
		end
		if effect:IsA("BasePart") then
			effect.CFrame = cf
		elseif effect:IsA("Model") then
			effect:PivotTo(cf)
		end
		if not canceled and targetHit then
			EffectModule.EmitBurst({"Combat", "M1Hit", "Bleed"}, cf, extra.ImpactDuration or 2)
		end
		local linger = extra.VisualLinger or 0.45
		if linger <= 0 then
			effect:Destroy()
			return
		end
		task.delay(0.03, function()
			if not effect or not effect.Parent then return end
			for _, d in effect:GetDescendants() do
				if d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") then
					d.Enabled = false
				end
			end
		end)
		Debris:AddItem(effect, linger)
	end,
})

local function resolvePath(root, path)
	local current = root
	for _, name in path do
		if not current then return nil end
		current = current:FindFirstChild(name)
	end
	return current
end

local function getAnimationInstance(category, style, name)
	if not category or not style or not name then return nil end
	local folder = ReplicatedStorage.Assets.Animations:FindFirstChild(category)
	if not folder then return nil end
	for part in string.gmatch(style, "[^/]+") do
		folder = folder:FindFirstChild(part)
		if not folder then return nil end
	end
	return folder:FindFirstChild(name)
end

local function getTargetEffectPart(target, preferredName)
	if not target then return nil end
	if target:IsA("BasePart") then return target end
	if preferredName then
		local found = target:FindFirstChild(preferredName, true)
		if found and found:IsA("BasePart") then
			return found
		end
	end
	local root = target:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	for _, inst in target:GetDescendants() do
		if inst:IsA("BasePart") then
			return inst
		end
	end
	return nil
end

local CombatController = {}
CombatController.__index = CombatController

function CombatController.StartClass()
	local self = PoolManager:GetPool("Character"):CreateClass(CombatController, "CombatController")
	CombatController._instance = self
	return self
end

function CombatController:Init()
	self.Player = LocalPlayer
	self.Character = self.Player.Character or self.Player.CharacterAdded:Wait()
	self.Humanoid = self.Character:WaitForChild("Humanoid")

	self.Combo = 0
	self.LastM1 = 0
	self.CanAttack = true
	self.BlockAnim = nil
	self.RunLockUntil = 0
	self.M1StartedAt = 0
	self.M1CancelOpenUntil = 0
	self.M1LookLockUntil = 0
	self.M1LookLockToken = 0
	self.M1AutoRotateBefore = nil
	self.M1LockKey = nil
	self.M1Sequence = 0
	self.RemoteStandM1Anims = {}

	self._trove:Add("M1Animation", CombatPackets.M1Animation.listen(function(data)
		if type(data) ~= "table" or data.Character == self.Character then return end
		self:PlayReplicatedStandM1Anim(data.Character, data.Combo)
	end))

	self._trove:Add("M1Effect", CombatPackets.M1Effect.listen(function(data)
		if data.Character == self.Character then return end
		self:PlayM1VFX(data.Character, data.Combo)
	end))

	self._trove:Add("M1HitEffect", CombatPackets.M1HitEffect.listen(function(data)
		self:PlayM1HitEffect(data.Target, data)
	end))
end

function CombatController:GetConfig()
	local standCtrl = require(script.Parent.StandController)._instance
	if standCtrl and standCtrl:HasStand() then
		local config = standCtrl:GetCombatConfig()
		if config then
			return config
		end
	end
	
	return StandlessConfig.CombatConfig
end

function CombatController:EnsureDependencies()
	if self.InputController then return end
	self.InputController = require(script.Parent.InputController)._instance
	self.StatusHandler = require(script.Parent.StatusHandler)._instance
	self.AnimController = require(script.Parent.AnimationController)._instance
	self.CharController = require(script.Parent.CharacterController)._instance
end

function CombatController:IsAlive()
	return self.Humanoid and self.Humanoid.Health > 0
end

function CombatController:IsM1LookLocked()
	return os.clock() < (self.M1LookLockUntil or 0)
end

function CombatController:RestoreM1LookLock(token)
	if token and self.M1LookLockToken ~= token then return end
	self.M1LookLockToken = (self.M1LookLockToken or 0) + 1
	self.M1LookLockUntil = 0
	if self.Humanoid and self.M1AutoRotateBefore ~= nil then
		self.Humanoid.AutoRotate = self.M1AutoRotateBefore
	end
	self.M1AutoRotateBefore = nil
end

function CombatController:CanBufferedM1Fire()
	if not self:IsAlive() or not self.CanAttack then return false end
	local skillCtrl = require(script.Parent.SkillController)._instance
	local activeSkillConfig = nil
	if skillCtrl and skillCtrl.ActiveSkill then
		activeSkillConfig = skillCtrl:GetSkillConfig(skillCtrl.ActiveSkill)
	end
	return CombatRules.CanUseM1(self.CharController and self.CharController.StatusRegistry, activeSkillConfig) == true
end

function CombatController:CancelM1ForSkill()
	self.M1Sequence = (self.M1Sequence or 0) + 1
	self.CanAttack = true
	self.RunLockUntil = 0
	self.M1CancelOpenUntil = 0
	if self.M1LockKey then
		self.StatusHandler.WalkSpeedRegistry:RemoveValue(self.M1LockKey)
		self.StatusHandler.JumpPowerRegistry:RemoveValue(self.M1LockKey)
		self.M1LockKey = nil
	end
	self:RestoreM1LookLock()
	if self.CurrentAnim and self.CurrentAnim.IsPlaying then
		self.CurrentAnim:Stop(0.03)
	end
	if self.CurrentStandM1Anim and self.CurrentStandM1Anim.IsPlaying then
		AnimationEndSlowdown.Cancel(self.CurrentStandM1Anim)
		self.CurrentStandM1Anim:Stop(0.03)
	end
	self.CurrentStandM1Anim = nil
	local SM = self.CharController and self.CharController.StateManager
	if SM then
		SM.HeldKeys["Combat"] = false
		SM.ProcessedHeldKeys["Combat"] = false
	end
end

function CombatController:GetConfigForCharacter(character)
	if not character then return nil end
	if character == self.Character then
		return self:GetConfig()
	end

	local standName = character:GetAttribute("StandName")
	local standData = StandData.Get(standName)
	return standData and standData.CombatConfig or nil
end

function CombatController:GetStandAnimationTargetForCharacter(character)
	if not character then return nil end

	local standName = character:GetAttribute("StandName")
	local standData = StandData.Get(standName)
	if not standData then return nil end

	if standData.AnimationTarget then
		return standData.AnimationTarget
	end

	local spawnConfig = standData.SpawnConfig
	if spawnConfig and spawnConfig.AnimationTarget then
		return spawnConfig.AnimationTarget
	end
	if spawnConfig and spawnConfig.Mode == "Handheld" then
		return "Character"
	end

	return "Stand"
end

function CombatController:PlayReplicatedStandM1Anim(character, combo, attempt)
	local config = self:GetConfigForCharacter(character)
	if not config or self:GetStandAnimationTargetForCharacter(character) ~= "Stand" then return end
	combo = tonumber(combo)
	if not combo or combo < 1 or combo > (config.MaxCombo or 1) then return end

	local standModel = character:FindFirstChild("Stand")
	local animController = standModel and standModel:FindFirstChildWhichIsA("AnimationController")
	local animator = animController and animController:FindFirstChildWhichIsA("Animator")
	if not animator then
		attempt = attempt or 1
		if attempt < 4 then
			task.delay(0.05, function()
				self:PlayReplicatedStandM1Anim(character, combo, attempt + 1)
			end)
		end
		return
	end

	local animation = getAnimationInstance(config.AnimCategory, config.AnimStyle, (config.AnimPrefix or "") .. combo)
	if not animation then return end

	self.RemoteStandM1Anims = self.RemoteStandM1Anims or {}
	local previous = self.RemoteStandM1Anims[character]
	if previous and previous.IsPlaying then
		AnimationEndSlowdown.Cancel(previous)
		previous:Stop(0.03)
	end

	local track = animator:LoadAnimation(animation)
	self.RemoteStandM1Anims[character] = track
	track.Priority = Enum.AnimationPriority.Action3
	track.Looped = false
	AnimationEndSlowdown.Cancel(track)
	pcall(function()
		track.TimePosition = 0
	end)
	track:Play(0.06)
	if config.EndSlowdown ~= false then
		AnimationEndSlowdown.Apply(track, type(config.EndSlowdown) == "table" and config.EndSlowdown or nil)
	end
	track.Stopped:Once(function()
		if self.RemoteStandM1Anims and self.RemoteStandM1Anims[character] == track then
			self.RemoteStandM1Anims[character] = nil
		end
	end)
end

function CombatController:EmitClone(clone, emitCount, burstScale)
	for _, inst in clone:GetDescendants() do
		if inst:IsA("ParticleEmitter") then
			local override = inst:GetAttribute("EmitCount") or emitCount
			local count
			if override then
				count = override
			else
				local rate = inst.Rate
				local life = inst.Lifetime.Max
				count = math.max(1, math.ceil(rate * life * (burstScale or 1)))
			end
			inst.Enabled = false
			inst:Emit(count)
		end
	end
end

function CombatController:VectorFromData(value, fallback)
	if typeof(value) == "Vector3" then return value end
	if type(value) ~= "table" then return fallback or Vector3.zero end
	return Vector3.new(tonumber(value[1] or value.X) or 0, tonumber(value[2] or value.Y) or 0, tonumber(value[3] or value.Z) or 0)
end

function CombatController:GetEffectCFrame(targetPart, data)
	local worldPosition = data and data.WorldPosition
	if worldPosition then
		local position = self:VectorFromData(worldPosition)
		local lookVector = self:VectorFromData(data.LookVector, Vector3.zero)
		if lookVector.Magnitude > 0.001 then
			return CFrame.lookAt(position, position + lookVector.Unit)
		end
		return CFrame.new(position)
	end
	return targetPart.CFrame * CFrame.new(self:VectorFromData(data and data.Offset))
end

function CombatController:PositionEffectClone(clone, cf)
	if clone:IsA("BasePart") then
		clone.Anchored = true
		clone.CanCollide = false
		clone.CanQuery = false
		clone.CanTouch = false
		clone.CFrame = cf
	elseif clone:IsA("Model") then
		for _, inst in clone:GetDescendants() do
			if inst:IsA("BasePart") then
				inst.Anchored = true
				inst.CanCollide = false
				inst.CanQuery = false
				inst.CanTouch = false
			end
		end
		clone:PivotTo(cf)
	end
end

function CombatController:PlayM1HitEffect(target, data)
	if not target then return end
	data = data or {}
	local effectPath = data.EffectPath
	if type(effectPath) ~= "table" then return end
	local template = resolvePath(EffectsRoot, effectPath)
	if not template then return end
	local targetPart = getTargetEffectPart(target, data.TargetPart or "HumanoidRootPart")
	if not targetPart then return end

	local clone = template:Clone()
	local duration = data.Duration or 2
	local cf = self:GetEffectCFrame(targetPart, data)
	if clone:IsA("Attachment") then
		clone.Parent = targetPart
	else
		clone.Parent = VisualsContainer
		self:PositionEffectClone(clone, cf)
	end

	for _, inst in clone:GetDescendants() do
		if inst:IsA("Trail") or inst:IsA("Beam") then
			inst.Enabled = true
		end
	end
	self:EmitClone(clone, data.EmitCount, data.BurstScale)
	task.delay(0.18, function()
		if not clone or not clone.Parent then return end
		for _, inst in clone:GetDescendants() do
			if inst:IsA("Trail") or inst:IsA("Beam") then
				inst.Enabled = false
			end
		end
	end)
	Debris:AddItem(clone, duration)
end

function CombatController:PlayM1VFX(character, combo)
	if not character then return end
	
	local config = self:GetConfigForCharacter(character)
	local vfx = config and config.M1VFX
	if not vfx then return end

	local template = resolvePath(EffectsRoot, vfx.EffectPath)
	local muzzle = resolvePath(character, vfx.MuzzlePath)
	if not template or not muzzle then return end

	local cf
	if muzzle:IsA("Attachment") then
		cf = muzzle.WorldCFrame
	elseif muzzle:IsA("BasePart") then
		cf = muzzle.CFrame
	end
	if not cf then return end

	local clone = template:Clone()
	clone.Parent = VisualsContainer
	if clone:IsA("BasePart") then
		clone.Anchored = true
		clone.CanCollide = false
		clone.CanQuery = false
		clone.CanTouch = false
		clone.CFrame = cf
	elseif clone:IsA("Model") then
		clone:PivotTo(cf)
	end
	self:EmitClone(clone, vfx.EmitCount)
	Debris:AddItem(clone, vfx.Duration or 2)
end

function CombatController:TriggerM1VFX(combo)
	local config = self:GetConfigForCharacter(self.Character)
	local projectileConfig = config and config.M1Projectile
	local rootPart = self.Character and self.Character:FindFirstChild("HumanoidRootPart")
	local direction = nil
	if projectileConfig and rootPart then
		direction = CombatRules.GetCameraLookFallback(rootPart)
		if direction.Magnitude <= 0.001 then
			direction = rootPart.CFrame.LookVector
		end
		direction = direction.Unit
		CombatRules.SnapRootToLook(rootPart, direction)
	end

	self:PlayM1VFX(self.Character, combo)
	local request = {Combo = combo}
	if projectileConfig then
		local origin = ProjectileHandler.GetMuzzle(self.Character, projectileConfig.MuzzlePath, rootPart)
		request.Origin = {origin.X, origin.Y, origin.Z}
		if direction then
			request.Direction = {direction.X, direction.Y, direction.Z}
		end
	end
	CombatPackets.M1EffectRequest.send(request)
end

function CombatController:GetM1AnimationDuration(track, config)
	local duration = tonumber(config and (config.M1StandHoldDuration or config.M1AnimationDuration))
	if track and track.Length and track.Length > 0 then
		duration = track.Length
	end
	duration = duration or ((config and config.AttackCooldown) or 0.45)
	return math.clamp(duration, 0.1, 3)
end

function CombatController:ScheduleM1VFX(track, combo, config)
	local vfx = config and config.M1VFX
	if not vfx then return end
	local marker = vfx.Marker
	if type(vfx.Markers) == "table" then
		marker = vfx.Markers[combo] or marker
	end
	local fallbackTime = vfx.FallbackTime or 0.18
	if type(vfx.FallbackTimes) == "table" then
		fallbackTime = vfx.FallbackTimes[combo] or fallbackTime
	end
	local fired = false
	local function fire()
		if fired then return end
		fired = true
		self:TriggerM1VFX(combo)
	end
	if track and marker then
		self.AnimController:ConnectAnimationEvent(track, marker, fire)
	end
	task.delay(fallbackTime, fire)
end

function CombatController:RegisterStates()
	self:EnsureDependencies()
	local SM = self.CharController.StateManager

	SM:RegisterState("Combat", {
		Action = function()
			return self:HandleM1() == true
		end,
		ActionEnd = function()
			self:RestoreM1LookLock()
		end,
		LoopedAction = function(_, dt)
			if not self.CanAttack then
				return true
			end
			if SM.HeldKeys["Combat"] or self.InputController:PeekBufferedAction("Combat") then
				return self:HandleM1() == true
			end
			return false
		end,
	}, 8)

	SM:RegisterState("Block", {
		Action = function()
			if not self:IsAlive() then return false end
			if not CombatRules.CanBlock(self.CharController and self.CharController.StatusRegistry) then return false end
			local config = self:GetConfig()
			local blockAnim = self.AnimController:GetAnimation(config.AnimCategory, config.AnimStyle, "Block")
			if blockAnim then
				blockAnim.Looped = true
			end
			self.AnimController:PlayAnimation(config.AnimCategory, config.AnimStyle, "Block", nil, 0.15)
			self.Character:SetAttribute("Blocking", true)
			CombatPackets.BlockToggle.send(true)
			self.StatusHandler.WalkSpeedRegistry:AddValue("Block", 8, 3)
			self.StatusHandler.JumpPowerRegistry:AddValue("Block", 0, 3)
			return true
		end,
		ActionEnd = function()
			local config = self:GetConfig()
			self.AnimController:StopAnimation(config.AnimCategory, config.AnimStyle, "Block", 0.2)
			self.Character:SetAttribute("Blocking", false)
			CombatPackets.BlockToggle.send(false)
			self.StatusHandler.WalkSpeedRegistry:RemoveValue("Block")
			self.StatusHandler.JumpPowerRegistry:RemoveValue("Block")
		end,
		LoopedAction = function(_, dt) end,
	}, 8)
end

function CombatController:RegisterInputs()
	self:EnsureDependencies()
	local SM = self.CharController.StateManager

	self.InputController:WrapKeybind("Combat", {
		Begin = function()
			local hotbar = PoolManager:GetClass("HotbarController")
			if hotbar and hotbar:IsInputBlocked() then return end
			if not self:IsAlive() then return end
			SM.HeldKeys["Combat"] = true
			SM.ProcessedHeldKeys["Combat"] = true
		end,
		End = function()
			SM.HeldKeys["Combat"] = false
			SM.ProcessedHeldKeys["Combat"] = false
		end,
	}, {Enum.UserInputType.MouseButton1})

	self._trove:Connect("CombatInputBuffer", RunService.Heartbeat, function()
		if not self.InputController or not self.InputController:PeekBufferedAction("Combat") then return end
		if SM.ProcessedHeldKeys["Combat"] then return end
		if not self:CanBufferedM1Fire() then return end
		SM.ProcessedHeldKeys["Combat"] = true
		task.delay(0.08, function()
			if not SM.HeldKeys["Combat"] then
				SM.ProcessedHeldKeys["Combat"] = false
			end
		end)
	end)

	self.InputController:WrapKeybind("Block", {
		Begin = function()
			local hotbar = PoolManager:GetClass("HotbarController")
			if hotbar and hotbar:IsInputBlocked() then return end
			if not self:IsAlive() then return end
			SM.HeldKeys["Block"] = true
			SM.ProcessedHeldKeys["Block"] = true
		end,
		End = function()
			SM.HeldKeys["Block"] = false
			SM.ProcessedHeldKeys["Block"] = false
		end,
	}, {Enum.KeyCode.F})
end

function CombatController:HandleM1()
	if not self:IsAlive() then return false end
	local skillCtrl = require(script.Parent.SkillController)._instance
	local activeSkillConfig = nil
	if skillCtrl and skillCtrl.ActiveSkill then
		activeSkillConfig = skillCtrl:GetSkillConfig(skillCtrl.ActiveSkill)
	end
	if not CombatRules.CanUseM1(self.CharController and self.CharController.StatusRegistry, activeSkillConfig) then return false end
	if not self.CanAttack then return false end
	if self.InputController then
		self.InputController:ConsumeBufferedAction("Combat")
	end

	local standCtrl = require(script.Parent.StandController)._instance
	if standCtrl and standCtrl:HasStand() then
		standCtrl:AutoSummonForAction()
	end

	local config = self:GetConfig()
	local now = tick()

	if now - self.LastM1 > config.ComboResetTime then
		self.Combo = 0
	end

	self.Combo = self.Combo + 1
	if self.Combo > config.MaxCombo then
		self.Combo = 0
		self.CanAttack = false
		task.delay(config.ComboResetTime, function()
			self.CanAttack = true
		end)
		return false
	end

	self.LastM1 = now
	self.CanAttack = false

	local attackSpeed = self.CharController.StatsRegistry:GetStat("AttackSpeed")
	local cooldown = config.AttackCooldown / attackSpeed

	local hitstopKey = "M1Hitstop_" .. tostring(now)
	self.M1LockKey = hitstopKey
	self.StatusHandler.WalkSpeedRegistry:AddValue(hitstopKey, config.M1WalkSpeed or 12, 5)
	self.StatusHandler.JumpPowerRegistry:AddValue(hitstopKey, 0, 5)

	local isLastHit = self.Combo == config.MaxCombo
	local recoveryDuration = if isLastHit then cooldown * (config.FinalRecoveryMultiplier or 1.4) else cooldown * (config.RecoveryMultiplier or 0.8)
	self.RunLockUntil = os.clock() + recoveryDuration + 0.35
	self.M1StartedAt = os.clock()
	self.M1CancelOpenUntil = self.M1StartedAt + (config.M1CancelWindow or 0.2)
	local lookLockDuration = tonumber(config.M1LookLockDuration) or math.min(recoveryDuration, (config.M1HitFallbackTime or 0.18) + 0.12)
	self.M1LookLockUntil = os.clock() + lookLockDuration
	self.M1LookLockToken = (self.M1LookLockToken or 0) + 1
	local lookLockToken = self.M1LookLockToken

	local rootPart = self.Character and self.Character:FindFirstChild("HumanoidRootPart")
	if self.Humanoid then
		if self.M1AutoRotateBefore == nil then
			self.M1AutoRotateBefore = self.Humanoid.AutoRotate
		end
		self.Humanoid.AutoRotate = false
	end
	if rootPart then
		CombatRules.SnapRootToLook(rootPart, CombatRules.GetCameraLookFallback(rootPart))
	end

	task.delay(lookLockDuration, function()
		self:RestoreM1LookLock(lookLockToken)
	end)

	task.delay(recoveryDuration, function()
		self.StatusHandler.WalkSpeedRegistry:RemoveValue(hitstopKey)
		self.StatusHandler.JumpPowerRegistry:RemoveValue(hitstopKey)
		if self.M1LockKey == hitstopKey then
			self.M1LockKey = nil
		end
		if self.M1CancelOpenUntil and os.clock() >= self.M1CancelOpenUntil then
			self.M1CancelOpenUntil = 0
		end
	end)

	local combo = self.Combo
	self.M1Sequence = (self.M1Sequence or 0) + 1
	local m1Sequence = self.M1Sequence
	local track = nil
	local endedConnected = false
	local function connectM1Ended(preparedTrack)
		if endedConnected or not preparedTrack then return end
		endedConnected = true
		preparedTrack.Stopped:Once(function()
			if self.M1Sequence ~= m1Sequence then return end
			CombatPackets.M1AnimationEnded.send({
				Sequence = m1Sequence,
			})
		end)
	end
	self:PlayM1Anim(function(preparedTrack)
		track = preparedTrack
		connectM1Ended(preparedTrack)
		self:ScheduleM1VFX(preparedTrack, combo, config)
	end)
	track = track or self.CurrentAnim or self.CurrentStandM1Anim
	connectM1Ended(track)
	CombatPackets.M1Started.send({
		Combo = combo,
		Sequence = m1Sequence,
		Duration = self:GetM1AnimationDuration(track, config),
	})
	local hitSent = false
	local function sendM1Hit()
		if hitSent then return end
		hitSent = true
		if config.M1Projectile then
			return
		end
		local targets = self:GetHitTargets()
		CombatPackets.M1Hit.send({
			Targets = targets,
			Combo = combo,
			Timestamp = workspace:GetServerTimeNow(),
		})
		if #targets > 0 then
			local hudController = PoolManager:GetClass("HUDController")
			if hudController then
				hudController:AddAwakening(#targets * 5)
			end
		end
	end
	local hitMarker = config.M1HitMarker or config.HitMarker or (config.M1VFX and config.M1VFX.Marker) or "Hit"
	if track and hitMarker then
		self.AnimController:ConnectAnimationEvent(track, hitMarker, sendM1Hit)
	end
	task.delay(config.M1HitFallbackTime or 0.18, sendM1Hit)

	task.delay(cooldown, function()
		self.CanAttack = true
	end)
	return true
end

function CombatController:GetHitTargets()
	local rootPart = self.Character:FindFirstChild("HumanoidRootPart")
	if not rootPart then return {} end

	local config = self:GetConfig()
	local hitboxCframe = CombatRules.GetM1HitboxCFrame(rootPart, config)
	if not hitboxCframe then return {} end

	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	overlapParams.FilterDescendantsInstances = {self.Character}

	local parts = workspace:GetPartBoundsInBox(hitboxCframe, config.HitboxSize, overlapParams)
	if config.DebugHitbox or workspace:GetAttribute("DebugCombatHitboxes") == true then
		local box = Instance.new("Part")
		box.Name = "DebugM1Hitbox"
		box.Anchored = true
		box.CanCollide = false
		box.CanTouch = false
		box.CanQuery = false
		box.Transparency = 0.75
		box.Color = Color3.fromRGB(255, 60, 60)
		box.Size = config.HitboxSize
		box.CFrame = hitboxCframe
		box.Parent = VisualsContainer
		Debris:AddItem(box, 0.12)
	end
	local targets = {}
	local hitchars = {}

	for _, part in parts do
		local model = part:FindFirstAncestorOfClass("Model")
		if model and model ~= self.Character and model:FindFirstChild("Humanoid") and not hitchars[model] then
			local targetRoot = model:FindFirstChild("HumanoidRootPart")
			if targetRoot and CombatRules.IsPointInM1Hitbox(rootPart, targetRoot.Position, config, 0.25) then
				hitchars[model] = true
				table.insert(targets, model)
			end
		end
	end

	return targets
end

function CombatController:PlayM1Anim(beforePlay)
	local config = self:GetConfig()
	local animInfo = {
		Category = config.AnimCategory,
		Style = config.AnimStyle,
		Name = config.AnimPrefix .. self.Combo,
	}
	local standCtrl = require(script.Parent.StandController)._instance
	local useStandAnimator = standCtrl and standCtrl:HasStand() and standCtrl:GetAnimationTarget() == "Stand"

	if useStandAnimator then
		if self.CurrentStandM1Anim and self.CurrentStandM1Anim.IsPlaying then
			AnimationEndSlowdown.Cancel(self.CurrentStandM1Anim)
			self.CurrentStandM1Anim:Stop(0.03)
		end
		if self.CurrentAnim and self.CurrentAnim.IsPlaying then
			self.CurrentAnim.Priority = Enum.AnimationPriority.Action3
			self.CurrentAnim:Stop(0.03)
		end
		self.CurrentAnim = nil

		standCtrl:EnsureStandSpawned()
		standCtrl:StartStandAnims()
		local track = standCtrl:LoadStandModelAnim(animInfo)
		self.CurrentStandM1Anim = track
		if track then
			track.Priority = Enum.AnimationPriority.Action3
			track.Looped = false
		end
		if beforePlay then
			beforePlay(track)
		end
		if track then
			AnimationEndSlowdown.Cancel(track)
			if track.IsPlaying then
				track:Stop(0)
			end
			pcall(function()
				track.TimePosition = 0
			end)
			track:Play(0.06)
			if config.EndSlowdown ~= false then
				AnimationEndSlowdown.Apply(track, type(config.EndSlowdown) == "table" and config.EndSlowdown or nil)
			end
		end
		return
	end

	if self.CurrentStandM1Anim and self.CurrentStandM1Anim.IsPlaying then
		AnimationEndSlowdown.Cancel(self.CurrentStandM1Anim)
		self.CurrentStandM1Anim:Stop(0.03)
	end
	self.CurrentStandM1Anim = nil
	if self.CurrentAnim and self.CurrentAnim.IsPlaying then
		self.CurrentAnim.Priority = Enum.AnimationPriority.Action3
		self.CurrentAnim:Stop(0.03)
	end
	self.CurrentAnim = self.AnimController:PrepareAnimation(animInfo.Category, animInfo.Style, animInfo.Name, Enum.AnimationPriority.Action3, {
		EndSlowdown = config.EndSlowdown,
	})
	if beforePlay then
		beforePlay(self.CurrentAnim)
	end
	self.AnimController:PlayPreparedAnimation(self.CurrentAnim, 0.06, {
		EndSlowdown = config.EndSlowdown,
	})
end

function CombatController:Destroy()
	if self.CurrentStandM1Anim then
		AnimationEndSlowdown.Cancel(self.CurrentStandM1Anim)
		if self.CurrentStandM1Anim.IsPlaying then
			self.CurrentStandM1Anim:Stop(0.03)
		end
		self.CurrentStandM1Anim = nil
	end
	if self.RemoteStandM1Anims then
		for _, track in self.RemoteStandM1Anims do
			AnimationEndSlowdown.Cancel(track)
			if track.IsPlaying then
				track:Stop(0.03)
			end
		end
		self.RemoteStandM1Anims = nil
	end
	self._trove:Destroy()
	self.Combo = 0
	self.LastM1 = 0
	self.CanAttack = true
	self.RunLockUntil = 0
	self.M1StartedAt = 0
	self.M1CancelOpenUntil = 0
	self.M1LookLockUntil = 0
	self.M1LookLockToken = 0
	self.M1Sequence = (self.M1Sequence or 0) + 1
end

return CombatController