local AddonName, SAO = ...
local Module = "paladin"

local avengersShield = 31935;
local divineLight = 82326;
local divineStorm = SAO.IsSoD() and 407778 or 53385;
local eternalFlame = 114163;
local exorcism = 879;
local flashOfLight = 19750;
local holyLight = 635;
local holyRadiance = 82327;
local holyShock = 20473;
local how = 24275;
local inquisition = 84963;
local lightOfDawn = 85222;
local prayForLight = 1298728;
local righteousness = 1299090;
local shieldOfTheRighteous = 53600;
local templarsVerdict = 85256;
local wordOfGlory = 85673;
local zealotry = 85696;

local handlerTruncateTo3HolyPower = {
    [SAO.MOP_AND_ONWARD] = {
        onAboutToApplyHash = function(hashCalculator)
            local holyPower = hashCalculator:getHolyPower();
            if type(holyPower) == 'number' and holyPower > 3 then
                -- Virtually cap holy power at 3
                hashCalculator:setHolyPower(3);
            end
        end
    },
}

local function useHolyPowerTracker()
    local holyPower = 85247; -- Not a real aura or action, but the game client has it

    local overlays = {}
    for hp=1,3 do
        local texture = "surge_of_light";
        local scale = 0.4 + 0.1*hp; -- 50%, 60%, 70%
        local pulse = hp == 3;
        tinsert(overlays, { holyPower = hp, texture = texture, position = "Left (vFlipped)", level = 4, scale = scale, pulse = pulse });
        tinsert(overlays, { holyPower = hp, texture = texture, position = "Right (180)",     level = 4, scale = scale, pulse = pulse, option = false });
    end

    SAO:CreateEffect(
        "holy_power_tracker",
        SAO.CATA_AND_ONWARD,
        holyPower,
        "generic",
        {
            useHolyPower = true,
            overlays = overlays,

            handlers = handlerTruncateTo3HolyPower,
        }
    );
end

local function useHammerOfWrath()
    if false
    or SAO.IsProject(SAO.MOP_AND_ONWARD - SAO.RETAIL) -- Keep this comment for isNative = true
    then
        SAO:CreateEffect(
            "how",
            SAO.MOP_AND_ONWARD - SAO.RETAIL, -- Already glowing natively by the game client in Mists of Pandaria and onward
            how,
            "counter",
            {
                buttonOption = { isNative = true }, -- Button already glowing natively by the game client
            }
        );
    else
        SAO:CreateEffect(
            "how",
            SAO.ALL_PROJECTS - SAO.MOP_AND_ONWARD, -- Already glowing natively by the game client in Mists of Pandaria and onward
            how,
            "counter"
        );
    end
end

local function useHolyShock()
    SAO:CreateEffect(
        "holy_shock",
        SAO.ALL_PROJECTS,
        holyShock,
        "counter",
        { combatOnly = true }
    );
end

local function useExorcism()
    SAO:CreateEffect(
        "exorcism",
        SAO.ALL_PROJECTS - SAO.RETAIL,
        exorcism,
        "counter",
        {
            combatOnly = true,

            -- For Era and TBC, Exorcism can only be cast on Undead or Demon targets
            useCustom = SAO.IsProject(SAO.FOREVER + SAO.ERA + SAO.TBC),
            custom = SAO.VariableHelpers.custom.createPropForExorcim(),
        }
    );
end

local function useHolySpender(name, spellID, project)
    SAO:CreateEffect(
        name,
        project or SAO.CATA_AND_ONWARD,
        spellID,
        "counter",
        {
            useHolyPower = true,
            holyPower = 3,

            handlers = handlerTruncateTo3HolyPower,
        }
    );
end

local function useDivineStorm()
    if SAO.IsProject(SAO.MOP_AND_ONWARD) then
        useHolySpender("divine_storm", divineStorm);
    else
        SAO:CreateEffect(
            "divine_storm",
            SAO.SOD + SAO.WRATH + SAO.CATA,
            divineStorm,
            "counter",
            { combatOnly = true }
        );
    end
end

