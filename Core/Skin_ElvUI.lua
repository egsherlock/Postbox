local _, ns = ...

-- =====================================================================
-- Postbox :: ElvUI skin (optional, auto-applied)
-- ---------------------------------------------------------------------
-- This file is a no-op unless ElvUI is installed and loaded. It restyles
-- the Postbox window to match ElvUI's look, and — if ElvUI_WindTools is
-- present — adds its shadow/glow border. Everything is guarded with pcall
-- so a future ElvUI API change can never break Postbox itself; at worst
-- the addon falls back to its own built-in theme.
-- =====================================================================

local E = _G.ElvUI and _G.ElvUI[1]
if not E then return end

local S = E:GetModule("Skins", true)
if not S then return end

local Skin = {}
-- For the Blizzard skin (Core/Skin_Blizzard.lua, HostStoodDown): where this
-- skin is loaded, a window EllesmereUI's skin stands down from is this
-- skin's to take (Claim, below), not the Blizzard skin's.
ns.ElvUISkin = Skin

-- Every Postbox window this skin has painted (weak): what an accent change
-- sweeps for plates.
Skin._windows = setmetatable({}, { __mode = "k" })

-- ------------------------------------------------------------------
-- Accent: ElvUI's value colour
-- ------------------------------------------------------------------
-- ElvUI's accent is its "value colour" (General > Media; blue by default,
-- often the class colour), kept resolved as an r/g/b colour table in
-- E.media.rgbvaluecolor. Theme.GetAccent asks here first, so every accent
-- token Postbox paints with -- selected marks, headings, the tabs' underline
-- -- is ElvUI's own, and there is one accent in the window rather than
-- Postbox's gold beside a tab yellow.
function Skin.GetAccent()
  local media = E.media
  local c = media and media.rgbvaluecolor
  if type(c) ~= "table" then return nil end
  local r, g, b = c.r, c.g, c.b
  if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
  return nil
end

-- ------------------------------------------------------------------
-- WindTools shadow (optional). Falls back to ElvUI's native shadow.
-- ------------------------------------------------------------------
local function GetWindToolsSkins()
  local WT = _G.WindTools and _G.WindTools[1]
  if not WT then return nil end
  local mod = WT.Modules and WT.Modules.Skins
  if mod and mod.CreateShadow then return mod end
  return nil
end

local function AddShadow(frame)
  if not frame then return end
  local WTS = GetWindToolsSkins()
  if WTS then
    pcall(function() WTS:CreateShadow(frame) end)
  elseif frame.CreateShadow then
    pcall(function() frame:CreateShadow() end)
  end
end

-- ------------------------------------------------------------------
-- Guarded element handlers
-- ------------------------------------------------------------------
local function HandleEditBox(e)
  if e and not e.__postboxSkinned then
    e.__postboxSkinned = true
    pcall(function() S:HandleEditBox(e) end)
  end
end

local function HandleButton(b)
  -- Only Postbox's own push-buttons (tagged by ns.Theme.CreateButton); never
  -- mail rows, attachment slots, or icon-only buttons.
  if b and b.__postboxButton and not b.__postboxSkinned then
    b.__postboxSkinned = true
    pcall(function() S:HandleButton(b, true) end)
  end
end

-- Checkboxes carry __postboxCheck (set by the options panel, the recipient
-- manager and the compose screen's C.O.D. toggle) and their caption is reachable
-- as __label. EllesmereUI has always styled both; ElvUI styled neither, because
-- a CheckButton reaching the generic Button branch below is discarded for want
-- of __postboxButton.
local function HandleCheck(c)
  if not c or c.__postboxSkinned then return end
  c.__postboxSkinned = true
  if S.HandleCheckBox then
    pcall(function() S:HandleCheckBox(c) end)
  end
end

local function HandleScroll(sf)
  if not sf then return end
  local name = sf.GetName and sf:GetName()
  local sb = sf.ScrollBar or (name and _G[name .. "ScrollBar"])
  if sb and not sb.__postboxSkinned then
    sb.__postboxSkinned = true
    -- ElvUI renamed the helper across versions; try the modern one first.
    if S.HandleScrollBar then
      pcall(function() S:HandleScrollBar(sb) end)
    elseif S.HandleTrimScrollBar then
      pcall(function() S:HandleTrimScrollBar(sb) end)
    end
    -- The addon reserves a wide gutter sized for the classic Blizzard scroll bar;
    -- ElvUI's bar is thinner, so pin it just inside the scroll frame's parent right
    -- edge to stop it overhanging and to keep it off the list content.
    local parent = sf:GetParent()
    if parent then
      pcall(function()
        sb:ClearAllPoints()
        sb:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, -18)
        sb:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -4, 18)
      end)
    end
  end
