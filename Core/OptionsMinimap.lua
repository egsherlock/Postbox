local _, ns = ...

-- =====================================================================
-- Postbox :: Options > Minimap
-- ---------------------------------------------------------------------
-- The Minimap tab (Pages.minimap), built in this file of its own on the
-- options panel's sections (Core/OptionsPanel.lua hands them over as
-- Panel.Inner; that file stays clear of the 200 locals a chunk may hold).
-- The drawing it was built from is the f126 and f127 batches' M17 to M21:
-- the settings under the tiles, Icon picked per kind, every choice a
-- dropdown, a checkbox or a slider, and a preview on a piece of minimap
-- with a loupe, with Play.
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
-- wears), Look, Color, Glow color, Pulse, Shadow, Nudge X and Nudge Y,
-- their closed lists saying their words alone (the stage shows the
-- picture; Color and Glow color keep their color's square); a
-- row the kind cannot use is gray and says why. Then Icon: Count on icon,
-- Count size, and Size, Position and Lock on Postbox's own button or
-- EllesmereUI's line on theirs. Last, Expiry marker: Shape (Off, or the
-- shape that turns it on), Color, Anchor, Offset X and Offset Y.
--
-- Beside them the stage (Stage): a piece of minimap with the selected
-- kind's icon at its true size on the rim and, joined to it by a
-- hairline, a loupe with the same icon enlarged, level with the rows being
-- set, both drawn as MinimapButton draws the icon (its count and marker as
-- samples); then the kind's words. A choice pointed at in an open list
-- shows there, and on its tile, before it is picked, saving nothing. Play
-- (a key on the stage) shows each kind in turn as the map goes from one to
-- the next; it changes nothing and stops at a touch.
--
-- Every control writes what the control it replaced wrote (MinimapButton,
-- sections 8 and 8b). A kind's own Glow color, Pulse and Shadow fall back
-- to the shared ones until set (MinimapButton 1d). Reset this tab clears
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
-- tile's ring. The stage (M21): the map piece's
-- height, the map's side and its middle in the piece, how far out on the
-- rim the icon stands (Postbox's own button's place at 45 degrees), the
-- box round the icon and the loupe's height, the least hairline between
-- them, the caption under the loupe, the key and its inset, and Play's
-- step (one Steady breath, MinimapButton's PULSE_SPEC).
local K = {
  TILE_W = 91, TILE_H = 54, TILE_GAP = 4, TILE_ICON = 26, TILE_INSET = 2,
  TILE_TOP = 4, CAP_GAP = 5, CAP_FOOT = 6, RING = 2,
  FACE_MARK = 40,
  CTX_TOP = 11,
  MAP_H = 150, MAP = 140, MAP_X = 90, MAP_Y = 78, RIM = 51,
  FOCUS_PAD = 4, LOUPE_H = 104, LINK_MIN = 14, CAP_TOP = 4, FOOT = 4,
  KEY = 22, KEY_IN = 4, STEP = 3.2,
  -- The minimap's own average value, as the tiles stand on; the world
  -- round the map piece, darker.
  GROUND = { 0.40, 0.41, 0.38 },
  WORLD = { 0.13, 0.14, 0.12 },
  MAP_FILE = "Interface\\AddOns\\Postbox\\Media\\minimap-stage.tga",
}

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
    diamond = "OPT_MINIMAP_MARKER_DIAMOND", bar = "OPT_MINIMAP_MARKER_BAR", x = "OPT_MINIMAP_MARKER_X",
    exclamation = "OPT_MINIMAP_MARKER_EXCLAMATION", triangle = "OPT_MINIMAP_MARKER_TRIANGLE" },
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
    gold = "OPT_MINIMAP_ICON_GOLD", blizzard = "OPT_MINIMAP_ICON_BLIZZARD", postbox = "OPT_MINIMAP_ICON_POSTBOX",
    flagdown = "OPT_MINIMAP_ART_FLAGDOWN", flatletter = "OPT_MINIMAP_ART_FLATLETTER" },
  clean = { letterclean = "letter", bundleclean = "bundle", parcelclean = "parcel", pillarclean = "pillar",
    stoneclean = "stone", woodclean = "wood", goldclean = "gold" },
  -- The styles every list puts last, in this order, under the others by
  -- name: the two flat ones, then the game's own.
  last = { flatletter = 1, postbox = 2, blizzard = 3 },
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
local Draw, Kinds, Section, Expiry, Stage = {}, {}, {}, {}, {}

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
-- first, then With your icon, Its own icon (Mail on other characters') and
-- the styles (MB.KindIconChoices), the styles by name with Flat letter,
-- Minimal letter and Blizzard last (Kinds.SortStyles) -- a choice this host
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
    local item = { id = id, name = name, icon = Kinds.PIC, kind = kind, entry = e, what = "icon" }
    items[#items + 1] = item
    ids[e.form][e.id or "same"] = id
    byId[id] = item
  end
  Kinds.SortStyles(items)
  return items, ids, byId
end

-- A style's place in its list: by its name as the player's language says
-- it (its accented letters read plain, case aside), but Flat letter,
-- Minimal letter and Blizzard last, in that order (NAMES.last).
function Kinds.SortKey(item)
  local key = item.sortKey
  if not key then
    key = string.lower((string.gsub(item.name or "", "\195[\128-\191]", NAMES.fold)))
    item.sortKey = key
  end
  return key
end

function Kinds.Before(a, b)
  local ra, rb = NAMES.last[a.entry.id] or 0, NAMES.last[b.entry.id] or 0
  if ra ~= rb then return ra < rb end
  local ka, kb = Kinds.SortKey(a), Kinds.SortKey(b)
  if ka ~= kb then return ka < kb end
  return a.entry.id < b.entry.id
end

-- The styles of a list (its last run of items, MB.KindIconChoices' "style"
-- group) put in that order, once, as the list is made.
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
  table.sort(run, Kinds.Before)
  for i = 1, #run do items[first + i - 1] = run[i] end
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
    function() local Icon = MB() return Icon and Icon.GetColor(kind) end,
    function()
      local Icon = MB()
      local r, g, b = Icon.GetColorCustom(kind)
      return r and string.format("%.3f %.3f %.3f", r, g, b) or false
    end,
    Own("GetKindShadow"),
  }
  if kind ~= "new" then
    -- Its icon, the look its tick kept while it is Hidden, and its nudge.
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

-- A choice pointed at: its kind's tile shows `look`, `color` or the glow
-- in `glow` before it is chosen; nil puts the tile back as it is.
function Kinds.Hover(kind, look, color, glow)
  local was = Kinds.hk
  Kinds.hk, Kinds.hlook, Kinds.hcolor, Kinds.hglow = kind, look, color, glow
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
  if not S.aside and S.mmKind ~= "new" then Kinds.Select("new") end
end

-------------------------------------------------------------
-- Section: the selected kind's rows
--
-- Built once per kind, the four sets one under the other, only the
-- selected kind's shown (the page stacked again on a switch): every set
-- the same eight rows, so nothing moves. Its icon (New mail's named Icon
-- style: the icon every kind on Same as New mail or With your icon wears),
-- Look (its looks but Hidden, which is its tile's tick; a Hidden kind's
-- list marks the look its tick brings back, and picking one ticks it),
-- Color (Own colors drawn as the art, each other a square), those three
-- pictured in their open lists only (closed, each says its choice's words,
-- Color with its square: the stage shows the picture), Glow color and
-- Pulse (gray but for the Glowing look), Shadow, and Nudge X and Nudge Y
-- (gray where the icon cannot move: EllesmereUI's button, New mail, or a
-- kind without an icon of its own). Each is a row the panel knows (Rows),
-- so it greys, says its words and is reset as every other; none is in Find
-- a setting as a row (its tile lists them, Section.FindLines). Pointed at,
-- a choice in an open list shows on the tile and the stage before it is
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

-- The picture a Look item carries in the list: the kind's icon in that
-- look.
function Section.PaintLook(holder, item, size)
  local Icon = MB()
  if not (Icon and item) then return end
  local set = holder.pbSet
  if not set then
    set = Draw.Figure(Draw.Inner(holder), false, false)
    holder.pbSet = set
  end
  Icon.PaintKind(set, item.kind, size, item.id)
end

-- Own colors' picture in the list: the kind's icon as painted.
function Section.PaintOwn(holder, item, size)
  local Icon = MB()
  if not (Icon and item) then return end
  local set = holder.pbSet
  if not set then
    set = Draw.Figure(Draw.Inner(holder), false, false)
    holder.pbSet = set
  end
  Icon.PaintKind(set, item.kind, size, "lit", "own")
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
  -- Look: its looks as pictures, Hidden left to the tile's tick.
  local looks = {}
  for _, id in ipairs((Icon and Icon.LookChoices(kind)) or {}) do
    if id ~= "hide" then
      looks[#looks + 1] = { id = id, name = L[NAMES.look[id]], icon = Kinds.PIC, kind = kind, what = "look" }
    end
  end
  Section.Dropdown(block, set, "look", L["OPT_MINIMAP_LOOK_TITLE"], L[WORDS[kind][2]], {
    items = looks, listArt = true, paintArt = Section.PaintLook,
    onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave,
    get = function() return MB().GetShownLook(kind) end,
    set = function(id)
      MB().SetLook(kind, id)
      Section.After()
    end,
  })
  -- Color: Own colors as the art, the rest as squares; Custom only where
  -- the client has the picker.
  local colors = {}
  for _, id in ipairs((Icon and Icon.COLORS) or {}) do
    if id ~= "custom" or picker then
      colors[#colors + 1] = { id = id, name = L[NAMES.color[id]], icon = (id == "own") and Kinds.PIC or nil,
        kind = kind, what = "color" }
    end
  end
  Section.Dropdown(block, set, "color", L["OPT_MINIMAP_COLOR_TITLE"], L("OPT_MINIMAP_COLOR_DESC", kindName), {
    items = colors, listArt = true, paintArt = Section.PaintOwn,
    onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave,
    swatchFor = function(id)
      local Mod = MB()
      if id == "own" then return nil end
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
  -- Glow color and Pulse: the Glowing look's (New mail's and Mail waiting
  -- here's own; the shared ones shown on the kinds that cannot glow).
  local glows = {}
  for _, id in ipairs((Icon and Icon.GLOW_COLORS) or {}) do
    if id ~= "custom" or picker then
      glows[#glows + 1] = { id = id, name = L[NAMES.color[id]], kind = kind, what = "glow" }
    end
  end
  Section.Dropdown(block, set, "glow", L["OPT_MINIMAP_GLOWCOLOR_TITLE"], L["OPT_MINIMAP_GLOWCOLOR_DESC"], {
    items = glows, onItemEnter = Section.ItemEnter, onItemLeave = Section.ItemLeave,
    swatchFor = function(id)
      local Mod = MB()
      if id == "custom" then
        if Mod.KindCanGlow(kind) then return Mod.GetKindGlowCustom(kind) end
        return Mod.GetGlowCustom()
      end
      return Mod.KindGlowRGB(kind, id)
    end,
    get = function()
      local Mod = MB()
      return Mod.GetKindGlowColor(kind) or Mod.GetGlowColor()
    end,
    set = function(id)
      local Mod = MB()
      if id == "custom" then
        Section.pickKind = kind
        if not Mod.PickKindGlowColor(kind, Section.Picked) then Section.After() return end
      else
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
  -- Nudge X and Nudge Y: whole units, from the module's range.
  local lo, hi = (Icon and Icon.NUDGE_MIN) or -4, (Icon and Icon.NUDGE_MAX) or 4
  Section.Own(Rows.Slider(block, {
    title = L["OPT_MINIMAP_NUDGEX_TITLE"], text = L["OPT_MINIMAP_NUDGE_DESC"], min = lo, max = hi,
    get = function() return (MB().GetNudge(kind)) end,
    set = function(v)
      local Mod = MB()
      local _, y = Mod.GetNudge(kind)
      Mod.SetNudge(kind, v, y)
    end,
    after = Section.After,
  }), set, "nudgeX")
  Section.Own(Rows.Slider(block, {
    title = L["OPT_MINIMAP_NUDGEY_TITLE"], text = L["OPT_MINIMAP_NUDGE_DESC"], min = lo, max = hi,
    get = function()
      local _, y = MB().GetNudge(kind)
      return y
    end,
    set = function(v)
      local Mod = MB()
      local x = Mod.GetNudge(kind)
      Mod.SetNudge(kind, x, v)
    end,
    after = Section.After,
  }), set, "nudgeY")
  -- What each row may say while it is gray (Rows.Why).
  for i = 1, #set.rows do
    local row = set.rows[i]
    if kind == "here" or kind == "alts" then Rows.Why(row, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
  end
  Rows.Why(set.color, "OPT_MINIMAP_WHY_HIDDEN_COLOR")
  Rows.Why(set.glow, "OPT_MINIMAP_WHY_GLOW")
  Rows.Why(set.pulse, "OPT_MINIMAP_WHY_GLOW")
  for _, row in ipairs({ set.nudgeX, set.nudgeY }) do
    Rows.Why(row, "OPT_MINIMAP_EUI_SHORT")
    Rows.Why(row, kind == "new" and "OPT_MINIMAP_WHY_NUDGE_NEW" or "OPT_MINIMAP_WHY_NUDGE_OWN")
  end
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
    end
  end
end

-- Each row live or gray, saying why (State.MinimapRows; with the switch
-- off the block has them gray already).
function Section.State()
  local Icon = MB()
  if not (Icon and Icon.GetEnabled()) then return end
  local memory = ns.MailboxUI.GetOption("mailMemory") and true or false
  local _, hostWhy = Icon.CanNudge("here")
  for kind, set in pairs(Section.sets) do
    if (kind == "here" or kind == "alts") and not memory then
      for i = 1, #set.rows do Rows.SetEnabled(set.rows[i], false, "OPT_MINIMAP_WHY_MEMORY_SHOW") end
    else
      local look = Icon.GetLook(kind)
      local glowing = Icon.KindCanGlow(kind) and look == "glow"
      Rows.SetEnabled(set.icon, true)
      Rows.SetEnabled(set.look, true)
      Rows.SetEnabled(set.color, look ~= "hide", "OPT_MINIMAP_WHY_HIDDEN_COLOR")
      Rows.SetEnabled(set.glow, glowing, "OPT_MINIMAP_WHY_GLOW")
      Rows.SetEnabled(set.pulse, glowing, "OPT_MINIMAP_WHY_GLOW")
      Rows.SetEnabled(set.shadow, true)
      local can, why
      if kind == "new" then
        can, why = false, hostWhy or "OPT_MINIMAP_WHY_NUDGE_NEW"
      else
        can, why = Icon.CanNudge(kind)
        if can and not Icon.HasOwnIcon(kind) then can, why = false, "OPT_MINIMAP_WHY_NUDGE_OWN" end
        if not can and not why then why = "OPT_MINIMAP_WHY_NUDGE_OWN" end
      end
      Rows.SetEnabled(set.nudgeX, can, why)
      Rows.SetEnabled(set.nudgeY, can, why)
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
-- and on its tile: the look, color, glow, pulse or icon it would give.
function Section.ItemEnter(listRow, item)
  if not item then return end
  if item.what == "icon" then Kinds.ItemEnter(listRow, item) end
  if item.off or item.heading then return end
  Stage.StopPlay()
  local o = Stage.o
  o.look, o.color, o.glow, o.pulse, o.entry, o.mark = nil, nil, nil, nil, nil, nil
  local what = item.what
  if what == "look" then o.look = item.id
  elseif what == "color" then o.color = item.id
  elseif what == "glow" then o.glow = item.id
  elseif what == "pulse" then o.pulse = item.id
  elseif what == "icon" then o.entry = item.entry end
  Stage.hover = true
  Kinds.Hover(item.kind, o.look, o.color, o.glow)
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
  local o = Stage.o
  o.look, o.color, o.glow, o.pulse, o.entry, o.mark = nil, nil, nil, nil, nil, nil
  Kinds.Hover(nil)
  Stage.Paint()
end

-- The lines Find a setting lists for a kind (its tile's): its icons and
-- its looks as the tile's own choices ("Mail on other characters: Group",
-- "Nothing waiting: Small"; Hidden is the tick, the tile's own line), then
-- Color, Glow color and Pulse with their choices, Shadow and Nudge X and
-- Y, each the row a pick marks with the kind selected.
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
  local looks = { choicesOnly = true, choices = {} }
  for _, id in ipairs(Icon.LookChoices(kind) or {}) do
    if id ~= "hide" then
      looks.choices[#looks.choices + 1] = { name = L[NAMES.look[id]], kind = kind, row = "look" }
    end
  end
  lines[#lines + 1] = looks
  local function Group(titleKey, row, ids, names)
    local g = { name = L[titleKey], kind = kind, row = row, choices = {} }
    for _, id in ipairs(ids) do g.choices[#g.choices + 1] = { name = L[names[id]], kind = kind, row = row } end
    lines[#lines + 1] = g
  end
  Group("OPT_MINIMAP_COLOR_TITLE", "color", Icon.COLORS, NAMES.color)
  if Icon.KindCanGlow(kind) then
    Group("OPT_MINIMAP_GLOWCOLOR_TITLE", "glow", Icon.GLOW_COLORS, NAMES.color)
    Group("OPT_MINIMAP_PULSE_TITLE", "pulse", Icon.PULSES, NAMES.pulse)
  end
  lines[#lines + 1] = { name = L["OPT_MINIMAP_SHADOW_TITLE"], kind = kind, row = "shadow" }
  if kind ~= "new" then
    lines[#lines + 1] = { name = L["OPT_MINIMAP_NUDGEX_TITLE"], kind = kind, row = "nudgeX" }
    lines[#lines + 1] = { name = L["OPT_MINIMAP_NUDGEY_TITLE"], kind = kind, row = "nudgeY" }
  end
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
-- MinimapButton's own marker), Color, Anchor, Offset X and Offset Y, each
-- writing what its control in the old card wrote. Shape greys with Warn
-- about and Mail Memory (State.Warnings); the others too, and while the
-- marker is off. A choice pointed at shows on the stage's icon, the loupe's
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
  Rows.Why(shape, "OPT_MINIMAP_WHY_WARN")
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
  local corners = {}
  for _, id in ipairs((Icon and Icon.MARKER_CORNERS) or {}) do
    corners[#corners + 1] = { id = id, name = L[NAMES.anchor[id]], what = "corner" }
  end
  local anchor = Expiry.Dropdown(block, L["OPT_MINIMAP_ANCHOR_TITLE"], L["OPT_MINIMAP_ANCHOR_DESC"], {
    items = corners,
    get = function() return MB().GetMarkerCorner() end,
    set = function(id)
      MB().SetMarkerCorner(id)
      Expiry.After()
    end,
  })
  local lo, hi = (Icon and Icon.MARKER_OFFSET_MIN) or -20, (Icon and Icon.MARKER_OFFSET_MAX) or 20
  local ox = Rows.Slider(block, {
    title = L["OPT_MINIMAP_OFFSETX_TITLE"], text = L["OPT_MINIMAP_OFFSETX_DESC"], min = lo, max = hi,
    get = function() return MB().GetMarkerX() end,
    set = function(v) MB().SetMarkerX(v) end,
    after = Stage.Repaint,
  })
  local oy = Rows.Slider(block, {
    title = L["OPT_MINIMAP_OFFSETY_TITLE"], text = L["OPT_MINIMAP_OFFSETY_DESC"], min = lo, max = hi,
    get = function() return MB().GetMarkerY() end,
    set = function(v) MB().SetMarkerY(v) end,
    after = Stage.Repaint,
  })
  ox.entry.stage, oy.entry.stage = "minimap", "minimap"
  Expiry.rows = { color, anchor, ox, oy }
  for i = 1, #Expiry.rows do
    local row = Expiry.rows[i]
    Rows.Why(row, "OPT_MINIMAP_WHY_WARN")
    Rows.Why(row, "OPT_MINIMAP_WHY_MEMORY")
    Rows.Why(row, "OPT_MINIMAP_WHY_SWITCH")
    Rows.Why(row, "OPT_MINIMAP_WHY_SHAPE")
  end
end

-- Color, Anchor and the offsets: live while there is a marker to wear
-- them (Shape is State.Warnings').
function Expiry.State()
  local rows = Expiry.rows
  if not rows then return end
  local Icon, UI = MB(), ns.MailboxUI
  local icon = Icon.GetEnabled() and true or false
  local memory = UI.GetOption("mailMemory") and true or false
  local warning = (UI.GetMemoryWarn and UI.GetMemoryWarn() or "any") ~= "off"
  local marked = Icon.GetMarkerOn() and true or false
  local why = (not memory and "OPT_MINIMAP_WHY_MEMORY") or (not warning and "OPT_MINIMAP_WHY_WARN")
    or (not marked and "OPT_MINIMAP_WHY_SHAPE") or "OPT_MINIMAP_WHY_SWITCH"
  local on = icon and memory and warning and marked
  for i = 1, #rows do Rows.SetEnabled(rows[i], on, why) end
end

-- A marker choice pointed at: the stage's marker as it would be.
function Expiry.ItemEnter(_, item)
  if not item then return end
  Stage.StopPlay()
  local o, m = Stage.o, Stage.mo
  o.look, o.color, o.glow, o.pulse, o.entry = nil, nil, nil, nil, nil
  m.on, m.shape, m.color, m.corner = nil, nil, nil, nil
  if item.what == "shape" then
    if item.id == "off" then m.on = false else m.on, m.shape = true, item.id end
  elseif item.what == "mcolor" then
    m.color = item.id
  elseif item.what == "corner" then
    m.corner = item.id
  end
  o.mark = m
  Stage.hover = true
  Stage.Paint()
end

-------------------------------------------------------------
-- Stage: the selected kind on a piece of minimap, and in a loupe
--
-- At the inspector's top, its full width: a piece of a minimap (Postbox's
-- own drawing, Media/minimap-stage.tga: no zone and no frame of any UI's),
-- the map MAP units across, a minimap's own size, with the selected kind's
-- icon at its true size where Postbox's own button stands on the rim, at
-- 45 degrees up and right, in a hairline box. Under it, joined to that box
-- by a hairline, the loupe: the same piece of map and the same icon at
-- three times its size (2.4 for an icon over 24 units; always a whole
-- number of units), its middle level with the kind's Look and Color rows,
-- so the icon being set stands by the rows that set it; under the loupe,
-- the kind's name. Both icons are MinimapButton's own drawing of the kind
-- (MB.PaintStage): its look, color, glow and pulse, shadow, nudge, the
-- count's sample where Count on icon is on, and the marker while it is on.
-- The kind's words stand under it all (Ctx.Height reserves the stage).
--
-- Play, the key at the loupe's bottom right, off at every open: each kind
-- in turn, New mail, Mail waiting here, Mail on other characters, Nothing
-- waiting, STEP seconds each, moving from one to the next as the map does
-- (MinimapButton's Motion). An unticked Mail waiting here or Mail on other
-- characters is passed over, as the map passes it; an unticked Nothing
-- waiting's turn is the empty map, its name gray. It changes no setting
-- and not the kind selected, and stops on the key, a tile, a choice
-- pointed at, the switch, the tab or the window going. Its clock is one
-- animation group on a frame of the stage's (an Alpha of 1 to 1); its end
-- shows the next kind and plays it again. Nothing else runs it.
-------------------------------------------------------------
Stage.o = {}
Stage.mo = {}
Stage.hover = false
Stage.playing = false
Stage.at = 1

-- The middle of the selected kind's Look and Color rows, from the list's
-- top: the page's own stacking (its items' heights), never a frame's
-- place read back.
function Stage.RowsMid()
  local col = Kinds.page
  local set = Section.sets[S.mmKind or "new"]
  if not (col and set and set.look) then return 0 end
  local y = -col.top
  local items = col.items
  for i = 1, #items do
    local item = items[i]
    local block = item.block
    if block then
      local by = y
      for j = 1, #block.items do
        local inner = block.items[j]
        if inner.frame == set.look then return by + I.ROW_H end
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
  -- The list's page stands a unit into its edge; the stage CTX_TOP into
  -- the inspector's.
  local mid = 1 + Stage.RowsMid() - K.CTX_TOP
  local top = math.max(K.MAP_H + K.LINK_MIN, math.floor(mid - half + 0.5))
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

-- A piece of map with a figure on its rim, on `parent`: the map's middle
-- is the scene's.
function Stage.Scene(parent)
  local scene = CreateFrame("Frame", nil, parent)
  scene:SetSize(K.MAP, K.MAP)
  local map = scene:CreateTexture(nil, "BACKGROUND", nil, -6)
  map:SetAllPoints()
  map:SetTexture(K.MAP_FILE)
  local fig = MB().StageFigure(scene)
  fig:SetPoint("CENTER", scene, "CENTER", K.RIM, K.RIM)
  scene.fig = fig
  return scene
end

-- A clipped box of the stage's world ground.
function Stage.Box(parent, w, h)
  local box = CreateFrame("Frame", nil, parent)
  box:SetSize(w, h)
  if box.SetClipsChildren then box:SetClipsChildren(true) end
  local ground = box:CreateTexture(nil, "BACKGROUND", nil, -8)
  ground:SetAllPoints()
  ground:SetColorTexture(K.WORLD[1], K.WORLD[2], K.WORLD[3], 1)
  return box
end

function Ctx.minimap(card)
  local T = ns.Theme
  local f = CreateFrame("Frame", nil, card)
  f:SetPoint("TOPLEFT", card, "TOPLEFT", I.CTX_X, -K.CTX_TOP)
  f:SetSize(I.CTX_W, K.MAP_H)
  Stage.frame = f
  -- The piece of map: the scene placed so the map's middle stands at
  -- MAP_X, MAP_Y in it.
  local map = Stage.Box(f, I.CTX_W, K.MAP_H)
  map:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  local scene = Stage.Scene(map)
  scene:SetPoint("CENTER", map, "TOPLEFT", K.MAP_X, -K.MAP_Y)
  Stage.map, Stage.mapScene = map, scene
  -- The box round the icon's place, and the hairline down to the loupe.
  local focus = CreateFrame("Frame", nil, f)
  focus:SetPoint("CENTER", map, "TOPLEFT", K.MAP_X + K.RIM, -(K.MAP_Y - K.RIM))
  focus:SetFrameLevel(map:GetFrameLevel() + 6)
  Draw.Chrome(Draw.Ring(focus, 1, "OVERLAY", 0), 0.55)
  Stage.focus = focus
  local link = f:CreateTexture(nil, "ARTWORK")
  link:SetWidth(1)
  T.FillChrome(link, 0.55)
  Stage.link = link
  -- The loupe: the same scene, enlarged, its icon at the loupe's middle.
  local loupe = Stage.Box(f, I.CTX_W, K.LOUPE_H)
  local lscene = Stage.Scene(loupe)
  Stage.loupe, Stage.loupeScene = loupe, lscene
  local edge = CreateFrame("Frame", nil, loupe)
  edge:SetAllPoints()
  edge:SetFrameLevel(loupe:GetFrameLevel() + 8)
  Draw.Chrome(Draw.Ring(edge, 1, "OVERLAY", 0), 0.55)
  -- The kind's name under it.
  local cap = Ctx.Caption(f)
  cap:SetWidth(I.CTX_W)
  if cap.SetMaxLines then cap:SetMaxLines(1) end
  Stage.cap = cap
  -- Play: the key at the loupe's bottom right.
  local key = T.CreateButton(nil, f)
  key:SetSize(K.KEY, K.KEY)
  key:SetPoint("BOTTOMRIGHT", loupe, "BOTTOMRIGHT", -K.KEY_IN, K.KEY_IN)
  key:SetFrameLevel(loupe:GetFrameLevel() + 10)
  key:SetText("")
  if key.SetMotionScriptsWhileDisabled then key:SetMotionScriptsWhileDisabled(true) end
  key:SetScript("OnClick", Stage.KeyClick)
  key:SetScript("OnEnter", Stage.KeyEnter)
  key:SetScript("OnLeave", Stage.KeyLeave)
  local art = I.ArtHolder(key)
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
  -- Play's clock: one Alpha of 1 to 1 on a frame of its own, STEP long.
  local clock = CreateFrame("Frame", nil, f)
  clock:SetSize(1, 1)
  clock:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  local tick = clock:CreateAnimationGroup()
  local hold = tick:CreateAnimation("Alpha")
  hold:SetFromAlpha(1)
  hold:SetToAlpha(1)
  hold:SetDuration(K.STEP)
  tick:SetScript("OnFinished", Stage.Step)
  Stage.tick = tick
  f.Paint = Stage.Paint
  f.Stop = Stage.Stop
  f:SetScript("OnHide", Stage.Stop)
  return f
end

-- The stage laid out for the list as it stands and the icon's size: the
-- loupe level with the rows, its scene's scale, the box round the icon.
function Stage.Place(size)
  local f = Stage.frame
  local top, h = Stage.Geometry()
  if Stage.top ~= top or Stage.h ~= h then
    Stage.top, Stage.h = top, h
    f:SetHeight(h)
    local loupe = Stage.loupe
    loupe:ClearAllPoints()
    loupe:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -top)
    Stage.link:ClearAllPoints()
    Stage.link:SetPoint("TOP", Stage.focus, "BOTTOM", 0, 0)
    Stage.link:SetPoint("BOTTOM", f, "TOPLEFT", K.MAP_X + K.RIM, -top)
    Stage.cap:ClearAllPoints()
    Stage.cap:SetPoint("TOP", loupe, "BOTTOM", 0, -K.CAP_TOP)
  end
  if Stage.size ~= size then
    Stage.size = size
    Stage.focus:SetSize(size + 2 * K.FOCUS_PAD, size + 2 * K.FOCUS_PAD)
    -- Three times the icon, or 2.4 past 24 units: a whole number of units.
    local m = (size * 3 <= 72) and 3 or 2.4
    local k = math.max(1, math.floor(size * m + 0.5)) / size
    local scene = Stage.loupeScene
    scene:SetScale(k)
    scene:ClearAllPoints()
    scene:SetPoint("CENTER", Stage.loupe, "CENTER", -K.RIM, -K.RIM)
  end
end

-- The stage again as it stands, without motion (a slider's `after`).
function Stage.Repaint()
  Stage.Paint(false)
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
  Stage.Place(size)
  local kind = Stage.playing and KINDS[Stage.at] or S.mmKind or "new"
  local o = (Stage.hover and not Stage.playing) and Stage.o or nil
  local still = not (on and f:IsVisible())
  local a, b = Stage.mapScene.fig, Stage.loupeScene.fig
  a.still, b.still = still, still
  local shown = Icon.PaintStage(a, kind, size, o, move and true or false)
  Icon.PaintStage(b, kind, size, o, move and true or false)
  local T = ns.Theme
  local cap = Stage.cap
  cap:SetText(L[WORDS[kind][1]])
  T.SetColor(cap, (shown and on) and "textSecondary" or "textDisabled")
  Stage.PaintKey(on)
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

-- The next kind Play shows after `at`: an unticked Mail waiting here or
-- Mail on other characters passed over.
function Stage.Next(at)
  local Icon = MB()
  for _ = 1, #KINDS do
    at = (at % #KINDS) + 1
    local kind = KINDS[at]
    if (kind ~= "here" and kind ~= "alts") or Icon.GetShown(kind) then return at end
  end
  return 1
end

function Stage.Play()
  local Icon = MB()
  if not (Stage.frame and Stage.frame:IsVisible() and Icon and Icon.GetEnabled()) then return end
  Section.Unhover()
  Stage.playing, Stage.at = true, 1
  Stage.Paint(true)
  Stage.tick:Play()
end

-- Play's clock ran out: the next kind, moving, and the clock again.
function Stage.Step()
  if not Stage.playing then return end
  Stage.at = Stage.Next(Stage.at)
  Stage.Paint(true)
  if Stage.playing then Stage.tick:Play() end
end

-- Play stopped: the clock and the motion where they stand, and the kind
-- selected back on the stage (`quiet`: not painted, the caller paints).
function Stage.StopPlay(quiet)
  if not Stage.playing then return end
  Stage.playing = false
  if Stage.tick:IsPlaying() then Stage.tick:Stop() end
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

-- The key pointed at: its name in a tooltip beside the panel, what it does
-- in the inspector.
function Stage.KeyEnter(self)
  if S.held then return end
  Tip.Begin(self, L[Stage.playing and "OPT_MINIMAP_STOP_TITLE" or "OPT_MINIMAP_PLAY_TITLE"], nil)
  Tip.Show(self)
  Insp.Show(Stage.playEntry)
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
  Kinds.PaintAll()
  Kinds.PaintSelected()
  Stage.Paint()
end

-- The marker's rows after Warn about or Mail Memory moved (State.Warnings).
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
  -- name. What Ctrl-click on the icon does is in New mail's words.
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
  -- shift-drag left (Custom) and the one on screen (Anywhere on screen).
  -- Read only by Reset this tab (TabReset.Units).
  local function MovedTo()
    local store = ns.Store
    local prefs = store and store.Get and store.Get("profile.minimap")
    if type(prefs) ~= "table" then return nil end
    return tostring(prefs.angle) .. "|" .. tostring(prefs.offsetX) .. "|" .. tostring(prefs.offsetY)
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
    placeRow.entry.stage = "minimap"
    -- Where it was moved to (MovedTo) is the tab's too, so the tab's reset
    -- puts it back with Position, as Reset settings does, and a later pick
    -- of either choice starts from the default spot.
    placeRow.moreGet = MovedTo
    local lock = Rows.Check(block, {
      title = L["OPT_MINIMAP_LOCK_TITLE"], text = L["OPT_MINIMAP_LOCK_DESC"],
      get = function() return ns.MinimapButton and ns.MinimapButton.GetLocked() end,
      set = function(on) if ns.MinimapButton then ns.MinimapButton.SetLocked(on) end end,
    })
    lock.entry.stage = "minimap"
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
