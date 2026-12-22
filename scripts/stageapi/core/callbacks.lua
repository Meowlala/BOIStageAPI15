local shared = require("scripts.stageapi.shared")
local mod = require("scripts.stageapi.mod")
local Callbacks = require("scripts.stageapi.enums.Callbacks")

StageAPI.LogMinor("Loading Core Callbacks")

local DIMENSION_DEATH_CERTIFICATE = 2

function StageAPI.TryRemoveRoomClearReward(suppressFuture)
    local removalAttempted = false
    local removedPickup = false
    if StageAPI.RecentRoomClearSpawnPosition then
        for _, pickup in pairs(Isaac.FindByType(EntityType.ENTITY_PICKUP)) do
            if pickup.FrameCount <= 1
            and pickup.SpawnerEntity == nil 
            and pickup.Position:Distance(StageAPI.RecentRoomClearSpawnPosition) <= 20 then
                pickup.Visible = false
                pickup:Remove()
                removedPickup = true
            end
        end
        removalAttempted = true
        StageAPI.RecentRoomClearSpawnPosition = nil
    end

    if removalAttempted then
        StageAPI.SuppressingRoomClearRewards = false
    elseif suppressFuture then
        StageAPI.SuppressingRoomClearRewards = true
    end

    return removalAttempted, removedPickup
end

mod:AddCallback(ModCallbacks.MC_POST_UPDATE, function()
    local currentRoom = StageAPI.GetCurrentRoom()
    if currentRoom and currentRoom.Loaded then
        local isClear = currentRoom.IsClear
        currentRoom.IsClear = shared.Room:IsClear()
        currentRoom.JustCleared = nil

        if currentRoom.ReevaluateClear then
            if isClear then
                currentRoom:IncrementClear()
            end
            currentRoom.ReevaluateClear = false
        elseif not isClear and currentRoom.IsClear then
            local triggered = false
            for _, metadataEntity in ipairs(currentRoom.Metadata:Search({Name = "RoomClearTrigger"})) do
                if not metadataEntity.Triggered then
                    local triggerable = currentRoom.Metadata:Search({
                        Groups = currentRoom.Metadata:GroupsWithIndex(metadataEntity.Index),
                        Index = metadataEntity.Index,
                        IndicesOrGroups = true,
                        Tag = "Triggerable"
                    })

                    for _, metaEnt in ipairs(triggerable) do
                        metaEnt.Triggered = true
                        triggered = true
                    end
                    metadataEntity.Triggered = true
                end
            end

            if triggered then
                currentRoom.ReevaluateClear = true
            else
                currentRoom:IncrementClear()
            end
        end
    end
end)

mod:AddCallback(ModCallbacks.MC_PRE_SPAWN_CLEAN_AWARD, function(_, rng, spawnPos)
    StageAPI.RecentRoomClearSpawnPosition = shared.Room:FindFreePickupSpawnPosition(spawnPos)
    if StageAPI.SuppressingRoomClearRewards then
        StageAPI.SuppressingRoomClearRewards = false
        return true
    end
end)

StageAPI.RoomGrids = {}

function StageAPI.PreventRoomGridRegrowth()
    local roomGrids = StageAPI.GetTableIndexedByDimension(StageAPI.RoomGrids, true)
    roomGrids[StageAPI.GetCurrentRoomID()] = {}
end

function StageAPI.StoreRoomGrids()
    local roomIndex = StageAPI.GetCurrentRoomID()
    local grids = {}
    for i = 0, shared.Room:GetGridSize() do
        local grid = shared.Room:GetGridEntity(i)
        if grid and grid.Desc.Type ~= GridEntityType.GRID_WALL and grid.Desc.Type ~= GridEntityType.GRID_DOOR then
            grids[i] = true
        end
    end

    local roomGrids = StageAPI.GetTableIndexedByDimension(StageAPI.RoomGrids, true)
    roomGrids[roomIndex] = grids
end

function StageAPI.RemoveExtraGrids(grids)
    for i = 0, shared.Room:GetGridSize() do
        if not grids[i] then
            local grid = shared.Room:GetGridEntity(i)
            if grid and grid.Desc.Type ~= GridEntityType.GRID_WALL and grid.Desc.Type ~= GridEntityType.GRID_DOOR then
                shared.Room:RemoveGridEntity(i, 0, false)
            end
        end
    end

    StageAPI.CalledRoomUpdate = true
    shared.Room:Update()
    StageAPI.CalledRoomUpdate = false
end

mod:AddCallback(ModCallbacks.MC_PRE_USE_ITEM, function()
    if StageAPI.CalledRoomUpdate then
        return true
    end
end)

StageAPI.PreviousGridCount = nil
StageAPI.PreviousDoors = {}

function StageAPI.ReprocessRoomGrids()
    StageAPI.PreviousGridCount = nil
    StageAPI.PreviousDoors = {}
end

mod:AddCallback(ModCallbacks.MC_PRE_USE_ITEM, StageAPI.ReprocessRoomGrids, CollectibleType.COLLECTIBLE_D12)

function StageAPI.UseD7(player)
    player = player or Isaac.GetPlayer()
    StageAPI.JustUsedD7 = true

    local currentRoom = StageAPI.GetCurrentRoom()
    if currentRoom then
        if shared.Room:GetType() == RoomType.ROOM_BOSS then
            shared.Game:MoveToRandomRoom(false, shared.Room:GetSpawnSeed(), player)
        end
        player:AnimateCollectible(CollectibleType.COLLECTIBLE_D7, "UseItem", "PlayerPickup")

        return true
    end
end

mod:AddCallback(ModCallbacks.MC_PRE_USE_ITEM, function(_, collectibleType, rng, player, useFlags, slot, varData)
    return StageAPI.UseD7(player)
end, CollectibleType.COLLECTIBLE_D7)

mod:AddCallback(ModCallbacks.MC_PRE_USE_ITEM, function()
    if StageAPI.InNewStage() then
        for _, player in ipairs(shared.Players) do
            if player:HasCollectible(CollectibleType.COLLECTIBLE_FORGET_ME_NOW) and Input.IsActionTriggered(ButtonAction.ACTION_ITEM, player.ControllerIndex) then
                player:RemoveCollectible(CollectibleType.COLLECTIBLE_FORGET_ME_NOW)
            end
        end

        StageAPI.GotoCustomStage(StageAPI.CurrentStage, true)
        return true
    end
end, CollectibleType.COLLECTIBLE_FORGET_ME_NOW)

StageAPI.SafeReturnIndex = nil
StageAPI.SafeReturnDimension = 0
StageAPI.UnsafeReturningIndexes = {}
StageAPI.PotentialAscentData = {}
mod:AddCallback(ModCallbacks.MC_POST_UPDATE, function()
    if StageAPI.JustUsedD7 then
        StageAPI.JustUsedD7 = nil
        local currentRoom = StageAPI.GetCurrentRoom()
        if currentRoom then
            if currentRoom.IsExtraRoom then
                currentRoom:Save()
            end

            currentRoom.IsClear = currentRoom.WasClearAtStart
            currentRoom:Load(nil, true, true)
        end
    end

    StageAPI.PotentialAscentData = {}
    local rooms = shared.Level:GetRooms()
    for i = 0, rooms.Size - 1 do
        local roomDesc = rooms:Get(i)
        local dimension = StageAPI.GetDimension(roomDesc)
        if dimension == 0 then
            local data = roomDesc.Data
            if data.Type == RoomType.ROOM_BOSS or data.Type == RoomType.ROOM_TREASURE then
                StageAPI.PotentialAscentData[#StageAPI.PotentialAscentData + 1] = {
                    ListIndex = roomDesc.ListIndex,
                    Name = data.Name,
                    Type = data.Type,
                    Variant = data.Variant
                }
            end
        end
    end

    if REPENTOGON then
        local dimension = shared.Level:GetDimension()
        if dimension ~= Dimension.DEATH_CERTIFICATE and not StageAPI.TransitioningToExtraRoom then
            local roomIndex = shared.Level:GetCurrentRoomIndex()
            if roomIndex >= 0 and not StageAPI.UnsafeReturningIndexes[roomIndex] then
                StageAPI.SafeReturnIndex = roomIndex
                StageAPI.SafeReturnDimension = dimension
                StageAPI.UnsafeReturningIndexes = {}
            end
        end
    end
end)

if REPENTOGON then
    mod:AddCallback(ModCallbacks.MC_POST_NEW_LEVEL, function()
        StageAPI.SafeReturnIndex = shared.Level:GetStartingRoomIndex()
        StageAPI.SafeReturnDimension = Dimension.NORMAL
        StageAPI.UnsafeReturningIndexes = {}
    end)

    mod:AddCallback(ModCallbacks.MC_PRE_CHANGE_ROOM, function(_, targetRoomIdx, dimension)
        if shared.Level:GetDimension() == Dimension.DEATH_CERTIFICATE and dimension ~= Dimension.DEATH_CERTIFICATE then --Detect leaving the Death Certificate dimension
            if StageAPI.UnsafeReturningIndexes[targetRoomIdx] and StageAPI.SafeReturnIndex then
                return {StageAPI.SafeReturnIndex, StageAPI.SafeReturnDimension}
            end
        end 
    end)
end

function StageAPI.ShouldOverrideRoom(inStartingRoom, currentRoom)
    if inStartingRoom == nil then
        inStartingRoom = StageAPI.InStartingRoom()
    end

    if currentRoom == nil then
        currentRoom = StageAPI.GetCurrentRoom()
    end

    if shared.Game:GetStateFlag(GameStateFlag.STATE_BACKWARDS_PATH) then
        local ascentIndex = StageAPI.GetStageAscentIndex()
        local ascentData = StageAPI.AscentData[ascentIndex]
        local desc = shared.Level:GetCurrentRoomDesc()

        if ascentData then
            for _, roomData in ipairs(ascentData) do
                if roomData.LevelRoom and roomData.Name == desc.Data.Name and roomData.Type == desc.Data.Type and roomData.Variant == desc.Data.Variant then
                    return true, true
                end
            end
        end
    end

    if currentRoom then
        return true, false
    elseif StageAPI.InNewStage() then
        if StageAPI.CurrentStage:WillOverrideRoom(shared.Level:GetCurrentRoomDesc()) then
            return true, false
        end
    end
end

StageAPI.RecentlyChangedLevel = nil

mod:AddPriorityCallback(ModCallbacks.MC_POST_CURSE_EVAL, CallbackPriority.LATE, function(_, curseMask)
    if not StageAPI.RecentlyStartedGame then
        StageAPI.RecentlyChangedLevel = true
    end

    if StageAPI.NextStage then
        if curseMask & LevelCurse.CURSE_OF_MAZE ~= 0 then
            StageAPI.ReapplyMazeCurse = true
            return curseMask & ~LevelCurse.CURSE_OF_MAZE
        end
    end
end)

