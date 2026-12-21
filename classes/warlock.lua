local AddonName, SAO = ...
local Module = "warlock"

-- Optimize frequent calls
local UnitCanAttack = UnitCanAttack
local UnitHealth = UnitHealth
local UnitHealthMax = UnitHealthMax

local WARLOCK_SPEC_AFFLICTION = SAO.TALENT.SPEC_1;
local WARLOCK_SPEC_DEMONOLOGY = SAO.TALENT.SPEC_2;
local WARLOCK_SPEC_DESTRUCTION = SAO.TALENT.SPEC_3;

local chaosBoltCata = 50796;
local chaosBoltMoP = 116858;
local conflagrateFAB = 108685;
local curseElementsFAB = 104225;
local curseEnfeeblementFAB = 109468;
local drainSoul = 1120;
local felFlame = 77799;
local felSpark = 89937;
local hellfire = 1949;
local immolateFAB = 108686;
local incinerate = 29722;
local incinerateFAB = 114654;
local rainOfFire = 104232;
local shadowBolt = 686;
local shadowburn = 17877;
local shadowCleave = 403841;
local seedOfCorruption = 27285;
local soulFire = 6353;
local soulSwap = 86121;

-- Pre-MoP buffs
local moltenCoreBuff = { 47383, 71162, 71165 };
local decimationBuff = { 63165, 63167 };
local backdraftBuff = { 54274, 54276, 54277 };

-- Mists of Pandaria buffs
local moltenCoreOrange = 122355;
local moltenCoreGreen = 140074;

local requiresDrainSoulHandler = SAO.IsWrath() or SAO.IsCata();

--[[
    DrainSoulHandler evaluates when the Drain Soul button should glow
    because the target has 25% health or less. Only in Wrath Classic.

    The following conditions must be met:
    - the current target can be attacked
    - the current target has 25% or less than 25% health

    This stops if either:
    - the target cannot be attacked
    - the target is healed over 25% health
]]
local DrainSoulHandler = {

    initialized = false,

    -- Methods

    checkOption = function(option)
        if option == "spec:1/2/3" then
            -- Always glow if 'all specs' option is chosen
            return true;
        elseif option == "spec:1" then
            -- If 'affliction only' option is chosen, check if Affliction is the majority spec
            local afflictionPoints = SAO:GetTotalPointsInTree(1);
            local demonologyPoints = SAO:GetTotalPointsInTree(2);
            local destructionPoints = SAO:GetTotalPointsInTree(3);
            return afflictionPoints > demonologyPoints and afflictionPoints > destructionPoints;
        end
        return false;
    end,

    init = function(self, id, name)
        SAO.GlowInterface:bind(self);
        self:initVars(id, name, false, nil, {
            SAO:SpecVariantValue({ 1 }),
            SAO:SpecVariantValue({ 1, 2, 3 }),
        }, self.checkOption);
        self.initialized = true;
    end,

    checkTargetHealth = function(self)
        local canExecute = false;

        if UnitCanAttack("player", "target") then
            local hp = UnitHealth("target");
            local hpMax = UnitHealthMax("target");
            canExecute = hp > 0 and hp/hpMax <= 0.25;
        end

        if canExecute and not self.glowing then
            self:glow();
        elseif not canExecute and self.glowing then
            self:unglow();
        end
    end,
}

local function customLogin(self, ...)
    -- Drain Soul is empowered on low health enemies only in Wrath Classic and Cataclysm Classic
    local spellName = self:GetSpellName(drainSoul);
    if spellName then
        -- Must register glowing buttons manually, because Drain Soul is not registered by an aura/counter/etc.
        self:RegisterGlowIDs({ spellName });
        local allSpellIDs = self:GetSpellIDsByName(spellName);
        for _, oneSpellID in ipairs(allSpellIDs) do
            self:AwakeButtonsBySpellID(oneSpellID);
        end
        -- Initialize handler
        DrainSoulHandler:init(drainSoul, spellName);
    end
end

local function retarget(self, ...)
    if DrainSoulHandler.initialized then
        DrainSoulHandler:checkTargetHealth();
    end
end

local function unitHealth(self, unitID)
    if DrainSoulHandler.initialized and unitID == "target" then
        DrainSoulHandler:checkTargetHealth();
    end
end

local function unitHealthFrequent(self, unitID)
    if self:IsResponsiveMode() then
        unitHealth(self, unitID);
    end
end

