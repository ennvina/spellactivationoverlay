local AddonName, SAO = ...
local Module = "mage"

-- Optimize frequent calls
local CombatLogGetCurrentEventInfo = CombatLogGetCurrentEventInfo
local UnitCanAttack = UnitCanAttack
local UnitDebuff = UnitDebuff
local UnitExists = UnitExists
local UnitGUID = UnitGUID
local UnitHealth = UnitHealth

local clearcastingVariants; -- Lazy init in lazyCreateClearcastingVariants()
local isCompatibleWithClearcasting = not SAO.IsProject(SAO.FOREVER + SAO.RETAIL);

local isCompatibleWithFrozen = not SAO.IsProject(SAO.FOREVER + SAO.RETAIL);

local isCompatibleWithCustomHotStreak = not SAO.IsProject(SAO.FOREVER + SAO.RETAIL + SAO.MOP);

local arcaneExplosion = 1449;
local arcaneMissiles = 5143;
local fireball = 133;
local fireBlast = 2136;
local flamestrike = 2120;
local frostfireBolt = 44614;
local frostfireBoltSoD = 401502;
local infernoBlast = 108853; -- Replaces Fire Blast in Mists of Pandaria
local spellfrostBoltSoD = 412532;
local pyroblast = 11366; -- Pyroblast, the base Pyro spell
local pyroblastBang = 92315; -- Pyroblast!, a specific spell for instant Pyro introduced in Cataclysm

local hotStreakSpellID = 48108;
local heatingUpSpellID = 48107; -- Does not exist in WoW Classic until MoP
local hotStreakHeatingUpSpellID = hotStreakSpellID+heatingUpSpellID; -- Made up entirely, does not even exist in Retail
local improvedHotStreakSpellID = 44446; -- Cataclysm talent that trigger Heating Up
local hotStreakSoDSpellID = 400625;
-- Do not define a 'heatingUpSoDSpellID' nor a 'hotStreakHeatingUpSoDSpellID'
-- This would not matter because they are made-up spell IDs

-- Because the Heating Up buff does not exist in Wrath of the Lich King nor Classic Era
-- We try to guess when the mage should virtually get this buff
local HotStreakHandler = {}

-- Initialize constants
HotStreakHandler.init = function(self, talentName)
    local fire_blast_ids = { 2136, 2137, 2138, 8412, 8413, 10197, 10199, 27078, 27079, 42872, 42873 }
    local fire_blast_sod_ids = { 400618, 400619, 400616, 400620, 400621, 400622, 400623 } -- Improved by Overheat rune
    local fireball_ids = { 133, 143, 145, 3140, 8400, 8401, 8402, 10148, 10149, 10150, 10151, 25306, 27070, 38692, 42832, 42833 }
    local frostfire_bolt_ids = { frostfireBolt, 47610 }
    local frostfire_bolt_sod_ids = { 401502 }
    -- local living_bomb_ids = { 44457, 55359, 55360 } this is the DOT effect, which we do NOT want
    local living_bomb_ids = { 44461, 55361, 55362 }
    -- local living_bomb_sod_ids = { 400613 } this is the DOT effect, which we do NOT want
    local living_bomb_sod_ids = { 401731 }
    local scorch_ids = { 2948, 8444, 8445, 8446, 10205, 10206, 10207, 27073, 27074, 42858, 42859 }
    local pyroblast_cata_ids = { pyroblast }
    local balefire_bolt_sod_ids = { 428878 }

    self.spells = {}
    local function addSpellPack(spellPack, project)
        if project and not SAO.IsProject(project) then
            return;
        end
        for _, spellID in pairs(spellPack) do
            self.spells[spellID] = true;
        end
    end
    addSpellPack(fire_blast_ids);
    addSpellPack(fire_blast_sod_ids, SAO.SOD);
    addSpellPack(fireball_ids);
    addSpellPack(frostfire_bolt_ids);
    addSpellPack(frostfire_bolt_sod_ids, SAO.SOD);
    addSpellPack(scorch_ids);
    addSpellPack(pyroblast_cata_ids, SAO.CATA);
    addSpellPack(living_bomb_ids, SAO.WRATH);
    addSpellPack(living_bomb_sod_ids, SAO.SOD);
    addSpellPack(balefire_bolt_sod_ids, SAO.SOD);

    local _, _, tab, index = SAO:GetTalentByName(talentName);
    if (tab and index) then
        self.talent = { tab, index }
    end

    -- There are 4 states possible: cold, heating_up, hot_streak and hot_streak_heating_up
    -- The state always starts as cold
    self.state = 'cold';
    -- There is a known issue when the player disconnects with the virtual "Heating Up" buff, then reconnects
    -- Ideally, we'd keep track of the virtual buff, but it's really hard to do, and sometimes not even possible
    -- It's best not to over-design something to try to fix fringe cases, so we simply accept this limitation

    -- Hot Streak can be banked or not
    -- Banking means there was a Heating Up proc on a previous spec, then the mage changed spec and lost the talent
    -- When the mage gets back the Hot Streak talent, the state comes back immediately to heating_up if it was banked
    -- Always start as not banked, for the same reason the state always starts as cold
    self.banked = false;
end

HotStreakHandler.isSpellTracked = function(self, spellID)
    return self.spells[spellID];
end

HotStreakHandler.hasHotStreakTalent = function(self)
    if (SAO.IsSoD()) then
        -- Not really a 'talent' but in Season of Discovery, hot streak comes from a rune
        return C_Engraving and C_Engraving.IsRuneEquipped(48202);
    end

    -- Talent information could not be retrieved for Hot Streak
    if (not self.talent) then
        return false;
    end

    -- Talent information must include at least one point in Hot Streak
    -- This may not be accurate, but it's almost impossible to do better
    -- Not to mention, almost no one will play with only 1 or 2 points
    local rank = SAO:GetNbTalentPoints(self.talent[1], self.talent[2]);
    return rank > 0;
end

local function activateHeatingUp(self, spellID)
    -- Heating Up uses the Hot Streak texture, but scaled at 50%
    self:ActivateOverlay(0, spellID, self.TexName["hot_streak"], "Left + Right (Flipped)", 0.5, 255, 255, 255, 255, false, nil, nil, true);
end

local function deactivateHeatingUp(self, spellID)
    self:DeactivateOverlay(spellID);
end

