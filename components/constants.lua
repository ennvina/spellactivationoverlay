local AddonName, SAO = ...
local Module = "constants"

SAO.Constants = {
    -- Aura Stacks
    InverseAuraStacks = -1,
    AnyAuraStacks = 0,

    -- Frame Levels
    DefaultLevel = 3,

    -- Overlay Colors
    OverlayGenericColors = {
        Damage = { 255, 110, 60 }, -- Orange-red
        Heal = { 100, 220, 130 }, -- Green
        Mana = { 100, 170, 255 }, -- Blue
        Crit = { 255, 210, 80 }, -- Gold
        Def = { 190, 205, 220 }, -- Silver
        Haste = { 190, 130, 255 }, -- Purple
    },

    -- Overlay Textures
    OverlayGenericTextures = {
        LongBuff = "genericarc_01",
        NextCast = "genericarc_02",
    },
}
