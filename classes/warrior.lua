local AddonName, SAO = ...
local Module = "warrior"

-- Optimize frequent calls
local CombatLogGetCurrentEventInfo = CombatLogGetCurrentEventInfo
local GetShapeshiftForm = GetShapeshiftForm
local UnitCanAttack = UnitCanAttack
local UnitGUID = UnitGUID
local UnitHealth = UnitHealth
local UnitHealthMax = UnitHealthMax

local WARRIOR_STANCE_BATTLE = SAO.IsRetail() and 386164 or 2457;
local WARRIOR_STANCE_DEFENSIVE = SAO.IsRetail() and 386208 or 71;
local WARRIOR_STANCE_BERSERKER = SAO.IsRetail() and 386196 or 2458;

-- Custom handlers are only compatible from Classic Era to Cataclysm Classic, included
-- Mists of Pandaria is not supported because it's not needed - stances no longer matter
-- Retail and Forever are not supported because they don't have access to CLEU
local compatibleWithCustomHandlers = not SAO.IsMoP() and not SAO.IsRetail() and not SAO.IsForever();

local cleave = 845;
local colossusSmash = 86346;
local execute = SAO.IsRetail() and 163201 or 5308;
local heroicStrike = 78;
local impendingVictory = 103840;
local overpower = 7384;
local ragingBlow = 85288;
local ragingBlowSoD = 402911;
local revenge = 6572;
local shieldSlam = 23922;
local slam = 1464;
local victoryRush = (SAO.IsForever() or SAO.IsSoD()) and 402927 or 34428;
local wildStrike = 100130;

local function easyAs123(option)
    return option == "stance:1/2/3";
end

--[[
    OverpowerHandler guesses when Overpower is available,
    even without being in Battle Stance

    The following conditions must be met:
    - an enemy dodged recently
    - that enemy is the current target

    This stops if either:
    - Overpower has been cast
    - the current target is not the enemy who dodged
    - more than 5 seconds have elapsed since last dodge

    The Overpower button will glow/unglow successively when
    switching the target back and forth the enemy who dodged.
    This prevents players from switching to Battle Stance
    and then wondering "why am I unable to cast Overpower?"

    If multiple enemies have dodged recently, Overpower
    can only be cast on the last enemy who dodged.
    This matches behavior on current Wrath phase (Ulduar).
    May need testing for Classic Era and other Wrath phases.
]]
local OverpowerHandler = {

    initialized = false,

    -- Variables

    targetGuid = nil,

    -- Methods

    init = function(self, id, name)
        SAO.GlowInterface:bind(self);
        self:initVars(id, name, true, 5, {
            SAO:StanceVariantValue({ 1 }),
            SAO:StanceVariantValue({ 1, 2, 3 }),
        }, easyAs123);
        self.initialized = true;
    end,

    dodge = function(self, guid)
        self.targetGuid = guid;

        if UnitGUID("target") == guid then
            self:glow();
        end
    end,

    overpower = function(self)
        self.targetGuid = nil;
        -- Always unglow, even if not needed. Better unglow too much than not enough.
        self:unglow();
    end,

    retarget = function(self, ...)
        if not self.targetGuid then return end

        if self.glowing and UnitGUID("target") ~= self.targetGuid then
            self:unglow(true);
        elseif not self.glowing and UnitGUID("target") == self.targetGuid then
            self:glow(true);
        end
    end,

    onTimeout = function(self)
        self.targetGuid = nil;
    end,

    cleu = function(self, ...)
        local timestamp, event, _, sourceGUID, sourceName, sourceFlags, sourceRaidFlags, destGUID, destName, destFlags, destRaidFlags = ...; -- For all events

        if sourceGUID ~= UnitGUID("player") then return end

        if event == "SWING_MISSED" and select(12, ...) == "DODGE"
        or event == "SPELL_MISSED" and select(15, ...) == "DODGE" then
            self:dodge(destGUID);
        elseif event == "SPELL_CAST_SUCCESS" and select(13, ...) == self.spellName then
            self:overpower();
        end
    end,
}