local function hotStreakCLEU(self, ...)
    local timestamp, event, _, sourceGUID, sourceName, sourceFlags, sourceRaidFlags, destGUID, destName, destFlags, destRaidFlags = CombatLogGetCurrentEventInfo() -- For all events

    -- Special case: if player dies, we assumed the "Heating Up" virtual buff was lost
    -- However, data suggest that Heating Up is *not* lost on death, invalidating the code below
    -- The code is kept commented instead of removed, because Blizzard may change this behaviour
    --if (event == "UNIT_DIED" and destGUID == UnitGUID("player")) then
    --    if (HotStreakHandler.state == 'heating_up') then
    --        deactivateHeatingUp(self, heatingUpSpellID);
    --    elseif (HotStreakHandler.state == 'hot_streak_heating_up') then
    --        deactivateHeatingUp(self, hotStreakHeatingUpSpellID);
    --    end
    --    HotStreakHandler.state = 'cold';
    --    HotStreakHandler.banked = false;
    --
    --    return;
    --end

    -- Accept only certain events, and only when done by the player
    if (event ~= "SPELL_DAMAGE"
    and event ~= "SPELL_AURA_APPLIED"
    and event ~= "SPELL_AURA_REFRESH"
    and event ~= "SPELL_AURA_REMOVED") then return end
    if (sourceGUID ~= UnitGUID("player")) then return end

    local spellID, spellName, spellSchool = select(12, CombatLogGetCurrentEventInfo()) -- For SPELL_*

    -- If Hot Streak buff was acquired or lost, we have our immediate answer
    -- We assume there is no third charge i.e., if a crit occurs under Hot Streak buff, there is no hidden Heating Up
    if (event == "SPELL_AURA_APPLIED") then
        if (spellID == hotStreakSpellID or spellID == hotStreakSoDSpellID) then
            deactivateHeatingUp(self, heatingUpSpellID);
            HotStreakHandler.state = 'hot_streak';
        end
        return;
    elseif (event == "SPELL_AURA_REFRESH") then
        if (spellID == hotStreakSpellID or spellID == hotStreakSoDSpellID) then
            deactivateHeatingUp(self, hotStreakHeatingUpSpellID);
            HotStreakHandler.state = 'hot_streak';
        end
        return;
    elseif (event == "SPELL_AURA_REMOVED") then
        if (spellID == hotStreakSpellID or spellID == hotStreakSoDSpellID) then
            if (HotStreakHandler.state == 'hot_streak_heating_up') then
                deactivateHeatingUp(self, hotStreakHeatingUpSpellID);
                activateHeatingUp(self, heatingUpSpellID);
                HotStreakHandler.state = 'heating_up';
            else
                HotStreakHandler.state = 'cold';
            end
        end
        return;
    end

    -- The rest of the code is dedicated to try to catch the Heating Up buff, or if the buff is lost.

    -- Must have the Hot Streak talent to go on
    if (not HotStreakHandler:hasHotStreakTalent()) then return end

    -- Spell must be match a known spell ID that can proc Hot Streak
    if (not HotStreakHandler:isSpellTracked(spellID)) then return end

    local amount, overkill, school, resisted, blocked, absorbed, critical, glancing, crushing, isOffHand = select(15, CombatLogGetCurrentEventInfo()); -- For SPELL_DAMAGE*

    if (HotStreakHandler.state == 'cold') then
        if (critical) then
            -- A crit while cold => Heating Up!
            HotStreakHandler.state = 'heating_up';
            activateHeatingUp(self, heatingUpSpellID);
        end
    elseif (HotStreakHandler.state == 'heating_up') then
        if (not critical) then
            -- No crit while Heating Up => cooling down
            HotStreakHandler.state = 'cold';
            deactivateHeatingUp(self, heatingUpSpellID);
        -- else
            -- We could put the state to 'hot_streak' here, but the truth is, we don't know for sure if it's accurate
            -- Either way, if the Hot Streak buff is deserved, we'll know soon enough with a "SPELL_AURA_APPLIED"
        end
    elseif (HotStreakHandler.state == 'hot_streak') then
        if (critical) then
            -- If crit during a Hot Streak, store this 'charge' to eventually restore it when Pyroblast is cast
            -- This is called "hot streaking heating up", which means Hot Streak has a pending Heating Up effect
            HotStreakHandler.state = 'hot_streak_heating_up';
            activateHeatingUp(self, hotStreakHeatingUpSpellID);
            -- Please note this works only because we are fairly certain that SPELL_AURA_APPLIED of a Hot Streak
            -- always occur *after* the critical effect of the spell which triggered it.
            -- Should it be the other way around (SPELL_AURA_APPLIED before SPELL_DAMAGE, or worse, random order)
            -- we would be in big trouble to know whether the crit is piling up before or after a Hot Streak.
        end
    elseif (HotStreakHandler.state == 'hot_streak_heating_up') then
        if (not critical) then
            -- If Hot Streak had a pending Heating Up effect but a spell did not crit afterwards, the pending Heating Up is lost
            HotStreakHandler.state = 'hot_streak';
            deactivateHeatingUp(self, hotStreakHeatingUpSpellID);
        end
    else
        SAO:Debug(Module, "Unknown HotStreakHandler state");
    end
end

local function recheckTalents(self)
    local hasHotStreakTalent = HotStreakHandler:hasHotStreakTalent();
    if not hasHotStreakTalent and HotStreakHandler.state == 'heating_up' then
        -- Just lost the Hot Streak talent, and a Heating Up proc is there: bank it
        HotStreakHandler.state = 'cold';
        HotStreakHandler.banked = true;
        deactivateHeatingUp(self, heatingUpSpellID);
    elseif not hasHotStreakTalent and HotStreakHandler.state == 'hot_streak_heating_up' then
        -- Just lost the Hot Streak talent, and a the double Heating Up + Hot Streak proc is there: bank Heating Up
        HotStreakHandler.state = 'hot_streak';
        HotStreakHandler.banked = true;
        deactivateHeatingUp(self, hotStreakHeatingUpSpellID);
    elseif hasHotStreakTalent and HotStreakHandler.banked then
        -- Just gained the Hot Streak talent, and a Heating Up proc was banked: 'unbank' it
        -- Note: we don't ever go back to hot_streak_heating_up because we assume the mage cannot swap specs twice before Hot Streak fades
        HotStreakHandler.state = 'heating_up';
        HotStreakHandler.banked = false;
        activateHeatingUp(self, heatingUpSpellID);
    end
end