local function useJudgementsOfThePure()
    local judgementOfLight, judgementOfWisdom, judgementOfJustice = 20271, 53408, 53407; -- Spells for Wrath
    local judgement = 20271; -- Unique spell for Cataclysm
    local judgementsOfThePureBuff = 53657;
    local judgementsOfThePureTalent = 53671;

    SAO:CreateEffect(
        "jotp",
        SAO.WRATH + SAO.CATA,
        judgementsOfThePureBuff,
        "aura",
        {
            talent = judgementsOfThePureTalent,
            requireTalent = true,
            combatOnly = true,
            buttons = {
                default = { stacks = -1 }, -- -1 means 'buff missing'
                [SAO.WRATH] = { judgementOfLight, judgementOfWisdom, judgementOfJustice },
                [SAO.CATA] = judgement,
            }
        }
    );
end

local function useInfusionOfLight()
    if SAO.IsProject(SAO.MOP_AND_ONWARD) then
        local infusionOfLightBuff = 54149;
        local infusionOfLightTalent = 53576;

        SAO:CreateEffect(
            "infusion_of_light",
            SAO.MOP_AND_ONWARD,
            infusionOfLightBuff,
            "aura",
            {
                talent = infusionOfLightTalent,
                overlay = { texture = "daybreak", position = "Left + Right (Flipped)" },
                buttons = { holyLight, divineLight, holyRadiance, default = { option = { isNative = true } } }, -- Buttons already glowing natively by the game client
            }
        );
    else
        local infusionOfLightBuff1 = 53672;
        local infusionOfLightBuff2 = 54149;
        local infusionOfLightTalent = 53569;

        SAO:CreateLinkedEffects(
            "infusion_of_light",
            SAO.WRATH_AND_ONWARD,
            { infusionOfLightBuff1, infusionOfLightBuff2 },
            "aura",
            {
                talent = infusionOfLightTalent,
                overlays = {
                    [SAO.WRATH] = { texture = "daybreak", position = "Left + Right (Flipped)" },
                    [SAO.CATA]  = { texture = "denounce", position = "Top" },
                },
                buttons = {
                    [SAO.WRATH] = { flashOfLight, holyLight },
                    [SAO.CATA]  = { flashOfLight, holyLight, divineLight, holyRadiance },
                },
            }
        );

        SAO:CreateEffect(
            "infusion_of_light",
            SAO.FOREVER,
            437063, -- Infusion of Light (buff)
            "aura",
            {
                aka = infusionOfLightBuff1, -- Legacy Infusion of Light buff ID
                talent = 426065, -- Infusion of Light (talent)
                overlay = { texture = "daybreak", position = "Left + Right (Flipped)" },
                -- button = holyLight,
            }
        );
    end
end

local function useDaybreak()
    SAO:CreateEffect(
        "daybreak",
        SAO.CATA_AND_ONWARD - SAO.RETAIL,
        88819, -- Daybreak (buff)
        "aura",
        {
            talent = { -- Daybreak (talent)
                [SAO.CATA] = 88820,
                [SAO.MOP_AND_ONWARD] = 88821,
            },
            action = holyShock,
            actionUsable = true,
            overlays = {
                [SAO.CATA] = { texture = "daybreak", position = "Left + Right (Flipped)" },
                [SAO.MOP_AND_ONWARD] = { texture = "eclipse_sun", position = "Top (CW)", scale = 0.8, level = 2 },
            },
            buttons = {
                [SAO.CATA] = holyShock,
                [SAO.MOP_AND_ONWARD] = { spellID = holyShock, option = { isNative = true } }, -- Button already glowing natively by the game client
            }
        }
    );
end

local function usePrayForLight()
    SAO:CreateEffect(
        "pray_for_light",
        SAO.TITAN,
        righteousness,
        "aura",
        {
            action = prayForLight,
            actionUsable = true,
            button = { stacks = 5, spellID = prayForLight },
        }
    );
end