local function useDrainSoul(self)
    self:CreateEffect(
        "drain_soul",
        SAO.SOD + SAO.MOP_AND_ONWARD - SAO.RETAIL,
        drainSoul,
        "execute",
        {
            execThreshold = 20,
            requireTalent = SAO.IsSoD(), -- No need for a talent in Mists of Pandaria because Drain Soul is available to Affliction warlocks only
            talent = {
                [SAO.SOD] = 403511, -- Soul Siphon (rune)
                -- [SAO.MOP_AND_ONWARD] = WARLOCK_SPEC_AFFLICTION, -- Affliction (spec) -- See comment in requireTalent
                [SAO.MOP_AND_ONWARD] = drainSoul, -- Use spell ID to avoid issues - it should be chosen by default, except when there is a table
            },
            button = drainSoul,
        }
    );
end

local function useEyeOfKilrogg(self)
    self:CreateEffect(
        "eye_of_kilrogg",
        SAO.ALL_PROJECTS,
        126, -- Eye of Kilrogg (buff)
        "aura",
        {
            overlay = { texture = "generictop_01", position = "Top", color = { 64, 255, 64 }, pulse = false },
        }
    );
end

local function useNightfall(self)
    local SAO_UP_UNTIL_CATA = SAO.FOREVER + SAO.ERA + SAO.TBC + SAO.WRATH + SAO.CATA; -- Also implicitly matches SAO.SOD, thanks to SAO.ERA
    self:CreateEffect(
        "nightfall",
        SAO.ALL_PROJECTS - SAO.RETAIL,
        17941, -- Shadow Trance (buff)
        "aura",
        {
            talent = {
                [SAO_UP_UNTIL_CATA] = 18094, -- Nightfall (talent)
                [SAO.MOP] = 108558, -- Nightfall (passive)
            },
            overlays = {
                default = { texture = "nightfall", position = "Left + Right (Flipped)" },
                [SAO_UP_UNTIL_CATA] = { pulse = true },
                [SAO.MOP_AND_ONWARD] = { pulse = false, scale = 0.8, level = 4 },
            },
            buttons = {
                [SAO_UP_UNTIL_CATA - SAO.FOREVER] = shadowBolt,
                [SAO.SOD] = shadowCleave,
            },
        }
    );
end

local function useSoulburn(self)
    self:CreateEffect(
        "soulburn",
        SAO.CATA + SAO.MOP,
        74434, -- Soulburn (buff)
        "aura",
        {
            overlay = { texture = "shadow_word_insanity", position = "Left + Right (Flipped)", level = 2, pulse = false, scale = 1.1, color = { 222, 222, 222 } },
            -- buttons = { ... }, -- Buttons already glowing natively
        }
    );
end

local function useSoulSwap(self)
    self:CreateEffect(
        "soul_swap",
        SAO.MOP,
        86211, -- Soul Swap (buff)
        "aura",
        {
            overlay = { texture = "sudden_doom", position = "Left + Right (Flipped)", scale = 1.25 },
            button = soulSwap,
        }
    );
end

local function registerMoltenCore(self, rank)
    local moltenCoreName = { "molten_core_low", "molten_core_medium", "molten_core_high" };
    local overlayOption = (rank == 3) and { setupHash = SAO:HashNameFromStacks(0), testHash = SAO:HashNameFromStacks(3) };
    local buttonOption = rank == 3;

    self:CreateEffect(
        moltenCoreName[rank],
        SAO.WRATH + SAO.CATA,
        moltenCoreBuff[rank], -- Molten Core (buff) rank 1, 2 or 3
        "aura",
        {
            talent = 47245, -- Molten Core (talent)
            overlays = {
                { stacks = 1, texture = "molten_core", position = "Left", option = false },
                { stacks = 2, texture = "molten_core", position = "Left + Right (Flipped)", option = false },
                { stacks = 3, texture = "molten_core", position = "Left + Right (Flipped)", option = overlayOption }, -- Same visuals as 2 charges
            },
            buttons = {
                default = { option = buttonOption },
                [SAO.WRATH] = { incinerate, soulFire },
                [SAO.CATA] = { incinerate },
            },
        }
    );
end

