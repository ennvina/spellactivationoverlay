local AddonName, SAO = ...
local Module = "main"

-- Optimize frequent calls
local GetTime = GetTime
local InCombatLockdown = InCombatLockdown

local sizeScale = 0.8;
local longSide = 256 * sizeScale;
local shortSide = 128 * sizeScale;
local combatOverlayFactor = 2;
local useVisualCountdown = true;
local textCountdownScale = 0;
local useSound = false;

--[[BEGIN_DEV_ONLY]]
if SAO.IsForever() then
	local welcomeBefore = SAO:gradientText(">>>>>>", { { r=0.5, g=0.5, b=1 }, { r=1, g=1, b=1 } });
	local orange, orangeLight, orangeDark = { r = 1, g = 0.7, b = 0.2 }, { r = 1, g = 0.85, b = 0.55 }, { r = 0.9, g = 0.65, b = 0.15 };
	local welcomeSAO = SAO:gradientText("Spell Activation Overlay", { orange, orangeLight, orange, orangeDark });
	local lightBlue, lightBlueLight = { r = 0.7, g = 0.9, b = 1 }, { r = 0.85, g = 0.95, b = 1 };
	local welcomeForever = SAO:gradientText("World of Warcraft: Forever", { lightBlue, lightBlueLight, lightBlue });
	local welcomeDiscord = "|cffcdffcdDiscord server|r";
	local welcomeCurseForge = "|cffcdffcdCurseForge|r";
	local welcomeText = welcomeBefore .. " Welcome to " .. welcomeSAO .. " for " .. welcomeForever .. ". " ..
		"Make sure to send feedback over the " .. welcomeDiscord .. " or " .. welcomeCurseForge .. ", ".. "thank you :)";
	print(welcomeText);
end
--[[END_DEV_ONLY]]

function SpellActivationOverlay_OnLoad(self)
	SAO.Frame = self;
	SAO.ShowAllOverlays = SpellActivationOverlay_ShowAllOverlays;
	SAO.HideOverlays = SpellActivationOverlay_HideOverlays;
	SAO.HideAllOverlays = SpellActivationOverlay_HideAllOverlays;
	SAO.SetOverlayTimer = SpellActivationOverlay_SetAllOverlayTimers;

	self.overlaysInUse = {};
	self.unusedOverlays = {};
	self.combatOnlyOverlays = {};

	self.offset = 0;
	self.scale = 1;
	self.center = { x = 0, y = 0 };
	SpellActivationOverlay_OnChangeGeometry(self);

	self.useTimer = true; -- Should be true if either useVisualCountdown is true or textCountdownScale is greater than 0
	self.useVisualCountdown = true;
	self.textCountdownScale = 0;
	SpellActivationOverlay_OnChangeTimerVisibility(self);

	self.useSound = false;
	SpellActivationOverlay_OnChangeSoundToggle(self);

	SAO.AuraContainer:initialize(SpellActivationOverlayAddonFrame, {
		longSide = 256 * sizeScale * self.scale,
		shortSide = 128 * sizeScale * self.scale,
		scale = sizeScale * self.scale,
	}, {
		visualEnabled = self.useVisualCountdown,
		textScale = self.textCountdownScale,
	});

	local className, classFile, classId = UnitClass("player");
	local class = SAO.Class[classFile];
	if class and not class.IsDisabled then
		class.Intrinsics = { className, classFile, classId };
		SAO.CurrentClass = class;
		SAO.SharedClass = SAO.Class["__SHARED"];

		-- Keys of the class other than "Intrinsics", "Register" and "LoadOptions" are expected to be event names
		for _, classDef in ipairs({ SAO.CurrentClass, SAO.SharedClass }) do
			for key, _ in pairs(classDef or {}) do
				if (key ~= "Intrinsics" and key ~= "Register" and key ~= "LoadOptions" and key ~= "IsDisabled") then
					SAO:RegisterEventHandler(self, key, "Main init: Class custom events");
				end
			end
		end
	else
		local currentClass = tostring(select(1, UnitClass("player")));
		if class and class.IsDisabled then
			SAO:Warn(Module, string.format(SAO:disabledClass(), currentClass));
			SAO.Shutdown:EnableCategory("DISABLED_CLASS");
		else
			SAO:Error(Module, SAO:unsupportedClass(), currentClass);
			SAO.Shutdown:EnableCategory("UNSUPPORTED_CLASS");
		end
	end

	if SAO.IsProject(SAO.CATA_AND_ONWARD) then
		-- These events do not exist in Classic Era, Burning Crusade Classic, nor Wrath Classic
		-- They have yet to be confirmed for Cataclysm, but they could (should?) exist
		SAO:RegisterEventHandler(self, "SPELL_ACTIVATION_OVERLAY_SHOW", "Main init");
		SAO:RegisterEventHandler(self, "SPELL_ACTIVATION_OVERLAY_HIDE", "Main init");
	end
	SAO:RegisterEventHandler(self, "PLAYER_REGEN_ENABLED", "Main init");
	SAO:RegisterEventHandler(self, "PLAYER_REGEN_DISABLED", "Main init");
	SAO:RegisterEventHandler(self, "SPELLS_CHANGED", "Main init");
	if SAO.HasMidnightUI() then -- HasMidnightUI instead of HasMinightEvents because somehow TBC Anniversary has the new event below
		SAO:RegisterEventHandler(self, "LEARNED_SPELL_IN_SKILL_LINE", "Main init");
	else
		SAO:RegisterEventHandler(self, "LEARNED_SPELL_IN_TAB", "Main init");
	end
	SAO:RegisterEventHandler(self, "LOADING_SCREEN_DISABLED", "Main init");
	SAO:RegisterEventHandler(self, "PLAYER_LOGIN", "Main init");
	SAO:RegisterEventHandler(self, "ADDON_LOADED", "Main init");
	for _, var in pairs(SAO.Variables) do
		if type(var.event.isRequired) == 'function' and var.event.isRequired()
		or type(var.event.isRequired) == 'boolean' and var.event.isRequired then
			for _, eventName in ipairs(var.event.names or {}) do
				SAO:RegisterEventHandler(self, eventName, "Main init: Variable "..var.core);
			end
			for unitName, eventName in pairs(var.event.unitNames or {}) do
				if type(eventName) == 'string' then
					SAO:RegisterEventHandler(self, eventName, "Main init: Variable "..var.core, unitName);
				elseif type(eventName) == 'table' then
					for _, subEventName in ipairs(eventName) do
						SAO:RegisterEventHandler(self, subEventName, "Main init: Variable "..var.core, unitName);
					end
				end
			end
		end
	end
	-- Can initialize event dispatcher now because all event handlers must have been registered by now
	SAO:InitializeEventDispatcher();
