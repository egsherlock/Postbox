local _, ns = ...

-- =====================================================================
-- Postbox :: Options > Minimap
-- ---------------------------------------------------------------------
-- The Minimap tab (Pages.minimap), built in this file of its own on the
-- options panel's sections (Core/OptionsPanel.lua hands them over as
-- Panel.Inner; that file stays clear of the 200 locals a chunk may hold).
-- The drawing it was built from is the f125 batch's M16, card 2 ("Tiles
-- with their own key"), on the f120 batch's M14.
--
-- Top to bottom: the switch; When it shows, the four kinds of mail side
-- by side as tiles -- New mail, Mail waiting here, Mail on other
-- characters, Nothing waiting, in the order the rule reads them -- each the
-- kind's icon as the map draws it (its icon, look, color, glow and pulse,
-- shadow) on a patch of the minimap's ground, its name under it; at its
-- top left a tick that says whether the kind shows (cleared, it is Hidden
-- and keeps the look it had: MinimapButton's SetShown; New mail always
-- shows, its tick gray), at its top right the adjust key that opens the
-- kind's card under the tile: the kind's own icon (every kind but New
-- mail), how strongly it shows (its looks as pictures), its color
-- (swatches), its glow's color and pulse while it is Glowing, its shadow,
-- and its nudge once it has an icon of its own. Then Icon: Icon style,
-- Count on icon and Count size, the expiring-mail marker as one box whose
-- card holds what its rows held (Marker on the icon, Shape, Color, Anchor,
-- Offset X and Offset Y), EllesmereUI's line or Size, Position and Lock on
-- Postbox's own button, and the line that says what Ctrl-click does. The
-- tiles are the tab's pictures: the inspector beside them draws nothing
-- and says the words of what the pointer is on, from its top. A choice
-- pointed at in a card shows on its kind's tile before it is picked,
-- saving nothing.
--
-- Every control writes what the control it replaced wrote (MinimapButton,
-- sections 8 and 8b); the tick writes the kind's look, Hidden or the one
-- it kept. A kind's own Glow color, Pulse and Shadow fall back to the
-- shared ones until set (MinimapButton 1d): those keep what a player had,
-- and are what every kind wears until it is given its own. Reset this tab
-- clears every one, the kinds' own and the shared, as it clears every
-- other setting of the tab.
--
-- Light: nothing here runs while the panel is closed, and the tiles' one
-- pulse stops with the page. One card for the kinds and one for the
-- marker, each made the first time it opens and filled again for whatever
-- it opens on; their controls are made once with them and share their
-- scripts (no closure per open, per hover or per tile). A pointer on a
-- control repaints only its kind's tile.
-- =====================================================================

local Panel = ns.OptionsPanel
local L = ns.L
local I = Panel.Inner
local S, Rows, Ctx, Insp, Pages, State, Tip = I.S, I.Rows, I.Ctx, I.Insp, I.Pages, I.State, I.Tip

-- The numbers. The adjust key is a play key's size (Rows.Play). The cards:
-- 236 wide, 12 in from their edges; the kind's name over what it holds;
-- the looks' pictures, the swatches, the steps, the stepper arrows. The
-- tiles (M16): four across the row's room, 91 x 54 and four apart, the
-- icon at 26, the tick and the key two in from the tile's corners; the
-- row 4 over them, the name 5 under them and 6 under the name.
local K = {
  ADJ_W = 26,
  CARD_W = 236, PAD = 12, GAP = 10, CARD_GAP = 2, TITLE_GAP = 8,
  CHIP_W = 38, CHIP_H = 32, CHIP_GAP = 5, CHIP_ICON = 24,
  SWATCH = 18, SWATCH_PITCH = 26, OWN_ICON = 14,
  STEP_H = 18, STEP_GAP = 4, STEP_PAD = 10,
  ARROW = 14, ARROW_GAP = 2, LABEL_GAP = 6,
  SHAPE_W = 30, SHAPE_H = 24, SHAPE_GAP = 6, SHAPE_ICON = 48,
  DOT = 12, DOT_GAP = 4,
  FACE_MARK = 40,
  TILE_W = 91, TILE_H = 54, TILE_GAP = 4, TILE_ICON = 26, TILE_INSET = 2,
  TILE_TOP = 4, CAP_GAP = 5, CAP_FOOT = 6, RING = 2,
  -- The minimap's own average value, as the tiles stand on.
  GROUND = { 0.40, 0.41, 0.38 },
}
K.INNER = K.CARD_W - 2 * K.PAD

local KINDS = { "new", "here", "alts", "none" }
local WORDS = {
  new = { "OPT_MINIMAP_LOOK_NEW_TITLE", "OPT_MINIMAP_LOOK_NEW_DESC" },
  here = { "OPT_MINIMAP_LOOK_HERE_TITLE", "OPT_MINIMAP_LOOK_HERE_DESC" },
  alts = { "OPT_MINIMAP_LOOK_ALTS_TITLE", "OPT_MINIMAP_LOOK_ALTS_DESC" },
  none = { "OPT_MINIMAP_LOOK_NONE_TITLE", "OPT_MINIMAP_LOOK_NONE_DESC" },
}
-- The names the tab already has, by id.
local NAMES = {
  look = { glow = "OPT_MINIMAP_LOOK_GLOW", lit = "OPT_MINIMAP_LOOK_LIT", dim = "OPT_MINIMAP_LOOK_DIM",
    small = "OPT_MINIMAP_LOOK_SMALL", hide = "OPT_MINIMAP_LOOK_HIDE" },
  color = { own = "OPT_MINIMAP_COLOR_OWN", gray = "OPT_MINIMAP_COLOR_GRAY", blue = "OPT_MINIMAP_COLOR_BLUE",
    green = "OPT_MINIMAP_COLOR_GREEN", purple = "OPT_MINIMAP_COLOR_PURPLE", gold = "OPT_MINIMAP_GLOWCOLOR_GOLD",
    class = "OPT_COLOR_CLASS", custom = "OPT_MINIMAP_GLOWCOLOR_CUSTOM", red = "OPT_MINIMAP_MARKERCOLOR_RED",
    accent = "OPT_MINIMAP_GLOWCOLOR_ACCENT", white = "OPT_MINIMAP_GLOWCOLOR_WHITE" },
  pulse = { off = "OPT_MINIMAP_PULSE_OFF", gentle = "OPT_MINIMAP_PULSE_GENTLE", steady = "OPT_MINIMAP_PULSE_STEADY",
    strong = "OPT_MINIMAP_PULSE_STRONG" },
  shape = { dot = "OPT_MINIMAP_MARKER_DOT", ring = "OPT_MINIMAP_MARKER_RING", square = "OPT_MINIMAP_MARKER_SQUARE",
    bar = "OPT_MINIMAP_MARKER_BAR", exclamation = "OPT_MINIMAP_MARKER_EXCLAMATION",
    triangle = "OPT_MINIMAP_MARKER_TRIANGLE" },
  anchor = { TOPLEFT = "OPT_MINIMAP_ANCHOR_TL", TOP = "OPT_MINIMAP_ANCHOR_T", TOPRIGHT = "OPT_MINIMAP_ANCHOR_TR",
    LEFT = "OPT_MINIMAP_ANCHOR_L", CENTER = "OPT_MINIMAP_ANCHOR_C", RIGHT = "OPT_MINIMAP_ANCHOR_R",
    BOTTOMLEFT = "OPT_MINIMAP_ANCHOR_BL", BOTTOM = "OPT_MINIMAP_ANCHOR_B", BOTTOMRIGHT = "OPT_MINIMAP_ANCHOR_BR" },
  -- The styles, as the Icon style list named them: each "clean" restyle
  -- the original's name and the clean suffix, the sealed family one name
  -- numbered (Sealed letter 3 a key of its own).
  style = { letter = "OPT_MINIMAP_ICON_LETTER", sealed = "OPT_MINIMAP_ICON_SEALED",
    stamped = "OPT_MINIMAP_ICON_STAMPED", stampedclean = "OPT_MINIMAP_ICON_STAMPED_B",
    weathered = "OPT_MINIMAP_ICON_WEATHERED", bundle = "OPT_MINIMAP_ICON_BUNDLE", open = "OPT_MINIMAP_ICON_OPEN",
    scroll = "OPT_MINIMAP_ICON_SCROLL", seal = "OPT_MINIMAP_ICON_SEAL", parcel = "OPT_MINIMAP_ICON_PARCEL",
    mailbag = "OPT_MINIMAP_ICON_MAILBAG", satchel = "OPT_MINIMAP_ICON_SATCHEL", quill = "OPT_MINIMAP_ICON_QUILL",
    pillar = "OPT_MINIMAP_ICON_PILLAR", stone = "OPT_MINIMAP_ICON_STONE", wood = "OPT_MINIMAP_ICON_WOOD",
    gold = "OPT_MINIMAP_ICON_GOLD", blizzard = "OPT_MINIMAP_ICON_BLIZZARD", postbox = "OPT_MINIMAP_ICON_POSTBOX" },
  clean = { letterclean = "letter", bundleclean = "bundle", parcelclean = "parcel", pillarclean = "pillar",
    stoneclean = "stone", woodclean = "wood", goldclean = "gold" },
}

-- The sections of this file, declared together so each reaches the others.
local Draw, Pop, Kinds, Card, Mark = {}, {}, {}, {}, {}

local function MB() return ns.MinimapButton end

-- A whole number signed ("+2", "-1", "0"), made once each; and a nudge's
-- two ("0, +2"), made once each pair.
local signed, pairWords = {}, {}
local function Signed(v)
  local s = signed[v]
  if not s then
    s = (v > 0) and ("+" .. v) or tostring(v)
    signed[v] = s
  end
  return s
end
local function SignedPair(x, y)
  local key = x * 100 + y
  local s = pairWords[key]
  if not s then
    s = Signed(x) .. ", " .. Signed(y)
    pairWords[key] = s
  end
  return s
end

-------------------------------------------------------------
-- Draw: the cards' pictures, swatches and steps
--
-- Plain drawings of Postbox's own, as the tiles are, so each reads the
-- same in every look: a ground, a quiet chrome edge, and the accent's
-- mark tone round the one that is chosen (two units). Under the pointer a
-- faint wash; set aside for now, at 40%,
-- its tooltip saying why. Each control a Button carrying what it is
-- (`what`, `id`), its scripts the section's own.
-------------------------------------------------------------

-- Four edges `t` thick inside `owner`'s rect, of white art to tint.
function Draw.Ring(owner, t, layer, sub)
  local r = {}
  for i = 1, 4 do
    local tex = owner:CreateTexture(nil, layer or "OVERLAY", nil, sub or 0)
    tex:SetTexture(I.WHITE)
    r[i] = tex
  end
  r[1]:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, 0)
  r[1]:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, 0)
  r[1]:SetHeight(t)
  r[2]:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", 0, 0)
  r[2]:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, 0)
  r[2]:SetHeight(t)
  r[3]:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, -t)
  r[3]:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", 0, t)
  r[3]:SetWidth(t)
  r[4]:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, -t)
  r[4]:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, t)
  r[4]:SetWidth(t)
  return r
end

function Draw.Shown(ring, on)
  for i = 1, 4 do ring[i]:SetShown(on) end
end

-- The accent's mark tone on a ring, as it is now.
function Draw.Accent(ring)
  local T = ns.Theme
  local r, g, b
  if T.GetAccentTone then r, g, b = T.GetAccentTone("mark") else r, g, b = T.GetAccent() end
  for i = 1, 4 do ring[i]:SetVertexColor(r, g, b, 1) end
end

function Draw.Chrome(ring, a)
  for i = 1, 4 do ns.Theme.FillChrome(ring[i], a) end
end