--[[
    OPTFBHandler guesses when Overpower is available,
    specifically for Taste for Blood

    This must be a different handler than OverpowerHandler.
    Because Taste for Blood does not have a target requirement,
    the glow/unglow reasons are quite different, and trying
    to combine them into a single handler would be a mess.

    The following condition must be met:
    - the player gains the Taste for Blood effect

    This stops if:
    - the player loses the Taste for Blood effect

    The player may lose the effect because Overpower was cast,
    or because the effect faded after its full duration

    If the Taste for Blood effect is refreshed before Overpower
    was cast, it will not re-glow the button
]]
local OPTFBHandler = {

    initialized = false,

    -- Variables

    buffID = nil,
    hasBuff = nil,

    -- Methods

    init = function(self, id, name, buffID)
        SAO.GlowInterface:bind(self);
        self:initVars(id, name, 2, nil, {
            -- Must be the same variant values as OverpowerHandler
            -- Because OPTFBHandler and OverpowerHandler share the same optionID
            SAO:StanceVariantValue({ 1 }),
            SAO:StanceVariantValue({ 1, 2, 3 }),
        }, function(option)
            -- Unlike other warrior handlers, this handler may be active with "stance:1"
            return option == "stance:1/2/3" or GetShapeshiftForm() == 1
        end);

        self.buffID = buffID;
        self.hasBuff = SAO:HasPlayerAuraBySpellID(self.buffID);
        if self.hasBuff then
            self:glow();
        end

        self.initialized = true;
    end,

    cleu = function(self, ...)
        local _, event, _, _, _, _, _, destGUID = ...;
        if destGUID ~= UnitGUID("player") then return end
        if (event:sub(0,11) ~= "SPELL_AURA_") then return end
        local spellID, spellName = select(12, CombatLogGetCurrentEventInfo());

        if event == "SPELL_AURA_APPLIED" and SAO:IsSpellIdentical(spellID, spellName, self.buffID) then
            if not self.hasBuff then
                self.hasBuff = true;
                self:glow();
            end
        elseif event == "SPELL_AURA_REMOVED" and SAO:IsSpellIdentical(spellID, spellName, self.buffID) then
            -- Always unglow, even if not needed. Better unglow too much than not enough.
            self.hasBuff = false;
            self:unglow();
        end
    end,
}

--[[
    RevengeHandler guesses when Revenge is available,
    even without being in Defensive Stance

    The following conditions must be met:
    - the player dodged, parried or blocked recently

    This stops if either:
    - Revenge has been cast
    - more than 5 seconds have elapsed since last dodge/parry/block
]]
local RevengeHandler = {

    initialized = false,

    -- Methods

    init = function(self, id, name)
        SAO.GlowInterface:bind(self);
        self:initVars(id, name, true, 5, {
            SAO:StanceVariantValue({ 2 }),
            SAO:StanceVariantValue({ 1, 2, 3 }),
        }, easyAs123);
        self.initialized = true;
    end,

    dpb = function(self) -- 'DPB' means Dodge, Parry, or Block
        self:glow();
    end,

    revenge = function(self)
        -- Always unglow, even if not needed. Better unglow too much than not enough.
        self:unglow();
    end,

    cleu = function(self, ...)
        local timestamp, event, _, sourceGUID, sourceName, sourceFlags, sourceRaidFlags, destGUID, destName, destFlags, destRaidFlags = ...; -- For all events

        local myGuid = UnitGUID("player");

        if sourceGUID == myGuid then
            if event == "SPELL_CAST_SUCCESS" and select(13, ...) == self.spellName then
                self:revenge();
            end
        end

        if destGUID == myGuid then

            if event:sub(0,6) == "SPELL_" then
                local spellID = select(12, ...);
                if spellID == 42463 or spellID == 53739 then
                    return; -- Seal of Vengeance and Seal of Corruption do not trigger Revenge, probably because of PvP balancing issues
                end
            end

            if event == "SWING_MISSED" or event == "SPELL_MISSED" then
                -- Check for full dodge/parry/block
                local missType;
                if event == "SWING_MISSED" then
                    missType = select(12, ...);
                elseif event == "SPELL_MISSED" then
                    missType = select(15, ...);
                end
                if missType == "DODGE" or missType == "PARRY" or missType == "BLOCK" then
                    self:dpb();
                end
            elseif event == "SWING_DAMAGE" or event == "SPELL_DAMAGE" then
                -- Check for partial block
                local blocked;
                if event == "SWING_DAMAGE" then
                    blocked = select(16, ...);
                elseif event == "SPELL_DAMAGE" then
                    blocked = select(19, ...);
                end
                if blocked then
                    self:dpb();
                end
            end

        end
    end,
}