end

local function SkinThemedPanel(panel, template)
  -- Postbox's themed frames (text-field wraps, the mail-list area, the detail
  -- overlay, etc.) carry the addon's golden 'card'/'list' backdrop plus a tiled
  -- rock surface texture. Swap that for an ElvUI template so they read as clean
  -- ElvUI panels — and so the scroll bar sits on a clean background instead of the
  -- rock-textured gutter. Inner editboxes are skipped (see __postboxNoEditSkin) so
  -- the multiline field's backdrop can't grow with the text.
  if not panel or panel.__postboxSkinned then return end
  panel.__postboxSkinned = true
  if panel.pbSurfaceTexture then panel.pbSurfaceTexture:SetAlpha(0) end
  pcall(function() panel:StripTextures() end)
  if panel.SetTemplate then pcall(function() panel:SetTemplate(template or "Transparent") end) end
end

-- Recursive pass over content widgets: input-field wraps, edit boxes, scroll
-- bars and the addon's tagged push-buttons. Mail rows / icon buttons are left to
-- the addon's own theme.
local function SkinTree(frame, depth)
  if not frame or depth > 8 then return end
  local kids = { frame:GetChildren() }
  for i = 1, #kids do
    local c = kids[i]
    if c and c.IsObjectType then
      if c.__postboxInputWrap then
        SkinThemedPanel(c, "Default")
      -- The single authority for "this is one of Postbox's themed containers".
      --
      -- This used to probe for the addon's surface texture instead, which made
      -- the set of frames ElvUI skinned a side effect of which frames happened
      -- to get a texture. The two skins therefore disagreed: ElvUI skinned the
      -- type-ahead popup and the compose attachment slots but not the contact
      -- picker; EllesmereUI did the reverse. Core/Theme.lua now sets this key
      -- in the four places -- ApplyList / ApplyCard / ApplyBand / StyleInput --
      -- that are the only routes to a themed surface, so the two skins act on
      -- exactly the same frames. See SPEC-UI 3.3.
      elseif c.__postboxPanel then
        SkinThemedPanel(c, "Transparent")
      elseif c:IsObjectType("EditBox") then
        if not c.__postboxNoEditSkin then HandleEditBox(c) end
      elseif c:IsObjectType("ScrollFrame") then
        HandleScroll(c)
      -- Before the Button branch: a CheckButton *is* a Button, and the generic
      -- branch would drop it. Same order as Skin_EllesmereUI's tree walk.
      elseif c.__postboxCheck then
        HandleCheck(c)
      elseif c:IsObjectType("Button") then
        HandleButton(c)
      end
    end
    SkinTree(c, depth + 1)
  end
end

-- ------------------------------------------------------------------
-- Public entry points (called from Core/MailboxUI.lua)
-- ------------------------------------------------------------------

-- Re-skinnable, idempotent pass for content that can be (re)built while the
-- window is open (e.g. after a mail-list refresh).
function Skin.Refresh(frame)
  if not frame then return end
  pcall(function() SkinTree(frame, 0) end)
  -- The Mail/Read view selector is now a 2-button segmented toggle; its buttons
  -- carry __postboxButton and are skinned by SkinTree above, so nothing extra is
  -- needed here. Nothing in Postbox uses a Blizzard menu (see COMBAT_TAINT.md):
  -- the options panel, the contact picker and the select control are all frames
  -- the addon owns, so they arrive here as ordinary tagged children.
end

