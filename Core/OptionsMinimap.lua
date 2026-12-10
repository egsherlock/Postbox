local _, ns = ...

-- =====================================================================
-- Postbox :: Options > Minimap
-- ---------------------------------------------------------------------
-- The Minimap tab (Pages.minimap), built in this file of its own on the
-- options panel's sections (Core/OptionsPanel.lua hands them over as
-- Panel.Inner; that file stays clear of the 200 locals a chunk may hold).
-- The drawing it was built from is the f126 and f127 batches' M17 to M21
-- and f129's M22 to M24: the settings under the tiles, Icon picked per
-- kind, every choice a dropdown, a checkbox or a slider, and a preview of
-- the icon on a piece of minimap with a loupe under it, with Play.
--
-- Top to bottom: the switch; When it shows, the four kinds of mail side
-- by side as tiles -- New mail, Mail waiting here, Mail on other
-- characters, Nothing waiting, in the order the rule reads them -- each the
-- kind's icon as the map draws it on a patch of the minimap's ground, its
-- name under it, at its top left a tick that says whether the kind shows
-- (cleared, it is Hidden and keeps the look it had: MinimapButton's
-- SetShown; New mail always shows, its tick gray). A click on a tile's
-- picture or name selects that kind (ringed, its name in white): one is
-- always selected, New mail at each open of the panel, and which is never
-- saved. Under the tiles the selected kind's own rows, the same rows in
-- the same places for every kind, so nothing moves on a switch: its icon
-- (New mail's is Icon style, the icon every kind set to Same as New mail
-- wears; Nothing waiting's has its Snooze mark tick beside the box), Size,
-- Color with its Dimmed tick beside the box, Glow, Pulse, Shadow and
-- Offset (X and Y on one row), their closed lists saying their words alone
-- (the stage shows the picture; Color and Glow keep their color's square,
-- as every color list of the options does); a row the kind cannot use is
-- gray and says why. Then Icon: Count on icon, Count size, and Size,
-- Anchor, Position, Offset and Lock (with Reset beside it, Place) on
-- Postbox's own button or EllesmereUI's line on theirs. Last, Expiry
-- marker: Shape (Off, or the shape that turns it on), Color, Size,
-- Position and Offset.
--
-- Beside them the stage (Stage): one scene on a soft, blurred ground --
-- a minimap, round or square as the player's is, with the selected kind's
-- icon at its true size where it stands on the player's map, and under it,
-- joined to the icon's box by a hairline over the map, a loupe with the
-- same scene enlarged, level with the rows being set, both drawn as
-- MinimapButton draws the icon (its count and marker as samples); then the
-- kind's words. A choice pointed at in an open list shows there, and on its
-- tile, before it is picked, saving nothing. Over it all a Preview line, as
-- the Mail and Window tabs' drawings have, with two keys after the word:
-- the expiry marker shown or hidden there, and Play, which shows each kind
-- in turn as the map goes from one to the next, down the kinds and back up;
-- neither changes anything, and Play stops at a touch.
--
-- Every control writes what the control it replaced wrote (MinimapButton,
-- sections 8 and 8b): Size, Dimmed and Glow are the look a kind had
-- (MinimapButton 1b, Looks.Parts). A kind's own Glow color, Pulse and
-- Shadow fall back to the shared ones until set (MinimapButton 1d). Reset this tab clears
-- every one, the kinds' own and the shared, as it clears every other
-- setting of the tab.
--
-- Light: nothing here runs while the panel is closed. The tiles' and the
-- stage's pulses play only while the tab shows them, and Play's one clock
-- and the motion it starts are animation groups, stopped with the stage,
-- the tab or the window. Every row is made once with the page; a hover or
-- a step of Play builds nothing.
-- =====================================================================

local Panel = ns.OptionsPanel
local L = ns.L
local I = Panel.Inner
local S, Rows, Ctx, Insp, Pages, State, Tip = I.S, I.Rows, I.Ctx, I.Insp, I.Pages, I.State, I.Tip

-- The numbers. The tiles (M16): four across the row's room, 91 x 54 and
-- four apart, the icon at 26, the tick two in from the tile's corner; the
-- row 4 over them, the name 5 under them and 6 under the name; the chosen
-- tile's ring. The stage (M22): the map's room at the scene's top, the
-- map's side and its middle in the scene (centred across), the box round
-- the icon, the loupe's height and its inset from the scene's sides, the
-- least hairline between them, the caption under the loupe, the keys,
-- their gap and the heading's gap before them (the Mail tab's, between
-- Preview and Test mail), and Play's step (one Steady breath,
-- MinimapButton's PULSE_SPEC). The world round the map: 4 maps across
-- (Media/minimap-stage-world.tga, the map at its middle). The map's room
-- is 28 taller than the map needs since 2.1 (f146's M33), its middle
-- lower, so the game's own spot over the map (WoW Forever's) shows with
-- room; the dots of a ring pointed at (Stage.PaintRing), DOTS of them,
-- DOT across.
-- The Offset rows (M23): each slider's part of the row, X and Y side by
-- side at its right.
local K = {
  TILE_W = 91, TILE_H = 54, TILE_GAP = 4, TILE_ICON = 26, TILE_INSET = 2,
  TILE_TOP = 4, CAP_GAP = 5, CAP_FOOT = 6, RING = 2,
  FACE_MARK = 40, KEY_MARK = 13,
  CTX_TOP = 11,
  MAP_H = 178, MAP = 140, MAP_X = 109, MAP_Y = 106, WORLD_W = 560, DOTS = 64, DOT = 2,
  FOCUS_PAD = 4, LOUPE_H = 104, LOUPE_IN = 8, LINK_MIN = 14, CAP_TOP = 5, FOOT = 4,
  KEY = 22, KEY_GAP = 4, HEAD_GAP = 8, STEP = 4.5, STEP_NEW = 6.5,
  HALF_W = 162, HALF_CONTROL = 118,
  -- The hairline edges' light (Stage.Edge); while Play runs, the loupe's
  -- foot as four bars (Stage.BuildBars): their gap, the playing kind's
  -- track (the light this dark) and a passed-over kind's strength; the
  -- fill's start across (BagView's rule grows from the same).
  EDGE_LIGHT = { 0.94, 0.94, 0.93, 0.85 },
  BAR_GAP = 3, BAR_TRACK = 0.5, BAR_FAINT = 0.3, BAR_FROM = 0.02,
  -- The minimap's own average value, as the tiles stand on; the world
  -- round the map piece, darker, under the world's art.
  GROUND = { 0.40, 0.41, 0.38 },
  WORLD = { 0.13, 0.14, 0.12 },
  -- The caption's ink on the scene's own ground, live and gray.
  CAP_INK = { 0.89, 0.89, 0.89 }, CAP_OFF = { 0.50, 0.50, 0.50 },
  MAP_FILE = "Interface\\AddOns\\Postbox\\Media\\minimap-stage.tga",
  SQUARE_FILE = "Interface\\AddOns\\Postbox\\Media\\minimap-stage-square.tga",
  WORLD_FILE = "Interface\\AddOns\\Postbox\\Media\\minimap-stage-world.tga",
  VIGNETTE_FILE = "Interface\\AddOns\\Postbox\\Media\\minimap-stage-vignette.tga",
}