-- A control: `w` x `h`, a quiet chrome back (the palette's, light or
-- dark), a ground over it where the control has one of its own (a color,
-- the minimap's ground under a picture: Draw.Fill), its edge, a wash, the
-- chosen mark over all, and a holder clipped to it for what it draws.
function Draw.Control(parent, w, h, script)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  if b.SetClipsChildren then b:SetClipsChildren(true) end
  local back = b:CreateTexture(nil, "BACKGROUND", nil, -8)
  back:SetAllPoints()
  ns.Theme.FillChrome(back, 0.08)
  b.Back = back
  local ground = b:CreateTexture(nil, "BACKGROUND", nil, -7)
  ground:SetAllPoints()
  ground:SetTexture(I.WHITE)
  ground:Hide()
  b.Ground = ground
  b.Edge = Draw.Ring(b, 1, "BORDER", 0)
  Draw.Chrome(b.Edge, 0.28)
  local wash = b:CreateTexture(nil, "BORDER", nil, 1)
  wash:SetAllPoints()
  ns.Theme.FillChrome(wash, 0.10)
  wash:Hide()
  b.Wash = wash
  local art = CreateFrame("Frame", nil, b)
  art:SetAllPoints()
  b.Art = art
  -- The chosen mark over the art.
  local over = CreateFrame("Frame", nil, b)
  over:SetAllPoints()
  over:SetFrameLevel(art:GetFrameLevel() + 2)
  b.Mark = Draw.Ring(over, K.RING, "OVERLAY", 7)
  Draw.Shown(b.Mark, false)
  b:SetScript("OnEnter", script.enter)
  b:SetScript("OnLeave", script.leave)
  b:SetScript("OnClick", script.click)
  return b
end

-- A control painted chosen or not, live or set aside (`off`, a reason's
-- locale key).
function Draw.State(b, chosen, off)
  b.off = off
  b:SetAlpha(off and 0.4 or 1)
  local dot = b.Dot
  if dot then
    -- A round swatch's ring: the accent's disc round its color.
    if chosen then
      local T = ns.Theme
      local r, g, bl
      if T.GetAccentTone then r, g, bl = T.GetAccentTone("mark") else r, g, bl = T.GetAccent() end
      dot:SetVertexColor(r, g, bl, 1)
    end
    dot:SetShown(chosen and true or false)
    return
  end
  if chosen then Draw.Accent(b.Mark) end
  Draw.Shown(b.Mark, chosen and true or false)
end

-- A frame filling `holder`, for what is drawn in it: a frame that clips
-- (SetClipsChildren) clips its child frames' regions, not its own.
function Draw.Inner(holder)
  local inner = CreateFrame("Frame", nil, holder)
  inner:SetAllPoints(holder)
  return inner
end

-- A figure set PaintKind draws on: the icon, and where asked its glow,
-- pulse and shadow, made once on `holder`.
function Draw.Figure(holder, glow, shadow)
  local set = { holder = holder, still = true }
  if shadow then
    local tex = holder:CreateTexture(nil, "BACKGROUND", nil, -1)
    tex:SetPoint("CENTER", holder, "CENTER", 0, -1)
    tex:SetTexture(I.GLOW_TGA)
    tex:SetVertexColor(0, 0, 0)
    tex:Hide()
    set.shadow = tex
  end
  if glow then
    local tex = holder:CreateTexture(nil, "BACKGROUND", nil, 0)
    tex:SetPoint("CENTER", holder, "CENTER", 0, 0)
    tex:SetTexture(I.GLOW_TGA)
    tex:SetBlendMode("ADD")
    tex:Hide()
    set.glow = tex
    -- Its pulse, as the map's (MinimapButton.PulseTo sets its pace).
    local pulse = tex:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.55)
    fade:SetDuration(1.6)
    fade:SetSmoothing("IN_OUT")
    pulse.__pbFade = fade
    set.pulse = pulse
  end
  local icon = holder:CreateTexture(nil, "ARTWORK")
  icon:SetPoint("CENTER", holder, "CENTER", 0, 0)
  set.icon = icon
  return set
end

-- Hidden: an empty square in the quiet chrome, a slash across it where
-- the client turns textures.
function Draw.Hidden(holder, inset, slash)
  local box = CreateFrame("Frame", nil, holder)
  box:SetPoint("TOPLEFT", holder, "TOPLEFT", inset, -inset)
  box:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -inset, inset)
  Draw.Chrome(Draw.Ring(box, 1, "ARTWORK", 0), 0.45)
  if slash then
    local bar = box:CreateTexture(nil, "ARTWORK", nil, 1)
    bar:SetTexture(I.WHITE)
    bar:SetPoint("CENTER", box, "CENTER", 0, 0)
    ns.Theme.FillChrome(bar, 0.45)
    if bar.SetRotation then
      bar:SetSize(slash, 1)
      bar:SetRotation(0.785)
    else
      bar:Hide()
    end
  end
  box:Hide()
  return box
end

-- A control's own ground: a color, or none (the chrome back alone, and on
-- a swatch a plus: Custom with no color picked yet).
function Draw.Fill(b, r, g, b2)
  if r then
    b.Ground:SetVertexColor(r, g, b2, 1)
    b.Ground:Show()
    if b.Plus then b.Plus:Hide() end
  else
    b.Ground:Hide()
    if b.Plus then b.Plus:Show() end
  end
end

