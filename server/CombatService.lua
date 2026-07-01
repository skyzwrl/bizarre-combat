local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SkillsFolder = Shared:WaitForChild("Skills")
local StandMovesetsFolder = SkillsFolder:WaitForChild("StandMovesets")
local StandlessConfig = require(Shared.Config:WaitForChild("StandlessConfig"))
local FrameworkFolder = Shared:WaitForChild("Framework")
local ModulesFolder = Shared:WaitForChild("Modules")
local StandData = require(ModulesFolder:WaitForChild("StandData"))
local ServerFolder = ServerScriptService.Server

local PoolManager = require(FrameworkFolder:WaitForChild("PoolManager"))
local CombatRules = require(FrameworkFolder:WaitForChild("CombatRules"))
local CombatPackets = require(Shared.Packets.CombatPackets)
local PositionHistory = require(script.Parent.Parent.Parent.PositionHistory)
local NetworkFirewall = require(Shared.Modules.NetworkFirewall)
local EffectService = require(ServerFolder.Framework.EffectService)

local M1_SETUP_RAN = {}

local function runM1MovesetSetup(service, modulePath, moduleScript, moveset)
	if M1_SETUP_RAN[modulePath] then return end
	M1_SETUP_RAN[modulePath] = true

	local setupScript = moduleScript:FindFirstChild("Setup")
	if not setupScript or not setupScript:IsA("ModuleScript") then return end

	local required, setup = pcall(require, setupScript)
	if not required then
		warn("Failed to require M1 moveset setup for " .. modulePath .. ": " .. tostring(setup))
		return
	end

	local setupFn = nil
	if typeof(setup) == "function" then
		setupFn = setup
	elseif type(setup) == "table" then
		setupFn = setup.Server or setup.Setup
	end

	if typeof(setupFn) ~= "function" then return end

	local ok, err = pcall(setupFn, service, moveset, moduleScript)
	if not ok then
		warn("Failed to run M1 moveset setup for " .. modulePath .. ": " .. tostring(err))
	end
end

local CombatService = {}
CombatService.__index = CombatService

function CombatService:StartClass(Player)
	local self = PoolManager:GetPool(Player.Name .. "_Character"):CreateClass(CombatService, "CombatService")

	self.Player = Player
	self.Character = Player.Character or Player.CharacterAdded:Wait()
	self.Humanoid = if self.Character then self.Character:FindFirstChildOfClass('Humanoid') else nil
	self.StandOut = false
	self.StandName = ""
	self.StyleName = "Standless"
	self.Destroyed = false
	self.CachedM1Movesets = {}

	self._trove:Add("Listeners", CombatPackets.M1Started.listen(function(data, player)
		if self.Destroyed or player ~= self.Player then return end
		self:HandleM1(player, data)
	end))

	self._trove:Add("Listeners", CombatPackets.M1EffectRequest.listen(function(data, player)
		if self.Destroyed or player ~= self.Player then return end
		self:HandleM1Effect(player, data)
	end))

	self._trove:Add("Listeners", CombatPackets.M1Hit.listen(function(data, player)
		if self.Destroyed or player ~= self.Player then return end
		self:HandleHit(player, data)
	end))

	self._trove:Add("Listeners", CombatPackets.BlockToggle.listen(function(blocking, player)
		if self.Destroyed or player ~= self.Player then return end
		local char = player.Character
		if not char then return end
		local humanoid = char:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			char:SetAttribute("Blocking", false)
			return
		end
		if blocking then
			local status = PoolManager:GetPool(player.Name .. "_Character"):GetClass("CharacterStatus")
			if status and not CombatRules.CanBlock(status.StatusRegistry) then return end
		end
		char:SetAttribute("Blocking", blocking)
	end))

	return self
end

function CombatService:GetCharacterPool()
	return PoolManager:GetPool(self.Player.Name .. "_Character")
end

