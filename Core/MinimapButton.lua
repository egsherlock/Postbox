local _, ns = ...

-- =====================================================================
-- Postbox :: minimap mail icon
-- ---------------------------------------------------------------------
-- A replacement for the default "you have new mail" minimap indicator.
-- Behavioural spec: .dev/SPEC-MinimapIcon.md. The short version:
--
--   * Shows for new mail, as MinimapCluster.IndicatorFrame.MailFrame does
--     for HasNewMail(), and for whatever else the player chose to see it
--     for (For each kind of mail: mail waiting here, mail on other characters,
--     nothing waiting; section 1b). It replaces that frame, which it
--     suppresses while the feature is on by unregistering that frame's one
--     event (UPDATE_PENDING_MAIL), so it never Shows and nothing that hooks
--     its Show/Hide -- EllesmereUI relayouts on both -- is ever poked.
--     Suppression never reparents: ElvUI snapshots the frame's parent once
--     and restores it forever after. Disable re-registers the event and runs
--     Blizzard's own handler, restoring the default indicator intact.
--
--   * The button is UNNAMED on purpose. EllesmereUI's minimap module sweeps
--     named Buttons (and LibDBIcon10_* frames) parented to the Minimap into
--     its own drawer; a nameless button is structurally invisible to it, and
--     to the ProjectAzilroka-style collectors that key off names. Do not
--     "fix" this by naming the frame.
--
--   * Frame level is minimap + MB.ICON_LEVEL (2050), in both modes: above
--     EllesmereUI's ping-blocker overlay (+10), ElvUI's click-handler child
--     and the map-pin addons' fixed levels. Re-asserted on every re-layout
--     because both hosts rebuild the minimap at login and on profile switches.
-- =====================================================================

ns.MinimapButton = ns.MinimapButton or {}
local MB = ns.MinimapButton

local L = ns.L

-- The mail icon's level over the minimap's, for our button and for
-- EllesmereUI's while we dress it. Map-pin addons fix their pins near 2000
-- (Questie at 2016-2024), which drew over the icon at +20; EllesmereUIMinimap
-- keeps its clock, zone and FPS text at +2100, which stays on top of it.
MB.ICON_LEVEL = 2050

local DEFAULTS = {
  enabled  = false,  -- turning it on changes visible UI; that is the user's call
  icon     = "letter",
  size     = 20,
  position = "TOPRIGHT", -- just inside the map's top-right corner: the spot
                         -- says "this replaced your mail icon" at first
                         -- glance. Blizzard's own spot stays one pick away.
  angle    = 45,     -- degrees, 0 = east, CCW; used when position is CUSTOM,
                     -- and kept in step with the corner presets otherwise
  -- (2.1, deliberately not seeded, so nothing saved moves and 2.0.0 reads
  -- a 2.1 profile as it reads its own: `ring`, "outer" while the icon
  -- rides outside the minimap's edge (Anchor: Outside Minimap), never
  -- written otherwise; `placeX`, `placeY`, the Offset in map units from
  -- where Anchor and Position put it, nil while 0. Section 4.)
  -- (`accent`, Accent tint until 2026-10-16, is read by nothing: the
  -- Minimal letter is drawn white, and Glow color carries the accent.)
  -- Pulse Strong: the styled icon should look its best the moment the
  -- feature is switched on -- the switch-on IS the opt-in, and Pulse has
  -- Medium, Gentle and Off for anyone who wants it quieter (MB.PULSES; a
  -- saved true, the checkbox it was before 2.1, reads Medium and false Off:
  -- Looks.Pulse). Seeded, so it reaches only a profile with none saved: a
  -- new one, and Reset. Every profile saved by 1.11 or later already holds
  -- its own (true, or the "steady" 2.1's builds seeded before this), and one
  -- from 1.40 or earlier is put on today's defaults at load anyway
  -- (Postbox.lua, ResetForRelease150). (The glow itself is a
  -- look a kind of mail chooses, Glowing: section 1b. `glow`,
  -- the checkbox it replaced in 2.1, is no longer seeded: a saved one is
  -- read once, by the rows' carried looks.) The shadow starts off (Elliott,
  -- 2026-10-16): the painted icons carry their own depth, and it is one
  -- tick away for a busy map.
  shadow   = false,
  pulse    = "strong", -- the glow's breathe; shadows never pulse
  -- Arrival notification: the sound, off by default, since a sound is the
  -- one thing an addon can do that a player cannot ignore, so it is asked
  -- for rather than assumed. It is a choice (`alertTone`, MB.ALERT_TONES),
  -- deliberately not seeded here: an unset one is read from the switch it
  -- replaced, `alertSound` (on: the mail chime), which a seeded default
  -- would hide. Sound on a sale (`saleTone`) is not seeded either: unset, it
  -- is the game's loot coins while that sound plays something and Off while
  -- it is Off (SaleTone). (`alertFlash`, Flash on new mail until 2.1, is no
  -- longer seeded or read: the arrival's swell is part of New mail's glow,
  -- Motion.Swell. A saved one is left where it is, so 2.0.0 reads a 2.1
  -- profile as its own.)
  lock     = false,  -- swallow shift-drag entirely: no accidental nudges
  -- For each kind of mail (section 1b): a look for each of four kinds,
  -- `lookNew`, `lookHere`, `lookAlts` and `lookNone`, deliberately not
  -- seeded: an unset one is read from the settings it replaced in 2.1
  -- (When to show, `show`, seeded "new" by every version before; Stays,
  -- `rest`; Glow, `glow`), which a seeded default would hide. A profile
  -- with no `show` (a new one, or one reset) reads the new defaults.
  -- While a kind is Hidden by its tick (Options > Minimap), the look it had
  -- is kept in `shownHere`, `shownAlts` or `shownNone` (MB.SetShown), and
  -- only then: never seeded.
  -- The number on the icon: "off", "me" (this character's box) or "all"
  -- (every character's, the hidden ones aside).
  count    = "off",
  -- The expiring-mail marker: its shape ("dot", "ring", "square",
  -- "diamond", "bar", "x", "exclamation", "triangle"; seeded, so a profile
  -- holds the shape it was made with: Exclamation since 2.1, Dot before),
  -- its colour ("red", "gold", "accent",
  -- "class", "white" or "custom", the colour in `markerHex`), the spot on
  -- the icon it stands on (Position, Anchor until 2.1: a corner or the
  -- middle of a side, "TOPRIGHT" .. "BOTTOM"; the key kept its old name,
  -- from when only three corners were offered), and how far it is moved
  -- from there, in whole screen pixels (Offset X and Offset Y, -20 to 20;
  -- +x right, +y up). Its Size (`markerSize`) is deliberately not seeded:
  -- unset is Normal (MB.MARKER_SIZE_DIV). Section 1b.
  marker       = "exclamation",
  markerColor  = "red",
  markerCorner = "TOPRIGHT",
  markerX      = 0,
  markerY      = 0,
  -- (`markerLarge`, Larger when alone until 2.1, is no longer seeded or
  -- read: the marker never stands on its own now.)
  -- What the glow, its pulse and the arrival halo wear: "gold", "accent",
  -- "class", "white" or "custom", the colour in `glowHex` (section 1b).
  glowColor    = "gold",
  -- Expiry marker (`expiry`, section 1b) is deliberately not seeded
  -- here: an unset one is read from the checkbox it replaced, which a
  -- seeded default would hide.
}

-- The saved placements, as one key (`position`) has held them since 1.x.
-- Until 2.1 one dropdown offered them all; 2.1 shows them as Anchor
-- (Blizzard's default, Inside or Outside Minimap, Anywhere on screen) and
-- Position (a corner, or Custom), read from the same key (MB.AnchorOf,
-- section 4), so nothing saved moves:
--
--   BLIZZARD     exactly where the default mail indicator sits -- restyle
--                without moving anything.
--   corners      rim presets, as angles; the top-right one is the default
--                for fresh installs (DEFAULTS.position).
--   CUSTOM       wherever the user shift-dragged it ALONG the rim (`angle`).
--   FREE         wherever the user shift-dragged it ON SCREEN (`offsetX` /
--                `offsetY` from the minimap centre -- still anchored to the
--                minimap, so it follows the map through moves and scale).
--
-- Shift-drag keeps the rows honest instead of fighting them: dragging on a
-- ring turns the position into CUSTOM on the ring nearer the pointer,
-- pulled off both it goes FREE, dragging in FREE (or from BLIZZARD) is
-- FREE (OnDragUpdate), and the options panel's controls are refreshed on
-- drag-stop. This is a
-- MAIL INDICATOR in every mode; the spread of modes exists because a
-- player's ideal spot for it is not ours to decide.
local POSITION_ANGLES = {
  TOPRIGHT    = 45,
  TOPLEFT     = 135,
  BOTTOMLEFT  = 225,
  BOTTOMRIGHT = 315,
}

local function IsKnownPosition(position)
  return POSITION_ANGLES[position] ~= nil
    or position == "CUSTOM"
    or position == "FREE"
    or position == "BLIZZARD"
end

-- Two short-lived ancestors: 1.19.0 stored detachment AS a position
-- ("DETACHED"), 1.21.0 as a separate boolean. Both mean FREE now.
-- Idempotent, run by every reader that touches position -- cheaper than a
-- migration pass.
local function NormalizeSettings(prefs)
  if prefs.position == "DETACHED" or prefs.detached == true then
    prefs.position = "FREE"
  end
  prefs.detached = nil
  return prefs
end

local MEDIA = "Interface\\AddOns\\Postbox\\Media\\"

-- `aspect` is height/width for art that is not square: the stock envelope
-- atlas is a 19.5x15 slot and stretching it square gives it jowls. The
-- Postbox glyph is generated by .dev/tools/gen-minimap-assets.js -- a bold
-- white-on-alpha silhouette drawn for 16-28 px, drawn white. A stored id
-- that no longer exists (earlier versions shipped more) is read through
-- IconId, below.
local ICONS = {
  postbox  = { texture = MEDIA .. "minimap-envelope.tga" },
  blizzard = { atlas = "ui-hud-minimap-mail-up", aspect = 15 / 19.5 },
  -- The painted set, sliced from Elliott's sheet by
  -- .dev/tools/slice-minimap-icons.js. Full-colour art, drawn as painted.
  -- Retired ids (plate, stack, clean, mailbox) fall back to the default
  -- wherever ICONS is read.
  letter       = { texture = MEDIA .. "minimap-letter.tga" },
  sealed       = { texture = MEDIA .. "minimap-sealed.tga" },
  parcel       = { texture = MEDIA .. "minimap-parcel.tga" },
  seal         = { texture = MEDIA .. "minimap-seal.tga" },
  open         = { texture = MEDIA .. "minimap-open.tga" },
  scroll       = { texture = MEDIA .. "minimap-scroll.tga" },
  mailbag      = { texture = MEDIA .. "minimap-mailbag.tga" },
  quill        = { texture = MEDIA .. "minimap-quill.tga" },
  stamped      = { texture = MEDIA .. "minimap-stamped.tga" },
  weathered    = { texture = MEDIA .. "minimap-weathered.tga" },
  bundle       = { texture = MEDIA .. "minimap-bundle.tga" },
  satchel      = { texture = MEDIA .. "minimap-satchel.tga" },
  pillar       = { texture = MEDIA .. "minimap-pillar.tga" },
  stone        = { texture = MEDIA .. "minimap-stone.tga" },
  wood         = { texture = MEDIA .. "minimap-wood.tga" },
  gold         = { texture = MEDIA .. "minimap-gold.tga" },
  letterclean  = { texture = MEDIA .. "minimap-letterclean.tga" },
  stampedclean = { texture = MEDIA .. "minimap-stampedclean.tga" },
  parcelclean  = { texture = MEDIA .. "minimap-parcelclean.tga" },
  bundleclean  = { texture = MEDIA .. "minimap-bundleclean.tga" },
  pillarclean  = { texture = MEDIA .. "minimap-pillarclean.tga" },
  stoneclean   = { texture = MEDIA .. "minimap-stoneclean.tga" },
  woodclean    = { texture = MEDIA .. "minimap-woodclean.tga" },
  goldclean    = { texture = MEDIA .. "minimap-goldclean.tga" },
  -- By the artist of round 4 (.dev/design/minimap-icons-s41/ship), as the
  -- kinds' arts below, in the shipped set's format: until 2.1's Options >
  -- Minimap rework, Nothing waiting's own arts ("art:flagdown",
  -- "art:flatletter", read as these: Kinds.VALUE).
  flagdown     = { texture = MEDIA .. "minimap-flagdown.tga" },
  flatletter   = { texture = MEDIA .. "minimap-flatletter.tga" },
}

-- Where each style's art is: its visible box inside the rect it is drawn in,
-- measured once from the art itself, offline, by one rule for every style
-- (.dev/tools/measure-minimap-art.js reads every ICONS entry's texture, and
-- the client's own atlas for Blizzard). The expiring-mail marker stands on
-- this box, not on the icon's square (PaintMark): the art sits inset in its
-- square, Letter most of all (a wide envelope with room above and below
-- it), so a marker on the square's corner floated above or below the art's.
-- Each style's spec carries its box (`spec.box`), fixed at load, so a paint
-- reads it and works nothing out.
do
  -- BEGIN GENERATED art boxes (.dev/tools/measure-minimap-art.js; do not edit by hand)
  -- Each style's visible box, as insets from the drawn rect's left, right,
  -- top and bottom: every texel at alpha 64 of 255 (25%) or more, faint glow
  -- left out, in texels over the art's size. The client's atlas from its -2x
  -- member (39 x 30, the 19.5 : 15 slot).
  local ART_BOX = {
    postbox      = { l = 7 / 64, r = 7 / 64, t = 15 / 64, b = 15 / 64 },
    blizzard     = { l = 1 / 39, r = 1 / 39, t = 1 / 30, b = 1 / 30 },
    letter       = { l = 2 / 64, r = 2 / 64, t = 12 / 64, b = 11 / 64 },
    sealed       = { l = 2 / 64, r = 2 / 64, t = 13 / 64, b = 12 / 64 },
    parcel       = { l = 2 / 64, r = 2 / 64, t = 6 / 64, b = 6 / 64 },
    seal         = { l = 2 / 64, r = 2 / 64, t = 7 / 64, b = 7 / 64 },
    open         = { l = 2 / 64, r = 2 / 64, t = 4 / 64, b = 4 / 64 },
    scroll       = { l = 2 / 64, r = 2 / 64, t = 20 / 64, b = 20 / 64 },
    mailbag      = { l = 3 / 64, r = 3 / 64, t = 2 / 64, b = 2 / 64 },
    quill        = { l = 6 / 64, r = 6 / 64, t = 2 / 64, b = 2 / 64 },
    stamped      = { l = 2 / 64, r = 2 / 64, t = 7 / 64, b = 7 / 64 },
    weathered    = { l = 2 / 64, r = 2 / 64, t = 7 / 64, b = 7 / 64 },
    bundle       = { l = 2 / 64, r = 2 / 64, t = 7 / 64, b = 7 / 64 },
    satchel      = { l = 2 / 64, r = 2 / 64, t = 4 / 64, b = 4 / 64 },
    pillar       = { l = 9 / 64, r = 9 / 64, t = 2 / 64, b = 2 / 64 },
    stone        = { l = 2 / 64, r = 2 / 64, t = 3 / 64, b = 3 / 64 },
    wood         = { l = 2 / 64, r = 2 / 64, t = 3 / 64, b = 3 / 64 },
    gold         = { l = 2 / 64, r = 2 / 64, t = 3 / 64, b = 3 / 64 },
    letterclean  = { l = 2 / 64, r = 2 / 64, t = 9 / 64, b = 9 / 64 },
    stampedclean = { l = 2 / 64, r = 2 / 64, t = 8 / 64, b = 7 / 64 },
    parcelclean  = { l = 2 / 64, r = 2 / 64, t = 6 / 64, b = 5 / 64 },
    bundleclean  = { l = 2 / 64, r = 2 / 64, t = 8 / 64, b = 8 / 64 },
    pillarclean  = { l = 8 / 64, r = 8 / 64, t = 2 / 64, b = 2 / 64 },
    stoneclean   = { l = 2 / 64, r = 2 / 64, t = 3 / 64, b = 3 / 64 },
    woodclean    = { l = 2 / 64, r = 2 / 64, t = 3 / 64, b = 3 / 64 },
    goldclean    = { l = 2 / 64, r = 2 / 64, t = 3 / 64, b = 3 / 64 },
    flagdown     = { l = 6 / 64, r = 6 / 64, t = 2 / 64, b = 2 / 64 },
    flatletter   = { l = 2 / 64, r = 2 / 64, t = 10 / 64, b = 10 / 64 },
  }
  -- END GENERATED art boxes
  local NONE = { l = 0, r = 0, t = 0, b = 0 }
  for id, spec in pairs(ICONS) do spec.box = ART_BOX[id] or NONE end
end

-- The style id "blizzard" is the options' "Game's own": each game's own
-- mail icon. World of Warcraft: Forever draws its mail indicator in art of
-- its own (Blizzard_Minimap's Camelot template, a 32 x 24 slot, since build
-- 70425; before it the retail template), so there the style draws that, at
-- its own proportions, where the client knows it (asked of the atlas
-- table, C_Texture.GetAtlasInfo, never read off the game's frames). Its
-- visible box is taken as the envelope's, a texel in from each edge: it has
-- not been measured. There, and only there, the retail envelope stays
-- offered as an icon of its own ("retailenvelope", Retail envelope); where
-- the game's own icon IS that envelope (Retail, and a Forever client
-- without its own art) it would be the same picture twice, so the id does
-- not exist and a profile saved on it reads as Game's own (IconId), which
-- draws the same art there.
do
  local FOREVER_MAIL = "ui-hud-minimap-mail-icon"
  local getInfo = ns.IsForever and C_Texture and C_Texture.GetAtlasInfo
  if type(getInfo) == "function" then
    local ok, info = pcall(getInfo, FOREVER_MAIL)
    local w = ok and type(info) == "table" and tonumber(info.width) or 0
    local h = ok and type(info) == "table" and tonumber(info.height) or 0
    if w > 0 and h > 0 then
      local retail = ICONS.blizzard
      ICONS.retailenvelope = { atlas = retail.atlas, aspect = retail.aspect, box = retail.box }
      retail.atlas = FOREVER_MAIL
      retail.aspect = h / w
    end
  end
end

-- An icon for each kind of mail (section 1d). New mail's icon is the style
-- (`icon`, above); each of the other kinds wears it too ("Same as New
-- mail") until it is given one of its own: another style, or an art that
-- stands in the style's place while that kind shows (ARTS: "Its own
-- icon"). The registry is data: an art is one entry, and with none a
-- player sees the styles alone. Mail on other characters starts on one of
-- its own (Kinds.KEY's `fresh`): the Group art.
--
-- Nothing waiting has one layer of art besides: the snooze mark
-- (OVERLAYS.snooze), a tick of its own in Options > Minimap (`snoozeNone`,
-- section 1d), drawn over whatever icon that kind wears. A new profile
-- starts with it on.
--
--   OVERLAYS  file    the layer, drawn at the icon's full size and centre
--             front   in front of the icon's art (else behind it)
--             scale   the icon's art drawn at this share of its size ...
--             dx, dy  ... its centre moved this share of the side (+x
--                     right, +y up), so the two read as one picture
--             kinds   the kinds that may wear it
--             box     the layer's own visible box (insets, as ART_BOX)
--   ARTS      texture, aspect (as ICONS), kinds, name, box
--
-- Each box is measured as ART_BOX is (texels at alpha 64 of 255 or more,
-- over 64), from the files in Media. The art is by the artist of round 4
-- (.dev/design/minimap-icons-s41/ship), in the shipped set's format.
-- (With two figures behind, a layer Mail on other characters could wear
-- until 2.1's Options > Minimap rework, is gone: a profile that saved it
-- reads the Group art, Kinds.VALUE.)
local Kinds = {
  OVERLAYS = {
    snooze = { file = MEDIA .. "minimap-over-snooze.tga", front = true, scale = 0.82, dx = 0.08, dy = -0.08,
               kinds = { none = true }, box = { l = 2 / 64, r = 26 / 64, t = 2 / 64, b = 24 / 64 } },
  },
  ARTS = {
    group       = { texture = MEDIA .. "minimap-group.tga", kinds = { alts = true }, name = "OPT_MINIMAP_ART_GROUP",
                    box = { l = 2 / 64, r = 2 / 64, t = 9 / 64, b = 9 / 64 } },
    groupletter = { texture = MEDIA .. "minimap-groupletter.tga", kinds = { alts = true },
                    name = "OPT_MINIMAP_ART_GROUPLETTER", box = { l = 2 / 64, r = 2 / 64, t = 8 / 64, b = 8 / 64 } },
    -- Session 42's three (.dev/design/minimap-icons-s42/ship), in the same
    -- format; boxes measured by the same rule.
    letterforyou = { texture = MEDIA .. "minimap-letterforyou.tga", kinds = { alts = true },
                     name = "OPT_MINIMAP_ART_LETTERFORYOU", box = { l = 3 / 64, r = 3 / 64, t = 2 / 64, b = 2 / 64 } },
    pillarpair   = { texture = MEDIA .. "minimap-pillarpair.tga", kinds = { alts = true },
                     name = "OPT_MINIMAP_ART_PILLARPAIR", box = { l = 2 / 64, r = 2 / 64, t = 6 / 64, b = 6 / 64 } },
    sackpair     = { texture = MEDIA .. "minimap-sackpair.tga", kinds = { alts = true },
                     name = "OPT_MINIMAP_ART_SACKPAIR", box = { l = 2 / 64, r = 2 / 64, t = 7 / 64, b = 7 / 64 } },
    -- The four after them (.dev/design/minimap-icons-s42/keepers2), made
    -- and fitted as the three; boxes measured by the same rule.
    letterpair   = { texture = MEDIA .. "minimap-letterpair.tga", kinds = { alts = true },
                     name = "OPT_MINIMAP_ART_LETTERPAIR", box = { l = 2 / 64, r = 2 / 64, t = 8 / 64, b = 8 / 64 } },
    sealedpair   = { texture = MEDIA .. "minimap-sealedpair.tga", kinds = { alts = true },
                     name = "OPT_MINIMAP_ART_SEALEDPAIR", box = { l = 2 / 64, r = 2 / 64, t = 3 / 64, b = 3 / 64 } },
    parcelpair   = { texture = MEDIA .. "minimap-parcelpair.tga", kinds = { alts = true },
                     name = "OPT_MINIMAP_ART_PARCELPAIR", box = { l = 2 / 64, r = 2 / 64, t = 12 / 64, b = 12 / 64 } },
    opentwo      = { texture = MEDIA .. "minimap-opentwo.tga", kinds = { alts = true },
                     name = "OPT_MINIMAP_ART_OPENTWO", box = { l = 3 / 64, r = 3 / 64, t = 2 / 64, b = 2 / 64 } },
  },
  -- (Flag down and Flat letter, Nothing waiting's own arts until 2.1's
  -- Options > Minimap rework, are styles now, offered to every kind: ICONS.)
  ART_ORDER = { "group", "groupletter", "letterforyou", "pillarpair", "sackpair", "letterpair", "sealedpair",
    "parcelpair", "opentwo" },
}

-- Each art's one color, the swatch Default icon wears in Options >
-- Minimap's Color list (MB.ColorRGB): measured once from the art itself,
-- offline, by one rule for every file (.dev/tools/measure-minimap-art.js):
-- its texels at alpha 128 of 255 or more, the ink of its outline and
-- shading left out (luma under 80 of 255), sorted into bins of 32 levels a
-- channel, and the mean of the fullest bin -- the art's commonest color
-- (Letter's parchment, Wax seal's red). The game's own envelope (an atlas,
-- not ours to read) takes Letter's.
do
  -- BEGIN GENERATED art tones (.dev/tools/measure-minimap-art.js; do not edit by hand)
  local ART_TONE = {
    ["minimap-bundle.tga"] = { 0.95, 0.85, 0.53 },
    ["minimap-bundleclean.tga"] = { 0.99, 0.94, 0.69 },
    ["minimap-envelope.tga"] = { 1.00, 1.00, 1.00 },
    ["minimap-flagdown.tga"] = { 0.58, 0.23, 0.19 },
    ["minimap-flatletter.tga"] = { 0.94, 0.89, 0.77 },
    ["minimap-gold.tga"] = { 0.57, 0.32, 0.02 },
    ["minimap-goldclean.tga"] = { 0.96, 0.67, 0.09 },
    ["minimap-group.tga"] = { 0.98, 0.90, 0.71 },
    ["minimap-groupletter.tga"] = { 0.34, 0.45, 0.53 },
    ["minimap-letter.tga"] = { 0.99, 0.92, 0.70 },
    ["minimap-letterclean.tga"] = { 1.00, 0.92, 0.68 },
    ["minimap-letterforyou.tga"] = { 0.91, 0.80, 0.60 },
    ["minimap-letterpair.tga"] = { 0.98, 0.91, 0.71 },
    ["minimap-mailbag.tga"] = { 0.82, 0.57, 0.19 },
    ["minimap-open.tga"] = { 0.83, 0.70, 0.44 },
    ["minimap-opentwo.tga"] = { 0.82, 0.69, 0.45 },
    ["minimap-parcel.tga"] = { 0.67, 0.34, 0.05 },
    ["minimap-parcelclean.tga"] = { 0.89, 0.57, 0.14 },
    ["minimap-parcelpair.tga"] = { 0.57, 0.30, 0.08 },
    ["minimap-pillar.tga"] = { 0.95, 0.18, 0.00 },
    ["minimap-pillarclean.tga"] = { 0.96, 0.17, 0.03 },
    ["minimap-pillarpair.tga"] = { 0.91, 0.19, 0.04 },
    ["minimap-quill.tga"] = { 0.99, 0.92, 0.58 },
    ["minimap-sackpair.tga"] = { 0.79, 0.58, 0.16 },
    ["minimap-satchel.tga"] = { 0.56, 0.31, 0.05 },
    ["minimap-scroll.tga"] = { 1.00, 0.95, 0.68 },
    ["minimap-seal.tga"] = { 0.94, 0.09, 0.00 },
    ["minimap-sealed.tga"] = { 1.00, 0.93, 0.70 },
    ["minimap-sealedpair.tga"] = { 0.98, 0.91, 0.71 },
    ["minimap-stamped.tga"] = { 1.00, 0.97, 0.69 },
    ["minimap-stampedclean.tga"] = { 0.97, 0.82, 0.55 },
    ["minimap-stone.tga"] = { 0.59, 0.53, 0.42 },
    ["minimap-stoneclean.tga"] = { 0.59, 0.53, 0.44 },
    ["minimap-weathered.tga"] = { 0.94, 0.80, 0.45 },
    ["minimap-wood.tga"] = { 0.56, 0.31, 0.07 },
    ["minimap-woodclean.tga"] = { 0.57, 0.45, 0.32 },
  }
  -- END GENERATED art tones
  local LETTER = ART_TONE["minimap-letter.tga"] or { 0.85, 0.78, 0.62 }
  local function Tone(spec)
    local file = spec.texture and spec.texture:match("([^\\]+)$")
    spec.tone = file and ART_TONE[file] or LETTER
  end
  for _, spec in pairs(ICONS) do Tone(spec) end
  for _, spec in pairs(Kinds.ARTS) do Tone(spec) end
end

-- A stored id as the style it is drawn in. One retired style has a nearest
-- one still offered: Minimal badge (`badge`), an envelope with a dot of its
-- own that the expiring-mail marker would sit beside, reads as Minimal
-- letter. Retail envelope, where it is not offered, reads as Game's own,
-- the same art there (above). Any other unknown id (plate, stack, clean,
-- mailbox, a hand edit) reads as the default. Nothing is rewritten: the
-- profile keeps its id until the player picks a style again.
local ICON_SUCCESSORS = { badge = "postbox", retailenvelope = "blizzard" }

local function IconId(id)
  if ICONS[id] then return id end
  return ICON_SUCCESSORS[id] or DEFAULTS.icon
end

local GLOW_SCALE = 2.2

-- The sizes the options offer, 16 to 40 in steps of four. The first four are
-- the sizes there always were, and a stored one means what it always meant.
-- Everything drawn on the icon -- glow, shadow, the arrival halo, the hover
-- wash, and the hit rect, which is the button itself -- is sized from this
-- one number, so a bigger icon is the same icon bigger.
local SIZE_MIN, SIZE_MAX, SIZE_STEP = 16, 40, 4
MB.ICON_SIZES = {}
for px = SIZE_MIN, SIZE_MAX, SIZE_STEP do MB.ICON_SIZES[#MB.ICON_SIZES + 1] = px end

local function Settings()
  return ns.Store.EnsurePath("profile.minimap", DEFAULTS)
end

-- The icon's side. A stored number outside the range (a hand edit, a
-- version that allowed more) is held to it rather than drawn at any size.
local function IconSize()
  local px = Settings().size
  px = tonumber(px)
  if not px then return DEFAULTS.size end
  return math.max(SIZE_MIN, math.min(SIZE_MAX, px))
end

-------------------------------------------------------------
-- 1. Guarded reads of the mail state
--
-- On 12.x the client can hand back secret values in mail APIs; branching on
-- one raises. EllesmereUI's own indicator carries the same guards.
-------------------------------------------------------------

local function IsSecret(value)
  return type(issecretvalue) == "function" and issecretvalue(value)
end

-- A number read from a frame that is not Postbox's own (EllesmereUI's
-- mail button, the game's Minimap): its size, level, point count, centre,
-- scale or alpha. On 12.x such a read can come back secret, and arithmetic
-- or a compare on it raises; so every one is taken through here, and a
-- secret (or anything but a number) reads as `fallback`, the value that
-- keeps the icon where and as big as it would be by default. Nothing
-- changes while nothing is secret.
function MB.Num(v, fallback)
  if IsSecret(v) or type(v) ~= "number" or v ~= v then return fallback end
  return v
end

local function MailWaiting()
  if type(HasNewMail) ~= "function" then return false end
  local ok, pending = pcall(HasNewMail)
  if not ok or IsSecret(pending) then return false end
  return pending and true or false
end

-- The client's three-sender readout is deliberately NOT used here any more:
-- the tooltip is served from the mail memory's snapshot, which knows counts,
-- senders and what is still waiting inside an already-opened mail. Mail
-- memory keeps its own reader for the arrival watch, where the triple is
-- the signal rather than the content.

-- The default indicator's own OnLoad stands down under this rule (special
-- game modes without mail notifications); a replacement must too.
local function NotificationsRuledOut()
  if not (C_GameRules and type(C_GameRules.IsGameRuleActive) == "function") then
    return false
  end
  local rule = Enum and Enum.GameRule and Enum.GameRule.IngameMailNotificationDisabled
  if not rule then return false end
  local ok, active = pcall(C_GameRules.IsGameRuleActive, rule)
  return ok and active == true
end

-------------------------------------------------------------
-- 1b. What the icon says
--
-- One reading of everything the icon's visibility and look depend on, made
-- by Evaluate into `view` and read by every painter below, so the own button,
-- EllesmereUI's button and the tooltip can never disagree. Filled in place:
-- a reading builds no table. Mail Memory's character list is remembered on
-- its side (MailMemory, MM.Characters), so reading it here is a walk over a
-- list that already exists.
--
--   lit     the game's unread-mail flag.
--   look    the look the icon wears, as one number (Looks.Code: 0 Hidden,
--           else its size, dimming and glow): the look of `row`; with the
--           marker showing, on the map at full size.
--   row     the kind of mail that decides it ("new", "here", "alts",
--           "none"): the first in the list that is true now and not set
--           to Hidden, else Nothing waiting.
--   new     New mail is true.
--   quiet   a kind above Nothing waiting would decide but the icon was
--           quieted (Alt-click on the icon: MailMemory, MM.Quiet), so
--           Nothing waiting decides (`row` "none", `new` false) until more
--           mail comes, here or on another character, or a mailbox is
--           opened.
--   full    the icon at full size: Glowing, Lit or Dimmed (Size Full size).
--   bright  the icon not a step back: Glowing or Lit (Dimmed unticked).
--   glow    the icon wears its glow (and its pulse, with Pulse on): Glowing
--           (Glow on).
--   small   the icon small, quiet: no count (Small, Size Small).
--   shown   whether the icon is on the map at all: anything but Hidden.
--   mine    the mail waiting in this character's box, as Mail Memory counts
--           it (the tally's `collect`: what is unread or still holds gold,
--           items or a C.O.D., and what is known to have arrived since; at a
--           mailbox, this visit's look); `all` the same over every character
--           the player has not hidden, this one included. Done mail (read,
--           nothing left in it) is in neither: these decide the kinds.
--   count   the number the icon wears: the whole box, Done mail included
--           (the tally's `count`, the number Mail Memory's window and the
--           tooltip's In the mailbox say), this character's or the sum over
--           every one not hidden; none (0) with Count on icon Off, and none
--           on a kind it does not fit (MB.CountFits: This character on New
--           mail and Mail waiting here, All characters on any kind but
--           Nothing waiting). Worn at full size whenever it is above 0;
--           never Small.
--   alert   the marker is drawn: mail on some character is close to being
--           lost -- the list's own `warn`, the rule Mail Memory's chat
--           warning and character list already use (under three days left,
--           or mail known to be on its way unopened for over three weeks),
--           this character included and the hidden ones left out, as its
--           warnings leave them -- and Expiry marker is on. It keeps
--           the icon at least Dimmed, full size, so the marker stands where
--           its Anchor and Offset put it, and lights nothing: color always
--           means this character's mail, and the marker says why.
--
-- For each kind of mail: four kinds, each with the look it gives the icon
-- (Looks). Several can be true at once; then the first in this list that
-- is true decides the whole look, and one set to Hidden is passed over,
-- so the next true kind decides (Nothing waiting where none is left).
--   new   New mail: mail has come for this character since its mailbox was
--         last opened (the game's flag up, and Mail Memory's arrival watch
--         not saying otherwise: MailMemory.NewSinceVisit is false at a
--         mailbox and once mail already seen at the last visit is all that
--         is unread; without a visit on record, the flag alone).
--   here  Mail waiting here: this character's mailbox holds mail that is
--         unread (the flag, or Mail Memory's record), or still holds gold,
--         items or a C.O.D. (the Mail tab's dot's rule, MailMemory's Holds).
--         New mail is unread, so this is true with it too.
--   alts  Mail on other characters: another character the player has not
--         hidden has mail waiting by the same rule, or mail known to be on
--         its way, as far as Mail Memory knows. Done mail never counts.
--   none  Nothing waiting: none of those. It never combines.
-- Without Mail Memory (Remember mailboxes off) only the game's flag is
-- known: New mail while it is up, else Nothing waiting.
-------------------------------------------------------------

-- The looks, strong to weak, as the rows offer them; each one's strength.
-- Each row: its saved key, its choices (Mail on other characters and
-- Nothing waiting offer no Glowing or Lit: those say this character's
-- mail), the look a new profile starts on, and its choices as a set (made
-- below); then its Color (section 1c): the saved key, the key its Custom
-- color is saved under, and the color a new profile starts on.
local Looks = {
  LEVEL = { glow = 4, lit = 3, dim = 2, small = 1, hide = 0 },
  ROWS = {
    new  = { key = "lookNew",  ids = { "glow", "lit" },                          fresh = "glow",
             color = "colorNew",  hex = "colorNewHex",  paint = "own" },
    here = { key = "lookHere", ids = { "glow", "lit", "dim", "small", "hide" }, fresh = "lit",
             color = "colorHere", hex = "colorHereHex", paint = "own", shown = "shownHere" },
    alts = { key = "lookAlts", ids = { "dim", "small", "hide" },                 fresh = "dim",
             color = "colorAlts", hex = "colorAltsHex", paint = "own", shown = "shownAlts" },
    none = { key = "lookNone", ids = { "dim", "small", "hide" },                 fresh = "small",
             color = "colorNone", hex = "colorNoneHex", paint = "gray", shown = "shownNone" },
  },
  -- The settings they replaced in 2.1, as they could be saved.
  SHOW = { since = true, new = true, any = true, always = true },
  REST = { small = true, full = true, hide = true },
}
for _, row in pairs(Looks.ROWS) do
  row.ok = {}
  for i = 1, #row.ids do row.ok[row.ids[i]] = true end
end
MB.LOOKS = { "glow", "lit", "dim", "small", "hide" }

-- Pulse (`pulse`): how the Glowing look's glow breathes, one setting for
-- every kind: Off, Gentle, Steady (the pulse there always was) or Strong.
-- Each level is the glow's alpha from 1 down to `to` and back, `d` seconds
-- each way, eased in and out (BOUNCE). Set on the one animation group when
-- the level moves (Looks.PulseTo); it plays only while the icon is Glowing,
-- as before, and nothing runs at rest or hidden.
MB.PULSES = { "off", "gentle", "steady", "strong" }
MB.PULSE_SPEC = { gentle = { to = 0.78, d = 2.4 }, steady = { to = 0.55, d = 1.6 }, strong = { to = 0.15, d = 0.8 } }

-- prefs -> the level: saved, or a saved switch read as it was (true
-- Steady, false Off); unset, Steady.
function Looks.Pulse(prefs)
  local level = prefs.pulse
  if level == false or level == "off" then return "off" end
  if MB.PULSE_SPEC[level] then return level end
  return "steady"
end

-- An animation group made by Postbox's pulse builders (its Alpha in
-- `__pbFade`), set to `level` where it is not already; one playing stops,
-- and the painter that asked plays it again at the new pace.
function Looks.PulseTo(group, level)
  if not group or group.__pbLvl == level then return end
  group.__pbLvl = level
  local spec, fade = MB.PULSE_SPEC[level], group.__pbFade
  if spec and fade then
    fade:SetToAlpha(spec.to)
    fade:SetDuration(spec.d)
  end
  if group:IsPlaying() then group:Stop() end
end
MB.PulseTo = Looks.PulseTo
MB.LOOK_ROWS = { "new", "here", "alts", "none" }

-- prefs, row -> the look `row` reads while none is saved: what the icon
-- did there in 2.0, so a player updating from 2.0 keeps what 2.0 showed
-- (where 2.0 hid the icon, it stays Hidden). From When to show (`show`:
-- New since last visit "since", New mail "new", Mail on any character
-- "any", Always "always", read as New mail with Stays on Full size and
-- gray), Stays (`rest`, which 2.0 never saved: unset, Full size and gray
-- after a saved Always, else Hidden, as 2.0 had the icon off the map
-- there; a value saved by a 2.1 test build is read as it is) and Glow
-- (`glow`, on unless false).
-- The look of mail that brought the icon up: in color, Glowing with Glow
-- on, else Lit; Stays' look: Small and gray -> Small, Full size and gray ->
-- Dimmed, Hidden -> Hidden.
--   New mail            always in color.
--   Mail waiting here   Lit, never Glowing, so that after the update the
--                       glow means mail that has just come and a box of
--                       mail left waiting does not glow for good (read
--                       mail still holding something counts as waiting
--                       since 2.1); Stays' look on New since last visit
--                       (Lit there too on Full size and gray).
--   Other characters    Dimmed on Mail on any character, else Stays' look.
--   Nothing waiting     Stays' look.
-- A profile with no `show` (new, or reset) reads each row's `fresh` look.
-- Reads write nothing.
function Looks.Carried(prefs, id)
  local show = prefs.show
  if not Looks.SHOW[show] then return Looks.ROWS[id].fresh end
  local rest = prefs.rest
  if not Looks.REST[rest] then rest = (show == "always") and "full" or "hide" end
  local lit = (prefs.glow == false) and "lit" or "glow"
  local stays = (rest == "full" and "dim") or (rest == "small" and "small") or "hide"
  if id == "new" then return lit end
  if id == "here" then return (show ~= "since" or rest == "full") and "lit" or stays end
  if id == "alts" then return (show == "any") and "dim" or stays end
  return stays
end

-- prefs, row -> the look `row` gives the icon: the one saved, or the one
-- carried (Looks.Carried).
function Looks.Get(prefs, id)
  local row = Looks.ROWS[id]
  local look = prefs[row.key]
  if row.ok[look] then return look end
  return Looks.Carried(prefs, id)
end

-- The same, as a strength (Looks.LEVEL).
function Looks.Level(prefs, id)
  return Looks.LEVEL[Looks.Get(prefs, id)]
end

-- Since 2.1's Options > Minimap rework a kind's look is set as three parts,
-- its rows there: Size (full or small), Dimmed (a step back) and Glow (the
-- glow, in its Glow color). Each look is three parts, `small`, `dim`,
-- `glow`, so every look saved before reads as it did:
--   Glowing  full, bright, glow        Dimmed  full, dimmed, no glow
--   Lit      full, bright, no glow     Small   small, dimmed, no glow
-- (Hidden is the tile's tick.) The parts a kind cannot wear stay as its
-- looks had them (Looks.Limit): New mail is always full size; Mail on
-- other characters and Nothing waiting never glow. Dimmed is every kind's.
-- Mail waiting here can wear any mix, and a mix no look names (small
-- and bright, dimmed with the glow, small with the glow) is saved in its
-- own keys besides (`sizeHere` "small" or "full", `dimHere`, `glowHere`,
-- each written together and only for such a mix), with `lookHere` the
-- nearest look (Looks.Nearest), so a build before the rework reads the
-- closest look it knows. The mix is read only while its nearest look is
-- the look saved: a look an older build saved over it wins.
-- The other three kinds' looks are all bright (New mail) or all dimmed
-- (Mail on other characters, Nothing waiting), so their Dimmed is saved
-- on its own (s42 dim: `dimNew` true, `dimAlts` and `dimNone` false; each
-- written only where it differs from the look, and read beside whatever
-- look is saved): the look key keeps the nearest look the kind knows, so a
-- build before this one, and 2.0, show New mail dimmed as bright, and the
-- other two shown bright as their dimmed look (Dimmed, or Small).
Looks.PARTS = { glow = { false, false, true }, lit = { false, false, false }, dim = { false, true, false },
  small = { true, true, false } }
Looks.ROWS.here.parts = { size = "sizeHere", dim = "dimHere", glow = "glowHere" }
Looks.ROWS.new.dimKey, Looks.ROWS.alts.dimKey, Looks.ROWS.none.dimKey = "dimNew", "dimAlts", "dimNone"

-- small, dim, glow -> the look that names them, or the nearest: Glowing
-- for any glow, then Small, then Dimmed, else Lit.
function Looks.Nearest(small, dim, glow)
  return (glow and "glow") or (small and "small") or (dim and "dim") or "lit"
end

-- The parts kind `id` can wear (above), from those asked for.
function Looks.Limit(id, small, dim, glow)
  local ok = Looks.ROWS[id].ok
  if not ok.small then small = false end
  if not ok.glow then glow = false end
  return small, dim, glow
end

-- prefs, row, look (one it shows with, not Hidden) -> small, dim, glow:
-- the look's parts, or the mix saved for it (above).
function Looks.Parts(prefs, id, look)
  local p = Looks.PARTS[look] or Looks.PARTS.lit
  local small, dim, glow = p[1], p[2], p[3]
  local row = Looks.ROWS[id]
  local keys = row.parts
  if keys then
    local size = prefs[keys.size]
    if size == "small" or size == "full" then
      local s, d, g = size == "small", prefs[keys.dim] == true, prefs[keys.glow] == true
      if Looks.Nearest(s, d, g) == look then small, dim, glow = s, d, g end
    end
  elseif row.dimKey then
    local d = prefs[row.dimKey]
    if d == true or d == false then dim = d end
  end
  return small, dim, glow
end

-- The look kind `id` keeps while its tick is cleared (`shownHere` and so
-- on, MB.SetShown), else the one a new profile starts on.
function Looks.Kept(prefs, id)
  local row = Looks.ROWS[id]
  local kept = row.shown and prefs[row.shown]
  if kept ~= "hide" and row.ok[kept] then return kept end
  return row.fresh
end

-- prefs, row[, o] -> shown, small, dim, glow: how kind `id` is drawn, or
-- with `o` (the options' choice pointed at: `size` "full" or "small",
-- `dim`, `glowOn`; nil keeps what is saved) as it would be. A Hidden kind
-- is not drawn, but one pointed at shows the look its tick would bring back
-- with the choice.
function Looks.Drawn(prefs, id, o)
  local look = Looks.Get(prefs, id)
  local over = o ~= nil and (o.size ~= nil or o.dim ~= nil or o.glowOn ~= nil)
  if look == "hide" then
    if not over then return false, false, true, false end
    look = Looks.Kept(prefs, id)
  end
  local small, dim, glow = Looks.Parts(prefs, id, look)
  if over then
    if o.size ~= nil then small = o.size == "small" end
    if o.dim ~= nil then dim = o.dim and true or false end
    if o.glowOn ~= nil then glow = o.glowOn and true or false end
    small, dim, glow = Looks.Limit(id, small, dim, glow)
  end
  return true, small, dim, glow
end

-- The look as one number, for telling one from another (Evaluate's
-- `view.look`): 0 Hidden, else 1 and the parts' bits.
function Looks.Code(shown, small, dim, glow)
  if not shown then return 0 end
  return 1 + (small and 1 or 0) + (dim and 2 or 0) + (glow and 4 or 0)
end

-- Row `id`'s look as saved, as that number.
function Looks.Key(prefs, id)
  local look = Looks.Get(prefs, id)
  if look == "hide" then return 0 end
  return Looks.Code(true, Looks.Parts(prefs, id, look))
end

-- Parts saved for row `id`: the nearest look in its key (which ticks it,
-- as a look picked always did), and a mix no look names in the row's own
-- keys; a mix a look names clears them. On a kind whose looks are all
-- bright or all dimmed, the nearest look it knows (Lit for New mail,
-- Dimmed for the others where Nearest says the one it lacks), and its
-- Dimmed in `dimKey` only where it differs from that look's.
function Looks.Write(prefs, id, small, dim, glow)
  local row = Looks.ROWS[id]
  small, dim, glow = Looks.Limit(id, small, dim, glow)
  local look = Looks.Nearest(small, dim, glow)
  if not row.ok[look] then look = row.ok.lit and "lit" or "dim" end
  prefs[row.key] = look
  if row.shown then prefs[row.shown] = nil end
  local p = Looks.PARTS[look]
  if row.dimKey then
    if p[2] == dim then prefs[row.dimKey] = nil else prefs[row.dimKey] = dim end
  end
  local keys = row.parts
  if not keys then return end
  if p[1] == small and p[2] == dim and p[3] == glow then
    prefs[keys.size], prefs[keys.dim], prefs[keys.glow] = nil, nil, nil
  else
    prefs[keys.size], prefs[keys.dim], prefs[keys.glow] = small and "small" or "full", dim, glow
  end
end

local COUNT_MODES = { off = true, me = true, all = true }
MB.COUNT_MODES = { "off", "me", "all" }

local function CountMode(prefs)
  local mode = (prefs or Settings()).count
  return COUNT_MODES[mode] and mode or DEFAULTS.count
end

-- Whether the number stands on kind `row` (an MB.LOOK_ROWS id) with Count
-- on icon `mode`: only on a picture about the mail it counts. This
-- character's box on New mail and Mail waiting here; every character's on
-- any kind but Nothing waiting; Off on none. What the number counts and
-- which kind shows are the same either way; the map (Evaluate) and the
-- options' sample (MB.PaintStage) both ask here. On MB, a chunk-level
-- local fewer; no table, no closure.
function MB.CountFits(mode, row)
  if mode == "me" then return row == "new" or row == "here" end
  return mode == "all" and row ~= "none"
end

-- Expiry marker (`expiry`, under Expiring mail): whether the marker
-- (the dot, or the shape Shape chose) goes on the icon while mail on some
-- character is close to being lost; on it keeps the icon at least Dimmed.
-- Saved as Minimap marker saved it before 2.1: "off" is off, "icon" (With
-- the icon) and "always" (Always, whose marker on its own is gone) are on.
-- Unset, it is read from the checkbox before that, `expiryAlert`: false is
-- off, true or unset on (the default). The old keys are only read, so a
-- profile taken back to an older version still has them.
local function MarkerOn(prefs)
  prefs = prefs or Settings()
  local mode = prefs.expiry
  if mode == "off" then return false end
  if mode == "icon" or mode == "always" then return true end
  return prefs.expiryAlert ~= false
end

-- Shape (`marker`): the marker's shape, on the icon or where the icon
-- sits -- Dot (the only one before, and the default until 2.1), Ring,
-- Square, Diamond, Bar, X, Exclamation (the default since) or Triangle,
-- which turns to fit its anchor. Drawn by PaintMark (below).
local MARKER_SHAPES = { dot = true, ring = true, square = true, diamond = true, bar = true, x = true,
  exclamation = true, triangle = true }
MB.MARKER_SHAPES = { "dot", "ring", "square", "diamond", "bar", "x", "exclamation", "triangle" }

-- Position (`markerCorner`, the name it had when only three corners were
-- offered; Anchor in the options until 2.1): the spot on the icon the
-- marker is anchored to, one of the
-- nine a frame is anchored by -- a corner, the middle of a side, or the
-- centre. The bottom right is where the count sits; it is offered all the
-- same. Each spot's side of the icon: x -1 the left, 1 the right, 0 the
-- middle; y 1 the top, -1 the bottom, 0 the middle (both 0: the centre).
-- Listed in reading order.
local ANCHOR_X = { TOPLEFT = -1, TOP = 0, TOPRIGHT = 1, LEFT = -1, CENTER = 0, RIGHT = 1,
  BOTTOMLEFT = -1, BOTTOM = 0, BOTTOMRIGHT = 1 }
local ANCHOR_Y = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 0, CENTER = 0, RIGHT = 0,
  BOTTOMLEFT = -1, BOTTOM = -1, BOTTOMRIGHT = -1 }
MB.MARKER_CORNERS = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }

local function MarkerShape(prefs)
  local shape = (prefs or Settings()).marker
  return MARKER_SHAPES[shape] and shape or DEFAULTS.marker
end

local function MarkerCorner(prefs)
  local corner = (prefs or Settings()).markerCorner
  return ANCHOR_X[corner] and corner or DEFAULTS.markerCorner
end

-- Offset X and Offset Y (`markerX`, `markerY`): how far the marker is moved
-- from its Position, in whole screen pixels, so it stays as crisp as it is
-- anywhere else; +x is right, +y is up. A stored value outside the range (a
-- hand edit) is held to it.
local OFFSET_MAX = 20
MB.MARKER_OFFSET_MIN, MB.MARKER_OFFSET_MAX = -OFFSET_MAX, OFFSET_MAX

local function MarkerOffset(v)
  v = tonumber(v)
  if not v or v ~= v then return 0 end
  v = math.floor(v + 0.5)
  if v > OFFSET_MAX then return OFFSET_MAX end
  if v < -OFFSET_MAX then return -OFFSET_MAX end
  return v
end

-- Size (`markerSize`): how big the marker is, as a share of the icon's
-- side, so it still follows Icon size: Small a fifth, Normal a quarter (the
-- size it always had), Large a third. Saved only when it is not Normal;
-- unset or unknown reads as Normal, so a profile that never chose, a reset
-- one and 2.0.0 (which never reads it) draw the marker as before. The one
-- rule from the share to the marker's `d` is MB.MarkSide (below), read
-- by PaintMark and MB.MarkSpill.
MB.MARKER_SIZES = { "small", "normal", "large" }
MB.MARKER_SIZE_DIV = { small = 5, normal = 4, large = 3 }

-- Two settings choose a colour, from much the same list:
--
--   Glow color (`glowColor`): what the glow, its pulse and the arrival
--     halo wear -- "gold" (Postbox's gold, the default), "accent", "class",
--     "white" or "custom". Nothing else colours them: the icon's art is
--     drawn as it is, and the marker alone says mail is expiring.
--   Color (`markerColor`): the marker's fill -- "red" (the default: it
--     warns that mail is about to be lost), "gold", "accent", "class",
--     "white" or "custom". Its dark edge stays black whatever the fill.
--
-- Accent is the accent the window style or the host UI gives; Class color
-- the player's class colour as the UI gives it (ClassRGB). Custom is a
-- colour of the player's own from the game's colour picker (PickColorFor),
-- saved beside the choice as "rrggbb" (`glowHex`, `markerHex`), as the
-- Postbox style saves its own Custom colours; Custom with no colour saved
-- reads as the setting's default.
local GLOW_COLORS = { gold = true, accent = true, class = true, white = true, custom = true }
MB.GLOW_COLORS = { "gold", "accent", "class", "white", "custom" }
local MARKER_COLORS = { red = true, gold = true, accent = true, class = true, white = true, custom = true }
MB.MARKER_COLORS = { "red", "gold", "accent", "class", "white", "custom" }

-- Each Custom's colour, read from its key only when that changes: a paint
-- builds no string. `hex` false until the first read.
local CUSTOM = { glowHex = { hex = false, r = 1, g = 1, b = 1 }, markerHex = { hex = false, r = 1, g = 1, b = 1 },
  colorNewHex = { hex = false, r = 1, g = 1, b = 1 }, colorHereHex = { hex = false, r = 1, g = 1, b = 1 },
  colorAltsHex = { hex = false, r = 1, g = 1, b = 1 }, colorNoneHex = { hex = false, r = 1, g = 1, b = 1 },
  glowHexNew = { hex = false, r = 1, g = 1, b = 1 }, glowHexHere = { hex = false, r = 1, g = 1, b = 1 } }

-- r, g, b of the colour saved under `key`, or nil where none is.
local function CustomRGB(key, prefs)
  local h = (prefs or Settings())[key]
  local c = CUSTOM[key]
  if h ~= c.hex then
    c.hex = h
    c.ok = type(h) == "string" and h:match("^%x%x%x%x%x%x$") ~= nil
    if c.ok then
      c.r = tonumber((h:sub(1, 2)), 16) / 255
      c.g = tonumber((h:sub(3, 4)), 16) / 255
      c.b = tonumber((h:sub(5, 6)), 16) / 255
    end
  end
  if not c.ok then return nil end
  return c.r, c.g, c.b
end

-- The player's class colour as the UI gives it, the one every name of the
-- player's own wears in Postbox (ContactService: EllesmereUI's class
-- colours, else the shared table ElvUI and the class colour addons
-- publish, else the client's), as it is: on the map, not lifted for a
-- window's ground. nil where nothing has one.
local function ClassRGB()
  local CS = ns.ContactService
  if not (CS and type(CS.UIClassColour) == "function" and type(UnitClass) == "function") then return nil end
  local _, token = UnitClass("player")
  if type(token) ~= "string" or IsSecret(token) then return nil end
  return CS.UIClassColour(token)
end

-- r, g, b of a colour on either list but Custom. On the map, not in a
-- window: Postbox's gold and red are the dark palette's in either Mode
-- (Theme.DarkColor; red is the house's error red, `negative`); the accent
-- is the live one (Theme.GetAccent), the host UI's under a host skin. A
-- class colour nothing has reads as `fallback`.
local function ListRGB(mode, fallback)
  local T = ns.Theme
  if mode == "class" then
    local r, g, b = ClassRGB()
    if r then return r, g, b end
    mode = fallback
  end
  if mode == "gold" then
    local r, g, b = T.DarkColor("accent")
    return r, g, b
  elseif mode == "red" then
    local r, g, b = T.DarkColor("negative")
    return r, g, b
  elseif mode == "accent" then
    local r, g, b = T.GetAccent()
    return r, g, b
  end
  return 1, 1, 1
end

local function GlowColorMode(prefs)
  prefs = prefs or Settings()
  local mode = prefs.glowColor
  if mode == "custom" and not CustomRGB("glowHex", prefs) then return DEFAULTS.glowColor end
  return GLOW_COLORS[mode] and mode or DEFAULTS.glowColor
end

local function MarkerColorMode(prefs)
  prefs = prefs or Settings()
  local mode = prefs.markerColor
  if mode == "custom" and not CustomRGB("markerHex", prefs) then return DEFAULTS.markerColor end
  return MARKER_COLORS[mode] and mode or DEFAULTS.markerColor
end

-- r, g, b of a glow colour. Custom is the colour saved for it; with none
-- saved yet, the colour the glow wears now, which is where the picker opens
-- (the options' preview, "what each would be").
local function GlowRGB(mode)
  if mode == "custom" then
    local r, g, b = CustomRGB("glowHex")
    if r then return r, g, b end
    mode = GlowColorMode()
  end
  return ListRGB(mode, DEFAULTS.glowColor)
end
MB.GlowRGB = GlowRGB

-- r, g, b of a marker colour, by the same rule; nil is the one chosen.
local function MarkerRGB(mode)
  if mode == nil then mode = MarkerColorMode() end
  if mode == "custom" then
    local r, g, b = CustomRGB("markerHex")
    if r then return r, g, b end
    mode = MarkerColorMode()
  end
  return ListRGB(mode, DEFAULTS.markerColor)
end
MB.MarkerRGB = MarkerRGB

-------------------------------------------------------------
-- 1c. A kind's color
--
-- Each kind of mail has a Color as well as a look (`colorNew`,
-- `colorHere`, `colorAlts`, `colorNone`): "own" (Default icon, the art as
-- painted), "gray", "blue", "green", "purple", "gold", "class" (the
-- player's class color, ClassRGB) or "custom" (one of the player's own,
-- saved beside it as "rrggbb": `colorNewHex` and so on, through the
-- game's color picker as Glow color's is). The kind that decides the look
-- (view.row) gives its color too. Look and Color are independent: Dimmed
-- and Small keep their size and strength in any color.
--
-- A color other than Default icon is drawn the one way that reads on
-- painted art: the art made gray first (SetDesaturated), then multiplied
-- by the color (SetVertexColor); a multiply alone on the painted colors
-- only darkens them (red times blue is dark red, nothing blue). Gray is
-- the gray art at white. Set when the look is painted, never per frame.
--
-- Unset, a profile carried from 2.0 (one with When to show saved, as the
-- looks read it: Looks.Carried) reads Default icon under Glowing or Lit and
-- Gray under Dimmed, Small and Hidden, the way 2.1's looks drew them before
-- there was a Color, so nobody's icon changes on the update; a new profile
-- reads each row's `paint`: Default icon for New mail, Mail waiting here and
-- Mail on other characters (whose own icon, the Group art, tells it apart;
-- Blue until 2.1's Options > Minimap rework), Gray for Nothing waiting. A
-- Custom with no color saved reads as unset. Reads write nothing.
-------------------------------------------------------------
Looks.COLORS = { own = true, gray = true, blue = true, green = true, purple = true, gold = true, class = true,
  custom = true }
MB.COLORS = { "own", "gray", "blue", "green", "purple", "gold", "class", "custom" }
-- The named colors, as the art's gray is multiplied by them.
Looks.TINT = {
  gray = { 1, 1, 1 }, blue = { 0.45, 0.70, 1.0 }, green = { 0.55, 1.0, 0.55 }, purple = { 0.80, 0.55, 1.0 },
  gold = { 1.0, 0.82, 0.35 },
}

-- prefs, row -> the Color `row` wears: the one saved, or the one it reads
-- unset (above).
function Looks.Color(prefs, id)
  local row = Looks.ROWS[id]
  local mode = prefs[row.color]
  if mode == "custom" then
    if CustomRGB(row.hex, prefs) then return mode end
  elseif Looks.COLORS[mode] then
    return mode
  end
  if Looks.SHOW[prefs.show] then
    local look = Looks.Get(prefs, id)
    return (look == "glow" or look == "lit") and "own" or "gray"
  end
  return row.paint
end

-- prefs, row[, mode] -> gray, r, g, b: whether the art is made gray, and
-- the color it is multiplied by, for `row`'s Color (or `mode`, the
-- options' answers). A class color nothing has, or a Custom with nothing
-- saved, reads as Gray.
function Looks.Tint(prefs, id, mode)
  mode = mode or Looks.Color(prefs, id)
  if mode == "own" then return false, 1, 1, 1 end
  local rgb = Looks.TINT[mode]
  if rgb then return true, rgb[1], rgb[2], rgb[3] end
  local r, g, b
  if mode == "class" then
    r, g, b = ClassRGB()
  elseif mode == "custom" then
    r, g, b = CustomRGB(Looks.ROWS[id].hex, prefs)
  end
  if r then return true, r, g, b end
  return true, 1, 1, 1
end

-------------------------------------------------------------
-- 1d. Each kind's icon, glow color, pulse and shadow
--
-- Saved beside the rest in profile.minimap, each only once the player sets
-- it; unset, a kind reads what every kind read before, so nobody's icon
-- changes and a version that knows none of these keys reads the profile
-- as it always did.
--
--   iconHere, iconAlts, iconNone   the kind's icon: "same" (Same as New
--       mail: the style, `icon`, which is New mail's); a style's id; "art:"
--       and an ARTS id (that art in the style's place). Unset, the kind's
--       `fresh` icon (Mail on other characters "art:group", Nothing waiting
--       "over:snooze", below; Mail waiting here none, so Same as New mail);
--       but a profile carried from 2.0 (When to show saved, as the looks
--       read it: Looks.Carried) reads Same as New mail unset, the one icon
--       2.0 drew, so nobody's icon changes on the update. Same as New mail
--       is saved as "same" only where unset would read another. One a kind
--       may not wear, or that is no longer registered, reads as the style;
--       "art:flagdown" and "art:flatletter", saved for Nothing waiting
--       before those two were styles, read as the styles; "over:group" (With
--       two figures behind, until 2.1's Options > Minimap rework) reads as
--       the Group art. Nothing is rewritten until the player picks again.
--   snoozeNone   Nothing waiting's snooze mark (OVERLAYS.snooze) over
--       whatever icon it wears: true or false. Unset, on where `iconNone`
--       reads "over:snooze" (the icon that was Same as New mail With a
--       snooze mark until the rework, and a new profile's), else off. So an
--       older build reads the closest: the mark on Same as New mail is
--       saved as "over:snooze" alone; on another icon, as that icon and
--       snoozeNone true (the older build shows the icon without the mark).
--   glowColorNew/Here (+ glowHexNew/Here for Custom), pulseNew/Here   the
--       glow of a kind that can glow; unset, Glow color's and Pulse's.
--   shadowNew/Here/Alts/None   true or false; unset, Shadow's.
--
-- Where the snooze mark cannot be drawn (on the game's own envelope, or
-- inside EllesmereUI's ring or header art, which crop and size the icon)
-- the kind wears its icon without it, and keeps the tick for the next time
-- it can.
-------------------------------------------------------------
Kinds.KEY = {
  new  = { glow = "glowColorNew", hex = "glowHexNew", pulse = "pulseNew", shadow = "shadowNew" },
  here = { icon = "iconHere", glow = "glowColorHere", hex = "glowHexHere", pulse = "pulseHere", shadow = "shadowHere" },
  alts = { icon = "iconAlts", shadow = "shadowAlts", fresh = "art:group" },
  none = { icon = "iconNone", shadow = "shadowNone", fresh = "over:snooze", snooze = "snoozeNone" },
}
Kinds.SNOOZE = "over:snooze"
-- Every value a kind's icon can be saved as, read by a lookup: a paint
-- parses no string. ("over:snooze" is none of them: Same as New mail, with
-- the mark, Kinds.Snooze.)
Kinds.VALUE = {}
for id, spec in pairs(ICONS) do Kinds.VALUE[id] = { form = "style", id = id, spec = spec } end
-- Retail envelope where it is not offered: Game's own, the same art there
-- (ICON_SUCCESSORS, for New mail's).
Kinds.VALUE.retailenvelope = Kinds.VALUE.retailenvelope or Kinds.VALUE.blizzard
for id, ov in pairs(Kinds.OVERLAYS) do
  ov.id = id
  ov.boxes = {}
end
for id, art in pairs(Kinds.ARTS) do
  art.id = id
  Kinds.VALUE["art:" .. id] = { form = "art", id = id, spec = art }
end
-- Nothing waiting's two arts that became styles, read as the styles there
-- (`only`), as nothing else could save them.
for _, id in ipairs({ "flagdown", "flatletter" }) do
  Kinds.VALUE["art:" .. id] = { form = "style", id = id, spec = ICONS[id], only = { none = true } }
end
-- With two figures behind, gone: the Group art in its place.
Kinds.VALUE["over:group"] = Kinds.VALUE["art:group"]

-- prefs, kind -> the icon value saved, or unset the kind's `fresh` one
-- (none on a profile carried from 2.0).
function Kinds.Saved(prefs, kind)
  local key = Kinds.KEY[kind]
  if not (key and key.icon) then return nil end
  local saved = prefs[key.icon]
  if saved == nil and key.fresh and not Looks.SHOW[prefs.show] then saved = key.fresh end
  return saved
end

-- prefs, kind -> the value read (Kinds.VALUE's entry), or nil for "Same as
-- New mail".
function Kinds.Value(prefs, kind)
  local v = Kinds.VALUE[Kinds.Saved(prefs, kind)]
  if not v then return nil end
  if v.only and not v.only[kind] then return nil end
  if v.form == "art" and not v.spec.kinds[kind] then return nil end
  return v
end

-- prefs, kind -> whether the kind wears the snooze mark, as saved (above).
function Kinds.Snooze(prefs, kind)
  local key = Kinds.KEY[kind]
  if not (key and key.snooze) then return false end
  local on = prefs[key.snooze]
  if on ~= nil then return on == true end
  return Kinds.Saved(prefs, kind) == Kinds.SNOOZE
end

-- Where the icon is drawn: "own" (Postbox's button), "eui" (EllesmereUI's,
-- in their own look), "frame" (theirs inside their Classic WoW UI ring, or
-- stretched over their WoW Forever header art: the icon is cropped or
-- sized by them). Set by the painters as they paint; the options read it.
Kinds.host = "own"

-- spec (the art a layer would go on), host -> nil where a layer can be
-- drawn, else the reason's locale key.
function Kinds.NoLayer(spec, host)
  if spec.atlas then return "OPT_MINIMAP_WHY_ENVELOPE" end
  if host == "frame" then return "OPT_MINIMAP_WHY_RING" end
  return nil
end

-- The layer `kind` wears over `spec` on `host` (its snooze mark), or nil.
function Kinds.Over(prefs, kind, spec, host)
  if not Kinds.Snooze(prefs, kind) or Kinds.NoLayer(spec, host) then return nil end
  return Kinds.OVERLAYS.snooze
end

-- prefs, kind, host -> spec (the art drawn as the main texture), ov (the
-- layer, or nil: only a kind with an icon of its own, or wearing the
-- snooze mark, can have one).
function Kinds.Resolve(prefs, kind, host)
  local v = Kinds.Value(prefs, kind)
  local spec = v and v.spec or ICONS[IconId(prefs.icon)]
  if v == nil and not Kinds.Snooze(prefs, kind) then return spec, nil end
  return spec, Kinds.Over(prefs, kind, spec, host)
end

-- The visible box of `spec` drawn with the layer `ov` (the two as one, by
-- the registry's fractions; never read back from the game): the nearer
-- edge of either, each side. Worked out once per pair and kept, so a paint
-- compares the same table (PaintMark).
function Kinds.Box(spec, ov)
  if not ov then return spec.box end
  local box = ov.boxes[spec]
  if box then return box end
  local s, b, o = ov.scale, spec.box, ov.box
  local cx, cy = 0.5 + ov.dx, 0.5 - ov.dy
  box = {
    l = math.min(o.l, cx - s / 2 + s * b.l), r = math.min(o.r, 1 - (cx + s / 2) + s * b.r),
    t = math.min(o.t, cy - s / 2 + s * b.t), b = math.min(o.b, 1 - (cy + s / 2) + s * b.b),
  }
  ov.boxes[spec] = box
  return box
end

-- The glow of `kind`: its own Glow color where it has one, else Glow
-- color's (GlowColorMode). Custom reads its own saved color.
function Kinds.GlowMode(prefs, kind)
  local key = Kinds.KEY[kind]
  local mode = key and key.glow and prefs[key.glow]
  if mode == "custom" then
    if CustomRGB(key.hex, prefs) then return mode, true end
  elseif GLOW_COLORS[mode] then
    return mode, true
  end
  return GlowColorMode(prefs), false
end

function Kinds.GlowRGB(prefs, kind, mode)
  local own
  if mode == nil then mode, own = Kinds.GlowMode(prefs, kind) end
  if mode == "custom" then
    local key = Kinds.KEY[kind]
    local r, g, b
    if own or (key and key.hex and prefs[key.glow] == "custom") then r, g, b = CustomRGB(key.hex, prefs) end
    if not r then r, g, b = CustomRGB("glowHex", prefs) end
    if r then return r, g, b end
    mode = GlowColorMode(prefs)
  end
  return ListRGB(mode, DEFAULTS.glowColor)
end

-- Pulse of `kind`: its own where it has one (read as Pulse is), else
-- Pulse's.
function Kinds.Pulse(prefs, kind)
  local key = Kinds.KEY[kind]
  local level = key and key.pulse and prefs[key.pulse]
  if level == nil then return Looks.Pulse(prefs) end
  if level == false or level == "off" then return "off" end
  if MB.PULSE_SPEC[level] then return level end
  return Looks.Pulse(prefs)
end

-- Shadow of `kind`: its own where it has one, else Shadow's.
function Kinds.Shadow(prefs, kind)
  local key = Kinds.KEY[kind]
  local on = key and prefs[key.shadow]
  if on == nil then return prefs.shadow == true end
  return on == true
end

-- A set of textures one look is drawn on: `main` (the style or the art),
-- `under` and `over` (a layer behind or in front, made on `holder` the
-- first time one is worn), at `sub` (main's sublevel; the layers one
-- below and two above). Painted by Kinds.Paint.
function Kinds.Set(holder, main, sub)
  return { holder = holder, main = main, sub = sub or 0, under = false, over = false, mw = false, mh = false }
end

-- The layer texture `front` of `set`, made once.
function Kinds.Layer(set, front)
  local field = front and "over" or "under"
  local tex = set[field]
  if not tex then
    tex = set.holder:CreateTexture(nil, "ARTWORK", nil, set.sub + (front and 2 or -1))
    tex:Hide()
    set[field] = tex
  end
  return tex
end

-- One look on `set`: `spec`'s art (and `ov`'s layer) in a rect `w` x `h`
-- (the icon's whole rect: the style is drawn at the layer's share of it),
-- centred on `set`'s holder, gray and tinted, the layers at `alpha` (the
-- main texture's alpha is the caller's: EllesmereUI's icon waits at 0 under
-- a motion). `fixed`: the main texture is not ours to move (EllesmereUI's
-- icon, or the copy that stands for it), so the layer is placed round it
-- instead. Points are set only when they move: the art with no layer keeps
-- the one point it was made with.
function Kinds.Paint(set, spec, ov, w, h, gray, r, g, b, alpha, fixed)
  local main = set.main
  -- A texture of ours going from an atlas to a file has the atlas's crop
  -- put back first: SetTexture keeps the coordinates SetAtlas set (the
  -- options' faces, list pictures, chips and tiles are reused across kinds
  -- and styles, and so is the map's own after a style change). An atlas
  -- sets its own; nothing here crops a file. Only on that switch, and
  -- never on EllesmereUI's own icon (`fixed`), whose crop is theirs.
  local src = spec.atlas and "atlas" or "file"
  if not fixed then
    if main.__pbSrc == "atlas" and src == "file" then main:SetTexCoord(0, 1, 0, 1) end
    main.__pbSrc = src
  end
  if spec.atlas then main:SetAtlas(spec.atlas) else main:SetTexture(spec.texture) end
  local s = ov and ov.scale or 1
  main:SetSize(w * s, h * s)
  -- Kept: a twin left as painted takes its size back (Motion.Play).
  set.mw, set.mh = w * s, h * s
  main:SetDesaturated(gray)
  main:SetVertexColor(r, g, b)
  local mx, my = 0, 0
  if ov and not fixed then mx, my = ov.dx * w, ov.dy * w end
  if not fixed and ((main.__pbOx or 0) ~= mx or (main.__pbOy or 0) ~= my) then
    main.__pbOx, main.__pbOy = mx, my
    main:ClearAllPoints()
    main:SetPoint("CENTER", set.holder, "CENTER", mx, my)
  end
  local want = ov and Kinds.Layer(set, ov.front)
  if set.under and set.under ~= want then set.under:Hide() end
  if set.over and set.over ~= want then set.over:Hide() end
  if not want then return end
  want:SetTexture(ov.file)
  want:SetSize(w, h)
  want:SetDesaturated(gray)
  want:SetVertexColor(r, g, b)
  want:SetAlpha(alpha)
  local lx, ly, rel = 0, 0, set.holder
  if fixed then lx, ly, rel = -ov.dx * w, -ov.dy * w, main end
  if want.__pbRel ~= rel or want.__pbOx ~= lx or want.__pbOy ~= ly then
    want.__pbRel, want.__pbOx, want.__pbOy = rel, lx, ly
    want:ClearAllPoints()
    want:SetPoint("CENTER", rel, "CENTER", lx, ly)
  end
  want:Show()
end

-- The main texture of `set` and its layers at one alpha.
function Kinds.Alpha(set, alpha)
  set.main:SetAlpha(alpha)
  if set.under then set.under:SetAlpha(alpha) end
  if set.over then set.over:SetAlpha(alpha) end
end

-- Every texture of `set` hidden (a twin at rest).
function Kinds.Hide(set)
  set.main:Hide()
  if set.under then set.under:Hide() end
  if set.over then set.over:Hide() end
end

-- Mail Memory's own switch: off, nothing it recorded is offered anywhere.
local function MemoryOn()
  local UI = ns.MailboxUI
  if not (UI and type(UI.GetOption) == "function") then return false end
  return UI.GetOption("mailMemory") and true or false
end

-- `holder`, `anchor`, `side`: where the count was last painted (PaintCount's
-- holder, the icon it stands on, the icon's side), set by ApplyLook and
-- ApplyEuiSkin and dropped as each Refresh begins: a change of the number
-- alone repaints only the number there (Reevaluate).
-- s33 mmcount. The unread flag held up through a moment's drop away from a
-- mailbox (Reevaluate): `on` while held, `armed` while its one check waits.
MB._hold = { on = false, armed = false, checked = false }

-- (Section 1b's fields; see Evaluate.) `fresh`: a reading of its own, made
-- where the icon's look must be asked afresh without moving the one the
-- painters read (EnsureEuiOverlay's OnShow).
-- `more`: the count is a floor, more mail having come than it can hold
-- (Evaluate): the icon's number wears a "+" then, as the tooltip's does;
-- "?" where it may be out of date (s42 R02), which it wears instead.
local view = { lit = false, shown = false, mine = 0, all = 0, count = 0, more = false, alert = false, look = 0,
  row = "none", new = false, quiet = false,
  full = false, bright = false, glow = false, small = false, holder = nil, anchor = nil, side = nil }
MB._fresh = { lit = false, shown = false, mine = 0, all = 0, count = 0, more = false, alert = false, look = 0,
  row = "none", new = false, quiet = false,
  full = false, bright = false, glow = false, small = false }

-- Warn about (General, Alerts): which mail the marker warns of, by the
-- rule the chat line at login follows too (MailMemory.lua, MM.Warns). The
-- marker itself is switched by its Shape alone (MarkerOn).
local function WarnMode()
  local UI = ns.MailboxUI
  return UI and type(UI.GetMemoryWarn) == "function" and UI.GetMemoryWarn() or "any"
end

-- `v`: the table to fill, `view` unless given (MB._fresh).
local function Evaluate(v)
  v = v or view
  local prefs = Settings()
  local countMode = CountMode(prefs)
  local marking = MarkerOn(prefs)
  local warnMode = marking and WarnMode() or "off"
  local memory = MemoryOn()
  local Memory = ns.MailMemory
  -- `alts`: another character has mail waiting; `unnamed`: mail came to
  -- this one that nothing named (MailMemory's Status, `uncounted`), waiting
  -- all the same, though no number can say it.
  local mine, all, warn, alts, unnamed = 0, 0, false, false, false
  -- `boxMine`, `boxAll`: the number the icon wears, the whole box (the
  -- tally's `count`: `collect` and the Done mail kept), the number Mail
  -- Memory's own window says for a box. `mine` and `all` stay the mail
  -- waiting, which alone decides the kinds.
  local boxMine, boxAll = 0, 0
  -- `altMore`: another character not hidden had mail come uncounted, which
  -- the tooltip's Characters list says as "N+" or "new" (st.uncounted):
  -- since s41 also one left with auctions running on (MailMemory's
  -- EndedAway), so the icon's All characters number never reads exact
  -- beside a list that says "28+".
  local altMore, here, hereBox = false, nil, nil
  -- `altSum`: the other characters' mail to collect and sales on their
  -- way, not hidden (a sale landing moves one into the other, so it holds
  -- still): what a quiet watches for a rise (MailMemory, MM.QuietAll).
  local altSum = 0
  if memory and Memory and type(Memory.Characters) == "function" then
    local list = Memory.Characters()
    local warns = Memory.Warns
    -- At a mailbox this character's mail is this visit's look, as the
    -- tooltip reads it (MailMemory.LiveCount: its mail waiting, then its
    -- whole box); nil away from one.
    if type(Memory.LiveCount) == "function" then here, hereBox = Memory.LiveCount() end
    for i = 1, #list do
      local st = list[i]
      if not st.hidden then
        -- The tally's mail to collect (MailMemory's Status, `collect`): the
        -- mail waiting in its record (unread, or still holding gold, items
        -- or a C.O.D.), the mail the server held past what the visit
        -- listed, and the mail noted since. Never its Done mail.
        local n = tonumber(st.collect) or 0
        local b = tonumber(st.count) or 0
        -- A "+" that is only a sale in parts on its way (MailMemory's
        -- Status, `partsOnly`) is no mail come: it marks the number, and
        -- decides no kind.
        local came = st.uncounted and not st.partsOnly
        if st.me then
          if here then n, b = here, hereBox or here elseif came then unnamed = true end
          mine, boxMine = n, b
        else
          if n > 0 or came then alts = true end
          if st.uncounted then altMore = true end
          altSum = altSum + n + (tonumber(st.onWay) or 0)
        end
        all, boxAll = all + n, boxAll + b
        if not warn and warns and warns(st, warnMode) then warn = true end
      end
    end
  end
  local lit = MailWaiting()
  -- Held up through a moment's drop (MB._hold, Reevaluate).
  if not lit and MB._hold.on then lit = true end
  -- New mail: the flag, unless Mail Memory says nothing has come since the
  -- mailbox was last opened (none at a mailbox). Where it cannot say --
  -- Mail Memory off, or no visit recorded yet -- the flag alone.
  -- (s44: `sales`, the flag is up for the sales on their way alone, which
  -- the game raises it for an hour before their gold: no mail waiting.)
  local since, sales = nil, false
  if memory and Memory and type(Memory.NewSinceVisit) == "function" then since, sales = Memory.NewSinceVisit() end
  local new = lit and since ~= false
  -- Quieted (MailMemory, MM.Quiet; s43 f176, from any kind): asked on every
  -- reading, so the quiet sees the other characters' mail rise or fall.
  local quiet = false
  if memory and Memory and type(Memory.QuietAll) == "function" then quiet = Memory.QuietAll(altSum) and true or false end
  -- The first kind in the list that is true and not Hidden decides; one on
  -- Hidden passes to the next, and where none is left, Nothing waiting's
  -- look. Without Mail Memory, only New mail can be told.
  local row = "none"
  if new and Looks.Level(prefs, "new") > 0 then
    row = "new"
  elseif memory and ((lit and not sales) or mine > 0 or unnamed) and Looks.Level(prefs, "here") > 0 then
    row = "here"
  elseif alts and Looks.Level(prefs, "alts") > 0 then
    row = "alts"
  end
  -- Quieted, no mail decides: the icon takes Nothing waiting's look, with
  -- no number (CountShown), until more mail comes. A quiet where nothing
  -- would show above Nothing waiting has nothing to pass, and is not one.
  if row == "none" then quiet = false end
  if quiet then row, new = "none", false end
  -- Its look as its parts (Looks.Parts): a look saved before 2.1's rework
  -- reads as it always did.
  local shown, small, dim, glow = Looks.Drawn(prefs, row)
  -- The marker keeps the icon on the map at full size, so it stands
  -- exactly where its Anchor and Offset put it: a Hidden kind shows Dimmed
  -- (as before), a small one full size (Small was Dimmed then, as before).
  local alert = warn and marking
  if alert then
    if not shown then
      shown, small, dim, glow = true, false, true, false
    elseif small then
      small = false
    end
  end
  v.lit, v.mine, v.all, v.alert, v.row = lit, mine, all, alert and true or false, row
  v.look = Looks.Code(shown, small, dim, glow)
  v.new, v.quiet = new and true or false, quiet
  v.full = shown and not small
  v.bright = shown and not dim
  v.glow = shown and glow
  v.small = shown and small
  v.shown = shown
  -- The number only on a picture about the mail it counts (MB.CountFits):
  -- elsewhere none, and no "+" either.
  local fits = MB.CountFits(countMode, row)
  v.count = fits and ((countMode == "me" and boxMine) or (countMode == "all" and boxAll)) or 0
  -- The count is a floor where the tooltip's is: this character's by the
  -- one tally the tooltip's Waiting reads (MailMemory.Tally's `more`, false
  -- at a mailbox, where the look holds what came), and in All characters
  -- also another's that came uncounted, as the tooltip's Characters list
  -- says it. Asked only while the icon wears a count at all.
  -- s42 R02: or "?" where this character's number may be out of date (the
  -- tally's `more` so, MailMemory's MM.Stale): it wins over a "+", and in
  -- All characters the sum wears it when this character's part does. (s42
  -- T03: the tally gives no "?" while an arrival is announced.)
  local more = false
  if fits and memory and Memory then
    if not here and type(Memory.Tally) == "function" then more = Memory.Tally().more or false end
    if countMode == "all" and altMore and more ~= "?" then more = true end
  end
  v.more = more
  -- s33 mmcount. A sale on its way joins this character's mail or another's
  -- when its gold lands: while the icon wears a count, or a landing could
  -- hand the look to another kind (any but New mail, which a landing
  -- cannot take over from), Mail Memory arms its one timer for the next
  -- landing (MailMemory.ArmLanding; nothing when none is on its way or one
  -- is armed already).
  if memory and Memory and type(Memory.ArmLanding) == "function"
    and ((v.full and countMode ~= "off") or row ~= "new") then
    Memory.ArmLanding()
  end
  return v
end

-- The count, drawn as the Mail tab draws an item's stack count (CollectTab,
-- RV.PaintCount): the game's number font, outlined, white, at the icon's
-- bottom-right corner, a hair out past it. Its size follows the icon's --
-- 10 at the default 20 px, as on a mail row's icon -- and so does the hair.
-- Hidden at zero. Always the number itself, whole: never a short form; a
-- "+" after it only where more came than it can hold (below). One or two
-- digits are drawn so. Three or more are drawn a
-- step smaller (one unit, 9 at 20 px), where they fit: no wider than the
-- icon's side, or than the ruler "99+" where that is wider (a width only,
-- never shown; it is what three digits were always given). Every number
-- with as many digits is drawn at one size, so a count does not change
-- size as mail comes in (111 and 888 alike): the widest number of that many
-- digits in this font (its widest digit, repeated) steps down a unit at a
-- time until it fits or the font is at its floor, and that step is the one
-- for every number of its length, drawn whole there. The step is measured
-- once per digit count, icon size and Count size, in the font string's own
-- font, and kept on it (CountStep); a new number makes only its text, and
-- sets the font only when the step moves.
-- Count size (Options > Minimap, under Count on icon) moves the whole rule:
-- `off` units from the size the icon gives the count (Small a size less,
-- Normal as above, Large two more), before the floors, which stay. A wide
-- number steps down from there by the same rule at every size.
-- A floor (`more`: mail came that nothing could count, as the tooltip's
-- "N+" says) wears a "+" after the number, and the "+" is one more
-- character in the rule: "+" alone and "1+" to "9+" at the size of one or
-- two digits, "12+" and longer measured as above, the widest number of
-- that many digits with its "+" (kept apart from the plain lengths in
-- fs.__pbMoreSteps), so "242+" and "888+" are drawn at one size. With
-- nothing counted it is the "+" alone, where the lists say "new".
local function CountFontSize(size, step, off)
  local floor = (step <= 0 and 9) or (step == 1 and 8) or 7
  return math.max(floor, math.floor(size * 0.4 + 2.5) + (off or 0) - step)
end

-- The choices, saved by id; each one's offset. Unset or unknown reads as
-- Normal, the size there always was, so a profile that never chose (or a
-- reset one) draws the count as before.
MB.COUNT_SIZES = { "small", "normal", "large" }
MB.COUNT_SIZE_OFF = { small = -1, normal = 0, large = 2 }

local COUNT_RULER = "99+"

-- fs, size, step -> the count's font at that step, set only when it moves.
local function CountFont(fs, size, step)
  if fs.__pbStep == step then return end
  fs.__pbStep = step
  local T = ns.Theme
  local object = T and T.FontObject and T.FontObject("numberSmall")
  local path = object and object:GetFont()
  fs:SetFont(path or STANDARD_TEXT_FONT, CountFontSize(size, step, fs.__pbOff), "OUTLINE")
end

-- fs, size, off, digits -> the step every number of `digits` digits (three
-- or more) is drawn at, measured the first time that length is shown at
-- this size and Count size and kept in fs.__pbSteps (emptied with the rest
-- when the size or Count size moves). Its widest digit is found once in the
-- step-one font and kept as fs.__pbWide; the widest number of a length is
-- that digit repeated, made once per length here and never on a paint.
-- `more`: the mark after the number ("+", or s42 R02's "?"), measured with
-- it and kept apart by mark, so a mark wider in some font still fits.
local COUNT_DIGITS = { "0", "1", "2", "3", "4", "5", "6", "7", "8", "9" }
local function CountStep(fs, size, off, digits, more)
  local steps = (more == "?" and fs.__pbAskSteps) or (more and fs.__pbMoreSteps) or fs.__pbSteps
  local step = steps[digits]
  if step then return step end
  step = 1
  CountFont(fs, size, step)
  -- The ruler's width, measured once in this font and size.
  local room = fs.__pbRoom
  if not room then
    fs:SetText(COUNT_RULER)
    room = math.max(size, fs:GetStringWidth() or 0)
    fs.__pbRoom = room
  end
  local wide = fs.__pbWide
  if not wide then
    local best = -1
    for i = 1, #COUNT_DIGITS do
      fs:SetText(COUNT_DIGITS[i])
      local w = fs:GetStringWidth() or 0
      if w > best then best, wide = w, COUNT_DIGITS[i] end
    end
    fs.__pbWide = wide
  end
  fs:SetText(more and (string.rep(wide, digits) .. more) or string.rep(wide, digits))
  while (fs:GetStringWidth() or 0) > room and CountFontSize(size, step + 1, off) < CountFontSize(size, step, off) do
    step = step + 1
    CountFont(fs, size, step)
  end
  steps[digits] = step
  return step
end

-- holder: the frame the count is drawn on; anchor: the icon texture; size:
-- the icon's side; more: the count is a floor (view.more), a "+" after it;
-- "?" (s42 R02): it may be out of date, a "?" after it, by the same rule.
local function PaintCount(holder, anchor, size, n, more)
  local fs = holder.__pbCount
  more = (more == "?" and "?") or (more == true and "+") or false
  if (not n or n <= 0) and not more then
    if fs then fs:Hide() end
    return
  end
  n = n or 0
  if not fs then
    fs = holder:CreateFontString(nil, "OVERLAY")
    fs:SetDrawLayer("OVERLAY", 7)
    fs:SetJustifyH("RIGHT")
    fs:SetWordWrap(false)
    fs.__pbSteps, fs.__pbMoreSteps, fs.__pbAskSteps = {}, {}, {}
    holder.__pbCount = fs
  end
  local off = MB.COUNT_SIZE_OFF[Settings().countSize] or 0
  if fs.__pbSize ~= size or fs.__pbAnchor ~= anchor or fs.__pbOff ~= off then
    fs.__pbSize, fs.__pbAnchor, fs.__pbOff = size, anchor, off
    -- Measured again, in the font of the new size.
    fs.__pbN, fs.__pbStep, fs.__pbRoom, fs.__pbWide = nil, nil, nil, nil
    local steps = fs.__pbSteps
    for k in pairs(steps) do steps[k] = nil end
    steps = fs.__pbMoreSteps
    for k in pairs(steps) do steps[k] = nil end
    steps = fs.__pbAskSteps
    for k in pairs(steps) do steps[k] = nil end
    fs:SetTextColor(1, 1, 1, 1)
    fs:ClearAllPoints()
    fs:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT",
      math.floor(size * 0.1 + 0.5), -math.floor(size * 0.05 + 0.5))
  end
  if fs.__pbN ~= n or fs.__pbMore ~= more then
    fs.__pbN, fs.__pbMore = n, more
    if not more then
      local text = string.format("%d", n)
      -- One step for every number of a length: 100-999 never differ.
      CountFont(fs, size, n >= 100 and CountStep(fs, size, off, #text) or 0)
      fs:SetText(text)
    elseif n <= 0 then
      -- Nothing counted, mail come all the same: the "+" alone (the lists'
      -- "new"), at the size of one digit.
      CountFont(fs, size, 0)
      fs:SetText(more)
    else
      -- The "+" (or "?") is one more character: 10 and up take three or more.
      local text = string.format(more == "?" and "%d?" or "%d+", n)
      CountFont(fs, size, n >= 10 and CountStep(fs, size, off, #text - 1, more) or 0)
      fs:SetText(text)
    end
  end
  fs:Show()
end

-- The icon shown Dimmed (or Small) rests: its art in grey, a step back in
-- alpha, and no glow. State rises in colour and alpha together, so the
-- moment it is Lit is the moment it comes forward, glow or no glow.
local REST_ALPHA = 0.65
-- The options' preview draws the resting icon by the same number.
MB.REST_ALPHA = REST_ALPHA

-- Small: the art at 0.6 of the icon's side, in whole
-- units (12 of 20; 10 of EllesmereUI's 16), grey at 0.7, with the shadow
-- art at 0.45 under it, the soft dark ground that holds it on snow. Pointed
-- at, it lifts to 0.8 (16 of 20) at 0.95; the hover light is the icon's own.
MB.REST_SCALE, MB.REST_SMALL_ALPHA, MB.REST_SHADOW_ALPHA = 0.6, 0.7, 0.45
MB.LIFT_SCALE, MB.LIFT_ALPHA = 0.8, 0.95

-- The share `share` of a side `side` drawn in whole units, as a scale.
function MB.RestScale(side, share)
  if not side or side <= 0 then return share end
  return math.max(1, math.floor(side * share + 0.5)) / side
end

-- At rest: on the map, Dimmed or Small.
local function Resting()
  return view.shown and not view.bright
end

-- Whether the glow is lit, in Glow color (GlowRGB): the Glowing look, and
-- only that -- never for the marker, which says why by itself.
local function Glowing()
  return view.glow
end

-- The number the icon wears now: at full size only (none small). Small
-- drawn full size (on EllesmereUI's button where their passes size the
-- icon: EuiRestsSmall, `view.bigSmall`, set by its painter) has the room
-- and wears it too. None while the icon is quieted (Alt-click,
-- view.quiet): the snoozed icon wears no number until more mail comes or
-- the quiet is ended; the tooltip still counts.
local function CountShown()
  return (view.full or view.bigSmall) and not view.quiet and view.count or 0
end

-- Whether that number wears a "+" (view.more, Evaluate), or "?" (s42 R02:
-- the mark itself then): where it is worn at all, so never on the quieted
-- icon. On MB, a chunk-level local fewer.
function MB._CountMore()
  local more = view.more
  return (view.full or view.bigSmall) and not view.quiet and (more == true or more == "?") and more or false
end

-- The grow (f88's Soft) and its calm order (2.1): with mail the small icon
-- grows to full size in 0.9 s, eased in and out, its color warming in
-- 0.15 s behind it over 0.75 s; then a rest (REST, 0.25 s), and only then
-- the glow comes up (0.7 s), its pulse starting from full, where the glow
-- then stands. Back, the glow eases out first (0.45 s) from wherever its
-- pulse has it, never from full, and the icon follows: its color goes
-- 0.25 s later (LEAVE) over 0.7 s, and its size in 1.35 s, eased, so it
-- has barely begun to move by then. (The shrink starts with the glow,
-- slowly, where the color waits on a hold: an Alpha held in an earlier
-- order of its group is the house's proven pattern, but a Scale held so
-- may stay applied under the next one, which nothing headless can tell.)
-- One kind taking over from another at the same size cross-fades in 0.2 s
-- in the same order, where the icon's own look differs; on the same look
-- the icon stands and only the glow moves (Motion.Faded). Two different
-- icons (another art, or a layer worn or not) are never drawn together:
-- the old one fades out and dips a little, the spot is bare for a breath,
-- and the new one fades in as it settles (f171, "Fade through": OUT, GAP,
-- IN, DIP); in a grow or a shrink that swap stands in the middle of the
-- size's move. Its dark ground (the shadow) leaves and comes with it.
-- Pointed at, the small icon lifts in 0.2 s and
-- settles back the same. Animation groups on Postbox's own regions only,
-- built once per host, played only for the moment a look changes: nothing
-- runs in Lua while one plays, and nothing at all at rest.
--
-- The arrival's swell (Motion.Swell, MB.SWELL), part of New mail's look:
-- when mail arrives and the icon then shows New mail with its glow on and
-- its Pulse not Off, the glow comes up with a halo of its own light
-- swelling out behind it, once, and the pulse waits for the halo to fade.
-- Over a glow already breathing (more mail while New mail shows) the halo
-- swells on top and the pulse goes on under it. Never for any other change
-- (MB.NotifyArrival, Motion.Take).
--
-- A motion (`mv`) is a frame that is scaled (`frame`: our art holder, or
-- the stand-in on EllesmereUI's button), the art in its new look
-- (`icon`), its old look over it fading out (`twin`), the glow and its
-- pulse, and the arrival's halo (`halo`, `swell`: Motion.Halo). The look
-- it ends on is painted first, static, by the caller; the groups then run
-- from the old look to it, so a group stopped part way leaves the new look
-- standing. `done` runs once every group is over (the halo's is its own).

-- The arrival's swell, its numbers in one place: a halo of the glow's own
-- art and color, behind it, `from` to `to` times the glow's size as it
-- runs (about the glow's own size when brightest); it comes up with the
-- glow, over the glow's 0.7 s (Motion.GLOW_IN), from nothing to `peak`,
-- then fades over `fall` seconds as it keeps spreading. Once. (Flash on
-- new mail, which it replaces, swelled twice, to 0.8 and to 1.56 times
-- the glow, over 3.6 s.)
MB.SWELL = { peak = 0.55, from = 0.85, to = 1.28, fall = 1.1 }

local Motion = {}
do
  local GROW, SHRINK, LIFT = 0.9, 1.1, 0.2
  local IN_HOLD, IN_FADE, OUT_FADE = 0.15, 0.75, 0.7
  local GLOW_IN, GLOW_OUT = 0.7, 0.45
  -- The calm order: the rest between the icon's change and its glow
  -- coming up, and how far the icon trails the glow easing out.
  local REST, LEAVE = 0.25, 0.25
  -- A glow left part way (its pulse set to another pace, or its fade cut
  -- short), eased back to full before its pulse starts again.
  local SETTLE = 0.3
  -- An ordered hold of no length.
  local NO_HOLD = 0.01

  -- The crossfade between two looks of one size (a kind of mail taking
  -- over from another, section 1d): the old look over the new, fading out
  -- as the new fades in, with no hold. One constant.
  local CROSS = 0.2
  Motion.CROSS, Motion.NO_HOLD, Motion.GLOW_IN = CROSS, NO_HOLD, GLOW_IN

  -- The hand-over between two different icons (f171 N04, "Fade through"):
  -- the old one fades out over OUT (IN_OUT) as it dips to DIP of its size,
  -- nothing is drawn for GAP, and the new one fades in over IN (OUT) as it
  -- settles from DIP back to full. Where the size moves too, it keeps its
  -- own Scale (no dip) and the bare beat stands at the middle of the move.
  -- Below SEEN (1/255) an icon counts as gone.
  local OUT, GAP, IN, DIP, SEEN = 0.15, 0.02, 0.30, 0.92, 1 / 255
  Motion.OUT, Motion.GAP, Motion.IN, Motion.DIP = OUT, GAP, IN, DIP

  -- One arrival, one swell: one inside REPEAT seconds of the last is the
  -- same mail's echo (MB.NotifyArrival). `wantAt`: an arrival waiting for
  -- the icon to show it (Motion.Take); `lastAt`: the last swell played.
  Motion.REPEAT = 20
  Motion.wantAt, Motion.lastAt = nil, nil

  local function Now()
    return type(GetTime) == "function" and GetTime() or nil
  end

  -- The client's IN_OUT as modelled here, a quadratic each half: near
  -- enough to read where a fade or a pulse stands (Motion.GlowNow).
  function Motion.Ease(x)
    if x <= 0 then return 0 end
    if x >= 1 then return 1 end
    if x < 0.5 then return 2 * x * x end
    x = 1 - x
    return 1 - 2 * x * x
  end

  -- The client's OUT as modelled here (a quadratic, as Ease models IN_OUT).
  function Motion.EaseOut(x)
    if x <= 0 then return 0 end
    if x >= 1 then return 1 end
    x = 1 - x
    return 1 - x * x
  end

  -- A group of two alphas in order on `region`: a hold, then the fade;
  -- `scaled`: an icon's (or its ground's), with a Scale beside the fade
  -- (the hand-over's dip; 1 to 1 otherwise), made once with it.
  local function Fade(region, mv, scaled)
    local g = region:CreateAnimationGroup()
    g.region = region
    local hold = g:CreateAnimation("Alpha")
    hold:SetOrder(1)
    local fade = g:CreateAnimation("Alpha")
    fade:SetOrder(2)
    fade:SetSmoothing("IN_OUT")
    if g.SetToFinalAlpha then g:SetToFinalAlpha(true) end
    g.hold, g.fade, g.ease, g.scale = hold, fade, "IN_OUT", false
    if scaled then
      local sc = g:CreateAnimation("Scale")
      sc:SetOrder(2)
      sc:SetSmoothing("IN_OUT")
      g.scale, sc.__pbA, sc.__pbD, sc.__pbE, sc.__pbX, sc.__pbY = sc, 1, 0, "IN_OUT", 0, 0
    end
    local function Over() Motion.Over(mv, g) end
    g:SetScript("OnFinished", Over)
    g:SetScript("OnStop", Over)
    return g
  end

  -- A group's Scale from `a` to `b` over `dur`, eased `smooth`, round the
  -- picture's centre (the region's own offset from it, as Kinds.Paint
  -- placed it: never read back). Each setter only where its value moved,
  -- so a group that never dips keeps a Scale of 1 to 1 and sets nothing.
  local function ScaleSet(sc, region, a, b, dur, smooth)
    if sc.__pbA ~= a or sc.__pbB ~= b then
      sc.__pbA, sc.__pbB = a, b
      if sc.SetScaleFrom then
        sc:SetScaleFrom(a, a)
        sc:SetScaleTo(b, b)
      elseif sc.SetFromScale then
        sc:SetFromScale(a, a)
        sc:SetToScale(b, b)
      end
    end
    if sc.__pbD ~= dur then
      sc.__pbD = dur
      sc:SetDuration(dur)
    end
    if sc.__pbE ~= smooth then
      sc.__pbE = smooth
      sc:SetSmoothing(smooth)
    end
    local x, y = -(region.__pbOx or 0), -(region.__pbOy or 0)
    if (sc.__pbX ~= x or sc.__pbY ~= y) and sc.SetOrigin then
      sc.__pbX, sc.__pbY = x, y
      sc:SetOrigin("CENTER", x, y)
    end
  end

  -- `smooth`: the fade's (IN_OUT unless given); `sFrom`, `sTo`: its Scale
  -- (1 unless given). Kept on the group (Motion.At): where it stands is
  -- worked out from this record, never read back from the client.
  local function Set(g, from, to, hold, dur, smooth, sFrom, sTo)
    hold = math.max(NO_HOLD, hold)
    smooth, sFrom, sTo = smooth or "IN_OUT", sFrom or 1, sTo or 1
    g.hold:SetFromAlpha(from)
    g.hold:SetToAlpha(from)
    g.hold:SetDuration(hold)
    g.fade:SetFromAlpha(from)
    g.fade:SetToAlpha(to)
    g.fade:SetDuration(dur)
    if g.ease ~= smooth then
      g.ease = smooth
      g.fade:SetSmoothing(smooth)
    end
    if g.scale then ScaleSet(g.scale, g.region, sFrom, sTo, dur, smooth) end
    g.rF, g.rT, g.rH, g.rD, g.sF, g.sT, g.rAt = from, to, hold, dur, sFrom, sTo, Now()
  end

  -- Where group `g` has its region at `now`, by its record (Set): alpha,
  -- scale, and whether its fade has begun (past its hold).
  function Motion.At(g, now)
    local t = now - (g.rAt or now) - (g.rH or 0)
    if t <= 0 then return g.rF or 1, g.sF or 1, false end
    local d = g.rD or 0
    local e = 1
    if t < d then e = (g.ease == "OUT") and Motion.EaseOut(t / d) or Motion.Ease(t / d) end
    return g.rF + (g.rT - g.rF) * e, g.sF + (g.sT - g.sF) * e, true
  end

  -- The glow's fade, with where and when it runs kept for Motion.GlowNow.
  local function GlowSet(mv, from, to, hold, dur)
    Set(mv.glowFade, from, to, hold, dur)
    mv.gFrom, mv.gTo, mv.gHold, mv.gDur, mv.gAt = from, to, math.max(NO_HOLD, hold), dur, Now()
  end

  -- `set`, `twins`: the texture sets the new look and the old one are drawn
  -- on (Kinds.Set): the main texture and any layer.
  function Motion.Build(frame, set, twins, glow, pulse, done)
    local icon, twin = set.main, twins.main
    local mv = { frame = frame, icon = icon, twin = twin, glow = glow, pulse = pulse, done = done,
      set = set, twins = twins, layerFades = {}, live = 0, wantPulse = false, glowOut = false,
      halo = false, swell = false, swellPulse = false, swellShow = 0, gw = 0, gh = 0,
      -- The hand-over (Play): `through` while one runs, `hk` what this
      -- change's moved ("through", "cross", "size", "none"; Motion.Ground
      -- times the ground by it), its times; `carry`: where a hand-over cut
      -- short stood (Motion.Stop, in `cv`, one table kept), `gCarry` its
      -- ground; `ground`, `gWant`: the ground's group and what it shows.
      through = false, hk = false, hL = 0, hI = 0, hD = 0, hO = 0, hDip = 1, carry = false, gCarry = false,
      cv = { a = 0, s = 1, full = 1, keep = false, under = false, over = false }, ground = false, gWant = false }
    local grow = frame:CreateAnimationGroup()
    local scale = grow:CreateAnimation("Scale")
    if scale.SetOrigin then scale:SetOrigin("CENTER", 0, 0) end
    grow.scale = scale
    local function Over() Motion.Over(mv, grow) end
    grow:SetScript("OnFinished", Over)
    grow:SetScript("OnStop", Over)
    mv.grow = grow
    mv.iconFade, mv.twinFade, mv.glowFade = Fade(icon, mv, true), Fade(twin, mv, true), Fade(glow, mv)
    mv.twinFade.twin = true
    -- The art's own pixel snapping, put back when a motion ends: a hard
    -- edge snapped while it scales steps through whole pixels.
    mv.snap = icon.IsSnappingToPixelGrid and icon:IsSnappingToPixelGrid()
    return mv
  end

  -- The arrival's halo of `mv` (BuildAlertHalo): its texture and its swell.
  function Motion.Halo(mv, halo, swell)
    mv.halo, mv.swell = halo, swell
    swell.__pbMv = mv
  end

  -- Whether a motion is running, and the glow's part of one (its fade, or
  -- its pulse waiting for the arrival's swell to fade).
  function Motion.Busy(mv) return mv ~= nil and mv.live > 0 end
  function Motion.GlowBusy(mv) return mv ~= nil and (mv.glowFade:IsPlaying() or mv.swellPulse) end

  -- The pulse started, and its clock with it (Motion.GlowNow).
  function Motion.Pulse(mv)
    mv.pAt = Now()
    mv.pulse:Play()
  end

  -- Where the glow of `mv` stands now, 0 to 1, from Postbox's own record of
  -- what it set playing (never read back from the client): a fade by its
  -- from, to, hold and length, the pulse by its pace and when it started
  -- (BOUNCE: down `d` seconds, back up `d`), each eased as Motion.Ease; at
  -- rest, its own alpha; hidden, 0. Asked only as a look changes, so a glow
  -- leaving or settling starts where it stands.
  function Motion.GlowNow(mv)
    local glow = mv.glow
    if not glow:IsShown() then return 0 end
    local now = Now()
    if now and mv.gAt and mv.glowFade:IsPlaying() then
      local t = now - mv.gAt - mv.gHold
      if t <= 0 then return mv.gFrom end
      if t >= mv.gDur then return mv.gTo end
      return mv.gFrom + (mv.gTo - mv.gFrom) * Motion.Ease(t / mv.gDur)
    end
    local pulse = mv.pulse
    if now and mv.pAt and pulse:IsPlaying() then
      local spec = MB.PULSE_SPEC[pulse.__pbLvl] or MB.PULSE_SPEC.steady
      local d = spec.d
      local t = (now - mv.pAt) % (2 * d)
      local x = (t <= d) and (t / d) or (2 - t / d)
      return 1 + (spec.to - 1) * Motion.Ease(x)
    end
    return glow:GetAlpha() or 1
  end

  -- A group of `mv` is over: the twin goes once its fade is, the glow
  -- hands on to its pulse (or goes, faded out) -- unless the arrival's
  -- swell is still fading, whose end starts it (Motion.SwellOver) -- and
  -- the last one runs `done`.
  function Motion.Over(mv, g)
    if not g.__pbLive then return end
    g.__pbLive = false
    if g.twin then g.region:Hide() end
    if g == mv.glowFade then
      if mv.glowOut then
        mv.glow:Hide()
      elseif mv.wantPulse and not mv.swellPulse and not mv.pulse:IsPlaying() then
        Motion.Pulse(mv)
      end
    end
    mv.live = mv.live - 1
    if mv.live > 0 then return end
    mv.live = 0
    if mv.snap ~= nil and mv.icon.SetSnapToPixelGrid then Motion.Snap(mv, mv.snap) end
    if mv.done then mv.done() end
  end

  -- The arrival's swell is over (finished, or stopped): a pulse that waited
  -- for it starts, from full, where the glow stands under it.
  function Motion.SwellOver(mv)
    if not mv then return end
    mv.swelling = false
    if not mv.swellPulse then return end
    mv.swellPulse = false
    if mv.wantPulse and not mv.glowFade:IsPlaying() and mv.glow:IsShown() and not mv.pulse:IsPlaying() then
      Motion.Pulse(mv)
    end
  end

  -- Pixel snapping on every texture of both sets.
  function Motion.Snap(mv, on)
    local a, b = mv.set, mv.twins
    a.main:SetSnapToPixelGrid(on)
    b.main:SetSnapToPixelGrid(on)
    if a.under then a.under:SetSnapToPixelGrid(on) end
    if a.over then a.over:SetSnapToPixelGrid(on) end
    if b.under then b.under:SetSnapToPixelGrid(on) end
    if b.over then b.over:SetSnapToPixelGrid(on) end
  end

  -- A layer's fade, made the first time the layer moves; `twin`: it hides
  -- the layer when it is over.
  local function LayerFade(mv, region, twin)
    local g = mv.layerFades[region]
    if not g then
      g = Fade(region, mv, true)
      g.twin = twin
      mv.layerFades[region] = g
    end
    return g
  end

  local function Start(mv, g)
    g.__pbLive = true
    mv.live = mv.live + 1
    g:Play()
  end

  -- One group stopped, and seen over even where the client let it go
  -- without a word.
  local function Halt(mv, g)
    if not g.__pbLive then return end
    if g:IsPlaying() then g:Stop() end
    if g.__pbLive then Motion.Over(mv, g) end
  end

  -- A hand-over cut short at `now`: where its icons stood, by the groups'
  -- records (Motion.At), into `mv.carry` (Motion.Play starts the next one
  -- from there): the new icon's alpha and scale once it had begun to come
  -- in; before that the old one's, still leaving, which keeps the twin
  -- as it is painted (`keep`, with the layers it wore); 0 where neither was
  -- drawn. And its ground's alpha (`gCarry`, Motion.Ground).
  local function Catch(mv, now)
    local g = mv.ground
    if g and g.__pbLive then mv.gCarry = (Motion.At(g, now)) end
    if not (mv.through and mv.iconFade.__pbLive) then return end
    local c = mv.cv
    local a, s, begun = Motion.At(mv.iconFade, now)
    c.keep, c.under, c.over, c.full = false, false, false, mv.iconFade.rT or 1
    if not begun then
      a, s = 0, 1
      if mv.twinFade.__pbLive then
        a, s = Motion.At(mv.twinFade, now)
        c.full = mv.twinFade.rF or 1
        local b, lf = mv.twins, mv.layerFades
        c.keep = true
        c.under = (b.under and lf[b.under] and lf[b.under].__pbLive) and true or false
        c.over = (b.over and lf[b.over] and lf[b.over].__pbLive) and true or false
      end
    end
    c.a, c.s = a, s
    mv.carry = c
  end

  -- Whether the change being painted keeps the twin as it stands (a
  -- hand-over cut short while its old icon was still leaving): the caller
  -- then leaves it unpainted.
  function Motion.Kept(mv)
    return mv ~= nil and mv.carry and mv.carry.keep or false
  end

  -- Every group of `mv` stopped where it stands; the look the caller
  -- paints next stands, and the caller decides the pulse (a glow cut short
  -- starts none of its own). The arrival's halo, once seen, fades on. A
  -- hand-over cut short is caught first (Catch).
  function Motion.Stop(mv)
    if not mv then return end
    mv.wantPulse = false
    mv.carry, mv.gCarry = false, false
    if mv.live <= 0 then return end
    local now = Now()
    if now then Catch(mv, now) end
    Halt(mv, mv.grow)
    Halt(mv, mv.iconFade)
    Halt(mv, mv.twinFade)
    Halt(mv, mv.glowFade)
    for _, g in pairs(mv.layerFades) do Halt(mv, g) end
    if mv.ground then Halt(mv, mv.ground) end
  end

  -- The arrival's swell stopped too (the options' stage put away).
  function Motion.Quiet(mv)
    Motion.Stop(mv)
    if mv and mv.swell and mv.swell:IsPlaying() then
      mv.swellPulse = false
      mv.swell:Stop()
    end
  end

  -- The arrival's swell on `mv`, `delay` seconds from now, in r, g, b: the
  -- halo sized as the glow is (mv.gw, mv.gh, set by the painter), unseen
  -- through the delay. One already seen plays on, never restarted (a
  -- restart would jump); one still waiting waits for this one instead.
  -- False where the host has no halo.
  function Motion.Swell(mv, delay, r, g, b)
    local halo, swell = mv.halo, mv.swell
    if not (halo and swell) then return false end
    local now = Now() or 0
    if swell:IsPlaying() then
      if now >= mv.swellShow then return true end
      swell:Stop()
    end
    local d = math.max(NO_HOLD, delay or 0)
    halo:SetSize(mv.gw, mv.gh)
    if r then halo:SetVertexColor(r, g, b) end
    halo:SetAlpha(0)
    swell.hold:SetDuration(d)
    swell.spread.grow:SetStartDelay(d)
    if swell.__pbHide then halo:Show() end
    mv.swelling, mv.swellShow = true, now + d
    swell:Play()
    swell.spread:Play()
    return true
  end

  -- Whether a kind taking over at the same size (`cross`) cross-fades the
  -- icon: only where the icon's own look moved (`look`: its art, layer,
  -- color or brightness; or its strength, `wasAlpha` to `alpha`). New mail
  -- and Mail waiting here on one art in one color differ by the glow alone:
  -- the old look fading out over the same look fading in let the map show
  -- through the icon for the 0.2 s between (two half-strength copies cover
  -- three quarters), which read as a flicker. There the icon stands and
  -- only the glow moves -- unless `mv` was cut short in a hand-over
  -- (Motion.Stop's carry), which the change then finishes.
  function Motion.Faded(cross, look, wasAlpha, alpha, mv)
    return cross and (look or (wasAlpha ~= nil and wasAlpha ~= alpha) or (mv ~= nil and mv.carry and true))
      and true or false
  end

  -- An arrival waiting for the icon to show it (Motion.wantAt), taken by
  -- the one swell that does: true once, inside REPEAT seconds of it; one
  -- older than that is let go.
  function Motion.Take()
    local at = Motion.wantAt
    if not at then return false end
    Motion.wantAt = nil
    local now = Now()
    if not now or now - at > Motion.REPEAT then return false end
    Motion.lastAt = now
    return true
  end

  -- A glow that stays lit but was left part way (its pulse set to another
  -- pace, or its fade cut short; `a0`, Motion.GlowNow before the change):
  -- eased from where it stood back to full, its pulse after. False where
  -- it stands at full, still breathes, or is not up.
  function Motion.Settle(mv, a0, pulseOn)
    if not a0 or a0 >= 0.99 or mv.pulse:IsPlaying() or not mv.glow:IsShown() then return false end
    mv.glowOut, mv.wantPulse = false, pulseOn and true or false
    mv.glow:SetAlpha(1)
    GlowSet(mv, a0, 1, NO_HOLD, SETTLE)
    Start(mv, mv.glowFade)
    return true
  end

  -- A layer of `set` that is worn now, faded from `from` to `to` (eased
  -- `smooth`, scaled `sFrom` to `sTo`: Set).
  local function FadeLayer(mv, region, twin, from, to, hold, dur, smooth, sFrom, sTo)
    if not (region and region:IsShown()) then return end
    local g = LayerFade(mv, region, twin)
    if twin then region:SetAlpha(0) end
    Set(g, from, to, hold, dur, smooth, sFrom, sTo)
    Start(mv, g)
  end

  -- The icon's dark ground (the shadow, `region`), wanted at `alpha` where
  -- `on`, as a look is painted: at once unless the change moved
  -- (`moving`: Motion.Play ran for it); then it leaves with the old icon
  -- and comes with the new one (or eases from one strength to the other
  -- through the hand-over where both wear it), from where it stood (a fade
  -- cut short: Motion.Stop's gCarry). A fade of its own still under way
  -- in a paint that changed nothing goes on.
  function Motion.Ground(mv, region, alpha, on, moving)
    local to = on and alpha or 0
    local from = mv.gCarry
    if from == false then from = (region:IsShown() and mv.gWant) or 0 end
    mv.gCarry, mv.gWant = false, to
    local g = mv.ground
    if g and g.region ~= region then
      Halt(mv, g)
      g = false
    end
    if g and g.__pbLive then
      if moving then Halt(mv, g) else return end
    end
    local hk = moving and mv.live > 0 and mv.hk
    if not hk or from == to then
      region:SetAlpha(alpha)
      region:SetShown(on)
      return
    end
    if not g then
      g = Fade(region, mv, true)
      mv.ground = g
    end
    local hold, dur, smooth, sFrom, sTo = mv.hL, mv.hD, "IN_OUT", 1, 1
    if hk == "through" then
      if to == 0 then
        dur, sTo = mv.hO, mv.hDip
      elseif from == 0 then
        hold, dur, smooth, sFrom = mv.hI, IN, "OUT", mv.hDip
      else
        dur = mv.hI + IN - mv.hL
      end
    end
    g.twin = to == 0
    region:SetAlpha(to)
    region:Show()
    Set(g, from, to, hold, dur, smooth, sFrom, sTo)
    Start(mv, g)
  end

  -- From scale `fromK` to `toK` (the frame already at `toK`); `cross`: the
  -- look changes, the twin set wearing the old one (painted by the caller,
  -- its main texture shown here, `twinGray` its gray) fading out from
  -- `twinAlpha`, the new one fading in to `iconAlpha`; `glow`: "in", "out"
  -- or nil; `pulse`: whether the pulse takes over from a glow that came in;
  -- `quick`: the crossfade (CROSS, no hold) of a look that keeps its size;
  -- `a0`: where the glow stood as the change came (Motion.GlowNow); `swell`:
  -- the arrival's, in sr, sg, sb, coming up with the glow (or, where the
  -- glow stays lit, after the icon's change and the rest); `through`: the
  -- two looks are different icons (another art or layer), handed over with
  -- nothing of both drawn at once (OUT, GAP, IN, DIP above), as is any
  -- change that comes while a hand-over is under way (Motion.Stop's carry:
  -- the leave starts where that one stood, at once).
  function Motion.Play(mv, fromK, toK, cross, twinGray, twinAlpha, iconAlpha, glow, pulse, quick, a0, swell, sr, sg, sb,
                       through)
    local carry = mv.carry
    mv.carry = false
    if carry then cross, through = true, true end
    local lift = fromK < 1 and toK < 1
    local growing = toK > fromK
    -- Leaving the glow, the icon trails it (LEAVE); `moved`: when the
    -- icon's own change is over, from now.
    local lead = (glow == "out") and LEAVE or 0
    local moved = 0
    mv.through, mv.hk, mv.hL, mv.hD = false, "none", NO_HOLD + lead, CROSS
    if (fromK ~= toK or cross) and mv.icon.SetSnapToPixelGrid then Motion.Snap(mv, false) end
    if fromK ~= toK and mv.grow.scale.SetScaleFrom then
      local r = fromK / toK
      local scale = mv.grow.scale
      local dur = lift and LIFT or (growing and GROW or SHRINK + lead)
      scale:SetScaleFrom(r, r)
      scale:SetScaleTo(1, 1)
      scale:SetDuration(dur)
      scale:SetSmoothing(lift and "OUT" or "IN_OUT")
      Start(mv, mv.grow)
      moved = dur
      mv.hk, mv.hL, mv.hD = "size", NO_HOLD, dur
    end
    if cross and through then
      -- The old icon out, a bare beat, the new one in: at once (after the
      -- glow's lead) at one size, or round the middle of the size's move;
      -- from a carry, at once from where it stood. An old icon not drawn
      -- at all has no leave and no beat.
      local a, b = mv.set, mv.twins
      local sized = fromK ~= toK
      local dip = sized and 1 or DIP
      local fromA, fromS, keep, out = twinAlpha, 1, false, OUT
      if carry then
        -- The rest of a leave, as long as the strength left to it.
        fromA, fromS, keep = carry.a, carry.s, carry.keep
        if carry.full > 0 and fromA < carry.full then out = math.max(OUT / 3, OUT * fromA / carry.full) end
      end
      local t0 = NO_HOLD + lead
      if sized and not carry then t0 = math.max(NO_HOLD, moved / 2 - OUT - GAP / 2) end
      local inAt = t0
      if fromA >= SEEN then
        inAt = t0 + out + GAP
        local toS = math.min(fromS, dip)
        if keep then
          -- Its look and size as painted (Kinds.Paint kept them).
          if b.mw then mv.twin:SetSize(b.mw, b.mh) end
          if carry.under then b.under:Show() end
          if carry.over then b.over:Show() end
        else
          mv.twin:SetDesaturated(twinGray and true or false)
        end
        mv.twin:SetAlpha(0)
        mv.twin:Show()
        Set(mv.twinFade, fromA, 0, t0, out, "IN_OUT", fromS, toS)
        Start(mv, mv.twinFade)
        FadeLayer(mv, b.under, true, fromA, 0, t0, out, "IN_OUT", fromS, toS)
        FadeLayer(mv, b.over, true, fromA, 0, t0, out, "IN_OUT", fromS, toS)
      else
        Kinds.Hide(b)
      end
      -- The old icon's glow gone too before the new icon comes.
      if glow == "out" and inAt < NO_HOLD + GLOW_OUT then inAt = NO_HOLD + GLOW_OUT end
      Set(mv.iconFade, 0, iconAlpha, inAt, IN, "OUT", dip, 1)
      Start(mv, mv.iconFade)
      FadeLayer(mv, a.under, false, 0, iconAlpha, inAt, IN, "OUT", dip, 1)
      FadeLayer(mv, a.over, false, 0, iconAlpha, inAt, IN, "OUT", dip, 1)
      mv.through, mv.hk, mv.hL, mv.hI, mv.hO, mv.hDip = true, "through", t0, inAt, out, dip
      if inAt + IN > moved then moved = inAt + IN end
    elseif cross then
      local hold = ((growing and not quick) and IN_HOLD or NO_HOLD) + lead
      local dur = quick and CROSS or (growing and IN_FADE or OUT_FADE)
      mv.twin:SetDesaturated(twinGray and true or false)
      mv.twin:SetAlpha(0)
      mv.twin:Show()
      Set(mv.twinFade, twinAlpha, 0, hold, dur)
      Set(mv.iconFade, 0, iconAlpha, hold, dur)
      Start(mv, mv.twinFade)
      Start(mv, mv.iconFade)
      local a, b = mv.set, mv.twins
      FadeLayer(mv, b.under, true, twinAlpha, 0, hold, dur)
      FadeLayer(mv, b.over, true, twinAlpha, 0, hold, dur)
      FadeLayer(mv, a.under, false, 0, iconAlpha, hold, dur)
      FadeLayer(mv, a.over, false, 0, iconAlpha, hold, dur)
      if hold + dur > moved then moved = hold + dur end
      mv.hk, mv.hL, mv.hD = "cross", hold, dur
    else
      -- Nothing of the old look moves: none of it stays drawn (a layer the
      -- caller painted on the twin for a grow of one look).
      Kinds.Hide(mv.twins)
    end
    if glow == "in" then
      -- After the icon's change and a rest, from where it stands (nothing,
      -- unless it was on its way out).
      mv.glowOut, mv.wantPulse = false, pulse and true or false
      mv.pulse:Stop()
      mv.glow:SetAlpha(1)
      mv.glow:Show()
      GlowSet(mv, a0 or 0, 1, moved + REST, GLOW_IN)
      Start(mv, mv.glowFade)
    elseif glow == "out" then
      -- At once, from where its pulse has it; a swell not yet seen goes,
      -- one seen fades on by itself.
      mv.glowOut, mv.wantPulse, mv.swellPulse = true, false, false
      if mv.swell and mv.swell:IsPlaying() and (Now() or 0) < mv.swellShow then mv.swell:Stop() end
      mv.pulse:Stop()
      local from = a0 or 1
      mv.glow:SetAlpha(from)
      mv.glow:Show()
      GlowSet(mv, from, 0, NO_HOLD, GLOW_OUT)
      Start(mv, mv.glowFade)
    end
    if swell and glow ~= "out" and Motion.Swell(mv, moved + REST, sr, sg, sb) and glow == "in" then
      -- The pulse waits for the swell to fade (Motion.SwellOver).
      mv.swellPulse = mv.wantPulse
    end
    -- Nothing to move (a client without the scale's from and to): the look
    -- painted stands, at once.
    if mv.live <= 0 then
      mv.live = 0
      if mv.done then mv.done() end
    end
  end
end

-- The alert's mark, the marker: a small flat shape at the art's corner, at
-- the middle of one of its sides or at its centre (Anchor; the top right
-- unless chosen),
-- moved from there by Offset X and Offset Y, its fill in Color (MarkerRGB;
-- red unless chosen, since it warns that mail is about to be lost). The
-- Dot, the default, is shaped as the Mail tab's dot (MailboxUI,
-- UpdateCollectTabText): round, flat, one colour at full strength, nothing
-- drawn inside it. The others are as plain: a Ring (a hollow circle), a
-- Square, a Bar (short and flat), an Exclamation ("!") and a Triangle,
-- which turns to fit its anchor. Each says why the icon is warm; the
-- tooltip says whose and when.
--
-- Every shape is a fill over a dark edge a screen pixel wider all round
-- (black at 0.9, whatever the fill's colour), the edge that holds it over
-- snow and over a cave alike, and every one is sized in whole screen pixels
-- from one number, `d`: a quarter of the icon (Size Normal; a fifth for
-- Small, a third for Large: MB.MarkSide), rounded, and never under 4, the
-- least that still reads as a round dot on a 16 px icon.
--
-- Where it stands is the art's, not the square's: each style's visible box
-- (`spec.box`, measured from its art) over the rect the icon is drawn in.
-- The marker's middle stands on the box's point for its anchor: in a
-- corner on the box's corner, half over the art and half off it both ways;
-- at a side on the middle of that edge, half over the art and half
-- outside; at the centre on the box's centre. The "!" counts as a whole.
-- Its place is worked out in whole screen pixels from the icon's own point
-- for the anchor, so it is snapped to the pixel grid as the icon is, crisp
-- at every icon size and UI scale; a half pixel goes outward, away from
-- the art at the anchor's side, and right and up along a middle. The
-- offset moves it by whole screen pixels from there.
--
--   Dot          a disc d across, from Media/minimap-dot.tga, which holds
--                one for every diameter from 4 to 21 screen pixels (a disc
--                this small is crisp only at the size it was drawn for):
--                each cut from the strip at its own diameter. Past 21
--                pixels (a large icon on a high-density screen at full
--                scale) the 21 is stretched, soft by under a pixel there.
--   Ring         a ring d across, its stroke max(1, d/6 rounded), and its
--                edge a pixel past it outside and in, from
--                Media/minimap-ring.tga, drawn the same way for the same
--                diameters (.dev/tools/gen-minimap-assets.js).
--   Square       a square nine tenths of d (rounded, at least 3): a square
--                as wide as a disc reads heavier.
--   Bar          a third of d tall (rounded, at least 2) and half as wide
--                again as d (at least twice its height).
--   Diamond      a square turned a quarter, W across each way: W the odd
--                number of pixels nearest 1.3 d (at least 5), so its points
--                are whole pixels. From Media/minimap-diamond.tga, drawn as
--                the Triangle is, for the same sizes (Cut, below).
--   X            its two diagonals in a square W across (W as the
--                Diamond's), each a band a little under a third of W wide,
--                cut flush with the square, its crossing a whole pixel. From
--                Media/minimap-x.tga, drawn the same way.
--   Exclamation  "!", 1.3 d tall (at least 5): a stem and a square point
--                a fifth of that wide (at least 1), an eighth of it apart
--                (at least 1), each with its own edge, which meet in a gap
--                of one pixel. Centred as a whole on its point.
--   Triangle     from Media/minimap-triangle.tga, drawn the same way for
--                the same sizes, in two forms by its anchor, and placed by
--                the art's box as the others are, keeping its own meaning:
--                  in a corner, a right triangle that fills the art's
--                  corner: its right angle on the box's corner, its legs
--                  1.2 d (rounded, at least 5) along the box's two edges,
--                  its long side facing in;
--                  at a side, a triangle pointing out from the art: its
--                  base 1.3 d (rounded, at least 5) lying on that edge of
--                  the box, centred along it, its height three quarters of
--                  the base (rounded, at least 3). It stands outside the
--                  art, its base flush with the edge, and its dark edge a
--                  pixel past the base, onto the art;
--                  at the centre, the side form pointing up, centred on
--                  the box (a warning sign's own shape).
--                One drawing of each, turned by its texture coordinates
--                (Tri.Coords): mirrored for the other corners and for the
--                bottom, a quarter turn for the left and the right.
--
-- Square, Bar and Exclamation are rectangles of the white tile, so they are
-- crisp at any size; no art is drawn for them.
local DOT_FILE = MEDIA .. "minimap-dot.tga"
local RING_FILE = MEDIA .. "minimap-ring.tga"
local TRI_FILE = MEDIA .. "minimap-triangle.tga"
local TILE_FILE = MEDIA .. "white8x8.tga"
local DOT_MIN, DOT_CELL_MAX = 4, 21
local DOT_EDGE_ALPHA = 0.9

-- The marker's `d` in screen pixels for an icon `size` wide in the units of
-- a frame whose screen pixel is `px`, at Size `msize` (an MB.MARKER_SIZES
-- id; nil or unknown: Normal): the icon's side in pixels over the Size's
-- share (MB.MARKER_SIZE_DIV), rounded, never under DOT_MIN.
function MB.MarkSide(size, px, msize)
  return math.max(DOT_MIN, math.floor(size / px / (MB.MARKER_SIZE_DIV[msize] or 4) + 0.5))
end

-- The strip's cell for a disc `d` pixels across, on its 512 x 64 file: it
-- starts at d*d + d - 20 (the cells for 4 to d-1, each 2d + 2 texels wide,
-- before it), and its disc is 2d texels square, one texel in.
local function DotCoords(tex, d)
  if d > DOT_CELL_MAX then d = DOT_CELL_MAX end
  local x0 = d * d + d - 20
  tex:SetTexCoord((x0 + 1) / 512, (x0 + 1 + 2 * d) / 512, 1 / 64, (1 + 2 * d) / 64)
end

-- The ring file's cells (1024 x 64), one texel in, 2 texels a pixel: the
-- ring `d` across from x = d*d - 16, and its edge, d + 2 across, from
-- x = d*d + 4d + 436 (after the rings: cells 2k + 1 and 2k + 5 wide).
local function RingCoords(tex, d, edge)
  if d > DOT_CELL_MAX then d = DOT_CELL_MAX end
  local x0, side = d * d - 16, d
  if edge then x0, side = d * d + 4 * d + 436, d + 2 end
  tex:SetTexCoord((x0 + 1) / 1024, (x0 + 1 + 2 * side) / 1024, 1 / 64, (1 + 2 * side) / 64)
end

-- The Triangle: its two forms' sizes from `d`, and where each size's cells
-- are on its file (1024 x 256), worked out once here as the generator lays
-- them out: four bands of 64 rows -- the corner triangles, their edges, the
-- side triangles, their edges -- each a row of cells, d = 4 .. 21 from the
-- left, each one transparent texel and then its shape at 2 texels a pixel,
-- one texel down. The corner form is drawn in the top right corner, the
-- side form pointing up. Its legs 1.2 d and its base 1.3 d, each rounded
-- half up in whole numbers (12 d + 5 over 10: a half is never left to a
-- float), as the generator draws them: 1.4 d and 1.5 d until 2026-10-16,
-- a pixel smaller at a 20 px icon since (legs 6, base 7), and as much
-- smaller at every size.
local Tri = { W = 1024, H = 256, BAND = 64, x = { {}, {}, {}, {} } }
do
  local function Corner(d) return math.max(5, math.floor((d * 12 + 5) / 10)) end
  local function Side(d)
    local base = math.max(5, math.floor((d * 13 + 5) / 10))
    return base, math.max(3, math.floor(base * 0.75 + 0.5))
  end
  Tri.Corner, Tri.Side = Corner, Side
  local x = Tri.x
  local at1, at2, at3, at4 = 0, 0, 0, 0
  for d = DOT_MIN, DOT_CELL_MAX do
    local legs, base = Corner(d), (Side(d))
    x[1][d], x[2][d], x[3][d], x[4][d] = at1, at2, at3, at4
    at1, at2 = at1 + 2 * legs + 1, at2 + 2 * (legs + 2) + 1
    at3, at4 = at3 + 2 * base + 1, at4 + 2 * (base + 2) + 1
  end
end

-- The cell for `d` (past 21 the 21, drawn larger), its edge's if `edge`,
-- turned to face `corner`: the corner form mirrored from the top right
-- across, down or both; the side form as drawn at the top and the centre,
-- mirrored down at the bottom, a quarter turn clockwise at the right and
-- back at the left. A whole cell turned or mirrored is its texels moved
-- whole, so each screen pixel still lands in its own 2 x 2 block.
function Tri.Coords(tex, d, edge, corner)
  if d > DOT_CELL_MAX then d = DOT_CELL_MAX end
  local ax, ay = ANCHOR_X[corner], ANCHOR_Y[corner]
  local band, w, h
  if ax ~= 0 and ay ~= 0 then
    band, w = 1, Tri.Corner(d)
    h = w
  else
    band, w, h = 3, Tri.Side(d)
  end
  if edge then band, w, h = band + 1, w + 2, h + 2 end
  local x0, y0 = Tri.x[band][d], (band - 1) * Tri.BAND
  local l, r = (x0 + 1) / Tri.W, (x0 + 1 + 2 * w) / Tri.W
  local t, b = (y0 + 1) / Tri.H, (y0 + 1 + 2 * h) / Tri.H
  -- Corner by corner: top left, bottom left, top right, bottom right.
  if ay == 0 and ax ~= 0 then
    if ax > 0 then
      tex:SetTexCoord(l, b, r, b, l, t, r, t)
    else
      tex:SetTexCoord(r, t, l, t, r, b, l, b)
    end
    return
  end
  if ax < 0 then l, r = r, l end
  if ay < 0 then t, b = b, t end
  tex:SetTexCoord(l, t, l, b, r, t, r, b)
end

-- The Diamond and the X: their side from `d`, and where each size's cells
-- are on their files (1024 x 128 each), worked out once here as the
-- generator lays them out: two bands of 64 rows -- the shapes, then their
-- edges -- each a row of cells, d = 4 .. 21 from the left, each one
-- transparent texel and then its shape at 2 texels a pixel, one texel down.
-- The side W is the odd number nearest 1.3 d, at least 5 (2 floor(13 d /
-- 20) + 1, in whole numbers): 7 at a 20 px icon.
local Cut = { W = 1024, H = 128, BAND = 64, x = { {}, {} },
  FILE = { diamond = MEDIA .. "minimap-diamond.tga", x = MEDIA .. "minimap-x.tga" } }
do
  local function Side(d) return math.max(5, 2 * math.floor((13 * d) / 20) + 1) end
  Cut.Side = Side
  local at1, at2 = 0, 0
  for d = DOT_MIN, DOT_CELL_MAX do
    local w = Side(d)
    Cut.x[1][d], Cut.x[2][d] = at1, at2
    at1, at2 = at1 + 2 * w + 1, at2 + 2 * (w + 2) + 1
  end
end

-- The cell for `d` (past 21 the 21, drawn larger), its edge's if `edge`.
-- Both shapes are their own mirror, so no turn is needed at any anchor.
function Cut.Coords(tex, d, edge)
  if d > DOT_CELL_MAX then d = DOT_CELL_MAX end
  local band, w = 1, Cut.Side(d)
  if edge then band, w = 2, w + 2 end
  local x0, y0 = Cut.x[band][d], (band - 1) * Cut.BAND
  tex:SetTexCoord((x0 + 1) / Cut.W, (x0 + 1 + 2 * w) / Cut.W, (y0 + 1) / Cut.H, (y0 + 1 + 2 * w) / Cut.H)
end

local function NewDisc(holder, sublevel)
  local tex = holder:CreateTexture(nil, "OVERLAY", nil, sublevel)
  tex:SetTexture(DOT_FILE)
  if tex.SetSnapToPixelGrid then tex:SetSnapToPixelGrid(true) end
  if tex.SetTexelSnappingBias then tex:SetTexelSnappingBias(0) end
  return tex
end

-- The shape's fill, w x h pixels, from its `d` (and, for the Triangle, its
-- anchor: the side form turned a quarter at the left and the right, and
-- pointing up at the centre); for the Exclamation also its stem's height
-- and the gap under it.
local function MarkGeometry(shape, d, corner)
  if shape == "square" then
    local s = math.max(3, math.floor(d * 0.9 + 0.5))
    return s, s
  elseif shape == "bar" then
    local h = math.max(2, math.floor(d / 3 + 0.5))
    return math.max(2 * h, math.floor(d * 1.5 + 0.5)), h
  elseif shape == "exclamation" then
    local h = math.max(5, math.floor(d * 1.3 + 0.5))
    local w = math.max(1, math.floor(h / 5 + 0.5))
    local gap = math.max(1, math.floor(h / 8 + 0.5))
    return w, h, h - gap - w, gap
  elseif shape == "diamond" or shape == "x" then
    local w = Cut.Side(d)
    return w, w
  elseif shape == "triangle" then
    local ax, ay = ANCHOR_X[corner] or 1, ANCHOR_Y[corner] or 1
    if ax ~= 0 and ay ~= 0 then
      local legs = Tri.Corner(d)
      return legs, legs
    end
    local base, tall = Tri.Side(d)
    if ay == 0 and ax ~= 0 then return tall, base end
    return base, tall
  end
  return d, d
end

-- A place in screen pixels made whole: the nearest, and a half outward --
-- toward `dir`'s side (-1 left or down, 1 right or up), and right or up
-- where the spot is in the middle (0). A hair of slack takes a half that
-- the division left a float's breadth short of one.
local function Whole(v, dir)
  if dir < 0 then return math.ceil(v - 0.5 - 1e-6) end
  return math.floor(v + 0.5 + 1e-6)
end

-- Where the marker stands on the art (PaintMark): its dark edge's top left
-- corner (the stem's, for the "!"), in whole screen pixels from the icon's
-- own point for the anchor (`corner`; +x right, +y up), for a fill `w` x `h`
-- pixels (the "!" as a whole) on an icon drawn `iw` x `ih` pixels whose art
-- is `box`. Also the edge's height, the "!" as a whole. The rule:
--   every shape  its middle on the box's point for the anchor: a corner, the
--                middle of an edge, or the centre;
--   Triangle     in a corner, its right angle on the box's corner and its
--                legs along the box's edges, filling the art's corner (the
--                edge a pixel past, off the art); at a side, its base on the
--                box's edge from outside, centred along it, the edge a pixel
--                past the base onto the art; at the centre as every shape.
local function MarkPlace(shape, corner, w, h, iw, ih, box)
  local ax, ay = ANCHOR_X[corner], ANCHOR_Y[corner]
  local ew, eh = w + 2, h + 2
  -- The art's point from the icon's, in pixels.
  local ix, iy
  if ax < 0 then ix = box.l * iw elseif ax > 0 then ix = -box.r * iw else ix = (box.l - box.r) * iw / 2 end
  if ay > 0 then iy = -box.t * ih elseif ay < 0 then iy = box.b * ih else iy = (box.b - box.t) * ih / 2 end
  if shape == "triangle" and (ax ~= 0 or ay ~= 0) then
    -- The right angle, or the base, on the box's edge (made whole, a half
    -- outward); the dark edge a pixel past it, `s`: off the art in a
    -- corner (1), onto it at a side (-1). Each edge line found is the dark
    -- edge's left or right, top or bottom, by which way it stepped.
    local s = (ax ~= 0 and ay ~= 0) and 1 or -1
    local x, y
    if ax ~= 0 then
      x = Whole(ix, ax) + s * ax
      if ax * s > 0 then x = x - ew end
    else
      x = Whole(ix - ew / 2, 0)
    end
    if ay ~= 0 then
      y = Whole(iy, ay) + s * ay
      if ay * s < 0 then y = y + eh end
    else
      y = Whole(iy + eh / 2, 0)
    end
    return x, y, eh
  end
  return Whole(ix - ew / 2, ax), Whole(iy + eh / 2, ay), eh
end

-- How far the marker reaches past the icon's top (positive) or below its
-- foot (negative), in the units of a frame whose screen pixel is `px`, on
-- art `spec` drawn `size` wide, the offset aside, at Size `msize` (nil: the
-- one chosen); 0 where it stays within them, and at a middle spot. The
-- options' drawing centres a figure with its marker by it.
function MB.MarkSpill(shape, corner, size, px, spec, msize)
  local ay = ANCHOR_Y[corner]
  if not ay or ay == 0 or not px or px <= 0 then return 0 end
  if not MARKER_SHAPES[shape] then shape = DEFAULTS.marker end
  if msize == nil then msize = Settings().markerSize end
  local d = MB.MarkSide(size, px, msize)
  local w, h = MarkGeometry(shape, d, corner)
  local iw = size / px
  local ih = iw * (spec and spec.aspect or 1)
  local _, y, eh = MarkPlace(shape, corner, w, h, iw, ih, spec and spec.box or ICONS[DEFAULTS.icon].box)
  if ay > 0 then return math.max(0, y) * px end
  return math.min(0, y - eh) * px
end

-- holder: the frame the marker is drawn on; anchor: the icon texture; size:
-- the icon's side; shape and corner: Shape and Anchor (nil: the default
-- shape, Exclamation, top right); ox, oy: Offset X and Offset Y, in screen
-- pixels (nil: none); color: a Color choice (nil: the one chosen); box:
-- the art's visible box in the icon's rect, the style's `spec.box` (nil:
-- the rect itself); msize: Size, an MB.MARKER_SIZES id (nil: Normal, so a
-- caller passes the saved `markerSize` as it is). The rect is the icon
-- texture's as drawn (its width and height: the stock envelope is wider
-- than tall). Built once (the Exclamation's point, two more regions, the
-- first time it is chosen); sized and placed again only when the icon's
-- size or drawn rect, its anchor, the screen pixel (UI scale, the map's
-- scale), its shape, its spot, its offset, its Size or the art has
-- changed. Under every
-- shape but the Exclamation it is two regions, __pbMark over __pbMarkEdge.
local MARK_NO_BOX = { l = 0, r = 0, t = 0, b = 0 }

local function PaintMark(holder, anchor, size, on, shape, corner, ox, oy, color, box, msize)
  local dot = holder.__pbMark
  local point, pointEdge = holder.__pbMark2, holder.__pbMarkEdge2
  if not on then
    if dot then
      dot:Hide()
      holder.__pbMarkEdge:Hide()
    end
    if point then
      point:Hide()
      pointEdge:Hide()
    end
    return
  end
  if not MARKER_SHAPES[shape] then shape = DEFAULTS.marker end
  if not ANCHOR_X[corner] then corner = "TOPRIGHT" end
  ox, oy = MarkerOffset(ox), MarkerOffset(oy)
  local edge = holder.__pbMarkEdge
  if not dot then
    edge = NewDisc(holder, 5)
    edge:SetVertexColor(0, 0, 0, DOT_EDGE_ALPHA)
    dot = NewDisc(holder, 6)
    dot:SetPoint("CENTER", edge, "CENTER")
    holder.__pbMark, holder.__pbMarkEdge = dot, edge
    dot.__pbShape = "dot"
  end
  local bang = shape == "exclamation"
  if bang and not point then
    pointEdge = NewDisc(holder, 5)
    pointEdge:SetTexture(TILE_FILE)
    pointEdge:SetVertexColor(0, 0, 0, DOT_EDGE_ALPHA)
    point = NewDisc(holder, 6)
    point:SetTexture(TILE_FILE)
    point:SetPoint("CENTER", pointEdge, "CENTER")
    holder.__pbMark2, holder.__pbMarkEdge2 = point, pointEdge
  end
  if dot.__pbShape ~= shape then
    dot.__pbShape = shape
    local file = (shape == "dot" and DOT_FILE) or (shape == "ring" and RING_FILE)
      or (shape == "triangle" and TRI_FILE) or Cut.FILE[shape] or TILE_FILE
    dot:SetTexture(file)
    edge:SetTexture(file)
    if file == TILE_FILE then
      dot:SetTexCoord(0, 1, 0, 1)
      edge:SetTexCoord(0, 1, 0, 1)
    end
    edge:SetVertexColor(0, 0, 0, DOT_EDGE_ALPHA)
    dot.__pbSize = nil
  end
  local T = ns.Theme
  local px = T and T.OnePixel and T.OnePixel(holder) or 1
  box = box or MARK_NO_BOX
  local aw, ah = anchor:GetSize()
  aw, ah = MB.Num(aw, size), MB.Num(ah, size)
  if aw <= 0 then aw = size end
  if ah <= 0 then ah = size end
  if dot.__pbSize ~= size or dot.__pbAnchor ~= anchor or dot.__pbPx ~= px or dot.__pbCorner ~= corner
    or dot.__pbX ~= ox or dot.__pbY ~= oy or dot.__pbBox ~= box
    or dot.__pbW ~= aw or dot.__pbH ~= ah or dot.__pbMSize ~= msize then
    dot.__pbSize, dot.__pbAnchor, dot.__pbPx, dot.__pbCorner = size, anchor, px, corner
    dot.__pbX, dot.__pbY, dot.__pbBox, dot.__pbW, dot.__pbH = ox, oy, box, aw, ah
    dot.__pbMSize = msize
    local d = MB.MarkSide(size, px, msize)
    local w, h, stem, gap = MarkGeometry(shape, d, corner)
    -- Where it stands on the art, the "!" as a whole (MarkPlace).
    local x, y = MarkPlace(shape, corner, w, h, aw / px, ah / px, box)
    x, y = (x + ox) * px, (y + oy) * px
    if bang then h = stem end
    dot:SetSize(w * px, h * px)
    edge:SetSize((w + 2) * px, (h + 2) * px)
    if shape == "dot" then
      DotCoords(dot, d)
      DotCoords(edge, d + 2)
    elseif shape == "ring" then
      RingCoords(dot, d, false)
      RingCoords(edge, d, true)
    elseif shape == "triangle" then
      Tri.Coords(dot, d, false, corner)
      Tri.Coords(edge, d, true, corner)
    elseif shape == "diamond" or shape == "x" then
      Cut.Coords(dot, d, false)
      Cut.Coords(edge, d, true)
    end
    edge:ClearAllPoints()
    if bang then
      -- The stem's edge stands where the whole "!" puts it; the point's edge
      -- a gap under it, the two edges meeting where the gap is one pixel.
      point:SetSize(w * px, w * px)
      pointEdge:SetSize((w + 2) * px, (w + 2) * px)
      pointEdge:ClearAllPoints()
      pointEdge:SetPoint("TOP", edge, "BOTTOM", 0, (2 - gap) * px)
    end
    edge:SetPoint("TOPLEFT", anchor, corner, x, y)
  end
  local r, g, b = MarkerRGB(color)
  dot:SetVertexColor(r, g, b, 1)
  dot:Show()
  edge:Show()
  if bang then
    point:SetVertexColor(r, g, b, 1)
    point:Show()
    pointEdge:Show()
  elseif point then
    point:Hide()
    pointEdge:Hide()
  end
end
-- The options' preview draws its markers with this, so the marker it shows
-- is the map's own: the same shapes, sizes and place, in the preview's
-- screen pixels.
MB.PaintMark = PaintMark

-------------------------------------------------------------
-- 2. The default indicator
-------------------------------------------------------------

-- The legacy MiniMapMailFrame global no longer exists on 12.x; the frame is
-- reachable only by this path.
local function DefaultIndicator()
  local cluster = _G.MinimapCluster
  local holder = cluster and cluster.IndicatorFrame
  return holder and holder.MailFrame or nil
end

-- A plain Hide() does not stick: UPDATE_PENDING_MAIL re-Shows the frame on
-- login, on new mail, and on every pending-mail re-sync. So suppression
-- takes the event away from the frame instead, which stops it EVER Showing.
--
-- Why not a Show hook that re-hides? That was the first implementation, and
-- it flickered EllesmereUI: EUI hooks both Show and Hide on this frame and
-- answers each with a full relayout of every minimap indicator and button
-- row, so hide-after-show cost two relayouts per mail event and visibly
-- blinked its mouseover-hidden elements. With the event unregistered the
-- frame stays silent and EUI is never poked at all -- which also keeps EUI's
-- own mail icon (driven by those same hooks) from popping up alongside ours
-- mid-session.
local suppressing = false

local function SetDefaultSuppressed(on)
  on = on == true
  if suppressing == on then return end
  local mail = DefaultIndicator()
  if not mail then return end
  suppressing = on

  if on then
    mail:UnregisterEvent("UPDATE_PENDING_MAIL")
    -- Hide() on an already-hidden frame fires nothing, so this pokes EUI's
    -- relayout hook at most once, at the moment the user flips the option.
    mail:Hide()
    return
  end

  -- Hand the event back, then run Blizzard's own handler once to resync --
  -- not Show(): the envelope texture inside the frame is only made visible
  -- after a notification flipbook completes, so a bare Show() would restore
  -- an empty frame. The handler re-derives everything from HasNewMail().
  mail:RegisterEvent("UPDATE_PENDING_MAIL")
  local handler = mail:GetScript("OnEvent")
  if handler then pcall(handler, mail, "UPDATE_PENDING_MAIL") end
end

-------------------------------------------------------------
-- 3. EllesmereUI skin mode
--
-- When EllesmereUI's minimap module is running, ITS mail icon is the mail
-- icon: it cannot be switched off in its options and it is resurfaced by
-- many of its layout passes. Fighting that is a losing game. So in that
-- situation Postbox does not draw a button -- it restyles EllesmereUI's
-- button in place (icon art, glow) and leaves position and
-- size to EllesmereUI, which is what its own options already control.
--
-- The Blizzard frame IS still silenced in this mode (see Refresh): its
-- Show/Hide traffic is what EllesmereUI's relayout hooks answer, and each
-- answer flashes their mouseover-hidden button row for a beat. Starving the
-- event starves their event-driven visibility sync too, so Postbox performs
-- that sync itself -- SetShown(HasNewMail()), the same call their own code
-- makes -- while their layout passes keep agreeing from HasNewMail() direct.
--
-- The button is found by its `_indicatorKey == "_mail"` field. Everything
-- changed is snapshotted first and restored exactly on disable, and if a
-- future EllesmereUI stops exposing this shape the skin quietly never
-- applies and Postbox falls back to its own button.
-------------------------------------------------------------

local EUI_SKIN_MAX_TRIES = 8

-- `fallback` latches when the finder exhausts its tries while the module is
-- still a candidate: without the latch, every Refresh would re-enter the
-- candidate block and flip the default indicator's suppression off and on
-- around each mail event. Cleared on disable and on PLAYER_ENTERING_WORLD.
local euiSkin = { button = nil, saved = nil, applied = false,
                  tries = 0, timerArmed = false, fallback = false }

-- (One function, made once: a read builds nothing, the options' preview
-- asks on its paints, MB.StagePoint.)
function Kinds.EuiProfile(host)
  local sub = host.Lite.GetAddon("EllesmereUIMinimap", true)
  return sub and sub.db and sub.db.profile and sub.db.profile.minimap
end

local function EuiMinimapProfile()
  local host = _G.EllesmereUI
  if not (host and host.Lite and type(host.Lite.GetAddon) == "function") then
    return nil
  end
  local ok, mm = pcall(Kinds.EuiProfile, host)
  if ok and type(mm) == "table" then return mm end
  return nil
end

-- Skin mode is a candidate whenever the module is loaded and its profile
-- does not say disabled. An unreadable profile counts as enabled: the module
-- ships enabled by default, and guessing "disabled" would flash Postbox's
-- own button at login before the profile arrives.
local function EuiSkinCandidate()
  if not (C_AddOns and type(C_AddOns.IsAddOnLoaded) == "function") then
    return false
  end
  if not C_AddOns.IsAddOnLoaded("EllesmereUIMinimap") then return false end
  local mm = EuiMinimapProfile()
  return not mm or mm.enabled ~= false
end

-- Their own "hide mail" choice: their sync then keeps the button hidden
-- whatever the mail, and Postbox shows it for no reason of its own either.
local function EuiHidesMail()
  local mm = EuiMinimapProfile()
  return mm ~= nil and mm.hideMail == true
end

local RestoreEuiSkin -- forward: the finder restores an orphaned button on rebuild
local ApplyEuiSkin -- forward: the overlay's hover lifts the small icon

local function FindEuiMailButton()
  local minimap = _G.Minimap
  local cached = euiSkin.button
  if cached and cached:GetParent() == minimap then return cached end

  if not minimap then return nil end
  local kids = { minimap:GetChildren() }
  for i = 1, #kids do
    local child = kids[i]
    if child and child ~= MB._button and child._indicatorKey == "_mail" then
      if euiSkin.button and euiSkin.button ~= child then
        -- EllesmereUI rebuilt its button mid-session. Restore the orphan
        -- verbatim -- it would otherwise keep our texture and its stood-down
        -- hover fields forever -- and drop the snapshot, which described the
        -- old frame, not this one.
        RestoreEuiSkin(true)
        euiSkin.saved = nil
      end
      euiSkin.button = child
      return child
    end
  end
end

-- Forward: the tooltip belongs with the button in section 6, but the
-- EllesmereUI overlay below needs it too.
local ShowTooltip

-- The arrival's halo (Motion.Swell, MB.SWELL), built the same way on
-- whichever button is showing -- ours, or EllesmereUI's in skin mode -- and
-- on the options' preview, so the swell cannot drift into two different
-- animations.
--
-- Soft art on purpose: a hard-edged icon rasterises to whole pixels, so
-- scaling one at 20 px renders as three visible steps. A blurred halo has
-- no edge to snap and grows continuously. Two groups started together: its
-- light (`swell`), unseen through a hold, up with the glow, then fading;
-- and its size (`spread`), one Scale through the light's whole run after
-- the same delay, so it brightens as it swells and keeps swelling as it
-- fades. Apart because a Scale held in an earlier order of its group may
-- stay applied under the next (Motion's note); its delay is unseen anyway.
local function BuildAlertHalo(parent)
  local halo = parent:CreateTexture(nil, "BACKGROUND", nil, 1)
  halo:SetPoint("CENTER")
  halo:SetTexture(MEDIA .. "minimap-glow.tga")
  halo:SetBlendMode("ADD")
  halo:SetAlpha(0)

  local S = MB.SWELL
  local swell = halo:CreateAnimationGroup()
  local hold = swell:CreateAnimation("Alpha")
  hold:SetFromAlpha(0)
  hold:SetToAlpha(0)
  hold:SetDuration(Motion.NO_HOLD)
  hold:SetOrder(1)
  local up = swell:CreateAnimation("Alpha")
  up:SetFromAlpha(0)
  up:SetToAlpha(S.peak)
  up:SetDuration(Motion.GLOW_IN)
  up:SetSmoothing("IN_OUT")
  up:SetOrder(2)
  local out = swell:CreateAnimation("Alpha")
  out:SetFromAlpha(S.peak)
  out:SetToAlpha(0)
  out:SetDuration(S.fall)
  out:SetSmoothing("IN_OUT")
  out:SetOrder(3)
  swell.hold = hold

  local spread = halo:CreateAnimationGroup()
  local grow = spread:CreateAnimation("Scale")
  if grow.SetScaleFrom then
    grow:SetScaleFrom(S.from, S.from)
    grow:SetScaleTo(S.to, S.to)
  end
  grow:SetDuration(Motion.GLOW_IN + S.fall)
  spread.grow = grow
  swell.spread = spread
  -- An animation leaves its target wherever it finished, so both properties
  -- are reset explicitly -- including when the swell is cut short -- and a
  -- pulse that waited for it starts (Motion.SwellOver).
  local function Settle()
    halo:SetAlpha(0)
    halo:SetScale(1)
    if spread:IsPlaying() then spread:Stop() end
    if swell.__pbHide then halo:Hide() end
    Motion.SwellOver(swell.__pbMv)
  end
  swell:SetScript("OnFinished", Settle)
  swell:SetScript("OnStop", Settle)
  return halo, swell
end

-- In EllesmereUI's skin mode Postbox restyles THEIR mail button instead of
-- drawing its own, which left the icon looking like ours and behaving like
-- theirs: their one-line "You have unread mail" tooltip, and no way to
-- reach the mailbox memory or the options at all.
--
-- The fix is a transparent button laid over theirs rather than hooks into
-- their scripts. Hooking would mean widening their RegisterForClicks so
-- right-clicks reach OUR handler -- which also delivers every right-click
-- to THEIR handler, whatever they later decide that should do. An overlay
-- takes the input it wants and touches nothing of theirs; removing it hands
-- the button back exactly as found.
--
-- Position, size and visibility stay EllesmereUI's throughout: the overlay
-- follows the button and offers only what Postbox owns -- the memory, the
-- options, and a tooltip that actually describes the mailbox. It carries no
-- drag or lock, because where the icon sits is not ours to change here.
local function EnsureEuiOverlay(btn)
  if btn.__pbOverlay then
    btn.__pbOverlay:Show()
    return btn.__pbOverlay
  end

  local overlay = CreateFrame("Button", nil, btn)
  overlay:SetAllPoints(btn)
  overlay:SetFrameLevel(MB.Num(btn:GetFrameLevel(), 1) + 2)
  overlay:EnableMouse(true)
  overlay:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  overlay.__pbTooltipOwner = true

  -- Reachable only when their icon is genuinely on screen. A frame at alpha
  -- zero still takes the mouse in this client, so "invisible" is not the
  -- same as "not there" -- and asking at the moment of the hover costs
  -- nothing, where watching for it would cost something forever.
  --
  -- 1.32.1 polled this five times a second on an OnUpdate. That was the
  -- wrong instinct: a mail addon has no business running a timer to watch
  -- another addon's opacity. There is no idle cost here at all now.
  local function Reachable()
    return btn:IsVisible() and MB.Num(btn:GetEffectiveAlpha(), 1) > 0.15
  end

  -- Pointed at, the small icon lifts (Small, section 1b); let go,
  -- it settles back. Only for the button we dress now.
  overlay:SetScript("OnEnter", function(self)
    if not Reachable() then return end
    self.__pbHover = true
    if view.small and euiSkin.applied and euiSkin.button == btn then ApplyEuiSkin() end
    ShowTooltip(self, true)
  end)
  overlay:SetScript("OnLeave", function(self)
    if self.__pbHover then
      self.__pbHover = false
      if view.small and euiSkin.applied and euiSkin.button == btn then ApplyEuiSkin() end
    end
    GameTooltip:Hide()
  end)
  overlay:SetScript("OnClick", function(self, mouseButton)
    if not Reachable() then return end
    if mouseButton == "RightButton" then
      -- Left of the minimap: the icon is EllesmereUI's, on its rim.
      local Panel = ns.OptionsPanel
      if Panel and type(Panel.Toggle) == "function" then Panel.Toggle(_G.Minimap or self, "minimap") end
      return
    end
    -- Alt-click: quiet the icon, or end the quiet (MB.QuietClick).
    -- (Ctrl-click locks Postbox's own icon; theirs has no lock, so there it
    -- is a plain click, as Alt-click was before.)
    if IsAltKeyDown() then
      if MB.QuietClick() and GameTooltip:IsOwned(self) then ShowTooltip(self, true) end
      return
    end
    local Memory = ns.MailMemory
    if Memory and type(Memory.Toggle) == "function" then Memory.Toggle() end
  end)

  -- Their layout passes (their settings, the crafting-order icon, their
  -- first look after a loading screen) begin by setting the button's
  -- visibility from the game's unread flag. Postbox mostly ADDS to that:
  -- the icon is on the map at least while the flag is up, but for Mail
  -- waiting here on Hidden and a quieted icon with Nothing waiting on
  -- Hidden (OnShow, below), and often longer. So
  -- when a pass hides a button Postbox wants shown, it is shown again
  -- right here, inside their pass -- before their placement runs, which then
  -- places it like any shown icon. The overlay is ours, so this touches
  -- nothing of theirs; with the icon down it never fires at all. Their own hide-mail setting is theirs to keep.
  overlay:SetScript("OnHide", function()
    if euiSkin.reHiding then return end
    if euiSkin.applied and euiSkin.button == btn and view.shown and not btn:IsShown()
      and not EuiHidesMail() then
      btn:Show()
    end
  end)

  -- One of two ways the icon shows LESS than the flag: Mail waiting here on
  -- Hidden, with nothing new since the last visit (only mail already seen
  -- then is unread, or a mailbox is open) and the kinds it passes to
  -- (Mail on other characters, Nothing waiting) Hidden or not true.
  -- A pass of theirs that shows the button by the flag then is answered
  -- here, as the re-show above answers a hide: the button is hidden again
  -- inside their pass. Asked afresh (Evaluate into MB._fresh), never from a
  -- reading that could be stale, so the moment mail arrives their show
  -- stands and nothing fights it. Every other choice never gets past the
  -- first test. Their button is a plain one, not protected; should it ever
  -- be, nothing is done in combat. `reHiding` keeps the hide from waking the
  -- re-show above: no loop between their show and this hide.
  -- The other: the icon quieted (Evaluate), with Nothing waiting on
  -- Hidden, where the icon is down as Nothing waiting's look puts it,
  -- though the flag may be up.
  overlay:SetScript("OnShow", function()
    if euiSkin.reHiding then return end
    local prefs = Settings()
    local hereHidden = Looks.Get(prefs, "here") == "hide"
    if not hereHidden and Looks.Get(prefs, "none") ~= "hide" then return end
    if not (euiSkin.applied and euiSkin.button == btn and btn:IsShown()) then return end
    local fresh = Evaluate(MB._fresh)
    if fresh.shown or not (hereHidden or fresh.quiet) then return end
    if btn:IsProtected() and InCombatLockdown() then return end
    euiSkin.reHiding = true
    btn:Hide()
    euiSkin.reHiding = false
  end)

  btn.__pbOverlay = overlay
  return overlay
end

-- How big our art is on their button: the icon's side, and the width and height
-- the glow, shadow and arrival halo scale from.
--
-- EllesmereUI's Classic WoW UI minimap dresses its indicators as the vanilla
-- round buttons (EllesmereUIMinimap's _ClassicRingButton): the button grows to
-- 31px and the icon is clipped by a 16px circular mask in the ring's opening.
-- Sized from the button, our art came out 25px under a 16px hole -- its middle
-- only -- and the two addons traded the icon's size on every layout pass, since
-- theirs puts it back to 16. Under the dress the icon takes the mask's opening
-- and the halo scales from what an undressed button of that icon would be.
-- Everywhere else (their own look, Blizzard Style, a corner-pinned mail, which
-- they undress) this is the button, exactly as before.
local function EuiArtSize(btn, icon)
  if icon._classicMasked then
    local mask = btn._classicMask
    local side = MB.Num(mask and mask.GetWidth and mask:GetWidth(), 16)
    if side <= 0 then side = 16 end
    return side, side + 6, side + 6
  end
  -- Their button's own 22 where its size cannot be read.
  local w, h = MB.Num(btn:GetWidth(), 22), MB.Num(btn:GetHeight(), 22)
  return math.max(10, math.min(w, h) - 6), w, h
end

-- Small on their button: their icon drawn smaller where only we
-- size it. Their passes size it again only where it carries their atlas
-- (Icon style Blizzard: ResizeIndicator, EllesmereUIMinimap 9.8.4), where
-- their Classic WoW UI ring dresses it (16 px each pass, _ClassicRingButton)
-- or where it is stretched to the button (two points or more: WoW
-- Forever's header art, _FvHeaderIndicator). There the icon rests full size
-- and gray instead, its look on Dimmed, and never fights them.
local function EuiRestsSmall(btn, icon, stock)
  if stock or icon._classicMasked then return false end
  local n = MB.Num(icon.GetNumPoints and icon:GetNumPoints(), nil)
  if not n then return false end
  return n <= 1
end

-- Our glow on their button and its pulse, made once, hidden until worn.
local function EuiGlow(btn, icon)
  local glow = btn.__pbMailGlow
  if glow then return glow end
  glow = btn:CreateTexture(nil, "BACKGROUND")
  glow:SetPoint("CENTER", icon, "CENTER")
  glow:SetTexture(MEDIA .. "minimap-glow.tga")
  glow:SetBlendMode("ADD")
  glow:Hide()
  btn.__pbMailGlow = glow
  local pulse = glow:CreateAnimationGroup()
  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  fade:SetFromAlpha(1)
  fade:SetToAlpha(0.55)
  fade:SetDuration(1.6)
  fade:SetSmoothing("IN_OUT")
  pulse.__pbFade = fade
  btn.__pbMailPulse = pulse
  return glow
end

-- The grow on their button (Motion, section 1b). Their icon is theirs, so
-- nothing of ours animates it: for the moment of a grow, a fall or a lift
-- our own copy of the art stands over it (a frame of ours on their button,
-- under our overlay), moves, and hands back to their icon, which waits at
-- alpha 0 at its new size; their icon then wears the look the copy ended
-- on. Nothing of it runs or shows at rest.
local function EuiMotion(btn, icon)
  local overlay = btn.__pbOverlay
  local mv = overlay.__pbMotion
  if mv then return mv end
  EuiGlow(btn, icon)
  local move = CreateFrame("Frame", nil, btn)
  move:SetPoint("CENTER", icon, "CENTER", 0, 0)
  move:SetSize(16, 16)
  move:Hide()
  local art = move:CreateTexture(nil, "ARTWORK", nil, 0)
  art:SetPoint("CENTER")
  local twin = move:CreateTexture(nil, "ARTWORK", nil, 4)
  twin:SetPoint("CENTER")
  twin:Hide()
  move.Art, move.Twin = art, twin
  -- With their layers (section 1d), made the first time one is worn.
  move.set, move.twins = Kinds.Set(move, art, 0), Kinds.Set(move, twin, 4)
  overlay.__pbMove = move
  mv = Motion.Build(move, move.set, move.twins, btn.__pbMailGlow, btn.__pbMailPulse, function()
    move:Hide()
    -- Their icon in the look the copy ended on, while we still dress it,
    -- and our layers round it.
    local mine = euiSkin.applied and euiSkin.button == btn and btn._icon
    if mine then Kinds.Alpha(overlay.__pbSet, overlay.__pbHand or 1) end
    if view.holder == overlay then PaintCount(overlay, view.anchor, view.side, CountShown(), MB._CountMore()) end
  end)
  overlay.__pbMotion = mv
  return mv
end

ApplyEuiSkin = function()
  local btn = FindEuiMailButton()
  local icon = btn and btn._icon
  if not icon then return false end

  EnsureEuiOverlay(btn)

  if not euiSkin.saved then
    local w, h = icon:GetSize()
    w, h = MB.Num(w, 16), MB.Num(h, 16 * 15 / 19.5)
    -- The atlas fields alone cannot restore a button whose _upAtlas was nil,
    -- so the icon's actual art is snapshotted alongside them.
    euiSkin.saved = { up = btn._upAtlas, over = btn._overAtlas, w = w, h = h,
                      atlas = icon:GetAtlas(), texture = icon:GetTexture(),
                      alpha = icon:GetAlpha(), grey = icon.IsDesaturated and icon:IsDesaturated() or false }
  end
  -- Their button stands at our icon's level while dressed (MB.ICON_LEVEL),
  -- over the map pins. Its own level is kept once, so a re-apply never takes
  -- the raised one for it; the restore puts it back and forgets it.
  if euiSkin.saved.level == nil then euiSkin.saved.level = MB.Num(btn:GetFrameLevel(), nil) end
  local raised = MB.Num(_G.Minimap and _G.Minimap:GetFrameLevel(), 2) + MB.ICON_LEVEL
  btn:SetFrameLevel(raised)
  btn.__pbOverlay:SetFrameLevel(MB.Num(btn:GetFrameLevel(), raised) + 2)

  local prefs = Settings()
  local side, artW, artH = EuiArtSize(btn, icon)
  local overlay = btn.__pbOverlay
  -- What the kind that decides the look wears (section 1d). Inside their
  -- Classic WoW UI ring, or over their WoW Forever header art (their icon
  -- stretched to the button), they crop or size the icon: no layer there.
  local npts = MB.Num(icon.GetNumPoints and icon:GetNumPoints(), 1)
  local host = (icon._classicMasked or npts > 1) and "frame" or "eui"
  Kinds.host = host
  local row = view.row
  local spec, ov = Kinds.Resolve(prefs, row, host)
  local stock = spec == ICONS.blizzard
  -- Our layers round their icon, made the first time one is worn.
  local set = overlay.__pbSet
  if not set then
    set = Kinds.Set(btn, icon, 0)
    overlay.__pbSet = set
  end
  -- The size it is drawn at: small (lifted while pointed at) where it may
  -- be (EuiRestsSmall), else full.
  local small = view.small and EuiRestsSmall(btn, icon, stock)
  view.bigSmall = view.small and not small
  local k = small and MB.RestScale(side, overlay.__pbHover and MB.LIFT_SCALE or MB.REST_SCALE) or 1

  -- At rest (Dimmed or Small), as Postbox's own button rests: small, or
  -- full size, and a step back; in the Color of the kind that decides the
  -- look, as on Postbox's own button (section 1c). Their own chrome around
  -- it (the dark box behind their row's buttons, the Classic ring) is
  -- theirs and stays: their layout pass sets it on every pass.
  local resting = Resting()
  local bright = view.bright
  local gray, tr, tg, tb = Looks.Tint(prefs, row)
  local alpha
  if not resting then
    alpha = euiSkin.saved.alpha or 1
  elseif small then
    alpha = overlay.__pbHover and MB.LIFT_ALPHA or MB.REST_SMALL_ALPHA
  else
    alpha = REST_ALPHA
  end

  if stock then
    -- "Blizzard" here means EllesmereUI's stock look, which is the same art.
    local saved = euiSkin.saved
    btn._upAtlas, btn._overAtlas = saved.up, saved.over
    if saved.up then icon:SetAtlas(saved.up)
    elseif saved.atlas then icon:SetAtlas(saved.atlas)
    elseif saved.texture then icon:SetTexture(saved.texture) end
    icon:SetSize(euiSkin.saved.w, euiSkin.saved.h)
    icon:SetDesaturated(gray)
    icon:SetVertexColor(tr, tg, tb)
    if set.under then set.under:Hide() end
    if set.over then set.over:Hide() end
  else
    -- Their OnEnter/OnLeave/OnMouseDown swap the icon atlas from these two
    -- fields; nil means those scripts stand down, which is exactly what a
    -- replaced texture needs. Restored verbatim on disable. Their icon
    -- stays where they place it; a layer is drawn round it.
    btn._upAtlas, btn._overAtlas = nil, nil
    Kinds.Paint(set, spec, ov, side * k, side * (spec.aspect or 1) * k, gray, tr, tg, tb, alpha, true)
  end
  -- The rect the marker and the count stand on: their icon, or with a
  -- layer the whole picture's rect round it (ours, no art).
  local anchor = icon
  if ov then
    anchor = overlay.__pbRef
    if not anchor then
      anchor = overlay:CreateTexture(nil, "ARTWORK")
      overlay.__pbRef = anchor
    end
    local w = side * k
    anchor:SetSize(w, w * (spec.aspect or 1))
    if anchor.__pbOx ~= -ov.dx * w or anchor.__pbOy ~= -ov.dy * w then
      anchor.__pbOx, anchor.__pbOy = -ov.dx * w, -ov.dy * w
      anchor:ClearAllPoints()
      anchor:SetPoint("CENTER", icon, "CENTER", anchor.__pbOx, anchor.__pbOy)
    end
    anchor:Show()
  elseif overlay.__pbRef then
    overlay.__pbRef:Hide()
  end

  -- A change of size moves (Motion): their icon waits under our copy of
  -- the art, which grows or falls from the size painted last and hands
  -- back. Only where the art was up and is up, on a button on screen. A
  -- kind taking over from another at the same size cross-fades (or, to
  -- another art, is handed over) on the copy the same way, where we draw
  -- both arts and not inside their
  -- ring.
  local mv = EuiMotion(btn, icon)
  local glowing = Glowing()
  local wasK, wasBright, wasAlpha = overlay.__pbK, overlay.__pbBright, overlay.__pbAlpha
  local wasGlow, wasUp = overlay.__pbGlow, overlay.__pbUp
  local wasGray, wasR, wasG, wasB = overlay.__pbGray, overlay.__pbR, overlay.__pbG, overlay.__pbB
  local wasSpec, wasOv = overlay.__pbSpec, overlay.__pbOv
  local tinted = wasGray ~= gray or wasR ~= tr or wasG ~= tg or wasB ~= tb
  local drawn = wasSpec ~= spec or wasOv ~= ov
  local up = view.shown
  local changed = wasK ~= k or wasBright ~= bright or wasGlow ~= glowing or tinted or drawn
  -- Where the glow stands, read before anything moves it (Motion.GlowNow):
  -- a glow that leaves or settles starts from there, not from full.
  local level = Kinds.Pulse(prefs, row)
  local a0 = (changed or mv.pulse.__pbLvl ~= level) and Motion.GlowNow(mv) or nil
  if changed then Motion.Stop(mv) end
  local ours = not stock and not (wasSpec and wasSpec == ICONS.blizzard) and not icon._classicMasked
  local visible = btn:IsVisible()
  local animate = changed and wasUp and up and wasK ~= nil and wasK ~= k and visible and ours
  local cross = changed and not animate and Kinds.fading and wasUp and up and wasK == k and visible and ours
    and npts <= 1
  -- Only where the icon's own look moved does the copy take the stage and
  -- cross-fade (Motion.Faded): a change of glow alone leaves their icon
  -- standing, and the glow moves by itself.
  local fade = Motion.Faded(cross, bright ~= wasBright or tinted or drawn, wasAlpha, alpha, mv)
  overlay.__pbK, overlay.__pbBright, overlay.__pbAlpha, overlay.__pbGlow, overlay.__pbUp = k, bright, alpha, glowing, up
  overlay.__pbGray, overlay.__pbR, overlay.__pbG, overlay.__pbB = gray, tr, tg, tb
  overlay.__pbSpec, overlay.__pbOv = spec, ov
  overlay.__pbHand = alpha
  if animate or fade then
    local move = overlay.__pbMove
    local w, h = side, side * (spec.aspect or 1)
    move:SetFrameLevel(MB.Num(btn:GetFrameLevel(), raised) + 1)
    move:SetSize(w, h)
    move:SetScale(k)
    -- The copy in the new look, its twin in the look before, both placed
    -- as their icon is (fixed: the layer round it).
    Kinds.Paint(move.set, spec, ov, w, h, gray, tr, tg, tb, alpha, true)
    move.Art:SetAlpha(alpha)
    -- (Not where a hand-over cut short keeps the old icon leaving as it
    -- is: Motion.Kept.)
    if not Motion.Kept(mv) then
      local was = wasSpec or spec
      Kinds.Paint(move.twins, was, wasOv, w, side * (was.aspect or 1), wasGray and true or false,
        wasR or 1, wasG or 1, wasB or 1, wasAlpha or alpha, true)
    end
    move:Show()
    Kinds.Alpha(set, 0)
  elseif Motion.Busy(mv) and overlay.__pbMove:IsShown() then
    -- A move under way and nothing changed: the copy keeps the stage (not
    -- for the glow's own motions, which leave their icon as it stands).
    Kinds.Alpha(set, 0)
  else
    Kinds.Alpha(set, alpha)
  end

  -- Shown below, with the motion (Motion.Ground).
  local shadow = btn.__pbMailShadow
  local grounded = (Kinds.Shadow(prefs, row) or small) and true or false
  if grounded then
    if not shadow then
      shadow = btn:CreateTexture(nil, "BACKGROUND", nil, -1)
      shadow:SetPoint("CENTER", icon, "CENTER", 0, -1)
      shadow:SetTexture(MEDIA .. "minimap-glow.tga")
      shadow:SetVertexColor(0, 0, 0)
      shadow:SetAlpha(0.9)
      shadow:Hide()
      btn.__pbMailShadow = shadow
    end
    shadow:SetSize(artW * 1.3 * k, artH * 1.3 * k)
  end

  local glow = EuiGlow(btn, icon)
  local pulse = btn.__pbMailPulse
  Looks.PulseTo(pulse, level)
  local pulseOn = level ~= "off"
  mv.gw, mv.gh = artW * 1.6, artH * 1.6
  glow:SetSize(mv.gw, mv.gh)
  glow:SetVertexColor(Kinds.GlowRGB(prefs, row))
  local glowMove = nil
  if (animate or cross) and glowing ~= (wasGlow and true or false) then glowMove = glowing and "in" or "out" end
  if glowMove then
    -- The motion's (Motion.Play, below).
  elseif Motion.GlowBusy(mv) then
    mv.wantPulse = glowing and pulseOn
  elseif glowing and Motion.Settle(mv, a0, pulseOn) then
    -- Eased back to full from where it stood, its pulse after.
  elseif glowing then
    glow:SetAlpha(1)
    glow:Show()
    if pulseOn then
      if not pulse:IsPlaying() then Motion.Pulse(mv) end
    else
      pulse:Stop()
    end
  else
    pulse:Stop()
    glow:Hide()
  end

  -- Their button gets the arrival's halo too (BuildAlertHalo), on their
  -- icon's centre as the glow is; the swell sizes it as the glow when it
  -- plays (Motion.Swell).
  if not btn.__pbMailAlert then
    btn.__pbMailAlert, btn.__pbMailFlash = BuildAlertHalo(btn)
    btn.__pbMailAlert:SetPoint("CENTER", icon, "CENTER")
  end
  if mv.halo ~= btn.__pbMailAlert then Motion.Halo(mv, btn.__pbMailAlert, btn.__pbMailFlash) end
  -- (Not while it swells: a repaint then, the mailbox opening, would
  -- change its size under it.)
  if not btn.__pbMailFlash:IsPlaying() then btn.__pbMailAlert:SetSize(artW * 1.75, artH * 1.75) end

  -- The count and the alert's mark on our overlay, which sits over their
  -- icon and any ring they dress it in, and goes with the overlay when their
  -- button is handed back. The marker stands on the art drawn
  -- there, by its box: the style's, and on Blizzard their own stock art,
  -- which is the same atlas at the same 19.5 : 15 (their indicator's ratio);
  -- with a layer, the two as one (Kinds.Box) on the picture's rect.
  -- A count comes in once the icon has grown (the motion's end paints it).
  PaintCount(overlay, anchor, side, (animate and k > wasK) and 0 or CountShown(),
    not (animate and k > wasK) and MB._CountMore())
  view.holder, view.anchor, view.side = overlay, anchor, side
  PaintMark(overlay, anchor, side, view.alert, MarkerShape(prefs), MarkerCorner(prefs),
    prefs.markerX, prefs.markerY, MarkerColorMode(prefs), Kinds.Box(spec, ov), prefs.markerSize)

  euiSkin.applied = true
  if animate or cross then
    -- A change the mail made into New mail's glow, with an arrival waiting
    -- for it: the swell comes up with the glow (Motion.Take).
    local swell = Kinds.fading and row == "new" and glowing and pulseOn and Motion.Take()
    local sr, sg, sb
    if swell then sr, sg, sb = Kinds.GlowRGB(prefs, row) end
    Motion.Play(mv, wasK, k, fade or bright ~= wasBright or tinted or drawn, wasGray, wasAlpha or alpha, alpha,
      glowMove, pulseOn, cross, a0, swell, sr, sg, sb, drawn)
  end
  if shadow then Motion.Ground(mv, shadow, small and MB.REST_SHADOW_ALPHA or 0.9, grounded, animate or cross) end
  return true
end

RestoreEuiSkin = function(orphaned)
  if not euiSkin.applied then return end
  euiSkin.applied = false

  local btn = euiSkin.button
  local saved = euiSkin.saved
  if not (btn and saved) then return end
  -- A move under way ends where it stands; its copy goes.
  local overlay = btn.__pbOverlay
  if overlay then
    Motion.Stop(overlay.__pbMotion)
    if overlay.__pbMove then overlay.__pbMove:Hide() end
    overlay.__pbK, overlay.__pbUp, overlay.__pbHover = nil, nil, false
    overlay.__pbSpec, overlay.__pbOv = nil, nil
    -- Our layers round their icon go with it.
    local set = overlay.__pbSet
    if set then
      if set.under then set.under:Hide() end
      if set.over then set.over:Hide() end
    end
  end

  -- Hand their button back its own input. Hidden rather than destroyed:
  -- frames cannot be, and the enable/disable cycle can run repeatedly.
  if btn.__pbOverlay then btn.__pbOverlay:Hide() end
  -- And its visibility, by their own rule: whatever "when to show" kept up
  -- is not left standing for their next layout pass to find. Not for a
  -- button they have replaced, which is theirs to leave where it is.
  if not orphaned then btn:SetShown(MailWaiting() and not EuiHidesMail()) end
  if saved.level then
    btn:SetFrameLevel(saved.level)
    saved.level = nil
  end

  btn._upAtlas, btn._overAtlas = saved.up, saved.over
  local icon = btn._icon
  if icon then
    if saved.up then icon:SetAtlas(saved.up)
    elseif saved.atlas then icon:SetAtlas(saved.atlas)
    elseif saved.texture then icon:SetTexture(saved.texture) end
    icon:SetSize(saved.w, saved.h)
    icon:SetVertexColor(1, 1, 1)
    icon:SetDesaturated(saved.grey and true or false)
    icon:SetAlpha(saved.alpha or 1)
  end
  if btn.__pbMailGlow then
    btn.__pbMailPulse:Stop()
    btn.__pbMailGlow:Hide()
  end
  if btn.__pbMailShadow then btn.__pbMailShadow:Hide() end
end

-- Skin mode starves the Blizzard frame's UPDATE_PENDING_MAIL (see Refresh),
-- which also starves the event-driven half of EllesmereUI's own visibility
-- sync -- so that half is performed here. Their periodic layout passes read
-- HasNewMail() directly; the icon is mostly on the map for more than that,
-- and the overlay's OnHide (EnsureEuiOverlay) keeps a layout pass of
-- theirs from taking that back; Mail waiting here on Hidden, or New mail
-- quieted with Nothing waiting on Hidden, can show less,
-- and the overlay's OnShow keeps a pass of theirs from bringing the button
-- back while it says down.
local function SyncEuiButtonShown()
  local btn = euiSkin.button
  if not (btn and euiSkin.applied) then return end

  local waiting = view.shown and not EuiHidesMail()
  btn:SetShown(waiting)
  -- Off the map, a move has nothing to move.
  if not waiting and btn.__pbOverlay then Motion.Stop(btn.__pbOverlay.__pbMotion) end

  -- EllesmereUI anchors this button only inside its own layout pass, and
  -- only while the button is SHOWN -- their builder gives it no points at
  -- all. So after a login with no unread mail (their sync hid it before
  -- any layout ran) the button has no rect, and showing it here renders it
  -- nowhere. Their layout runs from their hooks on the Blizzard frame: one
  -- Show()/Hide() poke fires it -- sync, then anchor -- and their module
  -- alpha-zeroes that frame, so nothing is seen. Gated on the missing
  -- points, this fires at most once per session; anchors persist once set.
  if waiting and MB.Num(btn:GetNumPoints(), 1) == 0 then
    local mail = DefaultIndicator()
    if mail then
      pcall(mail.Show, mail)
      pcall(mail.Hide, mail)
    end
  end
end

-- The options panel asks this to decide which controls make sense: in skin
-- mode, position and size belong to EllesmereUI.
function MB.IsHostStyled()
  return EuiSkinCandidate() and not euiSkin.fallback
end

-------------------------------------------------------------
-- 4. Position on the rim
-------------------------------------------------------------

-- The visible map's outline: "round", or "box" with its half-height as a
-- fraction of its half-width (1 for a square).
--
-- Round unless somebody says otherwise. GetMinimapShape is the LibDBIcon-era
-- convention ElvUI implements; corner-rounded hybrid shapes are treated as
-- round, which errs toward keeping the button on the visible map edge.
-- EllesmereUI's minimap module defines no shape API at all, so its live
-- profile is read instead -- via Lite.GetAddon, because its SavedVariables
-- global is vestigial and wiped at load. Two things in it are not the stored
-- shape:
--
--   * its Blizzard Style and Classic WoW UI looks always draw the ROUND map,
--     whatever shape is stored ("the stock map is round; the stored shape
--     waits for the EUI look"). Reading the stored "square" there put the
--     corner presets on the square's corners -- off the round map. Its own
--     answer for the session is published on the module namespace;
--   * "rectangular" is the square canvas cropped to a centred 4:3 band -- a
--     box three quarters as tall as it is wide -- not a round map.
--
-- This only places Postbox's OWN button. With EllesmereUI's minimap running,
-- Postbox restyles their mail button and they place it (section 3), on any
-- look; this is the fallback for when that button cannot be found.
local RECT_HEIGHT = 192 / 256

local function MinimapOutline()
  if type(_G.GetMinimapShape) == "function" then
    local ok, shape = pcall(_G.GetMinimapShape)
    if ok and type(shape) == "string" then
      if shape == "SQUARE" then return "box", 1 end
      return "round"
    end
  end
  local host = _G.EllesmereUI
  local mod = type(host) == "table" and type(host._ModuleNS) == "table"
    and host._ModuleNS.EllesmereUIMinimap or nil
  if type(mod) == "table" and type(mod.MinimapBlizz) == "function" then
    local ok, stock = pcall(mod.MinimapBlizz)
    if ok and stock == true then return "round" end
  end
  local mm = EuiMinimapProfile()
  if mm then
    local shape = mm.shape or "square"
    if shape == "square" then return "box", 1 end
    if shape == "rectangular" then return "box", RECT_HEIGHT end
  end
  return "round"
end

-- The angle the button actually sits at: the corner preset's, or the
-- shift-dragged one when the position is CUSTOM.
local function CurrentAngle()
  local prefs = Settings()
  local preset = POSITION_ANGLES[prefs.position]
  if preset then return preset end
  return tonumber(prefs.angle) or DEFAULTS.angle
end

-- Where the icon hangs (2.1, Options > Minimap: Anchor, Position, Offset).
-- Anchor is read from what 2.0 already saved, plus one key: BLIZZARD and
-- FREE are their positions; every other position is the minimap, inside
-- its edge, or outside it where `ring` is "outer". So a profile from
-- before reads Inside Minimap at the corner or angle it had, and 2.0.0
-- reads a 2.1 profile's Outside as Inside at the same angle.
--
--   Inside Minimap   MB.RimPoint's rule: the icon's middle half its side
--                    plus 2 in from the map's edge, on the ray at `angle`.
--   Outside Minimap  the same ray, the icon's middle half its side plus 2
--                    past the ring's outer edge: on a round map the
--                    game's ring art reaches RIM_BAND of the radius past
--                    the map's own edge (measured on WoW Forever, along
--                    five rays of a screenshot: the map's edge 113 px from
--                    the middle, the ring's outer edge 123.5, a band of
--                    0.093; Retail's is not measured and takes the same
--                    share); a box (ElvUI's,
--                    EllesmereUI's) has no band. Outside, the button
--                    stands OUTER_LEVEL over the minimap's own level, not
--                    ICON_LEVEL: still over the map's frame, which takes
--                    the mouse over its whole square (the four corners
--                    outside lie inside it), so the icon keeps its hover,
--                    clicks and Shift-drag; and under any of the game's
--                    buttons on the ring (tracking, zoom, WoW Forever's day
--                    and night) that the game raised higher than that,
--                    which then keep the top and their clicks. Only our
--                    own button's level is set; no other frame is read,
--                    moved or re-levelled. An Offset that pulls the icon's
--                    middle back over the map (MB.PastEdge false) gives it
--                    ICON_LEVEL, as inside: over the map's pins and layers.
--   Offset           `placeX`, `placeY`, map units from that spot (and
--                    from the game's mail frame on Blizzard's default),
--                    PLACE_MIN to PLACE_MAX; none on Anywhere on screen,
--                    where the drag is the place. A drag sets it back to 0.
MB.RIM_BAND, MB.OUTER_LEVEL = 0.09, 1
MB.PLACE_MIN, MB.PLACE_MAX = -40, 40
MB.ANCHORS = { "BLIZZARD", "INSIDE", "OUTSIDE", "FREE" }
MB.PLACE_CORNERS = { "TOPRIGHT", "TOPLEFT", "BOTTOMRIGHT", "BOTTOMLEFT", "CUSTOM" }

-- An Offset as it is drawn: a whole number in the range, 0 for anything
-- else (nil, unset).
function MB.PlaceOffset(v)
  v = tonumber(v)
  if not v or v ~= v then return 0 end
  v = math.floor(v + 0.5)
  if v < MB.PLACE_MIN then return MB.PLACE_MIN end
  if v > MB.PLACE_MAX then return MB.PLACE_MAX end
  return v
end

-- The Anchor `prefs` (the saved settings, read as they are) stand for.
function MB.AnchorOf(prefs)
  local position = prefs.position
  if position == "DETACHED" or prefs.detached == true then return "FREE" end
  if position == "BLIZZARD" or position == "FREE" then return position end
  return prefs.ring == "outer" and "OUTSIDE" or "INSIDE"
end

-- The corner preset at `angle`, else CUSTOM.
function MB.CornerOf(angle)
  for i = 1, 4 do
    local id = MB.PLACE_CORNERS[i]
    if POSITION_ANGLES[id] == angle then return id end
  end
  return "CUSTOM"
end

-- How far the ring's art reaches past a map of `radius` in `outline`.
function MB.RimBand(radius, outline)
  return (outline ~= "box") and radius * MB.RIM_BAND or 0
end

-- The rim point for the current angle: the ray from the minimap centre out to
-- the rim -- the circle's radius, or for a box the ray's exit through it (the
-- nearer of the side and the top/bottom it is heading for; for a square that
-- is radius / the larger direction component) -- then pulled back inside by
-- half the button plus a hair. This is an INDICATOR that lives inside the map,
-- not an addon launcher riding the edge.
-- The same rule as a pure function, for a map of `radius` (the options'
-- preview draws one, MB.StagePoint): `angle` in degrees, the outline as
-- MinimapOutline gives it, the icon's side `size`. `outer`: Outside
-- Minimap's ring, the same ray past the edge and `band` (MB.RimBand).
function MB.RimPoint(radius, angle, outline, height, size, outer, band)
  local radians = math.rad(angle)
  local cos, sin = math.cos(radians), math.sin(radians)

  local reach = radius
  if outline == "box" then
    local ac, as = math.abs(cos), math.abs(sin)
    local across = ac > 1e-6 and radius / ac or math.huge
    local up = as > 1e-6 and (radius * height) / as or math.huge
    reach = math.min(across, up)
  end

  if outer then
    reach = reach + (band or 0) + (size / 2 + 2)
  else
    reach = math.max(0, reach - (size / 2 + 2))
  end
  return cos * reach, sin * reach
end

-- `prefs`: the settings where the caller holds them (a Reposition runs on
-- every repaint; reading them again costs a store walk).
local function RimOffset(minimap, prefs)
  local radius = MB.Num(minimap:GetWidth(), 140) / 2
  local outline, height = MinimapOutline()
  if (prefs or Settings()).ring == "outer" then
    return MB.RimPoint(radius, CurrentAngle(), outline, height, IconSize(), true, MB.RimBand(radius, outline))
  end
  return MB.RimPoint(radius, CurrentAngle(), outline, height, IconSize())
end

-- Which ring the point dx, dy (map units from the minimap's middle) is
-- nearer, the icon's middle on each at that angle: "INSIDE" or "OUTSIDE",
-- or nil where it is farther than the icon's side from both (a drag there
-- lets the icon go free). Run only while a drag lasts.
function MB.NearRing(minimap, dx, dy)
  local radius = MB.Num(minimap:GetWidth(), 140) / 2
  local outline, height = MinimapOutline()
  local size = IconSize()
  local angle = math.deg(math.atan2(dy, dx)) % 360
  local ix, iy = MB.RimPoint(radius, angle, outline, height, size)
  local ox, oy = MB.RimPoint(radius, angle, outline, height, size, true, MB.RimBand(radius, outline))
  local din = (dx - ix) * (dx - ix) + (dy - iy) * (dy - iy)
  local dout = (dx - ox) * (dx - ox) + (dy - oy) * (dy - oy)
  if math.min(din, dout) > size * size then return nil end
  return (dout < din) and "OUTSIDE" or "INSIDE"
end

-- Whether x, y (map units from the minimap's middle) lies past the map's
-- own edge, the outline RimPoint reaches: a round map's circle, or a box's
-- sides. Run only where an Offset moves an Outside icon (Reposition).
function MB.PastEdge(minimap, x, y)
  local radius = MB.Num(minimap:GetWidth(), 140) / 2
  local outline, height = MinimapOutline()
  if outline == "box" then
    local up = radius * height
    return x > radius or x < -radius or y > up or y < -up
  end
  return x * x + y * y > radius * radius
end

-- The button's level (MB.ICON_LEVEL) and, over its art holder, the frame
-- the marker and the count stand on (Build). `low`: Outside Minimap's,
-- OUTER_LEVEL over the map's own (section 4, above).
local function Lift(button, minimap, low)
  local want = MB.Num(minimap:GetFrameLevel(), 2)
  want = want + (low and MB.OUTER_LEVEL or MB.ICON_LEVEL)
  button:SetFrameLevel(want)
  local level = MB.Num(button:GetFrameLevel(), want)
  if button.art then button.art:SetFrameLevel(level + 1) end
  if button.over then button.over:SetFrameLevel(level + 2) end
end

local function Reposition(button)
  local minimap = _G.Minimap
  if not (button and minimap) then return end

  local prefs = NormalizeSettings(Settings())
  -- The Offset (section 4): from the spot Anchor and Position give, none
  -- on Anywhere on screen. Unset (every profile until one is set), 0.
  local px, py = 0, 0
  if prefs.placeX ~= nil or prefs.placeY ~= nil then
    px, py = MB.PlaceOffset(prefs.placeX), MB.PlaceOffset(prefs.placeY)
  end

  -- BLIZZARD: sit exactly where the default indicator sits, by anchoring to
  -- it -- the host UI keeps owning WHERE mail shows and we only own how it
  -- looks. The frame stays anchorable while hidden (our suppression hides
  -- it, its anchors survive). A client without the frame falls through to
  -- the rim so the icon is never lost.
  if prefs.position == "BLIZZARD" then
    local mail = DefaultIndicator()
    if mail then
      button:ClearAllPoints()
      button:SetPoint("CENTER", mail, "CENTER", px, py)
      Lift(button, minimap)
      return
    end
  end

  local x, y, low
  if prefs.position == "FREE" then
    x, y = tonumber(prefs.offsetX), tonumber(prefs.offsetY)
    if not (x and y) then
      -- First switch to FREE: hold the exact spot the icon already
      -- occupies, so the mode change moves nothing until the player drags.
      x, y = RimOffset(minimap, prefs)
      prefs.offsetX, prefs.offsetY = x, y
    end
  else
    x, y = RimOffset(minimap, prefs)
    low = prefs.ring == "outer" and prefs.position ~= "BLIZZARD"
    if px ~= 0 or py ~= 0 then
      x, y = x + px, y + py
      -- Outside, an Offset back over the map: the usual level there.
      if low then low = MB.PastEdge(minimap, x, y) end
    end
  end

  button:ClearAllPoints()
  button:SetPoint("CENTER", minimap, "CENTER", x, y)
  Lift(button, minimap, low)
end

-------------------------------------------------------------
-- 5. Look
-------------------------------------------------------------

local function ApplyLook(button)
  local prefs = Settings()
  local size = IconSize()
  button:SetSize(size, size)
  -- The art holder and the marker's holder track the button's size; the
  -- textures inside them are sized from the same number below, so all
  -- stay in step.
  local art, over = button.art, button.over
  art:SetSize(size, size)
  over:SetSize(size, size)

  -- What the kind that decides the look wears (section 1d): the style, or
  -- the kind's own icon (another style, the style with a layer, an art of
  -- its own).
  Kinds.host = "own"
  local row = view.row
  local spec, ov = Kinds.Resolve(prefs, row, "own")
  local icon, twin, ref = button.icon, button.twin, button.ref
  local h = size * (spec.aspect or 1)
  twin:SetSize(size, h)
  -- The icon's rect at full size, never scaled: the marker and the count
  -- stand on it exactly where they stood on the icon itself.
  ref:SetSize(size, h)

  -- The art in the Color of the kind that decides the look (section 1c):
  -- as painted, or gray and multiplied by the color. The glow wears that
  -- kind's Glow color (below).
  local gray, tr, tg, tb = Looks.Tint(prefs, row)
  -- Its size: small (lifted while pointed at) on Small, else full; the art
  -- holder is scaled, round its centre.
  local resting, small, bright = Resting(), view.small, view.bright
  view.bigSmall = false
  local hover = small and button.__pbHover
  local k = small and MB.RestScale(size, hover and MB.LIFT_SCALE or MB.REST_SCALE) or 1
  local alpha = (not resting and 1) or (small and (hover and MB.LIFT_ALPHA or MB.REST_SMALL_ALPHA)) or REST_ALPHA
  local glowing = Glowing()
  local level = Kinds.Pulse(prefs, row)
  local pulseOn = level ~= "off"

  -- A change of size moves (Motion): from the size painted last, where the
  -- art was up and is up, on a button on the map. A change of color
  -- cross-fades within it, the twin wearing the look before; a change of
  -- art (or layer) is handed over, the old icon gone before the new one
  -- comes (Motion.Play's `through`). A kind of mail taking over from
  -- another at the same size does the same (CROSS, or the hand-over)
  -- where Postbox draws both arts and the change came from the mail, not
  -- from a setting (Kinds.fading); anything else is drawn at once.
  local mv = button.mv
  local wasK, wasBright, wasAlpha, wasGlow, wasUp = button.__pbK, button.__pbBright, button.__pbAlpha,
    button.__pbGlow, button.__pbUp
  local wasGray, wasR, wasG, wasB = button.__pbGray, button.__pbR, button.__pbG, button.__pbB
  local wasSpec, wasOv = button.__pbSpec, button.__pbOv
  local tinted = wasGray ~= gray or wasR ~= tr or wasG ~= tg or wasB ~= tb
  local drawn = wasSpec ~= spec or wasOv ~= ov
  local up = view.shown
  local changed = wasK ~= k or wasBright ~= bright or wasGlow ~= glowing or tinted or drawn
  -- Where the glow stands, read before anything moves it (Motion.GlowNow):
  -- a glow that leaves or settles starts from there, not from full.
  local a0 = (changed or button.pulse.__pbLvl ~= level) and Motion.GlowNow(mv) or nil
  if changed then Motion.Stop(mv) end
  Looks.PulseTo(button.pulse, level)
  local shown = button:IsShown()
  local animate = changed and wasUp and up and wasK ~= nil and wasK ~= k and shown
  local cross = changed and not animate and Kinds.fading and wasUp and up and wasK == k and shown
    and not spec.atlas and not (wasSpec and wasSpec.atlas)
  button.__pbK, button.__pbBright, button.__pbAlpha, button.__pbGlow, button.__pbUp = k, bright, alpha, glowing, up
  button.__pbGray, button.__pbR, button.__pbG, button.__pbB = gray, tr, tg, tb
  button.__pbSpec, button.__pbOv = spec, ov

  art:SetScale(k)
  Kinds.Paint(button.set, spec, ov, size, h, gray, tr, tg, tb, alpha, false)
  icon:SetAlpha(alpha)
  if not Motion.Busy(mv) then Kinds.Hide(button.twins) end

  -- The glow is the Glowing look's, in its kind's Glow color: it rests
  -- with the icon, and a marker has none.
  local glow = button.glow
  mv.gw, mv.gh = size * GLOW_SCALE, size * GLOW_SCALE
  glow:SetSize(mv.gw, mv.gh)
  glow:SetVertexColor(Kinds.GlowRGB(prefs, row))
  local glowMove = nil
  if (animate or cross) and glowing ~= (wasGlow and true or false) then glowMove = glowing and "in" or "out" end
  if glowMove then
    -- The motion's (Motion.Play, below).
  elseif Motion.GlowBusy(mv) then
    mv.wantPulse = glowing and pulseOn
  elseif glowing and Motion.Settle(mv, a0, pulseOn) then
    -- Eased back to full from where it stood, its pulse after.
  elseif glowing then
    glow:SetAlpha(1)
    glow:Show()
    if pulseOn then
      if not button.pulse:IsPlaying() then Motion.Pulse(mv) end
    else
      button.pulse:Stop()
    end
  else
    button.pulse:Stop()
    glow:Hide()
  end

  -- The shadow is the glow art in black at normal blend, a touch smaller
  -- and nudged down -- grounding rather than radiance. No pulse. Under the
  -- small icon always, lighter: the ground that holds it on snow. Shown
  -- below, with the motion (Motion.Ground).
  local shadow = button.shadow
  shadow:SetSize(size * 1.8, size * 1.8)

  -- The count at full size only, coming in once a grow is over (the
  -- motion's end paints it); the marker on the full-size rect, over the art
  -- and never scaled with it, on the art's box (with a layer, the two as
  -- one: Kinds.Box).
  PaintCount(over, ref, size, (animate and k > wasK) and 0 or CountShown(),
    not (animate and k > wasK) and MB._CountMore())
  view.holder, view.anchor, view.side = over, ref, size
  PaintMark(over, ref, size, view.alert, MarkerShape(prefs), MarkerCorner(prefs),
    prefs.markerX, prefs.markerY, MarkerColorMode(prefs), Kinds.Box(spec, ov), prefs.markerSize)

  Reposition(button)
  if animate or cross then
    -- The twin in the look before: its art, layer, color and place. Not
    -- where a kind takes over on the same look (Motion.Faded): the icon
    -- stands, and only the glow moves. Nor where a hand-over cut short
    -- keeps the old icon leaving as it is (Motion.Kept).
    local fade = Motion.Faded(cross, bright ~= wasBright or tinted or drawn, wasAlpha, alpha, mv)
    if (animate or fade) and not Motion.Kept(mv) then
      local was = wasSpec or spec
      Kinds.Paint(button.twins, was, wasOv, size, size * (was.aspect or 1), wasGray and true or false, wasR or 1,
        wasG or 1, wasB or 1, wasAlpha or alpha, false)
    end
    -- A change the mail made into New mail's glow, with an arrival waiting
    -- for it: the swell comes up with the glow (Motion.Take).
    local swell = Kinds.fading and row == "new" and glowing and pulseOn and Motion.Take()
    local sr, sg, sb
    if swell then sr, sg, sb = Kinds.GlowRGB(prefs, row) end
    Motion.Play(mv, wasK, k, fade or bright ~= wasBright or tinted or drawn, wasGray, wasAlpha or alpha, alpha,
      glowMove, pulseOn, cross, a0, swell, sr, sg, sb, drawn)
  end
  Motion.Ground(mv, shadow, small and MB.REST_SHADOW_ALPHA or 0.9, (Kinds.Shadow(prefs, row) or small) and true
    or false, animate or cross)
end

-------------------------------------------------------------
-- 6. The button
-------------------------------------------------------------

-- The gestures, in their house order, each on a line of its own, grey;
-- each only while it is TRUE: the click goes when Mail Memory is off, and
-- at a mailbox it opens the character list (MailMemory, MM.Toggle) and
-- says so; the move goes while the position is locked, and the Alt-click
-- always says which way it toggles. Listed once for each combination and
-- kept (twelve at most), so a hover builds nothing.
MB._gestureLines = {}

-- Whether a mailbox is open, where a click opens the character list.
function MB.AtMailbox()
  local UI = ns.MailboxUI
  local st = UI and UI._state
  return (st and st.mailboxOpen) and true or false
end

-- `quiet`: 1 while a kind above Nothing waiting shows (Alt-click quiets
-- it), 2 while the icon is quieted (Alt-click ends the quiet), else 0:
-- the Alt line only
-- while it would act. Shift's, Ctrl's (the lock), then Alt's, as the house
-- table orders them.
function MB.GestureLines(memory, hostMode, locked, atBox, quiet)
  if hostMode then locked = false end
  quiet = (memory and not atBox and quiet) or 0
  local k = (memory and 1 or 0) + (hostMode and 2 or 0) + (locked and 4 or 0) + (atBox and 8 or 0) + quiet * 16
  local lines = MB._gestureLines[k]
  if not lines then
    lines = {}
    if memory then lines[#lines + 1] = L[atBox and "MINIMAP_TIP_PICKER" or "MINIMAP_TIP_MEMORY"] end
    lines[#lines + 1] = L["MINIMAP_TIP_OPTIONS"]
    -- Moving and locking are Postbox's to offer only on Postbox's own icon.
    if not hostMode and not locked then lines[#lines + 1] = L["MINIMAP_TIP_MOVE"] end
    if not hostMode then
      lines[#lines + 1] = L[locked and "MINIMAP_TIP_UNLOCK" or "MINIMAP_TIP_LOCK"]
    end
    if quiet > 0 then lines[#lines + 1] = L[quiet == 2 and "MINIMAP_TIP_UNQUIET_ANY" or "MINIMAP_TIP_QUIET"] end
    MB._gestureLines[k] = lines
  end
  return lines
end

-- The addon compartment's gesture line, by the icon's rules: its click
-- (Mail Memory, or the character list at a mailbox) only while Mail Memory
-- is on, then the options. One line, as the compartment shows it
-- (Theme.TipHint parts it at its dots); made once for each of the three
-- and kept.
MB._compartmentHint = {}

function MB.CompartmentHint()
  local k = MemoryOn() and (MB.AtMailbox() and 2 or 1) or 0
  local hint = MB._compartmentHint[k]
  if not hint then
    if k == 1 then
      hint = L["COMPARTMENT_TIP"]
    elseif k == 2 then
      hint = L["MINIMAP_TIP_PICKER"] .. " · " .. L["MINIMAP_TIP_OPTIONS"]
    else
      hint = L["MINIMAP_TIP_OPTIONS"]
    end
    MB._compartmentHint[k] = hint
  end
  return hint
end

-- A look at the tooltip is a look at the icon: Mail Memory's warnings move
-- with the clock, so the reading is made again here, and the icon repainted
-- only when something it shows has changed. Where only the number moved
-- (an auction noted, a mail taken at the mailbox) only the number is
-- painted, on the art that is up: the icon, its glow and its place are
-- left as they stand, so the icon holds still while its count changes.
-- Whether a pass of EllesmereUI's has dressed their button again since it
-- was skinned (their WoW Forever header look sets its art and hover fields
-- on each of their passes): then it is skinned again whole, as every
-- reading used to.
local function HostRedressed()
  local btn = euiSkin.applied and euiSkin.button
  if not btn then return false end
  local saved = euiSkin.saved
  local overlay = btn.__pbOverlay
  local want = (overlay and overlay.__pbSpec == ICONS.blizzard and saved) and saved.up or nil
  return btn._upAtlas ~= want
end

-- The icon's last repaints this session, for /postbox debug (MB.Diagnose):
-- when, which kind -- "whole" (Refresh, and why), "count" (the number alone),
-- "event" (a pending-mail event before the icon was painted), "flash" (the
-- arrival halo) -- and the unread flag, shown and the number before and
-- after. Eight records made once and written over in turn: a repaint
-- builds nothing. Read only by the debug line; nothing is saved.
do
  local SIZE = 8
  local log = { n = 0 }
  for i = 1, SIZE do
    log[i] = { at = 0, g = 0, kind = false, lit0 = false, lit1 = false, shown0 = false, shown1 = false,
      n0 = 0, n1 = 0, red = false }
  end
  MB.PaintLog = log

  function log.Note(kind, lit0, shown0, n0, red)
    local n = log.n + 1
    log.n = n
    local e = log[(n - 1) % SIZE + 1]
    e.at, e.g = time(), type(GetTime) == "function" and GetTime() or 0
    e.kind, e.lit0, e.shown0, e.n0, e.red = kind, lit0 and true or false, shown0 and true or false, n0 or 0, red and true or false
    e.lit1, e.shown1, e.n1 = view.lit and true or false, view.shown and true or false, view.count or 0
  end

  local function YN(v) return v and "y" or "n" end

  -- -> the repaints, newest first, one line each, after a line break each.
  function log.Lines()
    local out = ""
    for k = 0, math.min(log.n, SIZE) - 1 do
      local e = log[(log.n - 1 - k) % SIZE + 1]
      out = out .. string.format("\n  icon %s.%02d %s | flag %s>%s shown %s>%s count %d>%d%s",
        date("%H:%M:%S", e.at), math.floor((e.g % 1) * 100), tostring(e.kind), YN(e.lit0), YN(e.lit1),
        YN(e.shown0), YN(e.shown1), e.n0, e.n1, e.red and " | their art again" or "")
    end
    return out
  end
end

-- s33 mmcount. The game can report its unread flag down and up again around
-- an auction house notice; answered at once, the whole icon went and came
-- back, its pulse starting again. So a drop away from a mailbox, with the
-- icon painted, is held: the icon is left as it is and ONE one-shot check
-- runs HOLD seconds later (MB._HoldCheck). Still down then: the icon comes
-- down as before. Up again: nothing was written. At a mailbox, and for
-- HOLD_CLOSE seconds after one closed (the client churns its pending state
-- as a mailbox closes; MailMemory's CLOSE_SETTLE), there is no hold: mail
-- read or taken there brings the icon down at once.
MB.HOLD, MB.HOLD_CLOSE = 0.5, 5

local function Reevaluate()
  local lit, shown, alert, count, look, row = view.lit, view.shown, view.alert, view.count, view.look, view.row
  local more, quiet = view.more, view.quiet
  Evaluate()
  local hold = MB._hold
  if lit and not view.lit and not hold.on and not hold.checked and view.holder and not MB.AtMailbox() then
    local Memory = ns.MailMemory
    local closed = Memory and type(Memory.ClosedAt) == "function" and Memory.ClosedAt() or 0
    if closed <= 0 or time() - closed >= MB.HOLD_CLOSE then
      hold.on = true
      Evaluate()
      MB.PaintLog.Note("held", lit, shown, count, false)
      if not hold.armed then
        hold.armed = true
        C_Timer.After(MB.HOLD, MB._HoldCheck)
      end
    end
  end
  -- The kind that decides moving counts too: it brings its own icon and
  -- Color, even at the same look (section 1d).
  local moved = view.lit ~= lit or view.shown ~= shown or view.alert ~= alert or view.look ~= look
    or view.row ~= row
  local redressed = false
  if not moved then
    redressed = HostRedressed()
  end
  if moved or redressed then
    MB.PaintLog.Note("whole", lit, shown, count, redressed)
    -- A change the mail made: a kind taking over cross-fades (Kinds.fading).
    Kinds.fading = true
    MB.Refresh()
    Kinds.fading = false
  elseif view.count ~= count or view.more ~= more or view.quiet ~= quiet then
    -- The number, or its "+" coming or going (view.more), or the number
    -- put away or back as the icon is quieted or the quiet ends (CountShown).
    MB.PaintLog.Note("count", lit, shown, count, false)
    if view.holder then
      PaintCount(view.holder, view.anchor, view.side, CountShown(), MB._CountMore())
    else
      MB.Refresh()
    end
  end
end

-- The held drop's one check (Reevaluate): the flag read again, and the
-- icon taken down only where it is still down.
function MB._HoldCheck()
  local hold = MB._hold
  hold.armed = false
  if not hold.on then return end
  hold.on = false
  if MailWaiting() then
    MB.PaintLog.Note("held, flag back", view.lit, view.shown, view.count, false)
    return
  end
  MB.PaintLog.Note("held, flag down", view.lit, view.shown, view.count, false)
  -- Checked: this reading takes the icon down, not holds it again.
  hold.checked = true
  Reevaluate()
  hold.checked = false
end

-- Alt-click on the icon (Postbox's own, or the overlay on EllesmereUI's):
-- while any kind above Nothing waiting shows (New mail, Mail waiting here,
-- Mail on other characters), quiet it until more mail comes (MailMemory,
-- MM.Quiet: one saved time, nothing marked read, nothing sent), the icon
-- then wearing Nothing waiting's look (Evaluate); while it is quieted, end
-- the quiet, so it shows what it would have shown; otherwise nothing,
-- Remember mailboxes off and at a mailbox included. The icon is read again
-- first, so the click acts on what it shows now. Answers whether it acted.
function MB.QuietClick()
  local Memory = ns.MailMemory
  if not (MemoryOn() and Memory and type(Memory.Quiet) == "function") or MB.AtMailbox() then return false end
  -- No arrival's swell on the way: a click is not mail arriving.
  Motion.wantAt = nil
  Reevaluate()
  if view.quiet then
    Memory.Quiet(false)
  elseif view.row ~= "none" then
    Memory.Quiet(true)
  else
    return false
  end
  Reevaluate()
  return true
end

-- The tooltip's form is the one the addon's hover tooltips share: a title
-- line; facts as a muted label with a bright value; a warning in the warning
-- tone; the gestures last, muted, in their house order, one to a line. Its
-- content is this character's mailbox as Mail Memory knows it, under a
-- line naming whose it is -- what arrived, what waits and what the server
-- refused, each with who from; this character's own warning; how old that
-- knowledge is -- and, when another character has mail waiting or close to
-- being lost, one line for each of those characters. Nothing here builds a
-- table: the helpers are made once, and the lists read are Mail Memory's.
local TIP = {
  MUTED = 0.7,         -- a fact's label, a heading, "and N more": the house gray (Theme.TIP_MUTED)
  SENDERS = 3,         -- senders listed under a fact before "and N more"
  ARRIVALS = 5,        -- arrivals listed by item
  CHARACTERS = 6,      -- characters listed before "and N more"
  INDENT = "   ",
  -- The line under mail the game has not listed yet, "The game lists 100
  -- mails at a time.": units further from that line than the game spaces
  -- its lines (negative: closer). 0: as the game spaces them.
  UNLISTED_GAP = 0,
  -- The room above "Last seen", in units, between it and the box's facts
  -- (Theme.TipRoom): set apart as how old those facts are, still well under
  -- the blank line before the gestures. The game's own spacing is 2.
  SEEN_ROOM = 8,
  seen = {},           -- the one-field snapshot MailMemory.AgeText reads
  quietSeen = {},      -- the same, for how long ago New mail was quieted
  altSeen = {},        -- the same, for another character's line (TIP.AltSeen)
  mode = "any",        -- Warn about, read as each showing begins (TIP.Warned, TIP.WarningText)
}

-- `tone`: a palette token for the whole line ("warning"), inked for the
-- tooltip, which stays dark in Light mode.
function TIP.Fact(label, value, tone)
  value = tostring(value)
  if tone then
    local r, g, b = ns.Theme.Ink(tone, "tooltip")
    GameTooltip:AddDoubleLine(label, value, r, g, b, r, g, b)
  else
    GameTooltip:AddDoubleLine(label, value, TIP.MUTED, TIP.MUTED, TIP.MUTED, 1, 1, 1)
  end
end

-- A warning's own words on a line of their own, in the warning tone; nothing
-- for none.
function TIP.Warning(text)
  if not text then return end
  local r, g, b = ns.Theme.Ink("warning", "tooltip")
  GameTooltip:AddLine(text, r, g, b, true)
end

function TIP.More(n, indent)
  local text = string.format(L["MEMORY_WAITING_MORE"], n)
  if indent then text = TIP.INDENT .. text end
  GameTooltip:AddLine(text, TIP.MUTED, TIP.MUTED, TIP.MUTED)
end

-- Under a fact, who it is from: the biggest few, indented and muted.
function TIP.Senders(groups)
  if not groups then return end
  local shown = math.min(#groups, TIP.SENDERS)
  local m = TIP.MUTED
  for i = 1, shown do
    GameTooltip:AddDoubleLine(TIP.INDENT .. groups[i].name, "x" .. groups[i].count, m, m, m, m, m, m)
  end
  if #groups > shown then TIP.More(#groups - shown, true) end
end

-- Warn about's choice while either warning is on -- the chat line at login
-- ticked (MailboxUI's warnAtLogin) or the marker's Shape not Off
-- (MarkerOn) -- else "off": the tooltip's words have no switch of their
-- own, and say nothing once both warnings are switched off. Read once a
-- showing.
function TIP.Warned()
  local UI = ns.MailboxUI
  local chat = UI and type(UI.GetOption) == "function" and UI.GetOption("warnAtLogin")
  if not (chat or MarkerOn()) then return "off" end
  return WarnMode()
end

-- A character's warning, in words, by Warn about's rule (MM.Warns, read
-- once a showing into TIP.mode), as the marker and the login line have it:
-- nothing while both are off (TIP.Warned); under Deleted, only mail that would
-- be, in the login line's words for it (`goneText`); otherwise `text`.
function TIP.WarningText(Memory, st)
  local warns = Memory and Memory.Warns
  if not (warns and warns(st, TIP.mode)) then return nil end
  if TIP.mode == "deleted" then return st.goneText end
  return st.text
end

-- One character's left-hand side: its name, and while Mail Memory warns
-- about it, the warning's own words (the soonest expiry, or how long mail
-- on its way has gone unopened) after it in the warning tone. The count is
-- the right-hand side on every row, so the counts stand in one column.
function TIP.CharacterName(Memory, st)
  -- Inked on the tooltip it is read on, the name's class colour and realm
  -- as the warning: in Light mode the palette's tones are the light
  -- paper's, and the tooltip stays dark.
  local name = Memory.ClassName(st.realm, st.name, nil, "tooltip")
  local warning = TIP.WarningText(Memory, st)
  -- s41 f113 P01: how old its count is, "Last seen 3h ago", muted after the
  -- name, in the words the own box's Last seen says it (the label joined to
  -- the age).
  local seen = TIP.AltSeen(Memory, st, warning)
  if seen then name = name .. "  " .. seen end
  if not warning then return name end
  return name .. "  " .. ns.Theme.Colorize("warning", warning, "tooltip")
end

-- s41 f113 P01. Memory, st, warning -> "Last seen 3h ago" in the muted
-- tone (Theme.TipTone, the house gray its label wears on the own box's
-- line), or nil: for a character whose box was never seen, and where the
-- warning shown after it already says how long the box has gone unopened
-- ("mailbox last opened 24 days ago", st.unseenDays), which would say the
-- age twice. The age is MailMemory.AgeText's, through the one table kept for
-- it (TIP.altSeen).
function TIP.AltSeen(Memory, st, warning)
  local at = st.seenAt
  if not at or type(Memory.AgeText) ~= "function" then return nil end
  if warning and st.unseenDays and TIP.mode ~= "deleted" then return nil end
  TIP.altSeen.seenAt = at
  return ns.Theme.TipTone("muted", L["MINIMAP_TIP_SEEN"] .. " " .. Memory.AgeText(TIP.altSeen))
end

-- Memory -> this character's own line of MailMemory.Characters (its name,
-- realm, warning), or nil.
function TIP.Me(Memory)
  if not (Memory and type(Memory.Characters) == "function") then return nil end
  local list = Memory.Characters()
  for i = 1, #list do
    if list[i].me then return list[i] end
  end
  return nil
end

-- Memory, me -> the line that says whose mailbox the facts under it are:
-- "Avara's mailbox", muted as a heading, the name in its class colour.
-- The name is Mail Memory's own for this character where it has one.
function TIP.Heading(Memory, me)
  local realm, name = me and me.realm, me and me.name
  if not name then
    -- Forever: the ruleset and the full name.
    realm = ns.Helpers.PlayerRealm()
    name = ns.Helpers.PlayerName()
    if IsSecret(name) or IsSecret(realm) then name = nil end
  end
  if not name then return end
  local who = (Memory and type(Memory.ClassName) == "function") and Memory.ClassName(realm, name, true, "tooltip")
    or tostring(name)
  GameTooltip:AddLine(string.format(L["MINIMAP_TIP_MAILBOX"], who), TIP.MUTED, TIP.MUTED, TIP.MUTED)
end

-- f205 M41. Memory, state (MailMemory.MailboxSummary) -> whether it said,
-- while the box's count wears a "+", why: each cause one muted line, as
-- "Nothing waiting." is, two at most (MailMemory.MoreWhy), and under
-- auctions ended unheard the AH Ended line's note, set in. Nothing for a
-- "?" (its own line, under Last seen) or no "+".
function TIP.Why(Memory, state)
  local why = state.more == true and tonumber(state.moreWhy) or 0
  if why == 0 or type(Memory.MoreWhy) ~= "function" then return false end
  local said = false
  for k = 1, 2 do
    local line, note = Memory.MoreWhy(why, k)
    if not line then break end
    GameTooltip:AddLine(line, TIP.MUTED, TIP.MUTED, TIP.MUTED)
    if note then ns.Theme.TipNote(TIP.INDENT .. note) end
    said = true
  end
  return said
end

-- st (one of MailMemory.Characters) -> whether its box holds mail, as
-- the icon's number and Mail Memory's list count it (MailMemory.HasMail):
-- the tally's `count` (the mail to collect and the Done mail kept), or
-- mail that came uncounted.
function TIP.InBox(st)
  return (tonumber(st.count) or 0) > 0 or st.uncounted == true
end

-- The other characters with something to say, warnings first --
-- MailMemory.Characters' own order: shown when another character's box
-- holds mail or it has a warning (the expiry alert must be able to say
-- whose), each with its whole box, the tally's `count`: the number the
-- icon's All characters adds up and Mail Memory's list says for it, Done
-- mail included. This character is the heading above (In the mailbox),
-- never a line here; the hidden ones say nothing.
function TIP.Characters(Memory)
  if not (Memory and type(Memory.Characters) == "function") then return end
  local list = Memory.Characters()
  local others = false
  local warns = Memory.Warns
  local mode = TIP.mode
  -- Mail that came uncounted is mail: "new", or "N+" (MailMemory.CountText).
  local hasMail = TIP.InBox
  if not Memory.CountText then return end
  for i = 1, #list do
    local st = list[i]
    if not (st.me or st.hidden) and (hasMail(st) or (warns and warns(st, mode))) then
      others = true
      break
    end
  end
  if not others then return end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(L["PICKER_TITLE"], TIP.MUTED, TIP.MUTED, TIP.MUTED)
  local shown, extra = 0, 0
  for i = 1, #list do
    local st = list[i]
    if not (st.me or st.hidden) and (hasMail(st) or (warns and warns(st, mode))) then
      if shown < TIP.CHARACTERS then
        shown = shown + 1
        GameTooltip:AddDoubleLine(TIP.CharacterName(Memory, st),
          Memory.CountText(st.count, st.uncounted), 1, 1, 1, 1, 1, 1)
      else
        extra = extra + 1
      end
    end
  end
  if extra > 0 then TIP.More(extra) end
end

-- `hostMode` is the EllesmereUI overlay: same description of the mailbox,
-- but without the gestures Postbox does not own there (the icon's position
-- is EllesmereUI's, so it offers no drag and no lock).
ShowTooltip = function(button, hostMode)
  Reevaluate()
  -- The reading may just have taken the icon away (an alert that ran out).
  if not button:IsVisible() then return end
  -- The house start, which also puts back a hint font left on a line.
  ns.Theme.TipBegin(button, "ANCHOR_BOTTOMLEFT")

  -- Postbox describes the mailbox here, not the client. The default
  -- indicator's tooltip is "Unread mail from:" plus up to three bare names
  -- -- no counts, nothing about what is still waiting in a mail already
  -- opened. What the snapshot knows is strictly better, so it leads.
  local Memory = ns.MailMemory
  local memoryOn = MemoryOn()
  local state = memoryOn and Memory and type(Memory.MailboxSummary) == "function"
    and Memory.MailboxSummary(TIP.ARRIVALS) or nil
  -- Mail Memory's window, where it is showing, says how long ago the box
  -- was seen as this tooltip is about to: the two are read side by side.
  if memoryOn and Memory and type(Memory.FootAgain) == "function" then Memory.FootAgain() end

  -- White, as every Postbox tooltip's title: the game's default is yellow.
  GameTooltip:SetText(L["FRAME_TITLE"], 1, 1, 1)

  -- Whose mailbox the facts below describe: this character's, named, over
  -- anything there is to say about it. Its own warning (mail close to being
  -- lost, or on its way unopened) is said here, after the counts, in the
  -- warning tone; the Characters list below is the other characters'.
  local me = memoryOn and TIP.Me(Memory) or nil
  -- Warn about, once for the whole tooltip: its warnings say what the
  -- marker and the login line say (TIP.WarningText), while either is on.
  TIP.mode = TIP.Warned()
  local myWarning = me and TIP.WarningText(Memory, me) or nil
  if state or view.lit or myWarning then TIP.Heading(Memory, me) end

  if state and state.arrived then
    -- Green: good news. The accent belongs to selection and the orange to
    -- refusals; an arrival is neither (see the badge in Core/MailMemory).
    -- What the auction house said arrived, by item, each in its outcome's
    -- tone; the client's latest senders otherwise, beside the label. The
    -- green inked for the tooltip, which stays dark in Light mode.
    local pr, pg, pb = ns.Theme.Ink("positive", "tooltip")
    local pending = state.pending
    local from = state.newFrom
    if type(pending) == "table" and #pending > 0 then
      GameTooltip:AddLine(L["MEMORY_NEW_SINCE"], pr, pg, pb)
      local shown = math.min(#pending, TIP.ARRIVALS)
      for i = 1, shown do
        GameTooltip:AddDoubleLine(pending[i].label, pending[i].item, 1, 1, 1, 1, 1, 1)
      end
      -- Every auction noted since, however many the lines above name.
      local noted = math.max(#pending, tonumber(state.pendingN) or 0)
      if noted > shown then TIP.More(noted - shown) end
    elseif type(from) == "table" and #from > 0 then
      for i = 1, #from do
        GameTooltip:AddDoubleLine(i == 1 and L["MEMORY_NEW_SINCE"] or " ", from[i], pr, pg, pb, 1, 1, 1)
      end
    else
      GameTooltip:AddLine(L["MEMORY_NEW_SINCE"], pr, pg, pb)
    end
  end
  -- Quieted (Alt-click): since when, under what arrived.
  if state and view.quiet and type(Memory.QuietAt) == "function" then
    TIP.quietSeen.seenAt = Memory.QuietAt()
    if TIP.quietSeen.seenAt then TIP.Fact(L["MINIMAP_TIP_QUIETED"], Memory.AgeText(TIP.quietSeen)) end
  end

  if state then
    -- In the mailbox (f112 M01, "first"): the whole box, the number Mail
    -- Memory's plate, the Mail tab's Inbox and the icon's number say (the
    -- tally's `count`):
    -- Waiting, Stuck and Done (read), the lines under it that make it. Set
    -- a touch apart (TIP.SEEN_ROOM, Last seen's room) from a new-mail list
    -- above it; with none, as the game spaces lines. With "+" where more
    -- came than can be counted, as Waiting's.
    local waiting = tonumber(state.waiting) or 0
    local finished = tonumber(state.finished) or 0
    local box = waiting + (tonumber(state.stuck) or 0) + finished
    -- f205 M41: and right under it, why it wears a "+" (TIP.Why).
    local said = false
    if box > 0 then
      TIP.Fact(L["MINIMAP_TIP_BOX"], Memory.CountText and Memory.CountText(box, state.more) or box)
      if state.arrived then ns.Theme.TipRoom(TIP.SEEN_ROOM) end
      said = TIP.Why(Memory, state)
    end
    -- The mail to collect (MailMemory's tally, `collect`), less the stuck
    -- mail, said apart below; with Stuck and Done it adds up to In the
    -- mailbox, the number the icon wears: the mail in the record still
    -- waiting, by sender
    -- (the auctions noted since in the auction house's count), then the
    -- mail the game has not listed yet (past the 100 it lists at a time),
    -- with a footnote under it that says why. With "+" where more came
    -- than can be counted (MailMemory.CountText): the icon's count wears
    -- one then too, read from the same `more` (Evaluate).
    if waiting > 0 or state.stuckGroups then
      if waiting > 0 then
        TIP.Fact(L["MINIMAP_TIP_WAITING"], Memory.CountText and Memory.CountText(waiting, state.more) or waiting)
        TIP.Senders(state.groups)
        local unlisted = tonumber(state.unlisted) or 0
        if unlisted > 0 then
          local m = TIP.MUTED
          GameTooltip:AddDoubleLine(TIP.INDENT .. L["MINIMAP_TIP_UNLISTED"], "x" .. unlisted, m, m, m, m, m, m)
          -- Muted, a size under the facts, indented under the name it
          -- explains (Theme.TipNote).
          ns.Theme.TipNote(TIP.INDENT .. TIP.INDENT .. L["MINIMAP_TIP_UNLISTED_WHY"], TIP.UNLISTED_GAP)
        end
      end
      -- In the orange a refusal wears everywhere else in the addon, and
      -- apart: listing these under "waiting to collect" and counting them
      -- again read as twice the mail there actually was.
      if state.stuckGroups then
        TIP.Fact(L["MINIMAP_TIP_STUCK"], state.stuck, "warning")
        TIP.Senders(state.stuckGroups)
      end
    elseif box == 0 and TIP.Why(Memory, state) then
      -- f205 M40: with nothing counted, why there is a "+" stands where
      -- "Nothing waiting." would: never that under a "+".
    elseif not state.arrived and not said then
      -- "Nothing waiting" only while nothing has arrived since: over new
      -- mail it would be the snapshot's stale answer.
      GameTooltip:AddLine(L["MEMORY_NOTHING_WAITING"], TIP.MUTED, TIP.MUTED, TIP.MUTED)
    end
    -- Read mail kept in the box with nothing in it: a line of its own, in
    -- the Mail tab's word for it, set apart from mail to collect by its
    -- number, gray where theirs is white.
    if finished > 0 then
      local m = TIP.MUTED
      GameTooltip:AddDoubleLine(L["MINIMAP_TIP_DONE"], tostring(finished), m, m, m, m, m, m)
    end
    -- s33 mmcount. The sales whose gold has not landed yet: in no count, so
    -- a line of their own, with the auction house's word for them under it;
    -- under the box's parts (f112 M01), as it is not in the box yet.
    -- Every sale heard (`waySales`): one purchase's parts are one mail on
    -- its way, but each a sale.
    local onWay = tonumber(state.waySales) or tonumber(state.onWay) or 0
    if onWay > 0 then
      TIP.Fact(L["MEMORY_ON_WAY"], onWay)
      local R = ns.CollectTab and ns.CollectTab.RowRules
      local label = R and R.OutcomeSender and R.OutcomeSender("sold", "tooltip") or L["MEMORY_FROM_AH"]
      local m = TIP.MUTED
      GameTooltip:AddDoubleLine(TIP.INDENT .. label, "x" .. onWay, m, m, m, m, m, m)
    end
    TIP.Warning(myWarning)
    TIP.seen.seenAt = state.seenAt
    TIP.Fact(L["MINIMAP_TIP_SEEN"], Memory.AgeText(TIP.seen))
    ns.Theme.TipRoom(TIP.SEEN_ROOM)
    -- s42 R02: why the numbers above wear a "?" (MailMemory's MM.Stale),
    -- under how old they are, in the house gray.
    if state.more == "?" then GameTooltip:AddLine(L["MEMORY_STALE_WHY"], TIP.MUTED, TIP.MUTED, TIP.MUTED) end
  else
    -- No snapshot (memory off, or this character has never opened a
    -- mailbox with Postbox installed): say only what the client knows.
    if view.lit then GameTooltip:AddLine(HAVE_MAIL or "", TIP.MUTED, TIP.MUTED, TIP.MUTED) end
    TIP.Warning(myWarning)
  end

  if memoryOn then TIP.Characters(Memory) end

  -- The gestures as every Postbox tooltip has them (Theme.TipHint): after
  -- the one blank line, one to a line, a size under the facts.
  local locked = (not hostMode) and Settings().lock and true or false
  local hints = MB.GestureLines(memoryOn, hostMode and true or false, locked, MB.AtMailbox(),
    (view.quiet and 2) or (view.row ~= "none" and 1) or 0)
  for i = 1, #hints do ns.Theme.TipHint(hints[i]) end
  GameTooltip:Show()
end

-- A shift-drag (2.1). Begun on a ring (Inside or Outside Minimap, any
-- Position: OnDragStart's __pbRide), the icon rides whichever ring the
-- pointer is nearer, Position Custom at its angle and Anchor following
-- the ring; pulled farther than the icon's side from both it goes free
-- (Anywhere on screen), and back near one before the drop it rides it
-- again. Begun on Anywhere on screen or Blizzard's default, it goes free
-- and follows the pointer. Free, the spot is kept in minimap-relative
-- coordinates so it keeps riding the map through scale and position
-- changes. Saved live, so the drop leaves it exactly where it looks.
local function OnDragUpdate(button)
  local prefs = NormalizeSettings(Settings())
  local minimap = _G.Minimap
  local centerX, centerY = minimap:GetCenter()
  centerX, centerY = MB.Num(centerX, nil), MB.Num(centerY, nil)
  local scale = MB.Num(minimap:GetEffectiveScale(), nil)
  if not (centerX and centerY) or not scale or scale == 0 then return end
  local cursorX, cursorY = GetCursorPosition()
  local dx, dy = cursorX / scale - centerX, cursorY / scale - centerY

  if button.__pbRide then
    local ring = MB.NearRing(minimap, dx, dy)
    if ring then
      if dx ~= 0 or dy ~= 0 then
        prefs.position = "CUSTOM"
        prefs.angle = math.deg(math.atan2(dy, dx)) % 360
      end
      prefs.ring = (ring == "OUTSIDE") and "outer" or nil
      prefs.offsetX, prefs.offsetY = nil, nil
      Reposition(button)
      return
    end
  end

  prefs.position, prefs.ring = "FREE", nil
  prefs.offsetX, prefs.offsetY = dx, dy
  Reposition(button)
end

local function Build()
  if MB._button then return MB._button end
  local minimap = _G.Minimap
  if not minimap then return nil end

  -- Unnamed: see the header comment before naming this frame.
  local button = CreateFrame("Button", nil, minimap)
  -- Unnamed, and parented to the MINIMAP rather than to anything of ours,
  -- so a skin looking for a Postbox ancestor would never find one. Said
  -- outright instead (Core/Skin_Postbox.lua, IsOurs).
  button.__pbTooltipOwner = true
  button:Hide()
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:RegisterForDrag("LeftButton")
  -- A detached icon is placed by hand and must never be lost off-screen; on
  -- the rim the clamp simply never engages.
  button:SetClampedToScreen(true)

  -- All the art hangs off this rather than off the button, anchored to the
  -- button's centre at ZERO offset. It groups the four layers -- shadow,
  -- glow, alert halo, icon -- so they are sized and centred in one place.
  --
  -- The zero offset is load-bearing for anything that ever scales in here:
  -- a frame's anchor offsets are read in its own scaled coordinate space,
  -- so scaling the BUTTON (which sits fifty-odd pixels out from the
  -- minimap's centre) multiplies that offset and slides the art across the
  -- map as it grows. At offset zero there is nothing to multiply.
  local art = CreateFrame("Frame", nil, button)
  art:SetPoint("CENTER", button, "CENTER", 0, 0)
  art:SetSize(DEFAULTS.size, DEFAULTS.size)
  button.art = art

  local shadow = art:CreateTexture(nil, "BACKGROUND", nil, -1)
  shadow:SetPoint("CENTER", art, "CENTER", 0, -1)
  shadow:SetTexture(MEDIA .. "minimap-glow.tga")
  shadow:SetVertexColor(0, 0, 0)
  shadow:SetAlpha(0.9)
  shadow:Hide()
  button.shadow = shadow

  local glow = art:CreateTexture(nil, "BACKGROUND", nil, 0)
  glow:SetPoint("CENTER")
  glow:SetTexture(MEDIA .. "minimap-glow.tga")
  glow:SetBlendMode("ADD")
  glow:Hide()
  button.glow = glow

  local icon = art:CreateTexture(nil, "ARTWORK")
  icon:SetPoint("CENTER")
  button.icon = icon
  -- The art in the look it had, over it, fading out while the color
  -- changes in a grow (Motion); hidden otherwise.
  local twin = art:CreateTexture(nil, "ARTWORK", nil, 4)
  twin:SetPoint("CENTER")
  twin:Hide()
  button.twin = twin
  -- Each with its layers (a kind's icon with a layer of art, section 1d),
  -- made the first time one is worn: the icon's under and over it, the
  -- twin's over the icon's.
  button.set, button.twins = Kinds.Set(art, icon, 0), Kinds.Set(art, twin, 4)

  -- The marker and the count stand here, over the art holder and never
  -- scaled with it, on `ref`: the icon's rect at full size (no art of its
  -- own), where the icon stands at full size. So a small icon, or one
  -- growing, never moves either of them by a pixel.
  local over = CreateFrame("Frame", nil, button)
  over:SetPoint("CENTER", button, "CENTER", 0, 0)
  over:SetSize(DEFAULTS.size, DEFAULTS.size)
  button.over = over
  local ref = over:CreateTexture(nil, "ARTWORK")
  ref:SetPoint("CENTER")
  button.ref = ref

  -- Hover feedback reuses the glow art faintly, so the hit target reads as a
  -- control without adding chrome.
  button:SetHighlightTexture(MEDIA .. "minimap-glow.tga", "ADD")
  local highlight = button:GetHighlightTexture()
  highlight:ClearAllPoints()
  highlight:SetPoint("CENTER")
  highlight:SetSize(DEFAULTS.size * GLOW_SCALE, DEFAULTS.size * GLOW_SCALE)
  highlight:SetAlpha(0.35)
  button.highlight = highlight

  -- A slow breathe on the glow while mail waits. BOUNCE alternates the fade
  -- direction each loop, so there is no snap at the ends.
  local pulse = glow:CreateAnimationGroup()
  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  fade:SetFromAlpha(1)
  fade:SetToAlpha(0.55)
  fade:SetDuration(1.6)
  fade:SetSmoothing("IN_OUT")
  pulse.__pbFade = fade
  button.pulse = pulse

  -- The arrival halo, behind the icon (BACKGROUND, one sublevel above the
  -- standing glow) so nothing ever covers the art. Built by the shared
  -- helper in section 3, which is also what dresses EllesmereUI's button.
  button.alert, button.flash = BuildAlertHalo(art)

  -- The grow (Motion, section 1b), on the art holder; its end puts the
  -- count on.
  button.mv = Motion.Build(art, button.set, button.twins, glow, pulse, function()
    if view.holder == over then PaintCount(over, ref, view.side, CountShown(), MB._CountMore()) end
  end)
  Motion.Halo(button.mv, button.alert, button.flash)

  -- Wrapped, not passed directly: OnEnter hands the handler (self, motion),
  -- and that second argument would arrive as `hostMode` and quietly strip
  -- the drag and lock lines from our OWN icon's tooltip. Pointed at, the
  -- small icon lifts; let go, it settles back.
  button:SetScript("OnEnter", function(self)
    self.__pbHover = true
    if view.small then ApplyLook(self) end
    ShowTooltip(self)
  end)
  button:SetScript("OnLeave", function(self)
    if self.__pbHover then
      self.__pbHover = false
      if view.small then ApplyLook(self) end
    end
    GameTooltip:Hide()
  end)
  button:SetScript("OnClick", function(self, mouseButton)
    if IsShiftKeyDown() then return end -- shift is the drag modifier
    -- Ctrl-click toggles the position lock in place -- the same setting the
    -- options panel's checkbox owns, which is refreshed immediately so the
    -- two can never disagree. The tooltip re-renders so the line under the
    -- cursor tells the new truth. (Alt-click until 2.1: Alt is Postbox's
    -- key for doing something to mail, and a lock is set once.)
    if IsControlKeyDown() then
      if mouseButton == "LeftButton" then
        MB.SetLocked(not MB.GetLocked())
        local Panel = ns.OptionsPanel
        if Panel and type(Panel.RefreshControls) == "function" then
          Panel.RefreshControls()
        end
        if GameTooltip:IsOwned(self) then ShowTooltip(self) end
      end
      return
    end
    -- Alt-click: quiet the icon, or end the quiet (MB.QuietClick);
    -- Alt-right-click is still the options.
    if mouseButton == "LeftButton" and IsAltKeyDown() then
      if MB.QuietClick() and GameTooltip:IsOwned(self) then ShowTooltip(self) end
      return
    end
    if mouseButton == "RightButton" then
      -- Settings live behind the deliberate click; a stray left-click must
      -- never fling a window at the player.
      -- Left of the minimap, or of the icon itself where it floats free.
      local Panel = ns.OptionsPanel
      if Panel and type(Panel.Toggle) == "function" then
        local prefs = NormalizeSettings(Settings())
        Panel.Toggle(prefs.position == "FREE" and self or (_G.Minimap or self), "minimap")
      end
      return
    end
    -- Left is the mail action: what the mailbox held when this character
    -- last saw it. Toggle itself declines while a real mailbox is open.
    local Memory = ns.MailMemory
    if Memory and type(Memory.Toggle) == "function" then
      Memory.Toggle(self)
    end
  end)

  -- Shift-drag anywhere on the rim; a plain drag is ignored so a click can
  -- never smear the position, and a locked icon ignores even shift. The
  -- angle is saved live, so releasing the button anywhere leaves the icon
  -- exactly where it looks.
  -- A drag rides the rings only when it starts on one (OnDragUpdate), and
  -- sets the Offset back to 0, so the icon stands under the pointer from
  -- its first step to the drop.
  button:SetScript("OnDragStart", function(self)
    if not IsShiftKeyDown() then return end
    local prefs = NormalizeSettings(Settings())
    if prefs.lock then return end
    self.__pbRide = prefs.position ~= "FREE" and prefs.position ~= "BLIZZARD"
    prefs.placeX, prefs.placeY = nil, nil
    self:SetScript("OnUpdate", OnDragUpdate)
  end)
  button:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    -- A drag can silently turn a corner preset into CUSTOM; if the options
    -- panel is open on screen, its controls should say so without needing
    -- to be closed and reopened.
    local Panel = ns.OptionsPanel
    if Panel and type(Panel.RefreshControls) == "function" then
      Panel.RefreshControls()
    end
  end)

  MB._button = button
  return button
end

-------------------------------------------------------------
-- 7. State
--
-- Off means OFF. While the setting is disabled this module's session
-- footprint is nothing at all: no frames, no event registrations, no touch
-- on the default indicator. The runtime below is brought up on enable and
-- torn back down on disable, so the only trace an enable-then-disable can
-- leave is the one hook WoW provides no way to remove (Minimap:SetSize,
-- below), guarded to dead code while inactive.
-------------------------------------------------------------

local Refresh -- forward: the event handlers below re-enter it

-- Forward (section 8): the swell an arrival asked for (MB.NotifyArrival),
-- shown once the icon shows it, or let go.
local FlushFlash

-- Mail Memory hears this event first and announces the arrival
-- (MB.NotifyArrival) before this brings the icon to it; the swell that
-- arrival asked for plays as the icon moves into New mail (Motion.Take),
-- or here, once it is on the map (FlushFlash), and only where it then
-- shows New mail glowing. With the icon already painted, the event is read
-- as any other reading (Reevaluate): repainted whole only when something
-- it shows has changed, the number alone where only the number has, and
-- not touched at all otherwise. A mail landing beside mail already waiting
-- changes nothing the icon shows.
local function OnMailEvent()
  local before = view.shown
  if view.holder then
    -- Refresh's one invariant, where the game built its indicator late.
    SetDefaultSuppressed(true)
    Reevaluate()
  else
    local lit, shown, count = view.lit, view.shown, view.count
    Refresh()
    MB.PaintLog.Note("event", lit, shown, count, false)
  end
  FlushFlash(true, view.shown and not before)
end

-- Re-derives everything on zone-in: both host UIs rebuild and resize the
-- minimap at login and on profile switches, which moves the rim. A loading
-- screen is also when a host rebuilds its buttons, so an exhausted finder
-- gets its tries back rather than staying in fallback forever.
local function OnEnterWorld()
  euiSkin.fallback = false
  euiSkin.tries = 0
  Refresh()
end

local runtimeActive = false

-- Mail Memory wrote something its character list reads (MailMemory,
-- CharactersChanged): a box saved at a mailbox's close, an arrival noted, a
-- character hidden. One write often comes with a second in the same breath,
-- so the icon asks again once, on the next frame, rather than per write.
local memoryQueued = false

-- A read, and a repaint only when something the icon shows has changed
-- (Reevaluate, section 6): a new zone with nothing new costs one walk over
-- a list Mail Memory already holds.
local function RunQueued()
  memoryQueued = false
  if not runtimeActive then return end
  local before = view.shown
  Reevaluate()
  -- An arrival Mail Memory announced with no mail event of its own (your
  -- auction house purchase): shown here or let go (FlushFlash).
  FlushFlash(true, view.shown and not before)
end

local function QueueRefresh()
  if memoryQueued or not runtimeActive then return end
  memoryQueued = true
  C_Timer.After(0, RunQueued)
end

-- (With Mail Memory on, Mail waiting here and Mail on other characters are
-- read from its character list whatever they are set to.)
function MB.MemoryChanged()
  if not runtimeActive or not MemoryOn() then return end
  QueueRefresh()
end

-- Mail Memory's warnings move with the clock, not with events: a mail
-- crosses into its last days while nothing happens. So the icon also asks
-- again at the moments a player is already between things -- a mailbox
-- closed, a new zone -- and never on a timer of its own. Registered only
-- while something shown reads the list.
local timeWatch = false

local function OnTimeEvent()
  QueueRefresh()
end

local function SetTimeWatch(on)
  on = on == true
  if timeWatch == on then return end
  timeWatch = on
  if on then
    ns.Events.Register("MAIL_CLOSED", OnTimeEvent)
    ns.Events.Register("ZONE_CHANGED_NEW_AREA", OnTimeEvent)
  else
    ns.Events.Unregister("MAIL_CLOSED", OnTimeEvent)
    ns.Events.Unregister("ZONE_CHANGED_NEW_AREA", OnTimeEvent)
  end
end

-- New mail is down the moment a mailbox opens (it is mail waiting here
-- then): the icon asks again then, registered only while New mail's look
-- differs from Mail waiting here's, where that moves the icon.
local openWatch = false

local function SetOpenWatch(on)
  on = on == true
  if openWatch == on then return end
  openWatch = on
  if on then
    ns.Events.Register("MAIL_SHOW", OnTimeEvent)
  else
    ns.Events.Unregister("MAIL_SHOW", OnTimeEvent)
  end
end

local function SetRuntimeActive(on)
  on = on == true
  if runtimeActive == on then return end
  runtimeActive = on

  if on then
    ns.Events.Register("UPDATE_PENDING_MAIL", OnMailEvent)
    ns.Events.Register("PLAYER_ENTERING_WORLD", OnEnterWorld)
    local minimap = _G.Minimap
    if minimap and not MB._sizeHooked then
      MB._sizeHooked = true
      hooksecurefunc(minimap, "SetSize", function()
        if runtimeActive and MB._button and MB._button:IsShown() then
          Reposition(MB._button)
        end
      end)
    end
    return
  end

  ns.Events.Unregister("UPDATE_PENDING_MAIL", OnMailEvent)
  ns.Events.Unregister("PLAYER_ENTERING_WORLD", OnEnterWorld)
  SetTimeWatch(false)
  SetOpenWatch(false)
end

Refresh = function()
  local prefs = Settings()
  -- Painted again below, where the art is applied (ApplyLook, ApplyEuiSkin).
  view.holder, view.anchor, view.side = nil, nil, nil

  if prefs.enabled ~= true or NotificationsRuledOut() then
    -- First, so nothing below (the default indicator's resync pokes
    -- EllesmereUI's layout) can find the icon still wanted.
    view.shown = false
    SetRuntimeActive(false)
    SetDefaultSuppressed(false)
    RestoreEuiSkin()
    euiSkin.tries = 0
    euiSkin.fallback = false
    if MB._button then
      Motion.Stop(MB._button.mv)
      MB._button:Hide()
    end
    return
  end

  SetRuntimeActive(true)
  SetTimeWatch(MemoryOn())
  SetOpenWatch(Looks.Key(prefs, "new") ~= Looks.Key(prefs, "here"))
  Evaluate()

  -- One invariant while enabled: the default indicator is silenced, in BOTH
  -- modes and whatever each kind of mail is set to -- it answers the game's
  -- unread flag, which New mail and Mail waiting here already cover. Skin
  -- mode once left the Blizzard frame alive so EllesmereUI's Show/Hide
  -- hooks on it could drive their icon -- but those hooks answer
  -- every mail event with a full relayout that resets their mouseover-hidden
  -- button row to full alpha and re-hides it on a deferred timer, a visible
  -- flash per AH purchase. Constant suppression generates zero Show/Hide
  -- traffic; the visibility sync those hooks performed is done below.
  SetDefaultSuppressed(true)

  -- EllesmereUI's minimap module running: restyle its icon in place, leave
  -- position and size to them.
  if EuiSkinCandidate() and not euiSkin.fallback then
    if MB._button then
      Motion.Stop(MB._button.mv)
      MB._button:Hide()
    end
    if ApplyEuiSkin() then
      euiSkin.tries = 0
      SyncEuiButtonShown()
      return
    end
    -- Their button is built a beat after login (and can lag a settings
    -- change); wait for it a few times before concluding their internals
    -- have changed shape and falling back to Postbox's own button. The
    -- latch matters: without it every later Refresh would re-enter this
    -- block and churn state around each mail event.
    if euiSkin.tries < EUI_SKIN_MAX_TRIES then
      euiSkin.tries = euiSkin.tries + 1
      if not euiSkin.timerArmed then
        euiSkin.timerArmed = true
        C_Timer.After(2, function()
          euiSkin.timerArmed = false
          Refresh()
        end)
      end
      return
    end
    euiSkin.fallback = true
  end

  RestoreEuiSkin()
  local button = Build()
  if not button then return end
  ApplyLook(button)

  -- Update the highlight to the configured size too; it is anchored art, not
  -- a child, so ApplyLook's SetSize does not reach it.
  local size = IconSize()
  button.highlight:SetSize(size * GLOW_SCALE, size * GLOW_SCALE)

  button:SetShown(view.shown)
  -- Off the map, a move has nothing to move.
  if not view.shown then Motion.Stop(button.mv) end
end

MB.Refresh = Refresh

-- One line for /postbox debug. This exists because a transient "no icon"
-- report is undiagnosable after the fact: the fields below are everything
-- visibility depends on, captured at the moment the report is built.
function MB.Diagnose()
  return string.format(
    "runtime %s | suppressing %s | eui candidate %s applied %s tries %d fallback %s | own button %s | mail waiting %s | looks new %s here %s alts %s none %s | colors %s %s %s %s | now %s by %s | count %s %d%s | marker %s %s | %s %s %s %s %+d,%+d | glow %s",
    tostring(runtimeActive), tostring(suppressing),
    tostring((EuiSkinCandidate())), tostring(euiSkin.applied),
    euiSkin.tries, tostring(euiSkin.fallback),
    (MB._button and MB._button:IsShown()) and "shown" or "hidden/none",
    tostring((MailWaiting())), MB.GetLook("new"), MB.GetLook("here"), MB.GetLook("alts"), MB.GetLook("none"),
    MB.GetColor("new"), MB.GetColor("here"), MB.GetColor("alts"), MB.GetColor("none"),
    view.shown and Looks.Nearest(view.small, not view.bright, view.glow) or "hide", tostring(view.row),
    CountMode(), view.count, (view.more == "?" and "?") or (view.more and "+") or "",
    MarkerOn() and "on" or "off", view.alert and "SHOWING" or "quiet",
    MarkerShape(), MarkerColorMode(), MarkerCorner(), MB.GetMarkerSize(),
    MarkerOffset(Settings().markerX), MarkerOffset(Settings().markerY),
    GlowColorMode()) .. MB.PlaceLine() .. MB.PaintLog.Lines()
end

-- /postbox debug's place: the Anchor, the position and angle saved, the
-- ring, the Offset, and the free spot (map units from the middle).
function MB.PlaceLine()
  local prefs = Settings()
  local fx, fy = tonumber(prefs.offsetX), tonumber(prefs.offsetY)
  return string.format(" | place %s %s %s ring %s offset %+d,%+d free %s", MB.GetAnchor(), tostring(prefs.position),
    tostring(prefs.angle), tostring(prefs.ring or "inner"), MB.GetPlaceX(), MB.GetPlaceY(),
    (fx and fy) and string.format("%.1f,%.1f", fx, fy) or "-")
end

-- Called by Skin_EllesmereUI.RefreshAccents so an accent retune repaints a
-- visible icon immediately rather than on the next mail event (a glow on
-- Glow color's Accent wears it).
function MB.RefreshLook()
  if euiSkin.applied then
    ApplyEuiSkin()
    return
  end
  local button = MB._button
  if button and button:IsShown() then ApplyLook(button) end
end

-------------------------------------------------------------
-- 8. Options surface (consumed by Core/OptionsPanel.lua)
-------------------------------------------------------------

function MB.GetEnabled() return Settings().enabled == true end

function MB.SetEnabled(on)
  Settings().enabled = on == true
  Refresh()
end

function MB.Toggle()
  MB.SetEnabled(not MB.GetEnabled())
  ns.Print(L[MB.GetEnabled() and "MINIMAP_TOGGLE_ON" or "MINIMAP_TOGGLE_OFF"])
end

function MB.GetIcon()
  return IconId(Settings().icon)
end

-- The options panel's preview swatch reads the art through this rather than
-- knowing the ICONS table's shape.
function MB.GetIconSpec(id)
  return ICONS[IconId(id or Settings().icon)]
end

function MB.SetIcon(id)
  if not ICONS[id] then return end
  Settings().icon = id
  Refresh()
end

-- For each kind of mail: the look row `id` ("new", "here", "alts", "none";
-- MB.LOOK_ROWS) gives the icon, one of its choices (MB.LookChoices) --
-- saved, or carried from before 2.1 (section 1b). A pick is saved as it
-- is; the settings it replaced are left as they are, read by the rows not
-- yet picked.
function MB.GetLook(id)
  if not Looks.ROWS[id] then return nil end
  return Looks.Get(Settings(), id)
end

function MB.SetLook(id, look)
  local row = Looks.ROWS[id]
  if not (row and row.ok[look]) then return end
  local prefs = Settings()
  prefs[row.key] = look
  -- A look it shows with is the one kept now: the look a cleared tick
  -- kept (MB.SetShown) goes.
  if row.shown and look ~= "hide" then prefs[row.shown] = nil end
  Refresh()
end

-- Whether kind `id` shows (Options > Minimap's tick on its tile): any look
-- but Hidden. New mail has no Hidden: it always shows.
function MB.GetShown(id)
  if not Looks.ROWS[id] then return nil end
  return Looks.Get(Settings(), id) ~= "hide"
end

-- The look kind `id` shows with: the look it has, or while it is Hidden the
-- look its tick kept when it was cleared (`shownHere`, `shownAlts`,
-- `shownNone`), else the look a new profile starts on (`fresh`): a Hidden
-- kind from before the tick kept none.
function MB.GetShownLook(id)
  local row = Looks.ROWS[id]
  if not row then return nil end
  local prefs = Settings()
  local look = Looks.Get(prefs, id)
  if look ~= "hide" then return look end
  local kept = row.shown and prefs[row.shown]
  if kept ~= "hide" and row.ok[kept] then return kept end
  return row.fresh
end

-- The tick: cleared, the kind is Hidden and the look it had is kept; ticked
-- again, that look comes back (MB.GetShownLook). New mail's cannot be
-- cleared.
function MB.SetShown(id, on)
  local row = Looks.ROWS[id]
  if not (row and row.shown) then return end
  local prefs = Settings()
  local look = Looks.Get(prefs, id)
  if on then
    if look == "hide" then MB.SetLook(id, MB.GetShownLook(id)) end
    return
  end
  if look == "hide" then return end
  prefs[row.key] = "hide"
  prefs[row.shown] = look
  Refresh()
end

-- Row `id`'s choices, strong to weak.
function MB.LookChoices(id)
  local row = Looks.ROWS[id]
  return row and row.ids or nil
end

-- Whether any row is Glowing: the glow's own settings (Glow color, Pulse)
-- have something to wear. For /postbox debug too.
function MB.GetGlow()
  local prefs = Settings()
  for i = 1, #MB.LOOK_ROWS do
    if Looks.Get(prefs, MB.LOOK_ROWS[i]) == "glow" then return true end
  end
  return false
end

-- The number on the icon (MB.COUNT_MODES; DEFAULTS.count).
function MB.GetCount() return CountMode() end

function MB.SetCount(mode)
  if not COUNT_MODES[mode] then return end
  Settings().count = mode
  Refresh()
end

-- How big the number is drawn (MB.COUNT_SIZES; unset: "normal").
function MB.GetCountSize()
  local mode = Settings().countSize
  return MB.COUNT_SIZE_OFF[mode] and mode or "normal"
end

function MB.SetCountSize(mode)
  if not MB.COUNT_SIZE_OFF[mode] then return end
  -- Normal is the default: stored as nothing, as a reset leaves it.
  Settings().countSize = (mode ~= "normal") and mode or nil
  Refresh()
end

-- Expiry marker (section 1b, MarkerOn). Stored as nothing while the
-- old checkbox would read the same, so a profile carries across without a
-- write and Reset to defaults gives on.
function MB.GetMarkerOn() return MarkerOn() end

function MB.SetMarkerOn(on)
  on = on and true or false
  local prefs = Settings()
  if on == (prefs.expiryAlert ~= false) then prefs.expiry = nil else prefs.expiry = on and "icon" or "off" end
  Refresh()
end

-- The marker's shape, anchor and colour (MB.MARKER_SHAPES,
-- MB.MARKER_CORNERS, MB.MARKER_COLORS; DEFAULTS.marker, .markerCorner,
-- .markerColor).
function MB.GetMarker() return MarkerShape() end

function MB.SetMarker(shape)
  if not MARKER_SHAPES[shape] then return end
  Settings().marker = shape
  Refresh()
end

function MB.GetMarkerCorner() return MarkerCorner() end

function MB.SetMarkerCorner(corner)
  if not ANCHOR_X[corner] then return end
  Settings().markerCorner = corner
  Refresh()
end

-- The marker's Size (MB.MARKER_SIZES; unset: "normal").
function MB.GetMarkerSize()
  local mode = Settings().markerSize
  return MB.MARKER_SIZE_DIV[mode] and mode or "normal"
end

function MB.SetMarkerSize(mode)
  if not MB.MARKER_SIZE_DIV[mode] then return end
  -- Normal is the default: stored as nothing, as a reset leaves it.
  Settings().markerSize = (mode ~= "normal") and mode or nil
  Refresh()
end

-- Offset X and Offset Y, whole screen pixels from -20 to 20 (DEFAULTS
-- .markerX, .markerY: 0). A number outside is held to the range.
function MB.GetMarkerX() return MarkerOffset(Settings().markerX) end
function MB.GetMarkerY() return MarkerOffset(Settings().markerY) end

function MB.SetMarkerX(v)
  if tonumber(v) == nil then return end
  Settings().markerX = MarkerOffset(v)
  Refresh()
end

function MB.SetMarkerY(v)
  if tonumber(v) == nil then return end
  Settings().markerY = MarkerOffset(v)
  Refresh()
end

-- What the glow, its pulse and the arrival halo wear (MB.GLOW_COLORS;
-- DEFAULTS.glowColor), and the marker's colour (MB.MARKER_COLORS;
-- DEFAULTS.markerColor). Each Custom is chosen through the picker
-- (MB.PickGlowColor, MB.PickMarkerColor), which saves its colour with it.
function MB.GetGlowColor() return GlowColorMode() end

function MB.SetGlowColor(mode)
  if not GLOW_COLORS[mode] or mode == "custom" then return end
  Settings().glowColor = mode
  Refresh()
end

function MB.GetMarkerColor() return MarkerColorMode() end

function MB.SetMarkerColor(mode)
  if not MARKER_COLORS[mode] or mode == "custom" then return end
  Settings().markerColor = mode
  Refresh()
end

-- Each Custom colour saved, as r, g, b, or nil (the options' swatches).
function MB.GetGlowCustom() return CustomRGB("glowHex") end
function MB.GetMarkerCustom() return CustomRGB("markerHex") end

-- Custom: the game's colour picker (Theme.PickColor), open on the colour
-- worn now (`r`, `g`, `b`). Each colour picked is saved under `hexKey` and
-- the choice (`modeKey`) is Custom at once, worn live; Cancel puts back
-- the choice and the colour there were before. `after` runs after each,
-- for the options to repaint. Answers whether the picker opened.
local function PickColorFor(modeKey, hexKey, r, g, b, after)
  local T = ns.Theme
  if not (T and type(T.PickColor) == "function") then return false end
  local prefs = Settings()
  local wasMode, wasHex = prefs[modeKey], prefs[hexKey]
  return T.PickColor(r, g, b, function(pr, pg, pb)
    local p = Settings()
    p[hexKey] = string.format("%02x%02x%02x", math.floor(math.max(0, math.min(1, pr)) * 255 + 0.5),
      math.floor(math.max(0, math.min(1, pg)) * 255 + 0.5), math.floor(math.max(0, math.min(1, pb)) * 255 + 0.5))
    p[modeKey] = "custom"
    Refresh()
    if after then after() end
  end, function()
    local p = Settings()
    p[modeKey], p[hexKey] = wasMode, wasHex
    Refresh()
    if after then after() end
  end)
end

function MB.PickGlowColor(after)
  local r, g, b = GlowRGB(GlowColorMode())
  return PickColorFor("glowColor", "glowHex", r, g, b, after)
end

function MB.PickMarkerColor(after)
  local r, g, b = MarkerRGB(MarkerColorMode())
  return PickColorFor("markerColor", "markerHex", r, g, b, after)
end

-- Each kind's Color (section 1c; MB.COLORS), saved or read unset; Custom
-- is chosen through the picker (MB.PickColor), which saves its color with
-- it.
function MB.GetColor(id)
  if not Looks.ROWS[id] then return nil end
  return Looks.Color(Settings(), id)
end

function MB.SetColor(id, mode)
  local row = Looks.ROWS[id]
  if not (row and Looks.COLORS[mode]) or mode == "custom" then return end
  Settings()[row.color] = mode
  Refresh()
end

-- A choice's swatch in the options' list: for Default icon (the art's own
-- colors) the one color of the art the kind wears now (its `tone`, measured
-- from the art: section 1's ART_TONE), a mid gray for Gray, else the color
-- the gray art is multiplied by.
function MB.ColorRGB(id, mode)
  if not Looks.ROWS[id] then return nil end
  if mode == "own" then
    local tone = Kinds.Resolve(Settings(), id, "own").tone
    return tone[1], tone[2], tone[3]
  end
  if mode == "gray" then return 0.62, 0.62, 0.62 end
  local _, r, g, b = Looks.Tint(Settings(), id, mode)
  return r, g, b
end

function MB.GetColorCustom(id)
  local row = Looks.ROWS[id]
  if not row then return nil end
  return CustomRGB(row.hex)
end

-- The picker opens on the color the kind wears now.
function MB.PickColor(id, after)
  local row = Looks.ROWS[id]
  if not row then return false end
  local _, r, g, b = Looks.Tint(Settings(), id)
  return PickColorFor(row.color, row.hex, r, g, b, after)
end

-- id[, mode] -> gray, r, g, b: how a kind's Color (or `mode`) is drawn on
-- the art, for the options' drawings, as the map draws it.
function MB.Tint(id, mode)
  if not Looks.ROWS[id] then return false, 1, 1, 1 end
  return Looks.Tint(Settings(), id, mode)
end

-- The count as the map draws it, for the options' preview's sample number.
MB.PaintCount = PaintCount

function MB.GetIconSize()
  return IconSize()
end

-- The icon's side as the map draws it now, for the options' preview: under
-- EllesmereUI's minimap their button's (section 3: they size it, and the
-- art takes its measure from it), else Icon size. Reads only what is there;
-- builds and finds nothing.
function MB.GetDrawnSize()
  local btn = euiSkin.applied and euiSkin.button
  local icon = btn and btn._icon
  if icon then return (EuiArtSize(btn, icon)) end
  return IconSize()
end

-- Only the sizes the options offer (MB.ICON_SIZES).
function MB.SetIconSize(px)
  px = tonumber(px)
  if not px or px < SIZE_MIN or px > SIZE_MAX or (px - SIZE_MIN) % SIZE_STEP ~= 0 then return end
  Settings().size = px
  Refresh()
end

function MB.GetShadow() return Settings().shadow == true end

function MB.SetShadow(on)
  Settings().shadow = on == true
  Refresh()
end

-- Pulse's level (MB.PULSES; Looks.Pulse).
function MB.GetPulse() return Looks.Pulse(Settings()) end

function MB.SetPulse(level)
  if level ~= "off" and not MB.PULSE_SPEC[level] then return end
  Settings().pulse = level
  Refresh()
end

-------------------------------------------------------------
-- 8b. Each kind of mail's icon (section 1d), for the options
--
-- `kind` is one of MB.LOOK_ROWS ("new", "here", "alts", "none").
--
--   MB.GetKindIcon(kind) -> form, id
--       form "same" (id nil: New mail's icon), "style" (an ICONS id) or
--       "art" (an ARTS id: that art in the style's place). New mail:
--       always "style", its id the style (MB.GetIcon).
--   MB.SetKindIcon(kind, form, id)
--       saves it and repaints at once. New mail takes "style" only (it is
--       MB.SetIcon). A form or id the kind may not wear is refused. "same"
--       gives up the kind's own icon: cleared, or saved as "same" where
--       unset reads the kind's `fresh` icon (section 1d). Nothing waiting's
--       snooze mark stays as it is.
--   MB.KindIconChoices(kind) -> list
--       the pictured list, in groups: "same" (one entry), "art", then
--       "style" (every ICONS id, MB.ICON_ORDER's order). Each entry:
--       { group, form, id, texture or atlas, aspect, name (a locale key; nil
--       for a style, named by the options' own list), available, why }.
--       Made once per kind; `available` and `why`, and the style an entry
--       shows, filled again on each call.
--   MB.GetSnooze(kind) -> on          MB.SetSnooze(kind, on)
--   MB.CanSnooze(kind) -> ok, why     Nothing waiting's snooze mark, on the
--       icon it wears now: false and nil for any other kind; false and the
--       reason ("OPT_MINIMAP_WHY_ENVELOPE" on the game's own icons, Game's
--       own and Retail envelope,
--       "OPT_MINIMAP_WHY_RING" inside EllesmereUI's ring or header art)
--       where it cannot be drawn now (the tick is kept).
--   MB.GetKindParts(kind) -> small, dim, glow     the look's parts (section
--       1b's Looks.Parts) as the kind shows with, its tick aside.
--   MB.SetKindSize(kind, "full"|"small"), MB.SetKindDim(kind, on),
--   MB.SetKindGlow(kind, on)
--       one part changed, the others kept, a part the kind cannot change
--       refused (Looks.Limit); saved as section 1b says. Like a look picked,
--       a part set ticks a Hidden kind.
--   MB.CanSize(kind), MB.CanDim(kind), MB.KindCanGlow(kind) -> bool
--       whether the kind can change that part (New mail: Dimmed and Glow;
--       Mail on other characters and Nothing waiting: Size and Dimmed; Mail
--       waiting here: all three).
--   MB.GetKindGlowColor(kind) -> mode, own   MB.SetKindGlowColor(kind, mode)
--   MB.PickKindGlowColor(kind, after)        MB.GetKindGlowCustom(kind)
--   MB.KindGlowRGB(kind[, mode]) -> r, g, b
--       the glow of a kind that can glow: its own, or Glow color's while
--       it has none (`own` false). SetKindGlowColor(kind, nil) gives it
--       back to Glow color; "custom" only through the picker.
--   MB.GetKindPulse(kind) -> level, own      MB.SetKindPulse(kind, level|nil)
--   MB.GetKindShadow(kind) -> on, own        MB.SetKindShadow(kind, on|nil)
--       as Glow color: the kind's own, else Pulse's / Shadow's.
--   MB.COLORS, MB.GLOW_COLORS, MB.PULSES   as before.
--   MB.PaintKind(set, kind, size[, o]) -> shown, box, spec
--       the kind's icon as the map draws it, onto `set`: { holder (a frame
--       layers are made on), icon (the main texture), glow, shadow, pulse
--       (optional), still (true: no pulse played) }; `o` (as MB.PaintStage's:
--       size, dim, glowOn, color, glow) shows it as it would be without
--       saving anything. Hidden draws nothing (false). The icon is drawn
--       centred in `holder` at `size`; `box` is its art's box (for
--       MB.PaintMark), `spec` the art drawn.
--   MB.PaintChoice(set, entry, size)
--       an entry of KindIconChoices as its own picture (the style or the
--       art), in the art's own colors.
--   MB.PaintMarkerFace(holder, anchor, size[, shape[, color]])
--       the marker's shape in its color, centred on `anchor`, as the map
--       draws it at an icon of `size`.
-------------------------------------------------------------
MB.CROSSFADE = Motion.CROSS
-- (The options list them in groups, the painted by name in the player's
-- language: OptionsMinimap's NAMES.groups and Kinds.SortStyles.)
MB.ICON_ORDER = { "letter", "letterclean", "sealed", "stamped", "stampedclean", "weathered", "bundle", "bundleclean",
  "open", "scroll", "seal", "parcel", "parcelclean", "mailbag", "satchel", "quill", "pillar", "pillarclean", "stone",
  "stoneclean", "wood", "woodclean", "gold", "goldclean", "flagdown", "flatletter", "blizzard", "postbox",
  "retailenvelope" }

function MB.GetKindIcon(kind)
  if not Looks.ROWS[kind] then return nil end
  local prefs = Settings()
  if kind == "new" then return "style", IconId(prefs.icon) end
  local v = Kinds.Value(prefs, kind)
  if not v then return "same", nil end
  return v.form, v.id
end

-- prefs, kind, value (as saved: "same" or nil for Same as New mail, a
-- style's id, "art:" and an id), on (the snooze mark) -> the icon key and
-- the mark's written as section 1d says.
function Kinds.Write(prefs, kind, value, on)
  local key = Kinds.KEY[kind]
  local same = value == nil or value == "same"
  if key.snooze then
    if same and on then
      prefs[key.icon], prefs[key.snooze] = Kinds.SNOOZE, nil
      return
    end
    prefs[key.snooze] = (on and not same) and true or nil
  end
  if same then
    -- Unset reads the kind's own `fresh` icon where it has one (but on a
    -- profile carried from 2.0): there Same as New mail is saved as such.
    value = (key.fresh and not Looks.SHOW[prefs.show]) and "same" or nil
  end
  prefs[key.icon] = value
end

function MB.SetKindIcon(kind, form, id)
  if kind == "new" then
    if form == "style" then MB.SetIcon(id) end
    return
  end
  local key = Kinds.KEY[kind]
  if not (key and key.icon) then return end
  local value
  if form == "same" then
    value = "same"
  elseif form == "style" and ICONS[id] then
    value = id
  elseif form == "art" and Kinds.ARTS[id] and Kinds.ARTS[id].kinds[kind] then
    value = "art:" .. id
  else
    return
  end
  local prefs = Settings()
  Kinds.Write(prefs, kind, value, Kinds.Snooze(prefs, kind))
  Refresh()
end

-- The host the options ask about: where the icon is drawn now, or would be
-- (EllesmereUI's button while it is dressed, its ring or header art where
-- that dresses it; Postbox's own otherwise).
local function HostNow()
  local btn = euiSkin.applied and euiSkin.button
  local icon = btn and btn._icon
  if not icon then return MB.IsHostStyled() and "eui" or "own" end
  if icon._classicMasked or MB.Num(icon.GetNumPoints and icon:GetNumPoints(), 1) > 1 then return "frame" end
  return "eui"
end

function MB.GetSnooze(kind)
  return Kinds.Snooze(Settings(), kind)
end

function MB.SetSnooze(kind, on)
  local key = Kinds.KEY[kind]
  if not (key and key.snooze) then return end
  local prefs = Settings()
  local v = Kinds.Value(prefs, kind)
  local value = nil
  if v then value = (v.form == "art") and ("art:" .. v.id) or v.id end
  Kinds.Write(prefs, kind, value, on and true or false)
  Refresh()
end

function MB.CanSnooze(kind)
  local key = Kinds.KEY[kind]
  if not (key and key.snooze) then return false, nil end
  local prefs = Settings()
  local v = Kinds.Value(prefs, kind)
  local why = Kinds.NoLayer(v and v.spec or ICONS[IconId(prefs.icon)], HostNow())
  if why then return false, why end
  return true, nil
end

function MB.CanSwap(kind)
  return Looks.ROWS[kind] ~= nil and kind ~= "new", nil
end

-- The pictured list, one per kind, made once.
Kinds.choices = {}
function MB.KindIconChoices(kind)
  if not Looks.ROWS[kind] then return nil end
  local list = Kinds.choices[kind]
  if not list then
    list = {}
    if kind ~= "new" then
      list[#list + 1] = { group = "same", form = "same" }
      for _, id in ipairs(Kinds.ART_ORDER) do
        local art = Kinds.ARTS[id]
        if art and art.kinds[kind] then
          list[#list + 1] = { group = "art", form = "art", id = id, texture = art.texture, aspect = art.aspect,
            name = art.name }
        end
      end
    end
    for _, id in ipairs(MB.ICON_ORDER) do
      local spec = ICONS[id]
      if spec then
        list[#list + 1] = { group = "style", form = "style", id = id, texture = spec.texture, atlas = spec.atlas,
          aspect = spec.aspect }
      end
    end
    Kinds.choices[kind] = list
  end
  local style = ICONS[IconId(Settings().icon)]
  for i = 1, #list do
    local e = list[i]
    if e.group == "same" then
      -- The style it draws, as it is now.
      e.texture, e.atlas, e.aspect = style.texture, style.atlas, style.aspect
    end
    e.available, e.why = true, nil
  end
  return list
end

-- The parts of the look kind `kind` shows with (its tick aside).
function MB.GetKindParts(kind)
  if not Looks.ROWS[kind] then return false, false, false end
  local prefs = Settings()
  local look = Looks.Get(prefs, kind)
  if look == "hide" then look = Looks.Kept(prefs, kind) end
  return Looks.Parts(prefs, kind, look)
end

function MB.CanSize(kind)
  local row = Looks.ROWS[kind]
  return row ~= nil and row.ok.small == true
end

-- Every kind can be dimmed (s42 dim): section 1b.
function MB.CanDim(kind)
  return Looks.ROWS[kind] ~= nil
end

-- One part set: `which` 1 size, 2 dim, 3 glow.
function Looks.SetPart(kind, which, on)
  if not Looks.ROWS[kind] then return end
  local parts = { MB.GetKindParts(kind) }
  parts[which] = on and true or false
  Looks.Write(Settings(), kind, parts[1], parts[2], parts[3])
  Refresh()
end

function MB.SetKindSize(kind, size)
  if size ~= "full" and size ~= "small" then return end
  if not MB.CanSize(kind) then return end
  Looks.SetPart(kind, 1, size == "small")
end

function MB.SetKindDim(kind, on)
  if not MB.CanDim(kind) then return end
  Looks.SetPart(kind, 2, on)
end

function MB.SetKindGlow(kind, on)
  if not MB.KindCanGlow(kind) then return end
  Looks.SetPart(kind, 3, on)
end

function MB.KindCanGlow(kind)
  local row = Looks.ROWS[kind]
  return row ~= nil and row.ok.glow == true
end

function MB.GetKindGlowColor(kind)
  if not MB.KindCanGlow(kind) then return nil end
  return Kinds.GlowMode(Settings(), kind)
end

function MB.SetKindGlowColor(kind, mode)
  if not MB.KindCanGlow(kind) then return end
  if mode ~= nil and (not GLOW_COLORS[mode] or mode == "custom") then return end
  Settings()[Kinds.KEY[kind].glow] = mode
  Refresh()
end

function MB.GetKindGlowCustom(kind)
  if not MB.KindCanGlow(kind) then return nil end
  return CustomRGB(Kinds.KEY[kind].hex)
end

function MB.KindGlowRGB(kind, mode)
  if not MB.KindCanGlow(kind) then return GlowRGB(mode or GlowColorMode()) end
  return Kinds.GlowRGB(Settings(), kind, mode)
end

function MB.PickKindGlowColor(kind, after)
  if not MB.KindCanGlow(kind) then return false end
  local key = Kinds.KEY[kind]
  local r, g, b = Kinds.GlowRGB(Settings(), kind)
  return PickColorFor(key.glow, key.hex, r, g, b, after)
end

function MB.GetKindPulse(kind)
  if not MB.KindCanGlow(kind) then return nil end
  local prefs = Settings()
  return Kinds.Pulse(prefs, kind), prefs[Kinds.KEY[kind].pulse] ~= nil
end

function MB.SetKindPulse(kind, level)
  if not MB.KindCanGlow(kind) then return end
  if level ~= nil and level ~= "off" and not MB.PULSE_SPEC[level] then return end
  Settings()[Kinds.KEY[kind].pulse] = level
  Refresh()
end

function MB.GetKindShadow(kind)
  local key = Kinds.KEY[kind]
  if not key then return nil end
  local prefs = Settings()
  return Kinds.Shadow(prefs, kind), prefs[key.shadow] ~= nil
end

function MB.SetKindShadow(kind, on)
  local key = Kinds.KEY[kind]
  if not key then return end
  if on ~= nil then on = on == true end
  Settings()[key.shadow] = on
  Refresh()
end

-- The kind's icon drawn as the map draws it on Postbox's own button (the
-- options draw what a player chooses; EllesmereUI's button sizes its own).
function MB.PaintKind(set, kind, size, o)
  if not Looks.ROWS[kind] then return false end
  local prefs = Settings()
  local shown, small, dim, glowing = Looks.Drawn(prefs, kind, o)
  local glowShown = set.glow
  if not shown then
    set.icon:Hide()
    if set.kinds then Kinds.Hide(set.kinds) end
    if glowShown then set.glow:Hide() end
    if set.pulse then set.pulse:Stop() end
    if set.shadow then set.shadow:Hide() end
    return false
  end
  local spec, ov = Kinds.Resolve(prefs, kind, "own")
  if not set.kinds then set.kinds = Kinds.Set(set.holder, set.icon, 0) end
  local k = small and MB.RestScale(size, MB.REST_SCALE) or 1
  local alpha = (not dim and 1) or (small and MB.REST_SMALL_ALPHA) or REST_ALPHA
  local gray, r, g, b = Looks.Tint(prefs, kind, o and o.color)
  local w = size * k
  Kinds.Paint(set.kinds, spec, ov, w, w * (spec.aspect or 1), gray, r, g, b, alpha, false)
  set.icon:SetAlpha(alpha)
  set.icon:Show()
  if set.glow then
    if glowing then
      set.glow:SetSize(size * GLOW_SCALE, size * GLOW_SCALE)
      set.glow:SetVertexColor(Kinds.GlowRGB(prefs, kind, o and o.glow))
      set.glow:SetAlpha(1)
      set.glow:Show()
      if set.pulse then
        local level = Kinds.Pulse(prefs, kind)
        Looks.PulseTo(set.pulse, level)
        if level ~= "off" and not set.still then
          if not set.pulse:IsPlaying() then set.pulse:Play() end
        else
          set.pulse:Stop()
        end
      end
    else
      if set.pulse then set.pulse:Stop() end
      set.glow:Hide()
    end
  end
  if set.shadow then
    set.shadow:SetSize(size * 1.8 * k, size * 1.8 * k)
    set.shadow:SetAlpha(small and MB.REST_SHADOW_ALPHA or 0.9)
    set.shadow:SetShown(Kinds.Shadow(prefs, kind) or small)
  end
  return true, Kinds.Box(spec, ov), spec
end

-- One entry of MB.KindIconChoices drawn as its picture, in the art's own
-- colors, onto `set` ({ holder, icon }), centred in `holder` at `size`: the
-- style or the art, as Postbox's own button would draw it (Kinds.Paint).
-- For the options' list, whose entries are choices not yet made: nothing
-- saved is read but New mail's style.
function MB.PaintChoice(set, entry, size)
  local style = ICONS[IconId(Settings().icon)]
  local spec, ov = style, nil
  if entry.form == "art" then
    spec = Kinds.ARTS[entry.id]
  elseif entry.form == "style" then
    spec = ICONS[entry.id]
  end
  if not spec then
    set.icon:Hide()
    if set.kinds then Kinds.Hide(set.kinds) end
    return false
  end
  if not set.kinds then set.kinds = Kinds.Set(set.holder, set.icon, 0) end
  Kinds.Paint(set.kinds, spec, ov, size, size * (spec.aspect or 1), false, 1, 1, 1, 1, false)
  set.icon:SetAlpha(1)
  set.icon:Show()
  return true
end

function MB.PaintMarkerFace(holder, anchor, size, shape, color)
  PaintMark(holder, anchor, size, true, shape or MarkerShape(), "CENTER", 0, 0, color or MarkerColorMode(), nil)
end

-------------------------------------------------------------
-- 8c. The options' stage (Core/OptionsMinimap.lua)
--
-- The Minimap tab's preview draws one kind of mail as Postbox's own button
-- draws it (ApplyLook): the same layers made the same way (the art holder
-- scaled for Small, the shadow and the glow on it, the icon and its twin,
-- the count and the marker on the icon's full-size rect over it), the
-- same looks, colors, glow and pulse, and between two
-- kinds the same motion (Motion: the grow and the shrink, the crossfade
-- between looks of one size, the glow in and out). Only what decides is
-- the caller's: the kind, not the mail; the count a sample (STAGE_COUNT);
-- the marker whenever it is on, as a sample, not only for mail to warn
-- about; and a choice pointed at in the tab's lists (`o`, below) drawn in
-- place of what is saved, saving nothing.
--   MB.StageFigure(parent) -> fig     made once per figure.
--   MB.PaintStage(fig, kind, size[, o[, move]]) -> shown
--       `o` (nil, or a table the caller keeps and fills): size ("full" or
--       "small"), dim, glowOn (the look's parts, section 1b), color (an
--       MB.COLORS id), glow (a GLOW_COLORS id), pulse (a level), entry (an
--       MB.KindIconChoices entry), mark (a table: on, shape, color, corner,
--       x, y, size; each nil reads what is saved). `move`: from what this figure
--       showed last to this, as the map moves between kinds.
--   MB.StopStage(fig)   every group of the figure stopped where it stands.
--   MB.StageShape() -> "round" | "box", height   the map's outline as the
--       player's minimap has it (MinimapOutline: ElvUI's or EllesmereUI's
--       square or 4:3 map, else round, as the game's own is).
--   MB.StagePoint(size[, anchor[, corner]]) -> dx, dy   where the icon
--       stands from the middle of
--       a map 140 units across, +x right, +y up, worked out from what is
--       saved, never read back from a frame: on Postbox's own button its
--       Anchor and Position by RimOffset's rule (MB.RimPoint; Outside past
--       the map's art, whose ring reaches its edge) and its Offset,
--       Anywhere on screen its saved offset, Blizzard's default the stock
--       spot and its Offset (STAGE_BLIZZARD_FOREVER, measured, on WoW
--       Forever; STAGE_BLIZZARD, drawn, on Retail: the frame may be moved
--       by a UI). `anchor` (an MB.ANCHORS id) and `corner` (a Position),
--       a choice pointed at in the options, in place of the saved one; on
--       EllesmereUI's button where their Mail Position puts it (their
--       profile, as MinimapOutline reads it): a corner of the map's box and
--       their offsets, or their row of buttons by the map (its first place,
--       near enough).
-- Nothing here runs unless a figure is painted; a figure at rest runs only
-- the glow's pulse, as the map's, while its look glows and it is shown.
-------------------------------------------------------------
MB.STAGE_COUNT = { off = 0, me = 3, all = 12 }
MB.STAGE_MARK = {}
MB.STAGE_RADIUS, MB.STAGE_BLIZZARD = 70, { -58, 60 }
-- WoW Forever's own spot, measured on his screenshot with Postbox off (the
-- ring's outer edge fitted as the stage map's edge); Retail's is not
-- measured and stays the drawn one above.
MB.STAGE_BLIZZARD_FOREVER = { -40, 82 }

function MB.StageShape()
  return MinimapOutline()
end

function MB.StagePoint(size, anchor, corner)
  local R = MB.STAGE_RADIUS
  local outline, height = MinimapOutline()
  local tall = (outline == "box") and R * height or R
  if MB.IsHostStyled() then
    local mm = EuiMinimapProfile() or MB.STAGE_MARK
    local btn = MB.Num(tonumber(mm.interactableBtnSize), 22)
    local corner = mm.mailPosition
    local half = btn / 2
    if type(corner) == "string" and ANCHOR_X[corner] and ANCHOR_X[corner] ~= 0 and ANCHOR_Y[corner] ~= 0 then
      return ANCHOR_X[corner] * (R - half) + MB.Num(tonumber(mm.mailOffsetX), 0),
        ANCHOR_Y[corner] * (tall - half) + MB.Num(tonumber(mm.mailOffsetY), 0)
    end
    -- Their row of buttons: "tl" etc. its corner, "Down"/"Up" along the
    -- map's side, "Right"/"Left" along its top or bottom.
    local row = type(mm.elementRowPosition) == "string" and mm.elementRowPosition or "tlDown"
    local sx = (row:sub(2, 2) == "r") and 1 or -1
    local sy = (row:sub(1, 1) == "b") and -1 or 1
    if row:find("Down") or row:find("Up") then return sx * (R + half), sy * (tall - half) end
    return sx * (R - half), sy * (tall + half)
  end
  local prefs = Settings()
  local saved = MB.AnchorOf(prefs)
  anchor = anchor or saved
  local px, py = MB.PlaceOffset(prefs.placeX), MB.PlaceOffset(prefs.placeY)
  local x, y
  if anchor == "FREE" then
    -- Its saved spot, kept only while it is the Anchor; else where the
    -- icon stands now, as choosing it holds (MB.SetAnchor).
    x, y = tonumber(prefs.offsetX), tonumber(prefs.offsetY)
    if saved == "FREE" and x and y then return x, y end
    if saved == "FREE" or saved == "BLIZZARD" then return MB.RimPoint(R, CurrentAngle(), outline, height, size) end
    anchor = saved
  end
  if anchor == "BLIZZARD" then
    local spot = ns.IsForever and MB.STAGE_BLIZZARD_FOREVER or MB.STAGE_BLIZZARD
    x, y = spot[1], spot[2]
  else
    local angle = corner and POSITION_ANGLES[corner] or CurrentAngle()
    if anchor == "OUTSIDE" then
      -- The stage's map art carries its ring to its edge: no band past it.
      x, y = MB.RimPoint(R, angle, outline, height, size, true, 0)
    else
      x, y = MB.RimPoint(R, angle, outline, height, size)
    end
  end
  if px ~= 0 or py ~= 0 then x, y = x + px, y + py end
  return x, y
end

function MB.StageFigure(parent)
  local fig = CreateFrame("Frame", nil, parent)
  fig:SetSize(DEFAULTS.size, DEFAULTS.size)
  local art = CreateFrame("Frame", nil, fig)
  art:SetPoint("CENTER", fig, "CENTER", 0, 0)
  art:SetSize(DEFAULTS.size, DEFAULTS.size)
  local shadow = art:CreateTexture(nil, "BACKGROUND", nil, -1)
  shadow:SetPoint("CENTER", art, "CENTER", 0, -1)
  shadow:SetTexture(MEDIA .. "minimap-glow.tga")
  shadow:SetVertexColor(0, 0, 0)
  shadow:Hide()
  local glow = art:CreateTexture(nil, "BACKGROUND", nil, 0)
  glow:SetPoint("CENTER")
  glow:SetTexture(MEDIA .. "minimap-glow.tga")
  glow:SetBlendMode("ADD")
  glow:Hide()
  local icon = art:CreateTexture(nil, "ARTWORK")
  icon:SetPoint("CENTER")
  local twin = art:CreateTexture(nil, "ARTWORK", nil, 4)
  twin:SetPoint("CENTER")
  twin:Hide()
  -- The marker and the count over the art, on the icon's full-size rect.
  local over = CreateFrame("Frame", nil, fig)
  over:SetPoint("CENTER", fig, "CENTER", 0, 0)
  over:SetSize(DEFAULTS.size, DEFAULTS.size)
  over:SetFrameLevel(art:GetFrameLevel() + 2)
  local ref = over:CreateTexture(nil, "ARTWORK")
  ref:SetPoint("CENTER")
  local pulse = glow:CreateAnimationGroup()
  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  fade:SetFromAlpha(1)
  fade:SetToAlpha(0.55)
  fade:SetDuration(1.6)
  fade:SetSmoothing("IN_OUT")
  pulse.__pbFade = fade
  fig.art, fig.shadow, fig.glow, fig.icon, fig.twin = art, shadow, glow, icon, twin
  fig.over, fig.ref, fig.pulse = over, ref, pulse
  fig.set, fig.twins = Kinds.Set(art, icon, 0), Kinds.Set(art, twin, 4)
  -- Its grow's end puts the count on, as the button's does.
  fig.mv = Motion.Build(art, fig.set, fig.twins, glow, pulse, function()
    if fig.__pbUp then PaintCount(over, ref, fig.__pbSide or DEFAULTS.size, fig.__pbN or 0, false) end
  end)
  -- The arrival's halo, for Play moving into New mail (MB.PaintStage):
  -- hidden but while it swells.
  local halo, swell = BuildAlertHalo(art)
  halo:Hide()
  swell.__pbHide = true
  Motion.Halo(fig.mv, halo, swell)
  return fig
end

function MB.StopStage(fig)
  if not fig then return end
  Motion.Quiet(fig.mv)
  if fig.pulse:IsPlaying() then fig.pulse:Stop() end
  if not Motion.Busy(fig.mv) then Kinds.Hide(fig.twins) end
end

-- Whether a figure's motion, its pulse or its swell is running (the
-- options' proof that nothing is left playing).
function MB.StageBusy(fig)
  return fig ~= nil and (Motion.Busy(fig.mv) or fig.pulse:IsPlaying() or fig.mv.swell:IsPlaying())
end

function MB.PaintStage(fig, kind, size, o, move)
  if not Looks.ROWS[kind] then return false end
  o = o or MB.STAGE_MARK
  local prefs = Settings()
  local shown, small, dim, glowing = Looks.Drawn(prefs, kind, o)
  local art, over, ref, mv = fig.art, fig.over, fig.ref, fig.mv
  fig:SetSize(size, size)
  art:SetSize(size, size)
  over:SetSize(size, size)
  fig.__pbSide = size
  if not shown then
    Motion.Stop(mv)
    Kinds.Hide(fig.set)
    Kinds.Hide(fig.twins)
    fig.pulse:Stop()
    fig.glow:Hide()
    fig.shadow:Hide()
    fig.__pbUp, fig.__pbN = false, 0
    PaintCount(over, ref, size, 0, false)
    PaintMark(over, ref, size, false)
    return false
  end
  local spec, ov = Kinds.Resolve(prefs, kind, "own")
  local e = o.entry
  if e then
    -- A choice of the kind's icon list, pointed at: drawn as it would be
    -- chosen (MB.PaintChoice's reading), with the snooze mark it would then
    -- wear.
    local style = ICONS[IconId(prefs.icon)]
    if e.form == "style" then
      spec = ICONS[e.id] or style
    elseif e.form == "art" then
      spec = Kinds.ARTS[e.id] or style
    else
      spec = style
    end
    ov = Kinds.Over(prefs, kind, spec, "own")
  end
  local bright = not dim
  local k = small and MB.RestScale(size, MB.REST_SCALE) or 1
  local alpha = (not dim and 1) or (small and MB.REST_SMALL_ALPHA) or REST_ALPHA
  local gray, tr, tg, tb = Looks.Tint(prefs, kind, o.color)
  local level = o.pulse or Kinds.Pulse(prefs, kind)
  local pulseOn = level ~= "off" and not fig.still
  local h = size * (spec.aspect or 1)
  fig.twin:SetSize(size, h)
  ref:SetSize(size, h)
  -- From what it showed last, as ApplyLook moves the button.
  local wasK, wasBright, wasAlpha, wasGlow, wasUp = fig.__pbK, fig.__pbBright, fig.__pbAlpha, fig.__pbGlow,
    fig.__pbUp
  local wasGray, wasR, wasG, wasB = fig.__pbGray, fig.__pbR, fig.__pbG, fig.__pbB
  local wasSpec, wasOv = fig.__pbSpec, fig.__pbOv
  local tinted = wasGray ~= gray or wasR ~= tr or wasG ~= tg or wasB ~= tb
  local drawn = wasSpec ~= spec or wasOv ~= ov
  local changed = wasK ~= k or wasBright ~= bright or wasGlow ~= glowing or tinted or drawn
  local a0 = (changed or fig.pulse.__pbLvl ~= level) and Motion.GlowNow(mv) or nil
  if changed then Motion.Stop(mv) end
  Looks.PulseTo(fig.pulse, level)
  local shown = fig:IsVisible() and true or false
  local animate = move and changed and wasUp and wasK ~= nil and wasK ~= k and shown
  local cross = move and changed and not animate and wasUp and wasK == k and shown
    and not spec.atlas and not (wasSpec and wasSpec.atlas)
  -- Play moving into New mail shows its arrival as the map does: the swell
  -- with the glow, where New mail glows and its Pulse is not Off; from an
  -- empty map, the glow and swell after a rest (`appear`). Only Play moves
  -- the stage (`move`): a tile picked by hand is drawn at once, no swell.
  local swell = move and kind == "new" and glowing and pulseOn and shown and (animate or cross or not wasUp)
  local appear = swell and not wasUp
  fig.__pbK, fig.__pbBright, fig.__pbAlpha, fig.__pbGlow, fig.__pbUp = k, bright, alpha, glowing, true
  fig.__pbGray, fig.__pbR, fig.__pbG, fig.__pbB = gray, tr, tg, tb
  fig.__pbSpec, fig.__pbOv = spec, ov
  art:SetScale(k)
  Kinds.Paint(fig.set, spec, ov, size, h, gray, tr, tg, tb, alpha, false)
  fig.icon:SetAlpha(alpha)
  if not Motion.Busy(mv) then Kinds.Hide(fig.twins) end
  local glow, pulse = fig.glow, fig.pulse
  mv.gw, mv.gh = size * GLOW_SCALE, size * GLOW_SCALE
  glow:SetSize(mv.gw, mv.gh)
  glow:SetVertexColor(Kinds.GlowRGB(prefs, kind, o.glow))
  local glowMove = nil
  if (animate or cross) and glowing ~= (wasGlow and true or false) then glowMove = glowing and "in" or "out" end
  if appear then glowMove = "in" end
  if glowMove then
    -- The motion's (Motion.Play, below).
  elseif Motion.GlowBusy(mv) then
    mv.wantPulse = glowing and pulseOn
  elseif glowing and Motion.Settle(mv, a0, pulseOn) then
    -- Eased back to full from where it stood, its pulse after.
  elseif glowing then
    glow:SetAlpha(1)
    glow:Show()
    if pulseOn then
      if not pulse:IsPlaying() then Motion.Pulse(mv) end
    else
      pulse:Stop()
    end
  else
    pulse:Stop()
    glow:Hide()
  end
  -- (Shown below, with the motion: Motion.Ground.)
  local shadow = fig.shadow
  shadow:SetSize(size * 1.8, size * 1.8)
  -- The count's sample at full size only, in once a grow is over, and only
  -- on a kind the map's number stands on (MB.CountFits); the marker on the
  -- full-size rect, as on the map.
  local cmode = CountMode(prefs)
  local n = (not small and MB.CountFits(cmode, kind)) and (MB.STAGE_COUNT[cmode] or 0) or 0
  fig.__pbN = n
  PaintCount(over, ref, size, (animate and k > wasK) and 0 or n, false)
  local m = o.mark or MB.STAGE_MARK
  local on = m.on
  if on == nil then on = MarkerOn(prefs) end
  PaintMark(over, ref, size, on, m.shape or MarkerShape(prefs), m.corner or MarkerCorner(prefs),
    m.x or prefs.markerX, m.y or prefs.markerY, m.color or MarkerColorMode(prefs), Kinds.Box(spec, ov),
    m.size or prefs.markerSize)
  local sr, sg, sb
  if swell then sr, sg, sb = Kinds.GlowRGB(prefs, kind, o.glow) end
  if animate or cross then
    -- As ApplyLook: the twin only where the icon's own look moved.
    local fade = Motion.Faded(cross, bright ~= wasBright or tinted or drawn, wasAlpha, alpha, mv)
    if (animate or fade) and not Motion.Kept(mv) then
      local was = wasSpec or spec
      Kinds.Paint(fig.twins, was, wasOv, size, size * (was.aspect or 1), wasGray and true or false, wasR or 1,
        wasG or 1, wasB or 1, wasAlpha or alpha, false)
    end
    Motion.Play(mv, wasK, k, fade or bright ~= wasBright or tinted or drawn, wasGray, wasAlpha or alpha, alpha,
      glowMove, pulseOn, cross, a0, swell, sr, sg, sb, drawn)
  elseif appear then
    Motion.Play(mv, k, k, false, false, alpha, alpha, "in", pulseOn, false, 0, true, sr, sg, sb)
  end
  Motion.Ground(mv, shadow, small and MB.REST_SHADOW_ALPHA or 0.9, (Kinds.Shadow(prefs, kind) or small) and true
    or false, animate or cross)
  return true
end

function MB.GetPosition()
  local position = NormalizeSettings(Settings()).position
  if IsKnownPosition(position) then return position end
  return DEFAULTS.position
end

function MB.SetPosition(position)
  if not IsKnownPosition(position) then return end
  local prefs = NormalizeSettings(Settings())
  prefs.position = position
  -- Keep the angle in step so a later switch to CUSTOM starts from where the
  -- icon already is instead of teleporting it.
  if POSITION_ANGLES[position] then prefs.angle = POSITION_ANGLES[position] end
  -- Leaving FREE drops its offset, so choosing FREE again later starts from
  -- wherever the icon is THEN, not a spot from a dead layout. Choosing FREE
  -- moves nothing: Reposition seeds the offset from the current spot and
  -- the next shift-drag goes anywhere.
  if position ~= "FREE" then
    prefs.offsetX, prefs.offsetY = nil, nil
  end
  Refresh()
end

-- Options > Minimap, the Icon section (2.1): Anchor, Position, Offset and
-- Reset (section 4 says what each place is). Each writes only what 2.0
-- wrote, and `ring`, `placeX`, `placeY`.
function MB.GetAnchor()
  return MB.AnchorOf(NormalizeSettings(Settings()))
end

-- Blizzard's default and Anywhere on screen are their positions, as the
-- old list's choices were. Inside and Outside Minimap: the corner the
-- saved angle stands at, else Custom there; Outside alone writes `ring`.
-- Anywhere on screen starts where the icon stands (Reposition holds it,
-- from Blizzard's default at the rim's spot as before).
function MB.SetAnchor(id)
  local prefs = NormalizeSettings(Settings())
  local was = MB.AnchorOf(prefs)
  if id == "BLIZZARD" then
    prefs.position, prefs.ring = "BLIZZARD", nil
    prefs.offsetX, prefs.offsetY = nil, nil
  elseif id == "INSIDE" or id == "OUTSIDE" then
    prefs.position = MB.GetPlaceCorner()
    prefs.ring = (id == "OUTSIDE") and "outer" or nil
    prefs.offsetX, prefs.offsetY = nil, nil
  elseif id == "FREE" then
    if was ~= "FREE" then
      local minimap = _G.Minimap
      if minimap and was ~= "BLIZZARD" and not (tonumber(prefs.offsetX) and tonumber(prefs.offsetY)) then
        local x, y = RimOffset(minimap, prefs)
        local px, py = MB.PlaceOffset(prefs.placeX), MB.PlaceOffset(prefs.placeY)
        prefs.offsetX, prefs.offsetY = x + px, y + py
      end
      prefs.position, prefs.ring = "FREE", nil
    end
  else
    return
  end
  Refresh()
end

-- Position: the corner or Custom the icon stands at on its ring; on
-- Blizzard's default and Anywhere on screen, the one it goes back to.
function MB.GetPlaceCorner()
  local prefs = NormalizeSettings(Settings())
  local position = prefs.position
  if POSITION_ANGLES[position] or position == "CUSTOM" then return position end
  return MB.CornerOf(tonumber(prefs.angle) or DEFAULTS.angle)
end

function MB.GetPlaceX() return MB.PlaceOffset(Settings().placeX) end
function MB.GetPlaceY() return MB.PlaceOffset(Settings().placeY) end

-- 0 is stored as nothing, as a reset leaves it.
function MB.SetPlaceX(v)
  if tonumber(v) == nil then return end
  v = MB.PlaceOffset(v)
  Settings().placeX = (v ~= 0) and v or nil
  Refresh()
end

function MB.SetPlaceY(v)
  if tonumber(v) == nil then return end
  v = MB.PlaceOffset(v)
  Settings().placeY = (v ~= 0) and v or nil
  Refresh()
end

-- Reset, beside Lock position: the starting place (Inside Minimap, Top
-- right: DEFAULTS), the Offset, the outer ring and any dragged spot
-- cleared. Lock position stays as it is: a locked icon is still put back.
function MB.ResetPlace()
  local prefs = NormalizeSettings(Settings())
  prefs.position, prefs.angle = DEFAULTS.position, DEFAULTS.angle
  prefs.ring, prefs.placeX, prefs.placeY, prefs.offsetX, prefs.offsetY = nil, nil, nil, nil, nil
  Refresh()
end

-- Mail just arrived. Called by Core/MailMemory.lua, which owns the arrival
-- detection for the whole addon -- one witness, so the badge and the alert
-- can never disagree about what counts as new.
--
-- One arrival, one alert. An auction purchase is announced the moment it
-- completes, and its mail landing seconds later raises the unread flag and
-- announces it again: the same mail, sound and swell twice. A repeat inside
-- ALERT_REPEAT seconds is that echo, and is let pass quietly -- the sound
-- from the last one heard, the swell from the last one seen
-- (Motion.lastAt).
--
-- The swell (Motion.Swell) is part of New mail's look: it plays only where
-- the icon then shows New mail with its glow on and its Pulse not Off, on
-- whichever button is on screen. The arrival is announced (Mail Memory
-- hears UPDATE_PENDING_MAIL first) before the icon reads it, so it is kept
-- (Motion.wantAt) and taken by the icon's own move into New mail, the
-- swell coming up with the glow (Motion.Take, in the painters), or by
-- FlushFlash once the icon has read it: over the glow already breathing,
-- or with the glow where the icon has just come up. Where the icon then
-- shows anything else it is let go, so no later change ever swells for it;
-- one kept while the icon is off screen is let go after ALERT_REPEAT. No
-- timer: it is only ever looked at as the icon reads the mail.
local ALERT_REPEAT = Motion.REPEAT
local lastAlertAt = nil

local function Now()
  return type(GetTime) == "function" and GetTime() or nil
end

-- The motion of whichever button is on screen, and whether it is seen. In
-- EllesmereUI's skin mode that is THEIR button wearing our art; everywhere
-- else it is ours.
local function SwellHost()
  if MB.IsHostStyled() and euiSkin.applied and euiSkin.button then
    local btn = euiSkin.button
    local overlay = btn.__pbOverlay
    return overlay and overlay.__pbMotion, btn:IsVisible()
  end
  local button = MB._button
  return button and button.mv, button and button:IsShown()
end

-- The sounds Sound on new mail offers (MB.ALERT_TONES, in the list's order,
-- each in its group, MB.TONE_GROUP), all of them quiet things that say
-- "something arrived" and nothing else -- no group, social, quest or combat
-- alert, which over mail only confuse:
--
--   * Postbox's own: short, soft sounds made for it (Media/Sounds, made by
--     .dev/tools/gen-sounds.py from sines and noise alone), then four of a
--     cash register for a sale (heard on either list): Ker-ching, Quick
--     ker-ching and Cash register, recordings from Freesound, CC0, edited
--     by .dev/tools/import-sounds.py, and Register bell, gen-sounds.py's.
--   * The game's: UI sounds by their SOUNDKIT names, each with the kit's
--     number where the client's table lacks the name. "chime" is the one
--     the old switch played: the client's new-mail sound where it has one,
--     its whisper chime otherwise.
--   * Other addons': whatever LibSharedMedia-3.0 holds, where another addon
--     (ElvUI, WeakAuras, ...) has loaded it. Postbox embeds no library; it
--     only reads one that is there. Kept as "lsm:" and the sound's name, and
--     looked up when it plays: one gone since (its addon off) plays the mail
--     chime instead, never nothing, and the options say so.
--   * EllesmereUI's: its own alert sounds, where it is loaded, read from
--     its catalogue at run time (EuiTones, below) and kept as "eui:" and
--     its id; one gone since plays the mail chime the same way.
--
-- Every one plays on the channel PlaySound uses by default, "SFX", so the
-- player's Sound Effects volume and switch govern them all alike.
local ALERT_TONES = {
  "off", "soft", "bell", "tock", "rise", "marimba", "bubble", "glass", "notes", "bump",
  "kerching", "quickching", "register", "regbell",
  "chime", "page", "ping", "auction", "clock",
}
MB.ALERT_TONES = ALERT_TONES
local SOUND_DIR = "Interface\\AddOns\\Postbox\\Media\\Sounds\\"
local TONE_FILE = {
  soft    = SOUND_DIR .. "soft-chime.ogg",
  bell    = SOUND_DIR .. "small-bell.ogg",
  tock    = SOUND_DIR .. "wood-tock.ogg",
  rise    = SOUND_DIR .. "soft-rise.ogg",
  marimba = SOUND_DIR .. "marimba.ogg",
  bubble  = SOUND_DIR .. "bubble.ogg",
  glass   = SOUND_DIR .. "glass-tick.ogg",
  notes   = SOUND_DIR .. "three-notes.ogg",
  bump    = SOUND_DIR .. "low-bump.ogg",
  kerching   = SOUND_DIR .. "ker-ching.ogg",
  quickching = SOUND_DIR .. "quick-ker-ching.ogg",
  register   = SOUND_DIR .. "cash-register.ogg",
  regbell    = SOUND_DIR .. "register-bell.ogg",
}
local TONE_KIT = {
  chime   = { "UI_MAIL_ARRIVED", "TELL_MESSAGE", 3081 },
  page    = { "IG_ABILITY_PAGE_TURN", nil, 836 },
  ping    = { "MAP_PING", nil, 3175 },
  auction = { "AUCTION_WINDOW_OPEN", nil, 5274 },
  clock   = { "ALARM_CLOCK_WARNING_3", nil, 12889 },
}
MB.TONE_GROUP = {
  soft = "postbox", bell = "postbox", tock = "postbox", rise = "postbox", marimba = "postbox",
  bubble = "postbox", glass = "postbox", notes = "postbox", bump = "postbox",
  kerching = "postbox", quickching = "postbox", register = "postbox", regbell = "postbox",
  chime = "game", page = "game", ping = "game", auction = "game", clock = "game",
  coins = "game",
}
-- Sound on a sale (f88 S01, S02) offers every sound above and one more of
-- the game's, its own default: the loot coins, the clink of gold. Offered
-- there only: the mail list dropped it in 1.60 (it is heard all day while
-- looting, and over mail it says nothing), and a profile that chose it
-- then still reads as the mail chime (AlertTone). By its SOUNDKIT name on
-- both clients, its number where the client's table lacks the name.
MB.SALE_KIT = { coins = { "LOOT_WINDOW_COIN_SOUND", nil, 120 } }
-- The sale list's order: the mail list's, the coins first of the game's.
MB.SALE_TONES = {}
for i = 1, #ALERT_TONES do
  local id = ALERT_TONES[i]
  if id == "chime" then MB.SALE_TONES[#MB.SALE_TONES + 1] = "coins" end
  MB.SALE_TONES[#MB.SALE_TONES + 1] = id
end
MB.TONE_CHANNEL = "SFX"
local LSM_PREFIX = "lsm:"
MB.LSM_PREFIX = LSM_PREFIX

-- LibSharedMedia-3.0, where another addon has loaded it; nil otherwise.
local function SharedMedia()
  local stub = _G.LibStub
  if type(stub) ~= "table" and type(stub) ~= "function" then return nil end
  local ok, lsm = pcall(stub, "LibSharedMedia-3.0", true)
  if ok and type(lsm) == "table" and type(lsm.Fetch) == "function" then return lsm end
  return nil
end

-- name -> the shared sound's file, or nil where it is not registered (or is
-- LibSharedMedia's own silent "None").
local function SharedSound(name)
  local lsm = SharedMedia()
  if not lsm or name == "None" then return nil end
  local ok, path = pcall(lsm.Fetch, lsm, "sound", name, true)
  if ok and (type(path) == "string" or type(path) == "number") then return path end
  return nil
end

-- The other addons' sounds, by name, in LibSharedMedia's own sorted order,
-- less its silent "None"; and a count that moves when one is registered.
-- The list is LibSharedMedia's table, read, never copied; nil without it.
function MB.SharedSounds()
  local lsm = SharedMedia()
  if not lsm or type(lsm.List) ~= "function" then return nil, 0 end
  local ok, list = pcall(lsm.List, lsm, "sound")
  if not ok or type(list) ~= "table" then return nil, 0 end
  return list, #list
end

-- A chosen shared sound's name, from its stored id; nil for any other id.
function MB.SharedName(tone)
  if type(tone) == "string" and tone:sub(1, #LSM_PREFIX) == LSM_PREFIX then
    return tone:sub(#LSM_PREFIX + 1)
  end
  return nil
end

-- Whether a stored shared sound can be found now.
function MB.SharedPresent(tone)
  local name = MB.SharedName(tone)
  return name ~= nil and SharedSound(name) ~= nil
end

-- EllesmereUI's own alert sounds, where EllesmereUI is loaded. It shares
-- them through no LibSharedMedia; it hands every caller fresh tables of
-- its catalogue (EllesmereUI.BuildAlertSoundTables: paths, names and
-- order, by its own ids). Read once, the first time the options or an
-- arrival asks, and kept for the session: the catalogue is fixed data.
-- Every step is guarded, so an EllesmereUI that has changed it can only
-- leave the group out; a sound with no file path of its own (its "None")
-- is left out. Kept as "eui:" and EllesmereUI's id; one gone since plays
-- the mail chime, as a shared sound gone does.
local EuiTones = { PREFIX = "eui:", read = false, list = false, byId = false }
MB.EUI_PREFIX = EuiTones.PREFIX

-- { ids, byId = { [id] = { path, name } } }, or nil without EllesmereUI or
-- a catalogue it can give.
function EuiTones.Get()
  if EuiTones.read then return EuiTones.list or nil end
  local eui = _G.EllesmereUI
  if type(eui) ~= "table" then return nil end
  local build = eui.BuildAlertSoundTables
  if type(build) ~= "function" then return nil end
  EuiTones.read = true
  local ok, paths, names, order = pcall(build)
  if not (ok and type(paths) == "table" and type(names) == "table" and type(order) == "table") then return nil end
  local ids, byId = {}, {}
  for i = 1, #order do
    local id = order[i]
    local path = type(id) == "string" and paths[id] or nil
    local name = type(id) == "string" and names[id] or nil
    if type(path) == "string" and path ~= "" and type(name) == "string" and name ~= "" and not byId[id] then
      ids[#ids + 1] = id
      byId[id] = { path = path, name = name }
    end
  end
  if #ids == 0 then return nil end
  EuiTones.list = { ids = ids, byId = byId }
  return EuiTones.list
end

-- EllesmereUI's sounds for the options: its ids in its order and each
-- one's { path, name }, and how many; nil, 0 without them.
function MB.EuiSounds()
  local list = EuiTones.Get()
  if not list then return nil, nil, 0 end
  return list.ids, list.byId, #list.ids
end

-- A chosen EllesmereUI sound's id, from its stored id; nil for any other.
function MB.EuiId(tone)
  local prefix = EuiTones.PREFIX
  if type(tone) == "string" and tone:sub(1, #prefix) == prefix then
    local id = tone:sub(#prefix + 1)
    if id ~= "" then return id end
  end
  return nil
end

-- A stored EllesmereUI sound's file, or nil where it cannot be found now.
function EuiTones.Path(tone)
  local id = MB.EuiId(tone)
  local list = id and EuiTones.Get()
  local sound = list and list.byId[id]
  return sound and sound.path or nil
end

-- Whether a stored EllesmereUI sound can be found now.
function MB.EuiPresent(tone)
  return EuiTones.Path(tone) ~= nil
end

-- The sound chosen: `alertTone`, or, where none has been chosen, what the
-- old switch said (on: the chime). A sound no longer offered (the group
-- invite, friend online, ready check and coins of 1.60's first builds, and
-- Postbox's own Envelope, offered up to 1.60) reads as the chime: whoever
-- chose one wanted to hear something.
local function AlertTone(prefs)
  local tone = prefs.alertTone
  if TONE_FILE[tone] or TONE_KIT[tone] then return tone end
  if MB.SharedName(tone) or MB.EuiId(tone) then return tone end
  if type(tone) == "string" and tone ~= "off" then return "chime" end
  if prefs.alertSound == true then return "chime" end
  return "off"
end

local function PlayKit(kit)
  if type(PlaySound) ~= "function" then return end
  local named = type(SOUNDKIT) == "table" and SOUNDKIT or nil
  local id = named and (named[kit[1]] or (kit[2] and named[kit[2]])) or kit[3]
  if id then pcall(PlaySound, id, MB.TONE_CHANNEL) end
end

local function PlayFile(path)
  local play = _G.PlaySoundFile
  if type(play) ~= "function" then return end
  pcall(play, path, MB.TONE_CHANNEL)
end

-- Plays `tone` (an id of ALERT_TONES, a shared sound's or EllesmereUI's);
-- nothing for "off" or an unknown id. A shared or EllesmereUI sound that
-- cannot be found plays the mail chime.
function MB.PlayTone(tone)
  local file = TONE_FILE[tone]
  if file then return PlayFile(file) end
  local kit = TONE_KIT[tone] or MB.SALE_KIT[tone]
  if kit then return PlayKit(kit) end
  local path
  if MB.EuiId(tone) then
    path = EuiTones.Path(tone)
    if path then return PlayFile(path) end
    return PlayKit(TONE_KIT.chime)
  end
  local name = MB.SharedName(tone)
  if not name then return end
  path = SharedSound(name)
  if path then return PlayFile(path) end
  PlayKit(TONE_KIT.chime)
end

-- Sound on a sale (f88 S01): `saleTone`, an id as `alertTone`'s or the
-- coins, "off" stored as itself. Unset, it is the coins while Sound on new
-- mail plays something and Off while that is Off, so a player who silenced
-- the mail sound hears nothing new unasked. An id no longer known reads as
-- the coins: whoever chose one wanted to hear something.
local function SaleTone(prefs)
  local tone = prefs.saleTone
  if tone == nil then return (AlertTone(prefs) == "off") and "off" or "coins" end
  if tone == "off" or TONE_FILE[tone] or TONE_KIT[tone] or MB.SALE_KIT[tone] then return tone end
  if MB.SharedName(tone) or MB.EuiId(tone) then return tone end
  return "coins"
end

-- A sale, and the mail sound that waits for it (f88 S01). The auction
-- house's "A buyer has been found" plays Sound on a sale, IN PLACE of Sound
-- on new mail: the game raises its mail flag around the notice, and the
-- pending-mail event that it brings is the sale's, not a letter's. Which of
-- the two comes first is not known, so both orders end the same, one sound:
--   * the notice first: it plays the sale's sound and opens the echo's
--     window (lastAlertAt), so the event after it is quiet, as a
--     purchase's mail is;
--   * the event first: away from a mailbox the mail sound waits TONE_HOLD
--     (as the icon's held drop waits MB.HOLD), and a notice inside the wait
--     takes its place.
-- The wait is ONE one-shot C_Timer.After per arrival (an arrival opens the
-- echo's window, so at most one in ALERT_REPEAT), its callback one function
-- for every arrival, told from an older one by two counts (`armed`,
-- `fired`); `live` false is a wait a notice has taken. No closure, no
-- table, nothing between arrivals. The swell is never held so. `saleAt`: the
-- last sale's sound, so a burst of notices (a commodity sold in parts)
-- plays it once in ALERT_REPEAT; `sale`: the echo's window was opened by a
-- sale, for /postbox debug's words.
MB.TONE_HOLD = 0.5
local Hold = { armed = 0, fired = 0, live = false, saleAt = nil, sale = false }

-- The pending-mail events' record (Core/MailMemory.lua, MM.PendingLog):
-- the held event's line says how its wait ended.
local function HoldSaid(word)
  local memory = ns.MailMemory
  local log = memory and memory.PendingLog
  if log and type(log.Resolve) == "function" then log.Resolve(word) end
end

local function HoldDue()
  Hold.fired = Hold.fired + 1
  if Hold.fired ~= Hold.armed or not Hold.live then return end
  Hold.live = false
  local tone = AlertTone(Settings())
  MB.PlayTone(tone)
  HoldSaid(tone ~= "off" and "yes, after the wait" or "no, Off by then")
end

-- kind: "purchase" for your own auction house purchase, announced by the
-- auction house as it completes (Core/MailMemory.lua, OnPurchaseCompleted);
-- "landing" for an event as a noted sale's gold lands (f88 S06, MailMemory's
-- MM.SaleLandsNow); nil for any other arrival. A purchase stays quiet: the
-- game has just said so itself, at the auction house the player is standing
-- at. A sale's gold landing stays quiet: its sale was heard an hour before.
-- Both still open the echo's window, so their mail landing a moment later
-- is quiet too, and both can still swell the icon. Any other arrival's sound
-- waits TONE_HOLD for a sale's notice (above).
-- -> for /postbox debug's list of pending-mail events (Core/MailMemory.lua):
-- "held" (the sound waits), false (no sound: Off, a purchase, the echo),
-- "sale lands" (quiet for that), "after sale" (the echo of a sale's notice).
function MB.NotifyArrival(kind)
  local now = Now()
  local prefs = Settings()
  local played = false

  if not (now and lastAlertAt and now - lastAlertAt < ALERT_REPEAT) then
    lastAlertAt, Hold.sale = now, false
    if kind == "landing" then
      played = "sale lands"
    elseif kind ~= "purchase" and AlertTone(prefs) ~= "off" then
      Hold.armed, Hold.live = Hold.armed + 1, true
      C_Timer.After(MB.TONE_HOLD, HoldDue)
      played = "held"
    end
  elseif Hold.sale then
    played = "after sale"
  end

  -- The swell: kept for the icon to show (above); over a New mail
  -- already glowing, at once.
  if now and not (Motion.lastAt and now - Motion.lastAt < ALERT_REPEAT) then
    Motion.wantAt = now
    FlushFlash(false, false)
  end
  return played
end

-- The arrival kept (Motion.wantAt), once the icon has read it: where the
-- icon on screen shows New mail with its glow on and its Pulse not Off,
-- the swell -- with the glow, after a rest, where the icon has just come
-- up (`appeared`), else over the glow as it breathes. `final`: the icon
-- has read the mail this arrival brought, so where it shows anything else
-- the arrival is let go. Kept while no icon is on screen, until
-- ALERT_REPEAT.
FlushFlash = function(final, appeared)
  local at = Motion.wantAt
  if not at then return end
  local now = Now()
  if not now or now - at > ALERT_REPEAT then
    Motion.wantAt = nil
    return
  end
  local mv, seen = SwellHost()
  if not (mv and seen) then return end
  local prefs = Settings()
  if not (view.row == "new" and view.glow and Kinds.Pulse(prefs, "new") ~= "off") then
    if final then Motion.wantAt = nil end
    return
  end
  Motion.Take()
  local r, g, b = Kinds.GlowRGB(prefs, "new")
  if appeared and not Motion.Busy(mv) then
    Motion.Play(mv, 1, 1, false, false, 1, 1, "in", true, false, 0, true, r, g, b)
  else
    Motion.Swell(mv, 0, r, g, b)
  end
  MB.PaintLog.Note("flash", view.lit, view.shown, view.count, false)
end

-- The auction house said one of this character's auctions sold (Core/
-- MailMemory.lua, its AuctionSold notice), wherever the player is: Sound on
-- a sale, in place of the mail sound waiting for it, and the echo's window
-- opened, so the pending-mail event that belongs to it is quiet. A second
-- notice inside ALERT_REPEAT of the last sale's sound plays nothing more.
-- No swell and no count here: those stay the pending-mail event's, as
-- they were. -> for /postbox debug: "yes" or "off" (or "again", inside
-- the window), with ", the mail sound's wait taken" where it took one.
function MB.NotifySale()
  local now = Now()
  local took = Hold.live
  Hold.live = false
  lastAlertAt, Hold.sale = now, true
  local said
  if now and Hold.saleAt and now - Hold.saleAt < ALERT_REPEAT then
    said = took and "again, the mail sound's wait taken" or "again"
  else
    Hold.saleAt = now
    local tone = SaleTone(Settings())
    if tone ~= "off" then MB.PlayTone(tone) end
    if tone == "off" then
      said = took and "off, the mail sound's wait taken" or "off"
    else
      said = took and "yes, the mail sound's wait taken" or "yes"
    end
  end
  if took then HoldSaid("no, a sale's sound took its place") end
  return said
end

-- Sound on new mail (MB.ALERT_TONES). Stored only once chosen, and the old
-- switch is dropped then: a profile carries across without a write, and
-- Reset to defaults gives Off.
function MB.GetAlertTone()
  return AlertTone(Settings())
end

function MB.SetAlertTone(tone)
  if tone ~= "off" and not (TONE_FILE[tone] or TONE_KIT[tone] or MB.EuiId(tone)) then
    local name = MB.SharedName(tone)
    if not name or name == "" then return end
  end
  local prefs = Settings()
  prefs.alertTone = (tone ~= "off") and tone or nil
  prefs.alertSound = nil
end

-- Sound on a sale (SaleTone). Stored once chosen, Off included, since an
-- unset one follows Sound on new mail; Reset to defaults clears it.
function MB.GetSaleTone()
  return SaleTone(Settings())
end

function MB.SetSaleTone(tone)
  if tone ~= "off" and not (TONE_FILE[tone] or TONE_KIT[tone] or MB.SALE_KIT[tone] or MB.EuiId(tone)) then
    local name = MB.SharedName(tone)
    if not name or name == "" then return end
  end
  Settings().saleTone = tone
end

function MB.GetLocked()
  return Settings().lock == true
end

function MB.SetLocked(on)
  Settings().lock = on == true
end

-------------------------------------------------------------
-- 9. Init
-------------------------------------------------------------

function MB.Initialize()
  if MB._ready then return end
  MB._ready = true

  -- Same stand-down as the default indicator's own OnLoad: a game mode that
  -- rules out mail notifications gets no replacement for them either.
  if NotificationsRuledOut() then return end

  -- Refresh brings the runtime up only if the setting is on; with it off,
  -- this call is the module's LAST act of the session unless the user
  -- enables it from the options panel or /postbox minimap.
  Refresh()
end