-- Detect if the target is Frozen
local FrozenHandler = {
    -- Constants
    frostbite = { 12494 },
    frost_nova = { 122, 865, 6131, 10230, 27088, 42917 },
    freezing_trap = { 3355, 14308, 14309 }, -- from Hunters
    freeze = { 33395 }, -- from Frost Elemental
    shattered_barrier = { 55080 },
    ice_lance = { 30455, 42913, 42914 },
    ice_lance_sod = { 400640 }, -- Season of Discovery
    deep_freeze = { 44572 }, -- Deep Freeze is both a debuff for 'Frozen' Spell Alert and its own Glowing Button
    deep_freeze_sod = { 428739 }, -- Season of Discovery
    hungering_cold = { 49203 }, -- from Death Knights
    improved_cone_of_cold = { 83301, 83302 },
    ring_of_frost = { 82691 },

    freezeID = 5276, -- Not really a 'Frozen' spell ID, but the name should help players identify the intent
    freezeTalent = 5276,
    fakeSpellID = 5276+1000000, -- For option testing

    saoTexture = "frozen_fingers",
    saoPosition = SAO.IsCata() and "Top" or "Top (CW)", -- Re-orient in Cataclysm because former effect had different orientation
    saoScaleFactor = SAO.IsProject(SAO.FOREVER + SAO.ERA + SAO.TBC) and 1 or 0.75, -- Scaling down on Wrath and Cataclysm because of conflict

    -- Constants that will be initialized at init()
    allSpellIDs = {},
    allSpellNames = {},

    -- Variables
    initialized = false,

    freezable = false,
    frozen = false,

    saoActive = nil,
    gabIceLinceActive = nil,
    gabDeepFreezeActive = nil,

    -- Methods
    init = function(self)
        self:addSpellIDCandidates(self.frostbite);
        self:addSpellIDCandidates(self.frost_nova);
        self:addSpellIDCandidates(self.freezing_trap);
        self:addSpellIDCandidates(self.freeze);
        self:addSpellIDCandidates(self.shattered_barrier);
        self:addSpellIDCandidates(self.deep_freeze);
        self:addSpellIDCandidates(self.deep_freeze_sod);
        self:addSpellIDCandidates(self.hungering_cold);
        self:addSpellIDCandidates(self.improved_cone_of_cold);
        self:addSpellIDCandidates(self.ring_of_frost);

        self.freezable = self:isTargetFreezable();
        if (self.freezable and self:isTargetFrozen()) then
            self.frozen = true;
            self:activate();
        end

        if SAO.IsProject(SAO.ERA + SAO.TBC + SAO.WRATH) then
            -- Up until Wrath, players could have several versions of the same spell
            -- So we need to register spells based on their names, not their IDs
            SAO:RegisterGlowIDs({
                SAO:GetSpellName(self.ice_lance[1]),
                SAO:GetSpellName(self.ice_lance_sod[1]),
                SAO:GetSpellName(self.deep_freeze[1]),
                SAO:GetSpellName(self.deep_freeze_sod[1]),
            });
        else
            --assertsafe(SAO.IsProject(SAO.CATA_AND_ONWARD))
            -- Starting from Cataclysm, the spell ID is enough to identify the spell
            SAO:RegisterGlowIDs({
                self.ice_lance[1],
                self.ice_lance_sod[1],
                self.deep_freeze[1],
                self.deep_freeze_sod[1],
            });
        end

        self.initialized = true;
    end,

    addSpellIDCandidates = function(self, ids)
        for _, id in pairs(ids) do
            local name = SAO:GetSpellName(id);
            if name then
                self.allSpellIDs[id] = true;
                self.allSpellNames[name] = true;
            end
        end
    end,

    cleu = function(self)
        local _, event, _, _, _, _, _, destGUID = CombatLogGetCurrentEventInfo()

        -- Event must relate to the player's target
        if (not destGUID) or (destGUID ~= UnitGUID("target")) then return end

        -- Event must be about spell auras
        if (event:sub(0,11) ~= "SPELL_AURA_") then return end

        if not self:isTargetFreezable() then
            self.freezable = false;
            self:setFrozen(false);
            return;
        end

        local spellID, spellName = select(12, CombatLogGetCurrentEventInfo());

        if (self.allSpellIDs[spellID]) then
            -- The current event info is related to a spell that can trigger the Frozen effect
            if (event == "SPELL_AURA_APPLIED" or event == "SPELL_AURA_REFRESH") then
                self.freezable = true;
                self:setFrozen(true);
            elseif (event == "SPELL_AURA_REMOVED") then
                self.freezable = true;
                self:setFrozen(self:isTargetFrozen()); -- Must call isTargetFrozen() in case another spell is freezing
            end
        elseif (spellID == 0 and spellName and self.allSpellNames[spellName]) then
            -- Special case for Classic Era: check spell name instead of spell ID (regression since HC patch)
            self.freezable = true;
            self:setFrozen(self:isTargetFrozen()); -- Must call isTargetFrozen() to make sure spell *ID* is correct
        end
    end,

    isTargetFreezable = function(self)
        return UnitExists("target") and UnitCanAttack("player", "target") and UnitHealth("target") ~= 0;
    end,

    isTargetFrozen = function(self)
        -- Test debuffs on target with following code
        -- /run for i=1,40 do a,_,_,_,_,_,_,_,_,b=UnitDebuff("target",i) if a then print(i,a,b) end end
        for i = 1,200 do -- 200 is a security to prevent infinite loops
            local name, _, _, _, _, _, _, _, _, id = UnitDebuff("target", i);
            if not name then
                return false;
            end
            if self.allSpellIDs[id] then
                return true;
            end
        end
    end,

    longestFrozenTime = function(self)
        local longestTime, durationOfLongestTime = 0, 0;
        for i = 1,200 do -- 200 is a security to prevent infinite loops
            local name, _, _, _, duration, expirationTime, _, _, _, id = UnitDebuff("target", i);
            if not name then
                break;
            end
            if self.allSpellIDs[id] and expirationTime > longestTime then
                longestTime = expirationTime;
                durationOfLongestTime = duration;
            end
        end
        local startTime, endTime = longestTime-durationOfLongestTime, longestTime;
        return startTime, endTime;
    end,

    getEndTime = function(self)
        if not SAO.Frame.useTimer then
            return; -- Return nil if there is no timer effect, to save CPU
        end

        local startTime, endTime = self:longestFrozenTime();
        return { startTime = startTime, endTime = endTime }
    end,

    retarget = function(self, ...)
        if (self.freezable ~= self:isTargetFreezable()) then
            self.freezable = not self.freezable;
        end
        self:setFrozen(self.freezable and self:isTargetFrozen());
    end,

    checkTargetHealth = function(self)
        if (self.freezable ~= self:isTargetFreezable()) then
            self.freezable = not self.freezable;
            -- Check isTargetFrozen() only when 'freezable' changes, to avoid unnecessary computations
            self:setFrozen(self.freezable and self:isTargetFrozen());
        end
    end,

    setFrozen = function(self, frozen)
        if frozen and not self.frozen then
            self.frozen = true;
            self:activate();
        elseif not frozen and self.frozen then
            self.frozen = false;
            self:deactivate();
        elseif frozen and self.frozen then
            self:reactivate();
        end
    end,

    activate = function(self)
        -- SAO
        local saoOption = SAO:GetOverlayOptions(self.freezeID);
        local hasSAO = not saoOption or type(saoOption[0]) == "nil" or saoOption[0];
        if (hasSAO) then
            local endTime = self:getEndTime();
            SAO:ActivateOverlay(0, self.freezeID, SAO.TexName[self.saoTexture], self.saoPosition, self.saoScaleFactor, 255, 255, 255, 255, false, nil, endTime);
        end

        -- GABs
        local gabOption = SAO:GetGlowingOptions(self.freezeID);
        local iceLance = self.ice_lance[1];
        local hasIceLanceGAB = not gabOption or type(gabOption[iceLance]) == "nil" or gabOption[iceLance];
        if (hasIceLanceGAB) then
            SAO:AddGlow(iceLance, self.ice_lance); -- First arg is option ID, second arg is spell ID list
        end
        local iceLanceSoD = self.ice_lance_sod[1];
        local hasIceLanceSoDGAB = not gabOption or type(gabOption[iceLanceSoD]) == "nil" or gabOption[iceLanceSoD];
        if (hasIceLanceSoDGAB) then
            SAO:AddGlow(iceLanceSoD, self.ice_lance_sod); -- First arg is option ID, second arg is spell ID list
        end
        local deepFreeze = self.deep_freeze[1];
        local hasDeepFreezeGAB = not gabOption or type(gabOption[deepFreeze]) == "nil" or gabOption[deepFreeze];
        if (hasDeepFreezeGAB) then
            SAO:AddGlow(deepFreeze, self.deep_freeze); -- First arg is option ID, second arg is spell ID list
        end
        local deepFreezeSoD = self.deep_freeze_sod[1];
        local hasDeepFreezeSoDGAB = not gabOption or type(gabOption[deepFreezeSoD]) == "nil" or gabOption[deepFreezeSoD];
        if (hasDeepFreezeSoDGAB) then
            SAO:AddGlow(deepFreezeSoD, self.deep_freeze_sod); -- First arg is option ID, second arg is spell ID list
        end
    end,

    deactivate = function(self)
        -- SAO
        SAO:DeactivateOverlay(self.freezeID);

        -- GAB
        SAO:RemoveGlow(self.ice_lance[1]);
        SAO:RemoveGlow(self.ice_lance_sod[1]);
        SAO:RemoveGlow(self.deep_freeze[1]);
        SAO:RemoveGlow(self.deep_freeze_sod[1]);
    end,

    reactivate = function(self)
        -- SAO
        local saoOption = SAO:GetOverlayOptions(self.freezeID);
        local hasSAO = not saoOption or type(saoOption[0]) == "nil" or saoOption[0];
        if (hasSAO) then
            local endTime = self:getEndTime();
            SAO:RefreshOverlayTimer(self.freezeID, endTime);
        end
    end,
}