-- One-time skin of the main window. Safe to call more than once.
function Skin.Apply(frame)
  if not frame or frame.__postboxSkinned then return end
  frame.__postboxSkinned = true

  -- The shared claim record, read by Core/Skin_EllesmereUI.lua. This pass is
  -- StripTextures + SetTemplate + a shadow, none of which has an undo, so once
  -- it has run on a Postbox window a later EllesmereUI activation cannot take
  -- the window over cleanly -- it can only stand down. Set here rather than in
  -- Claim() because claiming ns.Skin harms nothing; painting is the point of no
  -- return.
  ns.SkinAppliedBy = "elvui"
  Skin._windows[frame] = true

  -- Hide Postbox's own golden marble/tint so ElvUI's backdrop shows through.
  for _, key in ipairs({ "pbWindowStone", "pbWindowTint" }) do
    if frame[key] then frame[key]:SetAlpha(0) end
  end

  pcall(function() frame:StripTextures() end)
  if frame.SetTemplate then pcall(function() frame:SetTemplate("Transparent") end) end

  -- BasicFrameTemplateWithInset exposes an .Inset child.
  if frame.Inset then
    pcall(function() frame.Inset:StripTextures() end)
    if frame.Inset.SetTemplate then pcall(function() frame.Inset:SetTemplate("Transparent") end) end
  end

  if frame.CloseButton and S.HandleCloseButton then
    pcall(function() S:HandleCloseButton(frame.CloseButton) end)
    -- Mirroring the cog (Theme.SeatClose): ElvUI draws its own X, a
    -- 12-unit mark on the button's centre, and leaves the button where the
    -- template put it; the cog's middle is 13 under the window's top on a
    -- host's bar (MailboxUI's cog, 18 tall, 4 down).
    local T = ns.Theme
    if T and T.SeatClose then pcall(T.SeatClose, frame.CloseButton, frame, -13, 12, 0) end
  end

  -- Tab buttons: prefer the tab handler, fall back to the button handler.
  -- The tabs are flat plates the addon draws itself (Core/Theme.lua), not
  -- Blizzard panel tabs: there is no Left/Middle/Right art for ElvUI to strip
  -- and no PanelTemplates pushed text-shift to undo. All this has to do is
  -- replace the selected-state visual with a flat underline and caption in the
  -- accent (ElvUI's value colour, through Theme) and a neutral caption on the
  -- others; the widget permanently retires its own plate art as soon as this
  -- override is installed, so nothing here needs to strip it. Painted from the
  -- live accent on every call, so an accent change repaints it by re-issuing
  -- the selection (Theme.RepaintPlates).
  if frame.TabButtons then
    for _, tab in pairs(frame.TabButtons) do
      if tab and not tab.__postboxSkinned then
        tab.__postboxSkinned = true
        local ok = false
        if S.HandleTab then ok = pcall(function() S:HandleTab(tab) end) end
        if not ok and S.HandleButton then pcall(function() S:HandleButton(tab) end) end

        if not tab.__activeAccent then
          tab.__activeAccent = tab:CreateTexture(nil, "OVERLAY")
          tab.__activeAccent:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 2, 1)
          tab.__activeAccent:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", -2, 1)
          tab.__activeAccent:SetHeight(2)
          tab.__activeAccent:Hide()
        end

        tab.__setSelectedOverride = function(t, selected)
          t:Enable()  -- belt and braces: the selected tab must stay clickable
          local T = ns.Theme
          local fs = t.GetFontString and t:GetFontString()
          if fs then
            -- Redundant against the current widget, which already centres its
            -- label, but kept because S:HandleTab's effect on the font string
            -- cannot be verified here.
            fs:ClearAllPoints()
            fs:SetPoint("CENTER", t, "CENTER", 0, 0)
            if T and T.SetColor then T.SetColor(fs, selected and "accentBright" or "plateCaption") end
          end
          if t.__activeBg then t.__activeBg:Hide() end
          local line = t.__activeAccent
          if line then
            if selected and T and T.GetAccentTone then
              local r, g, b = T.GetAccentTone("mark")
              line:SetColorTexture(r, g, b, 0.9)
            end
            line:SetShown(selected)
          end
        end
      end
    end

    -- Repaint the current selection now that overrides are installed, so the
    -- active tab is correct even outside the OnMailShow re-select path.
    local active = ns.MailboxUI and ns.MailboxUI._state and ns.MailboxUI._state.activeTab
    if active then
      for _, tab in pairs(frame.TabButtons) do
        if ns.Theme and ns.Theme.SetTabSelected then
          ns.Theme.SetTabSelected(tab, tab.tabId == active)
        end
      end
    end
  end

  AddShadow(frame)

  Skin.Refresh(frame)
