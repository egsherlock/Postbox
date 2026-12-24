local _, ns = ...

-- =====================================================================
-- Postbox :: what's new
-- ---------------------------------------------------------------------
-- What an update brings with it, in two small pieces.
--
-- What's new?: a small window with the last three releases' highlights --
-- the changelog's own groups, a line to a highlight, in the player's
-- language -- opened from the notice below, from the options' footer and
-- by /postbox whatsnew.
--
-- The notice: when an update has put the settings back on their defaults
-- (Postbox.lua, 4b, which names the release in PostboxDB.notice), a card
-- stands beside the mail window the first time it opens -- what changed,
-- what was kept, What's new? and OK. Either button answers it for good, and
-- so does Escape, as OK; a mailbox closed without an answer shows it again
-- at the next one. Escape closes the window or the notice alone, leaving
-- the mail window up (section 4), and the same key frame closes the
-- other Postbox windows one at a time while two or more are up. It
-- stands outside the window, so nothing the player needs is under it, and
-- it steps aside while the arrange mode's inspector stands beside the
-- window (WN.Aside, from Core/Arrange.lua), as What's new itself does.
--
-- A line's place is drawn after its words without brackets, and a place
-- that names a setting is a link there (section 2e).
--
-- Unread: while a release with news for everyone (NEWS, section 5) has
-- not had its window opened, a still dot in the accent stands on the
-- options cogs and at the top right of the options' footer's What's new?.
-- The window never opens by itself.
--
-- Nothing here is built until it is shown. With no notice waiting and the
-- news shown, a mailbox open costs one read of the saved variables' root,
-- and a login one more.
-- =====================================================================

ns.WhatsNew = ns.WhatsNew or {}
local WN = ns.WhatsNew
local L = ns.L

local ceil, floor, max, min = math.ceil, math.floor, math.max, math.min

-- The notice PostboxDB.notice can name: its release, which is its title,
-- and its words.
local NOTICE = { key = "1.50", text = "NOTICE_150" }

-- Escape's own small parts (section 4), and the unread news's (section
-- 5), named here so the window and the notice can reach them.
local ESC = {}
local ONCE = {}

-------------------------------------------------------------
-- 1. The releases
--
-- The newest KEEP releases, newest first: each is its version and its
-- groups, each group the locale keys of its heading and of its lines (one
-- string, a line to each "\n"). The changelog's own groups, condensed to a
-- line a highlight (.dev/RELEASING.md: the in-game What's new is the same
-- release, condensed and translated); a release with the plain shape shares
-- the New, Improved and Fixed headings. The next release adds its own at
-- the top, and the one that falls past KEEP goes, with its WHATSNEW_ keys
-- and its links (section 2e, PLACE.LINKS): nothing shows them any more. A
-- release's lines keep their order in every language: a link names its
-- line by number. Made when the window is first built, not at load.
--
-- A release may also carry a note, a line of its own under the title
-- (1.60's asked for bug reports). 1.60 was taken out early, with 2.1.0:
-- the window held two releases until 2.2.0 made three. That Postbox
-- runs on Forever too is said once, on retail's title bar (section 2d),
-- not by a release.
--
-- A group about one game only names the game and its lines,
-- `{ game = "forever" or "retail", lines = key }`: its heading is that
-- game's mark and one word (section 2c), and its lines say nothing of
-- which game. Both games' groups show in both clients, as
-- they are. A game's group stands last, after every shared group, Fixed
-- included: its heading opens a section of its own, and a fix listed under
-- Fixed is one for both games.
-------------------------------------------------------------
local KEEP = 3

local function Releases()
  return {
    -- Each release's Forever news is a group like the others.
    { version = "2.2.0", groups = {
      { "WHATSNEW_220_MAIL", "WHATSNEW_220_MAIL_LINES" },
      { "WHATSNEW_220_SENDING", "WHATSNEW_220_SENDING_LINES" },
      { "WHATSNEW_220_MINIMAP", "WHATSNEW_220_MINIMAP_LINES" },
      { "WHATSNEW_220_AUCTIONS", "WHATSNEW_220_AUCTIONS_LINES" },
      { "WHATSNEW_220_LOOKS", "WHATSNEW_220_LOOKS_LINES" },
      { "WHATSNEW_FIXED", "WHATSNEW_220_FIXED_LINES" },
    } },
    { version = "2.1.0", groups = {
      { "WHATSNEW_210_MAIL", "WHATSNEW_210_MAIL_LINES" },
      { "WHATSNEW_210_MINIMAP", "WHATSNEW_210_MINIMAP_LINES" },
      { "WHATSNEW_210_AUCTIONS", "WHATSNEW_210_AUCTIONS_LINES" },
      { "WHATSNEW_210_SENDING", "WHATSNEW_210_SENDING_LINES" },
      { "WHATSNEW_FIXED", "WHATSNEW_210_FIXED_LINES" },
      { game = "forever", lines = "WHATSNEW_210_FOREVER_LINES" },
    } },
    { version = "2.0.0", groups = {
      { "WHATSNEW_200_NEW", "WHATSNEW_200_NEW_LINES" },
      { "WHATSNEW_200_LOOKS", "WHATSNEW_200_LOOKS_LINES" },
      { "WHATSNEW_200_OPTIONS", "WHATSNEW_200_OPTIONS_LINES" },
      { "WHATSNEW_FIXED", "WHATSNEW_200_FIXED_LINES" },
      { game = "forever", lines = "WHATSNEW_200_FOREVER_LINES" },
    } },
  }
end

-------------------------------------------------------------
-- 2. The window
--
-- A window of the house's own kind, as the bug report is: the template,
-- the theme and whichever skin paints those, the window scale, Escape and
-- its close button, and never see-through: it is read to the letter at
-- any window opacity. As wide as a comfortable line and as tall as its
-- pages, up to MAX_H; past that the pages scroll, and the slim bar shows
-- only then. Laid out on every open, after the skin's pass: a host skin
-- can re-font it after it is built.
-------------------------------------------------------------
local WIN = {
  W = 400, MAX_H = 560,    -- at 130%, still inside a 768-unit screen
  TOP = 30,                -- under the template's title bar
  EDGE = 10,               -- the card in from the window's edges
  PAD_X = 10, PAD_Y = 8,   -- the pages in from the card's
  BULLET = 12,             -- a line's words in from its bullet
  RELEASE_GAP = 16,        -- one release's pages to the next
  TITLE_GAP = 6,           -- a release's title to its first heading
  GROUP_GAP = 10,          -- a group's last line to the next heading
  LINE_GAP = 2,            -- a heading to its first line, and line to line
  RULE_GAP = 8,            -- a heading's last letter to its rule (the options' NAME_GAP)
  RULE_MIN = 8,            -- the least rule worth drawing
}
local BULLET = "\226\128\162"
local win

-- A line's place, drawn after its words without its brackets (section
-- 2e). LINK is the tone of a place that links, at rest, and LINK_HOVER
-- the tone it brightens to under the pointer, both as they stand on
-- Postbox's gold (f119 R06, "soft gold"): the one line to change for
-- another tone. Another accent is toned from GOLD by the same proportions.
local PLACE = {
  LINK = "b39a66", LINK_HOVER = "e2c078",
  GOLD = "d3a44a",         -- Postbox's gold, as Theme's accent has it
}

-- The pages' width: the window's, less the card's edges, the text's own
-- inset and the scroll bar's gutter, which is theirs whether it shows or not.
local function PageWidth()
  return WIN.W - 2 * WIN.EDGE - WIN.PAD_X - ns.Theme.Metrics.scrollGutter
end

-------------------------------------------------------------
-- 2b. Small parts
--
-- The plaque on the title bar (section 2d) is measured with the first;
-- the headings' rules and inks follow.
-------------------------------------------------------------

-- A text's own width on one line, whatever width it was given.
local function Natural(fs)
  local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
  return ceil(tonumber(w) or 0)
end

-- A group's heading stands apart from the lines under it in two ways: a
-- rule after its word, and an ink of its own.
--
-- The rule is the options' group heading's (OptionsPanel, Rows.Group): one
-- unit tall, RULE_GAP after the last letter, a unit under the word's
-- middle, to the page's right end, in the accent as a mark (Theme's
-- "accent" on a texture: 3:1 on the plates, so it reads in every look). It
-- stands inside the heading's line and adds nothing to the page's height.
-- Where a heading leaves less than RULE_MIN for it, it is not drawn.
function WIN.PlaceRule(rule, text, x, width)
  local lead = Natural(text) + WIN.RULE_GAP
  if lead + WIN.RULE_MIN > width - x then
    rule:Hide()
    return
  end
  rule:ClearAllPoints()
  rule:SetPoint("LEFT", text, "LEFT", lead, -1)
  rule:SetPoint("RIGHT", text, "RIGHT", 0, -1)
  rule:Show()
