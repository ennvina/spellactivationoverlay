local AddonName, SAO = ...
local Module = "auracontainer"

local LoadAddOn = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn

local useAuraContainer = SAO.IsModern() and C_Secrets ~= nil and C_Secrets.GetSpellAuraSecrecy ~= nil
local durationFormatter
local hiddenInstanceSpacing = 10000 -- Far enough to push an aura button out of the screen

local function traceBooleanChange(intro, oldValue, newValue, id) --[[BEGIN_DEV_ONLY]]
    if not SAO:HasTrace(Module) then
        return
    end
    local coloredBool = function(bool)
        return bool and "|cFF00FF00true|r" or "|cFFFF0000false|r"
    end
    SAO:Trace(Module, intro, "from", coloredBool(oldValue), "to", coloredBool(newValue), "for", tostring(id))
end --[[END_DEV_ONLY]]

local function splitPositions(position)
    local positions = {}
    for component in string.gmatch(position or "", "[^%+]+") do
        component = string.match(component, "^%s*(.-)%s*$")
        tinsert(positions, component)
    end
    return positions
end

-- Return hash information for container auras, or nil if the hash is not supported
local function getInfoFromHash(hash, macroCondition, spellID, extra)
    local requiresAura = type(SAO.Hash.hasAuraStacks) == 'function' and hash:hasAuraStacks()
    if not requiresAura then
        -- The aura container, as its name implies, only handles overlays that require an aura (i.e., have aura stacks)
        return nil
    end

    local unit = "player"
    local filterString = "HELPFUL"
    if extra and extra.debuff then
        unit = "target"
        filterString = "HARMFUL"
    end
    if extra and extra.mineOnly then
        filterString = filterString .. "|PLAYER"
    end

    -- Fill in item information
    local itemInfo = { unit = unit, filterString = filterString }

    local nbAuraStacks = hash:getAuraStacks()
    itemInfo.nbAuraStacks = nbAuraStacks

    if nbAuraStacks == SAO.Constants.InverseAuraStacks then
        SAO:Warn(Module, "Spell "..tostring(spellID).." uses an inverse aura trigger, but aura containers do not support inverse auras") --[[DEV_ONLY]]
        return nil
    end

    -- Fill in container information
    local containerInfo = { unit = unit }

    local hasStance = type(SAO.Hash.hasMatchStance) == 'function' and hash:hasMatchStance()

    local hashOnlyAnyStacks = SAO.Hash:new(SAO.Hash:new():toAnyAuraStacks())
    if hasStance and hash:toWithoutMatchStance() ~= hashOnlyAnyStacks.hash then
        SAO:Warn(Module, "Spell "..tostring(spellID).." has a hash that has more than aura stacks and a stance trigger:", hash.hash)
        return nil
    end

    if hasStance then
        containerInfo.matchStance = hash:getMatchStance()
    end

    if hasStance and type(macroCondition) ~= 'string' then
        SAO:Warn(Module, "Spell "..tostring(spellID).." has a stance but no macro condition") --[[DEV_ONLY]]
        return nil
    end
    containerInfo.macroCondition = macroCondition

    containerInfo.key = unit ..
        "_" .. (type(macroCondition) == 'string' and macroCondition or "nomacro")

    return { container = containerInfo, item = itemInfo }
end

local positionInfo = {
    CENTER = { location = "CENTER" },
    LEFT = { location = "LEFT" },
    RIGHT = { location = "RIGHT" },
    TOP = { location = "TOP" },
    BOTTOM = { location = "BOTTOM" },
    TOPRIGHT = { location = "TOPRIGHT" },
    TOPLEFT = { location = "TOPLEFT" },
    BOTTOMRIGHT = { location = "BOTTOMRIGHT" },
    BOTTOMLEFT = { location = "BOTTOMLEFT" },
    ["RIGHT (FLIPPED)"] = { location = "RIGHT", hFlip = true },
    ["BOTTOM (FLIPPED)"] = { location = "BOTTOM", vFlip = true },
    ["LEFT (CW)"] = { location = "LEFT", cw = 1 },
    ["LEFT (CCW)"] = { location = "LEFT", cw = -1 },
    ["LEFT (180)"] = { location = "LEFT", hFlip = true, vFlip = true },
    ["LEFT (VFLIPPED)"] = { location = "LEFT", vFlip = true },
    ["RIGHT (CW)"] = { location = "RIGHT", cw = 1 },
    ["RIGHT (CCW)"] = { location = "RIGHT", cw = -1 },
    ["RIGHT (180)"] = { location = "RIGHT", hFlip = true, vFlip = true },
    ["RIGHT (VFLIPPED)"] = { location = "RIGHT", vFlip = true },
    ["TOP (CW)"] = { location = "TOP", cw = 1 },
    ["TOP (CCW)"] = { location = "TOP", cw = -1 },
    ["TOP (180)"] = { location = "TOP", hFlip = true, vFlip = true },
    ["TOP (HFLIPPED)"] = { location = "TOP", hFlip = true },
    ["BOTTOM (CW)"] = { location = "BOTTOM", cw = 1 },
    ["BOTTOM (CCW)"] = { location = "BOTTOM", cw = -1 },
    ["BOTTOM (180)"] = { location = "BOTTOM", hFlip = true, vFlip = true },
    ["BOTTOM (HFLIPPED)"] = { location = "BOTTOM", hFlip = true },
}