--[[
    ExecuteHandler guesses when Execute is available,
    even without being in Battle or Berserker Stance

    The following conditions must be met:
    - the current target can be attacked
    - the current target has less than 20% health

    This stops if either:
    - the target cannot be attacked
    - the target is healed at or over 20% health
]]
local ExecuteHandler = {

    initialized = false,

    -- Methods

    init = function(self, id, name)
        SAO.GlowInterface:bind(self);
        self:initVars(id, name, true, nil, {
            SAO:StanceVariantValue({ 1, 3 }),
            SAO:StanceVariantValue({ 1, 2, 3 }),
        }, easyAs123);
        self.initialized = true;
    end,

    checkTargetHealth = function(self)
        local canExecute = false;

        if UnitCanAttack("player", "target") then
            local hp = UnitHealth("target");
            local hpMax = UnitHealthMax("target");
            canExecute = hp > 0 and hp/hpMax < 0.2;
        end

        if canExecute and not self.glowing then
            self:glow();
        elseif not canExecute and self.glowing then
            self:unglow();
        end
    end,

    retarget = function(self, ...)
        self:checkTargetHealth();
    end,

    healthChanged = function(self, unitID)
        if unitID == "target" then
            self:checkTargetHealth();
        end
    end
}

local function customLogin(self, ...)
    local overpowerName = self:GetSpellName(overpower);
    if overpowerName then
        -- Overpower is used for OverpowerHandler, detecting when the target dodges
        OverpowerHandler:init(overpower, overpowerName);

        -- Overpower is also used for OPTFBHandler, looking for Taste for Blood buff
        if self.IsSoD() then
            local tasteForBloodBuff = 426969;
            OPTFBHandler:init(overpower, overpowerName, tasteForBloodBuff);
        elseif self.IsWrath() or self.IsCata() then
            local tasteForBloodBuffSoD = 60503;
            OPTFBHandler:init(overpower, overpowerName, tasteForBloodBuffSoD);
        end
    end

    local revengeName = self:GetSpellName(revenge);
    if revengeName then
        RevengeHandler:init(revenge, revengeName);
    end

    local executeName = self:GetSpellName(execute);
    if executeName then
        ExecuteHandler:init(execute, executeName);
    end
end

local function customCLEU(self, ...)
    if OverpowerHandler.initialized then
        OverpowerHandler:cleu(CombatLogGetCurrentEventInfo());
    end

    if OPTFBHandler.initialized then
        OPTFBHandler:cleu(CombatLogGetCurrentEventInfo());
    end

    if RevengeHandler.initialized then
        RevengeHandler:cleu(CombatLogGetCurrentEventInfo());
    end
end

local function retarget(self, ...)
    if OverpowerHandler.initialized then
        OverpowerHandler:retarget(...);
    end

    if ExecuteHandler.initialized then
        ExecuteHandler:retarget(...);
    end
end

local function unitHealth(self, unitID)
    if ExecuteHandler.initialized then
        ExecuteHandler:healthChanged(unitID);
    end
end

local function unitHealthFrequent(self, unitID)
    if self:IsResponsiveMode() then
        unitHealth(self, unitID);
    end
end