end

function SpellActivationOverlay_OnChangeGeometry(self)
	SAO:Trace(Module, "SpellActivationOverlay_OnChangeGeometry");

	-- Ignores self.scale because it should be used to scale alerts, not core
	local newSize = 256 * sizeScale + self.offset;
	-- Resize the parent instead of self because the parent is the one bearing the Size element
	self:GetParent():SetSize(newSize, newSize);
	self:GetParent():SetPoint("CENTER", self:GetParent():GetParent(), "CENTER", self.center.x, self.center.y);

	-- Resize existing overlays and prepare variables for future overlays
	longSide = 256 * sizeScale * self.scale;
	shortSide = 128 * sizeScale * self.scale;
	SAO.AuraContainer:updateGeometry({
		longSide = longSide,
		shortSide = shortSide,
		scale = sizeScale * self.scale,
	});
	for _, overlayList in pairs(self.overlaysInUse) do
		for i=1, #overlayList do
			local overlay = overlayList[i];
			overlay:SetGeometry(longSide, shortSide);
		end
	end

	-- Resize offsets for overlays that offset a mask when out of combat
	for _, overlay in ipairs(self.combatOnlyOverlays) do
		if overlay.combat.animOut:IsPlaying() then
			-- Calling the 'Play' custom function for animOut will setup its offset
			SpellActivationOverlayFrame_PlayCombatAnimOut(overlay.combat.animOut);
		end
	end
end

function SpellActivationOverlayFrame_ResetCombatFade(self)
	if not self.disableDimOutOfCombat and not InCombatLockdown() then
		self.combatAnimOut:Stop();
		self.combatAnimIn:Play();
	end
end

function SpellActivationOverlay_OnChangeTimerVisibility(self)
	SAO:Trace(Module, "SpellActivationOverlay_OnChangeTimerVisibility");

	useVisualCountdown = self.useVisualCountdown;
	textCountdownScale = self.textCountdownScale;

	for _, overlayList in pairs(self.overlaysInUse) do
		for i=1, #overlayList do
			local overlay = overlayList[i];
			overlay.mask:SetShown(useVisualCountdown);
			if overlay.hasText and textCountdownScale > 0 then
				overlay.durationText.text:SetScale(textCountdownScale * sizeScale * self.scale);
			end
			SpellActivationOverlay_UpdateDurationText(overlay);
		end
	end
end

function SpellActivationOverlay_OnChangeSoundToggle(self)
	SAO:Trace(Module, "SpellActivationOverlay_OnChangeSoundToggle");

	if useSound == self.useSound then
		return;
	end

	useSound = self.useSound;

	if useSound then
		for _, overlayList in pairs(self.overlaysInUse) do
			if #overlayList > 0 then
				-- Play generic sound if at least one effect is displayed
				-- No need to spam players with several effects, because currently there is only one type of sound effect
				overlayList[1].soundHandle = SAO:PlaySpellAlertSound();
				-- Please note, we might play a sound for a non-pulsing alert (which should not play sounds),
				-- but that's a minor issue, and we might even argue that it's for the better,
				-- because it gives feedback that the player actually changed the sound option
				break;
			end
		end
	else
		for _, overlayList in pairs(self.overlaysInUse) do
			for i=1, #overlayList do
				local overlay = overlayList[i];
				SAO:StopSpellAlertSound(overlay.soundHandle);
				overlay.soundHandle = nil;
			end
		end
	end