--[[
    AuraContainerItem represents an individual aura within the container.
    It handles the creation and initialization of the aura button, as well as
    setting its texture, geometry, and visibility.
]]
SAO.AuraContainerItem = {
    new = function(self, id, container, overlay, options)
        local item = {
            id = id,
            container = container,

            -- Constants
            spellID = overlay.spellID,
            unit = options.unit,
            filter = options.filterString,
            scale = overlay.scale,
            fontScale = 3,
            positions = splitPositions(overlay.position),
            outer = overlay.outer,
            level = overlay.level,
            text = overlay.text,
            autoPulse = overlay.autoPulse,
            useSound = overlay.autoPulse, -- Only pulsing overlays are worth having a sound
            texture = overlay.texture,
            r = overlay.r,
            g = overlay.g,
            b = overlay.b,
            a = overlay.a,
            desaturate = overlay.desaturate,
            minInstances = overlay.minInstances,

            -- Variables
            enabled = true, -- By default, the aura container item is enabled
            visible = true, -- By default, the aura container item is visible
            internallyEnabled = true, -- Whether the enable/visible state are applied internally
            internallySoundEnabled = true, -- Whether the sound state is applied internally
            auraButtons = {}, -- Assigned below; there will be as many buttons as there are positions, or a batch of buttons for a group
            slotKeys = {}, -- Assigned below; there will be as many slot keys as there are buttons
            groupKey = nil, -- Assigned below, instead of slot keys, if the overlay requires several instances
            includeSpellIDs = { [overlay.spellID] = true } -- Assigned below; will include a.k.a. spell IDs as well
        }

        self.__index = nil
        setmetatable(item, self)
        self.__index = self

        local akaSpellIDs = SAO:GetAkaSpellIDsByEffectSpellID(overlay.spellID)
        if akaSpellIDs then
            for _, akaSpellID in ipairs(akaSpellIDs) do
                SAO:Trace(Module, "Adding aura slot with id "..tostring(id).." for a.k.a. spellID", tostring(akaSpellID));
                item.includeSpellIDs[akaSpellID] = true
            end
        end

        for index, position in ipairs(item.positions) do
            local slotKey = "item_"..id.."_index_"..index

            local auraSlotOptions = {
                globalGeometry = options.globalGeometry,
                countdownSettings = options.countdownSettings,
                position = position,
                applications = options.nbAuraStacks,
            }

            local auraOptions = {
                templateNames = { "SAOAuraButtonTemplate" },
                initializeFrame = function(auraButton)
                    if item.groupKey then
                        tinsert(item.auraButtons, auraButton)
                    end
                    item:initializeAuraButton(auraButton, auraSlotOptions)
                end,
                sortMethod = AuraContainerSortMethod.ExpirationOnly,
                sortDirection = AuraContainerSortDirection.Reverse,
                candidateFilters = {
                    includeSpellIDs = item.includeSpellIDs,
                },
            }

            if item.minInstances > 1 then
                -- A slot shows one instance at most, whereas a group shows one button per instance, side by side
                item.groupKey = slotKey
                auraOptions.maxFrameCount = item.minInstances
                auraOptions.layout = { elementSpacing = hiddenInstanceSpacing }
                container:AddAuraGroup(item.groupKey, options.filterString, auraOptions)
            else
                item.auraButtons[index] = container:AddAuraSlot(slotKey, options.filterString, auraOptions)
                item.slotKeys[index] = slotKey
            end
        end

        if item.useSound then
            assertsafe(item.internallySoundEnabled, "If internallySoundEnabled is not true, the sound should not be enabled at start")
            SAO.AuraSoundLibrary:enableItem(item)
        end

        return item
    end,

    initializeAuraButton = function(self, auraButton, options)
        -- Please note, at this point, we cannot rely on the fact that this button is in self.auraButtons

        auraButton:EnableMouse(false) -- Disable tooltip

        -- local auraIcon = auraButton.pulsableItem.applicationBar.auraIcon
        -- auraButton:SetIcon(auraIcon)

        self:setTexture(auraButton, options.position)

        self:setApplications(auraButton, options.applications)
        self:setDurationMask(auraButton, options.position)

        -- auraButton.staticItem.applicationCount:SetScale(self.fontScale * options.globalGeometry.scale)
        -- auraButton:SetApplicationCount(auraButton.staticItem.applicationCount)

        self:setCooldown(auraButton)
        if not durationFormatter then
            durationFormatter = C_StringUtil.CreateNumericRuleFormatter()
            durationFormatter:AddBreakpoint({
                threshold = 0,
                step = 1,
                rounding = Enum.NumericRuleFormatRounding.Up,
                format = "%.0f",
            })
        end
        local durationText = auraButton.pulsableItem.applicationBar.durationText
        auraButton:SetDurationText(durationText, { textFormatter = durationFormatter })
        self:setButtonCountdown(auraButton, options.countdownSettings, options.globalGeometry.scale)

        local level = self.level or SAO.Constants.DefaultLevel;
        auraButton:SetFrameLevel(level)
        auraButton.staticItem:SetFrameLevel(level + 1) -- @todo Maybe find a better way to give priority to the static item

        self:setButtonGeometry(auraButton, options.globalGeometry, options.position, options.countdownSettings)

        local pulse = auraButton.pulsableItem.applicationBar.customTexture.pulse
        if pulse then
            local mustPulse = self.autoPulse ~= false -- True by default
            if mustPulse then
                pulse:Play()
            end
        end

        if auraButton:GetIcon() then
            -- Hide GetIcon() because we want to control which texture is displayed
            -- Ideally, we would set the icon's texture, but it looks like the game client overrides it
            auraButton:GetIcon():Hide()
        end
    end,

    setTexture = function(self, auraButton, position)
        local texture = auraButton.pulsableItem.applicationBar.customTexture

        -- Set filename or file ID
        local textureFilenameOrID = self.texture
        if textureFilenameOrID and type(textureFilenameOrID) == 'function' then
            textureFilenameOrID = textureFilenameOrID()
        end
        if type(textureFilenameOrID) == 'string' and tonumber(textureFilenameOrID, 10) then
            textureFilenameOrID = tonumber(textureFilenameOrID, 10)
        end
        texture:SetTexture(textureFilenameOrID)

        -- local applicationBar = auraButton.staticItem.applicationBar
        -- applicationBar:SetStatusBarTexture(textureFilenameOrID)
        -- local applicationBarTexture = applicationBar:GetStatusBarTexture()
        -- Cannot use the application bar's texture directly because some features are not working as intended e.g., texcoords
        -- Rather, we use the application bar as a parent of other UI elements to filter based on number of applications

        -- Set texture coordinates
        position = position and strupper(position)
        local info = positionInfo[position]
        local texLeft, texRight, texTop, texBottom = 0, 1, 0, 1
        if info and info.cw and info.cw > 0 then
            texture:SetTexCoord(texLeft, texBottom, texRight, texBottom, texLeft, texTop, texRight, texTop)
        elseif info and info.cw and info.cw < 0 then
            texture:SetTexCoord(texRight, texTop, texLeft, texTop, texRight, texBottom, texLeft, texBottom)
        else
            if info and info.hFlip then
                texLeft, texRight = 1, 0
            end
            if info and info.vFlip then
                texTop, texBottom = 1, 0
            end
            texture:SetTexCoord(texLeft, texRight, texTop, texBottom)
        end

        -- Set vertex color
        texture:SetVertexColor(self.r / 255, self.g / 255, self.b / 255, self.a / 255)
        texture:SetDesaturation(self.desaturate and 1 or 0)
    end,

    setApplications = function(self, auraButton, applications)
        local applicationBar = auraButton.pulsableItem.applicationBar

        local minApplications, maxApplications = 0, 1
        if applications ~= 0 then
            minApplications, maxApplications = applications, applications
            applicationBar:SetFillStyle(Enum.StatusBarFillStyle.StandardNoRangeFill)
        end

        auraButton:SetApplicationBar(applicationBar, {
            minApplications = minApplications,
            maxApplications = maxApplications,
        })
    end,

    setCooldown = function(self, auraButton)
        local cooldown = auraButton.pulsableItem.applicationBar.cooldown
        auraButton:SetDurationCooldown(cooldown)
    end,

    setDurationMask = function(self, auraButton, position)
        local info = positionInfo[position and strupper(position)]
        if not info or (info.location ~= "LEFT" and info.location ~= "RIGHT" and info.location ~= "TOP") then
            return
        end

        local applicationBar = auraButton.pulsableItem.applicationBar
        local durationBar = applicationBar.durationBar
        if info.location == "TOP" then
            durationBar:SetOrientation("HORIZONTAL")
        end
        local mask = applicationBar.durationMask
        mask:SetTexture("Interface/Addons/SpellActivationOverlay/textures/mask"..(info.location == "TOP" and "h" or "v")) -- maskh or maskv
        mask:SetAllPoints(durationBar:GetStatusBarTexture())
        applicationBar.customTexture:AddMaskTexture(mask)
        auraButton:SetDurationBar(durationBar, { direction = Enum.StatusBarTimerDirection.RemainingTime })
    end,

    setButtonCountdown = function(self, auraButton, countdownSettings, geometryScale)
        local applicationBar = auraButton.pulsableItem.applicationBar
        applicationBar.durationMask:SetShown(countdownSettings.visualEnabled)
        if self.text and countdownSettings.textScale > 0 then
            applicationBar.durationText:SetScale(countdownSettings.textScale * geometryScale)
        end
        applicationBar.durationText:SetShown(self.text and countdownSettings.textScale > 0)
    end,

    setCountdown = function(self, countdownSettings, geometryScale)
        for _, auraButton in ipairs(self.auraButtons) do
            self:setButtonCountdown(auraButton, countdownSettings, geometryScale)
        end
    end,

    setButtonGeometry = function(self, auraButton, globalGeometry, position, countdownSettings)
        position = position and strupper(position)
        local info = positionInfo[position]
        local anchoredFrame = self.groupKey and self.container or auraButton -- In a group, the container places its buttons
        local parent = anchoredFrame:GetParent()
        local width, height
        local longSide = globalGeometry.longSide
        local shortSide = globalGeometry.shortSide
        local outerSide = self.outer * shortSide * self.scale

        anchoredFrame:ClearAllPoints()
        if info and info.location == "CENTER" then
            width, height = longSide, longSide
            anchoredFrame:SetPoint("CENTER", parent, "CENTER", 0, 0)
        elseif info and info.location == "LEFT" then
            width, height = shortSide, longSide
            anchoredFrame:SetPoint("RIGHT", parent, "LEFT", -outerSide, 0)
        elseif info and info.location == "RIGHT" then
            width, height = shortSide, longSide
            anchoredFrame:SetPoint("LEFT", parent, "RIGHT", outerSide, 0)
        elseif info and info.location == "TOP" then
            width, height = longSide, shortSide
            anchoredFrame:SetPoint("BOTTOM", parent, "TOP", 0, outerSide)
        elseif info and info.location == "BOTTOM" then
            width, height = longSide, shortSide
            anchoredFrame:SetPoint("TOP", parent, "BOTTOM", 0, -outerSide)
        elseif info and info.location == "TOPRIGHT" then
            width, height = shortSide, shortSide
            anchoredFrame:SetPoint("BOTTOMLEFT", parent, "TOPRIGHT", outerSide, outerSide)
        elseif info and info.location == "TOPLEFT" then
            width, height = shortSide, shortSide
            anchoredFrame:SetPoint("BOTTOMRIGHT", parent, "TOPLEFT", -outerSide, outerSide)
        elseif info and info.location == "BOTTOMRIGHT" then
            width, height = shortSide, shortSide
            anchoredFrame:SetPoint("TOPLEFT", parent, "BOTTOMRIGHT", outerSide, -outerSide)
        elseif info and info.location == "BOTTOMLEFT" then
            width, height = shortSide, shortSide
            anchoredFrame:SetPoint("TOPRIGHT", parent, "BOTTOMLEFT", -outerSide, -outerSide)
        else
            SAO:Warn(Module, "Unknown aura position is not supported: "..tostring(position)) --[[DEV_ONLY]]
            return
        end

        auraButton.staticItem.applicationCount:SetScale(self.fontScale * globalGeometry.scale)
        if self.text and countdownSettings.textScale > 0 then
            auraButton.pulsableItem.applicationBar.durationText:SetScale(countdownSettings.textScale * globalGeometry.scale)
        end

        auraButton:SetSize(width * self.scale, height * self.scale)

        if self.groupKey then
            -- Start off-screen, so that only the last button is seen, and only if there are enough instances
            self.container:SetFlowLayoutPadding((1 - self.minInstances) * (width * self.scale + hiddenInstanceSpacing), 0, 0, 0)
        end
    end,

    setGeometry = function(self, globalGeometry, countdownSettings)
        for index, auraButton in ipairs(self.auraButtons) do
            self:setButtonGeometry(auraButton, globalGeometry, self.positions[index] or self.positions[1], countdownSettings)
        end
    end,

    -- 'Enabled' means wanted by the player
    -- The item is enabled unless the player explicitly disables it from the options panel
    setEnabled = function(self, enabled)
        traceBooleanChange("setEnabled", self.enabled, enabled, self.id) --[[DEV_ONLY]]
        if enabled == self.enabled then
            return
        end
        self.enabled = enabled
        self:_internalSetAuraSlotEnabled(self.enabled and self.visible)
        self:_internalSetAuraSoundEnabled(self.enabled) -- self.visible is not considered for sound enabling
    end,

    -- 'Visible' means currently explicitly wanted to be shown
    -- The item is visible unless a non-aura trigger (e.g. stance) explicitly asks to hide it
    setVisible = function(self, visible)
        traceBooleanChange("setVisible", self.visible, visible, self.id) --[[DEV_ONLY]]
        if visible == self.visible then
            return
        end
        self.visible = visible
        self:_internalSetAuraSlotEnabled(self.enabled and self.visible)
    end,

    _internalSetAuraSlotEnabled = function(self, enabled)
        if self.internallyEnabled == enabled then
            return
        end
        self.internallyEnabled = enabled

        if not self.container.SetAuraSlotEnabled then -- AuraContainer:SetAuraSlotEnabled is required to make this functionality work
            SAO:Debug(Module, "Cannot change internal enabling state of aura container item ", tostring(self.id))
            return
        end

        for _, slotKey in ipairs(self.slotKeys) do
            self.container:SetAuraSlotEnabled(slotKey, enabled)
        end
        if self.groupKey then
            self.container:SetAuraGroupEnabled(self.groupKey, enabled)
        end
    end,

    _internalSetAuraSoundEnabled = function(self, enabled)
        if self.internallySoundEnabled == enabled then
            return
        end
        self.internallySoundEnabled = enabled

        if self.useSound then
            if enabled then
                SAO.AuraSoundLibrary:enableItem(self)
            else
                SAO.AuraSoundLibrary:disableItem(self)
            end
        end
    end,
}