local function useOverpower()
    local projectModernOverpower = SAO.FOREVER;
    if SAO.IsProject(projectModernOverpower) then
        local overpowerTimeout = 5; -- Overpower will end after 5 seconds no matter what, unless refreshed by another parry
        local overpowerSpellIDs = { 7384, 7887, 11584, 11585 };
        assertsafe(tContains(overpowerSpellIDs, overpower)); -- Make sure 'overpower' matches one of the spell IDs in the list

        SAO:CreateEffect(
            "overpower",
            projectModernOverpower,
            overpower,
            "counter",
            {
                buttonOption = { spellSubText = SAO:GetSpellName(WARRIOR_STANCE_BATTLE) },
                overlay = { texture = "bandits_guile", position = "Top (CW)", scale = 1.2, alpha = 234, level = 6, option = { subText = SAO:GetSpellName(WARRIOR_STANCE_BATTLE) } }, -- Higher level to have higher priority than desaturated overpower effects
            }
        );

        local createOverpowerForStances = function(name, spellID, stances)
            local mainStance = stances[1];
            SAO:CreateEffect(
                name,
                projectModernOverpower,
                spellID,
                "custom",
                {
                    actionUsable = true,
                    action = overpower,

                    useStance = true,
                    stances = stances, -- Include Battel Stance to avoid duplicating options, assuming Warriors who want Zerk also want Battle

                    button = { actionUsable = false, spellID = overpower, option = { hideTalentText = true, spellSubText = SAO:GetSpellName(mainStance) } },

                    -- Same as "overpower" overlay but lower priority and desaturated
                    overlay = { actionUsable = false, texture = "bandits_guile", position = "Top (CW)", scale = 1.2, alpha = 234, level = 4, desaturate = true, pulse = false, option = { subText = SAO:GetSpellName(mainStance) } },

                    useCustom = true, -- Maybe unnecessary since we use the 'custom' class?
                    custom = SAO.VariableHelpers.custom.createPropForOverpower(overpowerSpellIDs, overpowerTimeout),
                }
            );
        end

        createOverpowerForStances(
            "overpower_zerk_stance",
            7887, -- Overpower (Rank 2) to avoid conflict
            {
                WARRIOR_STANCE_BERSERKER,
                WARRIOR_STANCE_BATTLE -- Include Battle Stance to avoid duplicating options, assuming Warriors who want Zerk also want Battle
            }
        );

        createOverpowerForStances(
            "overpower_def_stance",
            11584, -- Overpower (Rank 3) to avoid conflict
            {
                WARRIOR_STANCE_DEFENSIVE,
                -- WARRIOR_STANCE_BATTLE -- Don't include Battle Stance to avoid duplicates with Zerk, assuming Warriors are unlikely to enable Def without Zerk
            }
        );

        local bloodthrill = 1289681;
        SAO:CreateEffect(
            "bloodthrill_all_stances",
            projectModernOverpower,
            bloodthrill,
            "aura",
            {
                actionUsable = true,
                action = overpower,

                -- Same overlay as "overpower_all_stances", both use pulse = false for animation consistency in case both are active simultaneously
                overlay = { actionUsable = false, texture = "bandits_guile", position = "Top (CW)", scale = 1.2, alpha = 234, level = 4, desaturate = true, pulse = false, option = { subText = SAO:OtherStances() } },
            }
        );
    elseif false
    or SAO.IsProject(SAO.MOP_AND_ONWARD) -- Keep this comment for isNative = true
    then
        SAO:CreateEffect(
            "overpower",
            SAO.MOP_AND_ONWARD - SAO.RETAIL, -- Already glowing natively in Mists of Pandaria and later
            overpower,
            "counter",
            {
                buttonOption = { isNative = true }, -- Button already glowing natively by the game client
            }
        );
    else
        SAO:CreateEffect(
            "overpower",
            SAO.ALL_PROJECTS - SAO.MOP_AND_ONWARD, -- Already glowing natively in Mists of Pandaria and later
            overpower,
            "counter",
            {   -- Lazy evaluation for variants, because they are created later on
                buttonOption = not SAO.IsMoP() and { variants = function() return OverpowerHandler.variants end } or nil,
            }
        );
    end
end

local function useExecute()
    if false
    or SAO.IsProject(SAO.MOP_AND_ONWARD) -- Keep this comment for isNative = true
    then
        SAO:CreateEffect(
            "execute",
            SAO.MOP_AND_ONWARD, -- Already glowing natively in Mists of Pandaria and later
            execute,
            "counter",
            {
                buttonOption = { isNative = true }, -- Button already glowing natively by the game client
            }
        );
    else
        local useCustom = SAO.IsModern();
        SAO:CreateEffect(
            "execute",
            SAO.ALL_PROJECTS - SAO.MOP_AND_ONWARD, -- Already glowing natively in Mists of Pandaria and later
            execute,
            "counter",
            {   -- Lazy evaluation for variants, because they are created later on
                buttonOption = not SAO.IsMoP() and { variants = function() return ExecuteHandler.variants end } or nil,

                combatOnly = true,

                useCustom = useCustom,
                custom = useCustom and SAO.VariableHelpers.custom.createPropForTargetableEnemy() or nil,
            }
        );
    end
end

