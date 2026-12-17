local AddonName, SAO = ...
local Module = "rogue"

-- Optimize frequent calls
local CombatLogGetCurrentEventInfo = CombatLogGetCurrentEventInfo
local GetTime = GetTime
local UnitGUID = UnitGUID

local hasCustomRiposte = SAO.IsProject(SAO.ERA + SAO.TBC + SAO.WRATH);

--[[
    RiposteHandler guesses when Riposte is available,
    even while the ability is on cooldown

    The following conditions must be met:
    - the player parried recently

    This stops if either:
    - Riposte has been cast
    - more than 5 seconds have elapsed since last parry
]]
local RiposteHandler = hasCustomRiposte and {

    initialized = false,
    hash = nil,

    -- Methods

    init = function(self, id, name)
        SAO.GlowInterface:bind(self);
        local variantValues = {
            SAO:CooldownVariantValue({ "off" }),
            SAO:CooldownVariantValue({ "off", "on" }),
        }
        self:initVars(id, name, true, 5, variantValues, function (option)
            return option == "cd:off/on";
        end);
        self.alertVariants = SAO:CreateStringVariants("alert", self.optionID, 0, variantValues);
        self.alerting = false;
        self.lastRiposteTime = nil;
        local hash = SAO.Hash:new();
        hash:setActionUsable(true);
        hash:setTalented(true);
        self.hash = hash.hash;
        self.initialized = true;
    end,

    parried = function(self)
        if self.lastRiposteTime and GetTime() < self.lastRiposteTime + 1 then
            -- When the player parries too quickly after last Riposte cast, Riposte cannot be cast
            -- More exactly, the ability will look like it will be usable, but it will fade before cooldown allows to re-cast it
            -- This is due to the fact that Riposte is available for 5 secs after a parry, but the cooldown is 6 secs
            -- So, there is a 1-second window where a parry event would trigger a misleading Riposte effect
            -- If we displayed the effect, the player would believe Riposte is available either now or soon, whereas in practice it's never available
            -- We simply ignore parry events in this 1-second window, hence the (GetTime() < self.lastRiposteTime + 1) test
            SAO:Debug(Module, "Ignoring a parry event because it occurred less than 1 second after last Riposte cast");
            return;
        end
        self:glow();
        self:alert();
    end,

    riposte = function(self)
        self.lastRiposteTime = GetTime();
        -- Always unglow, even if not needed. Better unglow too much than not enough.
        self:unglow();
        self:unalert();
    end,

    cleu = function(self, ...)
        local timestamp, event, _, sourceGUID, sourceName, sourceFlags, sourceRaidFlags, destGUID, destName, destFlags, destRaidFlags = ...; -- For all events

        local myGuid = UnitGUID("player");

        if sourceGUID == myGuid then
            if event == "SPELL_CAST_SUCCESS" and select(13, ...) == self.spellName then
                self:riposte();
            end
        end

        if destGUID == myGuid and (event == "SWING_MISSED" or event == "SPELL_MISSED") then
            local missType;
            if event == "SWING_MISSED" then
                missType = select(12, ...);
            elseif event == "SPELL_MISSED" then
                missType = select(15, ...);
            end
            if missType == "PARRY" then
                self:parried();
            end
        end
    end,

    alert = function(self)
        if self.optionTestFunc(self.alertVariants.getOption()) then
            if not self.alerting then
                local bucket = SAO:GetBucketByName("riposte");
                if bucket then
                    -- It might conflict with 'default' counter effect
                    -- But tests showed no significant issues so far
                    bucket[self.hash]:showOverlays();
                end
                self.alerting = true;
            end

            -- Start alert timer, very similar to glow timer
            -- There might exist a timer for glow already, and we could benefit from it by implementing onTimeout()
            -- But because alert option and glow option are independent, the glow timer may not be running right now
            local tolerance = 0.2;
            self.alertVanishTime = GetTime() + self.maxDuration - tolerance;
            C_Timer.After(self.maxDuration, function()
                if self.alertVanishTime and GetTime() > self.alertVanishTime then
                    self:unalert();
                end
            end);
        end
    end,

    unalert = function(self)
        if self.alerting then
            self.alerting = false;
            local bucket = SAO:GetBucketByName("riposte");
            if bucket then
                bucket[self.hash]:hideOverlays();
            end

            -- Tell the timer that there is no need to remove alert after timeout, because alert is already removed
            self.alertVanishTime = nil;
        end
    end,
} or nil;

local function customLogin(self, ...)
    -- Initialization on PLAYER_LOGIN event because the talent tree may not be available before

    local riposteSpellID = 14251;
    local riposteSpellName = SAO:GetSpellName(riposteSpellID);

    if riposteSpellName then
        RiposteHandler:init(riposteSpellID, riposteSpellName);
    end
end

local function customCLEU(self, ...)
    if RiposteHandler.initialized then
        RiposteHandler:cleu(CombatLogGetCurrentEventInfo());
    end
end