end

function SpellActivationOverlay_OnEvent(self, event, ...)
	SAO:TraceThrottled(event, Module, "SpellActivationOverlay_OnEvent "..tostring(event));
	local dispatcher = SAO.CentralizedEventDispatcher[event];
	if dispatcher then
		for _, func in ipairs(dispatcher) do
			func(self, SAO, event, ...);
		end
	end
end

local complexLocationTable = {
	["RIGHT (FLIPPED)"] = {
		RIGHT = {	hFlip = true },
	},
	["BOTTOM (FLIPPED)"] = {
		BOTTOM = { vFlip = true },
	},
	["LEFT + RIGHT (FLIPPED)"] = {
		LEFT = {},
		RIGHT = { hFlip = true },
	},
	["TOP + BOTTOM (FLIPPED)"] = {
		TOP = {},
		BOTTOM = { vFlip = true },
	},
	["LEFT (CW)"] = {
		LEFT = { cw = 1 },
	},
	["LEFT (CCW)"] = {
		LEFT = { cw = -1 },
	},
	["LEFT (180)"] = {
		LEFT = { hFlip = true, vFlip = true },
	},
	["LEFT (VFLIPPED)"] = {
		LEFT = { vFlip = true },
	},
	["RIGHT (CW)"] = {
		RIGHT = { cw = 1 },
	},
	["RIGHT (CCW)"] = {
		RIGHT = { cw = -1 },
	},
	["RIGHT (180)"] = {
		RIGHT = { hFlip = true, vFlip = true },
	},
	["RIGHT (VFLIPPED)"] = {
		RIGHT = { vFlip = true },
	},
	["TOP (CW)"] = {
		TOP = { cw = 1 },
	},
	["TOP (CCW)"] = {
		TOP = { cw = -1 },
	},
	["TOP (180)"] = {
		TOP = { hFlip = true, vFlip = true },
	},
	["TOP (HFLIPPED)"] = {
		TOP = { hFlip = true },
	},
	["BOTTOM (CW)"] = {
		BOTTOM = { cw = 1 },
	},
	["BOTTOM (CCW)"] = {
		BOTTOM = { cw = -1 },
	},
	["BOTTOM (180)"] = {
		BOTTOM = { hFlip = true, vFlip = true },
	},
	["BOTTOM (HFLIPPED)"] = {
		BOTTOM = { hFlip = true },
	},
}

function SpellActivationOverlay_ShowAllOverlays(self, spellID, texturePath, positions, scale, r, g, b, a, autoPulse, forcePulsePlay, endTime, combatOnly, extra)
	if SAO.Shutdown:IsAddonDisabled() then
		return;
	end
	SAO:Trace(Module, "SpellActivationOverlay_ShowAllOverlays "..tostring(spellID));
	positions = strupper(positions);
	if ( complexLocationTable[positions] ) then
		for location, info in pairs(complexLocationTable[positions]) do
			SpellActivationOverlay_ShowOverlay(self, spellID, texturePath, location, scale, { r, g, b, a }, info, autoPulse, forcePulsePlay, endTime, combatOnly, extra);
		end
	else
		local posInfo = {};
		SpellActivationOverlay_ShowOverlay(self, spellID, texturePath, positions, scale, { r, g, b, a }, posInfo, autoPulse, forcePulsePlay, endTime, combatOnly, extra);
	end
end

function SpellActivationOverlay_ShowOverlay(self, spellID, texturePath, position, scale, color, posInfo, autoPulse, forcePulsePlay, endTime, combatOnly, extra)
	SAO:Trace(Module, "SpellActivationOverlay_ShowOverlay "..tostring(spellID).." "..position);
	SAO:Debug(Module, "Starting Overlay at location "..position.." for spell ID "..spellID.." "..SAO:GetSpellName(spellID, "")..(endTime and (" for "..math.floor((type(endTime) == 'number' and endTime or endTime.endTime)-GetTime()+0.5).." secs") or ""));
	local r, g, b, a = unpack(color);
	local vFlip, hFlip, cw = posInfo.vFlip, posInfo.hFlip, posInfo.cw;

	if (SpellActivationOverlayDB and SpellActivationOverlayDB.alert and not SpellActivationOverlayDB.alert.enabled) then
		-- Last chance to quit displaying the overlay, if the main overlay flag is disabled
		return;
	end

	local overlay = SpellActivationOverlay_GetOverlay(self, spellID, position);
	SAO_LastShownOverlay = overlay; -- Global variable for debugging purposes
	overlay.spellID = spellID;
	overlay.position = position;
	overlay.scale = scale;
	overlay.hasText = true;
	if type(extra) == 'table' and type(extra.text) ~= 'nil' then
		overlay.hasText = extra.text;
	end
	
	local texLeft, texRight, texTop, texBottom = 0, 1, 0, 1;
	if ( vFlip ) then
		texTop, texBottom = 1, 0;
	end
	if ( hFlip ) then
		texLeft, texRight = 1, 0;
	end
	if ( not cw or cw == 0 ) then
		overlay.texture:SetTexCoord(texLeft, texRight, texTop, texBottom);