local function useGrandCrusader()
    SAO:CreateEffect(
        "grand_crusader",
        SAO.CATA_AND_ONWARD,
        85416, -- Grand Crusader (buff)
        "aura",
        {
            talent = { -- Grand Crusader (talent)
                [SAO.CATA] = 75806,
                [SAO.MOP_AND_ONWARD] = 85043,
            },
            overlay = { texture = "grand_crusader", position = "Left + Right (Flipped)" },
            buttons = {
                [SAO.CATA] = avengersShield,
                [SAO.MOP_AND_ONWARD] = { spellID = avengersShield, option = { isNative = true } }, -- Button already glowing natively by the game client
            },
        }
    );
end

local function useCrusade()
    SAO:CreateEffect(
        "crusade",
        SAO.CATA,
        94686, -- Crusader (buff)
        "aura",
        {
            talent = 31866, -- Crusade (talent),
            button = holyLight
        }
    );
end

local function useDivinePurpose()
    SAO:CreateEffect(
        "divine_purpose",
        SAO.CATA_AND_ONWARD - SAO.RETAIL,
        90174, -- Divine Purpose (buff)
        "aura",
        {
            talent = {
                [SAO.CATA] = 85117, -- Divine Purpose (talent)
                [SAO.MOP_AND_ONWARD] = 86172, -- Divine Purpose (passive)
            },
            overlay = { texture = "hand_of_light", position = "Top" },
            buttons = {
                [SAO.CATA]           = { wordOfGlory, templarsVerdict, inquisition, zealotry },
                [SAO.MOP_AND_ONWARD] = { wordOfGlory, templarsVerdict, inquisition,           lightOfDawn, shieldOfTheRighteous, divineStorm, eternalFlame },
            },
        }
    );
end

local function useDivineCrusader()
    SAO:CreateEffect(
        "divine_crusader",
        SAO.MOP,
        144595, -- Divine Crusader (buff)
        "aura",
        {
            overlay = { texture = "white_tiger", position = "Left + Right (Flipped)", scale = 1.4, level = 6 },
            button = divineStorm,
        }
    );
end

local function registerArtOfWar(name, project, buff, glowingButtons, defaultOverlay, defaultButton)
    SAO:CreateEffect(
        name,
        project,
        buff,
        "aura",
        {
            talent = 53486, -- The Art of War (talent)
            overlays = {
                default = defaultOverlay,
                [project] = { texture = "art_of_war", position = "Left + Right (Flipped)" },
            },
            buttons = {
                default = defaultButton,
                [project] = glowingButtons,
            },
        }
    );
end

local function useArtOfWar()
    if SAO.IsWrath() then
        local artOfWarBuff1 = 53489;
        local artOfWarBuff2 = 59578;

        SAO:AddOverlayLink(artOfWarBuff2, artOfWarBuff1);
        SAO:AddGlowingLink(artOfWarBuff2, artOfWarBuff1);

        -- 1/2 talent point: smaller, does not pulse, no options (because linked to higher rank)
        registerArtOfWar("art_of_war_low", SAO.WRATH, artOfWarBuff1, { flashOfLight, exorcism }, { scale = 0.6, pulse = false, option = false }, { option = false });

        -- 2/2 talent points
        registerArtOfWar("art_of_war_high", SAO.WRATH, artOfWarBuff2, { flashOfLight, exorcism });
    elseif SAO.IsCata() then
        SAO:CreateEffect(
            "art_of_war",
            SAO.CATA,
            59578, -- The Art of War (buff)
            "aura",
            {
                talent = 53486, -- The Art of War (talent)
                overlay = { texture = "art_of_war", position = "Left + Right (Flipped)" },
                button = exorcism,
            }
        );
    elseif SAO.IsProject(SAO.MOP_AND_ONWARD - SAO.RETAIL) then
        SAO:CreateEffect(
            "art_of_war",
            SAO.MOP_AND_ONWARD - SAO.RETAIL,
            59578, -- The Art of War (buff)
            "native",
            {
                talent = 87138, -- The Art of War (passive)
                overlay = { texture = "art_of_war", position = "Left + Right (Flipped)" },
                button = { spellID = exorcism, option = { isNative = true } }, -- Button already glowing natively by the game client
            }
        );
    end
end