local function useRevenge()
    if false
    or SAO.IsProject(SAO.MOP_AND_ONWARD) -- Keep this comment for isNative = true
    then
        SAO:CreateEffect(
            "revenge",
            SAO.MOP_AND_ONWARD, -- Already glowing natively in Mists of Pandaria and later
            revenge,
            "counter",
            {
                buttonOption = { isNative = true }, -- Button already glowing natively by the game client
            }
        );
    else
        SAO:CreateEffect(
            "revenge",
            SAO.ALL_PROJECTS - SAO.MOP_AND_ONWARD, -- Already glowing natively in Mists of Pandaria and later
            revenge,
            "counter",
            {   -- Lazy evaluation for variants, because they are created later on
                buttonOption = not SAO.IsMoP() and { variants = function() return RevengeHandler.variants end } or nil,
                overlay = SAO.IsForever() and { texture = "sword_and_board", position = "Left + Right (Flipped)", scale = 1.1 } or nil,
            }
        );
    end
end

local function useVictoryRush()
    SAO:CreateEffect(
        "victory_rush",
        SAO.ALL_PROJECTS - SAO.FOREVER - SAO.ERA - SAO.MOP_AND_ONWARD, -- includes SAO.SOD, then SAO.TBC and later,
        -- except for Mists of Pandaria and later where we track a buff instead (see below)
        victoryRush,
        "counter"
    );
    SAO:CreateEffect(
        "victory_rush",
        SAO.FOREVER,
        victoryRush,
        "counter",
        {
            overlay = { texture = "serendipity", position = "Top", level = 4, scale = 0.9, color = { 255, 32, 32 } },
        }
    );
    SAO:CreateEffect(
        "victory_rush",
        SAO.MOP_AND_ONWARD,
        32216, -- Victorious (buff)
        "aura",
        {
            overlay = { texture = "serendipity", position = "Top", level = 4, scale = 0.9, color = { 255, 32, 32 } },
            buttons = { victoryRush, impendingVictory },
        }
    );
end

local function useRagingBlow()
    if false
    or SAO.IsProject(SAO.MOP_AND_ONWARD) -- Keep this comment for isNative = true
    then
        SAO:CreateEffect(
            "raging_blow",
            SAO.MOP_AND_ONWARD, -- Already glowing natively in Mists of Pandaria and later
            ragingBlow,
            "counter",
            {
                buttonOption = { isNative = true }, -- Button already glowing natively by the game client

                -- Trigger only in combat, to avoid false positives when the player is out of combat
                -- and has the buff/debuff that allows Raging Blow to be cast
                useCustom = true,
                custom = {
                    isActivated = function(bucket, state)
                        return InCombatLockdown();
                    end,
                    events = {
                        ["PLAYER_REGEN_ENABLED"] = function(bucket, state)
                            bucket:setCustom(false);
                        end,
                        ["PLAYER_REGEN_DISABLED"] = function(bucket, state)
                            bucket:setCustom(true);
                        end,
                    },
                }
            }
        );
    end

    -- Has a spell alert, unlike other Warrior 'counters'
    SAO:CreateEffect(
        "raging_blow",
        SAO.SOD,
        ragingBlowSoD,
        "counter",
        {
            overlay = { texture = "raging_blow", position = "Left + Right (Flipped)" },
        }
    );
end

local function useSuddenDeath()
    SAO:CreateEffect(
        "sudden_death",
        SAO.SOD + SAO.WRATH_AND_ONWARD - SAO.RETAIL,
        {
            [SAO.SOD] = 440114,
            [SAO.WRATH] = 52437,
            [SAO.CATA] = 52437,
            [SAO.MOP] = 52437,
        },
        "aura",
        {
            talent = {
                [SAO.SOD] = 440113,
                [SAO.WRATH] = 29723,
                [SAO.CATA] = 29723,
                [SAO.MOP] = 29725,
            },
            overlay = { texture = "sudden_death", position = "Left + Right (Flipped)" },
            buttons = {
                [SAO.SOD] = execute,
                [SAO.WRATH] = execute,
                [SAO.CATA] = colossusSmash,
                [SAO.MOP] = { spellID = colossusSmash, option = { isNative = true } }, -- Button already glowing natively
            },
        }
    );
end

local function useTasteForBlood()
    local hash0Stacks = SAO:HashNameFromStacks(0);
    local hash5Stacks = SAO:HashNameFromStacks(5);

    SAO:CreateEffect(
        "taste_for_blood",
        SAO.MOP,
        60503, -- Taste for Blood (buff)
        "aura",
        {
            talent = 56636, -- Taste for Blood (passive)
            overlays = {
                default = { texture = "bandits_guile", position = "Left + Right (Flipped)", level = 4, scale = 0.9, option = false },
                { stacks = 1, position = "Left", option = { setupHash = hash0Stacks, testHash = hash5Stacks } },
                { stacks = 2 },
                { stacks = 3 },
                { stacks = 4 },
                { stacks = 5 },
            },
            button = overpower,
        }
    );