-- A swatch: `round`, a dot (a glow's color) rather than a square (the
-- icon's).
function Draw.Swatch(parent, round, script)
  local b = Draw.Control(parent, K.SWATCH, K.SWATCH, script)
  if round and b.CreateMaskTexture then
    -- Round all through: the back, the wash and the chosen ring (an accent
    -- disc, Draw.State) on the whole square's circle, the color on a
    -- circle a ring's width inside it. Where the client has no masks, the
    -- square swatch as it is.
    local outer = b:CreateMaskTexture()
    outer:SetTexture(I.ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    outer:SetAllPoints(b)
    b.Back:AddMaskTexture(outer)
    b.Wash:AddMaskTexture(outer)
    local dot = b:CreateTexture(nil, "BACKGROUND", nil, -7)
    dot:SetAllPoints()
    dot:SetTexture(I.WHITE)
    dot:AddMaskTexture(outer)
    dot:Hide()
    b.Dot = dot
    local ground = b.Ground
    ground:SetDrawLayer("BACKGROUND", -6)
    ground:ClearAllPoints()
    ground:SetPoint("TOPLEFT", b, "TOPLEFT", K.RING, -K.RING)
    ground:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -K.RING, K.RING)
    local inner = b:CreateMaskTexture()
    inner:SetTexture(I.ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    inner:SetAllPoints(ground)
    ground:AddMaskTexture(inner)
    for i = 1, 4 do b.Edge[i]:Hide() end
    Draw.Shown(b.Mark, false)
  end
  local plus = ns.Theme.CreateText(b.Art, "secondary")
  plus:SetPoint("CENTER", b, "CENTER", 0, 0)
  plus:SetText("+")
  plus:Hide()
  b.Plus = plus
  return b
end

-- A step with words (Pulse's).
function Draw.Step(parent, w, script)
  local b = Draw.Control(parent, w, K.STEP_H, script)
  local text = ns.Theme.CreateText(b.Art, "secondary")
  text:SetPoint("LEFT", b, "LEFT", 2, 0)
  text:SetPoint("RIGHT", b, "RIGHT", -2, 0)
  text:SetJustifyH("CENTER")
  text:SetWordWrap(false)
  b.Text = text
  return b
end

-- A stepper's arrow: one of the theme's arrows on a small control.
function Draw.Arrow(parent, glyph, script)
  local b = Draw.Control(parent, K.ARROW, K.ARROW, script)
  local T = ns.Theme
  local g = T.Glyph and T.Glyph(b.Art, glyph, nil, "OVERLAY") or nil
  if g then
    g:SetPoint("CENTER", b, "CENTER", 0, 0)
    T.SetColor(g, "textPrimary")
  end
  b.Glyph = g
  return b
end

-- Words in the cards, the inspector's secondary ink.
function Draw.Words(parent, text)
  local fs = ns.Theme.CreateText(parent, "label")
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  if text then fs:SetText(text) end
  return fs
end

-- A picture's name, in a tooltip beside the panel (the options' own, Tip),
-- and why it is set aside where it is: what the inspector does not say.
-- The inspector says what the setting does (Draw.Say).
function Draw.Tip(b, title)
  Tip.Begin(b, title, nil)
  if b.off then ns.Theme.TipLine(L[b.off]) end
  Tip.Show(b)
end

-- The inspector on a control of the open card: its setting's words while
-- the pointer is on it, the card's row's again when it leaves (the row
-- holds the panel meanwhile, Rows.Hold).
function Draw.Say(entry)
  Insp.Show(entry or (Pop.row and Pop.row.entry) or nil)
end

-- An entry for a control of a card, as the rows' are.
function Draw.Entry(titleKey, text)
  local entry = I.Entry(L[titleKey], text)
  entry.stage = "minimap"
  return entry
end

function Draw.Untip(b)
  if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
end

-------------------------------------------------------------
-- Pop: the one card open at a time
--
-- A kind's card under its tile, or the marker's under its box (over either
-- where the screen has no room under it), over the list in the panel's own
-- layer. Closed by Escape (Helpers.RegisterEscPopup), a press anywhere but
-- on it, what opened it, its own icon box's list or the game's color
-- picker, opening the other card, a list opening (the press that opens
-- it), its tile or row going grey, the tab changing and the panel closing.
-- While it is open its tile or row holds the panel as an open list's does
-- (Rows.Hold): the inspector says that kind or row, and the adjust key
-- wears the accent. It unrolls as the lists do in the Postbox
-- look, EllesmereUI's way where its Menus & Popups is on, at once in
-- every other look (Dropdown.Unroll).
-------------------------------------------------------------

function Pop.Card(owner)
  local T = ns.Theme
  local card = CreateFrame("Frame", nil, owner, "BackdropTemplate")
  card:SetWidth(K.CARD_W)
  card:SetClampedToScreen(true)
  card:EnableMouse(true)
  card.__pbPopupAlways = true
  T.ApplyCard(card)
  if T.HoldPopupLayer then T.HoldPopupLayer(card) end
  -- What it holds stands on a holder of its own: a host skin's repaint of
  -- the card fades the card's own textures, never a child's.
  local body = CreateFrame("Frame", nil, card)
  body:SetAllPoints()
  card.Body = body
  card:Hide()
  card:SetScript("OnHide", Pop.Hidden)
  local helpers = ns.Core.UI.Helpers
  if helpers and helpers.RegisterEscPopup then helpers.RegisterEscPopup(card) end
  local skin = ns.Skin
  if skin and type(skin.Refresh) == "function" then pcall(skin.Refresh, card) end
  if skin and type(skin.DressPopup) == "function" then pcall(skin.DressPopup, card) end
  return card
end

-- Under `opener`, its right edge on the opener's; over it where the room
-- under it is too short and the room over it longer (Dropdown's rule).
-- `under` (a kind's tile and its name): under that instead, by its left
-- edge moved `dx` (Kinds.CardX), so a card opened from any of the four
-- stands inside the list.
function Pop.Place(card, opener, under, dx)
  local anchor = under or opener
  local up = false
  local bottom, top = anchor:GetBottom(), anchor:GetTop()
  local height = card:GetHeight() or 0
  if bottom and top and UIParent then
    local own = anchor:GetEffectiveScale() or 1
    local screenTop = (UIParent:GetTop() or 0) * (UIParent:GetEffectiveScale() or 1) / own
    local below, above = bottom - K.CARD_GAP, screenTop - top - K.CARD_GAP
    up = below < height and above > below
  end
  card:ClearAllPoints()
  if under then
    if up then
      card:SetPoint("BOTTOMLEFT", under, "TOPLEFT", dx or 0, K.CARD_GAP)
    else
      card:SetPoint("TOPLEFT", under, "BOTTOMLEFT", dx or 0, -K.CARD_GAP)
    end
  elseif up then
    card:SetPoint("BOTTOMRIGHT", opener, "TOPRIGHT", 0, K.CARD_GAP)
  else
    card:SetPoint("TOPRIGHT", opener, "BOTTOMRIGHT", 0, -K.CARD_GAP)
  end
end

function Pop.Show(card, opener, row, under, dx)
  local open = Pop.card
  if open and open ~= card then open:Hide() end
  ns.Core.UI.Dropdown.CloseAll()
  Pop.card, Pop.opener, Pop.row = card, opener, row
  card:SetFrameLevel((row:GetFrameLevel() or 1) + 40)
  Pop.Place(card, opener, under, dx)
  local was = card:IsShown()
  card:Show()
  card:Raise()
  if not Pop.watch then
    Pop.watch = CreateFrame("Frame")
    Pop.watch:SetScript("OnEvent", Pop.Press)
  end
  Pop.watch:RegisterEvent("GLOBAL_MOUSE_DOWN")
  Rows.Hold(row, "card opened")
  if not was then ns.Core.UI.Dropdown.Unroll(card) end
end

-- However it closed: everything it set goes back. A hide that came from
-- its window or its page hiding is made the card's own, so the next open
-- of the panel does not find it up.
function Pop.Hidden(card)
  ns.Core.UI.Dropdown.Land(card)
  if card:IsShown() then card:Hide() end
  if Pop.card ~= card then return end
  local row, opener = Pop.row, Pop.opener
  Pop.card, Pop.opener, Pop.row = nil, nil, nil
  if Pop.watch then Pop.watch:UnregisterEvent("GLOBAL_MOUSE_DOWN") end
  if card.closed then card.closed(opener) end
  Kinds.Hover(nil)
  if row then Rows.Release(row) end
end

function Pop.Press()
  local card = Pop.card
  if not card then return end
  if card:IsMouseOver() or (Pop.opener and Pop.opener:IsMouseOver()) then return end
  -- The list of the card's own icon box, which hangs past the card.
  local list = Card.list
  if list and list:IsShown() and list:IsMouseOver() then return end
  local picker = _G.ColorPickerFrame
  if type(picker) == "table" and picker.IsShown and picker:IsShown() and picker:IsMouseOver() then return end
  card:Hide()
end

function Pop.Close()
  if Pop.card then Pop.card:Hide() end
end

-------------------------------------------------------------
-- Kinds: When it shows, a tile for each kind of mail
--
-- One row of four, each tile a cell of its own (the pointer's wash, the
-- kind's words in the inspector, Find a setting's mark): the kind's icon
-- as the map draws it (MB.PaintKind) on the minimap's ground, its name
-- under it, centred, on a second line where it needs one (the row grows by
-- the line a long name needs: Kinds.FitRow). At the tile's top left the
-- house checkbox says whether the kind shows (MB.SetShown); New mail's is
-- ticked and gray, its tooltip saying why. At its top right the adjust key
-- opens the kind's card (Card) under the tile. A kind the panel cannot
-- know (Mail Memory off) is gray with its tick and key; with the icon off
-- all four are, and still.
--
-- Its icon is a box in its card (every kind but New mail, whose icon is
-- Icon style's row): ONE box whose list is the kind's icons, each with its
-- picture, in groups with quiet headings -- Same as New mail first, then
-- With your icon, Its own icon and the styles (MB.KindIconChoices) -- a
-- choice this host cannot draw listed faint, its tooltip saying why, never
-- left out. A box's face is the kind's icon as the map draws it and its
-- name.
-------------------------------------------------------------

-- The art the box's items carry: one table, so the select knows they have
-- art; the owner draws it (Kinds.PaintArt).
Kinds.PIC = {}
-- The four tiles' cells, by kind; the items each kind's box lists.
Kinds.rows = {}
Kinds.lists = {}

-- A style's name as the Icon style list gave it.
function Kinds.StyleName(id)
  local key = NAMES.style[id]
  if key then return L[key] end
  local base = NAMES.clean[id]
  if base then return string.format(L["OPT_MINIMAP_ICON_CLEAN_SUFFIX"], L[NAMES.style[base]]) end
  return id
end

-- The box's items for `kind`, made once from MB.KindIconChoices and kept
-- (the box and Find a setting list the same), and the item ids by form and
-- id (the getter's lookup).
function Kinds.Items(kind)
  local kept = Kinds.lists[kind]
  if kept then return kept.items, kept.ids, kept.byId end
  local items, ids, byId = Kinds.MakeItems(kind)
  Kinds.lists[kind] = { items = items, ids = ids, byId = byId }
  return items, ids, byId
end

-- The id `kind`'s box shows now.
function Kinds.IconId(kind)
  local Icon = MB()
  if not Icon then return nil end
  local _, ids = Kinds.Items(kind)
  local form, id = Icon.GetKindIcon(kind)
  local by = ids[form]
  return by and by[id or "same"]
end

function Kinds.MakeItems(kind)
  local Icon = MB()
  local choices = Icon and Icon.KindIconChoices and Icon.KindIconChoices(kind) or {}
  local items, ids, byId = {}, { same = {}, style = {}, over = {}, art = {} }, {}
  local last
  for i = 1, #choices do
    local e = choices[i]
    if e.group ~= last then
      last = e.group
      local head = (e.group == "over" and "OPT_MINIMAP_ICON_WITH") or (e.group == "art" and "OPT_MINIMAP_ICON_OWN")
        or (e.group == "style" and kind ~= "new" and "OPT_MINIMAP_ICON_TITLE") or nil
      if head then items[#items + 1] = { heading = true, name = L[head] } end
    end
    local id, name
    if e.form == "same" then
      id, name = "same", L["OPT_MINIMAP_ICON_SAME"]
    else
      id = e.form .. ":" .. e.id
      name = e.name and L[e.name] or Kinds.StyleName(e.id)
    end
    local item = { id = id, name = name, icon = Kinds.PIC, kind = kind, entry = e }
    items[#items + 1] = item
    ids[e.form][e.id or "same"] = id
    byId[id] = item
  end
  return items, ids, byId
end

-- The owner's drawing of an item's art (Dropdown's paintArt): on the box,
-- the kind's icon as the map draws it, Hidden an empty square; in the
-- list, each choice's own picture (MB.PaintChoice). Its textures made on
-- the holder the first time.
function Kinds.PaintArt(holder, item, size, onToggle)
  local Icon = MB()
  if not (Icon and item) then return end
  local set = holder.pbSet
  if not set then
    -- On a frame inside the holder: the box's square clips its child
    -- frames, never its own textures, and the glow reaches 2.2 times the
    -- icon's side.
    local inner = Draw.Inner(holder)
    set = Draw.Figure(inner, onToggle, false)
    if onToggle then set.none = Draw.Hidden(inner, 3, nil) end
    holder.pbSet = set
  end
  if onToggle then
    local shown = Icon.PaintKind(set, item.kind, size)
    set.none:SetShown(not shown)
  else
    Icon.PaintChoice(set, item.entry, size)
  end
end

-- As the list opens: each choice this host cannot draw now set aside
-- (MB.KindIconChoices fills `available` and `why` again).
function Kinds.BeforeOpen(container)
  local row = container.__pbCell
  local Icon = MB()
  if not (row and Icon) then return end
  Icon.KindIconChoices(row.kindId)
  local items = row.items
  for i = 1, #items do
    local item = items[i]
    local e = item.entry
    if e then item.off = not e.available end
  end
end

function Kinds.ItemEnter(listRow, item)
  local e = item and item.entry
  if not (item.off and e and e.why) then return end
  Tip.Begin(listRow, item.name, L[e.why])
  Tip.Show(listRow)
end

function Kinds.ItemLeave(listRow)
  Draw.Untip(listRow)
end

-- The adjust key's glyph in the caption's ink, grey with the key, the
-- accent while its card is open.
function Kinds.PaintAdjust(btn)
  local g = btn and btn.Mark
  if not g then return end
  local T = ns.Theme
  local open = Card.kind ~= nil and Card.frame and Card.frame:IsShown() and Card.opener == btn
  T.SetColor(g, (not btn:IsEnabled() and "textDisabled") or (open and "accent") or "textPrimary")
end

function Kinds.AdjustClick(self)
  local cell = self.__pbCell
  if not cell then return end
  if Card.frame and Card.frame:IsShown() and Card.kind == cell.kindId then
    Pop.Close()
  else
    Card.Open(cell.kindId)
  end
end

function Kinds.AdjustEnter(self)
  if GameTooltip:IsOwned(self) then return end
  Tip.Begin(self, L["OPT_MINIMAP_ADJUST"], nil)
  Tip.Show(self)
end

function Kinds.AdjustLeave(self)
  Draw.Untip(self)
end

-- The settings a kind's tile and card hold, read by Reset this tab
-- (TabReset.Units): each its own (or that it has none), so a reset finds
-- the key even where it holds the shared value.
function Kinds.Gets(kind)
  local function Own(get)
    return function()
      local Icon = MB()
      local v, own = Icon[get](kind)
      if own then return tostring(v) end
      return "shared"
    end
  end
  local gets = {
    function() local Icon = MB() return Icon and Icon.GetLook(kind) end,
    function() local Icon = MB() return Icon and Icon.GetColor(kind) end,
    function()
      local Icon = MB()
      local r, g, b = Icon.GetColorCustom(kind)
      return r and string.format("%.3f %.3f %.3f", r, g, b) or false
    end,
    Own("GetKindShadow"),
  }
  if kind ~= "new" then
    -- Its icon (its box in the card), the look its tick kept while it is
    -- Hidden, and its nudge.
    gets[#gets + 1] = function()
      local form, id = MB().GetKindIcon(kind)
      return tostring(form) .. ":" .. tostring(id)
    end
    gets[#gets + 1] = function() return MB().GetShownLook(kind) end
    gets[#gets + 1] = function()
      local x, y = MB().GetNudge(kind)
      return x * 100 + y
    end
  end
  local Icon = MB()
  if Icon and Icon.KindCanGlow(kind) then
    gets[#gets + 1] = Own("GetKindGlowColor")
    gets[#gets + 1] = Own("GetKindPulse")
    gets[#gets + 1] = function()
      local r, g, b = MB().GetKindGlowCustom(kind)
      return r and string.format("%.3f %.3f %.3f", r, g, b) or false
    end
  end
  return gets
end

-- Where tile `i` (1 to 4) stands in its row, from the row's left.
function Kinds.TileX(i)
  return I.NAME_X + (i - 1) * (K.TILE_W + K.TILE_GAP)
end

-- How far a kind's card stands from its tile's left edge: none, unless a
-- card hung by that edge would pass the rows' right edge (the third and
-- fourth tiles), where it moves left to end on it.
function Kinds.CardX(kind)
  for i = 1, #KINDS do
    if KINDS[i] == kind then
      local x = Kinds.TileX(i)
      return math.min(0, I.ROW_W - I.CONTROL_R - K.CARD_W - x)
    end
  end
  return 0
end

-- The row's height for names `capH` tall.
function Kinds.RowH(capH)
  return K.TILE_TOP + K.TILE_H + K.CAP_GAP + capH + K.CAP_FOOT
end

-- When it shows: the four tiles in one row. -> the row.
function Kinds.Tiles(block, rows)
  local T = ns.Theme
  -- Two lines of names to start with, as the English needs; measured in
  -- the font as it is on every open (Kinds.FitRow).
  local row = Rows.New(block, Kinds.RowH(28))
  Kinds.row = row
  for i = 1, #KINDS do
    local kind = KINDS[i]
    local x = Kinds.TileX(i)
    local cell = CreateFrame("Frame", nil, row)
    cell:SetPoint("TOPLEFT", row, "TOPLEFT", x, 0)
    cell:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", x, 0)
    cell:SetWidth(K.TILE_W)
    Rows.Cell(block, cell, K.TILE_W, L[WORDS[kind][1]], L[WORDS[kind][2]])
    cell.kind, cell.kindId = "tile", kind
    -- The tile: the minimap's ground, the kind's figure on a holder inside
    -- it (the tile clips its child frames; the glow reaches 2.2 times the
    -- icon's side).
    local tile = CreateFrame("Frame", nil, cell)
    tile:SetPoint("TOPLEFT", cell, "TOPLEFT", 0, -K.TILE_TOP)
    tile:SetSize(K.TILE_W, K.TILE_H)
    if tile.SetClipsChildren then tile:SetClipsChildren(true) end
    local art = I.ArtHolder(tile)
    local ground = art:CreateTexture(nil, "BACKGROUND", nil, -7)
    ground:SetAllPoints()
    ground:SetColorTexture(K.GROUND[1], K.GROUND[2], K.GROUND[3], 1)
    tile.set = Draw.Figure(art, true, true)
    cell.tile = tile
    -- Its name under it, centred, on as many lines as it needs.
    local name = cell.Name
    name:ClearAllPoints()
    name:SetPoint("TOP", tile, "BOTTOM", 0, -K.CAP_GAP)
    name:SetWidth(K.TILE_W + K.TILE_GAP)
    name:SetJustifyH("CENTER")
    if name.SetJustifyV then name:SetJustifyV("TOP") end
    name:SetWordWrap(true)
    cell.fitSelf = Kinds.FitName
    -- The tick, the house checkbox (the skins dress it).
    local cb = CreateFrame("CheckButton", nil, cell, "UICheckButtonTemplate")
    cb:SetSize(I.CHECK_H, I.CHECK_H)
    cb:SetPoint("TOPLEFT", tile, "TOPLEFT", K.TILE_INSET, -K.TILE_INSET)
    cb:SetFrameLevel(tile:GetFrameLevel() + 4)
    cb.__postboxCheck = true
    cb.__pbCell = cell
    if cb.SetMotionScriptsWhileDisabled then cb:SetMotionScriptsWhileDisabled(true) end
    cb:SetScript("OnEnter", Rows.ControlEnter)
    cb:SetScript("OnLeave", Rows.ControlLeave)
    cb:HookScript("OnEnter", Kinds.TickEnter)
    cb:SetScript("OnClick", Kinds.TickClick)
    cell.tick = cb
    -- The adjust key, as the rows had it.
    local btn = T.CreateButton(nil, cell)
    btn:SetSize(K.ADJ_W, I.BUTTON_H)
    btn:SetPoint("TOPRIGHT", tile, "TOPRIGHT", -K.TILE_INSET, -K.TILE_INSET)
    btn:SetFrameLevel(tile:GetFrameLevel() + 4)
    btn:SetText("")
    btn.__pbCell = cell
    if btn.SetMotionScriptsWhileDisabled then btn:SetMotionScriptsWhileDisabled(true) end
    btn:SetScript("OnEnter", Rows.ControlEnter)
    btn:SetScript("OnLeave", Rows.ControlLeave)
    btn:HookScript("OnEnter", Kinds.AdjustEnter)
    btn:HookScript("OnLeave", Kinds.AdjustLeave)
    btn:SetScript("OnClick", Kinds.AdjustClick)
    btn:HookScript("OnEnable", Kinds.PaintAdjust)
    btn:HookScript("OnDisable", Kinds.PaintAdjust)
    local mark = T.Glyph and T.Glyph(I.ArtHolder(btn), "sliders", nil, "OVERLAY") or nil
    if mark then mark:SetPoint("CENTER", btn, "CENTER", 0, 0) end
    btn.Mark = mark
    cell.adjust = btn
    if kind == "new" then
      -- New mail always shows: its tick stands ticked and gray for good,
      -- and the key is what greys with the switch (Rows.SetEnabled).
      cb:SetChecked(true)
      cb:Disable()
      cell.control = btn
    else
      cell.control, cell.more = cb, btn
    end
    cell.moreGets = Kinds.Gets(kind)
    -- What its card holds, for Find a setting (Find's RowLines), and the
    -- card opened on one of them for a pick (Find.Pick).
    cell.findCard = Card.FindLines(kind)
    cell.openCard = Card.OpenOn
    cell.entry.stage = "minimap"
    Kinds.PaintAdjust(btn)
    Kinds.rows[kind] = cell
    rows[kind] = cell
  end
  return row
end

-- New mail's tick, pointed at: why it cannot be cleared.
function Kinds.TickEnter(self)
  local cell = self.__pbCell
  if not (cell and cell.kindId == "new") or (S.held and S.held ~= cell) then return end
  Tip.Begin(self, cell.nameText, L["OPT_MINIMAP_NEW_ALWAYS"])
  Tip.Show(self)
end

function Kinds.TickClick(self)
  local cell = self.__pbCell
  local Icon = MB()
  if not (cell and Icon) then return end
  local on = self:GetChecked() and true or false
  Icon.SetShown(cell.kindId, on)
  if type(SOUNDKIT) == "table" then
    PlaySound(on and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
  end
  self:SetChecked(Icon.GetShown(cell.kindId) and true or false)
  Card.Painted(cell.kindId)
end

-- A tile's name laid out (Rows.Fit): whole, on as many lines as it needs;
-- after the last, the row's height (Kinds.FitRow).
function Kinds.FitName(cell)
  cell.Name:SetText(cell.nameText)
  if cell.kindId == KINDS[#KINDS] then Kinds.FitRow() end
end

-- The row as tall as its tallest name needs, in the font as it is now:
-- the same in every case but a name that needs a line more (a long
-- translation, a large font), where the row grows by that line and the
-- page is stacked again.
function Kinds.FitRow()
  local row = Kinds.row
  if not row then return end
  local h = 0
  for i = 1, #KINDS do
    local cell = Kinds.rows[KINDS[i]]
    local th = math.ceil(cell.Name:GetStringHeight() or 0)
    if th > h then h = th end
  end
  local want = Kinds.RowH(h)
  if want == row.item.h then return end
  row:SetHeight(want)
  row.item.h = want
  Rows.Restack({ [Kinds.page] = true })
end

-- The Ctrl-click line laid out (Rows.Fit): on one line, the row's height,
-- where it fits the row's room, the normal case; on as many as its words
-- need where it does not (a long translation, a wide font), the row as
-- much taller as they are and the page stacked again. Never cut short.
function Kinds.FitNote(cell)
  local name = cell.Name
  name:SetWidth(cell.w - 3 * I.NAME_X - I.CONTROL_R)
  name:SetWordWrap(true)
  name:SetText(cell.nameText)
  local lines = name.GetNumLines and name:GetNumLines() or 1
  local want = I.ROW_H
  if lines > 1 then
    -- The lines past the first, by the height they take.
    local h = name:GetStringHeight() or 0
    want = I.ROW_H + math.ceil(h - h / lines)
  end
  if want == cell.item.h then return end
  cell:SetHeight(want)
  cell.item.h = want
  Rows.Restack({ [Kinds.page] = true })
end

-- One tile as `kind` shows now, or as the control pointed at in its card
-- would show it (Kinds.Hover). Its tick as it stands.
function Kinds.PaintTile(kind)
  local cell = Kinds.rows[kind]
  if not cell then return end
  local Icon = MB()
  local tile = cell.tile
  local on = Icon.GetEnabled() and true or false
  local hover = Kinds.hk == kind
  local set = tile.set
  -- Its pulse plays only while the tab shows it.
  set.still = not (on and Kinds.page and Kinds.page.frame:IsVisible())
  local shown = Icon.PaintKind(set, kind, K.TILE_ICON, hover and Kinds.hlook or nil, hover and Kinds.hcolor or nil)
  if shown then
    if hover and Kinds.hglow and set.glow:IsShown() then
      set.glow:SetVertexColor(Icon.KindGlowRGB(kind, Kinds.hglow))
    end
    if not on then
      set.icon:SetDesaturated(true)
      local layers = set.kinds
      if layers and layers.under then layers.under:SetDesaturated(true) end
      if layers and layers.over then layers.over:SetDesaturated(true) end
    end
  end
  -- Gray with its cell: the switch off, or a kind the panel cannot know.
  tile:SetAlpha(cell.control:IsEnabled() and 1 or 0.4)
  if kind ~= "new" then cell.tick:SetChecked(Icon.GetShown(kind) and true or false) end
end

function Kinds.PaintAll()
  for i = 1, #KINDS do Kinds.PaintTile(KINDS[i]) end
end

-- The tab's page hidden (another tab, the panel closing): the pulse stops.
function Kinds.Stop()
  for i = 1, #KINDS do
    local cell = Kinds.rows[KINDS[i]]
    local pulse = cell and cell.tile.set.pulse
    if pulse then pulse:Stop() end
  end
end

-- A card's control pointed at: its kind's tile shows `look`, `color` or the
-- glow in `glow` before it is chosen; nil puts the tile back as it is.
function Kinds.Hover(kind, look, color, glow)
  local was = Kinds.hk
  Kinds.hk, Kinds.hlook, Kinds.hcolor, Kinds.hglow = kind, look, color, glow
  if was and was ~= kind then Kinds.PaintTile(was) end
  if kind then Kinds.PaintTile(kind) end
end

-- A kind's icon changed: its tile, or all four where New mail's style
-- changed (the others draw from it); every box's face; its card again
-- (its Nudge shows only while it has an icon of its own).
function Kinds.Changed(kind)
  if Kinds.style then Rows.PaintDropdown(Kinds.style) end
  Card.PaintBoxes()
  if kind == "new" then Kinds.PaintAll() else Kinds.PaintTile(kind) end
  if Card.kind and Card.frame and Card.frame:IsShown() then Card.Fill(Card.kind) end
end

-------------------------------------------------------------
-- Card: one kind's adjustments
--
-- Top to bottom, nothing to scroll: the kind's name; every kind but New
-- mail its icon, one box (Kinds); the looks it shows with (MB.LookChoices,
-- in their order, Hidden left to the tile's tick) as pictures, each the
-- kind's own icon in that look; its colors (MB.COLORS) as swatches, Own
-- colors the art's own, Custom last opening the game's color picker; while
-- it is Glowing, the glow's colors as dots and Pulse as four steps;
-- Shadow; and once it has an icon of its own, Nudge, a step at a time in
-- whole units (MB.NUDGE_MIN..MAX), grey with its reason where the icon
-- cannot move (EllesmereUI's button). The one chosen of each is marked (of
-- a Hidden kind's looks, the one its tick would bring back); each names
-- itself in a tooltip, in the words the tab had; pointed at, it shows on
-- the kind's tile before it is picked, and nothing is saved until the
-- click. A look picked for a Hidden kind shows it again, as it always did.
-------------------------------------------------------------
Card.SCRIPT = {}
Card.boxes = {}

function Card.Build()
  if Card.frame then return Card.frame end
  local page = S.pages.minimap
  local card = Pop.Card(page)
  local body = card.Body
  local s = Card.SCRIPT
  -- The kind's name, over what its card holds.
  local title = Draw.Words(body, nil)
  title:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD, -K.PAD)
  title:SetWidth(K.INNER)
  ns.Theme.SetColor(title, "textPrimary")
  Card.title = title
  Card.looks, Card.colors, Card.glows, Card.pulses = {}, {}, {}, {}
  for i = 1, #(MB().LOOKS or {}) do
    local b = Draw.Control(body, K.CHIP_W, K.CHIP_H, s)
    Draw.Fill(b, K.GROUND[1], K.GROUND[2], K.GROUND[3])
    b.what = "look"
    b.set = Draw.Figure(b.Art, true, true)
    b.none = Draw.Hidden(b.Art, 8, 22)
    Card.looks[i] = b
  end
  for i = 1, #MB().COLORS do
    local b = Draw.Swatch(body, false, s)
    b.what, b.id = "color", MB().COLORS[i]
    if b.id == "own" then b.set = Draw.Figure(b.Art, false, false) end
    Card.colors[i] = b
  end
  for i = 1, #MB().GLOW_COLORS do
    local b = Draw.Swatch(body, true, s)
    b.what, b.id = "glow", MB().GLOW_COLORS[i]
    Card.glows[i] = b
  end
  local stepW = math.floor((K.INNER - 3 * K.STEP_GAP) / 4)
  for i = 1, #MB().PULSES do
    local b = Draw.Step(body, stepW, s)
    b.what, b.id = "pulse", MB().PULSES[i]
    b.word = L[NAMES.pulse[b.id]]
    b.Text:SetText(b.word)
    Card.pulses[i] = b
  end
  -- Shadow: the house checkbox (the skins dress it), its name beside it.
  local cb = CreateFrame("CheckButton", nil, body, "UICheckButtonTemplate")
  cb:SetSize(I.CHECK_H, I.CHECK_H)
  local label = Draw.Words(body, L["OPT_MINIMAP_SHADOW_TITLE"])
  label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  cb.__postboxCheck, cb.__label = true, label
  cb.what = "shadow"
  cb:SetScript("OnClick", Card.ShadowClick)
  cb:SetScript("OnEnter", Card.ShadowEnter)
  cb:SetScript("OnLeave", Card.ShadowLeave)
  Card.shadow, Card.shadowLabel = cb, label
  -- Nudge: its name, its value and four arrows.
  Card.nudgeLabel = Draw.Words(body, L["OPT_MINIMAP_NUDGE_TITLE"])
  Card.nudgeValue = Draw.Words(body, nil)
  Card.arrows = {}
  local glyphs = { "arrow-left", "arrow-up", "arrow-down", "arrow-right" }
  for i = 1, 4 do
    local b = Draw.Arrow(body, glyphs[i], s)
    b.what, b.id = "nudge", i
    Card.arrows[i] = b
  end
  -- What the inspector says for each control (Draw.Say); a kind's Color
  -- names the kind (Card.ColorEntry).
  Card.entries = {
    glow = Draw.Entry("OPT_MINIMAP_GLOWCOLOR_TITLE", L["OPT_MINIMAP_GLOWCOLOR_DESC"]),
    pulse = Draw.Entry("OPT_MINIMAP_PULSE_TITLE", L["OPT_MINIMAP_PULSE_DESC"]),
    shadow = Draw.Entry("OPT_MINIMAP_SHADOW_TITLE", L["OPT_MINIMAP_SHADOW_DESC"]),
    nudge = Draw.Entry("OPT_MINIMAP_NUDGE_TITLE", L["OPT_MINIMAP_NUDGE_DESC"]),
    color = {},
  }
  card.closed = Card.Closed
  -- Skinned once its controls are made (the checkbox).
  local skin = ns.Skin
  if skin and type(skin.Refresh) == "function" then pcall(skin.Refresh, card) end
  Card.frame = card
  return card
end

-- What a chosen control's kind wears now, for the marks.
function Card.Current(what)
  local Icon, kind = MB(), Card.kind
  if what == "look" then return Icon.GetLook(kind) end
  if what == "color" then return Icon.GetColor(kind) end
  if what == "glow" then return (Icon.GetKindGlowColor(kind)) end
  if what == "pulse" then return (Icon.GetKindPulse(kind)) end
  return nil
end

-- Lays a row of controls from x = PAD at `y`, `pitch` apart, the first
-- `n` shown; the rest hidden.
function Card.Lay(list, n, y, pitch)
  local body = Card.frame.Body
  for i = 1, #list do
    local b = list[i]
    if i <= n then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD + (i - 1) * pitch, -y)
      b:Show()
    else
      b:Hide()
    end
  end
end

-- Pulse's steps across the card at `y`: one width while every word fits
-- it (the normal case); where one does not (a long translation), each as
-- wide as its words and the room left shared out; only where the words
-- cannot all fit are they cut short, the client's ellipsis at the end.
-- Measured in the font as it is now; nothing made.
Card.stepW = {}
function Card.LaySteps(y)
  local T = ns.Theme
  local list, widths = Card.pulses, Card.stepW
  local n = #list
  local total = K.INNER - (n - 1) * K.STEP_GAP
  local even = math.floor(total / n)
  local need, fits = 0, true
  for i = 1, n do
    local b = list[i]
    b.Text:SetText(b.word)
    local w = I.TextW(b.Text) + K.STEP_PAD
    widths[i] = w
    need = need + w
    if w > even then fits = false end
  end
  local x = K.PAD
  for i = 1, n do
    local b = list[i]
    local w = even
    if not fits then
      if need <= total then
        w = widths[i] + math.floor((total - need) / n)
      else
        w = math.floor(total * widths[i] / need)
      end
    end
    b:SetWidth(w)
    T.FitText(b.Text, w - 4, b.word, b)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", Card.frame.Body, "TOPLEFT", x, -y)
    b:Show()
    x = x + w + K.STEP_GAP
  end
end

-- The card filled for `kind`, laid out and sized: made nothing, read
-- what stands now.
function Card.Fill(kind)
  local Icon = MB()
  local card = Card.Build()
  local body = card.Body
  Card.kind = kind
  local look = Icon.GetLook(kind)
  local hidden = look == "hide"
  local y = K.PAD
  -- Its name.
  local title = Card.title
  title:SetText(L[WORDS[kind][1]])
  y = y + math.ceil(title:GetStringHeight() or 0) + K.TITLE_GAP
  -- Its icon, every kind's but New mail's (Icon style's row).
  local box = kind ~= "new" and Card.Box(kind) or nil
  for _, other in pairs(Card.boxes) do
    if other ~= box then other.dd:Hide() end
  end
  Card.list = box and box.list or nil
  if box then
    box.dd:ClearAllPoints()
    box.dd:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD, -y)
    Card.PaintBox(box)
    box.dd:Show()
    y = y + I.DD_H + K.GAP
  end
  -- The looks it shows with; Hidden is its tick's.
  local looks = Icon.LookChoices(kind) or {}
  local wears = Icon.GetShownLook(kind)
  local n = 0
  for i = 1, #looks do
    if looks[i] ~= "hide" then
      n = n + 1
      local b = Card.looks[n]
      b.id = looks[i]
      local shown = Icon.PaintKind(b.set, kind, K.CHIP_ICON, b.id)
      b.none:SetShown(not shown)
      Draw.State(b, b.id == wears, nil)
    end
  end
  Card.Lay(Card.looks, n, y, K.CHIP_W + K.CHIP_GAP)
  y = y + K.CHIP_H + K.GAP
  -- The colors: Custom only where the client has the picker; set aside
  -- while the kind is Hidden, which wears none.
  local picker = ns.Theme.CanPickColor and ns.Theme.CanPickColor() or false
  local current = Icon.GetColor(kind)
  local n = 0
  for i = 1, #Card.colors do
    local b = Card.colors[i]
    if b.id ~= "custom" or picker then
      n = n + 1
      if b.id == "own" then
        -- The art's own colors, on the minimap's ground.
        Draw.Fill(b, K.GROUND[1], K.GROUND[2], K.GROUND[3])
        Icon.PaintKind(b.set, kind, K.OWN_ICON, "lit", "own")
      elseif b.id == "custom" then
        Draw.Fill(b, Icon.GetColorCustom(kind))
      else
        Draw.Fill(b, Icon.ColorRGB(kind, b.id))
      end
      Draw.State(b, b.id == current, hidden and "OPT_MINIMAP_WHY_HIDDEN_COLOR" or nil)
    end
  end
  Card.Lay(Card.colors, n, y, K.SWATCH_PITCH)
  y = y + K.SWATCH + K.GAP
  -- The glow, while the kind is Glowing.
  local glowing = Icon.KindCanGlow(kind) and look == "glow"
  if glowing then
    local mode = (Icon.GetKindGlowColor(kind))
    n = 0
    for i = 1, #Card.glows do
      local b = Card.glows[i]
      if b.id ~= "custom" or picker then
        n = n + 1
        if b.id == "custom" then
          Draw.Fill(b, Icon.GetKindGlowCustom(kind))
        else
          Draw.Fill(b, Icon.KindGlowRGB(kind, b.id))
        end
        Draw.State(b, b.id == mode, nil)
      end
    end
    Card.Lay(Card.glows, n, y, K.SWATCH_PITCH)
    y = y + K.SWATCH + K.GAP
    local level = (Icon.GetKindPulse(kind))
    for i = 1, #Card.pulses do
      local b = Card.pulses[i]
      Draw.State(b, b.id == level, nil)
      ns.Theme.SetColor(b.Text, b.id == level and "textPrimary" or "textSecondary")
    end
    Card.LaySteps(y)
    y = y + K.STEP_H + K.GAP
  else
    Card.Lay(Card.glows, 0, y, 0)
    Card.Lay(Card.pulses, 0, y, 0)
  end
  -- Shadow, then Nudge on the same line where both fit, else under it.
  local cb = Card.shadow
  cb:ClearAllPoints()
  cb:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD - 3, -y)
  cb:SetChecked((Icon.GetKindShadow(kind)) and true or false)
  local lineH = I.CHECK_H
  local own = Icon.HasOwnIcon(kind)
  local nl, nv = Card.nudgeLabel, Card.nudgeValue
  nl:SetShown(own)
  nv:SetShown(own)
  if own then
    local x, ny = Icon.GetNudge(kind)
    local can, why = Icon.CanNudge(kind)
    nv:SetText(SignedPair(x, ny))
    local T = ns.Theme
    T.SetColor(nl, can and "textPrimary" or "textDisabled")
    T.SetColor(nv, can and "accent" or "textDisabled")
    local arrowsW = 4 * K.ARROW + 3 * K.ARROW_GAP
    local need = I.TextW(nl) + K.LABEL_GAP + I.TextW(nv) + K.LABEL_GAP + arrowsW
    local shadowW = I.CHECK_H + 2 + I.TextW(Card.shadowLabel)
    local ay = y + math.floor((lineH - K.ARROW) / 2)
    if shadowW + K.GAP + need > K.INNER then
      -- A long translation: Nudge on a line of its own, under Shadow.
      ay = ay + lineH + K.STEP_GAP
      y = y + lineH + K.STEP_GAP
    end
    local right = K.CARD_W - K.PAD
    for i = 4, 1, -1 do
      local b = Card.arrows[i]
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", body, "TOPLEFT", right - K.ARROW - (4 - i) * (K.ARROW + K.ARROW_GAP), -ay)
      b:Show()
      local at = (i == 1 and x <= Icon.NUDGE_MIN) or (i == 4 and x >= Icon.NUDGE_MAX)
        or (i == 2 and ny >= Icon.NUDGE_MAX) or (i == 3 and ny <= Icon.NUDGE_MIN)
      Draw.State(b, false, (not can) and (why or "OPT_MINIMAP_EUI_SHORT") or nil)
      if can and at then b:SetAlpha(0.4) end
      b.atEnd = at
    end
    nv:ClearAllPoints()
    nv:SetPoint("RIGHT", Card.arrows[1], "LEFT", -K.LABEL_GAP, 0)
    nl:ClearAllPoints()
    nl:SetPoint("RIGHT", nv, "LEFT", -K.LABEL_GAP, 0)
    Card.nudgeWhy = (not can) and (why or "OPT_MINIMAP_EUI_SHORT") or nil
  else
    for i = 1, 4 do Card.arrows[i]:Hide() end
    Card.nudgeWhy = nil
  end
  y = y + lineH + K.PAD
  card:SetHeight(y)
end

-- `kind`'s card opened under its tile, by its adjust key (closed where it
-- was open on another kind). -> the card.
function Card.Open(kind)
  local cell = Kinds.rows[kind]
  if not (cell and cell.adjust and cell.adjust:IsEnabled()) then return nil end
  Card.Fill(kind)
  Card.opener = cell.adjust
  Pop.Show(Card.frame, cell.adjust, cell, cell, Kinds.CardX(kind))
  for i = 1, #KINDS do
    local r = Kinds.rows[KINDS[i]]
    if r then Kinds.PaintAdjust(r.adjust) end
  end
  return Card.frame
end

-- `kind`'s icon box, made the first time its card opens: a select as the
-- rows' are, its list the kind's icons (Kinds.Items), the card's width.
function Card.Box(kind)
  local box = Card.boxes[kind]
  if box then return box end
  local items, ids, byId = Kinds.Items(kind)
  box = { kindId = kind, items = items, ids = ids, byId = byId }
  local dd = ns.Core.UI.Dropdown.Create(Card.frame.Body, {
    items = items, toggleWidth = K.INNER, toggleHeight = I.DD_H, height = I.DD_H,
    defaultId = Kinds.IconId(kind), artLeft = true, paintArt = Kinds.PaintArt, beforeOpen = Kinds.BeforeOpen,
    onEnter = Kinds.ItemEnter, onLeave = Kinds.ItemLeave, maxListHeight = 16 * 20 + 8, onList = Card.BoxList,
  })
  dd:SetWidth(K.INNER)
  dd:SetChangeCallback(Card.BoxPicked)
  -- Kinds.BeforeOpen reads the kind and its items here.
  dd.__pbCell = box
  dd._toggle.__pbBox = box
  box.dd = dd
  Card.boxes[kind] = box
  -- Dressed as the card's other controls were (Card.Build).
  local skin = ns.Skin
  if skin and type(skin.Refresh) == "function" then pcall(skin.Refresh, Card.frame) end
  return box
end

-- A box's face: its kind's icon as the map draws it, and its name.
function Card.PaintBox(box)
  local id = Kinds.IconId(box.kindId)
  local item = box.byId[id]
  if not item then return end
  box.dd:SetSelectedId(id)
end

function Card.PaintBoxes()
  for _, box in pairs(Card.boxes) do Card.PaintBox(box) end
end

-- A box's list opening or closing: kept (Card.list), so a press on it
-- leaves the card open (Pop.Press). Found once, among the popups Escape
-- closes, as the one hanging from this box.
function Card.BoxList(container, open)
  local box = container.__pbCell
  if not (open and box) then return end
  if not box.list then
    local helpers = ns.Core.UI.Helpers
    for f in pairs(helpers.ESC_POPUPS or {}) do
      if f._toggle == container._toggle then box.list = f end
    end
  end
  local list = box.list
  Card.list = list
  -- Over the card it hangs from, whatever level the card was raised to as
  -- it opened (Pop.Show): the press and Escape reach the list first.
  if list and Card.frame then list:SetFrameLevel(Card.frame:GetFrameLevel() + 20) end
end

-- A pick in the open card's box: the kind's icon.
function Card.BoxPicked(id)
  local kind = Card.kind
  local box = kind and Card.boxes[kind]
  local item = box and box.byId[id]
  local Icon = MB()
  if not (item and Icon) then return end
  Icon.SetKindIcon(kind, item.entry.form, item.entry.id)
  Kinds.Changed(kind)
end

-- A kind's Color's words, made the first time they are asked for.
function Card.ColorEntry(kind)
  local entries = Card.entries.color
  local entry = entries[kind]
  if not entry then
    entry = Draw.Entry("OPT_MINIMAP_COLOR_TITLE", L("OPT_MINIMAP_COLOR_DESC", L[WORDS[kind][1]]))
    entries[kind] = entry
  end
  return entry
end

function Card.Closed(opener)
  Card.opener = nil
  if opener then Kinds.PaintAdjust(opener) end
end

-- A search pick of something in a kind's card (Find.Pick): the card open
-- on that kind, and what to mark -- the control picked where it shows, its
-- group's first where it does not, else the card. `c`: the line's
-- Card.FindLines entry.
function Card.OpenOn(c)
  local card = Card.Open(c.kind)
  if not card then return nil end
  local list = c.list and Card[c.list]
  if list then
    local first
    for i = 1, #list do
      local b = list[i]
      if b:IsShown() then
        first = first or b
        if c.id ~= nil and b.id == c.id then return b end
      end
    end
    if first then return first end
  elseif c.ctl == "icon" then
    local box = Card.boxes[c.kind]
    if box then return box.dd._toggle end
  elseif c.ctl == "shadow" then
    return Card.shadow
  elseif c.ctl == "nudge" and Card.arrows[1]:IsShown() then
    return Card.arrows[1]
  end
  return card
end

-- The lines Find a setting lists for a kind's card: its icons and its
-- looks as the tile's own choices ("Mail on other characters: Group",
-- "Nothing waiting: Small"; Hidden is the tick, the tile's own line), then
-- Color, Glow color and Pulse with their choices, Shadow and Nudge, each
-- with the card's control a pick marks.
function Card.FindLines(kind)
  local Icon = MB()
  if not Icon then return nil end
  local lines = {}
  if kind ~= "new" then
    local icons = { choicesOnly = true, choices = {} }
    local items = Kinds.Items(kind)
    for i = 1, #items do
      local item = items[i]
      if not item.heading then
        icons.choices[#icons.choices + 1] = { name = item.name, kind = kind, ctl = "icon", id = item.id }
      end
    end
    lines[#lines + 1] = icons
  end
  local looks = { choicesOnly = true, choices = {} }
  for _, id in ipairs(Icon.LookChoices(kind) or {}) do
    if id ~= "hide" then
      looks.choices[#looks.choices + 1] = { name = L[NAMES.look[id]], kind = kind, list = "looks", id = id }
    end
  end
  lines[#lines + 1] = looks
  local function Group(titleKey, list, ids, names)
    local g = { name = L[titleKey], kind = kind, list = list, choices = {} }
    for _, id in ipairs(ids) do g.choices[#g.choices + 1] = { name = L[names[id]], kind = kind, list = list, id = id } end
    lines[#lines + 1] = g
  end
  Group("OPT_MINIMAP_COLOR_TITLE", "colors", Icon.COLORS, NAMES.color)
  if Icon.KindCanGlow(kind) then
    Group("OPT_MINIMAP_GLOWCOLOR_TITLE", "glows", Icon.GLOW_COLORS, NAMES.color)
    Group("OPT_MINIMAP_PULSE_TITLE", "pulses", Icon.PULSES, NAMES.pulse)
  end
  lines[#lines + 1] = { name = L["OPT_MINIMAP_SHADOW_TITLE"], kind = kind, ctl = "shadow" }
  if kind ~= "new" then lines[#lines + 1] = { name = L["OPT_MINIMAP_NUDGE_TITLE"], kind = kind, ctl = "nudge" } end
  return lines
end

-- Each control's pointer and click (Card.SCRIPT): its tooltip and its
-- preview on the kind's tile; its setting written and everything that
-- shows it painted again.
function Card.SCRIPT.enter(b)
  b.Wash:Show()
  local kind = Card.kind
  local what, id = b.what, b.id
  local entries = Card.entries
  if what == "look" then
    Draw.Tip(b, L[NAMES.look[id]])
    Draw.Say(nil)
    if not b.off then Kinds.Hover(kind, id, nil, nil) end
  elseif what == "color" then
    Draw.Tip(b, L[NAMES.color[id]])
    Draw.Say(Card.ColorEntry(kind))
    if not b.off then Kinds.Hover(kind, nil, id, nil) end
  elseif what == "glow" then
    Draw.Tip(b, L[NAMES.color[id]])
    Draw.Say(entries.glow)
    Kinds.Hover(kind, nil, nil, id)
  elseif what == "pulse" then
    Draw.Tip(b, L[NAMES.pulse[id]])
    Draw.Say(entries.pulse)
  elseif what == "nudge" then
    if b.off then Draw.Tip(b, L["OPT_MINIMAP_NUDGE_TITLE"]) end
    Draw.Say(entries.nudge)
  end
end

function Card.SCRIPT.leave(b)
  b.Wash:Hide()
  Draw.Untip(b)
  Kinds.Hover(nil)
  Draw.Say(nil)
end

function Card.SCRIPT.click(b)
  if b.off then return end
  local Icon, kind = MB(), Card.kind
  if not (Icon and kind) then return end
  local what, id = b.what, b.id
  if what == "look" then
    Icon.SetLook(kind, id)
    State.MinimapRows()
  elseif what == "color" then
    if id == "custom" then
      Card.pickKind = kind
      if not Icon.PickColor(kind, Card.Picked) then return end
    else
      Icon.SetColor(kind, id)
    end
  elseif what == "glow" then
    if id == "custom" then
      Card.pickKind = kind
      if not Icon.PickKindGlowColor(kind, Card.Picked) then return end
    else
      Icon.SetKindGlowColor(kind, id)
    end
  elseif what == "pulse" then
    Icon.SetKindPulse(kind, id)
  elseif what == "nudge" then
    if b.atEnd then return end
    local x, y = Icon.GetNudge(kind)
    if id == 1 then x = x - 1 elseif id == 4 then x = x + 1 elseif id == 2 then y = y + 1 else y = y - 1 end
    Icon.SetNudge(kind, x, y)
  end
  Kinds.Hover(nil)
  Card.Painted(kind)
end

-- What a kind shows changed: its card, its box's face (New mail's: Icon
-- style's), its tile and its tick.
function Card.Painted(kind)
  if Card.frame and Card.frame:IsShown() and Card.kind == kind then Card.Fill(kind) end
  local box = Card.boxes[kind]
  if box then Card.PaintBox(box) end
  if kind == "new" and Kinds.style then Rows.PaintDropdown(Kinds.style) end
  Kinds.PaintTile(kind)
end

-- Each color the game's picker picks, and its Cancel: on the kind it was
-- opened for (Card.pickKind), whichever kind's card is open meanwhile.
function Card.Picked()
  local kind = Card.pickKind
  if kind then Card.Painted(kind) end
end

function Card.ShadowClick(cb)
  local Icon, kind = MB(), Card.kind
  if not (Icon and kind) then return end
  Icon.SetKindShadow(kind, cb:GetChecked() and true or false)
  if type(SOUNDKIT) == "table" then
    PlaySound(cb:GetChecked() and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
  end
  Card.Painted(kind)
end

function Card.ShadowEnter()
  Draw.Say(Card.entries.shadow)
end

function Card.ShadowLeave()
  Draw.Say(nil)
end

-------------------------------------------------------------
-- Mark: the expiring-mail marker, one row
--
-- Marker on the icon's row is one box, its face the marker's shape in its
-- color and the shape's name (Off while there is no marker), its click
-- the marker's card: Marker on the icon, the six shapes as pictures, the
-- marker's colors as swatches, Anchor as a three by three grid, and Offset
-- X and Offset Y a step at a time -- what its rows held, each writing what
-- its row wrote. The row greys as Marker on the icon's did, with Warn
-- about and Mail Memory (State.Warnings); in the card the look greys,
-- saying why, while there is no marker to wear it. Pointed at, a control
-- says its words in the inspector. (S.mmModes still names what each would
-- answer with in the drawing this tab had beside it before M16: Shape its
-- shapes, Color its colors, Anchor its grid; nothing draws it now.)
-------------------------------------------------------------
Mark.SCRIPT = {}
Mark.OFF = { blank = true }

-- Its box's face: the shape in its color, through MinimapButton's own
-- marker (MB.PaintMarkerFace), at the size a 40-unit icon wears it.
function Mark.PaintArt(holder, item)
  local Icon = MB()
  if not (Icon and item and item.id ~= "off") then return end
  -- Inside the box's clipped square, as a kind's face (Kinds.PaintArt).
  local inner = holder.pbInner or Draw.Inner(holder)
  holder.pbInner = inner
  Icon.PaintMarkerFace(inner, inner, K.FACE_MARK, item.id, Icon.GetMarkerColor())
end

-- Its box never opens a list, so nothing is picked from it.
function Mark.Keep() end

function Mark.Get()
  local Icon = MB()
  if not Icon then return nil end
  if not Icon.GetMarkerOn() then return "off" end
  return Icon.GetMarker()
end

function Mark.Row(block, modes, rows)
  local Icon = MB()
  local items = { { id = "off", name = L["OPT_ALERT_OFF"], icon = Mark.OFF } }
  for _, id in ipairs((Icon and Icon.MARKER_SHAPES) or { "dot" }) do
    items[#items + 1] = { id = id, name = L[NAMES.shape[id]], icon = Kinds.PIC }
  end
  local row = Rows.New(block, I.ROW_H)
  Rows.Cell(block, row, I.ROW_W, L["OPT_MINIMAP_EXPIRY_TITLE"], L["OPT_WARN_MARKER_DESC"])
  Rows.AddDropdown(row, { items = items, artLeft = true, paintArt = Mark.PaintArt, get = Mark.Get, set = Mark.Keep },
    I.DD_W)
  -- The box opens the card, not a list.
  row.control:SetScript("OnClick", Mark.Toggle)
  row.cardOnly = true
  Rows.Why(row, "OPT_MINIMAP_WHY_WARN")
  Rows.Why(row, "OPT_MINIMAP_WHY_MEMORY")
  Rows.Why(row, "OPT_MINIMAP_WHY_SWITCH")
  modes[row.entry] = "set"
  row.entry.stage = "minimap"
  row.moreGets = {
    function() return MB().GetMarkerOn() end,
    function() return MB().GetMarker() end,
    function() return MB().GetMarkerColor() end,
    function()
      local r, g, b = MB().GetMarkerCustom()
      return r and string.format("%.3f %.3f %.3f", r, g, b) or false
    end,
    function() return MB().GetMarkerCorner() end,
    function() return MB().GetMarkerX() end,
    function() return MB().GetMarkerY() end,
  }
  row.findCard = Mark.FindLines()
  row.openCard = Mark.OpenOn
  rows.markerRow = row
  S.markerCell = row
  Mark.row = row
  return row
end

function Mark.Toggle()
  if Mark.frame and Mark.frame:IsShown() then
    Pop.Close()
  else
    Mark.Open()
  end
end

function Mark.Build()
  if Mark.frame then return Mark.frame end
  local Icon = MB()
  local card = Pop.Card(S.pages.minimap)
  local body = card.Body
  local s = Mark.SCRIPT
  -- Marker on the icon.
  local cb = CreateFrame("CheckButton", nil, body, "UICheckButtonTemplate")
  cb:SetSize(I.CHECK_H, I.CHECK_H)
  cb:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD - 3, -K.PAD)
  local label = Draw.Words(body, L["OPT_MINIMAP_EXPIRY_TITLE"])
  label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  cb.__postboxCheck, cb.__label = true, label
  if cb.SetMotionScriptsWhileDisabled then cb:SetMotionScriptsWhileDisabled(true) end
  cb:SetScript("OnClick", Mark.OnClick)
  cb:SetScript("OnEnter", Mark.OnEnter)
  cb:SetScript("OnLeave", Mark.OnLeave)
  Mark.on, Mark.onLabel = cb, label
  local y = K.PAD + I.CHECK_H + K.GAP
  Mark.shapes, Mark.colors, Mark.dots, Mark.steps = {}, {}, {}, {}
  for i, id in ipairs(Icon.MARKER_SHAPES) do
    local b = Draw.Control(body, K.SHAPE_W, K.SHAPE_H, s)
    Draw.Fill(b, K.GROUND[1], K.GROUND[2], K.GROUND[3])
    b.what, b.id = "shape", id
    b:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD + (i - 1) * (K.SHAPE_W + K.SHAPE_GAP), -y)
    Mark.shapes[i] = b
  end
  y = y + K.SHAPE_H + K.GAP
  Mark.colorY = y
  for i, id in ipairs(Icon.MARKER_COLORS) do
    local b = Draw.Swatch(body, false, s)
    b.what, b.id = "color", id
    Mark.colors[i] = b
  end
  y = y + K.SWATCH + K.GAP
  -- Anchor: nine dots in reading order, three by three.
  for i, id in ipairs(Icon.MARKER_CORNERS) do
    local b = Draw.Control(body, K.DOT, K.DOT, s)
    b.what, b.id = "corner", id
    local r, c = math.floor((i - 1) / 3), (i - 1) % 3
    b:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD + c * (K.DOT + K.DOT_GAP), -(y + r * (K.DOT + K.DOT_GAP)))
    Mark.dots[i] = b
  end
  -- Offset X and Offset Y: a name, the value and two arrows each, beside
  -- the grid.
  local gridW = 3 * K.DOT + 2 * K.DOT_GAP
  local glyphs = { { "arrow-left", "arrow-right" }, { "arrow-down", "arrow-up" } }
  Mark.offLabels, Mark.offValues = {}, {}
  for line = 1, 2 do
    local ly = y + (line - 1) * (K.ARROW + K.DOT_GAP + 6) + 2
    local name = Draw.Words(body, L[line == 1 and "OPT_MINIMAP_OFFSETX_TITLE" or "OPT_MINIMAP_OFFSETY_TITLE"])
    name:SetPoint("TOPLEFT", body, "TOPLEFT", K.PAD + gridW + 2 * K.GAP, -ly)
    Mark.offLabels[line] = name
    local value = Draw.Words(body, nil)
    value:SetJustifyH("RIGHT")
    Mark.offValues[line] = value
    for j = 1, 2 do
      local b = Draw.Arrow(body, glyphs[line][j], s)
      b.what, b.id, b.line = "offset", (j == 1) and -1 or 1, line
      b:SetPoint("TOPLEFT", body, "TOPLEFT", K.CARD_W - K.PAD - (3 - j) * K.ARROW - (2 - j) * K.ARROW_GAP, -ly)
      Mark.steps[#Mark.steps + 1] = b
    end
    value:SetPoint("RIGHT", Mark.steps[#Mark.steps - 1], "LEFT", -K.LABEL_GAP, 0)
  end
  y = y + 3 * K.DOT + 2 * K.DOT_GAP + K.PAD
  card:SetHeight(y)
  -- What the inspector says for each control (Draw.Say), and what the
  -- Preview answers with meanwhile, as each row did: Shape its shapes,
  -- Color its colors, Anchor its grid, the offsets the icon as set.
  local modes = S.mmModes
  Mark.entries = {
    shape = Draw.Entry("OPT_MINIMAP_MARKER_TITLE", L["OPT_MINIMAP_MARKER_DESC"]),
    color = Draw.Entry("OPT_MINIMAP_MARKERCOLOR_TITLE", L["OPT_MINIMAP_MARKERCOLOR_DESC"]),
    corner = Draw.Entry("OPT_MINIMAP_ANCHOR_TITLE", L["OPT_MINIMAP_ANCHOR_DESC"]),
    offset = { Draw.Entry("OPT_MINIMAP_OFFSETX_TITLE", L["OPT_MINIMAP_OFFSETX_DESC"]),
      Draw.Entry("OPT_MINIMAP_OFFSETY_TITLE", L["OPT_MINIMAP_OFFSETY_DESC"]) },
  }
  modes[Mark.entries.shape], modes[Mark.entries.color], modes[Mark.entries.corner] = "marker", "color", "corner"
  modes[Mark.entries.offset[1]], modes[Mark.entries.offset[2]] = "set", "set"
  card.closed = Mark.Closed
  local skin = ns.Skin
  if skin and type(skin.Refresh) == "function" then pcall(skin.Refresh, card) end
  Mark.frame = card
  return card
end

-- Read again from what stands now; made nothing.
function Mark.Fill()
  local Icon = MB()
  Mark.Build()
  local UI = ns.MailboxUI
  local icon = Icon.GetEnabled() and true or false
  local memory = UI.GetOption("mailMemory") and true or false
  local warning = (UI.GetMemoryWarn and UI.GetMemoryWarn() or "any") ~= "off"
  local marked = Icon.GetMarkerOn() and true or false
  local why = (not memory and "OPT_MINIMAP_WHY_MEMORY") or (not warning and "OPT_MINIMAP_WHY_WARN")
    or (not marked and "OPT_MINIMAP_WHY_MARKER") or "OPT_MINIMAP_WHY_SWITCH"
  local marking = icon and memory and warning and marked
  local off = (not marking) and why or nil
  Mark.on:SetChecked(marked)
  Mark.on:SetEnabled(icon and memory and warning)
  ns.Theme.SetColor(Mark.onLabel, (icon and memory and warning) and "textPrimary" or "textDisabled")
  local shape, color, corner = Icon.GetMarker(), Icon.GetMarkerColor(), Icon.GetMarkerCorner()
  for i = 1, #Mark.shapes do
    local b = Mark.shapes[i]
    Icon.PaintMarkerFace(b.Art, b, K.SHAPE_ICON, b.id, color)
    Draw.State(b, b.id == shape, off)
  end
  local picker = ns.Theme.CanPickColor and ns.Theme.CanPickColor() or false
  local n = 0
  for i = 1, #Mark.colors do
    local b = Mark.colors[i]
    if b.id ~= "custom" or picker then
      n = n + 1
      if b.id == "custom" then
        Draw.Fill(b, Icon.GetMarkerCustom())
      else
        Draw.Fill(b, Icon.MarkerRGB(b.id))
      end
      Draw.State(b, b.id == color, off)
    end
  end
  for i = 1, #Mark.colors do
    local b = Mark.colors[i]
    if i <= n then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", Mark.frame.Body, "TOPLEFT", K.PAD + (i - 1) * K.SWATCH_PITCH, -Mark.colorY)
      b:Show()
    else
      b:Hide()
    end
  end
  for i = 1, #Mark.dots do
    local b = Mark.dots[i]
    local chosen = b.id == corner
    Draw.State(b, chosen, off)
    -- The spot chosen filled in the accent's mark tone.
    local r, g, bl
    if chosen then
      local T = ns.Theme
      if T.GetAccentTone then r, g, bl = T.GetAccentTone("mark") else r, g, bl = T.GetAccent() end
    end
    Draw.Fill(b, r, g, bl)
  end
  local ox, oy = Icon.GetMarkerX(), Icon.GetMarkerY()
  local T = ns.Theme
  for line = 1, 2 do
    Mark.offValues[line]:SetText(Signed(line == 1 and ox or oy))
    T.SetColor(Mark.offLabels[line], off and "textDisabled" or "textPrimary")
    T.SetColor(Mark.offValues[line], off and "textDisabled" or "accent")
  end
  for i = 1, #Mark.steps do
    local b = Mark.steps[i]
    local v = (b.line == 1) and ox or oy
    local at = (b.id < 0 and v <= Icon.MARKER_OFFSET_MIN) or (b.id > 0 and v >= Icon.MARKER_OFFSET_MAX)
    Draw.State(b, false, off)
    if not off and at then b:SetAlpha(0.4) end
    b.atEnd = at
  end
  Mark.off = off
end

function Mark.Open()
  local row = Mark.row
  if not (row and row.control:IsEnabled()) then return nil end
  Mark.Fill()
  Pop.Show(Mark.frame, row.control, row)
  ns.Core.UI.Dropdown.TurnCaret(row.control, true)
  return Mark.frame
end

function Mark.Closed(opener)
  if opener then ns.Core.UI.Dropdown.TurnCaret(opener, false) end
end

-- A search pick in the marker's card: the card open, and the control.
function Mark.OpenOn(c)
  local card = Mark.Open()
  if not card then return nil end
  local list = c.list and Mark[c.list]
  if list then
    for i = 1, #list do
      local b = list[i]
      if b:IsShown() and (c.id == nil or b.id == c.id) and (c.line == nil or b.line == c.line) then return b end
    end
  end
  return card
end

function Mark.FindLines()
  local Icon = MB()
  if not Icon then return nil end
  local lines = {}
  local function Group(titleKey, list, ids, names)
    local g = { name = L[titleKey], list = list, choices = {} }
    for _, id in ipairs(ids) do g.choices[#g.choices + 1] = { name = L[names[id]], list = list, id = id } end
    lines[#lines + 1] = g
  end
  Group("OPT_MINIMAP_MARKER_TITLE", "shapes", Icon.MARKER_SHAPES, NAMES.shape)
  Group("OPT_MINIMAP_MARKERCOLOR_TITLE", "colors", Icon.MARKER_COLORS, NAMES.color)
  Group("OPT_MINIMAP_ANCHOR_TITLE", "dots", Icon.MARKER_CORNERS, NAMES.anchor)
  lines[#lines + 1] = { name = L["OPT_MINIMAP_OFFSETX_TITLE"], list = "steps", line = 1 }
  lines[#lines + 1] = { name = L["OPT_MINIMAP_OFFSETY_TITLE"], list = "steps", line = 2 }
  return lines
end

function Mark.SCRIPT.enter(b)
  b.Wash:Show()
  local what, id = b.what, b.id
  local entries = Mark.entries
  if what == "shape" then
    Draw.Tip(b, L[NAMES.shape[id]])
  elseif what == "color" then
    Draw.Tip(b, L[NAMES.color[id]])
  elseif what == "corner" then
    Draw.Tip(b, L[NAMES.anchor[id]])
  elseif b.off then
    Draw.Tip(b, L[b.line == 1 and "OPT_MINIMAP_OFFSETX_TITLE" or "OPT_MINIMAP_OFFSETY_TITLE"])
  end
  if what == "offset" then Draw.Say(entries.offset[b.line]) else Draw.Say(entries[what]) end
end

function Mark.SCRIPT.leave(b)
  b.Wash:Hide()
  Draw.Untip(b)
  Draw.Say(nil)
end

function Mark.SCRIPT.click(b)
  if b.off then return end
  local Icon = MB()
  local what, id = b.what, b.id
  if what == "shape" then
    Icon.SetMarker(id)
  elseif what == "color" then
    if id == "custom" then
      if not Icon.PickMarkerColor(Mark.Picked) then return end
    else
      Icon.SetMarkerColor(id)
    end
  elseif what == "corner" then
    Icon.SetMarkerCorner(id)
  elseif what == "offset" then
    if b.atEnd then return end
    if b.line == 1 then Icon.SetMarkerX(Icon.GetMarkerX() + id) else Icon.SetMarkerY(Icon.GetMarkerY() + id) end
  end
  Mark.Picked()
end

function Mark.Picked()
  if Mark.frame and Mark.frame:IsShown() then Mark.Fill() end
  if Mark.row then Rows.PaintDropdown(Mark.row) end
  Ctx.Repaint()
end

function Mark.OnClick(cb)
  local Icon = MB()
  Icon.SetMarkerOn(cb:GetChecked() and true or false)
  if type(SOUNDKIT) == "table" then
    PlaySound(cb:GetChecked() and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
  end
  State.MinimapRows()
  Mark.Picked()
end

-- Marker on the icon is the row's own setting: the row's words stay.
function Mark.OnEnter()
  Draw.Say(nil)
end

function Mark.OnLeave()
  Draw.Say(nil)
end

-------------------------------------------------------------
-- The tab
-------------------------------------------------------------

-- Whatever greys or changes elsewhere (State.MinimapRows): each tile, tick
-- and face drawn again, a card whose tile or row went grey closed, an open
-- card read again.
function Pages.MinimapState()
  for i = 1, #KINDS do
    local cell = Kinds.rows[KINDS[i]]
    if cell then Kinds.PaintAdjust(cell.adjust) end
  end
  if Kinds.style then Rows.PaintDropdown(Kinds.style) end
  Card.PaintBoxes()
  if Mark.row then Rows.PaintDropdown(Mark.row) end
  local card = Pop.card
  if card then
    local row = Pop.row
    local live = row and row.control and row.control:IsEnabled()
    if not live then
      Pop.Close()
    elseif card == Card.frame then
      Card.Fill(Card.kind)
    elseif card == Mark.frame then
      Mark.Fill()
    end
  end
  Kinds.PaintAll()
end

-- The Minimap tab (Core/MinimapButton.lua): the switch, then When it shows
-- and Icon. Resolved at click time like every other binding, so the page
-- stays honest if the module is absent. A row or tile grey because another
-- setting is off says what turns it on (Rows.Why); with the switch off,
-- every one says to turn the icon on.
function Pages.minimap(col)
  local Icon = MB()
  -- With EllesmereUI's minimap module running, Postbox restyles its own
  -- mail icon in place rather than drawing a second one; position and size
  -- are then EllesmereUI's to control, so those rows would be dead weight
  -- and are left out (see Core/MinimapButton.lua section 3).
  local hostStyled = Icon and Icon.IsHostStyled and Icon.IsHostStyled()
  local desc = hostStyled and L["OPT_MINIMAP_DESC_EUI"] or L["OPT_MINIMAP_DESC"]
  S.idle.minimap.text = desc
  Kinds.page = col
  -- The tiles' pulse plays only while the tab shows them.
  col.frame:HookScript("OnHide", Kinds.Stop)
  col.frame:HookScript("OnShow", Kinds.PaintAll)

  Rows.Check(col, {
    master = true, title = L["OPT_MINIMAP_TITLE"], text = desc,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetEnabled() end,
    set = function(on) if ns.MinimapButton then ns.MinimapButton.SetEnabled(on) end end,
    after = State.Minimap,
  })

  local block = Rows.Block(col, "OPT_MINIMAP_WHY_SWITCH")
  S.minimapBlock = block
  -- The rows and tiles that grey with another setting (State.MinimapRows),
  -- and what the marker's card answers with (Mark).
  local modes, rows = Pages.MinimapTables()

  -- When it shows: a tile each, in the order the rule reads them
  -- (MinimapButton's Evaluate).
  Rows.Group(block, L["OPT_MINIMAP_GROUP_SHOWS"])
  Kinds.Tiles(block, rows)
  Rows.Why(rows.here, "OPT_MINIMAP_WHY_MEMORY_SHOW")
  Rows.Why(rows.alts, "OPT_MINIMAP_WHY_MEMORY_SHOW")

  -- Icon: its style, its count, the marker it wears for expiring mail, then
  -- its size, where it sits on the map and the lock on moving it.
  -- EllesmereUI's button wears all of it but the size; under their minimap
  -- that, the place and the lock are EllesmereUI's, and one quiet line says
  -- so in their place. Last, what Ctrl-click on the icon does.
  Rows.Group(block, L["OPT_MINIMAP_GROUP_ICON"])
  -- Where the icon was moved to, besides the choice: the spot on the rim a
  -- shift-drag left (Custom) and the one on screen (Anywhere on screen).
  -- Read only by Reset this tab (TabReset.Units).
  local function MovedTo()
    local store = ns.Store
    local prefs = store and store.Get and store.Get("profile.minimap")
    if type(prefs) ~= "table" then return nil end
    return tostring(prefs.angle) .. "|" .. tostring(prefs.offsetX) .. "|" .. tostring(prefs.offsetY)
  end
  -- The glow, pulse and shadow every kind falls back to are the tab's
  -- settings too, though no row shows them now (each kind's card shows
  -- what it wears): Reset this tab clears them with the rest.
  local newRow = rows.new
  local shared = {
    function() return ns.MinimapButton and ns.MinimapButton.GetShadow() end,
    function() return ns.MinimapButton and ns.MinimapButton.GetPulse() end,
    function() return ns.MinimapButton and ns.MinimapButton.GetGlowColor() end,
    function()
      local r, g, b = ns.MinimapButton.GetGlowCustom()
      return r and string.format("%.3f %.3f %.3f", r, g, b) or false
    end,
  }
  for i = 1, #shared do newRow.moreGets[#newRow.moreGets + 1] = shared[i] end

  -- Icon style: New mail's icon, which every other kind wears unless its
  -- card gives it one of its own (Same as New mail). One box, its face the
  -- icon as New mail shows it, its list the styles with their pictures.
  do
    local items = Kinds.Items("new")
    local style = Rows.New(block, I.ROW_H)
    Rows.Cell(block, style, I.ROW_W, L["OPT_MINIMAP_ICON_TITLE"], L["OPT_MINIMAP_ICON_DESC"])
    style.kindId = "new"
    Rows.AddDropdown(style, {
      items = items, artLeft = true, paintArt = Kinds.PaintArt, beforeOpen = Kinds.BeforeOpen,
      onItemEnter = Kinds.ItemEnter, onItemLeave = Kinds.ItemLeave, maxListHeight = 16 * 20 + 8,
      get = function() return Kinds.IconId("new") end,
      set = function(id)
        local _, _, byId = Kinds.Items("new")
        local item = byId[id]
        local Mod = MB()
        if not (item and Mod) then return end
        Mod.SetKindIcon("new", item.entry.form, item.entry.id)
        Kinds.Changed("new")
      end,
    }, I.DD_W)
    style.entry.stage = "minimap"
    Kinds.style = style
  end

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
  -- count to size: listed and grey, as every row that waits on another is.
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

  -- The marker for expiring mail: one row, its card (Mark).
  Mark.Row(block, modes, rows)

  if hostStyled then
    -- One quiet line, not a paragraph: the whole of it is in the inspector.
    Rows.Note(block, L["OPT_MINIMAP_EUI_SHORT"], L["OPT_MINIMAP_EUI_SHORT"], L["OPT_MINIMAP_EUI_STYLED"])
    -- The size, the place and the lock have no rows here, but they are
    -- still this tab's settings, saved for the icon Postbox draws when
    -- EllesmereUI's minimap is gone: Reset this tab puts them back too
    -- (TabReset.Units), as Reset settings does.
    local more = newRow.moreGets
    more[#more + 1] = function() return ns.MinimapButton and ns.MinimapButton.GetIconSize() end
    more[#more + 1] = function() return ns.MinimapButton and ns.MinimapButton.GetPosition() end
    more[#more + 1] = function() return ns.MinimapButton and ns.MinimapButton.GetLocked() end
    more[#more + 1] = MovedTo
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
  -- What Ctrl-click on the icon does (its tooltip says it too): one quiet
  -- line, as EllesmereUI's is; two where its words need them (Kinds.FitNote).
  local quiet = Rows.Note(block, L["OPT_MINIMAP_CTRL_QUIET"], L["OPT_MINIMAP_CTRL_QUIET"], nil)
  quiet.fitSelf = Kinds.FitNote
  Rows.EndBlock(block)
end