local function customLogin(self, ...)
    -- Must initialize class on PLAYER_LOGIN instead of registerClass
    -- Because we need the talent tree, which is not always available right off the bat
    if isCompatibleWithCustomHotStreak then
        local hotStreakSpellName;
        if SAO.IsSoD() then
            hotStreakSpellName = self:GetSpellName(hotStreakSoDSpellID);
        elseif SAO.IsCata() then
            hotStreakSpellName = self:GetSpellName(improvedHotStreakSpellID);
        else
            hotStreakSpellName = self:GetSpellName(hotStreakSpellID);
        end
        if (hotStreakSpellName) then
            HotStreakHandler:init(hotStreakSpellName);
        end
    end

    if isCompatibleWithFrozen then
        if not FrozenHandler.initialized then
            FrozenHandler:init();
        end
    end
end

local function customCLEU(self, ...)
    if isCompatibleWithCustomHotStreak then
        hotStreakCLEU(self, ...);
    end
    if FrozenHandler.initialized then
        FrozenHandler:cleu();
    end
end

local function retarget(self, ...)
    if FrozenHandler.initialized then
        FrozenHandler:retarget(...);
    end
end

local function unitHealth(self, unitID)
    if FrozenHandler.initialized and unitID == "target" then
        FrozenHandler:checkTargetHealth();
    end
end

local function unitHealthFrequent(self, unitID)
    if self:IsResponsiveMode() then
        unitHealth(self, unitID);
    end
end

local function lazyCreateClearcastingVariants(self)
    if clearcastingVariants then
        return;
    end

    if self.IsProject(SAO.MOP_AND_ONWARD) then
        -- Clearcasting stopped existing since Mists of Pandaria
        return;
    end

    local spellID = 12536;

    local textureVariant1 = "genericarc_05";
    local textureVariant2 = "genericarc_02";

    local weakText = PET_BATTLE_COMBAT_LOG_DAMAGE_WEAK:gsub("[ ()]","");
    local strongText = PET_BATTLE_COMBAT_LOG_DAMAGE_STRONG:gsub("[ ()]","");

    clearcastingVariants = self:CreateTextureVariants(spellID, 0, {
        self:TextureVariantValue(textureVariant1, false, weakText),
        self:TextureVariantValue(textureVariant2, false, strongText),
    });
end

local function useImpact()
    local impactBuff = 64343;
    local impactTalent = 11103;

    SAO:CreateEffect(
        "impact",
        SAO.WRATH + SAO.CATA,
        impactBuff,
        "aura",
        {
            talent = impactTalent,
            requireTalent = true,
            action = fireBlast,
            actionUsable = true,
            overlay = { texture = "lock_and_load", position = "Top" },
            button = fireBlast,
        }
    );
end

local function useArcaneMissiles()
    local arcaneMissilesBuff = 79683; -- Cataclysm and MoP require a buff before casting Arcane Missiles

    if SAO.IsCata() then
        SAO:CreateEffect(
            "arcane_missiles",
            SAO.CATA,
            arcaneMissilesBuff,
            "aura",
            {
                overlay = { texture = "arcane_missiles", position = "Left + Right (Flipped)", scale = 0.6 }, -- Smaller, to avoid overlap with Arcane Potency
                button = arcaneMissiles,
                handler = {
                    -- Force refresh on a regular basis, because the game client does not send the correct SPELL_AURA_REFRESH events
                    -- We can call refresh() even without an active display; the bucket will send refresh to displays if and only if there is an active one
                    onRepeat = function(bucket) bucket:refresh(); end,
                }
            }
        );
    elseif SAO.IsMoP() then
        local hash0Stacks = SAO:HashNameFromStacks(0);
        local hash2Stacks = SAO:HashNameFromStacks(2);
        SAO:CreateEffect(
            "arcane_missiles",
            SAO.MOP,
            arcaneMissilesBuff,
            "aura",
            {
                aka = 79808, -- Arcane Missiles! (second charge)
                overlays = {
                    { stacks = 1, texture = "arcane_missiles", position = "Left", option = false },
                    { stacks = 2, texture = "arcane_missiles", position = "Left + Right (Flipped)", option = { setupHash = hash0Stacks, testHash = hash2Stacks } },
                },
                button = arcaneMissiles,
            }
        );
    end
end

local function useMissileBarrage()
    if SAO.IsSoD() then
    	-- Blue-ish, slightly smaller, to avoid confusion and overlap with Arcane Blast
        SAO:RegisterAura("missile_barrage", 0, 400589, "arcane_missiles", "Left + Right (Flipped)", 0.8, 103, 184, 238, true, { SAO:GetSpellName(arcaneMissiles) });
    elseif SAO.IsWrath() then
        SAO:RegisterAura("missile_barrage", 0, 44401, "arcane_missiles", "Left + Right (Flipped)", 1, 255, 255, 255, true, { SAO:GetSpellName(arcaneMissiles) });
    else
        SAO:CreateEffect(
            "missile_barrage",
            SAO.FOREVER,
            400589,
            "aura",
            {
                overlay = { texture = "arcane_missiles", position = "Left + Right (Flipped)", outer = 0.32, level = 5 },
            }
        );
    end
end