end

local function useBladestorm()
    if not SAO.IsProject(SAO.WRATH + SAO.CATA) then
        -- Although Bladestorm is supported in Mists of Pandaria and later, we are not interested in Bladestorm in those expansions
        return;
    end

    local bladestorm = 46924;

    -- Bladestorm texture orientation depends on race and gender
    -- Known limitation: orientation may be incorrect if the player changes race or gender
    -- It can be solved in theory, but it would probably require writing unhealthy code
    local race = select(3, UnitRace("player"));
    local gender = UnitSex("player");
    local ccw = { "Left (vFlipped)", "Right (Flipped)" };
    local cw  = { "Left", "Right (180)" };
    -- Table of positions
    -- Each row has the following structure:
    -- [race] = { unknown, male, female }
    local positions = {
        [1]  = { nil, ccw, ccw }, -- Human
        [2]  = { nil, ccw, ccw }, -- Orc
        [3]  = { nil, ccw, ccw }, -- Dwarf
        [4]  = { nil, ccw, ccw }, -- Night Elf
        [5]  = { nil, ccw, ccw }, -- Undead
        [6]  = { nil, ccw, ccw }, -- Tauren
        [7]  = { nil, ccw, ccw }, -- Gnome
        [8]  = { nil, ccw, cw  }, -- Troll
        [9]  = { nil, cw , cw  }, -- Goblin
        [10] = { nil, ccw, cw  }, -- Blood Elf
        [11] = { nil, ccw, ccw }, -- Draenei
        [22] = { nil, ccw, ccw }, -- Worgen
        -- Pandaren not included, because Bladestorm is not supported in Mists of Pandaria and later
        -- [24] = { nil, ccw, ccw }, -- Pandaren (Neutral)
        -- [25] = { nil, ccw, ccw }, -- Pandaren (Alliance)
        -- [26] = { nil, ccw, ccw }, -- Pandaren (Horde)
    };
    if not positions[race] then
        SAO:Error(Module, "Unknown race "..tostring((UnitRace("player"))));
        race = 2; -- Orc
    end
    if not positions[race][gender] then
        SAO:Error(Module, "Unknown gender "..tostring(gender));
        gender = 2; -- Male
    end

    SAO:CreateEffect(
        "bladestorm",
        SAO.WRATH + SAO.CATA,
        bladestorm, -- Bladestorm (ability)
        "aura",
        {
            overlays = {
                default = { texture = "bandits_guile", scale = 1.25, color = { 200, 200, 200 } },
                { position = positions[race][gender][1], option = false },
                { position = positions[race][gender][2], option = true },
            },
        }
    );
end

local function useBattleTrance()
    local battleTranceBuff = 12964;
    local battleTranceTalent = 12322;
    SAO:CreateEffect(
        "battle_trance",
        SAO.CATA,
        battleTranceBuff,
        "aura",
        {
            talent = battleTranceTalent,
            buttons = { heroicStrike, cleave },
        }
    );
end

local function useBloodsurge()
    -- Quick note: the ability is spelled "Bloodsurge" in Wrath+ and "Blood Surge" in Season of Discovery
    local hash0Stacks = SAO:HashNameFromStacks(0);
    local hash3Stacks = SAO:HashNameFromStacks(3);

    SAO:CreateEffect(
        "bloodsurge",
        SAO.SOD + SAO.WRATH_AND_ONWARD - SAO.RETAIL,
        {
            [SAO.SOD]   = 413399,
            [SAO.WRATH] = 46916,
            [SAO.CATA]  = 46916,
            [SAO.MOP]   = 46916,
        },
        "aura",
        {
            talent = {
                [SAO.SOD]   = 413380,
                [SAO.WRATH] = 46913,
                [SAO.CATA]  = 46913,
                [SAO.MOP]   = 46915,
            },
            overlays = {
                [SAO.SOD+SAO.WRATH] = { texture = "blood_surge", position = "Top" },
                [SAO.CATA] = { texture = "blood_surge", position = "Left + Right (Flipped)" }, -- Left/Right because texture orientation has changed
                [SAO.MOP]  = {
                    { stacks = 1, texture = "blood_surge", position = "Left",                   option = false },
                    { stacks = 2, texture = "blood_surge", position = "Left + Right (Flipped)", option = false },
                    { stacks = 3, texture = "blood_surge", position = "Left + Right (Flipped)", option = { setupHash = hash0Stacks, testHash = hash3Stacks } },
                },
            },
            buttons = {
                [SAO.SOD+SAO.WRATH+SAO.CATA] = slam,
                [SAO.MOP] = { spellID = wildStrike, option = { isNative = true } }, -- Already glowing natively in Mists of Pandaria and later
            },
        }
    );