local function useMoltenCore(self)
    if self.IsWrath() or self.IsCata() then
        self:AddOverlayLink(moltenCoreBuff[3], moltenCoreBuff[1]);
        self:AddOverlayLink(moltenCoreBuff[3], moltenCoreBuff[2]);
        self:AddGlowingLink(moltenCoreBuff[3], moltenCoreBuff[1]);
        self:AddGlowingLink(moltenCoreBuff[3], moltenCoreBuff[2]);

        registerMoltenCore(self, 1); -- 1/3 talent point
        registerMoltenCore(self, 2); -- 2/3 talent points
        registerMoltenCore(self, 3); -- 3/3 talent points
    end

    if SAO.IsMoP() then
        local hash0Stacks = self:HashNameFromStacks(0);
        local hash2Stacks = self:HashNameFromStacks(2);

        local handler = {
            onAboutToApplyHash = function(hashCalculator)
                -- Cap at 2 stacks, that's enough for the purpose of selecting visuals
                -- And it removes weird re-animations, sounds, etc. when going from e.g. 2 to 3 charges
                local mustRefresh = false;

                local currentStacks = hashCalculator:getAuraStacks();
                if type(currentStacks) == 'number' and currentStacks > 2 then
                    hashCalculator:setAuraStacks(2);
                    if hashCalculator.lastAuraStacks ~= currentStacks then
                        mustRefresh = true;
                    end
                end
                hashCalculator.lastAuraStacks = currentStacks;

                return mustRefresh;
            end,
        };

        self:CreateEffect(
            "molten_core",
            SAO.MOP,
            moltenCoreOrange, -- Molten Core (buff), from either Decimation (passive) or Molten Core (passive); yes, this is confusing
            "aura",
            {
                aka = 126090, -- Molten Core (2nd charge)
                overlays = {
                    default = { texture = "molten_core", option = false },
                    { stacks = 1, position = "Left" },
                    { stacks = 2, position = "Left + Right (Flipped)", option = { setupHash = hash0Stacks, testHash = hash2Stacks } },
                },
                button = { spellID = soulFire, option = { isNative = true } }, -- Already glowing natively
                handler = handler,
            }
        );

        self:CreateEffect(
            "molten_core_red",
            SAO.MOP,
            moltenCoreGreen, -- Molten Core Green
            "aura",
            {
                aka = 140075, -- Molten Core Green (2nd charge)
                overlays = {
                    default = { texture = "molten_core_green", option = false },
                    { stacks = 1, position = "Left" },
                    { stacks = 2, position = "Left + Right (Flipped)" }, -- No option for green, will use option from non-green Molten Core
                },
                button = { spellID = soulFire, option = false }, -- Already glowing natively, should be option = { isNative = true } but option is false
                handler = handler,
            }
        );

        self:AddOverlayLink(moltenCoreOrange, moltenCoreGreen);
        -- self:AddGlowingLink(moltenCoreOrange, moltenCoreGreen); -- No glowing buttons
    end
end

-- Fix issue with the 10th stack of Molten Core not getting a proper SPELL_AURA_REFRESH
local function unitAura(self, unitTarget, updateInfo)
    if UnitIsUnit(unitTarget, "player") then
        if updateInfo and updateInfo.updatedAuraInstanceIDs then
            for _, id in ipairs(updateInfo.updatedAuraInstanceIDs) do
                local auraData = C_UnitAuras.GetAuraDataByAuraInstanceID("player", id);

                if auraData -- Has aura information? (should always be valid at this point)
                and (auraData.spellId == moltenCoreOrange or auraData.spellId == moltenCoreGreen) -- Does it concern Molten Core?
                and auraData.applications >= 10 -- Have we reached the 10th stack?
                then
                    local bucket = self:GetBucketBySpellID(auraData.spellId);
                    if bucket then
                        bucket:refresh();
                        SAO:Debug(Module, string.format("Refreshing the %dth stack of %d", auraData.applications, auraData.spellId));
                    end
                end
            end
        end
    end
end

local function registerDecimation(self, rank)
    local decimationName = { "decimation_low", "decimation_high" };

    self:CreateEffect(
        decimationName[rank],
        SAO.WRATH + SAO.CATA,
        decimationBuff[rank], -- Decimation (buff) rank 1 or 2
        "aura",
        {
            talent = 63156, -- Decimation (talent)
            overlay = { texture = "impact", position = "Top", scale = 0.8, option = (rank == 2) },
            button = { spellID = soulFire, option = (rank == 2) },
        }
    );
end

local function useDecimation(self)
    if self.IsWrath() or self.IsCata() then
        self:AddOverlayLink(decimationBuff[2], decimationBuff[1]);
        self:AddGlowingLink(decimationBuff[2], decimationBuff[1]);

        registerDecimation(self, 1); -- 1/2 talent point
        registerDecimation(self, 2); -- 2/2 talent points
    elseif self.IsSoD() or self.IsForever() then
        self:CreateEffect(
            "decimation",
            SAO.FOREVER + SAO.SOD,
            440873, -- Decimation (buff)
            "aura",
            {
                talent = 440870, -- Decimation (rune)
                overlay = { texture = "impact", position = "Top", scale = 0.8 },
                buttons = {
                    [SAO.SOD] = { spellID = soulFire },
                },
            }
        );
    end