local function useArcaneBlast()
    if SAO.IsSoD() then
        local arcaneBlastSoDBuff = 400573;
        local arcaneMissiles = 5143;
        local arcaneExplosion = 1449;
        -- local arcaneHealingSpellTBD = ...; -- @todo add healing spell that resets stacks, which might exist, according to the in-game tooltip
        local resettingSpells = { SAO:GetSpellName(arcaneMissiles), SAO:GetSpellName(arcaneExplosion) };
        for nbStacks=1,4 do
            local scale = nbStacks == 4 and 1.2 or 0.6; -- 60%, 60%, 60%, 120%
            local pulse = nbStacks == 4;
            local glowIDs = nbStacks == 4 and resettingSpells or nil;
            local texture = ({ "arcane_missiles_1", "arcane_missiles_2", "arcane_missiles_3", "arcane_missiles" })[nbStacks];
            SAO:RegisterAura("arcane_blast_sod", nbStacks, arcaneBlastSoDBuff, texture, "Left + Right (Flipped)", scale, 255, 255, 255, pulse, glowIDs);
        end
    elseif SAO.IsForever() then
        -- Same spell ID as Season of Discovery
        -- It is a debuff (HARMFUL) applied on the player, therefore it uses auraProps.playerDebuff
        -- It must *not* use auraProps.debuff, which is for debuffs on the target
        --
        -- Exception: in Forever, this debuff is always secret, and the game client forbids matching debuffs on the player by spell ID
        -- As a consequence, the spell ID below is *not* used to find the aura in-game; candidateFilters are used instead:
        -- any debuff cast by the player on themselves (mineOnly), with a short duration (maxDuration), and enough stacks (overlays)
        -- This works because Arcane Blast is the only stacking debuff mages inflict on themselves
        -- If another one ever appears, it would trigger this effect as well
        local arcaneBlastForeverBuff = 400573;
        -- Displayed at the Top, with a texture unrelated to Arcane Missiles, to avoid confusion with Missile Barrage
        -- Each stack count has its own option, so that players can choose from which stack count(s) the effect is displayed
        -- By default, only 3 and 4 stacks are enabled, see options/defaults.lua
        -- Overlays are displayed one on top of the other, each one a bit bigger and brighter than the previous one
        local stackHashes = {};
        for nbStacks=1,4 do
            stackHashes[nbStacks] = SAO:HashNameFromStacks(nbStacks);
        end
        local stackOption = function(nbStacks)
            local testHash = {}; -- Test all overlays up to this stack count, to preview what it looks like in-game
            for testStacks=1,nbStacks do
                tinsert(testHash, stackHashes[testStacks]);
            end
            return { setupHash = stackHashes[nbStacks], testHash = testHash };
        end
        SAO:CreateEffect(
            "arcane_blast_forever",
            SAO.FOREVER,
            arcaneBlastForeverBuff,
            "aura",
            {
                auraProps = {
                    playerDebuff = true,
                    mineOnly = true,
                    candidateFilters = { maxDuration = 20 }, -- Arcane Blast lasts about 16 seconds; also excludes permanent auras
                },
                overlays = {
                    -- In Forever/Retail, 'stacks' determines is the minimum number of stacks, not the exact number
                    { stacks = 1, texture = "shooting_stars", position = "Top", scale = 0.6 , pulse = false, text = false, level = 1, color = { 160, 160, 160 }, option = stackOption(1) },
                    { stacks = 2, texture = "shooting_stars", position = "Top", scale = 0.7 , pulse = false, text = false, level = 2, color = { 192, 192, 192 }, option = stackOption(2) },
                    { stacks = 3, texture = "shooting_stars", position = "Top", scale = 0.85, pulse = false, text = true , level = 3, color = { 224, 224, 224 }, option = stackOption(3) },
                    { stacks = 4, texture = "shooting_stars", position = "Top", scale = 1.0 , pulse = true , text = false, level = 4, color = { 255, 255, 255 }, option = stackOption(4) },
                },
            }
        );
    end
end

local function useArcaneTunneling()
    SAO:CreateEffect(
        "arcane_tunneling",
        SAO.SOD,
        1226406, -- Arcane Tunneling (buff)
        "aura",
        {
            overlays = {
                { texture = "serendipity", position = "Left (CW)"  , outer = 0.6, scale = 0.9, level = 9, option = false },
                { texture = "serendipity", position = "Right (CCW)", outer = 0.6, scale = 0.9, level = 9, option = true },
            },
        }
    );
end

local function useClearcasting()
    local clearcastingBuff = SAO.IsRetail() and 276743 or 12536; -- Clearcasting (Mage)
    SAO:CreateEffect(
        "clearcasting",
        SAO.FOREVER + SAO.RETAIL,
        clearcastingBuff,
        "aura",
        {
            overlay = { texture = "genericarc_05", position = "Left + Right (Flipped)", outer = 0.75, pulse = false, level = 7 },
        }
    );

    SAO:CreateEffect(
        "wits_end",
        SAO.FOREVER,
        1300140, -- Wit's End (buff)
        "aura",
        {
            overlay = { texture = "genericarc_05", position = "Left + Right (Flipped)", outer = 0.6, pulse = false, level = 8,
                color = SAO.Constants.OverlayGenericColors.Mana,
            },
        }
    );
end

local function useFreezeDebuff()
    local freezeID = 5276; -- Not really a 'Frozen' spell ID, but the name should help players identify the intent

    local frozenAKAs = {};
    local addSpellIDCandidates = function(ids)
        for _, id in pairs(ids) do
            if SAO:GetSpellName(id) then
                table.insert(frozenAKAs, id);
            end
        end
    end;
    addSpellIDCandidates(FrozenHandler.frostbite);
    addSpellIDCandidates(FrozenHandler.frost_nova);
    addSpellIDCandidates(FrozenHandler.freezing_trap);
    addSpellIDCandidates(FrozenHandler.freeze);
    addSpellIDCandidates(FrozenHandler.shattered_barrier);
    addSpellIDCandidates(FrozenHandler.deep_freeze);
    addSpellIDCandidates(FrozenHandler.deep_freeze_sod);
    addSpellIDCandidates(FrozenHandler.hungering_cold);
    addSpellIDCandidates(FrozenHandler.improved_cone_of_cold);
    addSpellIDCandidates(FrozenHandler.ring_of_frost);

    SAO:CreateEffect(
        "freeze",
        SAO.FOREVER,
        freezeID, -- Not the real spellID, but useful because it has an informative "Freeze" name and icon
        "aura",
        {
            aka = frozenAKAs, -- Actual list of spell IDs happening in game
            auraProps = { debuff = true },
            overlay = { texture = "frozen_fingers", position = "Top (CW)", pulse = false },
        }
    );
end

local function useFingersOfFrost()
    local hash0Stacks = SAO:HashNameFromStacks(0);
    local hash1Stack  = SAO:HashNameFromStacks(1);
    local hash2Stacks = SAO:HashNameFromStacks(2);
    if SAO.IsMoP() then
        local fingersOfFrostBuff = 44544;
        SAO:CreateEffect(
            "fingers_of_frost",
            SAO.MOP,
            fingersOfFrostBuff,
            "aura",
            {
                aka = 126084, -- Fingers of Frost (second charge)
                overlays = { -- Slightly bigger to avoid overlap with Arcane Missiles, and slightly dimmer to compensate
                    { stacks = 1, texture = "frozen_fingers", position = "Left",                   scale = 1.1, color = { 222, 222, 222 }, option = false },
                    { stacks = 2, texture = "frozen_fingers", position = "Left + Right (Flipped)", scale = 1.1, color = { 222, 222, 222 }, option = { setupHash = hash0Stacks, testHash = hash2Stacks } },
                },
                buttons = { FrozenHandler.ice_lance[1], FrozenHandler.deep_freeze[1], default = { option = { isNative = true } } }, -- Already glowing natively
            }
        );
    elseif SAO.IsForever() or SAO.IsRetail() then
        local fingersOfFrostBuff = SAO.IsForever() and 400670 or 44544;
        SAO:CreateEffect(
            "fingers_of_frost",
            SAO.FOREVER + SAO.RETAIL,
            fingersOfFrostBuff,
            "aura",
            {
                overlays = {
                    -- In Forever/Retail, 'stacks' determines is the minimum number of stacks, not the exact number
                    { stacks = 1, texture = "frozen_fingers", position = "Left",            level = 1, option = false },
                    { stacks = 2, texture = "frozen_fingers", position = "Right (Flipped)", level = 1, option = {
                        setupHash = hash0Stacks,
                        testHash = { hash1Stack, hash2Stacks }
                    } },
                },
            }
        );
    end