local unsealedWrathEchoes = {
    { spellID = 1311703, color = { 242, 77, 12 } }, -- Echo of Command
    { spellID = 1311701, color = { 144, 42, 4 } }, -- Echo of Fury
    { spellID = 1311704, color = { 190, 195, 191 } }, -- Echo of Righteousness
    { spellID = 1311705, color = { 122, 95, 74 } }, -- Echo of Justice
    { spellID = 1328198, color = { 213, 155, 95 } }, -- Echo of Light
    { spellID = 1328206, color = { 36, 150, 214 } }, -- Echo of Wisdom
};
local appliedUnsealedWrathOptions = {};

local function updateUnsealedWrathOptions(spellID, value)
    local options = SAO:GetOverlayOptions(spellID);
    local minStacks;
    if type(value) == 'string' then
        minStacks = tonumber(value:match("^min_stacks:([1-3])$"));
    end
    if value ~= false and not minStacks then
        SAO:Error(Module, "Invalid Unsealed Wrath stack option for "..spellID..": "..tostring(value));
    end
    local appliedValue = minStacks or false;
    local changed = appliedUnsealedWrathOptions[spellID] ~= appliedValue;
    appliedUnsealedWrathOptions[spellID] = appliedValue;
    for stacks = 1, 3 do
        options[stacks] = minStacks ~= nil and stacks >= minStacks;
    end

    return changed;
end

local function useUnsealedWrath()
    if not SAO.IsProject(SAO.FOREVER) then
        return;
    end

    for _, echo in ipairs(unsealedWrathEchoes) do
        local options = SAO:GetOverlayOptions(echo.spellID);
        if options then --[[DEV_ONLY]]
            updateUnsealedWrathOptions(echo.spellID, options[0]);
        else --[[BEGIN_DEV_ONLY]]
            SAO:Error(Module, "No overlay options found for "..echo.spellID);
        end --[[END_DEV_ONLY]]

        local overlays = {};

        local addEchoOverlay = function(stacks, texture, desaturate, color, alpha, text, levelOffset, key)
            tinsert(overlays, {
                stacks = stacks,
                option = false,
                texture = texture, position = "Top", key = (key or "base"),
                desaturate = desaturate, color = color, alpha = alpha,
                text = text, level = SAO.Constants.DefaultLevel + (levelOffset or 0),
            });
        end

        -- Select mode for displaying overlays:
        -- 1 = Denounce texture for all echoes
        -- 2 = Denounce texture with full recolor, one color per echo
        -- 3 = Denounce base texture + Recolored Sword
        local mode = 3;

        for stacks = 1, 3 do
            if mode == 1 then
                addEchoOverlay(stacks, "denounce", false);
            elseif mode == 2 then
                addEchoOverlay(stacks, "denounce", true, echo.color);
            elseif mode == 3 then
                -- Denounce Sword is before, because if the aura becomes non-secret, only the last one is displayed
                -- And the full Denounce overlay is more important than the Sword only
                addEchoOverlay(stacks, "denounce_sword", true, echo.color, 222, false, 2, "highlight");
                addEchoOverlay(stacks, "denounce", false);
            else
                SAO:Error(Module, "Invalid overlay mode", tostring(mode));
            end
        end

        SAO:CreateEffect(
            "unsealed_wrath_"..echo.spellID,
            SAO.FOREVER,
            echo.spellID,
            "aura",
            { talent = 1310735, overlays = overlays }
        );
    end
end

local function alignUnsealedWrathOptions(echoOptions, values, widestLabel)
    if #echoOptions == 0 then
        return;
    end

    local dropdown = echoOptions[1].dropdown;
    local dropdownText = _G[dropdown:GetName().."Text"];
    local measure = dropdown:CreateFontString(nil, "ARTWORK");
    measure:SetFontObject(dropdownText:GetFontObject());
    measure:Hide();
    local dropdownWidth = 0;
    for _, value in ipairs(values) do
        measure:SetText(value.text);
        dropdownWidth = math.max(dropdownWidth, measure:GetStringWidth());
    end
    dropdownWidth = ceil(dropdownWidth + 30);

    for _, option in ipairs(echoOptions) do
        option.dropdown:ClearAllPoints();
        option.dropdown:SetPoint("TOP", option.checkbox, "TOP", 0, 4);
        option.dropdown:SetPoint("LEFT", option.checkbox.Text, "LEFT", widestLabel - 12, 0);
        UIDropDownMenu_SetWidth(option.dropdown, dropdownWidth);
    end