end

-- The headings' ink and their rules': the accent, as every heading has it.
-- But where the accent is a grey (White, or a host's grey), which would set
-- the headings in the ink of the lines under them, Postbox's own gold
-- instead, as the gold accent would draw them in the palette in force
-- (Theme.BrandTones): its text tone on a dark palette, and on a light one
-- the ink, as every heading there is, beside a rule in the gold's mark tone.
-- Painted on every open: the accent, the look or the mode may have moved.
function WIN.PaintHeadings(f)
  local T = ns.Theme
  local tr, tg, tb, mr, mg, mb, light = PLACE.Base()
  local items = f.Items
  for i = 1, #items do
    local item = items[i]
    if item.rule then
      if tr and not light then
        T.SetTextRGB(item.text, tr, tg, tb, 1)
      else
        T.SetColor(item.text, "accent")
      end
      if mr then
        item.rule:SetColorTexture(mr, mg, mb, 1)
      else
        T.FillColor(item.rule, "accent")
      end
    end
  end
end

-- The headings' inks (WIN.PaintHeadings): the gold's text and mark tones
-- where the accent is a grey (nil otherwise), and whether the palette is
-- light. On the way, what the places that link are toned from
-- (PLACE.Tones): the headings' ink and their rules' mark, as painted with
-- these.
function PLACE.Base()
  local T = ns.Theme
  local tr, tg, tb, mr, mg, mb
  if T.AccentIsGrey and T.BrandTones and T.AccentIsGrey() then
    tr, tg, tb, mr, mg, mb = T.BrandTones()
  end
  local light = T.IsLight and T.IsLight()
  local P = PLACE
  if tr and not light then
    P.hr, P.hg, P.hb = tr, tg, tb
  else
    P.hr, P.hg, P.hb = T.Ink("accent")
  end
  if mr then
    P.mr, P.mg, P.mb = mr, mg, mb
  else
    P.mr, P.mg, P.mb = T.GetAccentTone("mark")
  end
  P.light = light and true or false
  return tr, tg, tb, mr, mg, mb, light
end

-------------------------------------------------------------
-- 2c. A game's heading
--
-- A group about one game only (section 1, `game`) is headed by the game's
-- mark, a small gap, then one word, "Forever" or "Retail", in the
-- heading's own font and ink; the mark in its own colours, never tinted.
-- The mark 16 units tall (MARK_H), its width the art's own proportions in
-- whole units, and the word's capitals centred on its middle: where the
-- client sets them, from the face's own ascent (CollectTab's FaceOf, the
-- bar's rule; a face it does not know has the common proportions). A face
-- with no capitals (zhCN's, zhTW's) gives its ideographs' box instead.
-- Whichever stands lower to share that middle, the mark or the word, moves
-- down by whole units, and the heading's line is as tall as both need.
-- UNDER more under it than under a heading of words alone, so the mark
-- sits with its own lines rather than between groups.
--
-- Forever's mark is the client's own emblem drawn for this size: 14 by 16
-- units at 2 texels a unit on an even texel (Media/forever-mark-16.tga,
-- .dev/design/icons-r8/gen_forever_mark16.py), from the client's full-size
-- Interface\Glues\Common\Glues-WoW-ForeverLogo-Infinity; that art shown at
-- 16 would be a 2.75:1 reduction and blur. Retail's is the game's
-- own, logo-wow-retail: the round emblem the game draws for retail
-- beside logo-wow-forever and logo-wow-classic, in an atlas both clients
-- carry (the same file in each), so nothing is shipped for it. Cut to the
-- emblem's own box in its 320-texel cell: 152 texels shown at 16 units,
-- the game's mip chain doing the reduction. A client without the atlas
-- heads the group with the word alone, never a hole. Looked up once, when
-- the window is first built.
-------------------------------------------------------------
local GAMES = {
  GAP = 4,                 -- the mark to the word
  MARK_H = 16,             -- the mark's height
  UNDER = 2,               -- more under a game's heading than under words alone
  forever = { word = "WHATSNEW_GAME_FOREVER", file = "Interface\\AddOns\\Postbox\\Media\\forever-mark-16.tga",
    L = 0.0625, R = 0.9375, T = 0.03125, B = 0.53125, aspect = 14 / 16 },
  -- The emblem's box in its cell: texels 88 to 240 of 320, both ways.
  retail = { word = "WHATSNEW_GAME_RETAIL", atlas = "logo-wow-retail", cut = { 88 / 320, 240 / 320, 88 / 320, 240 / 320 }, aspect = 1 },
  -- Where a face is not known: the common proportions (CollectTab's).
  FACE = { 0.93, 0.21, 0.70, -0.20, 0.72, 0.12 },
}

-- The game's mark on a texture of `page` (the pages, or the title bar,
-- section 2d), or nil where the client has none: then the heading
-- is the word alone.
function GAMES.Mark(page, game)
  local art = GAMES[game]
  if type(art) ~= "table" or not art.aspect then return nil end
  local info
  if not art.file then
    local T = ns.Theme
    local get = C_Texture and C_Texture.GetAtlasInfo
    if not (T and T.AtlasExists and T.AtlasExists(art.atlas) and type(get) == "function") then return nil end
    local ok, found = pcall(get, art.atlas)
    if not (ok and type(found) == "table") then return nil end
    info = found
  end
  local mark = page:CreateTexture(nil, "ARTWORK")
  if art.file then
    mark:SetTexture(art.file)
    mark:SetTexCoord(art.L, art.R, art.T, art.B)
  else
    mark:SetAtlas(art.atlas)
    -- The atlas's own corners, then the emblem's box within them.
    local l, r = info.leftTexCoord or 0, info.rightTexCoord or 1
    local t, b = info.topTexCoord or 0, info.bottomTexCoord or 1
    local cut = art.cut
    mark:SetTexCoord(l + (r - l) * cut[1], l + (r - l) * cut[2], t + (b - t) * cut[3], t + (b - t) * cut[4])
  end
  -- Theme.Glyph's sampling: on the pixel grid, no texel snapping bias.
  if mark.SetSnapToPixelGrid then mark:SetSnapToPixelGrid(true) end
  if mark.SetTexelSnappingBias then mark:SetTexelSnappingBias(0) end
  mark.__aspect = art.aspect
  return mark
end

-- The mark beside `heading`, whose line starts `y` down the page: MARK_H
-- tall, the word's capitals on its middle. Answers how far in the word
-- starts, how far under `y` the word's line stands, and the least height
-- the heading's line needs for the mark (UNDER included).
function GAMES.Place(mark, heading, page, y)
  local CT = ns.CollectTab
  local FaceOf = CT and CT.BarParts and CT.BarParts.FaceOf
  local face, size
  if FaceOf then face, size = FaceOf(heading) end
  if type(face) ~= "table" then
    local _, s = heading:GetFont()
    face, size = GAMES.FACE, tonumber(s) or 12
  end
  -- The baseline the ascent under the line's top, on a whole unit; the
  -- capitals' (or ideographs') middle over it.
  local base = floor(face[1] * size + 0.5)
  local mid = base - (face[3] + (face[7] or 0)) * size / 2
  local h = GAMES.MARK_H
  local w = max(1, floor(h * mark.__aspect + 0.5))
  -- Both tops on `y`, the word's middle is `d` under the mark's: the
  -- higher of the two moves down to meet the other, in whole units.
  local d = mid - h / 2
  local markDown, wordDown = 0, 0
  if d >= 0 then markDown = floor(d + 0.5) else wordDown = floor(-d + 0.5) end
  mark:SetSize(w, h)
  mark:ClearAllPoints()
  mark:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -(y + markDown))
  mark:Show()
  return w + GAMES.GAP, wordDown, markDown + h + GAMES.UNDER
end

-------------------------------------------------------------
-- 2d. Forever on retail's title bar
--
-- On retail, at the left end of the window's title bar: Forever's mark and
-- "Now on Forever", saying Postbox runs there too. On Forever, nothing.
-- The mark is the game group's (section 2c), 16 units tall, in its own
-- colours. The words in the headings' small type (GameFontNormalSmall's
-- class, under the title's GameFontNormal or larger), a step quieter, the
-- game's name in them bright. They stand on the bar itself, no plate under
-- them: the inks of text on an always-solid window (Theme's ground
-- "solid"), which every look's bar carries, dark or light. Not a button:
-- it takes no click, so the bar under it still drags the window.
--
-- The mark INSET in from where the look seats the bar's left control, 5 in
-- from the Postbox style's strip as the cog is (a creative style's inset
-- narrows the strip), else 6 in from the window's edge; its middle on the
-- title's, its top on a whole unit (Theme.LayoutTitleGlyph's rule). It
-- gives way, never the title: the words must end CLEAR before the title's
-- first letter. Where they do not, the mark alone, its words its tooltip;
-- where not even the mark fits, nothing. Measured on every open, after the
-- skin's pass, which can re-font or re-seat the title. On a child frame of
-- the window over its bar, as big as what it shows, so no skin's pass over
-- the window's own textures (ElvUI's strip, EllesmereUI's fade) reaches
-- it.
-------------------------------------------------------------
local PLAQUE = {
  INSET = 4,               -- the mark in from the bar's left seat
  GAP = 4,                 -- the mark to the words (GAMES.GAP)
  SEAT = 6,                -- in from the window's left, where the look has no strip
  STRIP_IN = 5,            -- in from the strip's left, as the cog stands
  CLEAR = 8,               -- the least room before the title's first letter (Theme's TITLE.CLEAR)
}