end

local function useBrainFreeze()
    local brainFreezeBuff = 57761;
    SAO:CreateEffect(
        "brain_freeze",
        SAO.MOP,
        brainFreezeBuff,
        "aura",
        {
            overlay = { texture = "brain_freeze", position = "Top" },
            button = { spellID = frostfireBolt, option = { isNative = true } }, -- Already glowing natively
        }
    );
end

local function useIceBarrier()
    local iceBarrier = 11426;
    SAO:CreateEffect(
        "ice_barrier",
        SAO.FOREVER,
        iceBarrier,
        "counter",
        { combatOnly = true }
    );
end

local function useHeatingUpAndHotStreak()
    SAO:CreateEffect(
        "heating_up",
        SAO.MOP + SAO.RETAIL,
        heatingUpSpellID,
        "aura",
        {
            overlay = { texture = "hot_streak", position = "Left + Right (Flipped)", scale = 0.5, pulse = false },
            buttons = {
                [SAO.MOP] = infernoBlast,
                -- No glowing button for Retail
            },
        }
    );

    SAO:CreateEffect(
        "hot_streak",
        SAO.MOP + SAO.RETAIL,
        hotStreakSpellID,
        "aura",
        {
            overlay = { texture = "hot_streak", position = "Left + Right (Flipped)" },
            button = { spellID = pyroblast, option = { isNative = true } }, -- Already glowing natively
        }
    );

    SAO:CreateEffect(
        "heating_up_forever",
        SAO.FOREVER,
        400625,
        "aura",
        {
            overlays = {
                -- In Forever/Retail, 'stacks' determines is the minimum number of stacks, not the exact number
                default = { texture = "hot_streak", position = "Left + Right (Flipped)" },
                { stacks = 1, outer = -0.25, scale = 0.5, pulse = false, text = false, level = 2, color = { 200, 200, 200 }, option = false },
                { stacks = 2, outer = -0.20, scale = 0.7, pulse = false, text = false, level = 3, color = { 222, 222, 222 }, option = {
                    subText = SAO:NbStacks(1,2), -- "1-2 Stacks"
                    setupHash = SAO:HashNameFromStacks(0),
                    testHash = { SAO:HashNameFromStacks(1), SAO:HashNameFromStacks(2) },
                } },
                { stacks = 3, outer = -0.15, scale = 0.9, pulse = true , text = true, level = 4, color = { 255, 255, 255 }, option = true },
            },
        }
    );
end

local function registerFire(self)
    useImpact();

    if self.IsWrath() then
        self:RegisterAura("firestarter", 0, 54741, "impact", "Top", 0.8, 255, 255, 255, true, { self:GetSpellName(flamestrike) }); -- May conflict with Impact location
    end

    if self.IsSoD() then
        self:RegisterAura("hot_streak_full", 0, hotStreakSoDSpellID, "hot_streak", "Left + Right (Flipped)", 1, 255, 255, 255, true, { self:GetSpellName(pyroblast) });
    elseif SAO.IsWrath() then
        self:RegisterAura("hot_streak_full", 0, hotStreakSpellID, "hot_streak", "Left + Right (Flipped)", 1, 255, 255, 255, true, { self:GetSpellName(pyroblast) });
    elseif self.IsCata() then
        self:RegisterAura("hot_streak_full", 0, hotStreakSpellID, "hot_streak", "Left + Right (Flipped)", 1, 255, 255, 255, true, { pyroblastBang });
    elseif self.IsProject(SAO.FOREVER + SAO.MOP + SAO.RETAIL) then
        useHeatingUpAndHotStreak();
    end
    if self.IsProject(SAO.SOD + SAO.WRATH + SAO.CATA) then
        self:RegisterAura("hot_streak_half", 0, heatingUpSpellID, "hot_streak", "Left + Right (Flipped)", 0.5, 255, 255, 255, false); -- Does not exist, but define it for option testing
    end
    if self.IsProject(SAO.SOD + SAO.WRATH) then
        self:RegisterAura("hot_streak_duo", 0, hotStreakHeatingUpSpellID, "hot_streak", "Left + Right (Flipped)", 0.5, 255, 255, 255, false); -- Does not exist, but define it for option testing
        self:RegisterAura("hot_streak_duo", 0, hotStreakHeatingUpSpellID, "hot_streak", "Left + Right (Flipped)", 1, 255, 255, 255, true); -- Does not exist, but define it for option testing
    end
    -- Heating Up (spellID == 48107) doesn't exist in Wrath Classic, so we can't use the above aura
    -- Instead, we track Fire Blast, Fireball, Living Bomb and Scorch non-periodic critical strikes
    -- Please look at HotStreakHandler and customCLEU for more information
end

local function registerFrost(self)
    if self.IsProject(SAO.ERA + SAO.TBC + SAO.WRATH + SAO.CATA + SAO.MOP) then
        self:RegisterAura("freeze", 0, FrozenHandler.fakeSpellID, FrozenHandler.saoTexture, FrozenHandler.saoPosition, FrozenHandler.saoScaleFactor, 255, 255, 255, false);
    elseif self.IsProject(SAO.FOREVER) then
        useFreezeDebuff();
    end

    if self.IsSoD() then
        local iceLanceAndDeepFreezeSoD = { self:GetSpellName(FrozenHandler.ice_lance_sod[1]), self:GetSpellName(FrozenHandler.deep_freeze_sod[1]) };
        self:RegisterAura("fingers_of_frost_1_sod", 1, 400670, "frozen_fingers", "Left", 1, 255, 255, 255, true, iceLanceAndDeepFreezeSoD);
        self:RegisterAura("fingers_of_frost_2_sod", 2, 400670, "frozen_fingers", "Left + Right (Flipped)", 1, 255, 255, 255, true, iceLanceAndDeepFreezeSoD);
    elseif self.IsWrath() then
        local iceLanceAndDeepFreeze = { self:GetSpellName(FrozenHandler.ice_lance[1]), self:GetSpellName(FrozenHandler.deep_freeze[1]) };
        self:RegisterAura("fingers_of_frost_1", 1, 74396, "frozen_fingers", "Left", 1, 255, 255, 255, true, iceLanceAndDeepFreeze);
        self:RegisterAura("fingers_of_frost_2", 2, 74396, "frozen_fingers", "Left + Right (Flipped)", 1, 255, 255, 255, true, iceLanceAndDeepFreeze);
    elseif self.IsCata() then
        local iceLanceAndDeepFreeze = { self:GetSpellName(FrozenHandler.ice_lance[1]), self:GetSpellName(FrozenHandler.deep_freeze[1]) };
         -- Slightly bigger to avoid overlap with Arcane Missiles, and slightly dimmer to compensate
        -- self:RegisterAura("fingers_of_frost_0", 0, 44544, "frozen_fingers", "Left (CCW)", 1.1, 222, 222, 222, true, iceLanceAndDeepFreeze);
        self:RegisterAura("fingers_of_frost_1", 1, 44544, "frozen_fingers", "Left (CCW)", 1.1, 222, 222, 222, true, iceLanceAndDeepFreeze);
        self:RegisterAura("fingers_of_frost_2", 2, 44544, "frozen_fingers", "Left (CCW)", 1.1, 222, 222, 222, true, iceLanceAndDeepFreeze);
        self:RegisterAura("fingers_of_frost_2", 2, 44544, "frozen_fingers", "Right (CW)", 1.1, 222, 222, 222, true); -- no need to re-glow iceLanceAndDeepFreeze for right texture
    elseif self.IsProject(SAO.FOREVER + SAO.MOP + SAO.RETAIL) then
        useFingersOfFrost();
    end

    if self.IsSoD() then
        self:RegisterAura("brain_freeze", 0, 400730, "brain_freeze", "Top", 1, 255, 255, 255, true, { self:GetSpellName(fireball), self:GetSpellName(spellfrostBoltSoD), self:GetSpellName(frostfireBoltSoD) });
    elseif self.IsWrath() then
        self:RegisterAura("brain_freeze", 0, 57761, "brain_freeze", "Top", 1, 255, 255, 255, true, { self:GetSpellName(fireball), self:GetSpellName(frostfireBolt) });
    elseif self.IsCata() then
        self:RegisterAura("brain_freeze", 0, 57761, "brain_freeze", "Top (CW)", 1, 255, 255, 255, true, { self:GetSpellName(fireball), self:GetSpellName(frostfireBolt) });
    elseif self.IsMoP() then
        useBrainFreeze();
    end

    useIceBarrier();
