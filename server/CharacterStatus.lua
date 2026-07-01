local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Packages = Shared:WaitForChild("Packages")
local FrameworkFolder = Shared:WaitForChild("Framework")
local PoolManager = require(FrameworkFolder:WaitForChild("PoolManager"))
local StatusRegistery = require(Packages.Registeries.Registry.Combat.StatusRegistery)
local StatsRegistery = require(Packages.Registeries.Registry.Combat.StatsRegistery)
local StatsPackets = require(Shared.Packets.StatsPackets)

local CharacterStatus = {}
CharacterStatus.__index = CharacterStatus

function CharacterStatus:StartClass(Player)
	local self = PoolManager:GetPool(Player.Name .. "_Character"):CreateClass(CharacterStatus, "CharacterStatus")

	self.Player = Player
	self.StatusRegistry = StatusRegistery:NewMaster(Player)
	self.StatsRegistry = StatsRegistery:NewMaster(Player)
	self.Destroyed = false

	self:LoadStats()

	self._trove:Add("Listeners", StatsPackets.ClientReady.listen(function(_, player)
		if self.Destroyed or player ~= self.Player then return end
		self:LoadBuffs()
		self:LoadTraits()
		self.StatsRegistry:RecomputeAll()
	end))

	return self
end

function CharacterStatus:LoadStats()
	local DataService = PoolManager:GetPool(self.Player.Name .. "_Player"):GetClass("DataService")
	if DataService and DataService:IsLoaded() then
		local data = DataService:GetData()
		if data and data.Stats then
			for stat, value in data.Stats do
				self.StatsRegistry:SetBaseStat(stat, value)
			end
		end
	end
end

function CharacterStatus:LoadBuffs()
	local DataService = PoolManager:GetPool(self.Player.Name .. "_Player"):GetClass("DataService")
	if DataService and DataService:IsLoaded() then
		local data = DataService:GetData()
		if data and data.Buffs then
			self.StatsRegistry:LoadBuffs(data.Buffs)
		end
	end
end

function CharacterStatus:SaveBuffs()
	local DataService = PoolManager:GetPool(self.Player.Name .. "_Player"):GetClass("DataService")
	if DataService and DataService:IsLoaded() then
		local data = DataService:GetData()
		if data then
			data.Buffs = self.StatsRegistry:GetPermanentBuffs()
		end
	end
end

function CharacterStatus:LoadTraits()
	local traitService = PoolManager:GetPool(self.Player.Name .. "_Character"):GetClass("TraitService")
	if traitService then
		traitService:LoadTraits()
	end
end

function CharacterStatus:Init()
end

function CharacterStatus:Destroy()
	self.Destroyed = true
	self:SaveBuffs()
	self._trove:Destroy()
end

return CharacterStatus