end

local function useDemonicRebirth(self)
    self:CreateEffect(
        "demonic_rebirth",
        SAO.CATA + SAO.MOP,
        88448, -- Demonic Rebirth
        "aura",
        {
            overlay = { texture = "dark_transformation", position = "Top", scale = 1.2, color = { 222, 222, 222 }, level = 2 },
            -- buttons = { ... }, -- All buttons of summons are already glowing natively
        }
    );
end

local function registerBackdraft(self, rank)
    local backdraftName = { "backdraft_low", "backdraft_medium", "backdraft_high" };

    self:CreateEffect(
        backdraftName[rank],
        SAO.CATA,
        backdraftBuff[rank], -- Backdraft (buff) rank 1, 2 or 3
        "aura",
        {
            talent = 47258, -- Backdraft (talent)
            buttons = {
                default = { option = (rank == 3) },
                [SAO.CATA] = { shadowBolt, incinerate, chaosBoltCata },
            },
        }
    );
end

local function useBackdraft(self)
    if self.IsCata() then
        self:AddOverlayLink(backdraftBuff[3], backdraftBuff[1]);
        self:AddOverlayLink(backdraftBuff[3], backdraftBuff[2]);
        self:AddGlowingLink(backdraftBuff[3], backdraftBuff[1]);
        self:AddGlowingLink(backdraftBuff[3], backdraftBuff[2]);

        registerBackdraft(self, 1); -- 1/3 talent point
        registerBackdraft(self, 2); -- 2/3 talent points
        registerBackdraft(self, 3); -- 3/3 talent points
    else
        self:CreateEffect(
            "backdraft",
            SAO.MOP,
            117828, -- Backdraft (buff)
            "aura",
            {
                talent = 117896, -- Backdraft (passive)
                buttons = {
                    { stacks = 0, spellID = incinerate }, -- stacks == 0 to remove confusion from options, but in practice it will use stacks == 1
                    { stacks = 3, spellID = chaosBoltMoP },
                },
                handler = {
                    onAboutToApplyHash = function(hashCalculator)
                        -- 1 or 2 -> 1 stack
                        -- 3 or more -> 3 stacks
                        -- This helps selecting the right visuals without multiplying too much buttons = { ... }
                        -- It also reduces the risk of having weird flickers when transitioning
                        local mustRefresh = false;

                        local currentStacks = hashCalculator:getAuraStacks();

                        if type(currentStacks) == 'number' then
                            if currentStacks == 2 then
                                hashCalculator:setAuraStacks(1);
                            elseif currentStacks > 3 then
                                hashCalculator:setAuraStacks(3);
                            end

                            if hashCalculator.lastAuraStacks ~= currentStacks then
                                mustRefresh = true;
                            end
                        end

                        hashCalculator.lastAuraStacks = currentStacks;

                        return mustRefresh;
                    end,
                },
            }
        );
    end
end

local function useShadowburn(self)
    self:CreateEffect(
        "shadowburn",
        SAO.CATA,
        shadowburn,
        "counter"
    );
end

local function useBacklash(self)
    local backlashOrange = 34936;
    local backlashGreen = 140076;

    self:CreateEffect(
        "backlash",
        SAO.TBC + SAO.WRATH + SAO.CATA + SAO.MOP,
        backlashOrange, -- Backlash (buff)
        "aura",
        {
            talent = {
                [SAO.TBC + SAO.WRATH + SAO.CATA] = 34935, -- Backlash (talent)
                [SAO.MOP] = 108563, -- Backlash (passive)
            },
            overlay = { texture = "backlash", position = "Top" },
            buttons = {
                [SAO.TBC + SAO.WRATH + SAO.CATA] = { shadowBolt, incinerate },
                [SAO.MOP] = { spellID = incinerate, option = { isNative = true } }, -- Already glowing natively
            },
        }
    );

    if SAO.IsMoP() then
        self:CreateEffect(
            "backlash_green",
            SAO.MOP,
            backlashGreen, -- Backlash (buff)
            "aura",
            {
                talent = 108563, -- Backlash (passive)
                overlay = { texture = "backlash_green", position = "Top", option = false }, -- No option for green, will use option from non-green Backlash
                button = { spellID = incinerate, option = false }, -- Already glowing natively, should be option = { isNative = true } but option is false
            }
        );

        self:AddOverlayLink(backlashOrange, backlashGreen);
        -- self:AddGlowingLink(backlashOrange, backlashGreen); -- No glowing buttons
    end