StageAPI.AddCallback("StageAPI", Callbacks.POST_SELECT_BOSS_MUSIC, 0, function(stage, usingMusic, isCleared)
    if not isCleared then
        if stage.Name == "Necropolis" or stage.Alias == "Necropolis" then
            if shared.Room:IsCurrentRoomLastBoss() and (shared.Level:GetCurses() & LevelCurse.CURSE_OF_LABYRINTH ~= 0 or shared.Level:GetStage() == LevelStage.STAGE3_2) then
                return Music.MUSIC_MOM_BOSS
            end
        elseif stage.Name == "Utero" or stage.Alias == "Utero" then
            if shared.Room:IsCurrentRoomLastBoss() and (shared.Level:GetCurses() & LevelCurse.CURSE_OF_LABYRINTH ~= 0 or shared.Level:GetStage() == LevelStage.STAGE4_2) then
                return Music.MUSIC_MOMS_HEART_BOSS
            end
        end
    end
end)

StageAPI.NonOverrideTrapdoors = {
    ["gfx/grid/trapdoor_corpse_big.anm2"] = true,
    ["gfx/grid/voidtrapdoor.anm2"] = true,
}

function StageAPI.CheckStageTrapdoor(grid, index)
    if not (grid.Desc.Type == GridEntityType.GRID_TRAPDOOR and grid.State == 1 and grid:GetVariant() ~= 1) or StageAPI.NonOverrideTrapdoors[grid:GetSprite():GetFilename()] then
        return
    end

    local entering = false
    for _, player in ipairs(shared.Players) do
        local dist = player.Position:DistanceSquared(grid.Position)
        local size = player.Size + 20
        if dist < size * size then
            entering = true
            break
        end
    end

    if not entering then return end

    local currStage = StageAPI.CurrentStage or {}
    
    local isBlueWomb = StageAPI.IsBlueWombEntranceRoom()
    local enteringBlueWomb = false 
    local nextStage

    if isBlueWomb and currStage.StageHPNumber == LevelStage.STAGE4_2 then
        enteringBlueWomb = true 
        nextStage = {
            NormalStage = true,
            Stage = LevelStage.STAGE4_3,
        }
    else
        local isSecretExit = shared.Room:GetType() == RoomType.ROOM_SECRET_EXIT
        nextStage = StageAPI.CallCallbacks(Callbacks.PRE_SELECT_NEXT_STAGE, true, StageAPI.CurrentStage, isSecretExit)
        if not isSecretExit then
            nextStage = nextStage or currStage.NextStage
        end
    end

    if not enteringBlueWomb and nextStage and not currStage.OverridingTrapdoors then
        StageAPI.SpawnCustomTrapdoor(shared.Room:GetGridPosition(index), nextStage, grid:GetSprite():GetFilename(), 20, true)
        shared.Room:RemoveGridEntity(index, 0, false)
    end
end

StageAPI.LastBackdropType = nil
StageAPI.MusicRNG = RNG()

local FramesTabPressed = 0
local StageNameTabStreak = nil
local TAB_FRAMES_FOR_STREAK = 22

function StageAPI.TriggerEventGroup(groupID)
    local currentRoom = StageAPI.GetCurrentRoom()
    if currentRoom then
        local triggerable = currentRoom.Metadata:Search({
            Group = groupID,
            Tag = "Triggerable"
        })

        for _, metaEnt in ipairs(triggerable) do
            metaEnt.Triggered = true
        end
        return triggerable
    end
end