end

-- ------------------------------------------------------------------
-- The kinds' drawer beside the Send window (Core/KindLine.lua)
-- ------------------------------------------------------------------
-- A strip that comes out of the window's side, open toward it, so the
-- window keeps its whole template edge. Its own lines on its top, its outer
-- side and its foot only, in ElvUI's border colour, as thick as the
-- template's own (E.mult); the top and foot run to its open edge. Postbox's
-- own textures: SetTemplate would draw four sides. Its ground is the
-- Default template's colour (a step lighter than Transparent's) at the
-- Transparent template's strength, the window's. frame.__pbDrawerOpen is the
-- open side ("LEFT", "RIGHT", "TOP" or "BOTTOM": turned above or below the
-- window, its two ends run to the open edge, its outer side between them,
-- Skin.DrawerLines); frame.__pbDrawerRing is left as the lines'
-- depth, and frame.__pbDrawerMoved is called when it moved. ElvUI keeps no
-- list Postbox can join, so KindLine paints it again at each layout; nothing
-- here allocates.
local function Channel(c, i, key, default)
  if type(c) ~= "table" then return default end
  local v = c[i]
  if type(v) ~= "number" then v = c[key] end
  return type(v) == "number" and v or default
end

-- A drawer's three lines, `w` deep: the two that run from its open edge to
-- its outer edge, the whole length of the frame (its top and foot on the
-- window's side, its two ends above or below it), and the outer side
-- between them.
function Skin.DrawerLines(frame, lines, w, open)
  local a, b, side = lines[1], lines[2], lines[3]
  a:ClearAllPoints()
  b:ClearAllPoints()
  side:ClearAllPoints()
  if open == "TOP" or open == "BOTTOM" then
    a:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    a:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    a:SetWidth(w)
    b:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    b:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    b:SetWidth(w)
    if open == "TOP" then
      side:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", w, 0)
      side:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -w, 0)
    else
      side:SetPoint("TOPLEFT", frame, "TOPLEFT", w, 0)
      side:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -w, 0)
    end
    side:SetHeight(w)
    return
  end
  a:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
  a:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
  a:SetHeight(w)
  b:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
  b:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
  b:SetHeight(w)
  if open == "RIGHT" then
    side:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -w)
    side:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, w)
  else
    side:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -w)
    side:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, w)
  end
  side:SetWidth(w)
end

function Skin.PaintDrawer(frame)
  local media = E.media
  local fill = frame.__pbElvDrawerFill
  local lines = frame.__pbElvDrawerLines
  if not fill then
    fill = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    fill:SetAllPoints(frame)
    frame.__pbElvDrawerFill = fill
    lines = {}
    for i = 1, 3 do
      local t = frame:CreateTexture(nil, "BORDER", nil, 7)
      if t.SetSnapToPixelGrid then
        t:SetSnapToPixelGrid(false)
        t:SetTexelSnappingBias(0)
      end
      lines[i] = t
    end
    frame.__pbElvDrawerLines = lines
  end
  local bg, fade, edge = media and media.backdropcolor, media and media.backdropfadecolor, media and media.bordercolor
  fill:SetColorTexture(Channel(bg, 1, "r", 0.1), Channel(bg, 2, "g", 0.1), Channel(bg, 3, "b", 0.1), Channel(fade, 4, "a", 0.8))
  local er, eg, eb = Channel(edge, 1, "r", 0), Channel(edge, 2, "g", 0), Channel(edge, 3, "b", 0)
  local w = (type(E.mult) == "number" and E.mult > 0) and E.mult or 1
  local open = frame.__pbDrawerOpen
  if lines.width ~= w or lines.open ~= open then
    lines.width, lines.open = w, open
    Skin.DrawerLines(frame, lines, w, open)
  end
  for i = 1, 3 do lines[i]:SetColorTexture(er, eg, eb, 1) end
  if frame.__pbDrawerRing ~= w then
    frame.__pbDrawerRing = w
    local moved = frame.__pbDrawerMoved
    if moved then moved() end
  end
end