local function useRiposte()
    -- Register Riposte as both an aura and a counter
    local riposte = 14251;
    -- Lazy evaluation for variants, because they will be initialized later on
    local riposteOverlayOption = hasCustomRiposte and { variants = function() return RiposteHandler.alertVariants end } or nil;
    local riposteButtonOption = hasCustomRiposte and { variants = function() return RiposteHandler.variants end } or nil;
    SAO:CreateEffect(
        "riposte",
        SAO.FOREVER + SAO.ERA + SAO.TBC + SAO.WRATH,
        riposte,
        "counter",
        {
            talent = riposte,
            requireTalent = not SAO.IsForever(), -- Disable talent testing in Forever until we find a reliable way to check talents
            useName = false,
            overlay = { texture = "bandits_guile", position = "Top (CW)", option = riposteOverlayOption },
            buttonOption = riposteButtonOption,
        }
    );
end

local function useRemorselessAttacks()
    local remorselessBuff = 14143;
    local remorselessTalent = 14144;
    SAO:CreateEffect(
        "remorseless_attacks",
        SAO.FOREVER,
        remorselessBuff,
        "aura",
        {
            talent = remorselessTalent,
            overlay = { texture = "raging_blow", position = "Left + Right (Flipped)", outer = 0.1, scale = 1.1, alpha = 222, level = 1 },
        }
    );
end

local function useMurderousIntent()
    local backstab = 53;
    local murderousIntent = 14158;
    SAO:CreateEffect(
        "murderous_intent",
        SAO.CATA,
        murderousIntent,
        "execute",
        {
            execThreshold = 35,
            requireTalent = true,
            button = backstab,
        }
    );
end

local function useCutthroat()
    local ambush = 8676;
    local cutthroatBuff = 462707;
    local cutthroatTalent = SAO.IsForever() and 462708 or 424980;

    SAO:CreateEffect(
        "cutthroat",
        SAO.SOD,
        cutthroatBuff,
        "aura",
        {
            talent = cutthroatTalent,
            overlay = { texture = "white_tiger", position = "Left + Right (Flipped)" },
            buttons = { [SAO.SOD] = { spellID = ambush } },
        }
    );
end

local function useBlindside()
    local blindsideBuff = 121153;
    local blindsideTalent = 121152;

    SAO:CreateEffect(
        "blindside",
        SAO.MOP,
        blindsideBuff,
        "aura",
        {
            talent = blindsideTalent,
            overlay = { texture = "sudden_death", position = "Left + Right (Flipped)" },
        }
    );
end

local function useDispatch()
    local dispatch = 111240;

    SAO:CreateEffect(
        "dispatch",
        SAO.MOP_AND_ONWARD - SAO.RETAIL,
        dispatch,
        "execute",
        {
            execThreshold = 35,
            button = dispatch,
        }
    );
end

local function useShank()
    local shank = 1329283;

    SAO:CreateEffect(
        "shank",
        SAO.FOREVER,
        shank,
        "counter"
    );
end

local function useGhostlyStrike()
    local ghostlyStrike = 14278;
    local ghostlyStrikeBuff = 1329326;

    SAO:CreateEffect(
        "ghostly_strike_alert",
        SAO.FOREVER,
        ghostlyStrikeBuff,
        "aura",
        {
            overlay = { texture = "sudden_death", position = "Left + Right (Flipped)", outer = -0.1, scale = 0.9 }
        }
    );

    local garrote = 703; -- Garrote (Rank 1)
    local ambush = 8676; -- Ambush (Rank 1)

    local generatorSpellIDs = { ghostlyStrike };
    local spenderSpellIDs = {
        -- Garrote
        703, -- Garrote (Rank 1)
        8631, -- Garrote (Rank 2)
        8632, -- Garrote (Rank 3)
        8633, -- Garrote (Rank 4)
        11289, -- Garrote (Rank 5)
        11290, -- Garrote (Rank 6)
        462724, -- Garrote (??)
        462726, -- Garrote (??)
        462727, -- Garrote (??)
        462728, -- Garrote (??)
        462729, -- Garrote (??)
        462730, -- Garrote (??)
        -- Ambush
        8676, -- Ambush (Rank 1)
        8724, -- Ambush (Rank 2)
        8725, -- Ambush (Rank 3)
        11267, -- Ambush (Rank 4)
        11268, -- Ambush (Rank 5)
        11269, -- Ambush (Rank 6)
        24337, -- Ambush (??)
        462718, -- Ambush (??)
        462719, -- Ambush (??)
        462720, -- Ambush (??)
        462721, -- Ambush (??)
        462722, -- Ambush (??)
        462723, -- Ambush (??)
    };

    local maxDuration = 7;

    local mandatorySpenderSpellIDs = { garrote, ambush }; -- Rank 1 of each spell

    local custom = SAO.VariableHelpers.custom.createPropForGeneratorSpender(generatorSpellIDs, spenderSpellIDs, maxDuration, mandatorySpenderSpellIDs);

    SAO:CreateEffect(
        "ghostly_strike_glow",
        SAO.FOREVER,
        ghostlyStrike,
        "custom",
        {
            custom = custom,
            buttons = { garrote, ambush },
        }
    );
end

local function useEnchants()
    SAO:CreateCrusaderEffect();
end

local function registerClass(self)
    useMurderousIntent();
    useRemorselessAttacks();
    useRiposte();
    useCutthroat();
    useBlindside();
    useDispatch();
    useShank();
    useGhostlyStrike();
    useEnchants();
end

SAO.Class["ROGUE"] = {
    ["Register"] = registerClass,
    ["PLAYER_LOGIN"] = hasCustomRiposte and customLogin or nil,
    ["COMBAT_LOG_EVENT_UNFILTERED"] = hasCustomRiposte and customCLEU or nil,
}