end

local function loadUnsealedWrathOptions(self)
    if not SAO.IsProject(SAO.FOREVER) then
        return;
    end

    local values = {};
    for stacks = 1, 3 do
        local text = stacks < 3 and SAO:NbStacks(stacks, 3) or SAO:NbStacks(stacks);
        tinsert(values, { value = "min_stacks:"..stacks, text = text, width = 4 });
    end
    local echoOptions = {};
    local widestLabel = 0;
    for _, echo in ipairs(unsealedWrathEchoes) do
        local spellID = echo.spellID;
        local checkbox, dropdown = self:AddOverlayOption(spellID, spellID, 0, nil, {
            values = values,
            onChange = function(value) return updateUnsealedWrathOptions(spellID, value); end,
        }, 3);
        if checkbox and dropdown then
            tinsert(echoOptions, { checkbox = checkbox, dropdown = dropdown });
            widestLabel = math.max(widestLabel, checkbox.Text:GetStringWidth());
        end
    end
    alignUnsealedWrathOptions(echoOptions, values, widestLabel);
end

local function useSupplication()
    SAO:CreateEffect(
        "supplication",
        SAO.MOP,
        94686, -- Supplication (buff)
        "aura",
        {
            button = flashOfLight,
        }
    );
end

local function useSelflessHealer()
    if false
    or SAO.IsProject(SAO.MOP_AND_ONWARD - SAO.RETAIL) -- Keep this comment for isNative = true
    then
        SAO:CreateEffect(
            "selfless_healer",
            SAO.MOP_AND_ONWARD - SAO.RETAIL,
            114250, -- Selfless Healer (buff)
            "aura",
            {
                talent = 85804, -- Selfless Healer (talent)
                button = { spellID = flashOfLight, stacks = 3, option = { isNative = true } }, -- Button already glowing natively by the game client
            }
        );
    end
end

local function registerClass(self)
    -- Holy Power tracking
    useHolyPowerTracker();

    -- Counters
    useHammerOfWrath();
    useHolyShock();
    useExorcism();
    useDivineStorm(); -- Holy Power spender in Mists of Pandaria

    -- Holy Power spenders
    useHolySpender("word_of_glory", wordOfGlory);
    useHolySpender("light_of_dawn", lightOfDawn); -- Holy only
    useHolySpender("shield_of_the_righteous", shieldOfTheRighteous); -- Protection only
    useHolySpender("templars_verdict", templarsVerdict); -- Retribution only
    useHolySpender("inquisition", inquisition);
    useHolySpender("eternal_flame", eternalFlame, SAO.MOP_AND_ONWARD - SAO.RETAIL);

    -- Items
    self:RegisterAuraEyeOfGruul("eye_of_gruul_paladin", 37723); -- 37723 = Paladin buff
    self:RegisterAuraSoulPreserver("soul_preserver_paladin", 60513); -- 60513 = Paladin buff

    -- Holy
    useJudgementsOfThePure();
    useInfusionOfLight();
    useDaybreak();

    -- Protection
    useGrandCrusader();

    -- Retribution
    useCrusade();
    useArtOfWar();
    useDivinePurpose();
    useDivineCrusader(); -- T16 4pc
    usePrayForLight(); -- Titan Reforged: Wrath
    useUnsealedWrath();

    -- Passive abilities
    useSupplication();

    -- Talents
    useSelflessHealer();

    -- Items / Enchantments
    SAO:CreateRevelationEffect("revelation_paladin", 1323419); -- 1323419 Paladin buff
    SAO:CreateInsightEffect("insight_paladin");
    SAO:CreateCrusaderEffect();
    SAO:CreateEdwardTheOddEffect();
    SAO:CreateDarkmoonBlueDragonEffect();
end

local function loadOptions(self)
    loadUnsealedWrathOptions(self);
end

SAO.Class["PALADIN"] = {
    ["Register"] = registerClass,
    ["LoadOptions"] = loadOptions,
}
