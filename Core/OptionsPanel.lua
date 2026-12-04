local _, ns = ...

-- =====================================================================
-- Postbox :: options panel
-- ---------------------------------------------------------------------
-- A Postbox-owned window rather than a MenuUtil context menu.
--
-- Why: Blizzard's menu frames are Compositor-guarded (CreateTexture and
-- friends hard-error on them), submenu panels are only reachable through
-- an API that taints Blizzard's menu pipeline, and their backdrop is the
-- host UI's to control -- which together meant nested option submenus
-- rendered with no background at all and could not be fixed from here.
-- Owning the frame means we own its opacity, and every control is visible
-- at once instead of hidden behind hover-out submenus.
--
-- The layout: tabs across the top -- Mail tab, Send tab, Window, Minimap,
-- Mail Memory -- one list of settings under them, and beside the list an
-- inspector that says what the setting under the pointer does. Every row
-- reads the same way, the way Blizzard's own Settings panel reads: its
-- name on the left, its control on the right, every control in one column.
-- A feature's switch is its tab's first, larger row, and the rows it
-- governs grey with it. The two lists a player builds, character groups
-- and recipients, are tiles at the top of the inspector on the tab they
-- belong to. The drawing it was built from is .dev/design/options,
-- layout 3; one CSS pixel there is one UI unit here.
-- =====================================================================

ns.OptionsPanel = ns.OptionsPanel or {}
local Panel = ns.OptionsPanel

local L = ns.L

-- The bug report window's padding: the options panel's own card inset and
-- heading indent, which that window was built to match.
local PAD, CARD_PAD = 14, 10

local function GetSkin()
  local s = ns.Skin
  if s and s.GetBorderChoices then return s end
  return nil
end

-- The reload offer that follows a style change. Registered on first use, so
-- a player who never touches the style never pays for the dialog.
local POPUP_STYLE_RELOAD = "POSTBOX_STYLE_RELOAD"
local function EnsureStyleDialog()
  if type(StaticPopupDialogs) ~= "table" or type(StaticPopup_Show) ~= "function" then
    return false
  end
  if StaticPopupDialogs[POPUP_STYLE_RELOAD] then return true end
  StaticPopupDialogs[POPUP_STYLE_RELOAD] = {
    text = L["MSG_STYLE_RELOAD"],
    button1 = L["BTN_RELOAD_NOW"],
    button2 = L["BTN_LATER"],
    OnAccept = function() ReloadUI() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    -- No preferredIndex: 12.x's StaticPopup does not read it. What puts the
    -- dialog above the options panel (FULLSCREEN_DIALOG strata) is the lift
    -- on every show (Theme.LiftPopup).
  }
  return true
end

-- The same offer on World of Warcraft: Forever, which refuses ReloadUI()
-- from addon code: the call above would raise Blizzard's "blocked" popup,
-- which names Postbox and offers to disable it. A /reload run by the
-- player's own click on a secure action button is the player's command,
-- not ours, and that the client allows. So there the offer is a card of
-- the house's (Theme.ApplyCard, which every style paints as one of Postbox's
-- popups) with the same words and answers, where a StaticPopup stands, and
-- its Reload now is covered by a button of Blizzard's
-- InsecureActionButtonTemplate whose click runs the macro "/reload". That
-- template acts out of combat only, so in combat the card offers OK alone,
-- and its words, which already say to type /reload, are the way; it follows
-- a fight that starts or ends while it is up (PLAYER_REGEN_DISABLED comes
-- before the lockdown). The template is not a protected one, so nothing here
-- is held by combat; the secure button is made all the same out of combat,
-- the first time the card shows there. The card goes with the options panel
-- (PanelHide), which asks every offer. Retail never builds any of it.
local ReloadAsk = {}
do
  local CARD = { W = 320, PAD = 16, GAP = 14, BUTTON_H = 22, BUTTON_GAP = 8 }
  CARD.PAIR = { height = CARD.BUTTON_H, gap = CARD.BUTTON_GAP, minWidth = 96 }
  CARD.ONE = { height = CARD.BUTTON_H, minWidth = 96 }
  local card

  -- The visible button keeps its look: the secure one over it hands on
  -- the pointer's hover and press.
  local function SecureEnter(self)
    local shown = self:GetParent()
    shown:LockHighlight()
    local enter = shown:GetScript("OnEnter")
    if enter then enter(shown) end
  end
  local function SecureLeave(self)
    local shown = self:GetParent()
    shown:UnlockHighlight()
    shown:SetButtonState("NORMAL")
    local leave = shown:GetScript("OnLeave")
    if leave then leave(shown) end
  end
  local function SecureDown(self) self:GetParent():SetButtonState("PUSHED") end
  local function SecureUp(self) self:GetParent():SetButtonState("NORMAL") end

  -- Over Reload now, made once. Released clicks only, and said so: left
  -- unset, the template acts on the press whenever the game's key-down
  -- setting is on, and a release-only button never delivers one.
  local function Secure(c)
    if c.Secure then return c.Secure end
    local shown = c.Reload
    local b = CreateFrame("Button", nil, shown, "InsecureActionButtonTemplate")
    b:SetAllPoints(shown)
    b:SetFrameLevel(shown:GetFrameLevel() + 5)
    b:RegisterForClicks("LeftButtonUp")
    b:SetAttribute("useOnKeyDown", false)
    b:SetAttribute("type", "macro")
    b:SetAttribute("macrotext", "/reload")
    b:SetScript("OnEnter", SecureEnter)
    b:SetScript("OnLeave", SecureLeave)
    b:SetScript("OnMouseDown", SecureDown)
    b:SetScript("OnMouseUp", SecureUp)
    c.Secure = b
    return b
  end

  local function Build()
    local T = ns.Theme
    local c = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    -- The options panel's strata, raised on every show: over the panel, as
    -- the lifted popup is.
    c:SetFrameStrata("FULLSCREEN_DIALOG")
    c:SetToplevel(true)
    c:SetClampedToScreen(true)
    c:EnableMouse(true)
    c:SetPoint("TOP", UIParent, "TOP", 0, -135)
    c:Hide()
    -- A popup: solid at any window opacity.
    c.__pbPopupAlways = true
    c.__pbEuiAlwaysOpaque = true
    T.ApplyCard(c)
    c:SetScript("OnEvent", ReloadAsk.OnEvent)
    c:HookScript("OnHide", ReloadAsk.Hidden)

    local text = T.CreateText(c, "body")
    text:SetJustifyH("CENTER")
    text:SetWordWrap(true)
    text:SetText(L["MSG_STYLE_RELOAD"])
    local reload = T.CreateButton(nil, c)
    reload:SetText(L["BTN_RELOAD_NOW"])
    local later = T.CreateButton(nil, c)
    later:SetText(L["BTN_LATER"])
    later:SetScript("OnClick", ReloadAsk.Hide)
    local ok = T.CreateButton(nil, c)
    ok:SetText(L["POPUP_OK"])
    ok:SetScript("OnClick", ReloadAsk.Hide)
    c.Text, c.Reload, c.Later, c.OK = text, reload, later, ok
    c.Pair = { reload, later }
    return c
  end

  -- Measured on every paint: the skin may have re-fonted the buttons. Out
  -- of combat Reload now and Later, side by side as a StaticPopup's; in
  -- combat OK alone.
  local function Paint(c, combat)
    local T = ns.Theme
    local P = CARD
    local _, pair = T.SizeRow(c.Pair, P.PAIR)
    T.SizeToText(c.OK, P.ONE)
    local width = math.max(P.W, pair + 2 * P.PAD)
    local text = c.Text
    text:ClearAllPoints()
    text:SetPoint("TOP", c, "TOP", 0, -P.PAD)
    text:SetWidth(width - 2 * P.PAD)
    local textH = math.ceil(text:GetStringHeight() or 12)
    c:SetSize(width, P.PAD + textH + P.GAP + P.BUTTON_H + P.PAD)

    if not combat then Secure(c) end
    c.Reload:ClearAllPoints()
    c.Reload:SetPoint("BOTTOMRIGHT", c, "BOTTOM", -P.BUTTON_GAP / 2, P.PAD)
    c.Later:ClearAllPoints()
    c.Later:SetPoint("BOTTOMLEFT", c, "BOTTOM", P.BUTTON_GAP / 2, P.PAD)
    c.OK:ClearAllPoints()
    c.OK:SetPoint("BOTTOM", c, "BOTTOM", 0, P.PAD)
    c.Reload:SetShown(not combat)
    c.Later:SetShown(not combat)
    c.OK:SetShown(combat)
  end

  function ReloadAsk.Show()
    card = card or Build()
    local skin = ns.Skin
    if skin and skin.Refresh then pcall(skin.Refresh, card) end
    card:RegisterEvent("PLAYER_REGEN_DISABLED")
    card:RegisterEvent("PLAYER_REGEN_ENABLED")
    card:Show()
    card:Raise()
    Paint(card, InCombatLockdown() and true or false)
  end

  function ReloadAsk.Hide()
    if card then card:Hide() end
  end

  -- A fight began (before the lockdown) or ended while the card is up.
  function ReloadAsk.OnEvent(self, event)
    Paint(self, event == "PLAYER_REGEN_DISABLED")
  end

  function ReloadAsk.Hidden(self)
    self:UnregisterEvent("PLAYER_REGEN_DISABLED")
    self:UnregisterEvent("PLAYER_REGEN_ENABLED")
  end
end

-- After a style change: the offer to reload, on either client.
local function OfferStyleReload()
  if ns.IsForever then
    ReloadAsk.Show()
  elseif EnsureStyleDialog() then
    ns.Theme.LiftPopup(StaticPopup_Show(POPUP_STYLE_RELOAD))
  else
    ns.Print(L["MSG_STYLE_RELOAD"])
  end
end

-- The HOST UI driving the window's look, or nil when the look is Postbox's
-- own (either style). SkinAppliedBy is the truth once a window has been
-- painted; before that -- the options panel opens from the minimap icon
-- without a mailbox ever having been opened -- fall back to who claimed the
-- skin slot, which login settled.
local function HostSkinName()
  local by = ns.SkinAppliedBy
  if by == "ellesmereui" then return "EllesmereUI" end
  if by == "elvui" then return "ElvUI" end
  if by == "postbox" or by == "blizzard" then return nil end

  -- Nothing has been painted yet, so fall back to who holds the skin slot.
  --
  -- The style choice has to be consulted FIRST. This used to read "ns.Skin is
  -- set and a host global exists, therefore the host is painting", which was
  -- sound only while a host skin was the only thing that could claim with one
  -- installed. The Postbox style can claim over a host, and on that session
  -- the old test named the host as the painter -- so the panel would have
  -- reported inheriting, in green, while the Postbox style was on screen.
  -- ElvUI's skin is the exception that names itself: it holds the slot only
  -- where ElvUI's look was asked for (the host's, or ElvUI chosen by name
  -- beside EllesmereUI, which is not the "host" choice).
  if ns.Skin and ns.Skin == ns.ElvUISkin then return "ElvUI" end
  local UI = ns.MailboxUI
  if UI and type(UI.HostSkinAllowed) == "function" and not UI.HostSkinAllowed() then
    return nil
  end

  -- The Blizzard skin holds the slot for a host that stood down to it:
  -- Postbox's own look, not the host's.
  if ns.Skin and not ns.Skin.IsBlizzardStyle then
    if _G.EllesmereUI then return "EllesmereUI" end
    if _G.ElvUI then return "ElvUI" end
  end
  return nil
end

-- The host UI that is INSTALLED, whether or not it is the one painting. This
-- is the one the style dropdown offers and the one the inheritance line names:
-- a player who has overridden EllesmereUI still needs to see that EllesmereUI
-- is what they overrode, and HostSkinName above deliberately answers nil in
-- exactly that case.
local function InstalledHostName()
  if _G.EllesmereUI then return "EllesmereUI" end
  if _G.ElvUI then return "ElvUI" end
  return nil
end

-- A host skin's repaint of a tagged panel fades every texture region the
-- panel itself owns (that is how it substitutes its own art). Any art of
-- OURS that must survive on such a panel therefore lives on a small child
-- frame, whose regions the sweep never touches.
local function ArtHolder(parent)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetAllPoints(parent)
  holder:SetFrameLevel(parent:GetFrameLevel() + 1)
  return holder
end

-------------------------------------------------------------
-- The bug report window
--
-- Where to report, the report to paste, and the one switch that decides how
-- much the report can say about a slow mailbox. A window of the house's own
-- kind -- the options panel's, the groups editor's: the template, the
-- theme, whichever skin paints those -- where it used to be a bare black box
-- that ran its text past its own edges and belonged to no skin.
--
-- A fixed size. What sits above and below the report is measured on every
-- open (a translation can wrap the recording note onto another line) and the
-- report takes the height that is left; only if that would fall below a
-- readable minimum does the window grow.
--
-- Nothing in the game can open a browser or write the clipboard, so copyable
-- is the whole feature: both fields select everything on a click or on
-- focus, and Copy report selects the report with the keyboard in it, one
-- Ctrl+C from done.
-------------------------------------------------------------
local BugReport = {}
do
  local BUG_URL = "https://github.com/egsherlock/Postbox/issues"
  local WIN_W, WIN_H = 500, 440
  local TOP = 30            -- under the template's title bar
  local LINE_H = 22         -- a heading line, with room for a control on it
  local BOX_MIN = 140       -- the least of the report worth showing
  local MODES = { "off", "on", "detail" }
  local MODE_KEY = { off = "PERF_REC_OFF", on = "PERF_REC_ON", detail = "PERF_REC_DETAIL" }
  local MODE_DESC = { off = "PERF_REC_OFF_DESC", on = "PERF_REC_ON_DESC", detail = "PERF_REC_DETAIL_DESC" }

  local win

  -- An edit box that can be selected and copied from but not changed: any
  -- edit snaps the text back and selects it again, so Ctrl+C always copies
  -- the intact value. OnTextChanged rather than OnChar: Backspace, Delete and
  -- Enter change the text without ever firing OnChar. The flag stops the
  -- restore re-entering itself. Flagged for the skins as the options' own
  -- boxes are: the surface around it is the field, not the box.
  local function ReadOnly(box)
    local T = ns.Theme
    box:SetAutoFocus(false)
    box.__postboxNoEditSkin = true
    T.SetBoxFont(box, T.FontObject("bodySmall") or GameFontHighlightSmall)
    T.SetColor(box, "textPrimary")
    box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:SetScript("OnEditFocusLost", function(self) self:HighlightText(0, 0) end)
    box:SetScript("OnMouseUp", function(self) self:HighlightText() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:SetScript("OnTextChanged", function(self, userInput)
      if not userInput or self._restoring then return end
      self._restoring = true
      self:SetText(self._value or "")
      self._restoring = false
      self:HighlightText()
    end)
  end

  -- The address and its box, shared with the TradeSkillMaster notice
  -- (Core/TSMNotice.lua), which shows the same address the same way.
  BugReport.URL, BugReport.ReadOnly = BUG_URL, ReadOnly
  ns.BugReport = BugReport

  local function Tip(owner, title, desc)
    owner:HookScript("OnEnter", function(self)
      local T = ns.Theme
      T.TipBegin(self, "ANCHOR_RIGHT")
      T.TipTitle(type(title) == "function" and title(self) or title)
      T.TipLine(type(desc) == "function" and desc(self) or desc)
      GameTooltip:Show()
    end)
    owner:HookScript("OnLeave", function() GameTooltip:Hide() end)
  end

  -- A heading line across the window: the caption at the options panel's
  -- heading indent, room on the right for a hint or a control. `anchor` is
  -- the field above it, which spans the window less 10 either side, as the
  -- options panel's cards do.
  local function HeadingLine(f, anchor, gap, key)
    local line = CreateFrame("Frame", nil, f)
    line:SetHeight(LINE_H)
    if anchor then
      line:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", PAD - 10, -gap)
      line:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 10 - PAD, -gap)
    else
      line:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -TOP)
      line:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -TOP)
    end
    local caption = ns.Theme.CreateText(line, "heading")
    caption:SetPoint("LEFT", line, "LEFT", 0, 0)
    caption:SetWordWrap(false)
    caption:SetText(L[key])
    line.Caption = caption
    return line
  end

  local function Build()
    local T = ns.Theme
    local M = T.Metrics

    -- Named: Escape closes it through UISpecialFrames, a list of names.
    local f = CreateFrame("Frame", "PostboxBugReportFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(WIN_W, WIN_H)
    -- The options panel's strata, raised above it on every open, as the
    -- groups editor is.
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:Hide()
    -- Read to the letter, so opaque whatever the mailbox window's opacity.
    -- Skin.ApplyBgOpacity honours this flag.
    f.__pbEuiAlwaysOpaque = true
    if f.SetTitle then
      f:SetTitle(L["OPT_BUG_TIP_TITLE"])
    elseif f.TitleText then
      f.TitleText:SetText(L["OPT_BUG_TIP_TITLE"])
    end
    T.ApplyFrameTheme(f)
    ns.Core.UI.Helpers.RegisterEscClose(f)

    -- 1. Where: the address, in a field of its own, and how to copy it.
    local urlLine = HeadingLine(f, nil, 0, "OPT_BUG_URL_LABEL")
    local hint = T.CreateText(urlLine, "secondary")
    hint:SetPoint("RIGHT", urlLine, "RIGHT", 0, 0)
    hint:SetJustifyH("RIGHT")
    -- Motion only, for the rare translation the line cuts short: a click
    -- passes on, so the window still drags from here.
    urlLine:EnableMouse(true)
    if urlLine.SetPropagateMouseClicks then urlLine:SetPropagateMouseClicks(true) end
    urlLine:SetScript("OnEnter", function(self)
      if not self.__pbOverflowText then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      T.AddOverflowLine(self, GameTooltip)
      GameTooltip:Show()
    end)
    urlLine:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local urlWrap = CreateFrame("Frame", nil, f, "BackdropTemplate")
    urlWrap:SetPoint("TOPLEFT", urlLine, "BOTTOMLEFT", 10 - PAD, -M.labelGap)
    urlWrap:SetPoint("TOPRIGHT", urlLine, "BOTTOMRIGHT", PAD - 10, -M.labelGap)
    urlWrap:SetHeight(M.controlHeight)
    local url = CreateFrame("EditBox", nil, urlWrap)
    T.StyleInput(urlWrap, url)
    url:SetPoint("TOPLEFT", urlWrap, "TOPLEFT", 8, -2)
    url:SetPoint("BOTTOMRIGHT", urlWrap, "BOTTOMRIGHT", -8, 2)
    ReadOnly(url)
    url:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    urlWrap:SetScript("OnMouseDown", function() url:SetFocus() end)

    -- 2. What: the report, and the one click that selects it.
    local reportLine = HeadingLine(f, urlWrap, M.gap, "OPT_BUG_DIAG_LABEL")
    local copy = T.CreateButton(nil, reportLine)
    copy:SetPoint("RIGHT", reportLine, "RIGHT", 0, 0)
    copy:SetText(L["OPT_BUG_COPY"])
    copy:SetScript("OnClick", function() BugReport.SelectReport() end)
    Tip(copy, L["OPT_BUG_COPY"], L["OPT_BUG_COPY_DESC"])

    local card = CreateFrame("Frame", nil, f, "BackdropTemplate")
    card:SetPoint("TOPLEFT", reportLine, "BOTTOMLEFT", 10 - PAD, -M.labelGap)
    card:SetPoint("TOPRIGHT", reportLine, "BOTTOMRIGHT", PAD - 10, -M.labelGap)
    T.ApplyList(card)

    -- The gutter is the report's for good, bar or no bar, so the bar
    -- arriving never re-flows the text being read (the Send tab's body does
    -- the same). The scroll frame clips: whatever a line holds, nothing is
    -- drawn outside the card.
    local gutter = M.scrollGutter
    local scroll = CreateFrame("ScrollFrame", nil, card, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -6)
    scroll:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -gutter, 6)
    if scroll.SetClipsChildren then scroll:SetClipsChildren(true) end
    scroll.scrollBarHideable = 1
    T.SlimScrollBar(scroll, card)

    -- A multi-line edit box sizes its own height to its text, and wraps at
    -- its width: the scroll frame's, followed on every size change.
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetWidth(WIN_W - 20 - 8 - gutter)
    ReadOnly(box)
    scroll:SetScrollChild(box)
    scroll:HookScript("OnSizeChanged", function(_, width)
      if width and width > 10 and math.abs((box:GetWidth() or 0) - width) > 0.5 then
        box:SetWidth(width)
      end
    end)
    -- Arrowing through the text keeps the cursor's line in view.
    box:SetScript("OnCursorChanged", function(_, _, cursorY, _, cursorH)
      local view = scroll:GetHeight() or 0
      local offset = scroll:GetVerticalScroll() or 0
      local top = -(tonumber(cursorY) or 0)
      local bottom = top + (tonumber(cursorH) or 0)
      local range = scroll:GetVerticalScrollRange() or 0
      if top < offset then
        scroll:SetVerticalScroll(math.max(0, top))
      elseif bottom > offset + view then
        scroll:SetVerticalScroll(math.min(range, bottom - view))
      end
    end)

    -- 3. How much: the recording switch, in a card at the foot like the
    -- options panel's own.
    local rec = CreateFrame("Frame", nil, f, "BackdropTemplate")
    rec:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 10)
    rec:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 10)
    T.ApplyList(rec)
    card:SetPoint("BOTTOMLEFT", rec, "TOPLEFT", 0, M.sectionGap)
    card:SetPoint("BOTTOMRIGHT", rec, "TOPRIGHT", 0, M.sectionGap)

    local recLabel = T.CreateText(rec, "label")
    recLabel:SetWordWrap(false)
    recLabel:SetText(L["PERF_REC_TITLE"])
    local segments = {}
    for i = 1, #MODES do
      local seg = T.CreatePlate(rec, "segment")
      seg.mode = MODES[i]
      seg:SetText(L[MODE_KEY[seg.mode]])
      seg:SetScript("OnClick", function(self) BugReport.SetMode(self.mode) end)
      Tip(seg, function(self) return L[MODE_KEY[self.mode]] end,
        function(self) return L[MODE_DESC[self.mode]] end)
      segments[i] = seg
    end
    local note = T.CreateText(rec, "secondary")
    note:SetJustifyH("LEFT")
    note:SetWordWrap(true)
    note:SetText(L["PERF_REC_DESC"])

    -- Closing lets go of the keyboard, wherever it was.
    f:SetScript("OnHide", function()
      url:ClearFocus()
      box:ClearFocus()
      GameTooltip:Hide()
    end)

    f.UrlLine, f.Hint, f.Url = urlLine, hint, url
    f.ReportLine, f.Copy, f.Scroll, f.Report = reportLine, copy, scroll, box
    f.RecCard, f.RecLabel, f.Segments, f.RecNote = rec, recLabel, segments, note
    return f
  end

  -- Measured on every open: a host skin re-fonts the button after build,
  -- and every caption here is a translation. Only the edge cases move --
  -- the hint is cut where a caption would reach it, and the recording
  -- label takes a line of its own where it and the switch cannot share one.
  local function Layout(f)
    local T = ns.Theme
    local M = T.Metrics
    local lineW = WIN_W - 2 * PAD
    T.FitText(f.Hint, lineW - math.ceil(T.TextWidth(f.UrlLine.Caption)) - M.gap,
      L["OPT_BUG_HINT"], f.UrlLine)
    T.SizeToText(f.Copy, { height = LINE_H, minWidth = 96 })

    local rec, label, segments = f.RecCard, f.RecLabel, f.Segments
    local inner = WIN_W - 20 - 2 * CARD_PAD
    local gap = M.space.snug
    local per, total = T.SizeRow(segments, { height = M.segmentHeight, gap = gap, minWidth = M.buttonMinWidth })
    local labelW = math.ceil(T.TextWidth(label))
    local y = -CARD_PAD
    local x = CARD_PAD
    label:ClearAllPoints()
    if labelW + M.gap + total > inner then
      label:SetPoint("TOPLEFT", rec, "TOPLEFT", CARD_PAD, y)
      y = y - math.ceil(label:GetStringHeight() or 12) - M.gap
    else
      label:SetPoint("LEFT", rec, "TOPLEFT", CARD_PAD, y - M.segmentHeight / 2)
      x = CARD_PAD + inner - total
    end
    for i = 1, #segments do
      local seg = segments[i]
      seg:ClearAllPoints()
      seg:SetPoint("TOPLEFT", rec, "TOPLEFT", x + (i - 1) * (per + gap), y)
    end
    y = y - M.segmentHeight - M.gap

    local note = f.RecNote
    note:ClearAllPoints()
    note:SetPoint("TOPLEFT", rec, "TOPLEFT", CARD_PAD, y)
    note:SetWidth(inner)
    y = y - math.ceil(note:GetStringHeight() or 12) - CARD_PAD
    rec:SetHeight(-y)

    -- The report takes what is left, down to its minimum.
    local above = TOP + LINE_H + M.labelGap + M.controlHeight + M.gap + LINE_H + M.labelGap
    local below = M.sectionGap - y + 10
    f:SetHeight(math.max(WIN_H, above + BOX_MIN + below))
  end

  -- The recording switch, painted from what is live.
  local function Paint(f)
    local get = ns.GetPerfRecording
    local mode = type(get) == "function" and get() or "off"
    for i = 1, #f.Segments do
      local seg = f.Segments[i]
      ns.Theme.SetPlateSelected(seg, seg.mode == mode)
    end
  end

  -- The report, afresh. Built here and only here: it reads the game's
  -- profiler and every addon's memory, which is the report's own cost.
  local function Fill(f)
    local build = ns.BuildDiagnosticReport
    local ok, text = false, nil
    -- A report given to it (/postbox debug text) stands while it is open.
    if f._given then
      ok, text = true, f._given
    elseif type(build) == "function" then
      ok, text = pcall(build)
    end
    if not ok or type(text) ~= "string" then text = "" end
    local box = f.Report
    box._value = text
    box:SetText(text)
    box:SetCursorPosition(0)
    f.Scroll:SetVerticalScroll(0)
  end

  -- Beside the options panel when it is up -- the side with room, right
  -- first, level with its foot, where the line that opens this sits --
  -- else the middle of the screen. The groups editor's rule.
  local function Place(f, panel)
    f:ClearAllPoints()
    local left = panel and panel:IsShown() and panel:GetLeft()
    local right = left and panel:GetRight()
    if not (left and right) then
      f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
      return
    end
    local scale = panel:GetEffectiveScale() or 1
    local own = (f:GetWidth() or WIN_W) * (f:GetEffectiveScale() or 1)
    local screen = (UIParent:GetRight() or 0) * (UIParent:GetEffectiveScale() or 1)
    if right * scale + 8 + own > screen and left * scale - 8 - own >= 0 then
      f:SetPoint("BOTTOMRIGHT", panel, "BOTTOMLEFT", -8, 0)
    else
      f:SetPoint("BOTTOMLEFT", panel, "BOTTOMRIGHT", 8, 0)
    end
  end

  -- `panel`: the options panel, which takes this window with it when it
  -- closes.
  local function Open(panel)
    win.Url._value = BUG_URL
    win.Url:SetText(BUG_URL)
    win.Url:SetCursorPosition(0)
    Layout(win)
    Paint(win)
    Fill(win)
    Place(win, panel)
    win:Show()
    win:Raise()
    if ns.Skin and ns.Skin.Refresh then pcall(ns.Skin.Refresh, win) end
    -- The address arrives focused and selected: Ctrl+C is all it needs.
    win.Url:SetFocus()
  end

  local function Ensure(panel)
    if win then return end
    win = Build()
    if panel then panel:HookScript("OnHide", function() win:Hide() end) end
    -- A report given to it lasts until it closes.
    win:HookScript("OnHide", function(self) self._given = nil end)
    -- The same expression as the options panel and the groups editor.
    local applyWindow = ns.Skin and (ns.Skin.ApplyWindow or ns.Skin.Apply)
    if applyWindow then applyWindow(win) end
  end

  function BugReport.Toggle(panel)
    Ensure(panel)
    if win:IsShown() then
      win:Hide()
      return
    end
    Open(panel)
  end

  -- The window with `text` in the report's place (/postbox debug text),
  -- opened, or filled again where it is open.
  function BugReport.ShowText(panel, text)
    Ensure(panel)
    win._given = text or ""
    if win:IsShown() then
      Fill(win)
    else
      Open(panel)
    end
  end

  -- Copy report: everything selected, the keyboard in the box.
  function BugReport.SelectReport()
    if not win then return end
    win.Report:SetFocus()
    win.Report:HighlightText()
  end

  -- A segment's click. The report is built again only when the choice
  -- changed, so it says what is recording now.
  function BugReport.SetMode(mode)
    local set, get = ns.SetPerfRecording, ns.GetPerfRecording
    if type(set) ~= "function" or type(get) ~= "function" then return end
    local before = get()
    set(mode)
    if not win then return end
    Paint(win)
    if get() ~= before and win:IsShown() then Fill(win) end
  end

  -- The options panel's refresh, on every open and after a reset: the
  -- record follows the saved choice (a reset clears it), and the switch is
  -- painted from it.
  function BugReport.Sync()
    local set, get = ns.SetPerfRecording, ns.GetPerfRecording
    if type(set) ~= "function" or type(get) ~= "function" then return end
    local before = get()
    set()
    if not win then return end
    Paint(win)
    if get() ~= before and win:IsShown() then Fill(win) end
  end
end

-------------------------------------------------------------
-- Geometry
--
-- The drawing's numbers: a 34-unit title, a row of 26-unit tabs, the
-- 400-unit list beside the 240-unit inspector, 10 between each, and the
-- footer band. A list row is 28 units, a feature's switch 30, a group's
-- heading 26.
-------------------------------------------------------------
local PANEL_W = 670
local EDGE, TOP = 10, 34
local TAB_H, TAB_GAP, BODY_GAP = 26, 4, 10
local LIST_W, INSP_W = 400, 240
-- Inside the list's one-unit edge: the width a row has, and the list's own
-- padding over its first row and under its last.
local ROW_W, LIST_PAD = LIST_W - 2, 4
local ROW_H, MASTER_H, GROUP_H = 28, 30, 26
-- A row's name stands NAME_X in from its left, its control CONTROL_R in
-- from its right, and the two keep at least NAME_GAP apart.
local NAME_X, CONTROL_R, NAME_GAP = 12, 10, 8
local CHECK_H, BUTTON_H = 22, 22
-- A dropdown's toggle (wider only where its widest value needs it,
-- Rows.Fit), and the narrowest a long translated name may squeeze it to
-- before the name itself is cut short.
local DD_W, DD_H, DD_MIN_W = 165, 22, 120
local BAND_H, FOOT_BOTTOM = 24, 14
-- The inspector: its drawings stand CTX_X in (its edge and ten), and its
-- text has the padding below.
local CTX_X = 11
local CTX_W = INSP_W - 2 * CTX_X
local TEXT_X, TEXT_TOP, TEXT_BOTTOM, TEXT_GAP = 12, 9, 11, 4
local TEXT_W = INSP_W - 2 - 2 * TEXT_X
-- The text zone is never shorter than this: most descriptions fit it, so
-- the text does not jump as the pointer moves from setting to setting.
local SAY_MIN = 150
-- STAGE: the Minimap drawing's ground at its least (Ctx.MinimapStage).
local TILE_H, STAGE, MOCK_H = 44, 120, 34
-- The accent row's reading under its description: its lines.
local READOUT_LINES = 3
local WHITE = "Interface\\AddOns\\Postbox\\Media\\white8x8.tga"
local GLOW_TGA = "Interface\\AddOns\\Postbox\\Media\\minimap-glow.tga"
local ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
-- Hairlines between rows and the wash under the row the pointer is on:
-- chrome, so white at a low alpha.
local HAIR_A, WASH_A = 0.08, 0.05
-- A plain 1-unit frame for Postbox's own drawings, which no skin repaints.
local PLAIN_BACKDROP = {
  bgFile = WHITE, edgeFile = WHITE, edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}
-- A push button's size, from its caption: 14 each side of it.
local BUTTON_FIT = { height = BUTTON_H, padding = 28, minWidth = 64 }
-- Two buttons sharing one button's width (Rows.FitLead): half the padding,
-- and no least width of their own, the column they share being theirs.
local PAIR_FIT = { height = BUTTON_H, padding = 14, minWidth = 0 }

-- General first: what belongs to no one window -- every character's mail
-- (Mail Memory, and the summary of it), what Postbox remembers, and the
-- ways into the lists the player builds (Character Groups, Manage
-- Recipients). It took the Mail Memory tab's place, and its page id: an
-- opener that asked for "memory" is shown General (Panel.SelectTab).
-- Window next: the style and the window every other tab is drawn in, then
-- the window's own tabs, Mail and Send, in the window's order. What tells
-- the player about mail -- the expiring-mail warnings and new mail's sound
-- and flash -- is General's, under Alerts (the minimap marker and its look
-- are the Minimap tab's); a tab remembered as "alerts", its own tab before,
-- opens General (Panel.SelectTab).
-- Everything reads this list by key (the remembered tab, the pages, Reset
-- this tab, the search index), so its order is only the strip's and the
-- search results'.
local TABS = {
  { key = "general", caption = "OPT_GENERAL_HEADING" },
  { key = "window",  caption = "OPT_WINDOW_HEADING" },
  { key = "mail",    caption = "OPT_MAILTAB_HEADING" },
  { key = "send",    caption = "OPT_SENDTAB_HEADING" },
  { key = "minimap", caption = "OPT_MINIMAP_HEADING" },
}

-- Everything the panel keeps between calls, on one table.
local S = {
  cells = {},     -- every row, or half-row, the pointer can rest on
  entries = {},   -- every title and text the inspector can show
  groups = {},    -- the group headings, whose rules are measured
  pairs = {},     -- the rows of two checkboxes, which come apart to fit
  cols = {},      -- tab key -> its page's column (Rows.Column)
  pageH = {},     -- tab key -> its page's height
  tabNeed = {},   -- each tab's measured need, and whether it is held to it
  tabFixed = {},
  refresh = {},   -- run on every open and after a reset
  idle = {},      -- tab key -> what the inspector says at rest
  pages = {},     -- tab key -> its page of the list
  tabCells = {},  -- tab key -> { first, last }: its rows' place in `cells`
  plates = {},    -- tab key -> its tab
  ctx = {},       -- tab key -> its drawing, once built
  tiles = {},     -- the drawings' tiles (Character Groups, Manage Recipients)
  tab = "general",
  shown = false,  -- the entry the inspector's text zone shows (nil: at rest)
  -- held: the row whose dropdown's list is open; heldAt and heldEnter, where
  -- the pointer rests meanwhile (Rows.Hold)
  bodyH = 0,
  textGen = 0,    -- counts changes to a text the inspector can show
  whys = {},      -- every entry with a grey text that says why (Rows.WhyText)
  -- Where the panel stands (Place): what it was opened from, the opener's
  -- frame or nil, and its key; the side it stands on where that is not the
  -- key's (`side`: the preview's); the side it took this showing (`took`);
  -- whether it stands by its window still (`follow`), and a placement
  -- waiting for the next frame (`queued`).
  opener = nil, from = "center", side = nil, took = nil, follow = false, queued = false,
}

-- The sections below, declared together so each can reach the others.
local Tip, Insp, Ctx, Rows, Tabs, Pages, State, Footer, Place, Dash = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
-- Find a setting: the search box in the title bar (section "Find").
local Find = {}

-- title, text [, extra]: one thing the inspector can say. `extra` names a
-- drawing shown under the text ("arrange").
local function Entry(title, text, extra)
  local entry = { title = title, text = text, extra = extra }
  S.entries[#S.entries + 1] = entry
  return entry
end

-- A caption's width with nothing holding it in.
local function TextW(fs)
  if not fs then return 0 end
  local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
  return math.ceil(tonumber(w) or 0)
end

-------------------------------------------------------------
-- Tooltips
--
-- The inspector says what a setting does as soon as the pointer is on its
-- row or on its control, and a drawing's tile or badge the same, so none of
-- them has a tooltip: one would say again, outside the window, what the
-- window already says. A tooltip stands only where it adds what the
-- inspector does not: a dropdown's value cut short in its box, whole; the
-- hidden characters' names the row cuts short; a tab's caption cut short;
-- what each reset in the footer's menu clears and keeps; and the footer's
-- own buttons, which the inspector does not describe. It stands beside the
-- panel, level with what it is for, on the side with room: over the panel
-- it would cover the inspector (a tab's, under its tab, is the exception).
-------------------------------------------------------------

-- Begun as the house's (Theme section 5b): the title white, what the
-- control does bright under it.
function Tip.Begin(owner, title, text)
  local T = ns.Theme
  local tip = T.TipBegin(owner, "ANCHOR_NONE")
  T.TipTitle(title or "")
  T.TipLine(text)
  return tip
end

function Tip.Show(owner)
  local tip, frame = GameTooltip, S.frame
  tip:Show()
  if not frame then return end
  local fs = frame:GetEffectiveScale() or 1
  local ts = tip:GetEffectiveScale() or 1
  local own = owner:GetEffectiveScale() or fs
  local top, ftop = owner:GetTop(), frame:GetTop()
  local left, right = frame:GetLeft(), frame:GetRight()
  tip:ClearAllPoints()
  if not (top and ftop and left and right) then
    tip:SetPoint("BOTTOMLEFT", owner, "TOPRIGHT", 0, 0)
    return
  end
  local dy = (top * own - ftop * fs) / ts
  -- The shared tooltip's width can be a secret (Theme's tipGap): then right.
  local width = tip:GetWidth()
  width = (issecretvalue and issecretvalue(width)) and 0 or (width or 0) * ts
  local screen = (UIParent:GetRight() or 0) * (UIParent:GetEffectiveScale() or 1)
  if right * fs + 6 * ts + width > screen and left * fs - 6 * ts - width >= 0 then
    tip:SetPoint("TOPRIGHT", frame, "TOPLEFT", -6, dy)
  else
    tip:SetPoint("TOPLEFT", frame, "TOPRIGHT", 6, dy)
  end
end

-- A dropdown's value cut short in its box (Lib/UI/Dropdown.lua), whole:
-- over the dropdown's own tooltip of it, beside the panel as the others.
function Tip.Value(owner)
  local text = (owner.__postboxSelect or owner.__pbCaption) and owner.__pbOverflowText
  if not text then return end
  local T = ns.Theme
  T.TipBegin(owner, "ANCHOR_NONE")
  T.TipTitle(text)
  Tip.Show(owner)
end

-------------------------------------------------------------
-- The inspector
--
-- A card beside the list, in two zones. The top is the tab's own drawing
-- (Ctx, below): what the tab builds or opens, or what its settings look
-- like. The foot is text: the tab's own description at rest, and once the
-- pointer has been on a setting that setting's description -- on a raised
-- card over the foot where it needs more room than the foot has, always
-- under the drawing, never over it (Insp.Under).
--
-- Calm, by one rule: the text follows the pointer from setting to setting,
-- and stays on the last one, and the drawing as that setting left it,
-- wherever the pointer goes next -- a group's heading, the hairline between
-- two rows, out of the window. Only the ring on what the setting changes
-- (MW.PaintRing) is the pointer's, and goes out as it leaves the row
-- (Insp.Unlit). The tab's own text comes back when the tab changes or the
-- panel opens again. While a dropdown's list is open the text and the ring
-- stay on that dropdown's row, wherever the pointer goes (Rows.Hold).
--
-- A hover allocates nothing: every text is a string its entry already
-- holds and every region exists, so a hover sets text, a height and what
-- is shown.
-------------------------------------------------------------
do
  local function TextBlock(block)
    local T = ns.Theme
    local title = T.CreateText(block, "body")
    title:SetPoint("TOPLEFT", block, "TOPLEFT", TEXT_X, -TEXT_TOP)
    title:SetWidth(TEXT_W)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(true)
    local text = T.CreateText(block, "secondary")
    text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -TEXT_GAP)
    text:SetWidth(TEXT_W)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(true)
    if text.SetSpacing then text:SetSpacing(2) end
    block.Title, block.Text = title, text
  end

  -- A title and a text into `block`, and the height they take with its
  -- padding and `extraH` more kept under the text.
  local function Lay(block, title, text, extraH)
    local t, d = block.Title, block.Text
    -- A text cut to the room it had (Insp.Cut) is whole again first.
    if block.cut then
      block.cut = nil
      if d.SetMaxLines then d:SetMaxLines(0) end
      Insp.CutMouse(block, nil)
    end
    t:SetText(title or "")
    local h = TEXT_TOP + math.ceil(t:GetStringHeight() or 0)
    if text and text ~= "" then
      d:SetText(text)
      d:Show()
      h = h + TEXT_GAP + math.ceil(d:GetStringHeight() or 0)
    else
      d:SetText("")
      d:Hide()
    end
    return h + (extraH or 0) + TEXT_BOTTOM
  end

  function Insp.Build(card)
    local T = ns.Theme

    -- At rest: the tab's own text, under a hairline.
    local idle = CreateFrame("Frame", nil, card)
    idle:SetFrameLevel(card:GetFrameLevel() + 2)
    idle:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 1)
    idle:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
    idle:SetHeight(SAY_MIN)
    TextBlock(idle)
    local rule = idle:CreateTexture(nil, "ARTWORK")
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", idle, "TOPLEFT", 0, 0)
    rule:SetPoint("TOPRIGHT", idle, "TOPRIGHT", 0, 0)
    T.FillChrome(rule, HAIR_A)
    idle.Rule = rule
    S.idleBlock = idle

    -- Pointed at: a card of its own over the foot, above the drawings. A
    -- declared popup, so it keeps the opacity floor whatever a skin paints
    -- over it: the drawing it covers never shows through the text.
    local say = CreateFrame("Frame", nil, card, "BackdropTemplate")
    say:SetFrameLevel(card:GetFrameLevel() + 20)
    say:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
    say:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", 0, 0)
    say:SetHeight(SAY_MIN)
    say.__pbPopupAlways = true
    T.ApplyCard(say)
    TextBlock(say)
    -- Its words in the foot's column: the card stands on the inspector's
    -- edge, the foot one unit inside it.
    say.Title:SetPoint("TOPLEFT", say, "TOPLEFT", TEXT_X + 1, -TEXT_TOP)
    say:Hide()
    S.say = say

    -- Where every text is measured: the same roles at the same width.
    local measure = CreateFrame("Frame", nil, card)
    measure:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    measure:SetSize(INSP_W, 10)
    TextBlock(measure)
    -- And a drawing's caption, at the width it is given (Ctx.MeasureCaptions).
    measure.Cap = Ctx.Caption(measure)
    measure:Hide()
    S.measure = measure
  end

  -- entry, or nil for the tab's own text. `lit`: the pointer is on the
  -- entry's row, and the drawing rings what it changes (S.lit); the same
  -- entry said again (Insp.Repaint) keeps its ring as it was.
  function Insp.Show(entry, lit)
    lit = (lit or S.lit == entry) and entry or nil
    if entry == S.shown then
      if lit ~= S.lit then
        S.lit = lit
        Ctx.Follow()
      end
      return
    end
    S.shown, S.lit = entry, lit
    -- A drawing that answers the setting pointed at follows it.
    Ctx.Follow()
    local say, idle = S.say, S.idleBlock
    if not say then return end
    if not entry then
      say:Hide()
      -- The tab's own text back in the foot a setting's text borrowed.
      if S.idleHolds then Insp.Idle(S.tab) end
      idle:Show()
      return
    end
    -- A grey text in the accent's tone as it is now (Rows.WhyFresh): one
    -- comparison while it has not moved.
    Rows.WhyFresh()
    local extra = entry.extra and Ctx.Extra(entry.extra) or nil
    local was = S.extraShown
    if was and was ~= extra then was:Hide() end
    S.extraShown = extra
    -- A text that fits the foot is written in the foot itself, where the
    -- tab's own stands: the same place to the pixel and the same ground, so
    -- moving onto a setting changes the words and nothing else. Only a text
    -- that needs more room, or carries a drawing of its own, takes the card.
    if not extra then
      local room = idle:GetHeight() or 0
      if Lay(S.measure, entry.title, entry.text, 0) <= room then
        Lay(idle, entry.title, entry.text, 0)
        S.idleHolds = true
        say:Hide()
        idle:Show()
        return
      end
    end
    if S.idleHolds then Insp.Idle(S.tab) end
    -- Shown before it is measured, in the same frame: nothing is drawn in
    -- between, and the text lays out on a shown card.
    say:Show()
    idle:Hide()
    local extraH = extra and extra.height or 0
    local h = Lay(say, entry.title, entry.text, extraH)
    if extra then extra:Show() end
    local room = Insp.Under()
    if room > 0 and h > room then h = Insp.Cut(say, entry, room, extraH) end
    local least = Insp.Least(S.tab)
    if h < least then h = least end
    if room > 0 and h > room then h = room end
    say:SetHeight(h)
  end

  -- The pointer left the row the text is on: the text and the drawing stay
  -- as that row left them, the ring on what it changes goes out.
  function Insp.Unlit()
    if not S.lit then return end
    S.lit = nil
    Ctx.Follow()
  end

  -- The inspector's height: the body's, less General's two cards over it
  -- (Dash.Place). One rule for every text: it stays inside the inspector's
  -- own box, never over anything beside or above it. On General, whose
  -- inspector stands under the summary and the 7-day card, the box is
  -- under both, and the window is as tall as General's tallest text needs
  -- there (Layout): measured, so only a language and Text size that need
  -- it make the window taller.
  function Insp.Room()
    return S.inspH or S.bodyH
  end

  -- The room every text stands in: the inspector's under the tab's drawing
  -- (Ctx.Height; none on General and the Send tab), so no description ever
  -- covers the drawing, and none makes the window taller than its list
  -- (Layout): a longer one is cut to it (Insp.Cut).
  function Insp.Under()
    return Insp.Room() - Ctx.Height(S.tab)
  end

  -- A text with no room left for all of it under the drawing (a long text,
  -- a translation, a large text size): cut to the lines that fit `room` by
  -- the house rule for fitted text -- the client's own ellipsis at the end
  -- of the last line -- and the whole of it in a tooltip beside the panel a
  -- pointer's rest away (Insp.CutMouse). Answers the room.
  function Insp.Cut(block, entry, room, extraH)
    local d = block.Text
    if not (d.SetMaxLines and entry and entry.text and entry.text ~= "") then return room end
    local lineH, gap = S.lineH or 12, S.lineGap or 2
    local titleH = math.ceil(block.Title:GetStringHeight() or 0)
    local avail = room - TEXT_TOP - titleH - TEXT_GAP - (extraH or 0) - TEXT_BOTTOM
    d:SetMaxLines(math.max(1, math.floor((avail + gap) / (lineH + gap))))
    block.cut = true
    Insp.CutMouse(block, entry)
    return room
  end

  -- The pointer on a text cut short brings the whole of it, the tab's own
  -- or a setting's: in a tooltip beside the panel. Motion only, and only
  -- while the text is cut.
  local function CutEnter(self)
    if Rows.Held(self, CutEnter) then return end
    local entry = self.cutEntry
    if not entry then return end
    Tip.Begin(self, entry.title, entry.text)
    Tip.Show(self)
  end

  local function CutLeave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    Rows.HeldLeave(self)
  end

  function Insp.CutMouse(block, entry)
    block.cutEntry = entry
    if entry and not block.cutWired then
      block.cutWired = true
      if block.SetPropagateMouseClicks then block:SetPropagateMouseClicks(true) end
      block:SetScript("OnEnter", CutEnter)
      block:SetScript("OnLeave", CutLeave)
    end
    if block.cutWired then block:EnableMouse(entry ~= nil) end
  end

  -- The text zone's least height on `key`'s tab: on the Mail tab, all the
  -- room under its window (Layout), so the text starts right under it; on
  -- General, which draws nothing beside its settings, the whole inspector
  -- under the card, so a setting's text stands at its top as the tab's own
  -- does.
  function Insp.Least(key)
    if key == "mail" and (S.mailText or 0) > SAY_MIN then return S.mailText end
    if key == "general" then return math.max(SAY_MIN, Insp.Room()) end
    return SAY_MIN
  end

  -- The tab's own text, laid under its drawing -- or over the whole card,
  -- for a tab that draws nothing.
  function Insp.Idle(key)
    local idle, entry = S.idleBlock, S.idle[key]
    if not (idle and entry) then return end
    S.idleHolds = nil
    local h = Lay(idle, entry.title, entry.text, 0)
    if Ctx.Height(key) == 0 then
      idle.Rule:Hide()
      local room = Insp.Room() - 2
      -- General's own text where the room under its two cards is shorter
      -- than it: cut to that room, whole in a tooltip (Insp.Cut).
      if key == "general" and h > room and room > 0 then h = Insp.Cut(idle, entry, room, 0) end
      h = math.max(h, room)
    else
      idle.Rule:Show()
      local least = Insp.Least(key)
      -- The Mail tab's own text where the room under its window is shorter
      -- than it (Layout): cut to that room, whole in a tooltip.
      if key == "mail" and h > least then h = Insp.Cut(idle, entry, least, 0) end
      if h < least then h = least end
    end
    idle:SetHeight(h)
  end

  function Insp.SetTab(key)
    S.shown = false
    Insp.Show(nil)
    Insp.Idle(key)
  end

  -- The same entry again, after its text or the tab's changed.
  function Insp.Repaint()
    local entry = S.shown
    S.shown = false
    Insp.Idle(S.tab)
    Insp.Show(entry or nil)
  end

  -- The height an entry's text needs, `extraH` included. A row that greys
  -- says why in a text of its own (Rows.Why), one per reason where it has
  -- more than one: each of its texts is measured, and the tallest is its
  -- need.
  function Insp.Need(entry, extraH)
    local h = Lay(S.measure, entry.title, entry.text, extraH)
    local plain, off, blocked = entry.onText, entry.offText, entry.blockText
    if plain and plain ~= entry.text then
      h = math.max(h, Lay(S.measure, entry.title, plain, extraH))
    end
    if off and off ~= entry.text then
      h = math.max(h, Lay(S.measure, entry.title, off, extraH))
    end
    if blocked and blocked ~= entry.text then
      h = math.max(h, Lay(S.measure, entry.title, blocked, extraH))
    end
    if entry.why then
      for _, text in pairs(entry.why) do
        h = math.max(h, Lay(S.measure, entry.title, text, extraH))
      end
    end
    return h
  end

  -- The height a text of the secondary role takes across the text zone.
  function Insp.TextHeight(text)
    local d = S.measure.Text
    d:SetText(text or "")
    return math.ceil(d:GetStringHeight() or 0)
  end
end

-------------------------------------------------------------
-- The inspector's drawings (Ctx)
--
-- One per tab, built the first time its tab is shown and painted every
-- time it is: on General the character groups tile and, under it, the
-- recipients tile; on the Mail tab the Mail window small, wearing the Mail
-- tab's settings; none on the Send tab, whose text has the card; on the
-- Window tab the same window over a bit of world,
-- at the player's opacity and border; the minimap icon large and at its
-- own size, wearing everything its settings put on it, and the answers of
-- each setting with choices while it is pointed at. Drawn here, from the
-- settings, by the windows' own painting rules (the style's shell, the
-- mail rows' rules), rather than borrowed from the windows they describe:
-- those windows' own frames are not the panel's to reach into.
-------------------------------------------------------------
do
  local CTX_TOP = 11
  -- Sample mail: Midnight's goods as the auction house trades them --
  -- reagents of both quality tiers, whose links carry the tier's mark, and
  -- a fish, which has none -- each named short, so the small rows show the
  -- name whole beside its mark (MW.BOX, MW.SAMPLES): Azeroot of the gold
  -- tier and of the silver, Bright Linen and Evercore of the gold, Mana
  -- Lily and Sanguithorn of the silver, and Lynxfish. The first sale is
  -- SAMPLE_SALE and the first win cost SAMPLE_PRICE, the gold coming with
  -- a coin for its icon.
  local SAMPLE_ITEMS = { 236775, 236774, 236965, 243582, 236778, 236770, 238366 }
  local SAMPLE_PRICE, SAMPLE_SALE = 522600, 13090000
  local SAMPLE_COIN = "Interface\\Icons\\INV_Misc_Coin_01"
  -- World of Warcraft: Forever has none of Midnight's goods. There each
  -- stands for a vanilla good in the same rows, its name as short:
  -- Earthroot for Azeroot (both tiers: vanilla goods carry no mark),
  -- Mooncloth for Evercore, Iron Ore for Lynxfish, Briarthorn for
  -- Sanguithorn, Linen Cloth for Bright Linen and Peacebloom for Mana Lily
  -- (IDs from Forever's own item table, build 1.60.1.70245).
  local FOREVER_GOODS = {
    [236775] = 2449, [236774] = 2449, [243582] = 14342, [238366] = 2772,
    [236770] = 2450, [236965] = 2589, [236778] = 2447,
  }
  -- The good a sample names, on this client.
  local function SampleID(id)
    return ns.IsForever and FOREVER_GOODS[id] or id
  end

  -- The height of each tab's drawing, and the gap under it.
  function Ctx.Height(key)
    -- The window takes the room between the tile and the text (Layout),
    -- under its caption (Ctx.PreviewRoom).
    if key == "mail" then return CTX_TOP + Ctx.PreviewRoom() + Ctx.MailMiniHeight() + 10 end
    -- (General draws nothing here: its tiles are on the summary's card over
    -- the settings, Dash, and its text has the whole inspector.)
    if key == "window" then
      -- The drawing grows with the text size (Ctx.MiniHeight).
      return CTX_TOP + Ctx.PreviewRoom() + Ctx.MiniHeight() + Ctx.HostRoom() + 10
    end
    if key == "minimap" then return CTX_TOP + 4 + Ctx.MinimapHeight() + 10 end
    return 0
  end

  -- Shows `key`'s drawing, building it the first time, and paints it.
  function Ctx.Show(key)
    for k, f in pairs(S.ctx) do
      if k ~= key and f:IsShown() then
        f:Hide()
        if f.Stop then f.Stop() end
      end
    end
    local f = S.ctx[key]
    local build = Ctx[key]
    if not f and type(build) == "function" and S.insp then
      f = build(S.insp)
      S.ctx[key] = f
      -- Skinned as it is built, before it first paints: the panel's skin
      -- pass ran at the open, before this drawing existed, and its buttons
      -- (Test mail's) would otherwise show the bare template until the
      -- next open.
      local skin = ns.Skin
      if skin and type(skin.Refresh) == "function" then pcall(skin.Refresh, f) end
    end
    if f then
      f:Show()
      if f.Paint then f.Paint() end
    end
  end

  -- Paints `key`'s drawing if it is the one on show.
  function Ctx.Paint(key)
    local f = S.ctx[key]
    if f and f:IsShown() and f.Paint then f.Paint() end
  end

  -- A setting that shows in the drawing changed. A look's (the accent, the
  -- palette) moves the grey texts' tone too: the text showing says it in
  -- the new one at once (Rows.WhyFresh).
  function Ctx.Repaint()
    Ctx.Paint(S.tab)
    if Rows.WhyFresh() and S.shown then Insp.Repaint() else Ctx.Readout() end
  end

  -- The mark for the way into arranging: the art the title bar wears for it
  -- (Theme.Glyph "layout"), or `name`, the same mark drawn for a button's
  -- caption ("layout-mini"), else the grip it wore before that art. A white
  -- texture, or a frame of white dots, to tint and to anchor by its CENTER
  -- (a glyph's keyline overhangs it evenly); `w` is the mark's own width.
  function Ctx.Mark(parent, size, layer, name)
    local T = ns.Theme
    local glyph = T and type(T.Glyph) == "function" and T.Glyph(parent, name or "layout", size, layer or "ARTWORK")
      or nil
    if glyph then
      glyph.w = size
      return glyph
    end
    local AR = ns.Arrange
    if AR and type(AR.Grip) == "function" then
      local dot = size >= 14 and 3 or 2
      local grip = AR.Grip(parent, dot, 2)
      grip.w = 2 * dot + 2
      return grip
    end
    return nil
  end

  function Ctx.TintMark(mark, r, g, b, a)
    if not mark then return end
    local dots = mark.dots
    if dots then
      for i = 1, #dots do dots[i]:SetVertexColor(r, g, b, a or 1) end
    elseif mark.SetVertexColor then
      mark:SetVertexColor(r, g, b, a or 1)
    end
  end

  -- A right-pointing chevron: the theme's glyph for it, else two bars of
  -- the addon's white tile.
  local function Chevron(parent, anchor)
    local T = ns.Theme
    local glyph = T and type(T.Glyph) == "function" and T.Glyph(parent, "chevron", 14, "OVERLAY") or nil
    if glyph then
      glyph:SetPoint("CENTER", anchor, "RIGHT", -15, 0)
      return { glyph }
    end
    local bars = {}
    for i = 1, 2 do
      local bar = parent:CreateTexture(nil, "OVERLAY")
      bar:SetTexture(WHITE)
      bar:SetSize(7, 1.6)
      bar:SetRotation(i == 1 and -0.785 or 0.785)
      bar:SetPoint("CENTER", anchor, "RIGHT", -15, i == 1 and 2.2 or -2.2)
      bars[i] = bar
    end
    return bars
  end

  -- Chrome at rest, lit while pointed at.
  local function TintChevron(tile, hot)
    local T = ns.Theme
    local parts = tile.Chevron
    for i = 1, #parts do T.SetColor(parts[i], hot and "textPrimary" or "textDisabled") end
  end

  -- The pointer on a drawing: the inspector says what it is. Shared by
  -- every tile and badge, so a hover builds nothing. A tile's hover takes
  -- its rest fill's place, so the two never stack, and stands its edge
  -- (Ctx.Tile) at its left.
  local function SpotEnter(self)
    if Rows.Held(self, SpotEnter) then return end
    if self.Hover then
      self.Hover:Show()
      if self.Rest then self.Rest:Hide() end
      TintChevron(self, true)
    end
    if self.Edge then self.Edge:Show() end
    Rows.Hover(self)
  end

  local function SpotLeave(self)
    if self.Hover then
      self.Hover:Hide()
      if self.Rest then self.Rest:Show() end
      TintChevron(self, false)
    end
    -- A tile held down keeps its edge until the press ends (TileUp).
    local edge = self.Edge
    if edge and self:GetButtonState() ~= "PUSHED" then edge:Hide() end
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(self)
  end

  -- A tile pressed wears its edge for the press, the pointer on it or not;
  -- let go where its hover is not showing, the edge goes with the press.
  local function TileDown(self)
    self.Edge:Show()
  end

  local function TileUp(self)
    if not self.Hover:IsShown() then self.Edge:Hide() end
  end

  -- A tile's plate, lifted off whatever it stands on: a fill of its own, a
  -- ring round it and a brighter fill under the pointer. Chrome, so white at
  -- these alphas on a dark palette, black on a light one, and neutral under
  -- every look and window opacity.
  local TILE_FILL_A, TILE_RING_A, TILE_HOVER_A = 0.07, 0.17, 0.11

  -- A tile: a list the player builds, which opens a window of its own. Its
  -- mark, the name, a line of fact, and a chevron that says it opens
  -- something, on its plate. The mark is Postbox's own glyph for the list
  -- (`glyph`, Theme.GLYPHS), TILE_GLYPH units tall and tinted with the
  -- accent as the addon's other accent icons are (Ctx.TintTile), or, where
  -- this build has no such glyph, `art` with the accent's glow behind it.
  -- Tagged as a card, so every skin paints it as it paints the house's
  -- other cards; what must survive that lives on a holder of its own
  -- (ArtHolder).
  local TILE_GLYPH, TILE_EDGE = 30, 2
  function Ctx.Tile(parent, art, title, entry, onClick, glyph)
    local T = ns.Theme
    local tile = CreateFrame("Button", nil, parent, "BackdropTemplate")
    tile:SetSize(CTX_W, TILE_H)
    T.ApplyCard(tile)
    local holder = ArtHolder(tile)

    local rest = holder:CreateTexture(nil, "BACKGROUND", nil, -1)
    rest:SetPoint("TOPLEFT", tile, "TOPLEFT", 1, -1)
    rest:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -1, 1)
    T.FillChrome(rest, TILE_FILL_A)
    local hover = holder:CreateTexture(nil, "BACKGROUND")
    hover:SetPoint("TOPLEFT", tile, "TOPLEFT", 1, -1)
    hover:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -1, 1)
    T.FillChrome(hover, TILE_HOVER_A)
    hover:Hide()
    -- The ring: four hairlines on the tile's edge.
    local top = holder:CreateTexture(nil, "BORDER")
    top:SetPoint("TOPLEFT", tile, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", tile, "TOPRIGHT", 0, 0)
    top:SetHeight(1)
    local bottom = holder:CreateTexture(nil, "BORDER")
    bottom:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(1)
    local left = holder:CreateTexture(nil, "BORDER")
    left:SetPoint("TOPLEFT", tile, "TOPLEFT", 0, -1)
    left:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 0, 1)
    left:SetWidth(1)
    local right = holder:CreateTexture(nil, "BORDER")
    right:SetPoint("TOPRIGHT", tile, "TOPRIGHT", 0, -1)
    right:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", 0, 1)
    right:SetWidth(1)
    T.FillChrome(top, TILE_RING_A)
    T.FillChrome(bottom, TILE_RING_A)
    T.FillChrome(left, TILE_RING_A)
    T.FillChrome(right, TILE_RING_A)
    -- The edge: TILE_EDGE units of the accent down the plate's left side,
    -- inside the ring, its whole height, shown while the pointer is on the
    -- tile or it is pressed (SpotEnter, TileDown). Solid, as the accent's
    -- marks are, so it reads at any window opacity; on the holder, over the
    -- fills and over whatever backdrop a skin gives the tile. Its colour is
    -- the glyph's (Ctx.TintTile).
    local edge = holder:CreateTexture(nil, "BORDER", nil, 1)
    edge:SetTexture(WHITE)
    edge:SetPoint("TOPLEFT", tile, "TOPLEFT", 1, -1)
    edge:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 1, 1)
    edge:SetWidth(TILE_EDGE)
    edge:Hide()
    tile.Edge = edge

    -- The glyph where this build has it, centred where the art stands.
    local mark = glyph and type(T.Glyph) == "function" and T.Glyph(holder, glyph, TILE_GLYPH, "ARTWORK") or nil
    if mark then
      mark:SetPoint("CENTER", tile, "LEFT", 8 + 16, 0)
      tile.glyph = true
    else
      mark = holder:CreateTexture(nil, "ARTWORK")
      mark:SetSize(32, 32)
      mark:SetPoint("LEFT", tile, "LEFT", 8, 0)
      mark:SetTexture(art)
    end
    local glow = holder:CreateTexture(nil, "ARTWORK", nil, -1)
    glow:SetSize(58, 58)
    glow:SetPoint("CENTER", mark, "CENTER", 0, 0)
    glow:SetTexture(GLOW_TGA)
    glow:SetBlendMode("ADD")
    glow:SetAlpha(0.30)
    -- A glyph is the accent itself, flat, as the addon's own icons are:
    -- no glow behind it.
    if tile.glyph then glow:Hide() end

    local name = T.CreateText(holder, "label")
    if _G.GameFontNormal then name:SetFontObject(T.HostFont(_G.GameFontNormal)) end
    T.SetColor(name, "accent")
    name:SetPoint("BOTTOMLEFT", tile, "LEFT", 48, 1)
    name:SetJustifyH("LEFT")
    name:SetWordWrap(false)
    local sub = T.CreateText(holder, "secondary")
    sub:SetPoint("TOPLEFT", tile, "LEFT", 48, -1)
    sub:SetJustifyH("LEFT")
    sub:SetWordWrap(false)

    tile.Chevron = Chevron(holder, tile)
    tile.Hover, tile.Glow, tile.Title, tile.Sub, tile.Mark = hover, glow, name, sub, mark
    tile.Rest, tile.Holder = rest, holder
    S.tiles[#S.tiles + 1] = tile
    tile.titleText, tile.entry = title, entry
    TintChevron(tile, false)
    tile:SetScript("OnEnter", SpotEnter)
    tile:SetScript("OnLeave", SpotLeave)
    tile:SetScript("OnMouseDown", TileDown)
    tile:SetScript("OnMouseUp", TileUp)
    tile:SetScript("OnClick", onClick)
    return tile
  end

  -- The tile's accent as it is now: its glyph in the accent's icon tone
  -- (Theme.TintAccentGlyph, which also repaints it whenever the accent, the
  -- host's look or the palette moves), the disabled grey while its list is
  -- off (`tile.off`); or its art's glow.
  function Ctx.TintTile(tile)
    local T = ns.Theme
    -- The edge wears what the glyph wears: kept in the accent's icon tone
    -- with it (repainted with the accent, the host's looks and the
    -- palette), the disabled grey while the tile's list is off.
    local edge = tile.Edge
    if edge then
      if tile.off then
        if type(T.ReleaseAccentGlyph) == "function" then T.ReleaseAccentGlyph(edge) end
        T.SetColor(edge, "textDisabled")
      elseif type(T.TintAccentGlyph) == "function" then
        T.TintAccentGlyph(edge)
      else
        T.SetColor(edge, "accent")
      end
    end
    if tile.glyph then
      if tile.off then
        -- Out of the accent's keeping first, so an accent change does not
        -- tint a greyed tile again (Theme.ReleaseAccentGlyph).
        if type(T.ReleaseAccentGlyph) == "function" then T.ReleaseAccentGlyph(tile.Mark) end
        T.SetColor(tile.Mark, "textDisabled")
      elseif type(T.TintAccentGlyph) == "function" then
        T.TintAccentGlyph(tile.Mark)
      else
        T.SetColor(tile.Mark, "accent")
      end
    else
      tile.Glow:SetVertexColor(T.GetAccent())
    end
  end

  function Ctx.PaintTile(tile, fact)
    local T = ns.Theme
    -- Their halo as their objects have it now (Theme section 3b).
    T.KeepHalo(tile.Title)
    T.KeepHalo(tile.Sub)
    Ctx.TintTile(tile)
    -- A skin that lays the tile's words in its own room names it.
    local room = tile.__pbTextRoom or (CTX_W - 48 - 28)
    T.FitText(tile.Title, room, tile.titleText, tile)
    T.FitText(tile.Sub, room, fact or "")
  end

  -- A window a tile opened: its tile says what it holds again once it
  -- closes, so a group made there is counted on the way back.
  local watched = setmetatable({}, { __mode = "k" })
  local function Watch(window, key)
    if not window or watched[window] or type(window.HookScript) ~= "function" then return end
    watched[window] = key
    window:HookScript("OnHide", function(self)
      if watched[self] == "send" then S.sendText = nil end
      -- The groups may have changed: the drawing's buttons are read again.
      if watched[self] == "mail" then S.gridStale = true end
      -- The tiles and the buttons that count the lists say them again.
      if Panel.RefreshControls then Panel.RefreshControls() end
    end)
  end

  -- The tile is a toggle, as the recipients' is: a second click closes the
  -- editor it opened.
  function Ctx.OpenGroups()
    local groups = ns.CharacterGroups
    if groups and type(groups.EditorShown) == "function" and groups.EditorShown() and groups.CloseEditor then
      groups.CloseEditor()
      return
    end
    if groups and type(groups.OpenEditor) == "function" then
      Watch(groups.OpenEditor(nil, S.frame), "mail")
    end
  end

  function Ctx.OpenRecipients()
    local RM = ns.RecipientManager
    if RM and type(RM.Toggle) == "function" then
      -- Right of this panel.
      RM.Toggle(S.frame, "options")
      Watch(RM._frame, "send")
    else
      ns.Print(L["RM_NOT_AVAILABLE"])
    end
  end

  -- A drawing's own inset ground and edge, from the palette (dark: black at
  -- 45% edged #2b2b2b; the light palette's own on a light one).
  local function PaintPlain(frame)
    local C = ns.Theme.Colors
    local f, e = C.inset, C.insetEdge
    frame:SetBackdropColor(f[1], f[2], f[3], f[4])
    frame:SetBackdropBorderColor(e[1], e[2], e[3], e[4])
  end
  Ctx.PaintPlain = PaintPlain

  -- A sample item's name, link and quality (`id`, one of SAMPLE_ITEMS).
  -- The first time one is not loaded yet, every one the client has not
  -- loaded is asked for, once; the drawing on show repaints once, when the
  -- last of them has arrived (the mail rows of the Mail tab's window and of
  -- the Window tab's name them). Until then a row's name is empty. Only an
  -- item the client knows is asked for, and the asking is guarded: loading
  -- one it does not know throws, and the drawing must paint all the same
  -- (that row's name stays empty, its icon the question mark).
  local function SampleItem(id)
    id = SampleID(id)
    local info = C_Item and C_Item.GetItemInfo
    local name, link, quality
    if type(info) == "function" then name, link, quality = info(id) end
    if not name and not S.sampleAsked then
      S.sampleAsked = true
      if type(info) == "function" and type(Item) == "table" and type(Item.CreateFromItemID) == "function" then
        -- One more than the items asked for, until all are asked: none
        -- can repaint the drawing from inside this paint.
        local waiting = 1
        local function Landed()
          waiting = waiting - 1
          if waiting > 0 then return end
          local f = S.ctx[S.tab]
          if f and f:IsVisible() and f.Paint then f.Paint() end
        end
        local exists = C_Item.DoesItemExistByID
        for i = 1, #SAMPLE_ITEMS do
          local each = SampleID(SAMPLE_ITEMS[i])
          if not info(each) and (type(exists) ~= "function" or exists(each)) then
            local made, item = pcall(Item.CreateFromItemID, Item, each)
            if made and item and item.ContinueOnItemLoad then
              waiting = waiting + 1
              if not pcall(item.ContinueOnItemLoad, item, Landed) then waiting = waiting - 1 end
            end
          end
        end
        waiting = waiting - 1
      end
    end
    return name, link, quality
  end

  -- The Mail tab: the Mail window, small, wearing the Mail tab's settings
  -- (Ctx.Mini, the Mail tab's window), under its caption
  -- (Ctx.PreviewCaption), as tall as the room over the text (Layout).
  function Ctx.mail(card)
    local f = CreateFrame("Frame", nil, card)
    f:SetPoint("TOPLEFT", card, "TOPLEFT", CTX_X, -CTX_TOP)
    f:SetSize(CTX_W, Ctx.PreviewRoom() + Ctx.MailMiniHeight())
    local cap = Ctx.PreviewCaption(f)
    cap:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    local sw = Ctx.Mini(f, true)
    sw:SetPoint("TOPLEFT", cap, "BOTTOMLEFT", 0, -Ctx.PREVIEW_GAP)
    S.mailMini = sw
    f.Paint = function()
      local h = Ctx.MailMiniHeight()
      f:SetHeight(Ctx.PaintPreviewCaption(cap) + h)
      Ctx.PaintMini(sw, h)
    end
    return f
  end

  -- General draws nothing in the inspector: its three tiles stand on the
  -- summary's card over the settings (Dash.Build). What it paints when its
  -- tab is shown is that card: the tiles' facts and the summary, read now
  -- and only now. The recipients' count walks every recipient Postbox
  -- knows, so it is counted once each time the panel opens, and again after
  -- the manager closes; the groups' words are made when their number
  -- changes; Mail Memory's say whether it is on.
  function Ctx.general(card)
    local f = CreateFrame("Frame", nil, card)
    f:SetPoint("TOPLEFT", card, "TOPLEFT", CTX_X, -CTX_TOP)
    f:SetSize(1, 1)
    f.Paint = function()
      local tiles = S.dashTiles
      if tiles then
        local UI = ns.MailboxUI
        local on = UI.GetOption("mailMemory") and true or false
        Dash.PaintMemoryTile(tiles.memory, on)
        -- How many groups and recipients there are, or none yet
        -- (State.ListWords).
        local groups, recipients = State.ListWords(true)
        Ctx.PaintTile(tiles.groups, groups)
        Ctx.PaintTile(tiles.recipients, recipients)
      end
      Dash.Paint()
      Dash.Week.Paint()
    end
    return f
  end

  ---------------------------------------------------------
  -- The Mail window, small, over a bit of world
  --
  -- The Window tab's drawing: the Mail window as the look in force draws
  -- it, standing over a bit of world so its opacity shows, and nothing the
  -- window does not draw. Its frame: the fill at the player's opacity, the
  -- border, the corners and the sheen; under the Postbox style the title
  -- strip too, slim and without the title, since its colour and its fade
  -- are the settings' (a tint, the opacity, Light's shadow of the sheet).
  -- Inside: the Mail and Send tabs, two equal halves of the content's
  -- width, each caption centred, the Mail tab lit; three mail rows on the
  -- list's stripes -- the read dot, the sender in an auction outcome's tone
  -- or a character's class colour, an auction's item, the gold; the totals band;
  -- and the All mail button.
  --
  -- Every part is painted by the code that paints the window: the Postbox
  -- style's shell by its own painter (Skin.PaintShell: fill, strip,
  -- keyline, corners, sheen), its blocks from its palette, its tabs on the
  -- window tabs' tokens; a host UI's list, band and button by that UI's own
  -- skin pass, its edge by its own border (EllesmereUI) or its own template
  -- (ElvUI); the stripes, dots, senders and figures by the Mail tab's own
  -- rules (Theme.StyleMailRow, CollectTab.RowRules), on the ground a look
  -- lays under its rows (Theme.RowGround, Theme.ROW). A look drawn in the
  -- game's art (the Blizzard style) lays that art over what was painted, at
  -- the drawing's scale (MW.Look). Its text wears
  -- Postbox's fonts, so the face, the size and the outline show as they
  -- change.
  --
  -- In proportion to the real window, 520 units wide: its insets, gaps,
  -- strip and sheen scaled to the drawing's width. The text is at the size
  -- it is set, so a tab, a row, the band and the button are each as tall as
  -- their line needs and never less than their scaled height: the drawing
  -- grows with the text size (Ctx.Height measures it from the fonts), and
  -- no caption in it is cut; only a name too long for its room is
  -- shortened, as the list shortens it (MW.PaintRows). Built once; a
  -- paint lays out again only when a height moved, and makes nothing.
  --
  -- One window, two drawings: the Window tab's, as above, and the Mail
  -- tab's, the same frame, tabs, list, band and button wearing the Mail
  -- tab's settings as well (below, "The Mail tab's window").
  ---------------------------------------------------------
  local MW = {
    -- The window stands this far in from the world's edges.
    PAD_X = 10, PAD_Y = 9,
    -- The real window's width, and the heights of its parts the drawing
    -- scales: the Postbox style's title strip and sheen (Skin_Postbox), a
    -- compact mail row and the All mail button (CollectTab).
    REAL_W = 520, STRIP = 25, SHEEN = 90, ROW = 26, BUTTON = 28,
    -- What a line of text is given over its font's height: on a tab or a
    -- button, and on a row or the band.
    CONTROL_AIR = 5, LINE_AIR = 4,
    -- A row: the read dot (the list's, RowRules.DOT less one) and where its
    -- centre stands, where the sender begins, the gap between two columns,
    -- and the room kept at the row's right end.
    DOT = 7, DOT_X = 6, SENDER_X = 13, COL_GAP = 5, ROW_END = 4,
    -- The band's text stands this far in from its ends.
    BAND_PAD = 4,
    -- The gold one of your characters sent, the third row's.
    GIFT = 2500000,
    -- The rows, top down: an auction sale and an auction win, unread, and
    -- gold from one of your characters, read. `kind` is the auction
    -- outcome (none: the character), `fig` the figure's place in the
    -- figures (MW.Figures), `tone` its colour, `item` the one it names
    -- (SAMPLE_ITEMS): Mana Lily, Azeroot; the gold names none.
    SAMPLES = {
      { kind = "sold", read = false, fig = 1, tone = "positive", item = 236778 },
      { kind = "bought", read = false, fig = 2, tone = "negative", item = 236775 },
      { read = true, fig = 3, tone = "positive" },
    },
    -- The heights in force (MW.Heights), the tabs' columns
    -- (Theme.ColumnEdges), and the blocks stacked under the tabs with their
    -- heights (MW.Lay): filled in place.
    h = {}, cols = {}, ACROSS = {}, TALL = {},
  }

  -- The drawing's width over the real window's.
  function MW.K()
    return (CTX_W - 2 * MW.PAD_X) / MW.REAL_W
  end

  -- A length of the real window at the drawing's scale, at least one unit.
  function MW.Scaled(v)
    return math.max(1, math.floor(v * MW.K() + 0.5))
  end

  -- The Postbox style's own look, whose palette the drawing paints from (a
  -- creative style lays art of its own, and is drawn as a host's look is).
  function MW.Own()
    local skin = ns.Skin
    return (skin and skin.IsPostboxStyle and not skin.IsCreativeStyle and skin.Palette) and true or false
  end

  -- The height of a text role's line, from its font as it is now: the
  -- face and the text size move it.
  function MW.Line(role)
    local object = ns.Theme.FontObject(role)
    local size
    if object and type(object.GetFont) == "function" then
      local _, h = object:GetFont()
      size = tonumber(h)
    end
    return math.ceil(size or 12)
  end

  -- The caption over each drawing of the window, saying it is one, so no
  -- one takes it for the window and reaches for All mail: small and muted
  -- as the Minimap tab's captions are (Ctx.Caption), across the drawing,
  -- one line tall, PREVIEW_GAP over the drawing. Its room comes out of the
  -- Mail tab's window (Layout); the Window tab's text stands under it.
  --
  -- Beside the caption, the two centred as one, Test mail's switch: the eye
  -- and one label of its own in the same font in both states, on a house
  -- button as wide as the wider of its words, which say Test mail off and
  -- Testing on, lit on the selected plate, ringed in the accent, with the eye
  -- breathing while the window lists sample mail (Rows.Lead, as the
  -- window's segments light). Its click is
  -- the arrange mode's own switch (MailboxUI.SetTestMail, with this panel
  -- as its opener): at a mailbox the Mail tab lists the samples, away from
  -- one the Postbox window opens over them beside the panel, and either way
  -- it ends when the options close (never when they step aside for
  -- arranging). Never saved: read on every paint, and whatever turns it off
  -- refreshes the panel (MailboxUI.TestMailChanged). The pointer on it says
  -- what it does. The heading is as tall as the button.
  Ctx.PREVIEW_GAP = 4
  function Ctx.PreviewRoom()
    return math.max(MW.Line("secondary"), BUTTON_H) + Ctx.PREVIEW_GAP
  end

  local function TestMailOn()
    local UI = ns.MailboxUI
    return UI and UI.IsTestMail and UI.IsTestMail() or false
  end

  local function TestMailClick()
    local UI = ns.MailboxUI
    if not (UI and UI.SetTestMail) then return end
    local on = not TestMailOn()
    UI.SetTestMail(on, S.frame)
    if type(SOUNDKIT) == "table" and TestMailOn() == on then
      PlaySound(on and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    end
  end

  function Ctx.PreviewCaption(parent)
    local head = CreateFrame("Frame", nil, parent)
    head:SetSize(CTX_W, BUTTON_H)
    local cap = Ctx.Caption(head)
    if cap.SetMaxLines then cap:SetMaxLines(1) end
    cap:SetWordWrap(false)
    cap:SetText(L["OPT_DRAWING_PREVIEW"])
    head.Cap = cap
    Rows.Lead(head, {
      title = L["ARRANGE_PREVIEW"], text = L["OPT_TEST_MAIL_DESC"],
      offText = L["ARRANGE_PREVIEW"], onText = L["OPT_TEST_MAIL_ON"], glyph = "eye",
      get = TestMailOn, onClick = TestMailClick,
    })
    S.testHeads = S.testHeads or {}
    S.testHeads[#S.testHeads + 1] = head
    return head
  end

  -- Its height, from the font as it is now, the switch painted as Test
  -- mail stands and the caption and the switch centred as one; -> the room
  -- it takes.
  function Ctx.PaintPreviewCaption(head)
    local h = math.max(MW.Line("secondary"), BUTTON_H)
    if head.lineH ~= h then
      head.lineH = h
      head:SetHeight(h)
    end
    Rows.PaintLead(head)
    local cap, btn = head.Cap, head.lead.control
    local capW = math.min(TextW(cap), CTX_W - 8 - (btn:GetWidth() or 0))
    local x = math.floor((CTX_W - capW - 8 - (btn:GetWidth() or 0)) / 2 + 0.5)
    cap:ClearAllPoints()
    cap:SetPoint("LEFT", head, "LEFT", x, 0)
    cap:SetWidth(math.max(1, capW))
    btn:ClearAllPoints()
    btn:SetPoint("LEFT", head, "LEFT", x + capW + 8, 0)
    -- Laid again where the button's caption moved (Rows.PaintLead centres
    -- its lit words on the button as it stands).
    Rows.PaintLead(head)
    return h + Ctx.PREVIEW_GAP
  end

  -- Every height of the drawing, into MW.h, from the fonts in force; ->
  -- the drawing's whole height. A host's button is the real one, in its own
  -- font (the tab role's); the strip is the Postbox style's alone.
  function MW.Heights()
    local h, TM, S_ = MW.h, ns.Theme.Metrics, MW.Scaled
    local own = MW.Own()
    local caption = MW.Line("bodySmall")
    local line = math.max(MW.Line("label"), MW.Line("value"), MW.Line("secondary"))
    -- The strip's room: the Postbox style's, and a look that draws its own
    -- title band there (the Blizzard style's, Skin.PreviewStrip).
    local skin = ns.Skin
    h.strip = (own or (skin and skin.PreviewStrip)) and S_(MW.STRIP) or 0
    h.titleGap = S_(TM.inset)
    h.tab = math.max(S_(TM.tabHeight), caption + MW.CONTROL_AIR)
    h.underTabs = S_(TM.space.snug + TM.inset)
    h.pad = S_(TM.tightGap)
    h.row = math.max(S_(MW.ROW), line + MW.LINE_AIR)
    h.rowGap = 1
    h.gap = S_(TM.gap)
    h.band = math.max(S_(TM.controlHeight), MW.Line("value") + MW.LINE_AIR)
    h.button = math.max(S_(MW.BUTTON), (own and caption or MW.Line("tab")) + MW.CONTROL_AIR)
    h.bottom = S_(2 * TM.inset)
    h.side = S_(2 * TM.inset)
    h.list = 2 * h.pad + #MW.SAMPLES * h.row + (#MW.SAMPLES - 1) * h.rowGap
    h.win = h.strip + h.titleGap + h.tab + h.underTabs + h.list + h.gap + h.band + h.gap + h.button + h.bottom
    h.total = h.win + 2 * MW.PAD_Y
    return h.total
  end

  -- For Ctx.Height, which stands before this section.
  function Ctx.MiniHeight()
    return MW.Heights()
  end

  -- A caption on one of the drawing's controls, `width` wide (its tab or
  -- its button), in a box of its own: the control less 3 at each end, one
  -- line, centred. One that does not fit is cut short by the house fitter
  -- rather than spill out of its control (the category buttons step their
  -- size down first: MW.PaintGrid).
  function MW.Caption(fs, width, text)
    if not fs then return end
    if fs.SetMaxLines then fs:SetMaxLines(1) end
    ns.Theme.FitText(fs, width - 6, text)
  end

  -- Four lines of the addon's white tile round `frame`.
  function MW.Edges(frame, layer, sub)
    local e = {}
    for i = 1, 4 do e[i] = frame:CreateTexture(nil, layer, nil, sub) end
    return e
  end

  function MW.LayEdges(e, frame, w)
    for i = 1, 4 do e[i]:ClearAllPoints() end
    e[1]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    e[1]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    e[1]:SetHeight(w)
    e[2]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    e[2]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    e[2]:SetHeight(w)
    e[3]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -w)
    e[3]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, w)
    e[3]:SetWidth(w)
    e[4]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -w)
    e[4]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, w)
    e[4]:SetWidth(w)
  end

  -- A block of the Postbox style (the list, the band, the button): a fill
  -- and a one-unit edge, in the palette's colours for it at each paint.
  function MW.Block(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.Fill = b:CreateTexture(nil, "BACKGROUND", nil, 1)
    b.Fill:SetAllPoints()
    b.Edges = MW.Edges(b, "BORDER", 1)
    MW.LayEdges(b.Edges, b, 1)
    return b
  end

  function MW.PaintBlock(b, fill, edge)
    b.Fill:SetColorTexture(fill[1], fill[2], fill[3], fill[4] or 1)
    local e = b.Edges
    for i = 1, 4 do e[i]:SetColorTexture(edge[1], edge[2], edge[3], edge[4] or 1) end
  end

  -- The rows' figures, made once: the sale, the price, the gold sent.
  function MW.Figures()
    local fig = S.miniFigures
    if not fig then
      local F = ns.Core and ns.Core.Formatting
      local money = F and F.FormatMoneyCompact
      fig = { money and money(SAMPLE_SALE, true) or "1309g", money and money(SAMPLE_PRICE, true) or "52g",
        money and money(MW.GIFT, true) or "250g" }
      S.miniFigures = fig
    end
    return fig
  end

  -- The world: a ground and two soft patches of light, which the window
  -- lets through at its opacity. The world is drawn on a frame of its own
  -- inside the swatch, which clips it: the patches reach past its edge.
  function Ctx.Swatch(parent)
    local sw = CreateFrame("Frame", nil, parent)
    sw:SetSize(CTX_W, Ctx.MiniHeight())
    if sw.SetClipsChildren then sw:SetClipsChildren(true) end
    local world = CreateFrame("Frame", nil, sw)
    world:SetAllPoints(sw)
    local ground = world:CreateTexture(nil, "BACKGROUND", nil, -8)
    ground:SetAllPoints()
    ground:SetTexture(WHITE)
    if ground.SetGradient and type(CreateColor) == "function" then
      ground:SetGradient("VERTICAL", CreateColor(0.11, 0.16, 0.15, 1), CreateColor(0.18, 0.29, 0.27, 1))
    else
      ground:SetVertexColor(0.15, 0.22, 0.21, 1)
    end
    -- Two soft patches of light, green and earth, from the minimap's glow.
    for i = 1, 2 do
      local patch = world:CreateTexture(nil, "BACKGROUND", nil, -6)
      patch:SetTexture(GLOW_TGA)
      patch:SetBlendMode("ADD")
      if i == 1 then
        patch:SetVertexColor(0.37, 0.56, 0.49)
        patch:SetAlpha(0.9)
        patch:SetSize(160, 100)
        patch:SetPoint("CENTER", sw, "CENTER", -46, 14)
      else
        patch:SetVertexColor(0.54, 0.44, 0.25)
        patch:SetAlpha(0.8)
        patch:SetSize(180, 110)
        patch:SetPoint("CENTER", sw, "CENTER", 76, -30)
      end
    end
    local edge = CreateFrame("Frame", nil, sw, "BackdropTemplate")
    edge:SetAllPoints(sw)
    edge:SetFrameLevel(world:GetFrameLevel() + 1)
    edge:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 })
    edge:SetBackdropBorderColor(0.17, 0.17, 0.17, 1)
    sw.World = world
    return sw
  end

  -- The drawing: the Window tab's, over its bit of world; or with `mail`
  -- the Mail tab's, across the inspector's whole width with no world round
  -- it -- its look's opacity is the Window tab's to show, and its rows need
  -- the room -- whose list, segments and category buttons are its own
  -- (MW.BuildMail).
  function Ctx.Mini(parent, mail)
    local T = ns.Theme
    local skin = ns.Skin
    local own = MW.Own()
    local sw
    if mail then
      sw = CreateFrame("Frame", nil, parent)
      sw:SetSize(CTX_W, 1)
      sw.World = sw
    else
      sw = Ctx.Swatch(parent)
    end
    local win = CreateFrame("Frame", nil, sw, (not own) and "BackdropTemplate" or nil)
    win:SetFrameLevel(sw.World:GetFrameLevel() + 2)
    local px, py = mail and 0 or MW.PAD_X, mail and 0 or MW.PAD_Y
    win:SetPoint("TOPLEFT", sw, "TOPLEFT", px, -py)
    win:SetPoint("BOTTOMRIGHT", sw, "BOTTOMRIGHT", -px, py)
    win.own, win.mail = own, mail and true or false
    if not own then
      -- A host's or Blizzard's window: its fill at the opacity and an edge
      -- standing for its frame (MW.PaintHost); under ElvUI, ElvUI's own
      -- template, which the real window wears. Its own flag: `template`
      -- is ElvUI's field, which its later passes (a backdrop colour edited,
      -- a profile switch) read to re-template the frame.
      win.Fill = win:CreateTexture(nil, "BACKGROUND", nil, -8)
      win.Fill:SetAllPoints()
      win.Edges = MW.Edges(win, "BORDER", 6)
      if HostSkinName() == "ElvUI" and type(win.SetTemplate) == "function" then
        win.elvTemplate = pcall(win.SetTemplate, win, "Transparent")
      end
    end

    -- The Mail tab and the Send tab: the window's own plates.
    win.Tabs = {}
    for i = 1, 2 do
      local plate = T.CreatePlate(win, "tab")
      plate:EnableMouse(false)
      if plate.Text then plate.Text:SetFontObject(T.FontObject("bodySmall")) end
      if skin and skin.StyleTabPlate then skin.StyleTabPlate(plate) end
      win.Tabs[i] = plate
    end

    -- The list and its rows. Each row is a frame of its own, so a host's
    -- repaint of the list (which fades the textures the list itself owns)
    -- leaves the rows' stripes and dots alone, as in the window.
    local list
    if own then
      list = MW.Block(win)
    else
      list = CreateFrame("Frame", nil, win, "BackdropTemplate")
      -- The mail window's list, not one of the options' cards: a style that
      -- paints the lists of an always-solid window as its cards paints this
      -- one as the window's (Skin_Postbox, FlatPanel), so its rows stand on
      -- the ground the window's own rows do.
      list.__pbWindowList = true
      T.ApplyList(list)
    end
    list.Rows = {}
    for i = 1, mail and 0 or #MW.SAMPLES do
      local row = CreateFrame("Frame", nil, list)
      MW.Dot(row):SetPoint("CENTER", row, "LEFT", MW.DOT_X, 0)
      row.Sender = T.CreateText(row, "label")
      row.Sender:SetPoint("LEFT", row, "LEFT", MW.SENDER_X, 0)
      row.Sender:SetJustifyH("LEFT")
      row.Subject = T.CreateText(row, "value")
      row.Subject:SetJustifyH("LEFT")
      row.Gold = T.CreateText(row, "secondary")
      row.Gold:SetPoint("RIGHT", row, "RIGHT", -MW.ROW_END, 0)
      for _, fs in ipairs({ row.Sender, row.Subject, row.Gold }) do
        fs:SetWordWrap(false)
        if fs.SetMaxLines then fs:SetMaxLines(1) end
      end
      list.Rows[i] = row
    end
    win.List = list

    -- The totals band.
    local band
    if own then
      band = MW.Block(win)
    else
      band = CreateFrame("Frame", nil, win, "BackdropTemplate")
      T.ApplyBand(band)
    end
    band.Text = T.CreateText(band, "value")
    band.Text:SetPoint("LEFT", band, "LEFT", MW.BAND_PAD, 0)
    band.Text:SetJustifyH("CENTER")
    band.Text:SetWordWrap(false)
    if band.Text.SetMaxLines then band.Text:SetMaxLines(1) end
    win.Band = band

    -- The All mail button: the Postbox style's block and caption, or under
    -- any other look the real button, which that look's skin paints.
    local button
    if own then
      button = MW.Block(win)
      button.Text = T.CreateText(button, "bodySmall")
      button.Text:SetPoint("CENTER", button, "CENTER", 0, 0)
    else
      button = T.CreateButton(nil, win)
      button:EnableMouse(false)
      button:SetText(L["CAT_ALL"])
    end
    win.Button = button
    if mail then MW.BuildMail(win) end

    -- A host's parts by its own pass, as the window's are.
    if not own and skin and type(skin.Refresh) == "function" then pcall(skin.Refresh, win) end
    sw.Mini = win
    return sw
  end

  -- The Mail and Send tabs, two equal halves of the content's width `inner`
  -- under the strip; -> where the content under them begins.
  function MW.LayTabs(win, inner)
    local h = MW.h
    local y = h.strip + h.titleGap
    local cols = ns.Theme.ColumnEdges(inner, 2, MW.Scaled(ns.Theme.Metrics.gap), MW.cols)
    for i = 1, 2 do
      local plate, col = win.Tabs[i], cols[i]
      plate:ClearAllPoints()
      plate:SetPoint("TOPLEFT", win, "TOPLEFT", h.side + col.left, -y)
      plate:SetSize(col.width, h.tab)
      plate.w = col.width
    end
    return y + h.tab + h.underTabs
  end

  -- Lays the drawing out at the heights in force, only where one moved.
  function MW.Lay(sw, win)
    local total = MW.Heights()
    local h = MW.h
    sw:SetHeight(total)
    local key = h.tab + 100 * h.row + 10000 * h.band + 1000000 * h.button
    if win.laid == key then return end
    win.laid = key
    local inner = CTX_W - 2 * MW.PAD_X - 2 * h.side
    local y = MW.LayTabs(win, inner)
    -- The list, the band and the button, one under the other, each across
    -- the content's width.
    MW.ACROSS[1], MW.ACROSS[2], MW.ACROSS[3] = win.List, win.Band, win.Button
    MW.TALL[1], MW.TALL[2], MW.TALL[3] = h.list, h.band, h.button
    for i = 1, 3 do
      local frame = MW.ACROSS[i]
      frame:ClearAllPoints()
      frame:SetPoint("TOPLEFT", win, "TOPLEFT", h.side, -y)
      frame:SetPoint("TOPRIGHT", win, "TOPRIGHT", -h.side, -y)
      frame:SetHeight(MW.TALL[i])
      y = y + MW.TALL[i] + h.gap
    end
    local rows = win.List.Rows
    for i = 1, #rows do
      local at = -(h.pad + (i - 1) * (h.row + h.rowGap))
      rows[i]:ClearAllPoints()
      rows[i]:SetPoint("TOPLEFT", win.List, "TOPLEFT", h.pad, at)
      rows[i]:SetPoint("TOPRIGHT", win.List, "TOPRIGHT", -h.pad, at)
      rows[i]:SetHeight(h.row)
    end
    win.inner = inner
  end

  -- The Postbox style's frame and blocks, from its palette.
  function MW.PaintOwn(win)
    local T = ns.Theme
    local skin = ns.Skin
    local P = skin.Palette
    if type(skin.PaintShell) == "function" then skin.PaintShell(win, MW.h.strip, MW.Scaled(MW.SHEEN)) end
    MW.PaintBlock(win.List, P.list, P.listEdge)
    MW.PaintBlock(win.Band, P.band, P.bandEdge)
    MW.PaintBlock(win.Button, P.button, P.buttonEdge)
    MW.Caption(win.Button.Text, win.inner, L["CAT_ALL"])
    if skin.ButtonTextRGB then T.SetTextRGB(win.Button.Text, skin.ButtonTextRGB()) end
  end

  -- Any other look's frame: its fill in the host's colour at its opacity,
  -- and its edge -- the host's own border where it draws one on any frame
  -- (EllesmereUI's, Skin.ApplyBorder), else a line standing for the frame.
  -- ElvUI's template paints itself.
  function MW.PaintHost(win)
    local T = ns.Theme
    local e = win.Edges
    if win.elvTemplate then
      win.Fill:Hide()
      for i = 1, 4 do e[i]:Hide() end
      return
    end
    local skin = GetSkin()
    local alpha = 1
    if skin and type(skin.GetBgOpacity) == "function" then
      local ok, a = pcall(skin.GetBgOpacity)
      if ok and type(a) == "number" then alpha = math.max(0, math.min(1, a)) end
    end
    local r, g, b
    -- A paper style (a creative style on a light ground) names as its
    -- window's colour the sheet its inks are read on: the paper at its
    -- darkest grain, already at the opacity floor over a dark scene. Laid
    -- again at the opacity, that draws the window darker than it ever
    -- shows, and the list and band on it darker than theirs. The drawing
    -- lays the paper itself, at its darkest grain, as the window's art is.
    local CS = skin and skin.IsCreativeStyle and ns.CreativeStyles
    local def = CS and type(CS.Active) == "function" and CS.Active() or nil
    local paper = def and def.light and def.ground and def.colors and def.grain and def.colors[def.ground.tint]
    if paper then
      local lo = def.grain[1] or 1
      r, g, b = math.min(1, paper[1] * lo), math.min(1, paper[2] * lo), math.min(1, paper[3] * lo)
    end
    local base = ns.Skin and ns.Skin.GetHostBaseline
    if not r and type(base) == "function" then
      local ok, br, bg, bb = pcall(base)
      if ok and type(br) == "number" then r, g, b = br, bg, bb end
    end
    if not r then
      local c = T.Colors.surface
      r, g, b = c[1], c[2], c[3]
    end
    win.Fill:SetColorTexture(r, g, b, alpha)
    win.Fill:Show()

    -- The edge: none; the host's own (EllesmereUI draws it on the frame);
    -- Match on EllesmereUI's api backend, whose edge is its shell's chrome,
    -- which only its shell draws: a one-unit line in its place; a skin with
    -- no border to choose (ElvUI without its template): its one-unit edge;
    -- a stock window: Blizzard's frame.
    local size, a = 0, 0
    local er, eg, eb = 1, 1, 1
    if skin then
      local style = type(skin.GetBorderStyle) == "function" and skin.GetBorderStyle() or "none"
      if type(skin.ApplyBorder) == "function" then
        pcall(skin.ApplyBorder, win)
        if style == "match" and type(skin.GetEdge) == "function" then
          local ok, _, _, _, _, px = pcall(skin.GetEdge)
          if ok and (tonumber(px) or 0) <= 0 then size, a = 1, 0.6 end
        end
      elseif style == "match" and type(skin.GetEdge) == "function" then
        local ok, cr, cg, cb, ca, px = pcall(skin.GetEdge)
        size, a = 1, 0.6
        if ok and type(px) == "number" and px > 0 then er, eg, eb, a = cr, cg, cb, ca end
      elseif style ~= "none" then
        local step = type(skin.GetBorderSize) == "function" and tonumber((skin.GetBorderSize())) or 1
        size = math.max(1, math.min(4, step or 1))
        a = (style == "light") and 0.35 or 0.75
      end
    elseif not ns.Theme.NativeLook() then
      size, a = 1, 0.6
    else
      size, a = 2, 0.45
    end
    if size > 0 and win.edgeW ~= size then
      win.edgeW = size
      MW.LayEdges(e, win, size)
    end
    for i = 1, 4 do
      e[i]:SetColorTexture(er, eg, eb, a)
      e[i]:SetShown(size > 0)
    end
  end

  -- The tabs: the Mail tab lit, its caption as the window writes it while
  -- mail waits (UI.TabCaption: its name and the dot where Tab indicator
  -- puts it, in the accent's mark tone); the Send tab idle.
  function MW.PaintTabs(win)
    local T = ns.Theme
    local UI = ns.MailboxUI
    local caption = L["TAB_COLLECT"]
    if UI and type(UI.TabCaption) == "function" and type(UI.GetTabIndicator) == "function" then
      local r, g, b = T.GetAccentTone("mark")
      local floor = math.floor
      caption = UI.TabCaption(UI.GetTabIndicator(),
        string.format("|cff%02x%02x%02x", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5)))
    end
    local tabs = win.Tabs
    MW.Caption(tabs[1].Text, tabs[1].w, caption)
    MW.Caption(tabs[2].Text, tabs[2].w, L["TAB_SEND"])
    for i = 1, 2 do T.SetPlateSelected(tabs[i], i == 1) end
  end

  -- An auction outcome where a row's sender stands, as the drawings say it:
  -- the auction house alone (PREVIEW_AH, as the list's rows abbreviate it),
  -- the outcome told only by the tone the list says it in (CollectTab's
  -- OutcomeSender, short), so the small rows keep room for the item's name.
  function MW.PaintOutcome(fs, kind)
    local R = ns.CollectTab and ns.CollectTab.RowRules
    local ground = ns.Theme.ROW
    fs:SetText(R and R.OutcomeSender and R.OutcomeSender(kind, ground, true) or "")
    if R and R.PaintSender then R.PaintSender(fs, nil, nil, ground) end
  end

  -- The rows, by the list's own rules: the stripe of the row's place, the
  -- read dot, the sender (an auction outcome in its tone; your character,
  -- in its class colour), the gold in its tone. Laid out as the Mail tab's
  -- drawing lays its auctions out: the auctions' senders in a column as
  -- wide as they are, set at its start, the item's name after it with the
  -- rest of the room up to the gold. Your gold has no item: its row is your
  -- name and the gold, the name given the item's room too and cut short by
  -- the house fitter only where even that is too little (the full name a
  -- character has on WoW Forever). Nothing is sized by a long name, and
  -- nothing by an item's name, which may still be loading on the first
  -- paint: the senders are measured whole, a width a fit earlier set let go
  -- first, so the column follows the Text size and the face as they change.
  function MW.PaintRows(win)
    local T = ns.Theme
    local R = ns.CollectTab and ns.CollectTab.RowRules
    local figs = MW.Figures()
    local rows = win.List.Rows
    local auctionW, goldW = 0, 0
    for i = 1, #rows do
      local row, s = rows[i], MW.SAMPLES[i]
      T.StyleMailRow(row, i, false)
      -- The ground a look lays under its rows, and its inks (T.ROW), as the
      -- list's binders have them: nil in every look without one.
      if T.RowGround then T.RowGround(row, i, MW.h.rowGap) end
      if R and R.PaintDot then R.PaintDot(row.Indicator, s.read, false, T.ROW)
      else T.SetColor(row.Indicator, s.read and "read" or "unread") end
      local sender = row.Sender
      -- Measured whole: the width a fit earlier set is let go first.
      sender:SetWidth(0)
      if s.kind then
        MW.PaintOutcome(sender, s.kind)
        auctionW = math.max(auctionW, T.TextWidth(sender))
      else
        MW.PaintMe(sender)
      end
      row.Gold:SetText(T.Colorize(s.tone, figs[s.fig], T.ROW))
      goldW = math.max(goldW, T.TextWidth(row.Gold))
    end
    -- The room the sender and the subject share, then the auctions' column.
    local both = (win.inner or 0) - 2 * MW.h.pad - MW.SENDER_X - 2 * MW.COL_GAP - math.ceil(goldW) - MW.ROW_END
    local col = math.ceil(auctionW)
    local x = MW.SENDER_X + col + MW.COL_GAP
    for i = 1, #rows do
      local row, s = rows[i], MW.SAMPLES[i]
      local sender, subject = row.Sender, row.Subject
      if s.item then
        T.FitText(sender, math.max(1, col), sender:GetText() or "")
        if subject.x ~= x then
          subject.x = x
          subject:ClearAllPoints()
          subject:SetPoint("LEFT", row, "LEFT", x, 0)
        end
        T.FitText(subject, math.max(1, both - col), SampleItem(s.item) or "")
      else
        T.FitText(sender, math.max(1, both + MW.COL_GAP), sender:GetText() or "")
        subject:SetText("")
      end
    end
  end

  -- The third row's sender: you, in your class colour, as the list draws
  -- one of your characters (RowRules.PaintSender) -- your class read from
  -- the game where Postbox has not noted it yet.
  function MW.PaintMe(fs)
    local T = ns.Theme
    local R = ns.CollectTab and ns.CollectTab.RowRules
    -- Forever: the full name, shown as the player has chosen to see theirs.
    local H = ns.Helpers
    local name = H.PlayerName()
    fs:SetText(H.ShownName(name) or "")
    if R and R.PaintSender then R.PaintSender(fs, name, nil, T.ROW) end
    if fs.__pbClass then return end
    local CS = ns.ContactService
    local token
    if type(UnitClass) == "function" then
      local _, t = UnitClass("player")
      token = t
    end
    local r, g, b
    if token and CS and type(CS.ClassColour) == "function" then r, g, b = CS.ClassColour(token) end
    -- On a look's own row ground, the class colour in its ink there.
    local rows = T.ROW and T._rowInks
    if r and rows then r, g, b = rows.RGB(r, g, b) end
    if r then T.SetTextRGB(fs, r, g, b) end
  end

  -- The band's sums, as the window's band writes them (CollectTab's
  -- FitBanner): the two labels and the gold of each, in their tones on the
  -- band; where that is wider than the band, the two sums alone. The coins
  -- are inline textures, which a string's measure leaves out, so each is
  -- counted at its own size. `gained` and `paid`: the sums, in copper.
  function MW.PaintBand(win, gained, paid)
    local T = ns.Theme
    local F = ns.Core and ns.Core.Formatting
    local fs = win.Band.Text
    local room = (win.inner or 0) - 2 * MW.BAND_PAD
    if not (F and F.FormatMoneyIcons) then fs:SetText("") return end
    local up = "ff" .. (T.InkHex("positive", "band") or "40d55a")
    local down = "ff" .. (T.InkHex("negative", "band") or "ff4444")
    local R = ns.CollectTab and ns.CollectTab.RowRules
    local coins = R and R.Coins and R.Coins(fs) or nil
    local earned = F.FormatMoneyIcons(gained, up, 1, coins)
    local spent = F.FormatMoneyIcons(paid, down, 1, coins)
    fs:SetWidth(room)
    fs:SetText(L["BANNER_EARNED_SHORT"] .. earned .. "   |   " .. L["BANNER_SPENT_SHORT"] .. spent)
    if T.TextWidth(fs) + 2 * (coins and coins.w or (F.MONEY_ICON_SIZE or 12)) > room then
      fs:SetText(earned .. "   |   " .. spent)
    end
  end

  -- `height`: the Mail tab's window's, which takes the room it is given.
  function Ctx.PaintMini(sw, height)
    local win = sw and sw.Mini
    if not win then return end
    if win.mail then return MW.PaintMail(sw, win, height) end
    MW.Lay(sw, win)
    if win.own then MW.PaintOwn(win) else MW.PaintHost(win) end
    MW.PaintTabs(win)
    MW.PaintRows(win)
    MW.PaintBand(win, SAMPLE_SALE + MW.GIFT, SAMPLE_PRICE)
    MW.Look(win)
  end

  -- A look that draws the drawing in its own art lays it over what was
  -- painted, at the drawing's scale (the Blizzard style's PaintPreview); nil
  -- in every other look.
  function MW.Look(win)
    local skin = ns.Skin
    if skin and skin.PaintPreview then skin.PaintPreview(win, MW.K()) end
  end

  ---------------------------------------------------------
  -- The Mail tab's window
  --
  -- The same window -- its frame, its tabs, its list, the band and All
  -- mail, painted as above -- wearing the Mail tab's settings as well, live:
  -- under the tabs the Inbox segment, and Done beside it while read mail has
  -- a tab of its own, each with its count while Show mail counts is on; the
  -- list, its rows one line or two (Larger mail rows), their gold and slots
  -- in columns or packed (Row layout), the stack count and the quality mark
  -- on the icons and the mark by the names where those settings put them;
  -- the bar over the read mail, and the read mail under it, while read mail
  -- stays below the inbox;
  -- and under the list, in the order the blocks are arranged in, the totals
  -- band (Show totals), All mail and the category buttons (Show category
  -- buttons): the window's own set in its arrangement, a character group's
  -- among them, each greyed where it would collect nothing.
  --
  -- The mail is a sample box (MW.BOX), always the same: auction outcomes in
  -- their tones, gold from you in your class colour, and the read letter
  -- from a friend in hers. Everything that counts counts the box -- the
  -- segments, the bar, the buttons, the band -- so a setting that hides
  -- a block moves no number, as in the window. Every part is painted by the
  -- rows' own rules (the dot, the stripe, the sender, the icon's edge, its
  -- count and mark, the name's mark and the money's tones); where each
  -- stands is the drawing's, in proportion, the columns in their default
  -- order without the time left, which leaves the names some room at a
  -- third of the window's width.
  --
  -- The window is as tall as the room between the tile and the text
  -- (Layout), whatever is switched on or off. The list is its one elastic
  -- part, as in the window: it shows the rows that fit, from the top, the
  -- last one cut by the list's foot; while read mail is below the inbox, the
  -- list ends with the bar over it and one read mail under it, the bar as
  -- the window draws it (CollectTab, RV.PaintBar). A paint makes nothing:
  -- what counts the box is written once, and again only when the buttons
  -- change.
  ---------------------------------------------------------

  -- The sample box, newest first. `kind`: the auction outcome (nil: a
  -- letter); `me`: from you; `money`: the gold it holds; `price`: what a won
  -- auction cost; `item`: what it sold or holds (SAMPLE_ITEMS), named by a
  -- sale as its mail is and drawn with its own icon and mark where it is
  -- held; `n`: the first stack, on the icon; `items`: the stacks it holds,
  -- `total` the item's count in all of them. One stack each: the count a
  -- second stack adds to a name leaves it no room on a won auction's row.
  -- The won auctions, whose row holds the price and the slots too, are the
  -- shortest names; the sales, which keep the room of a mark before the
  -- name, the next; the expired and canceled ones have the most room.
  MW.BOX = {
    { kind = "sold", money = SAMPLE_SALE, item = 243582 },                                  -- Evercore
    { kind = "bought", price = SAMPLE_PRICE, n = 20, items = 1, total = 20, item = 236775 }, -- Azeroot, gold
    { me = true, money = MW.GIFT, read = true, subject = "PREVIEW_GIFT" },
    { kind = "sold", money = 864000, item = 238366 },                                       -- Lynxfish
    { kind = "expired", n = 5, items = 1, total = 5, item = 236770 },                       -- Sanguithorn, silver
    { kind = "bought", price = 271300, n = 10, items = 1, total = 10, read = true, item = 238366 },
    { kind = "sold", money = 4120000, read = true, item = 236775 },
    { kind = "canceled", n = 12, items = 1, total = 12, item = 236965 },                    -- Bright Linen, gold
    { kind = "sold", money = 10500000, item = 243582 },
    { kind = "bought", price = 1564000, n = 20, items = 1, total = 20, item = 243582 },      -- Evercore, gold
    { kind = "sold", money = 640000, read = true, item = 236775 },
    { kind = "sold", money = 2210000, item = 238366 },
    { kind = "bought", price = 89900, n = 5, items = 1, total = 5, item = 236774 },         -- Azeroot, silver
    { kind = "sold", money = 1560000, read = true, item = 243582 },
  }
  -- The arrangement the drawing's rows wear: every column it draws shown.
  MW.LAYOUT = { shown = { read = true, icon = true, sender = true, subject = true, money = true, slots = true } }
  -- Which arrangement's Gold choices a two-line drawing follows.
  MW.AS_LARGE = { arrangement = "large" }
  -- The rows' icons: a coin for gold, a letter, the item's own.
  MW.COIN, MW.LETTER = SAMPLE_COIN, 134327
  -- A row: its icon's least size (one line) and that of a two-line row,
  -- where it stands, where the dot's centre stands, and the gap between a
  -- two-line row's lines; a category button's real height; a segment's
  -- caption room each side; the read mail's delete mark; the outline's
  -- step out from what it rings.
  MW.ICON, MW.ICON_L, MW.ICON_X, MW.MDOT_X, MW.LINES_GAP = 14, 22, 10, 5, 2
  MW.SWEEP, MW.SEG_PAD, MW.DELETE, MW.RING = 26, 6, 9, 2
  -- The category buttons, three to a row; the built-in ones in the
  -- window's order.
  MW.GRID_COLUMNS = 3
  MW.BUILTIN = { "bought", "sold", "canceled", "expired", "other", "alts" }
  -- The atlases the read mail's delete mark is drawn from.
  MW.DELETE_ART = { "uitools-icon-close", "transmog-icon-remove", "common-icon-redx" }

  -- The read mark: the list's flat round dot and its soft shadow.
  function MW.Dot(row)
    local dot = row:CreateTexture(nil, "ARTWORK")
    dot:SetTexture(WHITE)
    dot:SetSize(MW.DOT, MW.DOT)
    if type(row.CreateMaskTexture) == "function" then
      local mask = row:CreateMaskTexture()
      mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
      mask:SetAllPoints(dot)
      dot:AddMaskTexture(mask)
    end
    row.Indicator = dot
    local R = ns.CollectTab and ns.CollectTab.RowRules
    if R and R.ShadeDot then R.ShadeDot(row) end
    return dot
  end

  -- A text of one line, never wrapped.
  function MW.Text(parent, role, justify)
    local fs = ns.Theme.CreateText(parent, role)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    if fs.SetMaxLines then fs:SetMaxLines(1) end
    return fs
  end

  -- `region` at `point` of `rel`, set again only when that moved.
  function MW.At(region, point, rel, x, y)
    if region.__mwP == point and region.__mwR == rel and region.__mwX == x and region.__mwY == y then return end
    region.__mwP, region.__mwR, region.__mwX, region.__mwY = point, rel, x, y
    region:ClearAllPoints()
    region:SetPoint(point, rel, point, x, y)
  end

  -- A mail row: the dot, the icon, the sender, the subject, the second line
  -- of a two-line row, the gold and the slots, and the delete mark the read
  -- mail carries.
  function MW.NewRow(parent)
    local T = ns.Theme
    local row = CreateFrame("Frame", nil, parent)
    MW.Dot(row):SetPoint("CENTER", row, "LEFT", MW.MDOT_X, 0)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.Icon:SetPoint("LEFT", row, "LEFT", MW.ICON_X, 0)
    row.Sender = MW.Text(row, "label")
    row.Subject = MW.Text(row, "value")
    row.Detail = MW.Text(row, "secondary")
    row.Money = MW.Text(row, "secondary", "RIGHT")
    row.Slots = MW.Text(row, "secondary", "RIGHT")
    local art = T.FirstAtlas and T.FirstAtlas(MW.DELETE_ART)
    if art then
      row.Delete = row:CreateTexture(nil, "ARTWORK")
      row.Delete:SetAtlas(art, false)
      row.Delete:SetSize(MW.DELETE, MW.DELETE)
    else
      row.Delete = MW.Text(row, "value")
      row.Delete:SetText("\195\151")
    end
    T.SetColor(row.Delete, "textSecondary")
    row.Delete:SetPoint("RIGHT", row, "RIGHT", -MW.ROW_END, 0)
    row.Delete:Hide()
    row:Hide()
    return row
  end

  -- The bar over the read mail: the window's own (CollectTab, RV.BuildBar),
  -- painted by the window's own code (RV.PaintBar) as the settings have it
  -- -- its words, its number, its colour, its type -- for a list that stands
  -- for the drawing's: one read mail, open, on the drawing's ground. It
  -- takes no pointer: the drawing is a picture.
  MW.barList = {
    _preview = true, _pvFolded = false, _readCount = 1, _barSignX = 5, _barDotW = MW.DOT,
    MailListArea = {
      GetBackdropColor = function()
        local P = MW.Own() and ns.Skin and ns.Skin.Palette
        local c = P and P.list or ns.Theme.Colors.surface
        return c[1], c[2], c[3]
      end,
    },
  }
  -- `island`: the Notch look's copy, the island (Core/DividerNotch.lua).
  function MW.NewDivider(parent, island)
    local CT = ns.CollectTab
    local d = CT and CT.BuildBar and CT.BuildBar(MW.barList, parent, island) or CreateFrame("Frame", nil, parent)
    d:EnableMouse(false)
    if d.Delete then d.Delete:EnableMouse(false) end
    -- Sized itself (MW.PaintDivider), not by the list it stands in.
    d.__wOf = nil
    d:Hide()
    return d
  end

  -- A category button: the Postbox style's block and caption, or under any
  -- other look the real button, which that look's skin paints.
  function MW.NewSweep(win)
    local T = ns.Theme
    local button
    if win.own then
      button = MW.Block(win)
      button.Text = T.CreateText(button, "bodySmall")
      button.Text:SetPoint("CENTER", button, "CENTER", 0, 0)
      -- The named font it wears, for MW.GridFont.
      button.__mwBase = T.NamedFont and T.NamedFont(button.Text:GetFontObject()) or nil
    else
      button = T.CreateButton(nil, win)
      button:EnableMouse(false)
      button:SetText(" ")
      button.Text = button:GetFontString()
    end
    button:Hide()
    return button
  end

  -- The Mail tab's parts of the window: the segments, the rows and the
  -- dividers in a frame that ends where the list's padding begins (a row the
  -- list's foot cuts is cut there, as the window's scroll cuts it), the
  -- category buttons -- the built-in six now, a group's when it first
  -- appears (MW.Sweeps) -- and the outline.
  function MW.BuildMail(win)
    local T = ns.Theme
    win.Segs = {}
    for i = 1, 2 do
      local plate = T.CreatePlate(win, "segment")
      plate:EnableMouse(false)
      if plate.Text then plate.Text:SetFontObject(T.FontObject("bodySmall")) end
      win.Segs[i] = plate
    end
    local clip = CreateFrame("Frame", nil, win.List)
    if clip.SetClipsChildren then clip:SetClipsChildren(true) end
    win.Clip = clip
    win.Rows = {}
    for i = 1, #MW.BOX do win.Rows[i] = MW.NewRow(clip) end
    -- Hairline's and Full row's copy at the list's foot (MW.PaintDivider),
    -- and under it the list's bottom padding in its fill, as the window's
    -- foot is.
    win.Divider = MW.NewDivider(clip)
    win.Divider.__pinned = true
    win.BarFoot = win.List:CreateTexture(nil, "ARTWORK")
    win.BarFoot:SetColorTexture(0, 0, 0, 0)
    win.BarFoot:SetPoint("TOPLEFT", clip, "BOTTOMLEFT", 0, 0)
    win.BarFoot:SetPoint("TOPRIGHT", clip, "BOTTOMRIGHT", 0, 0)
    win.BarFoot:Hide()
    win.Island = MW.NewDivider(clip, true)
    win.Grid = CreateFrame("Frame", nil, win)
    win.Sweeps, win.gridCols = {}, {}
    for i = 1, #MW.BUILTIN do win.Sweeps[MW.BUILTIN[i]] = MW.NewSweep(win) end
    local ring = CreateFrame("Frame", nil, win)
    ring:SetFrameLevel(win:GetFrameLevel() + 30)
    ring.Edges = MW.Edges(ring, "OVERLAY", 7)
    MW.LayEdges(ring.Edges, ring, 1)
    ring:Hide()
    win.Ring = ring
  end

  -- What the box counts, made once: the sums the band shows, what each
  -- built-in button would collect, and the texts that count it -- the
  -- segments' in each read-mail mode, Done's and All mail's.
  function MW.Counts()
    local c = S.boxCounts
    if c then return c end
    c = { gained = 0, paid = 0, all = 0 }
    for i = 1, #MW.BOX do
      local m = MW.BOX[i]
      c.gained = c.gained + (m.money or 0)
      c.paid = c.paid + (m.price or 0)
      -- Every one of them is still to collect: no C.O.D. among them, and
      -- the read ones hold gold.
      c.all = c.all + 1
      local id = m.kind or (m.me and "alts") or "other"
      c[id] = (c[id] or 0) + 1
    end
    local n = #MW.BOX
    local inbox = L["VIEW_INBOX"]
    -- Inbox counts the whole box, the read mail under its divider with it,
    -- unless Done has the read mail.
    c.inbox = { fold = inbox .. " (" .. (n + 1) .. ")", tab = inbox .. " (" .. n .. ")", delete = inbox .. " (" .. n .. ")" }
    c.done = L["VIEW_DONE"] .. " (1)"
    c.allText = L["CAT_ALL"] .. " (" .. c.all .. ")"
    S.boxCounts = c
    return c
  end

  -- The category buttons the window shows, in its order: the built-in six
  -- as the player arranged them (CollectTab.ReconcileGrid, the window's own
  -- rule), the hidden ones left out; each with its caption, with and
  -- without its count, and what it would collect of the box. Read
  -- again when the panel opens and when the groups' window closes, and only
  -- then if the arrangement or the groups moved; nothing is made otherwise.
  function MW.Grid()
    local g = S.mailGrid
    if not g then
      g = { ids = {}, plain = {}, counted = {}, counts = {}, available = {}, n = 0 }
      S.mailGrid = g
    end
    local UI = ns.MailboxUI
    local CT = ns.CollectTab
    local CG = ns.CharacterGroups
    -- The arrangement as it is saved (MailboxUI.SetGridLayout): one string,
    -- read without making anything. Its table is asked for only when that
    -- or the groups moved.
    local Store = ns.Store
    local text = Store and type(Store.Get) == "function" and Store.Get("profile.gridLayout") or nil
    local list = CG and type(CG.List) == "function" and CG.List() or nil
    local groups = type(list) == "table" and #list or 0
    if g.built and not S.gridStale and g.text == text and g.list == list and g.groups == groups then return g end
    S.gridStale = false
    g.built, g.text, g.list, g.groups = true, text, list, groups
    local stored = UI and type(UI.GetGridLayout) == "function" and UI.GetGridLayout() or nil
    local c = MW.Counts()
    local available, labels = g.available, ns.CATEGORY_LABELS or {}
    for i = #available, 1, -1 do available[i] = nil end
    for i = 1, #MW.BUILTIN do available[i] = MW.BUILTIN[i] end
    -- Only the built-in buttons: the drawing never draws the player's own
    -- Character Groups (their names cut short in a third of a small row
    -- read as noise), and holds at most two rows of buttons, so it is one
    -- height whatever the player has made (MW.MailHeights).
    local entries
    if CT and type(CT.ReconcileGrid) == "function" then
      entries = CT.ReconcileGrid(stored, available, CG ~= nil, CG and CG.Exists or nil)
    end
    local most = 2 * MW.GRID_COLUMNS
    local n = 0
    for i = 1, (entries and #entries or #available) do
      local entry = entries and entries[i]
      local id = entries and entry and entry.id or available[i]
      if n < most and (not entries or (entry and entry.shown)) and tostring(id):sub(1, 6) ~= "group:" then
        n = n + 1
        local label = labels[id] or id
        local count = c[id] or 0
        g.ids[n], g.counts[n], g.plain[n] = id, count, label
        g.counted[n] = count > 0 and (label .. " (" .. count .. ")") or label
      end
    end
    for i = #g.ids, n + 1, -1 do g.ids[i], g.counts[i], g.plain[i], g.counted[i] = nil, nil, nil, nil end
    g.n = n
    return g
  end

  -- Rows of category buttons, `n` of them three to a row.
  function MW.GridRows(n)
    return math.ceil((n or 0) / MW.GRID_COLUMNS)
  end

  -- The Mail tab's window's heights beyond the window's own (MW.Heights),
  -- into MW.h: the segments and the gap under them; a one-line row as tall
  -- as its icon needs, a two-line row as its two lines; a category button,
  -- in its look's own font; the grid; and everything over the list.
  function MW.MailHeights()
    local h, TM, S_ = MW.h, ns.Theme.Metrics, MW.Scaled
    MW.Heights()
    local caption = MW.Line("bodySmall")
    local line = math.max(MW.Line("label"), MW.Line("value"))
    h.seg = math.max(S_(TM.segmentHeight), caption + MW.CONTROL_AIR)
    h.segGap = S_(TM.gap)
    h.iconC = math.max(MW.ICON, line + 2)
    h.rowC = math.max(h.row, h.iconC + 2)
    h.text2 = line + MW.LINES_GAP + MW.Line("secondary")
    h.iconL = math.max(MW.ICON_L, h.text2)
    h.rowL = math.max(S_(TM.rowHeight), h.iconL + 4)
    h.sweep = math.max(S_(MW.SWEEP), (MW.Own() and caption or MW.Line("tab")) + MW.CONTROL_AIR)
    local rows = MW.GridRows(MW.Grid().n)
    h.grid = rows > 0 and (rows * h.sweep + (rows - 1) * h.gap) or 0
    h.over = h.strip + h.titleGap + h.tab + h.underTabs + h.seg + h.segGap
  end

  -- The least the Mail tab's window can be: everything over the list, the
  -- list showing three two-line rows (room for the bar and one read mail
  -- under it too), and every block under it shown. No world round it
  -- (Ctx.Mini).
  function MW.MailMin()
    local h = MW.h
    MW.MailHeights()
    local list = 2 * h.pad + 3 * h.rowL + 2 * h.rowGap
    local stack = h.band + h.gap + h.button + ((h.grid > 0) and (h.gap + h.grid) or 0)
    return h.over + list + h.gap + stack + h.bottom
  end

  -- For Ctx.Height and the tab's drawing: the height Layout gave the
  -- window, never less than its least.
  function Ctx.MailMiniHeight()
    local least = MW.MailMin()
    local given = S.mailMiniH or 0
    return given > least and given or least
  end

  -- What the Mail tab needs of the inspector: the caption, the window at
  -- its least and the text zone `textH` under it (Layout).
  function Ctx.MailNeed(textH)
    return CTX_TOP + Ctx.PreviewRoom() + MW.MailMin() + 10 + (textH or SAY_MIN)
  end

  -- The window's height in an inspector `bodyH` tall: all the room between
  -- the caption and the text zone.
  function Ctx.MailFill(bodyH, textH)
    S.mailMiniH = math.floor(bodyH - CTX_TOP - Ctx.PreviewRoom() - 10 - (textH or SAY_MIN))
  end

  -- The settings the window shows, read once per paint.
  function MW.Read(st)
    local UI = ns.MailboxUI
    local get = UI and UI.GetOption
    st.compact = not get or get("compactRows") and true or false
    st.totals = not get or get("showTotals") and true or false
    st.grid = get and get("showCategoryButtons") and true or false
    -- Counts always show (the switch for them is retired).
    st.counts = true
    st.mode = UI and type(UI.GetReadMode) == "function" and UI.GetReadMode() or "fold"
    st.packed = UI and type(UI.GetRowPacking) == "function" and UI.GetRowPacking() == "packed" or false
    local order = UI and type(UI.GetStackOrder) == "function" and UI.GetStackOrder() or nil
    st.order = type(order) == "table" and order or MW.STACK
    return st
  end
  MW.STACK = { "band", "all", "grid" }
  MW.st = {}

  -- The segments, the list, and the blocks under it in their order, the
  -- window `height` tall; -> the list's inner height.
  function MW.MailLay(sw, win, height, st)
    local h = MW.h
    sw:SetHeight(height)
    local inner = CTX_W - 2 * h.side
    win.inner = inner
    local y = MW.LayTabs(win, inner)
    -- The segments: Inbox, and Done while read mail has a tab of its own,
    -- each as wide as the wider caption needs, from the left.
    local segs = win.Segs
    local two = st.mode == "tab"
    local c = MW.Counts()
    segs[1].caption = st.counts and c.inbox[st.mode] or L["VIEW_INBOX"]
    segs[2].caption = st.counts and c.done or L["VIEW_DONE"]
    local width, snug = 0, MW.Scaled(ns.Theme.Metrics.space.snug)
    for i = 1, two and 2 or 1 do
      local fs = segs[i].Text
      fs:SetText(segs[i].caption)
      width = math.max(width, TextW(fs))
    end
    width = math.min(width + 2 * MW.SEG_PAD, math.floor((inner - snug) / 2))
    for i = 1, 2 do
      local plate = segs[i]
      plate:SetShown(i == 1 or two)
      MW.At(plate, "TOPLEFT", win, h.side + (i - 1) * (width + snug), -y)
      plate:SetSize(width, h.seg)
      plate.w = width
    end
    y = y + h.seg + h.segGap
    -- The blocks under the list: All mail, and what each setting shows of
    -- the others.
    local showGrid = st.grid and h.grid > 0
    local stack = h.button
    if st.totals then stack = stack + h.gap + h.band end
    if showGrid then stack = stack + h.gap + h.grid end
    local listH = height - y - h.gap - stack - h.bottom
    local list = win.List
    MW.At(list, "TOPLEFT", win, h.side, -y)
    list:SetPoint("TOPRIGHT", win, "TOPRIGHT", -h.side, -y)
    list:SetHeight(listH)
    local clip = win.Clip
    clip:ClearAllPoints()
    clip:SetPoint("TOPLEFT", list, "TOPLEFT", h.pad, -h.pad)
    clip:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -h.pad, h.pad)
    y = y + listH + h.gap
    win.Band:SetShown(st.totals)
    win.Grid:SetShown(showGrid)
    local order = st.order
    for i = 1, #order do
      local id = order[i]
      local frame, tall = nil, 0
      if id == "band" and st.totals then
        frame, tall = win.Band, h.band
      elseif id == "all" then
        frame, tall = win.Button, h.button
      elseif id == "grid" and showGrid then
        frame, tall = win.Grid, h.grid
      end
      if frame then
        MW.At(frame, "TOPLEFT", win, h.side, -y)
        frame:SetPoint("TOPRIGHT", win, "TOPRIGHT", -h.side, -y)
        frame:SetHeight(tall)
        y = y + tall + h.gap
      end
    end
    win.rowW = inner - 2 * h.pad
    return listH - 2 * h.pad
  end

  -- A sender in a class's colour: a friend whose class is known.
  function MW.PaintClass(fs, token)
    local CS = ns.ContactService
    local r, g, b
    if token and CS and type(CS.ClassColour) == "function" then r, g, b = CS.ClassColour(token) end
    if r then ns.Theme.SetTextRGB(fs, r, g, b) end
  end

  -- A row's words and figures for mail `m`, by the rows' rules, and their
  -- widths, which the list's columns are measured from: the sender (an
  -- auction outcome in its tone, you or a friend in a class colour), the
  -- gold in its tone and the slots, briefly on a one-line row.
  function MW.RowTexts(row, m, two)
    local T = ns.Theme
    local R = ns.CollectTab and ns.CollectTab.RowRules
    local fs = row.Sender
    if m.kind then
      MW.PaintOutcome(fs, m.kind)
    elseif m.me then
      MW.PaintMe(fs)
    else
      fs:SetText(m.from)
      if R and R.PaintSender then R.PaintSender(fs, m.from, nil, T.ROW) end
      MW.PaintClass(fs, m.class)
    end
    row.senderText, row.senderW = fs:GetText() or "", TextW(fs)
    local money, kind
    -- With coins where the rows' arrangement chose them (CollectTab's
    -- RV.RowCoins), measured with them (RV.CoinW).
    local coins = R and R.RowCoins and R.RowCoins(two and MW.AS_LARGE or MW.LAYOUT, row.Money) or nil
    if R and R.MoneyText then money, kind = R.MoneyText(false, m.money or 0, 0, m.price, not two, nil, coins, T.ROW) end
    if money and R.MoneyShown and not R.MoneyShown(kind, MW.LAYOUT) then money = nil end
    local slots
    if (m.items or 0) > 0 then
      slots = T.Colorize("textSecondary", (R and R.SlotsText) and R.SlotsText(m.items, not two)
        or ns.Plural("COUNT_SLOTS", m.items), T.ROW)
    end
    row.moneyText, row.slotsText, row.moneyW, row.slotsW = money, slots, 0, 0
    if money then
      row.Money:SetText(money)
      row.moneyW = TextW(row.Money) + (R.CoinW and R.CoinW(money) or 0)
    end
    if slots then
      row.Slots:SetText(slots)
      row.slotsW = TextW(row.Slots)
    end
  end

  -- The `k`th mail's subject: its item's `name` with its count, as an
  -- auction's subject has it -- made when the name is first known, and
  -- kept, in one table made once.
  function MW.Subject(k, m, name)
    local t = S.boxSubjects
    if not t then
      t = { names = {} }
      S.boxSubjects = t
    end
    if t.names[k] ~= name then
      t.names[k] = name
      local total = m.total or 0
      -- No count before the name: the item is still loading.
      t[k] = (total > 1 and name ~= "") and (name .. " (" .. total .. ")") or name
    end
    return t[k]
  end

  -- An item's icon, by the client's own table, which needs nothing loaded.
  function MW.Icon(id)
    id = SampleID(id)
    local icon = C_Item and type(C_Item.GetItemIconByID) == "function" and C_Item.GetItemIconByID(id) or nil
    return icon or 134400
  end

  -- Where a row stands and what it shows, by the list's columns in `fit`:
  -- the icon (the item's, a coin, a letter) with its count and its mark,
  -- the name's mark, the sender in its column, the subject in the room
  -- left; on a one-line row the gold and the slots each in its column
  -- (Columns) or closed up to the row's end (Packed), the subject running
  -- on through a column its mail leaves empty, as the window's rows do; on
  -- a two-line row the figures on the second line. `k`: its place in the
  -- list; `done`, the read mail, which carries the delete mark.
  function MW.PlaceRow(win, row, m, k, two, fit, done, y)
    local T = ns.Theme
    local R = ns.CollectTab and ns.CollectTab.RowRules
    local h = MW.h
    local rowH, size, gap = fit.rowH, two and h.iconL or h.iconC, MW.MGAP
    T.StyleMailRow(row, k, false)
    -- The read mail is told by its dot and its delete mark. The window
    -- also steps its row back with the row's alpha; the drawing does not:
    -- the options are read at full contrast, and faded, a friend's class
    -- color reads under 4.5:1 on the list.
    row:SetSize(win.rowW, rowH)
    MW.At(row, "TOPLEFT", win.Clip, 0, -(y or (k - 1) * (rowH + h.rowGap)))
    -- A look's own row ground and inks, as on the window (MW.PaintRows).
    if T.RowGround then T.RowGround(row, k, h.rowGap) end
    if R and R.PaintDot then R.PaintDot(row.Indicator, m.read, false, T.ROW)
    else T.SetColor(row.Indicator, m.read and "read" or "unread") end
    if row.iconSize ~= size then
      row.iconSize = size
      row.Icon:SetSize(size, size)
    end
    -- What it holds wears its own icon and mark; a sale, the coin, and
    -- names what it sold.
    local item = (m.items or 0) > 0
    local name, link
    if m.item then name, link = SampleItem(m.item) end
    row.Icon:SetTexture(item and MW.Icon(m.item) or (m.kind and MW.COIN) or MW.LETTER)
    local mark = item and R and R.QualityMark and R.QualityMark(link) or nil
    local subject
    if m.subject then
      subject = L[m.subject]
    else
      subject = MW.Subject(k, m, name or "")
      if item and m.items <= 1 and R and R.SaysCount and R.SaysCount(m.n, MW.LAYOUT) then
        subject = R.DropCount(subject, m.total)
      end
      if mark and R and R.MarkOnName and R.MarkOnName() then subject = R.WithMark(subject, mark) end
    end
    if R then
      if R.PaintQuality then R.PaintQuality(row, mark, MW.LAYOUT) end
      if R.PaintNameMark then R.PaintNameMark(row, mark, row, row.Subject) end
      if R.PaintCount then R.PaintCount(row, m.n or 0, m.items or 0, MW.LAYOUT) end
    end
    row.Delete:SetShown(done and true or false)
    local x0 = MW.ICON_X + size + gap
    local edge = MW.ROW_END + (done and (MW.DELETE + gap) or 0)
    local top = two and -math.floor((rowH - h.text2) / 2) or 0
    local money, slots = row.Money, row.Slots
    if two then
      money:Hide()
      slots:Hide()
      local a, b = row.moneyText, row.slotsText
      local line = (a and b) and (a .. MW.JOIN .. b) or a or b or ""
      MW.At(row.Detail, "BOTTOMLEFT", row, x0, -top)
      T.FitText(row.Detail, win.rowW - edge - x0, line)
      row.Detail:SetShown(line ~= "")
    else
      row.Detail:Hide()
      local off = MW.ROW_END
      if done then
        money:Hide()
        slots:Hide()
      elseif fit.packed then
        -- Each row its own: what it has, closed up to its end.
        if row.slotsText then
          MW.At(slots, "RIGHT", row, -off, 0)
          T.FitText(slots, row.slotsW, row.slotsText)
          off = off + row.slotsW + gap
        end
        if row.moneyText then
          MW.At(money, "RIGHT", row, -off, 0)
          T.FitText(money, row.moneyW, row.moneyText)
          off = off + row.moneyW + gap
        end
        edge = off
      else
        -- Every figure in its column; the subject runs on through the
        -- columns this mail leaves empty, up to the first it has.
        local slotsOff = off
        local moneyOff = off + ((fit.slotsW > 0) and (fit.slotsW + gap) or 0)
        if row.slotsText then
          MW.At(slots, "RIGHT", row, -slotsOff, 0)
          T.FitText(slots, fit.slotsW, row.slotsText)
          edge = slotsOff + fit.slotsW + gap
        end
        if row.moneyText then
          MW.At(money, "RIGHT", row, -moneyOff, 0)
          T.FitText(money, fit.moneyW, row.moneyText)
          edge = moneyOff + fit.moneyW + gap
        end
      end
      money:SetShown(row.moneyText ~= nil and not done)
      slots:SetShown(row.slotsText ~= nil and not done)
    end
    -- The sender in the sender's column (PaintList). One wider than it --
    -- yours, a friend's -- stands whole and this row's subject starts after
    -- it, the room coming from this row's subject alone, up to the
    -- column's own ceiling taken over this row's figures: MW.SUBJECT left
    -- before them, the mark before the name not counted, as in the column.
    local senderW = fit.senderW
    if row.senderW + 2 > senderW then
      local most = win.rowW - edge - x0 - gap - MW.SUBJECT
      senderW = math.max(senderW, math.min(row.senderW + 2, most))
    end
    local subX = x0 + senderW + gap + fit.markW
    MW.At(row.Sender, two and "TOPLEFT" or "LEFT", row, x0, top)
    T.FitText(row.Sender, senderW, row.senderText)
    MW.At(row.Subject, two and "TOPLEFT" or "LEFT", row, subX, top)
    -- Where the figures begin, and the subject's room, for the outlines.
    if not done and edge > fit.figures then fit.figures = edge end
    local run = math.max(1, win.rowW - edge - subX)
    row.run = run
    if R and R.FitSubject then
      R.FitSubject(row, row.Subject, run, subject, row)
    else
      T.FitText(row.Subject, run, subject)
    end
    row:Show()
  end
  -- The second line's figures, apart as the window's two-line row has them;
  -- the gap between a row's columns; the least room the subject keeps.
  MW.JOIN, MW.MGAP, MW.SUBJECT = "  |  ", 4, 16

  -- The bar `barH` tall at the list's foot over the rows, as the window
  -- shows it while the bar's place is below the view (MW.barList): its copy
  -- at the foot, Hairline's strip or Full row at a row's height, with its
  -- "+", its fill and faint top edge, its fold sign on the rows' dots and
  -- its words where their icons start; and under it the list's bottom
  -- padding in its fill, as the window's foot is, part of the bar.
  function MW.PaintDivider(win, st, y, barH)
    local d = win.Divider
    local P = ns.CollectTab and ns.CollectTab.BarParts
    d:SetSize(win.rowW, barH)
    MW.At(d, "TOPLEFT", win.Clip, 0, -y)
    d:SetFrameLevel(win.Clip:GetFrameLevel() + 3)
    MW.barList._barSignX, MW.barList._barIconX = MW.MDOT_X, MW.ICON_X
    d.__barH, d.__footH = barH, MW.h.pad
    local foot = win.BarFoot
    if P then
      P.Paint(MW.barList, d, st.compact)
      if d.Delete then d.Delete:EnableMouse(false) end
      foot:SetHeight(MW.h.pad)
      foot:SetColorTexture(d.__r or 0, d.__g or 0, d.__b or 0, P.groundA or 0.95)
      foot:Show()
    end
    d:Show()
  end

  -- The island at the list's foot as the window has it at rest (the Island
  -- look, Core/DividerNotch.lua): closed, in its room of the bar's slot,
  -- `y` down the list, over its shadow on the rows that pass under it.
  function MW.PaintIsland(win, st, y, barH)
    local d = win.Island
    local P = ns.CollectTab and ns.CollectTab.BarParts
    local DN = ns.DividerNotch
    d:SetSize(win.rowW, barH)
    MW.At(d, "TOPLEFT", win.Clip, 0, -y)
    MW.barList._barSignX = MW.MDOT_X
    if DN and d.Isle then DN.Levels(d, win.Clip:GetFrameLevel() + 3) end
    if P and DN and d.Isle then
      P.Paint(MW.barList, d, st.compact)
      DN.Apply(d, 0, DN.FADE_K)
      d.Delete:EnableMouse(false)
    end
    d:Show()
  end

  -- The list: the rows that fit, from the top (the last cut by the list's
  -- foot); while read mail stays below the inbox, the bar over them at the
  -- foot as the window has it while the bar's place is below the view: the
  -- island in the Island look, the copy at the foot in Hairline and Full
  -- row. The drawing shows the bar, not the read mail under it: the
  -- window's Test mail and Arrange show that. The list's columns -- the
  -- sender's (its auctions'), the gold's, the slots' -- are as wide as the
  -- widest of the rows shown, as the window's are over its whole list.
  MW.fit = { markW = 0, senderW = 0 }
  function MW.PaintList(win, st, inner)
    local h = MW.h
    local fit = MW.fit
    local two = not st.compact
    local rowH = two and h.rowL or h.rowC
    local stride = rowH + h.rowGap
    local n = #MW.BOX
    local fold = st.mode == "fold"
    -- The bar: its height in the window, at the drawing's scale, never
    -- shorter than its words need; Hairline its own, measured from its
    -- words' font (drawn at their size here too); Full row a row's, as in
    -- the window.
    local CT = ns.CollectTab
    local P = CT and CT.BarParts
    local look = P and P.Look and P.Look() or "notch"
    local notch = look == "notch"
    if P and P.LineReady and not notch then P.LineReady(win.Divider, look, st.compact) end
    local band = P and P.BarHeight(st.compact) or 18
    local barH = math.max(MW.Scaled(band), MW.Line("secondary") + 4)
    if look == "hairline" then barH = band elseif look == "full" then barH = rowH end
    local island = fold and notch and win.Island ~= nil
    local shown = math.min(n, math.ceil((inner + h.rowGap) / stride))
    local R = ns.CollectTab and ns.CollectTab.RowRules
    fit.markW = (R and R.NameMarkRoom) and R.NameMarkRoom() or 0
    fit.rowH, fit.packed, fit.figures = rowH, st.packed, 0
    -- The columns, from the rows drawn.
    local rows = win.Rows
    local senderW, auctionW, moneyW, slotsW = 0, 0, 0, 0
    for k = 1, shown do
      local row = rows[k]
      local m = MW.BOX[k]
      MW.RowTexts(row, m, two)
      senderW = math.max(senderW, row.senderW)
      if m.kind then auctionW = math.max(auctionW, row.senderW) end
      moneyW = math.max(moneyW, row.moneyW)
      slotsW = math.max(slotsW, row.slotsW)
    end
    fit.moneyW, fit.slotsW = math.ceil(moneyW), math.ceil(slotsW)
    -- The sender's column is as wide as the widest auction's sender (every
    -- sender's, where no auction is in view), unless that leaves the
    -- subject less than MW.SUBJECT, the room for a letter or two and the
    -- cut: the senders -- the auction house in each outcome's tone, the
    -- class colours -- are what the drawing shows of a row, and the
    -- subject, a sample item's name, gives way to them first. A
    -- wider sender -- yours, a friend's -- takes its room from its own
    -- row's subject alone (PlaceRow). The mark before the name takes its
    -- room from the subject's, as in the window: the sender's column stays
    -- where it is.
    local line = win.rowW - MW.ICON_X - (two and h.iconL or h.iconC) - MW.MGAP - MW.ROW_END
    if not two then
      if fit.moneyW > 0 then line = line - fit.moneyW - MW.MGAP end
      if fit.slotsW > 0 then line = line - fit.slotsW - MW.MGAP end
    end
    if auctionW > 0 then senderW = auctionW end
    fit.senderW = math.max(1, math.min(math.ceil(senderW) + 2, line - MW.MGAP - MW.SUBJECT))
    for k = 1, n do
      if k <= shown then MW.PlaceRow(win, rows[k], MW.BOX[k], k, two, fit, false) else rows[k]:Hide() end
    end
    -- The last row the list shows whole, for the outlines.
    fit.last = math.min(shown, math.floor((inner + h.rowGap) / stride))
    if island then
      -- The room is the bar's slot, a unit over and under the island.
      local room = barH + 2
      fit.last = math.min(shown, math.floor((inner - room + h.rowGap) / stride))
      MW.PaintIsland(win, st, inner - room + 1, barH)
      win.Divider:Hide()
      win.BarFoot:Hide()
    elseif fold then
      -- The copy at the foot stands on the list's foot, over the rows.
      win.Island:Hide()
      fit.last = math.min(shown, math.floor((inner - barH + h.rowGap) / stride))
      MW.PaintDivider(win, st, inner - barH, barH)
    else
      win.Divider:Hide()
      win.BarFoot:Hide()
      win.Island:Hide()
    end
    fit.letter = fold
  end

  -- A category button's caption colour under the Postbox style: the
  -- window's buttons' own, or the game's grey where it would collect
  -- nothing, made right for the button it stands on.
  function MW.ButtonRGB(off)
    local skin = ns.Skin
    if not off and skin and skin.ButtonTextRGB then return skin.ButtonTextRGB() end
    local base = _G.GameFontDisable
    local r, g, b = 0.5, 0.5, 0.5
    if base and type(base.GetTextColor) == "function" then
      local br, bg, bb = base:GetTextColor()
      if type(br) == "number" then r, g, b = br, bg, bb end
    end
    local T = ns.Theme
    if T.ButtonInk then return T.ButtonInk(r, g, b) end
    return r, g, b
  end

  -- The font a category button's caption wears at its own size: the
  -- block's text role under the Postbox style, else the button's font for
  -- its state. A named object, never one read off the caption.
  function MW.GridFont(b, own, on)
    local T = ns.Theme
    local object
    if own then
      object = b.__mwBase or T.FontObject("bodySmall")
    elseif not on and b.GetDisabledFontObject and b:GetDisabledFontObject() then
      object = b:GetDisabledFontObject()
    else
      object = b.GetNormalFontObject and b:GetNormalFontObject() or nil
    end
    return T.NamedFont and T.NamedFont(object) or nil
  end

  -- The least size the drawing's category captions step down to; past it
  -- a caption is shortened (MW.Caption).
  MW.GRID_MIN = 8

  -- The category buttons, three to a row across the grid, in the window's
  -- order, each greyed where it would collect nothing of the box.
  -- The drawing's buttons are a third of the window's, its text the
  -- window's own size, so a caption the window shows whole may not fit its
  -- button here (a long label, a count, a larger Text size). The grid's
  -- captions then step down together, to the size the widest one needs, as
  -- one size for the grid; one that fits keeps its own. The drawing only.
  function MW.PaintGrid(win, st)
    local sweeps = win.Sweeps
    for _, b in pairs(sweeps) do b.used = false end
    if win.Grid:IsShown() then
      local T = ns.Theme
      local h = MW.h
      local g = MW.Grid()
      local P = win.own and ns.Skin and ns.Skin.Palette
      local cols = T.ColumnEdges(win.inner, MW.GRID_COLUMNS, h.gap, win.gridCols)
      local widest, natural = 0, nil
      for k = 1, g.n do
        local id = g.ids[k]
        local b = sweeps[id]
        if not b then
          b = MW.NewSweep(win)
          sweeps[id] = b
          local skin = ns.Skin
          if not win.own and skin and type(skin.Refresh) == "function" then pcall(skin.Refresh, win) end
        end
        local line = math.floor((k - 1) / MW.GRID_COLUMNS)
        local col = cols[k - line * MW.GRID_COLUMNS]
        MW.At(b, "TOPLEFT", win.Grid, col.left, -line * (h.sweep + h.gap))
        b:SetSize(col.width, h.sweep)
        local on = g.counts[k] > 0
        -- Its caption in its own font first, as the window has it: put
        -- back where a step down below gave it a size of its own.
        local font = b.Text and MW.GridFont(b, win.own, on)
        b.__mwFont = font
        if font and b.__mwSized then
          b.Text:SetFontObject(font)
          b.__mwSized = nil
        end
        if P then
          MW.PaintBlock(b, P.button, P.buttonEdge)
          T.SetTextRGB(b.Text, MW.ButtonRGB(not on))
        else
          b:SetEnabled(on)
        end
        if b.Text then
          local text = st.counts and g.counted[k] or g.plain[k]
          b.__mwText, b.__mwW = text, col.width
          b.Text:SetText(text)
          local room = math.max(1, col.width - 6)
          local ratio = (T.TextWidth(b.Text) or 0) / room
          if ratio > widest then widest = ratio end
          if font and not natural then
            local _, size = font:GetFont()
            natural = tonumber(size)
          end
        end
        b.used = true
        b:Show()
      end
      -- One size for the grid where the widest caption needs a smaller one.
      local size = (widest > 1 and natural) and math.max(MW.GRID_MIN, math.floor(natural / widest)) or nil
      for _, b in pairs(sweeps) do
        if b.used and b.Text then
          local font = b.__mwFont
          if size and font then
            local path, _, flags = font:GetFont()
            if type(path) == "string" and path ~= "" then
              b.Text:SetFont(path, size, flags or "")
              b.__mwSized = true
            end
          end
          MW.Caption(b.Text, b.__mwW, b.__mwText)
        end
      end
    end
    for _, b in pairs(sweeps) do
      if not b.used then b:Hide() end
    end
  end

  -- What the setting pointed at changes in the window, ringed in the
  -- accent: the Mail tab, the segments, the rows, the gold and slots'
  -- columns, the icons, the first item's icon or its name, the read mail
  -- (its divider and itself, or Done), the band or the buttons. Nothing
  -- where the setting changes nothing shown (Row layout on two-line rows,
  -- a block switched off). Pointed at from the rows (Pages.mail, `part`).
  MW.ringAt = {}
  function MW.RingTarget(win, part, st)
    local t = MW.ringAt
    local fit = MW.fit
    local rows = win.Rows
    local r = MW.RING
    t.a, t.b, t.ax, t.ay, t.bx, t.by, t.ap, t.bp = nil, nil, -r, r, r, -r, "TOPLEFT", "BOTTOMRIGHT"
    if part == "tab" then
      t.a, t.b = win.Tabs[1], win.Tabs[1]
    elseif part == "segs" then
      t.a, t.b = win.Segs[1], (st.mode == "tab") and win.Segs[2] or win.Segs[1]
    elseif part == "read" then
      if st.mode == "tab" then
        t.a, t.b = win.Segs[2], win.Segs[2]
      elseif st.mode == "fold" then
        -- The bar at the list's foot stands for the read mail below it:
        -- the island, or Hairline's and Full row's copy there.
        local bar = win.Island:IsShown() and win.Island or win.Divider
        t.a, t.b = bar, bar
      end
    elseif part == "divider" then
      if st.mode == "fold" then
        local bar = win.Island:IsShown() and win.Island or win.Divider
        t.a, t.b = bar, bar
      end
    elseif part == "rows" then
      t.a, t.b = win.List, win.List
    elseif part == "figures" then
      if st.compact and (fit.last or 0) > 0 then
        t.a, t.b, t.ap, t.ax = rows[1], rows[fit.last], "TOPRIGHT", -(fit.figures - MW.MGAP) - r
        t.bx = -MW.ROW_END + r
      end
    elseif part == "icons" then
      if (fit.last or 0) > 0 then t.a, t.b = rows[1].Icon, rows[fit.last].Icon end
    elseif part == "mark" or part == "name" then
      -- The first mail holding the item: the box's second.
      local row = rows[2]
      if (fit.last or 0) >= 2 then
        if part == "mark" then
          t.a, t.b = row.Icon, row.Icon
        else
          -- The name and its marks: the mark before it, and the room it
          -- runs in, the mark after it at its end.
          t.a, t.b, t.ax, t.bp, t.bx = row.Subject, row.Subject, -fit.markW - r, "BOTTOMLEFT", (row.run or 0) + r
        end
      end
    elseif part == "band" then
      if win.Band:IsShown() then t.a, t.b = win.Band, win.Band end
    elseif part == "grid" then
      if win.Grid:IsShown() then t.a, t.b = win.Grid, win.Grid end
    end
    return t
  end

  function MW.PaintRing(win, st)
    local ring = win.Ring
    if not ring then return end
    -- Only while the pointer is on the setting's row (Insp.Unlit).
    local entry = S.lit
    local t = MW.RingTarget(win, entry and entry.part or nil, st or MW.st)
    if not t.a then
      ring:Hide()
      return
    end
    local r, g, b = ns.Theme.GetAccent()
    local e = ring.Edges
    for i = 1, 4 do e[i]:SetColorTexture(r, g, b, 0.9) end
    ring:ClearAllPoints()
    ring:SetPoint("TOPLEFT", t.a, t.ap, t.ax, t.ay)
    ring:SetPoint("BOTTOMRIGHT", t.b, t.bp, t.bx, t.by)
    ring:Show()
  end

  -- The Mail tab's window, `height` tall (never less than its least).
  function MW.PaintMail(sw, win, height)
    MW.MailHeights()
    local least = MW.MailMin()
    if not height or height < least then height = least end
    local st = MW.Read(MW.st)
    local inner = MW.MailLay(sw, win, height, st)
    if win.own then MW.PaintOwn(win) else MW.PaintHost(win) end
    MW.PaintTabs(win)
    local T = ns.Theme
    for i = 1, 2 do
      local plate = win.Segs[i]
      if plate:IsShown() then
        MW.Caption(plate.Text, plate.w, plate.caption)
        T.SetPlateSelected(plate, i == 1)
      end
    end
    MW.PaintList(win, st, inner)
    local c = MW.Counts()
    MW.PaintBand(win, c.gained, c.paid)
    local all = st.counts and c.allText or L["CAT_ALL"]
    local fs = win.Button.Text or win.Button:GetFontString()
    if fs then MW.Caption(fs, win.inner, all) end
    MW.PaintGrid(win, st)
    MW.Look(win)
    MW.PaintRing(win, st)
  end


  -- The accent row's reading, under its description: the ratios the tones
  -- read at, whether the guard moved them, and a semantic colour it sits
  -- close to. One text, measured once at its longest.
  local NEAR = { warning = "OPT_NEAR_WARNING", positive = "OPT_NEAR_POSITIVE", negative = "OPT_NEAR_NEGATIVE", info = "OPT_NEAR_INFO" }

  function Ctx.AccentReadout()
    local T = ns.Theme
    local text, mark, ink, moved = T.AccentReadout()
    local line = L("OPT_PB_READOUT", string.format("%.1f", text), string.format("%.1f", mark), string.format("%.1f", ink))
    if moved then line = line .. "\n" .. L["OPT_PB_LIFTED"] end
    local near = T.NearSemantic and T.NearSemantic()
    if near and NEAR[near] then line = line .. "\n" .. L("OPT_PB_NEAR", L[NEAR[near]]) end
    return line
  end

  -- The room the host notice takes under the Window tab's drawing: its gap
  -- and one line of its text, where a host UI is installed; none
  -- otherwise. The link glyph is HOST_LINK tall, HOST_LINK_GAP before the
  -- words.
  Ctx.HOST_GAP, Ctx.HOST_LINK, Ctx.HOST_LINK_GAP = 6, 8, 6
  function Ctx.HostRoom()
    if not S.installedHost then return 0 end
    return Ctx.HOST_GAP + math.max(Ctx.HOST_LINK, MW.Line("secondary"))
  end

  -- The notice cut short (the house fitter's ellipsis) says itself whole
  -- in a tooltip; the inspector says what it means either way.
  local function HostEnter(self)
    SpotEnter(self)
    if self.__pbOverflowText then
      Tip.Begin(self, self.__pbOverflowText)
      Tip.Show(self)
    end
  end

  local function HostLeave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    SpotLeave(self)
  end

  -- The Window tab: the window itself under its Preview heading, and under
  -- it who the look comes from, as a fact line centred under the drawing:
  -- a chain link, then the words ("Inheriting EllesmereUI settings", or
  -- their siblings) muted with the host's name in the bright ink, no box
  -- and no colour of its own. While Postbox overrides the host the link is
  -- drawn broken, so the state rests on the shape, never on a colour, and
  -- holds at any opacity and in Light. The words are the inspector's title
  -- (State.Inheritance), coloured here; made again only when the state,
  -- the host or the bright ink moves.
  function Ctx.window(card)
    local T = ns.Theme
    local f = CreateFrame("Frame", nil, card)
    f:SetPoint("TOPLEFT", card, "TOPLEFT", CTX_X, -CTX_TOP)
    -- The drawing under its caption (Ctx.PreviewCaption).
    local cap = Ctx.PreviewCaption(f)
    cap:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    local sw = Ctx.Mini(f)
    sw:SetPoint("TOPLEFT", cap, "BOTTOMLEFT", 0, -Ctx.PREVIEW_GAP)
    local host
    if S.installedHost then
      -- Is this window wearing your UI's look, or Postbox's? The link says
      -- it, the words name it. The frame is the group's own width, centred
      -- under the drawing (Paint), so the pointer finds it where it shows.
      host = CreateFrame("Frame", nil, f)
      host:SetPoint("TOP", sw, "BOTTOM", 0, -Ctx.HOST_GAP)
      host:SetSize(CTX_W, Ctx.HOST_LINK)
      host.Link = T.Glyph(host, "link", Ctx.HOST_LINK, "OVERLAY")
      host.Broken = T.Glyph(host, "link-broken", Ctx.HOST_LINK, "OVERLAY")
      -- Its width in units as drawn (the glyph's own size is measured
      -- again whenever the scale moves: Theme.Glyph).
      local spec = host.Link and T.GLYPHS and T.GLYPHS.link
      host.linkW = spec and spec.w * Ctx.HOST_LINK / spec.h or 0
      -- Placed as the line is laid out (Paint).
      if host.Link then T.SetColor(host.Link, "textSecondary") end
      if host.Broken then T.SetColor(host.Broken, "textSecondary") end
      host.Text = T.CreateText(host, "secondary")
      host.Text:SetPoint("LEFT", host, "LEFT", host.linkW > 0 and (host.linkW + Ctx.HOST_LINK_GAP) or 0, 0)
      host.Text:SetJustifyH("LEFT")
      host.Text:SetWordWrap(false)
      host.entry = S.idle.window
      -- Motion only: a click passes on, so the panel still drags from here.
      host:EnableMouse(true)
      if host.SetPropagateMouseClicks then host:SetPropagateMouseClicks(true) end
      host:SetScript("OnEnter", HostEnter)
      host:SetScript("OnLeave", HostLeave)
    end
    f:SetSize(CTX_W, Ctx.PreviewRoom() + Ctx.MiniHeight() + Ctx.HostRoom())
    f.Paint = function()
      local room = Ctx.PaintPreviewCaption(cap)
      Ctx.PaintMini(sw)
      local hostRoom = Ctx.HostRoom()
      if host then
        local broken = not S.badgeGreen
        if host.Link then host.Link:SetShown(not broken) end
        if host.Broken then host.Broken:SetShown(broken) end
        host:SetHeight(hostRoom - Ctx.HOST_GAP)
        T.SetColor(host.Text, "textSecondary")
        -- The words, the host's name in the bright ink.
        local key, name = S.hostKey, S.hostName or S.installedHost
        local hex = T.InkHex and T.InkHex("textPrimary") or nil
        if host.key ~= key or host.name ~= name or host.hex ~= hex then
          host.key, host.name, host.hex = key, name, hex
          host.words = key and L(key, hex and ("|cff" .. hex .. name .. "|r") or name) or S.idle.window.title
        end
        local lead = host.linkW > 0 and (host.linkW + Ctx.HOST_LINK_GAP) or 0
        local textRoom = CTX_W - lead
        T.FitText(host.Text, textRoom, host.words, host)
        -- As wide as what shows, in whole units and an even number of
        -- them, so centring it never lands the words on a half unit.
        local w = lead + math.ceil(math.min(T.TextWidth(host.Text), textRoom))
        if w % 2 == 1 then w = w + 1 end
        host:SetWidth(math.min(w, CTX_W))
        -- The link's middle on the words' capitals (Rows.IconTop), as the
        -- options' button icons stand; centred on the line it stood a
        -- pixel off them in some faces and sizes.
        if host.Link then
          host.Link:ClearAllPoints()
          host.Link:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -Rows.IconTop(host, host.Text, host.Link))
        end
        if host.Broken then
          host.Broken:ClearAllPoints()
          host.Broken:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -Rows.IconTop(host, host.Text, host.Broken))
        end
      end
      f:SetHeight(room + MW.h.total + hostRoom)
    end
    return f
  end

  ---------------------------------------------------------
  -- The minimap icon as the map shows it
  --
  -- On a quiet ground roughly a minimap's own average value, so both glow
  -- and shadow read the way they will in the world. At rest, and while the
  -- pointer is on a setting with no drawing of its own: the icon as set,
  -- as New mail shows it, large enough to judge (G.BIG, 48), and beside it
  -- a copy at its own size (Icon size, or EllesmereUI's button under their
  -- minimap: MinimapButton's GetDrawnSize), captioned Actual size. Both
  -- WEAR the live settings: icon style, glow in Glow color (with its pulse)
  -- while New mail is Glowing, shadow, a sample number while Count on icon
  -- is on, and while Marker on the icon is on the marker, in its shape and
  -- colour, at its anchor and offset (the Offset rows, which have no
  -- answers of their own, are seen here as they move). Faded, and still,
  -- while the icon is off.
  --
  -- A setting with choices answers with its choices while it is pointed at
  -- (Ctx.MinimapMode; its text then stands under the drawing, Layout), each
  -- the icon as set with that one setting changed, at G.CHOICE, side by side
  -- under their names, the current one marked as the arrange inspector marks
  -- a chosen segment, its words bright and the accent under them: Shape (its
  -- six shapes, two rows of three), Color (its six colours on the shape
  -- chosen, two rows of three) and Glow color (its five colours, three over
  -- two; Custom's, in either, the colour picked, or, with none yet, the
  -- colour the picker opens on). Anchor answers with the icon at G.ANCHOR
  -- in a three by three grid, the marker at each of its nine spots, the
  -- centre in the middle, each row's names under it. The rows of Show the
  -- icon for and Marker on the icon answer with the situations, one under
  -- another: New mail, Mail waiting here, Mail on other characters, Nothing
  -- waiting and Mail about to expire, each its name and, on a patch of
  -- ground, the icon as the map shows it then with the settings as they
  -- stand (MinimapButton's own looks: Glowing, Lit, Dimmed, Small, or
  -- nothing for Hidden); the pointed-at row's situation is marked as a
  -- chosen caption is, and a situation that cannot be known (Mail Memory
  -- off) is faint. No columns: each name has the width beside its patch.
  -- Every marker is the map's own (MinimapButton.PaintMark) and so is the
  -- count (PaintCount): the same shapes and sizes, in whole screen pixels,
  -- on the same art's box. A figure whose marker reaches past its top or
  -- its foot (half off the art's top or bottom edge, on a style whose art
  -- comes near the square's; a Triangle at the top or the bottom) stands
  -- with the two centred as one (MinimapButton.MarkSpill).
  --
  -- Built once: a paint sets what shows, its size and its colours, and
  -- makes nothing. The pulses play only while the drawing is shown
  -- (f.Stop, Ctx.Show, the panel's hide).
  ---------------------------------------------------------
  -- The drawing's sizes: the icon as set (and its copy at its own size
  -- beside it, `at` as a share of the ground's width); the choices; the
  -- situations' icons; Anchor's icons and their strips.
  local G = { BIG = 48, CHOICE = 36, CELL = 20, AT_BIG = 0.37, AT_ACTUAL = 0.81, ANCHOR = 24, ANCHOR_STRIP = 42,
    -- The ground to the captions; the chosen caption's underline, and its
    -- gap.
    CAP_GAP = 5, MARK_GAP = 2, MARK_H = 2,
    -- The situations: each one's patch of ground, its width and height, the
    -- gap between its name and its patch, and between two situations; and
    -- the gap between two rows of choices.
    SIT_W = 52, SIT_H = 32, SIT_NAME_GAP = 8, SIT_GAP = 6, ROW_GAP = 6 }
  -- The number the icon wears here while Count on icon is on.
  local MM = { COUNT = { me = 3, all = 12 } }
  -- Each answer's choices, in MinimapButton's order, and their names.
  -- Anchor's in reading order, as its grid stands.
  MM.IDS = {
    marker = { "dot", "ring", "square", "bar", "exclamation", "triangle" },
    corner = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" },
    color = { "red", "gold", "accent", "class", "white", "custom" },
    glow = { "gold", "accent", "class", "white", "custom" },
  }
  MM.CAPS = {
    marker = { "OPT_MINIMAP_MARKER_DOT", "OPT_MINIMAP_MARKER_RING", "OPT_MINIMAP_MARKER_SQUARE",
      "OPT_MINIMAP_MARKER_BAR", "OPT_MINIMAP_MARKER_EXCLAMATION", "OPT_MINIMAP_MARKER_TRIANGLE" },
    corner = { "OPT_MINIMAP_ANCHOR_TL", "OPT_MINIMAP_ANCHOR_T", "OPT_MINIMAP_ANCHOR_TR", "OPT_MINIMAP_ANCHOR_L",
      "OPT_MINIMAP_ANCHOR_C", "OPT_MINIMAP_ANCHOR_R", "OPT_MINIMAP_ANCHOR_BL", "OPT_MINIMAP_ANCHOR_B",
      "OPT_MINIMAP_ANCHOR_BR" },
    color = { "OPT_MINIMAP_MARKERCOLOR_RED", "OPT_MINIMAP_GLOWCOLOR_GOLD", "OPT_MINIMAP_GLOWCOLOR_ACCENT",
      "OPT_COLOR_CLASS", "OPT_MINIMAP_GLOWCOLOR_WHITE", "OPT_MINIMAP_GLOWCOLOR_CUSTOM" },
    glow = { "OPT_MINIMAP_GLOWCOLOR_GOLD", "OPT_MINIMAP_GLOWCOLOR_ACCENT", "OPT_COLOR_CLASS",
      "OPT_MINIMAP_GLOWCOLOR_WHITE", "OPT_MINIMAP_GLOWCOLOR_CUSTOM" },
    set = { "OPT_MINIMAP_PREVIEW_ACTUAL" },
  }
  -- The situations, top down: each one's mode (the rows of Show the icon
  -- for are MinimapButton's ids; "expire", Marker on the icon's) and name.
  MM.SITS = { "new", "here", "alts", "none", "expire" }
  MM.SIT_NAMES = { new = "OPT_MINIMAP_LOOK_NEW_TITLE", here = "OPT_MINIMAP_LOOK_HERE_TITLE",
    alts = "OPT_MINIMAP_LOOK_ALTS_TITLE", none = "OPT_MINIMAP_LOOK_NONE_TITLE", expire = "OPT_MINIMAP_SIT_EXPIRE" }
  MM.SIT = { new = true, here = true, alts = true, none = true, expire = true }
  -- Each look's strength (MinimapButton's), and the figure that draws it.
  MM.LEVEL = { glow = 4, lit = 3, dim = 2, small = 1, hide = 0 }
  MM.FIGURE = { glow = "lit", lit = "lit", dim = "rest", small = "small" }
  -- Each answer's current choice.
  MM.GET = { marker = "GetMarker", corner = "GetMarkerCorner", color = "GetMarkerColor", glow = "GetGlowColor" }
  -- The answers drawn in two rows (three, or as many as are offered, over
  -- the rest), and Custom's: offered only where the client has the colour
  -- picker (S.mmGlowCustom), and drawn only where it is offered.
  MM.ROWS2 = { marker = true, color = true, glow = true }
  MM.PICKED = { color = true, glow = true }
  -- A kind's Color, pointed at (Pages.MinimapKindColor): its eight colors
  -- on that kind's icon, three rows of three as Anchor's grid stands (the
  -- last row two, or one where the client has no picker for Custom).
  MM.CMODE = { cnew = "new", chere = "here", calts = "alts", cnone = "none" }
  MM.IDS.tint = { "own", "gray", "blue", "green", "purple", "gold", "class", "custom" }
  MM.CAPS.tint = { "OPT_MINIMAP_COLOR_OWN", "OPT_MINIMAP_COLOR_GRAY", "OPT_MINIMAP_COLOR_BLUE",
    "OPT_MINIMAP_COLOR_GREEN", "OPT_MINIMAP_COLOR_PURPLE", "OPT_MINIMAP_GLOWCOLOR_GOLD", "OPT_COLOR_CLASS",
    "OPT_MINIMAP_GLOWCOLOR_CUSTOM" }
  -- Anchor's grid: each row's choices, by their place in MM.IDS.corner,
  -- and the column each stands in.
  MM.GRID = { { 1, 2, 3 }, { 4, 5, 6 }, { 7, 8, 9 } }

  -- A caption under a figure: centred, two lines at most.
  function Ctx.Caption(parent)
    local cap = ns.Theme.CreateText(parent, "secondary")
    cap:SetJustifyH("CENTER")
    if cap.SetJustifyV then cap:SetJustifyV("TOP") end
    cap:SetWordWrap(true)
    if cap.SetMaxLines then cap:SetMaxLines(2) end
    if cap.SetSpacing then cap:SetSpacing(2) end
    return cap
  end

  -- A caption's width: a third of the ground, every drawing alike.
  function Ctx.MinimapColumn()
    return math.floor(CTX_W / 3) - 4
  end

  -- The room under the ground: the gap, the captions, their underline.
  function Ctx.MinimapCaptionRoom()
    return G.CAP_GAP + (S.mmCapH or 12) + G.MARK_GAP + G.MARK_H
  end

  -- A situation's name's width: the ground's, less its patch and the gap.
  local function SitNameW()
    return CTX_W - G.SIT_W - G.SIT_NAME_GAP
  end

  -- A situation's height: its patch, or its name (two lines where a
  -- translation needs them) and the mark under it, if that needs more.
  local function SitRowH()
    return math.max(G.SIT_H, (S.mmLabelH or 12) + G.MARK_GAP + G.MARK_H)
  end

  -- The situations' height: five, one under another.
  local function SitHeight()
    return #MM.SITS * SitRowH() + (#MM.SITS - 1) * G.SIT_GAP
  end

  -- The ground's height at its least: what the large icon needs.
  function Ctx.MinimapStage()
    return STAGE
  end

  -- Anchor's grid: three strips, each with its names under it.
  function Ctx.MinimapAnchorHeight()
    return 3 * (G.ANCHOR_STRIP + Ctx.MinimapCaptionRoom()) + 2 * G.ROW_GAP
  end

  -- The drawing's height under its top gap: the ground and its captions,
  -- Anchor's grid or the situations, whichever needs most.
  function Ctx.MinimapHeight()
    return math.max(Ctx.MinimapStage() + Ctx.MinimapCaptionRoom(), Ctx.MinimapAnchorHeight(), SitHeight())
  end

  -- The captions' height, the tallest any of them takes at its width, and
  -- the situations' names' beside their patches, in the font as it is now
  -- -- one line in English, two where a translation needs them. Run where
  -- Layout measures every text.
  function Ctx.MeasureCaptions()
    local cap = S.measure and S.measure.Cap
    if not cap then return end
    local h = 0
    cap:SetWidth(Ctx.MinimapColumn())
    for _, keys in pairs(MM.CAPS) do
      for i = 1, #keys do
        cap:SetText(L[keys[i]])
        local th = math.ceil(cap:GetStringHeight() or 0)
        if th > h then h = th end
      end
    end
    S.mmCapH = h
    h = 0
    cap:SetWidth(SitNameW())
    for i = 1, #MM.SITS do
      cap:SetText(L[MM.SIT_NAMES[MM.SITS[i]]])
      local th = math.ceil(cap:GetStringHeight() or 0)
      if th > h then h = th end
    end
    S.mmLabelH = h
  end

  -- What the stage draws: the answers of the setting pointed at, where it
  -- has them (S.mmModes, Pages.minimap), else the icon as set.
  function Ctx.MinimapMode()
    local shown = S.shown
    return shown and S.mmModes and S.mmModes[shown] or "set"
  end

  -- The inspector moved to another setting (Insp.Show), or the pointer
  -- left its row (Insp.Unlit): the stage follows the setting shown where
  -- that changes what it draws, and stays when the pointer leaves.
  function Ctx.Follow()
    local f = S.ctx.minimap
    if f and f.mode and f.mode ~= Ctx.MinimapMode() and f:IsVisible() then f.Paint() end
    -- The Mail tab's window rings what the setting under the pointer
    -- changes (S.lit).
    local sw = S.mailMini
    if sw and sw:IsVisible() then MW.PaintRing(sw.Mini) end
  end

  -- One figure: the shadow, the glow and its pulse, the icon; the count and
  -- the marker go on the figure itself (PaintCount, PaintMark).
  local function Figure(parent)
    local fig = CreateFrame("Frame", nil, parent)
    fig:SetSize(1, 1)
    local shadow = fig:CreateTexture(nil, "BACKGROUND", nil, -1)
    shadow:SetPoint("CENTER", fig, "CENTER", 0, -1)
    shadow:SetTexture(GLOW_TGA)
    shadow:SetVertexColor(0, 0, 0)
    shadow:SetAlpha(0.9)
    local glow = fig:CreateTexture(nil, "BACKGROUND", nil, 0)
    glow:SetPoint("CENTER", fig, "CENTER", 0, 0)
    glow:SetTexture(GLOW_TGA)
    glow:SetBlendMode("ADD")
    local pulse = glow:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.55)
    fade:SetDuration(1.6)
    fade:SetSmoothing("IN_OUT")
    pulse.__pbFade = fade
    local icon = fig:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("CENTER", fig, "CENTER", 0, 0)
    fig.Shadow, fig.Glow, fig.Pulse, fig.Icon = shadow, glow, pulse, icon
    fig:Hide()
    return fig
  end

  -- What a figure wears, filled in place before each figure is painted: the
  -- art, the switch, glow, pulse and shadow, the glow's colour, the art's
  -- Color (gray, and the colour the gray art is multiplied by:
  -- MinimapButton.Tint), the marker (on the icon or not, its shape,
  -- colour, anchor and offset) and the count.
  local FIG = { spec = false, on = false, glowOn = false, pulseOn = false, pulse = "steady",
    shadowOn = false, gr = 1, gg = 1, gb = 1, gray = false, tr = 1, tg = 1, tb = 1, mark = false, shape = "dot",
    corner = "TOPRIGHT", ox = 0, oy = 0, color = "red", count = 0 }

  -- The figure's Color: kind `id`'s (or `mode`, one of its answers).
  function MM.Tint(Icon, id, mode)
    local P = FIG
    if Icon.Tint then
      P.gray, P.tr, P.tg, P.tb = Icon.Tint(id, mode)
    else
      P.gray, P.tr, P.tg, P.tb = false, 1, 1, 1
    end
  end

  -- `look`: "lit" (full strength, and the glow while P.glowOn: Glowing or
  -- Lit), "rest" (Dimmed: a step back, no glow) or "small" (Small: the art
  -- at its resting share, over its light ground), each in the Color the
  -- figure wears (P.gray, P.tr..). The icon's own
  -- parts as MinimapButton draws them (ApplyLook): glow 2.2 times the icon,
  -- shadow 1.8 and a unit down. `y`, the figure's middle above the strip's
  -- (0 unless given).
  local function PaintFigure(fig, Icon, look, size, x, y)
    local P = FIG
    local spec, icon, glow, pulse = P.spec, fig.Icon, fig.Glow, fig.Pulse
    local small = look == "small"
    local rest = look == "rest" or small
    -- Small: the art and its shadow at the map's resting share, in whole
    -- units (MinimapButton.RestScale).
    local k = small and (Icon.RestScale and Icon.RestScale(size, Icon.REST_SCALE or 0.6) or 0.6) or 1
    -- A marker that reaches past the icon's top or foot: the two centred
    -- as one. Both by the art's box (`spec.box`), as on the map.
    local spill = 0
    if P.mark and Icon.MarkSpill then
      spill = Icon.MarkSpill(P.shape, P.corner, size, ns.Theme.OnePixel(fig), spec)
    end
    fig:ClearAllPoints()
    fig:SetPoint("CENTER", fig:GetParent(), "LEFT", x, (y or 0) - spill / 2)
    fig:SetSize(size, size)
    if spec.atlas then icon:SetAtlas(spec.atlas) else icon:SetTexture(spec.texture) end
    icon:SetSize(size * k, size * (spec.aspect or 1) * k)
    icon:SetVertexColor(P.tr, P.tg, P.tb)
    icon:SetDesaturated(P.gray or not P.on)
    icon:SetAlpha((small and (Icon.REST_SMALL_ALPHA or 0.7)) or (rest and (Icon.REST_ALPHA or 0.65)) or 1)
    fig.Shadow:SetSize(size * 1.8 * k, size * 1.8 * k)
    fig.Shadow:SetAlpha(small and (Icon.REST_SHADOW_ALPHA or 0.45) or 0.9)
    fig.Shadow:SetShown(P.shadowOn or small)
    glow:SetSize(size * 2.2, size * 2.2)
    -- At Pulse's level, as the map's (MinimapButton.PulseTo).
    if Icon.PulseTo then Icon.PulseTo(pulse, P.pulse) end
    if P.glowOn and not rest then
      glow:SetVertexColor(P.gr, P.gg, P.gb)
      glow:Show()
      -- A switched-off icon does not keep moving.
      if P.on and P.pulseOn then
        if not pulse:IsPlaying() then pulse:Play() end
      else
        pulse:Stop()
      end
    else
      pulse:Stop()
      glow:Hide()
    end
    if Icon.PaintCount then Icon.PaintCount(fig, icon, size, (not small) and P.count or 0) end
    if Icon.PaintMark then
      Icon.PaintMark(fig, icon, size, P.mark, P.shape, P.corner, P.ox, P.oy, P.color, spec.box)
    end
    fig.used = true
    fig:Show()
  end

  local function HideFigure(fig)
    fig.Pulse:Stop()
    fig:Hide()
  end

  -- A strip of ground, clipped, with three figures on it.
  local function Strip(parent)
    local strip = CreateFrame("Frame", nil, parent)
    strip:SetWidth(CTX_W)
    -- Clipped, with its art on a holder inside it: the glow reaches past
    -- the strip's edge.
    if strip.SetClipsChildren then strip:SetClipsChildren(true) end
    local art = ArtHolder(strip)
    local ground = art:CreateTexture(nil, "BACKGROUND", nil, -7)
    ground:SetAllPoints()
    ground:SetColorTexture(0.40, 0.41, 0.38, 1)
    strip.figs = { Figure(art), Figure(art), Figure(art) }
    strip:Hide()
    return strip
  end

  -- `strip` at `y` under the drawing's top, `h` tall; `x` from its left
  -- and `w` wide (the whole ground unless given).
  local function PlaceStrip(f, strip, y, h, x, w)
    strip:ClearAllPoints()
    strip:SetPoint("TOPLEFT", f, "TOPLEFT", x or 0, y)
    strip:SetWidth(w or CTX_W)
    strip:SetHeight(h)
    strip.used = true
    strip:Show()
  end

  -- Caption `cap` centred at `x` with its top at `y`, the name `key`, marked
  -- when chosen; `w` wide (a third of the ground unless given).
  local function PaintCaption(f, cap, x, y, key, chosen, on, w)
    local T = ns.Theme
    local colW = w or Ctx.MinimapColumn()
    cap:ClearAllPoints()
    cap:SetPoint("TOP", f, "TOPLEFT", x, y)
    cap:SetWidth(colW)
    cap:SetText(L[key])
    T.SetColor(cap, (not on and "textDisabled") or (chosen and "textPrimary") or "textSecondary")
    if chosen then
      cap.Mark:SetWidth(math.min(TextW(cap), colW))
      T.FillColor(cap.Mark, on and "accent" or "textDisabled")
    end
    cap.Mark:SetShown(chosen)
    cap:Show()
  end

  local function HideCaption(cap)
    cap:Hide()
    cap.Mark:Hide()
  end

  -- The share of the ground's width a choice stands at: three to a row, a
  -- row of two between them.
  MM.THIRDS, MM.HALVES = { 1 / 6, 1 / 2, 5 / 6 }, { 1 / 3, 2 / 3 }

  -- The look situation `id` gives the icon with the settings as they
  -- stand, as MinimapButton.Evaluate decides it ("hide" for none); whether
  -- the marker is on it; and the kind that decides it. Evaluate's rule:
  -- the first kind in the list that is true and not Hidden decides, one
  -- on Hidden passing to the next, Nothing waiting where none is left. New
  -- mail is mail waiting here too, but comes first and is never Hidden, so
  -- its own look always shows (with Mail Memory off as well, where Mail
  -- waiting here cannot be told). Mail waiting here and Mail on other
  -- characters stand alone here, so one on Hidden passes to Nothing
  -- waiting; mail about to expire is mail waiting on another character,
  -- with the marker while Marker on the icon is on, which keeps it at
  -- least Dimmed.
  function MM.SitLook(Icon, id)
    local kind = (id == "expire") and "alts" or id
    local look = Icon.GetLook(kind)
    if look == "hide" then
      kind = "none"
      look = Icon.GetLook("none")
    end
    if id == "expire" then
      local marked = Icon.GetMarkerOn and Icon.GetMarkerOn() and true or false
      if marked and MM.LEVEL[look] < MM.LEVEL.dim then look = "dim" end
      return look, marked, kind
    end
    return look, false, kind
  end

  function Ctx.minimap(card)
    local T = ns.Theme
    local f = CreateFrame("Frame", nil, card)
    f:SetPoint("TOPLEFT", card, "TOPLEFT", CTX_X, -CTX_TOP)
    f:SetSize(CTX_W, 4 + STAGE)
    local strips = {}
    for i = 1, #MM.SITS do strips[i] = Strip(f) end
    -- The captions under the ground (Anchor's nine at the most) and the
    -- situations' names, each with its mark, on the inspector's own ground
    -- and in its inks.
    local caps, labels = {}, {}
    for i = 1, 9 do
      local cap = Ctx.Caption(f)
      cap.Mark = f:CreateTexture(nil, "ARTWORK")
      cap.Mark:SetHeight(G.MARK_H)
      cap.Mark:SetPoint("TOP", cap, "BOTTOM", 0, -G.MARK_GAP)
      cap.Mark:Hide()
      cap:Hide()
      caps[i] = cap
    end
    for i = 1, #MM.SITS do
      local label = T.CreateText(f, "secondary")
      label:SetJustifyH("LEFT")
      label:SetWordWrap(true)
      if label.SetMaxLines then label:SetMaxLines(2) end
      label.Mark = f:CreateTexture(nil, "ARTWORK")
      label.Mark:SetHeight(G.MARK_H)
      label.Mark:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -G.MARK_GAP)
      label.Mark:Hide()
      label:Hide()
      labels[i] = label
    end

    f.Stop = function()
      for s = 1, #strips do
        local figs = strips[s].figs
        for i = 1, #figs do figs[i].Pulse:Stop() end
      end
    end
    f.Paint = function()
      local Icon = ns.MinimapButton
      local on = Icon and Icon.GetEnabled and Icon.GetEnabled() and true or false
      local mode = Ctx.MinimapMode()
      f.mode = mode
      -- The tab's kind lines draw the icon too (Pages.MinimapCells).
      Pages.MinimapCells()
      local stageH, capRoom = Ctx.MinimapStage(), Ctx.MinimapCaptionRoom()
      local h = stageH + capRoom
      if mode == "corner" or MM.CMODE[mode] then h = Ctx.MinimapAnchorHeight() elseif MM.SIT[mode] then h = SitHeight() end
      f:SetHeight(4 + h)
      local spec = Icon and Icon.GetIconSpec and Icon.GetIconSpec()
      for s = 1, #strips do strips[s]:SetAlpha(on and 1 or 0.4) end
      -- The words off, then what this drawing shows on; a figure or a strip
      -- it leaves out goes after, so a pulse that goes on is not started
      -- again.
      for i = 1, #caps do HideCaption(caps[i]) end
      for i = 1, #labels do
        labels[i]:Hide()
        labels[i].Mark:Hide()
      end
      if spec then f.PaintFigures(Icon, spec, on, mode, stageH, capRoom) end
      for s = 1, #strips do
        local strip = strips[s]
        local figs = strip.figs
        for i = 1, #figs do
          if figs[i].used then figs[i].used = false else HideFigure(figs[i]) end
        end
        if strip.used then strip.used = false else strip:Hide() end
      end
    end
    -- The situations, one under another (MM.SITS): each its name, marked
    -- where it is the pointed-at row's, and its patch of ground with the
    -- icon as the map shows it then, or bare where it is Hidden. Plain
    -- icons, the count left to the drawings that are about it. Faint where
    -- it cannot be known: Mail Memory off, or, for mail about to expire,
    -- no warnings (Warn about expiring mail Off).
    f.PaintSits = function(Icon, on, mode)
      local P = FIG
      local UI = ns.MailboxUI
      local memory = UI and UI.GetOption and UI.GetOption("mailMemory") and true or false
      local warning = (UI and UI.GetMemoryWarn and UI.GetMemoryWarn() or "any") ~= "off"
      local glowAll = P.glowOn
      local rowH, nameW = SitRowH(), SitNameW()
      P.count = 0
      for i = 1, #MM.SITS do
        local id = MM.SITS[i]
        local known = on and (id == "new" or id == "none" or (memory and (id ~= "expire" or warning)))
        local top = -4 - (i - 1) * (rowH + G.SIT_GAP)
        local label = labels[i]
        label:ClearAllPoints()
        label:SetPoint("LEFT", f, "TOPLEFT", 0, top - rowH / 2)
        label:SetWidth(nameW)
        label:SetText(L[MM.SIT_NAMES[id]])
        local chosen = id == mode
        T.SetColor(label, (not known and "textDisabled") or (chosen and "textPrimary") or "textSecondary")
        if chosen then
          label.Mark:SetWidth(math.min(TextW(label), nameW))
          T.FillColor(label.Mark, known and "accent" or "textDisabled")
        end
        label.Mark:SetShown(chosen)
        label:Show()
        local strip = strips[i]
        PlaceStrip(f, strip, top - math.floor((rowH - G.SIT_H) / 2), G.SIT_H, CTX_W - G.SIT_W, G.SIT_W)
        strip:SetAlpha(known and 1 or 0.4)
        local look, marked, kind = MM.SitLook(Icon, id)
        if MM.FIGURE[look] then
          P.glowOn = glowAll and look == "glow"
          P.mark = marked
          MM.Tint(Icon, kind)
          PaintFigure(strip.figs[1], Icon, MM.FIGURE[look], G.CELL, math.floor(G.SIT_W / 2 + 0.5))
        end
      end
    end
    -- What `mode` draws, from the icon as set.
    f.PaintFigures = function(Icon, spec, on, mode, stageH, capRoom)
      local P = FIG
      P.spec, P.on = spec, on
      -- The glow as Glowing wears it; the icon as set is New mail's look.
      P.pulse = Icon.GetPulse() or "steady"
      P.glowOn, P.pulseOn, P.shadowOn = true, P.pulse ~= "off", Icon.GetShadow() and true or false
      local glowId = Icon.GetGlowColor and Icon.GetGlowColor() or "gold"
      if Icon.GlowRGB then P.gr, P.gg, P.gb = Icon.GlowRGB(glowId) end
      P.mark = Icon.GetMarkerOn and Icon.GetMarkerOn() and true or false
      P.shape = Icon.GetMarker and Icon.GetMarker() or "dot"
      P.corner = Icon.GetMarkerCorner and Icon.GetMarkerCorner() or "TOPRIGHT"
      P.ox = Icon.GetMarkerX and Icon.GetMarkerX() or 0
      P.oy = Icon.GetMarkerY and Icon.GetMarkerY() or 0
      P.color = Icon.GetMarkerColor and Icon.GetMarkerColor() or "red"
      P.count = MM.COUNT[Icon.GetCount and Icon.GetCount() or "off"] or 0
      -- The icon as set is New mail's look, in New mail's Color.
      MM.Tint(Icon, "new")
      if MM.SIT[mode] then
        f.PaintSits(Icon, on, mode)
        return
      end
      if mode ~= "glow" then P.glowOn = (Icon.GetLook and Icon.GetLook("new")) == "glow" end
      local getter = MM.GET[mode]
      local current = getter and Icon[getter] and Icon[getter]()
      local ids, keys = MM.IDS[mode], MM.CAPS[mode]
      local capY = -(4 + stageH + G.CAP_GAP)

      if mode == "set" then
        local strip = strips[1]
        PlaceStrip(f, strip, -4, stageH)
        PaintFigure(strip.figs[1], Icon, "lit", G.BIG, math.floor(G.AT_BIG * CTX_W + 0.5))
        local x = math.floor(G.AT_ACTUAL * CTX_W + 0.5)
        PaintFigure(strip.figs[2], Icon, "lit", (Icon.GetDrawnSize or Icon.GetIconSize)(), x)
        PaintCaption(f, caps[1], x, capY, keys[1], false, on)
      elseif mode == "corner" then
        -- Anchor: the icon in a three by three grid, the marker at each
        -- spot, the centre in the middle; each row's names under its strip.
        P.mark = true
        local top = -4
        for r = 1, 3 do
          local strip = strips[r]
          PlaceStrip(f, strip, top, G.ANCHOR_STRIP)
          local row = MM.GRID[r]
          for c = 1, 3 do
            local i = row[c]
            if i > 0 then
              local x = math.floor(MM.THIRDS[c] * CTX_W + 0.5)
              P.corner = ids[i]
              PaintFigure(strip.figs[c], Icon, "lit", G.ANCHOR, x)
              PaintCaption(f, caps[i], x, top - G.ANCHOR_STRIP - G.CAP_GAP, keys[i], ids[i] == current, on)
            end
          end
          top = top - G.ANCHOR_STRIP - capRoom - G.ROW_GAP
        end
      elseif MM.CMODE[mode] then
        -- A kind's Color: the kind's own look (Dimmed where it is Hidden,
        -- whose Color is set aside) in each of the colors, three to a row.
        local kind = MM.CMODE[mode]
        local look = Icon.GetLook and Icon.GetLook(kind) or "lit"
        local figure = MM.FIGURE[look] or "rest"
        P.glowOn = P.glowOn and look == "glow"
        P.mark, P.count = false, 0
        ids, keys = MM.IDS.tint, MM.CAPS.tint
        current = Icon.GetColor and Icon.GetColor(kind)
        local n = #ids
        if not S.mmGlowCustom then n = n - 1 end
        local top = -4
        for r = 1, 3 do
          local strip = strips[r]
          PlaceStrip(f, strip, top, G.ANCHOR_STRIP)
          for c = 1, 3 do
            local i = (r - 1) * 3 + c
            if i <= n then
              local x = math.floor(MM.THIRDS[c] * CTX_W + 0.5)
              MM.Tint(Icon, kind, ids[i])
              PaintFigure(strip.figs[c], Icon, figure, G.ANCHOR, x)
              PaintCaption(f, caps[i], x, top - G.ANCHOR_STRIP - G.CAP_GAP, keys[i], ids[i] == current, on)
            end
          end
          top = top - G.ANCHOR_STRIP - capRoom - G.ROW_GAP
        end
      elseif MM.ROWS2[mode] then
        -- Two rows: three over three (Shape, Color), three over two (Glow
        -- color), or as many as there are with no picker to offer Custom
        -- (two over two, three over two). Colours whether or not Glow or
        -- the marker is on: what each would be.
        local n = #ids
        if MM.PICKED[mode] and not S.mmGlowCustom then n = n - 1 end
        local split = (n == 4) and 2 or 3
        if mode == "marker" or mode == "color" then P.mark = true else P.glowOn = true end
        local rowH = math.floor((stageH + capRoom - G.ROW_GAP) / 2) - capRoom
        for r = 1, 2 do
          local strip = strips[r]
          local top = -4 - (r - 1) * (rowH + capRoom + G.ROW_GAP)
          PlaceStrip(f, strip, top, rowH)
          local first = (r == 1) and 1 or split + 1
          local count = (r == 1) and split or (n - split)
          local at = (count == 3) and MM.THIRDS or MM.HALVES
          for c = 1, count do
            local i = first + c - 1
            local x = math.floor(at[c] * CTX_W + 0.5)
            if mode == "marker" then
              P.shape = ids[i]
            elseif mode == "color" then
              P.color = ids[i]
            elseif Icon.GlowRGB then
              P.gr, P.gg, P.gb = Icon.GlowRGB(ids[i])
            end
            PaintFigure(strip.figs[c], Icon, "lit", G.CHOICE, x)
            PaintCaption(f, caps[i], x, top - rowH - G.CAP_GAP, keys[i], ids[i] == current, on,
              at == MM.HALVES and (math.floor(CTX_W / 2) - 4) or nil)
          end
        end
      end
    end
    return f
  end

  -- The kind lines' cells (Pages.MinimapKind): the icon as that kind shows
  -- it, by the drawing's own figure. `fig`: the cell's figure (Ctx.KindFigure).
  function Ctx.KindFigure(parent) return Figure(parent) end

  -- Paints `fig`, centred in its cell `w` wide, as kind `id` shows the
  -- icon: its look and its Color, still (no pulse: the Preview moves), no
  -- count and no marker (the Preview's are about them). `on`: live, else
  -- gray, as a switched-off icon. Hidden draws no figure (false).
  function Ctx.PaintKind(fig, Icon, id, size, w, on)
    local look = Icon.GetLook and Icon.GetLook(id)
    local figure = look and MM.FIGURE[look]
    if not figure then
      HideFigure(fig)
      return false
    end
    local P = FIG
    P.spec = Icon.GetIconSpec and Icon.GetIconSpec()
    if not P.spec then return false end
    P.on = on
    P.glowOn, P.pulseOn, P.pulse = look == "glow", false, Icon.GetPulse and Icon.GetPulse() or "steady"
    P.shadowOn = Icon.GetShadow and Icon.GetShadow() and true or false
    if Icon.GlowRGB then P.gr, P.gg, P.gb = Icon.GlowRGB(Icon.GetGlowColor and Icon.GetGlowColor() or "gold") end
    P.mark, P.count = false, 0
    MM.Tint(Icon, id)
    PaintFigure(fig, Icon, figure, size, math.floor(w / 2 + 0.5))
    return true
  end

  ---------------------------------------------------------
  -- Where the way into arranging sits
  --
  -- Shown under the arrange button's description: the Postbox window's
  -- title bar, its cog, and the mark beside it ringed in the accent.
  ---------------------------------------------------------
  local function Disc(parent, size, sublevel)
    local disc = parent:CreateTexture(nil, "ARTWORK", nil, sublevel)
    disc:SetSize(size, size)
    disc:SetTexture(WHITE)
    if type(parent.CreateMaskTexture) == "function" then
      local mask = parent:CreateMaskTexture()
      mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
      mask:SetAllPoints(disc)
      disc:AddMaskTexture(mask)
    end
    return disc
  end

  -- The drawing's height under the text, its gap included.
  function Ctx.ExtraHeight(kind)
    if kind == "pbAccent" then
      -- Room for its longest reading: the ratios, the lift and a near
      -- colour, each a line or two in a long language.
      local h = 8 + READOUT_LINES * Insp.TextHeight("0")
      local extra = S.accentReadout
      if extra then
        extra.height = h
        extra:SetHeight(h - 8)
      end
      return h
    end
    if kind ~= "arrange" then return 0 end
    local h = 8 + Insp.TextHeight(L["OPT_ARRANGE_WHERE"]) + 6 + MOCK_H
    local extra = S.arrangeMock
    if extra then
      extra.height = h
      extra:SetHeight(h - 8)
    end
    return h
  end

  -- The accent moved while the accent row's reading stays on show, the
  -- pointer on its row or gone (Ctx.Repaint, Panel.RepaintLook): read again.
  function Ctx.Readout()
    local extra = S.accentReadout
    if extra and S.extraShown == extra and extra:IsVisible() then extra.Line:SetText(Ctx.AccentReadout()) end
  end

  function Ctx.Extra(kind)
    if kind == "pbAccent" then
      local extra = S.accentReadout
      if not extra then
        local say = S.say
        extra = CreateFrame("Frame", nil, say)
        extra:SetPoint("TOPLEFT", say.Text, "BOTTOMLEFT", 0, -8)
        extra:SetWidth(TEXT_W)
        local line = ns.Theme.CreateText(extra, "secondary")
        line:SetPoint("TOPLEFT", extra, "TOPLEFT", 0, 0)
        line:SetWidth(TEXT_W)
        line:SetJustifyH("LEFT")
        line:SetWordWrap(true)
        if line.SetSpacing then line:SetSpacing(2) end
        extra.Line = line
        S.accentReadout = extra
        Ctx.ExtraHeight(kind)
        extra:Hide()
      end
      -- Read now: the accent moves while the row is pointed at.
      extra.Line:SetText(Ctx.AccentReadout())
      return extra
    end
    if kind ~= "arrange" then return nil end
    local extra = S.arrangeMock
    if extra then return extra end
    local T = ns.Theme
    local say = S.say
    extra = CreateFrame("Frame", nil, say)
    extra:SetPoint("TOPLEFT", say.Text, "BOTTOMLEFT", 0, -8)
    extra:SetWidth(TEXT_W)
    local caption = T.CreateText(extra, "secondary")
    caption:SetPoint("TOPLEFT", extra, "TOPLEFT", 0, 0)
    caption:SetWidth(TEXT_W)
    caption:SetJustifyH("LEFT")
    caption:SetWordWrap(true)
    if caption.SetSpacing then caption:SetSpacing(2) end
    caption:SetText(L["OPT_ARRANGE_WHERE"])

    local bar = CreateFrame("Frame", nil, extra, "BackdropTemplate")
    bar:SetPoint("TOPLEFT", caption, "BOTTOMLEFT", 0, -6)
    bar:SetSize(TEXT_W, MOCK_H)
    bar:SetBackdrop(PLAIN_BACKDROP)
    local art = ArtHolder(bar)
    local cog = art:CreateTexture(nil, "ARTWORK")
    cog:SetSize(14, 14)
    cog:SetPoint("LEFT", bar, "LEFT", 8, 0)
    cog:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    local ring = Disc(art, 20, 1)
    ring:SetPoint("LEFT", cog, "RIGHT", 4, 0)
    local hole = Disc(art, 17, 2)
    hole:SetPoint("CENTER", ring, "CENTER", 0, 0)
    T.SetGrey(hole, 0.02)
    local mark = Ctx.Mark(art, 12, "OVERLAY")
    if mark then
      mark:SetPoint("CENTER", ring, "CENTER", 0, 0)
      Ctx.TintMark(mark, 1, 1, 1, 1)
    end
    local title = T.CreateText(art, "bodySmall")
    title:SetPoint("CENTER", bar, "CENTER", 0, 0)
    title:SetText(L["FRAME_TITLE"])
    local close = art:CreateTexture(nil, "ARTWORK")
    close:SetSize(9, 9)
    close:SetPoint("RIGHT", bar, "RIGHT", -9, 0)
    local closeAtlas = T.FirstAtlas({ "uitools-icon-close", "transmog-icon-remove" })
    if closeAtlas then close:SetAtlas(closeAtlas, false) else close:Hide() end
    T.SetColor(close, "textSecondary")

    extra.Cog, extra.Ring, extra.Bar = cog, ring, bar
    S.arrangeMock = extra
    Ctx.ExtraHeight(kind)
    Ctx.PaintExtra()
    extra:Hide()
    return extra
  end

  -- The accent the mock wears, from the live accent.
  function Ctx.PaintExtra()
    local extra = S.arrangeMock
    if not extra then return end
    local T = ns.Theme
    local r, g, b = T.GetAccent()
    extra.Cog:SetVertexColor(r, g, b)
    extra.Ring:SetVertexColor(r, g, b, 1)
    -- The title bar it sketches: near black, or its light twin.
    local v = T.Grey(0.02)
    local e = T.Colors.insetEdge
    extra.Bar:SetBackdropColor(v, v, v, 1)
    extra.Bar:SetBackdropBorderColor(e[1], e[2], e[3], e[4])
  end
end

-------------------------------------------------------------
-- Rows
--
-- The list is built from a handful of row kinds, all read the same way: a
-- checkbox, a dropdown, a push button, a pair of checkboxes side by side, a
-- quiet note. Each row, or half-row, is a cell: it
-- washes while the pointer is on it and hands the inspector its entry. The
-- scripts are shared -- a cell and its control carry what they need on
-- themselves -- so a hover builds no closure and no table.
--
-- A column is where rows go: a page of the list, or a block inside one
-- whose rows grey with a feature's switch.
-------------------------------------------------------------
do
  function Rows.Hover(cell, entry)
    local washed = S.washed
    if washed ~= cell then
      if washed and washed.Wash then washed.Wash:Hide() end
      S.washed = cell
      if cell.Wash then cell.Wash:Show() end
    end
    if cell.onHover then cell.onHover(cell) end
    Insp.Show(entry or cell.entry, true)
  end

  -- The pointer left a cell. Its wash and the drawing's ring go unless the
  -- pointer only moved onto the cell's own control; the inspector keeps
  -- its text and the drawing its stage (see above).
  function Rows.Unhover(cell)
    if cell:IsMouseOver() then return end
    if S.washed == cell then
      if cell.Wash then cell.Wash:Hide() end
      S.washed = nil
    end
    Insp.Unlit()
  end

  -- While a dropdown's list is open, its row holds the panel: its wash and
  -- the inspector stay on it wherever the pointer goes -- over the list, the
  -- rows around it, the inspector's tiles -- and nothing else lights or
  -- shows a tooltip. Where the pointer comes to rest meanwhile is kept, with
  -- the enter that would have run for it, and that enter runs when the list
  -- closes (Rows.Release): the row under the pointer answers at once, the
  -- pointer need not move. Checked by every enter and leave below, so
  -- nothing runs while no list is open but a comparison.
  --
  -- A pick in the search box holds the panel the same way on the row it
  -- marks (Find.Pick), until its mark has gone or the pointer moves: the
  -- first enter or leave after a move lets go (Find.Let), and is answered.
  -- A list opening (or a slider's thumb pressed) ends the pick's hold there
  -- and then, without letting go (Rows.Hold): the hold is the list's from
  -- that moment, and only the list closing ends it, whatever the pointer or
  -- the mark does meanwhile.
  --
  -- Answers whether the hold took the pointer's arrival on `frame`.
  function Rows.Held(frame, enter)
    local held = S.held
    if not held or frame == held or frame.__pbCell == held then return false end
    if held == S.findHeld and Find.Moved() then
      Find.Let()
      return false
    end
    S.heldAt, S.heldEnter = frame, enter
    return true
  end

  -- The pointer left `frame` while a list holds the panel; the owner row
  -- included, which keeps its wash and the inspector. Answers whether the
  -- hold took it.
  function Rows.HeldLeave(frame)
    if not S.held then return false end
    if S.held == S.findHeld and Find.Moved() then
      Find.Let()
      return false
    end
    if S.heldAt == frame then S.heldAt, S.heldEnter = nil, nil end
    return true
  end

  -- `why`: what took the hold, for a search pick's record (Find.Let).
  function Rows.Hold(cell, why)
    if S.findHeld then Find.Let(why or "dropdown opened", true) end
    S.held, S.heldAt, S.heldEnter = cell, nil, nil
    Rows.Hover(cell)
  end

  function Rows.Release(cell)
    if S.held ~= cell then return end
    local at, enter = S.heldAt, S.heldEnter
    S.held, S.heldAt, S.heldEnter = nil, nil, nil
    if at and at:IsVisible() and at:IsMouseOver() then
      enter(at)
    else
      -- On the list, the row itself, or out of the panel: the row's leave,
      -- judged now; the client enters whatever the closed list uncovers.
      Rows.Unhover(cell)
    end
  end

  -- A dropdown's onList (Lib/UI/Dropdown.lua).
  local function ListShown(dd, open)
    local cell = dd.__pbCell
    if not cell then return end
    if open then Rows.Hold(cell) else Rows.Release(cell) end
  end

  local function CellEnter(self)
    if Rows.Held(self, CellEnter) then return end
    Rows.Hover(self)
  end

  local function CellLeave(self)
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(self)
  end

  -- A control: the inspector for its cell (or its own entry, where it has
  -- one), and a dropdown's value whole where its box cuts it short.
  local function ControlEnter(self)
    if Rows.Held(self, ControlEnter) then return end
    local cell = self.__pbCell
    Rows.Hover(cell, self.__pbEntry)
    Tip.Value(self)
  end

  local function ControlLeave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(self.__pbCell)
  end

  Rows.ControlEnter, Rows.ControlLeave = ControlEnter, ControlLeave

  -- A row with a tooltip of its own leaving: the tooltip goes with it.
  function Rows.LeaveRow(self)
    GameTooltip:Hide()
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(self)
  end

  local function CheckSound(on)
    if type(SOUNDKIT) == "table" then
      PlaySound(on and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
                   or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    end
  end

  local function CheckClick(self)
    local cell = self.__pbCell
    local on = self:GetChecked() and true or false
    cell.set(on)
    if cell.after then cell.after(on) end
    CheckSound(on)
  end

  -- A column keeps what it stacks, in order (`items`: a frame and the height
  -- it takes), so Rows.Reflow can stack it again when a row's height moves.
  function Rows.Column(parent)
    return { frame = parent, y = -LIST_PAD, top = -LIST_PAD, first = true, cells = {}, items = {} }
  end

  -- A block of rows in `col` that greys as one, its group headings with
  -- them: what a feature's switch governs. Rows.EndBlock closes it and
  -- moves `col` past it. `why`, a locale key: what each of its rows says
  -- while the block is grey -- what turns it on (Rows.Why).
  function Rows.Block(col, why)
    local frame = CreateFrame("Frame", nil, col.frame)
    frame:SetPoint("TOPLEFT", col.frame, "TOPLEFT", 0, col.y)
    frame:SetPoint("TOPRIGHT", col.frame, "TOPRIGHT", 0, col.y)
    local block = { frame = frame, y = 0, top = 0, first = col.first, cells = {}, items = {}, heads = {}, parent = col,
      why = why }
    block.item = { frame = frame, h = 0, block = block }
    col.items[#col.items + 1] = block.item
    return block
  end

  function Rows.EndBlock(block)
    local col = block.parent
    block.frame:SetHeight(math.max(1, -block.y))
    block.item.h = -block.y
    col.y = col.y + block.y
    col.first = block.first
    -- Each setting in it says what turns the block on while it is grey; a
    -- note is not a setting, and says only what it says.
    local why = block.why
    if why and L[why] then
      for i = 1, #block.cells do
        local cell = block.cells[i]
        local entry = cell.entry
        if cell.kind ~= "note" and entry then
          entry.onText = entry.onText or entry.text
          entry.blockKey = why
          entry.blockText = Rows.WhyText(entry.onText, why)
          Rows.WhyKeep(entry)
        end
      end
    end
    return block
  end

  -- A grey row says why: one line saying what turns it on (`key`, a
  -- locale key), while another setting has it grey (Rows.SetEnabled).
  -- Written here, once, and measured with every text (Insp.Need): greying
  -- a row builds no string. A row that greys for more than one reason is
  -- given each (the first stands until another is named), and
  -- Rows.SetEnabled is told which one holds.
  function Rows.Why(cell, key)
    local entry = cell.entry
    entry.onText = entry.onText or entry.text
    local text = Rows.WhyText(entry.onText, key)
    entry.why = entry.why or {}
    entry.why[key] = text
    entry.offText = entry.offText or text
    Rows.WhyKeep(entry)
  end

  -- A grey text, the one form for every greyed row, block or tile: the
  -- reason first, right under the title, in the accent's text tone -- the
  -- line the player acts on, read first -- then the description as it
  -- is, a blank line between. The same lines as the description with the
  -- reason after it, so nothing grows. The tone is the one the house
  -- paints accent text in (Theme.Ink): on a light palette, where text
  -- never wears the accent, that is the ink. A colour written into a
  -- string does not follow the accent or the palette by itself, so every
  -- such text is made again when that tone moves (Rows.WhyFresh), and
  -- only then: a hover still builds nothing.
  function Rows.WhyText(onText, key)
    if not S.whyHex then Rows.WhyFresh() end
    return "|cff" .. S.whyHex .. L[key] .. "|r\n\n" .. (onText or "")
  end

  function Rows.WhyKeep(entry)
    if entry.whyKept then return end
    entry.whyKept = true
    S.whys[#S.whys + 1] = entry
  end

  -- The accent's text tone read now; where it moved, every grey text made
  -- again in it, and a text showing one of them now shows the new one.
  -- Answers whether anything moved.
  function Rows.WhyFresh()
    local r, g, b = ns.Theme.Ink("accent")
    local rgb = S.whyRGB
    if rgb and rgb[1] == r and rgb[2] == g and rgb[3] == b then return false end
    if not rgb then
      rgb = {}
      S.whyRGB = rgb
    end
    rgb[1], rgb[2], rgb[3] = r, g, b
    S.whyHex = string.format("%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
      math.floor(b * 255 + 0.5))
    local list = S.whys
    for i = 1, #list do
      local entry = list[i]
      local was = entry.text
      if entry.blockKey then
        local old = entry.blockText
        entry.blockText = Rows.WhyText(entry.onText, entry.blockKey)
        if was == old then entry.text = entry.blockText end
      end
      local why = entry.why
      if why then
        for key, old in pairs(why) do
          local text = Rows.WhyText(entry.onText, key)
          why[key] = text
          if entry.offText == old then entry.offText = text end
          if was == old then entry.text = text end
        end
      end
    end
    return true
  end

  -- A row `height` tall at the column's cursor, under a hairline unless it
  -- opens the page or a group.
  function Rows.New(col, height)
    local row = CreateFrame("Frame", nil, col.frame)
    row:SetHeight(height)
    row:SetPoint("TOPLEFT", col.frame, "TOPLEFT", 0, col.y)
    row:SetPoint("TOPRIGHT", col.frame, "TOPRIGHT", 0, col.y)
    if not col.first then
      local line = row:CreateTexture(nil, "BORDER")
      line:SetHeight(1)
      line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
      line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
      ns.Theme.FillChrome(line, HAIR_A)
    end
    row.item = { frame = row, h = height }
    col.items[#col.items + 1] = row.item
    col.y = col.y - height
    col.first = false
    return row
  end

  -- Stacks `col` again, top down, each frame at the height its item now
  -- takes, a block from its own rows; a hidden row takes none. Answers the height
  -- used. Run only on a page a pair has changed on (Rows.FitPairs), so a
  -- page nothing moves on is never touched.
  function Rows.Reflow(col)
    local y = col.top
    local items = col.items
    for i = 1, #items do
      local item = items[i]
      local f = item.frame
      if item.block then
        item.h = Rows.Reflow(item.block)
        f:SetHeight(math.max(1, item.h))
      end
      f:ClearAllPoints()
      f:SetPoint("TOPLEFT", col.frame, "TOPLEFT", 0, y)
      f:SetPoint("TOPRIGHT", col.frame, "TOPRIGHT", 0, y)
      if f:IsShown() then y = y - item.h end
    end
    return col.top - y
  end

  -- A row's name, live: the neutral ink wherever a style dresses the
  -- window (the Postbox style, EllesmereUI's, ElvUI's), the accent being
  -- for the headings, their rules and the values chosen in the controls;
  -- the accent in the Blizzard look, whose names keep the game's gold
  -- (with or without its skin: Theme.NativeLook).
  -- Grey rows take the disabled ink in every look (Rows.SetEnabled).
  function Rows.LabelInk()
    return ns.Theme.NativeLook() and "accent" or "textPrimary"
  end

  -- Makes `cell` (a row, or half of one, `width` wide) a place the pointer
  -- rests: its wash, its name, its entry. Motion only: a click passes on,
  -- so the panel still drags from anywhere on the list.
  function Rows.Cell(col, cell, width, title, text, role)
    local T = ns.Theme
    local wash = cell:CreateTexture(nil, "BACKGROUND")
    wash:SetAllPoints()
    T.FillChrome(wash, WASH_A)
    wash:Hide()
    local name = T.CreateText(cell, role or "label")
    if not role then T.SetColor(name, Rows.LabelInk()) end
    name:SetPoint("LEFT", cell, "LEFT", NAME_X, 0)
    name:SetJustifyH("LEFT")
    name:SetWordWrap(false)
    name:SetText(title)
    cell.Wash, cell.Name, cell.nameText, cell.w = wash, name, title, width
    cell.entry = Entry(title, text)
    cell.kind = "plain"
    -- Where it stands, for Find a setting: its column (a block's or the
    -- page's) and the group heading over it.
    cell.home, cell.groupName = col, S.groupNow
    cell:EnableMouse(true)
    if cell.SetPropagateMouseClicks then cell:SetPropagateMouseClicks(true) end
    cell:SetScript("OnEnter", CellEnter)
    cell:SetScript("OnLeave", CellLeave)
    S.cells[#S.cells + 1] = cell
    col.cells[#col.cells + 1] = cell
    return cell
  end

  -- A control's shared scripts, and what it needs to find its cell.
  local function Wire(control, cell, hook)
    control.__pbCell = cell
    if control.SetMotionScriptsWhileDisabled then control:SetMotionScriptsWhileDisabled(true) end
    if hook then
      control:HookScript("OnEnter", ControlEnter)
      control:HookScript("OnLeave", ControlLeave)
    else
      control:SetScript("OnEnter", ControlEnter)
      control:SetScript("OnLeave", ControlLeave)
    end
  end

  local function AddCheck(cell, spec)
    local cb = CreateFrame("CheckButton", nil, cell, "UICheckButtonTemplate")
    cb:SetSize(CHECK_H, CHECK_H)
    cb:SetPoint("RIGHT", cell, "RIGHT", -CONTROL_R, 0)
    -- What the skins look for: a house checkbox, and the caption they
    -- re-font with it.
    cb.__postboxCheck = true
    cb.__label = cell.Name
    Wire(cb, cell)
    cb:SetScript("OnClick", CheckClick)
    cell.kind, cell.control, cell.controlW = "check", cb, CHECK_H
    cell.get, cell.set, cell.after = spec.get, spec.set, spec.after
    local ok, on = pcall(spec.get)
    cb:SetChecked(ok and on and true or false)
    return cb
  end

  -- spec: title, text, get, set [, after(on)] [, master] [, entryTitle]
  function Rows.Check(col, spec)
    local row = Rows.New(col, spec.master and MASTER_H or ROW_H)
    Rows.Cell(col, row, ROW_W, spec.title, spec.text)
    if spec.master then
      -- A feature's switch reads a step up from the rows it governs, in
      -- the rows' ink.
      if _G.GameFontNormal then row.Name:SetFontObject(ns.Theme.HostFont(_G.GameFontNormal)) end
      ns.Theme.SetColor(row.Name, Rows.LabelInk())
    end
    if spec.entryTitle then row.entry.title = spec.entryTitle end
    AddCheck(row, spec)
    return row
  end

  -- Two checkboxes side by side, each a cell of its own -- or, where either
  -- name will not fit its half (Rows.FitPairs), one under the other, each
  -- a whole row, under a hairline of its own.
  function Rows.Pair(col, a, b)
    local row = Rows.New(col, ROW_H)
    local half = ROW_W / 2
    local cells = {}
    for i = 1, 2 do
      local spec = (i == 1) and a or b
      local cell = CreateFrame("Frame", nil, row)
      cell:SetPoint("TOPLEFT", row, "TOPLEFT", (i - 1) * half, 0)
      cell:SetSize(half, ROW_H)
      Rows.Cell(col, cell, half, spec.title, spec.text)
      AddCheck(cell, spec)
      cells[i] = cell
    end
    local mid = row:CreateTexture(nil, "BORDER")
    mid:SetWidth(1)
    mid:SetPoint("TOPLEFT", row, "TOPLEFT", half, 0)
    mid:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", half, 0)
    ns.Theme.FillChrome(mid, HAIR_A)
    local line = cells[2]:CreateTexture(nil, "BORDER")
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", cells[2], "TOPLEFT", 0, 0)
    line:SetPoint("TOPRIGHT", cells[2], "TOPRIGHT", 0, 0)
    ns.Theme.FillChrome(line, HAIR_A)
    line:Hide()
    row.pair = { cells[1], cells[2], mid, line }
    row.unpaired = false
    local page = col
    while page.parent do page = page.parent end
    row.page = page
    S.pairs[#S.pairs + 1] = row
    return row
  end

  -- A pair side by side, or (`apart`) one under the other.
  local function LayPair(row, apart)
    local p = row.pair
    local w = apart and ROW_W or ROW_W / 2
    p[1]:SetSize(w, ROW_H)
    p[1].w = w
    p[2]:ClearAllPoints()
    p[2]:SetPoint("TOPLEFT", row, "TOPLEFT", apart and 0 or w, apart and -ROW_H or 0)
    p[2]:SetSize(w, ROW_H)
    p[2].w = w
    p[3]:SetShown(not apart)
    p[4]:SetShown(apart)
    local h = apart and 2 * ROW_H or ROW_H
    row:SetHeight(h)
    row.item.h = h
    row.unpaired = apart
  end

  -- Measured on every open, before the names are fitted: a pair stays side
  -- by side while both names fit their halves, the normal case, and comes
  -- apart only where one will not -- a long translation, a wide host font --
  -- and back together once both fit again. Its page is stacked again, and
  -- the list's height follows (Layout). Answers whether anything moved.
  function Rows.FitPairs()
    local pairs_ = S.pairs
    local room = ROW_W / 2 - NAME_X - CONTROL_R - CHECK_H - NAME_GAP
    local moved
    for i = 1, #pairs_ do
      local row = pairs_[i]
      local apart = false
      for j = 1, 2 do
        local cell = row.pair[j]
        cell.Name:SetText(cell.nameText)
        if TextW(cell.Name) > room then apart = true end
      end
      if apart ~= row.unpaired then
        LayPair(row, apart)
        moved = moved or {}
        moved[row.page] = true
      end
    end
    return Rows.Restack(moved)
  end

  -- The pages a row's height moved on (`moved`: page -> true, or nil),
  -- stacked again, and the list's height after them. Answers whether
  -- anything moved.
  function Rows.Restack(moved)
    if not moved then return false end
    local need = 0
    for key, page in pairs(S.pages) do
      local col = S.cols[key]
      if moved[col] then
        S.pageH[key] = Rows.Reflow(col) + 2 * LIST_PAD
        page:SetHeight(S.pageH[key])
      end
      local h = Rows.PageNeed(key)
      if h > need then need = h end
    end
    S.listNeed = need
    return true
  end

  -- The body's height `key`'s page needs: the page and the list's edges,
  -- and on General the summary's card over them (Dash), one height
  -- whatever its list holds, so it never squeezes the settings.
  function Rows.PageNeed(key)
    local h = S.pageH[key] + 2
    if key == "general" then h = h + Dash.H + BODY_GAP + Dash.Week.H + BODY_GAP end
    return h
  end

  -- Reflects the stored value in the toggle's caption.
  function Rows.PaintDropdown(cell)
    local ok, current = pcall(cell.get)
    if not ok then return end
    local items = cell.items
    for i = 1, #items do
      local item = items[i]
      if item.id == current then
        cell.dd._selectedId = current
        cell.dd:SetText(item.name)
        if cell.dd.PaintSwatch then cell.dd:PaintSwatch() end
        break
      end
    end
  end

  -- A dropdown with nothing written about it says what it offers.
  local function Choices(items)
    local names = {}
    for i = 1, #items do
      if items[i].name then names[#names + 1] = items[i].name end
    end
    return table.concat(names, "  \194\183  ")
  end

  -- Postbox's own dropdown element, not UIDropDownMenu / MenuUtil, so the
  -- list panel is a frame we own and can keep fully opaque. spec: title,
  -- text, items, get, set(id).
  -- The dropdown on `row`, `width` wide.
  local function AddDropdown(row, spec, width)
    local ok, current = pcall(spec.get)
    local dd = ns.Core.UI.Dropdown.Create(row, {
      items        = spec.items,
      toggleWidth  = width,
      toggleHeight = DD_H,
      alignRight   = true,
      height       = DD_H + 2,
      defaultId    = ok and current or nil,
      swatchFor    = spec.swatchFor,
      artLeft      = spec.artLeft,
      onList       = ListShown,
      maxListHeight = spec.maxListHeight,
    })
    dd.__pbCell = row
    dd:SetPoint("RIGHT", row, "RIGHT", -CONTROL_R, 0)
    dd:SetWidth(width)
    dd:SetChangeCallback(spec.set)
    local toggle = dd._toggle
    Wire(toggle, row, true)
    -- Its caret a mark where the look draws one: in Light, the accent's
    -- mark tone while live, its words staying the ink (Skin_Postbox's
    -- PaintCaret).
    toggle.__pbCaretMark = true
    -- The first dropdown whose value wears no face of an item's (the Font
    -- list's does): its state fonts are every dropdown value's, and the
    -- button rows' captions wear them too (CAPTION.Font).
    if not S.valueToggle then
      local faced = false
      for i = 1, #spec.items do
        if spec.items[i].face then faced = true break end
      end
      if not faced then S.valueToggle = toggle end
    end
    row.kind, row.control, row.dd, row.items = "dropdown", toggle, dd, spec.items
    row.get, row.controlW = spec.get, width
    Rows.PaintDropdown(row)
    return row
  end

  function Rows.Dropdown(col, spec)
    local row = Rows.New(col, ROW_H)
    Rows.Cell(col, row, ROW_W, spec.title, spec.text or Choices(spec.items))
    return AddDropdown(row, spec, DD_W)
  end
  -- For a row built by a page of its own (Pages.MinimapKind).
  Rows.AddDropdown = AddDropdown

  -- A slider: a whole number from spec.min to spec.max, as wide as a
  -- dropdown and where one stands. The game's own Slider does the dragging
  -- and the click on the track (nothing runs between two changes); Postbox
  -- draws it: a chrome track with a tick at zero, the thumb in the accent
  -- (the value chosen, as a chosen segment wears it), and the value beside
  -- it, signed ("+2", "-1", "0"). Grey, the thumb and the value take the
  -- disabled grey. While the thumb is held its row holds the panel, as a
  -- dropdown's open list does (Rows.Hold), so the inspector and the drawing
  -- stay on it wherever the pointer drifts. Each value's words are made
  -- once, when the row is built: a drag builds no string.
  -- spec: title, text, min, max, get, set(v) [, after(v)].
  local SLIDER = { VALUE_W = 28, GAP = 6, H = 16, THUMB_W = 6, THUMB_H = 14, TRACK_H = 2, TICK_H = 8 }
  local signed = {}
  local function Signed(v)
    local s = signed[v]
    if not s then
      s = (v > 0) and ("+" .. v) or tostring(v)
      signed[v] = s
    end
    return s
  end

  local function SliderLook(cell, on)
    local T = ns.Theme
    T.FillColor(cell.thumb, on and "accent" or "textDisabled")
    T.SetColor(cell.Value, on and "textPrimary" or "textDisabled")
    if on then cell.slider:Enable() else cell.slider:Disable() end
  end

  local function SliderChanged(self, value)
    local cell = self.__pbCell
    local v = math.floor((tonumber(value) or 0) + 0.5)
    if v == cell.value then return end
    cell.value = v
    cell.Value:SetText(Signed(v))
    if cell.painting then return end
    cell.set(v)
    if cell.after then cell.after(v) end
  end

  local function SliderDown(self)
    if self:IsEnabled() then Rows.Hold(self.__pbCell, "slider held") end
  end

  local function SliderUp(self)
    Rows.Release(self.__pbCell)
  end

  -- Reflects the stored value in the slider and its words.
  function Rows.PaintSlider(cell)
    local ok, v = pcall(cell.get)
    if not ok then return end
    v = math.floor((tonumber(v) or 0) + 0.5)
    cell.painting = true
    cell.slider:SetValue(v)
    cell.painting = false
    if cell.value ~= v then
      cell.value = v
      cell.Value:SetText(Signed(v))
    end
  end

  -- The slider's track and its tick at zero, for the column `width` it
  -- has: a dropdown's width.
  function Rows.SizeSlider(cell, width)
    local s = cell.slider
    local w = width - SLIDER.VALUE_W - SLIDER.GAP
    s:SetWidth(w)
    local half = SLIDER.THUMB_W / 2
    cell.Tick:ClearAllPoints()
    cell.Tick:SetPoint("CENTER", s, "LEFT", half + (w - SLIDER.THUMB_W) * (0 - cell.lo) / (cell.hi - cell.lo), 0)
    cell.controlW = width
  end

  local function AddSlider(row, spec, width)
    local T = ns.Theme
    local lo, hi = spec.min, spec.max
    for v = lo, hi do Signed(v) end
    local value = T.CreateText(row, "label")
    value:SetJustifyH("RIGHT")
    value:SetWordWrap(false)
    value:SetWidth(SLIDER.VALUE_W)
    value:SetPoint("RIGHT", row, "RIGHT", -CONTROL_R, 0)
    local s = CreateFrame("Slider", nil, row)
    s:SetHeight(SLIDER.H)
    s:SetPoint("RIGHT", value, "LEFT", -SLIDER.GAP, 0)
    s:SetOrientation("HORIZONTAL")
    s:SetMinMaxValues(lo, hi)
    s:SetValueStep(1)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    local half = SLIDER.THUMB_W / 2
    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetHeight(SLIDER.TRACK_H)
    track:SetPoint("LEFT", s, "LEFT", half, 0)
    track:SetPoint("RIGHT", s, "RIGHT", -half, 0)
    T.FillChrome(track, 0.25)
    local tick = s:CreateTexture(nil, "BORDER")
    tick:SetSize(1, SLIDER.TICK_H)
    T.FillChrome(tick, 0.5)
    row.slider, row.Tick, row.lo, row.hi = s, tick, lo, hi
    Rows.SizeSlider(row, width)
    -- The thumb as the house's scroll bar makes its own (Theme.SlimScrollBar).
    s:SetThumbTexture(WHITE)
    local thumb = s:GetThumbTexture()
    thumb:SetDrawLayer("OVERLAY")
    thumb:SetSize(SLIDER.THUMB_W, SLIDER.THUMB_H)
    Wire(s, row)
    s:SetScript("OnValueChanged", SliderChanged)
    s:SetScript("OnMouseDown", SliderDown)
    s:SetScript("OnMouseUp", SliderUp)
    s:SetScript("OnHide", SliderUp)
    row.kind, row.control, row.slider, row.thumb, row.Value = "slider", s, s, thumb, value
    row.get, row.set, row.after = spec.get, spec.set, spec.after
    SliderLook(row, true)
    Rows.PaintSlider(row)
    return row
  end

  function Rows.Slider(col, spec)
    local row = Rows.New(col, ROW_H)
    Rows.Cell(col, row, ROW_W, spec.title, spec.text)
    return AddSlider(row, spec, DD_W)
  end

  -- The chevron on a button that opens a window: chrome at rest, lit while
  -- pointed at, as the General tiles' is. It stands CHEVRON_R in from the
  -- button's right end, CHEVRON_GAP clear of the caption (FitButton).
  local CHEVRON_R, CHEVRON_GAP = 8, 6
  local function ChevronEnter(self) ns.Theme.SetColor(self.Chev, "textPrimary") end
  local function ChevronLeave(self) ns.Theme.SetColor(self.Chev, "textDisabled") end

  -- A button row's caption and its icon (Rows.Button) in the ink every
  -- push button's words take in the style in force, state by state: the
  -- caption wears the button's own state font -- normal at rest, the
  -- highlight under the pointer, the disabled one while off: the objects
  -- the client would put on the button's own label, after the skins' pass
  -- (Theme.HostFontButton, a style's own) -- and nothing set on the string
  -- itself, so a palette or Mode that recolours those objects in place
  -- (the copies' Theme.RefreshHostFonts) recolours it with them. The icon
  -- takes the object's colour, painted here at each state change and
  -- whenever one of those objects is recoloured (CAPTION.Watch): the
  -- theme's own repaint reaching it, no repaint of the options'.
  local CAPTION = {
    buttons = setmetatable({}, { __mode = "k" }),  -- caption buttons, for a recolour
    fonts = setmetatable({}, { __mode = "k" }),    -- the state fonts watched
  }

  -- The state's font: a named one only (never a widget's own instance).
  -- The state fonts of the options' dropdowns (S.valueToggle, one of them
  -- with no face of its own per item), not the button's: these buttons
  -- open a window as a dropdown opens its list, and their words read as
  -- the dropdowns' values do, state for state, in whatever ink each look
  -- gives those (the Postbox style's select value, a host's, the game's).
  -- The button's own where no dropdown has been made.
  function CAPTION.Font(btn)
    local T = ns.Theme
    local named = T.NamedFont
    local src = S.valueToggle or btn
    local get
    if not btn:IsEnabled() then
      get = src.GetDisabledFontObject
    elseif btn.__pbPointed then
      get = src.GetHighlightFontObject
    else
      get = src.GetNormalFontObject
    end
    local object = get and named(get(src)) or nil
    -- A skin that draws a select's value apart from the buttons' words (the
    -- Blizzard style's white value, a size smaller) keeps the words' own
    -- fonts: at rest, and where it names them, pointed at and grayed.
    if src.__pbCaptionFont then
      if not btn:IsEnabled() then
        object = (src.__pbCaptionOff and named(src.__pbCaptionOff)) or object
      elseif btn.__pbPointed then
        object = (src.__pbCaptionLit and named(src.__pbCaptionLit)) or object
      else
        object = named(src.__pbCaptionFont) or object
      end
    end
    if not object then object = named(src:GetNormalFontObject()) end
    return object or named((T.FontObject("segment")))
  end

  -- Every caption painted again: one of the state fonts was recoloured or
  -- dressed again in place. A few buttons; nothing made.
  function CAPTION.Moved()
    for btn in pairs(CAPTION.buttons) do Rows.PaintCaption(btn) end
  end

  -- A state font of Postbox's own (a copy or an evened font: named
  -- Postbox...) is watched for the setters the theme recolours it with;
  -- a game font object is never touched.
  function CAPTION.Watch(object)
    if CAPTION.fonts[object] then return end
    CAPTION.fonts[object] = true
    local name = object:GetName()
    if type(name) ~= "string" or name:sub(1, 7) ~= "Postbox" then return end
    hooksecurefunc(object, "SetTextColor", CAPTION.Moved)
    hooksecurefunc(object, "CopyFontObject", CAPTION.Moved)
  end

  function Rows.PaintCaption(btn)
    local label = btn and btn.Caption
    if not label then return end
    CAPTION.buttons[btn] = true
    local object = CAPTION.Font(btn)
    if not object then return end
    CAPTION.Watch(object)
    if label:GetFontObject() ~= object then label:SetFontObject(object) end
    local icon = btn.Icon
    if not icon then return end
    local r, g, b, a = object:GetTextColor()
    if type(r) ~= "number" then return end
    -- On a light palette the words are the ink and the icon is a mark: the
    -- accent's mark tone while the button is live, as the ticks and the
    -- dropdowns' carets beside it are; the disabled ink while it is off.
    if ns.Theme.IsLight() and btn:IsEnabled() then
      r, g, b = ns.Theme.GetAccentTone("mark")
      a = 1
    end
    if icon.dots then
      Ctx.TintMark(icon, r, g, b, a or 1)
    else
      icon:SetVertexColor(r, g, b, a or 1)
    end
  end

  -- The pointer on and off: the highlight font and back, as the client
  -- does the button's own label.
  function CAPTION.Enter(self)
    self.__pbPointed = true
    Rows.PaintCaption(self)
  end

  function CAPTION.Leave(self)
    self.__pbPointed = false
    Rows.PaintCaption(self)
  end

  -- A push button on the right. spec: title, text, caption, onClick
  -- [, onHover(cell)] [, glyph] [, minWidth] [, chevron]: `glyph` (Theme.
  -- GLYPHS) stands before the caption in its ink, the two centred as one
  -- (FitButton); with `glyphAfter` it stands after the caption instead, the
  -- same gap from its last letter, drawn left for right where `mirror`
  -- (its crop turned, no art of its own); `minWidth`, the button's width, the caption cut short in
  -- it only where it cannot fit, and said whole on hover; `chevron`, the
  -- General tiles' chevron at its right end, for a button that opens a
  -- window of its own.
  -- The caption is a label of Postbox's own over the button, as Test
  -- mail's words are (Rows.Lead), and the button's own stays empty: the
  -- client's Button:SetText puts the button's state font back on its
  -- label, so a caption set again after the skins' pass (the counts the
  -- openers say, State.Lists) wore whatever that font's colour was, not
  -- the one its neighbours were painted. A label of our own changes only
  -- its words (Rows.SetCaption).
  -- The icon placed by its ink, not its texture: the ink's width as it is
  -- drawn now and ICON.GAP after its last column, the caption's box
  -- (Rows.IconInk). A pixel glyph is drawn at a whole number of screen
  -- pixels a unit (Theme.Glyph), so where a unit is not a whole number of
  -- pixels it stands larger or smaller than its size in units; a box of a
  -- fixed width with the glyph anchored at its left gave all that growth
  -- to the gap, and the groups' figure ran up against its count. The three
  -- buttons' gaps are one number, measured from the ink: 8 units, where
  -- the boxes left Arrange 7 and the groups 6 at one pixel a unit (the
  -- first letter's own side bearing comes on top: Friz Quadrata's A 0.1,
  -- N 0.6, 1 2.0 at 13).
  -- Every glyph here is drawn from its own master at its own size, pixel
  -- for pixel: Arrange's layout mark at 12, the box; the openers' groups
  -- (14 by 10 of ink, on 16 by 12 with its clear unit round it) and
  -- recipients (10 of ink, on 12) from their -10 masters, all three 10
  -- tall, so they weigh no more than the 13-unit caption. Upright,
  -- each stands with its middle on the middle of the caption's capitals
  -- (Rows.IconTop), not of its line: the line's room for descenders set an
  -- icon centred on the button high against the words.
  local ICON = { BOX = 12, GAP = 8 }

  -- Where `icon`'s ink starts in it and how wide it is, in units, as the
  -- icon is drawn now: the master's ink columns (Theme.GLYPHS `ink`)
  -- scaled to the texture's width. The whole texture where none are given;
  -- the grip's dots (Ctx.Mark's fallback) their own width.
  function Rows.IconInk(icon)
    local spec = icon.__pbSpec
    if icon.dots or not (spec and spec.w) then return 0, icon.w or ICON.BOX end
    local w = icon:GetWidth() or spec.w
    local ink = spec.ink
    if not ink then return 0, w end
    local s = w / spec.w
    return ink[1] * s, (ink[2] - ink[1]) * s
  end

  -- How far under the top of `box` (a button, a line) the top of `icon`
  -- stands, in units, for its middle on the middle of the capitals of
  -- `label` (a face without them: its ideographs' ink box) as the client
  -- draws them: the line and its baseline where the client lays them out
  -- in the font the label wears now (the Mail tab's bar rule, CollectTab's
  -- BarParts.FaceOf and LineAt, so it follows the Text size and the face),
  -- the capitals as many screen pixels tall as they cover at least half of
  -- (RV.InkLift's count), and the icon's top a whole number of screen
  -- pixels from the baseline. Where the two cannot share a middle
  -- (capitals 9 pixels tall beside an icon of 10 or 12, Expressway at 13),
  -- the icon stands half a pixel high, its foot on the baseline, never a
  -- pixel under it: rounding the half down (floor(x + 0.5)) hung it under
  -- the words. Centred on the box where those are not loaded. `label` must
  -- be anchored by its middle on `box`'s.
  -- Counted from the baseline where the client draws it, not from the
  -- box's top: the box's top stands wherever its row and the window put it,
  -- a fraction of a pixel off the grid as often as not, and the words'
  -- baseline is the pixel nearest where their line puts it, so a count
  -- from the box's top (as if it stood on a whole pixel) left the icon a
  -- pixel high or low on some rows and not others. The offset is given
  -- unrounded, the baseline's own fraction kept, so the icon's top and the
  -- baseline round together wherever the box stands; and the quarter pixel
  -- a pixel glyph is set down by (Theme.GlyphBias) is taken back, so the
  -- icon lands on the pixel worked out, not the next.
  function Rows.IconTop(box, label, icon)
    local H = box:GetHeight() or BUTTON_H
    local ih = icon:GetHeight() or ICON.BOX
    local T = ns.Theme
    local u = T and type(T.OnePixel) == "function" and T.OnePixel(box) or 1
    if type(u) ~= "number" or u <= 0 then u = 1 end
    local k = 1 / u
    local bias = T and type(T.GlyphBias) == "function" and T.GlyphBias(icon) or 0
    local CT = ns.CollectTab
    local BP = CT and CT.BarParts
    -- (A millionth off, so a whole number reached in floating point stays it.)
    if BP and BP.FaceOf then
      -- In pixels: the font drawn k times its size, its line centred on
      -- the box's middle (the label's anchor), the baseline its ascent
      -- under the line's top; the capitals `hi` rows over it, a face
      -- without them its ink `lo` rows under it too.
      local face, size = BP.FaceOf(label)
      local asc, desc = face[1] * size * k, face[2] * size * k
      local base = H * k / 2 - (asc + desc) / 2 + asc
      local hi = math.floor(face[3] * size * k + 0.5)
      local lo = math.floor(-(face[7] or 0) * size * k + 0.5)
      return (base + math.ceil((lo - hi) / 2 - ih * k / 2 - 0.5 - 1e-6) - bias) * u
    end
    return (math.ceil(H / 2 * k - ih * k / 2 - 0.5 - 1e-6) - bias) * u
  end

  function Rows.Button(col, spec)
    local row = Rows.New(col, ROW_H)
    Rows.Cell(col, row, ROW_W, spec.title, spec.text)
    local T = ns.Theme
    local btn = T.CreateButton(nil, row)
    btn:SetHeight(BUTTON_H)
    btn:SetPoint("RIGHT", row, "RIGHT", -CONTROL_R, 0)
    btn:SetText("")
    btn:SetScript("OnClick", spec.onClick)
    Wire(btn, row, true)
    -- On a holder of its own: a skin's button repaint fades the button's
    -- own textures. The icon and the caption on it, the icon in the
    -- caption's ink (Rows.PaintCaption).
    local art = ArtHolder(btn)
    if spec.glyph and spec.glyphAfter then
      -- After the words (FitCaption): the art at its master's own size, its
      -- clear rim (`pad`) round it as the master has it; `mirror`, drawn
      -- left for right by its crop, no art of its own.
      local g = T.GLYPHS and T.GLYPHS[spec.glyph]
      local icon = g and T.Glyph and T.Glyph(art, spec.glyph, g.h - 2 * (g.pad or 0), "OVERLAY") or nil
      if icon then
        if spec.mirror then icon:SetTexCoord(g.r, g.l, g.t, g.b) end
        icon.w = math.floor((icon:GetWidth() or ICON.BOX) + 0.5)
        icon.after = true
        btn.Icon = icon
      end
    elseif spec.glyph then
      -- At its master's own size (ICON).
      local g = T.GLYPHS and T.GLYPHS[spec.glyph]
      local icon = Ctx.Mark(art, g and g.h or ICON.BOX, "OVERLAY", spec.glyph)
      if icon then
        icon.w = math.floor((icon:GetWidth() or ICON.BOX) + 0.5)
        btn.Icon = icon
      end
    end
    -- No template and no colour of its own: its font, and with it its ink,
    -- is the button's state font (Rows.PaintCaption), set before any text.
    local label = art:CreateFontString(nil, "OVERLAY")
    btn.Caption, btn.captionText, btn.__pbCaption = label, spec.caption, true
    Rows.PaintCaption(btn)
    label:SetWordWrap(false)
    label:SetJustifyH("LEFT")
    label:SetText(spec.caption)
    btn:HookScript("OnEnable", Rows.PaintCaption)
    btn:HookScript("OnDisable", Rows.PaintCaption)
    btn:HookScript("OnEnter", CAPTION.Enter)
    btn:HookScript("OnLeave", CAPTION.Leave)
    if spec.chevron then
      local chev = T.Glyph and T.Glyph(art, "chevron", 10, "OVERLAY") or nil
      if chev then
        chev.w = math.ceil(chev:GetWidth() or 7)
        chev:SetPoint("RIGHT", btn, "RIGHT", -CHEVRON_R, 0)
        T.SetColor(chev, "textDisabled")
        btn.Chev = chev
        btn:HookScript("OnEnter", ChevronEnter)
        btn:HookScript("OnLeave", ChevronLeave)
      end
    end
    row.kind, row.control, row.button, row.onHover = "button", btn, btn, spec.onHover
    row.minW, row.col = spec.minWidth, col
    return row
  end

  -- Between a button row's own button and its lead (Rows.Lead) where the
  -- two share the column: two buttons, the gap between them their divider.
  local LEAD_GAP = 4

  -- Four one-unit edges on `owner`, inside its rect: top, bottom, left,
  -- right.
  local function Edges(owner, sublevel)
    local edges = {}
    for i = 1, 4 do
      local t = owner:CreateTexture(nil, "ARTWORK", nil, sublevel)
      t:SetTexture(WHITE)
      edges[i] = t
    end
    edges[1]:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, 0)
    edges[1]:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, 0)
    edges[1]:SetHeight(1)
    edges[2]:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", 0, 0)
    edges[2]:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, 0)
    edges[2]:SetHeight(1)
    edges[3]:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, -1)
    edges[3]:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", 0, 1)
    edges[3]:SetWidth(1)
    edges[4]:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, -1)
    edges[4]:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, 1)
    edges[4]:SetWidth(1)
    return edges
  end
  Rows.Edges = Edges

  -- The lead's hover, for the lift its lit plate takes under the pointer.
  local function LeadEnter(self)
    self.hover = true
    local lit = self.Lit
    if lit and lit.on then lit.Lift:Show() end
  end

  local function LeadLeave(self)
    self.hover = false
    local lit = self.Lit
    if lit then lit.Lift:Hide() end
  end

  -- While a lead is on and in sight its glyph breathes (Rows.Lead's
  -- `Pulse`): a slow fade to LEAD_PULSE.TO and back, the house's looping
  -- alpha (the minimap icon's glow), so a switch left on is seen to be
  -- working. Never the only sign: the lit plate and the words say it
  -- too. Started and stopped here, from each paint and as the button shows
  -- and hides with its page or the panel; nothing runs behind a hidden
  -- panel, and a stopped glyph is whole again.
  local LEAD_PULSE = { TO = 0.4, TIME = 1.4 }
  -- A lit lead's least accent wash (Rows.PaintLead).
  local LEAD_LIT = { WASH = 0.14 }
  function Rows.Pulse(btn)
    local pulse = btn and btn.Pulse
    if not pulse then return end
    local lit = btn.Lit
    if lit and lit.on and btn:IsVisible() then
      if not pulse:IsPlaying() then pulse:Play() end
    elseif pulse:IsPlaying() then
      pulse:Stop()
    end
  end

  local function LeadHidden(self)
    local pulse = self.Pulse
    if pulse and pulse:IsPlaying() then pulse:Stop() end
  end

  -- A second push button in a button row, standing after the row's own,
  -- the two sharing the column one button would fill -- or, where the two
  -- and the row's name will not fit the row (Rows.FitLead), on a line of
  -- its own under it, in the same column. A
  -- switch: `get` answers whether it is on, `onClick` turns it; off it
  -- reads `offText`, on it reads `onText` lit on the selected plate the
  -- window's segments wear (Rows.PaintLead), so the state shows at a glance
  -- from across the panel. `glyph` (Theme.GLYPHS) stands before its words,
  -- as the arrange mark stands before the row's own. The pointer on it
  -- shows its own entry (`title`, `text`); anywhere else on the row the
  -- row's. spec: title, text, offText, onText, glyph, get, onClick
  function Rows.Lead(row, spec)
    local T = ns.Theme
    local btn = T.CreateButton(nil, row)
    btn:SetHeight(BUTTON_H)
    btn:SetPoint("RIGHT", row, "RIGHT", -CONTROL_R, 0)
    btn:SetText(spec.offText)
    btn:SetScript("OnClick", spec.onClick)
    Wire(btn, row, true)
    btn:HookScript("OnEnter", LeadEnter)
    btn:HookScript("OnLeave", LeadLeave)
    btn.__pbEntry = Entry(spec.title, spec.text)

    -- On a holder of its own, as the arrange mark is (a skin's button
    -- repaint fades the button's own textures): the glyph, and the lit
    -- plate over the whole button, back to front its fill, the accent's
    -- wash, the ring, the lit top edge, the underline and the hover lift,
    -- then its glyph and words in the accent.
    local art = ArtHolder(btn)
    local lit = CreateFrame("Frame", nil, art)
    lit:SetAllPoints(btn)
    lit.Fill = lit:CreateTexture(nil, "BACKGROUND")
    lit.Fill:SetTexture(WHITE)
    lit.Fill:SetAllPoints()
    lit.Wash = lit:CreateTexture(nil, "BORDER")
    lit.Wash:SetTexture(WHITE)
    lit.Wash:SetPoint("TOPLEFT", lit, "TOPLEFT", 1, -1)
    lit.Wash:SetPoint("BOTTOMRIGHT", lit, "BOTTOMRIGHT", -1, 1)
    lit.Ring = Edges(lit, 0)
    lit.Bevel = lit:CreateTexture(nil, "ARTWORK", nil, 1)
    lit.Bevel:SetTexture(WHITE)
    lit.Bevel:SetHeight(1)
    lit.Bevel:SetPoint("TOPLEFT", lit, "TOPLEFT", 1, -1)
    lit.Bevel:SetPoint("TOPRIGHT", lit, "TOPRIGHT", -1, -1)
    lit.Base = lit:CreateTexture(nil, "ARTWORK", nil, 2)
    lit.Base:SetTexture(WHITE)
    lit.Base:SetHeight(2)
    lit.Base:SetPoint("BOTTOMLEFT", lit, "BOTTOMLEFT", 1, 1)
    lit.Base:SetPoint("BOTTOMRIGHT", lit, "BOTTOMRIGHT", -1, 1)
    lit.Lift = lit:CreateTexture(nil, "ARTWORK", nil, 3)
    lit.Lift:SetTexture(WHITE)
    lit.Lift:SetPoint("TOPLEFT", lit, "TOPLEFT", 1, -1)
    lit.Lift:SetPoint("BOTTOMRIGHT", lit, "BOTTOMRIGHT", -1, 1)
    lit.Lift:Hide()
    lit:Hide()
    lit.on = false
    btn.Lit = lit
    -- The glyph and the words above the plate, so one texture and one
    -- label of Postbox's own serve both states: the words never change
    -- font, size or place when it is pressed, only their ink. The button's
    -- own caption stays empty (a skin re-fonts it; nothing reads it).
    local markHolder = CreateFrame("Frame", nil, art)
    markHolder:SetAllPoints(btn)
    markHolder:SetFrameLevel(lit:GetFrameLevel() + 1)
    local mark = T.Glyph and T.Glyph(markHolder, spec.glyph, 8, "OVERLAY") or nil
    if mark then
      mark.w = math.ceil(mark:GetWidth() or 12)
      btn.Mark = mark
      -- Its breath while on (Rows.Pulse), made once.
      local pulse = mark:CreateAnimationGroup()
      pulse:SetLooping("BOUNCE")
      local fade = pulse:CreateAnimation("Alpha")
      fade:SetFromAlpha(1)
      fade:SetToAlpha(LEAD_PULSE.TO)
      fade:SetDuration(LEAD_PULSE.TIME)
      fade:SetSmoothing("IN_OUT")
      btn.Pulse = pulse
      btn:HookScript("OnShow", Rows.Pulse)
      btn:HookScript("OnHide", LeadHidden)
    end
    local label = T.CreateText(markHolder, "segment", "OVERLAY")
    label:SetWordWrap(false)
    label:SetText(spec.offText)
    btn.Label = label
    btn:SetText("")

    local page = row.col
    while page and page.parent do page = page.parent end
    row.lead = {
      control = btn, minW = 0, get = spec.get, offText = spec.offText, onText = spec.onText,
      apart = false, page = page,
      -- The wider of its two words, and the font and scale it was measured
      -- in (Rows.LeadNeed).
      wordsW = false, wPath = false, wSize = false, wFlags = false, wScale = false,
    }
    return btn
  end

  -- A square button after a dropdown's toggle that plays what the
  -- dropdown chose: Sound on new mail's. It stands at the row's right end,
  -- and the box before it is narrower by it and its gap (Rows.Fit,
  -- `playKeyW`), so the box starts where every dropdown of the column does.
  -- The arrow on a holder of its own, as the arrange mark is (a skin's
  -- button repaint fades the button's own textures), in the caption's ink,
  -- grey while there is nothing to play (State.Tone). The pointer on it
  -- shows the row's own entry.
  local PLAY_W = 22
  local function PlayClick(self)
    local Icon = ns.MinimapButton
    if Icon and Icon.PlayTone then Icon.PlayTone(State.ToneOf(self.__pbTone)) end
  end

  -- `which`: whose sound it plays (State.ToneOf): nil Sound on new mail's,
  -- "sale" Sound on a sale's.
  function Rows.Play(row, which)
    local T = ns.Theme
    local btn = T.CreateButton(nil, row)
    btn:SetSize(PLAY_W, BUTTON_H)
    btn:SetPoint("RIGHT", row, "RIGHT", -CONTROL_R, 0)
    local dd, keyW = row.dd, PLAY_W + LEAD_GAP
    dd:ClearAllPoints()
    dd:SetPoint("RIGHT", btn, "LEFT", -LEAD_GAP, 0)
    dd:SetWidth(row.controlW - keyW)
    row.control:SetWidth(row.controlW - keyW)
    btn:SetText("")
    btn.__pbTone = which
    btn:SetScript("OnClick", PlayClick)
    Wire(btn, row, true)
    local mark = T.Glyph and T.Glyph(ArtHolder(btn), "arrow-right", 8, "OVERLAY") or nil
    if mark then mark:SetPoint("CENTER", btn, "CENTER", 1, 0) end
    btn.Mark = mark
    row.play, row.playKeyW = btn, keyW
    return btn
  end

  function Rows.PaintPlay(row)
    local btn = row and row.play
    local mark = btn and btn.Mark
    if not mark then return end
    ns.Theme.SetColor(mark, btn:IsEnabled() and "textPrimary" or "textDisabled")
  end

  -- A dropdown whose last choice is the player's own words (Bar says'
  -- Custom). Chosen, the dropdown's box turns into a text box in place:
  -- the house's input (Theme.StyleInput, as Character Groups' name box),
  -- with the dropdown's toggle at its right end as a small button wearing
  -- the select's caret, whose click opens the choices as the whole toggle's
  -- did. A click on the box edits the words. Enter, a click anywhere else,
  -- the panel closing and another tab keep them; Escape puts back what was
  -- there before this round of typing -- the choice too, where the round
  -- began by choosing the words. They are stored as they are typed, so the
  -- window's bar and the drawing follow each keystroke. Left empty, the
  -- box says dim the words the bar shows in their place, where it shows
  -- any (`spec.hint`). spec: id (the choice that is the words), max
  -- (letters), getChoice(), getText(), shownText() (as the box shows them),
  -- setText(text), setChoice(id), hint() (nil or a text), changed() (after
  -- a write).
  -- cell.layBox(cell) lays the row out for its choice (State.BarSays, and
  -- Rows.Fit after a toggle's width); Rows.WordsBoxEnable greys it.
  local BOX_X = 8
  local function BoxHint(cell)
    local box = cell.box
    local text = ((box:GetText() or "") == "") and box.spec.hint() or nil
    if text then box.hint:SetText(text) end
    box.hint:SetShown(text ~= nil)
  end

  -- A press anywhere but on the box, while it has the keyboard: the words
  -- are kept, as Enter keeps them. Heard only while it has the keyboard.
  local function BoxPress(watch)
    local box = watch.box
    if not box.wrap:IsMouseOver() then box:ClearFocus() end
  end

  local function BoxFocus(box)
    if not box.round then
      box.round = true
      box.wasChoice, box.wasText = box.spec.getChoice(), box.spec.getText()
    end
    box.watch:RegisterEvent("GLOBAL_MOUSE_DOWN")
    box:HighlightText()
  end

  local function BoxTyped(box, user)
    if user then
      box.spec.setText(box:GetText())
      box.spec.changed()
    end
    BoxHint(box.cell)
  end

  local function BoxLost(box)
    box.watch:UnregisterEvent("GLOBAL_MOUSE_DOWN")
    box:HighlightText(0, 0)
    local undo = box.undo
    box.round, box.undo = nil, nil
    local spec = box.spec
    if undo then
      spec.setChoice(box.wasChoice)
      spec.setText(box.wasText)
    end
    box:SetText(spec.shownText())
    Rows.PaintDropdown(box.cell)
    box.cell.layBox(box.cell)
    spec.changed()
  end

  -- The row as its choice has it: the words' box and the small toggle, or
  -- the dropdown whole. The caret on the small toggle is the select's own
  -- where the look draws one (the Postbox style's, centred on it while it
  -- is small), else one of the same glyph in the same grey.
  local function BoxLay(cell)
    local box = cell.box
    local ok, current = pcall(cell.get)
    local on = ok and current == box.id
    local toggle = cell.control
    local w = cell.controlW or DD_W
    local wrap = box.wrap
    local skinCaret = toggle.__pbCaret
    if on then
      toggle:SetWidth(PLAY_W)
      cell.dd:SetText("")
      wrap:SetWidth(math.max(1, w - PLAY_W - LEAD_GAP))
      if not box:HasFocus() then box:SetText(box.spec.shownText()) end
      wrap:Show()
    else
      if box:HasFocus() then box:ClearFocus() end
      wrap:Hide()
      toggle:SetWidth(w)
    end
    if skinCaret then
      skinCaret:ClearAllPoints()
      if on then
        skinCaret:SetPoint("CENTER", toggle, "CENTER", 0, 0)
      else
        skinCaret:SetPoint("CENTER", toggle, "RIGHT", -9, 0)
      end
    end
    local caret = box.caret
    if on and not skinCaret and not caret then
      local T = ns.Theme
      caret = T.Glyph and T.Glyph(ArtHolder(toggle), "caret", 5, "OVERLAY") or nil
      if caret then caret:SetPoint("CENTER", toggle, "CENTER", 0, 0) end
      box.caret = caret
    end
    if caret then
      caret:SetShown(on and not skinCaret)
      ns.Theme.SetColor(caret, "textDisabled")
      caret:SetAlpha(toggle:IsEnabled() and 1 or 0.5)
    end
    BoxHint(cell)
  end

  function Rows.WordsBox(cell, spec)
    local T = ns.Theme
    local wrap = CreateFrame("Frame", nil, cell, "BackdropTemplate")
    wrap:SetHeight(DD_H)
    wrap:SetPoint("RIGHT", cell.control, "LEFT", -LEAD_GAP, 0)
    local box = CreateFrame("EditBox", nil, wrap)
    T.StyleInput(wrap, box)
    box:SetAutoFocus(false)
    local font = T.FontObject and T.FontObject("bodySmall")
    if font then T.SetBoxFont(box, font) end
    T.SetColor(box, "textPrimary")
    box:SetPoint("TOPLEFT", wrap, "TOPLEFT", BOX_X, -2)
    box:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -BOX_X, 2)
    box:SetMaxLetters(spec.max or 24)
    local hint = T.CreateText(wrap, "placeholder")
    hint:SetPoint("TOPLEFT", wrap, "TOPLEFT", BOX_X, -2)
    hint:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -BOX_X, 2)
    hint:SetJustifyH("LEFT")
    hint:SetJustifyV("MIDDLE")
    hint:SetWordWrap(false)
    hint:Hide()
    box.wrap, box.hint, box.spec, box.cell, box.id = wrap, hint, spec, cell, spec.id
    local watch = CreateFrame("Frame", nil, wrap)
    watch.box = box
    watch:SetScript("OnEvent", BoxPress)
    box.watch = watch
    -- The pointer on either is on the row's control.
    wrap.__pbCell, box.__pbCell = cell, cell
    wrap:EnableMouse(true)
    wrap:SetScript("OnEnter", Rows.ControlEnter)
    wrap:SetScript("OnLeave", Rows.ControlLeave)
    box:SetScript("OnEnter", Rows.ControlEnter)
    box:SetScript("OnLeave", Rows.ControlLeave)
    wrap:SetScript("OnMouseDown", function()
      if box:IsMouseEnabled() then box:SetFocus() end
    end)
    box:SetScript("OnEditFocusGained", BoxFocus)
    box:SetScript("OnEditFocusLost", BoxLost)
    box:SetScript("OnTextChanged", BoxTyped)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", function(self)
      self.undo = true
      self:ClearFocus()
    end)
    -- The panel closing, or another tab: the words kept.
    wrap:SetScript("OnHide", function()
      if box:HasFocus() then box:ClearFocus() end
    end)
    wrap:Hide()
    cell.box, cell.layBox = box, BoxLay
    return box
  end

  -- The words' box greyed with its row: no keyboard, no click, its words
  -- in the disabled grey. Its pointer stays, so the inspector says why.
  function Rows.WordsBoxEnable(cell, on)
    local box = cell.box
    if not box then return end
    if not on and box:HasFocus() then box:ClearFocus() end
    box:EnableMouse(on)
    ns.Theme.SetColor(box, on and "textPrimary" or "textDisabled")
    if box.caret then box.caret:SetAlpha(on and 1 or 0.5) end
  end

  -- Choosing the words from the list: the box takes the keyboard, the round
  -- of typing beginning at the choice that stood before (Escape goes back
  -- to it).
  function Rows.WordsBoxOpen(cell, before)
    local box = cell.box
    box.round = true
    box.wasChoice, box.wasText = before, box.spec.getText()
    cell.layBox(cell)
    box:SetText(box.spec.shownText())
    box:SetFocus()
  end

  -- A second setting on a dropdown's row, a switch of its own: its name and
  -- a checkbox before the dropdown's box, set off from the row's name by a
  -- hairline as a pair's halves are (Bar says' Count). The row's name
  -- leaves it room (Rows.Fit, `playW`), and the boxes keep their column.
  -- Where its name, the row's and the dropdown at its full width will not
  -- fit the row (a long translation, a wide font), it stands on a line of
  -- its own under the dropdown, the row twice as tall, its page stacked
  -- again (Rows.FitSide). The pointer on it shows its own entry (`title`,
  -- `text`, and `why` while it is grey, Rows.SideEnable). spec: title,
  -- text, why (a locale key), get, set(on) [, after(on)].
  local SIDE_GAP = 6
  local function SideClick(self)
    local side = self.__pbSide
    local on = self:GetChecked() and true or false
    side.set(on)
    if side.after then side.after(on) end
    CheckSound(on)
  end

  function Rows.Side(cell, spec)
    local T = ns.Theme
    local frame = CreateFrame("Frame", nil, cell)
    frame:SetHeight(ROW_H)
    -- From the right: the checkbox a name's gap before the box, its name
    -- before it, right-aligned to it.
    local cb = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
    cb:SetSize(CHECK_H, CHECK_H)
    cb:SetPoint("RIGHT", frame, "RIGHT", -NAME_GAP, 0)
    local name = T.CreateText(frame, "label")
    T.SetColor(name, Rows.LabelInk())
    name:SetPoint("RIGHT", cb, "LEFT", -SIDE_GAP, 0)
    name:SetJustifyH("RIGHT")
    name:SetWordWrap(false)
    name:SetText(spec.title)
    cb.__postboxCheck = true
    cb.__label = name
    local line = frame:CreateTexture(nil, "BORDER")
    line:SetWidth(1)
    line:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    line:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    T.FillChrome(line, HAIR_A)
    local entry = Entry(spec.title, spec.text)
    entry.onText = spec.text
    if spec.why then
      entry.offText = Rows.WhyText(spec.text, spec.why)
      entry.why = { [spec.why] = entry.offText }
      Rows.WhyKeep(entry)
    end
    entry.stage, entry.part = cell.entry.stage, cell.entry.part
    local side = {
      frame = frame, name = name, check = cb, line = line, entry = entry, nameText = spec.title,
      get = spec.get, set = spec.set, after = spec.after, apart = false,
    }
    cb.__pbSide = side
    frame.__pbCell, cb.__pbCell = cell, cell
    frame.__pbEntry, cb.__pbEntry = entry, entry
    frame:EnableMouse(true)
    if frame.SetPropagateMouseClicks then frame:SetPropagateMouseClicks(true) end
    frame:SetScript("OnEnter", ControlEnter)
    frame:SetScript("OnLeave", ControlLeave)
    Wire(cb, cell)
    cb:SetScript("OnClick", SideClick)
    local page = spec.col
    while page and page.parent do page = page.parent end
    side.page = page
    cell.side = side
    Rows.PaintSide(cell)
    return side
  end

  function Rows.PaintSide(cell)
    local side = cell and cell.side
    if not side then return end
    local ok, on = pcall(side.get)
    side.check:SetChecked(ok and on and true or false)
  end

  -- The side switch greyed with its row: no click, its name grey, its
  -- entry saying why.
  function Rows.SideEnable(cell, on)
    local side = cell and cell.side
    if not side then return end
    side.check:SetEnabled(on)
    ns.Theme.SetColor(side.name, on and Rows.LabelInk() or "textDisabled")
    local entry = side.entry
    local text = on and entry.onText or (entry.offText or entry.onText)
    if entry.text ~= text then
      entry.text = text
      if S.shown == entry then
        S.shown = false
        Insp.Show(entry)
      end
    end
  end

  -- Where the side switch stands, and the room it takes from the row's
  -- name: before the dropdown's box, or on a line of its own under it where
  -- the row's name, it and the box at its full width will not fit.
  -- Answers the room (`playW`) the row's first line keeps for it.
  function Rows.FitSide(cell)
    local side = cell.side
    side.name:SetText(side.nameText)
    local sideW = NAME_GAP + TextW(side.name) + SIDE_GAP + CHECK_H + NAME_GAP
    cell.Name:SetText(cell.nameText)
    local inner = cell.w - NAME_X - CONTROL_R
    local apart = TextW(cell.Name) + NAME_GAP + sideW + DD_W > inner
    if apart ~= side.apart then
      side.apart = apart
      local h = apart and 2 * ROW_H or ROW_H
      cell:SetHeight(h)
      cell.item.h = h
      Rows.Restack({ [side.page] = true })
    end
    local frame = side.frame
    frame:SetWidth(sideW)
    frame:ClearAllPoints()
    if apart then
      frame:SetPoint("TOPRIGHT", cell, "TOPRIGHT", -CONTROL_R, -ROW_H)
    else
      frame:SetPoint("TOPRIGHT", cell, "TOPRIGHT", -(CONTROL_R + DD_W), 0)
    end
    side.line:SetShown(not apart)
    -- The row's name and its dropdown on the first line, whatever its height.
    if cell.Name then
      cell.Name:ClearAllPoints()
      cell.Name:SetPoint("LEFT", cell, "TOPLEFT", NAME_X, -ROW_H / 2)
    end
    if cell.dd then
      cell.dd:ClearAllPoints()
      cell.dd:SetPoint("RIGHT", cell, "TOPRIGHT", -CONTROL_R, -ROW_H / 2)
    end
    return apart and 0 or sideW
  end

  -- A quiet line across the row, centred: something to know, not a setting.
  -- A note is never greyed (Rows.SetEnabled) and says no "turn on" words in
  -- a grey block (Rows.EndBlock), and it is not in the options search
  -- (Find.Index).
  function Rows.Note(col, text, title, desc)
    local row = Rows.New(col, ROW_H)
    Rows.Cell(col, row, ROW_W, title, desc, "secondary")
    row.Name:ClearAllPoints()
    row.kind = "note"
    row.Name:SetPoint("CENTER", row, "CENTER", 0, 0)
    row.Name:SetJustifyH("CENTER")
    row.Name:SetText(text)
    row.nameText = text
    return row
  end

  -- A group's heading: its name and a rule in the accent to the row's end.
  -- The rule is the accent as a mark (Theme's "accent" on a texture): the
  -- contrast guard's tone, 3:1 on the plates the list's own ground is
  -- darker than (lighter, on a light palette), drawn solid, so it reads in
  -- every look -- Light mode, a pale or dark host accent, EllesmereUI's
  -- white -- where the accent at a third of its alpha all but vanished.
  function Rows.Group(col, title)
    local T = ns.Theme
    local head = CreateFrame("Frame", nil, col.frame)
    head:SetHeight(GROUP_H)
    head:SetPoint("TOPLEFT", col.frame, "TOPLEFT", 0, col.y)
    head:SetPoint("TOPRIGHT", col.frame, "TOPRIGHT", 0, col.y)
    local text = T.CreateText(head, "heading")
    text:SetPoint("BOTTOMLEFT", head, "BOTTOMLEFT", NAME_X, 5)
    text:SetWordWrap(false)
    text:SetText(title)
    col.items[#col.items + 1] = { frame = head, h = GROUP_H }
    local rule = head:CreateTexture(nil, "ARTWORK")
    rule:SetHeight(1)
    rule:SetPoint("LEFT", text, "RIGHT", NAME_GAP, -1)
    T.FillColor(rule, "accent")
    -- Tagged for a skin's walk: a group's heading and its rule.
    head.Text, head.Rule, head.__pbGroupHead = text, rule, true
    S.groups[#S.groups + 1] = head
    -- The rows under it are its, for Find a setting (Rows.Cell).
    S.groupNow = title
    if col.heads then col.heads[#col.heads + 1] = head end
    col.y = col.y - GROUP_H
    col.first = true
    return head
  end

  -- A heading in the accent, or grey with its block's rows (head.off).
  function Rows.PaintGroup(head)
    local T = ns.Theme
    T.SetColor(head.Text, head.off and "textDisabled" or "accent")
    T.FillColor(head.Rule, head.off and "textDisabled" or "accent")
    -- A skin's own rule beside the heading (the Blizzard style's) follows.
    if head.__pbPaintRule then head.__pbPaintRule(head) end
  end

  -- Greyed in colour and alpha together, and not clickable; its motion
  -- scripts stay, so the inspector and the tooltip still say what it does.
  -- Where it can say why it is grey (Rows.Why, Rows.Block), its text says
  -- it: what turns its block on while the block is grey, else what turns
  -- the row on -- `why`, the reason that holds, where it has more than one.
  -- The inspector says it again where it is showing it.
  function Rows.SetEnabled(cell, on, why)
    local entry = cell.entry
    if why and entry and entry.why and entry.why[why] then entry.offText = entry.why[why] end
    local control = cell.control
    if cell.kind == "slider" then
      SliderLook(cell, on)
    elseif control and control.SetEnabled then
      control:SetEnabled(on)
      -- A caption of our own goes grey with its button (its OnDisable does
      -- it too; a button already off fires none).
      if control.Caption then Rows.PaintCaption(control) end
      -- A select's caret, where the look draws one, follows it too.
      if control.__pbCaret and ns.PostboxSkin then ns.PostboxSkin.PaintCaret(control) end
    end
    local more = cell.more
    if more and more.SetEnabled then more:SetEnabled(on) end
    if cell.kind ~= "note" and cell.Name then
      ns.Theme.SetColor(cell.Name, on and Rows.LabelInk() or "textDisabled")
    end
    Rows.Say(cell, on)
  end

  -- What a row's text says, live or grey (Rows.SetEnabled): its own, or
  -- its own and why it is grey. Also for a row that stays live while one
  -- of its choices is set aside (State.MinimapRows: When to show's Mail on
  -- any character), which says why without greying.
  function Rows.Say(cell, on)
    local entry = cell.entry
    local text = entry and entry.onText
    if not text then return end
    if not on then
      if cell.blockOff then text = entry.blockText or text else text = entry.offText or text end
    end
    if entry.text ~= text then
      entry.text = text
      if S.shown == entry then
        S.shown = false
        Insp.Show(entry)
      end
    end
  end

  -- Its rows' names and controls in their disabled colours, at full
  -- strength: a text dimmed by its alpha is read on whatever it lets through.
  function Rows.SetBlock(block, on)
    if not block then return end
    for i = 1, #block.cells do
      local cell = block.cells[i]
      cell.blockOff = not on
      Rows.SetEnabled(cell, on)
    end
    local heads = block.heads
    for i = 1, #heads do
      heads[i].off = not on
      Rows.PaintGroup(heads[i])
    end
    if not on then ns.Core.UI.Dropdown.CloseAll() end
  end

  -- A push button sized to its caption, as its own font draws it now, and
  -- to the mark before it where it has one, the two centred as one; never
  -- narrower than the row's minW, and wider wherever its caption needs it,
  -- so no translation is cut short. The caption keeps no width of its own:
  -- a button puts its state's font back on it at every enable and disable,
  -- and a width frozen in one font cut the caption short in another.
  -- Answers the button's width.
  -- A button row's own button (Rows.Button), its caption a label of our
  -- own: the icon and the caption centred as one in the room left of the
  -- chevron, with a button's padding each side. With a least width
  -- (`minW`, the openers' and Arrange's: the dropdowns' column) that is
  -- the button's width, and a caption that cannot fit the room it leaves
  -- is cut short there and said whole on hover (Tip.Value); without one,
  -- the button is as wide as its contents. Measured in the label's font as
  -- it is now, on every open and after a font change (Rows.Fit).
  local function FitCaption(cell, fit)
    local btn = cell.control
    local label = btn.Caption
    -- In the state font the skins' pass left on the button (a host may
    -- re-font it after build), before it is measured.
    Rows.PaintCaption(btn)
    fit = fit or BUTTON_FIT
    local pad = fit.padding / 2
    local icon, chev = btn.Icon, btn.Chev
    local inkL, inkW = 0, 0
    if icon then inkL, inkW = Rows.IconInk(icon) end
    local after = icon and icon.after
    local lead = icon and not after and (inkW + ICON.GAP) or 0
    local tail = chev and (chev.w + CHEVRON_R + CHEVRON_GAP - pad) or 0
    if tail < 0 then tail = 0 end
    -- A mark after the words (Rows.Button `glyphAfter`) is part of the
    -- unit centred, ICON.GAP after the caption's last letter; the caption
    -- fits the room left beside it, so it never pushes the mark off.
    if after then tail = tail + ICON.GAP + inkW end
    label:SetText(btn.captionText)
    local whole = TextW(label)
    local width = cell.minW
    if not width or width <= 0 then width = math.max(fit.minWidth, whole + 2 * pad + lead + tail) end
    width = math.floor(width + 0.5)
    local room = math.max(1, width - 2 * pad - lead - tail)
    ns.Theme.FitText(label, room, btn.captionText, btn)
    local capW = math.min(whole, room)
    label:SetWidth(math.max(1, capW))
    if math.abs((btn:GetWidth() or 0) - width) > 0.5 then btn:SetWidth(width) end
    local x = math.floor(pad + (width - 2 * pad - tail - lead - capW) / 2 + 0.5)
    label:ClearAllPoints()
    label:SetPoint("LEFT", btn, "LEFT", x + lead, 0)
    if icon then
      icon:ClearAllPoints()
      -- The ink's first column on x: the texture's clear margin stands
      -- before it, inside the button's padding. After the words, on the
      -- caption's end and its gap.
      local ix = x - inkL
      if after then ix = x + capW + ICON.GAP - inkL end
      if icon.dots then
        icon:SetPoint("LEFT", btn, "LEFT", ix, 0)
      else
        icon:SetPoint("TOPLEFT", btn, "TOPLEFT", ix, -Rows.IconTop(btn, label, icon))
      end
    end
    return width
  end

  local function FitButton(cell, fit)
    local T = ns.Theme
    local btn = cell.control
    if btn.Caption then return FitCaption(cell, fit) end
    local width = T.SizeToText(btn, fit or BUTTON_FIT)
    local mark, chev = btn.Mark, btn.Chev
    local lead = mark and (mark.w + 6) or 0
    -- A chevron's room: the caption keeps its padding clear of it.
    local tail = chev and (chev.w + CHEVRON_R + CHEVRON_GAP - (fit or BUTTON_FIT).padding / 2) or 0
    if tail < 0 then tail = 0 end
    local want = math.max(cell.minW or 0, width + lead + tail)
    if want ~= width then btn:SetWidth(want) end
    width = want
    if not (mark or chev) then return width end
    local fs = btn:GetFontString()
    if fs then
      fs:ClearAllPoints()
      fs:SetPoint("CENTER", btn, "CENTER", (lead - tail) / 2, 0)
      if mark then
        mark:ClearAllPoints()
        mark:SetPoint("CENTER", fs, "LEFT", -(6 + mark.w / 2), 0)
      end
    end
    return width
  end

  -- A plain button row fitted again after its caption changed: the button
  -- to its words, the name to what is left (as Rows.Fit does on an open).
  function Rows.FitButtonRow(cell)
    local inner = cell.w - NAME_X - CONTROL_R
    local controlW = FitButton(cell)
    ns.Theme.FitText(cell.Name, inner - controlW - NAME_GAP, cell.nameText, cell)
  end

  -- A button row's caption says `text` now (Rows.Button): its words, the
  -- row fitted to them again; nothing where they are the same.
  function Rows.SetCaption(cell, text)
    local btn = cell and cell.button
    if not (btn and btn.Caption) or btn.captionText == text then return end
    btn.captionText = text
    Rows.FitButtonRow(cell)
  end

  -- The width a lead needs (Rows.Lead): its glyph and the wider of its two
  -- words with `fit`'s padding (a button's, BUTTON_FIT), so it is one
  -- width on and off and nothing beside it moves when it turns. Both words
  -- are measured on its own label, in the font it is drawn in, once each
  -- time that font, its size or the scale moves, the label's words put
  -- back after; between, a paint reads the width kept.
  function Rows.LeadNeed(lead, fit)
    local btn = lead.control
    local label, mark = btn.Label, btn.Mark
    local path, size, flags = label:GetFont()
    local scale = label:GetEffectiveScale()
    if not (lead.wordsW and lead.wPath == path and lead.wSize == size and lead.wFlags == flags
            and lead.wScale == scale) then
      local now = label:GetText()
      label:SetText(lead.offText)
      local a = TextW(label)
      label:SetText(lead.onText)
      local b = TextW(label)
      label:SetText(now)
      -- Nothing measured is a font still loading, not an answer.
      if a > 0 or b > 0 then
        lead.wordsW = math.max(a, b)
        lead.wPath, lead.wSize, lead.wFlags, lead.wScale = path, size, flags, scale
      else
        lead.wordsW = false
        return (fit or BUTTON_FIT).minWidth
      end
    end
    local w = mark and (mark.w + 6) or 0
    fit = fit or BUTTON_FIT
    return math.max(fit.minWidth, w + lead.wordsW + fit.padding)
  end

  -- A button row's lead lit or not, from its `get` (Rows.Lead): its words,
  -- `offText` or `onText`, and on, the selected plate the window's
  -- segments wear -- their style's tokens where it gives them, the
  -- palette's otherwise, as the arrange key's lit Done (Arrange.lua,
  -- AR.PaintToggle) -- ringed and washed in the accent, with the glyph and the words in the accent's
  -- selected-caption tone, the glyph breathing (Rows.Pulse). Off, the
  -- button's own look, the glyph in the caption's ink as the arrange
  -- icon's. Either way the glyph and the words centred as one on a button
  -- as wide as the wider words need (Rows.LeadNeed).
  function Rows.PaintLead(cell)
    local lead = cell and cell.lead
    if not lead then return end
    local T = ns.Theme
    local btn, mark = lead.control, lead.control.Mark
    local lit, label = btn.Lit, btn.Label
    local ok, on = pcall(lead.get)
    on = ok and on and true or false
    local words = on and lead.onText or lead.offText
    if label:GetText() ~= words then label:SetText(words) end
    local w = mark and mark.w or 0
    local gap = mark and 6 or 0
    local total = w + gap + TextW(label)
    local width = math.max(lead.minW or 0, Rows.LeadNeed(lead, lead.fit))
    if math.abs((btn:GetWidth() or 0) - width) > 0.5 then btn:SetWidth(width) end
    local x = math.floor((width - total) / 2 + 0.5)
    label:ClearAllPoints()
    label:SetPoint("LEFT", btn, "LEFT", x + w + gap, 0)
    if mark then
      -- Its middle on the words' capitals, as a button row's icon
      -- (Rows.IconTop): centred on the button it stood a pixel off them
      -- in some faces and sizes.
      mark:ClearAllPoints()
      mark:SetPoint("TOPLEFT", btn, "TOPLEFT", x, -Rows.IconTop(btn, label, mark))
    end
    lit.on = on
    Rows.Pulse(btn)
    -- A skin that draws the lit state on the button itself (the Blizzard
    -- style: held down) takes it, and says so; no other look answers.
    local skin = ns.Skin
    if skin and type(skin.PaintLead) == "function" and skin.PaintLead(btn, label, mark, on) then return end
    if not on then
      lit:Hide()
      lit.Lift:Hide()
      -- Off: the button's own look, the glyph and the words in the
      -- caption's ink.
      T.SetColor(label, "textPrimary", "button")
      if mark then T.SetColor(mark, "textPrimary", "button") end
      return
    end
    local tok = T.VariantTokens and T.VariantTokens("segment") or nil
    local C = tok or T.Colors
    local ground = tok and "tabSelected" or "plateSelected"
    local fill, bevel, lift = C.plateSelected, C.plateBevel, C.plateHighlight
    -- Whole: the button's own caption under it never shows through.
    lit.Fill:SetVertexColor(fill[1], fill[2], fill[3], 1)
    -- Its ring in the accent's mark tone, whole, as the arrange mode's own
    -- Test mail switch is lit (Arrange.lua, AR.Test.Paint), and a wash of
    -- the accent at least LEAD_LIT.WASH strong over the plate, so on is
    -- told from off at a glance in every look -- a selected tab's plate
    -- (the Postbox style's Dark has neither a wash nor a lit ring) is the
    -- resting button's grey with a line under it. The fill is whole, so
    -- neither depends on the window's opacity.
    local r, g, b = T.GetAccentTone("mark")
    for i = 1, 4 do lit.Ring[i]:SetVertexColor(r, g, b, 1) end
    r, g, b = T.GetAccentTone("base")
    lit.Wash:SetVertexColor(r, g, b, math.max(C.accentWash[4] or 0, LEAD_LIT.WASH))
    -- The underline is a mark: on a light palette the accent's mark tone,
    -- 3:1 on the plate, as a selected tab's is.
    if T.IsLight and T.IsLight() then
      r, g, b = T.GetAccentTone("mark")
    else
      r, g, b = T.GetAccent()
    end
    lit.Base:SetVertexColor(r, g, b, 1)
    lit.Bevel:SetVertexColor(bevel[1], bevel[2], bevel[3], bevel[4])
    lit.Lift:SetVertexColor(lift[1], lift[2], lift[3], lift[4])
    lit.Lift:SetShown(btn.hover and true or false)
    T.SetColor(label, "accentBright", ground)
    if mark then T.SetColor(mark, "accentBright", ground) end
    lit:Show()
  end

  -- A button row with a lead (Rows.Lead): the row's own button and its lead
  -- share the column one button fills (the row's least width, the
  -- dropdowns'), the row's own first and the lead after it, LEAD_GAP
  -- apart, each at its caption's width with half a button's padding
  -- (PAIR_FIT) and the column's spare shared between them -- so the pair is
  -- exactly as wide as the dropdowns under it. A pair whose captions
  -- outgrow the column takes the room it needs; and where the row's name
  -- and the pair no longer fit the row (a long translation, a wide font),
  -- the lead stands on a line of its own under the button, the two one
  -- column at the row's least width or wider, in a row twice as tall,
  -- which the page is stacked again for. Answers the width the row's name
  -- has to leave its controls.
  function Rows.FitLead(cell, inner)
    local lead = cell.lead
    local btn = lead.control
    -- The row's own least width, as it was given.
    local base = lead.ownMinW
    if base == nil then
      base = cell.minW or 0
      lead.ownMinW = base
    end
    cell.minW, lead.minW = 0, 0
    local ownW = FitButton(cell, PAIR_FIT)
    -- The lead at the wider of its words (Rows.LeadNeed); its width is
    -- set where it is painted (Rows.PaintLead, below), from its minW.
    local leadW = Rows.LeadNeed(lead, PAIR_FIT)
    cell.Name:SetText(cell.nameText)
    local need = ownW + LEAD_GAP + leadW
    local pair = math.max(base, need)
    local apart = TextW(cell.Name) + NAME_GAP + pair > inner
    local controlW
    lead.fit = (not apart) and PAIR_FIT or nil
    if apart then
      local column = math.max(base, FitButton(cell), Rows.LeadNeed(lead))
      cell.minW, lead.minW = column, column
      FitButton(cell)
      controlW = column
    else
      local first = ownW + math.floor((pair - need) / 2)
      cell.minW, lead.minW = first, pair - LEAD_GAP - first
      FitButton(cell, PAIR_FIT)
      controlW = pair
    end
    if apart ~= lead.apart then
      lead.apart = apart
      local h = apart and 2 * ROW_H or ROW_H
      cell:SetHeight(h)
      cell.item.h = h
      Rows.Restack({ [lead.page] = true })
    end
    -- The name on the first line; the row's own button before the lead,
    -- or over it.
    cell.Name:ClearAllPoints()
    cell.Name:SetPoint("LEFT", cell, "TOPLEFT", NAME_X, -ROW_H / 2)
    cell.button:ClearAllPoints()
    btn:ClearAllPoints()
    if apart then
      cell.button:SetPoint("RIGHT", cell, "TOPRIGHT", -CONTROL_R, -ROW_H / 2)
      btn:SetPoint("RIGHT", cell, "TOPRIGHT", -CONTROL_R, -ROW_H * 1.5)
    else
      btn:SetPoint("RIGHT", cell, "TOPRIGHT", -CONTROL_R, -ROW_H / 2)
      cell.button:SetPoint("RIGHT", btn, "LEFT", -LEAD_GAP, 0)
    end
    Rows.PaintLead(cell)
    return controlW
  end

  -- Measured on every open, after the skins have had their say about
  -- fonts, and in whatever language the client speaks, and again after a
  -- font change (the skins' RefitScreens). The normal case keeps its look:
  -- a pair whose name will not fit its half comes apart (Rows.FitPairs);
  -- every dropdown is DD_W wide, so a page's dropdowns line up as one
  -- column whatever their values: a value too long for the box is cut
  -- short in it (the select's own fitter) and said whole on hover, and its
  -- list opens as wide as its widest value (the select's list fits its
  -- items); Sound on new mail's play button stands after its box, in the
  -- column's room, so the box starts with the others and is narrower by
  -- the button (Rows.Play). A name that would
  -- reach the dropdown beside it narrows that toggle, down to DD_MIN_W
  -- (a long translation), and only past that is the name cut short -- the
  -- inspector's title still carries it whole.
  function Rows.Fit()
    local T = ns.Theme
    Rows.FitPairs()
    local cells = S.cells
    for i = 1, #cells do
      local cell = cells[i]
      local kind = cell.kind
      -- A switch of its own before the dropdown (Rows.Side): where it stands.
      if cell.side then cell.playW = Rows.FitSide(cell) end
      local inner = cell.w - NAME_X - CONTROL_R - (cell.playW or 0)
      if kind == "note" then
        T.FitText(cell.Name, inner - NAME_X, cell.nameText, cell)
      else
        local controlW = cell.controlW or 0
        if kind == "dropdown" then
          local want = DD_W
          local nameW = TextW(cell.Name)
          if nameW + NAME_GAP + DD_W > inner then
            want = math.max(DD_MIN_W, inner - nameW - NAME_GAP)
          end
          if cell.controlW ~= want then
            cell.controlW = want
            -- The play key after the box takes its room from it (Rows.Play).
            local box = want - (cell.playKeyW or 0)
            cell.dd:SetWidth(box)
            cell.control:SetWidth(box)
          end
          if cell.layBox then cell.layBox(cell) end
          controlW = want
        elseif kind == "button" then
          if cell.lead then
            controlW = Rows.FitLead(cell, inner)
          else
            controlW = FitButton(cell)
          end
        end
        T.FitText(cell.Name, inner - controlW - NAME_GAP, cell.nameText, cell)
      end
    end
    for i = 1, #S.groups do
      local head = S.groups[i]
      head.Rule:SetWidth(math.max(0, ROW_W - NAME_X - CONTROL_R - NAME_GAP - TextW(head.Text)))
      T.FillColor(head.Rule, head.off and "textDisabled" or "accent")
    end
  end
end

-------------------------------------------------------------
-- The summary (Dash): "Mail in your mailboxes"
--
-- General's card, across the top of the body over its settings and its
-- inspector, a step lighter than the panel, under a strip a further step
-- lighter that names it and says how old it is. On its left every
-- character's mail as each box was last seen (MailMemory.Dashboard), one
-- 28-high line each on the Mail tab's own alternating stripes -- each name
-- in its class colour, a time short of it in amber with the rows' own
-- expiry mark, the gold with the Mail tab's coin after it, as its totals
-- band writes gold -- and, on a foot strip in the head strip's tone, the
-- total over every one of them ("1 character" over one). On its right, in
-- the inspector's column, the three ways into the windows the account
-- builds, one lifted tile each, the three centred in the card's height, as
-- much room over the first and under the last as between two: Mail Memory,
-- Character Groups and Manage Recipients, a hairline the card's height
-- under the strip between them and the list. A click
-- on a character opens that character's box in Mail Memory
-- (MailMemory.OpenCharacter).
--
-- Ruled to the foot, at one height: the list shows three lines, always, so
-- the card is 158 tall whatever the settings under it need, and a setting
-- added to General later never squeezes it (the page's need counts the
-- card, Rows.PageNeed). Three is the fewest that hold the three tiles
-- (156 with their four gaps, the card's height inside its edges). Under a
-- short list the
-- stripes run on, empty, to the foot strip. Past three lines the list
-- scrolls under the column
-- headings, which stay put with the foot strip, on the Mail tab's slim bar
-- (Theme.SlimScrollBar), which is there only while there is more to see;
-- the lines then stop short of it, and the columns and the total move left
-- with them. The wheel scrolls it a line a step, and only over the list
-- (the list's own scroll frame). At most twenty characters are listed
-- (MailMemory picks them: the mail short of time first, then the most
-- recently seen); past them one more line says "+N more in Mail Memory"
-- and opens it. With nothing to add up -- Mail Memory off, no box seen
-- yet, no mail anywhere -- the list's side is one sentence saying so,
-- never a row of zeros, and the tiles stay.
--
-- Light: read only while General is shown (Ctx.general's paint), and its
-- words made again only when what they are made from has moved -- the
-- summary's generation, the warning ink, Expiry marks, an open of the
-- panel (the fonts) -- so a repaint with nothing new sets nothing. At most
-- 21 line frames (twenty characters and the +N line), each made the first
-- time the list reaches it and kept; the empty ruled lines are the same
-- frames, bare. A scroll moves the scroll child and rebinds nothing. Only
-- flat textures; amber only for mail short of time.
-------------------------------------------------------------
do
  -- The strip, the columns' headings, the gap between two figures and the
  -- sentence's padding.
  local HEAD_H, COLS_H, GAP, MSG_PAD = GROUP_H, 18, 18, 8
  -- The 7-day card under this one (Week.Build), one line: its height; the
  -- gaps between a figure's label and its value and between two figures
  -- (the title keeps GAP before the first); the gap before the switch, and
  -- the switch's size (the search boxes' every-character toggle, 14).
  local Week = { LINE = ROW_H, LABEL_GAP = 4, FIG_GAP = 16, SWITCH_GAP = 14, SWITCH_W = 14,
    LABELS = { "OPT_WEEK_EARNED", "OPT_WEEK_SPENT", "OPT_WEEK_COLLECTED", "OPT_WEEK_SENT" },
    -- What the figures were last made from; the card's shows, counted.
    made = { writes = false, who = false, off = false, open = false, shown = false, up = false, down = false },
    shown = 0,
    -- Each paint's widths: the labels' whole, their room, the values'.
    -- Four slots each, made once.
    lw = { 0, 0, 0, 0 }, room = { 0, 0, 0, 0 }, vw = { 0, 0, 0, 0 },
    -- Where each letter of a name being cut ends (Week.CutName), refilled.
    cutEnds = {},
    -- The line's forms, tried in turn until one fits (Week.Fit): which
    -- labels each keeps -- Earned, Spent, Collected, Sent. All four; then
    -- Collected's and Sent's, Earned's and Spent's figures saying what they
    -- are by their inks and coins (and their tooltips' titles); then none.
    FORMS = { { true, true, true, true }, { false, false, true, true }, { false, false, false, false } } }
  Week.H = 1 + Week.LINE + 1
  Dash.Week = Week
  -- The lines the list shows: three, the fewest that hold the tiles.
  local LINES = 3
  -- The card less its lines: its edges, the strip, the headings and the
  -- foot strip.
  local FIXED = 1 + HEAD_H + COLS_H + ROW_H + 1
  -- The card's one height (158): its three lines.
  Dash.H = FIXED + LINES * ROW_H
  -- The tiles' column, three of the inspector's tiles one over the other,
  -- a block of their own beside the table: no strip over them (the strip
  -- and its note are the table's, over the list's side alone), 6 apart
  -- (the inspector's drawings keep their 8), the three centred in the
  -- card's height inside its edges, as far from them as from each other:
  -- 6 + 44 + 6 + 44 + 6 + 44 + 6 is the 156 inside them (TILE_H), and across
  -- the column between the hairline that splits the card (SPLIT_X, in the
  -- middle of the gap between the list and the inspector) and the card's
  -- right edge, inside it: the same room each side, an odd unit going
  -- right.
  local SPLIT_X = LIST_W + BODY_GAP / 2 - 1
  local CARD_W = LIST_W + BODY_GAP + INSP_W
  local TILES_X = SPLIT_X + 1 + math.floor((CARD_W - 1 - (SPLIT_X + 1) - CTX_W) / 2)
  local TILE_GAP = 6
  local TILES_TOP = 1 + math.floor((Dash.H - 2 - 3 * TILE_H - 2 * TILE_GAP) / 2)
  -- The list's side, from the card's edge to the hairline that splits the
  -- card: the strip, the headings, the lines and the foot strip all run
  -- across it. While the list scrolls, its slim bar stands at the side's
  -- right, and the headings, the lines and the foot's figures give way by
  -- the strip it takes (S.dash.gutter, measured from the bar at Build).
  local SIDE_W = SPLIT_X - 1
  -- The card's ground a step over the panel's; the strip and the foot strip
  -- a further step over that (8% in all: #18191c over Postbox Dark's
  -- #0b0b0d). Chrome, so neutral under every look and palette.
  local LIFT_A, STRIP_A = 0.04, 0.04
  -- Each figure column's least width, from the row's right: Seen, Soonest,
  -- Gold, Mail (the mockup's). A longer heading or figure widens its own.
  local MIN_W = { 40, 52, 64, 30 }
  local FIELDS = { "Seen", "Soon", "Gold", "Mail" }
  local HEADS = { "OPT_DASH_COL_SEEN", "OPT_DASH_COL_SOON", "OPT_DASH_COL_GOLD", "OPT_DASH_COL_MAIL" }
  local DASH = "\226\128\148"
  -- What the words were last made from, and the columns as they stand.
  local made = { gen = false, marks = false, ink = false, open = false }
  local widths, rights = { 0, 0, 0, 0 }, { 0, 0, 0, 0 }

  local function Enter(self)
    if Rows.Held(self, Enter) then return end
    Rows.Hover(self)
  end

  local function Leave(self)
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(self)
  end

  -- Mail Memory's tile, and the line that folds the rest: the window, on
  -- the character being played (or, off, the line saying where to turn it
  -- on).
  local function OpenClick()
    local MM = ns.MailMemory
    if MM and type(MM.OpenCharacter) == "function" then MM.OpenCharacter(nil) end
  end

  -- A character's line opens its box; the +N line, Mail Memory.
  local function Click(self)
    local MM = ns.MailMemory
    if self.realm then
      if MM and type(MM.OpenCharacter) == "function" then MM.OpenCharacter(self.realm, self.name) end
    elseif self.more then
      OpenClick()
    end
  end

  -- A line's wash is its stripe in the hover's shade, as the Mail tab's
  -- rows have it: the two never stack. Rows.Hover and Rows.Unhover show and
  -- hide it like any cell's.
  local function WashShow(self) ns.Theme.FillColor(self.line.Stripe, "stripeHover") end
  local function WashHide(self) ns.Theme.FillColor(self.line.Stripe, self.line.parity) end

  -- A place the pointer rests on: the summary's text in the inspector, the
  -- wash; `hair`, a hairline over it.
  local function Spot(parent, kind, height, hair)
    local T = ns.Theme
    local f = CreateFrame(kind, nil, parent)
    f:SetHeight(height)
    if hair then
      local line = f:CreateTexture(nil, "BORDER")
      line:SetHeight(1)
      line:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
      line:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
      T.FillChrome(line, HAIR_A)
    end
    local wash = f:CreateTexture(nil, "BACKGROUND")
    wash:SetAllPoints()
    T.FillChrome(wash, WASH_A)
    wash:Hide()
    f.Wash, f.entry = wash, S.dashEntry
    f:EnableMouse(true)
    -- A click passes on where there is nothing to click, so the panel
    -- still drags from here.
    if kind == "Frame" and f.SetPropagateMouseClicks then f:SetPropagateMouseClicks(true) end
    f:SetScript("OnEnter", Enter)
    f:SetScript("OnLeave", Leave)
    return f
  end

  local function Text(parent, role, justify)
    local fs = ns.Theme.CreateText(parent, role)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
  end

  -- A line of the list's figures: a name and the four figures from the
  -- right, the names placed by Fill.
  local function Figures(f)
    f.Name = Text(f, "value")
    f.Name:SetPoint("LEFT", f, "LEFT", NAME_X, 0)
    for j = 1, #FIELDS do f[FIELDS[j]] = Text(f, "value", "RIGHT") end
    return f
  end

  -- No mail waiting on any character (Fill): a quiet state in place of the
  -- table, centred in the list's side under the strip (Build's `quiet`):
  -- Phosphor's tray at 28 in muted chrome, "Nothing waiting", and under it
  -- one muted fact from the characters Mail Memory has already listed
  -- (MailMemory.Characters, the list the summary was made from; the hidden
  -- left out): with several boxes seen, how many and the most recent, when
  -- and on whom (the name in its class colour, as the lines have it); with
  -- one, when alone; with none, no fact, and the mark and the line close up
  -- round the middle. The fact keeps to one line, cut by the house fit rule
  -- with the whole in a tooltip. Anchored again only when the fact comes or
  -- goes; painted from tokens, so a palette or look change repaints it.
  --   W     the list's side less a unit, even, so the middle is on a whole unit
  --   H     the card under the strip, inside its edges
  --   Y     each part's middle above the area's, with the fact and without
  local Quiet = { MARK = 28, W = SPLIT_X - 2, H = Dash.H - 2 - HEAD_H,
    Y = { [true] = { 22, -6, -26 }, [false] = { 12, -16 } } }
  Quiet.TEXT_W = Quiet.W - 2 * NAME_X

  function Quiet.Enter(self)
    if Rows.Held(self, Quiet.Enter) then return end
    Rows.Hover(self)
    if self.__pbOverflowText then
      local T = ns.Theme
      T.TipBegin(self, "ANCHOR_TOP")
      T.TipTitle(self.__pbOverflowText)
      GameTooltip:Show()
    end
  end

  function Quiet.Leave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(self)
  end

  -- -> the fact's words, or nil when no box has been seen.
  function Quiet.Words()
    local MM = ns.MailMemory
    local all = MM and type(MM.Characters) == "function" and MM.Characters() or nil
    local CT = ns.CollectTab
    local age = CT and CT.HistoryAge
    if not (all and age) then return nil end
    local count, last, realm, name = 0, 0, nil, nil
    for i = 1, #all do
      local st = all[i]
      local at = st.seenAt
      if at and not st.hidden then
        count = count + 1
        if at > last then last, realm, name = at, st.realm, st.name end
      end
    end
    if count == 0 then return nil end
    local ago = age(time() - last, "plain")
    if count == 1 then return L("OPT_DASH_QUIET_LAST", ago) end
    local shown = MM.ClassName and MM.ClassName(realm, name) or name
    return ns.Plural("OPT_DASH_QUIET_FACT", count, ago, shown)
  end

  function Quiet.Fill(q)
    local T = ns.Theme
    local words = Quiet.Words()
    local has = words ~= nil
    if q.hasFact ~= has then
      q.hasFact = has
      local y = Quiet.Y[has]
      if q.Mark then
        q.Mark:ClearAllPoints()
        q.Mark:SetPoint("CENTER", q, "CENTER", 0, y[1])
      end
      q.Line:ClearAllPoints()
      q.Line:SetPoint("CENTER", q, "CENTER", 0, y[2])
      q.Fact:ClearAllPoints()
      if has then q.Fact:SetPoint("CENTER", q, "CENTER", 0, y[3]) end
      q.Fact:SetShown(has)
    end
    T.FitText(q.Line, Quiet.TEXT_W, L["OPT_DASH_QUIET"])
    if has then
      T.FitText(q.Fact, Quiet.TEXT_W, words, q)
    else
      q.__pbOverflowText = nil
    end
  end

  -- The list's line `i`, made the first time the list reaches it: in its
  -- place on the scroll child for good, on the stripe its place gives it.
  local function NewLine(i)
    local d = S.dash
    local T = ns.Theme
    local f = CreateFrame("Button", nil, d.child)
    f:SetHeight(ROW_H)
    f:SetPoint("TOPLEFT", d.child, "TOPLEFT", 0, -(i - 1) * ROW_H)
    f:SetPoint("TOPRIGHT", d.child, "TOPRIGHT", 0, -(i - 1) * ROW_H)
    local stripe = f:CreateTexture(nil, "BACKGROUND")
    stripe:SetAllPoints()
    f.Stripe, f.parity = stripe, (i % 2 == 1) and "stripeOdd" or "stripeEven"
    T.FillColor(stripe, f.parity)
    f.Wash = { line = f, Show = WashShow, Hide = WashHide }
    f.entry = S.dashEntry
    f:SetScript("OnEnter", Enter)
    f:SetScript("OnLeave", Leave)
    f:SetScript("OnClick", Click)
    Figures(f)
    d.rows[i] = f
    -- A skin that dresses the lines itself (Card.__pbDash) is told of each new one.
    local dress = d.card.__pbDashLine
    if dress then dress(f, i) end
    return f
  end

  -- On `body`, over the list and the inspector, shown on General only
  -- (Dash.Place). Built before the pages: its height is part of General's
  -- (Rows.PageNeed).
  function Dash.Build(body)
    local T = ns.Theme
    local card = CreateFrame("Frame", nil, body, "BackdropTemplate")
    card:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
    card:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)
    card:SetHeight(Dash.H)
    T.ApplyList(card)
    card:Hide()
    -- The lift, on a holder the host skins' sweep of the card never
    -- reaches (ArtHolder), one level over the card; everything else on the
    -- card stands a level over the lift.
    local level = card:GetFrameLevel()
    local lift = ArtHolder(card)
    lift:SetFrameLevel(level + 1)
    local ground = lift:CreateTexture(nil, "BACKGROUND")
    ground:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
    ground:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
    T.FillChrome(ground, LIFT_A)

    -- The strip: what the table is, on a shade of its own over a hairline,
    -- across the list's side only: the tiles beside it are not what it
    -- names. From the card's edge to the hairline that splits the card,
    -- meeting each as it meets the other, as everything on the list's side
    -- does (SIDE_W).
    local head = Spot(card, "Frame", HEAD_H)
    head:SetFrameLevel(level + 2)
    head:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
    head:SetWidth(SIDE_W)
    local shade = head:CreateTexture(nil, "BACKGROUND", nil, -1)
    shade:SetAllPoints()
    T.FillChrome(shade, STRIP_A)
    local rule = head:CreateTexture(nil, "BORDER")
    rule:SetHeight(1)
    rule:SetPoint("BOTTOMLEFT", head, "BOTTOMLEFT", 0, 0)
    rule:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", 0, 0)
    T.FillChrome(rule, HAIR_A)
    head.Title = Text(head, "heading")
    head.Title:SetPoint("LEFT", head, "LEFT", NAME_X, 0)
    head.Title:SetText(L["OPT_DASH_TITLE"])

    -- The columns' headings, quiet; they stay put while the list scrolls.
    local cols = Spot(card, "Frame", COLS_H)
    cols:SetFrameLevel(level + 2)
    cols:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -(1 + HEAD_H))
    cols:SetWidth(SIDE_W)
    cols.Name = Text(cols, "secondary")
    cols.Name:SetPoint("LEFT", cols, "LEFT", NAME_X, 0)
    cols.Name:SetText(L["OPT_DASH_COL_CHAR"])
    T.SetColor(cols.Name, "textDisabled")
    for j = 1, #FIELDS do
      local fs = Text(cols, "secondary", "RIGHT")
      fs:SetText(L[HEADS[j]])
      T.SetColor(fs, "textDisabled")
      cols[FIELDS[j]] = fs
    end

    -- The lines: a scroll frame as tall as the lines shown, under the
    -- headings, in an area of its own that holds the slim bar too. The
    -- lines run to the area's edge, the split, while nothing scrolls, and
    -- stop short of the bar while it shows.
    local area = CreateFrame("Frame", nil, card)
    area:SetFrameLevel(level + 2)
    area:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -(1 + HEAD_H + COLS_H))
    area:SetSize(SIDE_W, LINES * ROW_H)
    local scroll = CreateFrame("ScrollFrame", nil, area, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", area, "TOPLEFT", 0, 0)
    scroll:SetSize(SIDE_W, LINES * ROW_H)
    if scroll.SetClipsChildren then scroll:SetClipsChildren(true) end
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(SIDE_W, LINES * ROW_H)
    scroll:SetScrollChild(child)
    scroll.__pbGutter = function(scrolling)
      local d = S.dash
      local w = SIDE_W - ((scrolling and d) and d.gutter or 0)
      scroll:SetWidth(w)
      child:SetWidth(w)
    end
    scroll.scrollBarHideable = 1
    -- The strip the bar takes while it shows, measured from the bar: the
    -- room it stands in from the area's edge, its own width, and that room
    -- again before the lines (Theme.SlimScrollBar).
    local bar = T.SlimScrollBar(scroll, area)
    local gutter = 0
    if bar then
      local _, _, _, x = bar:GetPoint(1)
      gutter = math.ceil((bar:GetWidth() or 0) + 2 * math.abs(tonumber(x) or 0))
    end
    -- Before any mailbox has been seen: the table as it will be, its lines
    -- bare, and over them one muted line, centred, saying what will be
    -- listed and how (Fill).
    local noneHolder = CreateFrame("Frame", nil, area)
    noneHolder:SetAllPoints()
    noneHolder:SetFrameLevel(area:GetFrameLevel() + 5)
    local none = T.CreateText(noneHolder, "secondary")
    none:SetPoint("CENTER", area, "CENTER", 0, 0)
    none:SetWidth(ROW_W - 4 * NAME_X)
    none:SetJustifyH("CENTER")
    none:SetWordWrap(true)
    if none.SetSpacing then none:SetSpacing(2) end
    none:SetText(L["OPT_DASH_NONE"])
    none:Hide()
    -- One line a step, and only here: the list's own scroll frame takes the
    -- wheel, nothing else on the card does.
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
      local bar = self.ScrollBar
      if bar then bar:SetValue(bar:GetValue() - delta * ROW_H) end
    end)

    -- Every character with mail, added up, on the foot strip: the strip's
    -- shade and a hairline over it across the list's side, at the card's
    -- foot for good, to the split as the strip at the top runs.
    local total = Figures(Spot(card, "Frame", ROW_H))
    total:SetFrameLevel(level + 2)
    total:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 1)
    total:SetWidth(SIDE_W)
    T.SetColor(total.Name, "textPrimary")
    local foot = total:CreateTexture(nil, "BACKGROUND", nil, -1)
    foot:SetAllPoints()
    T.FillChrome(foot, STRIP_A)
    local footRule = total:CreateTexture(nil, "BORDER")
    footRule:SetHeight(1)
    footRule:SetPoint("TOPLEFT", total, "TOPLEFT", 0, 0)
    footRule:SetPoint("TOPRIGHT", total, "TOPRIGHT", 0, 0)
    T.FillChrome(footRule, HAIR_A)
    total:Hide()

    -- With nothing to add up: one sentence that says why.
    local msg = Spot(card, "Frame", ROW_H)
    msg:SetFrameLevel(level + 2)
    msg:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -(1 + HEAD_H))
    msg:SetWidth(SIDE_W)
    msg.Text = ns.Theme.CreateText(msg, "bodySmall")
    msg.Text:SetPoint("TOPLEFT", msg, "TOPLEFT", NAME_X, -MSG_PAD)
    msg.Text:SetWidth(ROW_W - 2 * NAME_X)
    msg.Text:SetJustifyH("LEFT")
    msg.Text:SetWordWrap(true)
    if msg.Text.SetSpacing then msg.Text:SetSpacing(2) end
    msg:Hide()

    -- With no mail waiting anywhere: the quiet state (Quiet), across the
    -- list's side under the strip, the tray in muted chrome over its line
    -- and the fact under that.
    local quiet = Spot(card, "Frame", Quiet.H)
    quiet:SetFrameLevel(level + 2)
    quiet:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -(1 + HEAD_H))
    quiet:SetWidth(Quiet.W)
    quiet:SetScript("OnEnter", Quiet.Enter)
    quiet:SetScript("OnLeave", Quiet.Leave)
    quiet.Mark = T.Glyph(quiet, "tray-28", Quiet.MARK, "ARTWORK")
    if quiet.Mark then T.SetColor(quiet.Mark, "textDisabled") end
    quiet.Line = Text(quiet, "body", "CENTER")
    quiet.Fact = Text(quiet, "secondary", "CENTER")
    T.SetColor(quiet.Fact, "textSecondary")
    quiet.hasFact = nil
    quiet:Hide()

    -- The list's side and the tiles' apart: a hairline down between them
    -- the card's whole height inside its edges, the strip ending at it.
    -- The list's slim bar stands left of it, in the list's own area
    -- (Theme.SlimScrollBar).
    local split = lift:CreateTexture(nil, "BORDER")
    split:SetSize(1, Dash.H - 2)
    split:SetPoint("TOPLEFT", card, "TOPLEFT", SPLIT_X, -1)
    T.FillChrome(split, HAIR_A)

    -- The three ways in, one over the other, over the lift: each wears
    -- Postbox's glyph for its list where the build has it (Theme.GLYPHS
    -- memory, groups, recipients), else the icon art it wore before.
    local memory = Ctx.Tile(card, "Interface\\AddOns\\Postbox\\Media\\minimap-scroll.tga",
      L["OPT_MEMORY_TITLE"], S.memoryTileEntry, OpenClick, "memory")
    memory:SetPoint("TOPLEFT", card, "TOPLEFT", TILES_X, -TILES_TOP)
    local groups = Ctx.Tile(card, "Interface\\AddOns\\Postbox\\Media\\minimap-mailbag.tga",
      L["GROUPS_TITLE"], S.groupsEntry, Ctx.OpenGroups, "groups")
    groups:SetPoint("TOPLEFT", memory, "BOTTOMLEFT", 0, -TILE_GAP)
    local recipients = Ctx.Tile(card, "Interface\\AddOns\\Postbox\\Media\\minimap-bundleclean.tga",
      L["RM_OPT_BUTTON"], S.recipientsEntry, Ctx.OpenRecipients, "recipients")
    recipients:SetPoint("TOPLEFT", groups, "BOTTOMLEFT", 0, -TILE_GAP)
    S.dashTiles = { memory = memory, groups = groups, recipients = recipients }
    for _, tile in pairs(S.dashTiles) do
      tile:SetFrameLevel(level + 2)
      tile.Holder:SetFrameLevel(level + 3)
    end

    -- The table's parts, for a skin that dresses it (the Blizzard style's).
    card.__pbDash = { head = head, rule = rule, cols = cols, total = total, foot = foot, footRule = footRule, child = child }
    S.dash = { card = card, h = Dash.H, top = false, rows = {}, head = head, cols = cols, more = false,
      total = total, msg = msg, area = area, scroll = scroll, child = child, lines = 0, scrolling = false,
      none = none, quiet = quiet, gutter = gutter }
  end

  -- Mail Memory's tile: "Every character's box", or Off with its art faint
  -- and its name grey while Remember mailboxes is off -- still a way in,
  -- whose click says where to turn it on, and whose text says it too.
  function Dash.PaintMemoryTile(tile, on)
    local T = ns.Theme
    if tile.on ~= on then
      tile.on = on
      -- A glyph greys by its tint (Ctx.TintTile); art by its colours.
      tile.off = not on
      if not tile.glyph then
        tile.Mark:SetDesaturated(not on)
        tile.Mark:SetAlpha(on and 1 or 0.5)
        tile.Glow:SetShown(on)
      end
      local entry = tile.entry
      local text = on and entry.onText or entry.offText
      if entry.text ~= text then
        entry.text = text
        if S.shown == entry then
          S.shown = false
          Insp.Show(entry)
        end
      end
    end
    Ctx.PaintTile(tile, on and L["OPT_DASH_MEMORY_SUB"] or L["OPT_ALERT_OFF"])
    T.SetColor(tile.Title, on and "accent" or "textDisabled")
  end

  -- Where the list and the inspector stand under `key`: on General under
  -- the two cards (the overview, then the last 7 days), each with its gap,
  -- the cards' height less than the body's; on every other tab at the top,
  -- the cards hidden. Moved only when that changes.
  function Dash.Place(key)
    local d = S.dash
    if not (d and S.list and S.insp) then return end
    local on = key == "general"
    local top = on and (d.h + BODY_GAP + Week.H + BODY_GAP) or 0
    local h = math.max(1, (S.bodyH or 0) - top)
    d.card:SetShown(on)
    if Week.d then Week.d.card:SetShown(on) end
    if d.top == top and S.inspH == h then return end
    d.top, S.inspH = top, h
    S.list:ClearAllPoints()
    S.list:SetPoint("TOPLEFT", S.body, "TOPLEFT", 0, -top)
    S.list:SetHeight(h)
    S.insp:ClearAllPoints()
    S.insp:SetPoint("TOPRIGHT", S.body, "TOPRIGHT", 0, -top)
    S.insp:SetHeight(h)
    -- The inspector's text laid again for the room it now has.
    if S.say then Insp.Repaint() end
  end

  -- `at` (an expiry time), fate, amber, fs -> the time left as a row writes
  -- it: in amber with the expiry mark where it is short, plain otherwise.
  local function Soon(at, fate, amber, fs, now)
    if not at then return DASH end
    local text = ns.Helpers.TimeLeft((at - now) / 86400)
    if not amber then return text end
    local CT = ns.CollectTab
    local R = CT and CT.RowRules
    local marked = fate and R and R.FateText and R.FateText(text, fate, fs)
    return marked or ns.Theme.Colorize("warning", text)
  end

  -- The gold as the Mail tab's totals band writes it where it is short of
  -- room: the largest coin alone, its figure and then the coin itself
  -- (Formatting.FormatMoneyIcons), so the coins stand in a column at the
  -- right of the figures. No gold is the dash, with no coin.
  -- `fs`: the string it is drawn in, whose font sizes and places the coin
  -- (CollectTab's RV.Coins).
  local function Coins(fs)
    local R = ns.CollectTab and ns.CollectTab.RowRules
    return R and R.Coins and R.Coins(fs) or nil
  end
  local function Gold(copper, fs)
    if not copper or copper <= 0 then return ns.Theme.Colorize("textSecondary", DASH) end
    local F = ns.Core and ns.Core.Formatting
    if F and F.FormatMoneyIcons then return F.FormatMoneyIcons(copper, nil, 1, Coins(fs)) end
    return tostring((math.floor(copper / 10000)))
  end

  -- The width Gold's coin adds to its figure: an inline texture, which the
  -- client's measure of the string leaves out (CollectTab's FitBanner), so
  -- it is counted at its own size and gap.
  local function Coin(copper, fs)
    if not copper or copper <= 0 then return 0 end
    local F = ns.Core and ns.Core.Formatting
    if not (F and F.FormatMoneyIcons) then return 0 end
    local coins = Coins(fs)
    return coins and coins.w or (F.MONEY_ICON_SIZE or 12)
  end

  -- A text's width, its expiry mark's included (CollectTab's RV.FateMarkW),
  -- and `more` with it (Coin).
  local function Width(fs, more)
    local CT = ns.CollectTab
    local R = CT and CT.RowRules
    local w = TextW(fs) + (more or 0)
    if R and R.FateMarkW then w = w + R.FateMarkW(fs:GetText() or "") end
    return w
  end

  -- A line's figures against the columns as they stand, `shift` further
  -- in from its right (the headings and the total, while the bar shows).
  local function PlaceFigures(f, shift)
    for j = 1, #FIELDS do
      local fs = f[FIELDS[j]]
      fs:ClearAllPoints()
      fs:SetPoint("RIGHT", f, "RIGHT", -(rights[j] + shift), 0)
    end
  end

  -- Line `i` as a bare stripe: nothing on it, nothing to point at.
  local function Bare(line)
    line.realm, line.name, line.more = nil, nil, false
    line.Name:SetText("")
    for j = 1, #FIELDS do line[FIELDS[j]]:SetText("") end
    line:EnableMouse(false)
    if S.washed == line then
      line.Wash:Hide()
      S.washed = nil
    end
  end

  local function Fill(data)
    local d = S.dash
    local T = ns.Theme
    local head, cols, total, msg = d.head, d.cols, d.total, d.msg
    local words
    -- No mailbox seen yet: the table stands, empty, with its one line
    -- (Dash.Build's `none`) and nothing on its foot.
    local unseen = data and data.enabled and not data.recorded
    -- Boxes seen and none holds mail: the quiet state (Quiet).
    local quiet = (data and data.enabled and not unseen and data.n == 0) and true or false
    if not (data and data.enabled) then
      words = L["OPT_DASH_OFF"]
    end
    d.none:SetShown(unseen and true or false)
    -- The strip's name greys with Mail Memory, as its settings do, and has
    -- the strip to itself, in to where the columns' figures end.
    T.SetColor(head.Title, (data and data.enabled) and "accent" or "textDisabled")
    T.FitText(head.Title, SIDE_W - NAME_X - CONTROL_R - 2, L["OPT_DASH_TITLE"])
    local listed_ = not (words or quiet)
    cols:SetShown(listed_)
    d.area:SetShown(listed_)
    total:SetShown(listed_)
    msg:SetShown(words and true or false)
    d.quiet:SetShown(quiet)
    if words then
      d.more = false
      msg.Text:SetText(words)
      msg:SetHeight(2 * MSG_PAD + math.ceil(msg.Text:GetStringHeight() or 0))
      return
    end
    if quiet then
      d.more = false
      Quiet.Fill(d.quiet)
      return
    end

    local now = time()
    local n = unseen and 0 or (data.n or 0)
    local listed = math.min(data.listed or 0, #(data.rows or {}), n)
    local folded = n - listed
    -- The lines there is something on, and the lines made up to the foot
    -- (the list's, or the ruled ones under a short one).
    local content = listed + (folded > 0 and 1 or 0)
    local ruled = math.max(content, LINES)
    local scrolling = content > LINES
    local gutter = scrolling and d.gutter or 0

    for j = 1, #FIELDS do widths[j] = math.max(MIN_W[j], TextW(cols[FIELDS[j]])) end
    local CT = ns.CollectTab
    local age = CT and CT.HistoryAge
    local MM = ns.MailMemory
    for i = 1, listed do
      local r = data.rows[i]
      local line = d.rows[i] or NewLine(i)
      line.realm, line.name, line.more = r.realm, r.name, false
      -- A sample's line (Panel.TryCard) brings its name already coloured.
      line.nameText = r.shown or ((MM and MM.ClassName) and MM.ClassName(r.realm, r.name) or r.name)
      line.Mail:SetText(tostring(r.mails))
      line.Gold:SetText(Gold(r.gold, line.Gold))
      line.Soon:SetText(Soon(r.soonest, r.fate, r.amber, line.Soon, now))
      line.Seen:SetText((r.seenAt and r.seenAt > 0 and age) and age(now - r.seenAt, "plain") or "")
      T.SetColor(line.Name, "textPrimary")
      T.SetColor(line.Seen, "textSecondary")
      line:EnableMouse(true)
      local coin = Coin(r.gold, line.Gold)
      for j = 1, #FIELDS do
        local w = Width(line[FIELDS[j]], FIELDS[j] == "Gold" and coin or 0)
        if w > widths[j] then widths[j] = w end
      end
    end
    if unseen then
      total.Mail:SetText("")
      total.Gold:SetText("")
      total.Soon:SetText("")
    else
      total.Mail:SetText(tostring(data.mails))
      total.Gold:SetText(Gold(data.gold, total.Gold))
      total.Soon:SetText(Soon(data.soonest, data.fate, data.amber, total.Soon, now))
    end
    total.Seen:SetText("")
    local coin = unseen and 0 or Coin(data.gold, total.Gold)
    for j = 2, #FIELDS do
      local w = Width(total[FIELDS[j]], FIELDS[j] == "Gold" and coin or 0)
      if w > widths[j] then widths[j] = w end
    end

    -- The columns from the right, each as wide as its widest, GAP apart;
    -- the names have what is left, cut short where it is not enough (the
    -- whole name is Mail Memory's, a click away).
    local x = CONTROL_R + 2
    for j = 1, #FIELDS do
      rights[j] = x
      x = x + widths[j] + GAP
    end
    local nameRoom = SIDE_W - gutter - NAME_X - x
    PlaceFigures(cols, gutter)
    for i = 1, listed do
      local line = d.rows[i]
      PlaceFigures(line, 0)
      T.FitText(line.Name, nameRoom, line.nameText, line)
      line:Show()
    end
    -- The +N line, then the bare stripes down to the foot.
    d.more = false
    for i = listed + 1, ruled do
      local line = d.rows[i] or NewLine(i)
      Bare(line)
      if i == listed + 1 and folded > 0 then
        line.more = true
        line:EnableMouse(true)
        T.SetColor(line.Name, "textSecondary")
        T.FitText(line.Name, SIDE_W - gutter - 2 * NAME_X, L("OPT_DASH_MORE", folded), line)
        d.more = line
      end
      line:Show()
    end
    for i = ruled + 1, #d.rows do d.rows[i]:Hide() end
    -- The foot strip runs to the split as the lines do: its figures under
    -- their columns, in from the bar with them while it shows.
    PlaceFigures(total, gutter)
    T.FitText(total.Name, nameRoom, unseen and "" or ns.Plural("OPT_DASH_ALL", n), total)

    -- The list's window on its lines, five tall (Build); the bar comes with
    -- what is hidden.
    d.lines, d.scrolling = LINES, scrolling
    d.child:SetHeight(ruled * ROW_H)
    d.scroll.__pbGutter(scrolling)
    if d.scroll.UpdateScrollChildRect then d.scroll:UpdateScrollChildRect() end
  end

  -- Read now, made again only where something it is made from has moved.
  function Dash.Paint()
    local d = S.dash
    if not (d and d.card:IsVisible()) then return end
    local MM = ns.MailMemory
    local data = Dash.sample
    if not data then data = MM and type(MM.Dashboard) == "function" and MM.Dashboard() or nil end
    local UI, T = ns.MailboxUI, ns.Theme
    local gen = data and data.gen or 0
    local marks = UI and UI.GetOption and UI.GetOption("expiryMarks") or false
    local ink = T.InkHex and T.InkHex("warning") or ""
    if made.gen == gen and made.marks == marks and made.ink == ink and made.open == S.openGen then
      return
    end
    -- A panel opened again shows the list from its top.
    if made.open ~= S.openGen then d.scroll:SetVerticalScroll(0) end
    made.gen, made.marks, made.ink, made.open = gen, marks, ink, S.openGen
    Fill(data)
  end

  -------------------------------------------------------------
  -- The last 7 days (Dash.Week): a second card under the overview, one
  -- line tall, the same lifted chrome, the line in the strip's tone. Its
  -- heading is a sentence that says whose: "The last 7 days on Cursed"
  -- (the name as the lists write it, in its class colour) or "The last 7
  -- days on 3 characters" (those counted, the hidden left out:
  -- MailMemory.Week's `chars`). At the line's right, the switch: the
  -- search boxes' every-character toggle, one figure for this character,
  -- the pair in the accent for all of them, its tooltip saying what a
  -- click will do -- Show all characters / Show this character; a click
  -- flips whose, kept on the profile every character shares
  -- (MailboxUI.GetWeekScope, every character by default). With one
  -- character counted there is no switch, and the heading names it. Between
  -- the two, after the heading, four figures, each a quiet label with its
  -- value after it: Earned and Spent written as the Mail tab's totals
  -- write gold (its largest coin, in the positive and the negative ink;
  -- none is the dash), Collected and Sent as the count.
  --
  -- Where the line cannot hold it all (a long translation, large figures,
  -- a large text size, a long name), Earned and Spent from ten thousand
  -- gold up are written short first, as the Mail tab's money column writes
  -- them, their tooltips saying the whole sum; then the character's name
  -- in the heading is cut, down to the heading's own words, whole under
  -- the pointer. Then the labels give way: each is held to one
  -- width, the widest that fits, never under the shortest label's own, and
  -- cut there by the house fit rule (Theme.FitText), whole under the
  -- pointer; where that is not enough, Earned's and Spent's labels are left
  -- out (their figures in the positive and negative inks with the coin,
  -- their tooltips titled with them), then Collected's and Sent's too, each
  -- said under the pointer. Only then is the heading cut further, its own
  -- words too. The figures and the switch are never cut
  -- (Week.Fit, Week.FORMS).
  -- Read from History, Sent and the deposits paid (MailMemory.Week): gold
  -- taken from mail, and gold out for mail and auctions -- auctions bought,
  -- C.O.D. paid, gold sent, deposits paid -- over the last seven days, each
  -- figure's parts in its tooltip (FigureEnter).
  --
  -- While Keep History for is Never there is nothing to add up: the card
  -- greys, its figures are the dash, the switch rests, and its text says
  -- why, as an inactive row's does.
  --
  -- Light: added up when the card is shown and again only when a record
  -- was written (MailMemory.recordWrites) or the switch moved -- one walk
  -- per character, back to the first entry older than the week -- and
  -- painted again only when one of those, History's state, the inks or an
  -- open of the panel moved. Nothing while the options are closed or
  -- another tab is up.
  -------------------------------------------------------------
  -- The switch: the search boxes' every-character toggle (Theme's
  -- CreateSearchBox), drawn as they draw it -- one figure while the line
  -- shows this character, the pair in the accent's text tone while it
  -- shows them all -- and what a click does in its tooltip, which follows
  -- the click. With nothing added up it rests unlit and does nothing.
  local function LinkPaint(b)
    local T = ns.Theme
    local d = Week.d
    local on = d.who == "all"
    T.SetGlyphArt(b.icon, on and "people-on" or "people")
    if on and not d.off and T.GetAccentTone then
      b.icon:SetVertexColor(T.GetAccentTone("text"))
      b.icon:SetAlpha(1)
    else
      b.icon:SetVertexColor(T.InkFor(1, 1, 1))
      b.icon:SetAlpha(0.45)
    end
  end

  local function LinkTip(self)
    local d = Week.d
    if d.off then return end
    local T = ns.Theme
    T.TipBegin(self, "ANCHOR_TOPRIGHT")
    T.TipTitle(L[d.who == "all" and "OPT_WEEK_SHOW_ME" or "OPT_WEEK_SHOW_ALL"])
    GameTooltip:Show()
  end

  local function LinkEnter(self)
    if Rows.Held(self, LinkEnter) then return end
    Rows.Hover(Week.d.head)
    LinkTip(self)
  end

  local function LinkLeave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(Week.d.head)
  end

  local function LinkClick(self)
    local d = Week.d
    if d.off then return end
    local UI = ns.MailboxUI
    if UI and type(UI.SetWeekScope) == "function" then UI.SetWeekScope(d.who == "all" and "me" or "all") end
    Week.Paint()
    if GameTooltip:IsOwned(self) then LinkTip(self) end
  end

  -- The strip: the inspector, and the whole heading where it was cut.
  local function HeadEnter(self)
    if Rows.Held(self, HeadEnter) then return end
    Rows.Hover(self)
    if self.__pbOverflowText then
      local T = ns.Theme
      T.TipBegin(self, "ANCHOR_TOP")
      T.TipTitle(self.__pbOverflowText)
      GameTooltip:Show()
    end
  end

  local function HeadLeave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(self)
  end

  local function WeekShown()
    Week.shown = Week.shown + 1
  end

  -- Earned's and Spent's parts, under the pointer: the house tooltip, its
  -- title the figure's name, then each part that is not zero, a label and
  -- its gold. Earned's returned deposits are inside its sales, and the
  -- auction house's cut was never in a mail: both muted, the cut stated,
  -- never taken off. Then at most one short muted line in the hint font
  -- (TipMuted), only while it
  -- matters: under Earned, that deposits and cut count from 1.70, with how
  -- many sales lack them when any do; under Spent, that deposits paid
  -- count from 1.70, while the week reaches back past their record. Under
  -- both, a second when History's cap has cut the week's first days
  -- (MM.Week's `short`). Built
  -- from the sums the
  -- card was painted from; the lines are the only strings a hover makes.
  -- Each part's gold is written as the card writes its figures and the
  -- totals band its sums: the figures in their tone with the game's coins
  -- after them (Formatting.FormatMoneyIcons), two coins as the band's
  -- fullest line has them, sized for the tooltip's own font (Coins: a set
  -- kept per size), and set at the line's right so the coins stand in one
  -- column.
  local function TipGold(label, copper, tone)
    if not (copper and copper > 0) then return false end
    local T = ns.Theme
    local F = ns.Core and ns.Core.Formatting
    local amount
    if F and F.FormatMoneyIcons then
      amount = F.FormatMoneyIcons(copper, nil, 2, Coins(_G.GameTooltipText))
    else
      amount = ns.Helpers.FormatMoney(copper)
    end
    GameTooltip:AddDoubleLine(T.TipTone("muted", L[label]), T.TipTone(tone, amount), 1, 1, 1, 1, 1, 1)
    return true
  end

  -- The note under the parts, in the same gray a step smaller: the hint
  -- font (Theme.TipNote), with no blank line before it.
  local function TipMuted(text)
    ns.Theme.TipNote(text)
  end

  -- Earned's or Spent's title: the figure's name, and at the line's right
  -- the week's whole sum exactly, every coin that is not zero
  -- (Formatting.FormatMoneyIconsNonZero: 482150g, 220112g 10s 35c), in its
  -- tone and with coins sized for the title's font -- the figure the card
  -- may write short (Week.Fit) said in full, on the line the tooltip has
  -- anyway. With nothing to sum, the name alone.
  local function TipHead(label, copper, tone)
    local T = ns.Theme
    local F = ns.Core and ns.Core.Formatting
    if not (copper and copper > 0) then
      T.TipTitle(L[label])
      return
    end
    local amount
    if F and F.FormatMoneyIconsNonZero then
      amount = F.FormatMoneyIconsNonZero(copper, Coins(_G.GameTooltipHeaderText))
    else
      amount = ns.Helpers.FormatMoney(copper)
    end
    GameTooltip:AddDoubleLine(L[label], T.TipTone(tone, amount), 1, 1, 1, 1, 1, 1)
  end

  -- Collected's and Sent's (and Earned's and Spent's with nothing added
  -- up): their label whole, where it was cut (Week.Fit).
  local function FigureEnter(self)
    if Rows.Held(self, FigureEnter) then return end
    local d = Week.d
    Rows.Hover(d.head)
    local T = ns.Theme
    local w = (not d.off) and d.sums or nil
    if self.fig > 2 or not w then
      if self.__pbOverflowText then
        T.TipBegin(self, "ANCHOR_TOP")
        T.TipTitle(self.__pbOverflowText)
        GameTooltip:Show()
      end
      return
    end
    T.TipBegin(self, "ANCHOR_TOP")
    if self.fig == 2 then
      TipHead("OPT_WEEK_SPENT", w.spent, "negative")
      TipGold("OPT_WEEK_BOUGHT", w.bought, "negative")
      TipGold("OPT_WEEK_COD", w.cod, "negative")
      TipGold("OPT_WEEK_GOLD_SENT", w.gold, "negative")
      TipGold("OPT_WEEK_DEP_PAID", w.depPaid, "negative")
      if w.partial then TipMuted(L["OPT_WEEK_SINCE_PAID"]) end
      if w.short then TipMuted(L["OPT_WEEK_SHORT"]) end
    else
      TipHead("OPT_WEEK_EARNED", w.earned, "positive")
      TipGold("OPT_WEEK_SALES", w.sales, "positive")
      TipGold("OPT_WEEK_DEP_BACK", w.depBack, "muted")
      TipGold("OPT_WEEK_OTHER", w.other, "positive")
      TipGold("OPT_WEEK_CUT", w.cut, "muted")
      if w.unopened > 0 then
        TipMuted(ns.Plural("OPT_WEEK_UNOPENED", w.unopened))
      elseif w.partial then
        TipMuted(L["OPT_WEEK_SINCE"])
      end
      if w.short then TipMuted(L["OPT_WEEK_SHORT"]) end
    end
    GameTooltip:Show()
  end

  local function FigureLeave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    if Rows.HeldLeave(self) then return end
    Rows.Unhover(Week.d.head)
  end

  function Week.Build(body)
    local T = ns.Theme
    local card = CreateFrame("Frame", nil, body, "BackdropTemplate")
    card:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -(Dash.H + BODY_GAP))
    card:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, -(Dash.H + BODY_GAP))
    card:SetHeight(Week.H)
    T.ApplyList(card)
    card:Hide()
    card:HookScript("OnShow", WeekShown)
    local level = card:GetFrameLevel()
    local lift = ArtHolder(card)
    lift:SetFrameLevel(level + 1)
    local ground = lift:CreateTexture(nil, "BACKGROUND")
    ground:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
    ground:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
    T.FillChrome(ground, LIFT_A)

    -- The line, across the card, in the strip's tone: the heading, the
    -- figures and the switch.
    local head = Spot(card, "Frame", Week.LINE)
    head.entry = S.weekEntry
    head:SetFrameLevel(level + 2)
    head:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", card, "TOPRIGHT", -1, -1)
    local shade = head:CreateTexture(nil, "BACKGROUND", nil, -1)
    shade:SetAllPoints()
    T.FillChrome(shade, STRIP_A)
    head.Title = Text(head, "heading")
    head.Title:SetPoint("LEFT", head, "LEFT", NAME_X, 0)
    head.Title:SetText(L["OPT_WEEK_TITLE"])
    head:SetScript("OnEnter", HeadEnter)
    head:SetScript("OnLeave", HeadLeave)

    -- The switch, at the line's right: the search boxes' toggle, a 14-unit
    -- button, its figures centred on it (LinkPaint).
    local link = CreateFrame("Button", nil, head)
    link:SetFrameLevel(level + 3)
    link:SetSize(Week.SWITCH_W, Week.SWITCH_W)
    link.icon = T.Glyph(link, "people", Week.SWITCH_W, "ARTWORK") or link:CreateTexture(nil, "ARTWORK")
    link.icon:SetPoint("CENTER")
    link.entry = S.weekEntry
    link:SetScript("OnEnter", LinkEnter)
    link:SetScript("OnLeave", LinkLeave)
    link:SetScript("OnClick", LinkClick)
    link:SetPoint("RIGHT", head, "RIGHT", -CONTROL_R, 0)

    -- The four figures on the line, placed after the heading as each paint
    -- measures them (Week.Fit), each label with its value after it. Over
    -- each, from its label to its value, a zone: Earned's and Spent's
    -- parts under the pointer, and a label cut short said whole. Motion
    -- only: a click passes on, so the panel still drags from here.
    local labels, values, zones = {}, {}, {}
    for j = 1, 4 do
      labels[j] = Text(head, "secondary")
      values[j] = Text(head, "value")
      local zone = CreateFrame("Frame", nil, head)
      zone:SetFrameLevel(level + 3)
      zone:SetHeight(Week.LINE)
      zone:EnableMouse(true)
      if zone.SetPropagateMouseClicks then zone:SetPropagateMouseClicks(true) end
      zone.entry, zone.fig = S.weekEntry, j
      zone:SetScript("OnEnter", FigureEnter)
      zone:SetScript("OnLeave", FigureLeave)
      zones[j] = zone
    end

    Week.d = { card = card, head = head, link = link, labels = labels, values = values, zones = zones,
      off = false, who = "all" }
  end

  -- The line laid out for what it says now (Week.Paint): the heading, then
  -- each figure GAP after it, FIG_GAP apart, the switch at the right. When
  -- it all fits nothing is shortened. What the room cannot hold is taken
  -- from the gold first (written short), then the name, then the labels, in the forms of
  -- Week.FORMS, the first that fits: in each, the labels it keeps are held
  -- to one width `cap`, the widest that fits the line, never under the
  -- shortest kept label's own width; the labels it leaves out are said
  -- under the pointer. What is still over in the last form is taken from
  -- the heading. Each cut by Theme.FitText, said whole under the pointer.
  -- Answers nothing; the widths go in Week's own slots.
  -- The heading's own words either side of the name (OPT_WEEK_ON before
  -- and after its %s): in Chinese the name stands between brackets, so the
  -- words after it are kept as the words before it are. Made once.
  function Week.HeadParts()
    local lead = Week.headLead
    if not lead then
      local format = tostring(L["OPT_WEEK_ON"])
      local before, after = format:match("^(.-)%%s(.*)$")
      lead, Week.headTail = before or format, after or ""
      Week.headLead = lead
    end
    return lead, Week.headTail
  end

  -- The heading's own words with the cut's ellipsis where the name stood:
  -- the least the name gives way to. Made once.
  function Week.HeadWords()
    local words = Week.headWords
    if not words then
      local lead, tail = Week.HeadParts()
      words = lead .. "..." .. tail
      Week.headWords = words
    end
    return words
  end

  -- The heading with only its name cut, into `room` (Week.Fit): the words
  -- either side whole, the name's first letters, whole UTF-8 letters, in
  -- its class colour, then the ellipsis. The most letters that fit, found
  -- by halving: a handful of measures, on a paint that cuts.
  function Week.CutName(title, heading, room)
    local lead, tail = Week.HeadParts()
    local name = heading:sub(#lead + 1, #heading - #tail)
    local open = name:match("^|c%x%x%x%x%x%x%x%x") or ""
    local close = (open ~= "" and name:sub(-2) == "|r") and "|r" or ""
    local plain = name:sub(#open + 1, #name - #close)
    local ends, n, i = Week.cutEnds, 0, 1
    while i <= #plain do
      local c = plain:byte(i)
      i = i + ((c >= 0xF0 and 4) or (c >= 0xE0 and 3) or (c >= 0xC0 and 2) or 1)
      n = n + 1
      ends[n] = i - 1
    end
    -- Letters kept: `lo` known to fit (none: the heading's own words), at
    -- most all but one.
    local lo, hi = 0, n - 1
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      title:SetText(lead .. open .. plain:sub(1, ends[mid]) .. close .. "..." .. tail)
      if TextW(title) <= room then lo = mid else hi = mid - 1 end
    end
    -- No space before the ellipsis (a full name cut after its first).
    while lo > 0 and plain:byte(ends[lo]) == 32 do lo = lo - 1 end
    if lo > 0 then
      title:SetText(lead .. open .. plain:sub(1, ends[lo]) .. close .. "..." .. tail)
    else
      title:SetText(Week.HeadWords())
    end
  end

  -- `named`: the heading names a character (not the count of them all).
  function Week.Fit(d, heading, linkW, named)
    local T = ns.Theme
    local lw, room, vw = Week.lw, Week.room, Week.vw
    local labels, values, zones, title = d.labels, d.values, d.zones, d.head.Title
    title:SetText(heading)
    local titleW = TextW(title)
    local labelsW, valuesW = 0, 0
    for j = 1, 4 do
      labels[j]:SetText(L[Week.LABELS[j]])
      lw[j] = TextW(labels[j])
      vw[j] = TextW(values[j])
      labelsW, valuesW = labelsW + lw[j], valuesW + vw[j]
    end
    local avail = LIST_W + BODY_GAP + INSP_W - 2 - NAME_X - CONTROL_R - linkW
    local whole = titleW + GAP + labelsW + 4 * Week.LABEL_GAP + valuesW + 3 * Week.FIG_GAP - avail
    -- Over: first Earned and Spent from ten thousand gold up are written
    -- short, as the Mail tab's money column writes them ("12.9k", "482k",
    -- "1.3m"; under ten thousand they stay exact), their tooltips saying
    -- the whole sum (TipHead).
    local sums = d.goldSums
    if whole > 0 and sums then
      local F = ns.Core and ns.Core.Formatting
      for j = 1, 2 do
        local copper = j == 1 and sums.earned or sums.spent
        if F and F.FormatMoneyCompactCoins and copper and copper >= 100000000 then
          local v = values[j]
          v:SetText("|c" .. (j == 1 and d.upHex or d.downHex) .. F.FormatMoneyCompactCoins(copper, true, Coins(v)) .. "|r")
          local w = TextW(v)
          whole = whole - vw[j] + w
          vw[j] = w
        end
      end
    end
    -- Then the character's name in the heading, down to the heading's own
    -- words: its words, the labels and the counts stay whole while a name
    -- can give the room (cut by Theme.FitText, said whole under the
    -- pointer: HeadEnter).
    local give, least = 0, math.huge
    if whole > 0 and named then
      title:SetText(Week.HeadWords())
      least = TextW(title)
      title:SetText(heading)
      give = math.min(whole, math.max(0, titleW - least))
      whole = whole - give
    end
    local FORMS = Week.FORMS
    local keep, cap, over = FORMS[1], math.huge, whole
    for f = 1, #FORMS do
      keep, cap = FORMS[f], math.huge
      -- What this form's left-out labels give back, and its kept labels'
      -- room to give: down to the shortest kept one's own.
      over = whole
      local kept, keptW, least, most = 0, 0, math.huge, 0
      for j = 1, 4 do
        if keep[j] then
          kept, keptW = kept + 1, keptW + lw[j]
          if lw[j] < least then least = lw[j] end
          if lw[j] > most then most = lw[j] end
        else
          over = over - lw[j] - Week.LABEL_GAP
        end
      end
      if over <= 0 then break end
      if kept > 0 and keptW - kept * least >= over then
        -- The cap c gives up the kept labels' width over it; it gives more
        -- as c falls, so the widest c that gives up `over` lies between the
        -- shortest kept label and the widest: found by halving, to a unit.
        local lo, hi = least, most
        while hi - lo > 1 do
          local mid = math.floor((lo + hi) / 2)
          local given = 0
          for j = 1, 4 do if keep[j] and lw[j] > mid then given = given + lw[j] - mid end end
          if given >= over then lo = mid else hi = mid end
        end
        cap = lo
        for j = 1, 4 do if keep[j] and lw[j] > cap then over = over - (lw[j] - cap) end end
        break
      end
    end
    for j = 1, 4 do room[j] = keep[j] and math.min(lw[j], cap) or 0 end
    -- The heading: whole, or cut by what is still over: its name alone
    -- while its own words fit (Week.CutName), else the whole of it from
    -- its end; said whole under the pointer either way.
    local titleRoom = math.max(1, titleW - give - math.max(0, over))
    if titleRoom < titleW and titleRoom >= least then
      Week.CutName(title, heading, titleRoom)
      title:SetWidth(titleRoom)
      d.head.__pbOverflowText = heading
    else
      T.FitText(title, titleRoom, heading, d.head)
    end
    local x = NAME_X + math.min(titleW, titleRoom) + GAP
    for j = 1, 4 do
      local label, value, zone = labels[j], values[j], zones[j]
      local vx = x
      label:SetShown(keep[j])
      if keep[j] then
        T.FitText(label, room[j], L[Week.LABELS[j]], zone)
        label:ClearAllPoints()
        label:SetPoint("LEFT", d.head, "LEFT", x, 0)
        vx = x + room[j] + Week.LABEL_GAP
      else
        zone.__pbOverflowText = L[Week.LABELS[j]]
      end
      value:ClearAllPoints()
      value:SetPoint("LEFT", d.head, "LEFT", vx, 0)
      value:SetWidth(vw[j])
      zone:ClearAllPoints()
      zone:SetPoint("LEFT", d.head, "LEFT", x - Week.FIG_GAP / 2, 0)
      zone:SetWidth(vx + vw[j] - x + Week.FIG_GAP)
      x = vx + vw[j] + Week.FIG_GAP
    end
  end

  -- A figure's gold: the largest coin in the ink given, or the dash.
  local function WeekGold(copper, fs, hex)
    if not copper or copper <= 0 then return ns.Theme.Colorize("textSecondary", DASH) end
    local F = ns.Core and ns.Core.Formatting
    if F and F.FormatMoneyIcons then return F.FormatMoneyIcons(copper, hex, 1, Coins(fs)) end
    return tostring((math.floor(copper / 10000)))
  end

  function Week.Paint()
    local d = Week.d
    if not (d and d.card:IsVisible()) then return end
    local UI, MM, T = ns.MailboxUI, ns.MailMemory, ns.Theme
    local off = not (UI and type(UI.GetHistoryDays) == "function" and UI.GetHistoryDays() ~= 0)
    local who = UI and type(UI.GetWeekScope) == "function" and UI.GetWeekScope() or "me"
    local writes = MM and MM.recordWrites or 0
    local up = T.InkHex and T.InkHex("positive") or ""
    local down = T.InkHex and T.InkHex("negative") or ""
    local m = Week.made
    local add = m.writes ~= writes or m.who ~= who or m.off ~= off or m.shown ~= Week.shown
    if not add and m.open == S.openGen and m.up == up and m.down == down then
      -- The switch in the accent as it is now (an accent moved since).
      if d.link:IsShown() then LinkPaint(d.link) end
      return
    end
    m.writes, m.who, m.off, m.shown, m.open, m.up, m.down = writes, who, off, Week.shown, S.openGen, up, down
    d.off, d.who = off, who
    -- The sums: MailMemory's one table, filled again only when asked here.
    if add and not off and MM and type(MM.Week) == "function" then d.sums = MM.Week(who) end
    local sums = (not off) and d.sums or nil

    -- Its text says why it is grey, as an inactive row's does.
    local entry = S.weekEntry
    local text = off and entry.offText or entry.onText
    if entry.text ~= text then
      entry.text = text
      if S.shown == entry then
        S.shown = false
        Insp.Show(entry)
      end
    end

    -- The switch, only where there is another character to show; the
    -- heading and the figures in what is left (Week.Fit).
    local chars = sums and sums.chars or d.chars or 1
    d.chars = chars
    local link, linkW = d.link, 0
    if chars > 1 then
      link:Show()
      LinkPaint(link)
      linkW = Week.SWITCH_W + Week.SWITCH_GAP
    else
      link:Hide()
    end
    local heading
    if chars > 1 and who == "all" then
      heading = ns.Plural("OPT_WEEK_ON_ALL", chars)
    else
      local H, MMod = ns.Helpers, ns.MailMemory
      local realm, name = H.PlayerRealm(), H.PlayerName()
      local shown
      if off or not (MMod and MMod.ClassName) then shown = H.ShownName(name) else shown = MMod.ClassName(realm, name, true) end
      heading = string.format(L["OPT_WEEK_ON"], shown or "")
    end
    T.SetColor(d.head.Title, off and "textDisabled" or "accent")

    -- The figures' words, then the line laid out for them.
    local labels, values = d.labels, d.values
    for j = 1, 4 do
      T.SetColor(labels[j], off and "textDisabled" or "textSecondary")
      local v = values[j]
      local words
      if not sums then
        words = DASH
      elseif j == 1 then
        words = WeekGold(sums.earned, v, "ff" .. up)
      elseif j == 2 then
        words = WeekGold(sums.spent, v, "ff" .. down)
      else
        words = tostring(j == 3 and sums.collected or sums.sent)
      end
      T.SetColor(v, off and "textDisabled" or "textPrimary")
      v:SetText(words)
    end
    -- What Week.Fit writes short where the line is over, in the same inks.
    d.goldSums, d.upHex, d.downHex = sums, "ff" .. up, "ff" .. down
    Week.Fit(d, heading, linkW, not (chars > 1 and who == "all"))
  end

  -- `/postbox debug card <n>` (Postbox.lua): the card filled with n sample
  -- characters, 0 to 25, for the session, so its scroll and its "+N more"
  -- line can be seen on an account with few characters -- names in a few
  -- class colours, mixed mail and gold, two short of time with their
  -- expiry marks, Seen from minutes to weeks -- and General brought up on
  -- it. 0, or a /reload, shows the real summary again. Never stored, and
  -- made only when asked for: Dash.Paint reads Dash.sample in place of
  -- MailMemory.Dashboard while it is set, its gen below zero so it never
  -- matches the real one's. A sample's line opens nothing. Not in the help.
  Dash.sample, Dash.sampleGen = false, 0
  function Panel.TryCard(arg)
    -- The most a sample has, and the most of them listed (MailMemory's
    -- DASH_CAP): past it, the "+N more" line.
    local MOST, CAP, HOUR = 25, 20, 3600
    local n = tonumber(arg)
    if not n or n < 0 or n > MOST or n ~= math.floor(n) then
      ns.Print(L("DEBUG_CARD_HELP", 0, MOST))
      return
    end
    if n == 0 then
      Dash.sample = false
      ns.Print(L["DEBUG_CARD_OFF"])
    else
      -- Name, class, mails, gold, Seen (hours ago), soonest (hours left)
      -- and fate, in the order MailMemory lists them: the mail short of
      -- time first, the soonest first, then the most recently seen.
      local DAY = 24
      local SPEC = {
        { "Vaelith", "DEATHKNIGHT", 6, 1240.5, 26 * DAY, 5, "back" },
        { "Corwick", "HUNTER", 2, 0, 9 * DAY, 19, "gone" },
        { "Seraphine", "PRIEST", 3, 86.2, 0.07, 28 * DAY },
        { "Brokk", "WARRIOR", 12, 0.5, 0.8, 21 * DAY },
        { "Thalindra", "MAGE", 1, 15500, 3, 29 * DAY },
        { "Nyssa", "ROGUE", 7, 0, 7, 17 * DAY },
        { "Ozrik", "SHAMAN", 24, 312, 20, 12 * DAY },
        { "Mirelle", "PALADIN", 4, 2.75, DAY, 26 * DAY },
        { "Tyveth", "EVOKER", 2, 0, 2 * DAY, 9 * DAY },
        { "Lunara", "DRUID", 48, 4820, 3 * DAY, 6 * DAY },
        { "Grimsby", false, 1, 0, 4 * DAY, 25 * DAY },
        { "Eshara", "MONK", 9, 47, 5 * DAY, 14 * DAY },
        { "Dorn", "WARLOCK", 5, 0, 6 * DAY, 8 * DAY },
        { "Ilyra", "DEMONHUNTER", 16, 1050, 8 * DAY, 11 * DAY },
        { "Bramble", "DRUID", 3, 0.12, 9 * DAY, 18 * DAY },
        { "Zekhar", "MAGE", 31, 0, 11 * DAY, 5 * DAY },
        { "Fenna", "HUNTER", 2, 19, 12 * DAY, 15 * DAY },
        { "Torvald", "WARRIOR", 8, 650, 14 * DAY, 7 * DAY },
        { "Quillon", "PRIEST", 1, 0, 15 * DAY, 13 * DAY },
        { "Saphra", "PALADIN", 11, 3.4, 17 * DAY, 4 * DAY },
        { "Holt", false, 5, 0, 18 * DAY, 10 * DAY },
        { "Ravenna", "WARLOCK", 1, 230, 20 * DAY, 6 * DAY },
        { "Pemberly", "ROGUE", 14, 0, 21 * DAY, 8 * DAY },
        { "Kestrin", "SHAMAN", 2, 77, 23 * DAY, 5 * DAY },
        { "Oswin", "EVOKER", 6, 0, 24 * DAY, 4 * DAY },
      }
      local now = time()
      local CS = ns.ContactService
      local data = { gen = Dash.sampleGen - 1, enabled = true, recorded = true, n = n, listed = math.min(n, CAP),
        rows = {}, mails = 0, gold = 0, soonest = nil, fate = nil, amber = false }
      for i = 1, n do
        local s = SPEC[i]
        local soonest, amber = now + math.floor(s[6] * HOUR), s[7] ~= nil
        data.rows[i] = { realm = false, name = s[1], mails = s[3], gold = math.floor(s[4] * 10000 + 0.5),
          seenAt = now - math.floor(s[5] * HOUR), soonest = soonest, fate = s[7], amber = amber,
          shown = (s[2] and CS and type(CS.WrapClass) == "function") and CS.WrapClass(s[2], s[1]) or s[1] }
        data.mails, data.gold = data.mails + s[3], data.gold + data.rows[i].gold
        if (amber and not data.amber) or (amber == data.amber and (not data.soonest or soonest < data.soonest)) then
          data.soonest, data.fate, data.amber = soonest, s[7], amber
        end
      end
      Dash.sampleGen, Dash.sample = data.gen, data
      ns.Print(ns.Plural("DEBUG_CARD", n))
    end
    -- The list from its top, General brought up, and the card painted.
    local d = S.dash
    if d then d.scroll:SetVerticalScroll(0) end
    Panel.SelectTab("general")
    Panel.Open()
    Dash.Paint()
  end
end

-------------------------------------------------------------
-- Tabs
--
-- Six house plates, like the window's own segments, each as wide as its
-- caption (Tabs.Fit): the selected one in the accent, the others neutral. The tab a feature's switch leads,
-- Minimap, says whether the feature is on: while the minimap icon is off,
-- its name in the disabled grey (the plate's `__pbDim`, Theme's
-- PaintPlate), the tab opening as any tab. The others have none: no one
-- switch is what such a tab is about (whose look the window wears is the
-- dot on Window's inspector's host badge; Mail Memory's switch is one row
-- of General's).
-------------------------------------------------------------
do
  local function TabClick(self)
    if S.tab ~= self.key then Panel.SelectTab(self.key) end
  end

  -- Only a caption cut short has anything to add.
  local function TabEnter(self)
    if self.__pbOverflowText then
      local T = ns.Theme
      T.TipBegin(self, "ANCHOR_BOTTOM")
      T.TipTitle(self.__pbOverflowText)
      GameTooltip:Show()
    end
  end

  local function TabLeave(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end

  function Tabs.Build(frame)
    local T = ns.Theme
    local edges = T.ColumnEdges(PANEL_W - 2 * EDGE, #TABS, TAB_GAP)
    for i = 1, #TABS do
      local spec = TABS[i]
      local plate = T.CreatePlate(frame, "tab")
      plate:SetHeight(TAB_H)
      plate:SetWidth(edges[i].width)
      plate:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE + edges[i].left, -TOP)
      plate.key, plate.caption = spec.key, L[spec.caption]
      plate:SetText(plate.caption)
      plate:SetScript("OnClick", TabClick)
      plate:HookScript("OnEnter", TabEnter)
      plate:HookScript("OnLeave", TabLeave)
      -- Under the Postbox style, the window tabs' plates (the options
      -- mockup's tabs): dark idle, a lit plate selected, a ring each.
      local skin = ns.Skin
      if skin and type(skin.StyleTabPlate) == "function" then skin.StyleTabPlate(plate) end
      S.plates[spec.key] = plate
    end
  end

  -- The least room each side of a tab's caption (Tabs.Fit).
  local TAB_PAD = 6

  -- The caption, cut to its plate where a translation will not fit, and
  -- centred. A unit's leeway: the plate's width is rounded to whole units.
  local function FitOne(plate)
    local T = ns.Theme
    local W = plate:GetWidth() or 0
    local room = W - 2 * TAB_PAD + 1
    local text = plate.Text
    T.FitText(text, room, plate.caption, plate)
    local shown = math.min(TextW(text), room)
    text:SetWidth(shown)
    text:ClearAllPoints()
    text:SetPoint("CENTER", plate, "CENTER", 0, 0)
  end

  -- Measured on every open, and after a font change. Each tab is as wide
  -- as its caption, and the room left over is shared
  -- evenly between them as padding, the same each side of every caption;
  -- never less than TAB_PAD a side. Where even that leaves too little (a
  -- long translation at a large text size), only the longest captions are
  -- cut, each to one width that just fits, their tooltips carrying them
  -- whole (FitOne).
  function Tabs.Fit()
    local T = ns.Theme
    local n = #TABS
    local strip = PANEL_W - 2 * EDGE
    local edges = T.ColumnEdges(strip, n, TAB_GAP, S.tabEdges)
    S.tabEdges = edges
    local need, fixed = S.tabNeed, S.tabFixed
    local room = strip - (n - 1) * TAB_GAP
    local sum = 0
    for i = 1, n do
      local plate = S.plates[TABS[i].key]
      local text = plate.Text
      text:SetText(plate.caption)
      need[i] = TextW(text)
      fixed[i] = need[i]
      sum = sum + need[i]
    end
    local pad = (room - sum) / (2 * n)
    if pad < TAB_PAD then
      -- Every tab at the least padding; the captions share what is left,
      -- the longest cut to one width (`cap`) and the rest whole.
      pad = TAB_PAD
      local left, spread = room - 2 * TAB_PAD * n, n
      local cap = left / n
      for _ = 1, n do
        local whole, any = 0, false
        for i = 1, n do
          if fixed[i] ~= false and need[i] <= cap then
            whole, any = whole + need[i], true
            fixed[i] = false
            spread = spread - 1
          end
        end
        if not any or spread == 0 then break end
        left = left - whole
        cap = left / spread
      end
      for i = 1, n do fixed[i] = math.min(need[i], cap) end
    end
    local x = 0
    for i = 1, n do
      local w = fixed[i] + 2 * pad
      local e = edges[i]
      e.left = math.floor(x + 0.5)
      e.right = math.floor(x + w + 0.5)
      e.width = e.right - e.left
      x = x + w + TAB_GAP
    end
    for i = 1, n do
      local plate, e = S.plates[TABS[i].key], edges[i]
      plate:ClearAllPoints()
      plate:SetPoint("TOPLEFT", plate:GetParent(), "TOPLEFT", EDGE + e.left, -TOP)
      plate:SetWidth(e.width)
      FitOne(plate)
    end
  end

  -- The tab's feature on or off: its name grey while it is off. Run when
  -- the switch moves.
  function Tabs.SetDim(key, on)
    local plate = S.plates[key]
    if not plate then return end
    if plate.__pbDim ~= not on then
      plate.__pbDim = not on
      ns.Theme.RepaintPlate(plate)
    end
  end

  function Tabs.Select(key)
    for i = 1, #TABS do
      local k = TABS[i].key
      S.pages[k]:SetShown(k == key)
      ns.Theme.SetPlateSelected(S.plates[k], k == key)
    end
  end
end

-------------------------------------------------------------
-- What a switch or a window changes elsewhere on the panel
-------------------------------------------------------------

-- The minimap icon's switch: its rows grey with it, its tab's name, the
-- icon on its stage.
function State.Minimap()
  local Icon = ns.MinimapButton
  local on = Icon and Icon.GetEnabled and Icon.GetEnabled() and true or false
  Rows.SetBlock(S.minimapBlock, on)
  -- Flash on new mail, on General, is drawn on the icon too. The marker's
  -- rows are in the block, and grey for more besides (State.Warnings,
  -- State.MinimapRows).
  if S.flashCell then Rows.SetEnabled(S.flashCell, on) end
  State.MinimapRows()
  State.Warnings()
  Tabs.SetDim("minimap", on)
  Ctx.Paint("minimap")
end

-- The rows that need something else grey while it is not there, each
-- saying what turns it on (Rows.Why). The marker's look -- Shape, Color,
-- Anchor, Offset X and Offset Y -- while there is no marker to wear it:
-- Mail Memory off, Warn about Off, Marker on the icon off, or the minimap
-- icon it is drawn on off (its block has them grey already). On the
-- Minimap tab, with the icon on: Mail waiting here and Mail on other
-- characters while Mail Memory is off, which alone can tell them, their
-- choices kept and one reason said for both (until it is on, the icon
-- shows New mail's look while the game's own icon would, else Nothing
-- waiting's); Count on icon while Mail Memory is off, which it is made
-- from; Count size while there is no count; Pulse while no kind of mail
-- is Glowing, the one look whose glow it moves. New mail and Nothing
-- waiting never grey, nor does Glow color: the flash on new mail wears it
-- too. With the icon off the Minimap tab's block
-- has its rows grey already, saying to turn the icon on.
function State.MinimapRows()
  local Icon, rows = ns.MinimapButton, S.mmRows
  if not (Icon and rows and Icon.GetEnabled) then return end
  local UI = ns.MailboxUI
  local icon = Icon.GetEnabled() and true or false
  local memory = UI.GetOption("mailMemory") and true or false
  local warning = (UI.GetMemoryWarn and UI.GetMemoryWarn() or "any") ~= "off"
  local marked = Icon.GetMarkerOn and Icon.GetMarkerOn() and true or false
  local marking = icon and memory and warning and marked
  local why = (not memory and "OPT_MINIMAP_WHY_MEMORY") or (not warning and "OPT_MINIMAP_WHY_WARN")
    or (not marked and "OPT_MINIMAP_WHY_MARKER") or "OPT_MINIMAP_WHY_SWITCH"
  if rows.marker then Rows.SetEnabled(rows.marker, marking, why) end
  if rows.color then Rows.SetEnabled(rows.color, marking, why) end
  if rows.corner then Rows.SetEnabled(rows.corner, marking, why) end
  if rows.offx then Rows.SetEnabled(rows.offx, marking, why) end
  if rows.offy then Rows.SetEnabled(rows.offy, marking, why) end
  if not icon then return end
  if rows.here then Rows.SetEnabled(rows.here, memory, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
  if rows.alts then Rows.SetEnabled(rows.alts, memory, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
  -- Each kind's Color: grey with its line, and while its kind is Hidden,
  -- which wears no color; Mail Memory's reason first.
  for _, id in ipairs({ "new", "here", "alts", "none" }) do
    local color = rows["c" .. id]
    if color then
      local told = memory or id == "new" or id == "none"
      local hidden = Icon.GetLook and Icon.GetLook(id) == "hide"
      Rows.SetEnabled(color, told and not hidden, told and "OPT_MINIMAP_WHY_HIDDEN_COLOR" or "OPT_MINIMAP_WHY_MEMORY_SHOW")
    end
  end
  Pages.MinimapCells()
  if rows.count then Rows.SetEnabled(rows.count, memory, "OPT_MINIMAP_WHY_MEMORY") end
  if rows.pulse then Rows.SetEnabled(rows.pulse, Icon.GetGlow and Icon.GetGlow() and true or false, "OPT_MINIMAP_WHY_PULSE") end
  if rows.countSize then
    local counting = Icon.GetCount and Icon.GetCount() ~= "off"
    Rows.SetEnabled(rows.countSize, memory and counting and true or false,
      memory and "OPT_MINIMAP_WHY_COUNT" or "OPT_MINIMAP_WHY_MEMORY")
  end
end

-- The two warnings that follow Warn about, grey while it is Off or Mail
-- Memory, which the warnings are made from, is off, each saying what turns
-- it on. General's Chat line at login, beside Flash on new mail and so
-- outside Warn about's block: Mail Memory's reason first, as the block
-- would say it. The Minimap tab's Marker on the icon, in the icon's block
-- (off, the block has it grey, saying to turn the icon on).
function State.Warnings()
  local UI, Icon = ns.MailboxUI, ns.MinimapButton
  local memory = UI.GetOption("mailMemory") and true or false
  local warning = (UI.GetMemoryWarn and UI.GetMemoryWarn() or "any") ~= "off"
  local cells = S.warnCells
  if cells then
    Rows.SetEnabled(cells.chat, memory and warning, (not memory and "OPT_MEMORY_WHY") or "OPT_WARN_WHY")
  end
  local marker = S.markerCell
  if not marker then return end
  local icon = Icon and Icon.GetEnabled and Icon.GetEnabled() and true or false
  Rows.SetEnabled(marker, memory and warning and icon, (not memory and "OPT_MINIMAP_WHY_MEMORY")
    or (not warning and "OPT_MINIMAP_WHY_WARN") or "OPT_MINIMAP_WHY_SWITCH")
end

-- Bar look, Bar says (and its Count), Bar icon, Bar color and Shadow color
-- are grey while finished mail does not stand under the bar (Finished mail
-- is not Below the inbox), saying what turns them on (Rows.Why); Bar says'
-- words' box with them. Shadow color is grey too while Bar look is not
-- Island, the one look with a shadow, saying so. Bar says laid out for its
-- choice: Custom's words in its box (Rows.WordsBox).
function State.BarSays()
  local cell, UI = S.barSaysCell, ns.MailboxUI
  if not cell then return end
  local on = (UI and type(UI.GetReadMode) == "function" and UI.GetReadMode() or "fold") == "fold"
  Rows.SetEnabled(cell, on)
  Rows.WordsBoxEnable(cell, on)
  if cell.layBox then cell.layBox(cell) end
  if S.barCountCell then Rows.SetEnabled(S.barCountCell, on) end
  if S.barLookCell then Rows.SetEnabled(S.barLookCell, on) end
  if S.barIconCell then Rows.SetEnabled(S.barIconCell, on) end
  if S.barColorCell then Rows.SetEnabled(S.barColorCell, on) end
  if S.barShadowCell then
    local island = (UI and type(UI.GetDividerLook) == "function" and UI.GetDividerLook() or "notch") == "notch"
    Rows.SetEnabled(S.barShadowCell, on and island, on and "OPT_BAR_SHADOW_WHY" or "OPT_DIVIDER_WHY")
  end
end

-- Row layout stays live with Larger mail rows on: History, Mail Memory and
-- another character's box are one line whatever the Mail tab's rows are.
-- Its inspector then says the Mail tab's own rows are not among them.
function State.RowLayout()
  local cell = S.lanesCell
  if not cell then return end
  local larger = not ns.MailboxUI.GetOption("compactRows")
  cell.entry = (larger and cell.largeEntry or cell.plainEntry) or cell.entry
end

-- Mail Memory's switch: the rows it governs grey with it -- Character
-- order (Hidden characters stays live: hiding acts without it), the
-- expiring-mail warnings under Alerts, the
-- marker and
-- what else the Minimap tab makes from it there -- and the summary made
-- from it says so (Dash), its strip and its tile grey too.
function State.Memory()
  local on = ns.MailboxUI.GetOption("mailMemory") and true or false
  Rows.SetBlock(S.memoryBlock, on)
  Rows.SetBlock(S.warnBlock, on)
  -- Character order says again why Warnings first is faint, where it is.
  State.CharacterOrder()
  State.Warnings()
  State.MinimapRows()
  -- The minimap icon's rows read Mail Memory (Show the icon for): its look
  -- as the switch now leaves it.
  local Icon = ns.MinimapButton
  if Icon and Icon.Refresh then Icon.Refresh() end
  if S.tab == "general" then Ctx.Paint("general") end
end

-- Sound on new mail's choices: Off, then Postbox's own, the game's,
-- EllesmereUI's own where it is loaded and, where another addon has loaded
-- LibSharedMedia-3.0, the sounds it holds, each group under its name (a
-- heading the list shows and nobody picks). A shared or EllesmereUI sound
-- chosen and gone since (its addon off) stays in the list, named as not
-- found: the mail chime plays in its place (MinimapButton's PlayTone).
-- Made again only when what it lists has moved -- the shared or
-- EllesmereUI sounds' count, or the one not found -- so an open builds
-- nothing new.
-- Sound on a sale's (`which` "sale") are the same and one more of the
-- game's, its own default, the loot coins (MinimapButton's MB.SALE_TONES),
-- kept apart: each list names its own sound not found.
local Tones = {
  key = false, items = false,
  sale = { key = false, items = false },
  NAMES = {
    soft = "OPT_SOUND_SOFT", bell = "OPT_SOUND_BELL", tock = "OPT_SOUND_TOCK",
    rise = "OPT_SOUND_RISE", marimba = "OPT_SOUND_MARIMBA", bubble = "OPT_SOUND_BUBBLE",
    glass = "OPT_SOUND_GLASS", notes = "OPT_SOUND_NOTES", bump = "OPT_SOUND_BUMP",
    kerching = "OPT_SOUND_KERCHING", quickching = "OPT_SOUND_QUICKCHING",
    register = "OPT_SOUND_REGISTER", regbell = "OPT_SOUND_REGBELL",
    chime = "OPT_SOUND_CHIME", page = "OPT_SOUND_PAGE", ping = "OPT_SOUND_PING",
    auction = "OPT_SOUND_AUCTION", clock = "OPT_SOUND_CLOCK", coins = "OPT_SOUND_COINS",
  },
  GROUPS = { { "postbox", "OPT_SOUND_GROUP_POSTBOX" }, { "game", "OPT_SOUND_GROUP_GAME" } },
}

-- The sound a list's row has chosen: Sound on new mail's, or (`which`
-- "sale") Sound on a sale's.
function State.ToneOf(which)
  local Icon = ns.MinimapButton
  if which == "sale" then return Icon and Icon.GetSaleTone and Icon.GetSaleTone() or "off" end
  return Icon and Icon.GetAlertTone and Icon.GetAlertTone() or "off"
end

function State.ToneItems(which)
  local Icon = ns.MinimapButton
  local shared, count
  if Icon and Icon.SharedSounds then shared, count = Icon.SharedSounds() end
  count = count or 0
  local current = State.ToneOf(which)
  local memo = (which == "sale") and Tones.sale or Tones
  local missing = Icon and Icon.SharedName and Icon.SharedName(current) or nil
  if missing and Icon.SharedPresent(current) then missing = nil end
  -- EllesmereUI's own, where it is loaded, and one chosen and gone since.
  local euiIds, euiSounds, euiCount
  if Icon and Icon.EuiSounds then euiIds, euiSounds, euiCount = Icon.EuiSounds() end
  local euiMissing = Icon and Icon.EuiId and Icon.EuiId(current) or nil
  if euiMissing and Icon.EuiPresent(current) then euiMissing = nil end
  local key = count .. "\1" .. (missing or "") .. "\1" .. (euiCount or 0) .. "\1" .. (euiMissing or "")
  if memo.items and memo.key == key then return memo.items end

  local items = { { id = "off", name = L["OPT_ALERT_OFF"] } }
  local tones = (Icon and ((which == "sale") and Icon.SALE_TONES or Icon.ALERT_TONES)) or {}
  local group = (Icon and Icon.TONE_GROUP) or {}
  for g = 1, #Tones.GROUPS do
    local which, heading = Tones.GROUPS[g][1], Tones.GROUPS[g][2]
    items[#items + 1] = { heading = true, name = L[heading] }
    for i = 1, #tones do
      local id = tones[i]
      if group[id] == which then
        items[#items + 1] = { id = id, name = Tones.NAMES[id] and L[Tones.NAMES[id]] or id }
      end
    end
  end
  -- EllesmereUI's group, under its name (a name, the same in every
  -- language), before the shared sounds'.
  if (euiCount or 0) > 0 or euiMissing then
    items[#items + 1] = { heading = true, name = "EllesmereUI" }
    if euiMissing then
      items[#items + 1] = { id = current, name = string.format(L["OPT_SOUND_MISSING"], euiMissing) }
    end
    for i = 1, euiIds and #euiIds or 0 do
      local id = euiIds[i]
      items[#items + 1] = { id = Icon.EUI_PREFIX .. id, name = euiSounds[id].name }
    end
  end
  local first = #items + 1
  if missing then
    items[#items + 1] = { id = current, name = string.format(L["OPT_SOUND_MISSING"], missing) }
  end
  for i = 1, shared and #shared or 0 do
    local name = shared[i]
    if type(name) == "string" and name ~= "None" then
      items[#items + 1] = { id = Icon.LSM_PREFIX .. name, name = name }
    end
  end
  if #items >= first then
    table.insert(items, first, { heading = true, name = L["OPT_SOUND_GROUP_ADDONS"] })
  end
  memo.key, memo.items = key, items
  return items
end

-- The sound's play button plays the sound chosen, and has nothing to play
-- on Off (Rows.Play). The choices are made again where another addon's
-- sounds have come or gone since the list was made (State.ToneItems).
-- Both rows: Sound on new mail's, and Sound on a sale's, whose box is
-- painted again too, since an unset sale sound follows the mail sound's
-- Off (MinimapButton's SaleTone).
function State.Tone()
  State.ToneRow(S.toneCell, nil)
  State.ToneRow(S.saleCell, "sale")
end

function State.ToneRow(cell, which)
  local play = cell and cell.play
  if not play then return end
  local items = State.ToneItems(which)
  if cell.items ~= items then
    cell.items = items
    if cell.dd.SetItems then cell.dd:SetItems(items) end
    -- The search's index lists the new choices when next used.
    S.findIndex = nil
    Rows.PaintDropdown(cell)
  elseif which == "sale" then
    Rows.PaintDropdown(cell)
  end
  play:SetEnabled(State.ToneOf(which) ~= "off")
  Rows.PaintPlay(cell)
end

-- Who the window's look comes from. Re-derived on every open rather than
-- fixed at build: it describes the LIVE session -- who is painting right
-- now, not what is saved for the next one -- and EllesmereUI can be
-- published late by a load-on-demand addon, its skin claiming through a
-- deferred handshake.
--
-- The two descriptions take different numbers of arguments (the override
-- one names the host twice: once for the window, once for the minimap it
-- still follows) and ns.L formats through string.format WITHOUT a pcall,
-- so each is given exactly its own.
function State.Inheritance()
  local host = S.installedHost
  local entry = S.idle.window
  local title, text
  if not host then
    title, text = L["OPT_STYLE_TITLE"], L["OPT_STYLE_DESC"]
    if entry.title ~= title or entry.text ~= text then
      entry.title, entry.text = title, text
      S.textGen = S.textGen + 1
    end
    return
  end
  -- EllesmereUI on one of its stock looks, with the style left on
  -- EllesmereUI: its skin stood down so Postbox could wear its own Blizzard
  -- look beside Blizzard's windows. Still green -- the window is following
  -- the host, just not in the host's own paint -- and said in the host's
  -- own words for the look, so the player can find the switch.
  local eui = ns.SkinEllesmere
  local stock = eui and type(eui.GetStockLook) == "function" and eui.GetStockLook()
  local stockName = stock == "classic" and L["OPT_STYLE_LOOK_CLASSIC"]
    or stock == "blizzard" and L["OPT_STYLE_LOOK_BLIZZARD"] or nil
  -- The name the words carry: the host painting, where one is (ElvUI's look
  -- can be worn beside EllesmereUI), else the installed host.
  local painter = HostSkinName()
  S.hostName = painter or host
  if painter then
    S.badgeGreen, S.hostKey = true, "OPT_STYLE_INHERIT"
    title = L("OPT_STYLE_INHERIT", painter)
    -- s40 K02: ElvUI's font reaches Postbox's text when a window next opens
    -- (Theme.CheckHostFonts), not at once as its colors do: said in words
    -- of its own.
    text = L(painter == "ElvUI" and "OPT_STYLE_INHERIT_ELVUI_DESC" or "OPT_STYLE_INHERIT_DESC", painter)
  elseif stockName then
    S.badgeGreen, S.hostKey = true, "OPT_STYLE_FOLLOW"
    title = L("OPT_STYLE_FOLLOW", host)
    text = L("OPT_STYLE_FOLLOW_DESC", host, stockName)
  else
    S.badgeGreen, S.hostKey = false, "OPT_STYLE_OVERRIDE"
    title = L("OPT_STYLE_OVERRIDE", host)
    text = L("OPT_STYLE_OVERRIDE_DESC", host, host)
  end
  if entry.title ~= title or entry.text ~= text then
    entry.title, entry.text = title, text
    S.textGen = S.textGen + 1
  end
end

-- The Postbox window's mark, where the window is on screen (at a mailbox,
-- or already up as the preview); nil otherwise, and arranging then opens
-- the window's preview (MailboxUI.OpenPreview).
function State.ArrangeToggle()
  local UI = ns.MailboxUI
  local window = UI and UI._frame
  if window and window:IsShown() and window.ArrangeButton then return window.ArrangeButton end
  return nil
end

-- The arrange button is always live: at a mailbox it arranges the Postbox
-- window, anywhere else that window's preview. Its icon and caption are
-- painted together (Rows.PaintCaption), and kept so by the theme's own
-- repaint; painted again on each open all the same, as a look that keeps
-- no paint (a host's) has no repaint of its own.
function State.Arrange(cell)
  cell = cell or S.arrangeCell
  if not cell then return end
  Rows.PaintCaption(cell.button)
end

-- Hidden characters (Core/MailMemory.lua, 2b): a dropdown in the row's
-- control place, as its neighbours have one, whose caption says how many
-- are hidden ("None", "3 hidden"). Open, it lists every character Postbox
-- knows but the one being played, by name, each as the character list
-- writes it (class colour, realm where it is another), marked while it is
-- hidden: a click hides or shows that one at once and the list stays open
-- (Dropdown.Menu, keepOpen), and Show all in its foot, gray while none is
-- hidden, shows them all. It is the way back that is always here, even once
-- nobody is left for the character list to offer, so a hidden character
-- Mail Memory no longer holds is listed too.
--
-- Its items are made when it opens; the menu is made again only when the
-- characters it lists have changed (a new alt seen), so an open makes no
-- frames. What it changed is repainted everywhere once, as it closes
-- (MM.HiddenChanged), as the character list does it. The row has no
-- choices of its own: the options search finds it by its name, and Reset
-- this tab leaves who is hidden alone -- the player made it, it is kept at
-- the saved variables' root, never in the profile (TabReset.Units reads
-- the profile only).
-- Twelve names show before the list scrolls, as a select's long list does,
-- over Show all in its foot.
State.HIDDEN_MENU_H = 12 * 20 + 2 * 4 + 26

-- How many are hidden, the character being played aside (it is never
-- hidden from itself, and its own menu does not list it).
function State.HiddenCount()
  local Memory = ns.MailMemory
  if not (Memory and type(Memory.HiddenCharacters) == "function") then return 0 end
  local H = ns.Helpers
  local myRealm, myName = H.PlayerRealm(), H.PlayerName()
  local list, n = Memory.HiddenCharacters(), 0
  for i = 1, #list do
    if not (list[i].realm == myRealm and list[i].name == myName) then n = n + 1 end
  end
  return n
end

-- The caption: None, or how many.
function State.Hidden()
  local cell = S.hiddenRow
  if not cell then return end
  local n = State.HiddenCount()
  cell.dd:SetText(n > 0 and ns.Plural("OPT_HIDDEN_COUNT", n) or L["OPT_HIDDEN_NONE"])
end

-- `hid`, the row's own (State.HiddenRow) -> the characters the menu lists,
-- { realm, name } by name then realm, into hid.who, and the key that says
-- who they are.
function State.HiddenWho(hid)
  local Memory = ns.MailMemory
  local H = ns.Helpers
  local myRealm, myName = H.PlayerRealm(), H.PlayerName()
  local who, seen = {}, {}
  local function Add(realm, name)
    if type(realm) ~= "string" or type(name) ~= "string" then return end
    if realm == myRealm and name == myName then return end
    local key = realm .. "\001" .. name
    if seen[key] then return end
    seen[key] = true
    who[#who + 1] = { realm = realm, name = name, key = key }
  end
  local chars = Memory.Characters()
  for i = 1, #chars do Add(chars[i].realm, chars[i].name) end
  local hidden = Memory.HiddenCharacters()
  for i = 1, #hidden do Add(hidden[i].realm, hidden[i].name) end
  table.sort(who, function(a, b)
    if a.name ~= b.name then return a.name < b.name end
    return a.realm < b.realm
  end)
  local keys = {}
  for i = 1, #who do keys[i] = who[i].key end
  return who, table.concat(keys, "\002")
end

-- The toggle's click: the menu, made for who is listed now, open or shut.
function State.HiddenToggle(cell)
  local hid = cell.hid
  local Memory = ns.MailMemory
  local Drop = ns.Core.UI.Dropdown
  if not (Memory and type(Memory.Characters) == "function" and Drop and type(Drop.Menu) == "function") then return end
  if hid.menu and hid.menu:IsShown() then
    hid.menu:Close()
    return
  end
  local who, key = State.HiddenWho(hid)
  if not hid.menu or key ~= hid.key then
    if hid.menu then hid.menu:Close() end
    hid.who, hid.key = who, key
    local items = {}
    for i = 1, #who do items[i] = { id = i, name = Memory.ClassName(who[i].realm, who[i].name) } end
    items[#items + 1] = { id = "all", name = L["OPT_HIDDEN_SHOW_ALL"], rule = true, action = true, glyph = "eye" }
    hid.opts = {
      keepOpen = true,
      alignRight = true,
      maxListHeight = State.HIDDEN_MENU_H,
      checked = function(id)
        local w = hid.who[id]
        return w ~= nil and Memory.IsHidden(w.realm, w.name)
      end,
      disabled = function(id) return id == "all" and State.HiddenCount() == 0 end,
      onPick = function(id)
        if id == "all" then
          Memory.ShowAllHidden(true)
        else
          local w = hid.who[id]
          if not w then return end
          Memory.SetHidden(w.realm, w.name, not Memory.IsHidden(w.realm, w.name))
        end
        hid.changed = true
        State.Hidden()
      end,
      -- Show all says what it does; the names need no words of their own.
      onEnter = function(row, item)
        if item.id ~= "all" then return end
        Tip.Begin(row, L["OPT_HIDDEN_SHOW_ALL"], L["OPT_HIDDEN_SHOW_ALL_DESC"])
        Tip.Show(row)
      end,
      onLeave = function() GameTooltip:Hide() end,
      -- The row holds the panel while it is open, as a select's list does.
      -- Its caret turns while it is open, as a select's (Dropdown.TurnCaret).
      onOpen = function()
        Rows.Hold(cell)
        Drop.TurnCaret(cell.control, true)
      end,
      onClose = function()
        -- Shut for good: a list hidden with the panel would come back
        -- shown when it opens again.
        if hid.menu then hid.menu:Close() end
        Drop.TurnCaret(cell.control, false)
        Rows.Release(cell)
        if hid.changed then
          hid.changed = false
          Memory.HiddenChanged()
        end
      end,
    }
    hid.menu = Drop.Menu(cell.control, items, hid.opts)
  end
  -- Never narrower than the toggle it opens from.
  hid.opts.minWidth = cell.control:GetWidth() or 0
  hid.menu:Toggle()
end

-- The row, in `col` (General's Characters, last).
function State.HiddenRow(col)
  local cell = Rows.Dropdown(col, {
    title = L["HIDDEN_TITLE"], text = L["HIDDEN_DESC"],
    items = { { id = "count", name = L["OPT_HIDDEN_NONE"] } },
    get = function() return "count" end,
    set = function() end,
  })
  -- No choices for the search to list or the refresh to paint: the
  -- caption is State.Hidden's.
  cell.items = {}
  cell.hid = { who = {}, key = false, menu = false, opts = false, changed = false }
  cell.control:SetScript("OnClick", function() State.HiddenToggle(cell) end)
  S.hiddenRow = cell
  return cell
end

-- All mail takes (Options > Mail tab > Collecting): what All mail over the
-- whole box takes, by who sent it -- the auction house, the game, the
-- player's characters, other players (MailService's Mail.SenderKind). The
-- setting is MailboxUI's set of kinds (GetAllMailTakes: nil for every
-- mail, the default, else kind -> true), stored as it always was, so a
-- value saved by the two-choice row reads the same here. A dropdown in the
-- row's control place whose caption says what All mail takes: "Every mail"
-- with all four ticked, else the kinds it takes in one phrase ("Auction
-- house, game and my characters"), cut by the box's own rules where long.
-- Open, it is a menu as Hidden characters' (Dropdown.Menu, keepOpen): each
-- kind ticked while taken, a click unticks or ticks it at once and the list
-- stays open; the last ticked kind is drawn faint and its click does
-- nothing, so All mail never takes nothing. One row, as the two-choice row
-- was: the window keeps its height. The kinds are the row's choices, so the
-- options search finds the row by them; Reset this tab reads the set
-- through the row's `get` (TabReset.Units), as before.
State.TAKES_NAME = { ah = "OPT_TAKES_AH", game = "OPT_TAKES_GAME", own = "OPT_TAKES_OWN", players = "OPT_TAKES_PLAYERS" }
State.TAKES_IN = { ah = "OPT_TAKES_AH_IN", game = "OPT_TAKES_GAME_IN", own = "OPT_TAKES_OWN_IN", players = "OPT_TAKES_PLAYERS_IN" }
-- Each stored value's caption, made once (fifteen sets at most).
State.takesWords = {}

-- id (the kind's place in MailboxUI.SENDER_KINDS) -> whether All mail
-- takes that kind now.
function State.TakesHas(id)
  local UI = ns.MailboxUI
  local kind = UI.SENDER_KINDS[id]
  if not kind then return false end
  local set = UI.GetAllMailTakes()
  return set == nil or set[kind] == true
end

-- How many kinds All mail takes now.
function State.TakesCount()
  local n, kinds = 0, ns.MailboxUI.SENDER_KINDS
  for i = 1, #kinds do
    if State.TakesHas(i) then n = n + 1 end
  end
  return n
end

-- The setting as one word for what reads it as a value (Reset this tab's
-- probe, the dropdown's selection, which no choice matches): "every", or
-- the kinds taken as stored ("ah,game,own").
function State.TakesKey()
  local UI = ns.MailboxUI
  if not (UI and UI.GetAllMailTakes and UI.GetAllMailTakes()) then return "every" end
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.allMailTakes")
  return "takes:" .. tostring(stored)
end

-- The caption for the set All mail takes now: "Every mail", the one kind's
-- name, or the first kind's name and the others joined in the locale's
-- list ("Auction house, game and my characters").
function State.TakesWords()
  local UI = ns.MailboxUI
  local set = UI.GetAllMailTakes()
  if not set then return L["OPT_ALL_TAKES_EVERY"] end
  local key = State.TakesKey()
  local words = State.takesWords[key]
  if words then return words end
  local kinds = UI.SENDER_KINDS
  local last
  for i = 1, #kinds do
    local kind = kinds[i]
    if set[kind] then
      if not words then
        words = L[State.TAKES_NAME[kind]]
      else
        if last then words = words .. L["OPT_TAKES_SEP"] .. last end
        last = L[State.TAKES_IN[kind]]
      end
    end
  end
  if last then words = string.format(L["OPT_TAKES_AND"], words, last) end
  -- No kind at all: a value written by hand (the row never stores one),
  -- read as it always was -- All mail takes nothing -- and said so.
  words = words or L["OPT_HIDDEN_NONE"]
  State.takesWords[key] = words
  return words
end

-- The caption, painted where the row stands (S.refresh, and each tick).
function State.Takes()
  local cell = S.takesRow
  if not cell then return end
  cell.dd:SetText(State.TakesWords())
end

-- A click on kind `id` in the open menu: taken -> left, left -> taken,
-- never the last kind taken. Stored as the set (MailboxUI.SetAllMailTakes:
-- every kind is stored as nothing, the default), which asks the Mail tab's
-- list to count All mail again.
function State.TakesFlip(id)
  local UI = ns.MailboxUI
  local kinds = UI.SENDER_KINDS
  local kind = kinds[id]
  if not kind then return end
  local on = State.TakesHas(id)
  if on and State.TakesCount() <= 1 then return end
  local set = {}
  for i = 1, #kinds do
    if State.TakesHas(i) then set[kinds[i]] = true end
  end
  set[kind] = (not on) or nil
  UI.SetAllMailTakes(set)
  State.Takes()
end

-- The toggle's click: the menu, made once, open or shut.
function State.TakesToggle(cell)
  local tk = cell.takes
  local Drop = ns.Core.UI.Dropdown
  local UI = ns.MailboxUI
  if not (Drop and type(Drop.Menu) == "function" and UI and type(UI.SetAllMailTakes) == "function") then return end
  if tk.menu and tk.menu:IsShown() then
    tk.menu:Close()
    return
  end
  if not tk.menu then
    tk.opts = {
      keepOpen = true,
      alignRight = true,
      checked = State.TakesHas,
      -- The last kind taken: faint, its click does nothing.
      disabled = function(id) return State.TakesHas(id) and State.TakesCount() <= 1 end,
      onPick = State.TakesFlip,
      -- The row holds the panel while it is open, as a select's list does.
      -- Its caret turns while it is open, as a select's (Dropdown.TurnCaret).
      onOpen = function()
        Rows.Hold(cell)
        Drop.TurnCaret(cell.control, true)
      end,
      onClose = function()
        if tk.menu then tk.menu:Close() end
        Drop.TurnCaret(cell.control, false)
        Rows.Release(cell)
      end,
    }
    tk.menu = Drop.Menu(cell.control, cell.items, tk.opts)
  end
  -- Never narrower than the toggle it opens from.
  tk.opts.minWidth = cell.control:GetWidth() or 0
  tk.menu:Toggle()
end

-- The row, in `col` (the Mail tab's Collecting).
function State.TakesRow(col)
  local kinds = ns.MailboxUI.SENDER_KINDS
  local items = {}
  for i = 1, #kinds do items[i] = { id = i, name = L[State.TAKES_NAME[kinds[i]]] } end
  local cell = Rows.Dropdown(col, {
    title = L["OPT_ALL_TAKES_TITLE"], text = L["OPT_ALL_TAKES_DESC"],
    items = items,
    get = State.TakesKey,
    set = function() end,
  })
  cell.takes = { menu = false, opts = false }
  cell.control:SetScript("OnClick", function() State.TakesToggle(cell) end)
  S.takesRow = cell
  State.Takes()
  return cell
end

-------------------------------------------------------------
-- The pages
--
-- Each tab's rows, in the order a player reads them. Every setting keeps
-- the saved path, the default and the effect it has always had; only where
-- it sits has changed.
-------------------------------------------------------------

-- Keep History for: how far back History goes, Received and Sent alike,
-- on General under Memory and history (Pages.general), after the switch.
function Pages.historyDays(col)
  -- How far back History goes, or Never, which turns it off (stored as 0):
  -- that clears what History kept on every character, so it is asked
  -- first, and until the answer the choice shows what it was. Cancel leaves
  -- it there. Where the client has no popup, it is set as it was before.
  -- In order, the shortest first: Never, then the days, then a year.
  local dayItems = { { id = 0, name = L["OPT_HISTORY_NEVER"] } }
  for _, days in ipairs({ 7, 14, 21, 30, 60, 90, 180 }) do
    dayItems[#dayItems + 1] = { id = days, name = ns.Plural("OPT_HISTORY_DAYS", days) }
  end
  dayItems[#dayItems + 1] = { id = 365, name = L["OPT_HISTORY_YEAR"] }
  local POPUP_HISTORY_OFF = "POSTBOX_HISTORY_OFF"
  local keep
  keep = Rows.Dropdown(col, {
    title = L["OPT_HISTORY_KEEP_TITLE"], text = L["OPT_HISTORY_KEEP_DESC"],
    items = dayItems,
    get = function() return ns.MailboxUI.GetHistoryDays and ns.MailboxUI.GetHistoryDays() or 7 end,
    set = function(id)
      local UI = ns.MailboxUI
      if not UI.SetHistoryDays then return end
      local asks = type(StaticPopupDialogs) == "table" and type(StaticPopup_Show) == "function"
      if id ~= 0 or not asks or (UI.GetHistoryDays and UI.GetHistoryDays() == 0) then
        UI.SetHistoryDays(id)
        -- History holds greys or comes back with it, and General's 7-day
        -- card (Dash.Week).
        State.HistoryHolds()
        Ctx.Repaint()
        return
      end
      Rows.PaintDropdown(keep)
      if not StaticPopupDialogs[POPUP_HISTORY_OFF] then
        StaticPopupDialogs[POPUP_HISTORY_OFF] = {
          text = "%s",
          button1 = L["BTN_HISTORY_OFF"],
          button2 = L["COD_CONFIRM_CANCEL"],
          OnAccept = function()
            if ns.MailboxUI.SetHistoryDays then ns.MailboxUI.SetHistoryDays(0) end
            Panel.RefreshControls()
          end,
          timeout = 0,
          whileDead = true,
          hideOnEscape = true,
          showAlert = true,
        }
      end
      ns.Theme.LiftPopup(StaticPopup_Show(POPUP_HISTORY_OFF, L["MSG_HISTORY_OFF_CONFIRM"]))
    end,
  })
  return keep
end

-- History holds: how many mails History keeps for each character, Received
-- and Sent each (UI.GetHistoryCap), under Keep History for. A lower choice
-- never asks: it is trimmed to as a lower Keep History is. Grey while
-- History is Never, saying so (State.HistoryHolds).
function Pages.historyHolds(col)
  local UI = ns.MailboxUI
  if not (UI and UI.GetHistoryCap) then return end
  -- Each count in the locale's own digits and plural: 1,000 mails.
  local sep = L["OPT_HISTORY_HOLDS_SEP"]
  local items = {}
  for _, n in ipairs({ 1000, 2500, 5000 }) do
    local digits = tostring(n)
    local grouped = digits:sub(1, #digits - 3) .. sep .. digits:sub(-3)
    local name = (ns.Plural("OPT_HISTORY_HOLDS_MAILS", n):gsub(digits, grouped, 1))
    items[#items + 1] = { id = n, name = name }
  end
  local cell = Rows.Dropdown(col, {
    title = L["OPT_HISTORY_HOLDS_TITLE"], text = L["OPT_HISTORY_HOLDS_DESC"], items = items,
    get = function() return UI.GetHistoryCap() end,
    set = function(id) UI.SetHistoryCap(id) end,
  })
  Rows.Why(cell, "OPT_HISTORY_HOLDS_WHY")
  S.historyHoldsCell = cell
  return cell
end

-- History holds is live while History keeps anything, grey under Never.
-- On every open, after a reset and after Keep History for is picked.
function State.HistoryHolds()
  local cell = S.historyHoldsCell
  local UI = ns.MailboxUI
  if not (cell and UI and type(UI.GetHistoryDays) == "function") then return end
  Rows.SetEnabled(cell, UI.GetHistoryDays() ~= 0, "OPT_HISTORY_HOLDS_WHY")
end

-- The Mail tab: how a row looks, what stands under the list, and how the
-- tab collects.
function Pages.mail(col)
  -- A setting the drawing of the window shows: its text stands under the
  -- drawing, never over it (Layout), and while it is pointed at the drawing
  -- rings `part`, what it changes (MW.RingTarget).
  local function Shown(entry, part)
    entry.stage, entry.part = "mail", part
  end
  Rows.Group(col, L["OPT_ROWS_HEADING"])
  -- Which columns a row shows, in what order, and the gold's and the time
  -- left's own choices are arranged in the window itself, where the rows
  -- are (Core/Arrange.lua). This is the way in from here: the same one the
  -- mark beside the cog is, a row like the others with its button on the
  -- right. The inspector says what the arrange mode does (the arrange
  -- mark's own tooltip line, ARRANGE_TIP), and under it the mark beside the
  -- cog, drawn (Ctx.Extra "arrange"). First, since it is where most of how
  -- a row looks is chosen. (Test mail's switch is on the Preview's heading:
  -- Ctx.PreviewCaption.)
  local arrange = Rows.Button(col, {
    title = L["OPT_ARRANGE_ROW"],
    text = L["ARRANGE_TIP"],
    caption = L["ARRANGE_TITLE"], onClick = Panel.Arrange, glyph = "layout",
    minWidth = DD_W,
  })
  arrange.entry.title, arrange.entry.extra = L["OPT_ARRANGE_BUTTON"], "arrange"
  S.arrangeCell = arrange
  -- The settings that live on the arrange mode's cards alone now (the marks
  -- on an item's icon, quality by the name, the expiry marks, a sold
  -- auction's icon) are still
  -- the Mail tab's to reset (TabReset.Units): their getters ride on the
  -- row that opens the cards.
  arrange.moreGets = {
    function() return ns.MailboxUI.GetOption("iconCounts") end,
    function() return ns.MailboxUI.GetOption("expiryMarks") end,
    function() return not ns.MailboxUI.GetQualityIcon or ns.MailboxUI.GetQualityIcon() end,
    function() return ns.MailboxUI.GetQualityName and ns.MailboxUI.GetQualityName() or "off" end,
    function() return ns.MailboxUI.GetOption("soldItemIcon") end,
  }

  -- Row layout: every figure in its own column on every row (Columns), or
  -- each row closing its gaps away from the subject and giving it the room
  -- (Packed), in the Mail tab, History and Mail Memory alike. Every list's
  -- rows are placed again where they stand; the drawing's rows show the
  -- sales' gold move, and while the choice is pointed at, the drawing rings
  -- the gold and the slots. Under the way into arranging and over Larger
  -- mail rows: how a row's figures stand, then how tall the row is.
  local lanes = Rows.Dropdown(col, {
    title = L["OPT_ROW_LAYOUT_TITLE"], text = L["OPT_ROW_LAYOUT_DESC"],
    items = {
      { id = "columns", name = L["OPT_ROW_LAYOUT_COLUMNS"] },
      { id = "packed",  name = L["OPT_ROW_LAYOUT_PACKED"] },
    },
    get = function() return ns.MailboxUI.GetRowPacking and ns.MailboxUI.GetRowPacking() or "columns" end,
    set = function(id)
      if ns.MailboxUI.SetRowPacking then ns.MailboxUI.SetRowPacking(id) end
      local AR = ns.Arrange
      if AR and AR.RowsChanged then AR.RowsChanged(false) end
      Ctx.Repaint()
    end,
  })
  S.lanesCell = lanes
  -- While Larger mail rows are on, Row layout's inspector says which lists
  -- it still governs (State.RowLayout): a second entry, measured with the
  -- rest.
  lanes.plainEntry = lanes.entry
  lanes.largeEntry = Entry(L["OPT_ROW_LAYOUT_TITLE"], L["OPT_ROW_LAYOUT_DESC"] .. "\n\n" .. L["OPT_ROW_LAYOUT_LARGER"])
  Shown(lanes.plainEntry, "figures")
  Shown(lanes.largeEntry, "figures")

  -- Compact is the default, so the switch is the one a player turns ON to
  -- change it: larger, two-line rows. The stored option is still
  -- compactRows, read inverted, so nobody's choice moves.
  local larger = Rows.Check(col, {
    title = L["OPT_LARGER_ROWS_TITLE"], text = L["OPT_LARGER_ROWS_DESC"],
    get = function() return not ns.MailboxUI.GetOption("compactRows") end,
    set = function(on)
      ns.MailboxUI.SetOption("compactRows", not on)
      if ns.MailboxUI.RefreshCollectRowLayout then ns.MailboxUI.RefreshCollectRowLayout() end
    end,
    after = function()
      State.RowLayout()
      Ctx.Repaint()
    end,
  })
  Shown(larger.entry, "rows")

  local function ArrangeFollows()
    local AR = ns.Arrange
    if AR and AR.ListWideChanged then AR.ListWideChanged() end
  end
  -- What resting on the item icon of a mail with several items shows: the
  -- list of them, or the fan, the items spread beside the icon to take one
  -- at a time (CollectTab). Read on hover, so nothing is redrawn. The same
  -- choice is on the Icon's card while arranging.
  Rows.Dropdown(col, {
    title = L["OPT_ATTACH_HOVER_TITLE"], text = L["OPT_ATTACH_HOVER_DESC"],
    items = {
      { id = "tooltip", name = L["OPT_ATTACH_HOVER_TOOLTIP"] },
      { id = "fan",     name = L["OPT_ATTACH_HOVER_FAN"] },
    },
    get = function() return ns.MailboxUI.GetAttachHover and ns.MailboxUI.GetAttachHover() or "fan" end,
    set = function(id)
      if ns.MailboxUI.SetAttachHover then ns.MailboxUI.SetAttachHover(id) end
      ArrangeFollows()
    end,
  })

  -- What the window's Mail tab wears while mail is waiting, each choice a
  -- picture of the caption itself, in the client's language: the dot after
  -- the name (the default), before it, or the name alone.
  do
    local UI = ns.MailboxUI
    local function Caption(mode)
      if UI.TabCaption then return UI.TabCaption(mode, true) end
      return L["TAB_COLLECT"]
    end
    local tab = Rows.Dropdown(col, {
      title = L["OPT_TAB_INDICATOR_TITLE"], text = L["OPT_TAB_INDICATOR_DESC"],
      items = {
        { id = "dot",    name = Caption("dot") },
        { id = "before", name = Caption("before") },
        { id = "none",   name = Caption("none") },
      },
      get = function() return UI.GetTabIndicator and UI.GetTabIndicator() or "dot" end,
      set = function(id)
        if UI.SetTabIndicator then UI.SetTabIndicator(id) end
        Ctx.Repaint()
      end,
    })
    Shown(tab.entry, "tab")
  end

  -- The one-bag button after Sort and filter, offered or not. Off, the row
  -- has no button and the search has its room back; the bag is never drawn,
  -- and the choice of bag or list is kept for when it is on again
  -- (Core/BagView.lua, BV.Offered). Last in the group: the rarest change.
  Rows.Check(col, {
    title = L["OPT_BAG_BUTTON_TITLE"], text = L["OPT_BAG_BUTTON_DESC"],
    get = function() return ns.MailboxUI.GetOption("bagButton") end,
    set = function(on)
      ns.MailboxUI.SetOption("bagButton", on)
      if ns.BagView and ns.BagView.OfferChanged then ns.BagView.OfferChanged() end
    end,
  })

  -- What stands under the list: the category buttons and the totals, the
  -- two blocks the tab's foot holds, side by side as they share the foot;
  -- and the player's own buttons, Character Groups, a click away. (Mail
  -- counts always show: the switch for them is retired.)
  Rows.Group(col, L["ARRANGE_UNDER_LIST"])
  local blocks = Rows.Pair(col, {
    title = L["OPT_CATEGORY_BUTTONS_TITLE"], text = L["OPT_CATEGORY_BUTTONS_DESC"],
    get = function() return ns.MailboxUI.GetOption("showCategoryButtons") end,
    set = function(on)
      ns.MailboxUI.SetOption("showCategoryButtons", on)
      if ns.MailboxUI.RefreshCollectCategoryButtons then ns.MailboxUI.RefreshCollectCategoryButtons() end
      Ctx.Repaint()
    end,
  }, {
    title = L["OPT_TOTALS_TITLE"], text = L["OPT_TOTALS_DESC"],
    get = function() return ns.MailboxUI.GetOption("showTotals") end,
    set = function(on)
      ns.MailboxUI.SetOption("showTotals", on)
      if ns.MailboxUI.RefreshCollectCategoryButtons then ns.MailboxUI.RefreshCollectCategoryButtons() end
      Ctx.Repaint()
    end,
  })
  Shown(blocks.pair[1].entry, "grid")
  Shown(blocks.pair[2].entry, "band")
  -- The slot count on All mail (CollectTab, RV.SLOTS): the same switch as
  -- the All mail card's while arranging, which follows it.
  Rows.Check(col, {
    title = L["OPT_SLOT_COUNT_TITLE"], text = L["OPT_SLOT_COUNT_DESC"],
    get = function() return ns.MailboxUI.GetOption("allMailSlots") end,
    set = function(on)
      ns.MailboxUI.SetOption("allMailSlots", on)
      if ns.MailboxUI.RefreshCollectCategoryButtons then ns.MailboxUI.RefreshCollectCategoryButtons() end
      ArrangeFollows()
    end,
  })
  -- Character Groups: its button opens the groups' window (a second click
  -- closes it, as General's tile does) and says how many there are
  -- (State.Lists); as wide as the dropdowns in its column, with the tiles'
  -- chevron, since it opens a window.
  S.groupsCell = Rows.Button(col, {
    title = L["GROUPS_TITLE"], text = L["GROUPS_OPT_DESC"], caption = L["OPT_GROUPS_NONE"],
    onClick = function() Ctx.OpenGroups() end, minWidth = DD_W, chevron = true, glyph = "groups-10",
  })

  Rows.Group(col, L["OPT_COLLECTING_HEADING"])
  -- Nothing to refresh: the mapping is read at the moment a row is clicked,
  -- and the row tooltip's hint line is composed on hover from the same
  -- reading. A list rebuild would repaint rows that are already correct.
  Rows.Check(col, {
    title = L["OPT_PREVIEW_CLICK_TITLE"], text = L["OPT_PREVIEW_CLICK_DESC"],
    get = function() return ns.MailboxUI.GetOption("previewOnClick") end,
    set = function(on) ns.MailboxUI.SetOption("previewOnClick", on) end,
  })
  -- Return and Delete with Alt on the list (CollectTab, RV.Marks): off,
  -- Alt does nothing there; switched off with the marks up or kept on,
  -- they go at once (CollectTab.MarksChanged).
  Rows.Check(col, {
    title = L["OPT_ROW_MARKS_TITLE"], text = L["OPT_ROW_MARKS_DESC"],
    get = function() return ns.MailboxUI.GetOption("rowMarks") end,
    set = function(on)
      ns.MailboxUI.SetOption("rowMarks", on)
      local collect = ns.CollectTab
      if collect and collect.MarksChanged then collect.MarksChanged() end
    end,
  })
  -- Whether each list keeps its order between visits (on, the default) or
  -- opens newest first again after the mailbox closes (MailboxUI's
  -- LetGoListSort). Read at the close, so nothing to refresh now.
  Rows.Check(col, {
    title = L["OPT_REMEMBER_SORT_TITLE"], text = L["OPT_REMEMBER_SORT_DESC"],
    get = function() return ns.MailboxUI.GetOption("rememberSort") end,
    set = function(on) ns.MailboxUI.SetOption("rememberSort", on) end,
  })
  -- How many bag slots a collect run leaves free: Never (runs go until the
  -- bags are full) or 1 to 12, a mail's worth of items. Read at the start
  -- of each run.
  local freeItems = { { id = 0, name = L["OPT_KEEP_FREE_NONE"] } }
  for n = 1, (ns.MailboxUI.KEEP_FREE_MAX or 12) do
    freeItems[#freeItems + 1] = { id = n, name = ns.Plural("COUNT_SLOTS", n) }
  end
  Rows.Dropdown(col, {
    title = L["OPT_KEEP_FREE_TITLE"], text = L["OPT_KEEP_FREE_DESC"],
    items = freeItems,
    get = function() return ns.MailboxUI.GetKeepFreeSlots and ns.MailboxUI.GetKeepFreeSlots() or 0 end,
    set = function(id) if ns.MailboxUI.SetKeepFreeSlots then ns.MailboxUI.SetKeepFreeSlots(id) end end,
  })
  -- What All mail takes, by who sent it: a row whose list ticks the four
  -- kinds (State.TakesRow).
  State.TakesRow(col)
  -- The run's gold line in chat (CollectTab, ReportRunMoney), read as a
  -- run ends, so nothing to refresh now.
  Rows.Check(col, {
    title = L["OPT_RUN_MONEY_CHAT_TITLE"], text = L["OPT_RUN_MONEY_CHAT_DESC"],
    get = function() return ns.MailboxUI.GetOption("runMoneyChat") end,
    set = function(on) ns.MailboxUI.SetOption("runMoneyChat", on) end,
  })
  -- Finished mail, a group of its own: where it goes, and the bar over it.
  -- Collecting keeps the rows about a collect run and its History.
  Rows.Group(col, L["OPT_FINISHED_HEADING"])
  -- Where it goes -- read mail with nothing left in it: under a bar after
  -- the inbox, in a Done tab of its own, or deleted once finished with. One
  -- choice, three answers -- a switch for the tab and another for deleting
  -- would have been two controls over one fact.
  local read = Rows.Dropdown(col, {
    title = L["OPT_READ_MAIL_TITLE"], text = L["OPT_READ_MAIL_DESC"],
    items = {
      { id = "fold",   name = L["OPT_READ_FOLD"] },
      { id = "tab",    name = L["OPT_READ_TAB"] },
      { id = "delete", name = L["OPT_READ_DELETE"] },
    },
    get = function() return ns.MailboxUI.GetReadMode and ns.MailboxUI.GetReadMode() or "fold" end,
    set = function(id)
      if ns.MailboxUI.SetReadMode then ns.MailboxUI.SetReadMode(id) end
      State.BarSays()
      Ctx.Repaint()
    end,
  })
  Shown(read.entry, "read")
  -- The bar over the finished mail, six rows under Finished mail, each a
  -- row of its own: how it looks (Island, Hairline or Full row), what it
  -- says (Done, Nothing left, Collected, or Custom, the player's own words,
  -- typed in the dropdown's box itself: Rows.WordsBox), Count, the number
  -- after the words; the icon before the words; its colour, and its
  -- island's shadow's, each choice of colour with its dot. All grey, saying
  -- why, while finished mail does not stand under the bar, and the
  -- shadow's too under a look with no island (State.BarSays). The list is
  -- bound again where it stands, the drawing's bar drawn again.
  do
    local UI = ns.MailboxUI
    local T = ns.Theme
    local lookNames = {
      notch = L["OPT_BAR_LOOK_NOTCH"], hairline = L["OPT_DIVIDER_HAIRLINE"], full = L["OPT_DIVIDER_ROW"],
    }
    local lookItems = {}
    for _, id in ipairs(UI.DIVIDER_LOOKS or { "notch" }) do lookItems[#lookItems + 1] = { id = id, name = lookNames[id] or id } end
    local look = Rows.Dropdown(col, {
      title = L["OPT_BAR_LOOK_TITLE"], text = L["OPT_BAR_LOOK_DESC"],
      items = lookItems,
      get = function() return UI.GetDividerLook and UI.GetDividerLook() or "notch" end,
      set = function(id)
        if UI.SetDividerLook then UI.SetDividerLook(id) end
        State.BarSays()
        Ctx.Repaint()
      end,
    })
    Rows.Why(look, "OPT_DIVIDER_WHY")
    Shown(look.entry, "divider")
    S.barLookCell = look

    local says = Rows.Dropdown(col, {
      title = L["OPT_BAR_SAYS_TITLE"], text = L["OPT_BAR_SAYS_DESC"],
      items = {
        { id = "read",      name = L["INBOX_DIVIDER_READ_PLAIN"] },
        { id = "nothing",   name = L["INBOX_DIVIDER_EMPTY_PLAIN"] },
        { id = "collected", name = L["INBOX_DIVIDER_COLLECTED_PLAIN"] },
        { id = "letters",   name = L["INBOX_DIVIDER_LETTERS_PLAIN"] },
        { id = "custom",    name = L["OPT_BAR_SAYS_CUSTOM"] },
      },
      get = function() return UI.GetDividerWords and UI.GetDividerWords() or "read" end,
      set = function(id)
        if not UI.SetDividerWords then return end
        local before = UI.GetDividerWords()
        UI.SetDividerWords(id)
        if id == "custom" and S.barSaysCell then
          Rows.WordsBoxOpen(S.barSaysCell, before)
        end
        State.BarSays()
        Ctx.Repaint()
      end,
    })
    Rows.WordsBox(says, {
      id = "custom", max = UI.DIVIDER_TEXT_MAX,
      getChoice = function() return UI.GetDividerWords() end,
      getText = function() return UI.GetDividerText() end,
      shownText = function() return UI.GetDividerTextShown() end,
      setText = function(text) UI.SetDividerText(text) end,
      setChoice = function(id) UI.SetDividerWords(id) end,
      -- Left empty with no icon and no number, the bar says the default
      -- words.
      hint = function()
        if UI.GetDividerIcon() ~= "none" or UI.GetBarCount() then return nil end
        return L["INBOX_DIVIDER_READ_PLAIN"]
      end,
      changed = function() Ctx.Repaint() end,
    })
    -- The words are a setting of the tab's too (TabReset.Units).
    says.moreGet = UI.GetDividerText
    Rows.Why(says, "OPT_DIVIDER_WHY")
    Shown(says.entry, "divider")
    S.barSaysCell = says

    local count = Rows.Check(col, {
      title = L["OPT_BAR_COUNT_TITLE"], text = L["OPT_BAR_COUNT_DESC"],
      get = function() return UI.GetBarCount and UI.GetBarCount() end,
      set = function(on)
        if UI.SetBarCount then UI.SetBarCount(on) end
      end,
      after = function()
        -- The empty words' box says what the bar says in their place.
        State.BarSays()
        Ctx.Repaint()
      end,
    })
    Rows.Why(count, "OPT_DIVIDER_WHY")
    Shown(count.entry, "divider")
    S.barCountCell = count

    local iconItems = {}
    local iconNames = {
      none = L["OPT_BAR_ICON_NONE"], check = L["OPT_BAR_ICON_CHECK"], ["check-circle"] = L["OPT_BAR_ICON_CIRCLE"],
      ["letter-open"] = L["OPT_BAR_ICON_LETTER"], tray = L["OPT_BAR_ICON_TRAY"],
    }
    for _, id in ipairs(UI.DIVIDER_ICONS or { "none" }) do
      -- None keeps an empty art square, so its word starts where the others' do.
      iconItems[#iconItems + 1] = { id = id, name = iconNames[id] or id,
        icon = (id ~= "none") and { glyph = id } or { blank = true } }
    end
    local icon = Rows.Dropdown(col, {
      title = L["OPT_BAR_ICON_TITLE"], text = L["OPT_BAR_ICON_DESC"],
      items = iconItems,
      get = function() return UI.GetDividerIcon and UI.GetDividerIcon() or "none" end,
      set = function(id)
        if UI.SetDividerIcon then UI.SetDividerIcon(id) end
        State.BarSays()
        Ctx.Repaint()
      end,
    })
    Rows.Why(icon, "OPT_DIVIDER_WHY")
    Shown(icon.entry, "divider")
    S.barIconCell = icon

    local names = {
      neutral = L["OPT_BAR_COLOR_NEUTRAL"], accent = L["OPT_COLOR_ACCENT"], class = L["OPT_COLOR_CLASS"],
      blue = L["OPT_ACCENT_ELVUI"], violet = L["OPT_ACCENT_VIOLET"], custom = L["OPT_COLOR_CUSTOM"],
    }
    local canPick = T.CanPickColor and T.CanPickColor() and true or false
    local items = {}
    for _, id in ipairs(UI.DIVIDER_COLORS or { "neutral" }) do
      if id ~= "custom" or canPick then items[#items + 1] = { id = id, name = names[id] } end
    end
    -- Each choice's dot: its colour as it is, the list's own ground for
    -- Neutral (a ring, then: Lib/UI/Dropdown.lua).
    local function Ground()
      local skin = ns.Skin
      local P = skin and skin.IsPostboxStyle and not skin.IsCreativeStyle and skin.Palette
      local c = P and P.list or T.Colors.surface
      return c[1], c[2], c[3]
    end
    -- A colour row, Bar color's or Shadow color's, by the setting's own
    -- getter, setter, picker and Custom colour; the same choices.
    local function ColorRow(title, desc, get, set, pick, custom)
      local cell
      local function Picked()
        if cell then Rows.PaintDropdown(cell) end
        Ctx.Repaint()
      end
      cell = Rows.Dropdown(col, {
        title = title, text = desc, items = items,
        swatchFor = function(id)
          if id == "neutral" then return Ground() end
          if id == "custom" then return custom() end
          return UI.DividerColorRGB(id)
        end,
        get = function() return get() or "neutral" end,
        set = function(id)
          if id == "custom" then
            -- No picker: the box shows the choice that stands.
            if not pick(Picked) then Rows.PaintDropdown(cell) end
          else
            set(id)
          end
          Ctx.Repaint()
        end,
      })
      Rows.Why(cell, "OPT_DIVIDER_WHY")
      Shown(cell.entry, "divider")
      return cell
    end
    S.barColorCell = ColorRow(L["OPT_BAR_COLOR_TITLE"], L["OPT_BAR_COLOR_DESC"], UI.GetDividerColor, UI.SetDividerColor,
      UI.PickDividerColor, UI.GetDividerCustom)
    -- The island's shadow: grey, saying so, under Hairline and Full row,
    -- which have none (State.BarSays).
    local shadow = ColorRow(L["OPT_BAR_SHADOW_TITLE"], L["OPT_BAR_SHADOW_DESC"], UI.GetShadowColor, UI.SetShadowColor,
      UI.PickShadowColor, UI.GetShadowCustom)
    Rows.Why(shadow, "OPT_BAR_SHADOW_WHY")
    S.barShadowCell = shadow
  end
  -- (The sound when mail arrives is General's now, under New mail:
  -- Pages.general.)
end

-- The Send tab: the way into the address book first, then the settings
-- about composing, the form's own first, then the one that reaches it from
-- the Mail tab, then where the names it offers come from. The address book
-- is also the tile at the top of the inspector; /postbox recipients is the
-- other way in.
function Pages.send(col)
  -- The address book the form draws on, first on the tab: its button opens
  -- Manage Recipients (a second click closes it, as General's tile does)
  -- and says how many recipients there are (State.Lists); as wide as the
  -- dropdowns in its column, with the tiles' chevron, since it opens a
  -- window. Above the first group, as the form's rows under it are.
  S.recipientsCell = Rows.Button(col, {
    title = L["RM_OPT_BUTTON"], text = L["RM_OPT_BUTTON_DESC"], caption = L["OPT_RECIPIENTS_NONE"],
    onClick = function() Ctx.OpenRecipients() end, minWidth = DD_W, chevron = true, glyph = "recipients-10",
  })
  -- The pins in the Recipient and Subject boxes, offered or not: off, they
  -- are hidden and nothing pinned fills a box; the pins stay saved. Shown
  -- at once on an open Send tab. (What a sent mail leaves in the form is
  -- the pins' to say: a pinned box keeps its words, the rest clears.)
  Rows.Check(col, {
    title = L["OPT_RECIPIENT_PIN_TITLE"], text = L["OPT_RECIPIENT_PIN_DESC"],
    get = function() return not ns.MailboxUI.GetShowRecipientPin or ns.MailboxUI.GetShowRecipientPin() end,
    set = function(on)
      if ns.MailboxUI.SetShowRecipientPin then ns.MailboxUI.SetShowRecipientPin(on) end
      if ns.SendTab and ns.SendTab.ApplyPinOption then ns.SendTab.ApplyPinOption() end
    end,
  })
  -- Ctrl+Enter in the draft's fields, named in the client's own words for
  -- the keys, as the Send button's hint names them (SendTab, 8b).
  local keys = (ns.SendTab and ns.SendTab.SendKeys) and ns.SendTab.SendKeys() or "Ctrl+Enter"
  Rows.Check(col, {
    title = L("OPT_CTRL_ENTER_TITLE", keys), text = L("OPT_CTRL_ENTER_DESC", keys),
    get = function() return ns.MailboxUI.GetOption("ctrlEnterSends") end,
    set = function(on)
      ns.MailboxUI.SetOption("ctrlEnterSends", on)
      if ns.SendTab and ns.SendTab.RefreshSendHint then ns.SendTab.RefreshSendHint() end
    end,
  })
  Rows.Check(col, {
    title = L["OPT_ATTACH_MAIL_TITLE"], text = L["OPT_ATTACH_MAIL_DESC"],
    get = function() return ns.MailboxUI.GetOption("attachFromMail") end,
    set = function(on)
      ns.MailboxUI.SetOption("attachFromMail", on)
      -- Applies to the mailbox that is open right now, not the next one.
      if ns.MailboxUI.RefreshMailTabAttach then ns.MailboxUI.RefreshMailTabAttach() end
    end,
  })
  Rows.Group(col, L["OPT_RECIPIENTS_HEADING"])
  -- Where the names the form offers come from, one switch per source
  -- (ContactService.SourceOn). A source
  -- that cannot apply is listed grey with its reason, never left out:
  -- State.Sources.
  S.offerCells = {}
  local sources = {
    { id = "alts",    key = "offerAlts",    title = "OPT_OFFER_ALTS",    text = "OPT_OFFER_ALTS_DESC" },
    { id = "guild",   key = "offerGuild",   title = "OPT_OFFER_GUILD",   text = "OPT_OFFER_GUILD_DESC" },
    { id = "friends", key = "offerFriends", title = "OPT_OFFER_FRIENDS", text = "OPT_OFFER_FRIENDS_DESC" },
    { id = "recent",  key = "offerRecent",  title = "OPT_OFFER_RECENT",  text = "OPT_OFFER_RECENT_DESC" },
    { id = "grouped", key = "offerGrouped", title = "OPT_OFFER_GROUPED", text = "OPT_OFFER_GROUPED_DESC" },
    -- The names the game itself completes as you type (ContactService's
    -- `other`): the last thing the To: box offers, and the last row.
    { id = "game",    key = "offerGame",    title = "OPT_OFFER_GAME",    text = "OPT_OFFER_GAME_DESC" },
  }
  for i = 1, #sources do
    local src = sources[i]
    local cell = Rows.Check(col, {
      title = L[src.title], text = L[src.text],
      get = function() return ns.MailboxUI.GetOption(src.key) end,
      set = function(on)
        ns.MailboxUI.SetOption(src.key, on)
        local CS = ns.ContactService
        if CS and type(CS.SourcesChanged) == "function" then CS.SourcesChanged() end
      end,
    })
    S.offerCells[src.id] = cell
  end
  -- Not in a guild: Offer your guild has nothing to offer, and says so.
  Rows.Why(S.offerCells.guild, "CONTACT_EMPTY_GUILD")
  S.refresh[#S.refresh + 1] = State.Sources
end

-- The Send tab's source switches: Offer your guild grey, saying why, while the
-- character is in no guild; the others always apply. Read on every open.
function State.Sources()
  local cells = S.offerCells
  local guild = cells and cells.guild
  if not guild then return end
  local inGuild = type(IsInGuild) == "function" and IsInGuild() and true or false
  Rows.SetEnabled(guild, inGuild, "CONTACT_EMPTY_GUILD")
end

-- The two lists the player builds, as their buttons on the Mail and Send
-- tabs and their tiles on General say them: how many groups and how many
-- recipients, or that there are none yet. The recipients are counted once
-- each time the panel opens and again after the manager closes
-- (S.sendText); the groups' words are made when their number changes.
-- The count walks every recipient Postbox knows, so it is asked for only
-- where it is shown: General's tile, the Send tab's button (`recipients`).
-- -> the groups' words, the recipients' (or nil, not asked for).
function State.ListWords(recipients)
  local CG = ns.CharacterGroups
  local list = CG and type(CG.List) == "function" and CG.List() or nil
  local n = type(list) == "table" and #list or 0
  if S.tileGroups ~= n or not S.tileFact then
    S.tileGroups = n
    S.tileFact = n > 0 and ns.Plural("OPT_GROUPS_COUNT", n) or L["OPT_GROUPS_NONE"]
  end
  if recipients and not S.sendText then
    local RM = ns.RecipientManager
    local count = (RM and type(RM.Count) == "function" and RM.Count()) or 0
    S.sendText = count > 0 and ns.Plural("RM_HERO_COUNT", count) or L["OPT_RECIPIENTS_NONE"]
  end
  return S.tileFact, S.sendText
end

-- The buttons' captions, each sized to its words again where they moved
-- (Rows.FitButtonRow). The recipients' only while the Send tab shows
-- (Panel.SelectTab asks again as it comes up).
function State.Lists()
  local groups, recipients = State.ListWords(S.tab == "send")
  if S.groupsCell then Rows.SetCaption(S.groupsCell, groups) end
  if S.recipientsCell and recipients then Rows.SetCaption(S.recipientsCell, recipients) end
end

-- The Window tab: the style first, since every row under it is that style's,
-- then the window's scale and where it opens -- under no heading, in every
-- style: the tab's name says what they are about. Then the style's own rows:
-- under the Postbox style in its groups (Colors, Edges and rows, Text:
-- .dev/design/postbox-style, spec section 3.1), under a creative style in
-- its two, under a host the opacity and the border.
function Pages.window(col)
  local Skin = GetSkin()
  local own = Skin and Skin.IsPostboxStyle and true or false

  -- The style choice. A host UI is offered first and is the default
  -- wherever one is installed, so the familiar answer is the one already
  -- selected -- but it is now an answer rather than a foregone conclusion.
  local host = S.installedHost
  local styleItems = {}
  if host then styleItems[#styleItems + 1] = { id = "host", name = host } end
  -- ElvUI beside EllesmereUI: the host entry names EllesmereUI, so ElvUI's
  -- look is offered by name after it, wherever its skin loaded.
  if host == "EllesmereUI" and _G.ElvUI and ns.ElvUISkin then
    styleItems[#styleItems + 1] = { id = "elvui", name = "ElvUI" }
  end
  styleItems[#styleItems + 1] = { id = "blizzard", name = L["OPT_STYLE_BLIZZARD"] }
  styleItems[#styleItems + 1] = { id = "postbox",  name = L["OPT_STYLE_POSTBOX"] }
  -- The creative styles (Core/Skin_Creative.lua), after Postbox's own.
  local creative = ns.CreativeStyles
  if creative and type(creative.Choices) == "function" then
    local extra = creative.Choices()
    for i = 1, #extra do styleItems[#styleItems + 1] = extra[i] end
  end
  S.styleCell = Rows.Dropdown(col, {
    title = L["OPT_STYLE_TITLE"], text = L["OPT_STYLE_DESC"], items = styleItems,
    get = function() return ns.MailboxUI.GetStyleChoice and ns.MailboxUI.GetStyleChoice() end,
    set = function(id)
      if ns.MailboxUI.SetStyleChoice then ns.MailboxUI.SetStyleChoice(id) end
      -- The style is claimed once at login, so the choice needs a reload
      -- to take. A dialog with the reload in it beats a chat line telling
      -- the player to go and type one -- and Later is a real answer: the
      -- setting is already saved either way.
      OfferStyleReload()
    end,
  })
  -- Row stripes are this tab's whichever look is worn: under a host UI or
  -- the Blizzard look they have no row, yet the Postbox and creative looks
  -- wear the saved choice when next chosen, so Reset this tab puts it back
  -- too (TabReset.Units), as it does the looks' own values.
  S.styleCell.moreGets = { function() return ns.MailboxUI.GetOption("rowStripes") end }

  -- The Blizzard style's own two rows, directly under the style: what the
  -- mail rows stand on, and which buttons are red. Built only while the
  -- window wears that style (its skin, chosen or standing in for a host
  -- UI's), as the Postbox style's own rows are built only under it; the
  -- style is claimed once at login, so this holds until a reload. Live,
  -- without a reload: the skin repaints what it dressed. Asked of ns.Skin
  -- itself: `Skin` above is only a skin that publishes controls of its own
  -- for this page (GetSkin), which the Blizzard style does not.
  local worn = ns.Skin
  if worn and worn.IsBlizzardStyle then
    local function BlizzRow(spec, setter, changed)
      return Rows.Dropdown(col, {
        title = L[spec.title], text = L[spec.text], items = spec.items,
        get = function() return ns.MailboxUI[spec.get]() end,
        set = function(id)
          ns.MailboxUI[setter](id)
          if type(worn[changed]) == "function" then worn[changed]() end
          -- The drawing above wears it too.
          Ctx.Repaint()
        end,
      })
    end
    BlizzRow({ title = "OPT_ROW_TEXTURE_TITLE", text = "OPT_ROW_TEXTURE_DESC", get = "GetRowTexture", items = {
      { id = "light", name = L["OPT_ROW_TEXTURE_LIGHT"] }, { id = "dark", name = L["OPT_ROW_TEXTURE_DARK"] },
      { id = "none", name = L["OPT_ROW_TEXTURE_NONE"] } } }, "SetRowTexture", "RowTextureChanged")
    BlizzRow({ title = "OPT_BUTTONS_TITLE", text = "OPT_BUTTONS_DESC", get = "GetButtonLook", items = {
      { id = "red", name = L["OPT_BUTTONS_RED"] }, { id = "mailred", name = L["OPT_BUTTONS_MAILRED"] },
      { id = "dark", name = L["OPT_BUTTONS_DARK"] } } }, "SetButtonLook", "ButtonLookChanged")
    -- How much of the window's stone is drawn, in the steps the other
    -- styles offer; the options window and the other solid ones keep theirs.
    local opacityItems = {}
    for _, pct in ipairs({ 100, 95, 90, 85, 80, 75, 70, 60, 50, 40, 25, 0 }) do
      opacityItems[#opacityItems + 1] = { id = pct, name = string.format(L["OPT_BG_OPACITY_STEP"], pct) }
    end
    Rows.Dropdown(col, {
      title = L["OPT_BG_OPACITY_TITLE"], text = L["OPT_BG_OPACITY_DESC"], items = opacityItems,
      get = function() return math.floor(ns.MailboxUI.GetBlizzOpacity() * 100 + 0.5) end,
      set = function(id)
        ns.MailboxUI.SetBlizzOpacity((tonumber(id) or 100) / 100)
        if type(worn.OpacityChanged) == "function" then worn.OpacityChanged() end
        Ctx.Repaint()
      end,
    })
  end

  -- The window scale, in every style: every Postbox window, live, each kept
  -- where it stands (MailboxUI.SetWindowScale).
  local scaleItems = {}
  for pct = 80, 130, 5 do
    scaleItems[#scaleItems + 1] = { id = pct, name = string.format(L["OPT_BG_OPACITY_STEP"], pct) }
  end
  Rows.Dropdown(col, {
    title = L["OPT_SCALE_TITLE"], text = L["OPT_SCALE_DESC"], items = scaleItems,
    get = function()
      local s = ns.MailboxUI.GetWindowScale and ns.MailboxUI.GetWindowScale() or 1
      return math.floor(s * 20 + 0.5) * 5
    end,
    set = function(id)
      if ns.MailboxUI.SetWindowScale then ns.MailboxUI.SetWindowScale((tonumber(id) or 100) / 100) end
      Ctx.Repaint()
    end,
  })

  -- Window position, directly under the scale in every style: a list of
  -- two, the saved switch (`gridDock`) as it was, true for Beside game
  -- windows. The choice already made, picked again, changes nothing (a
  -- dragged window stays where it was dragged), as a checkbox could not be
  -- ticked twice.
  Rows.Dropdown(col, {
    title = L["GRID_TOGGLE_TITLE"], text = L["GRID_TOGGLE_DESC"],
    items = { { id = "dock", name = L["GRID_POS_DOCK"] }, { id = "free", name = L["GRID_POS_FREE"] } },
    get = function() return ns.MailboxUI.GetOption("gridDock") and "dock" or "free" end,
    set = function(id)
      local on = (id == "dock")
      if on == (ns.MailboxUI.GetOption("gridDock") and true or false) then return end
      ns.MailboxUI.SetOption("gridDock", on)
      if on and ns.MailboxUI._state then ns.MailboxUI._state.freeMoved = false end
      if ns.MailboxUI.ApplyWindowLayout then ns.MailboxUI.ApplyWindowLayout() end
      Panel.DockChanged()
    end,
  })

  -- The Text size, in every style, live (Theme.SetTextScale): under the
  -- scale here; the Postbox style and the creative ones keep it in their
  -- Text group, with the font it sizes.
  local T = ns.Theme
  -- The Blizzard style also offers the Postbox style's Font, Text style and
  -- Text weight round it, in that style's order (Font, Text size, Text
  -- style, Text weight), each saved for this style alone; every default is
  -- the game's own text. Each font's name in that font (`face`).
  local blizzText = worn and worn.IsBlizzardStyle and worn.GetFontChoices and worn or nil
  local function Faced(list)
    local items = {}
    for i = 1, #list do items[i] = { id = list[i].key, name = list[i].name, face = list[i].file } end
    return items
  end
  if blizzText then
    Rows.Dropdown(col, {
      title = L["OPT_FONT_TITLE"], text = L["OPT_FONT_DESC"], items = Faced(blizzText.GetFontChoices()),
      get = function() return blizzText.GetFont() end,
      set = function(id)
        blizzText.SetFont(id)
        -- Text weight follows the font: live where it has a Bold.
        State.PostboxWeight()
      end,
    })
  end
  if not (Skin and (own or Skin.IsCreativeStyle)) and T.GetTextScaleChoices then
    local textItems = {}
    for _, scale in ipairs(T.GetTextScaleChoices()) do
      local pct = math.floor(scale * 100 + 0.5)
      textItems[#textItems + 1] = { id = pct, name = string.format(L["OPT_BG_OPACITY_STEP"], pct) }
    end
    Rows.Dropdown(col, {
      title = L["OPT_TEXT_SIZE_TITLE"], text = L["OPT_TEXT_SIZE_DESC"], items = textItems,
      get = function() return math.floor(T.GetTextScale() * 100 + 0.5) end,
      set = function(id) T.SetTextScale((tonumber(id) or 100) / 100) end,
    })
  end
  if blizzText then
    Rows.Dropdown(col, {
      title = L["OPT_OUTLINE_TITLE"], text = L["OPT_OUTLINE_DESC"], items = Faced(blizzText.GetOutlineChoices()),
      get = function() return blizzText.GetOutline() end,
      set = function(id) blizzText.SetOutline(id) end,
    })
    State.WeightRow(col, blizzText, Faced(blizzText.GetWeightChoices()))
  end

  -- The chosen style's own controls. Whichever skin claimed the window
  -- answers these; the panel does not know or care which one it is
  -- talking to. A style that publishes no such controls (Blizzard) simply
  -- contributes nothing here.
  if not Skin then return end
  if Skin.IsCreativeStyle and Pages.windowCreative then
    Pages.windowCreative(col, Skin)
    return
  end
  if own then
    Pages.windowPostbox(col, Skin)
    return
  end
  -- "Leave it alone" means different things to different styles: under a
  -- host it means match that UI, and under Postbox's own it means the
  -- value the skin was authored with.
  local autoName = HostSkinName() and L("OPT_APPEARANCE_MATCH", HostSkinName()) or L["OPT_APPEARANCE_DEFAULT"]
  -- The opacity, the border, and the border's size last, grey while the
  -- border has no size (State.BorderSize).
  local opacityItems = { { id = "auto", name = autoName } }
  for _, pct in ipairs({ 100, 95, 90, 85, 80, 75, 70, 60, 50, 40, 25, 0 }) do
    opacityItems[#opacityItems + 1] = { id = pct, name = string.format(L["OPT_BG_OPACITY_STEP"], pct) }
  end
  Rows.Dropdown(col, {
    title = L["OPT_BG_OPACITY_TITLE"], text = L["OPT_BG_OPACITY_DESC"], items = opacityItems,
    get = function()
      if Skin.IsBgOpacityDefault and Skin.IsBgOpacityDefault() then return "auto" end
      return math.floor(Skin.GetBgOpacity() * 100 + 0.5)
    end,
    set = function(id)
      if id == "auto" then Skin.ResetBgOpacity()
      else Skin.SetBgOpacity((tonumber(id) or 100) / 100) end
      Ctx.Repaint()
    end,
  })

  -- The border row offers that entry where the skin has an edge to match:
  -- under EllesmereUI, "Match EllesmereUI", the edge the windows beside
  -- Postbox have (Core/Skin_EllesmereUI.lua), and an unset border is it. The
  -- size row never does: a size is a step of the chosen style, and Match has
  -- none of its own.
  local borderAuto = true
  if type(Skin.OffersBorderDefault) == "function" then
    borderAuto = Skin.OffersBorderDefault() and true or false
  end

  local borderItems = {}
  if borderAuto then borderItems[1] = { id = "auto", name = autoName } end
  for _, choice in ipairs(Skin.GetBorderChoices()) do
    borderItems[#borderItems + 1] = { id = choice.key, name = choice.name }
  end
  Rows.Dropdown(col, {
    title = L["OPT_BORDER_TITLE"],
    text = (borderAuto and HostSkinName()) and L("OPT_BORDER_DESC_MATCH", HostSkinName()) or L["OPT_BORDER_DESC"],
    items = borderItems,
    get = function()
      if borderAuto and Skin.IsBorderDefault and Skin.IsBorderDefault() then return "auto" end
      return Skin.GetBorderStyle()
    end,
    set = function(id)
      if id == "auto" then Skin.ResetBorder() else Skin.SetBorderStyle(id) end
      -- A pick sets the style's own size: the size row shows it, live or grey.
      State.BorderSize()
      Rows.PaintDropdown(S.borderSize.row)
      Ctx.Repaint()
    end,
  })

  -- Border size greys while the border has no size (None, Match), saying
  -- what gives it one.
  local sizeItems = {}
  for step = 1, 4 do
    sizeItems[#sizeItems + 1] = { id = step, name = string.format(L["OPT_BORDER_SIZE_STEP"], step) }
  end
  S.borderSize = {
    row = Rows.Dropdown(col, {
      title = L["OPT_BORDER_SIZE_TITLE"], text = L["OPT_BORDER_SIZE_DESC"], items = sizeItems,
      get = function() return Skin.GetBorderSize() end,
      set = function(id)
        Skin.SetBorderSize(id)
        Ctx.Repaint()
      end,
    }),
  }
  Rows.Why(S.borderSize.row, "OPT_BORDER_SIZE_WHY")
  S.refresh[#S.refresh + 1] = State.BorderSize
end

-- Border size live only while the chosen border has a size (the skin's
-- BorderHasSize; a skin without that answer keeps it live), grey with its
-- reason otherwise. Always built and listed, so the search finds it. Run on
-- every open and after a border pick, so it is live.
function State.BorderSize()
  local b = S.borderSize
  if not b then return end
  local skin = GetSkin()
  local sized = true
  if skin and type(skin.BorderHasSize) == "function" then
    sized = skin.BorderHasSize() and true or false
  end
  if b.on == sized then return end
  b.on = sized
  Rows.SetEnabled(b.row, sized, "OPT_BORDER_SIZE_WHY")
end

-- The Postbox style's own rows, in its groups (spec section 3.1): Colors
-- (Mode, the accent, the background colour -- the Mode's own list, a tint
-- among it -- and opacity), Edges and rows (the border, its colour, the
-- corners, row stripes and the sheen side by side), Text (font, size,
-- outline, weight; every text's colour is worked out from what it stands on, so
-- there is none to pick). The drawing at the
-- top of the inspector is the style's window, small, painted live from every
-- one of them; the accent's row adds its measured contrast under its
-- description.
do
  -- choices -> dropdown items.
  local function Items(list)
    local items = {}
    -- A choice drawn in a face of its own (the Font list's `file`) keeps it.
    for i = 1, #list do items[i] = { id = list[i].key, name = list[i].name, face = list[i].file } end
    return items
  end

  -- choices -> id -> the colour its square shows. Custom reads the colour
  -- saved for it, at each paint.
  local function Swatches(list, kind, Skin)
    local map = {}
    for i = 1, #list do
      local c = list[i].swatch
      if c then map[list[i].key] = c end
    end
    return function(id)
      if id == "custom" then
        if Skin.GetCustomColor then return Skin.GetCustomColor(kind) end
        return nil
      end
      if id == "accent" and kind == "border" then return ns.Theme.GetAccentTone("mark") end
      local c = map[id]
      if c then return c[1], c[2], c[3] end
      return nil
    end
  end

  -- Custom is offered where the client has its colour picker.
  local function WithoutCustom(list, Skin)
    if Skin.CanPickColor and Skin.CanPickColor() then return list end
    local out = {}
    for i = 1, #list do if list[i].key ~= "custom" then out[#out + 1] = list[i] end end
    return out
  end

  local function Percent(values)
    local items = {}
    for i = 1, #values do items[i] = { id = values[i], name = string.format(L["OPT_BG_OPACITY_STEP"], values[i]) } end
    return items
  end

  function Pages.windowPostbox(col, Skin)
    Rows.Group(col, L["OPT_GROUP_COLORS"])
    Rows.Dropdown(col, {
      title = L["OPT_MODE_TITLE"], text = L["OPT_MODE_DESC"], items = Items(Skin.GetModeChoices()),
      get = function() return Skin.GetMode() end,
      set = function(id)
        Skin.SetMode(id)
        State.Postbox()
        Ctx.Repaint()
      end,
    })
    local accents = WithoutCustom(Skin.GetAccentChoices(), Skin)
    local accentRow = Rows.Dropdown(col, {
      title = L["OPT_ACCENT_TITLE"], text = L["OPT_ACCENT_DESC"], items = Items(accents),
      swatchFor = Swatches(accents, "accent", Skin),
      get = function() return Skin.GetAccentKey() end,
      set = function(id)
        if id == "custom" then Skin.PickColor("accent") else Skin.SetAccent(id) end
        Ctx.Repaint()
      end,
    })
    accentRow.entry.extra = "pbAccent"
    -- The background colour: the Mode's own list, each item kept for its
    -- Mode (State.Postbox hands the select the list of the Mode in force).
    -- Each square is the colour as it paints, read at each paint: a tint
    -- follows the accent and the class colour.
    S.pbSurfaceItems = {
      dark = Items(WithoutCustom(Skin.GetSurfaceChoices("dark"), Skin)),
      light = Items(WithoutCustom(Skin.GetSurfaceChoices("light"), Skin)),
    }
    S.pbSurfaceCell = Rows.Dropdown(col, {
      title = L["OPT_SURFACE_TITLE"], text = L["OPT_SURFACE_DESC"],
      items = S.pbSurfaceItems[Skin.GetMode()] or S.pbSurfaceItems.dark,
      swatchFor = function(id)
        if id == "custom" then return Skin.GetCustomColor("surface") end
        if Skin.SurfaceColor then return Skin.SurfaceColor(id) end
        return nil
      end,
      get = function() return Skin.GetSurfaceKey() end,
      set = function(id)
        if id == "custom" then Skin.PickColor("surface") else Skin.SetSurface(id) end
        Ctx.Repaint()
      end,
    })
    Rows.Dropdown(col, {
      title = L["OPT_BG_OPACITY_TITLE"], text = L["OPT_BG_OPACITY_DESC_POSTBOX"],
      items = Percent({ 100, 95, 90, 85, 80, 75, 70, 60, 50, 40, 25, 0 }),
      get = function() return math.floor(Skin.GetBgOpacity() * 100 + 0.5) end,
      set = function(id)
        Skin.SetBgOpacity((tonumber(id) or 100) / 100)
        Rows.PaintDropdown(S.pbOpacityCell)
        Ctx.Repaint()
      end,
    })
    S.pbOpacityCell = S.cells[#S.cells]

    Rows.Group(col, L["OPT_GROUP_EDGES"])
    Rows.Dropdown(col, {
      title = L["OPT_BORDER_TITLE"], text = L["OPT_BORDER_DESC_POSTBOX"], items = Items(Skin.GetBorderChoices()),
      get = function() return Skin.GetBorderStyle() end,
      set = function(id)
        Skin.SetBorderStyle(id)
        -- Border color greys with None, which has no line to colour.
        State.PostboxBorder()
        Ctx.Repaint()
      end,
    })
    local tones = WithoutCustom(Skin.GetBorderToneChoices(), Skin)
    S.pbToneCell = Rows.Dropdown(col, {
      title = L["OPT_BORDER_COLOR_TITLE"], text = L["OPT_BORDER_COLOR_DESC"], items = Items(tones),
      -- The greys' squares are the palette's own, read at each paint: a
      -- light window's gray is lighter.
      swatchFor = function(id)
        if id == "custom" then return Skin.GetCustomColor("border") end
        if id == "accent" then return ns.Theme.GetAccentTone("mark") end
        local c = Skin.Palette.borderTone[id]
        if c then return c[1], c[2], c[3] end
        return nil
      end,
      get = function() return Skin.GetBorderTone() end,
      set = function(id)
        if id == "custom" then Skin.PickColor("border") else Skin.SetBorderTone(id) end
        Ctx.Repaint()
      end,
    })
    Rows.Why(S.pbToneCell, "OPT_BORDER_COLOR_WHY")
    S.pbToneOn = nil
    Rows.Dropdown(col, {
      title = L["OPT_CORNERS_TITLE"], text = L["OPT_CORNERS_DESC"], items = Items(Skin.GetCornerChoices()),
      get = function() return Skin.GetCorners() end,
      set = function(id)
        Skin.SetCorners(id)
        Ctx.Repaint()
      end,
    })
    Rows.Pair(col, {
      title = L["OPT_STRIPES_TITLE"], text = L["OPT_STRIPES_DESC"],
      get = function() return Skin.GetRowStripes() end,
      set = function(on) Skin.SetRowStripes(on) Ctx.Repaint() end,
    }, {
      title = L["OPT_SHEEN_TITLE"], text = L["OPT_SHEEN_DESC"],
      get = function() return Skin.GetSheen() end,
      set = function(on) Skin.SetSheen(on) Ctx.Repaint() end,
    })

    Rows.Group(col, L["OPT_GROUP_TEXT"])
    -- Each font's name in that font, in the list and on the toggle (Items:
    -- a choice's `file` is its item's `face`, Lib/UI/Dropdown.lua).
    Rows.Dropdown(col, {
      title = L["OPT_FONT_TITLE"], text = L["OPT_FONT_DESC"], items = Items(Skin.GetFontChoices()),
      get = function() return Skin.GetFont() end,
      set = function(id)
        Skin.SetFont(id)
        -- Text weight follows the font: live where it has a Bold.
        State.PostboxWeight()
      end,
    })
    local sizeItems = {}
    for _, scale in ipairs(Skin.GetTextScaleChoices()) do
      local pct = math.floor(scale * 100 + 0.5)
      sizeItems[#sizeItems + 1] = { id = pct, name = string.format(L["OPT_BG_OPACITY_STEP"], pct) }
    end
    Rows.Dropdown(col, {
      title = L["OPT_TEXT_SIZE_TITLE"], text = L["OPT_TEXT_SIZE_DESC"], items = sizeItems,
      get = function() return math.floor(Skin.GetTextScale() * 100 + 0.5) end,
      set = function(id) Skin.SetTextScale((tonumber(id) or 100) / 100) end,
    })
    S.pbOutlineCell = Rows.Dropdown(col, {
      title = L["OPT_OUTLINE_TITLE"], text = L["OPT_OUTLINE_DESC"], items = Items(Skin.GetOutlineChoices()),
      get = function() return Skin.GetOutline() end,
      set = function(id) Skin.SetOutline(id) Ctx.Repaint() end,
    })
    Rows.Why(S.pbOutlineCell, "OPT_OUTLINE_WHY")
    S.pbOutlineOn = true
    State.WeightRow(col, Skin, Items(Skin.GetWeightChoices()))
  end
end

-- Class icons: how a character's class is drawn on the Inbox button and in
-- the character list (Core/MailMemory.lua, MM.Icons). The styles the client
-- can draw now for the class being played, each item showing that class's
-- icon in its style, the toggle the chosen one's; a pick repaints every
-- place that wears one at once (UI.SetClassIcons). A saved style not on
-- offer now (EllesmereUI not loaded) shows as Game, and stays saved.
function State.ClassIconsRow(col)
  local Icons = ns.MailMemory and ns.MailMemory.Icons
  local UI = ns.MailboxUI
  if not (Icons and UI and UI.GetClassIcons) then return end
  local _, token = UnitClass("player")
  local items, offered = {}, {}
  local styles = Icons.Styles()
  local apart = false
  for i = 1, #styles do
    local id = styles[i]
    -- Postbox's own styles end with None; EllesmereUI's sets, where it
    -- lists any, stand under a divider of their own (Dropdown's divider).
    if not apart and id:sub(1, 4) == "eui:" then
      apart = true
      items[#items + 1] = { divider = true }
    end
    items[#items + 1] = { id = id, name = Icons.Name(id), icon = Icons.Spec(id, token) }
    offered[id] = true
  end
  -- The chosen style's icon at the toggle's left, where a colour row's
  -- square stands (Dropdown's artLeft), its name centred as theirs is.
  local cell = Rows.Dropdown(col, {
    title = L["OPT_CLASS_ICONS_TITLE"], text = L["OPT_CLASS_ICONS_DESC"], items = items,
    artLeft = true,
    get = function()
      local id = Icons.Current()
      return offered[id] and id or "game"
    end,
    set = function(id) UI.SetClassIcons(id) end,
  })
  -- The style as saved, offered now or not: Reset this tab puts back a
  -- saved style the row shows as Game too (TabReset.Units).
  cell.moreGet = UI.GetClassIcons
  return cell
end

-- Character order: the order the character list (the Inbox button's, on
-- the Mail tab and in Mail Memory's window) offers the characters in; a
-- pick reorders an open list at once (UI.SetCharacterOrder). Warnings
-- first, the default, is the order it always had. While Warn about expiring
-- mail is Off there are no warnings to put first: Warnings first stays in
-- the list, faint, and a click on it changes nothing, and the row says why
-- without greying (State.CharacterOrder), as When to show on the Minimap
-- tab keeps its unusable choices (State.MinimapRows). A saved Warnings
-- first stays saved and shows in the box as it is, as a saved When to show
-- does; the list meanwhile is in the order it then has, by name
-- (MM.CharactersInOrder), and it is back by itself when the warnings are.
function State.CharacterOrderRow(col)
  local UI = ns.MailboxUI
  if not (UI and UI.GetCharacterOrder) then return end
  local items = {
    { id = "warnings", name = L["OPT_CHARACTER_ORDER_WARNINGS"] },
    { id = "expiring", name = L["OPT_CHARACTER_ORDER_EXPIRING"] },
    { id = "mail", name = L["OPT_CHARACTER_ORDER_MAIL"] },
    { id = "name", name = L["OPT_CHARACTER_ORDER_NAME"] },
    { id = "played", name = L["OPT_CHARACTER_ORDER_PLAYED"] },
  }
  local cell = Rows.Dropdown(col, {
    title = L["OPT_CHARACTER_ORDER_TITLE"],
    text = L["OPT_CHARACTER_ORDER_DESC"] .. "\n\n" .. L["OPT_CHARACTER_ORDER_WARN_NOTE"],
    items = items,
    get = UI.GetCharacterOrder,
    set = function(id) UI.SetCharacterOrder(id) end,
  })
  Rows.Why(cell, "OPT_WARN_WHY")
  S.orderCell, S.orderWarnings = cell, items[1]
  S.refresh[#S.refresh + 1] = State.CharacterOrder
  return cell
end

-- Whether Warn about expiring mail is anything but Off.
function State.WarnOn()
  local UI = ns.MailboxUI
  return ((UI and UI.GetMemoryWarn and UI.GetMemoryWarn()) or "any") ~= "off"
end

-- Character order for Warn about expiring mail as it is now: Warnings
-- first faint while it is Off (its list draws it so on each open), and the
-- row's text leading with what turns it on; while Mail Memory's block has
-- the row grey, the block's reason stands (Rows.Say). The box painted from
-- `get`.
function State.CharacterOrder()
  local cell, warnings = S.orderCell, S.orderWarnings
  if not (cell and warnings) then return end
  local on = State.WarnOn()
  warnings.off = not on
  Rows.Say(cell, on and not cell.blockOff)
  Rows.PaintDropdown(cell)
end

-- Text weight, under Text style, in either Mode: Regular or Bold, applied
-- as a font is (Skin.SetWeight: the copies re-dressed, live). Grey where
-- the chosen font has no Bold for this client, saying why
-- (State.PostboxWeight); the saved choice is kept for a font that has one.
-- `col` is the page's column.
function State.WeightRow(col, Skin, items)
  if not Skin.GetWeightChoices then return end
  local cell = Rows.Dropdown(col, {
    title = L["OPT_WEIGHT_TITLE"], text = L["OPT_WEIGHT_DESC"], items = items,
    get = function() return Skin.GetWeight() end,
    set = function(id) Skin.SetWeight(id) end,
  })
  Rows.Why(cell, "OPT_WEIGHT_WHY_FONT")
  Rows.Why(cell, "OPT_WEIGHT_WHY_SCRIPT")
  Rows.Why(cell, "OPT_WEIGHT_WHY_FILE")
  S.pbWeightCell, S.pbWeightPage = cell, col
  State.PostboxWeight()
end

-- Text weight live where the chosen font can be drawn Bold here, grey with
-- its reason where it cannot (Skin.GetWeightWhy). On every open and after
-- a pick of the font.
function State.PostboxWeight()
  local cell = S.pbWeightCell
  -- The Blizzard style's own row asks that skin, which publishes no border.
  local skin = GetSkin() or ns.Skin
  if not (cell and skin and skin.GetWeightWhy) then return end
  local why = skin.GetWeightWhy()
  Rows.SetEnabled(cell, not why, why)
end

-- Under the Postbox style: the background colour's list is the Mode's, and
-- shows the Mode's own pick (a flip of the Mode changes the list live); the
-- opacity row shows the value in force (Light keeps 85% or more); Text
-- style greys while the Mode is Light, whose text is always drawn clean,
-- saying so, and is live again with Dark showing Dark's choice, which it
-- keeps; and Border color greys while Window border is None
-- (State.PostboxBorder). Every row stays where it is, so nothing restacks.
function State.Postbox()
  State.PostboxWeight()
  State.PostboxBorder()
  local cell = S.pbSurfaceCell
  local skin = GetSkin()
  if not (cell and skin and skin.GetMode) then return end
  local items = S.pbSurfaceItems and S.pbSurfaceItems[skin.GetMode()]
  if items and cell.items ~= items then
    cell.items = items
    if cell.dd.SetItems then cell.dd:SetItems(items) end
    -- The search's index lists the Mode's colours when next used.
    S.findIndex = nil
  end
  Rows.PaintDropdown(cell)
  if S.pbOpacityCell then Rows.PaintDropdown(S.pbOpacityCell) end
  local outline = S.pbOutlineCell
  local on = skin.GetMode() ~= "light"
  if outline and S.pbOutlineOn ~= on then
    S.pbOutlineOn = on
    Rows.SetEnabled(outline, on, "OPT_OUTLINE_WHY")
  end
end

-- Border color live while Window border draws a line, grey with its reason
-- while it is None. On every open and after a border pick.
function State.PostboxBorder()
  local cell = S.pbToneCell
  local skin = GetSkin()
  if not (cell and skin and skin.GetBorderStyle) then return end
  local on = skin.GetBorderStyle() ~= "none"
  if S.pbToneOn == on then return end
  S.pbToneOn = on
  Rows.SetEnabled(cell, on, "OPT_BORDER_COLOR_WHY")
end

-- A creative window style's rows (Core/Skin_Creative.lua): its colour choice
-- where it has one (the post box's paint), the opacity of the inside (its
-- frame stays solid) and the row stripes, then the font, text size and
-- outline, which it shares with the Postbox style. No border rows: the
-- style's rim is the window's edge.
function Pages.windowCreative(col, Skin)
  local CS = ns.CreativeStyles
  local def = CS and CS.Active and CS.Active()
  Rows.Group(col, L["OPT_GROUP_COLORS"])
  local variants = CS and CS.VariantChoices and CS.VariantChoices()
  if def and variants then
    Rows.Dropdown(col, {
      title = L[def.variantTitleKey], text = L[def.variantDescKey], items = variants,
      get = function() return CS.GetVariant() end,
      set = function(id)
        CS.SetVariant(id)
        Ctx.Repaint()
      end,
    })
  end
  -- A style on a light ground holds its inside at the Light floor (85%), so
  -- it offers only the steps it can show: a lower pick would snap back.
  local minPct = 0
  if type(Skin.GetMode) == "function" and Skin.GetMode() == "light" then
    minPct = math.floor((tonumber(Skin.LIGHT_OPACITY_FLOOR) or 0) * 100 + 0.5)
  end
  local opacityItems = {}
  for _, pct in ipairs({ 100, 95, 90, 85, 80, 75, 70, 60, 50, 40, 25, 0 }) do
    if pct >= minPct then
      opacityItems[#opacityItems + 1] = { id = pct, name = string.format(L["OPT_BG_OPACITY_STEP"], pct) }
    end
  end
  Rows.Dropdown(col, {
    title = L["OPT_BG_OPACITY_TITLE"], text = L["OPT_BG_OPACITY_DESC"], items = opacityItems,
    get = function() return math.floor(Skin.GetBgOpacity() * 100 + 0.5) end,
    set = function(id)
      Skin.SetBgOpacity((tonumber(id) or 100) / 100)
      Ctx.Repaint()
    end,
  })
  -- The row stripes apply here as under the Postbox style: its rows, a
  -- shade apart, with the window's other colours.
  if Skin.GetRowStripes then
    Rows.Check(col, {
      title = L["OPT_STRIPES_TITLE"], text = L["OPT_STRIPES_DESC"],
      get = function() return Skin.GetRowStripes() end,
      set = function(on) Skin.SetRowStripes(on) Ctx.Repaint() end,
    })
  end

  Rows.Group(col, L["OPT_GROUP_TEXT"])
  local fontItems = {}
  for _, choice in ipairs(Skin.GetFontChoices()) do
    fontItems[#fontItems + 1] = { id = choice.key, name = choice.name }
  end
  Rows.Dropdown(col, {
    title = L["OPT_FONT_TITLE"], text = L["OPT_FONT_DESC"], items = fontItems,
    get = function() return Skin.GetFont() end,
    set = function(id)
      Skin.SetFont(id)
      State.PostboxWeight()
    end,
  })
  local sizeItems = {}
  for _, scale in ipairs(Skin.GetTextScaleChoices()) do
    local pct = math.floor(scale * 100 + 0.5)
    sizeItems[#sizeItems + 1] = { id = pct, name = string.format(L["OPT_BG_OPACITY_STEP"], pct) }
  end
  Rows.Dropdown(col, {
    title = L["OPT_TEXT_SIZE_TITLE"], text = L["OPT_TEXT_SIZE_DESC"], items = sizeItems,
    get = function() return math.floor(Skin.GetTextScale() * 100 + 0.5) end,
    set = function(id) Skin.SetTextScale((tonumber(id) or 100) / 100) end,
  })
  -- The text outline applies here as under the Postbox style: the text is
  -- its fonts'. The rest of its rows (mode, accent, background colour,
  -- tint, border colour, corners, sheen, button text) are the Postbox
  -- style's own, and a creative style has its own art, accent and captions
  -- in their place.
  if Skin.GetOutlineChoices then
    local outlineItems = {}
    for _, choice in ipairs(Skin.GetOutlineChoices()) do
      outlineItems[#outlineItems + 1] = { id = choice.key, name = choice.name }
    end
    Rows.Dropdown(col, {
      title = L["OPT_OUTLINE_TITLE"], text = L["OPT_OUTLINE_DESC"], items = outlineItems,
      get = function() return Skin.GetOutline() end,
      set = function(id) Skin.SetOutline(id) Ctx.Repaint() end,
    })
  end
  -- Text weight too: its text is the Postbox style's fonts.
  if Skin.GetWeightChoices then
    local weightItems = {}
    for _, choice in ipairs(Skin.GetWeightChoices()) do
      weightItems[#weightItems + 1] = { id = choice.key, name = choice.name }
    end
    State.WeightRow(col, Skin, weightItems)
  end
end

-- The Minimap tab (Core/MinimapButton.lua): the switch, then three groups
-- -- what the icon is shown for (four kinds of mail, a look each), the
-- icon itself (its look and where it sits) and the marker it wears for
-- expiring mail. Resolved at click time like every other binding, so the
-- page stays honest if the module is absent. A row grey because another
-- setting is off says what turns it on (Rows.Why); with the switch off,
-- every row says to turn the icon on.
function Pages.minimap(col)
  local Icon = ns.MinimapButton
  -- With EllesmereUI's minimap module running, Postbox restyles its own
  -- mail icon in place rather than drawing a second one; position and size
  -- are then EllesmereUI's to control, so those rows would be dead weight
  -- and are left out (see Core/MinimapButton.lua section 3).
  local hostStyled = Icon and Icon.IsHostStyled and Icon.IsHostStyled()
  local desc = hostStyled and L["OPT_MINIMAP_DESC_EUI"] or L["OPT_MINIMAP_DESC"]
  S.idle.minimap.text = desc

  Rows.Check(col, {
    master = true, title = L["OPT_MINIMAP_TITLE"], text = desc,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetEnabled() end,
    set = function(on) if ns.MinimapButton then ns.MinimapButton.SetEnabled(on) end end,
    after = State.Minimap,
  })

  local block = Rows.Block(col, "OPT_MINIMAP_WHY_SWITCH")
  S.minimapBlock = block
  -- The settings with choices the drawing answers while pointed at
  -- (Ctx.MinimapMode), their text standing under it (Layout); and the rows
  -- that grey with another setting (State.MinimapRows).
  local modes, rows = Pages.MinimapTables()

  local function Effect(titleKey, descKey, get, set, after)
    return {
      title = L[titleKey], text = L[descKey],
      get = function() return ns.MinimapButton and ns.MinimapButton[get]() end,
      set = function(on) if ns.MinimapButton then ns.MinimapButton[set](on) end end,
      after = after or Ctx.Repaint,
    }
  end

  -- Show the icon for: a row for each kind of mail (Pages.MinimapLooks).
  Pages.MinimapLooks(block, modes, rows)

  -- Icon: its art, the glow the Glowing look wears and its pulse, its
  -- shadow, its count, then its size, where it sits on the map and the lock
  -- on moving it. EllesmereUI's button wears all of it but the size; under
  -- their minimap that, the place and the lock are EllesmereUI's, and one
  -- quiet line says so in their place.
  Rows.Group(block, L["OPT_MINIMAP_GROUP_ICON"])
  -- Where the icon was moved to, besides the choice: the spot on the rim a
  -- shift-drag left (Custom) and the one on screen (Anywhere on
  -- screen). Read only by Reset this tab (TabReset.Units).
  local function MovedTo()
    local store = ns.Store
    local prefs = store and store.Get and store.Get("profile.minimap")
    if type(prefs) ~= "table" then return nil end
    return tostring(prefs.angle) .. "|" .. tostring(prefs.offsetX) .. "|" .. tostring(prefs.offsetY)
  end

  -- Each "clean" restyle sits directly beneath its original, named as the
  -- original plus the localized clean suffix.
  local function CleanName(baseKey)
    return string.format(L["OPT_MINIMAP_ICON_CLEAN_SUFFIX"], L[baseKey])
  end
  local iconItems = {
    { id = "letter",       name = L["OPT_MINIMAP_ICON_LETTER"] },
    { id = "letterclean",  name = CleanName("OPT_MINIMAP_ICON_LETTER") },
    -- The sealed family is ONE name numbered 1-4: four takes on the same
    -- object, and the art-derived names read as four different objects.
    -- stampedclean gets its own key rather than the clean suffix, which
    -- would have printed "Sealed letter 2 2".
    { id = "sealed",       name = L["OPT_MINIMAP_ICON_SEALED"] },
    { id = "stamped",      name = L["OPT_MINIMAP_ICON_STAMPED"] },
    { id = "stampedclean", name = L["OPT_MINIMAP_ICON_STAMPED_B"] },
    { id = "weathered",    name = L["OPT_MINIMAP_ICON_WEATHERED"] },
    -- The bundles ride directly behind the letters they are made of.
    { id = "bundle",       name = L["OPT_MINIMAP_ICON_BUNDLE"] },
    { id = "bundleclean",  name = CleanName("OPT_MINIMAP_ICON_BUNDLE") },
    { id = "open",         name = L["OPT_MINIMAP_ICON_OPEN"] },
    { id = "scroll",       name = L["OPT_MINIMAP_ICON_SCROLL"] },
    { id = "seal",         name = L["OPT_MINIMAP_ICON_SEAL"] },
    { id = "parcel",       name = L["OPT_MINIMAP_ICON_PARCEL"] },
    { id = "parcelclean",  name = CleanName("OPT_MINIMAP_ICON_PARCEL") },
    { id = "mailbag",      name = L["OPT_MINIMAP_ICON_MAILBAG"] },
    { id = "satchel",      name = L["OPT_MINIMAP_ICON_SATCHEL"] },
    { id = "quill",        name = L["OPT_MINIMAP_ICON_QUILL"] },
    { id = "pillar",       name = L["OPT_MINIMAP_ICON_PILLAR"] },
    { id = "pillarclean",  name = CleanName("OPT_MINIMAP_ICON_PILLAR") },
    { id = "stone",        name = L["OPT_MINIMAP_ICON_STONE"] },
    { id = "stoneclean",   name = CleanName("OPT_MINIMAP_ICON_STONE") },
    { id = "wood",         name = L["OPT_MINIMAP_ICON_WOOD"] },
    { id = "woodclean",    name = CleanName("OPT_MINIMAP_ICON_WOOD") },
    { id = "gold",         name = L["OPT_MINIMAP_ICON_GOLD"] },
    { id = "goldclean",    name = CleanName("OPT_MINIMAP_ICON_GOLD") },
    { id = "blizzard",     name = L["OPT_MINIMAP_ICON_BLIZZARD"] },
    { id = "postbox",      name = L["OPT_MINIMAP_ICON_POSTBOX"] },
  }
  -- Every item carries its art, so the open list shows the icons themselves
  -- -- the only way to browse them without pending mail.
  if Icon and Icon.GetIconSpec then
    for _, item in ipairs(iconItems) do item.icon = Icon.GetIconSpec(item.id) end
  end
  local iconRow = Rows.Dropdown(block, {
    title = L["OPT_MINIMAP_ICON_TITLE"], text = L["OPT_MINIMAP_ICON_DESC"], items = iconItems,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetIcon() end,
    set = function(id)
      if ns.MinimapButton then ns.MinimapButton.SetIcon(id) end
      Ctx.Repaint()
    end,
  })
  if hostStyled then
    -- The size, the place and the lock have no rows here, but they are
    -- still this tab's settings, saved for the icon Postbox draws when
    -- EllesmereUI's minimap is gone: Reset this tab puts them back too
    -- (TabReset.Units), as Reset settings does.
    iconRow.moreGets = {
      function() return ns.MinimapButton and ns.MinimapButton.GetIconSize() end,
      function() return ns.MinimapButton and ns.MinimapButton.GetPosition() end,
      function() return ns.MinimapButton and ns.MinimapButton.GetLocked() end,
      MovedTo,
    }
  end


  -- The glow the Glowing look wears: its colour -- which the flash when
  -- mail arrives (on General, under Alerts) wears too -- and its pulse.
  -- Live always: they describe a look, whichever row of Show the icon for
  -- wears it.
  local glowRow = Pages.MinimapColor(block, {
    title = L["OPT_MINIMAP_GLOWCOLOR_TITLE"], text = L["OPT_MINIMAP_GLOWCOLOR_DESC"],
    ids = (Icon and Icon.GLOW_COLORS) or { "gold" },
    get = "GetGlowColor", set = "SetGlowColor", pick = "PickGlowColor", custom = "GetGlowCustom", rgb = "GlowRGB",
  })
  modes[glowRow.entry] = "glow"
  glowRow.entry.stage = "minimap"
  -- Pulse: how the glow breathes, one list (Off, Gentle, Steady, Strong).
  -- Grey while no kind of mail is Glowing, the one look with a glow
  -- (State.MinimapRows).
  do
    local pulseNames = {
      off = L["OPT_MINIMAP_PULSE_OFF"], gentle = L["OPT_MINIMAP_PULSE_GENTLE"],
      steady = L["OPT_MINIMAP_PULSE_STEADY"], strong = L["OPT_MINIMAP_PULSE_STRONG"],
    }
    local pulseItems = {}
    for _, level in ipairs((Icon and Icon.PULSES) or { "steady" }) do
      pulseItems[#pulseItems + 1] = { id = level, name = pulseNames[level] }
    end
    rows.pulse = Rows.Dropdown(block, {
      title = L["OPT_MINIMAP_PULSE_TITLE"], text = L["OPT_MINIMAP_PULSE_DESC"], items = pulseItems,
      get = function() return ns.MinimapButton and ns.MinimapButton.GetPulse() end,
      set = function(id)
        if ns.MinimapButton then ns.MinimapButton.SetPulse(id) end
        Ctx.Repaint()
      end,
    })
    Rows.Why(rows.pulse, "OPT_MINIMAP_WHY_PULSE")
  end
  Rows.Check(block, Effect("OPT_MINIMAP_SHADOW_TITLE", "OPT_MINIMAP_SHADOW_DESC", "GetShadow", "SetShadow"))

  -- The number on it. EllesmereUI's button carries it too.
  local countNames = {
    off = L["OPT_MINIMAP_COUNT_OFF"], me = L["OPT_MINIMAP_COUNT_ME"], all = L["OPT_MINIMAP_COUNT_ALL"],
  }
  local countItems = {}
  for _, mode in ipairs((Icon and Icon.COUNT_MODES) or { "off" }) do
    countItems[#countItems + 1] = { id = mode, name = countNames[mode] }
  end
  rows.count = Rows.Dropdown(block, {
    title = L["OPT_MINIMAP_COUNT_TITLE"], text = L["OPT_MINIMAP_COUNT_DESC"], items = countItems,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetCount() end,
    set = function(id)
      if ns.MinimapButton then ns.MinimapButton.SetCount(id) end
      -- Count size greys while the count is Off (State.MinimapRows).
      State.MinimapRows()
      Ctx.Repaint()
    end,
  })
  Rows.Why(rows.count, "OPT_MINIMAP_WHY_MEMORY")
  -- How big that number is drawn: a size less, as the icon gives it, or two
  -- more (Core/MinimapButton.lua, CountFontSize). Grey while there is no
  -- count to size.
  do
    local sizeNames = {
      small = L["OPT_MINIMAP_COUNTSIZE_SMALL"], normal = L["OPT_MINIMAP_COUNTSIZE_NORMAL"],
      large = L["OPT_MINIMAP_COUNTSIZE_LARGE"],
    }
    local sizeItems = {}
    for _, mode in ipairs((Icon and Icon.COUNT_SIZES) or { "normal" }) do
      sizeItems[#sizeItems + 1] = { id = mode, name = sizeNames[mode] }
    end
    rows.countSize = Rows.Dropdown(block, {
      title = L["OPT_MINIMAP_COUNTSIZE_TITLE"], text = L["OPT_MINIMAP_COUNTSIZE_DESC"], items = sizeItems,
      get = function() return ns.MinimapButton and ns.MinimapButton.GetCountSize() end,
      set = function(id)
        if ns.MinimapButton then ns.MinimapButton.SetCountSize(id) end
        Ctx.Repaint()
      end,
    })
    Rows.Why(rows.countSize, "OPT_MINIMAP_WHY_MEMORY")
    Rows.Why(rows.countSize, "OPT_MINIMAP_WHY_COUNT")
  end

  if hostStyled then
    -- One quiet line, not a paragraph: the whole of it is in the inspector.
    Rows.Note(block, L["OPT_MINIMAP_EUI_SHORT"], L["OPT_MINIMAP_EUI_SHORT"], L["OPT_MINIMAP_EUI_STYLED"])
  else
    -- 16 to 40 in steps of four, from the module, which also refuses any other.
    local sizeItems = {}
    for _, px in ipairs((Icon and Icon.ICON_SIZES) or { 16, 20, 24, 28 }) do
      sizeItems[#sizeItems + 1] = { id = px, name = string.format(L["OPT_MINIMAP_SIZE_STEP"], px) }
    end
    Rows.Dropdown(block, {
      title = L["OPT_MINIMAP_SIZE_TITLE"], text = L["OPT_MINIMAP_SIZE_DESC"], items = sizeItems,
      get = function() return ns.MinimapButton and ns.MinimapButton.GetIconSize() end,
      set = function(id)
        if ns.MinimapButton then ns.MinimapButton.SetIconSize(id) end
        Ctx.Repaint()
      end,
    })
    -- Every placement in ONE list -- a mode checkbox beside a position list
    -- gave two controls authority over one fact, and they contradicted
    -- each other the moment shift-drag moved the icon. Blizzard default
    -- leads: it is where the stock indicator lives. A fresh install starts
    -- in the top-right corner (MinimapButton's DEFAULTS.position), and
    -- picking that corner again is the way back to it after a shift-drag.
    local placeRow = Rows.Dropdown(block, {
      title = L["OPT_MINIMAP_POS_TITLE"], text = L["OPT_MINIMAP_POS_DESC"],
      items = {
        { id = "BLIZZARD",    name = L["OPT_MINIMAP_POS_BLIZZARD"] },
        { id = "TOPRIGHT",    name = L["OPT_MINIMAP_POS_TR"] },
        { id = "TOPLEFT",     name = L["OPT_MINIMAP_POS_TL"] },
        { id = "BOTTOMRIGHT", name = L["OPT_MINIMAP_POS_BR"] },
        { id = "BOTTOMLEFT",  name = L["OPT_MINIMAP_POS_BL"] },
        { id = "CUSTOM",      name = L["OPT_MINIMAP_POS_CUSTOM"] },
        { id = "FREE",        name = L["OPT_MINIMAP_POS_FREE"] },
      },
      get = function() return ns.MinimapButton and ns.MinimapButton.GetPosition() end,
      set = function(id) if ns.MinimapButton then ns.MinimapButton.SetPosition(id) end end,
    })
    -- Where it was moved to (MovedTo) is the tab's too, so the tab's reset
    -- puts it back with Position, as Reset settings does, and a later pick
    -- of either choice starts from the default spot.
    placeRow.moreGet = MovedTo
    Rows.Check(block, {
      title = L["OPT_MINIMAP_LOCK_TITLE"], text = L["OPT_MINIMAP_LOCK_DESC"],
      get = function() return ns.MinimapButton and ns.MinimapButton.GetLocked() end,
      set = function(on) if ns.MinimapButton then ns.MinimapButton.SetLocked(on) end end,
    })
  end

  -- Expiring mail: Marker on the icon and the marker's look.
  Pages.MinimapMarker(block, modes, rows)
  Rows.EndBlock(block)
end

-- The Minimap tab's For each kind of mail (Pages.minimap): a line for each
-- kind -- New mail, Mail waiting here, Mail on other characters, Nothing
-- waiting -- in the order the rule reads them (MinimapButton's Evaluate:
-- the first that is true and not Hidden decides, one on Hidden passing to
-- the next), each with the icon as that kind shows it, in a small cell
-- before its Look (Pages.MinimapKind), and its Color on an indented row
-- right under it (Pages.MinimapKindColor). Nothing to open or select:
-- every setting is its own row. Under EllesmereUI's minimap too: Postbox
-- keeps their button shown for as long as the icon is on the map
-- (Core/MinimapButton.lua, SyncEuiButtonShown). Mail waiting here and Mail
-- on other characters, and their Colors, grey while Mail Memory is off,
-- each saying why; a Color greys while its kind is Hidden, saying why
-- (State.MinimapRows). Each line's drawing is the situations, its own
-- marked; a Color's is its eight colors on its kind's icon. Reset this tab
-- finds the settings they read before 2.1 by their getters (TabReset),
-- and clears those too.
function Pages.MinimapLooks(block, modes, rows)
  Rows.Group(block, L["OPT_MINIMAP_GROUP_SHOW"])
  local names = {
    glow = L["OPT_MINIMAP_LOOK_GLOW"], lit = L["OPT_MINIMAP_LOOK_LIT"], dim = L["OPT_MINIMAP_LOOK_DIM"],
    small = L["OPT_MINIMAP_LOOK_SMALL"], hide = L["OPT_MINIMAP_LOOK_HIDE"],
  }
  -- Each line's name and text.
  local words = {
    new = { "OPT_MINIMAP_LOOK_NEW_TITLE", "OPT_MINIMAP_LOOK_NEW_DESC" },
    here = { "OPT_MINIMAP_LOOK_HERE_TITLE", "OPT_MINIMAP_LOOK_HERE_DESC" },
    alts = { "OPT_MINIMAP_LOOK_ALTS_TITLE", "OPT_MINIMAP_LOOK_ALTS_DESC" },
    none = { "OPT_MINIMAP_LOOK_NONE_TITLE", "OPT_MINIMAP_LOOK_NONE_DESC" },
  }
  S.mmCells = S.mmCells or {}
  for _, id in ipairs({ "new", "here", "alts", "none" }) do
    local Icon = ns.MinimapButton
    local items = {}
    local choices = Icon and Icon.LookChoices and Icon.LookChoices(id) or { "dim" }
    for i = 1, #choices do items[#items + 1] = { id = choices[i], name = names[choices[i]] } end
    local row = Pages.MinimapKind(block, id, {
      title = L[words[id][1]], text = L[words[id][2]], items = items,
      get = function() return ns.MinimapButton and ns.MinimapButton.GetLook and ns.MinimapButton.GetLook(id) end,
      set = function(look)
        if ns.MinimapButton and ns.MinimapButton.SetLook then ns.MinimapButton.SetLook(id, look) end
        -- Pulse greys while no kind is Glowing, a Color while its kind is
        -- Hidden (State.MinimapRows); the cells follow.
        State.MinimapRows()
        Ctx.Repaint()
      end,
    })
    modes[row.entry] = id
    row.entry.stage = "minimap"
    rows[id] = row
    if id == "here" or id == "alts" then Rows.Why(row, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
    local color = Pages.MinimapKindColor(block, id, L[words[id][1]])
    modes[color.entry] = "c" .. id
    color.entry.stage = "minimap"
    rows["c" .. id] = color
  end
end

-- The cell before a kind's Look: its width and gap, and the icon's size in
-- it, on a ground near black so the icon reads at any window opacity.
Pages.KIND_CELL_W, Pages.KIND_CELL_H, Pages.KIND_CELL_GAP, Pages.KIND_ICON = 26, 22, 4, 18

-- A kind's line: its name, a small cell with the icon as that kind shows
-- it, and its Look -- the dropdown's column, the cell taking its room from
-- the box as a play key does (Rows.Fit, `playKeyW`), so the names have the
-- room every dropdown row's has. A dropdown row to Find a setting and
-- Reset this tab. -> the row.
function Pages.MinimapKind(block, id, spec)
  local row = Rows.New(block, ROW_H)
  Rows.Cell(block, row, ROW_W, spec.title, spec.text)
  Rows.AddDropdown(row, spec, DD_W)
  local keyW = Pages.KIND_CELL_W + Pages.KIND_CELL_GAP
  row.playKeyW = keyW
  row.dd:SetWidth(DD_W - keyW)
  row.control:SetWidth(DD_W - keyW)
  local cell = CreateFrame("Frame", nil, row)
  cell:SetSize(Pages.KIND_CELL_W, Pages.KIND_CELL_H)
  cell:SetPoint("RIGHT", row.dd, "LEFT", -Pages.KIND_CELL_GAP, 0)
  -- The glow reaches past the cell: clipped, its art on a holder inside.
  if cell.SetClipsChildren then cell:SetClipsChildren(true) end
  local art = ArtHolder(cell)
  local ground = art:CreateTexture(nil, "BACKGROUND", nil, -7)
  ground:SetAllPoints()
  ground:SetColorTexture(0.02, 0.02, 0.02, 1)
  -- Hidden: an empty frame, a unit wide, in the quiet chrome.
  local edge = {}
  for i = 1, 4 do
    local t = art:CreateTexture(nil, "BORDER")
    ns.Theme.FillChrome(t, 0.28)
    edge[i] = t
  end
  local b = 7
  edge[1]:SetPoint("TOPLEFT", art, "TOPLEFT", b, -b + 3)
  edge[1]:SetPoint("TOPRIGHT", art, "TOPRIGHT", -b, -b + 3)
  edge[1]:SetHeight(1)
  edge[2]:SetPoint("BOTTOMLEFT", art, "BOTTOMLEFT", b, b - 3)
  edge[2]:SetPoint("BOTTOMRIGHT", art, "BOTTOMRIGHT", -b, b - 3)
  edge[2]:SetHeight(1)
  edge[3]:SetPoint("TOPLEFT", edge[1], "TOPLEFT", 0, 0)
  edge[3]:SetPoint("BOTTOMLEFT", edge[2], "BOTTOMLEFT", 0, 0)
  edge[3]:SetWidth(1)
  edge[4]:SetPoint("TOPRIGHT", edge[1], "TOPRIGHT", 0, 0)
  edge[4]:SetPoint("BOTTOMRIGHT", edge[2], "BOTTOMRIGHT", 0, 0)
  edge[4]:SetWidth(1)
  cell.Fig, cell.Edge = Ctx.KindFigure(art), edge
  row.kindCell, row.kindId = cell, id
  S.mmCells[id] = row
  return row
end

-- A kind's Color, on a row indented under its line: a guide in the quiet
-- chrome (a corner, from the line above to the name), the name further in,
-- and the colors in the dropdown's column, each with its swatch (Own
-- colors none, the art's own). Custom, where the client has the color
-- picker, opens it (MinimapButton.PickColor): each color picked is worn at
-- once, Cancel puts back what was there. -> the row.
Pages.KIND_INDENT = 18
function Pages.MinimapKindColor(block, id, kindName)
  local T = ns.Theme
  if S.mmGlowCustom == nil then S.mmGlowCustom = T.CanPickColor and T.CanPickColor() and true or false end
  local names = {
    own = L["OPT_MINIMAP_COLOR_OWN"], gray = L["OPT_MINIMAP_COLOR_GRAY"], blue = L["OPT_MINIMAP_COLOR_BLUE"],
    green = L["OPT_MINIMAP_COLOR_GREEN"], purple = L["OPT_MINIMAP_COLOR_PURPLE"],
    gold = L["OPT_MINIMAP_GLOWCOLOR_GOLD"], class = L["OPT_COLOR_CLASS"], custom = L["OPT_MINIMAP_GLOWCOLOR_CUSTOM"],
  }
  local Icon = ns.MinimapButton
  local items = {}
  for _, mode in ipairs((Icon and Icon.COLORS) or { "own" }) do
    if mode ~= "custom" or S.mmGlowCustom then items[#items + 1] = { id = mode, name = names[mode] } end
  end
  local row
  local function Picked()
    if row then Rows.PaintDropdown(row) end
    Pages.MinimapCells()
    Ctx.Repaint()
  end
  local spec = {
    title = L["OPT_MINIMAP_COLOR_TITLE"], text = L("OPT_MINIMAP_COLOR_DESC", kindName), items = items,
    swatchFor = function(mode)
      local I = ns.MinimapButton
      if not I then return nil end
      -- Each returns red, green and blue: called as the whole return, never
      -- behind an `and`, which keeps the first value alone.
      if mode == "custom" then
        if I.GetColorCustom then return I.GetColorCustom(id) end
        return nil
      end
      if I.ColorRGB then return I.ColorRGB(id, mode) end
      return nil
    end,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetColor and ns.MinimapButton.GetColor(id) end,
    set = function(mode)
      local I = ns.MinimapButton
      if not I then return end
      if mode == "custom" then
        if not (I.PickColor and I.PickColor(id, Picked)) then Rows.PaintDropdown(row) end
      elseif I.SetColor then
        I.SetColor(id, mode)
      end
      Pages.MinimapCells()
      Ctx.Repaint()
    end,
  }
  row = Rows.New(block, ROW_H)
  Rows.Cell(block, row, ROW_W - Pages.KIND_INDENT, spec.title, spec.text)
  local x = NAME_X + 5
  row.Name:ClearAllPoints()
  row.Name:SetPoint("LEFT", row, "LEFT", NAME_X + Pages.KIND_INDENT, 0)
  local down = row:CreateTexture(nil, "BORDER")
  down:SetWidth(1)
  down:SetPoint("TOPLEFT", row, "TOPLEFT", x, 0)
  down:SetPoint("BOTTOMLEFT", row, "LEFT", x, 0)
  local across = row:CreateTexture(nil, "BORDER")
  across:SetHeight(1)
  across:SetPoint("LEFT", row, "LEFT", x, 0)
  across:SetWidth(Pages.KIND_INDENT - 9)
  T.FillChrome(down, 0.28)
  T.FillChrome(across, 0.28)
  Rows.AddDropdown(row, spec, DD_W)
  Rows.Why(row, "OPT_MINIMAP_WHY_HIDDEN_COLOR")
  if id == "here" or id == "alts" then Rows.Why(row, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
  return row
end

-- Each kind line's cell painted as that kind shows the icon now: live
-- while its line is, faint (gray) while it is grey. Run where the drawing
-- paints (Ctx.minimap) and where rows grey (State.MinimapRows); four
-- figures, built once.
function Pages.MinimapCells()
  local cells, Icon = S.mmCells, ns.MinimapButton
  if not (cells and Icon) then return end
  local UI = ns.MailboxUI
  local on = Icon.GetEnabled and Icon.GetEnabled() and true or false
  local memory = UI and UI.GetOption and UI.GetOption("mailMemory") and true or false
  for id, row in pairs(cells) do
    local cell = row.kindCell
    local live = on and (memory or id == "new" or id == "none")
    local drawn = Ctx.PaintKind(cell.Fig, Icon, id, Pages.KIND_ICON, Pages.KIND_CELL_W, live)
    for i = 1, 4 do cell.Edge[i]:SetShown(not drawn) end
    cell:SetAlpha(live and 1 or 0.4)
  end
end

-- The Minimap tab's Expiring mail (Pages.minimap), inside its switch's
-- block, so with the icon off every row of it says to turn the icon on.
-- Marker on the icon first -- a checkbox (its saved setting is the old
-- Minimap marker's) -- which follows Warn about on General and greys while
-- Warn about is Off or Mail Memory, which the warnings are made from, is
-- off (State.Warnings). Then the marker's look, a row each: its shape, its
-- colour, the spot on the icon it is anchored to and how far it is moved
-- from there. Each grey, saying why, while there is no marker to wear it
-- (State.MinimapRows). Marker on the icon's drawing is the situations, Mail
-- about to expire marked; Shape, Color and Anchor answer with their choices
-- while pointed at; Offset X and Offset Y have none, and the drawing shows
-- the marker moving with the slider.
function Pages.MinimapMarker(block, modes, rows)
  local Icon = ns.MinimapButton
  -- The group's heading and last row, for the lines that lead here
  -- (Pages.OpenMarker).
  S.markerHead = Rows.Group(block, L["OPT_MINIMAP_GROUP_MARKER"])
  local marker = Rows.Check(block, {
    title = L["OPT_MINIMAP_EXPIRY_TITLE"], text = L["OPT_WARN_MARKER_DESC"],
    get = function() return ns.MinimapButton and ns.MinimapButton.GetMarkerOn and ns.MinimapButton.GetMarkerOn() end,
    set = function(on) if ns.MinimapButton and ns.MinimapButton.SetMarkerOn then ns.MinimapButton.SetMarkerOn(on) end end,
    after = function()
      State.MinimapRows()
      Ctx.Repaint()
    end,
  })
  Rows.Why(marker, "OPT_MINIMAP_WHY_WARN")
  Rows.Why(marker, "OPT_MINIMAP_WHY_MEMORY")
  Rows.Why(marker, "OPT_MINIMAP_WHY_SWITCH")
  modes[marker.entry] = "expire"
  marker.entry.stage = "minimap"
  S.markerCell = marker

  local shapeNames = {
    dot = L["OPT_MINIMAP_MARKER_DOT"], ring = L["OPT_MINIMAP_MARKER_RING"], square = L["OPT_MINIMAP_MARKER_SQUARE"],
    bar = L["OPT_MINIMAP_MARKER_BAR"], exclamation = L["OPT_MINIMAP_MARKER_EXCLAMATION"],
    triangle = L["OPT_MINIMAP_MARKER_TRIANGLE"],
  }
  local shapeItems = {}
  for _, id in ipairs((Icon and Icon.MARKER_SHAPES) or { "dot" }) do
    shapeItems[#shapeItems + 1] = { id = id, name = shapeNames[id] }
  end
  rows.marker = Rows.Dropdown(block, {
    title = L["OPT_MINIMAP_MARKER_TITLE"], text = L["OPT_MINIMAP_MARKER_DESC"], items = shapeItems,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetMarker() end,
    set = function(id)
      if ns.MinimapButton then ns.MinimapButton.SetMarker(id) end
      Ctx.Repaint()
    end,
  })
  rows.color = Pages.MinimapColor(block, {
    title = L["OPT_MINIMAP_MARKERCOLOR_TITLE"], text = L["OPT_MINIMAP_MARKERCOLOR_DESC"],
    ids = (Icon and Icon.MARKER_COLORS) or { "red" },
    get = "GetMarkerColor", set = "SetMarkerColor", pick = "PickMarkerColor", custom = "GetMarkerCustom", rgb = "MarkerRGB",
  })
  -- Anchor: the nine spots, in reading order; its drawing is the grid of
  -- them.
  local anchorNames = {
    TOPLEFT = L["OPT_MINIMAP_ANCHOR_TL"], TOP = L["OPT_MINIMAP_ANCHOR_T"], TOPRIGHT = L["OPT_MINIMAP_ANCHOR_TR"],
    LEFT = L["OPT_MINIMAP_ANCHOR_L"], CENTER = L["OPT_MINIMAP_ANCHOR_C"], RIGHT = L["OPT_MINIMAP_ANCHOR_R"],
    BOTTOMLEFT = L["OPT_MINIMAP_ANCHOR_BL"], BOTTOM = L["OPT_MINIMAP_ANCHOR_B"], BOTTOMRIGHT = L["OPT_MINIMAP_ANCHOR_BR"],
  }
  local cornerItems = {}
  for _, id in ipairs((Icon and Icon.MARKER_CORNERS) or { "TOPRIGHT" }) do
    cornerItems[#cornerItems + 1] = { id = id, name = anchorNames[id] }
  end
  rows.corner = Rows.Dropdown(block, {
    title = L["OPT_MINIMAP_ANCHOR_TITLE"], text = L["OPT_MINIMAP_ANCHOR_DESC"], items = cornerItems,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetMarkerCorner() end,
    set = function(id)
      if ns.MinimapButton then ns.MinimapButton.SetMarkerCorner(id) end
      Ctx.Repaint()
    end,
  })
  -- Offset X and Offset Y: whole screen pixels from the anchor.
  local lo = (Icon and Icon.MARKER_OFFSET_MIN) or -20
  local hi = (Icon and Icon.MARKER_OFFSET_MAX) or 20
  rows.offx = Rows.Slider(block, {
    title = L["OPT_MINIMAP_OFFSETX_TITLE"], text = L["OPT_MINIMAP_OFFSETX_DESC"], min = lo, max = hi,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetMarkerX() end,
    set = function(v) if ns.MinimapButton then ns.MinimapButton.SetMarkerX(v) end end,
    after = Ctx.Repaint,
  })
  rows.offy = Rows.Slider(block, {
    title = L["OPT_MINIMAP_OFFSETY_TITLE"], text = L["OPT_MINIMAP_OFFSETY_DESC"], min = lo, max = hi,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetMarkerY() end,
    set = function(v) if ns.MinimapButton then ns.MinimapButton.SetMarkerY(v) end end,
    after = Ctx.Repaint,
  })
  S.markerLast = rows.offy
  modes[rows.marker.entry], modes[rows.color.entry], modes[rows.corner.entry] = "marker", "color", "corner"
  for _, key in ipairs({ "marker", "color", "corner", "offx", "offy" }) do
    local cell = rows[key]
    Rows.Why(cell, "OPT_MINIMAP_WHY_MARKER")
    Rows.Why(cell, "OPT_MINIMAP_WHY_WARN")
    Rows.Why(cell, "OPT_MINIMAP_WHY_MEMORY")
    Rows.Why(cell, "OPT_MINIMAP_WHY_SWITCH")
    cell.entry.stage = "minimap"
  end
end

-- The way to the marker (General's Minimap marker row, its button,
-- Pages.Alerts): the Minimap tab, and the group marked from its heading to
-- its last row as the options search marks what it found (Find.Mark), on
-- grey rows too.
function Pages.OpenMarker()
  -- Not a search pick: the last pick's debug record is not this mark's.
  S.findRec = nil
  Panel.SelectTab("minimap")
  local head = S.markerHead
  if head then Find.Mark(head, S.markerLast) end
end

-- The minimap drawing's two tables, shared by the tabs that draw it: the
-- settings whose choices it answers while pointed at (S.mmModes), and the
-- rows that grey with another setting (S.mmRows, State.MinimapRows).
-- Made by whichever tab is built first.
function Pages.MinimapTables()
  S.mmModes = S.mmModes or {}
  S.mmRows = S.mmRows or {}
  return S.mmModes, S.mmRows
end

-- A colour's row for the minimap icon, Glow color's and the marker's
-- Color alike: each choice carries its colour in the
-- list; Custom, offered where the client has its colour picker, carries
-- the colour picked, and choosing it opens the picker
-- (MinimapButton.PickGlowColor, PickMarkerColor): each colour picked is
-- worn at once, and Cancel puts back the choice before. `c`: title, text,
-- ids (MinimapButton's list), get, set, pick, custom (the colour saved, or
-- nil), rgb (a choice's colour) -- each naming MinimapButton's function,
-- resolved at call time. -> the row.
function Pages.MinimapColor(col, c)
  local T = ns.Theme
  if S.mmGlowCustom == nil then S.mmGlowCustom = T.CanPickColor and T.CanPickColor() and true or false end
  local names = {
    red = L["OPT_MINIMAP_MARKERCOLOR_RED"], gold = L["OPT_MINIMAP_GLOWCOLOR_GOLD"],
    accent = L["OPT_MINIMAP_GLOWCOLOR_ACCENT"], class = L["OPT_COLOR_CLASS"], white = L["OPT_MINIMAP_GLOWCOLOR_WHITE"],
    custom = L["OPT_MINIMAP_GLOWCOLOR_CUSTOM"],
  }
  local items = {}
  for _, id in ipairs(c.ids) do
    if id ~= "custom" or S.mmGlowCustom then items[#items + 1] = { id = id, name = names[id] } end
  end
  local row
  -- What the picker changed, in the list and the drawing.
  local function Picked()
    if row then Rows.PaintDropdown(row) end
    Ctx.Repaint()
  end
  row = Rows.Dropdown(col, {
    title = c.title, text = c.text, items = items,
    swatchFor = function(id)
      local I = ns.MinimapButton
      if not I then return nil end
      if id == "custom" then
        if I[c.custom] then return I[c.custom]() end
        return nil
      end
      if I[c.rgb] then return I[c.rgb](id) end
      return nil
    end,
    get = function() return ns.MinimapButton and ns.MinimapButton[c.get]() end,
    set = function(id)
      local I = ns.MinimapButton
      if not I then return end
      if id == "custom" then
        -- No picker: the list shows the choice that stands.
        if not (I[c.pick] and I[c.pick](Picked)) then Rows.PaintDropdown(row) end
      else
        I[c.set](id)
      end
      Ctx.Repaint()
    end,
  })
  return row
end

-- General: the overview. Over it, on a card of its own across the panel,
-- every character's mail as each box was last seen and the ways into Mail
-- Memory, Character Groups and Manage Recipients (Dash). Under it, what
-- Postbox remembers: Mail Memory, which the card and the warnings are made
-- from, and how far back History goes; then the alerts (Pages.Alerts);
-- last, the characters: their class icons, the order the character list
-- offers them in and the ones hidden from Mail Memory's lists.
function Pages.general(col)
  Rows.Group(col, L["OPT_MEMORY_HISTORY_HEADING"])
  local memory = Rows.Check(col, {
    title = L["OPT_MEMORY_SWITCH"], entryTitle = L["OPT_MEMORY_TITLE"],
    text = L["OPT_MEMORY_DESC"],
    get = function() return ns.MailboxUI.GetOption("mailMemory") end,
    set = function(on)
      ns.MailboxUI.SetOption("mailMemory", on)
      if ns.MailboxUI.RefreshMemoryState then ns.MailboxUI.RefreshMemoryState() end
    end,
    after = State.Memory,
  })
  -- The 7-day card's switch is a setting of this tab's too (TabReset.Units).
  memory.moreGets = { function() return ns.MailboxUI.GetWeekScope and ns.MailboxUI.GetWeekScope() or "me" end }

  -- Keep History for: History is this character's own record, Received
  -- and Sent, and needs no Mail Memory, so it stays live with the switch
  -- off; with the switch it shares the group's question, what Postbox
  -- keeps.
  Pages.historyDays(col)
  -- History holds: how many mails it keeps, under it, grey while it is
  -- Never (State.HistoryHolds).
  Pages.historyHolds(col)

  -- Alerts, next (Pages.Alerts).
  Pages.Alerts(col)

  -- Characters, last: how each one's class is drawn on the Inbox button and in
  -- the character list, the order that list offers them in, and who is
  -- left out of Mail Memory's lists, last. Class icons is not Mail Memory's:
  -- the button wears it with the switch off, so the row is live either way;
  -- the heading stays live with it.
  Rows.Group(col, L["OPT_GROUP_CHARACTERS"])
  State.ClassIconsRow(col)

  -- What the switch governs here, grey with it, saying so: the order of the
  -- character list. (The expiring-mail warnings it governs are under
  -- Alerts, above; the marker is the Minimap tab's.)
  local block = Rows.Block(col, "OPT_MEMORY_WHY")
  S.memoryBlock = block

  -- Character order: the order the character list offers the characters
  -- in, the one being played always first (MM.CharactersInOrder). Grey
  -- with the switch: without Mail Memory the Inbox button opens no list
  -- (MM.HasOthers answers no) and Mail Memory's window does not open, so
  -- there is nothing for it to order.
  State.CharacterOrderRow(block)
  Rows.EndBlock(block)

  -- Hidden characters, last: who is left out of Mail Memory's lists, a
  -- dropdown to hide or show each (State.HiddenRow). Outside the block:
  -- hiding still acts with the switch off (the 7-day card, made from
  -- History, leaves the hidden out, MM.IsHidden reading the saved list
  -- whatever the switch), so its row stays live, the one way back.
  State.HiddenRow(col)
end

-- Alerts, on General between Memory and history and Characters, under one
-- heading: what tells you about mail.
-- Warn about first -- the one rule for both expiring-mail warnings, made
-- from Mail Memory and grey with it (its block). Then Sound on new mail,
-- chosen from Postbox's own, the game's and other addons' (State.ToneItems)
-- and heard from the button beside it, and under it Sound on a sale, the
-- same list and the game's loot coins. Then Minimap marker: a row whose
-- button opens the Minimap tab at the marker that follows Warn about too
-- (Pages.OpenMarker), live whatever greys here. Last, one row of two: Chat
-- line at login, the line in chat that follows Warn about (MailMemory.lua,
-- MM.Warns), read at the next login, and Flash on new mail, drawn on the
-- minimap icon. The pair stands outside Warn about's block, Flash needing
-- no Mail Memory: Chat line greys for Mail Memory off or Warn about Off
-- (State.Warnings), Flash with the minimap icon (State.Minimap), each
-- saying what turns it on. Then Progress line, the mailbox window's own
-- signal while All mail works. Neither the sound nor the flash needs Mail Memory, so the
-- heading stays live with it. The inspector shows their words alone, under
-- General's cards, as every General text.
function Pages.Alerts(col)
  Rows.Group(col, L["OPT_ALERTS_TAB"])
  -- The rest Mail Memory's switch governs: the expiring-mail warnings.
  local block = Rows.Block(col, "OPT_MEMORY_WHY")
  S.warnBlock = block

  -- Warn about: nothing, mail to be deleted, or that and mail to be sent
  -- back (its ids are the old warning's, so a saved choice carries over:
  -- MailboxUI.GetMemoryWarn). Its longest value fits its box in English,
  -- French, Spanish and Chinese; in German and Russian it is cut short, as
  -- any dropdown's is, and said whole on hover (Rows.Fit).
  local function Warned()
    State.Warnings()
    -- The marker, on the Minimap tab, and its look grey with Warn about too.
    State.MinimapRows()
    -- Character order's Warnings first is faint while there are no
    -- warnings, and an open character list takes the order it now has.
    State.CharacterOrder()
    local MM = ns.MailMemory
    if MM and type(MM.ReloadPicker) == "function" then MM.ReloadPicker() end
    local Icon = ns.MinimapButton
    if Icon and Icon.Refresh then Icon.Refresh() end
    Ctx.Repaint()
  end
  Rows.Dropdown(block, {
    title = L["OPT_WARN_TITLE"], text = L["OPT_WARN_DESC"] .. "\n\n" .. L["OPT_WARN_MORE"],
    items = {
      { id = "off",     name = L["OPT_ALERT_OFF"] },
      { id = "deleted", name = L["OPT_WARN_DELETED"] },
      { id = "any",     name = L["OPT_WARN_ANY"] },
    },
    get = function() return ns.MailboxUI.GetMemoryWarn and ns.MailboxUI.GetMemoryWarn() or "any" end,
    set = function(id)
      if ns.MailboxUI.SetMemoryWarn then ns.MailboxUI.SetMemoryWarn(id) end
      Warned()
    end,
  })
  Rows.EndBlock(block)

  local sound = Rows.Dropdown(col, {
    title = L["OPT_ALERT_SOUND_TITLE"], text = L["OPT_ALERT_SOUND_DESC"] .. "\n\n" .. L["OPT_SOUND_MORE"],
    items = State.ToneItems(),
    -- Off, Postbox's and the game's whole without a scroll (17 rows, the
    -- two headings counted), and room for four more; EllesmereUI's and
    -- other addons' sounds, as many as they have, scroll.
    maxListHeight = 21 * 20 + 8,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetAlertTone() or "off" end,
    set = function(id)
      if ns.MinimapButton then ns.MinimapButton.SetAlertTone(id) end
      State.Tone()
    end,
  })
  Rows.Play(sound)
  S.toneCell = sound
  S.refresh[#S.refresh + 1] = State.Tone

  -- Sound on a sale, under it (f88 S01): what plays when the auction house
  -- says one of your auctions sold, in place of the mail sound then
  -- (MinimapButton's MB.NotifySale). The same list and play button, and
  -- one more of the game's, the loot coins, its sound until chosen; unset,
  -- it reads Off while Sound on new mail is Off (MB.GetSaleTone), so the
  -- mail row's setter paints it again (State.Tone). Reset this tab finds
  -- it by its getter, as the mail row.
  local sale = Rows.Dropdown(col, {
    title = L["OPT_ALERT_SALE_TITLE"], text = L["OPT_ALERT_SALE_DESC"] .. "\n\n" .. L["OPT_ALERT_SALE_MORE"],
    items = State.ToneItems("sale"),
    maxListHeight = 21 * 20 + 8,
    get = function() return State.ToneOf("sale") end,
    set = function(id)
      if ns.MinimapButton and ns.MinimapButton.SetSaleTone then ns.MinimapButton.SetSaleTone(id) end
      State.Tone()
    end,
  })
  Rows.Play(sale, "sale")
  S.saleCell = sale

  -- Where the marker that follows Warn about is set: a row named as the
  -- marker's own row is on the Minimap tab, its button where a dropdown
  -- stands and as wide as one, which opens that tab at the marker's group
  -- (Pages.OpenMarker); its mark a return arrow after the words (the
  -- expiry marks' arrow, mirrored). Outside Warn about's block, so it stays live
  -- whatever greys here; in the options search as every row is.
  local tab = L["OPT_MINIMAP_HEADING"]
  local group = L["OPT_MINIMAP_GROUP_MARKER"]
  Rows.Button(col, {
    title = L["OPT_MINIMAP_EXPIRY_TITLE"], text = string.format(L["OPT_MARKER_OPEN_DESC"], tab, group),
    caption = L["OPT_MARKER_OPEN"], glyph = "expiry-back", glyphAfter = true, mirror = true, minWidth = DD_W,
    onClick = Pages.OpenMarker,
  })

  local pair = Rows.Pair(col, {
    title = L["OPT_WARN_CHAT_TITLE"], text = L["OPT_WARN_CHAT_DESC"],
    get = function() return ns.MailboxUI.GetOption("warnAtLogin") end,
    set = function(on) ns.MailboxUI.SetOption("warnAtLogin", on) end,
  }, {
    title = L["OPT_ALERT_FLASH_TITLE"], text = L["OPT_ALERT_FLASH_DESC"],
    get = function() return ns.MinimapButton and ns.MinimapButton.GetAlertFlash() end,
    set = function(on) if ns.MinimapButton then ns.MinimapButton.SetAlertFlash(on) end end,
    after = function()
      State.MinimapRows()
      Ctx.Repaint()
    end,
  })
  local chat = pair.pair[1]
  Rows.Why(chat, "OPT_MEMORY_WHY")
  Rows.Why(chat, "OPT_WARN_WHY")
  S.warnCells = { chat = chat }
  S.flashCell = pair.pair[2]
  Rows.Why(S.flashCell, "OPT_ALERT_FLASH_WHY")

  -- Progress line, last: the line under the mailbox window's title bar
  -- while All mail works (MailboxUI, UI.RunLineBegin), here since 2.1's
  -- alphas had it under Mail tab > Collecting, as it is a signal of the
  -- window's as the flash is the icon's. The same saved value (runLine),
  -- so nobody's choice moves; Reset this tab finds it here by its getter.
  -- Read at the start of each run; switched off mid-run, the line on
  -- screen goes at once.
  Rows.Check(col, {
    title = L["OPT_RUN_LINE_TITLE"], text = L["OPT_RUN_LINE_DESC"],
    get = function() return ns.MailboxUI.GetOption("runLine") end,
    set = function(on)
      ns.MailboxUI.SetOption("runLine", on)
      if not on and ns.MailboxUI.RunLineDrop then ns.MailboxUI.RunLineDrop(true) end
    end,
  })
end

-------------------------------------------------------------
-- Reset this tab: which settings are the tab's
--
-- The footer's narrowest reset puts back the settings on the tab the player
-- is looking at. Which saved values those are is written down nowhere: it
-- is read off the tab's own rows when the reset is answered, so a row added
-- next month is in it without anyone having to remember. A value is the
-- tab's when it moves what one of the tab's rows shows, found by asking the
-- rows with the profile set two ways for every value: everything at its
-- default but that one value, and everything as it is but that one value.
-- Either moving a row claims it -- the first finds an old key a getter
-- still carries over when the new one is unset, the second a value that
-- counts only beside another (a custom colour's hex beside its choice). A
-- table's entries are judged one by one: the minimap icon's settings share
-- one table, and its alert sound and its flash are General's rows, the
-- icon's own, its marker's on/off (Marker on the icon) and the marker's look
-- the Minimap tab's.
--
-- A look's own values are named for it: pb (the Postbox style, and the
-- creative styles drawn on it), eui (the EllesmereUI skin), modern (the
-- retired Postbox Modern), style (which look). Only the look being worn has
-- rows, so the tab the Style row stands on takes all of them: a look reset
-- there is not found wearing its old settings when it is next chosen.
--
-- The asking writes the profile directly, and it is put back exactly as it
-- was before anything is cleared: the clearing is MailboxUI's
-- (UI.ResetSettingKeys), with what the other resets keep kept. One run, on
-- the answer; a few hundred reads, and nothing on screen moves meanwhile.
-------------------------------------------------------------
local TabReset = {}
do
  local LOOK_FAMILIES = { "pb", "eui", "modern", "style" }
  -- What a row answered when it answered nothing, or failed to answer.
  local NONE, FAILED = {}, {}

  local function Copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = Copy(x) end
    return out
  end

  -- A look's own value: a family's name, then nothing or a capital.
  local function LookKey(key)
    if type(key) ~= "string" then return false end
    for i = 1, #LOOK_FAMILIES do
      local f = LOOK_FAMILIES[i]
      if key:sub(1, #f) == f then
        local after = key:sub(#f + 1, #f + 1)
        if after == "" or after:match("^%u$") then return true end
      end
    end
    return false
  end

  -- Every value the profile holds that a reset may clear, as { key } or
  -- { key, sub }: a table's entries one by one.
  local function UnitsOf(snap, keeps)
    local units = {}
    for key, value in pairs(snap) do
      if type(value) == "table" then
        for sub in pairs(value) do
          if not keeps(key, sub) then units[#units + 1] = { key, sub } end
        end
      elseif not keeps(key) then
        units[#units + 1] = { key }
      end
    end
    return units
  end

  -- The profile as `snap` has it, but with every unit cleared that `on`
  -- leaves out: `alone`, all but `only`; otherwise all but everything except
  -- `only`. What a row's getter wrote while it was asked (a default seeded,
  -- an old key carried over) goes first, so every reading starts on the
  -- same ground. A table is never taken away, only emptied: the store and
  -- the modules hold theirs.
  local function Put(profile, snap, units, keeps, alone, only)
    for key, value in pairs(profile) do
      local was = snap[key]
      if was == nil then
        if not keeps(key) then
          if type(value) == "table" then
            for inner in pairs(value) do value[inner] = nil end
          else
            profile[key] = nil
          end
        end
      elseif type(value) == "table" and type(was) == "table" then
        for inner in pairs(value) do
          if was[inner] == nil then value[inner] = nil end
        end
      end
    end
    for i = 1, #units do
      local unit = units[i]
      local on
      if alone then on = (unit == only) else on = (unit ~= only) end
      local key, sub = unit[1], unit[2]
      if sub == nil then
        if on then profile[key] = Copy(snap[key]) else profile[key] = nil end
      else
        local t = profile[key]
        if type(t) ~= "table" then
          t = {}
          profile[key] = t
        end
        if on then t[sub] = Copy(snap[key][sub]) else t[sub] = nil end
      end
    end
  end

  -- What each row shows now, into `out`.
  local function Read(gets, out)
    local UI = ns.MailboxUI
    if UI and type(UI.ForgetSettings) == "function" then UI.ForgetSettings() end
    for i = 1, #gets do
      local ok, v = pcall(gets[i])
      if not ok then v = FAILED elseif v == nil then v = NONE end
      out[i] = v
    end
  end

  local function Differs(a, b, n)
    for i = 1, n do
      if a[i] ~= b[i] then return true end
    end
    return false
  end

  local function Probe(profile, snap, units, keeps, gets, looks, owned)
    local n = #gets
    local base, full, now = {}, {}, {}
    Put(profile, snap, units, keeps, true, nil)
    Read(gets, base)
    Put(profile, snap, units, keeps, false, nil)
    Read(gets, full)
    for i = 1, #units do
      local unit = units[i]
      local mine = looks and LookKey(unit[1])
      if not mine and n > 0 then
        Put(profile, snap, units, keeps, true, unit)
        Read(gets, now)
        mine = Differs(now, base, n)
        if not mine then
          Put(profile, snap, units, keeps, false, unit)
          Read(gets, now)
          mine = Differs(now, full, n)
        end
      end
      if mine then owned[#owned + 1] = unit end
    end
  end

  -- The settings on tab `key`, as UI.ResetSettingKeys takes them, or nil
  -- where they cannot be worked out (nothing is then reset).
  function TabReset.Units(key)
    local UI, store = ns.MailboxUI, ns.Store
    local profile = store and store.Get and store.Get("profile")
    local range = S.tabCells[key]
    if type(profile) ~= "table" or not range or not (UI and type(UI.ResetKeeps) == "function") then
      return nil
    end
    local keeps = UI.ResetKeeps
    local gets, looks = {}, false
    for i = range[1], range[2] do
      local cell = S.cells[i]
      local kind = cell.kind
      if (kind == "check" or kind == "dropdown" or kind == "slider") and type(cell.get) == "function" then
        gets[#gets + 1] = cell.get
      end
      -- A value a row shows besides its choice (Bar says' words) is a
      -- setting of the tab's too.
      if type(cell.moreGet) == "function" then gets[#gets + 1] = cell.moreGet end
      -- And the settings the row opens elsewhere (the arrange mode's cards).
      if type(cell.moreGets) == "table" then
        for j = 1, #cell.moreGets do gets[#gets + 1] = cell.moreGets[j] end
      end
      -- And a switch of its own on the row (Rows.Side: Bar says' Count).
      if cell.side and type(cell.side.get) == "function" then gets[#gets + 1] = cell.side.get end
      if cell == S.styleCell then looks = true end
    end
    local snap = Copy(profile)
    local units = UnitsOf(snap, keeps)
    local owned = {}
    local ok, err = pcall(Probe, profile, snap, units, keeps, gets, looks, owned)
    -- Back as it was, whatever happened above.
    Put(profile, snap, units, keeps, false, nil)
    if type(UI.ForgetSettings) == "function" then UI.ForgetSettings() end
    if not ok then
      if ns.NoteError then ns.NoteError(err) end
      if type(geterrorhandler) == "function" then geterrorhandler()(err) end
      return nil
    end
    return owned
  end

  -- The tab's name, as its tab says it.
  function TabReset.Name(key)
    for i = 1, #TABS do
      if TABS[i].key == key then return L[TABS[i].caption] end
    end
    return key
  end
end

-------------------------------------------------------------
-- The footer
--
-- A band under the list and the inspector with three things on it, each
-- where it reads evenly: Reset to defaults at its left end, the one door
-- out to a bug report in its middle, What's new? at its right end. What
-- this build is stands under the band's right end, small and dim, outside
-- it: a fact about the build, not a control.
-------------------------------------------------------------
-- The band's width; Report a bug never nearer the item at either end than
-- MID_GAP; the band to the version, and the version to the panel's foot.
Footer.BAND_W = PANEL_W - 2 * EDGE
Footer.MID_GAP, Footer.VERSION_GAP, Footer.VERSION_FOOT = 16, 3, 7
-- The room added between Reset's and Report a bug's marks and their words:
-- the marks stay where they stood, the words (and Reset's caret) one on.
Footer.ICON_GAP = 1

-- One of the theme's glyphs, white like the band's text beside it, or nil
-- where the theme has none: the band then reads as words alone.
function Footer.Glyph(parent, name, size)
  local T = ns.Theme
  local glyph = T and type(T.Glyph) == "function" and T.Glyph(parent, name, size, "ARTWORK") or nil
  if glyph then T.SetColor(glyph, "textPrimary") end
  return glyph
end

-- The footer's tooltips, one rule for all: each stands right over what it
-- is for, as a tooltip over a control stands elsewhere in the panel (the
-- 7-day card's, ANCHOR_TOP), not beside the panel, and lined up as the
-- control is on the band: Reset at its left end has its tooltip's left
-- edge on its own, as its menu does under it; Report a bug in the middle
-- has it centred over its mark and words. Over the band, so never over the
-- menu Reset opens under itself. `x`: where along `owner` the tooltip is
-- centred (Report a bug's words on the band), else it starts at `owner`'s
-- left edge.
function Footer.Tip(owner, title, text, x)
  local T = ns.Theme
  local tip = T.TipBegin(owner, "ANCHOR_NONE")
  T.TipTitle(title or "")
  T.TipLine(text)
  tip:ClearAllPoints()
  if x then
    tip:SetPoint("BOTTOM", owner, "TOPLEFT", x, 0)
  else
    tip:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 0)
  end
  tip:Show()
end

-- A Reset menu row's tooltip: beside the menu, level with the row, so it
-- covers neither the menu nor the footer it opened from.
function Footer.RowTip(row, title, text)
  local T = ns.Theme
  local tip = T.TipBegin(row, "ANCHOR_NONE")
  T.TipTitle(title or "")
  T.TipLine(text)
  tip:ClearAllPoints()
  tip:SetPoint("TOPLEFT", row, "TOPRIGHT", Footer.ROW_TIP_X, 0)
  tip:Show()
end
-- The row's right edge to the menu card's (its padding), and a little air.
Footer.ROW_TIP_X = 4 + 4

function Footer.Build(frame, above)
  local T = ns.Theme
  local statusBand = CreateFrame("Button", nil, frame, "BackdropTemplate")
  statusBand:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -BODY_GAP)
  statusBand:SetPoint("RIGHT", frame, "RIGHT", -EDGE, 0)
  statusBand:SetHeight(BAND_H)
  T.ApplyBand(statusBand)

  -- Quiet until pointed at, in the quiet text colour and its mark with it,
  -- at full strength: a colour of the band's own, never a dimmed one.
  local statusText = T.CreateText(statusBand, "secondary")
  statusText:SetJustifyH("LEFT")
  statusText:SetWordWrap(false)
  -- Says what the click does. The band has always opened the bug report;
  -- nothing on it ever said so.
  statusText:SetText(L["OPT_REPORT_BUG"])
  -- Its mark before it, at 16, centred where the 12-unit mark was, the
  -- words Footer.ICON_GAP further on (Footer.Fit's bugMark and bugGap).
  local bugArt = ArtHolder(statusBand)
  local bug = Footer.Glyph(bugArt, "bug", 16)
  if bug then
    bug:SetPoint("CENTER", statusText, "LEFT", -11 - Footer.ICON_GAP, 0)
    T.SetColor(bug, "textSecondary")
  end

  -- What's new? (Core/WhatsNew.lua), at the band's right end, as quiet as
  -- Report a bug: a button of its own laid over the band, as Reset to
  -- defaults is, so a click on it is never also the bug report's.
  local news = CreateFrame("Button", nil, statusBand)
  news:SetFrameLevel(statusBand:GetFrameLevel() + 2)
  news:SetPoint("TOPRIGHT", statusBand, "TOPRIGHT", -8, 0)
  news:SetPoint("BOTTOMRIGHT", statusBand, "BOTTOMRIGHT", -8, 0)
  local newsText = T.CreateText(news, "secondary")
  newsText:SetPoint("RIGHT", news, "RIGHT", 0, 0)
  newsText:SetJustifyH("RIGHT")
  newsText:SetWordWrap(false)
  newsText:SetText(L["WHATSNEW_TITLE"])
  news:SetScript("OnClick", function()
    local News = ns.WhatsNew
    if News and type(News.Toggle) == "function" then News.Toggle(frame, true) end
  end)
  news:SetScript("OnEnter", function() T.SetColor(newsText, "textPrimary") end)
  news:SetScript("OnLeave", function() T.SetColor(newsText, "textSecondary") end)
  -- While this release's What's new is unread (Core/WhatsNew.lua, section
  -- 5): the Mail tab's dot, raised at the words' top right as it stands at
  -- the cog's, its middle 3 units past the caption's box and a unit under
  -- its top. A string of its own beside the caption: the caption, the
  -- button and Footer.Fit's measure are what they were, so nothing in the
  -- footer moves, and the dot's ink keeps inside the 8 units the band
  -- leaves after the words (" " and the dot after them, as the Mail tab
  -- has it, would need them all and more at a large font). It never takes
  -- the pointer. Theme.PaintNewsDot shows, tints or hides it
  -- (Panel.PaintNews).
  local newsDot = T.CreateText(news, "secondary")
  newsDot:SetPoint("CENTER", newsText, "TOPRIGHT", 3, -1)
  newsDot:SetWordWrap(false)
  newsDot:SetText("\226\128\162")
  newsDot:Hide()

  -- The version, under the band's right end in the game's smallest face (in
  -- the host's where it has one), quiet: the disabled grey, at full
  -- strength. Only words: What's new? above it is the door. It stands on
  -- the window itself, so it has a plate of its own where the window cannot
  -- carry it (Theme.OnWindow). The packager stamps the release TAG into the
  -- TOC, which already carries its own "v" -- do not add another.
  local versionText = T.CreateText(frame, "secondary")
  local tiny = _G.GameFontWhiteTiny
  if tiny then versionText:SetFontObject(T.HostFont(tiny)) end
  T.SetColor(versionText, "textDisabled")
  versionText:SetPoint("TOPRIGHT", statusBand, "BOTTOMRIGHT", -8, -Footer.VERSION_GAP)
  versionText:SetJustifyH("RIGHT")
  versionText:SetWordWrap(false)
  versionText:SetText(tostring(ns.VERSION or ""))
  if T.OnWindow then T.OnWindow(versionText, "solid") end

  S.footer = {
    band = statusBand, bugText = statusText, bugMark = bug and 17 or 0, bugGap = bug and Footer.ICON_GAP or 0,
    news = news, newsText = newsText, newsDot = newsDot, version = versionText,
    -- For a skin that inks the footer's words its own way.
    bugGlyph = bug,
  }
  statusBand.__pbFooter = S.footer

  -- Reset to defaults, at the band's left end across from What's new?: the
  -- one control here that undoes the player's own choices, so it is quiet
  -- until pointed at. A button of its own laid over the band, so a click on
  -- it is never also a click on the bug report.
  --
  -- A click opens a small menu of the three resets, narrowest first: the
  -- settings on the tab the panel is showing (TabReset), every setting, or
  -- everything Postbox keeps but the list of the player's characters. Each
  -- says in its tooltip what it clears and what it keeps, and choosing one
  -- asks that reset's own question, which says it in full; nothing changes
  -- until it is answered. Cancel and Escape change nothing, and Enter answers
  -- no question (no enterClicksFirstButton). The tab is the one the menu was
  -- opened on and names, whichever tab the panel has moved to by the answer.
  do
    local POPUP_RESET_TAB = "POSTBOX_RESET_TAB"
    local POPUP_RESET = "POSTBOX_RESET_SETTINGS"
    local POPUP_RESET_ALL = "POSTBOX_RESET_EVERYTHING"

    -- Either reset ends here: the panel re-reads its controls, and the
    -- style -- the one setting that waits for a reload -- makes the offer a
    -- style change makes. Nothing else needs one: everything a reset
    -- touches is put back on screen as it happens (MailboxUI, the resets).
    local function AfterReset(styleChanged)
      -- Everything can clear the recipients: General's tile counts
      -- them again.
      S.sendText = nil
      Panel.RefreshControls()
      -- Beside its window again, wherever the reset put that.
      Place.Settle()
      if styleChanged then OfferStyleReload() end
    end

    -- No reset runs while Postbox is collecting or sending (MailboxUI,
    -- UI.ResetBlockedBy): true, and a line in chat saying what to wait for.
    -- Asked at the footer's click, at the menu's pick and again at every
    -- answer, since a run can start while a question stands.
    local function Busy()
      local UI = ns.MailboxUI
      local by = UI and type(UI.ResetBlockedBy) == "function" and UI.ResetBlockedBy() or nil
      if not by then return false end
      ns.Print(L[by == "send" and "MSG_RESET_WAIT_SEND" or "MSG_RESET_WAIT_COLLECT"])
      return true
    end

    local function ResetSettingsNow()
      local UI = ns.MailboxUI
      if Busy() or not (UI and type(UI.ResetSettings) == "function") then return end
      local styleChanged, refused = UI.ResetSettings()
      if not refused then AfterReset(styleChanged) end
    end

    local function ResetTabNow()
      local UI = ns.MailboxUI
      if Busy() or not (UI and type(UI.ResetSettingKeys) == "function") then return end
      local units = TabReset.Units(S.resetTab)
      if not units then return end
      local styleChanged, refused = UI.ResetSettingKeys(units)
      if not refused then AfterReset(styleChanged) end
    end

    local function ResetEverythingNow()
      local UI = ns.MailboxUI
      if Busy() or not (UI and type(UI.ResetEverything) == "function") then return end
      local styleChanged, refused = UI.ResetEverything()
      if refused then return end
      AfterReset(styleChanged)
      ns.Print(L["MSG_RESET_ALL_DONE"])
    end

    -- One question per reset, its answer the reset or nothing.
    local function Question(onAccept)
      return {
        text = "%s",
        button1 = L["BTN_RESET"],
        button2 = L["COD_CONFIRM_CANCEL"],
        OnAccept = onAccept,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        showAlert = true,
        -- Its text says what goes and what stays: the popup's wider width.
        wideText = true,
      }
    end

    -- Registered on first use, like the reload offer. No popup, no reset:
    -- this never happens without the question being asked.
    local function EnsureResetDialogs()
      if type(StaticPopupDialogs) ~= "table" or type(StaticPopup_Show) ~= "function" then
        return false
      end
      if not StaticPopupDialogs[POPUP_RESET_TAB] then StaticPopupDialogs[POPUP_RESET_TAB] = Question(ResetTabNow) end
      if not StaticPopupDialogs[POPUP_RESET] then StaticPopupDialogs[POPUP_RESET] = Question(ResetSettingsNow) end
      if not StaticPopupDialogs[POPUP_RESET_ALL] then StaticPopupDialogs[POPUP_RESET_ALL] = Question(ResetEverythingNow) end
      return true
    end

    -- A pick from the menu: its own question, with what it says filled in.
    local function Ask(id)
      if Busy() or not EnsureResetDialogs() then return end
      if id == "tab" then
        S.resetTab = S.tab
        ns.Theme.LiftPopup(StaticPopup_Show(POPUP_RESET_TAB, L("OPTX_RESET_TAB_CONFIRM", TabReset.Name(S.tab))))
      elseif id == "settings" then
        ns.Theme.LiftPopup(StaticPopup_Show(POPUP_RESET, L["MSG_RESET_SETTINGS_CONFIRM"]))
      elseif id == "everything" then
        ns.Theme.LiftPopup(StaticPopup_Show(POPUP_RESET_ALL, L["MSG_RESET_ALL_CONFIRM"]))
      end
    end

    local reset = CreateFrame("Button", nil, statusBand)
    reset:SetPoint("TOPLEFT", statusBand, "TOPLEFT", 4, 0)
    reset:SetPoint("BOTTOMLEFT", statusBand, "BOTTOMLEFT", 4, 0)
    reset:SetFrameLevel(statusBand:GetFrameLevel() + 2)
    -- Its arrow before it (at 16, centred where the 12-unit arrow was, so
    -- the words keep their place) and a caret after: a choice opens from
    -- here.
    local arrow = Footer.Glyph(reset, "reset-16", 16)
    local caret = Footer.Glyph(reset, "caret", 6)
    local resetText = ns.Theme.CreateText(reset, "bodySmall")
    local textX = arrow and 21 + Footer.ICON_GAP or 4
    resetText:SetPoint("LEFT", reset, "LEFT", textX, 0)
    resetText:SetWordWrap(false)
    resetText:SetText(L["OPT_RESET_DEFAULTS"])
    S.footer.reset, S.footer.resetText, S.footer.resetCaret = reset, resetText, caret
    S.footer.resetArrow = arrow
    if arrow then arrow:SetPoint("CENTER", reset, "LEFT", 10, 0) end
    if caret then
      caret:SetPoint("CENTER", resetText, "RIGHT", 9, 0)
      -- Pointing down, the way the menu opens, and still: the art drawn
      -- the other way up (its crop's top and bottom swapped, the drawing a
      -- turned caret lands on), so it is as sharp as drawn.
      local g = caret.__pbSpec
      if g then caret:SetTexCoord(g.l, g.r, g.b, g.t) end
    end
    -- At rest the band's quiet text colour, as Report a bug and What's new?
    -- are, at full strength; the text colour when pointed at, and while its
    -- menu is open.
    local menu
    local function Quiet(on)
      if on and menu and menu:IsShown() then on = false end
      local token = on and "textSecondary" or "textPrimary"
      ns.Theme.SetColor(resetText, token)
      if arrow then ns.Theme.SetColor(arrow, token) end
      if caret then ns.Theme.SetColor(caret, token) end
    end
    Quiet(true)
    -- As wide as what it says, re-measured on every open (Footer.Fit): a
    -- host skin can re-font it after the panel is built.
    S.footer.FitReset = function()
      local width = math.ceil(resetText:GetStringWidth() or 0) + textX + (caret and 18 or 4)
      reset:SetWidth(width)
      return width
    end

    -- The menu's three, each with a tooltip of what it clears and keeps:
    -- the tab's names the tab the panel shows.
    local RESETS = {
      { id = "tab", name = L["OPTX_RESET_TAB"] },
      { id = "settings", name = L["BTN_RESET_SETTINGS"] },
      { id = "everything", name = L["BTN_RESET_EVERYTHING"] },
    }
    local function ResetTip(row, item)
      local text
      if item.id == "tab" then
        text = L("OPT_RESET_TAB_TIP", TabReset.Name(S.tab))
      elseif item.id == "settings" then
        text = L["OPT_RESET_SETTINGS_TIP"]
      else
        text = L["OPT_RESET_EVERYTHING_TIP"]
      end
      Footer.RowTip(row, item.name, text)
    end
    local function ResetUntip() GameTooltip:Hide() end

    reset:SetScript("OnClick", function(self)
      GameTooltip:Hide()
      if not menu then
        local Drop = ns.Core.UI.Dropdown
        if not (Drop and type(Drop.Menu) == "function") then return end
        -- The menu opens under the button (over it only at the foot of
        -- the screen), the way the caret points; the button holds its lit
        -- look while the menu is open (Quiet), and nothing turns.
        menu = Drop.Menu(self, RESETS, {
          onPick = Ask,
          onEnter = ResetTip,
          onLeave = ResetUntip,
          onOpen = function() Quiet(false) end,
          -- However it closed: quiet again unless the pointer is on it.
          onClose = function() Quiet(not reset:IsMouseOver()) end,
          minWidth = math.max(120, self:GetWidth() or 0),
        })
      end
      if not menu:IsShown() and Busy() then return end
      menu:Toggle()
      Quiet(false)
    end)
    reset:SetScript("OnEnter", function(self)
      Quiet(false)
      if menu and menu:IsShown() then return end
      Footer.Tip(self, L["OPT_RESET_DEFAULTS"], L["OPT_RESET_DEFAULTS_DESC"])
    end)
    reset:SetScript("OnLeave", function()
      Quiet(true)
      GameTooltip:Hide()
    end)
  end

  -- The bug-report window (BugReport, above), built on first use. The
  -- panel's refresh repaints its recording switch, and after a reset takes
  -- the record down with the cleared choice.
  local function ToggleBugReport() BugReport.Toggle(frame) end
  S.refresh[#S.refresh + 1] = BugReport.Sync
  -- /postbox debug reaches this without the panel being open.
  Panel._toggleBugReport = ToggleBugReport

  statusBand:SetScript("OnClick", ToggleBugReport)
  statusBand:SetScript("OnEnter", function(self)
    T.SetColor(statusText, "textPrimary")
    if bug then T.SetColor(bug, "textPrimary") end
    -- Over its mark and words, wherever along the band the pointer is.
    local f = S.footer
    local x = f.bugX and (f.bugX + (TextW(statusText) - (f.bugMark > 0 and (f.bugGap + 19) or 0)) / 2)
      or (self:GetWidth() or 0) / 2
    Footer.Tip(self, L["OPT_BUG_TIP_TITLE"], L["OPT_BUG_TIP_DESC"], x)
  end)
  statusBand:SetScript("OnLeave", function()
    T.SetColor(statusText, "textSecondary")
    if bug then T.SetColor(bug, "textSecondary") end
    GameTooltip:Hide()
  end)
end

-- The dot at What's new?'s top right (Footer.Build), shown while this release's
-- news is unread, in the face the caption wears now (a skin may have set
-- the caption's font on the string itself). From the fit, the accent's
-- repaints and What's new's opening (Core/WhatsNew.lua), which takes it
-- down at once.
function Panel.PaintNews()
  local f = S.footer
  local dot = f and f.newsDot
  if not dot then return end
  local T = ns.Theme
  if T and T.PaintNewsDot then T.PaintNewsDot(dot) end
  if not dot:IsShown() then return end
  -- Only when the caption's face really differs: the dot is made on the
  -- caption's own font object, and a face set on the string itself would
  -- take it off that object and keep the shadow of that moment (a shadow
  -- in the Light mode, where no other text there has one).
  local face, size, flags = f.newsText:GetFont()
  local dface, dsize, dflags = dot:GetFont()
  if face and (face ~= dface or size ~= dsize or flags ~= dflags) then dot:SetFont(face, size, flags) end
end

-- Measured on every open, after the skins have had their say about fonts,
-- and in whatever language the client speaks. The ends are held: Reset to
-- defaults 4 in from the band's left, What's new? 8 in from its right (a
-- skin that moves either says where in `resetX` / `newsX`).
-- Report a bug, its mark and its words as one, stands in the band's middle;
-- only where that would bring it nearer either end's item than MID_GAP (a
-- long translation) does it move, to the middle of the room between them.
-- The panel's foot is as tall as the version under the band needs.
function Footer.Fit()
  local f = S.footer
  if not f then return end
  local resetR = (f.resetX or 4) + f.FitReset()
  local newsW = math.max(1, math.ceil(TextW(f.newsText)))
  f.news:SetWidth(newsW)
  Panel.PaintNews()
  local newsL = Footer.BAND_W - (f.newsX or 8) - newsW
  -- Centred as the mark and words were before the gap after the mark, so
  -- the mark keeps its place; the gap counts toward the room it needs.
  local mark, gap = f.bugMark, f.bugGap or 0
  local unit = mark + gap + math.ceil(TextW(f.bugText))
  local x = (Footer.BAND_W - unit + gap) / 2
  if x < resetR + Footer.MID_GAP or x + unit > newsL - Footer.MID_GAP then
    x = resetR + (newsL - resetR - unit + gap) / 2
  end
  x = math.floor(x + 0.5)
  f.bugText:ClearAllPoints()
  f.bugText:SetPoint("LEFT", f.band, "LEFT", x + mark + gap, 0)
  -- Where its words start along the band: its tooltip centres over them.
  f.bugX = x + mark + gap
  S.footH = math.max(FOOT_BOTTOM,
    Footer.VERSION_GAP + math.ceil(f.version:GetStringHeight() or 0) + Footer.VERSION_FOOT)
end

-------------------------------------------------------------
-- Find a setting
--
-- A minimal search box -- a magnifier and muted words on a hairline, with
-- the house's clear button (Find.Build) -- at the left of the title
-- bar, where the Postbox window keeps its cog and arrange key, so it costs
-- the panel no height: level with the title, whatever bar the look draws,
-- and never nearer the title than GAP. Where the title leaves it less than
-- its width, it narrows to the room, its placeholder fitted (Theme.FitText);
-- where the room is under MIN_W, the box gives way and stands hidden for
-- that open. It sits left of the title, so the close button at the right
-- end is never near it.
--
-- What it finds: every row the tabs built, as built -- a row this client or
-- this look does not offer was never built or stands hidden, and is not
-- listed -- by its name and its group's; a dropdown's choices by their names too, listed as the row
-- with the choice beside its name; Test mail's switch on the Preview's
-- heading; and what lives only on Arrange's cards (Core/Arrange.lua): each
-- column of the mail rows with its own choices and its card's switches,
-- Quality by the name on the Subject's card, Row size, and the blocks under
-- the list, each listed "In Arrange" with its card. Matched as the mail
-- search matches (Helpers.Lower, a plain find, any length, one letter
-- included), in the client's language: a name beginning with the query
-- first, then the rest in the order the tabs show them.
--
-- The index is made from the rows the first time the box is used after an
-- open (or after anything that may change which rows stand: a reset, a
-- setting read again), and kept while the panel is open; a keystroke folds
-- the query and runs one find per index line, and writes its lines from
-- strings the index already holds.
--
-- A pick: an options row brings its tab forward and marks the row, the
-- hover's wash with accent edges round it, whole for a moment and then
-- eased out (one AnimationGroup on the mark, Find.Mark), the mark the
-- row's own whatever the pointer does, and the inspector saying what it
-- does as under the pointer. Until the mark has gone, or the pointer moves, the
-- pick holds the panel as an open dropdown does (Rows.Held): the list
-- hiding from under a still pointer must not hand the wash and the
-- inspector to whatever row it uncovers. Choosing again restarts the mark
-- on the new row; a tab chosen by hand, or the panel closing, stops it.
-- An Arrange setting starts arranging through the options' own Arrange
-- button (Panel.Arrange: the panel steps aside, one side panel at a time)
-- on its card; where arranging cannot start, the pick marks that button.
-- The last picks, and what each led to, are kept for /postbox debug
-- (Find.Note, Find.ReportLines).
--
-- The list hangs under the box on the house's popup card, the dropdowns'
-- own (Theme.ApplyCard, opaque at any opacity): a line a match, its name
-- and, muted at the right, its tab and group. One line at a time wears the
-- chosen-row mark, the one Enter takes: the first as the words change,
-- then the one the pointer is on or the arrow keys move to (Down and Up,
-- round from the last line to the first and back). The keyboard is the
-- box's own while it has it: typing, the arrows, Enter, and Escape, which
-- empties the box and then lets the keyboard go. A press outside the box
-- and the list closes them, heard as GLOBAL_MOUSE_DOWN only while the box
-- has the keyboard.
-------------------------------------------------------------
do
  local FIND = {
    -- As the options drawing has it (design round 6): 10 in from the
    -- panel's left edge, 150 wide and 18 tall on its hairline.
    X = 10,
    W = 150, H = 18, MIN_W = 80,
    -- The magnifier (its Theme.GLYPHS master and height: the 14-unit one, a
    -- tad smaller than the 16 it was, from the line's start); the words
    -- stand where they stood beside a WORDS_FOR-unit magnifier, GLYPH_GAP
    -- after it (18 in at one pixel a unit, as they stood beside the 16);
    -- the clear button's room at the right end, and the hairline's chrome
    -- at rest and lit.
    GLYPH_NAME = "search-14", GLYPH = 14, WORDS_FOR = 12, GLYPH_GAP = 6, CLEAR_W = 14,
    LINE_A = 0.22, LINE_HOT = 0.45,
    -- The chosen line's wash (the accent) and bar, as the mail rows' are.
    CHOSEN_A = 0.14, BAR_W = 2,
    GAP = 8,        -- the least room between the box and the title's first letter
    LIST_W = 340, LINE_H = 22, LINES = 10, PAD = 4, TEXT_X = 8, WHERE_GAP = 12,
    -- A picked row's mark: whole for MARK_HOLD seconds, long enough to find
    -- by eye, then eased out over MARK_FADE (Find.Mark).
    MARK_HOLD = 1.2, MARK_FADE = 0.6,
    -- How far the pointer moves, in screen pixels, before the row under it
    -- answers again while a pick holds the panel (Find.Moved).
    STILL = 2,
    -- The last picks kept for /postbox debug (Find.Note), in a ring of
    -- tables made once each and written over.
    TRACE = 12,
  }
  Find.FIND = FIND
  local DOT = " \194\183 "
  local find, format = string.find, string.format
  -- The matches on screen, reused; `gen` counts queries, so a line is taken
  -- once a query (e.hit).
  local hits, gen = {}, 0

  local function Fold(text)
    return ns.Helpers.Lower(text or "")
  end

  -- Whether `cell` stands on `page` as built: every frame up to the page
  -- shown.
  local function Offered(cell, page)
    local f = cell
    while f and f ~= page do
      if not f:IsShown() then return false end
      f = f:GetParent()
    end
    return f == page
  end

  -- A line of the index, into `list`. `lead`: what a name beginning with
  -- the query is looked for in (the name, folded; a choice's own name for a
  -- choice).
  local function Add(list, name, where, hay, e, lead)
    e.name, e.where, e.hay, e.lead = name, where, hay, lead or Fold(name)
    list[#list + 1] = e
    return e
  end

  -- `from`'s lines onto the index.
  local function Append(list, from)
    for i = 1, #from do list[#list + 1] = from[i] end
  end

  -- A row's name: its caption, or its inspector title where it shows none.
  local function NameOf(cell)
    local name = cell.nameText
    if not name or name == "" then name = cell.entry and cell.entry.title or "" end
    return name
  end

  -- A choice's line: its row's name with the choice beside it.
  local function Choice(name, choice)
    return format(L["OPT_FIND_CHOICE"], name, choice)
  end

  -- What lives only on Arrange's cards: each column of the mail rows, its
  -- own choices and its card's switches, Quality by the name, Row size and
  -- the blocks under the list. Read from Arrange's own tables, as it lists
  -- them; a setting this client does not offer is not in them.
  -- Every line's words are the client's own and the panel's, the same for
  -- the session, so each row's lines, and each Arrange card's, are made the
  -- first time and kept on it (a row's again only if its name moved); an
  -- index is those lines gathered, in order, from what stands now.
  local arrange = { cols = {}, blocks = {} }

  -- A column's lines: its card, its own choices, its card's switches and
  -- (the Subject's) Quality by the name.
  local function ColumnLines(AR, UI, id, spec)
    local lines = arrange.cols[id]
    if lines then return lines end
    lines = {}
    local inArrange = L["OPT_FIND_IN_ARRANGE"]
    -- `hay`: a choice's own name, which is all a choice is found by.
    local function Put(name, where, row, hay)
      return Add(lines, name, where, hay or Fold(name), { arrange = "column", id = id, row = row }, hay)
    end
    local title = L[spec.title]
    local where = inArrange .. DOT .. title
    -- A choice's line: what finds its answer on the card (Find.ArrangeMark),
    -- the answer's id and its words.
    local function PutChoice(name, choice, row)
      local c = Put(Choice(name, choice.name), where, row, Fold(choice.name))
      c.pick, c.label = choice.id, choice.name
      return c
    end
    local card = Put(title, inArrange)
    if spec.choice and spec.choice ~= "age" and type(AR.Choices) == "function" then
      local choices = AR.Choices(spec.choice)
      for k = 1, #choices do PutChoice(title, choices[k], card) end
      if spec.choice == "gold" and type(AR.GoldLooks) == "function" then
        local looks = AR.GoldLooks()
        for k = 1, looks and #looks or 0 do PutChoice(title, looks[k], card) end
      end
    end
    for k = 1, #(AR.TOGGLES or {}) do
      local t = AR.TOGGLES[k]
      if t.card == id then Put(L[t.title], where).toggle = k end
    end
    if spec.fixed and not ns.IsForever and UI.GetQualityName and UI.SetQualityName then
      local name = L["OPT_QUALITY_NAME_TITLE"]
      local q = Put(name, where)
      q.span = {}
      for _, pair in ipairs({ { "before", "OPT_QUALITY_NAME_BEFORE" }, { "after", "OPT_QUALITY_NAME_AFTER" }, { "off", "OPT_QUALITY_OFF" } }) do
        local c = PutChoice(name, { id = pair[1], name = L[pair[2]] }, q)
        q.span[#q.span + 1] = c
      end
    end
    -- The Icon card's AH Sold icon (Arrange, AR.SoldIcon): its two answers.
    if id == "icon" and type(AR.SoldIcon) == "function" then
      local name = L["OPT_SOLD_ICON_TITLE"]
      local q = Put(name, where)
      q.span = {}
      for _, pair in ipairs({ { "item", "COL_ICON" }, { "coin", "OPT_ROW_GOLD" } }) do
        local c = PutChoice(name, { id = pair[1], name = L[pair[2]] }, q)
        q.span[#q.span + 1] = c
      end
    end
    arrange.cols[id] = lines
    return lines
  end

  -- What lives only on Arrange's cards, read from Arrange's own tables as it
  -- lists them (a setting this client does not offer is not in them): each
  -- column of the mail rows in their order, Row size on the overview, and
  -- the blocks under the list in their order, each its own card.
  local function ArrangeLines(list)
    local AR, UI = ns.Arrange, ns.MailboxUI
    if not (AR and AR.COLUMNS and UI) then return end
    local layout = type(AR.Layout) == "function" and AR.Layout() or nil
    if type(layout) == "table" then
      for i = 1, #layout do
        local id = layout[i].id
        local spec = AR.COLUMNS[id]
        if spec then Append(list, ColumnLines(AR, UI, id, spec)) end
      end
    end
    local size = arrange.size
    if not size then
      size = {}
      local name, inArrange = L["ARRANGE_ROW_SIZE"], L["OPT_FIND_IN_ARRANGE"]
      local card = Add(size, name, inArrange, Fold(name), { arrange = "overview", span = {} })
      for _, pair in ipairs({ { "one", "ARRANGE_ROW_SIZE_LINE" }, { "larger", "ARRANGE_ROW_SIZE_LARGER" } }) do
        local words = L[pair[2]]
        local hay = Fold(words)
        local c = Add(size, Choice(name, words), inArrange, hay,
          { arrange = "overview", row = card, pick = pair[1], label = words }, hay)
        card.span[#card.span + 1] = c
      end
      arrange.size = size
    end
    Append(list, size)
    local order = type(UI.GetStackOrder) == "function" and UI.GetStackOrder() or nil
    if type(order) ~= "table" then order = Find.STACK end
    for i = 1, #order do
      local id = order[i]
      local line = arrange.blocks[id]
      if line == nil then
        local name = (id == "band" and L["ARRANGE_BLOCK_TOTALS"]) or (id == "grid" and L["ARRANGE_BLOCK_GRID"])
          or (id == "all" and ns.CATEGORY_LABELS and ns.CATEGORY_LABELS.all) or nil
        line = false
        if name then
          local one = {}
          Add(one, name, L["OPT_FIND_IN_ARRANGE"] .. DOT .. L["ARRANGE_UNDER_LIST"], Fold(name), { arrange = "block", id = id })
          line = one[1]
        end
        arrange.blocks[id] = line
      end
      if line then list[#list + 1] = line end
    end
  end
  Find.STACK = { "band", "all", "grid" }

  -- A row's lines: the row, each of its dropdown's choices, and the switch
  -- beside it (Rows.Side).
  local function RowLines(cell, key, tabName, name)
    local lines = {}
    local kind = cell.kind
    local group = cell.groupName
    local where = group and (tabName .. DOT .. group) or tabName
    local title = cell.entry and cell.entry.title
    local hay = Fold(name) .. "\001" .. Fold(group)
    if title and title ~= name then hay = hay .. "\001" .. Fold(title) end
    local row = Add(lines, name, where, hay, { cell = cell, tab = key })
    local items = (kind == "dropdown") and cell.items or nil
    for k = 1, items and #items or 0 do
      local item = items[k]
      if not item.heading and item.name and item.name ~= "" then
        local hayC = Fold(item.name)
        Add(lines, Choice(name, item.name), where, hayC, { cell = cell, tab = key, row = row }, hayC)
      end
    end
    local side = cell.side
    if side and side.nameText then
      Add(lines, side.nameText, where, Fold(side.nameText), { cell = cell, tab = key })
    end
    cell.findLines, cell.findName, cell.findItems = lines, name, cell.items
    return lines
  end

  -- The index: every row as the tabs built it and as it stands now, then
  -- Test mail's switch and Arrange's settings. Gathered once an open, the
  -- first time it is needed, into one list kept for the session.
  function Find.Index()
    if S.findIndex then return S.findIndex end
    local list = S.findLines
    if not list then
      list = {}
      S.findLines = list
    end
    for i = #list, 1, -1 do list[i] = nil end
    for t = 1, #TABS do
      local key = TABS[t].key
      local page, range = S.pages[key], S.tabCells[key]
      for i = range and range[1] or 1, range and range[2] or 0 do
        local cell = S.cells[i]
        local kind = cell.kind
        -- Every row is built and listed, a grey one too. A row hidden for
        -- now would be listed only where it names the row that brings it
        -- back (`findVia`), and a pick would lead there (Find.Pick).
        if kind ~= "note" and (Offered(cell, page) or (cell.findVia and Offered(cell.findVia, page))) then
          -- Made again where the row's name or its list of choices has
          -- changed: a select whose list is swapped (State.Postbox's
          -- background colours by Mode, State.Tone's sounds) is handed a
          -- new list, never one changed in place.
          local name = NameOf(cell)
          local lines = cell.findLines
          if not lines or cell.findName ~= name or cell.findItems ~= cell.items then
            lines = RowLines(cell, key, L[TABS[t].caption], name)
          end
          Append(list, lines)
        end
      end
      -- Test mail's switch, on the Mail tab's Preview heading.
      if key == "mail" then
        local test = S.findTest
        if not test then
          local one, name = {}, L["ARRANGE_PREVIEW"]
          Add(one, name, L[TABS[t].caption] .. DOT .. L["OPT_DRAWING_PREVIEW"], Fold(name), { tab = key, head = true })
          test = one[1]
          S.findTest = test
        end
        list[#list + 1] = test
      end
    end
    ArrangeLines(list)
    S.findIndex = list
    return list
  end

  -- `e` matches the folded query `q` in pass `pass`: a setting's name
  -- beginning with it, then a choice's, then either holding it anywhere.
  -- Once a query, and a choice only where its row has not matched itself
  -- (the row stands for both).
  local function Take(e, q, pass)
    if e.hit == gen then return false end
    local row = e.row
    if row and row.hit == gen then return false end
    if pass < 3 and ((pass == 1) == (row ~= nil)) then return false end
    local at = find(pass < 3 and e.lead or e.hay, q, 1, true)
    if not at or (pass < 3 and at ~= 1) then return false end
    e.hit = gen
    return true
  end

  -- The pointer on a line chooses it, as the arrow keys do: one chosen line
  -- at a time, and it stays chosen when the pointer leaves. The line under
  -- the pointer is kept (S.findOver) from its own enter and leave, so a
  -- press on it is known to be on the list whatever the list's own
  -- IsMouseOver answers (Press, Lost).
  local function LineEnter(self)
    S.findOver = self
    Find.Select(self.slot)
  end

  local function LineLeave(self)
    if S.findOver == self then S.findOver = nil end
  end

  -- The press on a line is written down (Find.Note) before its click: a
  -- press whose click never comes says so in /postbox debug. The line is
  -- held (S.findPress) until the release, which is heard as
  -- GLOBAL_MOUSE_UP as well as the line's click (Release): the list stays
  -- for it even if the box loses the keyboard in between (Lost).
  local function LineDown(self, button)
    if not self.e or (button and button ~= "LeftButton") then return end
    local rec = Find.Note("down", self.e)
    if S.findLate then rec.lost = true end
    S.findDown, S.findPress = rec, self
    S.findWatch:RegisterEvent("GLOBAL_MOUSE_UP")
  end

  local function LineClick(self)
    Find.Pick(self.e, "mouse")
  end

  -- The list under the box, made the first time it shows.
  function Find.List()
    local list = S.findList
    if list then return list end
    local T = ns.Theme
    list = CreateFrame("Frame", nil, S.frame, "BackdropTemplate")
    list:SetFrameStrata("FULLSCREEN_DIALOG")
    list:SetFrameLevel(S.frame:GetFrameLevel() + 60)
    list:SetClampedToScreen(true)
    list:SetWidth(FIND.LIST_W)
    list:EnableMouse(true)
    list.__pbPopupAlways = true
    T.ApplyCard(list)
    -- The lines on a holder of their own: a host skin's repaint of the
    -- card fades the card's own textures, never a child's.
    local art = CreateFrame("Frame", nil, list)
    art:SetAllPoints()
    list.lines = {}
    for i = 1, FIND.LINES do
      local line = CreateFrame("Button", nil, art)
      line:SetHeight(FIND.LINE_H)
      line:SetPoint("TOPLEFT", list, "TOPLEFT", FIND.PAD, -(FIND.PAD + (i - 1) * FIND.LINE_H))
      line:SetPoint("RIGHT", list, "RIGHT", -FIND.PAD, 0)
      line.slot = i
      -- The chosen-row mark, worn by the line Enter takes (Find.Chosen): a
      -- wash, an accent bar at its left and its words in the accent.
      local chosen = line:CreateTexture(nil, "BACKGROUND", nil, 1)
      chosen:SetAllPoints()
      chosen:Hide()
      local bar = line:CreateTexture(nil, "ARTWORK")
      bar:SetWidth(FIND.BAR_W)
      bar:SetPoint("TOPLEFT", line, "TOPLEFT", 0, 0)
      bar:SetPoint("BOTTOMLEFT", line, "BOTTOMLEFT", 0, 0)
      bar:Hide()
      line.Chosen, line.Bar = chosen, bar
      local where = T.CreateText(line, "secondary")
      where:SetPoint("RIGHT", line, "RIGHT", -FIND.TEXT_X, 0)
      where:SetJustifyH("RIGHT")
      where:SetWordWrap(false)
      local name = T.CreateText(line, "bodySmall")
      name:SetPoint("LEFT", line, "LEFT", FIND.TEXT_X, 0)
      name:SetJustifyH("LEFT")
      name:SetWordWrap(false)
      line.Name, line.Where = name, where
      line:SetScript("OnEnter", LineEnter)
      line:SetScript("OnLeave", LineLeave)
      line:SetScript("OnMouseDown", LineDown)
      line:SetScript("OnClick", LineClick)
      line:Hide()
      list.lines[i] = line
    end
    -- One quiet line for no match, or for more matches than lines.
    local say = T.CreateText(art, "secondary")
    say:SetJustifyH("LEFT")
    say:SetWordWrap(false)
    list.Say = say
    list:Hide()
    S.findList = list
    if ns.Theme.SkinChanged then ns.Theme.SkinChanged() end
    return list
  end

  -- A press on a line let go of: no line held, the release no longer
  -- listened for.
  function Find.Unarm()
    S.findPress, S.findLate = nil, nil
    local watch = S.findWatch
    if watch then watch:UnregisterEvent("GLOBAL_MOUSE_UP") end
  end

  -- `why`: what closed the list, kept in the record of a press whose click
  -- had not come.
  function Find.Hide(why)
    local list = S.findList
    -- A press on a line whose click has not come: the list closing now
    -- means it never will (a hidden button hears no click).
    local down = S.findDown
    if down and down.how == "down" then
      down.why, down.closed = "list closed before the click", why
      S.findDown = nil
    end
    Find.Unarm()
    if list and list:IsShown() then list:Hide() end
  end

  -- The query typed (the box's onTextChanged): the matches, a line each.
  function Find.Typed(text)
    local box = S.findBox
    if not (box and box:HasFocus()) then
      Find.Hide("box without the keyboard")
      return
    end
    local q = Fold(text)
    if q == "" then
      Find.Hide("box emptied")
      return
    end
    local index = Find.Index()
    gen = gen + 1
    local n, total = 0, 0
    -- A name beginning with the query first, then the rest in order.
    for pass = 1, 3 do
      for i = 1, #index do
        local e = index[i]
        if Take(e, q, pass) then
          total = total + 1
          if n < FIND.LINES then
            n = n + 1
            hits[n] = e
          end
        end
      end
    end
    for i = n + 1, #hits do hits[i] = nil end
    -- New words: the first line is the chosen one again.
    S.findSel = 1
    Find.Paint(n, total)
  end

  -- A line wears the chosen-row mark (the accent's wash, bar and words, as
  -- a chosen mail row does), or not.
  function Find.Chosen(line, chosen)
    local T = ns.Theme
    T.SetColor(line.Name, chosen and "accent" or "textPrimary")
    line.Chosen:SetShown(chosen)
    line.Bar:SetShown(chosen)
    if chosen then
      local ar, ag, ab = T.GetAccent()
      local mr, mg, mb = ar, ag, ab
      if T.GetAccentTone then mr, mg, mb = T.GetAccentTone("mark") end
      line.Chosen:SetColorTexture(ar, ag, ab, FIND.CHOSEN_A)
      line.Bar:SetColorTexture(mr, mg, mb, 0.9)
    end
  end

  -- Line `i` chosen, the line chosen before let go; only those two are
  -- painted. A line not showing a match is never chosen.
  function Find.Select(i)
    local list = S.findList
    local was = S.findSel or 1
    if not (list and list.lines[i] and list.lines[i].e) or i == was then return end
    S.findSel = i
    local old = list.lines[was]
    if old and old.e then Find.Chosen(old, false) end
    Find.Chosen(list.lines[i], true)
  end

  -- `n` lines from `hits`, and a quiet line under them for matches past the
  -- last line; with no match, the lists' one wording, "Nothing matches.",
  -- centred where the lines would stand. The chosen line (S.findSel) is
  -- the one Enter takes, and wears the chosen-row mark (Find.Chosen).
  function Find.Paint(n, total)
    local list = Find.List()
    local T = ns.Theme
    local inner = FIND.LIST_W - 2 * FIND.PAD - 2 * FIND.TEXT_X
    if (S.findSel or 1) > n then S.findSel = 1 end
    for i = 1, FIND.LINES do
      local line = list.lines[i]
      local e = hits[i]
      if i <= n and e then
        line.e = e
        line.Where:SetText(e.where)
        local whereW = math.min(TextW(line.Where), math.floor(inner / 2))
        T.FitText(line.Where, whereW, e.where)
        T.FitText(line.Name, inner - whereW - FIND.WHERE_GAP, e.name)
        T.SetColor(line.Where, "textSecondary")
        Find.Chosen(line, i == S.findSel)
        line:Show()
      else
        line.e = nil
        line:Hide()
      end
    end
    local say = list.Say
    local none = n == 0
    local words = (none and L["EMPTY_LIST_SEARCH"]) or (total > n and L["OPT_FIND_MORE"]) or nil
    local h = FIND.PAD + n * FIND.LINE_H
    if words then
      say:SetText(words)
      T.SetColor(say, "textSecondary")
      say:SetJustifyH(none and "CENTER" or "LEFT")
      say:ClearAllPoints()
      say:SetPoint("LEFT", list, "TOPLEFT", FIND.PAD + FIND.TEXT_X, -(h + FIND.LINE_H / 2))
      say:SetWidth(inner)
      say:Show()
      h = h + FIND.LINE_H
    else
      say:Hide()
    end
    list:SetHeight(h + FIND.PAD)
    list:ClearAllPoints()
    list:SetPoint("TOPLEFT", S.findWrap, "BOTTOMLEFT", 0, -2)
    -- Over the panel as it stands now, on each showing, as a dropdown's
    -- list is placed on each open: the panel is raised on every open and
    -- click, and the list's own level is not left to follow it.
    if not list:IsShown() then list:SetFrameLevel(S.frame:GetFrameLevel() + 60) end
    list:Show()
  end

  -- Test mail's switch on the Mail tab's Preview heading, once the tab's
  -- drawing is built.
  local function TestHead()
    local f = S.ctx.mail
    for i = 1, #(S.testHeads or {}) do
      local head = S.testHeads[i]
      if head:GetParent() == f then return head end
    end
    return nil
  end

  -- The mark a pick leaves: the row's hover wash and four accent edges
  -- round it, on a frame of its own on the row, so it goes where the row
  -- goes (another tab, the panel hiding) and stays on the row whatever the
  -- pointer does meanwhile: the row's own wash is the pointer's, and moves
  -- with it. Whole for MARK_HOLD, then eased out over MARK_FADE by the one
  -- AnimationGroup the mark carries, made with it the first time and played
  -- again from the start for each pick: finite, so nothing runs once it
  -- has played, and nothing is made after the first. Played only on a row
  -- that is on screen; answers whether it was. `last`: the mark spans from
  -- `target` down to it, on their parent (a group of answers on an Arrange
  -- card, Find.ArrangeMark).
  function Find.Mark(target, last)
    local mark = S.findMark
    if not mark then
      mark = CreateFrame("Frame", nil, target)
      local wash = mark:CreateTexture(nil, "BACKGROUND")
      wash:SetAllPoints()
      mark.Wash = wash
      mark.Edges = Rows.Edges(mark, 7)
      local fade = mark:CreateAnimationGroup()
      fade:SetToFinalAlpha(true)
      local out = fade:CreateAnimation("Alpha")
      out:SetFromAlpha(1)
      out:SetToAlpha(0)
      out:SetStartDelay(FIND.MARK_HOLD)
      out:SetDuration(FIND.MARK_FADE)
      out:SetSmoothing("IN_OUT")
      fade:SetScript("OnFinished", Find.Faded)
      mark.Fade = fade
      S.findMark = mark
    end
    if mark.Fade:IsPlaying() then mark.Fade:Stop() end
    if not target:IsVisible() then
      mark:Hide()
      return false
    end
    local owner = last and target:GetParent() or target
    if mark:GetParent() ~= owner then mark:SetParent(owner) end
    mark:SetFrameLevel((owner:GetFrameLevel() or 1) + 12)
    mark:ClearAllPoints()
    if last then
      mark:SetPoint("TOPLEFT", target, "TOPLEFT", 0, 0)
      mark:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", 0, 0)
    else
      mark:SetAllPoints(target)
    end
    local T = ns.Theme
    T.FillChrome(mark.Wash, WASH_A)
    local r, g, b
    if T.GetAccentTone then r, g, b = T.GetAccentTone("mark") else r, g, b = T.GetAccent() end
    for i = 1, 4 do mark.Edges[i]:SetVertexColor(r, g, b, 1) end
    mark:SetAlpha(1)
    mark:Show()
    mark.Fade:Play()
    return true
  end

  -- The pick lets go of the panel: the row under the pointer answers again
  -- (Rows.Release runs the enter it kept, or the picked row's leave).
  -- `why` goes in the pick's record: "moved" (the pointer), "faded" (the
  -- mark ran out), "stopped" (a tab by hand, another pick, the panel
  -- hiding), "dropdown opened" / "slider held" (Rows.Hold). `keep`: the
  -- pick's hold ends but the panel stays held, by what took it over.
  function Find.Let(why, keep)
    local held = S.findHeld
    if not held then return end
    S.findHeld = nil
    local rec = S.findRec
    if rec and not rec.ended then
      rec.ended, rec.endAt = why or "moved", GetTime()
    end
    if not keep and S.held == held then Rows.Release(held) end
  end

  -- Whether the pick has let go of the pointer (Rows.Held asks, on an
  -- enter or a leave while the pick holds the panel): the pointer has
  -- moved since the pick, or the mark's time is up -- the hold never
  -- waits on the fade's OnFinished alone.
  function Find.Moved()
    if GetTime() - (S.findAt or 0) > FIND.MARK_HOLD + FIND.MARK_FADE then return true end
    local x, y = GetCursorPosition()
    return math.abs((x or 0) - (S.findX or 0)) + math.abs((y or 0) - (S.findY or 0)) > FIND.STILL
  end

  -- The mark has eased out: it goes, and so does the hold.
  function Find.Faded()
    S.findOwner, S.findArrange, S.findRefill = nil, nil, nil
    if S.findMark then S.findMark:Hide() end
    local rec = S.findRec
    if rec then rec.faded = true end
    Find.Let("faded")
  end

  -- A tab chosen by hand, a new pick, or the panel hiding: the mark stops
  -- where it is and goes, and the pick lets go of the panel.
  function Find.Stop(why)
    S.findOwner, S.findArrange, S.findRefill = nil, nil, nil
    local mark = S.findMark
    if mark then
      if mark.Fade:IsPlaying() then mark.Fade:Stop() end
      mark:Hide()
    end
    Find.Let(why or "stopped")
  end

  -- What an Arrange pick's mark stands on hid (Pick): the mark goes with
  -- it -- unless the card is only filling itself again (AR.Inspect hides
  -- every answer and switch, then shows those it still has): the answer
  -- hid on its own, its card still up and still the one picked. Then the
  -- mark stays, and is placed again once the card is filled
  -- (Find.Refilled). Hooked once per frame; nothing runs for a frame no
  -- mark is on.
  function Find.OwnerHid(self)
    if S.findOwner ~= self then return end
    local AR, e = ns.Arrange, S.findArrange
    local insp = AR and AR._insp
    if e and not self:IsShown() and insp and insp:IsShown()
        and AR.Selected(e.arrange ~= "overview" and e.arrange or nil, e.id) then
      S.findRefill = true
      return
    end
    local rec = S.findRec
    if rec and not rec.ended then rec.ended, rec.endAt = "card changed or closed", GetTime() end
    Find.Stop("stopped")
  end

  -- The card has filled itself again (after AR.Inspect, Find.Watch) with
  -- the marked answer hidden on the way: the mark goes back on what the
  -- pick names, found again (an answer can stand on another line of the
  -- card now), the fade running on untouched; or goes, where the card no
  -- longer shows it. One comparison on any other fill.
  function Find.Refilled()
    if not S.findRefill then return end
    S.findRefill = nil
    local e, mark, rec = S.findArrange, S.findMark, S.findRec
    if not (e and mark and S.findOwner) then return end
    local first, last, what = Find.ArrangeMark(e)
    if not (first and what ~= "card" and rec and what == rec.target) then
      if rec and not rec.ended then rec.ended, rec.endAt = "answer no longer on the card", GetTime() end
      Find.Stop("stopped")
      return
    end
    mark:ClearAllPoints()
    mark:SetPoint("TOPLEFT", first, "TOPLEFT", 0, 0)
    mark:SetPoint("BOTTOMRIGHT", last or first, "BOTTOMRIGHT", 0, 0)
    S.findOwner = first
    Find.Watch(first)
  end

  -- The marked answer or switch clicked: said in the pick's record. The
  -- card fills itself again for it, and the mark stays (Find.OwnerHid).
  function Find.OwnerClick(self)
    if S.findOwner ~= self then return end
    local rec = S.findRec
    if rec and not rec.clicked then rec.clicked = GetTime() end
  end

  -- What an Arrange mark stands on is watched for hiding and, where it is
  -- a button, for a click; each frame hooked once. Arrange's card fill is
  -- followed once a session, the first time a mark stands on it.
  function Find.Watch(frame)
    if not frame.__pbFindHook then
      frame.__pbFindHook = true
      frame:HookScript("OnHide", Find.OwnerHid)
      if frame:IsObjectType("Button") then frame:HookScript("PreClick", Find.OwnerClick) end
    end
    local AR = ns.Arrange
    if not Find.hooked and AR and type(AR.Inspect) == "function" then
      Find.hooked = true
      hooksecurefunc(AR, "Inspect", Find.Refilled)
    end
  end

  -- The last FIND.TRACE picks, for /postbox debug: a ring of records made
  -- once each and written over, so a pick allocates nothing once the ring
  -- is full and nothing is kept but these. Each holds the index line
  -- picked (its words are the panel's own: a setting's name, its tab's)
  -- and what came of it. Starts and answers the next record.
  function Find.Note(how, e)
    local ring = S.findTrace
    if not ring then
      ring = { at = 0, n = 0, seq = 0 }
      S.findTrace = ring
    end
    local i = ring.at % FIND.TRACE + 1
    ring.at = i
    if ring.n < FIND.TRACE then ring.n = ring.n + 1 end
    ring.seq = ring.seq + 1
    local r = ring[i]
    if not r then
      r = {}
      ring[i] = r
    end
    r.seq, r.e, r.how, r.when = ring.seq, e, how, GetTime()
    r.from, r.to, r.target, r.shown, r.w, r.h = S.tab, nil, nil, nil, nil, nil
    r.mark, r.playing, r.why, r.ended, r.endAt, r.faded = nil, nil, nil, nil, nil, nil
    r.clicked, r.lost, r.closed = nil, nil, nil
    return r
  end

  -- The way into arranging, where arranging cannot start now: the Arrange
  -- button's row on its tab (State.Arrange), as an index line of its own.
  function Find.ArrangeDoor()
    local door = S.findDoor
    if door then return door end
    local cell = S.arrangeCell
    if not cell then return nil end
    for t = 1, #TABS do
      local range = S.tabCells[TABS[t].key]
      for i = range and range[1] or 1, range and range[2] or 0 do
        if S.cells[i] == cell then
          door = { cell = cell, tab = TABS[t].key, name = cell.nameText }
          S.findDoor = door
          return door
        end
      end
    end
    return nil
  end

  -- Whether an answer on the Arrange card is the one `c` names: its id and
  -- its words (Theme.FitText keeps the whole words on a cut answer), since
  -- one card can show two lists whose ids meet.
  local function Answers(radio, c)
    if radio.choiceId ~= c.pick then return false end
    local text = radio.Text and radio.Text:GetText()
    return text == nil or text == c.label
  end

  -- Where an Arrange line is marked on its card, once the card is up
  -- (Arrange's inspector, AR._insp): a choice's answer, a switch, a
  -- group's answers from the first to the last (Quality by the name, Row
  -- size), or the card as a whole -- a column's or a block's card, and
  -- anything whose own control the card is not showing. Answers the
  -- frame, the last of a group, and what it is, for the trace.
  function Find.ArrangeMark(e)
    local AR = ns.Arrange
    local insp = AR and AR._insp
    if not (insp and insp:IsVisible()) then return nil, nil, "no card" end
    if e.toggle then
      local t = insp.Toggles and insp.Toggles[e.toggle]
      if t and t:IsVisible() then return t, nil, "switch" end
    elseif e.span or e.pick ~= nil then
      local first, last
      local radios = insp.Radios or {}
      for i = 1, #radios do
        local radio = radios[i]
        if radio:IsVisible() then
          local hit = false
          if e.span then
            for k = 1, #e.span do
              if Answers(radio, e.span[k]) then hit = true end
            end
          else
            hit = Answers(radio, e)
          end
          if hit then
            first = first or radio
            last = radio
            if not e.span then break end
          end
        end
      end
      if first then
        if e.span and last ~= first then return first, last, "answers" end
        return first, nil, e.span and "answers" or "answer"
      end
    end
    return insp, nil, "card"
  end

  -- A line chosen: `how` is "mouse" or "enter". What it led to is written
  -- in its record (Find.Note) as it goes, an early stop with why.
  function Find.Pick(e, how)
    if not e then return end
    -- The last pick's mark and hold end here, in its own record.
    Find.Stop("next pick")
    local rec = S.findDown
    S.findDown = nil
    if not (rec and rec.e == e and rec.how == "down") then rec = Find.Note(how or "call", e) end
    rec.how, rec.why = how or "call", nil
    S.findRec = rec
    Find.Unarm()
    local box = S.findBox
    if box and box:HasFocus() then box:ClearFocus() end
    Find.Hide("picked")
    if e.arrange then
      -- The same door as the Arrange button's: the panel steps aside, and
      -- the card opens on what was picked; Row size, on the overview.
      Panel.Arrange()
      local AR = ns.Arrange
      if AR and AR.host then
        local kind = e.arrange ~= "overview" and e.arrange or nil
        if kind then
          if not AR.Selected(kind, e.id) then AR.Select(kind, e.id) end
        elseif AR.selKind ~= nil then
          AR.Select(nil)
        end
        rec.to = "arrange"
        rec.shown = kind == nil or AR.Selected(kind, e.id)
        if not rec.shown then rec.why = "card not offered here" end
        -- Marked on the card as a row is on its tab: the answer or switch
        -- picked, a group's answers, or the card itself.
        local first, last, what = Find.ArrangeMark(e)
        rec.target = what
        if first then
          rec.w, rec.h = first:GetWidth(), first:GetHeight()
          -- An answer's or a switch's mark is the card's, spanning it
          -- (as a group's is): the card hides every answer and switch to
          -- fill itself again (AR.Inspect), and the mark stays through it.
          rec.mark = Find.Mark(first, last or (what ~= "card" and first or nil))
          rec.playing = S.findMark and S.findMark.Fade:IsPlaying() or false
          -- The card fills its answers again for whatever it shows next:
          -- the mark goes when what it stands on hides for another card or
          -- the mode closing, never left on an answer that now says
          -- another; a refill of the same card finds it again
          -- (Find.OwnerHid, Find.Refilled).
          S.findOwner, S.findArrange = first, e
          Find.Watch(first)
        else
          rec.why = rec.why or "card not on screen"
        end
        return
      end
      -- Arranging could not start: the Arrange button, marked on its tab,
      -- so the pick still leads somewhere.
      rec.why = "arranging did not start"
      e = Find.ArrangeDoor()
      if not e then
        rec.to = S.tab
        return
      end
    end
    Panel.SelectTab(e.tab)
    rec.to = S.tab
    local target, entry, kind = e.cell, nil, "row"
    if e.head then
      target, kind = TestHead(), "head"
      entry = target and target.lead and target.lead.control.__pbEntry
    elseif target and target.findVia and not target:IsShown() then
      -- A row standing aside: the row that brings it back.
      target, kind = target.findVia, "via"
    end
    rec.target = target and kind or "none"
    if not target then
      rec.why = rec.why or "nothing to mark"
      return
    end
    rec.shown, rec.w, rec.h = target:IsVisible() and true or false, target:GetWidth(), target:GetHeight()
    if not rec.shown then
      -- Gone from its page since the index was made: the tab, its words in
      -- the inspector, and the index made again when next used.
      S.findIndex = nil
      rec.why = rec.why or "row not on screen"
      if not e.head and e.cell and e.cell.entry then Insp.Show(e.cell.entry) end
      return
    end
    rec.mark = Find.Mark(target)
    rec.playing = S.findMark and S.findMark.Fade:IsPlaying() or false
    if not e.head then
      Rows.Hover(target)
      -- The mark carries the wash now; the row's own is the pointer's.
      if S.washed == target and not target:IsMouseOver() then
        if target.Wash then target.Wash:Hide() end
        S.washed = nil
      end
    elseif entry then
      Insp.Show(entry)
    end
    -- Held on the row until the mark has gone or the pointer moves: the
    -- list hiding from under a still pointer uncovers rows, and their
    -- enters wait (Rows.Held), so the inspector keeps the row picked.
    S.held, S.heldAt, S.heldEnter = target, nil, nil
    S.findHeld = target
    S.findX, S.findY = GetCursorPosition()
    S.findAt = GetTime()
  end

  -- /postbox debug's lines for the search: the picks kept (Find.Note),
  -- newest first, each with what it led to. Built on demand.
  function Find.ReportLines()
    local ring = S.findTrace
    local lines = {}
    if not ring or ring.n == 0 then
      lines[1] = "Options search: no picks this session"
      return lines
    end
    lines[1] = string.format("Options search: %d picks this session, last %d below (newest first)%s%s", ring.seq, ring.n,
      (S.findOutside or 0) > 0 and string.format(" | list closed by a press outside it %d", S.findOutside) or "",
      (S.findMiss or 0) > 0 and string.format(" | press on a line the list's IsMouseOver missed %d", S.findMiss) or "")
    local now = GetTime()
    for k = 0, ring.n - 1 do
      local r = ring[(ring.at - 1 - k) % FIND.TRACE + 1]
      if r then
        local e = r.e or {}
        -- A setting's name, or for a choice its row's (a choice's own words
        -- can be a group's name, which stays out of the report).
        local label = e.row and (tostring(e.row.name) .. " (a choice)") or tostring(e.name)
        local place = e.arrange and ("arrange " .. tostring(e.arrange) .. (e.id and (" " .. tostring(e.id)) or ""))
          or tostring(e.tab)
        local parts = {
          string.format("  #%d %.1fs ago %s \"%s\" [%s]: tab %s>%s", r.seq, now - (r.when or now), tostring(r.how),
            label, place, tostring(r.from), tostring(r.to)),
        }
        if r.target then
          parts[#parts + 1] = string.format("target %s%s", r.target,
            r.w and string.format(" %s %dx%d", r.shown and "shown" or "NOT shown", math.floor(r.w + 0.5), math.floor((r.h or 0) + 0.5)) or "")
        end
        if r.mark ~= nil then
          parts[#parts + 1] = string.format("mark %s%s", r.mark and "shown" or "NOT shown", r.playing and ", fading" or "")
        end
        if r.ended then
          parts[#parts + 1] = string.format("let go: %s after %.1fs", r.ended, (r.endAt or now) - (r.when or now))
        end
        if r.clicked then
          parts[#parts + 1] = string.format("marked %s clicked after %.1fs", tostring(r.target), r.clicked - (r.when or r.clicked))
        end
        if r.faded then parts[#parts + 1] = "faded out" end
        if r.lost then parts[#parts + 1] = "box lost the keyboard during the press, list kept for the release" end
        if r.why then parts[#parts + 1] = "stopped: " .. r.why .. (r.closed and (" (" .. r.closed .. ")") or "") end
        lines[#lines + 1] = table.concat(parts, " | ")
      end
    end
    return lines
  end
  Panel.FindReportLines = Find.ReportLines

  -- Whether a press on a line is in hand: the left button is down and a
  -- line has heard it (S.findPress), or a line is under the pointer and
  -- its own press may not have arrived yet (GLOBAL_MOUSE_DOWN and other
  -- addons' handlers can come before a frame's OnMouseDown).
  function Find.Pressing()
    local down = type(IsMouseButtonDown) ~= "function" or IsMouseButtonDown("LeftButton")
    if not down then return false end
    if S.findPress then return true end
    local over = S.findOver
    return over ~= nil and over.e ~= nil and over:IsVisible() and true or false
  end

  -- The release after a press on a line (GLOBAL_MOUSE_UP, listened for
  -- only from that press to its release, or while the list waits on it):
  -- on the line pressed, it is that line's pick, whichever of the click and
  -- this comes first (the first closes the list, and a hidden line hears no
  -- click); anywhere else, the press is let go, and the list closes if the
  -- box no longer has the keyboard.
  function Find.Release()
    local list, over = S.findList, S.findOver
    if not (list and list:IsShown()) then
      Find.Unarm()
      return
    end
    local line = S.findPress or (S.findLate and over) or nil
    if line and over == line and line.e and line:IsVisible() then
      Find.Pick(line.e, "release")
      return
    end
    local late = S.findLate
    Find.Unarm()
    local box = S.findBox
    if late or not (box and box:HasFocus()) then Find.Hide("released off the line, box without the keyboard") end
  end

  -- A press outside the box and its list, while the box has the keyboard.
  -- On the list means the list's rect, or a line under the pointer (its
  -- own enter said so), or a line already pressed: the list's IsMouseOver
  -- alone has not been taken as the last word.
  local function Press(watch, event, button)
    if event == "GLOBAL_MOUSE_UP" then
      -- The left button's release only: a line is pressed with it.
      if button == nil or button == "LeftButton" then Find.Release() end
      return
    end
    local wrap, list = S.findWrap, S.findList
    if wrap and wrap:IsMouseOver() then return end
    if list and list:IsShown() then
      if S.findPress or list:IsMouseOver() then return end
      local over = S.findOver
      if over and over.e and over:IsVisible() then
        S.findMiss = (S.findMiss or 0) + 1
        return
      end
      S.findOutside = (S.findOutside or 0) + 1
      Find.Hide("press outside the box and the list")
    end
    if S.findBox then S.findBox:ClearFocus() end
  end

  -- The box's hairline and magnifier: chrome at rest, brighter while the
  -- pointer is on the box, the line in the accent while it has the
  -- keyboard. Shared by every event that moves them, so nothing is made.
  local function PaintLine()
    local wrap, box = S.findWrap, S.findBox
    if not (wrap and box) then return end
    local T = ns.Theme
    local focus = box:HasFocus() and true or false
    local hot = focus or (wrap:IsMouseOver() and true or false)
    if focus then
      T.FillColor(wrap.Line, "accent")
    else
      -- (A look's own strengths for the line: the Blizzard style's
      -- `__pbLineHot` and `__pbLineA`, nil in every other look.)
      T.FillChrome(wrap.Line, hot and (wrap.__pbLineHot or FIND.LINE_HOT) or (wrap.__pbLineA or FIND.LINE_A))
    end
    -- The magnifier in the placeholder's ink at rest, as the drawing has
    -- it; brighter under the pointer, the accent while typing, as the line.
    if wrap.Glyph then
      T.SetColor(wrap.Glyph, (focus and "accent") or (hot and "textPrimary") or "textPlaceholder")
    end
  end
  Find.PaintLine = PaintLine

  local function Gained(box)
    S.findWatch:RegisterEvent("GLOBAL_MOUSE_DOWN")
    PaintLine()
    Find.Typed(box:GetText())
  end

  -- The keyboard gone from the box: the list closes, unless a press on one
  -- of its lines is in hand (Find.Pressing) -- the game or another addon
  -- can take the keyboard at the press -- and then it stays for that
  -- press's release, which picks the line or closes it (Find.Release).
  local function Lost()
    local watch = S.findWatch
    watch:UnregisterEvent("GLOBAL_MOUSE_DOWN")
    PaintLine()
    local list = S.findList
    if list and list:IsShown() and Find.Pressing() then
      S.findLate = true
      local down = S.findDown
      if down and down.how == "down" then down.lost = true end
      watch:RegisterEvent("GLOBAL_MOUSE_UP")
      return
    end
    Find.Hide("box lost the keyboard")
  end

  local function Typed(box)
    local text = box:GetText() or ""
    S.findSearch.Placeholder:SetShown(text == "")
    Find.Typed(text)
  end

  local function WrapDown()
    local box = S.findBox
    if box then box:SetFocus() end
  end

  -- Escape empties the box, and from an empty box lets the keyboard go.
  local function Escape(box)
    if (box:GetText() or "") ~= "" then
      box:SetText("")
    else
      box:ClearFocus()
    end
  end

  -- Enter takes the chosen line (the first, until the pointer or the arrows
  -- chose another).
  local function Enter(box)
    local list = S.findList
    local e = list and list:IsShown() and hits[S.findSel or 1] or nil
    if e then Find.Pick(e, "enter") else box:ClearFocus() end
  end

  -- Down and Up choose the next line and the one before, round from the
  -- last to the first and back; the list shows every line it can choose,
  -- so nothing scrolls. Left and Right stay the box's own.
  local function Arrow(box, key)
    local list = S.findList
    if not (list and list:IsShown()) then return end
    local n = #hits
    if n == 0 then return end
    local at = S.findSel or 1
    if key == "DOWN" then
      Find.Select(at % n + 1)
    elseif key == "UP" then
      Find.Select((at - 2) % n + 1)
    end
  end

  -- The box, minimal: a magnifier (Theme.GLYPHS FIND.GLYPH_NAME, where the
  -- build has one), the muted words and a hairline under them, and the house's
  -- clear button at the right end while there is text -- no solid box, so
  -- it reads as part of the title bar in every look. Postbox's own: no
  -- skin's tag is on it, and the edit box keeps the house's named font
  -- (Theme.SetBoxFont), as the house search box's does.
  function Find.Build(frame)
    local T = ns.Theme
    if not (T and T.CreateText and T.SetBoxFont) then return end
    local wrap = CreateFrame("Frame", nil, frame)
    wrap:SetSize(FIND.W, FIND.H)
    wrap:SetFrameLevel(frame:GetFrameLevel() + 20)
    wrap:SetPoint("LEFT", frame, "TOPLEFT", FIND.X, -12)
    wrap:EnableMouse(true)
    wrap:SetScript("OnMouseDown", WrapDown)
    wrap:SetScript("OnEnter", PaintLine)
    wrap:SetScript("OnLeave", PaintLine)
    local line = wrap:CreateTexture(nil, "BORDER")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", wrap, "BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", 0, 0)
    wrap.Line = line
    -- The words start after the magnifier, or at the line's start.
    local glyph = type(T.Glyph) == "function" and T.Glyph(wrap, FIND.GLYPH_NAME, FIND.GLYPH, "ARTWORK") or nil
    local x = 0
    if glyph then
      glyph:SetPoint("LEFT", wrap, "LEFT", 0, 0)
      x = math.ceil((glyph:GetWidth() or FIND.GLYPH) * FIND.WORDS_FOR / FIND.GLYPH) + FIND.GLYPH_GAP
      wrap.Glyph = glyph
    end
    local box = CreateFrame("EditBox", nil, wrap)
    box:SetAutoFocus(false)
    -- The words at the rows' size, as the drawing writes them: the body
    -- role's font, the placeholder in its own muted ink.
    local font = T.FontObject and T.FontObject("body")
    if font then T.SetBoxFont(box, font) end
    T.SetColor(box, "textPrimary")
    box.__postboxNoEditSkin = true
    box:SetMaxLetters(64)
    box:SetPoint("TOPLEFT", wrap, "TOPLEFT", x, -1)
    box:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -FIND.CLEAR_W, 1)
    local placeholder = T.CreateText(wrap, "body")
    T.SetColor(placeholder, "textPlaceholder")
    placeholder:SetPoint("TOPLEFT", wrap, "TOPLEFT", x, -1)
    placeholder:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -FIND.CLEAR_W, 1)
    placeholder:SetJustifyH("LEFT")
    placeholder:SetJustifyV("MIDDLE")
    -- One line, cut short where the box gives way (Find.Fit).
    placeholder:SetWordWrap(false)
    placeholder:SetText(L["OPT_FIND_PLACEHOLDER"])
    box:SetScript("OnTextChanged", Typed)
    box:SetScript("OnEscapePressed", Escape)
    box:SetScript("OnEnterPressed", Enter)
    -- The arrows are the box's (never passed on to the game's movement),
    -- Down and Up choosing a line.
    box:SetAltArrowKeyMode(false)
    box:SetScript("OnArrowPressed", Arrow)
    box:SetScript("OnEditFocusGained", Gained)
    box:SetScript("OnEditFocusLost", Lost)
    box:SetScript("OnEnter", PaintLine)
    box:SetScript("OnLeave", PaintLine)
    -- The house's clear button, at the line's right end.
    if T.AddClearButton then
      local clear = T.AddClearButton(wrap, box)
      clear:SetPoint("RIGHT", wrap, "RIGHT", 0, 0)
    end
    -- What the words take besides themselves, for Find.Fit's width; and a
    -- tag for a skin's walk.
    wrap.__pbTextChrome, wrap.__pbFindBox = x + FIND.CLEAR_W + 2, true
    local watch = CreateFrame("Frame", nil, wrap)
    watch:SetScript("OnEvent", Press)
    S.findSearch = { Wrap = wrap, Box = box, Placeholder = placeholder }
    S.findWrap, S.findBox, S.findWatch = wrap, box, watch
    PaintLine()
  end

  -- Each open: an empty box, and the index made again when it is next used.
  function Find.Open()
    S.findIndex = nil
    local box = S.findBox
    if not box then return end
    if box:HasFocus() then box:ClearFocus() end
    box:SetText("")
    Find.Fit()
    PaintLine()
  end

  -- Level with the title, as far left as the cog stands in the window, and
  -- clear of the title's first letter by GAP; measured on every open and
  -- refresh, after the look has placed the title and its font.
  function Find.Fit()
    local wrap, frame = S.findWrap, S.frame
    if not (wrap and frame) then return end
    local title = frame.TitleText
    local top, left = frame:GetTop(), frame:GetLeft()
    local y, first = -12, nil
    if title and top and left then
      local tt, tb, tl, tr = title:GetTop(), title:GetBottom(), title:GetLeft(), title:GetRight()
      if tt and tb then y = (tt + tb) / 2 - top end
      if tl and tr then
        local w = TextW(title)
        first = ((title.GetJustifyH and title:GetJustifyH() == "LEFT") and tl or ((tl + tr) / 2 - w / 2)) - left
      end
    end
    -- Inside the bar, whatever the title's own height.
    y = math.min(y, -(1 + FIND.H / 2))
    local search = S.findSearch
    local chrome = wrap.__pbTextChrome or 24
    local want = math.max(FIND.W, TextW(search.Placeholder) + chrome)
    local room = math.floor((first or (PANEL_W / 2 - 60)) - FIND.GAP - FIND.X)
    local w = math.min(want, room)
    if w < FIND.MIN_W then
      if search.Box:HasFocus() then search.Box:ClearFocus() end
      wrap:Hide()
      return
    end
    wrap:SetWidth(w)
    wrap:ClearAllPoints()
    wrap:SetPoint("LEFT", frame, "TOPLEFT", FIND.X, math.floor(y + 0.5))
    wrap:Show()
  end

  -- The rows were read again (a reset, a setting changed elsewhere): the
  -- index is made again when next used, and the box placed again; a list
  -- showing is found again from the new index (or closes with the box).
  function Find.Refresh()
    S.findIndex = nil
    Find.Fit()
    local list, box = S.findList, S.findBox
    if list and list:IsShown() and box then Find.Typed(box:GetText() or "") end
  end

  -- The panel hid: the keyboard let go, the list closed, a mark stopped.
  function Find.Close()
    local box = S.findBox
    if box and box:HasFocus() then box:ClearFocus() end
    Find.Hide("panel hid")
    Find.Stop()
  end
end

-------------------------------------------------------------
-- Build, refresh, layout
-------------------------------------------------------------

-- Every control from its source of truth, and every state that follows.
local function Refresh()
  local cells = S.cells
  for i = 1, #cells do
    local cell = cells[i]
    if cell.kind == "check" then
      local ok, on = pcall(cell.get)
      cell.control:SetChecked(ok and on and true or false)
    elseif cell.kind == "dropdown" then
      Rows.PaintDropdown(cell)
    elseif cell.kind == "slider" then
      Rows.PaintSlider(cell)
    elseif cell.lead then
      Rows.PaintLead(cell)
    end
    if cell.side then Rows.PaintSide(cell) end
  end
  for i = 1, #S.refresh do pcall(S.refresh[i]) end
end

-- What the texts' heights depend on, as they were last measured: the
-- measuring strings' fonts (a host skin's re-font moves them), their scale,
-- and the texts themselves (textGen). The same on an open means the same
-- heights, and nothing is laid out again.
local measuredWith = { false, false, false, false, false, false, false, false }

local function MeasuredAlready()
  local m = S.measure
  local p1, s1, f1 = m.Title:GetFont()
  local p2, s2, f2 = m.Text:GetFont()
  local scale, gen = m:GetEffectiveScale(), S.textGen
  local k = measuredWith
  if k[1] == p1 and k[2] == s1 and k[3] == f1 and k[4] == p2 and k[5] == s2 and k[6] == f2
      and k[7] == scale and k[8] == gen then
    return true
  end
  k[1], k[2], k[3], k[4], k[5], k[6], k[7], k[8] = p1, s1, f1, p2, s2, f2, scale, gen
  return false
end

-- The list and the inspector are one height, the tallest either needs, so
-- the panel never jumps as the tabs change: the tallest page of rows, or
-- the tallest description the inspector can be asked for -- measured in
-- the client's language and the host's font, with the drawing it must
-- leave room for where it sits under one. A description longer than the
-- room under its drawing is cut to it (Insp.Under), never laid over the
-- drawing. General's texts stand under its two cards and never over them:
-- their tallest, under the cards, is a need of its own.
local function Layout()
  local text = S.textNeed
  if not (MeasuredAlready() and text) then
    text = 0
    -- The Minimap drawing's captions first: its height counts them.
    Ctx.MeasureCaptions()
    -- The Mail tab's text zone, under its window: the tab's own text and
    -- every setting's the window shows, the tallest of them. General's
    -- texts, its cards' and its settings', stand under both cards: the
    -- tallest of them, with the cards over it (Dash).
    --
    -- A setting's text is shown under its tab's drawing (Insp.Under). None
    -- of them makes the window taller; the drawings ask only for their
    -- least text zone under them, and a text that does not fit there is cut
    -- to it, whole in a tooltip (Insp.Cut).
    local mailText, generalText = SAY_MIN, SAY_MIN
    -- One line of the secondary role, and the room between two, for a text
    -- cut to the lines that fit (Insp.Cut).
    local one = Insp.TextHeight("A")
    S.lineH, S.lineGap = one, math.max(0, Insp.TextHeight("A\nA") - 2 * one)
    local entries = S.entries
    for i = 1, #entries do
      local entry = entries[i]
      if entry.stage == "mail" then
        local h = Insp.Need(entry, entry.extra and Ctx.ExtraHeight(entry.extra) or 0)
        if h > mailText then mailText = h end
      elseif entry.tab == "general" then
        local h = Insp.Need(entry, 0)
        if h > generalText then generalText = h end
      elseif entry.stage then
        local h = Ctx.Height(entry.stage) + SAY_MIN
        if h > text then text = h end
      end
    end
    for i = 1, #TABS do
      local key = TABS[i].key
      local entry = S.idle[key]
      if key == "mail" then
        if entry then mailText = math.max(mailText, Insp.Need(entry, 0)) end
      elseif key == "general" then
        if entry then generalText = math.max(generalText, Insp.Need(entry, 0)) end
      else
        local ctxH = Ctx.Height(key)
        if entry and ctxH > 0 then
          local h = Insp.Need(entry, 0)
          if h < SAY_MIN then h = SAY_MIN end
          if ctxH + h > text then text = ctxH + h end
        end
      end
    end
    S.mailMost = math.ceil(mailText)
    S.generalText = math.ceil(generalText)
    S.textNeed = math.max(text, Dash.H + BODY_GAP + Dash.Week.H + BODY_GAP + S.generalText)
    text = S.textNeed
  end
  -- The Mail tab's window at its least over the least text zone (the
  -- window's least follows the blocks shown under its list).
  local need = math.ceil(math.max(S.listNeed or 0, text, Ctx.MailNeed(SAY_MIN)))
  -- The Mail tab: its window at its least over its text zone, the zone as
  -- tall as its tallest text where the window still fits over it, else the
  -- room the window at its least leaves -- a longer text, the tab's own or
  -- a setting's, is cut to the zone (Insp.Idle, Insp.Show). The window then
  -- takes whatever room
  -- the panel has between the two (Ctx.MailFill), so it never makes the
  -- panel taller than its list.
  S.mailText = math.max(SAY_MIN, math.min(S.mailMost or SAY_MIN, need - Ctx.MailNeed(0)))
  local height = TOP + TAB_H + BODY_GAP + need + BODY_GAP + BAND_H + (S.footH or FOOT_BOTTOM)
  if need ~= S.bodyH or height ~= S.frameH then
    S.bodyH, S.frameH = need, height
    S.body:SetHeight(need)
    S.frame:SetHeight(height)
    -- Never taller than the screen, whatever the window scale.
    local T = ns.Theme
    if T and type(T.FitToScreen) == "function" then T.FitToScreen(S.frame) end
  end
  -- The list and the inspector the body's height, less the card on General.
  Dash.Place(S.tab)
  Ctx.MailFill(need, S.mailText)
end

-- The pointer left the list and the inspector from somewhere no row is --
-- held, like any leave, while a dropdown's list is open (Rows.Hold). The
-- text and the drawing stay as the last setting left them; its wash and
-- ring go.
local function BodyLeave(self)
  if self:IsMouseOver() or S.held then return end
  local washed = S.washed
  if washed and washed.Wash then washed.Wash:Hide() end
  S.washed = nil
  Insp.Unlit()
end

-- What only a close does, never a step aside (Panel.StepAside): Forever's
-- reload offer goes with the panel that asked it, the panel stands by
-- nothing until it next opens (Place), and Test mail the panel turned on
-- ends (MailboxUI.OptionsClosed).
local function PanelClosed()
  ReloadAsk.Hide()
  Place.Loose()
  local UI = ns.MailboxUI
  if UI and type(UI.OptionsClosed) == "function" then UI.OptionsClosed() end
end

-- Hiding stops everything the panel set moving; closing does the rest.
local function PanelHide()
  local washed = S.washed
  if washed and washed.Wash then washed.Wash:Hide() end
  S.washed, S.held, S.heldAt, S.heldEnter = nil, nil, nil, nil
  Find.Close()
  Insp.Show(nil)
  for _, f in pairs(S.ctx) do
    if f.Stop then f.Stop() end
  end
  if not S.aside then PanelClosed() end
end

local function Build()
  if S.frame then return S.frame end
  local T = ns.Theme

  local frame = CreateFrame("Frame", "PostboxOptionsFrame", UIParent, "BasicFrameTemplateWithInset")
  frame:SetFrameStrata("FULLSCREEN_DIALOG")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  -- A drag puts the panel where the player wants it until it next opens:
  -- it stops standing by its window (Place), and nothing is remembered.
  frame:SetScript("OnDragStart", function(self)
    Place.Loose()
    self:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    ns.Core.UI.Helpers.PinFrameTopLeft(self)
  end)
  frame:Hide()
  frame:SetSize(PANEL_W, 480)

  -- Never transparent: you need to read it while adjusting the transparency
  -- of the window behind it. Skin.ApplyBgOpacity honours this flag.
  frame.__pbEuiAlwaysOpaque = true

  -- TitleText is not guaranteed: Blizzard has been moving it behind
  -- TitleContainer, and the TOC declares two interface versions. The main
  -- window and the recipient manager already guard the identical access on
  -- the identical template; an unguarded index here would make the options
  -- panel permanently unreachable rather than merely untitled.
  if frame.SetTitle then
    frame:SetTitle(L["OPTIONS_TITLE"])
  elseif frame.TitleText then
    frame.TitleText:SetText(L["OPTIONS_TITLE"])
  end
  T.ApplyFrameTheme(frame)
  ns.Core.UI.Helpers.RegisterEscClose(frame)
  S.frame = frame
  S.installedHost = InstalledHostName()

  -- What the inspector says at rest on each tab: the summary's words on
  -- General, the way into arranging on the Mail tab, under the window it
  -- arranges, the first setting's on the Send tab, which draws nothing,
  -- the look's source on Window, the switch's own on Minimap. The Window
  -- and Minimap texts are settled below, once it is known what is
  -- painting. General's three tiles say what they open; Mail Memory's, while
  -- it is off, says where to turn it on (Dash.PaintMemoryTile).
  S.dashEntry = Entry(L["OPT_DASH_TITLE"], L["OPT_DASH_DESC"])
  S.idle.general = S.dashEntry
  S.memoryTileEntry = Entry(L["OPT_MEMORY_TITLE"], L["OPT_DASH_MEMORY_DESC"])
  S.memoryTileEntry.onText = S.memoryTileEntry.text
  -- Its grey text in the greyed rows' form (Rows.WhyText).
  S.memoryTileEntry.offText = Rows.WhyText(S.memoryTileEntry.text, "OPT_MEMORY_WHY")
  S.memoryTileEntry.why = { OPT_MEMORY_WHY = S.memoryTileEntry.offText }
  Rows.WhyKeep(S.memoryTileEntry)
  S.groupsEntry = Entry(L["GROUPS_TITLE"], L["GROUPS_OPT_DESC"])
  S.recipientsEntry = Entry(L["RM_OPT_BUTTON"], L["RM_OPT_BUTTON_DESC"])
  S.dashEntry.tab, S.memoryTileEntry.tab = "general", "general"
  S.groupsEntry.tab, S.recipientsEntry.tab = "general", "general"
  -- The 7-day card's: what it adds up, or, while History is off, why it
  -- has nothing to (Dash.Week). Every General text stands under the two
  -- cards, never over them (Insp.Room).
  S.weekEntry = Entry(L["OPT_WEEK_TITLE"], L["OPT_WEEK_DESC"])
  S.weekEntry.onText = S.weekEntry.text
  S.weekEntry.offText = L["OPT_WEEK_OFF"]
  S.weekEntry.tab = "general"
  S.idle.mail = Entry(L["OPT_ARRANGE_BUTTON"], L["ARRANGE_TIP"])
  S.idle.send = Entry(L["OPT_RECIPIENT_PIN_TITLE"], L["OPT_RECIPIENT_PIN_DESC"])
  S.idle.window = Entry(L["OPT_STYLE_TITLE"], L["OPT_STYLE_DESC"])
  S.idle.minimap = Entry(L["OPT_MINIMAP_TITLE"], L["OPT_MINIMAP_DESC"])

  Tabs.Build(frame)

  -- The body: the list and the inspector, and the gap between them, as one
  -- place the pointer can be (see the inspector's rule). Motion only.
  local top = TOP + TAB_H + BODY_GAP
  local body = CreateFrame("Frame", nil, frame)
  body:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE, -top)
  body:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -EDGE, -top)
  body:SetHeight(300)
  body:EnableMouse(true)
  if body.SetPropagateMouseClicks then body:SetPropagateMouseClicks(true) end
  body:SetScript("OnLeave", BodyLeave)
  S.body = body

  -- Both on the list surface the main window's panels use, so every skin
  -- already knows how to paint them.
  local list = CreateFrame("Frame", nil, body, "BackdropTemplate")
  list:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
  list:SetSize(LIST_W, 300)
  T.ApplyList(list)
  local insp = CreateFrame("Frame", nil, body, "BackdropTemplate")
  insp:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)
  insp:SetSize(INSP_W, 300)
  T.ApplyList(insp)
  S.list, S.insp = list, insp
  Insp.Build(insp)
  -- General's cards, over the two on its tab.
  Dash.Build(body)
  Dash.Week.Build(body)

  local need = 0
  for i = 1, #TABS do
    local key = TABS[i].key
    local page = CreateFrame("Frame", nil, list)
    page:SetPoint("TOPLEFT", list, "TOPLEFT", 1, -1)
    page:SetPoint("TOPRIGHT", list, "TOPRIGHT", -1, -1)
    page:Hide()
    local col = Rows.Column(page)
    local first, firstEntry = #S.cells + 1, #S.entries + 1
    S.groupNow = nil
    Pages[key](col)
    S.tabCells[key] = { first, #S.cells }
    -- General's texts stand under its card (Layout).
    if key == "general" then
      for e = firstEntry, #S.entries do S.entries[e].tab = "general" end
    end
    local h = -col.y + LIST_PAD
    page:SetHeight(h)
    S.pages[key], S.cols[key], S.pageH[key] = page, col, h
    if Rows.PageNeed(key) > need then need = Rows.PageNeed(key) end
  end
  S.listNeed = need

  S.refresh[#S.refresh + 1] = State.Inheritance
  S.refresh[#S.refresh + 1] = State.Minimap
  S.refresh[#S.refresh + 1] = State.Memory
  S.refresh[#S.refresh + 1] = State.HistoryHolds
  S.refresh[#S.refresh + 1] = State.Tone
  S.refresh[#S.refresh + 1] = State.RowLayout
  S.refresh[#S.refresh + 1] = State.BarSays
  S.refresh[#S.refresh + 1] = State.Hidden
  S.refresh[#S.refresh + 1] = State.Takes
  S.refresh[#S.refresh + 1] = State.Arrange
  S.refresh[#S.refresh + 1] = State.Lists
  S.refresh[#S.refresh + 1] = Ctx.PaintExtra
  S.refresh[#S.refresh + 1] = State.Postbox
  -- The Mail tab's window reads the category buttons again on every open:
  -- a group may have been made or renamed meanwhile.
  S.refresh[#S.refresh + 1] = function() S.gridStale = true end

  Footer.Build(frame, body)
  -- Find a setting, in the title bar, before the skins' first pass.
  Find.Build(frame)
  frame:HookScript("OnHide", PanelHide)
  -- The two title-bar cogs wear the accent while this window is open
  -- (Theme.PaintCog): painted again as it opens and closes, and only then.
  -- Every way in shows this frame, so its opening is where the cogs' news
  -- dot goes for good (Core/WhatsNew.lua, WN.OptionsOpened; it repaints
  -- the cogs itself when it does).
  local function Cogs()
    local th = ns.Theme
    if th and th.RepaintCog then th.RepaintCog() end
  end
  frame:HookScript("OnShow", function()
    local news = ns.WhatsNew
    if news and news.OptionsOpened then news.OptionsOpened() end
    Cogs()
  end)
  frame:HookScript("OnHide", Cogs)

  -- Let an active host-UI skin restyle the panel like the main window.
  -- ElvUI's skin has no ApplyWindow, so testing only for that left the
  -- options panel wearing Postbox's gold chrome while Skin.Refresh below
  -- ElvUI-skinned every control inside it. Same expression as
  -- Core/RecipientManager.lua.
  local applyWindow = ns.Skin and (ns.Skin.ApplyWindow or ns.Skin.Apply)
  if applyWindow then applyWindow(frame) end

  Panel._frame = frame
  return frame
end

-------------------------------------------------------------
-- Public API
-------------------------------------------------------------

-- /postbox debug lands here: builds the panel if this is the first touch,
-- then opens the same bug-report window the status band does.
function Panel.ToggleBugReport()
  Build()
  if Panel._toggleBugReport then Panel._toggleBugReport() end
end

-- /postbox debug text: what the game itself reports of the texts whose look
-- the headless checks cannot see, in every Postbox window that is shown --
-- one line each (Theme.DescribeText), in the bug report's box to copy. Each
-- caption of a control (a window or options tab, a view plate, a Send tab or
-- Manage Recipients tile, a button) has a line of its own, and so do the
-- options' footer and tiles and the arrange inspector's words; every other
-- text has one line for each look it is drawn in, with how many share it.
-- Built on demand; nothing is kept.
function Panel.ShowTextReport()
  local frame = Build()
  local T = ns.Theme
  if not (T and T.DescribeText) then return end
  local lines = {}
  local skin = ns.Skin
  local function Ask(fn)
    local f = skin and skin[fn]
    if type(f) ~= "function" then return "-" end
    local ok, v = pcall(f)
    return ok and tostring(v) or "?"
  end
  lines[1] = string.format("Postbox %s | style %s | Mode %s | accent %s | font %s %s | outline %s | halo %s | UI scale %.3f",
    tostring(ns.VERSION), tostring(ns.SkinAppliedBy or "own"), Ask("GetMode"), Ask("GetAccentKey"), Ask("GetFont"),
    Ask("GetTextScale"), Ask("GetOutline"), tostring(T.HaloGeneration and T.HaloGeneration() or "?"),
    UIParent and UIParent:GetEffectiveScale() or 0)
  -- The texts given a line of their own, left out of the looks after.
  local listed = {}
  local function One(fs, where)
    if not fs then return end
    listed[fs] = true
    local line = T.DescribeText(fs, where)
    if line then lines[#lines + 1] = line end
  end
  -- A control's caption: its own text, and no other the control holds.
  local function Caption(parent, region)
    if parent.Text ~= region or listed[region] then return false end
    listed[region] = true
    return true
  end
  local function Rest(_, region) return not listed[region] end
  -- A window: its captions one by one, then its other texts by look.
  local function Window(root, where)
    T.DescribeTexts(root, where, lines, Caption)
    T.DescribeTexts(root, where .. " text", lines, Rest, true)
  end

  local main = ns.MailboxUI and ns.MailboxUI._frame
  if main and main:IsVisible() then
    local state = ns.MailboxUI._state
    local tab = state and state.activeTab
    Window(main, (tab == "send") and "main send" or "main")
  else
    lines[#lines + 1] = "main: not shown"
  end
  if frame:IsVisible() then
    for key, plate in pairs(S.plates) do One(plate.Text, "options tab " .. tostring(key)) end
    local f = S.footer
    if f then
      local foot = { f.resetText, f.bugText, f.newsText, f.version }
      for i = 1, #foot do One(foot[i], "options footer") end
    end
    for i = 1, #S.tiles do
      local tile = S.tiles[i]
      One(tile.Title, "options tile")
      One(tile.Sub, "options tile")
    end
    Window(frame, "options")
  else
    lines[#lines + 1] = "options: not shown"
  end
  -- Postbox's other windows, each where it is shown: Mail Memory, Manage
  -- Recipients, Character Groups and What's new (the bug report window is
  -- where this is written).
  local others = {
    { _G.PostboxMailMemoryFrame, "memory" },
    { _G.PostboxRecipientManagerFrame, "recipients" },
    { _G.PostboxCharacterGroupsFrame, "groups" },
    { _G.PostboxWhatsNewFrame, "news" },
  }
  for i = 1, #others do
    local win, where = others[i][1], others[i][2]
    if win and win.IsVisible and win:IsVisible() then
      Window(win, where)
    else
      lines[#lines + 1] = where .. ": not shown"
    end
  end
  local insp = ns.Arrange and ns.Arrange._insp
  if insp and insp:IsVisible() then
    T.DescribeTexts(insp, "inspector", lines)
  else
    lines[#lines + 1] = "inspector: not shown"
  end
  BugReport.ShowText(frame, table.concat(lines, "\n"))
end

-- The tab the panel shows; kept for the session, so the panel reopens where
-- it was left. "memory", the Mail Memory tab's id before General took its
-- place, is General, and so is any tab there is no more of ("alerts").
function Panel.SelectTab(key)
  if key == "memory" then key = "general" end
  if not S.pages[key] then key = "general" end
  S.tab = key
  if not S.frame then return end
  -- A row left washed on the page going away would still be washed when
  -- that page came back.
  -- A search pick's mark stops, here as when a tab is chosen by hand (a
  -- new pick marks its row after this).
  Find.Stop()
  local washed = S.washed
  if washed and washed.Wash then washed.Wash:Hide() end
  S.washed = nil
  Tabs.Select(key)
  Dash.Place(key)
  Ctx.Show(key)
  Insp.SetTab(key)
  -- The Send tab's Manage Recipients says how many there are, counted
  -- once an open, when the tab first comes up (State.Lists).
  if key == "send" then State.Lists() end
end

-- Re-reads every control from its source of truth. The panel does this on
-- every open anyway; this exists for state that changes WHILE the panel is
-- up -- a reset button, a shift-drag turning a preset into Custom. The
-- inspector keeps what it was showing.
function Panel.RefreshControls()
  local frame = S.frame
  if not (frame and frame:IsShown()) then return end
  -- The summary's words are made again with the controls (Dash).
  S.openGen = (S.openGen or 0) + 1
  Refresh()
  Rows.Fit()
  Tabs.Fit()
  Footer.Fit()
  Find.Refresh()
  Layout()
  Ctx.Paint(S.tab)
  Insp.Repaint()
end

-- The accent or the palette moved (Theme.RepaintAccentIcons, as Mail
-- Memory's and Manage Recipients' RepaintLook): a grey row's reason, in
-- the accent's text tone, made again in the new one and the text on show
-- said again. Nothing while the panel is unbuilt or hidden (it is hidden
-- through its whole build), one comparison while the tone has not moved;
-- Rows.WhyFresh takes the new tone before it remakes anything, so a call
-- inside a repaint already under way finds nothing moved.
function Panel.RepaintLook()
  local frame = S.frame
  if not (frame and frame:IsShown()) then return end
  Panel.PaintNews()
  if Rows.WhyFresh() and S.shown then Insp.Repaint() else Ctx.Readout() end
end

-- Arrange columns and buttons: the arrange mode on the Postbox window, the
-- way its own mark beside the cog opens it -- which brings the Mail tab
-- forward first when the Send tab is showing. Called through the mark
-- itself, at click time, so whatever that mark does, this does. Away from
-- a mailbox, the window opens as its preview (MailboxUI.OpenPreview) beside
-- this panel, already arranging. Either way the panel steps aside while the
-- mode is open and comes back where it stood when it ends
-- (Panel.StepAside), and Done leaves the preview up as Test mail's.
function Panel.Arrange()
  local toggle = State.ArrangeToggle()
  if not toggle then
    local UI = ns.MailboxUI
    if UI and type(UI.OpenPreview) == "function" then UI.OpenPreview(true, S.frame) end
    return
  end
  local AR = ns.Arrange
  local active = AR and AR.host ~= nil and AR.host.toggle == toggle
  if not active and type(toggle.Click) == "function" then toggle:Click("LeftButton") end
end

-- Shown where it is closed, raised where it is open: /postbox, and the
-- page under the game's Settings.
function Panel.Open()
  local frame = S.frame
  if frame and frame:IsShown() then
    frame:Raise()
    return
  end
  Panel.Toggle(nil)
end

-- What's new's places that name a setting (Core/WhatsNew.lua, section 2e):
-- the panel opened where it is closed (Panel.Open), then what Find a
-- setting's pick of that setting does (Find.Pick): `tab` selected and the
-- row whose title is L[rowKey] marked with search's own mark, or, for
-- `tab` "arrange", arranging opened on the card of the column `rowKey`
-- (Arrange's AR.COLUMNS). Without `rowKey`, or where this client offers
-- no such row, the tab alone. Looked up in the index search keeps (Find.
-- Index); answers whether the row or card was found.
function Panel.Reveal(tab, rowKey)
  Panel.Open()
  if not S.frame then return false end
  local arrange = tab == "arrange"
  local want = rowKey and (arrange and rowKey or L[rowKey]) or nil
  local list = want and Find.Index() or nil
  for i = 1, list and #list or 0 do
    local e = list[i]
    -- A row's own line, or a card's: never a choice, a switch or a group.
    if e.row == nil and e.toggle == nil and e.span == nil and e.pick == nil then
      local hit
      if arrange then
        hit = e.arrange == "column" and e.id == want
      else
        hit = e.tab == tab and not e.head and e.cell and e.cell.entry and e.cell.entry.title == want
      end
      if hit then
        Find.Pick(e, "link")
        return true
      end
    end
  end
  if not arrange then Panel.SelectTab(tab) end
  return false
end

-------------------------------------------------------------
-- Where the panel stands
--
-- Every open places it beside what opened it, by one rule (`from`, and
-- `opener`, the frame it opened from): right of the Postbox window from its
-- cog, the inbox's or the preview's, wherever that window stands (in its
-- panel slot when docked); below Mail Memory's window from its cog; left
-- of the minimap from the icon; and from anywhere else (/postbox, the
-- game's Settings page) the screen's middle. Nothing is remembered: a drag
-- lasts while the panel stays open, and the next open is beside its opener
-- again (Helpers.PlaceBeside).
--
-- While Window position is Beside game windows, the panel stands by its window: it
-- is held by the window's facing edge (Helpers.PlaceBeside's `attach`), so
-- the client carries it along as the window moves, resizes, re-docks or
-- changes scale, and a setting here that reshapes the window visibly does
-- so beside the panel. Nothing is added to the window, hooked on it or
-- written to it: only the panel's own anchor names the window. The
-- minimap and the middle have nothing to stand by, except the preview
-- window that Test mail or arranging opens beside the panel
-- (MailboxUI.OpenPreview): the panel then stands by that window, on the
-- side opposite the one it took (Panel.StandBeside). A drag of the panel,
-- docking turned off, or the window it stands by hiding lets it go,
-- anchored to the screen where it stands, until it next opens; with
-- docking off it opens beside its opener and stays put.
-------------------------------------------------------------
local OPEN_SIDE = { main = "right", minimap = "left", memory = "below" }

-- The openers the panel stands by: the windows, never the minimap.
Place.FOLLOWS = { main = true, memory = true, preview = true }

-- Whether the panel stands by its opener: a window it follows, on screen,
-- and docking on.
function Place.Follows()
  local opener = S.opener
  if not (opener and Place.FOLLOWS[S.from] and opener:IsVisible()) then return false end
  local UI = ns.MailboxUI
  return UI and type(UI.GetOption) == "function" and UI.GetOption("gridDock") and true or false
end

-- Beside the opener, on its key's side (or the preview's own), held by it
-- where it stands by it.
function Place.Put(frame)
  local side = S.opener and (S.side or OPEN_SIDE[S.from]) or nil
  local held = Place.Follows()
  S.took = ns.Core.UI.Helpers.PlaceBeside(frame, S.opener, side, S.took, held)
  S.standBy = held and S.opener or nil
  if held then Place.Hear(S.opener) end
end

-- Let go of the window it stands by: anchored to the screen where it
-- stands now, so nothing the window does later moves it.
function Place.Loose()
  if not S.standBy then return end
  S.standBy = nil
  local frame = S.frame
  if frame then ns.Core.UI.Helpers.PinFrameTopLeft(frame) end
end

-- The window it stands by hiding lets it go (a mailbox closing, Mail
-- Memory closed): one OnHide hook per window for the session, which reads
-- nothing of the window and writes only the panel's anchor.
Place.heard = setmetatable({}, { __mode = "k" })
function Place.Hear(window)
  if Place.heard[window] or type(window.HookScript) ~= "function" then return end
  Place.heard[window] = true
  window:HookScript("OnHide", function(self)
    if S.standBy == self then Place.Loose() end
  end)
end

-- Window position set to Where I leave it while the panel stands by a window:
-- let go where it stands.
function Panel.DockChanged()
  if not Place.Follows() then Place.Loose() end
end

-- After a reset (the footer's AfterReset): the window the panel stands by
-- may have gone back to its default place, and the panel itself changed
-- size and scale. Placed beside it again as an open places it, the side it
-- took kept while that has room, so nothing is carried off the screen;
-- standing by nothing (dragged, or docking off), it stays where it stands,
-- whole on the screen.
function Place.Settle()
  local frame = S.frame
  if not (frame and frame:IsShown()) then return end
  if S.standBy and Place.Follows() then
    Place.Put(frame)
  else
    ns.Core.UI.Helpers.KeepOnScreen(frame)
  end
end

-- Let go of the window it stands by, from outside: the preview placed again
-- beside the panel (MailboxUI.PlacePreviewAgain), which must not carry the
-- panel along while it moves.
function Panel.LetGo()
  Place.Loose()
end

-- One side panel at a time. While a window arranges, the arrange mode's
-- card stands beside it, so the panel steps aside (`on`, from AR.Enter):
-- hidden, and nothing else -- it keeps its place, its anchor to the window
-- it stands by, its tab, and Test mail it turned on (PanelHide runs only
-- what a hide needs). When the mode ends, however it ends (AR.Leave), it
-- comes back exactly where it stood, a place it was dragged to included,
-- with every control read again: the mode may have changed what they show.
-- Unless the mode ended because its window went away for good (`gone`: the
-- mailbox closed under it): then the panel closes, as the player's own close
-- would, rather than come back over an empty screen.
function Panel.StepAside(on, gone)
  local frame = S.frame
  if not frame then return end
  if on then
    if S.aside or not frame:IsShown() then return end
    S.aside = true
    frame:Hide()
    return
  end
  if not S.aside then return end
  S.aside = nil
  if gone then
    PanelClosed()
    return
  end
  frame:Show()
  frame:Raise()
  Panel.RefreshControls()
end

function Panel.Toggle(anchor, from)
  local frame = Build()
  -- Opened while a window arranges (the window's cog, /postbox, the
  -- minimap): the mode finishes first, and a panel that stood aside for it
  -- comes back where it stood (Panel.StepAside) and is only raised.
  local AR, aside = ns.Arrange, S.aside
  if AR and AR.host and type(AR.Leave) == "function" then AR.Leave() end
  -- Aside with no mode open is never left standing.
  if S.aside then Panel.StepAside(false) end
  if aside and frame:IsShown() then
    frame:Raise()
    return
  end
  if frame:IsShown() then
    frame:Hide()
    return
  end
  -- What it opens from, for this open. An opener not on screen is no
  -- opener: the middle, as from anywhere else.
  if anchor and OPEN_SIDE[from] and anchor.IsVisible and anchor:IsVisible() then
    S.opener, S.from = anchor, from
  else
    S.opener, S.from = nil, "center"
  end
  Place.Loose()
  S.side, S.took = nil, nil
  -- Counted again when General is next shown, and the summary's words made
  -- again in the fonts as they now stand (Dash).
  S.sendText = nil
  S.openGen = (S.openGen or 0) + 1
  -- Mail Memory's cog opens General, where Mail Memory's settings are.
  if S.from == "memory" then S.tab = "general" end
  Refresh()
  Place.Put(frame)
  frame:Show()
  frame:Raise()
  if ns.Skin and ns.Skin.Refresh then ns.Skin.Refresh(frame) end
  -- Measured after the skin has re-fonted what it re-fonts.
  Rows.Fit()
  Tabs.Fit()
  Footer.Fit()
  Find.Open()
  Layout()
  -- Fitted to the screen again (its size may have changed since), and put
  -- back where it opens if that moved its scale.
  local T = ns.Theme
  if T and type(T.FitToScreen) == "function" then T.FitToScreen(frame) end
  -- Placed again at its size and scale as they now stand, the side chosen
  -- afresh: the side with room, and the clamp, depend on both.
  S.took = nil
  Place.Put(frame)
  Panel.SelectTab(S.tab)
end

-- The preview window opened beside the panel (MailboxUI.OpenPreview), on
-- the side of it opposite `side`: whatever the panel was opened from, it
-- stands by that window from now on, on `side`, while docking is on.
function Panel.StandBeside(window, side)
  local frame = S.frame
  if not (frame and frame:IsShown() and window) then return end
  Place.Loose()
  S.opener, S.from, S.side, S.took = window, "preview", side, side
  -- Held where it stands: placing it again would move the whole panel by
  -- the rounding of the preview's edge, every line of it with it.
  if Place.Follows() and ns.Core.UI.Helpers.HoldWhereItStands(frame, window, side) then
    S.standBy = window
    Place.Hear(window)
  end
end