-- The mark alone: its words, which it does not show, as its tooltip.
function PLAQUE.Tip(self)
  local T = ns.Theme
  T.TipBegin(self, "ANCHOR_BOTTOM")
  T.TipTitle(self.__words or "")
  GameTooltip:Show()
  self.__tip = true
end

function PLAQUE.TipOff(self)
  if not self.__tip then return end
  self.__tip = nil
  GameTooltip:Hide()
end

-- Made with the window, on retail: Forever's mark and words. -> the
-- frame that holds them, or nil on Forever.
function PLAQUE.Build(f)
  if ns.IsForever then return nil end
  local T = ns.Theme
  local plaque = CreateFrame("Frame", nil, f)
  plaque:SetFrameLevel(f:GetFrameLevel() + 20)
  local text = T.CreateText(plaque, "heading")
  text:SetJustifyH("LEFT")
  text:SetWordWrap(false)
  plaque.Words = text
  plaque.Mark = GAMES.Mark(plaque, "forever")
  plaque.__words = L["WHATSNEW_ON_FOREVER"]
  plaque.__bright = L[GAMES.forever.word]
  -- Motion only, and only while the mark stands alone (its tooltip); never
  -- a click, so a drag from it moves the window (MailboxUI's status line).
  -- A client without the two setters takes no mouse here at all.
  if plaque.SetMouseClickEnabled and plaque.SetMouseMotionEnabled then
    plaque:SetMouseClickEnabled(false)
    plaque:SetMouseMotionEnabled(false)
    ns.Core.UI.Helpers.PassClicks(plaque)
    plaque.__motion = true
  else
    plaque:EnableMouse(false)
  end
  plaque:SetScript("OnEnter", PLAQUE.Tip)
  plaque:SetScript("OnLeave", PLAQUE.TipOff)
  plaque:Hide()
  return plaque
end

-- From the tokens as they are now: the look or the mode may have moved
-- since the last open. The game's name bright in the quieter words: inks
-- as the look has them now, so the string is made here, once an open.
function PLAQUE.Paint(plaque)
  local T = ns.Theme
  T.SetColor(plaque.Words, "textSecondary", "solid")
  local words, bright = plaque.__words or "", plaque.__bright
  local hex = T.InkHex("textPrimary", "solid")
  local s, e
  if hex and type(bright) == "string" and bright ~= "" then s, e = words:find(bright, 1, true) end
  if s then words = words:sub(1, s - 1) .. "|cff" .. hex .. bright .. "|r" .. words:sub(e + 1) end
  plaque.Words:SetText(words)
end

-- On the title bar of `f`, as the rule above lays it out.
function PLAQUE.Layout(f)
  local plaque = f.Plaque
  if not plaque then return end
  local title, mark, words = f.TitleText, plaque.Mark, plaque.Words
  PLAQUE.Paint(plaque)

  -- The bar's left seat, in units from the window's left.
  local fl, fw = f:GetLeft(), f:GetWidth() or WIN.W
  local seat = PLAQUE.SEAT
  local strip = f.__pbShell and f.__pbShell.strip
  local sl = strip and strip.GetLeft and strip:GetLeft()
  if sl and fl then seat = floor(sl - fl + 0.5) + PLAQUE.STRIP_IN end

  -- The title's middle and its first letter, as the look set them.
  local centre, first, mid = fw / 2, nil, nil
  if title and fl then
    local tl, tr, tt, tb = title:GetLeft(), title:GetRight(), title:GetTop(), title:GetBottom()
    if tl and tr then centre = (tl + tr) / 2 - fl end
    if tt and tb then mid = (tt + tb) / 2 end
    local tw = Natural(title)
    local left = tl and title.GetJustifyH and title:GetJustifyH() == "LEFT"
    first = left and (tl - fl) or (centre - tw / 2)
  end
  -- The room from the mark's left end to CLEAR before the title.
  local x = seat + PLAQUE.INSET
  local room = (first or centre) - PLAQUE.CLEAR - x

  local h = GAMES.MARK_H
  local mw = mark and max(1, floor(h * mark.__aspect + 0.5)) or 0
  local lead = mark and (mw + PLAQUE.GAP) or 0
  -- A unit to spare: a string given exactly its own width can still be
  -- cut by the client's rounding. The words stand left, so it is never seen.
  local shown = Natural(words) + 1
  -- Where the last letter really ends, as the client lays the words out
  -- (CollectTab's Span, the island's own rule): a client can measure a
  -- string several units past its letters, which would hold the words
  -- further from the title than they stand. The measured width where it
  -- cannot say.
  local inkR = shown
  local CT = ns.CollectTab
  local Span = CT and CT.BarParts and CT.BarParts.Span
  if Span then
    local _, r = Span(words, words:GetText())
    if r and r > 0 and r <= shown then inkR = ceil(r) end
  end
  local w = lead + inkR
  local alone = w > room
  if alone then
    w = mw
    if not mark or w > room then
      PLAQUE.TipOff(plaque)
      plaque:Hide()
      return
    end
    words:Hide()
  else
    words:SetWidth(shown)
    words:ClearAllPoints()
    words:SetPoint("LEFT", plaque, "LEFT", lead, 0)
    words:Show()
  end
  if mark then
    mark:SetSize(mw, h)
    mark:ClearAllPoints()
    mark:SetPoint("LEFT", plaque, "LEFT", 0, 0)
    mark:Show()
  end
  -- The pointer is taken only over the mark alone, the frame then its size.
  if plaque.__motion then plaque:SetMouseMotionEnabled(alone) end
  if not alone then PLAQUE.TipOff(plaque) end

  plaque:SetSize(w, h)
  plaque:ClearAllPoints()
  local ft = f:GetTop()
  if title and mid and ft then
    -- On the title's middle, its top moved to a whole unit under the window's.
    local off = ft - mid - h / 2
    plaque:SetPoint("LEFT", title, "CENTER", x - centre, off - floor(off + 0.5))
  else
    plaque:SetPoint("TOPLEFT", f, "TOPLEFT", x, -3)
  end
  plaque:Show()
end

-------------------------------------------------------------
-- 2e. The places
--
-- A line ends with its place: where in Postbox the line's news is, in
-- brackets, "(Options > Minimap > Nothing waiting).", or in Chinese
-- "（…）。". The place is drawn without its brackets, after the line's
-- words and their own stop, in the line's own ink: only a link is set
-- apart, never a place that is not one (Elliott, 2026-12-05: no gray
-- places). A line with no place is drawn as it is. Split once,
-- when the window is built, at the line's last bracket: the locale strings
-- stay as they are.
--
-- A place that names a setting links to it (LINKS, by the locale key of
-- its lines and the line's number in them; the place's words are never
-- parsed for that): drawn in LINK, toned from the headings' ink, and
-- LINK_HOVER under the pointer. A click does what picking that setting in
-- Find a setting does (OptionsPanel's Panel.Reveal): the options open on
-- its tab with the row marked, or arranging opens on its card; a place
-- that names a tab alone opens the tab. The window then stands beside the
-- options (or, while arranging, steps aside with them: WN.Aside).
--
-- The link is the line's own text, a |H link in it, on the pages' frame
-- with hyperlinks on: no frame per link, and a place that wraps onto a
-- second line is still one link. The line's words carry their own ink in
-- the string and the place takes the string's color, so the hover is a
-- color set on the line, never its text set again. A client whose frames
-- take no hyperlinks draws every place in the line's ink, linking nothing.
-------------------------------------------------------------
-- tab (an Options tab's key, or "arrange") and what on it: a row's title
-- key, or for "arrange" a column's id (AR.COLUMNS); no second, the tab.
-- `forever`: on WoW Forever only (the Sender card's first or last name is
-- Forever's alone, Core/Arrange.lua).
-- 2.1.0's lines name their feature first, so a place there stops at the
-- tab (or its group) where the feature's name is the row's own title, and
-- every place it has links.
PLACE.LINKS = {
  -- 2.2.0 the same: Recipients is a group, linked to the row the line is
  -- about, Buttons on the bar.
  WHATSNEW_220_SENDING_LINES = { [1] = { "send", "OPT_KIND_SHORTCUTS_TITLE" }, [2] = { "send", "OPT_BAR_BUTTONS_TITLE" },
    [3] = { "send", "OPT_OFFER_ALTS" } },
  WHATSNEW_220_MAIL_LINES = { [3] = { "arrange", "money" } },
  WHATSNEW_220_MINIMAP_LINES = { [2] = { "minimap", "OPT_MINIMAP_COUNT_TITLE" } },
  WHATSNEW_210_MAIL_LINES = { [1] = { "mail", "OPT_BAG_BUTTON_TITLE_2" }, [2] = { "mail", "OPT_ROW_MARKS_TITLE" },
    [3] = { "mail", "OPT_ALL_TAKES_TITLE" }, [4] = { "general", "OPT_RUN_LINE_TITLE" } },
  -- When it shows is a group: its first tile, New mail. Icon is a group
  -- too: the row the line is about, Anchor, the first of the place's rows
  -- (not built under EllesmereUI's minimap, where the link opens the tab).
  WHATSNEW_210_MINIMAP_LINES = { [1] = { "minimap", "OPT_MINIMAP_LOOK_NEW_TITLE" },
    [2] = { "minimap", "OPT_MINIMAP_LOOK_NONE_TITLE" }, [4] = { "minimap", "OPT_MINIMAP_ANCHOR_TITLE" } },
  WHATSNEW_210_AUCTIONS_LINES = { [2] = { "general", "OPT_ALERT_SALE_TITLE" } },
  WHATSNEW_210_SENDING_LINES = { [2] = { "send", "OPT_RECIPIENT_PIN_TITLE" } },
  WHATSNEW_210_FOREVER_LINES = { [1] = { "arrange", "sender", forever = true } },
  WHATSNEW_200_NEW_LINES = { [6] = { "general" } },
  WHATSNEW_200_LOOKS_LINES = { [1] = { "window", "OPT_STYLE_TITLE" }, [2] = { "general", "OPT_CLASS_ICONS_TITLE" },
    [3] = { "window" }, [4] = { "window" } },
  -- Memory and history is a group: the row the line is about, Keep History for.
  WHATSNEW_200_OPTIONS_LINES = { [2] = { "send" }, [3] = { "general", "OPT_HISTORY_KEEP_TITLE" },
    [4] = { "minimap", "OPT_MINIMAP_LOOK_NEW_TITLE" }, [5] = { "general", "OPT_ALERT_SOUND_TITLE" } },
  WHATSNEW_200_FOREVER_LINES = { [1] = { "arrange", "sender", forever = true } },
}
-- The brackets: Latin " (" and ").", and the full-width "（" and "）。".
PLACE.OPEN, PLACE.CLOSE, PLACE.STOP = " (", ").", "."
PLACE.WOPEN, PLACE.WCLOSE, PLACE.WSTOP = "\239\188\136", "\239\188\137\227\128\130", "\227\128\130"

-- Where `pat` last starts in `s`, or nil.
function PLACE.Last(s, pat)
  local at, from = nil, 1
  while true do
    local i = s:find(pat, from, true)
    if not i then return at end
    at, from = i, i + 1
  end
end

-- `line` as its words (with their stop), its place, and what stands
-- between them; or nil where the line ends with no place.
function PLACE.Split(line)
  local P = PLACE
  local close, open, stop, gap = P.CLOSE, P.OPEN, P.STOP, " "
  if line:sub(-#close) ~= close then
    close, open, stop, gap = P.WCLOSE, P.WOPEN, P.WSTOP, ""
    if line:sub(-#close) ~= close then return nil end
  end
  local at = P.Last(line, open)
  if not at or at == 1 then return nil end
  local place = line:sub(at + #open, -#close - 1)
  if place == "" then return nil end
  return line:sub(1, at - 1) .. stop, place, gap
end

-- r, g, b of "rrggbb".
function PLACE.RGB(hex)
  return tonumber((hex:sub(1, 2)), 16) / 255, tonumber((hex:sub(3, 4)), 16) / 255, tonumber((hex:sub(5, 6)), 16) / 255
end

-- r, g, b toned as `tone` is toned from GOLD: its hue kept, its saturation
-- and brightness scaled by the proportions `tone` has to the gold's. The
-- gold itself (a unit's rounding either way) is `tone` exactly.
function PLACE.Tone(r, g, b, tone)
  local tr, tg, tb = PLACE.RGB(tone)
  local gr, gg, gb = PLACE.RGB(PLACE.GOLD)
  if math.abs(r - gr) + math.abs(g - gg) + math.abs(b - gb) < 3.5 / 255 then return tr, tg, tb end
  local gv = max(gr, gg, gb)
  local tv = max(tr, tg, tb)
  local gs, ts = (gv - min(gr, gg, gb)) / gv, (tv - min(tr, tg, tb)) / tv
  local hi, lo = max(r, g, b), min(r, g, b)
  local v = min(1, hi * tv / gv)
  if hi - lo < 1e-6 then return v, v, v end
  local s = min(1, (hi - lo) / hi * ts / gs)
  local k = v * s / (hi - lo)
  return v - k * (hi - r), v - k * (hi - g), v - k * (hi - b)
end

-- Made with the window `f`: a line's words and place, its link where it
-- has one (`key`, the locale key of its lines, `n`, its number in them;
-- `index`, the line's in the window's items), and the pages' frame `page`
-- taking the links, where the client lets it.
function PLACE.Build(f, page, item, index, line, key, n)
  local words, place, gap = PLACE.Split(line)
  if not words then return end
  item.words, item.place, item.gap = words, place, gap
  local spec = PLACE.LINKS[key]
  spec = spec and spec[n]
  if not spec or (spec.forever and not ns.IsForever) then return end
  if not page.__links then
    if type(page.SetHyperlinksEnabled) ~= "function" then return end
    page.__links, page.__win = {}, f
    page:SetHyperlinksEnabled(true)
    page:EnableMouse(true)
    -- The pages take the pointer for their links; a drag from them still
    -- moves the window, as one from anywhere on it does.
    page:RegisterForDrag("LeftButton")
    page:SetScript("OnDragStart", PLACE.Drag)
    page:SetScript("OnDragStop", PLACE.Drop)
    page:SetScript("OnHyperlinkClick", PLACE.Click)
    page:SetScript("OnHyperlinkEnter", PLACE.Enter)
    page:SetScript("OnHyperlinkLeave", PLACE.Leave)
  end
  local id = "postbox:whatsnew:" .. index
  item.link, item.linkId = spec, id
  page.__links[id] = item
end

function PLACE.Drag(page)
  page.__win:StartMoving()
end

function PLACE.Drop(page)
  page.__win:StopMovingOrSizing()
end

-- Every open, before the layout: each place's text in the inks of the
-- look as it is now (the headings', WIN.PaintHeadings).
-- The links' tones, from what PLACE.Base found: on a light palette the
-- rules' mark at rest and the headings' ink under the pointer; else the
-- headings' ink toned as LINK and LINK_HOVER are from the gold.
function PLACE.Tones()
  local P = PLACE
  if P.light then
    P.r, P.g, P.b = P.mr, P.mg, P.mb
    P.hoverR, P.hoverG, P.hoverB = P.hr, P.hg, P.hb
  else
    P.r, P.g, P.b = P.Tone(P.hr, P.hg, P.hb, P.LINK)
    P.hoverR, P.hoverG, P.hoverB = P.Tone(P.hr, P.hg, P.hb, P.LINK_HOVER)
  end
end

-- r, g, b of a link in the look as it is now, at rest or (`hot`) under the
-- pointer: the tones the places take, for a link drawn elsewhere (the
-- options' line under General's Alerts, OptionsPanel's State.AlertsNote).
-- Worked out afresh at each ask; nothing is kept but PLACE's own fields,
-- which the window paints again at its every open.
function WN.LinkInk(hot)
  local P = PLACE
  PLACE.Base()
  PLACE.Tones()
  if hot then return P.hoverR, P.hoverG, P.hoverB end
  return P.r, P.g, P.b
end

function PLACE.Paint(f)
  local T, P = ns.Theme, PLACE
  local ink = T.InkHex("textPrimary") or "ffffff"
  -- The links' tones, once an open.
  PLACE.Tones()
  f.Page.__hot = nil
  local items = f.Items
  for i = 1, #items do
    local item = items[i]
    local place = item.place
    if place then
      if item.linkId then
        T.SetTextRGB(item.text, P.r, P.g, P.b, 1)
        item.text:SetText("|cff" .. ink .. item.words .. "|r" .. item.gap .. "|H" .. item.linkId .. "|h" .. place .. "|h")
      else
        -- Not a link: the place in the line's own ink, as its words are.
        item.text:SetText(item.words .. item.gap .. place)
      end
    end
  end
end

function PLACE.Enter(page, link)
  local item = page.__links[link]
  if not item then return end
  page.__hot = item
  ns.Theme.SetTextRGB(item.text, PLACE.hoverR, PLACE.hoverG, PLACE.hoverB, 1)
end

function PLACE.Leave(page)
  local item = page.__hot
  if not item then return end
  page.__hot = nil
  ns.Theme.SetTextRGB(item.text, PLACE.r, PLACE.g, PLACE.b, 1)
end

-- A link clicked: the options' own way there (Panel.Reveal). The window
-- then stands beside the options and over them, as when opened from their
-- footer; where arranging took it aside, it comes back there.
function PLACE.Click(page, link)
  local item = page.__links[link]
  local panel = ns.OptionsPanel
  if not (item and panel and type(panel.Reveal) == "function") then return end
  local spec = item.link
  panel.Reveal(spec[1], spec[2])
  local f = page.__win
  local options = _G.PostboxOptionsFrame
  if not f:IsShown() then
    -- Aside for arranging, with the options: it comes back beside them.
    if f.__aside and options then f.__beside, f.__foot = options, true end
    return
  end
  if options and options:IsShown() and f.__beside ~= options then WIN.Place(f, options, true) end
  f:Raise()
end

local function BuildWindow()
  local T = ns.Theme

  -- Named: Escape closes it through UISpecialFrames, a list of names.
  local f = CreateFrame("Frame", "PostboxWhatsNewFrame", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(WIN.W, 300)
  -- The options panel's strata, so it opens over the panel it is asked from.
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:Hide()
  -- Solid whatever the mailbox window's opacity. Skin.ApplyBgOpacity
  -- honours this flag.
  f.__pbEuiAlwaysOpaque = true
  if f.SetTitle then
    f:SetTitle(L["WHATSNEW_TITLE"])
  elseif f.TitleText then
    f.TitleText:SetText(L["WHATSNEW_TITLE"])
  end
  T.ApplyFrameTheme(f)
  -- Escape closes it alone (section 4); the client's own pass, by this
  -- name, is the net for a press in combat. Registering hooks its show and
  -- hide to ESC.Sync (WN.EscSync), as every Postbox window's.
  ns.Core.UI.Helpers.RegisterEscClose(f)

  -- The pages on the list surface the bug report's report stands on.
  local card = CreateFrame("Frame", nil, f, "BackdropTemplate")
  card:SetPoint("TOPLEFT", f, "TOPLEFT", WIN.EDGE, -WIN.TOP)
  card:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -WIN.EDGE, WIN.EDGE)
  T.ApplyList(card)

  local scroll = CreateFrame("ScrollFrame", nil, card, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", card, "TOPLEFT", WIN.PAD_X, -1)
  scroll:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -T.Metrics.scrollGutter, 1)
  if scroll.SetClipsChildren then scroll:SetClipsChildren(true) end
  scroll.scrollBarHideable = 1
  T.SlimScrollBar(scroll, card)

  local page = CreateFrame("Frame", nil, scroll)
  page:SetSize(PageWidth(), 10)
  scroll:SetScrollChild(page)

  -- Every text, made once, in reading order: a release's title, then each
  -- group's heading and its lines, each line a bullet and its words.
  local items = {}
  local releases = Releases()
  for r = 1, min(KEEP, #releases) do
    local release = releases[r]
    local title = T.CreateText(page, "title")
    title:SetJustifyH("LEFT")
    title:SetText(L("WHATSNEW_RELEASE", release.version))
    items[#items + 1] = { kind = "release", text = title }
    if release.note then
      local note = T.CreateText(page, "secondary")
      note:SetJustifyH("LEFT")
      note:SetWordWrap(true)
      note:SetText(L[release.note])
      items[#items + 1] = { kind = "note", text = note }
    end
    local groups = release.groups
    for g = 1, #groups do
      local group = groups[g]
      -- A game's group: its word, and its mark before it (section 2c).
      local game = group.game and GAMES[group.game]
      local heading = T.CreateText(page, "heading")
      heading:SetJustifyH("LEFT")
      heading:SetText(L[game and game.word or group[1]])
      local mark = game and GAMES.Mark(page, group.game) or nil
      -- Its rule, made with it (WIN.PlaceRule).
      local rule = page:CreateTexture(nil, "ARTWORK")
      rule:SetHeight(1)
      items[#items + 1] = { kind = "heading", text = heading, mark = mark, rule = rule }
      local key, n = game and group.lines or group[2], 0
      for line in string.gmatch(L[key], "[^\n]+") do
        local dot = T.CreateText(page, "secondary")
        dot:SetText(BULLET)
        local words = T.CreateText(page, "bodySmall")
        words:SetJustifyH("LEFT")
        words:SetWordWrap(true)
        words:SetText(line)
        local item = { kind = "line", text = words, dot = dot }
        n = n + 1
        items[#items + 1] = item
        -- Its place, and its link (section 2e).
        PLACE.Build(f, page, item, #items, line, key, n)
      end
    end
  end

  f.Scroll, f.Page, f.Items = scroll, page, items
  f.Plaque = PLAQUE.Build(f)
  return f
end

-- Top down, each text at the width it has and the height that gives it;
-- the window as tall as that, up to MAX_H. A note stands between the title and the first heading, a title's gap
-- below the title and a group's gap above the heading.
local function LayoutWindow(f)
  local width = PageWidth()
  local y, before = WIN.PAD_Y, nil
  local items = f.Items
  for i = 1, #items do
    local item = items[i]
    local kind = item.kind
    if kind == "release" then
      if before then y = y + WIN.RELEASE_GAP end
    elseif kind == "heading" then
      y = y + (before == "release" and WIN.TITLE_GAP or WIN.GROUP_GAP)
    elseif kind == "note" then
      y = y + WIN.TITLE_GAP
    else
      y = y + WIN.LINE_GAP
    end
    local x = (kind == "line") and WIN.BULLET or 0
    local text = item.text
    -- A game's heading: the word beside its mark, the line as tall as both.
    local down, least = 0, 0
    if item.mark then x, down, least = GAMES.Place(item.mark, text, f.Page, y) end
    text:ClearAllPoints()
    text:SetPoint("TOPLEFT", f.Page, "TOPLEFT", x, -(y + down))
    text:SetWidth(width - x)
    if item.rule then WIN.PlaceRule(item.rule, text, x, width) end
    if item.dot then
      item.dot:ClearAllPoints()
      item.dot:SetPoint("TOPLEFT", f.Page, "TOPLEFT", 1, -y)
    end
    local h = ceil(text:GetStringHeight() or 12)
    if item.mark then h = max(down + h + GAMES.UNDER, least) end
    y = y + h
    before = kind
  end
  y = y + WIN.PAD_Y
  f.Page:SetSize(width, y)
  -- The title bar over the card, the edge under it, and the card's own
  -- line above and below the pages.
  f:SetHeight(min(WIN.MAX_H, y + WIN.TOP + WIN.EDGE + 2))
  local T = ns.Theme
  if T and type(T.FitToScreen) == "function" then T.FitToScreen(f) end
  local scroll = f.Scroll
  if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
  scroll:SetVerticalScroll(0)
end

-- Beside `beside` (the options panel, the mail window) on the side with
-- room, right first -- level with its foot when `foot`, where the footer
-- that opened it sits, else with its top -- or in the middle of the screen.
local function Place(f, beside, foot)
  -- Kept: where it comes back to after arranging (WN.Aside), and whether
  -- a link must move it beside the options (PLACE.Click).
  f.__beside, f.__foot = beside, foot
  f:ClearAllPoints()
  local left = beside and beside:IsShown() and beside:GetLeft()
  local right = left and beside:GetRight()
  if not (left and right) then
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    return
  end
  local scale = beside:GetEffectiveScale() or 1
  local own = (f:GetWidth() or WIN.W) * (f:GetEffectiveScale() or 1)
  local screen = (UIParent:GetRight() or 0) * (UIParent:GetEffectiveScale() or 1)
  local edge = foot and "BOTTOM" or "TOP"
  if right * scale + 8 + own > screen and left * scale - 8 - own >= 0 then
    f:SetPoint(edge .. "RIGHT", beside, edge .. "LEFT", -8, 0)
  else
    f:SetPoint(edge .. "LEFT", beside, edge .. "RIGHT", 8, 0)
  end
end
WIN.Place = Place

-- Shown (or raised, where it is up) beside `beside`, as Place puts it.
-- However it is opened, the news it brings counts as read (section 5).
function WN.Open(beside, foot)
  ONCE.Shown()
  if not win then
    win = BuildWindow()
    -- The same expression as the options panel and the bug report.
    local skin = ns.Skin
    local apply = skin and (skin.ApplyWindow or skin.Apply)
    if apply then apply(win) end
  end
  -- Opened by hand while it stood aside for arranging: it no longer waits.
  win.__aside = nil
  if win:IsShown() then
    win:Raise()
    return
  end
  win:Show()
  win:Raise()
  local skin = ns.Skin
  if skin and skin.Refresh then pcall(skin.Refresh, win) end
  WIN.PaintHeadings(win)
  PLACE.Paint(win)
  LayoutWindow(win)
  Place(win, beside, foot)
  PLAQUE.Layout(win)
end

-- The footer's What's new and /postbox whatsnew: open, or closed where open.
function WN.Toggle(beside, foot)
  if win and win:IsShown() then
    win:Hide()
    return
  end
  WN.Open(beside, foot)
end

-------------------------------------------------------------
-- 3. The notice
--
-- A card of the house's (Theme.ApplyCard, which every skin paints as one of
-- Postbox's cards), on the mail window, standing outside it: 8 units out
-- from its right edge, or its left one where the screen has no room on the
-- right, level with its top -- where the arrange inspector stands, so the
-- two never show together. A child of the window, so it wears the window's
-- scale, follows it when it is dragged and goes when it closes. Its fill
-- has the popups' floor under it (__pbPopupAlways), so its words stay
-- solid at any window opacity. As wide as W, or as its two buttons need,
-- and as tall as its words. Words that would run past LINES lines at that
-- width widen it a STEP at a time, up to MAX_W, so a long translation makes
-- a wider card rather than a column standing beside the window; only past
-- MAX_W does it grow taller instead.
-------------------------------------------------------------
local CARD = {
  W = 250, MAX_W = 340, STEP = 10, LINES = 8,
  PAD = 12,
  TEXT_GAP = 5,            -- the title to the words
  BUTTONS_GAP = 12,        -- the words to the buttons
  BUTTON_H = 22, BUTTON_GAP = 6,
  DOCK = 8,
}
-- A button's size, from its caption.
CARD.FIT = { height = CARD.BUTTON_H, minWidth = 64 }
local card

-- A notice is waiting: the saved one, or /postbox whatsnew notice's.
local function Waiting()
  if WN._test then return true end
  local db = PostboxDB
  return type(db) == "table" and db.notice == NOTICE.key
end

-- Answered, by either button: gone for good, and What's new opened beside
-- the mail window where it was asked for.
local function Answer(openNews)
  WN._test = nil
  local db = PostboxDB
  if type(db) == "table" and db.notice == NOTICE.key then db.notice = nil end
  local frame = card and card:GetParent()
  if card then card:Hide() end
  if openNews then WN.Open(frame, false) end
end

local function BuildCard(frame)
  local T = ns.Theme
  local c = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  -- Over the window's own tabs and cog, which stand ten levels up.
  c:SetFrameLevel(frame:GetFrameLevel() + 20)
  c:SetClampedToScreen(true)
  c:EnableMouse(true)
  c:Hide()
  c.__pbPopupAlways = true
  T.ApplyCard(c)
  -- Escape answers it as OK does, and closes nothing else (section 4).
  -- Hooked, as the window's are: ApplyCard has hooked the show already, to
  -- paint the card's floor in the look of the moment.
  c:HookScript("OnShow", ESC.Sync)
  c:HookScript("OnHide", ESC.Sync)

  local title = T.CreateText(c, "heading")
  title:SetJustifyH("LEFT")
  title:SetWordWrap(false)
  local text = T.CreateText(c, "bodySmall")
  text:SetJustifyH("LEFT")
  text:SetWordWrap(true)

  local news = T.CreateButton(nil, c)
  news:SetText(L["WHATSNEW_TITLE"])
  news:SetScript("OnClick", function() Answer(true) end)
  local ok = T.CreateButton(nil, c)
  ok:SetText(L["NOTICE_OK"])
  ok:SetScript("OnClick", function() Answer(false) end)

  c.Title, c.Text, c.News, c.OK = title, text, news, ok
  return c
end

-- The lines a wrapped text takes at the width it has: the client's count,
-- or its height over its font's.
local function LineCount(fs)
  local n = fs.GetNumLines and tonumber((fs:GetNumLines()))
  if n and n > 0 then return n end
  local _, size = fs:GetFont()
  return ceil((fs:GetStringHeight() or 0) / max(1, tonumber(size) or 12))
end

-- Measured on every show: the skin's pass may have re-fonted it since.
local function LayoutCard(c)
  local T = ns.Theme
  local P = CARD
  local news = T.SizeToText(c.News, P.FIT)
  local ok = T.SizeToText(c.OK, P.FIT)
  local width = max(P.W, min(P.MAX_W, news + P.BUTTON_GAP + ok + 2 * P.PAD))

  local title, text = c.Title, c.Text
  text:SetText(L[NOTICE.text])
  text:SetWidth(width - 2 * P.PAD)
  while width < P.MAX_W and LineCount(text) > P.LINES do
    width = min(P.MAX_W, width + P.STEP)
    text:SetWidth(width - 2 * P.PAD)
  end
  local inner = width - 2 * P.PAD
  c:SetWidth(width)

  title:SetText(L("WHATSNEW_RELEASE", NOTICE.key))
  title:ClearAllPoints()
  title:SetPoint("TOPLEFT", c, "TOPLEFT", P.PAD, -P.PAD)
  title:SetWidth(inner)
  local titleH = ceil(title:GetStringHeight() or 12)
  text:ClearAllPoints()
  text:SetPoint("TOPLEFT", c, "TOPLEFT", P.PAD, -(P.PAD + titleH + P.TEXT_GAP))
  local textH = ceil(text:GetStringHeight() or 12)

  c.OK:ClearAllPoints()
  c.OK:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -P.PAD, P.PAD)
  c.News:ClearAllPoints()
  c.News:SetPoint("RIGHT", c.OK, "LEFT", -P.BUTTON_GAP, 0)
  c:SetHeight(P.PAD + titleH + P.TEXT_GAP + textH + P.BUTTONS_GAP + P.BUTTON_H + P.PAD)
end

-- Beside the window, the arrange inspector's rule (Core/Arrange.lua,
-- AR.Dock): right unless the screen has no room there and more on the left.
local function DockCard(c, frame)
  local left, right = frame:GetLeft(), frame:GetRight()
  c:ClearAllPoints()
  local side = 1
  if left and right then
    local scale = frame:GetEffectiveScale() or 1
    local screen = (UIParent:GetRight() or 0) * (UIParent:GetEffectiveScale() or 1)
    local need = (CARD.DOCK + (c:GetWidth() or CARD.W)) * scale
    local roomRight, roomLeft = screen - right * scale, left * scale
    if roomRight < need and roomRight < roomLeft then side = -1 end
  end
  if side == 1 then
    c:SetPoint("TOPLEFT", frame, "TOPRIGHT", CARD.DOCK, 0)
  else
    c:SetPoint("TOPRIGHT", frame, "TOPLEFT", -CARD.DOCK, 0)
  end
end

local function ShowCard(frame)
  if not (frame and frame:IsShown()) then return end
  if not card then
    card = BuildCard(frame)
    -- The window's skin, over what was just made: the same expression as
    -- the window's own open (Core/MailboxUI.lua).
    local skin = ns.Skin
    if skin then
      if skin.RefreshWindow then skin.RefreshWindow(frame)
      elseif skin.Refresh then skin.Refresh(frame) end
    end
  end
  -- Not while the arrange mode's inspector stands where this would.
  local arrange = ns.Arrange
  if arrange and arrange.host then
    card:Hide()
    return
  end
  LayoutCard(card)
  DockCard(card, frame)
  card:Show()
end

-- The mail window has opened, at a mailbox (Core/MailboxUI.lua, OnMailShow):
-- the notice, where one waits.
function WN.WindowShown(frame)
  if Waiting() then ShowCard(frame) end
end

-- The arrange mode opened (true) or closed (false) (Core/Arrange.lua): its
-- inspector stands where the notice does, which waits for it to close.
-- What's new steps aside too, as the options do (a link to an Arrange card
-- opens the mode from it, section 2e): hidden while the mode is open, and
-- back beside what it stood beside when it ends, if that is still up (the
-- options come back first, AR.Leave); a mailbox closed under the mode
-- leaves it closed.
function WN.Aside(on)
  if win then
    if on then
      if win:IsShown() then
        win.__aside = true
        win:Hide()
      end
    elseif win.__aside then
      win.__aside = nil
      local beside = win.__beside
      if not beside or beside:IsShown() then WN.Open(beside, win.__foot) end
    end
  end
  local frame = card and card:GetParent()
  if not frame then return end
  if on then
    card:Hide()
  else
    WN.WindowShown(frame)
  end
end

-------------------------------------------------------------
-- 4. Escape
--
-- Escape closes the window, or answers the notice (as OK does), and only
-- that: the mail window and everything else stay up for the next press.
--
-- The client cannot be asked for that through UISpecialFrames alone. Its
-- answer to the game-menu key, when nothing before the addons claims it,
-- is one pass that hides every UI panel and every frame named in
-- UISpecialFrames (CloseAllWindows) -- and at a mailbox the mail frame is
-- one of those panels, shown unseen under the Postbox window, so the pass
-- closes the mailbox with What's new (Core/Arrange.lua, section 5, which
-- meets the same pass the same way).
--
-- So, out of combat, while the window or the notice is up, a small frame
-- of ours hears the keyboard with every key passed on (propagation on, set
-- before it is ever shown). The game-menu key is kept from the bindings for
-- that one press, and only when the client would reach the addons' windows
-- with it (AR.EscapeReachesAddOns: no popup, menu, cast, focused edit box or
-- Blizzard window that answers first); the next frame keys pass again and
-- the press is answered. Every other key passes untouched. In combat an
-- addon may not set propagation, so the frame hides for the fight
-- (PLAYER_REGEN_DISABLED comes before the lockdown) and Escape is the
-- client's pass as before: the window's name stays in UISpecialFrames for
-- it. Nothing of Blizzard's is touched, and the frame and its two events
-- exist only while there is something of ours to close.
--
-- The same frame, and only it, closes the Postbox windows one at a time:
-- while two or more of them are up (ESC.ALL), a press closes the top one
-- alone, by the same Hide the client's pass gives it, and leaves the rest
-- -- the mailbox, the bags and anyone else's windows -- for the next. Top
-- is by kind, who opens whom, never the last click between kinds: the bug
-- report and the two editors, Character Groups and Manage Recipients,
-- first, so an editor opened from the options goes back to the options --
-- and of those, where two are up, the one standing higher (each is raised
-- as it opens or is clicked, so the last opened or clicked); then the
-- preview window, the options' Test mail away from a mailbox; then the
-- options; then Mail Memory. The window is chosen as the key goes down and
-- only it is closed: one that went another way before the press is
-- answered takes nothing else with it. The mail window is
-- the floor: with it, or any one window, alone, the press is the client's
-- pass, which closes the mailbox and everything else as it always has.
-- While the arrange mode is open its own frame has Escape's layers
-- (Core/Arrange.lua, section 5), and this one passes the key to it. In
-- combat it is hidden, as above, and one press closes everything again.
-- Every window registered by Helpers.RegisterEscClose calls ESC.Sync as it
-- shows and hides (Lib/UI/Window.lua); counting reads a handful of
-- frames and makes nothing.
--
-- Before any window, an open popup of ours: a select's list or a menu (the
-- Mail tab's sort and filter, the options' selects), the Send tab's contact
-- picker and its type-ahead list, a character list (the Inbox button's,
-- Mail Memory's). While one is up the frame is up too, out of combat, and
-- one press closes it alone, the highest first; the next press is the
-- window's, by the order above. Each registers itself as it is made
-- (Helpers.RegisterEscPopup) and calls ESC.Sync as it shows and hides, as
-- the windows do. A popup is never in UISpecialFrames: in combat Escape is
-- the client's pass, which closes the mailbox and its popups in one press,
-- as before. The frame looks further only at a press of a key that can be
-- the game-menu key (AR.MENU_KEYS); every other key passes untouched.
-------------------------------------------------------------

-- Every Postbox window Escape closes, by name; the first four are the
-- editors that close first (the TradeSkillMaster notice, Core/TSMNotice.lua,
-- with them: it closes alone, before the mail window it stands beside).
ESC.ALL = {
  "PostboxBugReportFrame", "PostboxCharacterGroupsFrame", "PostboxRecipientManagerFrame",
  "PostboxTSMNoticeFrame",
  "PostboxOptionsFrame", "PostboxMailMemoryFrame", "PostboxFrame", "PostboxWhatsNewFrame",
}
ESC.EDITORS = 4

function ESC.Up(name)
  local f = _G[name]
  return type(f) == "table" and type(f.IsVisible) == "function" and f:IsVisible() and f or nil
end

-- How many Postbox windows are up, the notice counting as one.
function ESC.Count()
  local n = (card and card:IsVisible()) and 1 or 0
  local all = ESC.ALL
  for i = 1, #all do
    if ESC.Up(all[i]) then n = n + 1 end
  end
  return n
end

-- The window one press closes while two or more are up, or nil: the
-- editors (the highest of them), the preview, the options, Mail Memory.
function ESC.Top()
  local all, best, bestLevel = ESC.ALL, nil, nil
  local T = ns.Theme
  for i = 1, ESC.EDITORS do
    local f = ESC.Up(all[i])
    if f then
      local level = T and T.LevelOf and T.LevelOf(f) or 0
      if not best or level > bestLevel then best, bestLevel = f, level end
    end
  end
  if best then return best end
  local UI = ns.MailboxUI
  local st = UI and UI._state
  if st and st.preview then
    local preview = ESC.Up("PostboxFrame")
    if preview then return preview end
  end
  return ESC.Up("PostboxOptionsFrame") or ESC.Up("PostboxMailMemoryFrame")
end

-- The popup one press closes, or nil: of the popups of ours on screen (a
-- select's list or a menu, the Send tab's contact picker or type-ahead
-- list, a character list; each registered as it is made, Helpers.
-- RegisterEscPopup), the one standing highest. Reads a handful of frames.
function ESC.Popup()
  local helpers = ns.Core and ns.Core.UI and ns.Core.UI.Helpers
  local popups = helpers and helpers.ESC_POPUPS
  if not popups then return nil end
  local T = ns.Theme
  local best, bestLevel
  for f in pairs(popups) do
    if f:IsVisible() then
      local level = T and T.LevelOf and T.LevelOf(f) or 0
      if not best or level > bestLevel then best, bestLevel = f, level end
    end
  end
  return best
end

-- What one press closes: an open popup first, wherever it is (innermost
-- first: a list or a menu is closed before the window it opens from, the
-- arrange mode's layers included); else What's new, else the notice, else
-- -- outside the arrange mode, with two or more windows up -- the top
-- window. Reads only.
function ESC.Target()
  local popup = ESC.Popup()
  if popup then return popup end
  if win and win:IsVisible() then return win end
  if card and card:IsVisible() then return card end
  local AR = ns.Arrange
  if AR and AR.host then return nil end
  if ESC.Count() < 2 then return nil end
  return ESC.Top()
end

-- The press answered: `target`, what ESC.Target chose as the key went
-- down, hidden if it is still up -- the preview window only while it is
-- still the preview, never the mail window it may have become. One that
-- went another way meanwhile is not replaced by whatever is now on top.
-- Answers whether there was one.
function ESC.Close(target)
  if not (target and target:IsVisible()) then return false end
  if target == _G.PostboxFrame then
    local UI = ns.MailboxUI
    local st = UI and UI._state
    if not (st and st.preview) then return false end
  end
  if target == card then
    Answer(false)
  elseif target.__pbEscClose then
    -- A popup whose close does more than its Hide (Helpers.RegisterEscPopup).
    target.__pbEscClose(target)
  else
    target:Hide()
  end
  return true
end

-- Keys pass again. In combat propagation cannot be set, and the frame
-- hides instead: a hidden frame takes no keys at all.
function ESC.Pass(self)
  if self:GetPropagateKeyboardInput() then return end
  if InCombatLockdown() then
    self:Hide()
  else
    self:SetPropagateKeyboardInput(true)
  end
end

-- The frame after a press was kept: keys pass, then the press is answered.
function ESC.KeyAnswer(self)
  self:SetScript("OnUpdate", nil)
  local target = self.pending
  self.pending = nil
  ESC.Pass(self)
  ESC.Close(target)
end

function ESC.KeyDown(self, pressed)
  local AR = ns.Arrange
  -- Any key that cannot be the game-menu key (the arrange mode's cached
  -- set, AR.MENU_KEYS, read as the frame is shown) passes at once, with
  -- nothing asked: the same answer AR.EscapeReachesAddOns gives it.
  local keys = AR and AR.MENU_KEYS
  if keys and not keys[pressed] then
    ESC.Pass(self)
    return
  end
  if InCombatLockdown() then
    self:Hide()
    return
  end
  local ours = false
  if AR and type(AR.EscapeReachesAddOns) == "function" then
    local ok, yes = pcall(AR.EscapeReachesAddOns, pressed)
    ours = ok and yes
  end
  -- Only a press with something of ours to close alone (the arrange mode's
  -- frame hears the rest).
  local target
  if ours then
    local ok, chosen = pcall(ESC.Target)
    target = ok and chosen or nil
    ours = target ~= nil
  end
  if not ours then
    if not self:GetPropagateKeyboardInput() then self:SetPropagateKeyboardInput(true) end
    return
  end
  -- `pending`: the window this press closes, chosen now.
  if not self.pending then
    self.pending = target
    self:SetScript("OnUpdate", ESC.KeyAnswer)
  end
  if self:GetPropagateKeyboardInput() then self:SetPropagateKeyboardInput(false) end
end

-- Hidden with a press unanswered (combat began, or what it would close went
-- another way): answered a frame later all the same, on the window it was
-- chosen for, if that is still up.
function ESC.KeyHidden(self)
  self:SetScript("OnUpdate", nil)
  ESC.Pass(self)
  if self.pending then
    ESC.late = self.pending
    self.pending = nil
    C_Timer.After(0, ESC.CloseLate)
  end
end

-- KeyHidden's press, a frame later: the window it was chosen for.
function ESC.CloseLate()
  local target = ESC.late
  ESC.late = nil
  ESC.Close(target)
end

function ESC.OnEvent(self, event)
  if event == "PLAYER_REGEN_DISABLED" then
    -- Before the lockdown: keys pass and the frame goes for the fight.
    self:Hide()
  else
    ESC.Sync()
  end
end

-- Made on first use. On UIParent in the window's strata, over the mail
-- window and the arrange mode's own key frame, so it hears a key first.
function ESC.Frame()
  local key = ESC.key
  if key then return key end
  key = CreateFrame("Frame", nil, UIParent)
  key:Hide()
  key:SetFrameStrata("FULLSCREEN_DIALOG")
  key:SetScript("OnEvent", ESC.OnEvent)
  ESC.key = key
  return key
end

-- Given the keyboard once, out of combat, propagation on before it is ever
-- shown. Answers whether it hears keys (never on a client without these).
function ESC.Arm(key)
  if key.armed then return true end
  if type(key.EnableKeyboard) ~= "function" or type(key.SetPropagateKeyboardInput) ~= "function"
    or type(key.GetPropagateKeyboardInput) ~= "function" then
    return false
  end
  key:SetPropagateKeyboardInput(true)
  key:EnableKeyboard(true)
  key:SetScript("OnKeyDown", ESC.KeyDown)
  key:SetScript("OnKeyUp", ESC.Pass)
  key:SetScript("OnShow", ESC.Pass)
  key:SetScript("OnHide", ESC.KeyHidden)
  key.armed = true
  return true
end

-- The window or the notice shown or hidden, a Postbox window shown or
-- hidden, or a fight ended: the frame up while either is up, or two
-- Postbox windows are, out of combat, and listening for combat while so
-- at all.
function ESC.Sync()
  local up = (win and win:IsVisible()) or (card and card:IsVisible()) or ESC.Count() >= 2
    or ESC.Popup() ~= nil
  local key = ESC.key
  if not up then
    if key then
      key:UnregisterEvent("PLAYER_REGEN_DISABLED")
      key:UnregisterEvent("PLAYER_REGEN_ENABLED")
      key:Hide()
    end
    return
  end
  key = key or ESC.Frame()
  key:RegisterEvent("PLAYER_REGEN_DISABLED")
  key:RegisterEvent("PLAYER_REGEN_ENABLED")
  if InCombatLockdown() or not ESC.Arm(key) then
    key:Hide()
    return
  end
  if not key:IsShown() then
    local AR = ns.Arrange
    if AR and type(AR.ReadMenuKeys) == "function" then AR.ReadMenuKeys() end
    key:Show()
  end
end

WN.EscSync = ESC.Sync

-- /postbox whatsnew notice: the notice as a player coming from 1.40 sees
-- it, without their reset, to try it in game -- beside the mail window now
-- if it is open, else the next time it opens. Answered, it is gone for the
-- session; nothing is written.
function WN.TestNotice()
  WN._test = true
  local UI = ns.MailboxUI
  local frame = UI and UI._frame
  if frame and frame:IsShown() then ShowCard(frame) end
end

-------------------------------------------------------------
-- 5. Unread news
--
-- A release with news for everyone names it in NEWS, and until its window
-- has been opened the way to it is marked, quietly and still: the Mail
-- tab's own dot (MailboxUI's TAB_DOT) in the accent's mark tone at the top
-- right of the options cog, on the mail window's title bar and on Mail
-- Memory's (Theme.PaintCog, which asks WN.CogUnread), a line in the cog's
-- tooltip naming the release (MailboxUI's BuildOptionsButton), and the
-- same dot at the top right of the options' footer's What's new?
-- (OptionsPanel's Panel.PaintNews). Nothing opens by itself, anywhere. 1.60's news was WoW
-- Forever; 2.0's was Sent mail, the sort and filter menu, Find a setting
-- and the looks; 2.1's is the one-bag view, the minimap icon's looks for
-- each kind of mail and the auctions in Mail Memory. A release without
-- such news sets NEWS to nil, and nothing here runs at all.
--
-- PostboxDB.newsShown holds the NEWS of the last release whose news was
-- read, and the news is unread while it differs: a key per release, so a
-- player who read 2.0's has "2.0" and has 2.1's marked once. 2.0 was
-- built as 1.70 (its dev builds were v1.70.0-devN, and the later ones
-- carried "1.70" here), so only a dev install can hold "1.70", and it has
-- 2.1's marked once, as any older key does. Comments elsewhere that say
-- 1.70 mean 2.0.
--
-- Postbox.lua reads it at load (WN.ArmOnce), after the one-time steps: one
-- read of PostboxDB.newsShown, and never unread on a fresh install. Once
-- read, a cog's paint and the footer's fit ask one flag and draw nothing.
--
-- Any open of the window reads the news -- from the notice, the options'
-- footer or /postbox whatsnew -- and the mark is written as it opens
-- (ONCE.Shown), which takes every dot down at once, on whatever window
-- shows one.
--
-- The cogs' dot says only where the news is: it goes the first time the
-- options open, by any way (OptionsPanel's OnShow, WN.OptionsOpened), for
-- good, with its own mark, PostboxDB.newsHinted, compared with the same
-- NEWS, so the next release's news brings it back once. The footer's dot
-- stays until What's new is opened; reading the news writes both marks.
-- A fresh install has both written. Reset everything keeps both marks
-- (Core/MailboxUI.lua, CENSUS_KEEP).
-------------------------------------------------------------
local NEWS = "2.1"

-- The one saved read: read already, or no news to read.
local function NewsShown()
  if not NEWS then return true end
  local db = PostboxDB
  return type(db) == "table" and db.newsShown == NEWS
end

-- Whether this release's news is still unread: what the footer's dot shows.
function WN.Unread()
  return ONCE.unread == true
end

-- Whether the cogs' dot shows: the news unread, and the options not opened
-- since it came.
function WN.CogUnread()
  return ONCE.cog == true
end

-- The options window opened, however (its OnShow): the cogs' dot goes, for
-- good, at once on every window showing one. The footer's stays.
function WN.OptionsOpened()
  if not ONCE.cog then return end
  local db = PostboxDB
  if type(db) ~= "table" then return end
  db.newsHinted = NEWS
  ONCE.cog = nil
  local T = ns.Theme
  if T and T.RepaintCog then T.RepaintCog() end
end

-- The release the news is for ("2.1"): the cog's tooltip names it.
function WN.NewsKey()
  return NEWS
end

-- The window opened, however: the news is read, for good, and the dots
-- come down at once on every window showing one.
function ONCE.Shown()
  if not NewsShown() then
    local db = PostboxDB
    if type(db) ~= "table" then return end
    db.newsShown, db.newsHinted = NEWS, NEWS
  end
  if not ONCE.unread then return end
  ONCE.unread, ONCE.cog = nil, nil
  local T = ns.Theme
  if T and T.RepaintCog then T.RepaintCog() end
  local panel = ns.OptionsPanel
  if panel and type(panel.PaintNews) == "function" then panel.PaintNews() end
end

-- At load, from Postbox.lua's ADDON_LOADED. A fresh install, with no saved
-- variables at all (ns.freshInstall), has nothing new to be told about:
-- the current news is marked as read, so a first install never shows a
-- dot. What's new still opens from the options' footer and /postbox
-- whatsnew. An update marks it unread.
function WN.ArmOnce()
  if ns.freshInstall and NEWS then
    local db = PostboxDB
    if type(db) == "table" then db.newsShown, db.newsHinted = NEWS, NEWS end
  end
  ONCE.unread = not NewsShown() or nil
  local db = PostboxDB
  ONCE.cog = (ONCE.unread and type(db) == "table" and db.newsHinted ~= NEWS) or nil
end