--[[
    AuraContainer manages a collection of AuraContainerItem(s).
    It handles:
    - the creation of new aura container items
    - the updating of all container items from a single entry point
]]
SAO.AuraContainer = {
    initialize = function(self, parent, initialGlobalGeometry, initialCountdownSettings)
        if not useAuraContainer or self.initialized then
            return
        end

        if LoadAddOn then
            local loaded, reason = LoadAddOn("Blizzard_AuraContainer")
            if not loaded and reason ~= "ALREADY_LOADED" then
                SAO:Warn(Module, "Unable to load Blizzard_AuraContainer: "..tostring(reason))
                return
            end
        end

        self.globalGeometry = initialGlobalGeometry
        self.countdownSettings = initialCountdownSettings
        self.parent = parent
        self.containers = {} -- Will be populated by getOrCreateContainer
        self.items = {} -- Will be populated by registerOverlay
        self.initialized = true
    end,

    -- Get or create an aura container based on the provided hash information
    getOrCreateContainer = function(self, hashInfo)
        assertsafe(type(hashInfo) == 'table' and type(hashInfo.container) == 'table' and type(hashInfo.container.key) == 'string', "bad hashInfo passed to AuraContainer.getOrCreateContainer")

        local container = self.containers[hashInfo.container.key]
        if container then
            return container
        end

        container = CreateFrame("AuraContainer", "SpellActivationOverlayAuraContainer", self.parent, "CustomAuraContainerTemplate")
        container:SetAllPoints()
        container:SetPoint("CENTER")
        container:SetUnit(hashInfo.container.unit)
        container:SetEnabled(true)

        if type(hashInfo.container.macroCondition) == 'string' then
            if InCombatLockdown() then
                -- RegisterStateDriver will trigger errors if called during combat
                SAO:Debug(Module, "Delaying macro conditional until leaving combat:", hashInfo.container.macroCondition)
                container:Hide()
                SAO:AddPendingOperation("ooc", function()
                    container:Show()
                    RegisterStateDriver(container, "visibility", hashInfo.container.macroCondition .. " show; hide")
                end)
            else
                RegisterStateDriver(container, "visibility", hashInfo.container.macroCondition .. " show; hide")
            end
        end

        self.containers[hashInfo.container.key] = container
        return container
    end,

    --[[
        Register a secret-compatible overlay for a spell
        Returns nil if either
        - the addon is not capable of handling secret-compatible overlays
        - or the spell does not need such overlay (e.g., is not secret in combat)
    ]]
    registerOverlay = function(self, overlay, extra)
        if not useAuraContainer then
            -- Aura containers are not supported / not required for the current flavor
            return nil
        end

        if not self.initialized then
            SAO:Error(Module, "Registering an overlay of spell "..tostring(overlay.spellID).." before AuraContainer is initialized")
            return nil
        end

        --[[BEGIN_DEV_ONLY]]
        if not SAO:IsSpellSecret(overlay.spellID) then
            local atLeastOneSecret = false
            for _, akaSpellID in ipairs(SAO:GetAkaSpellIDsByEffectSpellID(overlay.spellID) or {}) do
                if SAO:IsSpellSecret(akaSpellID) then
                    atLeastOneSecret = true
                    break
                end
            end
            -- We don't need to create a secret-compatible overlay for spells that are not secret in combat
            if not atLeastOneSecret then
                SAO:Warn(Module, "Spell "..tostring(overlay.spellID).." is not secret in combat, no secret-compatible overlay needed")
            end
        end
        --[[END_DEV_ONLY]]

        local hashInfo = getInfoFromHash(SAO.Hash:new(overlay.hash), overlay.macroCondition, overlay.spellID, extra)
        if not hashInfo then
            -- An empty hash info means the hash is not supported, for good or bad reasons (look for messages to know more)
            return nil
        end

        local id = ("container:"..hashInfo.container.key) ..
            ("_spell:"..overlay.spellID) ..
            ("_hash:"..tostring(overlay.hash)) ..
            ("_pos:"..overlay.position)

        if overlay.key then
            id = id .. ("_key:"..tostring(overlay.key))
        end

        if self.items[id] then
            SAO:Error(Module, "Overlay already registered for id "..tostring(id))
            return
        end

        local hasCustom = type(SAO.Hash.hasCustom) == 'function' and SAO.Hash:new(overlay.hash):hasCustom()

        if overlay.minInstances > 1 then
            if #splitPositions(overlay.position) > 1 then
                SAO:Error(Module, "Overlay requiring several instances must have a single position for id "..tostring(id))
                return nil
            end
            hashInfo.container.key = id -- Layout is common to the whole container, hence the group needs its own
        elseif hasCustom then
            hashInfo.container.key = id -- Showing or hiding an item rebuilds its whole container, hence do not disturb the other items
        end

        local container = self:getOrCreateContainer(hashInfo)
        assertsafe(container, "failed to get or create container in AuraContainer.registerOverlay of spell "..tostring(overlay.spellID))

        local buttonOptions = hashInfo.item
        buttonOptions.globalGeometry = self.globalGeometry
        buttonOptions.countdownSettings = self.countdownSettings
        local button = SAO.AuraContainerItem:new(id, container, overlay, buttonOptions)

        self.items[id] = button

        if hasCustom then
            button:setVisible(false) -- The container does not know the custom state, hence wait for the display to show the item
        end

        return button
    end,

    updateAll = function(self)
        if not useAuraContainer or not self.initialized then
            return
        end

        for _, container in pairs(self.containers) do
            SAO:RunNextFrame(function()
                container:UpdateAllAuras()
            end)
        end
    end,

    setCountdown = function(self, countdownSettings)
        if not useAuraContainer or not self.initialized then
            return
        end

        for _, item in pairs(self.items) do
            item:setCountdown(countdownSettings, self.globalGeometry.scale)
        end

        self.countdownSettings = countdownSettings
    end,

    updateGeometry = function(self, globalGeometry)
        if not useAuraContainer or not self.initialized then
            return
        end

        for _, item in pairs(self.items) do
            item:setGeometry(globalGeometry, self.countdownSettings)
        end

        self.globalGeometry = globalGeometry
    end,
}
