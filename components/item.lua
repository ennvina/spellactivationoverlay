local AddonName, SAO = ...

-- Optimize frequent calls
local GetItemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo

-- Get icon and label of an item
function SAO.GetItemText(self, itemID)
    local name,_,_,_,_,_,_,_,_,icon = GetItemInfo(itemID);
    if name then
        return "|T"..icon..":0|t "..name;
    end
end

local function generateItemTextFunc(self, itemID)
    return function()
        local itemText = self:GetItemText(itemID);
        if itemText then
            -- If item is cached, return text immediately
            return itemText;
        else
            -- If item is not cached, request load and return a function to retry later
            -- In practice, the game will retrieve it instantly, but we still need to wait for the load callback
            local item = Item:CreateFromItemID(itemID);
            return function(callback)
                item:ContinueOnItemLoad(callback);
            end
        end
    end;
end

local function registerHealingTrance(self, label, spellID, itemID)
    local itemTextFunc = generateItemTextFunc(self, itemID);

    self:CreateEffect(
        label,
        SAO.ALL_PROJECTS, -- Not really all projects, it was filtered before reaching this point
        spellID,
        "aura",
        {
            overlay = {
                texture = "genericarc_04",
                position = "Left + Right (Flipped)", outer = 0.2, scale = 1.2,
                color = { 255, 192, 255 },
                pulse = false,
                option = { subText = itemTextFunc },
            },
        }
    );
end

function SAO.RegisterAuraEyeOfGruul(self, label, spellID)
    if self.IsTBC() then
        registerHealingTrance(self, label, spellID, 28823);
    end
end

function SAO.RegisterAuraSoulPreserver(self, label, spellID)
    if self.IsWrath() then
        registerHealingTrance(self, label, spellID, 37111);
    end
end

function SAO:CreateRevelationEffect(label, spellID)
    self:CreateEffect(
        label,
        SAO.FOREVER,
        spellID,
        "aura",
        {
            overlay = {
                texture = SAO.Constants.OverlayGenericTextures.NextCast,
                position = "Left + Right (Flipped)", outer = 1,
                level = SAO.Constants.DefaultLevel + 1,
                color = SAO.Constants.OverlayGenericColors.Crit,
                pulse = false,
                option = { subText = WEAPON_ENCHANTMENT },
            },
        }
    );
end

function SAO:CreateInsightEffect(label)
    self:CreateEffect(
        label,
        SAO.FOREVER,
        1299796, -- Insight (buff)
        "aura",
        {
            overlay = {
                texture = SAO.Constants.OverlayGenericTextures.LongBuff,
                position = "Left + Right (Flipped)", outer = 1,
                level = SAO.Constants.DefaultLevel - 1,
                color = SAO.Constants.OverlayGenericColors.Mana,
                pulse = false,
                option = { subText = WEAPON_ENCHANTMENT },
            },
        }
    );
end

function SAO:CreateCrusaderEffect()
    local offHandStrikes = {
        1329283, 1329549, -- Shank
        399961, 1241588, 1241590, -- Second strike of Mutilate
        1289695, -- Main Gauche
        5938, -- Shiv
        408507, -- Lava Lash
    };
    local executes = { 5308, 20658, 20660, 20661, 20662 };

    self:CreateEffect(
        "crusader_enchant",
        SAO.FOREVER,
        20007, -- Holy Strength (buff)
        "aura",
        {
            custom = SAO.VariableHelpers.custom.createPropForCrusaderHand(20007, 1900, offHandStrikes, executes),
            useCustom = true,
            optionIndex = 0, -- Same option for both hands
            overlays = {
                default = {
                    texture = "art_of_war",
                    outer = 1,
                    level = SAO.Constants.DefaultLevel - 1,
                    color = SAO.Constants.OverlayGenericColors.Damage,
                    alpha = 200,
                    pulse = false,
                },
                -- Each weapon applies its own instance, and the last proc is the one which expires last
                { customActivated = true, position = "Right (Flipped)", option = { subText = WEAPON_ENCHANTMENT } },
                { customActivated = true, position = "Left", minInstances = 2, option = false },
                { customActivated = false, position = "Left", option = false },
                { customActivated = false, position = "Right (Flipped)", minInstances = 2, option = false },
            },
        }
    );
end

function SAO:CreateEdwardTheOddEffect()
    local edwardTheOddItemID = 2243;
    local itemTextFunc = generateItemTextFunc(self, edwardTheOddItemID);

    self:CreateEffect(
        "edward_the_odd",
        SAO.FOREVER,
        18803, -- Focus (buff)
        "aura",
        {
            overlay = {
                texture = SAO.Constants.OverlayGenericTextures.NextCast,
                position = "Left + Right (Flipped)", outer = 0.9,
                level = SAO.Constants.DefaultLevel + 2,
                color = SAO.Constants.OverlayGenericColors.Haste,
                pulse = false,
                option = { subText = itemTextFunc },
            },
        }
    );
end

function SAO:CreateDarkmoonBlueDragonEffect()
    local createOverlay = function(key, texture, alpha, level, option)
        return {
            key = key,
            texture = texture,
            position = "Left + Right (Flipped)",
            outer = 0.9,
            level = SAO.Constants.DefaultLevel + level,
            alpha = alpha,
            pulse = false,
            text = not not option,
            option = option,
        }
    end;

    self:CreateEffect(
        "darkmoon_blue_dragon",
        SAO.FOREVER,
        23684, -- Aura of the Blue Dragon (buff)
        "aura",
        {
            overlays = {
                createOverlay("base", "monk_tiger", 192, -3, { subText = INVTYPE_TRINKET }),
                createOverlay("head", "blue_dragon", 128, -2, false),
            },
        }
    );
end