-- ------------------------------------------------------------------
-- Claim (deferred, and second in line to EllesmereUI)
-- ------------------------------------------------------------------
-- Precedence used to be decided by timing alone: this file claimed ns.Skin at
-- file load and Core/Skin_EllesmereUI.lua replaced it at PLAYER_LOGIN. The two
-- use different idempotency keys, so nothing stopped both from running over the
-- same window if anything was built in between -- an ElvUI backdrop and shadow
-- under an EllesmereUI shell, and two selection overrides racing on each tab.
--
-- Now it is structural: with EllesmereUI loaded this skin stands down. It does
-- not test ns.SkinEllesmere, because that is published from the other file's
-- own PLAYER_LOGIN handler and handler order is not something to rely on; it
-- tests the host global, which is settled either way. The one case worth
-- recovering from is EllesmereUI being present but never claiming ns.Skin at
-- all -- so re-check once its own five-second handshake watchdog has had its
-- turn, and take the window then rather than leaving it unskinned.
--
-- The mirror of this -- EllesmereUI published AFTER login, by a load-on-demand
-- addon or a sub-addon that owns the global, so this skin claimed and possibly
-- painted first -- is handled on the other side: Activate() reads
-- ns.SkinAppliedBy and stands down rather than layering a shell over an
-- already-stripped window. Neither direction can now produce a half-skinned one.
-- ElvUI's look chosen by name, beside EllesmereUI (the style "elvui"): this
-- skin claims at login, ahead of EllesmereUI's, which declines it (its
-- UI.HostSkinAllowed is "host" only).
local function Chosen()
  local UI = ns.MailboxUI
  return UI and type(UI.GetStyleChoice) == "function" and UI.GetStyleChoice() == "elvui"
end

local function Claim()
  if ns.Skin and ns.Skin ~= Skin then return end
  -- The player can prefer Postbox's own look to ElvUI's. Both entry points --
  -- the immediate claim and the deferred one below -- come through here.
  local UI = ns.MailboxUI
  if UI and type(UI.HostSkinAllowed) == "function" and not UI.HostSkinAllowed()
     and not Chosen() then
    return
  end
  ns.Skin = Skin
end

-- ------------------------------------------------------------------
-- Live: ElvUI's value-colour registry
-- ------------------------------------------------------------------
-- ElvUI calls every entry of E.valueColorUpdateFuncs from E:UpdateMedia, which
-- runs when the value colour is edited and on every profile switch (after the
-- profile's media and custom class colours are read), as (key, hex, r, g, b,
-- a). Its own modules register the same way; the key is a string because the
-- table drops function keys. Registered once, at load, so it also serves while
-- EllesmereUI holds the window:
--
--   * class colours: the profile switch re-reads ElvUI's custom class colours
--     without calling the shared table's callbacks, so ContactService is told
--     here (a flag and at most one look-again next frame);
--   * the accent, while this skin holds the window: the accent text, the
--     plates (the tabs through their override), the options cog, the view
--     toggle and the minimap icon repainted, once, on the next frame.
--
-- ElvUI runs the registry from a coroutine over its own list, so this entry
-- must never throw into it.
local accentPending = false

local function RunAccentRefresh()
  accentPending = false
  if ns.Skin ~= Skin then return end
  local T = ns.Theme
  if not T then return end
  if type(T.RepaintAccentIcons) == "function" then pcall(T.RepaintAccentIcons) end
  if type(T.RepaintAccentText) == "function" then pcall(T.RepaintAccentText) end
  if type(T.RepaintPlates) == "function" then
    for frame in pairs(Skin._windows) do pcall(T.RepaintPlates, frame, 0) end
  end
end

local function OnValueColor()
  local CS = ns.ContactService
  if CS and type(CS.PaletteMoved) == "function" then CS.PaletteMoved() end
  if accentPending or ns.Skin ~= Skin then return end
  accentPending = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0, RunAccentRefresh)
  else
    RunAccentRefresh()
  end
end

if type(E.valueColorUpdateFuncs) == "table" then
  pcall(function()
    E.valueColorUpdateFuncs.Postbox = function() pcall(OnValueColor) end
  end)
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_LOGIN")
  if Chosen() then
    Claim()
    return
  end
  if _G.EllesmereUI then
    if C_Timer and C_Timer.After then
      C_Timer.After(6, function() if not ns.Skin then Claim() end end)
    end
    return
  end
  Claim()
end)