mod:AddCallback(ModCallbacks.MC_POST_RENDER, function()
    if shared.Game:GetFrameCount() <= 0 then
        return
    end

    local currentListIndex = StageAPI.GetCurrentRoomID()
    local updatedGrids, updatedDoors
    local newDoors = {}
    local gridCount = 0
    local pits = {}
    for i = 0, shared.Room:GetGridSize() do
        local grid = shared.Room:GetGridEntity(i)
        if grid then
            if grid.Desc.Type == GridEntityType.GRID_PIT then
                pits[#pits + 1] = {grid, i}
            elseif grid.Desc.Type == GridEntityType.GRID_PRESSURE_PLATE then
                if StageAPI.EventTriggerPlateVariants[grid.Desc.Variant] then
                    local gridSprite = grid:GetSprite()
                    if gridSprite:GetAnimation() == "Switched" and gridSprite:GetFrame() == 0 then 
                        StageAPI.TriggerEventGroup(grid.Desc.Variant - 9)
                    end
                end
            end

            StageAPI.CheckStageTrapdoor(grid, i)

            gridCount = gridCount + 1
        end
    end

    if gridCount ~= StageAPI.PreviousGridCount then
        StageAPI.CallCallbacks(Callbacks.POST_GRID_UPDATE)

        updatedGrids = true
        local roomGrids = StageAPI.GetTableIndexedByDimension(StageAPI.RoomGrids, true)
        if roomGrids[currentListIndex] then
            StageAPI.StoreRoomGrids()
        end

        StageAPI.PreviousGridCount = gridCount
    end

    -- Door count gets changed by ie devil doors spawning
    for i = 0, DoorSlot.NUM_DOOR_SLOTS - 1 do
        local hasDoor = not not shared.Room:GetDoor(i)
        if StageAPI.PreviousDoors[i] == nil or hasDoor ~= StageAPI.PreviousDoors[i] then
            updatedDoors = true
            if hasDoor then
                newDoors[#newDoors+1] = i
            end
            StageAPI.PreviousDoors[i] = hasDoor
        end
    end

    if shared.Sfx:IsPlaying(SoundEffect.SOUND_CASTLEPORTCULLIS) and not (StageAPI.CurrentStage and StageAPI.CurrentStage.BossMusic and StageAPI.CurrentStage.BossMusic.Intro) then
        shared.Sfx:Stop(SoundEffect.SOUND_CASTLEPORTCULLIS)
        shared.Sfx:Play(StageAPI.S.BossIntro, 1, 0, false, 1)
    end

    local inCustomStage = StageAPI.InOverriddenStage() and StageAPI.CurrentStage 
    local currentDimension = StageAPI.GetDimension()

    if inCustomStage then
        local roomType = shared.Room:GetType()
        local rtype = StageAPI.GetCurrentRoomType()

        -- Grid Gfx

        if currentDimension ~= DIMENSION_DEATH_CERTIFICATE then
            local grids

            local gridsOverride = StageAPI.CallCallbacks(Callbacks.PRE_UPDATE_GRID_GFX, false)

            local currentRoom = StageAPI.GetCurrentRoom()
            if gridsOverride then
                if type(gridsOverride) == "boolean" then
                    grids = nil
                else
                    grids = gridsOverride
                end
            elseif currentRoom and currentRoom.Data.RoomGfx then
                grids = currentRoom.Data.RoomGfx.Grids
            elseif StageAPI.CurrentStage.RoomGfx and StageAPI.CurrentStage.RoomGfx[rtype] and StageAPI.CurrentStage.RoomGfx[rtype].Grids then
                grids = StageAPI.CurrentStage.RoomGfx[rtype].Grids
            end

            if grids then
                if grids.Bridges then
                    for _, grid in ipairs(pits) do
                        StageAPI.CheckBridge(grid[1], grid[2], grids.Bridges)
                    end
                end

                if not StageAPI.RoomRendered and updatedGrids then
                    StageAPI.ChangeGrids(grids)
                elseif updatedDoors then
                    for _, newDoorSlot in ipairs(newDoors) do
                        local door = shared.Room:GetDoor(newDoorSlot)
                        StageAPI.ChangeSingleGrid(door, grids, door:GetGridIndex())
                    end
                end
            end

            if not StageAPI.RoomRendered and updatedGrids then
                StageAPI.CallCallbacks(Callbacks.POST_UPDATE_GRID_GFX, false, grids)
            end
        end

        local anyPlayerPressingTab = false

        for _, player in ipairs(shared.Players) do
            anyPlayerPressingTab = anyPlayerPressingTab or Input.IsActionPressed(ButtonAction.ACTION_MAP, player.ControllerIndex)
            if anyPlayerPressingTab then
                break
            end
        end

        if anyPlayerPressingTab then
            FramesTabPressed = FramesTabPressed + 1
            -- Isaac.RenderText("Pressed for frames: " .. FramesTabPressed, 50, 50, 1, 1, 1, 1)
            if FramesTabPressed == TAB_FRAMES_FOR_STREAK then
                local renderPos = Vector(
                    StageAPI.GetScreenCenterPosition().X,
                    StageAPI.GetScreenBottomRight().Y - 48
                )
                StageNameTabStreak = StageAPI.PlayTextStreak{
                    Text = StageAPI.CurrentStage:GetDisplayName(),
                    AboveHud = true,
                    Hold = true,
                    HoldFrames = 0,
                    RenderPos = renderPos,
                }
            end
        else
            FramesTabPressed = 0
            if StageNameTabStreak then
                StageNameTabStreak.Hold = false
                StageNameTabStreak = nil
            end
        end
        
        StageAPI.RoomRendered = true
    end

    -- Music handling

    if not REPENTOGON then
        local musicRoom = StageAPI.GetCurrentRoom()

        -- if transitioning from extra room to normal room, 
        -- grid index is still the old one while the stageapi room
        -- id is reset, leaving for default music for the transition
        -- only (if the normal room was for instance a boss room)
        -- Fix this by taking the last extra room in case
        if StageAPI.DoingExtraRoomTransition
        and not StageAPI.TransitioningToExtraRoom 
        and StageAPI.PreviousExtraRoomData.RoomID
        then
            local levelMap = StageAPI.LevelMaps[StageAPI.PreviousExtraRoomData.MapID]
            local roomId = levelMap:GetRoomData(StageAPI.PreviousExtraRoomData.RoomID).RoomID
            musicRoom = StageAPI.GetLevelRoom(roomId, StageAPI.PreviousExtraRoomData.MapID)
        end

        if (
            inCustomStage
            and currentDimension ~= DIMENSION_DEATH_CERTIFICATE
        ) or musicRoom then
            local id = shared.Music:GetCurrentMusicID()
            local musicID, shouldLayer, shouldQueue, disregardNonOverride, isMirrorMusic
            if musicRoom then
                musicID, shouldLayer = musicRoom:GetPlayingMusic()
            end

            if not musicID and StageAPI.CurrentStage then
                musicID, shouldLayer, shouldQueue, disregardNonOverride, isMirrorMusic = StageAPI.CurrentStage:GetPlayingMusic()
            end

            if musicID then
                if not shouldQueue then
                    shouldQueue = musicID
                end

                local queuedID = shared.Music:GetQueuedMusicID()
                local canOverride, canOverrideQueue, neverOverrideQueue = StageAPI.CanOverrideMusic(queuedID)
                local shouldOverrideQueue = shouldQueue and (canOverride or canOverrideQueue or disregardNonOverride)
                if not neverOverrideQueue and shouldQueue then
                    shouldOverrideQueue = shouldOverrideQueue or (id == queuedID)
                end

                if queuedID ~= shouldQueue and shouldOverrideQueue then
                    shared.Music:Queue(shouldQueue)
                end

                local canOverride = StageAPI.CanOverrideMusic(id)
                if id ~= musicID and (canOverride or disregardNonOverride) then
                    if isMirrorMusic ~= StageAPI.IsPlayingMirrorMusic then
                        shared.Music:Crossfade(musicID, 0.05)
                    else
                        shared.Music:Play(musicID, 0)
                    end
                end

                shared.Music:UpdateVolume()

                if shouldLayer and not shared.Music:IsLayerEnabled() then
                    shared.Music:EnableLayer()
                elseif not shouldLayer and shared.Music:IsLayerEnabled() then
                    shared.Music:DisableLayer()
                end

                StageAPI.IsPlayingMirrorMusic = isMirrorMusic
            end
        end
    end

    local backdropType = shared.Room:GetBackdropType()
    if StageAPI.LastBackdropType ~= backdropType then
        local currentRoom = StageAPI.GetCurrentRoom()
        local usingGfx
        -- Manual handling instead of CallCallbacksAccumulator needed as usingGfx
        -- is the second arg, won't change for backwards compat
        local callbacks = StageAPI.GetCallbacks(Callbacks.PRE_CHANGE_ROOM_GFX)
        for _, callback in ipairs(callbacks) do
            local success, ret = StageAPI.TryCallback(callback, currentRoom, usingGfx, true, currentDimension)
            if success and ret ~= nil then
                if type(ret) == "boolean" then
                    usingGfx = nil
                    break
                else
                    usingGfx = ret
                end
            end
        end

        if usingGfx then
            local backdrop = StageAPI.ChangeRoomGfx(usingGfx)
            if currentRoom then
                currentRoom.Data.RoomGfx = usingGfx
                currentRoom.Data.RoomGfx.CurrentBackdrop = backdrop
            end
        end

        StageAPI.CallCallbacks(Callbacks.POST_CHANGE_ROOM_GFX, false, currentRoom, usingGfx, true, currentDimension)

        StageAPI.LastBackdropType = backdropType
    end

    if StageAPI.ForcePlayerDoorSlot or StageAPI.ForcePlayerNewRoomPosition then
        local pos = StageAPI.ForcePlayerNewRoomPosition or shared.Room:GetClampedPosition(shared.Room:GetDoorSlotPosition(StageAPI.ForcePlayerDoorSlot), 16)
        if REPENTOGON then
            shared.Room:GetCamera():SnapToPosition(pos)
        end
    end
end)

function StageAPI.SetCurrentBossRoomInPlace(bossID, room)
    local boss = StageAPI.GetBossData(bossID)
    if not boss then
        StageAPI.LogErr("Trying to set boss with invalid ID: " .. tostring(bossID))
        return
    end

    room.PersistentData.BossID = bossID
    StageAPI.CallCallbacks(Callbacks.POST_BOSS_ROOM_INIT, false, room, boss, bossID)
end

---@class GenerateBossRoom.Args
---@field BossID string
---@field CheckEncountered boolean?
---@field Bosses (StageAPI.BossesInfo | StageAPI.BossInfo[])?
---@field NoPlayBossAnim boolean?
---@field UnskippableBossAnim boolean?

---@param bossID string
---@param checkEncountered? boolean
---@param bosses? StageAPI.BossesInfo | StageAPI.BossInfo[]
---@param hasHorseman? boolean
---@param requireRoomTypeBoss? boolean
---@param noPlayBossAnim? boolean
---@param unskippableBossAnim? boolean
---@param isExtraRoom? boolean
---@param shape? RoomShape
---@param ignoreDoors? boolean
---@param doors? table<integer, boolean>
---@param roomType? RoomType
---@return LevelRoom?
---@return BossData?
---@overload fun(args: GenerateBossRoom.Args, roomArgs: LevelRoomArgs): LevelRoom?, BossData?
function StageAPI.GenerateBossRoom(bossID, checkEncountered, bosses, hasHorseman, requireRoomTypeBoss, noPlayBossAnim, unskippableBossAnim, isExtraRoom, shape, ignoreDoors, doors, roomType)
    local args = bossID
    local roomArgs = checkEncountered
    if type(args) ~= "table" then
        args = {
            BossID = bossID,
            CheckEncountered = checkEncountered,
            Bosses = bosses,
            NoPlayBossAnim = noPlayBossAnim,
            UnskippableBossAnim = unskippableBossAnim,
        }
    end

    if type(roomArgs) ~= "table" then
        roomArgs = {
            IsExtraRoom = isExtraRoom,
            Shape = shape,
            IgnoreDoors = ignoreDoors,
            Doors = doors,
            RoomType = roomType,
            RequireRoomType = requireRoomTypeBoss
        }
    end

    local bossID = args.BossID
    if not bossID then
        bossID, dontOverrideBoss = StageAPI.SelectBoss(args.Bosses, nil, roomArgs.RoomDescriptor, false)
    elseif args.CheckEncountered then
        if StageAPI.GetBossEncountered(bossID) then
            StageAPI.LogErr("Trying to generate boss room for encountered boss: " .. tostring(bossID))
            return
        end
    end

    local boss = StageAPI.GetBossData(bossID)
    if dontOverrideBoss then
        return
    elseif not boss then
        StageAPI.LogErr("Trying to set boss with invalid ID: " .. tostring(bossID))
        return
    end
    

    StageAPI.SetBossEncountered(boss.Name)
    if boss.NameTwo then
        StageAPI.SetBossEncountered(boss.NameTwo)
    end

    local newRoom = StageAPI.LevelRoom(StageAPI.Merged({RoomsList = boss.Rooms}, roomArgs))
    newRoom.PersistentData.BossID = bossID
    StageAPI.CallCallbacks(Callbacks.POST_BOSS_ROOM_INIT, false, newRoom, boss, bossID)

    return newRoom, boss
end

-- Certain boss subtypes should be replaced with monstro to avoid bugs
StageAPI.ReplaceBossSubtypes = {
    [23] = true, -- the fallen, spawns devil items
    [81] = true, -- heretic, pentagram effect
    [82] = true, -- hornfel, doors
    [83] = true, -- great gideon, health bar
    [91] = true, -- min-min, mist
    [93] = true, -- singe, spike balls
}

function StageAPI.GenerateBaseRoom(roomDesc, dontSelectBoss)
    local baseFloorInfo = StageAPI.GetBaseFloorInfo()
    local xlFloorInfo
    if shared.Level:GetCurses() & LevelCurse.CURSE_OF_LABYRINTH ~= 0 then
        xlFloorInfo = StageAPI.GetBaseFloorInfo(shared.Level:GetStage() + 1, shared.Level:GetStageType())
    end

    local lastBossRoomListIndex = shared.Level:GetLastBossRoomListIndex()
    local backwards = shared.Game:GetStateFlag(GameStateFlag.STATE_BACKWARDS_PATH_INIT) or shared.Game:GetStateFlag(GameStateFlag.STATE_BACKWARDS_PATH)
    local dimension = StageAPI.GetDimension(roomDesc)
    local newRoom
    local setMirrorBossData
    if not dontSelectBoss then
        if baseFloorInfo and baseFloorInfo.HasCustomBosses
        and roomDesc.Data.Type == RoomType.ROOM_BOSS
        and roomDesc.SafeGridIndex ~= GridRooms.ROOM_DEBUG_IDX
        and dimension == 0 and not backwards then
            local bossFloorInfo = baseFloorInfo
            if xlFloorInfo and roomDesc.ListIndex == lastBossRoomListIndex then
                bossFloorInfo = xlFloorInfo
            end

            local bossID = StageAPI.SelectBoss(bossFloorInfo.Bosses, nil, roomDesc, true)
            if bossID then
                local bossData = StageAPI.GetBossData(bossID)
                if bossData and not bossData.BaseGameBoss and bossData.Rooms then
                    newRoom = StageAPI.GenerateBossRoom({
                        BossID = bossID,
                        NoPlayBossAnim = true,
                        CheckEncountered = false,
                    }, {
                        RoomDescriptor = roomDesc
                    })
                    
                    if StageAPI.ReplaceBossSubtypes[roomDesc.Data.Subtype] then
                        local overwritableRoomDesc = shared.Level:GetRoomByIdx(roomDesc.SafeGridIndex, dimension)
                        local replaceData = StageAPI.GetGotoDataForTypeShape(RoomType.ROOM_BOSS, roomDesc.Data.Shape)
                        overwritableRoomDesc.Data = replaceData
                        setMirrorBossData = replaceData
                    end

                    StageAPI.LogMinor("Switched Base Floor Boss Room, new boss is " .. bossID)
                end
            end
        end
    end

    if not newRoom then
        local hasMetadataEntity
        StageAPI.ForAllSpawnEntries(roomDesc.Data, function(entry, spawn)
            if StageAPI.IsMetadataEntity(entry.Type, entry.Variant) then
                hasMetadataEntity = true
                return true
            end
        end)

        if hasMetadataEntity then
            newRoom = StageAPI.LevelRoom{
                FromData = roomDesc.ListIndex,
                RoomDescriptor = roomDesc
            }

            StageAPI.LogMinor("Switched Base Floor Room With Metadata")
        end
    end

    if newRoom then
        local listIndex = roomDesc.ListIndex
        StageAPI.SetLevelRoom(newRoom, listIndex, dimension)
        if roomDesc.Data.Type == RoomType.ROOM_BOSS and baseFloorInfo.HasMirrorLevel and dimension == 0 and roomDesc.SafeGridIndex > -1 then
            local mirroredRoom = newRoom:Copy(roomDesc)
            local mirroredDesc = shared.Level:GetRoomByIdx(roomDesc.SafeGridIndex, 1)
            if setMirrorBossData then
                mirroredDesc.Data = setMirrorBossData
            end

            StageAPI.SetLevelRoom(mirroredRoom, mirroredDesc.ListIndex, 1)
			
            StageAPI.LogMinor("Mirroring!")
        end
    end
end

function StageAPI.GenerateBaseLevel()
    -- changing room data can cause soft locks in br testing, for some reason. don't do it!
    if BasementRenovator and BasementRenovator.InTestRoom and BasementRenovator.InTestStage and (BasementRenovator:InTestRoom() or BasementRenovator:InTestStage()) then
        return
    end

    local roomsList = shared.Level:GetRooms()
    for i = 0, roomsList.Size - 1 do
        local roomDesc = roomsList:Get(i)
        if roomDesc then
            StageAPI.GenerateBaseRoom(roomDesc)
        end
    end
end

local uniqueBossDropRoomSubtypes = {
    9,  -- Famine
    10, -- Pestilence
    11, -- War
    12, -- Conquest
    19, -- Gish
    20, -- Steven
    21, -- Chad
    22, -- Headless Horseman
    23, -- The Fallen
    38  -- Conquest
}

-- Re-randomize fixed boss drops in StageAPI boss rooms
StageAPI.AddCallback("StageAPI", Callbacks.POST_ROOM_CLEAR, 0, function()
    if shared.Room:GetType() == RoomType.ROOM_BOSS then
        local currentRoom = StageAPI.GetCurrentRoom()
        local collectibles = Isaac.FindByType(5, 100, -1)
        local spawnedFromBoss = {}
        for _, collectible in ipairs(collectibles) do
            if not collectible.SpawnerEntity and not collectible.Parent and collectible.FrameCount <= 1 then
                spawnedFromBoss[#spawnedFromBoss + 1] = collectible
            end
        end

        if #spawnedFromBoss > 0 then
            for _, collectible in ipairs(spawnedFromBoss) do
                local pickup = collectible:ToPickup()
                local alreadyChanged = StageAPI.CallCallbacks(Callbacks.PRE_STAGEAPI_SELECT_BOSS_ITEM, true, pickup, currentRoom)
                if not alreadyChanged then
                    local roomData = shared.Level:GetCurrentRoomDesc().Data
                    if StageAPI.IsIn(uniqueBossDropRoomSubtypes, roomData.Subtype) then
                        pickup:Morph(collectible.Type, collectible.Variant, 0, false, true, false)
                    end
                end

                if StageAPI.TaintedKeeperExists() then
                    pickup.ShopItemId = -1
                    pickup.Price = 1
                    pickup.AutoUpdatePrice = true
                end
            end
        end
    end
end)

StageAPI.PreviousBaseLevelLayout = {}

function StageAPI.DetectBaseLayoutChanges(generateNewRooms)
    local roomsList = shared.Level:GetRooms()
    local changedRooms = {}
    for i = 0, roomsList.Size - 1 do
        local roomDesc = roomsList:Get(i)
        local previous = StageAPI.PreviousBaseLevelLayout[i]
        local changed = false
        if previous then
            if previous.Name ~= roomDesc.Data.Name or previous.Variant ~= roomDesc.Data.Variant or previous.SpawnSeed ~= roomDesc.SpawnSeed then
                changedRooms[#changedRooms + 1] = {
                    Previous = previous,
                    ListIndex = i,
                    Dimension = StageAPI.GetDimension(roomDesc)
                }
                changed = true
            end
        end

        if changed or not previous then
            if not previous and generateNewRooms then
                if StageAPI.CurrentStage then
                    if StageAPI.CurrentStage.PregenerationEnabled then
                        local newRoom = StageAPI.CurrentStage:GenerateRoom(roomDesc, roomDesc.SafeGridIndex == shared.Level:GetStartingRoomIndex(), true)
                        if newRoom then
                            StageAPI.SetLevelRoom(newRoom, roomDesc.ListIndex, StageAPI.GetDimension(roomDesc))
                        end
                    end
                else
                    StageAPI.GenerateBaseRoom(roomDesc)
                end
            end

            StageAPI.PreviousBaseLevelLayout[i] = {Name = roomDesc.Data.Name, Variant = roomDesc.Data.Variant, SpawnSeed = roomDesc.SpawnSeed}
        end
    end

    for _, changed in ipairs(changedRooms) do
        local previous = changed.Previous
        local new = StageAPI.PreviousBaseLevelLayout[changed.ListIndex]
        local dimension = changed.Dimension
        local swappedWith
        for _, changed2 in ipairs(changedRooms) do
            local previous2 = changed2.Previous
            local new2 = StageAPI.PreviousBaseLevelLayout[changed2.ListIndex]
            if changed.ListIndex ~= changed2.ListIndex and previous.SpawnSeed == new2.SpawnSeed and new.SpawnSeed == previous2.SpawnSeed then
                swappedWith = changed2
                break
            end
        end

        if swappedWith then
            if not swappedWith.HandledSwap and not changed.HandledSwap then
                swappedWith.HandledSwap = true
                changed.HandledSwap = true

                local levelRoomOne = StageAPI.GetLevelRoom(swappedWith.ListIndex, dimension)
                local levelRoomTwo = StageAPI.GetLevelRoom(changed.ListIndex, dimension)
                StageAPI.SetLevelRoom(levelRoomOne, changed.ListIndex, dimension)
                StageAPI.SetLevelRoom(levelRoomTwo, swappedWith.ListIndex, dimension)

                local customGridsOne = StageAPI.GetRoomCustomGrids(dimension, swappedWith.ListIndex)
                local customGridsTwo = StageAPI.GetRoomCustomGrids(dimension, changed.ListIndex)
                StageAPI.CustomGrids[dimension][changed.ListIndex] = customGridsOne
                StageAPI.CustomGrids[dimension][swappedWith.ListIndex] = customGridsTwo
                
                StageAPI.CallCallbacks(Callbacks.POST_ROOM_SWAP, false, swappedWith.ListIndex, changed.ListIndex, levelRoomOne, levelRoomTwo)
            end
        else
            if generateNewRooms then
                StageAPI.SetLevelRoom(nil, changed.ListIndex, dimension)
                local roomDesc = shared.Level:GetRooms():Get(changed.ListIndex)
                if StageAPI.CurrentStage then
                    if StageAPI.CurrentStage.PregenerationEnabled then
                        StageAPI.CurrentStage:GenerateRoom(roomDesc, roomDesc.SafeGridIndex == shared.Level:GetStartingRoomIndex(), true)
                    end
                else
                    StageAPI.GenerateBaseRoom(roomDesc)
                end
            end
        end
    end
end

mod:AddCallback(ModCallbacks.MC_USE_ITEM, function()
    StageAPI.DetectBaseLayoutChanges(true)
end, CollectibleType.COLLECTIBLE_RED_KEY)

mod:AddCallback(ModCallbacks.MC_USE_ITEM, function()
    StageAPI.DetectBaseLayoutChanges(true)
end, CollectibleType.COLLECTIBLE_BOOK_OF_REVELATIONS)

-- non mutable
local BLANK = setmetatable({}, {__newindex = function (t, k, v) end})

StageAPI.PreviousNewRoomStage = -1
StageAPI.PreviousNewRoomStageType = -1
StageAPI.EarlyNewRoomTriggered = false
mod:AddCallback(ModCallbacks.MC_POST_NEW_ROOM, function()
    StageAPI.CallCallbacks(Callbacks.PRE_STAGEAPI_NEW_ROOM, false)

    StageAPI.EarlyNewRoomTriggered = false
    StageAPI.RecentlyChangedLevel = false
    StageAPI.RecentlyStartedGame = false
    StageAPI.SuppressingRoomClearRewards = false
    StageAPI.IsGameOver = false

    if StageAPI.TransitioningToExtraRoom and StageAPI.IsRoomTopLeftShifted() and not StageAPI.DoubleTransitioning then
        StageAPI.DoubleTransitioning = true
        local defaultGridRoom, alternateGridRoom, defaultLargeGridRoom, alternateLargeGridRoom = StageAPI.GetExtraRoomBaseGridRooms(shared.Room:GetType() == RoomType.ROOM_BOSS)
        local targetRoom
        if shared.Level:GetCurrentRoomIndex() == defaultGridRoom then
            targetRoom = alternateGridRoom
        else
            targetRoom = defaultGridRoom
        end

        local targetRoomDesc = shared.Level:GetRoomByIdx(targetRoom)
        local targetGotoData, targetGotoLockedData = StageAPI.GetGotoDataForTypeShape(shared.Room:GetType(), shared.Room:GetRoomShape())
        if targetGotoLockedData and StageAPI.DoorOneSlots[shared.Level.EnterDoor] then
            targetRoomDesc.Data = targetGotoLockedData
        else
            targetRoomDesc.Data = targetGotoData
        end

        shared.Level:ChangeRoom(targetRoom)

        return
    end

    if StageAPI.NextStage and not StageAPI.DoubleTransitioning then
        StageAPI.CallCallbacksWithParams(Callbacks.EARLY_NEW_CUSTOM_STAGE, false, StageAPI.NextStage, StageAPI.NextStage)
        if StageAPI.NextStage.LevelgenStage and not StageAPI.InTestMode then
            StageAPI.DoubleTransitioning = true
            local replace = StageAPI.NextStage.Replaces
            shared.Level:SetStage(replace.OverrideStage, replace.OverrideStageType)
            local currentRoomIndex = shared.Level:GetCurrentRoomIndex()

            -- let on first room visit effects trigger (like The Stairway item)
            local editableCurrentDesc = shared.Level:GetRoomByIdx(currentRoomIndex)
            editableCurrentDesc.VisitedCount = 0

            shared.Level:ChangeRoom(currentRoomIndex)

            if REPENTOGON then
                shared.Music:Play(Music.MUSIC_BEAST_BOSS, Options.MusicVolume) --Play some insane music that would never usually play here to trigger the callback
            end
            return
        end
    end

    StageAPI.DoubleTransitioning = false

    local isNewStage, override = StageAPI.InOverriddenStage()
    local inStartingRoom = StageAPI.InStartingRoom()
    local currentDimension = StageAPI.GetDimension()

    for _, customGrid in ipairs(StageAPI.GetCustomGrids()) do
        if not customGrid.JustSpawned then
            customGrid:Unload()
        else
            customGrid.JustSpawned = false
        end
    end

    -- Only a room the player is actively in can be "Loaded"
    for _, levelRoom in ipairs(StageAPI.GetAllLevelRooms()) do
        levelRoom.Loaded = false
    end

    local setDefaultLevelMap
    if not StageAPI.TransitioningToExtraRoom then
        if shared.Level:GetCurrentRoomIndex() == GridRooms.ROOM_DEBUG_IDX and shared.Room:IsFirstVisit() then
            -- When a new room is loaded into the debug (goto) slot, clear any pre-existing custom grid data.
            local lindex = StageAPI.GetCurrentListIndex()
            local customGrids = StageAPI.GetTableIndexedByDimension(StageAPI.CustomGrids, true)
            customGrids[lindex] = {}
        end

        local reversedIntoExtraRoom
        if StageAPI.PreviousExtraRoomData
        and StageAPI.PreviousExtraRoomData.RoomIndex == shared.Level:GetCurrentRoomIndex() then
            local desc = shared.Level:GetCurrentRoomDesc()
            if desc.Data.Variant == StageAPI.PreviousExtraRoomData.RoomVariant and desc.SpawnSeed == StageAPI.PreviousExtraRoomData.RoomSeed then
                StageAPI.CurrentLevelMapID = StageAPI.PreviousExtraRoomData.MapID
                StageAPI.CurrentLevelMapRoomID = StageAPI.PreviousExtraRoomData.RoomID
                reversedIntoExtraRoom = true
            end
        end

        if not reversedIntoExtraRoom then
            if StageAPI.PreviousExtraRoomData
            and StageAPI.PreviousExtraRoomData.RoomIndex then
                if StageAPI.PreviousExtraRoomData.RoomIndex ~= shared.Level:GetPreviousRoomIndex() then
                    StageAPI.PreviousExtraRoomData = {}
                else
                    local desc = shared.Level:GetRoomByIdx(StageAPI.PreviousExtraRoomData.RoomIndex)
                    if not desc or desc.Data.Variant ~= StageAPI.PreviousExtraRoomData.RoomVariant or desc.SpawnSeed ~= StageAPI.PreviousExtraRoomData.RoomSeed then
                        StageAPI.PreviousExtraRoomData = {}
                    end
                end
            end

            setDefaultLevelMap = true
            StageAPI.CurrentLevelMapID = StageAPI.DefaultLevelMapID
            StageAPI.CurrentLevelMapRoomID = nil
        end
    else
        StageAPI.PreviousExtraRoomData = {
            MapID = StageAPI.CurrentLevelMapID,
            RoomID = StageAPI.CurrentLevelMapRoomID,
            RoomIndex = shared.Level:GetCurrentRoomIndex(),
            RoomVariant = shared.Level:GetCurrentRoomDesc().Data.Variant,
            RoomSeed = shared.Level:GetCurrentRoomDesc().SpawnSeed
        }
    end

    if (
        not shared.Level:GetStateFlag(LevelStateFlag.STATE_LEVEL_START_TRIGGERED) 
        and shared.Level:GetCurrentRoomIndex() == shared.Level:GetPreviousRoomIndex()
    ) or (
        isNewStage 
        and not StageAPI.CurrentStage
    ) then
        local previousAscentIndex = StageAPI.GetStageAscentIndex(StageAPI.PreviousNewRoomStage, StageAPI.PreviousNewRoomStageType)
        if previousAscentIndex then
            local ascentData = {}
        
            for _, roomData in ipairs(StageAPI.PotentialAscentData) do
                local customGrids = StageAPI.GetRoomCustomGrids(0, roomData.ListIndex)
                local levelRoom = StageAPI.GetLevelRoom(roomData.ListIndex, 0)

                local roomSaveDat = {
                    Name = roomData.Name,
                    Type = roomData.Type,
                    Variant = roomData.Variant
                }
                if customGrids and customGrids.LastPersistentIndex ~= 0 then
                    roomSaveDat.CustomGrids = customGrids
                end
                
                if levelRoom then
                    roomSaveDat.LevelRoom = levelRoom:GetSaveData(false)
                end

                if StageAPI.RoomGrids[0] and StageAPI.RoomGrids[0][roomData.ListIndex] then
                    roomSaveDat.RoomGrids = StageAPI.RoomGrids[0][roomData.ListIndex]
                end

                ascentData[#ascentData + 1] = roomSaveDat
            end

            StageAPI.AscentData[previousAscentIndex] = ascentData
        end

        StageAPI.RoomGrids = {}
        local maintainGrids = {}
        for dimension, rooms in pairs(StageAPI.LevelRooms) do
            maintainGrids[dimension] = {}
            for roomId, levelRoom in pairs(rooms) do
                if not (levelRoom and levelRoom.IsPersistentRoom) then
                    StageAPI.SetLevelRoom(nil, roomId, dimension)
                else
                    maintainGrids[dimension][roomId] = true
                end
            end
        end

        for dimension, roomCustomGrids in pairs(StageAPI.CustomGrids) do
            for roomId, grids in pairs(roomCustomGrids) do
                if not maintainGrids[dimension] or not maintainGrids[dimension][roomId] then
                    roomCustomGrids[roomId] = nil
                end
            end
        end

        for mapID, levelMap in pairs(StageAPI.LevelMaps) do
            if not levelMap.Persistent then
                local rooms = levelMap:GetRooms()
                if #rooms == 0 then
                    levelMap:Destroy()
                else
                    for _, roomData in ipairs(levelMap.Map) do
                        levelMap:AddRoomToMinimap(roomData)
                    end
                end
            end
        end

        if not StageAPI.DefaultLevelMapID then
            local defaultLevelMap = StageAPI.LevelMap{OverlapDimension = 0}
            StageAPI.DefaultLevelMapID = defaultLevelMap.Dimension
            if setDefaultLevelMap then
                StageAPI.CurrentLevelMapID = StageAPI.DefaultLevelMapID
            end
        end

        if not StageAPI.CurrentLevelMapID then
            StageAPI.CurrentLevelMapID = StageAPI.DefaultLevelMapID
        end

        if shared.Game:GetStateFlag(GameStateFlag.STATE_BACKWARDS_PATH) then
            local ascentIndex = StageAPI.GetStageAscentIndex()
            if StageAPI.AscentData[ascentIndex] then
                local ascentData = StageAPI.AscentData[ascentIndex]

                local matchingRooms = {}
                local roomsList = shared.Level:GetRooms()
                for i = 0, roomsList.Size - 1 do
                    local roomDesc = roomsList:Get(i)
                    for _, roomData in ipairs(ascentData) do
                        if roomData.Name == roomDesc.Data.Name and roomData.Type == roomDesc.Data.Type and roomData.Variant == roomDesc.Data.Variant then
                            matchingRooms[#matchingRooms + 1] = roomDesc
                            break
                        end
                    end
                end

                for _, roomData in ipairs(ascentData) do
                    local firstMatchingRoom
                    for i, roomDesc in ipairs(matchingRooms) do
                        if roomData.Name == roomDesc.Data.Name and roomData.Type == roomDesc.Data.Type and roomData.Variant == roomDesc.Data.Variant then
                            firstMatchingRoom = roomDesc
                            table.remove(matchingRooms, i)
                            break
                        end
                    end

                    if firstMatchingRoom then
                        if roomData.LevelRoom then
                            local levelRoom = StageAPI.LevelRoom{FromSave = roomData.LevelRoom}
                            if roomData.Type == RoomType.ROOM_BOSS then
                                levelRoom.IsClear = true
                            end

                            StageAPI.SetLevelRoom(levelRoom, firstMatchingRoom.ListIndex, 0)
                        end

                        if roomData.CustomGrids then
                            StageAPI.CustomGrids[0] = StageAPI.CustomGrids[0] or {}
                            StageAPI.CustomGrids[0][firstMatchingRoom.ListIndex] = roomData.CustomGrids
                        end

                        if roomData.RoomGrids then
                            StageAPI.RoomGrids[0] = StageAPI.RoomGrids[0] or {}
                            StageAPI.RoomGrids[0][firstMatchingRoom.ListIndex] = roomData.RoomGrids
                        end
                    end
                end
            end
        end

        StageAPI.PreviousBaseLevelLayout = {}
        StageAPI.CurrentStage = nil
        if isNewStage then
            if not StageAPI.NextStage then
                StageAPI.CurrentStage = override.ReplaceWith
            else
                StageAPI.CurrentStage = StageAPI.NextStage
            end

            if shared.Level:GetCurses() & LevelCurse.CURSE_OF_LABYRINTH ~= 0 and StageAPI.CurrentStage.XLStage then
                StageAPI.CurrentStage = StageAPI.CurrentStage.XLStage
            end

            -- shared.Game:GetHUD():ShowItemText(StageAPI.CurrentStage:GetDisplayName(), shared.Level:GetCurseName(), shared.Level:GetCurses() > 0)

            StageAPI.CurrentStage:GenerateLevel()
            StageAPI.CallCallbacks(Callbacks.POST_GENERATE_LEVEL)
        else
            StageAPI.GenerateBaseLevel()
        end   

        if not REPENTOGON then
            if StageAPI.CurrentStage and StageAPI.CurrentStage.GetPlayingMusic then
                local musicID = StageAPI.CurrentStage:GetPlayingMusic()
                if musicID then
                    shared.Music:Crossfade(musicID)
                end
            end
        end
    end

    if StageAPI.ReapplyMazeCurse then
        shared.Level:AddCurse(LevelCurse.CURSE_OF_MAZE, false)
        StageAPI.ReapplyMazeCurse = false
    end

    StageAPI.NextStage = nil
    StageAPI.DetectBaseLayoutChanges(false)
    StageAPI.GenesisSafetyCheck()

    local currentListIndex = StageAPI.GetCurrentRoomID()
    ---@type LevelRoom, boolean?, any
    local currentRoom, justGenerated, boss = StageAPI.GetCurrentRoom(), nil, nil

    local rets = StageAPI.CallCallbacks(Callbacks.PRE_STAGEAPI_NEW_ROOM_GENERATION, true, currentRoom, justGenerated, currentListIndex, currentDimension)
    if rets and rets.RoomType then -- returned only room
        rets = {CurrentRoom = rets}
    end
    rets = rets or BLANK
    local prevRoom = currentRoom
    currentRoom, justGenerated, boss = rets.CurrentRoom or currentRoom, rets.JustGenerated or justGenerated, rets.Boss or boss
    if prevRoom ~= currentRoom then
        StageAPI.SetCurrentRoom(currentRoom)
    end

    if StageAPI.InExtraRoom() then
        for i = 0, 7 do
            if shared.Room:GetDoor(i) then
                shared.Room:RemoveDoor(i)
            end
        end

        justGenerated = currentRoom.FirstLoad
        currentRoom:Load(true)
    elseif StageAPI.InNewStage() and StageAPI.GetDimension() == 0 and not StageAPI.IsBlueWombEntranceRoom() then
        if not currentRoom and StageAPI.CurrentStage.GenerateRoom then
            local newRoom, newBoss = StageAPI.CurrentStage:GenerateRoom(shared.Level:GetCurrentRoomDesc(), inStartingRoom, false)
            if newRoom then
                StageAPI.SetCurrentRoom(newRoom)
                newRoom:Load()
                currentRoom = newRoom
                justGenerated = true
            end

            if newBoss then
                boss = newBoss
            end
        end
    end

    local rets = StageAPI.CallCallbacks(Callbacks.POST_STAGEAPI_NEW_ROOM_GENERATION, true, currentRoom, justGenerated, currentListIndex, boss, currentDimension)
    if rets and rets.RoomType then -- returned only room
        rets = {CurrentRoom = rets}
    end
    rets = rets or BLANK
    prevRoom = currentRoom
    currentRoom, justGenerated, boss = rets.CurrentRoom or currentRoom, rets.JustGenerated or justGenerated, rets.Boss or boss
    if prevRoom ~= currentRoom then
        StageAPI.SetCurrentRoom(currentRoom)
    end

    if not boss and currentRoom and currentRoom.PersistentData.BossID then
        boss = StageAPI.GetBossData(currentRoom.PersistentData.BossID)
    end

    if currentRoom and not StageAPI.InExtraRoom() and not justGenerated then
        currentRoom:Load()
    end

    if boss and not shared.Room:IsClear() then
        if not boss.IsMiniboss then
            StageAPI.PlayBossAnimation(boss)

            local vanishingTwins = Isaac.FindByType(EntityType.ENTITY_FAMILIAR, FamiliarVariant.VANISHING_TWIN, -1, false, false)
            for _, twin in ipairs(vanishingTwins) do
                twin = twin:ToFamiliar()
                if twin.Coins > 0 and not boss.NoVanishingTwin then
                    if boss.VanishingTwinEntity then
                        twin.Coins = boss.VanishingTwinEntity.Type
                        twin.Keys = boss.VanishingTwinEntity.Variant
                    elseif boss.Entity then
                        twin.Coins = boss.Entity.Type
                        twin.Keys = boss.Entity.Variant
                    end
                end
            end
        else
            local text = StageAPI.SanitizeString(shared.Players[1]:GetName()) .. " VS " .. boss.Name

            local ret = StageAPI.CallCallbacks(Callbacks.PRE_PLAY_MINIBOSS_STREAK, true, currentRoom, boss, text)

            if ret ~= false then
                if ret then
                    text = ret
                end
                StageAPI.PlayTextStreak(text)
            end
        end
    end

    if not justGenerated then
        local customGridData = StageAPI.GetRoomCustomGrids()
        local customGrids = StageAPI.GetCustomGrids()
        local persistentIndicesAlreadySpawned = {}
        for _, grid in ipairs(customGrids) do
            persistentIndicesAlreadySpawned[grid.PersistentIndex] = true
        end

        for persistentIndex, customGrid in pairs(customGridData.Grids) do
            if not persistentIndicesAlreadySpawned[persistentIndex] then
                StageAPI.CustomGridEntity(persistentIndex, customGrid.Index, nil, true)
            end
        end
    end

    if StageAPI.ForcePlayerDoorSlot or StageAPI.ForcePlayerNewRoomPosition then
        local pos = StageAPI.ForcePlayerNewRoomPosition or shared.Room:GetClampedPosition(shared.Room:GetDoorSlotPosition(StageAPI.ForcePlayerDoorSlot), 16)
        for _, player in ipairs(shared.Players) do
            player.Position = pos
        end

        if StageAPI.ForcePlayerDoorSlot then
            shared.Level.EnterDoor = StageAPI.ForcePlayerDoorSlot
        end

        StageAPI.ForcePlayerDoorSlot = nil
        StageAPI.ForcePlayerNewRoomPosition = nil

        if REPENTOGON then
            shared.Room:GetCamera():SetFocusPosition(pos)
        end
    elseif currentRoom then
        local invalidEntrance
        local validDoors = {}
        for _, door in ipairs(currentRoom.Layout.Doors) do
            if door.Slot then
                if not door.Exists and shared.Level.EnterDoor == door.Slot then
                    invalidEntrance = true
                elseif door.Exists then
                    validDoors[#validDoors + 1] = door.Slot
                end
            end
        end

        if invalidEntrance and #validDoors > 0 and not currentRoom.Data.PreventDoorFix then
            local changeEntrance = validDoors[StageAPI.Random(1, #validDoors)]
            shared.Level.EnterDoor = changeEntrance
            for _, player in ipairs(shared.Players) do
                player.Position = shared.Room:GetClampedPosition(shared.Room:GetDoorSlotPosition(changeEntrance), 16)
            end
        end
    end

    StageAPI.TransitioningToExtraRoom = false
    StageAPI.DoingExtraRoomTransition = false

    local stageType = shared.Level:GetStageType()
    if not StageAPI.InNewStage() and stageType ~= StageType.STAGETYPE_REPENTANCE and stageType ~= StageType.STAGETYPE_REPENTANCE_B then
        local stage = shared.Level:GetStage()
        if stage == LevelStage.STAGE2_1 or stage == LevelStage.STAGE2_2 then
            if REPENTOGON then
                StageAPI.ChangeStageShadow("stageapi/floors/catacombs/overlays/", 5, 0.25, true)
            else
                StageAPI.ChangeStageShadow("stageapi/floors/catacombs/overlays_old/", 5)
            end
        elseif stage == LevelStage.STAGE3_1 or stage == LevelStage.STAGE3_2 then
            if REPENTOGON then
                StageAPI.ChangeStageShadow("stageapi/floors/necropolis/overlays/", 5, 0.25, true)
            else
                StageAPI.ChangeStageShadow("stageapi/floors/necropolis/overlays_old/", 5)
            end
        elseif stage == LevelStage.STAGE4_1 or stage == LevelStage.STAGE4_2 then
            if REPENTOGON then
                StageAPI.ChangeStageShadow("stageapi/floors/utero/overlays/", 5, 0.25, true)
            else
                StageAPI.ChangeStageShadow("stageapi/floors/utero/overlays_old/", 5)
            end
        end
    end

    local usingGfx
    if currentRoom and currentRoom.Data.RoomGfx then
        usingGfx = currentRoom.Data.RoomGfx
    elseif StageAPI.CurrentStage and StageAPI.CurrentStage.RoomGfx 
    and currentDimension ~= DIMENSION_DEATH_CERTIFICATE
    and not StageAPI.IsBlueWombEntranceRoom()
    then
        local rtype = StageAPI.GetCurrentRoomType()

        -- Handle Devil's crown room gfx
        if rtype == RoomType.ROOM_TREASURE
        and StageAPI.IsDevilsCrownRoom(shared.Level:GetCurrentRoomDesc()) then
            rtype = RoomType.ROOM_DEVIL
        end

        usingGfx = StageAPI.CurrentStage.RoomGfx[rtype]
    end

    -- Manual handling instead of CallCallbacksAccumulator needed as usingGfx
    -- is the second arg, won't change for backwards compat
    local callbacks = StageAPI.GetCallbacks(Callbacks.PRE_CHANGE_ROOM_GFX)
    for _, callback in ipairs(callbacks) do
        local success, ret = StageAPI.TryCallback(callback, currentRoom, usingGfx, false, currentDimension)
        if success and ret ~= nil then
            if type(ret) == "boolean" then
                usingGfx = nil
                break
            else
                usingGfx = ret
            end
        end
    end

    if usingGfx then
        local backdrop = StageAPI.ChangeRoomGfx(usingGfx)
        if currentRoom then
            currentRoom.Data.RoomGfx = usingGfx
            currentRoom.Data.RoomGfx.CurrentBackdrop = backdrop
        end
    end

    StageAPI.CallCallbacks(Callbacks.POST_CHANGE_ROOM_GFX, false, currentRoom, usingGfx, false, currentDimension)

    StageAPI.LastBackdropType = shared.Room:GetBackdropType()
    StageAPI.RoomRendered = false

    StageAPI.CallCallbacks(Callbacks.POST_STAGEAPI_NEW_ROOM, false, justGenerated)

    StageAPI.PreviousNewRoomStage = shared.Level:GetStage()
    StageAPI.PreviousNewRoomStageType = shared.Level:GetStageType()
    StageAPI.PotentialAscentData = {}
end)

function StageAPI.GetGridPosition(index, width)
    local x, y = StageAPI.GridToVector(index, width)
    y = y + 4
    x = x + 2
    return x * 40, y * 40
end


StageAPI.RoomEntitySpawnGridBlacklist = {
    [EntityType.ENTITY_STONEHEAD] = true,
    [EntityType.ENTITY_CONSTANT_STONE_SHOOTER] = true,
    [EntityType.ENTITY_STONE_EYE] = true,
    [EntityType.ENTITY_BRIMSTONE_HEAD] = true,
    [EntityType.ENTITY_GAPING_MAW] = true,
    [EntityType.ENTITY_BROKEN_GAPING_MAW] = true,
    [EntityType.ENTITY_QUAKE_GRIMACE] = true,
    [EntityType.ENTITY_BOMB_GRIMACE] = true
}

mod:AddCallback(ModCallbacks.MC_PRE_ROOM_ENTITY_SPAWN, function(_, t, v, s, index, seed)
    if StageAPI.ConsoleSpawningGrid then -- gridspawn command triggers MC_PRE_ROOM_ENTITY_SPAWN for some reason?
        return
    end

    if not StageAPI.EarlyNewRoomTriggered then
        StageAPI.EarlyNewRoomTriggered = true
        StageAPI.CallCallbacks(Callbacks.EARLY_NEW_ROOM, false)
    end

    local shouldOverride, forceOverride = StageAPI.ShouldOverrideRoom()

    if shouldOverride and (not StageAPI.RecentlyChangedLevel or forceOverride) and (t >= 1000 or StageAPI.RoomEntitySpawnGridBlacklist[t] or StageAPI.IsMetadataEntity(t, v)) and not StageAPI.ActiveTransitionToExtraRoom then
        local shouldReturn
        if shared.Room:IsFirstVisit() or StageAPI.GetMetadataEntity(t, v) or forceOverride then
            shouldReturn = true
        else
            local currentListIndex = StageAPI.GetCurrentRoomID()
            local roomGrids = StageAPI.GetTableIndexedByDimension(StageAPI.RoomGrids, true)
            if (roomGrids[currentListIndex] and not roomGrids[currentListIndex][index]) or StageAPI.RailGridTypes[t] then
                shouldReturn = true
            end
        end

        if shouldReturn then
            return {
                999,
                StageAPI.E.DeleteMeEffect.V,
                0
            }
        end
    end
end)

StageAPI.AddCallback("StageAPI", Callbacks.EARLY_NEW_ROOM, -1, function()
    --[[
        because EARLY_NEW_ROOM is unreliable, this doesn't work consistently
        but this is necessary to avoid camera bugs when loading extra rooms
        all extra rooms have an effect that will instantly delete itself
        placed in the room to ensure that this callback works when transitioning
        to them
    ]]
    if StageAPI.ForcePlayerDoorSlot or StageAPI.ForcePlayerNewRoomPosition then
        local pos = StageAPI.ForcePlayerNewRoomPosition or shared.Room:GetClampedPosition(shared.Room:GetDoorSlotPosition(StageAPI.ForcePlayerDoorSlot), 16)
        for _, player in ipairs(shared.Players) do
            player.Position = pos
        end

        if StageAPI.ForcePlayerDoorSlot then
            shared.Level.EnterDoor = StageAPI.ForcePlayerDoorSlot
        end
    end

    if not StageAPI.JustUsedD7 then
        for _, customGrid in ipairs(StageAPI.GetCustomGrids()) do
            customGrid:Unload()
        end
    end

    if StageAPI.InTestMode then
        StageAPI.RoomGrids = {}
        StageAPI.CustomGrids = {}
        StageAPI.LevelRooms = {}
    end

    if not StageAPI.TransitioningToExtraRoom and shared.Level:GetCurrentRoomIndex() == GridRooms.ROOM_DEBUG_IDX and shared.Room:IsFirstVisit() then
        -- When a new room is loaded into the debug (goto) slot, delete any pre-existing LevelRoom
        StageAPI.SetLevelRoom(nil, StageAPI.GetCurrentListIndex())
    end

    local roomDesc = shared.Level:GetCurrentRoomDesc()
    if roomDesc.OverrideData then
        -- Avoid overriding Greed rooms and such
        StageAPI.SetLevelRoom(nil, StageAPI.GetCurrentListIndex())
    elseif not StageAPI.ShouldOverrideRoom() then
        StageAPI.GenerateBaseRoom(roomDesc, true) --Dont run boss selection here, it runs when entering a new level anyway
    end
end)

---Handle devil's crown items
---@param roomDesc RoomDescriptor
---@return boolean
function StageAPI.IsDevilsCrownRoom(roomDesc)
    return roomDesc.Flags & RoomDescriptor.FLAG_DEVIL_TREASURE > 0
end

function StageAPI.GetDevilPrice(id)
    local devilPrice = shared.ItemConfig:GetCollectible(id).DevilPrice

    local playerHasRedHealth, allPlayersHaveRedHealth
    for _, player in ipairs(shared.Players) do
        if player:GetMaxHearts() > 0 then
            playerHasRedHealth = true
        else
            allPlayersHaveRedHealth = true
        end
    end

    allPlayersHaveRedHealth = not allPlayersHaveRedHealth

    if allPlayersHaveRedHealth or (playerHasRedHealth and StageAPI.Random(1, 2) == 1) then
        if devilPrice == 1 then
            return PickupPrice.PRICE_ONE_HEART
        else
            return PickupPrice.PRICE_TWO_HEARTS
        end
    else
        return PickupPrice.PRICE_THREE_SOULHEARTS
    end
end

---@param currentRoom LevelRoom
---@param isFirstLoad boolean
---@param isExtraRoom boolean
StageAPI.AddCallback("StageAPI", Callbacks.POST_ROOM_LOAD, 1, function(currentRoom, isFirstLoad, isExtraRoom)
    if isFirstLoad then
        local roomDesc = shared.Level:GetCurrentRoomDesc()
        local isDevilCrown = StageAPI.IsDevilsCrownRoom(roomDesc)

        local keeperBExists = false
        for _, player in ipairs(shared.Players) do
            if player:GetPlayerType() == PlayerType.PLAYER_KEEPER_B then
                keeperBExists = true
                break
            end
        end

        if isDevilCrown then
            local collectibles = Isaac.FindByType(EntityType.ENTITY_PICKUP, PickupVariant.PICKUP_COLLECTIBLE)
            for _, entity in ipairs(collectibles) do
                local pickup = entity:ToPickup()
                if keeperBExists then
                    pickup.Price = 15
                else
                    pickup.Price = StageAPI.GetDevilPrice(pickup.SubType)
                end
                pickup.AutoUpdatePrice = true
            end
        end
    end
end)

StageAPI.EarlyBossSelectRNG = RNG()

if REPENTOGON then
    mod:AddCallback(ModCallbacks.MC_PRE_BOSS_SELECT, function(_, bossID, bossPool, levelStage, stageType)
        local nextStage = StageAPI.NextStage
        if nextStage and nextStage.Bosses and nextStage.Bosses.DoEarlySelect then
            local doEarlySelect = true
            if nextStage.Bosses.DontEarlyReplaceBosses then
                for _, bossType in pairs(nextStage.Bosses.DontEarlyReplaceBosses) do
                    if bossType == bossID then
                        doEarlySelect = false
                        break
                    end
                end
            end

            if doEarlySelect then
                StageAPI.EarlyBossSelectRNG:SetSeed(shared.Game:GetSeeds():GetStageSeed(levelStage))
                local boss = StageAPI.SelectBoss(nextStage.Bosses, StageAPI.EarlyBossSelectRNG, nil, false, true)

                if boss then
                    StageAPI.EarlySelectedBoss = boss
                    local bossData = StageAPI.GetBossData(boss)
                    if bossData.LayoutBoss then
                        return bossData.LayoutBoss
                    else
                        return BossType.MONSTRO
                    end
                end
            end
        end
    end)
end

--#region Themed boss drops
if REPENTANCE_PLUS then

local function getBossDropPosition(idx, amount)
    local room = shared.Game:GetRoom()

    local NORMAL_IDX = 97

    local startPos
    if amount == 3 then
        if idx == 1 then
            startPos = room:GetGridPosition(95)
        elseif idx == 2 then
            startPos = room:GetGridPosition(NORMAL_IDX)
        else
            startPos = room:GetGridPosition(99)
        end
    elseif amount == 2 then
        if idx == 1 then
            startPos = room:GetGridPosition(96)
        else
            startPos = room:GetGridPosition(98)
        end
    else
        startPos = room:GetGridPosition(NORMAL_IDX)
    end

    return room:FindFreeTilePosition(startPos, 0)
end

local BOSS_ITEM_OPTIONS_IDX = 3
local repositionBossItems, bossItemsToPosition = false, 0
local customThemedDropToSpawn = {}
local skipRemainingDrops = false

-- Handle themed boss drops
---@param pickup EntityPickup
mod:AddCallback(ModCallbacks.MC_POST_PICKUP_UPDATE, function (_, pickup)
    -- Don't let this trigger on room enter, game continue, more than once, or for non trinkets/collectibles
    local room = shared.Game:GetRoom()
    local frame = room:GetFrameCount()
    local currentRoom = StageAPI.GetCurrentRoom()
    if (
        pickup.FrameCount ~= 1
        or room:GetFrameCount() == 0
        or (currentRoom and currentRoom.BossDropFrame > frame)
    ) then
        return
    end

    -- If we're currently in a StageAPI boss room
    if currentRoom and currentRoom.RoomType == RoomType.ROOM_BOSS and room:IsClear() then
        local data = pickup:GetData()
        if data.StageAPIDontCheckThemedDrop then
            return
        end

        -- Check to see if a stageapi themed drop should spawn
        local persistentData = currentRoom.PersistentData
        local bossId = persistentData.BossID


        if not skipRemainingDrops and (pickup.OptionsPickupIndex == BOSS_ITEM_OPTIONS_IDX or pickup.Variant == PickupVariant.PICKUP_TRINKET) then
            -- Check our room's subtype and get what the ORIGINAL themed drop will be (IF IT EXISTS)
            local level = shared.Game:GetLevel()
            local roomSub = level:GetCurrentRoomDesc().Data.Subtype
            if StageAPI.IsThemedBossDrop(pickup.Variant, pickup.SubType, roomSub) then
                -- Remove the poof
                for _, poof in ipairs(Isaac.FindByType(EntityType.ENTITY_EFFECT, EffectVariant.POOF01, 0)) do
                    if poof.Position:Distance(pickup.Position) < 20 then
                        poof:Remove()
                    end
                end

                -- Kill the item.
                pickup:Remove()

                -- Don't let other items get removed on the incredibly low chance there are two of the same item
                skipRemainingDrops = true

                -- Queue all drops to be positioned on the next frame
                repositionBossItems = true
            end

        end

        -- Only run this check once
        if bossId and currentRoom.BossDropFrame == -1 then
            local bossData = StageAPI.GetBossData(bossId)
            if bossData.ThemedItem or bossData.ThemedTrinket then
                -- Roll to see if we should spawn it
                local rng = RNG()
                rng:SetSeed(currentRoom.AwardSeed, 35)

                -- Check if stageapi should spawn a drop
                local DROP_CHANCE = 0.01
                if rng:RandomFloat() < DROP_CHANCE then
                    local dropToSpawn = bossData.ThemedItem or bossData.ThemedTrinket
                    local isTrinket = not bossData.ThemedItem
                    customThemedDropToSpawn = {dropToSpawn, isTrinket}

                    -- Mark all new pickups as an options pickup
                    for _, ent in ipairs(Isaac.FindByType(EntityType.ENTITY_PICKUP, PickupVariant.PICKUP_COLLECTIBLE)) do
                        if ent.FrameCount == 1 then
                            ent:ToPickup().OptionsPickupIndex = BOSS_ITEM_OPTIONS_IDX
                        end
                    end

                    -- Queue all drops to be positioned on the next frame
                    repositionBossItems = true
                end
            end

            -- We have our boss drop
            -- Set the boss drop frame and handle the item pedestal
            currentRoom.BossDropFrame = frame
        end

    end
end)

mod:AddCallback(ModCallbacks.MC_POST_UPDATE, function ()
    -- Reset this (happens after pickup updates are all done)
    skipRemainingDrops = false

    -- Spawn custom boss drops
    local toPosition = bossItemsToPosition
    local themedTrinket
    if #customThemedDropToSpawn > 0 then
        local dropToSpawn, isTrinket = table.unpack(customThemedDropToSpawn)
        if isTrinket then
            themedTrinket = Isaac.Spawn(EntityType.ENTITY_PICKUP, PickupVariant.PICKUP_TRINKET, dropToSpawn, Vector.Zero, Vector.Zero, nil)
        else
            local item = Isaac.Spawn(EntityType.ENTITY_PICKUP, PickupVariant.PICKUP_COLLECTIBLE, dropToSpawn, Vector.Zero, Vector.Zero, nil):ToPickup()
            item.OptionsPickupIndex = BOSS_ITEM_OPTIONS_IDX

            if StageAPI.TaintedKeeperExists() then
                item.ShopItemId = -1
                item.Price = 1
                item.AutoUpdatePrice = true
            end

            -- Mark it to not trigger the effect
            item:GetData().StageAPIDontCheckThemedDrop = true
        end

        customThemedDropToSpawn = {}
    end


    -- Reposition the items in the room
    if repositionBossItems then
        local collectibles = Isaac.FindByType(EntityType.ENTITY_PICKUP, PickupVariant.PICKUP_COLLECTIBLE)

        if themedTrinket then
            toPosition = toPosition + 1
        end

        -- Get the total amount to position
        for _, ent in ipairs(collectibles) do
            local pickup = ent:ToPickup()
            if pickup and pickup.OptionsPickupIndex == BOSS_ITEM_OPTIONS_IDX then
                toPosition = toPosition + 1

                -- Remove any poofs
                for _, poof in ipairs(Isaac.FindByType(EntityType.ENTITY_EFFECT, EffectVariant.POOF01, 0)) do
                    if poof.Position:Distance(pickup.Position) < 20 then
                        poof:Remove()
                    end
                end
            end
        end

        -- Position using total
        local index = 0
        for _, ent in ipairs(collectibles) do
            local pickup = ent:ToPickup()
            if pickup and pickup.OptionsPickupIndex == BOSS_ITEM_OPTIONS_IDX then
                index = index + 1

                local newPosition = getBossDropPosition(index, toPosition)
                ent.TargetPosition = newPosition

                -- Spawn new poofs
                Isaac.Spawn(EntityType.ENTITY_EFFECT, EffectVariant.POOF01, 0, newPosition, Vector.Zero, pickup)
            end
        end

        -- Also move trinket if necessary
        if themedTrinket then
            local newPosition = getBossDropPosition(toPosition, toPosition)
            themedTrinket.Position = newPosition

            -- Spawn new poofs
            Isaac.Spawn(EntityType.ENTITY_EFFECT, EffectVariant.POOF01, 0, newPosition, Vector.Zero, themedTrinket)
        end

        repositionBossItems = false
        bossItemsToPosition = 0
    end
end)

end

--#region MemberCard

local SECRET_SHOP_LADDER_VARIANT = 2
local MEMBER_CARD_DEFAULT_INDEX = 25

---@param entityInfo SpawnList.EntityInfo
---@param entityList SpawnList.EntityInfo[]
---@param index integer
---@param doGrids boolean
---@param doPersistentOnly boolean
---@param doAutoPersistent boolean
---@param avoidSpawning boolean
---@param persistenceData table
---@param shouldSpawnEntity boolean
StageAPI.AddCallback("StageAPI", Callbacks.PRE_SPAWN_ENTITY, 1, function(entityInfo, entityList, index, doGrids, doPersistentOnly, doAutoPersistent, avoidSpawning, persistenceData, shouldSpawnEntity)
    -- Do not spawn slot machines in secret shops

    local roomType = shared.Room:GetType()

    if roomType == RoomType.ROOM_SHOP
    and shared.Level:GetCurrentRoomDesc().GridIndex == GridRooms.ROOM_SECRET_SHOP_IDX
    and entityInfo.Data.Type == EntityType.ENTITY_SLOT
    then
        return false
    end
end)


-- Spawn member card shop trapdoor
-- Wait after room load so it doesn't go under grids spawned in room loading
-- Assumes it was cleared by ClearRoomLayout to be able to spawn it in a separate
-- position if the metaentity was set
-- Also spawn ladder which would be cleared by stageapi otherwise
---@param currentRoom LevelRoom
---@param isFirstLoad boolean
---@param isExtraRoom boolean
StageAPI.AddCallback("StageAPI", Callbacks.POST_ROOM_LOAD, 1, function(currentRoom, isFirstLoad, isExtraRoom)
    -- secret shop: base room type must be shop
    -- spawning trapdoor: stageapi room type must be shop, so custom rooms work too

    local roomDesc = shared.Level:GetCurrentRoomDesc()
    local isSecretShop = roomDesc.GridIndex == GridRooms.ROOM_SECRET_SHOP_IDX 
        and not StageAPI.InExtraRoom()
        and shared.Room:GetType() == RoomType.ROOM_SHOP

    if isSecretShop or currentRoom:GetType() == RoomType.ROOM_SHOP then
        if isFirstLoad then

            local hasMemberCard = false

            for _, player in ipairs(shared.Players) do
                if player:HasCollectible(CollectibleType.COLLECTIBLE_MEMBER_CARD) then
                    hasMemberCard = true
                    break
                end
            end

            local pos

            if isSecretShop
            or hasMemberCard then
                local index
                local positionMeta = currentRoom.Metadata:Search { Name = "Member Card Trapdoor Position" }[1]
                if positionMeta then
                    index = positionMeta.Index
                else
                    -- use normal member card position unless explicitly specified by meta entity
                    index = MEMBER_CARD_DEFAULT_INDEX --StageAPI.FindFreeIndex(MEMBER_CARD_DEFAULT_INDEX)
                end

                pos = shared.Room:GetGridPosition(index)
            end

            if isSecretShop then
                -- Spawn exit ladder

                Isaac.Spawn(EntityType.ENTITY_EFFECT, EffectVariant.TALL_LADDER, 0, pos, Vector.Zero, nil)

                for _, player in ipairs(shared.Players) do
                    player.Position = pos
                end
            elseif hasMemberCard then
                -- Can't use vanilla TrySpawnSecretShop function 
                -- or FindFreeTile as it seemingly ignores spawned slot
                -- machines and such
                Isaac.GridSpawn(GridEntityType.GRID_STAIRS, SECRET_SHOP_LADDER_VARIANT, pos)
            end

            if pos then
                currentRoom.PersistentData.MemberCardIndex = shared.Room:GetGridIndex(pos)
            end
        elseif currentRoom.PersistentData.MemberCardIndex then
            -- Check if a trapdoor/ladder was spawned in default vanilla position
            -- and move it

            local checkIndex = currentRoom.PersistentData.MemberCardIndex

            if checkIndex == MEMBER_CARD_DEFAULT_INDEX then
                -- No need to do anything, vanilla handles it
                return
            end

            if isSecretShop then
                local ladders = Isaac.FindByType(EntityType.ENTITY_EFFECT, EffectVariant.TALL_LADDER)
                local found = false
                for _, ladder in ipairs(ladders) do
                    local idx = shared.Room:GetGridIndex(ladder.Position)
                    if idx == checkIndex then
                        found = true
                    elseif idx == MEMBER_CARD_DEFAULT_INDEX then
                        ladder:Remove()
                    end
                end

                if not found then
                    Isaac.Spawn(
                        EntityType.ENTITY_EFFECT, EffectVariant.TALL_LADDER, 0, 
                        shared.Room:GetGridPosition(checkIndex), Vector.Zero, 
                        nil
                    )
                end

                for _, player in ipairs(shared.Players) do
                    player.Position = shared.Room:GetGridPosition(checkIndex)
                end
            else
                local gridEntity = shared.Room:GetGridEntity(MEMBER_CARD_DEFAULT_INDEX)
                if gridEntity 
                and gridEntity:GetType() == GridEntityType.GRID_STAIRS
                and gridEntity:GetVariant() == SECRET_SHOP_LADDER_VARIANT
                then
                    shared.Room:RemoveGridEntity(MEMBER_CARD_DEFAULT_INDEX, 0, false)
                end
            end
        end
    end
end)

--#endregion

function StageAPI.IsFinalFloor() --Is this a floor which should avoid sending the player to the "next" floor?
    local stage = shared.Level:GetStage()
    if shared.Game:IsGreedMode() then
        return stage >= LevelStage.STAGE7_GREED
    else
        if stage >= LevelStage.STAGE6 then
            return true
        else
            stageType = shared.Level:GetStageType()
            if stage == LevelStage.STAGE4_2 and (stageType == StageType.STAGETYPE_REPENTANCE or stageType == StageType.STAGETYPE_REPENTANCE_B) then
                return true
            end
        end
    end
end

function StageAPI.GenesisSafetyCheck() --Ensures Genesis cannot softlock, also makes it send the player back to the starting room on custom stages (for now)
    if shared.Level:GetCurrentRoomIndex() == GridRooms.ROOM_GENESIS_IDX then
        local isExitMissing = true
        if Isaac.CountEntities(nil, EntityType.ENTITY_EFFECT, EffectVariant.HEAVEN_LIGHT_DOOR, 0) > 0 then
            isExitMissing = false
        else
            for i = 0, shared.Room:GetGridSize() do
                local grid = shared.Room:GetGridEntity(i)
                if grid and grid:GetType() == GridEntityType.GRID_STAIRS and grid:GetVariant() == 3 then
                    isExitMissing = false
                    break
                end
            end
        end

        if isExitMissing or StageAPI.CurrentStage then
            if StageAPI.CurrentStage then
                for _, lightDoor in pairs(Isaac.FindByType(EntityType.ENTITY_EFFECT, EffectVariant.HEAVEN_LIGHT_DOOR)) do
                    lightDoor.Visible = false
                    lightDoor:Remove()
                end
            end
            if StageAPI.IsFinalFloor() or StageAPI.CurrentStage then
                Isaac.GridSpawn(GridEntityType.GRID_STAIRS, 3, shared.Room:GetCenterPos(), true)
            else
                Isaac.Spawn(EntityType.ENTITY_EFFECT, EffectVariant.HEAVEN_LIGHT_DOOR, 0, shared.Room:GetCenterPos(), Vector.Zero, npc)
            end
        end
    end
end

--Prevent Forget Me Now dice room floors from appearing in custom stages
StageAPI.DiceFloorRerollRNG = RNG()
StageAPI.DiceFloorRerollSubTypes = {0,1,2,3,5}

mod:AddCallback(ModCallbacks.MC_PRE_ENTITY_SPAWN, function(_, id, variant, subtype, position, velocity, spawner, seed)
    if id == EntityType.ENTITY_EFFECT and variant == EffectVariant.DICE_FLOOR and subtype == 4 then
        StageAPI.DiceFloorRerollRNG:SetSeed(seed, 35)
        local newSubType = StageAPI.DiceFloorRerollSubTypes[StageAPI.DiceFloorRerollRNG:RandomInt(#StageAPI.DiceFloorRerollSubTypes) + 1]
        return {id, variant, newSubType, seed}
    end
end)

StageAPI.IsGameOver = false
mod:AddCallback(ModCallbacks.MC_POST_GAME_END, function(_, isGameOver)
    if isGameOver then
        StageAPI.IsGameOver = true
        if StageAPI.OverrodeMusic then
            shared.Music:Play(Music.MUSIC_GAME_OVER, Options.MusicVolume) --Fix game over theme not playing if music was/is being overriden by callback
        end
    end
end)

StageAPI.OverrodeMusic = false
if REPENTOGON then
    local function IsInMainMenu()
        return MenuManager.IsActive() or Isaac.GetFrameCount() <= 1
    end

    mod:AddPriorityCallback(ModCallbacks.MC_PRE_MUSIC_PLAY, CallbackPriority.IMPORTANT, function(_, musicID, volume, isFade)
        if not (IsInMainMenu() or StageAPI.IsGameOver) then
            local musicRoom = StageAPI.GetCurrentRoom()

            if StageAPI.DoingExtraRoomTransition
            and not StageAPI.TransitioningToExtraRoom 
            and StageAPI.PreviousExtraRoomData.RoomID
            then
                local levelMap = StageAPI.LevelMaps[StageAPI.PreviousExtraRoomData.MapID]
                local roomId = levelMap:GetRoomData(StageAPI.PreviousExtraRoomData.RoomID).RoomID
                musicRoom = StageAPI.GetLevelRoom(roomId, StageAPI.PreviousExtraRoomData.MapID)
            end

            local customMusicID
            if musicRoom then
                customMusicID = musicRoom:GetPlayingMusic()
            end
            if not customMusicID then
                if StageAPI.CurrentStage and StageAPI.CurrentStage.GetPlayingMusic then
                    customMusicID = StageAPI.CurrentStage:GetPlayingMusic(musicID)
                end
            end
            if customMusicID and musicID ~= customMusicID and musicID < Music.NUM_MUSIC then --Don't override non-vanilla music
                StageAPI.OverrodeMusic = true
                if shared.Music:GetCurrentMusicID() == customMusicID then
                    return false
                else
                    return customMusicID
                end
            end
        end
        StageAPI.OverrodeMusic = false
    end)
end