end

local function useSwordAndBoard()
    SAO:CreateEffect(
        "sword_and_board",
        SAO.SOD + SAO.WRATH_AND_ONWARD - SAO.RETAIL,
        {
            [SAO.SOD]   = 426979,
            [SAO.WRATH] = 50227,
            [SAO.CATA]  = 50227,
            [SAO.MOP]   = 50227,
        },
        "aura",
        {
            talent = {
                [SAO.SOD]   = 426978,
                [SAO.WRATH] = 46951, -- Rank 1
                [SAO.CATA]  = 46951, -- Rank 1
                [SAO.MOP]   = 46953,
            },
            overlay = { texture = "sword_and_board", position = "Left + Right (Flipped)" },
            buttons = {
                [SAO.SOD + SAO.WRATH + SAO.CATA] = shieldSlam,
                [SAO.MOP] = { spellID = shieldSlam, option = { isNative = true } }, -- Already glowing natively in Mists of Pandaria and later
            },
        }
    );
end

local function useUltimatum()
    local ultimatumBuff = 122510;
    local ultimatumTalent = 122509;

    SAO:CreateEffect(
        "ultimatum",
        SAO.MOP,
        ultimatumBuff,
        "aura",
        {
            talent = ultimatumTalent,
            overlay = { texture = "ultimatum", position = "Top" },
            buttons = { heroicStrike, cleave, default = { option = { isNative = true } } }, -- Buttons already glowing natively
        }
    );
end

local function useIncite()
    local inciteBuff = 86627;
    local inciteTalent = 50685; -- Rank 1

    SAO:CreateEffect(
        "incite",
        SAO.CATA,
        inciteBuff,
        "aura",
        {
            talent = inciteTalent,
            button = heroicStrike,
        }
    );
end

local function useGlyphOfIncite()
    local glyphOfInciteBuff = 122016;
    local glyphOfInciteTalent = 122013;

    SAO:CreateEffect(
        "glyph_of_incite",
        SAO.MOP,
        glyphOfInciteBuff,
        "aura",
        {
            talent = glyphOfInciteTalent,
            buttons = { heroicStrike, cleave },
        }
    );
end

local function useRegicide()
    local regicideBuff = 1231436;

    SAO:CreateEffect(
        "regicide_warrior",
        SAO.SOD,
        regicideBuff,
        "aura",
        {
            overlay = { texture = "sudden_death", position = "Left + Right (Flipped)" },
            button = execute,
        }
    );
end

local function useEnchants()
    SAO:CreateCrusaderEffect();
end

local function registerClass(self)
    -- Counters
    useOverpower();
    useExecute();
    useRevenge();
    useVictoryRush();
    useRagingBlow();

    -- Arms
    useSuddenDeath();
    useTasteForBlood();
    useBladestorm();

    -- Fury
    useBattleTrance();
    useBloodsurge();

    -- Protection
    useSwordAndBoard();
    useUltimatum();
    useIncite();

    -- Talents
    useGlyphOfIncite();

    -- Items
    useRegicide();
    useEnchants();
end

SAO.Class["WARRIOR"] = {
    ["Register"] = registerClass,
    ["COMBAT_LOG_EVENT_UNFILTERED"] = compatibleWithCustomHandlers and customCLEU or nil,
    ["PLAYER_LOGIN"] = compatibleWithCustomHandlers and customLogin or nil,
    ["PLAYER_TARGET_CHANGED"] = compatibleWithCustomHandlers and retarget or nil,
    ["UNIT_HEALTH"] = compatibleWithCustomHandlers and unitHealth or nil,
    ["UNIT_HEALTH_FREQUENT"] = compatibleWithCustomHandlers and (not SAO.HasMidnightEvents()) and unitHealthFrequent or nil,
}