end

local function useEmpoweredImp(self)
    self:CreateEffect(
        "empowered_imp",
        SAO.WRATH + SAO.CATA,
        47283, -- Empowered Imp (buff)
        "aura",
        {
            talent = 47220, -- Empowered Imp (talent)
            overlay = { texture = "imp_empowerment", position = "Left + Right (Flipped)" },
            buttons = {
                [SAO.CATA] = soulFire,
            }
        }
    );
end

local function useFireAndBrimstone(self)
    self:CreateEffect(
        "fire_and_brimstone",
        SAO.MOP,
        108683, -- Fire and Brimstone (buff)
        "aura",
        {
            overlay = { texture = "imp_empowerment", position = "Left + Right (Flipped)", level = 2, pulse = false, scale = 1.1, color = { 222, 222, 222 } },
            buttons = { immolateFAB, incinerateFAB, conflagrateFAB, curseElementsFAB, curseEnfeeblementFAB },
        }
    );
end

local function useMannorothsFury(self)
    self:CreateEffect(
        "mannoroths_fury",
        SAO.MOP,
        108508, -- Mannoroth's Fury (buff)
        "aura",
        {
            overlays = {
                { texture = "ultimatum", position = "Left (CCW)", level = 1, pulse = false, scale = 1.4, color = { 150, 255, 150 } },
                { texture = "ultimatum", position = "Right (CW)", level = 1, pulse = false, scale = 1.4, color = { 150, 255, 150 }, option = false },
            },
            buttons = { hellfire, seedOfCorruption, rainOfFire },
        }
    );
end

local function useFelSpark(self)
    self:CreateEffect(
        "fel_spark",
        SAO.CATA,
        felSpark,
        "aura",
        {
            overlays = {
                { stacks = 1, texture = "impact", position = "Left (CCW)", scale = 0.6, color = { 22, 222, 122 }, option = false },
                { stacks = 2, texture = "impact", position = "Left (CCW)", scale = 0.6, color = { 22, 222, 122 }, option = false },
                { stacks = 2, texture = "impact", position = "Right (CW)", scale = 0.6, color = { 22, 222, 122 }, option = { setupHash = self:HashNameFromStacks(0), testHash = self:HashNameFromStacks(2) } },
            },
            button = felFlame,
        }
    );
end

local function registerClass(self)
    -- Baseline
    useDrainSoul(self);
    useEyeOfKilrogg(self);

    -- Affliction
    useNightfall(self); -- a.k.a. Shadow Trance
    useSoulburn(self);
    useSoulSwap(self);

    -- Demonology
    useMoltenCore(self);
    useDecimation(self);
    useDemonicRebirth(self);

    -- Destruction
    useBackdraft(self);
    useShadowburn(self);
    useBacklash(self);
    useEmpoweredImp(self);
    useFireAndBrimstone(self);

    -- Talents
    useMannorothsFury(self);

    -- Tier 11
    useFelSpark(self);

    -- Items / Enchantments
    self:CreateRevelationEffect("revelation_warlock", 1323392); -- 1323392 Warlock buff
    self:CreateInsightEffect("insight_warlock");
    self:CreateDarkmoonBlueDragonEffect();
end

local function loadOptions(self)
    if DrainSoulHandler.initialized then
        self:AddGlowingOption(nil, DrainSoulHandler.optionID, drainSoul, nil, SAO:ExecuteBelow(25), DrainSoulHandler.variants);
    end
end

SAO.Class["WARLOCK"] = {
    ["Register"] = registerClass,
    ["LoadOptions"] = loadOptions,
    -- Events used by DrainSoulHandler
    ["PLAYER_LOGIN"] = requiresDrainSoulHandler and customLogin or nil,
    ["PLAYER_TARGET_CHANGED"] = requiresDrainSoulHandler and retarget or nil,
    ["UNIT_HEALTH"] = requiresDrainSoulHandler and unitHealth or nil,
    ["UNIT_HEALTH_FREQUENT"] = requiresDrainSoulHandler and (not SAO.HasMidnightEvents()) and unitHealthFrequent or nil,
    -- Event used to fix the 10th stack of Molten Core; will be pointless when the addon will read all auras from UNIT_AURA
    ["UNIT_AURA"] = SAO.IsMoP() and SAO.AURASTACKS.LEGACY and unitAura or nil, -- Deprecated, but kept while Modern Aura Stacks system is being tested
}