--		overlay.texture:SetTexCoord(texLeft,texTop, texLeft,texBottom, texRight,texTop, texRight,texBottom); -- Written for reference
	elseif ( cw > 0 ) then
		overlay.texture:SetTexCoord(texLeft,texBottom, texRight,texBottom, texLeft,texTop, texRight,texTop);
	else
		overlay.texture:SetTexCoord(texRight,texTop, texLeft,texTop, texRight,texBottom, texLeft,texBottom);
	end

	local outerFactor = type(extra) == 'table' and extra.outer or 0;

	overlay.SetGeometry = function(self, longSide, shortSide)
		local parent = self:GetParent();

		self:ClearAllPoints();

		local outerSide = outerFactor * shortSide * scale;

		local width, height;
		if ( position == "CENTER" ) then
			width, height = longSide, longSide;
			self:SetPoint("CENTER", parent, "CENTER", 0, 0);
		elseif ( position == "LEFT" ) then
			width, height = shortSide, longSide;
			self:SetPoint("RIGHT", parent, "LEFT", -outerSide, 0);
		elseif ( position == "RIGHT" ) then
			width, height = shortSide, longSide;
			self:SetPoint("LEFT", parent, "RIGHT", outerSide, 0);
		elseif ( position == "TOP" ) then
			width, height = longSide, shortSide;
			self:SetPoint("BOTTOM", parent, "TOP", 0, outerSide);
		elseif ( position == "BOTTOM" ) then
			width, height = longSide, shortSide;
			self:SetPoint("TOP", parent, "BOTTOM", 0, -outerSide);
		elseif ( position == "TOPRIGHT" ) then
			width, height = shortSide, shortSide;
			self:SetPoint("BOTTOMLEFT", parent, "TOPRIGHT", outerSide, outerSide);
		elseif ( position == "TOPLEFT" ) then
			width, height = shortSide, shortSide;
			self:SetPoint("BOTTOMRIGHT", parent, "TOPLEFT", -outerSide, outerSide);
		elseif ( position == "BOTTOMRIGHT" ) then
			width, height = shortSide, shortSide;
			self:SetPoint("TOPLEFT", parent, "BOTTOMRIGHT", outerSide, -outerSide);
		elseif ( position == "BOTTOMLEFT" ) then
			width, height = shortSide, shortSide;
			self:SetPoint("TOPRIGHT", parent, "BOTTOMLEFT", -outerSide, -outerSide);
		else
			--GMError("Unknown SpellActivationOverlay position: "..tostring(position));
			return;
		end

		self:SetSize(width * scale, height * scale);
		self.mask:SetSize(longSide * scale, longSide * scale);
		self.combat:SetSize(longSide * scale * combatOverlayFactor, longSide * scale * combatOverlayFactor);
		if overlay.hasText and textCountdownScale > 0 then
			self.durationText.text:SetScale(textCountdownScale * sizeScale * parent.scale);
		end
		-- Combat mask texture is bigger, to get an 'eye of the storm' effect at start
	end
	overlay:SetGeometry(longSide, shortSide);
	
	overlay.texture:SetTexture(texturePath);
	overlay.texture:SetVertexColor(r / 255, g / 255, b / 255);
	overlay.texture:SetDesaturation(type(extra) == 'table' and extra.desaturate == true and 1 or 0);
	overlay.alpha = a / 255; -- Don't bother setting the vertex color alpha, it will be overwritten by animations
	overlay.durationText:SetAlpha(overlay.alpha);
	
	overlay.animOut:Stop();	--In case we're in the process of animating this out.
	local alreadyShown = overlay:IsShown();
	if useSound and (autoPulse or forcePulsePlay) and not alreadyShown then
		overlay.soundHandle = SAO:PlaySpellAlertSound();
	end
	-- Circumvent a bug with pulse animations
	-- First, hide the overlay temporarily
	-- Then, very quickly (but not too quickly) start the pulse animation sooner, which kind of fixes the animation issue
	-- If we do not do this, we might see a weird flash for a brief moment at the very beginning of overlay:Show()
	if ( combatOnly ) then
		overlay.animIn.alpha1:SetToAlpha(0.01);
		overlay.animIn.alpha2:SetFromAlpha(0.01);
	else
		overlay.animIn.alpha1:SetToAlpha(0.5 * overlay.alpha);
		overlay.animIn.alpha2:SetFromAlpha(0.5 * overlay.alpha);
	end
	overlay.animIn.alpha2:SetToAlpha(overlay.alpha);
	overlay.animOut.alpha1:SetFromAlpha(overlay.alpha);
	overlay:Show();
	if ( forcePulsePlay and not overlay.pulse:IsPlaying() ) then
		overlay.pulse:Play();
	end
	overlay.pulse.autoPlay = autoPulse;

	overlay.mask:SetShown(useVisualCountdown);

	SpellActivationOverlay_SetOverlayTimer(self, overlay, endTime);
	SpellActivationOverlay_UpdateDurationText(overlay);

	overlay.combatOnly = combatOnly;
	if ( combatOnly ) then
		tDeleteItem(self.combatOnlyOverlays, overlay); -- In case it was already in the list
		tinsert(self.combatOnlyOverlays, overlay);
		if ( InCombatLockdown() ) then
			overlay.combat.animOut:Stop();
			-- SpellActivationOverlayFrame_PlayCombatAnimIn(overlay.combat.animIn); -- Do not play combat.animIn if already in combat
		elseif ( self.disableDimOutOfCombat ) then -- Do not start animOut, because animIn will be started about 10 lines below
			overlay.combat.animIn:Stop();
			SpellActivationOverlayFrame_PlayCombatAnimOut(overlay.combat.animOut);
		end
	else
		tDeleteItem(self.combatOnlyOverlays, overlay);
	end

	if ( not self.disableDimOutOfCombat and not InCombatLockdown() ) then
		-- Simulate a short, fake in-combat mode, to make the spell alert more visible
		SpellActivationOverlayFrame_ResetCombatFade(self);
		if ( combatOnly ) then
			-- Playing combat.animIn to add a smoother fade-in animation when not in combat
			-- Because the player is not in combat, the 'very quick' popup is overkill
			overlay.combat.animOut:Stop();
			SpellActivationOverlayFrame_PlayCombatAnimIn(overlay.combat.animIn);
		end
	end

	local frameStrata = type(extra) == 'table' and extra.strata or "MEDIUM";
	overlay:SetFrameStrata(frameStrata);
	overlay.durationText:SetFrameStrata(frameStrata);

	local frameLevel = type(extra) == 'table' and extra.level or SAO.Constants.DefaultLevel;
	overlay:SetFrameLevel(frameLevel);
	overlay.durationText:SetFrameLevel(frameLevel + 1);