end

local function registerArcane(self)
    useArcaneMissiles();

    useMissileBarrage();

    if self.IsCata() then
        local arcanePotency1 = 57529;
        local arcanePotency2 = 57531;

        -- Add option links during registerClass(), not because loadOptions() which would be loaded only when the options panel is opened
        -- Add option links before RegisterAura() calls, so that options they are used by initial triggers, if any
        self:AddOverlayLink(arcanePotency2, arcanePotency1);

        -- Arcane Potency, 1/2 talent points
        self:RegisterAura("arcane_potency_low", 1, arcanePotency1, "surge_of_light", "Left", 1.1, 255, 255, 255, true, nil, true);
        self:RegisterAura("arcane_potency_low", 2, arcanePotency1, "surge_of_light", "Left + Right (Flipped)", 1.1, 255, 255, 255, true, nil, true);

        -- Arcane Potency, 2/2 talent points
        self:RegisterAura("arcane_potency_high", 1, arcanePotency2, "surge_of_light", "Left", 1.1, 255, 255, 255, true, nil, true);
        self:RegisterAura("arcane_potency_high", 2, arcanePotency2, "surge_of_light", "Left + Right (Flipped)", 1.1, 255, 255, 255, true, nil, true);
    end

    if isCompatibleWithClearcasting then
        lazyCreateClearcastingVariants(self);
        if clearcastingVariants then
            self:CreateEffect(
                "clearcasting",
                SAO.ALL_PROJECTS, -- Not really all projects, we will end up here if and only if the project is compatible with clearcasting
                12536,
                "aura",
                {
                    overlay = {
                        texture = clearcastingVariants.textureFunc,
                        position = "Left + Right (Flipped)",
                        outer = 0.5,
                        pulse = false,
                        option = { variants = clearcastingVariants },
                    },
                }
            );
        end
    end

    useArcaneBlast();

    useArcaneTunneling();

    useClearcasting();
end

local function registerItems(self)
    SAO:CreateRevelationEffect("revelation_mage", 1248808); -- 1248808 Mage buff
    SAO:CreateInsightEffect("insight_mage");
end

local function registerClass(self)
    registerArcane(self);
    registerFire(self);
    registerFrost(self);
    registerItems(self);
end