function CombatService:GetConfig()
	local characterPool = self:GetCharacterPool()
	local standService = characterPool and characterPool:GetClass("StandService")
	if standService and standService:HasStand() then
		local standData = StandData.Get(standService.StandName)
		if standData then
			return standData.CombatConfig
		end
	end

	return StandlessConfig.CombatConfig
end

function CombatService:ResolveM1Moveset(config)
	local modulePath = config and config.M1Module

	if not modulePath then
		local characterPool = self:GetCharacterPool()
		local standService = characterPool and characterPool:GetClass("StandService")
		if not standService or not standService:HasStand() then return nil end

		local standData = StandData.Get(standService.StandName)
		modulePath = standData and standData.Module
	end

	if not modulePath then return nil end

	self.CachedM1Movesets = self.CachedM1Movesets or {}
	if self.CachedM1Movesets[modulePath] then
		return self.CachedM1Movesets[modulePath]
	end

	local splitPath = string.split(modulePath, "/")
	if splitPath[1] ~= "StandMovesets" then return nil end

	local current = StandMovesetsFolder
	for i = 2, #splitPath do
		current = current:FindFirstChild(splitPath[i])
		if not current then return nil end
	end

	if current:IsA("ModuleScript") then
		local moveset = require(current)
		runM1MovesetSetup(self, modulePath, current, moveset)
		self.CachedM1Movesets[modulePath] = moveset
		return moveset
	end

	return nil
end

function CombatService:GetRewindCFrame(player, timestamp, maxRewind)
	return PositionHistory:GetCFrameAtTime(player, timestamp, maxRewind or 0.2)
end

function CombatService:ClampTimestamp(timestamp, maxRewind)
	return PositionHistory:ClampTimestamp(timestamp, maxRewind or 0.2)
end

function CombatService:PlayM1HitEffect(effectConfig, target)
	return EffectService:PlayHitEffect(effectConfig, target)
end

function CombatService:HandleM1(player, data)
	if not NetworkFirewall:AllowPacket("CombatService", "M1Started", 18, 1) then return end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then return end

	local config = self:GetConfig()
	if not config or not config.M1Skill then return end

	local characterPool = self:GetCharacterPool()
	local attackerStatus = characterPool and characterPool:GetClass("CharacterStatus")
	if attackerStatus and CombatRules.IsActionLocked(attackerStatus.StatusRegistry) then return end

	local requestedCombo = if type(data) == "table" then tonumber(data.Combo) else nil
	if not requestedCombo or requestedCombo < 1 or requestedCombo > (config.MaxCombo or 1) then return end

	local moveset = self:ResolveM1Moveset(config)
	if not moveset then return end

	moveset.SetSkillConfig(config.M1Skill, config)
	moveset.ServerStart(self, config.M1Skill, data)
end

function CombatService:HandleM1Effect(player, data)
	if not NetworkFirewall:AllowPacket("CombatService", "M1Effect", 24, 1) then return end

	local config = self:GetConfig()
	if not config or not config.M1Skill then return end

	local moveset = self:ResolveM1Moveset(config)
	if not moveset then return end

	moveset.SetSkillConfig(config.M1Skill, config)
	moveset.ServerInput(self, config.M1Skill, {
		InputType = "Effect",
		Payload = data,
	})
end

function CombatService:HandleHit(player, data)
	if not NetworkFirewall:AllowPacket("CombatService", "M1Hit", 18, 1) then return end
	if type(data) ~= "table" or type(data.Targets) ~= "table" then return end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not humanoid or humanoid.Health <= 0 or not rootPart then return end

	local config = self:GetConfig()
	if not config or not config.M1Skill or (config.MaxCombo or 0) <= 0 then return end

	local moveset = self:ResolveM1Moveset(config)
	if not moveset then return end

	moveset.SetSkillConfig(config.M1Skill, config)
	moveset.ServerHit(self, config.M1Skill, data)
end

function CombatService:Init()
end

function CombatService:Destroy()
	self.Destroyed = true
	self._trove:Destroy()
end

return CombatService