local KINDS = { "new", "here", "alts", "none" }
local WORDS = {
  new = { "OPT_MINIMAP_LOOK_NEW_TITLE", "OPT_MINIMAP_LOOK_NEW_DESC_ANY" },
  here = { "OPT_MINIMAP_LOOK_HERE_TITLE", "OPT_MINIMAP_LOOK_HERE_DESC" },
  alts = { "OPT_MINIMAP_LOOK_ALTS_TITLE", "OPT_MINIMAP_LOOK_ALTS_DESC" },
  none = { "OPT_MINIMAP_LOOK_NONE_TITLE", "OPT_MINIMAP_LOOK_NONE_DESC" },
}
-- The names the tab already has, by id.
local NAMES = {
  size = { full = "OPT_MINIMAP_SIZE_FULL", small = "OPT_MINIMAP_LOOK_SMALL" },
  color = { off = "OPT_ALERT_OFF", own = "OPT_MINIMAP_COLOR_OWN", gray = "OPT_MINIMAP_COLOR_GRAY", blue = "OPT_MINIMAP_COLOR_BLUE",
    green = "OPT_MINIMAP_COLOR_GREEN", purple = "OPT_MINIMAP_COLOR_PURPLE", gold = "OPT_MINIMAP_GLOWCOLOR_GOLD",
    class = "OPT_COLOR_CLASS", custom = "OPT_MINIMAP_GLOWCOLOR_CUSTOM", red = "OPT_MINIMAP_MARKERCOLOR_RED",
    accent = "OPT_MINIMAP_GLOWCOLOR_ACCENT", white = "OPT_MINIMAP_GLOWCOLOR_WHITE" },
  pulse = { off = "OPT_MINIMAP_PULSE_OFF", gentle = "OPT_MINIMAP_PULSE_GENTLE", steady = "OPT_MINIMAP_PULSE_STEADY",
    strong = "OPT_MINIMAP_PULSE_STRONG" },
  shape = { dot = "OPT_MINIMAP_MARKER_DOT", ring = "OPT_MINIMAP_MARKER_RING", square = "OPT_MINIMAP_MARKER_SQUARE",
    diamond = "OPT_MINIMAP_MARKER_DIAMOND", bar = "OPT_MINIMAP_MARKER_BAR", x = "OPT_MINIMAP_MARKER_X",
    exclamation = "OPT_MINIMAP_MARKER_EXCLAMATION", triangle = "OPT_MINIMAP_MARKER_TRIANGLE" },
  msize = { small = "OPT_MINIMAP_COUNTSIZE_SMALL", normal = "OPT_MINIMAP_COUNTSIZE_NORMAL",
    large = "OPT_MINIMAP_COUNTSIZE_LARGE" },
  anchor = { TOPLEFT = "OPT_MINIMAP_ANCHOR_TL", TOP = "OPT_MINIMAP_ANCHOR_T", TOPRIGHT = "OPT_MINIMAP_ANCHOR_TR",
    LEFT = "OPT_MINIMAP_ANCHOR_L", CENTER = "OPT_MINIMAP_ANCHOR_C", RIGHT = "OPT_MINIMAP_ANCHOR_R",
    BOTTOMLEFT = "OPT_MINIMAP_ANCHOR_BL", BOTTOM = "OPT_MINIMAP_ANCHOR_B", BOTTOMRIGHT = "OPT_MINIMAP_ANCHOR_BR" },
  -- The styles, as the Icon style list named them: each "clean" restyle
  -- the original's name and the clean suffix, the sealed family one name
  -- numbered (Sealed letter 3 a key of its own); Flag down and Flat letter
  -- by the names they had as Nothing waiting's own icons.
  style = { letter = "OPT_MINIMAP_ICON_LETTER", sealed = "OPT_MINIMAP_ICON_SEALED",
    stamped = "OPT_MINIMAP_ICON_STAMPED", stampedclean = "OPT_MINIMAP_ICON_STAMPED_B",
    weathered = "OPT_MINIMAP_ICON_WEATHERED", bundle = "OPT_MINIMAP_ICON_BUNDLE", open = "OPT_MINIMAP_ICON_OPEN",
    scroll = "OPT_MINIMAP_ICON_SCROLL", seal = "OPT_MINIMAP_ICON_SEAL", parcel = "OPT_MINIMAP_ICON_PARCEL",
    mailbag = "OPT_MINIMAP_ICON_MAILBAG", satchel = "OPT_MINIMAP_ICON_SATCHEL", quill = "OPT_MINIMAP_ICON_QUILL",
    pillar = "OPT_MINIMAP_ICON_PILLAR", stone = "OPT_MINIMAP_ICON_STONE", wood = "OPT_MINIMAP_ICON_WOOD",
    gold = "OPT_MINIMAP_ICON_GOLD", blizzard = "OPT_MINIMAP_ICON_GAMEOWN", postbox = "OPT_MINIMAP_ICON_POSTBOX",
    flagdown = "OPT_MINIMAP_ART_FLAGDOWN", flatletter = "OPT_MINIMAP_ART_FLATLETTER",
    retailenvelope = "OPT_MINIMAP_ICON_RETAIL" },
  clean = { letterclean = "letter", bundleclean = "bundle", parcelclean = "parcel", pillarclean = "pillar",
    stoneclean = "stone", woodclean = "wood", goldclean = "gold" },
  -- The styles of every Icon list in three groups, in this order, each
  -- under its heading: the game's own icons (the style id "blizzard":
  -- each game's own mail icon, MinimapButton's ICONS; WoW Forever's
  -- Retail envelope beside it), the two flat ones, then the painted: every
  -- style not named here, by name. The named ones keep the order given.
  -- The one place the grouping is set (Kinds.Group reads it); a group
  -- with nothing in a list has no heading there.
  groups = {
    { head = "OPT_MINIMAP_ICON_HEAD_BLIZZARD", ids = { "blizzard", "retailenvelope" } },
    { head = "OPT_MINIMAP_ICON_HEAD_FLAT", ids = { "flatletter", "postbox" } },
    { head = "OPT_MINIMAP_ICON_HEAD_PAINTED" },
  },
  -- The heading over a kind's own icons in its Icon list, saying what they
  -- are (Mail on other characters': Group icons); a kind not named here,
  -- should one get icons of its own, says "Its own icon".
  artHead = { alts = "OPT_MINIMAP_ICON_GROUPS" },
  -- Letters a sort reads as their plain one (the French crests' É), so a
  -- name sorts where its language puts it (Kinds.SortKey).
  fold = { ["\195\160"] = "a", ["\195\161"] = "a", ["\195\162"] = "a", ["\195\164"] = "a",
    ["\195\128"] = "a", ["\195\129"] = "a", ["\195\130"] = "a", ["\195\132"] = "a",
    ["\195\167"] = "c", ["\195\135"] = "c", ["\195\168"] = "e", ["\195\169"] = "e", ["\195\170"] = "e",
    ["\195\171"] = "e", ["\195\136"] = "e", ["\195\137"] = "e", ["\195\138"] = "e", ["\195\139"] = "e",
    ["\195\173"] = "i", ["\195\174"] = "i", ["\195\175"] = "i", ["\195\141"] = "i", ["\195\142"] = "i",
    ["\195\143"] = "i", ["\195\179"] = "o", ["\195\180"] = "o", ["\195\182"] = "o", ["\195\147"] = "o",
    ["\195\148"] = "o", ["\195\150"] = "o", ["\195\186"] = "u", ["\195\187"] = "u", ["\195\188"] = "u",
    ["\195\185"] = "u", ["\195\154"] = "u", ["\195\155"] = "u", ["\195\156"] = "u", ["\195\153"] = "u",
    ["\195\177"] = "n", ["\195\145"] = "n", ["\195\159"] = "ss" },
}

-- The sections of this file, declared together so each reaches the others.
local Draw, Kinds, Section, Expiry, Stage, Place = {}, {}, {}, {}, {}, {}

local function MB() return ns.MinimapButton end

-------------------------------------------------------------
-- Draw: the tiles' and the lists' pictures
--
-- Plain drawings of Postbox's own, so each reads the same in every look.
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

-- A ring in the accent's mark tone as it is now, or the disabled gray.
function Draw.Accent(ring, off)
  local T = ns.Theme
  if off then
    for i = 1, 4 do T.FillColor(ring[i], "textDisabled") end
    return
  end
  local r, g, b
  if T.GetAccentTone then r, g, b = T.GetAccentTone("mark") else r, g, b = T.GetAccent() end
  for i = 1, 4 do ring[i]:SetVertexColor(r or 1, g or 1, b or 1, 1) end
end

function Draw.Chrome(ring, a)
  for i = 1, 4 do ns.Theme.FillChrome(ring[i], a) end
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

function Draw.Untip(b)
  if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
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
-- ticked and gray, its tooltip saying why. A click anywhere else on the
-- tile or its name selects the kind (Kinds.Select): its tile ringed in the
-- accent, its name in white, its rows under the tiles. A kind the panel
-- cannot know (Mail Memory off) is gray with its tick; with the icon off
-- all four are, and still.
--
-- A kind's icon is the first of its rows: ONE list per kind, each choice
-- with its picture, in groups with quiet headings -- Same as New mail
-- first, then Its own icon (Mail on other characters': Group icons) and the
-- styles (MB.KindIconChoices) in three groups, Blizzard (Game's own, and
-- Retail envelope where it exists), Flat and Painted, the painted by name
-- (NAMES.groups, Kinds.SortStyles) -- a choice this host
-- cannot draw listed faint, its tooltip saying why, never left out. Closed,
-- the list says its choice's words alone: the stage shows its picture.
-------------------------------------------------------------

-- The art the lists' items carry: one table, so the select knows they have
-- art; the owner draws it.
Kinds.PIC = {}
-- The four tiles' cells, by kind; the items each kind's icon list holds.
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

-- The icon list's items for `kind`, made once from MB.KindIconChoices and
-- kept (the list and Find a setting list the same), and the item ids by
-- form and id (the getter's lookup).
function Kinds.Items(kind)
  local kept = Kinds.lists[kind]
  if kept then return kept.items, kept.ids, kept.byId end
  local items, ids, byId = Kinds.MakeItems(kind)
  Kinds.lists[kind] = { items = items, ids = ids, byId = byId }
  return items, ids, byId
end

-- The id `kind`'s list shows now.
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
  local items, ids, byId = {}, { same = {}, style = {}, art = {} }, {}
  local last
  for i = 1, #choices do
    local e = choices[i]
    if e.group ~= last then
      last = e.group
      -- The styles' headings are their groups' (Kinds.SortStyles).
      local head = (e.group == "art" and (NAMES.artHead[kind] or "OPT_MINIMAP_ICON_OWN")) or nil
      if head then items[#items + 1] = { heading = true, name = L[head] } end
    end
    local id, name
    if e.form == "same" then
      id, name = "same", L["OPT_MINIMAP_ICON_SAME"]
    else
      id = e.form .. ":" .. e.id
      name = e.name and L[e.name] or Kinds.StyleName(e.id)
    end
    local item = { id = id, name = name, icon = Kinds.PIC, kind = kind, entry = e, what = "icon" }
    items[#items + 1] = item
    ids[e.form][e.id or "same"] = id
    byId[id] = item
  end
  Kinds.SortStyles(items)
  return items, ids, byId
end

-- A style's group (an index of NAMES.groups) and its place among the ids
-- that group names (nil: by name), from one lookup made the first time.
function Kinds.Group(id)
  local by = Kinds.groupOf
  if not by then
    by = {}
    for g = 1, #NAMES.groups do
      local ids = NAMES.groups[g].ids
      if ids then
        for j = 1, #ids do by[ids[j]] = { g, j } end
      else
        Kinds.groupRest = g
      end
    end
    Kinds.groupOf = by
  end
  local at = by[id]
  if at then return at[1], at[2] end
  return Kinds.groupRest, nil
end

-- A style's place in its list: its group first (NAMES.groups), then the
-- place its group gives it, else its name as the player's language says it
-- (its accented letters read plain, case aside).
function Kinds.SortKey(item)
  local key = item.sortKey
  if not key then
    key = string.lower((string.gsub(item.name or "", "\195[\128-\191]", NAMES.fold)))
    item.sortKey = key
  end
  return key
end

function Kinds.Before(a, b)
  local ga, pa = Kinds.Group(a.entry.id)
  local gb, pb = Kinds.Group(b.entry.id)
  if ga ~= gb then return ga < gb end
  if pa and pb and pa ~= pb then return pa < pb end
  local ka, kb = Kinds.SortKey(a), Kinds.SortKey(b)
  if ka ~= kb then return ka < kb end
  return a.entry.id < b.entry.id
end

-- The styles of a list (its last run of items, MB.KindIconChoices' "style"
-- group) put in that order, each group under its heading, once, as the
-- list is made.
function Kinds.SortStyles(items)
  local first
  for i = 1, #items do
    local e = items[i].entry
    if e and e.group == "style" then
      first = i
      break
    end
  end
  if not first then return end
  local run = {}
  for i = first, #items do run[#run + 1] = items[i] end
  for i = #items, first, -1 do items[i] = nil end
  table.sort(run, Kinds.Before)
  local shown
  for i = 1, #run do
    local g = Kinds.Group(run[i].entry.id)
    if g ~= shown then
      shown = g
      items[#items + 1] = { heading = true, name = L[NAMES.groups[g].head] }
    end
    items[#items + 1] = run[i]
  end
end

-- The owner's drawing of an item's art in the list (Dropdown's paintArt;
-- the closed box shows none, Dropdown's listArt): each choice's own
-- picture (MB.PaintChoice). Its textures made on the holder the first time.
function Kinds.PaintArt(holder, item, size)
  local Icon = MB()
  if not (Icon and item) then return end
  local set = holder.pbSet
  if not set then
    set = Draw.Figure(Draw.Inner(holder), false, false)
    holder.pbSet = set
  end
  Icon.PaintChoice(set, item.entry, size)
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

-- The settings a kind's tile and rows hold, read by Reset this tab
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
    -- Its look's parts, and the keys a mix of them is saved in (Mail
    -- waiting here's; the others' Dimmed), the snooze mark's (Nothing
    -- waiting's) and its icon's,
    -- read as saved so a reset finds each, one that reads as the default
    -- too (Two figures behind, now the Group icon).
    function()
      local Icon = MB()
      local s, d, g = Icon.GetKindParts(kind)
      return tostring(s) .. tostring(d) .. tostring(g)
    end,
    function()
      local store = ns.Store
      local p = store and store.Get and store.Get("profile.minimap")
      if type(p) ~= "table" then return nil end
      if kind == "here" then
        return tostring(p.sizeHere) .. tostring(p.dimHere) .. tostring(p.glowHere) .. tostring(p.iconHere)
      end
      if kind == "alts" then return tostring(p.dimAlts) .. tostring(p.iconAlts) end
      if kind == "none" then return tostring(p.dimNone) .. tostring(p.snoozeNone) .. tostring(p.iconNone) end
      return tostring(p.dimNew)
    end,
    function() local Icon = MB() return Icon and Icon.GetColor(kind) end,
    function()
      local Icon = MB()
      local r, g, b = Icon.GetColorCustom(kind)
      return r and string.format("%.3f %.3f %.3f", r, g, b) or false
    end,
    Own("GetKindShadow"),
  }
  if kind ~= "new" then
    -- Its icon, and the look its tick kept while it is Hidden.
    gets[#gets + 1] = function()
      local form, id = MB().GetKindIcon(kind)
      return tostring(form) .. ":" .. tostring(id)
    end
    gets[#gets + 1] = function() return MB().GetShownLook(kind) end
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

-- The row's height for names `capH` tall.
function Kinds.RowH(capH)
  return K.TILE_TOP + K.TILE_H + K.CAP_GAP + capH + K.CAP_FOOT
end

-- When it shows: the four tiles in one row. -> the row.
function Kinds.Tiles(block, rows)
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
    -- A click on the tile or its name selects the kind.
    cell:SetScript("OnMouseUp", Kinds.TileUp)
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
    -- The ring of the kind selected, over the art.
    local over = CreateFrame("Frame", nil, tile)
    over:SetAllPoints()
    over:SetFrameLevel(tile:GetFrameLevel() + 3)
    cell.ring = Draw.Ring(over, K.RING, "OVERLAY", 7)
    Draw.Shown(cell.ring, false)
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
    if kind == "new" then
      -- New mail always shows: its tick stands ticked and gray for good,
      -- and nothing on its tile greys with the switch but the picture.
      cb:SetChecked(true)
      cb:Disable()
    else
      cell.control = cb
      -- Found by Hidden too, the look its tick clears it to (Find's RowLines).
      cell.findAlso = L["OPT_MINIMAP_LOOK_HIDE"]
    end
    cell.moreGets = Kinds.Gets(kind)
    -- What its rows hold, for Find a setting (Find's RowLines), and the
    -- kind selected for a pick, its row marked (Find.Pick).
    cell.findCard = Section.FindLines(kind)
    cell.openCard = Section.OpenOn
    cell.entry.stage = "minimap"
    Kinds.rows[kind] = cell
    rows[kind] = cell
  end
  return row
end

-- A press let go on a tile or its name: its kind selected.
function Kinds.TileUp(self, button)
  if button and button ~= "LeftButton" then return end
  local kind = self.kindId
  if kind then Kinds.Select(kind) end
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
  State.MinimapRows()
end

-- A tile's name laid out (Rows.Fit): whole, on as many lines as it needs;
-- after the last, the row's height (Kinds.FitRow).
function Kinds.FitName(cell)
  cell.Name:SetText(cell.nameText)
  if cell.kindId == KINDS[#KINDS] then
    Kinds.FitRow()
    Kinds.PaintSelected()
    Stage.Measure()
  end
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

-- Whether a kind's tile is live: the switch on, and Mail Memory on where
-- the kind is made from it.
function Kinds.Live(kind)
  local Icon = MB()
  if not (Icon and Icon.GetEnabled()) then return false end
  if kind == "here" or kind == "alts" then return ns.MailboxUI.GetOption("mailMemory") and true or false end
  return true
end

-- One tile as `kind` shows now, or as the choice pointed at in its rows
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
  local shown = Icon.PaintKind(set, kind, K.TILE_ICON, hover and Kinds.ho or nil)
  if shown then
    if not on then
      set.icon:SetDesaturated(true)
      local layers = set.kinds
      if layers and layers.under then layers.under:SetDesaturated(true) end
      if layers and layers.over then layers.over:SetDesaturated(true) end
    end
  end
  -- Gray with its cell: the switch off, or a kind the panel cannot know.
  tile:SetAlpha(Kinds.Live(kind) and 1 or 0.4)
  if kind ~= "new" then cell.tick:SetChecked(Icon.GetShown(kind) and true or false) end
end

function Kinds.PaintAll()
  for i = 1, #KINDS do Kinds.PaintTile(KINDS[i]) end
end

-- The selected kind's ring in the accent (gray with the switch off), its
-- name in plain white (the palette's brightest ink) while it is live; the
-- others' ring off and their names in the ink their row gives them
-- (Rows.SetEnabled: the label's, or gray while the kind is).
function Kinds.PaintSelected()
  local Icon = MB()
  local off = not (Icon and Icon.GetEnabled())
  local T = ns.Theme
  for i = 1, #KINDS do
    local kind = KINDS[i]
    local cell = Kinds.rows[kind]
    if cell then
      local chosen = kind == S.mmKind
      local live = Kinds.Live(kind)
      Draw.Shown(cell.ring, chosen)
      if chosen then Draw.Accent(cell.ring, off) end
      if chosen and live then
        T.SetGrey(cell.Name, 1)
      else
        T.SetColor(cell.Name, live and Rows.LabelInk() or "textDisabled")
      end
    end
  end
end

-- The tab's page hidden (another tab, the panel closing): the pulse stops.
function Kinds.Stop()
  for i = 1, #KINDS do
    local cell = Kinds.rows[KINDS[i]]
    local pulse = cell and cell.tile.set.pulse
    if pulse then pulse:Stop() end
  end
end

-- A choice pointed at: its kind's tile shows it (`o`, the stage's: its
-- size, glow or color) before it is chosen; nil puts the tile back as it
-- is.
function Kinds.Hover(kind, o)
  local was = Kinds.hk
  Kinds.hk, Kinds.ho = kind, o
  if was and was ~= kind then Kinds.PaintTile(was) end
  if kind then Kinds.PaintTile(kind) end
end

-- `kind` selected: its rows under the tiles, its tile marked, its words
-- the inspector's at rest, the stage on it. Play stops.
function Kinds.Select(kind)
  if not Kinds.rows[kind] then return end
  Stage.StopPlay()
  Section.Unhover()
  S.mmKind = kind
  Section.Show(kind)
  Kinds.PaintSelected()
  S.idle.minimap = Kinds.rows[kind].entry
  if S.tab == "minimap" and S.frame and S.frame:IsShown() then Insp.Repaint() end
  Stage.Paint()
end

-- The panel hidden: Play stops; closed (not stepped aside), New mail is
-- the kind selected at its next open.
function Kinds.PanelHid()
  Stage.StopPlay()
  if S.aside then return end
  -- The marker shows in the preview again at the next open (its key).
  Stage.markHidden = false
  if S.mmKind ~= "new" then Kinds.Select("new") end
end

-------------------------------------------------------------
-- Section: the selected kind's rows
--
-- Built once per kind, the four sets one under the other, only the
-- selected kind's shown (the page stacked again on a switch): every set
-- the same seven rows, so nothing moves. Its icon (New mail's named Icon
-- style: the icon every kind on Same as New mail wears; Nothing waiting's
-- with its Snooze mark tick beside the box, the one setting only that
-- kind's rows carry), Size (Full size or Small), Color (Default icon, the
-- art as painted, or a color; each with its square, as every color list of
-- the options has it) with its Dimmed tick beside the box, Glow (Off or its
-- color) and Pulse, Shadow, and Offset, X and Y on one row (gray where the
-- icon cannot move: EllesmereUI's button, New mail, or a kind without an
-- icon of its own). Size, Dimmed and Glow are the kind's look
-- (MinimapButton 1b: a look saved before reads the same in them); a part a
-- kind cannot change is gray and says why: New mail is always full size,
-- Mail on other characters and Nothing waiting never glow; Dimmed is live
-- on every kind. Closed, the Icon and Size lists say their words alone
-- (the stage shows the picture). Each is a row the panel knows (Rows), so
-- it greys, says its words and is reset as every other; none is in Find a
-- setting as a row (its tile lists them, Section.FindLines). Pointed at, a
-- choice in an open list shows on the tile and the stage before it is
-- picked; nothing is saved until the click.
-------------------------------------------------------------
Section.sets = {}

-- A row of the section: its kind, Find leaves it to the tile, its words
-- are the stage's, and it holds the panel's attention with its kind.
function Section.Own(row, set, what)
  row.findSkip = true
  row.entry.stage = "minimap"
  row.kindId = set.kind
  set[what] = row
  set.rows[#set.rows + 1] = row
  return row
end

-- A dropdown row of the section, `width` the panel's.
function Section.Dropdown(block, set, what, title, text, spec)
  local row = Rows.New(block, I.ROW_H)
  Rows.Cell(block, row, I.ROW_W, title, text)
  Rows.AddDropdown(row, spec, I.DD_W)
  row.onList = Section.ListShown
  return Section.Own(row, set, what)
end

-- A list of the section opening or closing: closed, nothing pointed at.
function Section.ListShown(cell, open)
  if not open then Section.Unhover() end
end

-- A tick of its own beside a row's box (the house's Rows.Side): `whys`,
-- the reasons it may be gray for, each said as a row's is (Rows.Why).
function Section.Side(block, row, title, text, get, set, whys)
  local side = Rows.Side(row, { title = title, text = text, get = get, set = set, after = Section.After, col = block })
  local entry = side.entry
  entry.why = entry.why or {}
  for i = 1, #whys do
    entry.why[whys[i]] = Rows.WhyText(entry.onText, whys[i])
  end
  entry.offText = entry.why[whys[1]]
  Rows.WhyKeep(entry)
  return side
end

-- The tick live or gray, its words saying `why`.
function Section.SideState(row, on, why)
  local side = row and row.side
  if not side then return end
  local entry = side.entry
  if not on and why and entry.why[why] then entry.offText = entry.why[why] end
  Rows.SideEnable(row, on)
end

-- One row of two sliders, X and Y, side by side at its right: the row's
-- name (`title`) and words, and a cell for each slider, its letter before
-- it, both saying the row's words and lighting the row's wash (Rows.Slider's,
-- at half its track).
-- `sx`, `sy`: each slider's min, max, get, set, after. -> the row, the two
-- cells.
function Section.Offset(block, title, text, sx, sy)
  local row = Rows.New(block, I.ROW_H)
  Rows.Cell(block, row, I.ROW_W, title, text)
  local cells = {}
  for i = 1, 2 do
    local spec = (i == 1) and sx or sy
    local cell = CreateFrame("Frame", nil, row)
    cell:SetPoint("TOPRIGHT", row, "TOPRIGHT", -(2 - i) * K.HALF_W, 0)
    cell:SetSize(K.HALF_W, I.ROW_H)
    Rows.Cell(block, cell, K.HALF_W, i == 1 and "X" or "Y", text)
    -- The row's own words, wherever on it the pointer rests, and the
    -- row's wash: the whole row lights as one, on its name, a letter or a
    -- slider alike (Rows.Hover shows a cell's Wash; the half's own stays
    -- hidden, unused).
    cell.entry = row.entry
    cell.Wash = row.Wash
    cell.findSkip = true
    Rows.AddSlider(cell, spec, K.HALF_CONTROL)
    cells[i] = cell
  end
  row.halves = cells
  -- The row's name keeps clear of the X (Rows.Fit).
  row.controlW = 2 * K.HALF_W - I.NAME_X - I.CONTROL_R
  return row, cells[1], cells[2]
end

function Section.Build(block, kind)
  local Icon = MB()
  local set = { kind = kind, rows = {} }
  Section.sets[kind] = set
  local kindName = L[WORDS[kind][1]]
  local picker = ns.Theme.CanPickColor and ns.Theme.CanPickColor() or false
  -- Each kind's first row stands right under the heading: no hairline
  -- over it, whichever kind it is.
  block.first = true
  -- Its icon.
  local items = Kinds.Items(kind)
  Section.Dropdown(block, set, "icon",
    L[kind == "new" and "OPT_MINIMAP_ICON_TITLE" or "OPT_MINIMAP_GROUP_ICON"],
    L[kind == "new" and "OPT_MINIMAP_ICON_DESC" or "OPT_MINIMAP_KINDICON_DESC"], {
      items = items, listArt = true, paintArt = Kinds.PaintArt, beforeOpen = Kinds.BeforeOpen,
      onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave, maxListHeight = 16 * 20 + 8,
      get = function() return Kinds.IconId(kind) end,
      set = function(id)
        local _, _, byId = Kinds.Items(kind)
        local item = byId[id]
        local Mod = MB()
        if not (item and Mod) then return end
        Mod.SetKindIcon(kind, item.entry.form, item.entry.id)
        Section.After()
      end,
    })
  set.icon.items = items
  -- Nothing waiting's snooze mark: a tick beside its icon's box, on
  -- whatever icon it wears.
  if kind == "none" then
    Section.Side(block, set.icon, L["OPT_MINIMAP_SNOOZE_TITLE"], L["OPT_MINIMAP_SNOOZE_DESC"],
      function() return MB().GetSnooze(kind) end,
      function(on) MB().SetSnooze(kind, on) end,
      { "OPT_MINIMAP_WHY_SWITCH", "OPT_MINIMAP_WHY_ENVELOPE", "OPT_MINIMAP_WHY_RING" })
  end
  -- Size: Full size or Small, its words alone (the stage shows it).
  local sizes = {}
  for _, id in ipairs({ "full", "small" }) do
    sizes[#sizes + 1] = { id = id, name = L[NAMES.size[id]], kind = kind, what = "size" }
  end
  Section.Dropdown(block, set, "size", L["OPT_MINIMAP_SIZEKIND_TITLE"], L[WORDS[kind][2]], {
    items = sizes, onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave,
    get = function()
      local small = MB().GetKindParts(kind)
      return small and "small" or "full"
    end,
    set = function(id)
      MB().SetKindSize(kind, id)
      Section.After()
    end,
  })
  -- Color: each choice with its square, Default icon's the one color of
  -- the art it wears (MB.ColorRGB); Custom only where the client has the
  -- picker. Dimmed: a tick beside its box.
  local colors = {}
  for _, id in ipairs((Icon and Icon.COLORS) or {}) do
    if id ~= "custom" or picker then
      colors[#colors + 1] = { id = id, name = L[NAMES.color[id]], kind = kind, what = "color" }
    end
  end
  Section.Dropdown(block, set, "color", L["OPT_MINIMAP_COLOR_TITLE"], L("OPT_MINIMAP_COLOR_DESC", kindName), {
    items = colors, onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave,
    swatchFor = function(id)
      local Mod = MB()
      if id == "custom" then return Mod.GetColorCustom(kind) end
      return Mod.ColorRGB(kind, id)
    end,
    get = function() return MB().GetColor(kind) end,
    set = function(id)
      local Mod = MB()
      if id == "custom" then
        Section.pickKind = kind
        if not Mod.PickColor(kind, Section.Picked) then Section.After() return end
      else
        Mod.SetColor(kind, id)
      end
      Section.After()
    end,
  })
  Section.Side(block, set.color, L["OPT_MINIMAP_LOOK_DIM"], L["OPT_MINIMAP_DIM_DESC"],
    function()
      local _, dim = MB().GetKindParts(kind)
      return dim
    end,
    function(on) MB().SetKindDim(kind, on) end,
    { "OPT_MINIMAP_WHY_SWITCH", "OPT_MINIMAP_WHY_MEMORY_SHOW" })
  -- Glow: Off, or the color it glows in (New mail's and Mail waiting
  -- here's own; Off on the kinds that cannot glow). Pulse: its breath.
  local glows = { { id = "off", name = L[NAMES.color.off], kind = kind, what = "glow" } }
  for _, id in ipairs((Icon and Icon.GLOW_COLORS) or {}) do
    if id ~= "custom" or picker then
      glows[#glows + 1] = { id = id, name = L[NAMES.color[id]], kind = kind, what = "glow" }
    end
  end
  Section.Dropdown(block, set, "glow", L["OPT_MINIMAP_GLOW_TITLE"], L["OPT_MINIMAP_GLOW_DESC"], {
    items = glows, onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave,
    swatchFor = function(id)
      local Mod = MB()
      if id == "off" then return nil end
      if id == "custom" then
        if Mod.KindCanGlow(kind) then return Mod.GetKindGlowCustom(kind) end
        return Mod.GetGlowCustom()
      end
      return Mod.KindGlowRGB(kind, id)
    end,
    get = function()
      local Mod = MB()
      local _, _, glow = Mod.GetKindParts(kind)
      if not (glow and Mod.KindCanGlow(kind)) then return "off" end
      return Mod.GetKindGlowColor(kind) or Mod.GetGlowColor()
    end,
    set = function(id)
      local Mod = MB()
      if id == "off" then
        Mod.SetKindGlow(kind, false)
      elseif id == "custom" then
        Mod.SetKindGlow(kind, true)
        Section.pickKind = kind
        if not Mod.PickKindGlowColor(kind, Section.Picked) then Section.After() return end
      else
        Mod.SetKindGlow(kind, true)
        Mod.SetKindGlowColor(kind, id)
      end
      Section.After()
    end,
  })
  local pulses = {}
  for _, id in ipairs((Icon and Icon.PULSES) or {}) do
    pulses[#pulses + 1] = { id = id, name = L[NAMES.pulse[id]], kind = kind, what = "pulse" }
  end
  Section.Dropdown(block, set, "pulse", L["OPT_MINIMAP_PULSE_TITLE"], L["OPT_MINIMAP_PULSE_DESC"], {
    items = pulses, onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave,
    get = function()
      local Mod = MB()
      return Mod.GetKindPulse(kind) or Mod.GetPulse()
    end,
    set = function(id)
      MB().SetKindPulse(kind, id)
      Section.After()
    end,
  })
  -- Shadow.
  Section.Own(Rows.Check(block, {
    title = L["OPT_MINIMAP_SHADOW_TITLE"], text = L["OPT_MINIMAP_SHADOW_DESC"],
    get = function() return (MB().GetKindShadow(kind)) end,
    set = function(on) MB().SetKindShadow(kind, on) end,
    after = Section.After,
  }), set, "shadow")
  -- What each row may say while it is gray (Rows.Why).
  for i = 1, #set.rows do
    local row = set.rows[i]
    if kind == "here" or kind == "alts" then Rows.Why(row, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
  end
  Rows.Why(set.size, "OPT_MINIMAP_WHY_FULL_NEW")
  Rows.Why(set.color, "OPT_MINIMAP_WHY_HIDDEN_COLOR")
  Rows.Why(set.glow, "OPT_MINIMAP_WHY_BRIGHT")
  Rows.Why(set.pulse, "OPT_MINIMAP_WHY_GLOW")
  Rows.Why(set.pulse, "OPT_MINIMAP_WHY_BRIGHT")
  return set
end

-- `kind`'s rows shown, the others' hidden, the heading its name, and the
-- page stacked again (during the build, the column itself: the page is
-- not the panel's yet).
function Section.Show(kind)
  for k, set in pairs(Section.sets) do
    local on = k == kind
    for i = 1, #set.rows do set.rows[i]:SetShown(on) end
  end
  local head = Section.head
  if head then
    head.Text:SetText(L[WORDS[kind][1]])
    head.Rule:SetWidth(math.max(0, I.ROW_W - I.NAME_X - I.CONTROL_R - I.NAME_GAP - I.TextW(head.Text)))
  end
  local col = Kinds.page
  if not col then return end
  if S.pages.minimap then
    Rows.Restack({ [col] = true })
  else
    Rows.Reflow(col)
  end
  Stage.gTop = nil
end

-- Every row of every kind read again from what is saved.
function Section.PaintAll()
  for _, set in pairs(Section.sets) do
    for i = 1, #set.rows do
      local row = set.rows[i]
      if row.kind == "dropdown" then
        Rows.PaintDropdown(row)
      elseif row.kind == "slider" then
        Rows.PaintSlider(row)
      elseif row.kind == "check" then
        local ok, on = pcall(row.get)
        row.control:SetChecked(ok and on and true or false)
      end
      if row.side then Rows.PaintSide(row) end
    end
  end
end

-- Each row live or gray, saying why (State.MinimapRows; with the switch
-- off the block has them gray already, and the ticks beside the boxes go
-- gray with it).
function Section.State()
  local Icon = MB()
  if not (Icon and Icon.GetEnabled()) then
    for _, set in pairs(Section.sets) do
      Section.SideState(set.icon, false, "OPT_MINIMAP_WHY_SWITCH")
      Section.SideState(set.color, false, "OPT_MINIMAP_WHY_SWITCH")
    end
    return
  end
  local memory = ns.MailboxUI.GetOption("mailMemory") and true or false
  for kind, set in pairs(Section.sets) do
    if (kind == "here" or kind == "alts") and not memory then
      for i = 1, #set.rows do Rows.SetEnabled(set.rows[i], false, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
      Section.SideState(set.color, false, "OPT_MINIMAP_WHY_MEMORY_SHOW")
    else
      local _, _, glow = Icon.GetKindParts(kind)
      local canGlow = Icon.KindCanGlow(kind)
      Rows.SetEnabled(set.icon, true)
      Rows.SetEnabled(set.size, Icon.CanSize(kind), "OPT_MINIMAP_WHY_FULL_NEW")
      Rows.SetEnabled(set.color, Icon.GetShown(kind), "OPT_MINIMAP_WHY_HIDDEN_COLOR")
      Section.SideState(set.color, Icon.CanDim(kind))
      Rows.SetEnabled(set.glow, canGlow, "OPT_MINIMAP_WHY_BRIGHT")
      Rows.SetEnabled(set.pulse, canGlow and glow, canGlow and "OPT_MINIMAP_WHY_GLOW" or "OPT_MINIMAP_WHY_BRIGHT")
      Rows.SetEnabled(set.shadow, true)
      if set.icon.side then
        local ok, why = Icon.CanSnooze(kind)
        Section.SideState(set.icon, ok, why)
      end
    end
  end
end

-- A setting of the section written: everything that shows it read again
-- (the rows, the tiles, the greying, the stage).
function Section.After()
  Section.Unhover()
  State.MinimapRows()
end

-- Each color the game's picker picks, and its Cancel.
function Section.Picked()
  State.MinimapRows()
end

-- What a choice pointed at in an open list shows on the stage (Stage.o)
-- and on its tile: the size, color, glow, pulse or icon it would give.
function Section.Clear(o)
  o.size, o.dim, o.glowOn, o.color, o.glow, o.pulse, o.entry, o.mark = nil, nil, nil, nil, nil, nil, nil, nil
  o.anchor, o.corner = nil, nil
end

function Section.ItemEnter(listRow, item)
  if not item then return end
  if item.what == "icon" then Kinds.ItemEnter(listRow, item) end
  if item.off or item.heading then return end
  Stage.StopPlay()
  local o = Stage.o
  Section.Clear(o)
  local what = item.what
  if what == "size" then o.size = item.id
  elseif what == "color" then o.color = item.id
  elseif what == "glow" then
    if item.id == "off" then o.glowOn = false else o.glowOn, o.glow = true, item.id end
  elseif what == "pulse" then o.pulse = item.id
  elseif what == "icon" then o.entry = item.entry end
  Stage.hover = true
  Kinds.Hover(item.kind, o)
  Stage.Paint()
end

function Section.ItemLeave(listRow, item)
  if item and item.what == "icon" then Kinds.ItemLeave(listRow) end
  Section.Unhover()
end

-- Nothing pointed at: the tile and the stage as they are.
function Section.Unhover()
  if not Stage.hover then return end
  Stage.hover = false
  Section.Clear(Stage.o)
  Kinds.Hover(nil)
  Stage.Paint()
end

-- The lines Find a setting lists for a kind (its tile's): its icons as the
-- tile's own choices ("Mail on other characters: Group"; Hidden is the
-- tick, the tile's own line) and Snooze mark, then Size, Color and Dimmed,
-- Glow and Pulse with their choices, and Shadow, each the row a pick marks
-- with the kind selected; only what the kind can set.
function Section.FindLines(kind)
  local Icon = MB()
  if not Icon then return nil end
  local lines = {}
  -- New mail's icon is Icon style, found by that name as its row always
  -- was; the other kinds' read as the tile's own choices.
  local icons = (kind == "new") and { name = L["OPT_MINIMAP_ICON_TITLE"], kind = kind, row = "icon", choices = {} }
    or { choicesOnly = true, choices = {} }
  local items = Kinds.Items(kind)
  for i = 1, #items do
    local item = items[i]
    if not item.heading then
      icons.choices[#icons.choices + 1] = { name = item.name, kind = kind, row = "icon" }
    end
  end
  lines[#lines + 1] = icons
  if kind == "none" then lines[#lines + 1] = { name = L["OPT_MINIMAP_SNOOZE_TITLE"], kind = kind, row = "icon" } end
  local function Group(titleKey, row, ids, names)
    local g = { name = L[titleKey], kind = kind, row = row, choices = {} }
    for _, id in ipairs(ids) do g.choices[#g.choices + 1] = { name = L[names[id]], kind = kind, row = row } end
    lines[#lines + 1] = g
  end
  if Icon.CanSize(kind) then Group("OPT_MINIMAP_SIZEKIND_TITLE", "size", { "full", "small" }, NAMES.size) end
  Group("OPT_MINIMAP_COLOR_TITLE", "color", Icon.COLORS, NAMES.color)
  if Icon.CanDim(kind) then lines[#lines + 1] = { name = L["OPT_MINIMAP_LOOK_DIM"], kind = kind, row = "color" } end
  if Icon.KindCanGlow(kind) then
    local ids = { "off" }
    for i = 1, #Icon.GLOW_COLORS do ids[#ids + 1] = Icon.GLOW_COLORS[i] end
    Group("OPT_MINIMAP_GLOW_TITLE", "glow", ids, NAMES.color)
    Group("OPT_MINIMAP_PULSE_TITLE", "pulse", Icon.PULSES, NAMES.pulse)
  end
  lines[#lines + 1] = { name = L["OPT_MINIMAP_SHADOW_TITLE"], kind = kind, row = "shadow" }
  return lines
end

-- A search pick of a kind's setting (Find.Pick): the kind selected, and
-- its row to mark. `c`: the line's Section.FindLines entry.
function Section.OpenOn(c)
  local set = c and Section.sets[c.kind]
  if not set then return nil end
  Kinds.Select(c.kind)
  return set[c.row] or Kinds.rows[c.kind]
end

-------------------------------------------------------------
-- Expiry: the expiring-mail marker, under a heading of its own
--
-- One marker for the whole icon, whatever kind shows: Shape (Off, or the
-- shape that turns it on; each item its shape in its color, drawn by
-- MinimapButton's own marker), Color, Size, Position (Anchor until 2.1)
-- and Offset (X and Y on one row), each writing what its control in the
-- old card wrote (Size, new in 2.1, its own key). Shape alone switches
-- the marker, and greys only with Mail Memory and the icon
-- (State.Warnings); the others too, and while the marker is off. Which mail
-- it warns of is Warn about's, on General, which greys nothing here. A choice pointed at shows on the stage's icon, the loupe's
-- enlarged, before it is picked.
-------------------------------------------------------------
Expiry.OFF = { blank = true }

-- A Shape item's picture: the shape in its color, at the size a 40-unit
-- icon wears it.
function Expiry.PaintShape(holder, item)
  local Icon = MB()
  if not (Icon and item and item.id ~= "off") then return end
  -- Inside the box's clipped square, as a kind's face (Kinds.PaintArt).
  local inner = holder.pbInner or Draw.Inner(holder)
  holder.pbInner = inner
  Icon.PaintMarkerFace(inner, inner, K.FACE_MARK, item.id, Icon.GetMarkerColor())
end

function Expiry.GetShape()
  local Icon = MB()
  if not Icon then return nil end
  if not Icon.GetMarkerOn() then return "off" end
  return Icon.GetMarker()
end

function Expiry.SetShape(id)
  local Icon = MB()
  if not Icon then return end
  if id == "off" then
    Icon.SetMarkerOn(false)
  else
    if not Icon.GetMarkerOn() then Icon.SetMarkerOn(true) end
    Icon.SetMarker(id)
  end
  Expiry.After()
end

function Expiry.After()
  Section.Unhover()
  State.MinimapRows()
  State.Warnings()
end

function Expiry.Dropdown(block, title, text, spec)
  local row = Rows.New(block, I.ROW_H)
  Rows.Cell(block, row, I.ROW_W, title, text)
  spec.onItemEnter, spec.onItemLeave = Expiry.ItemEnter, Section.ItemLeave
  Rows.AddDropdown(row, spec, I.DD_W)
  row.onList = Section.ListShown
  row.entry.stage = "minimap"
  return row
end

function Expiry.Build(block, rows)
  local Icon = MB()
  local shapes = { { id = "off", name = L["OPT_ALERT_OFF"], icon = Expiry.OFF, what = "shape" } }
  for _, id in ipairs((Icon and Icon.MARKER_SHAPES) or { "dot" }) do
    shapes[#shapes + 1] = { id = id, name = L[NAMES.shape[id]], icon = Kinds.PIC, what = "shape" }
  end
  local shape = Expiry.Dropdown(block, L["OPT_MINIMAP_MARKER_TITLE"], L["OPT_MINIMAP_EXPIRY_DESC"], {
    items = shapes, artLeft = true, paintArt = Expiry.PaintShape, get = Expiry.GetShape, set = Expiry.SetShape,
  })
  Rows.Why(shape, "OPT_MINIMAP_WHY_MEMORY")
  Rows.Why(shape, "OPT_MINIMAP_WHY_SWITCH")
  -- Reset this tab finds every marker setting, its Custom color too.
  shape.moreGets = {
    function() return MB().GetMarkerOn() end,
    function() return MB().GetMarker() end,
    function() return MB().GetMarkerColor() end,
    function()
      local r, g, b = MB().GetMarkerCustom()
      return r and string.format("%.3f %.3f %.3f", r, g, b) or false
    end,
    function() return MB().GetMarkerSize() end,
    function() return MB().GetMarkerCorner() end,
    function() return MB().GetMarkerX() end,
    function() return MB().GetMarkerY() end,
  }
  rows.markerRow = shape
  S.markerCell = shape
  local picker = ns.Theme.CanPickColor and ns.Theme.CanPickColor() or false
  local colors = {}
  for _, id in ipairs((Icon and Icon.MARKER_COLORS) or {}) do
    if id ~= "custom" or picker then colors[#colors + 1] = { id = id, name = L[NAMES.color[id]], what = "mcolor" } end
  end
  local color = Expiry.Dropdown(block, L["OPT_MINIMAP_MARKERCOLOR_TITLE"], L["OPT_MINIMAP_MARKERCOLOR_DESC"], {
    items = colors,
    swatchFor = function(id)
      local Mod = MB()
      if id == "custom" then return Mod.GetMarkerCustom() end
      return Mod.MarkerRGB(id)
    end,
    get = function() return MB().GetMarkerColor() end,
    set = function(id)
      local Mod = MB()
      if id == "custom" then
        if not Mod.PickMarkerColor(Expiry.After) then Expiry.After() return end
      else
        Mod.SetMarkerColor(id)
      end
      Expiry.After()
    end,
  })
  -- Size: the words Count size uses, each step a share of the icon.
  local sizes = {}
  for _, id in ipairs((Icon and Icon.MARKER_SIZES) or {}) do
    sizes[#sizes + 1] = { id = id, name = L[NAMES.msize[id]], what = "msize" }
  end
  local size = Expiry.Dropdown(block, L["OPT_MINIMAP_SIZEKIND_TITLE"], L["OPT_MINIMAP_MARKERSIZE_DESC"], {
    items = sizes,
    get = function() return MB().GetMarkerSize() end,
    set = function(id)
      MB().SetMarkerSize(id)
      Expiry.After()
    end,
  })
  local corners = {}
  for _, id in ipairs((Icon and Icon.MARKER_CORNERS) or {}) do
    corners[#corners + 1] = { id = id, name = L[NAMES.anchor[id]], what = "corner" }
  end
  -- Position (Anchor until 2.1): the icon's own Position's word.
  local anchor = Expiry.Dropdown(block, L["OPT_MINIMAP_POS_TITLE"], L["OPT_MINIMAP_ANCHOR_DESC"], {
    items = corners,
    get = function() return MB().GetMarkerCorner() end,
    set = function(id)
      MB().SetMarkerCorner(id)
      Expiry.After()
    end,
  })
  local lo, hi = (Icon and Icon.MARKER_OFFSET_MIN) or -20, (Icon and Icon.MARKER_OFFSET_MAX) or 20
  local offset, ox, oy = Section.Offset(block, L["OPT_MINIMAP_OFFSET_TITLE"], L["OPT_MINIMAP_OFFSET_DESC"], {
    min = lo, max = hi,
    get = function() return MB().GetMarkerX() end,
    set = function(v) MB().SetMarkerX(v) end,
    after = Stage.Repaint,
  }, {
    min = lo, max = hi,
    get = function() return MB().GetMarkerY() end,
    set = function(v) MB().SetMarkerY(v) end,
    after = Stage.Repaint,
  })
  offset.entry.stage = "minimap"
  Expiry.rows = { color, size, anchor, offset, ox, oy }
  for i = 1, #Expiry.rows do
    local row = Expiry.rows[i]
    Rows.Why(row, "OPT_MINIMAP_WHY_MEMORY")
    Rows.Why(row, "OPT_MINIMAP_WHY_SWITCH")
    Rows.Why(row, "OPT_MINIMAP_WHY_SHAPE")
  end
end

-- Color, Size, Position and the offsets: live while there is a marker to wear
-- them (Shape is State.Warnings').
function Expiry.State()
  local rows = Expiry.rows
  if not rows then return end
  local Icon, UI = MB(), ns.MailboxUI
  local icon = Icon.GetEnabled() and true or false
  local memory = UI.GetOption("mailMemory") and true or false
  local marked = Icon.GetMarkerOn() and true or false
  local why = (not memory and "OPT_MINIMAP_WHY_MEMORY") or (not marked and "OPT_MINIMAP_WHY_SHAPE")
    or "OPT_MINIMAP_WHY_SWITCH"
  local on = icon and memory and marked
  for i = 1, #rows do Rows.SetEnabled(rows[i], on, why) end
end

-- A marker choice pointed at: the stage's marker as it would be.
function Expiry.ItemEnter(_, item)
  if not item then return end
  Stage.StopPlay()
  local o, m = Stage.o, Stage.mo
  Section.Clear(o)
  m.on, m.shape, m.color, m.corner, m.size = nil, nil, nil, nil, nil
  if item.what == "shape" then
    if item.id == "off" then m.on = false else m.on, m.shape = true, item.id end
  elseif item.what == "mcolor" then
    m.color = item.id
  elseif item.what == "corner" then
    m.corner = item.id
  elseif item.what == "msize" then
    m.size = item.id
  end
  o.mark = m
  Stage.hover = true
  Stage.Paint()
end

-------------------------------------------------------------
-- Place: where Postbox's own icon hangs, in the Icon section
--
-- Anchor (what it hangs on: Blizzard's default, Inside Minimap, Outside
-- Minimap, Anywhere on screen), Position (a corner of the minimap or
-- Custom, inside or outside its edge as Anchor says), Offset (X and Y on
-- one row, as the marker's: the icon moved from that spot), and Lock
-- position with Reset beside its box. MinimapButton section 4 says what
-- each writes; the last thing touched decides the spot. Position is gray
-- on Blizzard's default and Anywhere on screen, showing the corner it
-- goes back to; Offset gray on Anywhere on screen, where the drag is the
-- place. An Anchor or Position pointed at in its open list shows on the
-- stage, the loupe with it, before it is picked: the icon at that place,
-- and the ring it rides dotted on the map. Not on EllesmereUI's button,
-- which they place (Pages.minimap leaves these rows out there).
-------------------------------------------------------------
-- A setting of the place written: the rows, their gray and the stage.
function Place.After()
  Section.Unhover()
  State.MinimapRows()
end

-- An Anchor or Position choice pointed at: the stage's icon there.
function Place.ItemEnter(_, item)
  if not item then return end
  Stage.StopPlay()
  local o = Stage.o
  Section.Clear(o)
  if item.what == "anchor" then o.anchor = item.id else o.corner = item.id end
  Stage.hover = true
  Stage.Paint()
end

function Place.Build(block, MovedTo)
  local Icon = MB()
  local anchors = {
    BLIZZARD = "OPT_MINIMAP_POS_BLIZZARD", INSIDE = "OPT_MINIMAP_ANCHOR_INSIDE",
    OUTSIDE = "OPT_MINIMAP_ANCHOR_OUTSIDE", FREE = "OPT_MINIMAP_POS_FREE",
  }
  local items = {}
  for _, id in ipairs((Icon and Icon.ANCHORS) or {}) do
    items[#items + 1] = { id = id, name = L[anchors[id]], what = "anchor" }
  end
  local anchor = Rows.Dropdown(block, {
    title = L["OPT_MINIMAP_ANCHOR_TITLE"], text = L["OPT_MINIMAP_ICONANCHOR_DESC"], items = items,
    onItemEnter = Place.ItemEnter, onItemLeave = Section.ItemLeave,
    get = function() return MB().GetAnchor() end,
    set = function(id)
      MB().SetAnchor(id)
      Place.After()
    end,
  })
  anchor.onList = Section.ListShown
  anchor.entry.stage = "minimap"
  -- Where it was moved to (MovedTo) is the tab's too, so the tab's reset
  -- puts it back with the Anchor, as Reset settings does.
  anchor.moreGet = MovedTo
  local corners = {
    TOPRIGHT = "OPT_MINIMAP_POS_TR", TOPLEFT = "OPT_MINIMAP_POS_TL", BOTTOMRIGHT = "OPT_MINIMAP_POS_BR",
    BOTTOMLEFT = "OPT_MINIMAP_POS_BL", CUSTOM = "OPT_MINIMAP_POS_CUSTOM",
  }
  items = {}
  for _, id in ipairs((Icon and Icon.PLACE_CORNERS) or {}) do
    items[#items + 1] = { id = id, name = L[corners[id]], what = "corner" }
  end
  local position = Rows.Dropdown(block, {
    title = L["OPT_MINIMAP_POS_TITLE"], text = L["OPT_MINIMAP_POS_DESC"], items = items,
    onItemEnter = Place.ItemEnter, onItemLeave = Section.ItemLeave,
    get = function() return MB().GetPlaceCorner() end,
    set = function(id)
      MB().SetPosition(id)
      Place.After()
    end,
  })
  position.onList = Section.ListShown
  position.entry.stage = "minimap"
  Rows.Why(position, "OPT_MINIMAP_WHY_PLACE_GAME")
  Rows.Why(position, "OPT_MINIMAP_WHY_PLACE_FREE")
  local lo, hi = (Icon and Icon.PLACE_MIN) or -40, (Icon and Icon.PLACE_MAX) or 40
  local offset, ox, oy = Section.Offset(block, L["OPT_MINIMAP_OFFSET_TITLE"], L["OPT_MINIMAP_PLACEOFFSET_DESC"], {
    min = lo, max = hi,
    get = function() return MB().GetPlaceX() end,
    set = function(v) MB().SetPlaceX(v) end,
    after = Stage.Repaint,
  }, {
    min = lo, max = hi,
    get = function() return MB().GetPlaceY() end,
    set = function(v) MB().SetPlaceY(v) end,
    after = Stage.Repaint,
  })
  offset.entry.stage = "minimap"
  for _, row in ipairs({ offset, ox, oy }) do Rows.Why(row, "OPT_MINIMAP_WHY_OFFSET_FREE") end
  -- The last row in two cells, as a pair's (Rows.Pair, as the Window tab's
  -- pairs): Lock position, its name at the row's left
  -- and its box at its cell's right edge, then a hairline, then Reset
  -- position standing where every list of the tab stands (DD_W wide,
  -- CONTROL_R in from the row's right, the house button's height), in a
  -- cell of its own that lights and says its words.
  local row = Rows.New(block, I.ROW_H)
  local colW = I.DD_W + 2 * I.CONTROL_R
  local cell = CreateFrame("Frame", nil, row)
  cell:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
  cell:SetSize(colW, I.ROW_H)
  local lock = CreateFrame("Frame", nil, row)
  lock:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  lock:SetPoint("BOTTOMRIGHT", cell, "BOTTOMLEFT", 0, 0)
  Rows.Cell(block, lock, I.ROW_W - colW, L["OPT_MINIMAP_LOCK_TITLE"], L["OPT_MINIMAP_LOCK_DESC"])
  Rows.AddCheck(lock, {
    get = function() return MB().GetLocked() end,
    set = function(on) MB().SetLocked(on) end,
  })
  lock.entry.stage = "minimap"
  local mid = row:CreateTexture(nil, "BORDER")
  mid:SetWidth(1)
  mid:SetPoint("TOPLEFT", cell, "TOPLEFT", 0, 0)
  mid:SetPoint("BOTTOMLEFT", cell, "BOTTOMLEFT", 0, 0)
  ns.Theme.FillChrome(mid, I.HAIR_A)
  Rows.Cell(block, cell, colW, L["OPT_MINIMAP_RESET_PLACE_TITLE"], L["OPT_MINIMAP_RESET_PLACE_DESC"])
  -- Its name is the button's words (Find a setting lists it by it); the
  -- cell lays nothing of its own (Rows.Fit).
  cell.Name:Hide()
  cell.fitSelf = Place.NoFit
  cell.entry.stage = "minimap"
  local reset = ns.Theme.CreateButton(nil, cell)
  reset:SetSize(I.DD_W, I.BUTTON_H)
  reset:SetPoint("RIGHT", cell, "RIGHT", -I.CONTROL_R, 0)
  reset:SetText(L["OPT_MINIMAP_RESET_PLACE_TITLE"])
  if reset.SetMotionScriptsWhileDisabled then reset:SetMotionScriptsWhileDisabled(true) end
  reset.__pbCell = cell
  reset:SetScript("OnEnter", Rows.ControlEnter)
  reset:SetScript("OnLeave", Rows.ControlLeave)
  reset:SetScript("OnClick", Place.Reset)
  -- Grays with the block as a row's control does (Rows.SetEnabled).
  cell.control, cell.controlW = reset, I.DD_W
  Place.rows = { anchor = anchor, position = position, offset = offset, ox = ox, oy = oy, lock = lock, reset = reset,
    resetCell = cell }
end

function Place.NoFit() end

function Place.Reset()
  local Icon = MB()
  if not Icon then return end
  Icon.ResetPlace()
  Place.After()
end

-- Position live on the minimap's rings, Offset everywhere but Anywhere on
-- screen, each saying why where it is gray; Reset with the switch (the
-- block grays the rows themselves while the icon is off).
function Place.State()
  local rows = Place.rows
  if not rows then return end
  local Icon = MB()
  local on = Icon.GetEnabled() and true or false
  -- Each says what is saved now: one row's pick, Reset or a drag moves
  -- the others.
  Rows.PaintDropdown(rows.anchor)
  Rows.PaintDropdown(rows.position)
  Rows.PaintSlider(rows.ox)
  Rows.PaintSlider(rows.oy)
  rows.lock.control:SetChecked(Icon.GetLocked() and true or false)
  rows.reset:SetEnabled(on)
  if not on then return end
  local anchor = Icon.GetAnchor()
  local ring = anchor == "INSIDE" or anchor == "OUTSIDE"
  Rows.SetEnabled(rows.position, ring, anchor == "FREE" and "OPT_MINIMAP_WHY_PLACE_FREE" or "OPT_MINIMAP_WHY_PLACE_GAME")
  local free = anchor == "FREE"
  Rows.SetEnabled(rows.offset, not free, "OPT_MINIMAP_WHY_OFFSET_FREE")
  Rows.SetEnabled(rows.ox, not free, "OPT_MINIMAP_WHY_OFFSET_FREE")
  Rows.SetEnabled(rows.oy, not free, "OPT_MINIMAP_WHY_OFFSET_FREE")
end

-------------------------------------------------------------
-- Stage: the selected kind on a minimap, and in a loupe
--
-- At the inspector's top, its full width, one scene (Postbox's own
-- drawing: no zone and no frame of any UI's), clipped to its frame, on a
-- soft, blurred ground (Media/minimap-stage-world.tga: the map's own ground,
-- four maps across, blurred) darkened to its edges: a minimap MAP units
-- across, a minimap's own size, round or square as the player's is
-- (MB.StageShape: ElvUI's or EllesmereUI's square or 4:3 map, else round,
-- as the game's own), centred across the scene, with a soft shadow under
-- it; on it the selected kind's icon at its true size where it stands on
-- the player's map (MB.StagePoint: Postbox's own button by its Position,
-- EllesmereUI's where their Mail Position puts it), in a light hairline
-- box. Under the map, joined to that box by a light hairline over the map,
-- the loupe: the same scene at three times its size (2.4 for an icon over
-- 24 units; always a whole number of units), the map's art fine enough
-- that its edge stays smooth there, its middle level with the kind's Size
-- and Color rows, so the icon being set stands by the rows that set it;
-- under the loupe, the kind's name. Both icons are MinimapButton's own
-- drawing of the kind (MB.PaintStage): its look, color, glow and pulse,
-- shadow, the count's sample where Count on icon is on, and the
-- marker while it is on. The kind's words stand under it all (Ctx.Height
-- reserves the stage). The scene paints its own ground, so it reads the
-- same at any window opacity and in every look; only its edge is the
-- look's chrome.
--
-- Over the scene, the Preview line: the word the Mail and Window tabs'
-- drawings stand under (Ctx.PreviewCaption: OPT_DRAWING_PREVIEW, its muted
-- caption, as tall as the house button and PREVIEW_GAP over the drawing),
-- and after it, as Test mail stands after the word there, the two keys,
-- the word and the keys centred as one. Nothing stands over the map or the
-- loupe. The line's room is taken from the top of the stage; the loupe
-- stays level with the rows where the map leaves it room.
--
-- Play, the key at the line's right end, off at every open: each kind
-- in turn, New mail, Mail waiting here, Mail on other characters, Nothing
-- waiting, then back the other way to New mail and on again, each end
-- once a pass, STEP seconds each and New mail STEP_NEW (Stage.Wait: its
-- arrival takes up to 2.95 s before its glow breathes, and 3.2 s for
-- every kind left no time to see it), moving from one to the next as the
-- map does (MinimapButton's Motion), so the change shows both ways. An
-- unticked Mail waiting here or Mail on other characters is passed over
-- either way, as the map passes it; an unticked Nothing
-- waiting's turn is the empty map, its name gray. It changes no setting
-- and not the kind selected, and stops on the key, a tile, a choice
-- pointed at, the switch, the tab or the window going. Its clock is one
-- animation group on a frame of the stage's (an Alpha of 1 to 1); its end
-- shows the next kind and plays it again. Nothing else runs it. While it
-- runs, the loupe's foot is four short bars, the kind on the stage's
-- filling over its turn (Stage.BuildBars); at rest it is the edge.
--
-- Before it, the marker's key: the expiry marker shown on the preview's
-- icon or not, to see the icon with and without it. Shown at every open;
-- it saves nothing, and is gray while Shape is Off. A marker choice pointed
-- at shows on the icon whatever the key says.
-------------------------------------------------------------
Stage.o = {}
Stage.mo = {}
-- The stage's own reading while the marker is hidden by its key: what is
-- pointed at, and no marker.
Stage.q = {}
Stage.NOMARK = { on = false }
Stage.hover = false
Stage.playing = false
Stage.markHidden = false
Stage.at = 1
-- Play's way through KINDS: 1 towards Nothing waiting, -1 back to New mail.
Stage.dir = 1

-- The middle of the selected kind's Size and Color rows, from the list's
-- top: the page's own stacking (its items' heights), never a frame's
-- place read back.
function Stage.RowsMid()
  local col = Kinds.page
  local set = Section.sets[S.mmKind or "new"]
  if not (col and set and set.size) then return 0 end
  local y = -col.top
  local items = col.items
  for i = 1, #items do
    local item = items[i]
    local block = item.block
    if block then
      local by = y
      for j = 1, #block.items do
        local inner = block.items[j]
        if inner.frame == set.size then return by + I.ROW_H end
        if inner.frame:IsShown() then by = by + inner.h end
      end
    end
    if item.frame:IsShown() then y = y + item.h end
  end
  return 0
end

-- The loupe's top under the stage's, and the stage's height, measured
-- again whenever the rows or the fonts may have moved (the tiles' names
-- fitted on an open, a kind selected: Stage.Measure) and kept between.
function Stage.Measure()
  local half = K.LOUPE_H / 2
  -- The Preview line's room over the scene (the Mail tab's: the house
  -- button's height or the caption's line, and PREVIEW_GAP under it).
  local head = Ctx.PreviewRoom()
  Stage.headH = head
  -- The list's page stands a unit into its edge; the stage CTX_TOP into
  -- the inspector's.
  local mid = 1 + Stage.RowsMid() - K.CTX_TOP
  local top = math.max(head + K.MAP_H + K.LINK_MIN, math.floor(mid - half + 0.5))
  local capH = math.ceil(Insp.TextHeight("A"))
  Stage.gTop, Stage.gH = top, top + K.LOUPE_H + K.CAP_TOP + capH + K.FOOT
end

function Stage.Geometry()
  if not Stage.gTop then Stage.Measure() end
  return Stage.gTop, Stage.gH
end

-- The inspector's room for the stage (Ctx.Height), its gap under it.
function Ctx.MinimapHeight()
  local _, h = Stage.Geometry()
  return K.CTX_TOP + h + 10
end

-- A clipped box of the stage, the world's dark under all.
function Stage.Box(parent, w, h)
  local box = CreateFrame("Frame", nil, parent)
  box:SetSize(w, h)
  if box.SetClipsChildren then box:SetClipsChildren(true) end
  local ground = box:CreateTexture(nil, "BACKGROUND", nil, -8)
  ground:SetAllPoints()
  ground:SetColorTexture(K.WORLD[1], K.WORLD[2], K.WORLD[3], 1)
  return box
end

-- The scene on `parent`, the map's middle its own: the blurred world
-- round it (WORLD_W across, the map at its middle), the map's soft shadow,
-- the map, and the figure (placed by Stage.Place). Scaled as a whole for
-- the loupe.
function Stage.Scene(parent)
  local scene = CreateFrame("Frame", nil, parent)
  scene:SetSize(K.MAP, K.MAP)
  local world = scene:CreateTexture(nil, "BACKGROUND", nil, -7)
  world:SetPoint("CENTER", scene, "CENTER", 0, 0)
  world:SetSize(K.WORLD_W, K.WORLD_W)
  world:SetTexture(K.WORLD_FILE)
  local shadow = scene:CreateTexture(nil, "BACKGROUND", nil, -5)
  shadow:SetPoint("CENTER", scene, "CENTER", 0, -3)
  shadow:SetSize(K.MAP * 1.3, K.MAP * 1.3)
  shadow:SetTexture(I.GLOW_TGA)
  shadow:SetVertexColor(0, 0, 0)
  shadow:SetAlpha(0.55)
  local map = scene:CreateTexture(nil, "BACKGROUND", nil, -4)
  map:SetPoint("CENTER", scene, "CENTER", 0, 0)
  map:SetSize(K.MAP, K.MAP)
  map:SetTexture(K.MAP_FILE)
  scene.map, scene.shadow = map, shadow
  local fig = MB().StageFigure(scene)
  fig:SetPoint("CENTER", scene, "CENTER", 0, 0)
  scene.fig = fig
  return scene
end

-- The map of `scene` in the outline the player's has: round, or a box
-- `height` of its width tall (a square, or EllesmereUI's 4:3 map: the
-- square's art cut to a centred band).
function Stage.Shape(scene, outline, height)
  local map = scene.map
  if outline == "box" then
    map:SetTexture(K.SQUARE_FILE)
    local h = math.max(0.1, math.min(1, height or 1))
    map:SetTexCoord(0, 1, (1 - h) / 2, (1 + h) / 2)
    map:SetHeight(K.MAP * h)
    scene.shadow:SetHeight(K.MAP * 1.3 * h)
  else
    map:SetTexture(K.MAP_FILE)
    map:SetTexCoord(0, 1, 0, 1)
    map:SetHeight(K.MAP)
    scene.shadow:SetHeight(K.MAP * 1.3)
  end
end

-- A light hairline ring with a dark one round it, on `owner`: the box round
-- the icon and the loupe's edge, readable on the map and on the ground.
-- Returns the dark ring's frame, then both rings (Draw.Ring's four).
function Stage.Edge(owner, layer)
  local frame = CreateFrame("Frame", nil, owner)
  frame:SetPoint("TOPLEFT", owner, "TOPLEFT", -1, 1)
  frame:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 1, -1)
  local dark = Draw.Ring(frame, 1, layer or "OVERLAY", 0)
  for i = 1, 4 do dark[i]:SetVertexColor(0, 0, 0, 0.5) end
  local light = Draw.Ring(owner, 1, layer or "OVERLAY", 1)
  local c = K.EDGE_LIGHT
  for i = 1, 4 do light[i]:SetVertexColor(c[1], c[2], c[3], c[4]) end
  return frame, light, dark
end

-- Play's place in the round (f154 N02): while it runs, the loupe's foot
-- (its bottom edge and the dark line under it) is four short bars, one a
-- kind in the tiles' order, BAR_GAP apart, in the edge's own light. The
-- kind on the stage's bar is a darker track the accent fills from its left
-- over that kind's turn; a kind Play passes over (Stage.PassedOver) is
-- fainter. Made once with the stage, hidden at rest, when the edge is as
-- it always is (Stage.PaintBars). The fill is one texture laid on the bar
-- of the kind on the stage and grown by a Scale across only, from its left,
-- as long as the turn, in a group of its own started with the clock
-- (Stage.Wait): the group made on the texture itself, as the minimap
-- button's halo swells in a group of its own started with its light's
-- (BuildAlertHalo), the way a Scale on a texture already runs in both
-- games. `edge`: the loupe's edge frame; `light`, `dark`: its rings
-- (Stage.Edge).
function Stage.BuildBars(edge, light, dark)
  local holder = CreateFrame("Frame", nil, edge)
  holder:SetAllPoints(edge)
  holder:SetFrameLevel(edge:GetFrameLevel() + 2)
  holder:Hide()
  local bars = { holder = holder, light = light[2], dark = dark[2], on = false }
  local c = K.EDGE_LIGHT
  for i = 1, #KINDS do
    local bar = holder:CreateTexture(nil, "OVERLAY", nil, 0)
    bar:SetTexture(I.WHITE)
    bar:SetVertexColor(c[1], c[2], c[3], c[4])
    bars[i] = bar
  end
  local fill = holder:CreateTexture(nil, "OVERLAY", nil, 1)
  local grow = fill:CreateAnimationGroup()
  local across = grow:CreateAnimation("Scale")
  if across.SetScaleFrom then
    across:SetScaleFrom(K.BAR_FROM, 1)
    across:SetScaleTo(1, 1)
  elseif across.SetFromScale then
    across:SetFromScale(K.BAR_FROM, 1)
    across:SetToScale(1, 1)
  end
  if across.SetOrigin then across:SetOrigin("LEFT", 0, 0) end
  across:SetDuration(K.STEP)
  -- Past any turn (an Alpha of 1 to 1, as the clock's): the group never
  -- ends in the frame the clock ends and starts it again; Play's stop
  -- stops it.
  local outlast = grow:CreateAnimation("Alpha")
  outlast:SetFromAlpha(1)
  outlast:SetToAlpha(1)
  outlast:SetDuration(K.STEP_NEW + 1)
  bars.fill, bars.grow, bars.across = fill, grow, across
  Stage.bars = bars
end

-- The bars laid across the loupe in whole screen pixels (Theme.OnePixel):
-- each gap and every bar but the last a whole number of them from the
-- loupe's left, the last ending at its right; top and foot those of the
-- edge and of the dark line under it, as the game draws them. Laid again
-- only when a unit's pixels changed.
function Stage.PlaceBars()
  local bars = Stage.bars
  local T = ns.Theme
  local u = T and type(T.OnePixel) == "function" and T.OnePixel(bars.holder) or 1
  if bars.u == u then return end
  bars.u = u
  local n = #KINDS
  local w = math.floor((I.CTX_W - 2 * K.LOUPE_IN) / u + 0.5)
  local gap = math.max(1, math.floor(K.BAR_GAP / u + 0.5))
  for i = 1, n do
    local l = math.floor((i - 1) * (w + gap) / n + 0.5)
    local r = math.floor(i * (w + gap) / n + 0.5) - gap
    local bar = bars[i]
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", bars.light, "TOPLEFT", l * u, 0)
    -- The dark line runs a unit past the loupe each side (Stage.Edge); the
    -- last bar ends where the edge does, whatever the loupe's pixels.
    if i == n then
      bar:SetPoint("BOTTOMRIGHT", bars.dark, "BOTTOMRIGHT", -1, 0)
    else
      bar:SetPoint("BOTTOMRIGHT", bars.dark, "BOTTOMLEFT", r * u + 1, 0)
    end
  end
end

-- Whether Play passes `kind` over: an unticked Mail waiting here or Mail
-- on other characters, as the map passes it.
function Stage.PassedOver(kind, Icon)
  return (kind == "here" or kind == "alts") and not Icon.GetShown(kind)
end

-- The bars as Play stands: shown, with the fill on the kind on the stage,
-- while it runs; hidden and the loupe's foot its edge again when it stops.
function Stage.PaintBars()
  local bars = Stage.bars
  if not bars then return end
  local playing = Stage.playing and true or false
  if bars.on ~= playing then
    bars.on = playing
    bars.holder:SetShown(playing)
    bars.light:SetShown(not playing)
    bars.dark:SetShown(not playing)
  end
  if not playing then return end
  Stage.PlaceBars()
  local Icon = MB()
  local c, at = K.EDGE_LIGHT, Stage.at
  for i = 1, #KINDS do
    local bar = bars[i]
    if i == at then
      local k = K.BAR_TRACK
      bar:SetVertexColor(c[1] * k, c[2] * k, c[3] * k, c[4])
    else
      bar:SetVertexColor(c[1], c[2], c[3], Stage.PassedOver(KINDS[i], Icon) and K.BAR_FAINT or c[4])
    end
  end
  local fill = bars.fill
  if bars.fillAt ~= at then
    bars.fillAt = at
    fill:ClearAllPoints()
    fill:SetAllPoints(bars[at])
  end
  ns.Theme.FillColor(fill, "accent")
end

-- A key on the Preview line: the house's button, its art on a holder
-- (placed by Stage.PlaceHead).
function Stage.Key(head)
  local T = ns.Theme
  local key = T.CreateButton(nil, head)
  key:SetSize(K.KEY, K.KEY)
  key:SetText("")
  if key.SetMotionScriptsWhileDisabled then key:SetMotionScriptsWhileDisabled(true) end
  return key, I.ArtHolder(key)
end

function Ctx.minimap(card)
  local T = ns.Theme
  local f = CreateFrame("Frame", nil, card)
  f:SetPoint("TOPLEFT", card, "TOPLEFT", I.CTX_X, -K.CTX_TOP)
  f:SetSize(I.CTX_W, K.MAP_H)
  Stage.frame = f
  -- The Preview line at the top, its word in the Mail tab's caption
  -- (Ctx.PreviewCaption's), one line; its keys are made below.
  local head = CreateFrame("Frame", nil, f)
  head:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  head:SetSize(I.CTX_W, I.BUTTON_H)
  local headCap = Ctx.Caption(head)
  if headCap.SetMaxLines then headCap:SetMaxLines(1) end
  headCap:SetWordWrap(false)
  headCap:SetText(L["OPT_DRAWING_PREVIEW"])
  Stage.head, Stage.headCap = head, headCap
  -- The scene under it (Stage.Place sets its top): the map's middle at
  -- MAP_X, MAP_Y in it; the world's edges darkened; the look's chrome
  -- round it.
  local box = Stage.Box(f, I.CTX_W, K.MAP_H)
  box:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
  local scene = Stage.Scene(box)
  scene:SetPoint("CENTER", box, "TOPLEFT", K.MAP_X, -K.MAP_Y)
  local vignette = scene:CreateTexture(nil, "BACKGROUND", nil, -6)
  vignette:SetAllPoints(box)
  vignette:SetTexture(K.VIGNETTE_FILE)
  Stage.map, Stage.mapScene = box, scene
  -- The ring an Anchor or Position pointed at rides, dotted on the map,
  -- under the icon (Stage.PaintRing); made once, shown only then.
  Stage.dots = {}
  for i = 1, K.DOTS do
    local dot = scene:CreateTexture(nil, "BORDER", nil, 1)
    dot:SetSize(K.DOT, K.DOT)
    dot:SetColorTexture(0.94, 0.94, 0.93, 0.9)
    dot:Hide()
    Stage.dots[i] = dot
  end
  Draw.Chrome(Draw.Ring(box, 1, "OVERLAY", 7), 0.45)
  -- Over the map: the box round the icon's place, and the hairline from it
  -- down to the loupe (light, with a dark edge beside it).
  local over = CreateFrame("Frame", nil, box)
  over:SetAllPoints(box)
  over:SetFrameLevel(scene:GetFrameLevel() + 6)
  local focus = CreateFrame("Frame", nil, over)
  focus:SetSize(K.MAP, K.MAP)
  Stage.Edge(focus, "OVERLAY")
  Stage.focus = focus
  local link = over:CreateTexture(nil, "OVERLAY", nil, 1)
  link:SetWidth(1)
  link:SetColorTexture(0.94, 0.94, 0.93, 0.85)
  local linkDark = over:CreateTexture(nil, "OVERLAY", nil, 0)
  linkDark:SetWidth(1)
  linkDark:SetColorTexture(0, 0, 0, 0.5)
  Stage.link, Stage.linkDark = link, linkDark
  -- The loupe: the same scene, enlarged, its icon at the loupe's middle,
  -- inset from the scene's sides, a soft shadow under it.
  local lshadow = over:CreateTexture(nil, "BACKGROUND", nil, 0)
  lshadow:SetTexture(I.GLOW_TGA)
  lshadow:SetVertexColor(0, 0, 0)
  lshadow:SetAlpha(0.6)
  Stage.loupeShadow = lshadow
  local loupe = Stage.Box(over, I.CTX_W - 2 * K.LOUPE_IN, K.LOUPE_H)
  loupe:SetFrameLevel(over:GetFrameLevel() + 2)
  local lscene = Stage.Scene(loupe)
  Stage.loupe, Stage.loupeScene = loupe, lscene
  -- Its edge on a frame over it, not in it: the loupe clips what is in it.
  local edge = CreateFrame("Frame", nil, over)
  edge:SetAllPoints(loupe)
  edge:SetFrameLevel(loupe:GetFrameLevel() + 8)
  local _, light, dark = Stage.Edge(edge, "OVERLAY")
  Stage.BuildBars(edge, light, dark)
  -- The kind's name under it, light on the scene's ground.
  local cap = Ctx.Caption(over)
  cap:SetWidth(I.CTX_W)
  if cap.SetMaxLines then cap:SetMaxLines(1) end
  if cap.SetShadowOffset then
    cap:SetShadowOffset(1, -1)
    cap:SetShadowColor(0, 0, 0, 1)
  end
  Stage.cap = cap
  -- Play: the key at the Preview line's right end.
  local key, art = Stage.Key(head)
  key:SetScript("OnClick", Stage.KeyClick)
  key:SetScript("OnEnter", Stage.KeyEnter)
  key:SetScript("OnLeave", Stage.KeyLeave)
  local glyph = T.Glyph and T.Glyph(art, "arrow-right", 8, "OVERLAY") or nil
  if glyph then glyph:SetPoint("CENTER", key, "CENTER", 1, 0) end
  key.Glyph = glyph
  -- Playing: two bars in the accent, and its edge.
  key.Bars = {}
  for i = 1, 2 do
    local bar = art:CreateTexture(nil, "OVERLAY")
    bar:SetTexture(I.WHITE)
    bar:SetSize(2, 8)
    bar:SetPoint("CENTER", key, "CENTER", (i == 1) and -2 or 2, 0)
    bar:Hide()
    key.Bars[i] = bar
  end
  key.Ring = Draw.Ring(art, 1, "OVERLAY", 1)
  Draw.Shown(key.Ring, false)
  Stage.key = key
  Stage.playEntry = I.Entry(L["OPT_MINIMAP_PLAY_TITLE"], L["OPT_MINIMAP_PLAY_DESC"])
  Stage.playEntry.stage = "minimap"
  -- The marker's key, before Play: the player's marker in its color, or
  -- faint and struck through while the preview hides it.
  local mark, markArt = Stage.Key(head)
  mark:SetScript("OnClick", Stage.MarkClick)
  mark:SetScript("OnEnter", Stage.MarkEnter)
  mark:SetScript("OnLeave", Stage.KeyLeave)
  local face = CreateFrame("Frame", nil, markArt)
  face:SetSize(K.KEY_MARK, K.KEY_MARK)
  face:SetPoint("CENTER", mark, "CENTER", 0, 0)
  mark.Face = face
  local strike = markArt:CreateTexture(nil, "OVERLAY", nil, 6)
  strike:SetTexture(I.WHITE)
  strike:SetSize(1, K.KEY - 6)
  strike:SetPoint("CENTER", mark, "CENTER", 0, 0)
  if strike.SetRotation then strike:SetRotation(math.rad(-45)) end
  strike:Hide()
  mark.Strike = strike
  Stage.mark = mark
  Stage.markEntry = I.Entry(L["OPT_MINIMAP_MARK_HIDE_TITLE"], L["OPT_MINIMAP_MARK_KEY_DESC"])
  Stage.markEntry.stage = "minimap"
  Stage.markEntry.onText = Stage.markEntry.text
  Stage.markEntry.offText = Rows.WhyText(Stage.markEntry.text, "OPT_MINIMAP_WHY_SHAPE")
  Stage.markEntry.why = { OPT_MINIMAP_WHY_SHAPE = Stage.markEntry.offText }
  Rows.WhyKeep(Stage.markEntry)
  -- Play's clock: one Alpha of 1 to 1 on a frame of its own, as long as
  -- the kind on the stage is held (Stage.Wait).
  local clock = CreateFrame("Frame", nil, f)
  clock:SetSize(1, 1)
  clock:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  local tick = clock:CreateAnimationGroup()
  local hold = tick:CreateAnimation("Alpha")
  hold:SetFromAlpha(1)
  hold:SetToAlpha(1)
  hold:SetDuration(K.STEP)
  tick:SetScript("OnFinished", Stage.Step)
  Stage.tick, Stage.hold = tick, hold
  f.Paint = Stage.Paint
  f.Stop = Stage.Stop
  f:SetScript("OnHide", Stage.Stop)
  return f
end

-- The map's outline and where the icon stands on it (MB.StageShape,
-- MB.StagePoint), read again only where something may have moved them (a
-- setting, an open: Stage.Paint while nothing is pointed at and Play is
-- not running), kept for every paint between.
function Stage.Locate(size)
  local Icon = MB()
  local o = Stage.o
  local live = Stage.hover and not Stage.playing
  Stage.wantOutline, Stage.wantHeight = Icon.StageShape()
  Stage.wantX, Stage.wantY = Icon.StagePoint(size, live and o.anchor or nil, live and o.corner or nil)
  Stage.wantSize = size
end

-- Whether an Anchor or Position is pointed at (Place.ItemEnter): the place
-- is read again for it, and back from what is saved when it goes.
function Stage.PlaceHover()
  local o = Stage.o
  return Stage.hover and not Stage.playing and (o.anchor ~= nil or o.corner ~= nil)
end

-- The ring the icon would ride, dotted on the map while an Anchor or
-- Position is pointed at (its own ring, or the saved one for a Position),
-- laid again only when the ring, the map's outline or the icon's size
-- moved; hidden otherwise.
function Stage.PaintRing(size)
  local dots = Stage.dots
  if not dots then return end
  local ring = nil
  if Stage.PlaceHover() then
    local o = Stage.o
    ring = o.anchor or (o.corner and MB().GetAnchor())
    if ring ~= "INSIDE" and ring ~= "OUTSIDE" then ring = nil end
  end
  if ring and (Stage.ringLaid ~= ring or Stage.ringOutline ~= Stage.wantOutline or Stage.ringHeight ~= Stage.wantHeight
      or Stage.ringSize ~= size) then
    Stage.ringLaid, Stage.ringOutline, Stage.ringHeight, Stage.ringSize = ring, Stage.wantOutline, Stage.wantHeight, size
    local Icon = MB()
    local outer = ring == "OUTSIDE"
    local R, n = Icon.STAGE_RADIUS, #dots
    for i = 1, n do
      local x, y = Icon.RimPoint(R, (i - 1) * 360 / n, Stage.wantOutline, Stage.wantHeight or 1, size, outer, 0)
      local dot = dots[i]
      dot:ClearAllPoints()
      dot:SetPoint("CENTER", Stage.mapScene, "CENTER", math.floor(x + 0.5), math.floor(y + 0.5))
    end
  end
  if Stage.ringOn == ring then return end
  Stage.ringOn = ring
  for i = 1, #dots do dots[i]:SetShown(ring ~= nil) end
end

-- Where the icon stands on the scene's map, held inside the scene's room
-- over the loupe: a place past it stands at its edge, on the line from the
-- map's middle (Anywhere on screen, far off the map). `top`: the loupe's
-- top under the scene's.
function Stage.Point(size, top)
  local dx, dy = tonumber(Stage.wantX) or 0, tonumber(Stage.wantY) or 0
  local half = size / 2 + 2
  local k = 1
  local room = I.CTX_W - K.MAP_X - half
  if dx > room then k = math.min(k, room / dx) end
  room = K.MAP_X - half
  if dx < -room then k = math.min(k, room / -dx) end
  room = K.MAP_Y - half
  if dy > room then k = math.min(k, room / dy) end
  room = top - K.LINK_MIN - half - K.FOCUS_PAD - K.MAP_Y
  if dy < -room then k = math.min(k, room / -dy) end
  k = math.max(0, k)
  return math.floor(dx * k + 0.5), math.floor(dy * k + 0.5)
end

-- The stage laid out for the list as it stands, the icon's size and place
-- and the map's outline: the loupe level with the rows, its scene's scale
-- and place, the box round the icon and the hairline to the loupe. Only
-- what moved is set again.
function Stage.Place(size)
  local f = Stage.frame
  local top, h = Stage.Geometry()
  if Stage.wantSize ~= size then Stage.Locate(size) end
  local outline, height = Stage.wantOutline, Stage.wantHeight
  if Stage.outline ~= outline or Stage.height ~= height then
    Stage.outline, Stage.height = outline, height
    Stage.Shape(Stage.mapScene, outline, height)
    Stage.Shape(Stage.loupeScene, outline, height)
  end
  -- The scene starts under the Preview line.
  local head = Stage.headH or 0
  local dx, dy = Stage.Point(size, top - head)
  local laid = Stage.top == top and Stage.h == h and Stage.size == size and Stage.dx == dx and Stage.dy == dy
    and Stage.laidHead == head
  if laid then return end
  Stage.top, Stage.h, Stage.size, Stage.dx, Stage.dy = top, h, size, dx, dy
  f:SetHeight(h)
  if Stage.laidHead ~= head then
    Stage.laidHead = head
    local box = Stage.map
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -head)
    box:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    Stage.head:SetHeight(head - Ctx.PREVIEW_GAP)
  end
  local loupe = Stage.loupe
  loupe:ClearAllPoints()
  loupe:SetPoint("TOPLEFT", f, "TOPLEFT", K.LOUPE_IN, -top)
  Stage.loupeShadow:ClearAllPoints()
  Stage.loupeShadow:SetPoint("CENTER", loupe, "CENTER", 0, -4)
  Stage.loupeShadow:SetSize((I.CTX_W - 2 * K.LOUPE_IN) * 1.2, K.LOUPE_H * 1.5)
  Stage.cap:ClearAllPoints()
  Stage.cap:SetPoint("TOP", loupe, "BOTTOM", 0, -K.CAP_TOP)
  -- The icon on the map, its box, and the hairline straight down from the
  -- box to the loupe.
  local x, y = K.MAP_X + dx, head + K.MAP_Y - dy
  local fig = Stage.mapScene.fig
  fig:ClearAllPoints()
  fig:SetPoint("CENTER", Stage.mapScene, "CENTER", dx, dy)
  local focus = Stage.focus
  local side = size + 2 * K.FOCUS_PAD
  focus:SetSize(side, side)
  focus:ClearAllPoints()
  focus:SetPoint("CENTER", f, "TOPLEFT", x, -y)
  local from = y + side / 2 + 1
  for _, line in ipairs({ Stage.link, Stage.linkDark }) do
    line:ClearAllPoints()
    local lx = (line == Stage.link) and x or x + 1
    line:SetPoint("TOP", f, "TOPLEFT", lx, -from)
    line:SetPoint("BOTTOM", f, "TOPLEFT", lx, -top)
  end
  -- The loupe: three times the icon, or 2.4 past 24 units, a whole number
  -- of units; the icon at its middle.
  local m = (size * 3 <= 72) and 3 or 2.4
  local k = math.max(1, math.floor(size * m + 0.5)) / size
  local lscene = Stage.loupeScene
  lscene:SetScale(k)
  lscene:ClearAllPoints()
  lscene:SetPoint("CENTER", loupe, "CENTER", -dx, -dy)
  lscene.fig:ClearAllPoints()
  lscene.fig:SetPoint("CENTER", lscene, "CENTER", dx, dy)
end

-- The Preview line laid as the Mail tab's is (Ctx.PaintPreviewCaption):
-- the word, HEAD_GAP, the marker's key, KEY_GAP and Play, centred as one
-- across the line; the word cut short only where it and the keys would not
-- fit. Laid again only when the word's width moved (a font, a text size).
function Stage.PlaceHead()
  local cap, head = Stage.headCap, Stage.head
  local keys = 2 * K.KEY + K.KEY_GAP
  local capW = math.min(I.TextW(cap), I.CTX_W - K.HEAD_GAP - keys)
  if Stage.headW == capW then return end
  Stage.headW = capW
  local x = math.floor((I.CTX_W - capW - K.HEAD_GAP - keys) / 2 + 0.5)
  cap:ClearAllPoints()
  cap:SetPoint("LEFT", head, "LEFT", x, 0)
  cap:SetWidth(math.max(1, capW))
  x = x + capW + K.HEAD_GAP
  Stage.mark:ClearAllPoints()
  Stage.mark:SetPoint("LEFT", head, "LEFT", x, 0)
  Stage.key:ClearAllPoints()
  Stage.key:SetPoint("LEFT", head, "LEFT", x + K.KEY + K.KEY_GAP, 0)
end

-- The stage again as it stands, without motion (a slider's `after`).
function Stage.Repaint()
  Stage.Paint(false)
end

-- What the stage draws: the choice pointed at (Stage.o, while not
-- playing), and no marker while its key hides it, unless a marker choice
-- is pointed at.
function Stage.Reading()
  local o = (Stage.hover and not Stage.playing) and Stage.o or nil
  if not Stage.markHidden or (o and o.mark) then return o end
  local q = Stage.q
  if o then
    q.size, q.dim, q.glowOn, q.color, q.glow, q.pulse, q.entry = o.size, o.dim, o.glowOn, o.color, o.glow, o.pulse,
      o.entry
  else
    Section.Clear(q)
  end
  q.mark = Stage.NOMARK
  return q
end

-- The stage as it stands: the selected kind (Play's kind while it plays),
-- a choice pointed at in its place; `move`, from the kind shown before.
function Stage.Paint(move)
  local f = Stage.frame
  if not (f and f:IsShown()) then return end
  local Icon = MB()
  if not Icon then return end
  local on = Icon.GetEnabled() and true or false
  if not on and Stage.playing then Stage.StopPlay(true) end
  f:SetAlpha(on and 1 or 0.4)
  local size = Icon.GetDrawnSize() or 20
  if size <= 0 then size = 20 end
  if not (Stage.hover or Stage.playing) or Stage.PlaceHover() then Stage.Locate(size) end
  Stage.Place(size)
  Stage.PaintRing(size)
  Stage.PlaceHead()
  local kind = Stage.playing and KINDS[Stage.at] or S.mmKind or "new"
  local o = Stage.Reading()
  local still = not (on and f:IsVisible())
  local a, b = Stage.mapScene.fig, Stage.loupeScene.fig
  a.still, b.still = still, still
  local shown = Icon.PaintStage(a, kind, size, o, move and true or false)
  Icon.PaintStage(b, kind, size, o, move and true or false)
  local cap = Stage.cap
  cap:SetText(L[WORDS[kind][1]])
  local ink = (shown and on) and K.CAP_INK or K.CAP_OFF
  cap:SetTextColor(ink[1], ink[2], ink[3])
  Stage.PaintBars()
  Stage.PaintKey(on)
  Stage.PaintMark(on)
end

function Stage.PaintKey(on)
  local key = Stage.key
  if not key then return end
  key:SetEnabled(on)
  local T = ns.Theme
  local playing = Stage.playing
  if key.Glyph then
    key.Glyph:SetShown(not playing)
    T.SetColor(key.Glyph, on and "textPrimary" or "textDisabled")
  end
  for i = 1, 2 do
    key.Bars[i]:SetShown(playing)
    if playing then T.FillColor(key.Bars[i], "accent") end
  end
  Draw.Shown(key.Ring, playing)
  if playing then for i = 1, 4 do T.FillColor(key.Ring[i], "accent") end end
end

-- The marker's key: the marker as the player has it, faint and struck
-- through while the preview hides it; gray while there is no marker.
function Stage.PaintMark(on)
  local mark = Stage.mark
  if not mark then return end
  local Icon = MB()
  local live = on and Icon.GetMarkerOn() and true or false
  mark:SetEnabled(live)
  Icon.PaintMarkerFace(mark.Face, mark.Face, K.FACE_MARK, Icon.GetMarker(), Icon.GetMarkerColor())
  local hidden = Stage.markHidden or not live
  mark.Face:SetAlpha(hidden and 0.35 or 1)
  mark.Strike:SetShown(Stage.markHidden and live)
  ns.Theme.FillColor(mark.Strike, "textPrimary")
  local entry = Stage.markEntry
  entry.title = L[Stage.markHidden and "OPT_MINIMAP_MARK_SHOW_TITLE" or "OPT_MINIMAP_MARK_HIDE_TITLE"]
  local text = live and entry.onText or entry.offText
  if entry.text ~= text then entry.text = text end
end

-- The next kind Play shows after `at`, going `dir` (1 or -1), and the way
-- it goes on: it turns round at New mail and at Nothing waiting, so each
-- end shows once a pass; an unticked Mail waiting here or Mail on other
-- characters is passed over either way. Both ends are always shown.
function Stage.Next(at, dir)
  local Icon = MB()
  local n = #KINDS
  for _ = 1, 2 * n do
    if at + dir < 1 or at + dir > n then dir = -dir end
    at = at + dir
    if not Stage.PassedOver(KINDS[at], Icon) then return at, dir end
  end
  return 1, 1
end

-- Play's clock set going for the kind now on the stage: STEP seconds, and
-- STEP_NEW for New mail, whose arrival (the icon, a rest, the glow and its
-- swell) is over only then with a breath or two of its pulse to see. The
-- bars' fill (Stage.BuildBars) starts again with it, as long.
function Stage.Wait()
  local hold = KINDS[Stage.at] == "new" and K.STEP_NEW or K.STEP
  Stage.hold:SetDuration(hold)
  Stage.tick:Play()
  local bars = Stage.bars
  if bars then
    bars.across:SetDuration(hold)
    if bars.grow:IsPlaying() then bars.grow:Stop() end
    bars.grow:Play()
  end
end

function Stage.Play()
  local Icon = MB()
  if not (Stage.frame and Stage.frame:IsVisible() and Icon and Icon.GetEnabled()) then return end
  Section.Unhover()
  Stage.playing, Stage.at, Stage.dir = true, 1, 1
  Stage.Paint(true)
  Stage.Wait()
end

-- Play's clock ran out: the next kind, moving, and the clock again.
function Stage.Step()
  if not Stage.playing then return end
  Stage.at, Stage.dir = Stage.Next(Stage.at, Stage.dir)
  Stage.Paint(true)
  if Stage.playing then Stage.Wait() end
end

-- Play stopped: the clock and the motion where they stand, and the kind
-- selected back on the stage (`quiet`: not painted, the caller paints).
function Stage.StopPlay(quiet)
  if not Stage.playing then return end
  Stage.playing = false
  if Stage.tick:IsPlaying() then Stage.tick:Stop() end
  local bars = Stage.bars
  if bars and bars.grow:IsPlaying() then bars.grow:Stop() end
  Stage.PaintBars()
  local Icon = MB()
  Icon.StopStage(Stage.mapScene.fig)
  Icon.StopStage(Stage.loupeScene.fig)
  if not quiet then Stage.Paint() end
end

-- The stage hidden (the tab, the window): Play, the motion and the pulse
-- stop, and nothing of it runs.
function Stage.Stop()
  Stage.StopPlay(true)
  local Icon = MB()
  if Icon and Stage.mapScene then
    Icon.StopStage(Stage.mapScene.fig)
    Icon.StopStage(Stage.loupeScene.fig)
  end
  if Stage.key then Stage.PaintKey(Icon and Icon.GetEnabled() and true or false) end
end

function Stage.KeyClick()
  if Stage.playing then Stage.StopPlay() else Stage.Play() end
  Stage.KeyEnter(Stage.key)
end

-- The marker's key: the marker shown on the preview or not; nothing saved.
-- Play goes on.
function Stage.MarkClick()
  Stage.markHidden = not Stage.markHidden
  Stage.Paint(false)
  -- Its words again: its name says the other way now.
  if S.shown == Stage.markEntry then S.shown = false end
  Stage.MarkEnter(Stage.mark)
end

-- A key pointed at: its name in a tooltip beside the panel, what it does
-- in the inspector.
function Stage.KeyEnter(self)
  if S.held then return end
  Tip.Begin(self, L[Stage.playing and "OPT_MINIMAP_STOP_TITLE" or "OPT_MINIMAP_PLAY_TITLE"], nil)
  Tip.Show(self)
  Insp.Show(Stage.playEntry)
end

function Stage.MarkEnter(self)
  if S.held then return end
  Tip.Begin(self, Stage.markEntry.title, nil)
  Tip.Show(self)
  Insp.Show(Stage.markEntry)
end

function Stage.KeyLeave(self)
  Draw.Untip(self)
  if S.held then return end
  Insp.Show(nil)
end

-------------------------------------------------------------
-- The tab
-------------------------------------------------------------

-- Whatever greys or changes elsewhere (State.MinimapRows): every row read
-- again and greyed for what stands, each tile, tick and mark drawn again,
-- and the stage.
function Pages.MinimapState()
  Section.PaintAll()
  Section.State()
  Expiry.State()
  Place.State()
  Kinds.PaintAll()
  Kinds.PaintSelected()
  Stage.Paint()
end

-- The marker's rows after its Shape or Mail Memory moved (State.Warnings).
function Pages.MarkerState()
  Expiry.State()
end

-- The Minimap tab (Core/MinimapButton.lua): the switch, then When it shows
-- and the selected kind, Icon, and Expiry marker. Resolved at click time
-- like every other binding, so the page stays honest if the module is
-- absent. A row or tile grey because another setting is off says what
-- turns it on (Rows.Why); with the switch off, every one says to turn the
-- icon on.
function Pages.minimap(col)
  local Icon = MB()
  -- With EllesmereUI's minimap module running, Postbox restyles its own
  -- mail icon in place rather than drawing a second one; position and size
  -- are then EllesmereUI's to control, so those rows would be dead weight
  -- and are left out (see Core/MinimapButton.lua section 3).
  local hostStyled = Icon and Icon.IsHostStyled and Icon.IsHostStyled()
  local desc = hostStyled and L["OPT_MINIMAP_DESC_EUI"] or L["OPT_MINIMAP_DESC"]
  Kinds.page = col
  S.mmKind = "new"
  -- The tiles' pulse plays only while the tab shows them.
  col.frame:HookScript("OnHide", Kinds.Stop)
  col.frame:HookScript("OnShow", Kinds.PaintAll)
  -- Play stops with the window; a close selects New mail for the next open.
  if S.frame then S.frame:HookScript("OnHide", Kinds.PanelHid) end

  Rows.Check(col, {
    master = true, title = L["OPT_MINIMAP_TITLE"], text = desc,
    get = function() return ns.MinimapButton and ns.MinimapButton.GetEnabled() end,
    set = function(on) if ns.MinimapButton then ns.MinimapButton.SetEnabled(on) end end,
    after = State.Minimap,
  })

  local block = Rows.Block(col, "OPT_MINIMAP_WHY_SWITCH")
  S.minimapBlock = block
  -- The rows and tiles that grey with another setting (State.MinimapRows).
  local rows = Pages.MinimapRows()

  -- When it shows: a tile each, in the order the rule reads them
  -- (MinimapButton's Evaluate); then the selected kind's rows, under its
  -- name. What Alt-click on the icon does is in New mail's words.
  Rows.Group(block, L["OPT_MINIMAP_GROUP_SHOWS"])
  Kinds.Tiles(block, rows)
  Rows.Why(rows.here, "OPT_MINIMAP_WHY_MEMORY_SHOW")
  Rows.Why(rows.alts, "OPT_MINIMAP_WHY_MEMORY_SHOW")
  Section.head = Rows.Group(block, L[WORDS.new[1]])
  for i = 1, #KINDS do Section.Build(block, KINDS[i]) end

  -- Icon: its count, then its size, where it sits on the map and the lock
  -- on moving it. EllesmereUI's button wears the count but not the size;
  -- under their minimap that, the place and the lock are EllesmereUI's,
  -- and one quiet line says so in their place.
  Rows.Group(block, L["OPT_MINIMAP_GROUP_ICON"])
  -- Where the icon was moved to, besides the choice: the spot on the rim a
  -- shift-drag left (Custom), the one on screen (Anywhere on screen), the
  -- ring it rides (Outside Minimap) and its Offset. Read only by Reset this
  -- tab (TabReset.Units).
  local function MovedTo()
    local store = ns.Store
    local prefs = store and store.Get and store.Get("profile.minimap")
    if type(prefs) ~= "table" then return nil end
    return tostring(prefs.angle) .. "|" .. tostring(prefs.offsetX) .. "|" .. tostring(prefs.offsetY) .. "|"
      .. tostring(prefs.ring) .. "|" .. tostring(prefs.placeX) .. "|" .. tostring(prefs.placeY)
  end
  -- The glow, pulse and shadow every kind falls back to are the tab's
  -- settings too, though no row shows them now (each kind's rows show what
  -- it wears): Reset this tab clears them with the rest.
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
  rows.count.entry.stage = "minimap"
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
    rows.countSize.entry.stage = "minimap"
    Rows.Why(rows.countSize, "OPT_MINIMAP_WHY_MEMORY")
    Rows.Why(rows.countSize, "OPT_MINIMAP_WHY_COUNT")
  end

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
    local sizeRow = Rows.Dropdown(block, {
      title = L["OPT_MINIMAP_SIZE_TITLE"], text = L["OPT_MINIMAP_SIZE_DESC"], items = sizeItems,
      get = function() return ns.MinimapButton and ns.MinimapButton.GetIconSize() end,
      set = function(id)
        if ns.MinimapButton then ns.MinimapButton.SetIconSize(id) end
        Ctx.Repaint()
      end,
    })
    sizeRow.entry.stage = "minimap"
    -- Where it hangs: Anchor, Position, Offset, Lock position with Reset
    -- (Place). A fresh install starts Inside Minimap at Top right
    -- (MinimapButton's DEFAULTS.position); Reset is the way back to it.
    Place.Build(block, MovedTo)
  end

  -- Expiry marker: its own heading, the marker being one for the whole
  -- icon whatever kind shows.
  Rows.Group(block, L["OPT_MINIMAP_GROUP_EXPIRY"])
  Expiry.Build(block, rows)
  Rows.EndBlock(block)

  -- Only New mail's rows shown, and the page stacked for them: the column's
  -- cursor where the shown rows end.
  Section.Show("new")
  col.y = col.top - Rows.Reflow(col)
  -- At rest the inspector says the selected kind's words.
  S.idle.minimap = Kinds.rows.new.entry
end