local function loadOptions(self)
--    local clearcastingTalent = 11213; -- Real talent
    local clearcastingTalent = 12536; -- Use buff instead of talent because everyone knows the buff name
    local clearcastingBuff = 12536;

    local missileBarrageBuff = 44401;
    local missileBarrageTalent = 44404;

    local arcanePotencyBuff2 = 57531;
    local arcanePotencyTalent = 31572;

    local heatingUpBuff = heatingUpSpellID; -- Not really a buff
    local hotStreakBuff = hotStreakSpellID;
    local hotStreakSoDBuff = hotStreakSoDSpellID;
    local hotStreakHeatingUpBuff = hotStreakHeatingUpSpellID; -- Made up
    local hotStreakSoDRune = 400624;
    local hotStreakTalent = 44445;

    local firestarterBuff = 54741;
    local firestarterTalent = 44442;

    local brainFreezeBuff = 57761;
    local brainFreezeTalent = 44546;
    local brainFreezeSoDRune = 400731;
    local brainFreezeSoDBuff = 400730;

    local fingersOfFrostBuffWrath = 74396;
    local fingersOfFrostBuffCata = 44544;
    local fingersOfFrostTalent = 44543;
    local fingersOfFrostSoDBuff = 400670;
    local fingersOfFrostSoDTalent = fingersOfFrostSoDBuff; -- Not really a talent

    local arcaneBlastSoDBuff = 400573;
    local missileBarrageSoDRune = 400588;
    local missileBarrageSoDBuff = 400589;

    local iceLance = FrozenHandler.ice_lance[1];
    local iceLanceSoD = FrozenHandler.ice_lance_sod[1];
    local deepFreeze = FrozenHandler.deep_freeze[1];
    local deepFreezeSoD = FrozenHandler.deep_freeze_sod[1];

    -- Arcane options - spell alerts

    local oneToThreeStacks = self:NbStacks(1, 3);
    local fourStacks = self:NbStacks(4);

    if self.IsSoD() then
        self:AddOverlayOption(missileBarrageSoDRune, missileBarrageSoDBuff);
    elseif self.IsWrath() then
        self:AddOverlayOption(missileBarrageTalent, missileBarrageBuff);
    end

    if self.IsSoD() then
        self:AddOverlayOption(arcaneBlastSoDBuff, arcaneBlastSoDBuff, 0, oneToThreeStacks, nil, 3); -- setup any stacks, test with 3 stacks
        self:AddOverlayOption(arcaneBlastSoDBuff, arcaneBlastSoDBuff, self:HashNameFromStacks(4)); -- setup 4 stacks
    end

    if self.IsCata() then
        self:AddOverlayOption(arcanePotencyTalent, arcanePotencyBuff2, 0, nil, nil, 2); -- setup any stacks, test with 2 stacks
    end

    -- Arcane options - glowing buttons

    if self.IsSoD() then
        self:AddGlowingOption(missileBarrageSoDRune, missileBarrageSoDBuff, arcaneMissiles);
    elseif self.IsWrath() then
        self:AddGlowingOption(missileBarrageTalent, missileBarrageBuff, arcaneMissiles);
    end

    if self.IsSoD() then
        self:AddGlowingOption(arcaneBlastSoDBuff, arcaneBlastSoDBuff, arcaneMissiles, fourStacks);
        self:AddGlowingOption(arcaneBlastSoDBuff, arcaneBlastSoDBuff, arcaneExplosion, fourStacks);
    end

    -- Fire options - spell alerts

    local heatingUpDetails = self:translateHeatingUp();

    -- local spellName, _, spellIcon = self:GetSpellName(pyroblast);
    -- local hotStreakDetails = string.format(LFG_READY_CHECK_PLAYER_IS_READY, "|T"..spellIcon..":0|t "..spellName):gsub("%.", "");
    local hotStreakDetails = self.IsSoD() and self:GetSpellName(hotStreakSoDBuff) or self:GetSpellName(hotStreakBuff);

    -- local hotStreakHeatingUpDetails = string.format("%s+%s", heatingUpDetails, hotStreakDetails);
    local hotStreakHeatingUpDetails = string.format("%s %s", STATUS_TEXT_BOTH, ACTION_SPELL_AURA_APPLIED_DOSE);

    if self.IsSoD() then
        self:AddOverlayOption(hotStreakSoDRune, heatingUpBuff, 0, heatingUpDetails);
        self:AddOverlayOption(hotStreakSoDRune, hotStreakSoDBuff, 0, hotStreakDetails);
        self:AddOverlayOption(hotStreakSoDRune, hotStreakHeatingUpBuff, 0, hotStreakHeatingUpDetails);
    elseif self.IsWrath() or self.IsCata() then
        self:AddOverlayOption(hotStreakTalent, heatingUpBuff, 0, heatingUpDetails);
        self:AddOverlayOption(hotStreakTalent, hotStreakBuff, 0, hotStreakDetails);
        self:AddOverlayOption(hotStreakTalent, hotStreakHeatingUpBuff, 0, hotStreakHeatingUpDetails);
    end

    if self.IsWrath() then
        self:AddOverlayOption(firestarterTalent, firestarterBuff);
    end

    -- Fire options - glowing buttons

    if self.IsSoD() then
        self:AddGlowingOption(hotStreakSoDRune, hotStreakSoDBuff, pyroblast);
    elseif self.IsWrath() then
        self:AddGlowingOption(hotStreakTalent, hotStreakBuff, pyroblast);
    elseif self.IsCata() then
        self:AddGlowingOption(hotStreakTalent, hotStreakBuff, pyroblastBang);
    end

    if self.IsWrath() then
        self:AddGlowingOption(firestarterTalent, firestarterBuff, flamestrike);
    end

    -- Frost options - spell alerts

    if FrozenHandler.initialized then
        self:AddOverlayOption(FrozenHandler.freezeTalent, FrozenHandler.freezeID, 0, self:translateDebuff(), nil, nil, FrozenHandler.fakeSpellID);
    end

    if self.IsSoD() then
        self:AddOverlayOption(fingersOfFrostSoDTalent, fingersOfFrostSoDBuff, 0, nil, nil, 2); -- setup any stacks, test with 2 stacks
    elseif self.IsWrath() then
        self:AddOverlayOption(fingersOfFrostTalent, fingersOfFrostBuffWrath, 0, nil, nil, 2); -- setup any stacks, test with 2 stacks
    elseif self.IsCata() then
        self:AddOverlayOption(fingersOfFrostTalent, fingersOfFrostBuffCata, 0, nil, nil, 2); -- setup any stacks, test with 2 stacks
    end

    if self.IsSoD() then
        self:AddOverlayOption(brainFreezeSoDRune, brainFreezeSoDBuff);
    elseif self.IsWrath() or self.IsCata() then
        self:AddOverlayOption(brainFreezeTalent, brainFreezeBuff);
    end

    -- Frost options - glowing buttons

    if self.IsProject(SAO.TBC_AND_ONWARD) then
        self:AddGlowingOption(FrozenHandler.freezeTalent, FrozenHandler.freezeID, iceLance);
    end
    if self.IsProject(SAO.WRATH_AND_ONWARD) then
        self:AddGlowingOption(FrozenHandler.freezeTalent, FrozenHandler.freezeID, deepFreeze);
    end

    if self.IsSoD() then
        self:AddGlowingOption(brainFreezeSoDRune, brainFreezeSoDBuff, fireball);
        self:AddGlowingOption(brainFreezeSoDRune, brainFreezeSoDBuff, spellfrostBoltSoD);
        self:AddGlowingOption(brainFreezeSoDRune, brainFreezeSoDBuff, frostfireBoltSoD);
    elseif self.IsWrath() or self.IsCata() then
        self:AddGlowingOption(brainFreezeTalent, brainFreezeBuff, fireball);
        self:AddGlowingOption(brainFreezeTalent, brainFreezeBuff, frostfireBolt);
    end

    if self.IsSoD() then
        self:AddGlowingOption(fingersOfFrostSoDTalent, fingersOfFrostSoDBuff, iceLanceSoD);
        self:AddGlowingOption(fingersOfFrostSoDTalent, fingersOfFrostSoDBuff, deepFreezeSoD);
        self:AddGlowingOption(FrozenHandler.freezeTalent, FrozenHandler.freezeID, iceLanceSoD);
        self:AddGlowingOption(FrozenHandler.freezeTalent, FrozenHandler.freezeID, deepFreezeSoD);
    elseif self.IsWrath() then
        self:AddGlowingOption(fingersOfFrostTalent, fingersOfFrostBuffWrath, iceLance);
        self:AddGlowingOption(fingersOfFrostTalent, fingersOfFrostBuffWrath, deepFreeze);
    elseif self.IsCata() then
        self:AddGlowingOption(fingersOfFrostTalent, fingersOfFrostBuffCata, iceLance);
        self:AddGlowingOption(fingersOfFrostTalent, fingersOfFrostBuffCata, deepFreeze);
    end
end

SAO.Class["MAGE"] = {
    ["Register"] = registerClass,
    ["LoadOptions"] = loadOptions,
    ["COMBAT_LOG_EVENT_UNFILTERED"] = (isCompatibleWithFrozen or isCompatibleWithCustomHotStreak) and customCLEU or nil,
    ["PLAYER_LOGIN"] = (isCompatibleWithFrozen or isCompatibleWithCustomHotStreak) and customLogin or nil,
    ["CHARACTER_POINTS_CHANGED"] = isCompatibleWithCustomHotStreak and recheckTalents or nil,
    ["PLAYER_TARGET_CHANGED"] = isCompatibleWithFrozen and retarget or nil,
    ["UNIT_HEALTH"] = isCompatibleWithFrozen and unitHealth or nil,
    ["UNIT_HEALTH_FREQUENT"] = (isCompatibleWithFrozen and not SAO.HasMidnightEvents()) and unitHealthFrequent or nil,
    [SAO.IsWrath() and "PLAYER_TALENT_UPDATE" or "CHARACTER_POINTS_CHANGED"] = isCompatibleWithCustomHotStreak and recheckTalents or nil, -- Event changed in Wrath
    ["RUNE_UPDATED"] = (isCompatibleWithCustomHotStreak and SAO.IsSoD()) and recheckTalents or nil,
}