end

function SpellActivationOverlay_DumpCombatOnlyOverlays()
	SAO:Info(Module, "Listing combat-only overlays ("..#SAO.Frame.combatOnlyOverlays.." item"..(#SAO.Frame.combatOnlyOverlays == 1 and "" or "s")..")");
	for i, overlay in pairs(SAO.Frame.combatOnlyOverlays) do
		SAO:Info(Module, "combat-only-overlay["..i.."] location == "..overlay.position..", ".."spell ID == "..overlay.spellID.." "..SAO:GetSpellName(overlay.spellID, ""));
	end
end

function SpellActivationOverlay_GetOverlay(self, spellID, position)
	local overlayList = self.overlaysInUse[spellID];
	local overlay;
	if ( overlayList ) then
		for i=1, #overlayList do
			if ( overlayList[i].position == position ) then
				overlay = overlayList[i];
			end
		end
	end
	
	if ( not overlay ) then
		overlay = SpellActivationOverlay_GetUnusedOverlay(self);
		if ( overlayList ) then
			tinsert(overlayList, overlay);
		else
			self.overlaysInUse[spellID] = { overlay };
		end
	end
	
	return overlay;
end

function SpellActivationOverlay_HideOverlays(self, spellID)
	SAO:Trace(Module, "SpellActivationOverlay_HideOverlays "..tostring(spellID));
	local overlayList = self.overlaysInUse[spellID];
	if ( overlayList ) then
		for i=1, #overlayList do
			local overlay = overlayList[i];
			SAO:Debug(Module, "Hiding Overlay at location "..overlay.position.." for spell ID "..overlay.spellID.." "..SAO:GetSpellName(overlay.spellID, ""));
			overlay.pulse:Pause();
			overlay.animOut:Play();
		end
	end
end

function SpellActivationOverlay_HideAllOverlays(self)
	SAO:Trace(Module, "SpellActivationOverlay_HideAllOverlays");
	for spellID, overlayList in pairs(self.overlaysInUse) do
		SpellActivationOverlay_HideOverlays(self, spellID);
	end
end

function SpellActivationOverlay_SetAllOverlayTimers(self, spellID, endTime)
	SAO:Trace(Module, "SpellActivationOverlay_SetAllOverlayTimers "..tostring(spellID).." "..tostring(endTime));

	if ( not endTime ) then
		return
	end

	local overlayList = self.overlaysInUse[spellID];
	if ( overlayList ) then
		for i=1, #overlayList do
			local overlay = overlayList[i];
			SpellActivationOverlay_SetOverlayTimer(self, overlay, endTime);
		end
	end
end

function SpellActivationOverlay_SetOverlayTimer(self, overlay, endTime)
	SAO:Trace(Module, "SpellActivationOverlay_SetOverlayTimer "..tostring(overlay).." "..tostring(endTime));

	local startTime = type(endTime) == 'table' and endTime.startTime or nil;
	endTime = type(endTime) == 'table' and endTime.endTime or endTime;
	if ( not endTime or endTime <= GetTime() ) then
		return; -- endTime not set or "too soon"
	end

	local maxLag = 0.25; -- Estimated maximum lag, used to compare existing endTime with new endTime
	if ( type(overlay.endTime) == 'number' and SAO:IsTimeAlmostEqual(endTime, overlay.endTime, maxLag) ) then
		return; -- Overlay already has similar endTime: assume this is the same timer
	end
	overlay.endTime = endTime;
	SpellActivationOverlay_UpdateDurationText(overlay);

	SAO:Debug(Module, "Setting Overlay Timer at location "..overlay.position.." for spell ID "..overlay.spellID.." "..SAO:GetSpellName(overlay.spellID, "")..(endTime and (" for "..math.floor(endTime-GetTime()+0.5).." secs") or " without time"));

	local offset = startTime and (GetTime() - startTime) or 0;
	local duration = endTime - GetTime() + offset - 0.1; -- Subtract 0.1 to account for final shrink
	local position = overlay.position;
	local isHorizontal = position:sub(1, 3) == "TOP" or position:sub(1, 6) == "BOTTOM";
	local isVertical = position:sub(#position-3) == "LEFT" or position:sub(#position-4) == "RIGHT";
	if ( isHorizontal and isVertical ) then
		-- Corner
		overlay.mask.timeoutXY.scaleXY:SetDuration(duration);
		overlay.mask.timeoutXY:Stop();
		overlay.mask.timeoutXY:Play(false, offset);
	elseif ( isHorizontal ) then
		-- Top/Bottom
		overlay.mask.timeoutX.scaleX:SetDuration(duration);
		overlay.mask.timeoutX:Stop();
		overlay.mask.timeoutX:Play(false, offset);
	elseif ( isVertical ) then
		-- Left/Right
		overlay.mask.timeoutY.scaleY:SetDuration(duration);
		overlay.mask.timeoutY:Stop();
		overlay.mask.timeoutY:Play(false, offset);
	end
end

function SpellActivationOverlay_GetUnusedOverlay(self)
	local overlay = tremove(self.unusedOverlays, #self.unusedOverlays);
	if ( not overlay ) then
		overlay = SpellActivationOverlay_CreateOverlay(self);
	end
	return overlay;
end

function SpellActivationOverlay_CreateOverlay(self)
	SAO:Trace(Module, "SpellActivationOverlay_CreateOverlay");
	local overlay = CreateFrame("Frame", nil, self, "SpellActivationOverlayAddonTemplate");
	overlay.durationText = CreateFrame("Frame", nil, self, "SpellActivationOverlayDurationTextTemplate");
	overlay.durationText.overlay = overlay;
	overlay.durationText:SetAllPoints(overlay);
	return overlay;
end

function SpellActivationOverlay_UpdateDurationText(overlay)
	local durationText = overlay.durationText;
	local remaining = overlay.endTime and overlay.endTime - GetTime();
	if not overlay.hasText or textCountdownScale <= 0 or not overlay:IsShown() or not remaining or remaining <= 0 then
		durationText:Hide();
		return;
	end

	local seconds = math.ceil(remaining);
	if durationText.seconds ~= seconds then
		durationText.text:SetText(seconds);
		durationText.seconds = seconds;
	end
	durationText:Show();
end

function SpellActivationOverlayDuration_OnUpdate(self)
	SpellActivationOverlay_UpdateDurationText(self.overlay);
end

function SpellActivationOverlayTexture_OnShow(self)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnShow");
	self.animIn:Play();
end

function SpellActivationOverlayTexture_TerminateOverlay(overlay)
	SAO:Trace(Module, "SpellActivationOverlayTexture_TerminateOverlay "..tostring(overlay));
	SAO:Debug(Module, "Terminating Overlay at location "..overlay.position.." for spell ID "..overlay.spellID.." "..SAO:GetSpellName(overlay.spellID, ""));

	local overlayParent = overlay:GetParent();

	-- No longer need to pulse
	overlay.pulse:Stop();

	-- Stop animations that may re-trigger terminate when they finish
	overlay.animOut:Stop();
	overlay.mask.timeoutXY:Stop();
	overlay.mask.timeoutX:Stop();
	overlay.mask.timeoutY:Stop();
	overlay.combat.animIn:Stop();
	overlay.combat.animOut:Stop();

	-- Stop playing sound
	SAO:StopSpellAlertSound(overlay.soundHandle, 1000);
	overlay.soundHandle = nil;

	-- Hide the overlay and make it available again in the pool for future use
	overlay.mask:SetAlpha(0); -- Set alpha to zero, because next time we want to start unnoticed
	overlay.mask:SetScale(1); -- Reset scale, in case a previous animation shrank it to 0.01
	overlay.endTime = nil; -- Reset endTime, to avoid excessive optimizations when re-using this overlay
	overlay.durationText:Hide();
	overlay.durationText.seconds = nil;
	overlay:Hide();
	tDeleteItem(overlayParent.overlaysInUse[overlay.spellID], overlay);
	tinsert(overlayParent.unusedOverlays, overlay);
	tDeleteItem(overlayParent.combatOnlyOverlays, overlay);
end

function SpellActivationOverlayFrame_OnTimeoutFinished(anim)
	SAO:Trace(Module, "SpellActivationOverlayFrame_OnTimeoutFinished "..tostring(anim));
	local mask = anim:GetParent();
	local overlay = mask:GetParent();
	mask:SetScale(0.01); -- Shrink mask scale to 0.01 to avoid glitches with final animation below
	-- Start the fade-out animation, which will eventually terminate the overlay
	overlay.animOut:Play();
end

function SpellActivationOverlayFrame_GetCombatAnimOffsetFarAway(anim)
	local combat = anim:GetParent();
	local overlay = combat:GetParent();
	local frame = overlay:GetParent();
	local position = overlay.position;

	local baseLongSide = 256;
	local baseShortSide = 128;
	local farAway = ((baseLongSide-baseShortSide) / 2 + baseShortSide) * sizeScale * frame.scale * overlay.scale * combatOverlayFactor;

	if ( position == "CENTER" ) then
		return 0, 0;
	elseif ( position == "LEFT" ) then
		return farAway, 0;
	elseif ( position == "RIGHT" ) then
		return -farAway, 0;
	elseif ( position == "TOP" ) then
		return 0, -farAway;
	elseif ( position == "BOTTOM" ) then
		return 0, farAway;
	elseif ( position == "TOPRIGHT" ) then
		return -farAway, -farAway;
	elseif ( position == "TOPLEFT" ) then
		return farAway, -farAway;
	elseif ( position == "BOTTOMRIGHT" ) then
		return -farAway, farAway;
	elseif ( position == "BOTTOMLEFT" ) then
		return farAway, farAway;
	else
		--GMError("Unknown SpellActivationOverlay position: "..tostring(position));
		return;
	end
end

function SpellActivationOverlayFrame_PlayCombatAnimIn(animIn)
	SAO:Trace(Module, "SpellActivationOverlayFrame_PlayCombatAnimIn "..tostring(animIn));

	local offsetX, offsetY = SpellActivationOverlayFrame_GetCombatAnimOffsetFarAway(animIn);
	offsetX, offsetY = 0.7 * offsetX, 0.7 * offsetY -- Attenuate distance to make it visible sooner
	animIn.point1:SetOffset(offsetX, offsetY);
	animIn.point2:SetOffset(-offsetX, -offsetY);

	animIn:Play();
end

function SpellActivationOverlayFrame_PlayCombatAnimOut(animOut)
	SAO:Trace(Module, "SpellActivationOverlayFrame_PlayCombatAnimOut "..tostring(animOut));

	local offsetX, offsetY = SpellActivationOverlayFrame_GetCombatAnimOffsetFarAway(animOut);
	animOut.point1:SetOffset(offsetX, offsetY);

	animOut:Play();
end

function SpellActivationOverlayTexture_ShowCombatMask(anim)
	SAO:Trace(Module, "SpellActivationOverlayTexture_ShowCombatMask "..tostring(anim));

	local combat = anim:GetParent():GetParent();
	combat:SetTexture("Interface/AddOns/SpellActivationOverlay/textures/maskzero");

	local overlay = combat:GetParent();
	SAO:Debug(Module, "Showing combat mask for Overlay at location "..overlay.position.." for spell ID "..overlay.spellID.." "..SAO:GetSpellName(overlay.spellID, ""));
end

function SpellActivationOverlayTexture_HideCombatMask(anim)
	SAO:Trace(Module, "SpellActivationOverlayTexture_HideCombatMask "..tostring(anim));

	local combat = anim:GetParent():GetParent();
	combat:SetTexture("");

	local overlay = combat:GetParent();
	SAO:Debug(Module, "Hiding combat mask for Overlay at location "..overlay.position.." for spell ID "..overlay.spellID.." "..SAO:GetSpellName(overlay.spellID, ""));
end

function SpellActivationOverlayTexture_OnCombatAnimInPlay(animIn)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnCombatAnimInPlay "..tostring(animIn));
	SpellActivationOverlayTexture_HideCombatMask(animIn);
end

function SpellActivationOverlayTexture_OnCombatAnimInFinished(animIn)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnCombatAnimInFinished "..tostring(animIn));
	SpellActivationOverlayTexture_ShowCombatMask(animIn);
end

function SpellActivationOverlayTexture_OnCombatAnimInStop(animIn)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnCombatAnimInStop "..tostring(animIn));
	SpellActivationOverlayTexture_ShowCombatMask(animIn);
end

function SpellActivationOverlayTexture_OnCombatAnimOutPlay(animOut)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnCombatAnimOutPlay "..tostring(animOut));
	SpellActivationOverlayTexture_ShowCombatMask(animOut);
end

function SpellActivationOverlayTexture_OnFadeInPlay(animGroup)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnFadeInPlay "..tostring(animGroup));
	local overlay = animGroup:GetParent();
	overlay:SetAlpha(0);
end

function SpellActivationOverlayTexture_OnFadeInFinished(animGroup)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnFadeInFinished "..tostring(animGroup));
	local overlay = animGroup:GetParent();
	overlay:SetAlpha(overlay.alpha);
	if ( overlay.pulse.autoPlay and not overlay.pulse:IsPlaying() ) then
		overlay.pulse:Play();
	end
end

function SpellActivationOverlayTexture_PreStartPulse(anim)
	SAO:Trace(Module, "SpellActivationOverlayTexture_PreStartPulse "..tostring(anim));
	local overlay = anim:GetParent():GetParent();
	if ( overlay.combatOnly and overlay.pulse.autoPlay and not overlay.pulse:IsPlaying() ) then
		overlay.pulse:Play();
	end
end

function SpellActivationOverlayTexture_OnFadeOutFinished(anim)
	SAO:Trace(Module, "SpellActivationOverlayTexture_OnFadeOutFinished "..tostring(anim));
	local overlay = anim:GetRegionParent();
	SpellActivationOverlayTexture_TerminateOverlay(overlay);
end

function SpellActivationOverlayFrame_OnFadeInFinished(anim)
	SAO:Trace(Module, "SpellActivationOverlayFrame_OnFadeInFinished "..tostring(anim));

	if ( not InCombatLockdown() ) then
		-- Fade-out immediately if not in combat
		-- Although it may look counter-intuitive to be out-of-combat during an in-combat animation,
		-- This may actually happen if the in-combat mode was forced to showcase out-of-combat procs e.g., healing-based procs
		local frame = anim:GetParent();
		if ( not frame.disableDimOutOfCombat ) then
			frame.combatAnimOut:Play();
			for _, overlay in ipairs(frame.combatOnlyOverlays) do
				SpellActivationOverlayFrame_PlayCombatAnimOut(overlay.combat.animOut);
			end
		end
	end
end

function SpellActivationOverlayFrame_OnEnterCombat(anim)
	SAO:Trace(Module, "SpellActivationOverlayFrame_OnEnterCombat "..tostring(anim));
	-- Combat has started, or pseudo-started
	-- A pseudo-start happens when a proc was just triggered and the effect is visible shortly
	-- In this case, the player may or may not be in combat, but overlays will be visible as if in combat
	local frame = anim:GetParent();
	frame.inPseudoCombat = true;
end

function SpellActivationOverlayFrame_OnLeaveCombat(anim)
	SAO:Trace(Module, "SpellActivationOverlayFrame_OnLeaveCombat "..tostring(anim));
	-- Combat has finished, or pseudo-finished (see SpellActivationOverlayFrame_OnEnterCombat)
	local frame = anim:GetParent();
	frame.inPseudoCombat = false;
end

function SpellActivationOverlayFrame_SetForceAlpha1(enabled)
	SAO:Trace(Module, "SpellActivationOverlayFrame_SetForceAlpha1 "..tostring(enabled));

	local self = SpellActivationOverlayAddonFrame;
	if (enabled) then
		if (not self.disableDimOutOfCombat) then
			self.disableDimOutOfCombat = 1;
			self.combatAnimOut:Stop();	--In case we're in the process of animating this out.
			self:SetAlpha(1);
			for _, overlay in ipairs(self.combatOnlyOverlays) do
				overlay.combat.animOut:Stop();
				overlay.texture:SetAlpha(1);
			end
		else
			-- Set last digit
			self.disableDimOutOfCombat = self.disableDimOutOfCombat-self.disableDimOutOfCombat%10+1;
		end
	else
		if (self.disableDimOutOfCombat) then
			-- Reset last digit
			self.disableDimOutOfCombat = self.disableDimOutOfCombat-self.disableDimOutOfCombat%10;

			if (self.disableDimOutOfCombat == 0) then
				self.disableDimOutOfCombat = nil;
				if (not InCombatLockdown()) then
					self.combatAnimOut:Play();
					for _, overlay in ipairs(self.combatOnlyOverlays) do
						SpellActivationOverlayFrame_PlayCombatAnimOut(overlay.combat.animOut);
					end
				end
			end
		end
	end
end

function SpellActivationOverlayFrame_SetForceAlpha2(enabled)
	SAO:Trace(Module, "SpellActivationOverlayFrame_SetForceAlpha2 "..tostring(enabled));

	local self = SpellActivationOverlayAddonFrame;
	if (enabled) then
		if (not self.disableDimOutOfCombat) then
			self.disableDimOutOfCombat = 10;
			self.combatAnimOut:Stop();	--In case we're in the process of animating this out.
			self:SetAlpha(1);
			for _, overlay in ipairs(self.combatOnlyOverlays) do
				overlay.combat.animOut:Stop();
				overlay.texture:SetAlpha(1);
			end
		else
			-- Set second-to-last digit
			self.disableDimOutOfCombat = self.disableDimOutOfCombat%10+10;
		end
	else
		if (self.disableDimOutOfCombat) then
			-- Reset second-to-last digit
			self.disableDimOutOfCombat = self.disableDimOutOfCombat%10;

			if (self.disableDimOutOfCombat == 0) then
				self.disableDimOutOfCombat = nil;
				if (not InCombatLockdown()) then
					self.combatAnimOut:Play();
					for _, overlay in ipairs(self.combatOnlyOverlays) do
						SpellActivationOverlayFrame_PlayCombatAnimOut(overlay.combat.animOut);
					end
				end
			end
		end
	end
end
