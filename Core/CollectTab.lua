local _, ns = ...

-------------------------------------------------------------
-- Postbox :: the collect screen.
--
-- Five things live here and nothing else does:
--
--   THE VIEW SWITCH   three segments -- mail that still holds something
--                     ("Collect"), mail that is finished ("Done"), and the
--                     unfiltered inbox ("All") -- drawn as plates from the
--                     theme's control-plate tokens.
--   THE MAIL LIST     a virtualised, pooled list. WoW cannot free a frame, so
--                     rows are acquired from a pool and released by hiding
--                     them. Only the rows the viewport can show ever exist.
--   THE TOTALS BANNER earned / spent across the mails currently listed.
--   THE ACTION AREA   the category grid in the to-collect view, the bulk delete
--                     in the done view.
--   THE DETAIL VIEW   an overlay over the screen: header, metadata, body,
--                     attachment slots, action row.
--
-- Two rules govern the whole file.
--
--   NO MAIL COMMANDS. Every mail command is a round trip and the server handles
--   one at a time; ns.MailService owns the handshake, what a queued mail is and
--   how it is found again, take verification and the timeout that stops a run
--   instead of advancing past it. Nothing here calls TakeInboxItem, TakeInboxMoney,
--   DeleteInboxItem, ReturnInboxItem, AutoLootMailItem or CheckInbox. What
--   stays here is what a status code cannot carry: which words the player sees,
--   which confirmation to raise, and the bookkeeping a run needs to report
--   honestly at the end.
--
--   NO COLOUR, FONT OR METRIC OF ITS OWN. Core/Theme.lua is the design system;
--   every surface, text role, gap and measured width comes from it. Anything
--   whose caption comes from a locale is sized from the rendered string, never
--   from a constant tuned to English.
--
-- That now holds without exception. GetInboxText was the last mail API called
-- from this file -- the detail view needed it for a mail's body -- and it was
-- the one that least deserved an exception: it reads like a getter and is a
-- command that marks the mail read. It is ns.MailService.FetchMailBody now, and
-- the rule above has no "except".
-------------------------------------------------------------

ns.CollectTab = ns.CollectTab or {}
local CT = ns.CollectTab

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format, concat = string.format, table.concat

-- Cross-module dependencies are resolved at call time, never at file scope, so
-- a TOC reorder degrades instead of erroring at load.
local function Mail()    return ns.MailService end
local function Helpers() return ns.Helpers end
local function Labels()  return ns.CATEGORY_LABELS or {} end
local function L()       return ns.L end
local function Th()      return ns.Theme end

-- What a row says in place of "Auction House" for each auction outcome, and
-- the palette role it says it in: a sale is good news, a win is neutral,
-- an expiry wants a look, a cancellation is the player's own doing.
-- "auction" is the auction house's mail whose subject never arrived
-- (MailService's Mail.SubjectPending): no outcome to tell, so it says only
-- that it is the auction house's, in the quiet tone, and its tooltip says
-- why (TIP_AH_MAIL_WHY). It has no category button: All mail takes it.
local AUCTION_OUTCOME = {
  sold     = { key = "ROW_AH_SOLD",     role = "positive" },
  bought   = { key = "ROW_AH_BOUGHT",   role = "info" },
  expired  = { key = "ROW_AH_EXPIRED",  role = "warning" },
  canceled = { key = "ROW_AH_CANCELED", role = "textSecondary" },
  auction  = { key = "ROW_AH_MAIL",     role = "textSecondary" },
  -- s43: Mail Memory's line for an auction that ended unheard, sold or run
  -- out, not known which (MM's Arrivals.Ended): no mail of the box has it.
  ended    = { key = "ROW_AH_ENDED",    role = "textSecondary" },
}

-- The template's scroll bar, put where a modern one goes: pinned inside the
-- container's right edge with the rows ending just beside it, instead of
-- hanging six pixels outside the scroll frame with a hand's width of empty
-- track between it and the content. And hidden when there is nothing to
-- scroll -- the template's own scrollBarHideable flag, honoured by its
-- OnScrollRangeChanged, so no handler of ours is involved. Both host skins
-- and the Postbox style flatten the bar's art; this only decides where it is.
local function PinScrollBar(scroll, container)
  if not scroll then return end
  scroll.scrollBarHideable = 1
  Th().SlimScrollBar(scroll, container)
end

-------------------------------------------------------------
-- Constants
--
-- Hoisted to module scope: the layout code runs on every resize and the row
-- binder runs once per visible row per refresh, so neither rebuilds a table.
-------------------------------------------------------------

-- ONE TAXONOMY, AND IT IS ABOUT CONTENT, NEVER ABOUT THE READ FLAG.
--
-- A mail is either still holding something -- money, attachments, or simply the
-- fact that it has not been opened -- or it is finished with. That is the split
-- the first two segments make and the split the tab counts count.
-- Mail().IsReadPersistent is the single predicate behind both.
--
-- The screen used to say this two ways at once: the segments read "Mail" and
-- "Read", which sound like a read/unread split, while the summary above them
-- counted the read FLAG. Both numbers were correct and they disagreed on screen,
-- which is the worst of both. The read flag survives in exactly two places now,
-- and neither is a headline: the per-row dot, and the detail view's metadata.
--
-- The third segment applies no filter at all. It is not a third KIND of mail --
-- it is the union of the other two, in the same order -- so nothing in this file
-- branches on "the all view" to decide what a mail IS. Everything a row's
-- appearance or behaviour depends on comes from that row's own verdict
-- (`row.mailDone`), which is why a done mail carries its delete control and
-- opens on any click whether it is being shown under "Done" or under "All".
-- Two views. The inbox lists every mail: what still holds something first,
-- then -- under a divider that carries their delete -- the read mails with
-- nothing left. (Collect / Done / All used to be three views of the same box,
-- two of them overlapping.) History is what Postbox took out.
local VIEW_COLLECT = "collect"
-- The divider's place in the inbox list. Inbox indices start at 1, so 0 can
-- never name a mail; everything that walks the list skips it.
local DIVIDER = 0
-- A week of what Postbox collected here (Core/MailMemory.lua, 2c). Not a part
-- of the inbox, so not in the counts' arithmetic: an icon after the three.
local VIEW_HISTORY = "history"
-- The read mail's own segment, when the player asks for read mail in a tab of
-- its own rather than under the divider (MailboxUI.GetReadMode "tab").
local VIEW_DONE = "done"

-- What a finished mail does and where it goes: the read-mail mode, the pinned
-- divider, auto-delete, the quality mark. One table, for the file's local count.
local RV = {}
-- Another character's box in this list (section "Other characters").
local AV = {}

function RV.Mode()
  local UI = ns.MailboxUI
  return UI and type(UI.GetReadMode) == "function" and UI.GetReadMode() or "fold"
end

-- link -> the crafting quality mark an item link carries in its name (the
-- atlas escape the client puts there for tiered reagents and crafted gear),
-- or nil. Read from the link rather than built from an atlas name: the name
-- has changed between expansions and the link is always the client's own.
-- Read once per link and kept (false: none), so a row bind makes no
-- string; up to MARKOF_MAX links, past which one is read without being
-- kept, emptied only where a list's build starts (RV.TrimCaches).
RV.markOf, RV.markOfN, RV.MARKOF_MAX = {}, 0, 256
function RV.MarkOf(link)
  if type(link) ~= "string" then return nil end
  local known = RV.markOf[link]
  if known ~= nil then return known or nil end
  local mark = link:match("|A:Professions%-[^|]*|a") or link:match("|A:[^|]*[Qq]uality[^|]*|a")
  if RV.markOfN < RV.MARKOF_MAX then
    RV.markOf[link] = mark or false
    RV.markOfN = RV.markOfN + 1
  end
  return mark
end

-- The mark for a mail's attachment: its own link once the body is loaded, the
-- item's generic link by id before (tiered reagents are a different item per
-- tier, so the generic link carries the right mark).
function RV.QualityMark(index, slot)
  local link = GetInboxItemLink(index, slot)
  if not link then
    local _, itemID = GetInboxItem(index, slot)
    if itemID and C_Item and type(C_Item.GetItemInfo) == "function" then
      local _, generic = C_Item.GetItemInfo(itemID)
      link = generic
      -- An uncached answer is a request to the server; /postbox debug counts
      -- them while an open is being measured (Postbox.lua, 5b).
      local perf = ns.Perf
      if perf and perf.cur and perf.ItemAsk then perf.ItemAsk(generic ~= nil) end
    end
  end
  return RV.MarkOf(link)
end

-- Where a quality mark goes: on the corner of the item's icon or not
-- (MailboxUI.GetQualityIcon), and beside the item's name "before" it,
-- "after" it or "off" (MailboxUI.GetQualityName) -- two settings, either
-- without the other.
function RV.MarkOnIcon()
  local UI = ns.MailboxUI
  if not (UI and type(UI.GetQualityIcon) == "function") then return true end
  return UI.GetQualityIcon()
end

function RV.NameMark()
  local UI = ns.MailboxUI
  return UI and type(UI.GetQualityName) == "function" and UI.GetQualityName() or "off"
end

function RV.MarkOnName()
  return RV.NameMark() == "after"
end

function RV.MarkBefore()
  return RV.NameMark() == "before"
end

-- Whether a row wears the mark anywhere, so whether it is worth finding.
function RV.MarkAny()
  return RV.MarkOnIcon() or RV.NameMark() ~= "off"
end

-- "Before the name": the mark drawn as the item's link draws it inline --
-- the size its own markup gives it, |A:name:17:15::1|a, 17 tall and 15
-- wide, fitted into that box whatever another mark asks for -- and the
-- gap after it. Every row of a list keeps that room before the subject
-- (RV.Place, s.markW), so the names start on one line down the list
-- whether or not a row's item has a mark: 17 units of the subject.
RV.NAME_MARK_W, RV.NAME_MARK_H, RV.NAME_MARK_GAP = 15, 17, 2

-- The room a row keeps before its subject for the mark: nothing unless the
-- player chose "Before the name".
function RV.NameMarkRoom()
  if not RV.MarkBefore() then return 0 end
  return RV.NAME_MARK_W + RV.NAME_MARK_GAP
end

-- row, mark[, parent, anchor] -> the mark before the item's name, or
-- nothing: its right edge the gap before `anchor`'s left (the row's
-- subject), where RV.Place leaves it room, and shown and hidden with the
-- subject there. On a texture of `parent`'s (the row), made on first use:
-- most rows never carry one. The atlas and its size are set again only
-- when the mark changes.
function RV.PaintNameMark(row, mark, parent, anchor)
  -- A row with no mark wears no mark after its name either: a row bound
  -- to no mail at all (Mail Memory's heading) is never placed to say so.
  if not mark then RV.HideTail(row) end
  local atlas = (type(mark) == "string" and RV.MarkBefore()) and mark:match("|A:([^:|]+)") or nil
  local tex = row.QualityName
  if not atlas then
    if tex then
      tex.__pbOn = false
      tex:Hide()
    end
    return
  end
  if not tex then
    tex = (parent or row):CreateTexture(nil, "ARTWORK")
    tex:SetPoint("RIGHT", anchor or row.Subject, "LEFT", -RV.NAME_MARK_GAP, 0)
    row.QualityName = tex
  end
  if tex.__pbAtlas ~= atlas then
    tex.__pbAtlas = atlas
    tex:SetAtlas(atlas, false)
    local h, w = mark:match("|A:[^:|]+:(%d+):(%d+)")
    h, w = tonumber(h) or 0, tonumber(w) or 0
    if h <= 0 or w <= 0 then h, w = RV.NAME_MARK_H, RV.NAME_MARK_W end
    local k = min(1, RV.NAME_MARK_W / w, RV.NAME_MARK_H / h)
    tex:SetSize(w * k, h * k)
  end
  tex.__pbOn = true
  tex:Show()
end

-- atlas -> the art the icon's corner wears for a mark, and whether that art
-- is square. The item button's own art for the mark where the client has
-- it: the "-Inv" form, the mark in the corner of a 33 x 28 piece with a
-- soft shade of its own running into the icon, as the bags draw it. Else
-- the mark's small form, else its own atlas, both square. Found once per
-- atlas name and kept, so a bind with a mark builds nothing; the answer is
-- Theme.AtlasExists's, which is kept per name too. The quality marks are a
-- handful of names; past RV.ART_MAX both tables are emptied and start
-- again, so they stay bounded whatever links come through.
RV.art, RV.artSquare, RV.artN, RV.ART_MAX = {}, {}, 0, 32

function RV.MarkArt(atlas)
  local known = RV.art
  local art = known[atlas]
  if art then return art, RV.artSquare[atlas] end
  if RV.artN >= RV.ART_MAX then
    for key in pairs(known) do known[key] = nil end
    for key in pairs(RV.artSquare) do RV.artSquare[key] = nil end
    RV.artN = 0
  end
  local T = Th()
  local base = (atlas:gsub("ChatIcon", "Icon"))
  art = base .. "-Inv"
  local square = not T.AtlasExists(art)
  if square then art = T.FirstAtlas({ base .. "-Small", atlas }) or atlas end
  known[atlas], RV.artSquare[atlas] = art, square
  RV.artN = RV.artN + 1
  return art, square
end

-------------------------------------------------------------
-- The quality mark on an item's icon
--
-- One rule for every item icon Postbox draws -- a mail row's, History's,
-- Mail Memory's, a fan tile, a reading-view tile, the options' sample row --
-- so a mark reads the same on each by construction. The art is the game's
-- own item buttons' (ItemButtonTemplate's ProfessionQualityOverlay): the
-- mark's item-button art (RV.MarkArt), 33 x 28 at its own size on a
-- 37-unit button, the gem in its top-left corner and a soft shade of its
-- own running down and right into the icon. Here that is scaled to the
-- icon, so on every icon the mark takes the same share of the corner,
-- while the stack count keeps the opposite one.
--
-- Where it stands is measured, not the art's box. Each mark's gem sits at
-- its own place in its art: a single diamond 2.6 texels in from the left,
-- the two-gem mark 0.9, the 12.0 gold pentagon right on the art's top
-- edge. Placed by its box, as the bags place it, one mark stood out past
-- the icon's corner while another sat inside it. So the rule places what
-- is seen: the visible mark's top-left (RV.MARK.INK, measured from the
-- client's own textures) stands RV.MARK.OVER units out past the icon's
-- top and left edges, the same for every mark at every size: on the icon's
-- corner and just over its edges, about a screen pixel and a half at a UI
-- scale where a unit is a pixel. Every icon it is drawn on has more room
-- than that above and beside it inside what holds it (a compact row 4
-- units above, a larger row 8, a fan tile its plate's 3-unit pad), so the
-- mark never rises past its row's top and the list's edge never cuts the
-- first row's; only the art's clear margin reaches past, and nothing of it
-- shows.
--
-- RV.MARK_SCALE scales the art, 1 being the bags' proportion. It is 1.65
-- by default: at the bags' proportion a mail row's 18-unit icon gets a gem
-- of about six units, too small to read at a glance, so every icon's mark
-- is two thirds again as big (on that icon the single diamond 8 units
-- across, the three gems 13). Only `/postbox debug badge` changes it, for
-- the session (CT.TuneBadge); every placement remembers the RV.markGen it
-- was made at, so a retune places each mark again where it is next shown.
-- Sizes are not rounded: at UI scale 1 a unit is nearly two screen pixels,
-- too coarse a step to tune a mark this small in.
--
-- The mark stands on a frame over the icon's owner, with the stack count
-- over it: where the two meet on a small icon, the count stays whole.
-------------------------------------------------------------

-- The item button's art (33 x 28 on a 37-unit button), and how far the
-- visible mark stands out past the icon's top and left edges.
--
-- INK: where each art's visible mark begins, its left and top in the art's
-- own texels (of 33 x 28), keyed by the art's name in lower case. Measured
-- from the client's textures (build 12.1.5): the line where the art's
-- alpha crosses one half, between texel centres as the art is sampled,
-- the least over every row and column, to a tenth. The shade runs right
-- and down from the gem, so it never moves these two edges. An "-Inv" art
-- not listed takes INK_INV, the median of the measured ones; a square art
-- (a mark with no item-button art: RV.MarkArt) is its own box, INK_BOX.
-- `ink` keeps each art's entry once it is found (RV.MarkInk), bounded as
-- RV.art is.
RV.MARK = {
  W = 33, H = 28, BUTTON = 37, OVER = 1.5,
  -- A row's icon past the one-line rows' 18 (Larger mail rows' 28) grows
  -- its mark by ROW_GROWTH of the difference only: at the icon's full
  -- proportion the mark read a touch large there (Elliott, 2026-11-02),
  -- while the one-line rows' stays exactly as it was.
  ROW_BASE = 18, ROW_GROWTH = 0.7,
  INK = {
    ["professions-icon-quality-tier1-inv"] = { 2.6, 1.7 },
    ["professions-icon-quality-tier2-inv"] = { 0.9, 2.2 },
    ["professions-icon-quality-tier3-inv"] = { 1.7, 1.8 },
    ["professions-icon-quality-tier4-inv"] = { 2.5, 1.0 },
    ["professions-icon-quality-tier5-inv"] = { 3.0, 2.3 },
    ["professions-icon-quality-mixed-inv"] = { 2.7, 1.8 },
    ["professions-icon-quality-12-tier1-inv"] = { 1.9, 1.9 },
    ["professions-icon-quality-12-tier2-inv"] = { 1.0, 0 },
    ["professions-icon-quality-12-mixed-inv"] = { 1.9, 0 },
  },
  INK_INV = { 1.9, 1.8 },
  INK_BOX = { 0, 0 },
  ink = {}, inkN = 0,
}
RV.MARK_SCALE, RV.markGen = 1.65, 0

-- iconSize, inkX, inkY -> the mark's width and height, and where its
-- top-left stands against the icon's top-left (x right, y up), for an art
-- whose visible mark begins inkX, inkY texels in from its top-left: that
-- point RV.MARK.OVER out past the icon's top-left corner, both ways.
function RV.MarkGeometry(iconSize, inkX, inkY)
  local M = RV.MARK
  local k = (tonumber(iconSize) or 18) / M.BUTTON * RV.MARK_SCALE
  return M.W * k, M.H * k, -M.OVER - (inkX or 0) * k, M.OVER + (inkY or 0) * k
end

-- art, square -> where that art's visible mark begins ({ left, top } in its
-- texels: RV.MARK.INK), found once per art and kept, so a bind with a mark
-- builds nothing.
function RV.MarkInk(art, square)
  local M = RV.MARK
  if not art then return M.INK_BOX end
  local ink = M.ink[art]
  if ink then return ink end
  if M.inkN >= RV.ART_MAX then
    for key in pairs(M.ink) do M.ink[key] = nil end
    M.inkN = 0
  end
  ink = M.INK[art:lower()] or (square and M.INK_BOX) or M.INK_INV
  M.ink[art] = ink
  M.inkN = M.inkN + 1
  return ink
end

-- `/postbox debug badge [percent]` (Postbox.lua): the rule's scale, for
-- trying a size by eye in game. For this session only, never saved, and not
-- in the help. A number sets it, 25 to 300, and every mark on screen is
-- placed again: the lists draw again, and the open fan's and reading view's
-- tiles are placed where they stand. Either way it says the scale in chat.
function CT.TuneBadge(arg)
  local pct = tonumber((tostring(arg or ""):match("^%s*(%d+%.?%d*)%s*%%?%s*$")))
  if pct then
    RV.MARK_SCALE = max(25, min(300, pct)) / 100
    RV.markGen = RV.markGen + 1
    local UI = ns.MailboxUI
    if UI and type(UI.RefreshCollectRowLayout) == "function" then UI.RefreshCollectRowLayout() end
    local Memory = ns.MailMemory
    if Memory and type(Memory.Refresh) == "function" then Memory.Refresh() end
    local Options = ns.OptionsPanel
    if Options and type(Options.RefreshControls) == "function" then Options.RefreshControls() end
    local Fan = RV.Fan
    local tiles = Fan and Fan.tiles or {}
    for i = 1, #tiles do RV.PlaceAgain(tiles[i].Mark, tiles[i].MarkShadow) end
    local frame = UI and UI._frame
    local detail = frame and frame.Tabs and frame.Tabs.collect and frame.Tabs.collect.Detail
    local slots = detail and detail.Slots or {}
    for i = 1, #slots do RV.PlaceAgain(slots[i].Mark, slots[i].MarkShadow) end
  end
  ns.Print(L()("DEBUG_BADGE", floor(RV.MARK_SCALE * 100 + 0.5)))
end

-- mark, shadow -> placed again where RV.PlaceMark last put it, by the rule
-- as it stands now; nothing for a mark never placed.
function RV.PlaceAgain(mark, shadow)
  if mark and mark.__pbIcon then RV.PlaceMark(mark, shadow, mark.__pbIcon, mark.__pbIconSize) end
end

-- mark -> the atlas it draws, or nil.
function RV.AtlasOf(mark)
  return type(mark) == "string" and mark:match("|A:([^:|]+)") or nil
end

-- holder -> a mark on that frame, hidden, and its shadow: a soft dark copy
-- just behind it, so the mark reads on light item art.
function RV.NewMark(holder)
  local shadow = holder:CreateTexture(nil, "ARTWORK")
  shadow:SetAlpha(0.6)
  shadow:Hide()
  local mark = holder:CreateTexture(nil, "OVERLAY")
  mark:Hide()
  return mark, shadow
end

-- mark, shadow, icon, iconSize -> both sized and placed on the icon's
-- top-left corner by the rule, for the art the mark wears (RV.ShowMark
-- sets it; square where that art is): its visible mark where the rule puts
-- it (RV.MarkInk). Placed again only when the icon, its size, the art or
-- the rule changed, so nearly every bind leaves the mark where it is; the
-- icon and its size are kept with the mark for RV.ShowMark.
function RV.PlaceMark(mark, shadow, icon, iconSize)
  local art = mark.__pbArt
  if mark.__pbIcon == icon and mark.__pbIconSize == iconSize and mark.__pbGen == RV.markGen
      and mark.__pbPlaced == art then
    return
  end
  mark.__pbIcon, mark.__pbIconSize, mark.__pbGen, mark.__pbPlaced = icon, iconSize, RV.markGen, art
  local square = mark.__pbSquare and true or false
  local ink = RV.MarkInk(art, square)
  local w, h, x, y = RV.MarkGeometry(iconSize, ink[1], ink[2])
  if square then w = h end
  mark:SetSize(w, h)
  mark:ClearAllPoints()
  mark:SetPoint("TOPLEFT", icon, "TOPLEFT", x, y)
  shadow:SetSize(w + 2, h + 2)
  shadow:ClearAllPoints()
  shadow:SetPoint("CENTER", mark, "CENTER", 0, -1)
end

-- mark, shadow, atlas -> the mark wearing its art (RV.MarkArt) and shown;
-- both hidden for none. The item button's art brings its own shade into
-- the icon, as it does in the bags; square art has the soft dark copy
-- behind it instead, so it reads on light item art. A mark placed for
-- another art (each stands by its own measure), or before a retune, is
-- placed again here.
function RV.ShowMark(mark, shadow, atlas)
  if not atlas then
    mark:Hide()
    shadow:Hide()
    return
  end
  local art, square = RV.MarkArt(atlas)
  if mark.__pbArt ~= art then
    mark.__pbArt = art
    mark:SetAtlas(art, false)
    shadow:SetAtlas(art, false)
    shadow:SetVertexColor(0, 0, 0, 1)
  end
  mark.__pbSquare = square
  local icon = mark.__pbIcon
  if icon and (mark.__pbPlaced ~= art or mark.__pbGen ~= RV.markGen) then
    RV.PlaceMark(mark, shadow, icon, mark.__pbIconSize)
  end
  mark:Show()
  if square then shadow:Show() else shadow:Hide() end
end

-- row -> the frame its icon's mark and count stand on, made on first use
-- and shown: a level above the row, so nothing the row draws over its icon
-- covers them, and the mark's overhang above the row is not covered by the
-- row before it.
function RV.IconOverlay(row)
  local holder = row.QualityHolder
  if not holder then
    holder = CreateFrame("Frame", nil, row)
    holder:SetAllPoints(row)
    holder:SetFrameLevel(row:GetFrameLevel() + 2)
    row.QualityHolder = holder
  end
  if not holder:IsShown() then holder:Show() end
  return holder
end

-- row, mark -> the mark on the top-left corner of the row's item icon, in
-- the art an item button wears there where the client has it (RV.ShowMark),
-- or nothing. Created on first use: most rows never carry one.
-- `layout` is the row's arrangement (History's has its own; nil: the mail
-- rows'). The top-left, as every item button puts it: the bottom-right is
-- the stack count's (RV.PaintCount).
function RV.PaintQuality(row, mark, layout)
  local atlas = RV.AtlasOf(mark)
  -- Nothing to mark when the arrangement hides the icon.
  if not (atlas and row.Icon and RV.MarkOnIcon() and (layout or RV.Layout()).shown.icon) then
    if row.Quality then RV.ShowMark(row.Quality, row.QualityShadow, nil) end
    return
  end
  local holder = RV.IconOverlay(row)
  if not row.Quality then row.Quality, row.QualityShadow = RV.NewMark(holder) end
  RV.ShowMark(row.Quality, row.QualityShadow, atlas)
  local size, M = row.Icon:GetWidth() or 18, RV.MARK
  if size > M.ROW_BASE then size = M.ROW_BASE + (size - M.ROW_BASE) * M.ROW_GROWTH end
  RV.PlaceMark(row.Quality, row.QualityShadow, row.Icon, size)
end

-------------------------------------------------------------
-- The icon's stack count, and the edge of a second card behind it
--
-- As a bag shows it: the first item's count at the icon's bottom-right,
-- white with a black outline, so it reads on the item's art (opaque at any
-- window opacity) whatever the art is. A count of 1 is not written. On a
-- mail holding two items or more, a second card's edge shows behind the
-- icon, 2 up and 2 right: a shape, not a number, so it never reads as part
-- of the count (the Slots figure says how many). Both stay inside the gap
-- before the next column, so the icon's lane keeps its width and every
-- other column stands where it did.
--
-- Nothing for a mail without items (gold alone, a letter), and nothing
-- when the arrangement hides the icon or the player turned the counts off
-- (MailboxUI option iconCounts). The count comes from the slot scan the
-- bind already runs; its text is made once per number (RV.CountText), and
-- the regions are made on first use and only shown or hidden after, so a
-- bind makes nothing.
-------------------------------------------------------------

-- The count's size in the number font: compact icons, the larger icon.
RV.COUNT_FONT, RV.COUNT_FONT_LARGE = 10, 12

-- iconSize -> the count's font size, where its last digit's right edge
-- stands against the icon's right edge (x, right), and where its string's
-- bottom stands against the icon's bottom (y, up): on a compact icon, whose
-- art a count drawn inside would mostly cover, the digits end 1 past the
-- corner, hanging just outside it; on a larger one they end 2 inside the
-- art, as a bag's do. One rule for every item icon: a mail row's,
-- History's, Mail Memory's, a fan tile, a reading-view tile.
function RV.CountGeometry(iconSize)
  if (tonumber(iconSize) or 18) <= 20 then return RV.COUNT_FONT, 1, -1 end
  return RV.COUNT_FONT_LARGE, -2, 1
end

-- Where the digits end is not where their string ends. A string's box is
-- wider than the advance of its letters: the outline (the client's text
-- renderer draws it outside the letters) is given room at each end, and at
-- the count's sizes that room is several units. Anchored by its box, a
-- right-justified count ended that far short of the corner -- 4 units at
-- 10 on a compact icon, more on the fan's 12 -- whatever the rule said.
-- So the rule places the digits, and the box is moved out by the room the
-- font gives each end, measured from the font itself: "0" measures one
-- digit and two ends, "00" two digits and two ends, so one end is
-- "0" less half of "00". Measured once per size and kept (two sizes;
-- emptied if the number font's file changes), on the string being placed,
-- so it is the room of the font and scale the count is drawn in.
--
-- RV.IconRule holds the count's rule and the icon's edge (below), one
-- table, so RV's own hash keeps its size.
RV.IconRule = { pads = {}, padPath = nil, EDGE = 0.25 }

-- fs, path, size -> the room past each end of a count's digits in that
-- font, or nil where the client has not laid the font out yet (it measures
-- nothing): placed by its box this time, and measured on the next.
-- Leaves fs's text changed; RV.IconRule.StyleCount puts it back.
function RV.IconRule.CountPad(fs, path, size)
  local pads = RV.IconRule.pads
  if RV.IconRule.padPath ~= path then
    for key in pairs(pads) do pads[key] = nil end
    RV.IconRule.padPath = path
  end
  local pad = pads[size]
  if pad then return pad end
  fs:SetText("0")
  local one = fs:GetStringWidth() or 0
  fs:SetText("00")
  local two = fs:GetStringWidth() or 0
  if one <= 0 or two <= one then return nil end
  pad = max(0, one - two / 2)
  pads[size] = pad
  return pad
end

-- holder -> a count's string on it, hidden: over everything else on the
-- holder, in the number font until RV.IconRule.StyleCount sizes it, white
-- with no palette tint (it is drawn on the item's art, so it reads the
-- same in every look and in Light mode), right-justified on one line.
function RV.IconRule.NewCount(holder)
  local fs = holder:CreateFontString(nil, "OVERLAY")
  fs:SetDrawLayer("OVERLAY", 7)
  local object = Th().FontObject("numberSmall")
  if object then fs:SetFontObject(object) else fs:SetFont(STANDARD_TEXT_FONT, RV.COUNT_FONT, "OUTLINE") end
  fs:SetTextColor(1, 1, 1, 1)
  fs:SetJustifyH("RIGHT")
  fs:SetWordWrap(false)
  fs:Hide()
  return fs
end

-- fs, icon, iconSize -> the count's string in the count's font for that
-- icon (the number font's face, RV.CountGeometry's size, outlined, white)
-- and placed by the rule: its digits' right edge where the rule says, for
-- one digit, two or three alike, never centred in a box a longer number
-- once made. Its text is kept. -> whether the font's room was measured
-- (false: placed by its box, to be placed again; RV.IconRule.EnsureCount).
function RV.IconRule.StyleCount(fs, icon, iconSize)
  local size, x, y = RV.CountGeometry(iconSize)
  local object = Th().FontObject("numberSmall")
  local path = object and object:GetFont() or nil
  if type(path) ~= "string" or path == "" then path = STANDARD_TEXT_FONT end
  local text = fs:GetText()
  fs:SetFont(path, size, "OUTLINE")
  fs:SetTextColor(1, 1, 1, 1)
  fs:SetJustifyH("RIGHT")
  local pad = RV.IconRule.CountPad(fs, path, size)
  fs:SetText(text)
  fs:ClearAllPoints()
  fs:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", x + (pad or 0), y)
  return pad ~= nil
end

-- fs, icon, iconSize -> RV.IconRule.StyleCount when the icon's size is not
-- the one the count was last placed for, or its font's room was not
-- measured yet; one compare otherwise, so a bind or a paint can call it
-- every time.
function RV.IconRule.EnsureCount(fs, icon, iconSize)
  if fs.__pbCountSize == iconSize then return end
  fs.__pbCountSize = RV.IconRule.StyleCount(fs, icon, iconSize) and iconSize or nil
end

-- The stack edge's three layers, outside in: the black key, the grey ring
-- (every other ring's grey, flattened over the fill so it holds at any
-- opacity), the card's own dark face.
RV.STACK_KEY, RV.STACK_RING, RV.STACK_FACE = 0, 0.5, 0.15

-------------------------------------------------------------
-- The mail icon's edge
--
-- A line one screen pixel thick round the inside of a mail's icon, in a
-- neutral dark grey, so the icon's edge reads against the row and against
-- the second card behind it, whatever the art: lighter than black art and
-- the dark rows, darker than bright art and Light mode's paper. It is the
-- line EllesmereUI's bags draw inside an item slot (one pixel, 0.25 grey:
-- RV.IconRule.EDGE). Inside the icon's own rect, so the icon keeps its
-- size and every column stands where it did; over the art and under the
-- quality mark and the count, which stand on the frame above the row.
--
-- On every mail row's icon (the Mail tab, History, Mail Memory) wherever
-- the row's arrangement shows the icon: an item's, and the letter, scroll,
-- page, crate or coin a mail with no item wears in its place, so every
-- icon down a list has the same edge. Not on Mail Memory's character
-- crests, which are not a mail's, and not where a remembered letter kept
-- no icon at all. Four strips made once per row, anchored to the icon's
-- sides, so they follow its size and place with no work per bind; their
-- thickness is set again only when the scale the row draws at changes
-- (Theme.OnePixel), one compare per bind.
-------------------------------------------------------------

-- row, on -> the edge round the row's icon shown or hidden; made on first
-- use.
function RV.IconRule.PaintEdge(row, on)
  local edge = row.ItemEdge
  if not on then
    if edge and edge.on then
      edge.on = false
      for i = 1, 4 do edge[i]:Hide() end
    end
    return
  end
  local icon = row.Icon
  if not edge then
    edge = { on = false }
    local shade = RV.IconRule.EDGE
    for i = 1, 4 do
      local strip = row:CreateTexture(nil, "ARTWORK", nil, 7)
      strip:SetColorTexture(shade, shade, shade, 1)
      strip:Hide()
      edge[i] = strip
    end
    -- Top, bottom, left, right: each along its side of the icon, inside it.
    edge[1]:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
    edge[1]:SetPoint("TOPRIGHT", icon, "TOPRIGHT", 0, 0)
    edge[2]:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", 0, 0)
    edge[2]:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
    edge[3]:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
    edge[3]:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", 0, 0)
    edge[4]:SetPoint("TOPRIGHT", icon, "TOPRIGHT", 0, 0)
    edge[4]:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
    row.ItemEdge = edge
  end
  local scale = row:GetEffectiveScale()
  if edge.scale ~= scale then
    edge.scale = scale
    local px = Th().OnePixel(row)
    edge[1]:SetHeight(px)
    edge[2]:SetHeight(px)
    edge[3]:SetWidth(px)
    edge[4]:SetWidth(px)
  end
  if not edge.on then
    edge.on = true
    for i = 1, 4 do edge[i]:Show() end
  end
end

function RV.CountOnIcon()
  local UI = ns.MailboxUI
  if not (UI and type(UI.GetOption) == "function") then return true end
  return UI.GetOption("iconCounts") and true or false
end

-- Whether a sold auction's mail with no items wears the icon of the item
-- that sold (RV.SoldIcon), or the gold coin (MailboxUI's soldItemIcon):
-- the one answer the Inbox, History, Mail Memory and the arrange mode's
-- samples all read, from the settings memo.
function RV.SoldShowsItem()
  local UI = ns.MailboxUI
  if not (UI and type(UI.GetOption) == "function") then return true end
  return UI.GetOption("soldItemIcon") and true or false
end

-- layout -> whether the rows it arranges write counts on their icons.
function RV.CountShown(layout)
  return RV.CountOnIcon() and (layout or RV.Layout()).shown.icon and true or false
end

-- n, layout -> whether the icon writes `n` whole, so a text beside it need
-- not say it again. A shortened count ("1.5k") is not the same number.
function RV.SaysCount(n, layout)
  n = tonumber(n) or 0
  return n > 1 and n < 1000 and RV.CountShown(layout)
end

-- n -> the count as the icon writes it, or nil for none: whole up to three
-- digits (what an 18-unit icon holds), then in thousands, "1k", "1.5k",
-- "12k". Each number's text is made once and kept, bounded as RV.marked is.
RV.counts, RV.countsN, RV.COUNTS_MAX = {}, 0, 256

function RV.CountText(n)
  n = tonumber(n)
  if not n or n <= 1 then return nil end
  local known = RV.counts
  local text = known[n]
  if text then return text end
  if RV.countsN >= RV.COUNTS_MAX then
    for key in pairs(known) do known[key] = nil end
    RV.countsN = 0
  end
  if n < 1000 then
    text = ("%d"):format(n)
  else
    local tenth = floor((n % 1000) / 100)
    if n >= 10000 or tenth == 0 then
      text = ("%dk"):format(floor(n / 1000))
    else
      text = ("%d.%dk"):format(floor(n / 1000), tenth)
    end
  end
  known[n] = text
  RV.countsN = RV.countsN + 1
  return text
end

-- row, count, items[, layout] -> the count of the item on the row's icon
-- and, for `items` of two or more, the stack edge behind it; or neither.
-- And the icon's own edge (RV.IconRule.PaintEdge) on a mail's icon with
-- art, whatever it holds: `items` is a number for every mail, nil for a
-- row that is not one (Mail Memory's character headings).
-- `layout` is the row's arrangement (nil: the mail rows'). `quality`,
-- `state`: the quality of the item the icon shows, and the row's state
-- for it (Theme.IconQuality: 0 as it is, 2 grayed); nil for an icon that
-- is not an item's. Its border stands where the icon's edge does.
function RV.PaintCount(row, count, items, layout, quality, state)
  local icon = row.Icon
  local iconShown = icon ~= nil and (layout or RV.Layout()).shown.icon and true or false
  local edged = iconShown and items ~= nil and icon:GetTexture() and true or false
  RV.IconRule.PaintEdge(row, edged)
  if icon then Th().IconQuality(row, icon, edged and quality or nil, state or 0) end
  local shown = iconShown and RV.CountOnIcon()
  local text = shown and RV.CountText(count) or nil
  local fs = row.IconCount
  if text then
    -- On the frame the quality mark stands on, over the mark (RV.IconOverlay).
    local holder = RV.IconOverlay(row)
    if not fs then
      fs = RV.IconRule.NewCount(holder)
      fs.__pbOn = false
      row.IconCount = fs
    end
    -- Sized and placed again only when the icon changes size (the row's
    -- mode), by the icons' one rule (RV.IconRule.EnsureCount): on the
    -- larger icon inside the art, clear of the second line's figures.
    RV.IconRule.EnsureCount(fs, icon, icon:GetWidth() or 18)
    if fs.__pbText ~= text then
      fs.__pbText = text
      fs:SetText(text)
    end
    if not fs.__pbOn then
      fs.__pbOn = true
      fs:Show()
    end
  elseif fs and fs.__pbOn then
    fs.__pbOn = false
    fs:Hide()
  end

  local stack = shown and (tonumber(items) or 0) >= 2
  local face = row.StackFace
  if stack then
    if not face then
      -- Under the icon (BORDER, below its ARTWORK), so only the edge that
      -- stands out past it shows. Anchored to the icon at both corners, so
      -- it follows the icon's size and place with no work per bind.
      local key = row:CreateTexture(nil, "BORDER", nil, 1)
      local ring = row:CreateTexture(nil, "BORDER", nil, 2)
      face = row:CreateTexture(nil, "BORDER", nil, 3)
      key:SetColorTexture(RV.STACK_KEY, RV.STACK_KEY, RV.STACK_KEY, 1)
      ring:SetColorTexture(RV.STACK_RING, RV.STACK_RING, RV.STACK_RING, 1)
      face:SetColorTexture(RV.STACK_FACE, RV.STACK_FACE, RV.STACK_FACE, 1)
      key:SetPoint("TOPLEFT", icon, "TOPLEFT", 1, 3)
      key:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 3, 1)
      ring:SetPoint("TOPLEFT", icon, "TOPLEFT", 2, 2)
      ring:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 2, 2)
      face:SetPoint("TOPLEFT", icon, "TOPLEFT", 3, 1)
      face:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, 3)
      row.StackKey, row.StackRing, row.StackFace = key, ring, face
      face.__pbOn = false
    end
    if not face.__pbOn then
      face.__pbOn = true
      row.StackKey:Show()
      row.StackRing:Show()
      face:Show()
    end
  elseif face and face.__pbOn then
    face.__pbOn = false
    row.StackKey:Hide()
    row.StackRing:Hide()
    face:Hide()
  end
end

-- row -> its count, stack edge and icon edge hidden, as a hidden icon's
-- are, until the row is next painted (the arrange mode's drag lifts the
-- icon out of it).
function RV.HideCount(row)
  RV.IconRule.PaintEdge(row, false)
  local fs, face = row.IconCount, row.StackFace
  if fs and fs.__pbOn then
    fs.__pbOn = false
    fs:Hide()
  end
  if face and face.__pbOn then
    face.__pbOn = false
    row.StackKey:Hide()
    row.StackRing:Hide()
    face:Hide()
  end
end

-- text, n -> the text without its trailing "(n)", where it ends in exactly
-- that count (an auction's subject, "Light's Potential (19)"); the text as
-- it was otherwise. Each shortened text is made once and kept (RV.dropped,
-- keyed by the text, which carries its count), so a bind makes nothing;
-- bounded as RV.marked is.
RV.dropped, RV.droppedN, RV.DROPPED_MAX = {}, 0, 256

function RV.DropCount(text, n)
  if type(text) ~= "string" then return text end
  local said = text:match("%((%d+)%)%s*$")
  if not said or tonumber(said) ~= tonumber(n) then return text end
  local known = RV.dropped
  local short = known[text]
  if short then return short end
  if RV.droppedN >= RV.DROPPED_MAX then
    for key in pairs(known) do known[key] = nil end
    RV.droppedN = 0
  end
  short = (text:gsub("%s*%(%d+%)%s*$", ""))
  known[text] = short
  RV.droppedN = RV.droppedN + 1
  return short
end

-- subject, quantity, drop -> the subject a mail row shows: an auction's
-- item name alone (Helpers.ShortSubject), its trailing count rewritten to
-- the `quantity` still attached (a stack partly taken must not keep saying
-- what it came with), and that count left out where `drop` (the icon writes
-- it, RV.DropCount). Made once per (subject, quantity, drop) and kept, so a
-- row bind makes no string; up to SUBJECTS_MAX of them, past which one is
-- made without being kept, and emptied only where a list's build starts
-- (RV.TrimCaches).
RV.subjects, RV.subjectsN, RV.SUBJECTS_MAX = {}, 0, 256

function RV.ShownSubject(subject, quantity, drop)
  local key = quantity * 2 + (drop and 1 or 0)
  local bySubject = RV.subjects[subject]
  local shown = bySubject and bySubject[key]
  if shown then return shown end
  shown = Helpers().ShortSubject(subject)
  if quantity > 0 then
    shown = (shown:gsub("%(%d+%)%s*$", "(" .. quantity .. ")"))
    if drop then shown = RV.DropCount(shown, quantity) end
  end
  if RV.subjectsN < RV.SUBJECTS_MAX then
    if not bySubject then
      bySubject = {}
      RV.subjects[subject] = bySubject
    end
    bySubject[key] = shown
    RV.subjectsN = RV.subjectsN + 1
  end
  return shown
end

-- subject, name -> whether an auction's subject names the item `name` (a
-- plain find). One rule for the row's tooltip, which then leaves the one
-- stack off its Holds line, and the row's own name (RV.HeldSubject).
function RV.SubjectNames(subject, name)
  return name ~= nil and subject:find(name, 1, true) ~= nil
end

-- The Pet Cage: a caged pet is named by its subject ("Brown Rabbit") and
-- held as the cage, so its subject is never a wrong one.
RV.PET_CAGE = 82800

-- name, quantity -> the item part of the subject an auction mail holding
-- `quantity` of `name` carries ("Dripping Spider Mandible (2)", the count
-- only past one), for RV.ShownSubject to treat as any subject. Made once per
-- (name, quantity) and kept, bounded and emptied as RV.subjects is.
RV.held, RV.heldN = {}, 0

function RV.ItemSubject(name, quantity)
  local byName = RV.held[name]
  local said = byName and byName[quantity]
  if said then return said end
  said = (quantity > 1) and (name .. " (" .. quantity .. ")") or name
  if RV.heldN < RV.SUBJECTS_MAX then
    if not byName then
      byName = {}
      RV.held[name] = byName
    end
    byName[quantity] = said
    RV.heldN = RV.heldN + 1
  end
  return said
end

-- subject, kind, name, itemID, quantity -> what an auction mail is shown
-- under when the one kind of item it holds (`name`, from the attachment
-- scan: RV.LIVE.Attachments) is not the item its subject names -- the
-- server's subject can name another item than the one in the mail. Nil
-- for every other mail, and where the client has no name for the item yet
-- (the next refresh, once it has one, says it). The mail itself keeps its
-- subject: its kind, fingerprint, search, History and Mail Memory read that.
-- An auction mail whose subject never arrived ("auction": MailService's
-- Mail.SubjectPending) has no subject to name anything, so it is always
-- shown under the item, a caged pet's as its cage.
function RV.HeldSubject(subject, kind, name, itemID, quantity)
  if type(name) ~= "string" or name == "" or type(subject) ~= "string" then return nil end
  if kind == "auction" then return RV.ItemSubject(name, quantity) end
  if not AUCTION_OUTCOME[kind] then return nil end
  if itemID == RV.PET_CAGE or RV.SubjectNames(subject, name) then return nil end
  return RV.ItemSubject(name, quantity)
end

-- index, subject, name, itemID, quantity -> what the auction house's mail
-- whose subject is the game's placeholder (Mail.SubjectPending: "Retrieving
-- data", never filled in) is shown under in its subject's place: the one
-- kind of item it holds (`name` and the rest as RV.HeldSubject has them),
-- else the item its invoice names, else nil, and the game's subject stands
-- (money alone with no invoice). The row, its tooltip's title and the
-- reading view's title say it; Mail Memory and History save it (RV.PendingShown).
function RV.PendingSubject(index, subject, name, itemID, quantity)
  local held = name and RV.HeldSubject(subject, "auction", name, itemID, quantity)
  if held then return held end
  if type(GetInboxInvoiceInfo) ~= "function" then return nil end
  local _, itemName = GetInboxInvoiceInfo(index)
  if type(itemName) == "string" and itemName ~= "" then return itemName end
  return nil
end

-- index -> RV.PendingSubject from the inbox alone, for the callers that have
-- not scanned the mail's attachments: the row's tooltip, Mail Memory's
-- capture and History (CT.RowRules.PendingShown). Only asked of a mail
-- Mail.SubjectPending names.
function RV.PendingShown(index)
  local _, _, _, subject, _, _, _, itemCount = GetInboxHeaderInfo(index)
  local _, quantity, _, _, _, name, itemID = RV.LIVE.Attachments(index, itemCount)
  return RV.PendingSubject(index, subject, name, itemID, quantity)
end

-- text, mark -> the text with the mark after the item's name and before a
-- trailing "(20)" count, where a chat link draws it. Each marked subject is
-- made once and kept (RV.marked, a table per mark keyed by the text), so a
-- row bind makes nothing: the replacement the pattern needs was a new string
-- every call. A list shows a few dozen marked subjects; past RV.MARKED_MAX
-- every one is dropped and the table fills again, so it stays bounded
-- whatever mail comes through.
RV.marked, RV.markedN, RV.MARKED_MAX = {}, 0, 256

function RV.WithMark(text, mark)
  if not mark or type(text) ~= "string" then return text end
  local byMark = RV.marked[mark]
  local marked = byMark and byMark[text]
  if marked then return marked end
  if RV.markedN >= RV.MARKED_MAX then
    for key in pairs(RV.marked) do RV.marked[key] = nil end
    RV.markedN, byMark = 0, nil
  end
  if not byMark then
    byMark = {}
    RV.marked[mark] = byMark
  end
  local safe = mark:gsub("%%", "%%%%")
  local n
  marked, n = text:gsub("%s*(%(%d+%))%s*$", " " .. safe .. " %1", 1)
  if n == 0 then marked = text .. " " .. mark end
  byMark[text] = marked
  RV.markedN = RV.markedN + 1
  return marked
end

-- "After the name": the mark always shows whole. A subject that carries it
-- and fits is drawn as it is, one string, as the item's link has it. One
-- that does not fit is drawn in two: the name, shortened with the ellipsis,
-- and after it, on a string of the row's own (row.QualityTail, made on
-- first use), the mark and whatever followed it (a "(20)" count, History's
-- "x5  +2") in full. Only the row that needs it changes; no room is kept on
-- a row whose item has no mark, or on one that fits.
--
-- text -> { name, tail } where the text carries a quality mark after a
-- name, or false. Found once per marked text and kept (RV.cuts), bounded as
-- RV.marked is; only texts with an atlas in them are ever looked up.
RV.cuts, RV.cutsN, RV.CUT_MAX = {}, 0, 256

function RV.Cut(text)
  local cuts = RV.cuts
  local cut = cuts[text]
  if cut ~= nil then return cut end
  if RV.cutsN >= RV.CUT_MAX then
    for key in pairs(cuts) do cuts[key] = nil end
    RV.cutsN = 0
  end
  local at = text:find("|A:Professions%-[^|]*|a") or text:find("|A:[^|]*[Qq]uality[^|]*|a")
  cut = false
  -- A whole link or a coloured text (a Mail Memory row can name its item
  -- by its link) is not cut: one half would carry an escape the other
  -- closes. It is drawn as before.
  if at and at > 1 and not text:find("|H", 1, true) and not text:find("|c", 1, true) then
    local name = text:sub(1, at - 1):match("^(.-)%s*$")
    if name ~= "" then cut = { name = name, tail = text:sub(#name + 1) } end
  end
  cuts[text] = cut
  RV.cutsN = RV.cutsN + 1
  return cut
end

-- row -> its tail string hidden, if it has one showing.
function RV.HideTail(row)
  local tail = row.QualityTail
  if tail and tail.__pbOn then
    tail.__pbOn = false
    tail:Hide()
  end
end

-- row, fs, tailText[, parent] -> the row's tail string, made on `parent`
-- the first time, in the subject's own look (whatever a skin or the row's
-- state gave it) and saying `tailText`; and its width. It wears the
-- subject's font object, so its face, size, outline and shadow are the
-- name's in every look and Text outline and follow the object when it is
-- dressed again: a shadow only renders when a font object carries it, and
-- one set on the string itself may not. Only a subject that wears no object
-- as it is (a font of its own) is copied, as it was.
function RV.Tail(row, fs, tailText, parent)
  local tail = row.QualityTail
  if not tail then
    tail = (parent or row):CreateFontString(nil, "ARTWORK")
    tail:SetWordWrap(false)
    tail:SetJustifyH("LEFT")
    tail.__pbOn = false
    tail:Hide()
    row.QualityTail = tail
  end
  local object = fs.GetFontObject and fs:GetFontObject()
  local path, size, flags = fs:GetFont()
  if object then
    local p2, s2, f2 = object:GetFont()
    if p2 ~= path or s2 ~= size or (f2 or "") ~= (flags or "") then object = nil end
  end
  if object then
    if tail.__pbObject ~= object or tail:GetFontObject() ~= object then
      tail:SetFontObject(object)
      tail.__pbObject, tail.__pbPath = object, nil
    end
  else
    tail.__pbObject = nil
    if path and (tail.__pbPath ~= path or tail.__pbSize ~= size or tail.__pbFlags ~= flags) then
      tail:SetFont(path, size, flags or "")
      tail.__pbPath, tail.__pbSize, tail.__pbFlags = path, size, flags
    end
    if fs.GetShadowOffset and tail.SetShadowOffset then
      tail:SetShadowOffset(fs:GetShadowOffset())
      tail:SetShadowColor(fs:GetShadowColor())
    end
  end
  tail:SetTextColor(fs:GetTextColor())
  if tail:GetText() ~= tailText then tail:SetText(tailText) end
  return tail, Th().TextWidth(tail)
end

-- row, fs, width, text[, parent] -> fits `text` into the row's subject
-- string `fs` as Theme.FitText does, the string its own tooltip owner, and
-- answers whether it was cut -- with the rule above for a mark after the
-- name. A row drawn in two remembers it for its text and width, and binding
-- it again goes straight to the two strings, each fitted as it was, unless
-- the tail no longer measures what it did (a re-font, a new scale): then
-- the whole text is tried again. A row that fits costs one fit, as before.
function RV.FitSubject(row, fs, width, text, parent)
  local T = Th()
  local cut = RV.MarkOnName() and type(text) == "string" and text:find("|A:", 1, true)
    and RV.Cut(text) or nil
  if not cut then
    RV.HideTail(row)
    return T.FitText(fs, width, text, fs)
  end
  local tail, tailW
  if row.__pbCutText == text and row.__pbCutW == width then
    tail, tailW = RV.Tail(row, fs, cut.tail, parent)
    if tailW ~= row.__pbCutTail then tail = nil end
  end
  if not tail then
    row.__pbCutText = nil
    if not T.FitText(fs, width, text, fs) then
      RV.HideTail(row)
      return false
    end
    tail, tailW = RV.Tail(row, fs, cut.tail, parent)
    row.__pbCutText, row.__pbCutW, row.__pbCutTail = text, width, tailW
  end
  local room = max(width - tailW, 1)
  local short = T.FitText(fs, room, cut.name, nil)
  fs.__pbOverflowText = short and text or nil
  tail:ClearAllPoints()
  tail:SetPoint("LEFT", fs, "LEFT", min(T.TextWidth(fs), room), 0)
  tail.__pbOn = true
  tail:Show()
  return true
end

-- The category vocabulary is the domain's; the order is presentation. "all"
-- leads and spans the full width -- deliberate hierarchy, not an accident.
-- "alts" -- mail from the player's own characters -- takes the sixth cell of
-- the two rows of three, which stood empty.
local CATEGORY_ORDER = { "all", "bought", "sold", "canceled", "expired", "other", "alts" }
local GRID_COLUMNS = 3

-- The window's persisted minimum is 520 wide; the shell's content inset takes
-- ~20 of it. Used only as the fallback when a container's anchored width still
-- reads zero -- during the very first layout pass, before the window has been
-- sized. Laying out against this is what stops the grid visibly jumping into
-- place a frame after the window opens.
local FALLBACK_PANEL_WIDTH = 500

-- Mail row geometry. The stride is what the virtualiser divides by, so it is
-- the row plus its separating gap and nothing else.
--
-- Two sets of sizes, one per layout: the standard two-line row, and the compact
-- single-line row the `compactRows` option asks for. Everything here is a SIZE
-- and never a position -- ApplyRowMode is the only place that decides which set
-- a row is wearing, and RowMetrics is the only place that decides how tall it
-- makes the row.
local ROW_GAP = 2
local ROW_INDICATOR = 8
local ROW_ICON = 28
local ROW_ICON_COMPACT = 18
local ROW_DELETE = 20
local ROW_DELETE_COMPACT = 16
-- The stuck marker: a warning triangle standing in the read mark's place
-- (RV.PaintDot), one size in both row layouts, as the dot is. Small on
-- purpose: it appears on the handful of rows the server refused and must
-- read as an annotation on the row, not as a control; centred on the dot,
-- it keeps clear of the lane lines either side of the dot's column.
local ROW_WARNING = 11

-- The compact row's height, and NOT a fraction of Theme.Metrics.rowHeight: this
-- is the height at which one line of the small font sits centred beside an 18px
-- icon, and a fraction of a metric someone later retunes would quietly stop
-- being that. It is a hair under 60% of the standard 44.
local COMPACT_ROW_HEIGHT = 26

-- The most of a compact row's text area its right-hand columns may claim. The
-- sender and the subject are what a mailbox is scanned by; the gold, the slots
-- and the expiry annotate them, and an annotation may not crowd out the thing
-- it annotates.
local COMPACT_META_SHARE = 0.45

-- The standard row's meta line separator.
local ROW_META_JOIN = "  |  "

-- A row says how long a mail has left only when that is short: "30d" on
-- every row of a full inbox was the one figure nobody read, and the one
-- that mattered -- a mail about to go -- looked like all the others.
local EXPIRY_SOON_DAYS = 3

-- Category grid: the full-width primary, then two rows of three.
-- The primary matches the Send tab's Send button exactly: the two tabs'
-- bottom-most control is the same control in both, and reads as such.
local GRID_PRIMARY_HEIGHT = 28
local GRID_BUTTON_HEIGHT  = 26

-- The sender column of a mail row: as wide as the widest auction outcome in the
-- player's own language ("AH Expired" in English), MEASURED rather than tuned,
-- so every subject starts on the same line down the list. A name longer than
-- that is cut and the row's tooltip carries it whole. The floor and ceiling are
-- for a locale whose four labels are unusually short or long.
local SENDER_MIN, SENDER_MAX = 48, 140

-- The addon's own white tile: a UI pack's loose-file overrides can replace
-- art at Blizzard paths, and a structural fill must survive that (see
-- Lib/UI/Theme.lua). Glyph art like the empty-slot backpack stays native on
-- purpose -- it SHOULD follow whatever the player's base UI looks like.
local WHITE = "Interface\\AddOns\\Postbox\\Media\\white8x8.tga"
local EMPTY_SLOT_ART = "Interface\\PaperDoll\\UI-Backpack-EmptySlot"

-- Art, in preference order, PROBED and never assumed -- SetAtlas with a name the
-- client does not have does not error, it clears the texture, which would leave
-- a silent hole exactly where a control or a warning should be. Same probe
-- Core/RecipientManager.lua uses for the favourite star.
--
-- Each family falls back to a bare character in the same tone: a glyph that
-- renders on every client, in every locale, and needs no artwork at all.
--
-- The delete control used to be Interface\Buttons\UI-GroupLoot-Pass-Up drawn at
-- the control's full size. That file is a group-loot BUTTON, not a glyph: its
-- art fills its own square edge to edge, so at 20px it read as a solid red tile
-- rather than as a small X -- and it was the only red object on an otherwise
-- neutral row. A close/remove atlas is a glyph on transparency, which is what
-- this control wanted all along.
local DELETE_ATLASES = { "uitools-icon-close", "transmog-icon-remove", "common-icon-redx" }
local DELETE_GLYPH = "\195\151"   -- U+00D7 MULTIPLICATION SIGN
-- The refusal marker's candidates are Theme.AtlasSets.warning, NOT a list of
-- this file's own: the mailbox memory draws the same marker, and a copy here
-- would let the two screens land on different art on a client that has only the
-- second choice. Delete is this screen's alone and stays local.
local WARNING_GLYPH = "!"

-- The glyph is inset inside the control on every side. THE CONTROL IS THE HIT
-- AREA and the glyph is what the hit area contains: shrinking the art is what
-- turns a tile into a mark, and doing it by shrinking the BUTTON would have made
-- a 20px target into a 14px one.
local DELETE_GLYPH_INSET = 3

local function Clear(t)
  for i = #t, 1, -1 do t[i] = nil end
end

-- candidates -> the first name this client actually has, or nil. Theme's, and
-- memoised per NAME there, so a family shared with another screen is probed once
-- for the session and both screens land on the same art. Reached through Th()
-- like every other theme call in this file, so nothing here depends on load
-- order.
local function ProbeAtlas(candidates)
  return Th().FirstAtlas(candidates)
end

-------------------------------------------------------------
-- Talking to the shell
--
-- The screen never reaches into the window's internals. It asks the shell to
-- render a status line and, failing that, writes the one named field the skin
-- contract already guarantees exists. It publishes its own run state instead of
-- parking it on the shell's shared table, which is what used to couple the two
-- in both directions.
-------------------------------------------------------------

-- The shell layers the status line: an activity is transient and belongs to a
-- run in progress, an outcome is sticky and is what the run ended up doing.
-- Keeping them apart is what stops an unrelated inbox update overwriting
-- "Incomplete: 3 left" a fraction of a second after it appears. `tone` is a
-- palette token.
local function WriteStatus(setter, text, tone)
  local UI = ns.MailboxUI
  if not UI then return end
  if type(UI[setter]) == "function" then
    UI[setter](text, tone)
    return
  end
  -- No layered status on this shell: write the one named field the skin
  -- contract guarantees, and let it take the text over.
  local label = UI._frame and UI._frame.Status
  if label and type(label.SetText) == "function" then label:SetText(text) end
end

local function StatusActivity(text, tone)
  WriteStatus("SetStatusActivity", text, tone)
end

local function StatusOutcome(text, tone)
  WriteStatus("SetStatusOutcome", text, tone)
end

-- The shell's idle line reports stuck mail and nothing else, and a take the
-- server refused may change nothing in the inbox at all -- so there is no
-- MAIL_INBOX_UPDATE to recompute it on. The two single-mail paths therefore say
-- so directly. A run does not: its outcome owns the status line for the rest of
-- the visit, and it asks the domain for an inbox refresh when it ends.
--
-- This is not new event traffic. It is the same recomputation the shell already
-- runs on every inbox update, asked for at the one moment its answer changed.
local function RefreshIdleSummary()
  local UI = ns.MailboxUI
  if UI and type(UI.UpdateStatusSummary) == "function" then UI.UpdateStatusSummary() end
end

-- The mailbox interaction. ns.MailService owns the question -- it is the module
-- that gates every command on the answer, and a second copy here could disagree
-- with the one that actually decides. This is the same "open unless both the
-- client and the shell say closed" rule, reached through the service.
local function MailboxOpen()
  local service = Mail()
  if service and type(service.IsMailboxOpen) == "function" then
    return service.IsMailboxOpen() and true or false
  end
  local UI = ns.MailboxUI
  if UI and type(UI.IsMailboxOpen) == "function" then return UI.IsMailboxOpen() end
  if UI and UI._state then return UI._state.mailboxOpen == true end
  return true
end

-- "The mailbox closed" is the one outcome that used to be swallowed everywhere
-- it could occur: the service returns "closed", the caller returned, and the
-- button appeared to do nothing at all. Every path that can end that way now
-- says so on the status line, which also means a client that reported "closed"
-- wrongly would be visibly wrong instead of silently broken.
local function StatusMailboxClosed()
  StatusOutcome(L()["STATUS_STOPPED"], "warning")
end

-- The client's own word for "delete", already localised for every locale it
-- ships. The addon key is a fallback for a client that somehow lacks it.
local function DeleteLabel()
  if type(DELETE) == "string" and DELETE ~= "" then return DELETE end
  return L()["BTN_DELETE_ALL_DONE"]
end

local function ShowTabCounts()
  local UI = ns.MailboxUI
  -- Default on when the option plumbing has not loaded yet.
  if not UI or type(UI.GetOption) ~= "function" then return true end
  -- The preview window (MailboxUI, 5c) has no inbox to count: only Test
  -- mail's samples, while they are listed (CT.InboxCounts).
  if UI._state and UI._state.preview then
    local frame = UI._frame
    local panel = frame and frame.Tabs and frame.Tabs.collect
    return panel ~= nil and panel._preview == true
  end
  -- Counts always show: the switch that hid them is retired, and a value
  -- saved for it is not read.
  return true
end

-- The third segment. Collect and Done are the two halves of the inbox and
-- always exist; All is their union, which some players read as one screen
-- too many. Default on -- it is what the screen has always offered.
-- The stuck filter: the title bar's "Stuck: N", clicked, narrows the inbox
-- to the mails the server refused. Off by itself when nothing is stuck.
local function StuckOnly(panel)
  return panel and panel._stuckOnly == true
end

-- The category sweeps under the full-width Collect button: the six built in
-- and a character group's own, all or none. Default on, for the same reason
-- as the All segment; off gives the list their rows.
local function ShowCategoryButtons()
  local UI = ns.MailboxUI
  if not UI or type(UI.GetOption) ~= "function" then return true end
  return UI.GetOption("showCategoryButtons") and true or false
end

-- The totals band under the list: default on, as the option is. Off, the
-- stack under the list has no band (RV.StackBlocks) and the floor none
-- either (CT.MinPanelHeight).
function RV.ShowTotals()
  local UI = ns.MailboxUI
  if not UI or type(UI.GetOption) ~= "function" then return true end
  return UI.GetOption("showTotals") and true or false
end

-- Default OFF when the option plumbing has not loaded yet: a plain click that
-- collects is the mapping every other part of this screen was written around,
-- and the destructive-looking surprise is the other way round.
local function PreviewOnClick()
  local UI = ns.MailboxUI
  if not UI or type(UI.GetOption) ~= "function" then return false end
  return UI.GetOption("previewOnClick") and true or false
end

-- Default ON when the option plumbing has not loaded yet, as the option is.
local function CompactRows()
  local UI = ns.MailboxUI
  if not UI or type(UI.GetOption) ~= "function" then return true end
  return UI.GetOption("compactRows") and true or false
end

-- THE answer to "how tall is a mail row", and the only one.
--
-- The row builder, the binder's column widths, the virtualiser's visible-count
-- and offset maths, the scroll child's height and the option toggle's
-- scroll-position preservation all take the mode, the height and the stride
-- from here in one call. A second copy of that arithmetic anywhere would be a
-- copy that can disagree by a pixel or two -- which is invisible at the top of
-- the list and, a screenful down, is rows creeping out of the viewport the
-- scroller thinks it filled.
local function RowMetrics()
  local compact = CompactRows()
  local height = compact and COMPACT_ROW_HEIGHT or Th().Metrics.rowHeight
  return compact, height, height + ROW_GAP
end

-------------------------------------------------------------
-- The screen's floor
--
-- A mailbox that can only show two rows is a peephole, not a list: every answer
-- to "what is in here" costs a scroll, and the scroll bar is taller than the
-- thing it scrolls. So the list claims a minimum of its own, the shell adds the
-- fixed furniture and the window's own chrome to it (Core/MailboxUI.lua's
-- MinWindowHeight takes the taller of this and the compose screen's demand), and
-- the window cannot be dragged -- or restored from saved variables -- below it.
--
-- The minimum is WHOLE ROWS OF THE ROW SIZE ON SCREEN: five compact rows, or
-- three larger ones -- the same judgement in the two densities, enough rows
-- that scrolling continues something rather than being the only way to see
-- anything. (It was once one number for both layouts; whole rows in every
-- combination won, 1.37.) The two land two pixels apart with today's heights
-- (138 and 136), so a window standing on its floor moves by that much when
-- the row size is switched -- Core/MailboxUI.lua's FollowFloor carries it.
local COMPACT_MIN_ROWS  = 5
local STANDARD_MIN_ROWS = 3

-- N rows occupy N heights AND the N-1 gaps between them -- the same arithmetic
-- the virtualiser positions them with. N * height alone leaves the last row
-- clipped by exactly the gaps it forgot, which is the difference between five
-- rows fitting and four rows plus a sliver.
local function RowsHeight(rows, height)
  return rows * height + (rows - 1) * ROW_GAP
end

-- The same arithmetic for a list's content: n rows at this pitch are n rows
-- and the n-1 gaps between them. The list used to be n pitches tall, a
-- trailing gap after the last row that nothing needed -- and a list that
-- exactly filled its floor then scrolled by those two pixels, bar and all.
function RV.ListHeight(n, stride)
  if n <= 0 then return 0 end
  return n * stride - ROW_GAP
end

-- The scroll ends where that height ends. The client measures a scroll child
-- by everything drawn in it, and a row's quality mark reaches past the row's
-- foot: on the list's last row it reached past the list's, and the list
-- scrolled that much further (six pixels at compact size), leaving air under
-- the last row -- and a list that exactly fits showed a scroll bar. So after
-- the template has written the client's range into the bar, the range is
-- held to the scroll child's own height less the view, rounded down as the
-- template rounds the client's. It only ever lowers it. Hooked on
-- OnScrollRangeChanged of the Mail tab's list and of Mail Memory's (through
-- CT.RowRules), whose rows carry the same mark.
function RV.HoldRange(scroll)
  local child = scroll and scroll:GetScrollChild()
  local bar = scroll and scroll.ScrollBar
  if not (bar and child) then return end
  local most = max(0, floor((child:GetHeight() or 0) - (scroll:GetHeight() or 0)))
  local low, high = bar:GetMinMaxValues()
  if (high or 0) > most then bar:SetMinMaxValues(low or 0, most) end
  if (scroll:GetVerticalScroll() or 0) > most then scroll:SetVerticalScroll(most) end
end


-- THE PANEL'S FLOOR. Frozen: Core/MailboxUI.lua adds the window's chrome to this
-- and makes the sum the window's minimum height.
--
-- The list is this screen's one elastic band -- it is anchored between the view
-- toggle and the totals banner, so every pixel a taller window adds lands there
-- -- and everything else is fixed. Each term below is read from the token
-- CT.Build anchors that band with, never restated as a number, so moving a band
-- moves the floor with it:
--
--   panel top
--     inset             the panel's own top margin
--   view toggle         segmentHeight (the C.O.D. hint shares this row, so it
--     gap               adds nothing to the height)
--   list container      tightGap, the scroll viewport, tightGap
--     gap
--   totals banner       controlHeight, while the option shows it (RV.ShowTotals)
--     gap
--   footer              the category grid: one full-width primary over the rows
--     inset             of three its sweeps fill (two, as the grid comes), or
--                       the primary alone when the option hides them or the
--                       player hid them all. The Done view swaps in a single delete button
--                       and is therefore SHORTER, so sizing for the grid is what
--                       makes the guarantee hold in both views. The floor
--                       follows the option, the row mode AND the other tab's
--                       need -- see the function for how the last is met.
-- `atLeast` is the OTHER tab's need for the same window. The window's floor
-- is the taller of the two, and when the compose screen's is the taller the
-- list would get whatever was left over -- some number of rows and part of
-- one. So this answers with the smallest WHOLE-ROW height that is at least
-- both: its own floor, and enough whole rows of the current pitch to clear
-- the other tab's. The floor is therefore whole rows in every combination
-- of row mode and category buttons, and Core/MailboxUI.lua moves a window
-- standing on it whenever it moves.
function CT.MinPanelHeight(atLeast)
  local M = Th().Metrics
  -- The footer as the option has it: with the rows the sweeps it shows fill,
  -- or the primary alone.
  local footer = GRID_PRIMARY_HEIGHT
  if ShowCategoryButtons() then
    footer = footer + RV.FloorGridRows() * (M.gap + GRID_BUTTON_HEIGHT)
  end
  local band = RV.ShowTotals() and (M.controlHeight + M.gap) or 0
  local fixed = M.inset
              + M.segmentHeight + M.gap
              + 2 * M.tightGap + M.gap
              + band
              + footer
              + M.inset

  local compact, height, stride = RowMetrics()
  local rows = compact and COMPACT_MIN_ROWS or STANDARD_MIN_ROWS
  local need = tonumber(atLeast) or 0
  if need > fixed + RowsHeight(rows, height) then
    -- Whole rows over the other tab's need: the list height that clears it,
    -- rounded up to the pitch.
    rows = max(rows, ceil((need - fixed + ROW_GAP) / stride))
  end
  return ceil(fixed + RowsHeight(rows, height))
end

-- Frozen: Core/MailboxUI.lua puts the window's ceiling on these steps above
-- the floor. The drag and a restored height are free between the two (1.37:
-- a drag that stepped a row at a time did not do what the hand asked), so a
-- window may show part of a row; the list's foot holds the island and Done
-- mail all the same (RV.BarAt). One row's pitch in the current row mode.
function CT.RowStride()
  local _, _, stride = RowMetrics()
  return stride
end

-- For /postbox debug: the floor's arithmetic, so "half a row" arrives with
-- the numbers that decided the window's smallest height.
function CT.Diagnose()
  local compact, height, stride = RowMetrics()
  local text = string.format("compact %s | row %d pitch %d | buttons %s | list floor %d",
    tostring(compact), height, stride, tostring(ShowCategoryButtons()), CT.MinPanelHeight())
  -- What Blizzard's questions about gold from a stranger did this session,
  -- where one came (MailService, "Gold from a stranger").
  local report = Mail().StrangerReport and Mail().StrangerReport()
  if report then text = text .. " | stranger gold: " .. report end
  return text
end

-------------------------------------------------------------
-- The inbox counts
--
-- THE numbers for "how much is there still to collect", and the only ones. All
-- three segment captions carry them, so they may never be able to disagree with
-- each other or with the list under them -- which they can only be guaranteed
-- not to if there is one walk of the inbox behind all of them, not three walks
-- that happen to use the same rule today. The shell's status line states no
-- count at all now, precisely because the segments already do.
--
-- So the list refresh, which has to reach a verdict on every mail anyway to
-- filter the list, RECORDS what it found here, and everything else READS. The
-- walk below exists for the two moments when nobody has recorded anything: the
-- option toggle (Core/MailboxUI.lua's RefreshCollectTabCounts, with no refresh
-- in flight to borrow from) and an inbox that changed while the collect panel
-- was hidden -- a hidden panel skips its refresh entirely, so the shell
-- invalidates on MAIL_INBOX_UPDATE and the next read pays for one walk.
--
-- The walk is not free: Mail().IsReadPersistent scans all sixteen attachment
-- slots of a mail its header calls empty. That is exactly why the recorded
-- answer is preferred and why there is no second counter anywhere.
-------------------------------------------------------------

local counts = { toCollect = 0, done = 0, total = 0, server = 0, gone = 0, known = false }

-- `total` is what the client lists; `server` what the mailbox holds, which is
-- more once it passes what the client will list at a time. `gone` of those are
-- on their way out (RV.Leaving), and neither number counts them: the next
-- update will not list them either.
local function RecordCounts(toCollect, done, total, server, gone)
  gone = tonumber(gone) or 0
  counts.toCollect = toCollect
  counts.done = done
  counts.total = total - gone
  counts.server = math.max((tonumber(server) or total) - gone, total - gone)
  counts.gone = gone
  counts.known = true
end

local function WalkCounts()
  local total, server = 0, 0
  if type(GetInboxNumItems) == "function" then total, server = Mail().InboxNumItems() end
  total = tonumber(total) or 0
  local done, gone = 0, 0
  for index = 1, total do
    if RV.Leaving(index) then
      gone = gone + 1
    elseif Mail().IsReadPersistent(index) then
      done = done + 1
    end
  end
  RecordCounts(total - done - gone, done, total, server, gone)
end

-- -> toCollect, done, total (listed), server (in the mailbox). While Test
-- mail lists its samples in the inbox's place, the samples' (RV.PreviewList
-- records them as `counts.pv`; CT.SetSamples lets them go): what is on
-- screen is what is counted. Nothing that collects reads these.
function CT.InboxCounts()
  local pv = counts.pv
  if pv then return pv.toCollect, pv.done, pv.total, pv.total end
  if not counts.known then WalkCounts() end
  return counts.toCollect, counts.done, counts.total, counts.server
end

-- Whether anything is still to collect: CT.InboxCounts' first answer above
-- 0, for the Mail tab's caption, which asks nothing more. Counted already,
-- that count says; otherwise the box is read from the top only as far as
-- the first mail to collect, by the walk's own rule (neither on its way out
-- nor finished), and nothing is recorded: the next refresh, or the next to
-- ask for the counts, walks them as ever. That is the caption's whole cost
-- on each inbox update a refresh does not answer in its frame, during a run
-- three a take: a hundred mails read for one dot.
-- The walk's one side effect is kept as it was: RV.Leaving, at the first
-- mail it finds on its way out, asks for the one wake (RV.WakeAt) unless
-- one is waiting, so past the first mail to collect the box is still read
-- for that until a wake is waiting.
function CT.AnyToCollect()
  local pv = counts.pv
  if pv then return (tonumber(pv.toCollect) or 0) > 0 end
  if counts.known then return counts.toCollect > 0 end
  local total = 0
  if type(GetInboxNumItems) == "function" then total = GetInboxNumItems() end
  total = tonumber(total) or 0
  local found = false
  for index = 1, total do
    if found and RV.waking then return true end
    if not RV.Leaving(index) and not found and not Mail().IsReadPersistent(index) then found = true end
  end
  return found
end

-- The inbox changed and no refresh has looked at it yet. Frozen: Core/MailboxUI.lua
-- calls this from MAIL_INBOX_UPDATE and when a mail session ends.
function CT.InvalidateCounts()
  counts.known = false
end

-------------------------------------------------------------
-- Refresh coalescing
--
-- A run refreshes the list once per mail. Rebuilding the list on each of those
-- inside the same frame is wasted work, and refreshing a panel nobody is
-- looking at is entirely wasted. Both collapse into one dirty flag: mark, drain
-- on the next frame, and skip while hidden -- the panel's OnShow drains it.
--
-- Published, because the shell needs it too: MAIL_INBOX_UPDATE is the burstiest
-- source of all (the initial inbox load, every body fetch, every CheckInbox) and
-- it used to reach RefreshMailList synchronously, which is several complete
-- rebuilds inside a handful of frames for one user-visible change. Every
-- event-driven refresh goes through here; only opening the window rebuilds
-- synchronously, because there the list has to exist in the frame the window
-- appears in.
-------------------------------------------------------------

-- What lets a collect run leave a row it already drew as it is (BindRow, "the
-- skip"): `gen`, a mark every row bound in full keeps, moved by anything that
-- may change what a row shows other than the run's own takes -- every refresh
-- asked for but the run's, every refresh, rebind or pass made directly, and
-- the look, the settings or the list's measures moving under the list
-- (RV.SkipWorld). A row whose mark is not the current one is bound in full.
RV.SKIP = { gen = 0 }

-- The frame probe's count of why a run's pass bound a row in full
-- (Postbox.lua, "The frame probe"): RV.SKIP.why is its table for the length
-- of a probed run and nil at any other time, when each of these is one
-- comparison. `key`: a word, or the slot of RV.SkipWorld's input that moved.
function RV.Why(key)
  local why = RV.SKIP.why
  if why then why[key] = (why[key] or 0) + 1 end
end

function CT.SkipWhy(why) RV.SKIP.why = why end

-- A refresh the run did not ask for moved the mark: counted, with the line
-- that asked where the client can say it (two levels above RequestRefresh).
function RV.WhyAsked()
  RV.Why("ask")
  if type(debugstack) ~= "function" then return end
  local ok, stack = pcall(debugstack, 3, 1, 0)
  if not ok or type(stack) ~= "string" then return end
  local file, line = stack:match("([%w_]+%.lua)[^:%c]*:(%d+)")
  if file then RV.Why("@" .. file .. ":" .. line) end
end

-- `fromRun`: true only where a collect run asks for the list after a take
-- (RunStep, Run.OnCollected, MAIL_SUCCESS); its rows may then be left as they
-- are where nothing they show has moved. Any other ask moves the mark.
local function RequestRefresh(panel, fromRun)
  if not panel then return end
  if not fromRun then
    RV.SKIP.gen = RV.SKIP.gen + 1
    if RV.SKIP.why then RV.WhyAsked() end
  else
    -- The frame probe's "list not redrawn" mode (Postbox.lua, "The frame
    -- probe"): a run's ask is owed, and made when the mode ends. Perf.lean
    -- is nil but during a probed run.
    local lean = ns.Perf and ns.Perf.lean
    if lean and lean.still then
      lean.list = panel
      return
    end
  end
  panel._dirty = true
  if panel._refreshQueued then return end
  panel._refreshQueued = true
  -- The flag is a latch: nothing else ever clears it, so if the schedule failed
  -- the panel would never refresh again for the rest of the session. Unlatch and
  -- rebuild inline instead -- slower, but the list stays truthful. The
  -- callback is made once per panel, not per request.
  local run = panel._refreshRun
  if not run then
    run = function()
      panel._refreshQueued = false
      if panel._dirty then
        -- The refresh asked for, rather than one made directly (RV.SKIP).
        panel._skipQueued = true
        CT.RefreshMailList(panel)
      end
    end
    panel._refreshRun = run
  end
  local ok = pcall(C_Timer.After, 0, run)
  if not ok then
    panel._refreshQueued = false
    CT.RefreshMailList(panel)
  end
end

CT.RequestRefresh = RequestRefresh

-- index -> whether the mail at this index is on its way out: emptied by
-- Postbox a moment ago and being deleted by the client (MailService, "Mail on
-- its way out"). The list and every count leave it out, so an auction mail
-- just emptied never shows under the divider or as Done on its way to going.
-- The hold is bounded, and the screen looks again when it lapses: a mail that
-- stays after all is listed then, not whenever something else refreshes.
function RV.Leaving(index)
  local service = Mail()
  local at = service and type(service.Leaving) == "function" and service.Leaving(index)
  if not at then return false end
  RV.WakeAt(at)
  return true
end

-- One wake at a time, and one-shot. Holds lapse in the order they start, so a
-- wake already queued is never later than the one a newer hold would ask for,
-- and the refresh it brings asks again of whatever is still held.
function RV.WakeAt(at)
  if RV.waking then return end
  RV.waking = true
  local ok = pcall(C_Timer.After, max(0, at - GetTime()) + 0.1, function()
    RV.waking = false
    -- The mail went, as it almost always has by now, and the update that
    -- removed it has already refreshed everything.
    if (counts.gone or 0) == 0 then return end
    CT.InvalidateCounts()
    local UI = ns.MailboxUI
    RequestRefresh(UI and UI._frame and UI._frame.Tabs and UI._frame.Tabs.collect)
    if UI and type(UI.RefreshCollectTabCounts) == "function" then UI.RefreshCollectTabCounts() end
  end)
  if not ok then RV.waking = false end
end

-- A sender the game has not named yet. Right after a login the client can
-- list a player's mail before it has that player's name: the header answers
-- a subject and no sender, the row says "Unknown", and the name lands a
-- moment later with no inbox update known to come with it, so the list kept
-- "Unknown" until something else refreshed it. While the mailbox is open
-- and the list's walk has met such a mail (CT.RefreshMailList, `_unnamed`),
-- the inbox's senders are read again a few times, one-shot and further
-- apart each time (WAIT: 0.5 s, then 1, 2, 4 and 8, about 15 s in all,
-- long past a name query's usual answer); the first read that finds fewer
-- unnamed mails refreshes the list in full and asks Mail Memory to look
-- again (MM.QueueCapture), so the row, its tooltip, a search and the
-- snapshot the close saves take the name, and the walk that refresh makes
-- starts the reads again for any still unnamed. Mail that never has a
-- sender (the game's own) spends the reads once and is let be
-- (`gaveUp`: how many there were) until more unnamed mail is listed.
-- Bounded by the visit: a read after the close, or in a later visit than
-- its own, does nothing. Nothing at all while every sender is named: the
-- walk's count is 0 and none of this is called.
--   armed   a read is waiting      visit   the visit the reads are for
--   due     when it is due          step    which of WAIT it is
--   count   unnamed mails at the last read
RV.UNNAMED = { WAIT = { 0.5, 1, 2, 4, 8 }, armed = false, visit = nil, due = 0, step = 0, count = 0, gaveUp = 0 }

-- -> how many mails the inbox lists with a subject and no sender.
function RV.UnnamedCount()
  local n = 0
  local shown = type(GetInboxNumItems) == "function" and tonumber((GetInboxNumItems())) or 0
  for index = 1, shown do
    local _, _, sender, subject = GetInboxHeaderInfo(index)
    if sender == nil and subject ~= nil then n = n + 1 end
  end
  return n
end

function RV.UnnamedArm()
  local U = RV.UNNAMED
  local wait = U.WAIT[U.step]
  U.due = GetTime() + wait
  if not pcall(C_Timer.After, wait, RV.UnnamedCheck) then U.armed = false end
end

-- The list's walk met `listed` mails with a subject and no sender. After
-- the reads were spent on as many, nothing is read again for them.
function RV.UnnamedSaw(listed)
  local UI = ns.MailboxUI
  local state = UI and UI._state
  if not (state and state.mailboxOpen and state.inboxSeen) then return end
  local U = RV.UNNAMED
  if U.visit ~= state.visit then U.visit, U.gaveUp, U.armed = state.visit, 0, false end
  if U.armed or listed <= U.gaveUp then return end
  local n = RV.UnnamedCount()
  if n <= U.gaveUp then return end
  U.armed, U.step, U.count = true, 1, n
  RV.UnnamedArm()
end

function RV.UnnamedCheck()
  local U = RV.UNNAMED
  -- A read armed for an earlier visit, its place taken by this one's.
  if not U.armed or GetTime() < U.due - 0.05 then return end
  local UI = ns.MailboxUI
  local state = UI and UI._state
  if not (state and state.mailboxOpen and state.visit == U.visit) then
    U.armed = false
    return
  end
  local n = RV.UnnamedCount()
  if n < U.count then
    U.armed = false
    -- A name has come: every haystack a search built goes (RV.SearchBegin),
    -- the list is bound again in full, and Mail Memory looks again.
    RV.searchGen = -1
    local panel = UI._frame and UI._frame.Tabs and UI._frame.Tabs.collect
    if panel then RequestRefresh(panel) end
    local MM = ns.MailMemory
    if MM and type(MM.QueueCapture) == "function" then MM.QueueCapture() end
    return
  end
  U.count = n
  U.step = U.step + 1
  if n == 0 or U.step > #U.WAIT then
    U.armed = false
    if n > 0 then U.gaveUp = n end
    return
  end
  RV.UnnamedArm()
end

-------------------------------------------------------------
-- Confirmations
--
-- The client's own dialog: it sits above everything, is keyboard-dismissable,
-- and needs no skinning. When the dialog API is missing the message is printed
-- and NOTHING IRREVERSIBLE HAPPENS -- a missing confirmation is never an
-- implicit yes.
-------------------------------------------------------------

local POPUP_COD        = "POSTBOX_COD_CONFIRM"
local POPUP_BAGSPACE   = "POSTBOX_BAGSPACE_CONFIRM"
local POPUP_DELETE_ALL = "POSTBOX_DELETE_ALL_READ"
local POPUP_DELETE_ONE = "POSTBOX_DELETE_MAIL"
local POPUP_NOTICE     = "POSTBOX_COLLECT_NOTICE"

local function PopupsAvailable()
  return type(StaticPopupDialogs) == "table" and type(StaticPopup_Show) == "function"
end

-- No `preferredIndex` on any dialog below, deliberately. The field was a taint
-- mitigation: it asked StaticPopup for the last dialog frame, the one least
-- likely to be reused by secure code. 12.x's rewritten StaticPopup does not
-- read it at all -- dialogs come from a shared pool, first free frame -- and
-- STATICPOPUP_NUMDIALOGS no longer exists, so the helper that fed it always
-- returned nil. Nothing replaces it: GetReservedDialogFrame needs a reserved
-- frame an addon cannot create.
local function EnsureDialog(key, accept, cancel)
  if not PopupsAvailable() then return false end
  if StaticPopupDialogs[key] then return true end
  StaticPopupDialogs[key] = {
    text = "%s",
    button1 = accept,
    button2 = cancel,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = ns.Guard(function(_, data)
      if type(data) == "table" and type(data.onConfirm) == "function" then data.onConfirm() end
    end),
  }
  return true
end

local function Confirm(key, accept, cancel, message, onConfirm)
  if EnsureDialog(key, accept, cancel) then
    StaticPopup_Show(key, message, nil, { onConfirm = onConfirm })
    return
  end
  ns.Print(message)
end

local function ShowNotice(message)
  if EnsureDialog(POPUP_NOTICE, L()["POPUP_OK"], nil) then
    StaticPopup_Show(POPUP_NOTICE, message)
    return
  end
  ns.Print(message)
end

-- Postbox's questions go with the mailbox. A StaticPopup has no timeout and
-- does not close with the mailbox, and an answer given after it -- or after
-- the mailbox opened again on an inbox that has moved -- would be about mail
-- the question no longer names. So every question is taken down on the
-- close, and as Test mail puts samples in the inbox's place (CT.SetSamples);
-- the service still checks everything again before a command.
function RV.HideQuestions()
  if type(StaticPopup_Hide) ~= "function" then return end
  StaticPopup_Hide(POPUP_COD)
  StaticPopup_Hide(POPUP_BAGSPACE)
  StaticPopup_Hide(POPUP_DELETE_ALL)
  StaticPopup_Hide(POPUP_DELETE_ONE)
  StaticPopup_Hide(RV.POPUP_RETURN)
end

-- The one bag's question before its mails go back (BagView 7, s33
-- bagalt): Return / Cancel, the words the bag wrote. `onConfirm` on
-- Return; `onHide` whenever the box goes (answered, Escape, taken down),
-- so the bag knows no question stands. Held on RV: no chunk local here.
RV.POPUP_RETURN = "POSTBOX_RETURN_MAILS"
function RV.ConfirmReturn(message, onConfirm, onHide)
  local key = RV.POPUP_RETURN
  if not EnsureDialog(key, L()["BTN_RETURN"], L()["COD_CONFIRM_CANCEL"]) then
    -- No question box: nothing is sent (a missing question is never a yes).
    ns.Print(message)
    if onHide then onHide() end
    return false
  end
  local dialog = StaticPopupDialogs[key]
  if not dialog.OnHide then
    dialog.OnHide = function(_, data)
      if type(data) == "table" and type(data.onHide) == "function" then data.onHide() end
    end
  end
  StaticPopup_Show(key, message, nil, { onConfirm = onConfirm, onHide = onHide })
  return true
end

-- Whether that question is up now (the game's own answer, where it has one).
function RV.ReturnAsked()
  if type(StaticPopup_Visible) ~= "function" then return nil end
  return StaticPopup_Visible(RV.POPUP_RETURN) and true or false
end
do
  local HideQuestions = RV.HideQuestions
  local bus = ns.Events
  if bus and type(bus.Register) == "function" then
    bus.Register("MAIL_CLOSED", HideQuestions)
    bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
      local helpers = ns.Helpers
      if helpers and type(helpers.IsMailInteraction) == "function" and helpers.IsMailInteraction(kind) then
        HideQuestions()
      end
    end)
  end
end

-- Before collecting a single mail the player clicked. Bulk runs never include
-- C.O.D. mail -- the domain excludes it -- so this is the only path that can
-- spend the player's money.
--
-- The accept re-verifies the mail's identity: a StaticPopup is not modal, so
-- the inbox can reindex while the question waits (another row clicked, a
-- spontaneous inbox update), and the quoted amount must never be paid for
-- whatever mail slid onto the index since. Forward declaration -- Fingerprint
-- lives with the mail-identity block below.
--
-- What was clicked is the whole of it (MailService, "The C.O.D. the player
-- confirmed"): the index with a stamp of the inbox as it stood, the
-- fingerprint and the mail's time left. A twin of the mail sliding into its
-- index reads as it does, so where the mail went is followed, not read off
-- the index. `index` is one the row, tile or reading view clicked is bound
-- to as the inbox now stands: every caller has asked the binding rule first
-- (RV.Acting). onConfirm(clicked, at) hands it on, with where the mail is as
-- the answer comes, for the service to hold every command to.
local Fingerprint

local function ConfirmCOD(index, onConfirm)
  local _, _, _, _, _, cod = GetInboxHeaderInfo(index)
  local amount = tonumber(cod) or 0
  if amount <= 0 then
    onConfirm()
    return
  end
  local clicked = Mail().Clicked(index)
  if not clicked then return end
  Confirm(POPUP_COD, L()["COD_CONFIRM_ACCEPT"], L()["COD_CONFIRM_CANCEL"],
    L()("COD_CONFIRM_MSG", Helpers().FormatMoney(amount)), function()
      -- Silently stand down on a mismatch, like every LiveIndex caller: the
      -- coalesced refresh has already re-bound the rows the player sees.
      local at = Mail().ClickedAt(clicked)
      if not at or not Mail().StillClicked(at, clicked) then return end
      onConfirm(clicked, at)
    end)
end

-------------------------------------------------------------
-- Words for a status code
--
-- ns.MailService reports what happened; which of those outcomes deserves a
-- chat line, and in what words, is this file's job.
--
--   "collected" the mail (or slot) is empty.
--   "refused"   the server declined specific attachments. They are still in the
--               mailbox, nothing is at risk, carry on.
--   "timeout"   the server stopped acknowledging commands. Stop.
--   "busy"      another Postbox sequence owns the command channel; the click is
--               a no-op and the run in progress reports its own status.
--   "closed"    the mailbox is not open.
-------------------------------------------------------------

-- When we captured the game's own error text we quote it, because it names the
-- actual cause (two different ones as the game gave them). Without it the line
-- says the game gave none: Postbox never guesses a cause.
local function ItemRefusedMessage(reason)
  if reason and reason ~= "" then return L()("MSG_ITEM_REFUSED_REASON", reason) end
  return L()["MSG_ITEM_REFUSED"]
end

local function MailPartialMessage(refused, reason)
  if reason and reason ~= "" then return ns.Plural("MSG_MAIL_PARTIAL_REASON", refused, reason) end
  return ns.Plural("MSG_MAIL_PARTIAL", refused)
end

-- The one line a stuck mail gets, wherever it is shown -- the row's tooltip and
-- the detail view's metadata both read it from here, so the two can never say
-- different things about the same mail.
--
-- `reason` is what ns.MailService recorded: the game's own error text, or `true`
-- where the game refused the take twice without a word. That is what the line
-- then says (STUCK_GENERIC), never a guessed cause: guessing out loud is how a
-- player ends up emptying a bag over a unique item they already owned.
local function StuckLine(reason)
  local words = (type(reason) == "string" and reason ~= "") and reason
    or L()["STUCK_GENERIC"]
  return L()("STUCK_LINE", words)
end

-- A locale key that the locale pass has not added yet must not render as its
-- own name in the middle of the UI. Every new string in this file reads raw
-- first and composes a neutral fallback when the key is absent.
local function RawKey(key)
  local value = rawget(L(), key)
  if type(value) == "string" then return value end
  return nil
end

-------------------------------------------------------------
-- Mail identity
--
-- An inbox index stops naming a mail the moment that mail is emptied: the
-- server deletes it and every higher index slides down onto it. The detail view
-- is addressed by index, so it has to be able to notice.
-------------------------------------------------------------

-- Split from Fingerprint so a caller that has already read the header -- the row
-- binder reads all nine return values anyway -- can build the same string
-- without a second GetInboxHeaderInfo, and so the two can never disagree about
-- what a fingerprint is made of.
local function FingerprintOf(sender, subject, cod)
  if sender == nil and subject == nil then return nil end
  return tostring(sender) .. "\001" .. tostring(subject) .. "\001" .. tostring(tonumber(cod) or 0)
end

-- Declared `local` above ConfirmCOD, which closes over it; assigned here.
function Fingerprint(index)
  local _, _, sender, subject, _, cod = GetInboxHeaderInfo(index)
  return FingerprintOf(sender, subject, cod)
end

-- Any widget that stores `mailIndex` also stores the `fingerprint` the mail had
-- when that index was written to it. This returns the index only while the two
-- still agree, and nil otherwise.
--
-- The list re-binds on every refresh, but a refresh is COALESCED to the next
-- frame -- so between a take completing and that rebuild every row below the
-- emptied mail carries an index that has already slid onto its neighbour. That
-- window is long enough to hover in, and a tooltip read straight off an index
-- (GameTooltip:SetInboxItem takes one) would describe the wrong mail's item.
-- The check costs one header read on hover, which is where all of this is.
local function LiveIndex(widget)
  local index = widget and widget.mailIndex
  if not index or not widget.fingerprint then return nil end
  if Fingerprint(index) ~= widget.fingerprint then return nil end
  return index
end

-- The binding rule. A row, the fan's plate and the reading view are each
-- bound to an inbox index, and an index names its mail only until the next
-- inbox update: a mail above it leaving moves it down one, and a twin of it
-- slides into its place reading exactly as it did -- the fingerprint cannot
-- tell. So each binding keeps the inbox's mark it was bound at (`_gen`,
-- Mail.InboxGen; a row's is the list's), and an action from it -- a click
-- on a row or its delete mark, a fan tile, any of the reading view's
-- buttons and tiles, Delete all done -- goes only while that mark is the
-- inbox's now. Every one of them comes through here first. A binding an
-- update has come since does nothing this frame, and the list, the fan and
-- the view are bound again on the next (RequestRefresh), so the next click
-- acts on the mail as the inbox now stands.
--
-- panel, mark -> whether a binding at that mark is current.
function RV.Current(panel, mark)
  if mark ~= nil and mark == Mail().InboxGen() then return true end
  RequestRefresh(panel)
  return false
end

-- widget -> the index an action on it goes to: its mail's, while it is
-- current and still reads as its mail (LiveIndex); else nil, and true when
-- it is only behind the inbox (it does nothing this frame).
function RV.Acting(widget)
  local panel = widget.panel or widget._panel
  -- Sample mail in the list's place (Test mail, CT.SetSamples): nothing
  -- bound before it came on acts on the inbox either.
  if panel and panel._preview then return nil, false end
  -- A row the bar's motion has just brought under the pointer (RV.ShutArm).
  if widget.__listRow and panel and panel._shut then return nil, false end
  if not RV.Current(panel, widget._gen) then return nil, true end
  return LiveIndex(widget), false
end

-- The real item tooltip for an attachment still sitting in the mailbox.
--
-- SetInboxItem, not SetHyperlink: it is addressed by mail and slot and needs no
-- item link, which matters because an unread mail's attachment links are not
-- loaded until its body is fetched -- and not fetching the body is the entire
-- point of a preview. The caller adds its own lines (Theme's tooltip format:
-- the item's tooltip is the title and the facts) and shows it.
local function ShowAttachmentTooltip(owner, index, slot)
  if not (owner and index and slot) then return false end
  if type(GameTooltip.SetInboxItem) ~= "function" then return false end
  Th().TipBegin(owner)
  GameTooltip:SetInboxItem(index, slot)
  return true
end

-------------------------------------------------------------
-- Per-mail economy
--
-- Derived from the invoice where one exists, and from the classification
-- otherwise. A buyer invoice is a purchase; a seller invoice counts the money
-- actually collectable from the mailbox, not the gross sale -- the deposit and
-- the auction house's cut never arrive.
-------------------------------------------------------------

local function MailEconomy(index, kind, money)
  local amount = tonumber(money) or 0
  local invoiceType, bid
  if type(GetInboxInvoiceInfo) == "function" then
    invoiceType, _, _, bid = GetInboxInvoiceInfo(index)
  end

  if invoiceType == "buyer" then
    bid = tonumber(bid) or 0
    if bid > 0 then return 0, bid end
    return 0, amount
  end

  if invoiceType == "seller" or invoiceType == "seller_temp_invoice" then
    return amount, 0
  end

  if kind == "bought" then return 0, amount end
  return amount, 0
end

-- The money lines an invoice is worth printing, in reading order, keyed by the
-- token the server puts on it. Naming the field rather than its position keeps
-- this readable next to a GetInboxInvoiceInfo call that discards four of its
-- seven returns.
--
-- `saleTotal` marks the one figure the two screens disagree about. A list row
-- already carries what the mail is worth NOW, and following that with the
-- gross sale reads as though the gold arrived twice; the overlay has the room
-- to show the whole breakdown and is the place a player goes to reconcile it.
local INVOICE_FIGURES = {
  seller = {
    { field = "bid",         label = "LABEL_SALE", saleTotal = true },
    { field = "deposit",     label = "LABEL_DEPOSIT" },
    { field = "consignment", label = "LABEL_AH_COMMISSION" },
  },
  buyer = {
    { field = "bid", label = "LABEL_PURCHASE" },
  },
}

-- A sale the server has not finished settling arrives under its own token and
-- reads identically.
INVOICE_FIGURES.seller_temp_invoice = INVOICE_FIGURES.seller

-- Reused for the same reason the row's own tables are: one mail is described
-- at a time, and this runs per visible row per refresh.
local invoiceAmounts = {}

-- Appends an auction mail's money breakdown to `parts`, and nothing at all for
-- a mail that has no invoice -- which includes every auction mail whose body
-- has not been fetched yet, since GetInboxInvoiceInfo stays silent until then.
--
-- Zero is not a figure: an auction that cost no deposit must not print a
-- deposit of nothing, and the same goes for a commission-free sale.
local function AppendInvoiceFigures(parts, index, withSaleTotal)
  if type(GetInboxInvoiceInfo) ~= "function" then return end

  local invoiceType, _, _, bid, _, deposit, consignment = GetInboxInvoiceInfo(index)
  RV.InvoiceFigures(parts, invoiceType, bid, deposit, consignment, withSaleTotal)
end

-- The same lines from an invoice's figures however they were read: the
-- inbox's, or a sample mail's in the arrange mode's preview (RV.SAMPLE).
function RV.InvoiceFigures(parts, invoiceType, bid, deposit, consignment, withSaleTotal)
  local figures = INVOICE_FIGURES[invoiceType]
  if not figures then return end

  invoiceAmounts.bid = tonumber(bid) or 0
  invoiceAmounts.deposit = tonumber(deposit) or 0
  invoiceAmounts.consignment = tonumber(consignment) or 0

  local fmt = Helpers().FormatMoney
  for i = 1, #figures do
    local figure = figures[i]
    local amount = invoiceAmounts[figure.field]
    if amount > 0 and (withSaleTotal or not figure.saleTotal) then
      parts[#parts + 1] = L()[figure.label] .. fmt(amount)
    end
  end
end

-- What a won auction cost, for the row's money column, or nil for any other
-- mail -- and nil for a won auction whose invoice the client has not
-- fetched yet, which is every one until its body has been read once.
local function PurchasePrice(index)
  if type(GetInboxInvoiceInfo) ~= "function" then return nil end
  local invoiceType, _, _, bid = GetInboxInvoiceInfo(index)
  if invoiceType ~= "buyer" then return nil end
  bid = tonumber(bid) or 0
  return (bid > 0) and bid or nil
end

-------------------------------------------------------------
-- Mail rows :: the columns
--
-- A compact row is a table, not a sentence. The sender sits in a column as
-- wide as the widest auction outcome, the subject takes everything left, and
-- the three figures -- time left, money, slots -- stand where the player's
-- arrangement puts them (at the right edge, as they come), each as wide as
-- its widest entry ANYWHERE in the list. Measured over the
-- list rather than the rows on screen, so a column does not twitch as the list
-- scrolls. A stuck mail's mark takes the read mark's place, so it needs no
-- room of its own; in columns a read mail's delete mark draws over the end
-- of the last column, which keeps room for it on every row only where the
-- mark would cover what a marked row draws there (RV.MarkReserve), and a
-- packed row closes up against its own mark.
--
-- Which columns a row shows, and in what order, is the player's arrangement
-- (MailboxUI.GetRowLayout, arranged in the window by Core/Arrange.lua), and
-- it is one arrangement for every list that draws mail rows; History's rows
-- have one of their own (MailboxUI.GetHistoryLayout), which RV.Place is
-- handed in its spec. What a hidden column would have said still reaches
-- the row's tooltip, so no fact becomes unreachable.
-------------------------------------------------------------

-- The row's columns as the player has arranged them: { {id=, shown=}, ...,
-- shown = { [id] = bool } }, shared and read-only. The default arrangement
-- when the option plumbing has not loaded yet.
RV.DEFAULT_LAYOUT = { shown = {} }
for _, id in ipairs({ "read", "icon", "sender", "subject", "time", "money", "slots" }) do
  RV.DEFAULT_LAYOUT[#RV.DEFAULT_LAYOUT + 1] = { id = id, shown = true }
  RV.DEFAULT_LAYOUT.shown[id] = true
end

function RV.Layout()
  local UI = ns.MailboxUI
  if UI and type(UI.GetRowLayout) == "function" then return UI.GetRowLayout() end
  return RV.DEFAULT_LAYOUT
end

-- The Mail tab's two-line rows keep an arrangement of their own
-- (MailboxUI.GetLargeLayout): the one-line rows' until it is first stored.
function RV.LargeLayout()
  local UI = ns.MailboxUI
  if UI and type(UI.GetLargeLayout) == "function" then return UI.GetLargeLayout() end
  return RV.Layout()
end

-- Where a two-line row draws the sender in `layout`: on its second line,
-- among the figures and in their order (2), where a figure stands between
-- the sender and the subject in the arrangement; on the first line
-- otherwise (1), before the subject or at the line's end, by its side.
-- Hidden figures count, so hiding one never moves the sender. Answered
-- once per arrangement: the tables are shared and kept until they change.
function RV.SenderLine(layout)
  if RV._senderFor == layout then return RV._senderLine end
  local s, d = 0, 0
  for i = 1, #layout do
    local id = layout[i].id
    if id == "subject" then s = i elseif id == "sender" then d = i end
  end
  local line = 1
  if s > 0 and d > 0 then
    for i = min(s, d) + 1, max(s, d) - 1 do
      if RV.FIGURE[layout[i].id] then
        line = 2
        break
      end
    end
  end
  RV._senderFor, RV._senderLine = layout, line
  return line
end

-- The sender written into a two-line row's second line: in its class's
-- colour where Postbox knows it (RV.PaintSender), else as it is, in the
-- line's own colour like the figures beside it -- the sender's colours are
-- the classes' and the auction outcomes', so a name with no class known
-- wears none (never the accent, which would read as one). An auction
-- outcome carries its own colour and is passed as it is. The string is the
-- same each time for the same name and colour, so a bind makes nothing new.
function RV.InlineSender(sender, text)
  local CS = ns.ContactService
  local token = (sender and CS and CS.ClassOf) and CS.ClassOf(sender) or nil
  local r, g, b
  if token and CS.ClassColour then r, g, b = CS.ClassColour(token) end
  if not r then return text end
  return format("|cff%02x%02x%02x%s|r", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5), text or "")
end

-- The figures: columns with a list-wide width of their own -- the mail
-- rows' time left, money and slots, and History's age.
RV.FIGURE = { time = true, money = true, slots = true, age = true }
-- The narrowest a figure's column is drawn (RV.Place): squeezed below it
-- by the others, a figure gives up its column. A column whose widest entry
-- is narrower -- a slot count written as the number alone -- is measured
-- up to it (RV.SlotsWidth, Mail Memory's MeasureRows), not dropped.
RV.FIGURE_MIN = 12

-- Whether the arrangement shows this column ("read", "icon", "sender",
-- "subject", "time", "money" or "slots").
local function RowShows(id)
  return RV.Layout().shown[id] == true
end

-- The arrange mode's state, as the rows need it: whether it is open over
-- this panel (a row click then does nothing -- a stray click while columns
-- are being moved must not collect a mail), and which column it points at.
function RV.Arranging(owner)
  local A = ns.Arrange
  return A ~= nil and type(A.IsActive) == "function" and A.IsActive(owner) or false
end

function RV.Focus()
  local A = ns.Arrange
  return A and type(A.Focus) == "function" and A.Focus() or nil
end

-- Whether the figures stand in lanes (RV.Place): the Row layout choice,
-- Columns (the default) rather than Packed -- in the arrange mode too, so
-- what the choice does is seen while the columns are arranged (packed, the
-- header is a strip of chips: Core/Arrange.lua). Read once per row placed:
-- the options' memo.
function RV.LinedUp()
  local UI = ns.MailboxUI
  if not (UI and UI.GetRowPacking) then return true end
  return UI.GetRowPacking() ~= "packed"
end

-- The money, in its shortest honest form ("52g 26s", "1309g", "12.3k"; the
-- compact row keeps the largest coin alone). Two tones: green is gold
-- arriving; red is gold leaving, a C.O.D. price you would pay by collecting
-- or what a won auction already cost (as the band's own "Spent" is red, and
-- the reading view's C.O.D. always was). Amber stays the time left's alone,
-- so a C.O.D. mail about to expire no longer shows two ambers side by side
-- (Elliott, 2026-11-01). Returns the text or nil, and
-- which of the three it is: "earned", "cod" or "spent" -- a won auction's
-- price, which the invoice figures then skip.
-- `price` is that price, or nil. A live inbox row passes its index as
-- `priceIndex` instead, and the price is read from the invoice only when
-- nothing else answered, because reading it costs an invoice call.
-- `coins`: a coin set (RV.RowCoins) where the rows write their sums with
-- coins rather than letters (RV.CoinText); nil, the letters. `ground`:
-- "row" on a mail row (Theme.RowGround), nil elsewhere.
local function MoneyText(hasCOD, moneyValue, codValue, price, brief, priceIndex, coins, ground)
  local T = Th()
  local compactMoney = ns.Core.Formatting.FormatMoneyCompact
  if moneyValue > 0 then
    if coins then return RV.CoinText(coins, "earned", moneyValue, brief, ground), "earned" end
    return T.Colorize("positive", compactMoney(moneyValue, brief), ground), "earned"
  end
  if hasCOD then
    if codValue > 0 then
      if coins then return RV.CoinText(coins, "cod", codValue, brief, ground), "cod" end
      return T.Colorize("negative", L()["LABEL_COD"] .. compactMoney(codValue, brief), ground), "cod"
    end
    return T.Colorize("negative", L()["LABEL_COD_SHORT"], ground), "cod"
  end
  if price == nil and priceIndex then price = PurchasePrice(priceIndex) end
  if price then
    if coins then return RV.CoinText(coins, "spent", price, brief, ground), "spent" end
    return T.Colorize("negative", compactMoney(price, brief), ground), "spent"
  end
  return nil, nil
end

-- Whether money of this kind stands on the row. Earned and spent go with the
-- gold column and its choice of which; a C.O.D. price always shows, because
-- it is the one sum nothing collects on its own -- Postbox never pays one
-- without asking. `layout` is the row's arrangement (nil: the mail rows'),
-- whose own choice of which gold it is.
local function MoneyShown(kind, layout)
  if kind ~= "earned" and kind ~= "spent" then return true end
  layout = layout or RV.Layout()
  if not layout.shown.money then return false end
  local UI = ns.MailboxUI
  local mode = UI and UI.GetGoldMode and UI.GetGoldMode(layout.arrangement) or "both"
  return mode == "both" or mode == kind
end

-- The name a row shows for a sender. A player's realm is dropped -- the row is
-- for recognising a name, and the tooltip and Reply both use the whole of it
-- from the mail itself. An NPC's leading article is dropped too ("The
-- Postmaster" -> "Postmaster"); an NPC is the only sender with a space in its
-- name, since a player's name cannot hold one, so no player is ever touched.
local NPC_ARTICLES = ({
  enUS = { "The " }, enGB = { "The " },
  deDE = { "Der ", "Die ", "Das " },
  frFR = { "Le ", "La ", "Les ", "L'" },
  esES = { "El ", "La ", "Los ", "Las " }, esMX = { "El ", "La ", "Los ", "Las " },
})[GetLocale()] or {}

local function DisplaySender(sender)
  if type(sender) ~= "string" or sender == "" then return sender end
  -- Forever: a player's name is two words ("La Stone" is a player, never
  -- "Stone" with its article dropped), shown whole as the full name, and a
  -- hyphen in it joins the two names, never a realm. Only a name of more
  -- words is surely an NPC's, and goes on below like one.
  if ns.Helpers.TwoPartNames() then
    local space = sender:find(" ", 1, true)
    if not (space and sender:find(" ", space + 1, true)) then return ns.Helpers.FullName(sender) end
  end
  -- Name-Realm first: the name part never has a space, the realm part may.
  -- (Both tests read the name in place: no piece of it is made to look.)
  local dash = sender:find("-", 1, true)
  local space = sender:find(" ", 1, true)
  if dash and dash > 1 and not (space and space < dash) then
    return sender:sub(1, dash - 1)
  end
  if space then
    for i = 1, #NPC_ARTICLES do
      local article = NPC_ARTICLES[i]
      if #sender > #article and sender:find(article, 1, true) == 1 then
        return sender:sub(#article + 1)
      end
    end
    return sender
  end
  return sender
end

-- World of Warcraft: Forever: first or last names in the Sender column. A
-- Forever character is "First Surname", and only the two together are
-- unique. The Sender column can write one of the two alone
-- (MailboxUI.GetSenderName, one for every list, offered on Forever only):
-- "Abla" or "Stone" for "Abla Stone", unless another sender in the list as
-- shown has that first name, or that surname, too, when each keeps its
-- full name, so two people never look like one. Display only, and mail
-- rows only: the row's tooltip names the sender whole (its tipShort), and
-- the column is still measured on the full names, so its width never moves
-- and no surname sizes it. Nothing here is asked on retail.
--
-- A name's half is made once and kept (`first` and `last`, each up to MAX,
-- a History's worth, let go whole where a build starts once full; only the
-- half the rows write is ever made); a name that is not two names of
-- letters -- an NPC's, the auction house's, a system sender's -- has
-- neither, and is never shortened. Which halves a list shares is kept on
-- the list's owner, under [0] the half it was noted for (no name's half is
-- a number), and made again only when that list is built again or the half
-- its rows write changes.
do
  local FN = { first = {}, n = 0, last = {}, lastN = 0, MAX = 1024, to = {}, toN = 0 }
  RV.Firsts = FN

  -- Which half of a name the rows of `arrangement` ("rows", "large",
  -- "history") write: "first" or "last"; false where they write the name
  -- whole.
  function FN.On(arrangement)
    if not ns.IsForever then return false end
    local UI = ns.MailboxUI
    local name = UI ~= nil and UI.GetSenderName ~= nil and UI.GetSenderName(arrangement)
    return (name == "first" or name == "last") and name
  end

  -- One of a name's two halves: letters only, 2 to 12 of them, as the
  -- game's names are (Helpers.TypedFullName).
  function FN.Part(text)
    if not text:find("^[%a\128-\255]+$") then return false end
    local n = Helpers().CharCount(text)
    return n >= 2 and n <= 12
  end

  -- name (as DisplaySender gives it), half ("last"; anything else, the
  -- first) -> that half of it, or nil. One rule says whether a name has
  -- halves at all, so a name the first is not written for has no last
  -- either.
  function FN.Of(name, half)
    if type(name) ~= "string" or name == "" then return nil end
    local last = half == "last"
    local kept = last and FN.last or FN.first
    local known = kept[name]
    if known ~= nil then return known or nil end
    local part = false
    local sep = Helpers().NameSeparator()
    local at = name:find(sep, 1, true)
    if at and at > 1 and not name:find(sep, at + #sep, true)
        and name ~= _G.AUCTION_HOUSE and name ~= L()["MEMORY_FROM_AH"] then
      local a = name:sub(1, at - 1)
      local b = FN.Part(a) and name:sub(at + #sep)
      if b and FN.Part(b) then
        part = last and b or a
        -- "The Postmaster": a first word that is an NPC's article.
        for i = 1, #NPC_ARTICLES do
          if NPC_ARTICLES[i] == a .. " " then part = false end
        end
      end
    end
    -- Full, the answer is given without being kept: emptied only where a
    -- list's build starts (RV.TrimCaches), never in the middle of one.
    if last then
      if FN.lastN < FN.MAX then
        FN.last[name] = part
        FN.lastN = FN.lastN + 1
      end
    elseif FN.n < FN.MAX then
      FN.first[name] = part
      FN.n = FN.n + 1
    end
    return part or nil
  end

  -- (s32 widths, f78 "flex") First name and Last name write the whole name
  -- where it fits the row's Sender column, then a short form where that
  -- fits -- First name "Wegnerd I.", Last name "W. Ironfoot" -- and the half
  -- alone only where neither does (RV.Place, RV.FlexSender). Only where the
  -- list gives this sender the half alone (FN.Pick): a half two senders
  -- share still keeps the full name, and then its short form, made of that
  -- same unique half, is never shared either. The short forms are made once
  -- a name and kept (`short1` for the first's, `short2` for the last's);
  -- the widths once a text and font (`w`, FN.Width), both let go whole
  -- where a build starts once full (FN.Trim), the widths too when the
  -- rows' font changes.
  FN.short1, FN.short2, FN.sN = {}, {}, 0
  FN.w, FN.wN = {}, 0

  -- A name's first letter, a whole UTF-8 character.
  function FN.Initial(part)
    return part:match("^[%z\1-\127\194-\244][\128-\191]*") or part:sub(1, 1)
  end

  -- name, half -> its short form for that half: "Wegnerd I." (first) or
  -- "W. Ironfoot" (last); nil for a name without halves.
  function FN.Short(name, half)
    local kept = (half == "last") and FN.short2 or FN.short1
    local text = kept[name]
    if text ~= nil then return text or nil end
    local a, b = FN.Of(name, "first"), FN.Of(name, "last")
    text = false
    if a and b then
      local sep = Helpers().NameSeparator()
      if half == "last" then
        text = FN.Initial(a) .. "." .. sep .. b
      else
        text = a .. sep .. FN.Initial(b) .. "."
      end
    end
    if FN.sN < FN.MAX then
      kept[name] = text
      FN.sN = FN.sN + 1
    end
    return text or nil
  end

  -- s (a row's placement spec), name (whole), shown (what FN.Pick gave) ->
  -- the spec told the forms its Place may step between; nothing where the
  -- row writes the whole name anyway. Every bind of a spec calls it, so a
  -- row never inherits another's.
  function FN.Flex(s, name, shown)
    if not (shown and name and shown ~= name) then
      s.flexFull, s.flexShort = nil, nil
      return
    end
    s.flexFull = name
    s.flexShort = FN.Short(name, (shown == FN.Of(name, "last") and shown ~= FN.Of(name, "first")) and "last" or "first")
  end

  -- region, text -> its width in that string's font, kept.
  function FN.Width(region, text)
    local path, size, flags = region:GetFont()
    if path ~= FN.wPath or size ~= FN.wSize or flags ~= FN.wFlags then
      for k in pairs(FN.w) do FN.w[k] = nil end
      FN.wN, FN.wPath, FN.wSize, FN.wFlags = 0, path, size, flags
    end
    local width = FN.w[text]
    if not width then
      region:SetText(text)
      width = ceil(tonumber((region:GetStringWidth())) or 0)
      if FN.wN < FN.MAX then
        FN.w[text] = width
        FN.wN = FN.wN + 1
      end
    end
    return width
  end

  -- At the start of a list's build: let the names go if the last ones
  -- filled the record, each half's on its own.
  function FN.Trim()
    if FN.sN >= FN.MAX then
      for k in pairs(FN.short1) do FN.short1[k] = nil end
      for k in pairs(FN.short2) do FN.short2[k] = nil end
      FN.sN = 0
    end
    if FN.wN >= FN.MAX then
      for k in pairs(FN.w) do FN.w[k] = nil end
      FN.wN = 0
    end
    if FN.n >= FN.MAX then
      for k in pairs(FN.first) do FN.first[k] = nil end
      FN.n = 0
    end
    if FN.lastN >= FN.MAX then
      for k in pairs(FN.last) do FN.last[k] = nil end
      FN.lastN = 0
    end
  end

  -- A list's own record, `owners`: for each first name (or each surname,
  -- where `half` is "last"), the one name in the list that has it, or
  -- false where two share it. Emptied, the half it is for kept under [0],
  -- then each sender the list shows noted.
  function FN.Begin(owners, half)
    for k in pairs(owners) do owners[k] = nil end
    owners[0] = half
  end

  function FN.Note(owners, name)
    local part = FN.Of(name, owners[0])
    if not part then return end
    local had = owners[part]
    if had == nil then
      owners[part] = name
    elseif had ~= name then
      owners[part] = false
    end
  end

  -- What a row writes for `name`: the half the record is for where the
  -- list gives it that half alone; the name otherwise.
  function FN.Pick(owners, name)
    local part = owners and FN.Of(name, owners[0])
    if part and owners[part] == name then return part end
    return name
  end

  -- The inbox's rows (BindRow): the list as its walk left it,
  -- `panel._filtered` (the read mail under the divider with it where it is
  -- listed), noted again once per walk (`_measurePass`), or when the rows
  -- switch between the inbox and the sample mail. `shown` is the row's
  -- name as DisplaySender gives it.
  function FN.Inbox(panel, S, layout, shown)
    local half = FN.On(layout.arrangement)
    if not half then return shown end
    local owners = panel._firsts
    if not owners then
      owners = {}
      panel._firsts = owners
    end
    local list = panel._filtered
    if panel._firstsPass ~= panel._measurePass or panel._firstsS ~= S or panel._firstsN ~= #list
        or owners[0] ~= half then
      panel._firstsPass, panel._firstsS, panel._firstsN = panel._measurePass, S, #list
      FN.Begin(owners, half)
      for i = 1, #list do
        local index = list[i]
        -- (A kept letter's index names no inbox mail: RV.KEPT.)
        if type(index) == "number" and index < RV.KEPT0 then
          local _, _, sender = S.Header(index)
          FN.Note(owners, DisplaySender(sender))
        end
      end
    end
    return FN.Pick(owners, shown)
  end

  -- History's rows (HV.BindHistoryRow), Received or Sent: the list as it
  -- was built (`panel._history`, its characters' headings passed over),
  -- noted again once per build. -> the half of the name the row writes, or
  -- nil where it writes the name as before.
  function FN.History(panel, named, sent)
    local half = FN.On("history")
    if not half then return nil end
    local owners = panel._hfirsts
    if not owners then
      owners = {}
      panel._hfirsts = owners
    end
    local list = panel._history
    if panel._hfirstsPass ~= panel._measurePass or panel._hfirstsSent ~= sent or panel._hfirstsN ~= #list
        or owners[0] ~= half then
      panel._hfirstsPass, panel._hfirstsSent, panel._hfirstsN = panel._measurePass, sent, #list
      FN.Begin(owners, half)
      for i = 1, #list do
        local entry = list[i]
        if not entry.header and type(entry.s) == "string" and entry.s ~= "" then
          FN.Note(owners, DisplaySender(entry.s))
        end
      end
    end
    local name = DisplaySender(named)
    local shown = FN.Pick(owners, name)
    FN.named = name
    if shown == name then return nil end
    return shown
  end

  -- A Sent row's "to" and the half of a name it writes (`first`, either
  -- half), made once per half (as HV.SentWho keeps its own), and made again
  -- when the dim's ink changes.
  function FN.SentTo(first)
    local prefix = Th().Colorize("textSecondary", L()["SENT_ROW_TO"], ns.Theme.ROW)
    if FN.toPrefix ~= prefix or FN.toN >= FN.MAX then
      for k in pairs(FN.to) do FN.to[k] = nil end
      FN.toN, FN.toPrefix = 0, prefix
    end
    local text = FN.to[first]
    if not text then
      text = prefix .. " " .. first
      FN.to[first] = text
      FN.toN = FN.toN + 1
    end
    return text
  end
end

local function RowMoneyText(index, hasCOD, moneyValue, codValue, brief, coins)
  return MoneyText(hasCOD, moneyValue, codValue, nil, brief, index, coins, ns.Theme.ROW)
end

-- (s32 widths) A row's `brief`: true for the largest coin alone,
-- as it always was, or "silver" / "copper", down to that coin
-- (MailboxUI.GetGoldDown; Formatting's CompactIn reads it).
function RV.Down()
  local UI = ns.MailboxUI
  local down = UI and UI.GetGoldDown and UI.GetGoldDown() or "gold"
  if down == "gold" then return true end
  return down
end

-- MoneyText as the rules give it to Mail Memory's rows, another
-- character's box among them, and to the options' drawing of the window:
-- a row's reading (`brief` true) goes down to the coin every list is set
-- to, as the Mail tab's rows do.
function RV.RulesMoneyText(hasCOD, moneyValue, codValue, price, brief, priceIndex, coins, ground)
  if brief == true then brief = RV.Down() end
  return MoneyText(hasCOD, moneyValue, codValue, price, brief, priceIndex, coins, ground)
end

-- texture, name, quality, mark, count -> one item's line in the tooltip
-- being built: its icon, its name in its quality's colour with the crafting
-- mark its link carries, and its count beside it. Mail Memory's icons list
-- what a remembered mail held with it too.
function RV.ItemLine(texture, name, quality, mark, count)
  local r, g, b = 1, 1, 1
  local qualityColor = C_Item and C_Item.GetItemQualityColor
  if quality and type(qualityColor) == "function" then
    local qr, qg, qb = qualityColor(quality)
    if qr then r, g, b = qr, qg, qb end
  end
  local line = "|T" .. tostring(texture) .. ":14:14:0:0:64:64:5:59:5:59|t "
    .. (name or RETRIEVING_ITEM_INFO or "") .. (mark and (" " .. mark) or "")
  count = tonumber(count) or 1
  local right = count > 1 and ("x%d"):format(count) or nil
  if right then
    GameTooltip:AddDoubleLine(line, right, r, g, b, 0.82, 0.82, 0.82)
  else
    GameTooltip:AddLine(line, r, g, b)
  end
  -- A mail row's tooltip measures its lines (Theme.TipRow).
  Th().TipWiden(line, nil, right)
end

-- money, cod -> the gold and the C.O.D. price as facts, exact, in their
-- tones: the icon's tooltips and the fans' gold tiles say them so.
function RV.MoneyFacts(money, cod)
  local T, H, L0 = Th(), Helpers(), L()
  if money > 0 then T.TipFact(L0["LABEL_GOLD"], T.TipTone("positive", H.FormatMoney(money))) end
  if cod > 0 then T.TipFact(L0["LABEL_COD"], T.TipTone("negative", H.FormatMoney(cod))) end
end

-- owner, index, items -> the tooltip of the icon of a mail holding several
-- items: how many, then one line per item (RV.ItemLine), the gold and the
-- C.O.D. price, if any, and why it is stuck; then how to take them one at a
-- time, by the gesture that opens a mail under the player's setting. Built
-- on hover, never on a bind.
function RV.ItemsTooltip(owner, index, items)
  local T = Th()
  T.TipBegin(owner)
  T.TipTitle(ns.Plural("COUNT_ITEMS", items))
  for slot = 1, Mail().MAX_ATTACHMENTS do
    local name, _, texture, count, quality = GetInboxItem(index, slot)
    if texture then RV.ItemLine(texture, name, quality, RV.QualityMark(index, slot), count) end
  end
  local _, _, _, _, money, cod = GetInboxHeaderInfo(index)
  RV.MoneyFacts(tonumber(money) or 0, tonumber(cod) or 0)
  RV.TipState(Mail().StuckReason(index))
  -- The icon clicks through to its row, so the open and then the row's
  -- other gestures, as the one-item icon has them (HINT_ROW_*); while the
  -- marks show, the row's one click (RV.Marks.Hint).
  local row = owner.__pbTipRow
  if row and RV.Marks.goal == 1 then
    RV.Marks.Hint(row, index)
  else
    T.TipHint(L()[PreviewOnClick() and "HINT_ICON_TAKE_CLICK" or "HINT_ICON_TAKE_RIGHT"])
  end
  GameTooltip:Show()
end

-- itemID -> whether it is something to try on (Ctrl-click's DRESSUP).
function RV.Dressable(itemID)
  local dressable = C_Item and C_Item.IsDressableItemByID
  if not (itemID and type(dressable) == "function") then return false end
  return dressable(itemID) and true or false
end

-- index, slot, refused -> the hint an item tile's tooltip ends with (the
-- fan's and the reading view's): the take, the link, and the try-on for an
-- item there is something to try on; a refused tile, whose click takes
-- nothing, the link and the try-on alone.
function RV.TileHint(index, slot, refused)
  local _, itemID = GetInboxItem(index, slot)
  local dress = RV.Dressable(itemID)
  if refused then return L()[dress and "TILE_HINT_LINK_DRESS" or "TILE_HINT_LINK"] end
  return L()[dress and "FAN_TILE_HINT_DRESS" or "FAN_TILE_HINT"]
end

-- daysLeft, hasCOD -> whether the row shows the time left, and whether in
-- the warning tone. Shown always (the default) or under the player's
-- threshold; amber when it is genuinely short -- under three days,
-- or under one for a C.O.D. mail, which only lives three. The threshold
-- is every list's (MailboxUI.GetExpiryWhen).
local function ExpiryState(daysLeft, hasCOD, layout)
  local UI = ns.MailboxUI
  local when = UI and UI.GetExpiryWhen and UI.GetExpiryWhen(layout and layout.arrangement) or "always"
  local limit = (when ~= "always") and tonumber(when) or nil
  local show = (limit == nil) or daysLeft < limit
  local warn = daysLeft < RV.ShortDays(hasCOD)
  return show, warn
end

-- hasCOD -> under how many days a mail is short: the warning tone's
-- threshold, the same in every arrangement, and what Mail Memory's
-- expiry alert counts as soon.
function RV.ShortDays(hasCOD)
  return hasCOD and 1 or EXPIRY_SOON_DAYS
end

-- daysLeft, hasCOD, layout -> the row's time left as coloured text, or nil
-- where the row does not show it. With `fs` (the string it is drawn in),
-- `S` (the row's source, RV.LIVE or RV.SAMPLE), its `index` and `holds`
-- (the mail still holds gold or items), a short mail's text carries its
-- expiry mark when its fate is known (RV.FateText).
local function RowExpiryText(daysLeft, hasCOD, layout, fs, S, index, holds)
  if not daysLeft then return nil end
  local show, warn = ExpiryState(daysLeft, hasCOD, layout)
  if not show then return nil end
  if warn and holds and S then
    local marked = RV.FateText(Helpers().TimeLeft(daysLeft), S.Fate(index), fs, ns.Theme.ROW)
    if marked then return marked end
  end
  return Th().Colorize(warn and "warning" or "textSecondary", Helpers().TimeLeft(daysLeft), ns.Theme.ROW)
end

-------------------------------------------------------------
-- Mail rows :: the expiry marks
--
-- What happens to a mail when it runs out, said in front of its time left
-- exactly when that turns amber (ExpiryState's warn: under three days, one
-- for C.O.D.) on a mail that still holds gold or items: a curved arrow when
-- it goes back to its sender, a bin when the server deletes it (its fate,
-- MailService.ExpiryFate). Empty mail has nothing to lose and gets none,
-- and before the time turns amber a row looks as it always did.
--
-- The mark is part of the time text, an inline texture ahead of the
-- digits, tinted with the warning ink: so it shows only where the time
-- does (Arrange's Time left setting, the column's own switch), a one-line
-- row's column is measured with it, and a two-line row's second line simply
-- flows. The glyphs are Theme.GLYPHS "expiry-back" / "expiry-bin", keylined
-- in the texture since a font's shadow never reaches an inline texture; and
-- where the time is dark ink on a light ground (Postbox Light, a paper
-- style: Theme.InkOnLight), where text is drawn clean, their clean twins
-- "expiry-back-clean" / "expiry-bin-clean", with no keyline.
--
-- SIZE AND PLACE, by rule from the font the time is drawn in. The mark is
-- as tall as the digits: DIGIT of the font's size, 0.71, the digits' height
-- in every face the rows meet, read off the fonts' own outlines (Barlow Semi
-- Condensed 0.710, Expressway and the game's override fonts 0.705, Arial
-- Narrow 0.719, Ubuntu 0.709, Poppins 0.734: within a quarter unit of each
-- other at the rows' sizes), rounded to whole units. The client centres an
-- inline texture on its line, and draws the digits centred on the line too
-- (the 1.50 screenshots: a 13-unit row's digits sit within half a unit of
-- its middle), so with no vertical offset the mark's top is level with the
-- digits' tops and its bottom stands on their baseline; the bin is drawn a
-- unit lower (DROP), as in game its flat lid read high. The keyline's unit
-- on every side is added round that, scaled with the mark, and the texture
-- reaches GAP units past the art into clear texels: the gap before the
-- digits, which so needs no space character.
--
-- Nothing is made per row: each marked text is made once per (time text,
-- fate, mark height) and kept, the whole of it let go when the warning ink
-- or its ground's polarity moves (Light mode, a themed style's grounds:
-- Theme.InkHex, Theme.InkOnLight) or past
-- FATE_MAX texts. The client's string widths leave inline textures out
-- (FitBanner found the coins missing), so a width measured of a marked text
-- has the mark's own width added (RV.FateExtra, from MeasureWith), unless a
-- one-time probe finds this client counts them.
-------------------------------------------------------------

do
  local DIGIT = 0.71
  local GAP = 1
  -- How far a mark is drawn below the line's centre, in units at the
  -- digits' height: the whole-pixel bin's flat lid reads a unit high beside
  -- the digits (Elliott, 2026-11-02, EllesmereUI; an earlier verdict was
  -- taken on the old bin's art); the arrow, all curve, sits where it is.
  local DROP = { back = 0, gone = 1 }
  local FATE_MAX = 96
  local GLYPH = { back = "expiry-back", gone = "expiry-bin" }
  -- hex: the warning ink the marks were made in; byH[h] the marks at
  -- height h: esc[fate], the escape; w[fate], its width; probe[fate], the
  -- escape and a digit; texts[fate][time text] the marked text. marked:
  -- every marked text made -> the mark's width (for RV.FateExtra); n, how
  -- many. counted: whether this client's widths count inline textures (nil
  -- until probed). tip: the tooltip's marks, at tipSize. clean: whether
  -- the marks are made clean (Theme.InkOnLight), CLEAN their glyphs then.
  -- On a look's own row ground (Theme.RowGround) the marks are another
  -- ink: those kept apart (rowH, rowHex, rowClean), so the rows and the
  -- options' drawings asking in turn do not let each other's go.
  local F = { hex = false, clean = false, byH = {}, sets = 0, marked = {}, plain = {}, n = 0, counted = nil,
    rowH = {}, rowHex = false, rowClean = false,
    tip = { back = false, gone = false }, tipSize = false,
    CLEAN = { back = "expiry-back-clean", gone = "expiry-bin-clean" } }
  RV.FATE = F
  -- The digits' height, for the coins' rule too (RV.Coins).
  RV.DIGIT = DIGIT

  -- A font's size -> the mark's height, the digits' (above).
  function RV.MarkHeight(size)
    size = tonumber(size) or 0
    if size <= 0 then size = 12 end
    return max(floor(size * DIGIT + 0.5), 1)
  end

  -- fate, h, r, g, b (0-255)[, clean] -> the inline escape drawing the
  -- mark h units tall, and its width in units; nil where the glyph is
  -- missing. `clean`: its twin with no keyline. The canvas's size is 1 / l
  -- (the art starts one texel in), its texels per unit the art's width over
  -- its box's.
  function RV.FateEscape(fate, h, r, g, b, clean)
    local T = Th()
    local G = T.GLYPHS and T.GLYPHS[(clean and F.CLEAN or GLYPH)[fate]]
    if not G then return nil, 0 end
    local k = h / (G.h - 2 * (G.pad or 0))
    local cw, ch = floor(1 / G.l + 0.5), floor(1 / G.t + 0.5)
    local x0, x1 = floor(G.l * cw + 0.5), floor(G.r * cw + 0.5)
    local y0, y1 = floor(G.t * ch + 0.5), floor(G.b * ch + 0.5)
    x1 = x1 + floor(GAP * (x1 - x0) / G.w + 0.5)
    local eh, ew = floor(G.h * k + 0.5), floor((G.w + GAP) * k + 0.5)
    local dy = -floor((DROP[fate] or 0) * k + 0.5)
    return format("|T%s:%d:%d:0:%d:%d:%d:%d:%d:%d:%d:%d:%d:%d|t", G.file, eh, ew, dy, cw, ch, x0, x1, y0, y1,
      floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5)), ew
  end

  -- Everything made let go: the warning ink moved, or the cap was reached.
  local function Forget()
    for h in pairs(F.byH) do F.byH[h] = nil end
    for h in pairs(F.rowH) do F.rowH[h] = nil end
    for text in pairs(F.marked) do F.marked[text] = nil end
    for text in pairs(F.plain) do F.plain[text] = nil end
    F.sets, F.n = 0, 0
  end

  -- The marks at height h in the warning ink of `ground`, made once.
  local function SetFor(h, ground)
    local byH = ground and F.rowH or F.byH
    local set = byH[h]
    if set then return set end
    if F.sets >= 8 then Forget() end
    local r, g, b = Th().Ink("warning", ground)
    local clean = F.clean
    if ground then clean = F.rowClean end
    set = { esc = {}, w = {}, probe = {}, texts = {} }
    for fate in pairs(GLYPH) do
      local esc, w = RV.FateEscape(fate, h, r, g, b, clean)
      set.esc[fate], set.w[fate] = esc or false, w
      set.probe[fate] = esc and (esc .. "0") or false
      set.texts[fate] = {}
    end
    byH[h] = set
    F.sets = F.sets + 1
    return set
  end

  -- text (a plain time text: "2d", "expired"), fate, fs -> the text in the
  -- warning ink with its mark in front, sized for `fs`'s font; nil for an
  -- unknown fate or a missing glyph.
  -- `ground`: "row" on a mail row (Theme.RowGround), nil elsewhere.
  function RV.FateText(text, fate, fs, ground)
    if (fate ~= "back" and fate ~= "gone") or not text then return nil end
    if not RV.MarksShown() then return nil end
    local T = Th()
    local hex = T.InkHex("warning", ground)
    local clean = type(T.InkOnLight) == "function" and T.InkOnLight("warning", ground) or false
    if ground then
      if hex ~= F.rowHex or clean ~= F.rowClean then
        Forget()
        F.rowHex, F.rowClean = hex, clean
      end
    elseif hex ~= F.hex or clean ~= F.clean then
      Forget()
      F.hex, F.clean = hex, clean
    end
    local size
    if fs and fs.GetFont then size = select(2, fs:GetFont()) end
    local set = SetFor(RV.MarkHeight(size), ground)
    local esc = set.esc[fate]
    if not esc then return nil end
    local texts = set.texts[fate]
    local marked = texts[text]
    if marked then return marked end
    if F.n >= FATE_MAX then
      Forget()
      return RV.FateText(text, fate, fs, ground)
    end
    local plain = Th().Colorize("warning", text, ground)
    marked = esc .. plain
    texts[text] = marked
    F.marked[marked], F.plain[marked] = set.w[fate], plain
    F.n = F.n + 1
    return marked
  end

  -- Whether the rows draw the marks: the Time left card's Expiry marks (on by
  -- default). Off, a row's time left is drawn as it was before the marks,
  -- amber alone; the tooltip's "On expiry:" line stays either way.
  function RV.MarksShown()
    local UI = ns.MailboxUI
    return not (UI and UI.GetOption) or UI.GetOption("expiryMarks")
  end

  -- A marked text -> its mark's width, the room a list's figures are given
  -- beyond their share while it is listed (RV.Place); 0 for any other text.
  function RV.FateMarkW(text)
    return F.marked[text] or 0
  end

  -- s (a row's spec), id, width -> what the figure `id` writes in `width`:
  -- its text, or, where a marked time left would be cut, the time alone,
  -- in the same amber. The time is what the column is for; the mark is
  -- still in the row's tooltip. Only a window too narrow for both drops it.
  function RV.FigureText(s, id, width)
    local text = s.text[id] or ""
    local plain = F.n > 0 and F.plain[text]
    if plain and width < RV.OwnWidth(s, id) then return plain end
    return text
  end

  -- cols, id, width -> whether `width` is too narrow for the time alone
  -- while a marked time is listed: the room the mark adds (cols.timeMark)
  -- is the mark's, so a time it cannot hold is placed as it was before the
  -- marks, as one under the least is (RV.Place).
  function RV.TimeShort(cols, id, width)
    local mark = cols.timeMark or 0
    return id == "time" and mark > 0 and width < (cols.time or 0) - mark
  end

  -- fs, text -> what a measured width of `text` in `fs` leaves out: the
  -- width of each mark it carries (a marked text, or a line holding one),
  -- unless this client counts inline textures, which a probe answers once
  -- (a digit with and without a mark in front). Called by MeasureWith only
  -- while marked texts exist (F.n > 0); nothing is made.
  function RV.FateExtra(fs, text)
    local w = F.marked[text]
    local probe
    if not w then
      if not text:find("|T", 1, true) then return 0 end
      for pass = 1, 2 do
        for _, set in pairs(pass == 1 and F.byH or F.rowH) do
          for fate, esc in pairs(set.esc) do
            if esc and text:find(esc, 1, true) then
              w, probe = set.w[fate], set.probe[fate]
              break
            end
          end
          if w then break end
        end
        if w then break end
      end
      if not w then return 0 end
    end
    if F.counted == nil then
      if not probe then
        for pass = 1, 2 do
          for _, set in pairs(pass == 1 and F.byH or F.rowH) do
            for fate in pairs(GLYPH) do
              if set.w[fate] == w and set.probe[fate] then probe = set.probe[fate] break end
            end
            if probe then break end
          end
          if probe then break end
        end
      end
      if probe then
        fs:SetText("0")
        local digit = fs:GetStringWidth() or 0
        fs:SetText(probe)
        local with = fs:GetStringWidth() or 0
        if digit > 0 then F.counted = (with - digit) > w / 2 end
      end
    end
    if F.counted then return 0 end
    return w
  end

  -- fate -> the tooltip's mark: the glyph at the tooltip text's digit
  -- height, in the tooltip's quiet value grey (it is always dark; Theme 5b).
  -- Made once per fate and tooltip size.
  function RV.FateTipMark(fate)
    local size
    local font = GameTooltipText
    if font and font.GetFont then size = select(2, font:GetFont()) end
    size = tonumber(size) or 12
    local tip = F.tip
    if F.tipSize ~= size then
      tip.back, tip.gone, F.tipSize = false, false, size
    end
    local mark = tip[fate]
    if mark == false then
      mark = RV.FateEscape(fate, RV.MarkHeight(size), 0.82, 0.82, 0.82) or nil
      tip[fate] = mark
    end
    return mark
  end

  -- fate, name, past -> the tooltip's fact for it: "On expiry: returns to
  -- Kaelyth" or "deleted", the mark in front of the value; `past` (a
  -- remembered mail past its date), "returned to Kaelyth". Built on hover.
  function RV.TipFate(fate, name, past)
    local L0 = L()
    local value
    if fate == "back" then
      if not name or name == "" then name = L0["SENDER_UNKNOWN"] end
      value = format(L0[past and "TIP_FATE_RETURNED" or "TIP_FATE_RETURNS"], name)
    elseif fate == "gone" then
      value = L0["TIP_FATE_DELETED"]
    else
      return
    end
    local mark = RV.FateTipMark(fate)
    Th().TipFact(L0["TIP_ON_EXPIRY"], mark and (mark .. value) or value)
  end

  -- A mail the player returned to one of their own characters (Mail
  -- Memory's MM.ReturnRecord), on History > Sent and in that character's
  -- box: the expiry marks' "goes back to its sender" arrow before the word
  -- Returned, both in the row's quiet ink (textSecondary): it says what the
  -- row IS, not a warning, so neither the warning amber nor the Expiry
  -- marks switch touches it. Where its column cannot hold both, the arrow
  -- alone (RV.FigureText reads the arrow as the text's short form, F.plain).
  -- fs: the string it is drawn in, which sizes the arrow as the expiry
  -- marks are sized. Made once per mark height and ink; registered with the
  -- marked texts, so its measured width carries the arrow's (RV.FateExtra),
  -- again whenever those are let go.
  -- `ground`: "row" on a mail row whose look gives its rows inks of their
  -- own (Theme.ROW; nil in every other look), kept apart from the list's.
  local RET0 = { hex = false, clean = false, byH = {}, short = {}, w = {} }
  local RET_ROW = { hex = false, clean = false, byH = {}, short = {}, w = {} }
  function RV.ReturnedText(fs, ground)
    local T = Th()
    local RET = ground and RET_ROW or RET0
    local hex = T.InkHex("textSecondary", ground)
    local clean = type(T.InkOnLight) == "function" and T.InkOnLight("textSecondary", ground) or false
    if hex ~= RET.hex or clean ~= RET.clean then
      for k in pairs(RET.byH) do RET.byH[k] = nil end
      for k in pairs(RET.short) do RET.short[k] = nil end
      for k in pairs(RET.w) do RET.w[k] = nil end
      RET.hex, RET.clean = hex, clean
    end
    local size
    if fs and fs.GetFont then size = select(2, fs:GetFont()) end
    local h = RV.MarkHeight(size)
    local full = RET.byH[h]
    if not full then
      local r, g, b = T.Ink("textSecondary", ground)
      local esc, w = RV.FateEscape("back", h, r, g, b, clean)
      local word = T.Colorize("textSecondary", L()["STATUS_RETURNED"], ground)
      full = esc and (esc .. word) or word
      RET.byH[h], RET.short[full], RET.w[full] = full, esc or false, w or 0
    end
    local esc = RET.short[full]
    if esc and not F.marked[full] then
      F.marked[full], F.plain[full] = RET.w[full], esc
      F.n = F.n + 1
    end
    return full
  end

  -- The tooltip's line for it: the same arrow, at the tooltip's size and
  -- in its quiet grey (RV.FateTipMark), before the word. Built on hover.
  function RV.ReturnedTip()
    local word = L()["STATUS_RETURNED"]
    local mark = RV.FateTipMark("back")
    return mark and (mark .. word) or word
  end

  -- A remembered mail past its date (Mail Memory's rows): `text`, the word
  -- Expired, in the row's quiet ink, after the expiry mark of what the game
  -- did with it (the bin, deleted; the arrow, sent back), the mark in that
  -- same ink: the row says what happened, not a warning. With the Expiry
  -- marks off, or no fate recorded, the word alone. Where its column cannot
  -- hold both, the word alone (F.plain, as RV.FateText's time). Made once
  -- per mark height, fate and ink, kept in RV.GONE by ground, registered
  -- with the marked texts as ReturnedText's is.
  RV.GONE = { list = { hex = false, clean = false, byH = {} }, row = { hex = false, clean = false, byH = {} } }
  function RV.GoneText(text, fate, fs, ground)
    local T = Th()
    if (fate ~= "back" and fate ~= "gone") or not RV.MarksShown() then
      return T.Colorize("textSecondary", text, ground)
    end
    local G = RV.GONE[ground and "row" or "list"]
    local hex = T.InkHex("textSecondary", ground)
    local clean = type(T.InkOnLight) == "function" and T.InkOnLight("textSecondary", ground) or false
    if hex ~= G.hex or clean ~= G.clean then
      for k in pairs(G.byH) do G.byH[k] = nil end
      G.hex, G.clean = hex, clean
    end
    local size
    if fs and fs.GetFont then size = select(2, fs:GetFont()) end
    local h = RV.MarkHeight(size)
    local set = G.byH[h]
    if not set then
      set = {}
      G.byH[h] = set
    end
    local made = set[fate]
    if not made or made.text ~= text then
      local r, g, b = T.Ink("textSecondary", ground)
      local esc, w = RV.FateEscape(fate, h, r, g, b, clean)
      local word = T.Colorize("textSecondary", text, ground)
      made = { text = text, full = esc and (esc .. word) or word, word = word, w = esc and w or 0 }
      set[fate] = made
    end
    local full = made.full
    if made.w > 0 and not F.marked[full] then
      F.marked[full], F.plain[full] = made.w, made.word
      F.n = F.n + 1
    end
    return full
  end
end

-------------------------------------------------------------
-- The coins
--
-- Gold, silver and copper after a figure (the totals band, History's and
-- Sent's, the rows' coins, the options' drawings, the Send tab), drawn by
-- one builder (Formatting.FormatMoneyIcons) from one set per font: RV.Coins.
--
-- SIZE AND PLACE, by rule from the font the figure is drawn in. A coin's
-- art is as tall as the digits beside it (RV.DIGIT of the font's size; the
-- art fills 14 of the texture's 16 rows, centred, so the texture is that
-- much taller), to the nearest whole unit. Until s49 the texture was the
-- font's size, as the game's own money strings make theirs, and the coin
-- stood taller than its figure (Elliott, 2026-12-24). The client centres an
-- inline texture on its line, but puts the digits on the baseline the face's ascent under the
-- line's top (RV.LineAt), so the digits' middle is off the line's by
-- round(ascent) - (DIGIT + ascent + descent) / 2 of the size, which moves
-- with the size as the baseline rounds: up to 0.9 of a unit up in Friz
-- Quadrata and 0.75 down in Expressway between sizes 9 and 19, 1.1 in
-- Barlow, 3 in HWT Artz. A coin centred on the line sat that far high or
-- low as the text size, the face or the style moved. So the coin is moved
-- by it, whole units by the escape's offset and the rest by the part of the
-- art it draws (Formatting.CoinSet, `low`): its middle on the digits' at
-- every size, in every face RV.FACES knows
-- and in the common proportions for one it does not. It stands
-- COIN_GAP units after the figure (Formatting.COIN_GAP), the texture's
-- own offset, so no space character is needed.
--
-- Nothing is made per call: the face is looked up once per font path
-- (RV.FaceOf), and the set once per (height, drop, gap) and kept
-- (Formatting.CoinSet).
-------------------------------------------------------------

-- What the client draws, measured by fitting the game's own coin art to four
-- of Elliott's screenshots (2026-12-24, .dev/audit/s51-coin): the digits
-- stand on whole pixels, the coin floats: its middle is the line's own,
-- fractions and all. So whole units alone left it up to a pixel off, high
-- one build and low the next; the fraction is the set's `low`.
--
-- fs (a font string, or a font object: anything with GetFont), middle, k ->
-- the coin set for money drawn in its font. `middle`: the string stands on
-- the middle of a row an even number of units tall (the one-line rows), so
-- where a unit is one pixel its line's top is known to fall between two (at
-- 13 units, 0.45 short), and the digits' rounding is counted with the rest.
-- `k`: screen pixels to a unit (RV.PxOf); nil: 1.
function RV.Coins(fs, middle, k)
  local Fm = ns.Core.Formatting
  if not (fs and fs.GetFont) then return Fm.DefaultCoins() end
  local face, size = RV.FaceOf(fs)
  if size <= 0 then size = 12 end
  k = k or 1
  local asc = face[1] * size
  local line = asc + face[2] * size
  local h = floor(RV.DIGIT * size * 16 / 14 + 0.5)
  -- How far the digits' middle stands under the line's.
  local off
  if middle and k == 1 then
    local _, base = RV.LineAt(face, size, 0, 0)
    off = base - RV.DIGIT * size / 2
  else
    off = floor(asc * k + 0.5) / k - RV.DIGIT * size / 2 - line / 2
  end
  local whole = floor(off + 0.5)
  return Fm.CoinSet(h, -whole, Fm.COIN_GAP, off - whole)
end

-------------------------------------------------------------
-- The rows' coins
--
-- The Gold column's choice of how its sums are written (Arrange: the
-- column's options; MailboxUI.GetGoldLook, one choice for every list,
-- asked with the row's arrangement): the letters ("1373g", the default) or the
-- coins the totals band draws, by RV.Coins for the string the sum is drawn
-- in. The figures keep their tones, earned green and spent and C.O.D. red;
-- the coins wear their own colours.
--
-- Nothing is made per row: each text is made once per (coin set, kind,
-- amount, brevity) and kept, the whole of it let go when the inks it was
-- made in move (Theme.InkHex), or where a list's build starts once it holds
-- COIN_MAX texts. The client's string widths leave inline textures out, so
-- a width measured of a coin text has its coins' room added (RV.CoinExtra, from MeasureWith, as RV.FateExtra
-- adds a mark's), unless a one-time probe finds this client counts them.
-------------------------------------------------------------
do
  -- A month of History is a thousand entries, each one sum; the inbox's
  -- and the reading view's fit beside them.
  local COIN_MAX = 1536
  -- The kinds of sum: their ink, and what is written before the figure.
  -- `pre` false is the C.O.D. label, read when a text is made.
  local KIND = {
    earned = { 1, "positive", "" }, cod = { 2, "negative", false }, spent = { 3, "negative", "" },
    gain = { 4, "positive", "+" }, loss = { 5, "negative", "-" },
  }
  -- texts[set][key]: the text; made[text]: the room its coins take across;
  -- n: how many; hexP / hexN: the inks they were made in; counted: whether
  -- this client's widths count inline textures (nil until probed). On a
  -- look's own row ground (Theme.RowGround) the texts are other inks: kept
  -- apart (rowTexts, rowP / rowN), so the rows and the options' drawings
  -- asking in turn do not let each other's go; COIN_MAX bounds both.
  local C = { texts = {}, made = {}, n = 0, hexP = false, hexN = false, counted = nil,
    rowTexts = {}, rowP = false, rowN = false }
  RV.COIN = C

  local function Forget()
    for set in pairs(C.texts) do C.texts[set] = nil end
    for set in pairs(C.rowTexts) do C.rowTexts[set] = nil end
    for text in pairs(C.made) do C.made[text] = nil end
    C.n = 0
  end

  -- How many of `esc` stand in `text`, counted in place.
  local function Count(text, esc)
    local n, at = 0, 1
    while true do
      local i = text:find(esc, at, true)
      if not i then return n end
      n, at = n + 1, i + #esc
    end
  end

  -- coins (a set), kind, amount, brief -> the sum written with its coins in
  -- its tone, made once and kept.
  -- `ground`: "row" on a mail row (Theme.RowGround), nil elsewhere.
  function RV.CoinText(coins, kind, amount, brief, ground)
    local spec = KIND[kind]
    if not (spec and coins) then return nil end
    local T = Th()
    local hexP, hexN = T.InkHex("positive", ground), T.InkHex("negative", ground)
    local texts = C.texts
    if ground then
      texts = C.rowTexts
      if hexP ~= C.rowP or hexN ~= C.rowN then
        Forget()
        C.rowP, C.rowN = hexP, hexN
      end
    elseif hexP ~= C.hexP or hexN ~= C.hexN then
      Forget()
      C.hexP, C.hexN = hexP, hexN
    end
    local byKey = texts[coins]
    if not byKey then
      byKey = {}
      texts[coins] = byKey
    end
    -- The reading in the key: two coins, the largest alone, or a one-line
    -- row's down to its silver or its copper (MailboxUI.GetGoldDown).
    local key = (floor(amount) * 8 + spec[1]) * 4
      + (brief == "silver" and 2 or brief == "copper" and 3 or brief and 1 or 0)
    local text = byKey[key]
    if text then return text end
    local figure = ns.Core.Formatting.FormatMoneyCompactCoins(amount, brief, coins)
    local pre = spec[3] or L()["LABEL_COD"]
    text = T.Colorize(spec[2], pre .. figure, ground)
    -- Full, a text is made and not kept (its coins' room is then found by
    -- RV.CoinExtra from the text): nothing is let go in the middle of a
    -- list's build, only where one starts (RV.CoinTrim).
    if C.n < COIN_MAX then
      byKey[key] = text
      C.made[text] = (Count(figure, coins.gold) + Count(figure, coins.silver) + Count(figure, coins.copper)) * coins.w
      C.n = C.n + 1
    end
    return text
  end

  -- At the start of a list's build: the texts let go if the last ones
  -- filled the record.
  function RV.CoinTrim()
    if C.n >= COIN_MAX then Forget() end
  end

  -- layout (a row's arrangement; nil: the one-line rows'), fs -> the coin
  -- set the rows of that arrangement write their sums with, drawn in `fs`;
  -- nil where they write the letters.
  function RV.RowCoins(layout, fs)
    local UI = ns.MailboxUI
    if not (UI and UI.GetGoldLook) then return nil end
    if UI.GetGoldLook(layout and layout.arrangement) ~= "coins" then return nil end
    local host = fs.GetEffectiveScale and fs or (fs.GetParent and fs:GetParent()) or nil
    return RV.Coins(fs, not (layout and layout.arrangement == "large"), host and RV.PxOf(host) or 1)
  end

  -- fs, text -> the room the coins of a text measured in `fs` take, which
  -- the measure left out: a coin text, or a line holding some (a Larger
  -- row's second line); 0 for any other, or where a probe (a digit with and
  -- without a coin after it, once) finds this client counts them. Called by
  -- MeasureWith only while coin texts exist (C.n > 0); nothing is made but
  -- the probe's one string.
  function RV.CoinExtra(fs, text)
    local w = C.made[text]
    local set
    if not w then
      if not text:find("|TInterface\\MoneyFrame\\UI-", 1, true) then return 0 end
      w = 0
      for pass = 1, 2 do
        for coins in pairs(pass == 1 and C.texts or C.rowTexts) do
          local n = Count(text, coins.gold) + Count(text, coins.silver) + Count(text, coins.copper)
          if n > 0 then w, set = w + n * coins.w, coins end
        end
        if w > 0 then break end
      end
      if w == 0 then return 0 end
    end
    if C.counted == nil then
      if not set then set = next(C.texts) or next(C.rowTexts) end
      if set then
        fs:SetText("0")
        local digit = fs:GetStringWidth() or 0
        fs:SetText("0" .. set.gold)
        local with = fs:GetStringWidth() or 0
        if digit > 0 then C.counted = (with - digit) > set.h / 2 end
      end
    end
    if C.counted then return 0 end
    return w
  end

  -- A coin text -> its coins' room, without a probe (the options' drawings,
  -- which measure their own strings); 0 for any other text.
  function RV.CoinW(text)
    if C.counted then return 0 end
    return C.made[text] or 0
  end
end

-- The rendered width of `text` in `sample`'s font. One hidden string per
-- panel, re-fonted from the sample on every call, so the measurement is taken
-- in exactly the face, size, outline and shadow the row draws in --
-- whatever skin set it.
--
-- One hidden measuring string per sample, re-fonted only when the sample's
-- font changes: a walk alternates between two or three samples, and one
-- shared string was re-fonted on nearly every call. Where the owner counts
-- passes (`_measurePass`, the Mail tab's list), each distinct text is also
-- measured once -- "AH Sold" forty times is one measure -- and kept until
-- the font or the drawing scale changes (see the memo below). A font still
-- loading measures zero, which is never kept, so the next refresh measures
-- again, as it always did.
--
-- While the list's own walk measures (`_measureWalk` is its pass), each
-- sample's font is read once: the walk runs to its end in one go and nothing
-- re-fonts a row inside it. Anywhere else the font is read on every call, as
-- it always was. The memo is one table per string, emptied when it must be
-- rather than made anew.
--
-- A width comes rounded up to the next unit, the room a column keeps;
-- `exact` answers it as the client measured it, for a sum of widths that
-- must land on a position within one string (RV.RecordTwo).
RV.MEMO_MAX = 512

-- At the start of the list's walk: a new measuring generation when the scale
-- the list is drawn at has moved (the window's scale, the game's UI scale),
-- since a string's width in its own units can move with the pixels it lands
-- on. One read and a compare per walk.
function RV.MeasureScale(panel)
  local scale = panel:GetEffectiveScale()
  if scale ~= panel._measureScale then
    panel._measureScale = scale
    panel._measureGen = (panel._measureGen or 0) + 1
  end
end

local function MeasureWith(panel, sample, text, exact)
  text = text or ""
  local strings = panel._measureFor
  if not strings then
    strings = {}
    panel._measureFor = strings
  end
  local fs = strings[sample]
  if not fs then
    fs = panel:CreateFontString(nil, "ARTWORK")
    fs:Hide()
    strings[sample] = fs
  end
  local pass = panel._measurePass
  if pass == nil or panel._measureWalk ~= pass or fs.__pbFontPass ~= pass then
    -- Dressed as the sample is: its face, size and outline, and its drop
    -- shadow, which reaches a unit past the words and so needs that room in
    -- a column. A shadow is drawn only where a font object carries it, so
    -- where the sample wears its object as it is, this string wears it too,
    -- and follows it when it is changed in place; a sample with a font of
    -- its own has it set here. The shadow is in the key with the font, so a
    -- change of it alone is measured again.
    local path, size, flags = sample:GetFont()
    local object = sample.GetFontObject and sample:GetFontObject() or nil
    local shadow = sample.GetShadowOffset and sample:GetShadowOffset() or 0
    local moved = fs.__pbPath ~= path or fs.__pbSize ~= size or fs.__pbFlags ~= flags or fs.__pbShadow ~= shadow
    if path and (moved or fs.__pbObject ~= object) then
      local wears = false
      if object and not fs.__pbOwn then
        local p, s, f = object:GetFont()
        wears = p == path and s == size and f == flags
      end
      if wears then
        if fs.__pbObject ~= object then
          fs:SetFontObject(object)
        elseif moved then
          -- Its object changed in place, which lays out nothing: laid out
          -- again.
          fs:SetText("")
          fs:GetStringWidth()
        end
      elseif moved or not fs.__pbOwn then
        fs:SetFont(path, size, flags or "")
        fs.__pbOwn = true
      end
      fs.__pbPath, fs.__pbSize, fs.__pbFlags, fs.__pbShadow, fs.__pbObject = path, size, flags, shadow, object
      -- Widths taken in the old font: emptied on the next memo read.
      if moved then fs.__pbMemoPass = nil end
    end
    fs.__pbFontPass = pass
  end
  -- A text carrying an expiry mark is measured with the mark (RV.FateExtra),
  -- only while marks exist.
  -- So is one carrying coins (RV.CoinExtra), only while coin texts exist.
  local fate, coin = RV.FATE, RV.COIN
  if pass == nil then
    fs:SetText(text)
    local width = fs:GetStringWidth() or 0
    if fate.n > 0 and width > 0 then width = width + RV.FateExtra(fs, text) end
    if coin.n > 0 and width > 0 then width = width + RV.CoinExtra(fs, text) end
    if exact then return width end
    return ceil(width)
  end
  -- The memo outlives the pass: a width changes only with the font (the
  -- re-font above empties it) or the scale the string is drawn at (the walk
  -- moves `_measureGen`, RV.MeasureScale). A zero -- a font not laid out
  -- yet -- is never kept, and the memo is emptied at RV.MEMO_MAX texts, so
  -- a session of distinct amounts cannot grow it without bound.
  local gen = panel._measureGen or 0
  local memo = fs.__pbMemo
  if not memo then
    memo = {}
    fs.__pbMemo, fs.__pbMemoPass, fs.__pbMemoN = memo, gen, 0
  elseif fs.__pbMemoPass ~= gen or fs.__pbMemoN >= RV.MEMO_MAX then
    for key in pairs(memo) do memo[key] = nil end
    fs.__pbMemoPass, fs.__pbMemoN = gen, 0
  end
  local width = memo[text]
  if not width then
    fs:SetText(text)
    width = fs:GetStringWidth() or 0
    if fate.n > 0 and width > 0 then width = width + RV.FateExtra(fs, text) end
    if coin.n > 0 and width > 0 then width = width + RV.CoinExtra(fs, text) end
    if width > 0 then
      memo[text] = width
      fs.__pbMemoN = fs.__pbMemoN + 1
    end
  end
  if exact then return width end
  return ceil(width)
end

-- Whether a row writes its slot count as the number alone (MailboxUI's
-- "Slots" choice): "4" rather than "4 slots".
function RV.SlotsNumber()
  local UI = ns.MailboxUI
  return UI ~= nil and type(UI.GetSlotsStyle) == "function" and UI.GetSlotsStyle() == "number"
end

-- n, onRow -> the slot count as a row writes it: the number alone where the
-- player chose it and it stands in a one-line row's column (`onRow`), the
-- plural words otherwise -- a two-line row's second line and a tooltip
-- always say "4 slots".
function RV.SlotsText(n, onRow)
  if onRow and RV.SlotsNumber() then return tostring(n) end
  return ns.Plural("COUNT_SLOTS", n)
end

-- The slots column's width for counts up to `most`: the widest any of them
-- is written, every digit the font's widest, in the plural word each count
-- takes -- "4 slots" is wider than "7 slots" in a font whose 4 is wider, and
-- Russian's forms differ in length -- so no count is cut; the number alone
-- where the player chose it (RV.SlotsText). The widest digit and each width
-- are kept per font (a host UI re-fonts after load) and per scale the text
-- is drawn at (the measuring's generation, RV.MeasureScale), and measured
-- again only when either changes; the locale needs a reload to change. A
-- number-only width is kept under -most, so the two styles never read each
-- other's. A font not laid out yet measures nothing, and nothing is kept
-- from it.
RV.DIGITS = { "0", "1", "2", "3", "4", "5", "6", "7", "8", "9" }

function RV.SlotsWidth(panel, sample, most)
  local fit = panel._slotsFit
  if not fit then
    fit = { w = {} }
    panel._slotsFit = fit
  end
  local path, size, flags = sample:GetFont()
  -- The drop shadow too, which MeasureWith measures with.
  local shadow = sample.GetShadowOffset and sample:GetShadowOffset() or 0
  local gen = panel._measureGen or 0
  if fit.path ~= path or fit.size ~= size or fit.flags ~= flags or fit.shadow ~= shadow or fit.gen ~= gen then
    fit.path, fit.size, fit.flags, fit.shadow, fit.gen, fit.digit = path, size, flags, shadow, gen, nil
    for key in pairs(fit.w) do fit.w[key] = nil end
  end
  local number = RV.SlotsNumber()
  local key = number and -most or most
  local width = fit.w[key]
  if width then return width end
  local digit = fit.digit
  if not digit then
    local widest = 0
    for i = 1, #RV.DIGITS do
      local w = MeasureWith(panel, sample, RV.DIGITS[i])
      if w > widest then digit, widest = RV.DIGITS[i], w end
    end
    if not digit then
      local w = MeasureWith(panel, sample, RV.SlotsText(most, true))
      return (w > 0) and max(w, RV.FIGURE_MIN) or 0
    end
    fit.digit = digit
  end
  width = 0
  for n = 1, most do
    local text = RV.SlotsText(n, true):gsub("%d", digit)
    width = max(width, MeasureWith(panel, sample, text))
  end
  -- A lone digit is narrower than any column is drawn: the column stands
  -- at the narrowest (RV.FIGURE_MIN), the count at its right edge.
  if width > 0 then
    width = max(width, RV.FIGURE_MIN)
    fit.w[key] = width
  end
  return width
end

-- The sender column's CEILING, from the four outcome labels in `sample`'s font.
-- The column itself is the widest sender actually listed, up to this: a list
-- of short names gives the subjects the room, and a long name is cut at the
-- same width an auction label needs.
local function SenderColumnWidth(panel, sample)
  local widest = 0
  for _, outcome in pairs(AUCTION_OUTCOME) do
    widest = max(widest, MeasureWith(panel, sample, L()[outcome.key]))
  end
  return min(max(widest + 2, SENDER_MIN), SENDER_MAX)
end

-- (s32 widths) THE COLUMN GROWS WITH THE WINDOW. At the smallest window the
-- column is the widest sender listed up to the labels' ceiling, as it always
-- was. Where the player has made the window wider, a name wider than that
-- ceiling may take half of the added width, never past SENDER_MAX:
--   column = min(widest listed, labels' ceiling + half the width added)
-- With no name wider than the ceiling listed, nothing changes at any width.
--
-- A list's walk measures as it did, up to the ceiling (`cols.sender`); only
-- while the window is wider than its smallest does it go on measuring the
-- names past it (`cols.senderWide`, from MeasureWith's kept widths), once per
-- walk, never per row bound. A row's bind reads the column from the two
-- numbers and the width added (RV.SenderCol): a few comparisons, so a drag
-- moves it with the window and makes nothing. A window made wider than its
-- smallest after a walk that stopped at the ceiling asks for one refresh
-- (RV.SenderResized), coalesced to the next frame.
--
-- Steady while the list stands: the widest name past the ceiling measured
-- since the list was asked anything else is held (cols._hold), so the column
-- does not narrow as the long name's mail is taken. Let go when the width,
-- the view, the search, a filter, the character viewed or the stuck filter
-- changes, and when the mailbox closes (CT.ClearSearch). Under the ceiling
-- the column narrows as rows leave, as before.

-- panel -> the width added past the smallest window, kept on the panel for
-- the binds.
function RV.SenderPast(panel)
  local UI = ns.MailboxUI
  local past = UI and UI.WidthPastMinimum and tonumber((UI.WidthPastMinimum())) or 0
  panel._senderPast = past
  return past
end

-- A walk begins: `cap` is the labels' ceiling (0 while the column is hidden).
-- `past`: the width added to a window other than the Mail tab's (Mail
-- Memory's own); nil reads the Mail tab's (RV.SenderPast).
function RV.SenderBegin(panel, cols, cap, past)
  if past == nil then
    past = RV.SenderPast(panel)
  else
    panel._senderPast = past
  end
  cols.sender, cols.senderWide, cols.senderLabel = 0, 0, cap
  -- How far past the ceiling this walk measures: nowhere at the smallest
  -- window, so the walk is the one it always was there.
  local to = (past > 0 and cap > 0) and SENDER_MAX or 0
  panel._senderTo = to
  panel._senderFull = to > 0
end

-- One listed name's (or label's) width, + 2 as the column keeps it.
function RV.NoteSender(cols, width, cap)
  if cols.sender < cap then cols.sender = min(max(cols.sender, width), cap) end
  if width > cols.senderWide then cols.senderWide = min(width, SENDER_MAX) end
end

-- A walk ends: the hold (above). `view` and `query` say which list it is.
function RV.SenderEnd(panel, cols, view, query)
  local h = cols._hold
  if not h then
    h = { w = 0 }
    cols._hold = h
  end
  local past = panel._senderPast or 0
  if h.past ~= past or h.view ~= view or h.q ~= query or h.gen ~= panel._sfGen or h.alt ~= panel._alt
      or h.all ~= panel._searchAll or h.stuck ~= panel._stuckOnly then
    h.w, h.past, h.view, h.q, h.gen = 0, past, view, query, panel._sfGen
    h.alt, h.all, h.stuck = panel._alt, panel._searchAll, panel._stuckOnly
  end
  local wide = cols.senderWide or 0
  if past <= 0 then return end
  if wide > h.w then
    h.w = wide
  elseif h.w > wide and h.w > (cols.senderLabel or 0) then
    cols.senderWide = h.w
  end
end

-- The mailbox closed: nothing held into the next visit.
function RV.SenderLetGo(panel)
  local cols = panel._cols
  if cols and cols._hold then cols._hold.w = 0 end
  cols = panel._hcols
  if cols and cols._hold then cols._hold.w = 0 end
end

-- cols -> the width a row's sender column is drawn at (above).
function RV.SenderCol(panel, cols)
  local col = cols.sender or 0
  local wide = cols.senderWide or 0
  if wide > col then
    local past = panel._senderPast or 0
    if past > 0 then
      local cap = min(SENDER_MAX, (cols.senderLabel or col) + floor(past / 2))
      if cap > col then col = min(wide, cap) end
    end
  end
  return col
end

-- The list's width moved: the width added is read again, and a list last
-- walked at the smallest window, now wider, is walked once more so its
-- names past the ceiling are known.
function RV.SenderResized(panel)
  local was = panel._senderPast or 0
  local past = RV.SenderPast(panel)
  if past > 0 and was <= 0 and not panel._senderFull and CT.RequestRefresh then
    CT.RequestRefresh(panel)
  end
end

-- The spots an anchor can take, by number: a row re-bound where it already
-- stands -- nearly every bind -- is then left alone without comparing a
-- string or re-anchoring anything.
RV.POINTS = { "LEFT", "RIGHT", "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT" }

-- region -> anchored to its row at POINTS[point], x, y. Everything that
-- anchors a column region goes through here, so the remembered spot is
-- always the region's real one.
function RV.Anchor(row, region, point, x, y)
  if region.__pbAt == point and region.__pbAtX == x and region.__pbAtY == y then return end
  region.__pbAt, region.__pbAtX, region.__pbAtY = point, x, y
  local name = RV.POINTS[point]
  region:ClearAllPoints()
  region:SetPoint(name, row, name, x, y)
end

-- The arrange mode's pointer on a row with no lanes to mark (the other
-- window's rows, or a figure standing in the subject's room): a soft accent wash
-- around what the row draws of the column being moved or chosen, so the
-- column its heading stands for is found in the list at a glance. On a
-- texture of the row's own, made on first use; nil takes it away, and with
-- it whatever else the mode marked on the row.
function RV.Wash(row, target)
  local wash = row.__pbWash
  if not target then
    if wash then wash:Hide() end
    -- And what the mode marked on it (Core/Arrange.lua, AR.MarkRow).
    local marks = row.__pbMarks
    if marks and marks.on then
      local A = ns.Arrange
      if A and A.UnmarkRow then A.UnmarkRow(row) end
    end
    return
  end
  if not wash then
    wash = row:CreateTexture(nil, "BACKGROUND", nil, 3)
    row.__pbWash = wash
  end
  local r, g, b = Th().GetAccent()
  wash:SetColorTexture(r, g, b, 0.22)
  wash:ClearAllPoints()
  wash:SetPoint("TOPLEFT", target, "TOPLEFT", -3, 2)
  wash:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", 3, -2)
  wash:Show()
end

-- The room a mail row's marks take at its right end, inside its trailing
-- inset: the delete mark on a read mail, with the small gap before it; on
-- a one-line row (`compact`) the smaller one. The stuck mark takes the read
-- mark's place (RV.PaintDot) and needs none. Every other number the rows
-- read for it comes from here. A two-line row keeps it clear of its text,
-- and so does a packed one-line row, whose figures close up against the
-- mark as they close up against the edge: each packed row is its own. A
-- one-line row in columns draws the mark over the end of its last column's
-- box and stands its columns where every other row does (RV.MarkReserve).
function RV.MarkRoom(compact, delete)
  if not delete then return 0 end
  return (compact and ROW_DELETE_COMPACT or ROW_DELETE) + Th().Metrics.tightGap
end

-- How much further in than its trailing inset every one-line row of the
-- Mail tab's list stands its outermost column while the rows stand in
-- columns, so that the delete mark a read mail draws over the end of the
-- last column's box never covers what that column draws on a row that
-- carries it: the mark's room where some row the list shows carries the
-- mark (`any`) AND draws something in the outermost column with a lane
-- after the subject, else none. A figure no mail listed has takes no lane;
-- a graphic or the sender always draws; a figure only on a marked row that
-- has it (`has[id]`, from the list's walk). One answer for the whole list,
-- applied to every row alike, so a row with the mark keeps its lanes and
-- its gold stands under the gold above it. The subject standing last needs
-- none: a marked row's is only cut short of the mark (RV.Place, s.markEnd),
-- where it starts unmoved. No other column reaches the mark: the one
-- inside the last starts a gap and a lane (at least FIGURE_MIN) in, clear
-- of it by as much as a row's text always was. `layout`: the arrangement;
-- `cols`: the figures' list-wide widths. Nothing is made.
function RV.MarkReserve(layout, cols, has, any, compact)
  if not any then return 0 end
  local least = RV.FIGURE_MIN
  for i = #layout, 1, -1 do
    local id = layout[i].id
    if id == "subject" then break end
    if layout[i].shown then
      if not RV.FIGURE[id] then return RV.MarkRoom(compact, true) end
      if (cols[id] or 0) >= least then return has[id] and RV.MarkRoom(compact, true) or 0 end
    end
  end
  return 0
end

-- A placement table for RV.Place, one per list, reused for every row it binds;
-- laneX and laneW are where RV.Place publishes the list's lanes; held and
-- roomX are the rooms it keeps while the arrange mode is open over the list;
-- owner and fonts where its packed rows measure their figures (RV.MeasureIn).
function RV.NewSpec()
  return { el = {}, size = {}, text = {}, w = {}, laneX = {}, laneW = {}, held = {}, roomX = {},
    fonts = {}, owner = false }
end

-- Where the read mark stands before the subject, `x` being where its column
-- begins on a row whose first column begins at `left`. Leading the row, it
-- is centred between the row's left edge and the line before the next
-- column -- the arrange mode's lane line, in the middle of the gap between
-- the two -- and that line stands as far from the next column as the line
-- after that column does from it, half a house gap: so the dot and the
-- icon after it are each centred in their column. Elsewhere it sits in the
-- gap before the next column, as a bullet does.
function RV.DotX(x, left, gap)
  if x ~= left then return x - 3 end
  local line = x + ROW_INDICATOR + 2 - 1 - floor(gap / 2)
  return floor((line - (ROW_INDICATOR - 1)) / 2)
end

-- The read mark's soft shadow (Theme.GLYPHS "dot-shadow"): black at a low
-- alpha, behind the dot and a unit under it, shown and hidden with it at the
-- end of every RV.Place. Made once with the row; nil where the art is
-- missing.
RV.SHADE_ALPHA = 0.5

function RV.ShadeDot(row)
  local dot, T = row.Indicator, Th()
  local shade = dot and T.Glyph and T.Glyph(row, "dot-shadow", nil, "ARTWORK") or nil
  if not shade then return end
  shade:SetDrawLayer("ARTWORK", -1)
  shade:SetVertexColor(0, 0, 0, RV.SHADE_ALPHA)
  shade:SetPoint("CENTER", dot, "CENTER", 0, -1)
  shade:SetShown(dot:IsShown())
  dot.__pbShade = shade
end

-- The read mark's paint for the mail a row is bound to: its colour, read
-- or unread -- or, on a mail the server refused (stuck), none. There a
-- warning triangle stands in the dot's place: the row's `el.stuck`,
-- anchored to the dot's centre when the row is made and shown by RV.Place
-- where the dot is. The dot keeps its place, so the column, its lane and
-- the arrange mode's grip on it are the same on every row; it is just not
-- drawn. A shape, not a colour, so it reads colour-blind and on a window
-- faded near to nothing. A stuck mail has been tried, so it is read: the
-- dot there only ever said so.
function RV.PaintDot(dot, read, stuck, ground)
  if stuck then
    dot:SetVertexColor(1, 1, 1, 0)
  else
    Th().SetColor(dot, read and "read" or "unread", ground)
  end
end

-- The sender's colour for the mail a row (or the reading pane) is bound to:
-- a player whose class Postbox knows -- one of the player's own characters,
-- or a friend, guildmate or contact the address book has learned
-- (ContactService.ClassOf) -- in that class's colour; anyone else (an NPC,
-- a stranger), and an auction outcome, whose words carry their own tone, in
-- the plain text colour the subject beside it wears (the "value" role's).
-- The sender's colours are the classes' and the outcomes', so a name with
-- no class known wears none: never the accent, which would read as one.
-- `sender` is the mail's own, nil where the column says something else;
-- `realm` the box's realm (nil: the one being played). The class the string
-- wears is kept on it (false: plain) and the colour written only when that
-- changes, so a pooled row bound to somebody else next never keeps the last
-- one's colour, and an unknown sender costs one lookup and no write after
-- the string's first. The colour is the player's UI's where it keeps class
-- colours of its own (ContactService.ClassColour); when that palette
-- changes, ContactService repaints the strings it was told wear one
-- (CS.WearClass), so a bind with the same class still skips the write.
-- `ground`: "row" on a mail row (Theme.RowGround), whose look may give the
-- class colour an ink of its own there (Theme.SetRowInks). A class colour
-- put through those inks is marked so (__pbRowInk), and ContactService
-- repaints it through them too; a string painted any other way loses the
-- mark (nil in every look without row inks).
function RV.PaintSender(fs, sender, realm, ground)
  if not fs then return end
  local CS = ns.ContactService
  local token = (sender and CS and CS.ClassOf) and CS.ClassOf(sender, realm) or false
  if token == fs.__pbClass then return end
  local r, g, b
  if token and CS.ClassColour then r, g, b = CS.ClassColour(token) end
  local T = Th()
  if r then
    fs.__pbClass = token
    local rows = ground and T._rowInks
    if rows then r, g, b = rows.RGB(r, g, b) end
    if rows or fs.__pbRowInk then fs.__pbRowInk = rows and true or nil end
    T.SetTextRGB(fs, r, g, b)
  else
    fs.__pbClass = false
    if fs.__pbRowInk then fs.__pbRowInk = nil end
    T.SetColor(fs, T.TextRoles.value.color, ground)
  end
  if CS and CS.WearClass then CS.WearClass(fs, fs.__pbClass or nil) end
end

-- What a graphic takes from the text area: the dot sits in the gap before
-- its neighbour on the left of the subject, as a bullet does -- two in from
-- the icon, as the dot has always stood -- and takes a gap like any other
-- column on the right.
function RV.Footprint(id, before, size, gap)
  if id == "read" then return before and (ROW_INDICATOR + 2) or (ROW_INDICATOR - 1 + gap) end
  return (size.icon or 0) + gap
end

-- THE placement of a mail row's columns, and the only one: the Mail tab's
-- two row sizes, History's rows and Mail Memory's all come through here, so
-- a column the player moves moves in every list that follows the same
-- arrangement at once (History follows its own: s.layout).
--
-- The row is read in the arrangement's order and split at the subject --
-- the one column with no width of its own, which takes what the others
-- leave. What stands before it stands from the left edge; what stands
-- after it from the right edge inward, so every row ends on the same edge.
-- Then the player's choice (Row layout, RV.LinedUp):
--   Columns    a figure the arrangement shows keeps its column on every
--              row, so gold stands under gold, and the subjects start on
--              one line. A lane this mail leaves empty is kept and not
--              drawn, and the subject runs on through the empty lanes after
--              it, up to the first thing the mail has. A figure with no
--              lane in the list -- hidden by the arrangement but shown on
--              this row anyway (`force`), or left no room by the lanes
--              further out in a narrow list -- takes the subject's room
--              next to it on its own side, within the row's share, and no
--              lane moves for one row.
--   Packed     each row is its own: a figure takes only the width of what
--              this mail's own figure says (RV.OwnWidth), not its column's,
--              and one this mail does not have takes NO room. What stands
--              before the subject packs from the left edge and what stands
--              after it from the right edge inward, each a gap from the
--              next, so a mail's figures sit together at the edge on their
--              side of the subject and the subject has all the room they
--              leave. One rule for any arrangement; the graphics and the
--              sender close up with the figures, and the gaps between
--              columns and at the edges are the same as in Columns.
-- The figures together may claim at most `share` of the text area: the
-- sender and the subject are what a mailbox is scanned by.
--
-- The two-line row -- the Mail tab's Larger mail rows, which follow an
-- arrangement of their own (RV.LargeLayout) -- keeps the arrangement's
-- order on each line: the icon and the dot keep their side, the sender and
-- the subject share the first line in their order, or the sender is written
-- into the second line among the figures where a figure stands between the
-- two (RV.SenderLine), and the figures are written out in theirs on the
-- second. It has no columns to line up, and is placed the same either way.
-- While the arrange mode is open over it, it records where each part
-- stands (RV.RecordTwo) and keeps rooms for its header's pegs.
--
-- While a one-line row is lined up, each column's lane is published into
-- the spec as it is placed, in units from the row's left edge: s.laneX[id],
-- s.laneW[id], for every column this list has. A lane is what the column
-- draws in -- its content -- and nothing more: the arrange mode's column
-- boxes are drawn from the lanes by one rule of its own (Core/Arrange.lua,
-- AR.CellBox), which gives the row's edge insets to the columns at its
-- ends. The subject's is its own room, before it runs on; a column with no
-- room is 0 wide where it would stand. One row's lanes are its whole
-- list's -- every row of a list in columns has the same trailing room, a
-- read mail's delete mark drawing over its last column (RV.MarkReserve) --
-- so a binder may set s.publish before each pass, and only the first row
-- placed publishes. Packed, a row's figures are its own and nothing is
-- published: the arrange mode's header is then a strip of chips that
-- stands on no lanes (Core/Arrange.lua), and a row stands in the mode as it
-- does out of it.
--
-- While the arrange mode is open over a list in columns, whatever its
-- header shows has room in the row too: a hidden column (its peg) and a
-- shown figure with no lane in the list (its narrow heading) each keep an
-- empty lane where the arrangement puts them, as wide as makes the column's
-- box the heading's own width (RV.RoomWidth), and the row's content steps
-- aside by that room. So the headings beside it and their cells end at its
-- edges. The rooms are the list's (s.held, the room's width by column),
-- placed like any column (s.roomX, where this row keeps each), and a
-- subject never runs on through one. A packed row keeps none, and out of
-- the mode no row keeps any.
--
-- `s` (RV.NewSpec, reused):
--   width, left, trail, gap   the row's width; where its first column may
--                             start; what its trailing inset takes (with
--                             its marks, RV.MarkRoom, but on a one-line
--                             row in columns); the step
--   markEnd                   a one-line row's delete mark: no text of the
--                             row runs nearer its right edge than this
--                             (nil: none)
--   layout                    the arrangement the row follows (nil: the
--                             mail rows', RV.Layout; History's rows are
--                             handed their own)
--   el[id]                    the region drawing each column (nil: this list
--                             has no such column); el.detail the second line;
--                             el.stuck the warning triangle anchored to the
--                             read mark (RV.PaintDot)
--   stuck                     true: this mail is stuck, and el.stuck shows
--                             where the read mark stands
--   markW                     the room every row keeps before its subject's
--                             text for the quality mark (RV.NameMarkRoom;
--                             nil: none); inside the subject's own room, so
--                             its lane and every other column stay put
--   evenDot                   a one-line row's read mark, leading it,
--                             stands as far from the row's left edge as
--                             from the column after it (nil: RV.DotX's
--                             place); for a list whose rows start at its
--                             edge (Mail Memory's window)
--   size.icon                 the icon's width
--   cols[id], senderCol       the figures' list-wide widths; the sender's
--   text[id]                  what each text column says (a figure nil: this
--                             mail does not have it)
--   share                     the figures' cap (nil: none)
--   owner, fonts              packed: the frame the list's walk measured its
--                             figures with, and the string each was measured
--                             in, by id (RV.MeasureIn, RV.OwnWidth)
--   force                    a hidden figure this row shows anyway (a C.O.D.
--                             price always shows)
--   two, top, bottom          the two-line row, and its lines' offsets
--   detailText                the second line
--   focus                     the column the arrange mode points at
--   laneX[id], laneW[id]      written here: each column's lane (above)
--   held[id], roomX[id]       written here while arranging: each room's
--                             width, and where this row keeps it (above)
--   publish                   true: the next row placed publishes, the rest
--                             of the pass not; nil: every row does
-- The sender written into its width: cut with an ellipsis where it does
-- not fit, as ever -- unless the row has a `bare` form (a Sent row: the
-- recipient without another realm), which is shown instead, so a realm is
-- what gives way and the name stays whole.
function RV.FitSender(region, width, text, bare)
  local T = Th()
  if T.FitText(region, width, text, region) and bare and bare ~= text then
    T.FitText(region, width, bare, region)
  end
end

-- s, region, width -> what a First name / Last name row writes in `width`:
-- the whole name, else its short form, else the half (RV.Firsts.Flex).
function RV.FlexSender(s, region, width)
  local FN = RV.Firsts
  if FN.Width(region, s.flexFull) <= width then return s.flexFull end
  local short = s.flexShort
  if short and FN.Width(region, short) <= width then return short end
  return s.text.sender
end

function RV.Place(row, s)
  local layout = s.layout or RV.Layout()
  local T = Th()
  local el, text, cols, size, w = s.el, s.text, s.cols or {}, s.size, s.w
  local gap, two, force = s.gap, s.two, s.force
  -- Lanes are a one-line row's: the two-line row writes its figures out.
  local lanes = not two and RV.LinedUp()
  -- s44 f197 T04: a count where the slots stand ("× 107", s.times: a
  -- remembered tally's, an AH Ended line's) starts at its lane's left edge,
  -- one under another; slots stay right-justified, and so does everything
  -- packed or on two lines. Rows are reused: set only when it changes.
  do
    local fs = el.slots
    local left = (lanes and s.times) or nil
    if fs and fs.__pbCountLeft ~= left then
      fs:SetJustifyH(left and "LEFT" or "RIGHT")
      fs.__pbCountLeft = left
    end
  end
  local publish = lanes and s.publish ~= false
  local laneX, laneW = s.laneX, s.laneW
  if publish then
    if s.publish then s.publish = false end
    if not laneX then
      laneX, laneW = {}, {}
      s.laneX, s.laneW = laneX, laneW
    end
  end
  local n = #layout
  local at = n
  for i = 1, n do
    if layout[i].id == "subject" then at = i break end
  end

  -- While the arrange mode is open over the list this row stands in, the
  -- rooms its header's pegs and narrow headings keep (above), lined up. A
  -- two-line row keeps rooms only for what its header stands over: a hidden
  -- graphic, the whole row's height, and a hidden sender on its first line
  -- (below). A packed row keeps none: it stands as it does out of the mode.
  local held
  local Arr = ns.Arrange
  if (lanes or two) and Arr and Arr.host and Arr.StandWidth and Arr.HEAD and s.held then
    local list = Arr.host.List and Arr.host.List()
    if list and row:GetParent() == list then held = s.held end
  end

  -- The graphics' footprint on both sides, and so the text area between;
  -- the pegs' rooms come out of it as well.
  local fixed = 0
  for i = 1, n do
    local id = layout[i].id
    if layout[i].shown and el[id] and (id == "read" or id == "icon") then
      fixed = fixed + RV.Footprint(id, i < at, size, gap)
    end
    if held then
      local r = nil
      if el[id] and not layout[i].shown and id ~= "subject" and (not two or id == "read" or id == "icon") then
        r = RV.RoomWidth(s, layout, i, at, Arr.StandWidth(id, true), Arr.HEAD.GAP)
      end
      held[id] = r
      if r then fixed = fixed + r + gap end
    end
  end
  local textWidth = max(s.width - s.left - s.trail - fixed, 60)

  -- The figures' widths: those after the subject from the edge in, then
  -- those before it, out of one allowance. Lined up, a figure the
  -- arrangement shows has its column's width whether this mail has it or
  -- not; a hidden one forced onto this row is left to the subject's room
  -- (below). Packed, on either side, only what the mail has, as wide as its
  -- own text is (RV.OwnWidth); cut short by the allowance, it gives up its
  -- place only where that leaves it narrower than a column is ever drawn.
  -- While a marked time is listed, its mark is room beyond the figures'
  -- share (cols.timeMark), so the time's column widens rather than being
  -- left the narrow end of the share (RV.FateMarkW).
  local room = s.share and min(floor(textWidth * s.share) + (cols.timeMark or 0), textWidth) or textWidth
  local used = 0
  -- The narrowest a figure's column may be drawn (RV.FIGURE_MIN).
  local least = RV.FIGURE_MIN
  -- Lined up: whether a figure the row may show has no lane (below).
  local laneless = lanes and force ~= nil and not layout.shown[force]
  for pass = 1, 2 do
    local from, to, step = n, at + 1, -1
    if pass == 2 then from, to, step = 1, at - 1, 1 end
    for i = from, to, step do
      local id = layout[i].id
      if RV.FIGURE[id] and el[id] then
        local width = 0
        if (layout[i].shown or (force == id and not lanes)) and not two then
          if lanes then
            width = min(cols[id] or 0, room - used)
            if width < least or RV.TimeShort(cols, id, width) then
              if (cols[id] or 0) >= least then laneless = true end
              width = 0
            end
          elseif text[id] ~= nil then
            local own = RV.OwnWidth(s, id)
            width = min(own, room - used)
            if width < own and width < least then width = 0 end
          end
        end
        w[id] = width
        if width > 0 then used = used + width + gap end
        -- While arranging, lined up: a shown figure with no lane keeps the
        -- room of its narrow heading.
        if held and not two and layout[i].shown and width <= 0 then
          local r = RV.RoomWidth(s, layout, i, at, Arr.StandWidth(id, false), Arr.HEAD.GAP)
          held[id] = r
          used = used + r + gap
        end
      end
    end
  end

  local lineWidth = max(textWidth - used, 40)
  local senderShown = layout.shown.sender and el.sender ~= nil
  local senderW = senderShown and min(s.senderCol or SENDER_MIN, floor(lineWidth / 2)) or 0
  -- Sent's names are never cut (HV.SentWho): a realm is shown within half
  -- the line, and past that the column takes what its longest name needs
  -- without a realm from the subject, down to the subject's own floor
  -- (below), which ellipsizes.
  if senderShown and s.senderLeast and s.senderLeast > senderW then
    senderW = min(s.senderLeast, lineWidth - gap - 20)
  end
  local subjectW = max(lineWidth - (senderShown and (senderW + gap) or 0), 20)
  -- WoW Forever's First name / Last name: the most of the name this width
  -- holds (RV.Firsts.Flex).
  if senderShown and s.flexFull then text.sender = RV.FlexSender(s, el.sender, senderW) end

  local focus, target = s.focus, nil
  -- What this row's own figures take, lined up (below).
  local drawn = 0
  local x = s.left
  -- s.evenDot: how much further in a leading read mark and what follows it
  -- stand (below), out of the subject's room.
  local lead = 0
  for i = 1, at - 1 do
    local id = layout[i].id
    local region = el[id]
    if region then
      local placed = false
      local lx, lw = x, 0
      if layout[i].shown or force == id then
        if id == "read" then
          lx, lw = RV.DotX(x, s.left, gap), ROW_INDICATOR - 1
          -- A list whose rows start right at its edge (s.evenDot, Mail
          -- Memory's window): a mark leading the row stands as far from
          -- that edge as from the column after it, which keeps its gap from
          -- the mark; the columns before the subject move in with it, and
          -- the subject gives up the room.
          if s.evenDot and x == s.left and not two then
            lead = max(x + ROW_INDICATOR + 2 - lw - 2 * lx, 0)
            lx = lx + lead
          end
          RV.Anchor(row, region, 1, lx, 0)
          x = x + ROW_INDICATOR + 2 + lead
          placed = true
        elseif id == "icon" then
          RV.Anchor(row, region, 1, x, 0)
          lw = size.icon or 0
          x = x + (size.icon or 0) + gap
          placed = true
        elseif two then
          placed = nil  -- a name, on the first line below
        elseif id == "sender" then
          RV.Anchor(row, region, 1, x, 0)
          RV.FitSender(region, senderW, text.sender, s.senderBare)
          lw = senderW
          x = x + senderW + gap
          placed = true
        elseif (w[id] or 0) > 0 then
          -- Lined up, a lane this mail leaves empty is kept, not drawn.
          placed = not (lanes and text[id] == nil)
          if placed then
            RV.Anchor(row, region, 1, x, 0)
            T.FitText(region, w[id], RV.FigureText(s, id, w[id]), nil)
            drawn = drawn + w[id] + gap
          end
          lw = w[id]
          x = x + w[id] + gap
        end
      end
      local r = held and held[id]
      if r then
        lx, lw = x, r
        x = x + r + gap
        s.roomX[id] = lx
      end
      if publish then laneX[id], laneW[id] = lx, lw end
      if placed ~= nil then
        region:SetShown(placed)
        if placed and id == focus then target = region end
      end
    end
  end
  if lead > 0 then subjectW = max(subjectW - lead, 20) end

  local edge = s.trail
  for i = n, at + 1, -1 do
    local id = layout[i].id
    local region = el[id]
    if region then
      local placed = false
      local from, lw = edge, 0
      if layout[i].shown or force == id then
        if id == "read" then
          RV.Anchor(row, region, 2, -edge, 0)
          lw = ROW_INDICATOR - 1
          edge = edge + ROW_INDICATOR - 1 + gap
          placed = true
        elseif id == "icon" then
          RV.Anchor(row, region, 2, -edge, 0)
          lw = size.icon or 0
          edge = edge + (size.icon or 0) + gap
          placed = true
        elseif two then
          placed = nil
        elseif id == "sender" then
          RV.Anchor(row, region, 2, -edge, 0)
          RV.FitSender(region, senderW, text.sender, s.senderBare)
          lw = senderW
          edge = edge + senderW + gap
          placed = true
        elseif (w[id] or 0) > 0 then
          placed = not (lanes and text[id] == nil)
          if placed then
            RV.Anchor(row, region, 2, -edge, 0)
            T.FitText(region, w[id], RV.FigureText(s, id, w[id]), nil)
            drawn = drawn + w[id] + gap
          end
          lw = w[id]
          edge = edge + w[id] + gap
        end
      end
      local r = held and held[id]
      if r then
        from, lw = edge, r
        edge = edge + r + gap
        s.roomX[id] = s.width - from - r
      end
      if publish then laneX[id], laneW[id] = s.width - from - lw, lw end
      if placed ~= nil then
        region:SetShown(placed)
        if placed and id == focus then target = region end
      end
    end
  end

  local subject, sender, detail = el.subject, el.sender, el.detail
  -- The quality mark's room before the subject's text, on every row
  -- ("Before the name"): part of the subject's room, lane and all.
  local mw = s.markW or 0
  if publish then laneX.subject, laneW.subject = x, subjectW end
  -- Where a one-line row's subject starts and how far it runs.
  local sx, run
  if not two then
    sx, run = x, subjectW
    if lanes then
      -- The subject runs on through the lanes next to it that this mail
      -- leaves empty, up to the first thing it has; a lane with no room
      -- takes none, and a room the arrange mode keeps stops it.
      for i = at + 1, n do
        local id = layout[i].id
        if held and held[id] then break end
        if el[id] and layout[i].shown then
          if not RV.FIGURE[id] then break end
          local width = w[id] or 0
          if width > 0 then
            if text[id] ~= nil then break end
            run = run + width + gap
          end
        end
      end
    end
    -- A row carrying a delete mark: the subject stops short of it,
    -- wherever it would have run (RV.MarkReserve keeps the columns clear).
    local markEnd = s.markEnd
    if markEnd and sx + run > s.width - markEnd then run = max(s.width - markEnd - sx, 20) end
    if lanes then
      -- A figure with no lane in this list that this row has -- one the
      -- arrangement hides but the row shows anyway (a C.O.D. price), or one
      -- the lanes further out left no room -- stands in the subject's room,
      -- next to the subject on its own side and in its own order, so no lane
      -- moves for one row. The row's own figures still claim no more than
      -- their share, as packed rows' do.
      for pass = 1, laneless and 2 or 0 do
        local from, to, step = n, at + 1, -1
        if pass == 2 then from, to, step = 1, at - 1, 1 end
        for i = from, to, step do
          local id = layout[i].id
          local region = el[id]
          if region and RV.FIGURE[id] and (w[id] or 0) == 0 and text[id] ~= nil
              and (layout[i].shown or force == id) then
            local width = min(cols[id] or 0, room - drawn, run - gap - 20 - mw)
            if width >= least and not RV.TimeShort(cols, id, width) then
              run = run - width - gap
              drawn = drawn + width + gap
              if pass == 2 then
                RV.Anchor(row, region, 1, sx, 0)
                sx = sx + width + gap
              else
                RV.Anchor(row, region, 1, sx + run + gap, 0)
              end
              T.FitText(region, width, RV.FigureText(s, id, width), nil)
              region:Show()
              if id == focus then target = region end
            end
          end
        end
      end
    end
    RV.Anchor(row, subject, 1, sx + mw, 0)
    RV.FitSubject(row, subject, run - mw, text.subject)
    subject:Show()
    -- Not drawn, so nothing of it was cut: what a two-line bind cut of the
    -- line last is not this row's tooltip's any more.
    if detail then
      detail:Hide()
      detail.__pbOverflowText = nil
    end
    -- The two-line row's figures live on its second line; this row's are
    -- columns, placed above.
    if row.__pbTwo then row.__pbTwo.on = false end
  else
    -- The names share the first line in their order; the figures are the
    -- second line's, in theirs. A figure's column region stands down.
    for id in pairs(RV.FIGURE) do
      if el[id] then el[id]:Hide() end
    end
    local top = s.top or 0
    -- The sender stands on the first line, before the subject or at its
    -- end, or on the second line (RV.SenderLine), written into it among
    -- the figures by the binder, the subject then having the first line
    -- to itself. Hidden on the first line while the arrange mode is open
    -- over the list, it keeps a room there for its peg (Core/Arrange.lua),
    -- and the subject steps aside by just that room.
    local second = el.sender ~= nil and RV.SenderLine(layout) == 2
    local before = RV.IndexOf(layout, "sender") < at
    local room = 0
    if held and el.sender and not layout.shown.sender and not second then
      room = max(Arr.StandWidth("sender", true) + Arr.HEAD.GAP - gap, 1)
    end
    local subX = x
    if senderShown and not second then
      if before then
        RV.Anchor(row, sender, 3, x, top)
        RV.FitSender(sender, senderW, text.sender, s.senderBare)
        subX = x + senderW + gap
        RV.Anchor(row, subject, 3, subX + mw, top)
      else
        RV.Anchor(row, subject, 3, x + mw, top)
        RV.Anchor(row, sender, 4, -edge, top)
        RV.FitSender(sender, senderW, text.sender, s.senderBare)
      end
      sender:Show()
    else
      if sender then sender:Hide() end
      -- Written into the second line, or hidden, the name is not the first
      -- line's to cut: what the first line cut of it last is not this row's
      -- any more.
      if sender then sender.__pbOverflowText = nil end
      subjectW = max(lineWidth - ((room > 0) and (room + gap) or 0), 20)
      if room > 0 and before then subX = x + room + gap end
      RV.Anchor(row, subject, 3, subX + mw, top)
    end
    RV.FitSubject(row, subject, subjectW - mw, text.subject)
    subject:Show()
    if detail then
      RV.Anchor(row, detail, 5, x, s.bottom or 0)
      T.FitText(detail, textWidth, s.detailText or "", detail)
      -- FitText's width leaves an expiry mark out (RV.FateExtra): a line
      -- carrying one is measured again with it, and one the client will
      -- cut keeps its whole text for the tooltip. Only while marks exist;
      -- the same for coins (RV.CoinExtra).
      if (RV.FATE.n > 0 or RV.COIN.n > 0) and detail.__pbOverflowText == nil and row.panel and s.detailText
         and s.detailText:find("|T", 1, true) and MeasureWith(row.panel, detail, s.detailText, true) > textWidth then
        detail.__pbOverflowText = s.detailText
      end
      detail:Show()
    end
    if focus == "sender" and senderShown then target = second and detail or sender end
    if RV.FIGURE[focus] and layout.shown[focus] then target = detail end
    -- While the arrange mode is open over the list, where each part stands
    -- on this row, for its header and its marks.
    if held then
      RV.RecordTwo(row, s, layout, x, edge, textWidth, subX, subjectW, second, before, room, senderW)
    elseif row.__pbTwo then
      row.__pbTwo.on = false
    end
  end
  if focus == "subject" then target = subject end
  -- A hidden sender is fitted nowhere: nothing of it is cut on this row.
  if not senderShown and sender then
    sender:Hide()
    sender.__pbOverflowText = nil
  end
  -- While the arrange mode points at a column the rows show it
  -- (Core/Arrange.lua, AR.MarkRow): its lane, the subject's run, the column
  -- in the hand. Otherwise nothing is marked.
  local A = focus and ns.Arrange
  if A and A.MarkRow then
    A.MarkRow(row, s, target, lanes, x, subjectW, sx, run)
  else
    RV.Wash(row, target)
  end
  -- The read mark's shadow goes where the mark went, and with it: placed,
  -- hidden, or in the arrange mode's hand. On a stuck mail the warning
  -- triangle is shown where the mark is, and the shadow is not: the disc
  -- is the dot's size, and behind a larger triangle it shows only as a
  -- smudge beside its apex.
  local dot = el.read
  if dot then
    local on = dot:IsShown()
    local stuck = on and s.stuck == true
    local warn = el.stuck
    if warn then warn:SetShown(stuck) end
    local shade = dot.__pbShade
    if shade then shade:SetShown(on and not stuck) end
  end
  -- The quality mark before the name goes with the name: drawn, or in the
  -- arrange mode's hand.
  local named = row.QualityName
  if named then named:SetShown(named.__pbOn == true and subject:IsShown()) end
  -- And the mark after a shortened name (RV.FitSubject) the same way.
  local tail = row.QualityTail
  if tail then tail:SetShown(tail.__pbOn == true and subject:IsShown()) end
end

-- Where each part of a two-line row stands, recorded by RV.Place while the
-- arrange mode is open over the list (Core/Arrange.lua reads it for the
-- two-line header, the row's marks and what a press on the row takes), in
-- units from the row's left edge: rec.x[id], rec.w[id] for a graphic (its
-- art, or the room it keeps hidden, rec.room[id]), the sender on the first
-- line (its column, or its room) and the subject (its own room); rec.t0 and
-- rec.t1, where the text between the graphics begins and ends; rec.sender,
-- the line the sender stands on (0: the list has none); and the second
-- line's segments, one per figure and the sender written into it, in the
-- order they are written, each where the line draws it (measured when the
-- line or its font changes) and cut where the line is cut. Made with the row the first
-- time it is placed so and refilled in place; the first row placed in a
-- pass publishes its record (s.twoRec), or the first without a delete mark
-- after it, which moves what stands at the row's right end.
function RV.RecordTwo(row, s, layout, x, edge, textWidth, subX, subW, second, before, room, senderW)
  local rec = row.__pbTwo
  if not rec then
    rec = { on = false, x = {}, w = {}, room = {}, t0 = 0, t1 = 0, width = 0, sender = 0, marked = false,
      segN = 0, segId = {}, segX = {}, segW = {},
      segText = false, segCount = 0, segPath = false, segSize = false, segFlags = false, segOff = {}, segLen = {} }
    row.__pbTwo = rec
  end
  local el, held = s.el, s.held
  local rx, rw, rroom = rec.x, rec.w, rec.room
  rec.on, rec.width, rec.t0, rec.t1 = true, s.width, x, s.width - edge
  rec.marked = (s.trail or 0) > (s.left or 0) + 0.5
  for i = 1, #layout do
    local id = layout[i].id
    rx[id], rw[id], rroom[id] = nil, nil, nil
    local region = el[id]
    if region and (id == "read" or id == "icon") then
      local r = held and held[id]
      if r then
        rx[id], rw[id], rroom[id] = s.roomX[id], r, true
      elseif region:IsShown() then
        local w = region:GetWidth() or 0
        local left = region.__pbAtX or 0
        if region.__pbAt == 2 then left = s.width + left - w end
        rx[id], rw[id] = left, w
      end
    end
  end
  rec.sender = 0
  if el.sender then
    if second then
      rec.sender = 2
    elseif layout.shown.sender then
      rec.sender = 1
      rx.sender, rw.sender = before and x or (s.width - edge - senderW), senderW
    elseif room > 0 then
      rec.sender = 1
      rx.sender, rw.sender, rroom.sender = before and x or (s.width - edge - room), room, true
    end
  end
  rx.subject, rw.subject = subX, subW
  -- Each piece of the second line where the line draws it. The line is one
  -- string, and a string's measured width is more than the advance of its
  -- letters: an outline (EllesmereUI's, and Slug's more so) pads each end,
  -- so pieces measured one by one and added up ran a few units further
  -- right with every piece, and each width came rounded up besides. So a
  -- piece starts where the line up to its end measures, less the piece
  -- itself, both unrounded and in the line's own font: whatever a string's
  -- measure adds, it adds to both. Measured when the line or its font
  -- changes, and kept on the record, so a pass over lines that did not
  -- change measures nothing.
  local n = 0
  local parts, ids, owner, detail, line = s.detailParts, s.detailIds, row.panel, el.detail, s.detailText
  if parts and ids and owner and detail and line then
    local off, len = rec.segOff, rec.segLen
    local path, size, flags = detail:GetFont()
    local count = #parts
    if rec.segText ~= line or rec.segCount ~= count or rec.segPath ~= path
        or rec.segSize ~= size or rec.segFlags ~= flags then
      rec.segText, rec.segCount, rec.segPath, rec.segSize, rec.segFlags = line, count, path, size, flags
      local stop, joinLen = 0, #ROW_META_JOIN
      for k = 1, count do
        local part = parts[k]
        stop = stop + #part
        local w = MeasureWith(owner, detail, part, true)
        if k == 1 then
          off[k] = 0
        else
          off[k] = max(MeasureWith(owner, detail, line:sub(1, stop), true) - w, 0)
        end
        len[k] = w
        -- A font the client has not laid out yet measures nothing: not
        -- kept, so the next pass measures again.
        if w <= 0 and part ~= "" then rec.segText = false end
        stop = stop + joinLen
      end
    end
    local limit = x + textWidth
    for k = 1, count do
      local id, cx = ids[k], x + off[k]
      if id and cx < limit then
        n = n + 1
        rec.segId[n], rec.segX[n], rec.segW[n] = id, cx, min(len[k], limit - cx)
      end
    end
  end
  rec.segN = n
  if s.publish ~= false or s.twoMarked then
    s.twoRec, s.publish, s.twoMarked = rec, false, rec.marked
  end
end

-- The room column layout[i] keeps in a row while the arrange mode is open
-- (RV.Place), `at` being the subject's place: the lane that makes the
-- column's box `stand` wide, `stand` being its peg's or narrow heading's
-- width (Core/Arrange.lua, AR.StandWidth). A box runs from `hgap` past the
-- line before its lane to the line after it, each line in the middle of the
-- gap between two lanes (AR.CellBox). Between two columns that stand a
-- step apart the lines are half a step out; before the subject, the read
-- mark stands in the gap next to it as a bullet does (RV.DotX), so a line
-- beside it is nearer and the room as much wider. Every column the row has
-- stands in the arrangement's order while arranging, a room for each one
-- hidden, so the neighbours are the arrangement's. At either end of the row
-- the box takes in the row's inset as every end column's does, and the
-- room is the one between two columns. Nothing is made.
function RV.RoomWidth(s, layout, i, at, stand, hgap)
  local gap, el = s.gap, s.el
  -- The lines, from the room's start and from its end.
  local before, after = -ceil(gap / 2), floor(gap / 2)
  if i < at then
    local prev, nxt
    for k = i - 1, 1, -1 do
      if el[layout[k].id] then prev = k break end
    end
    for k = i + 1, at do
      if el[layout[k].id] then nxt = k break end
    end
    if prev and layout[prev].id == "read" and layout[prev].shown then
      local lead = true
      for k = prev - 1, 1, -1 do
        if el[layout[k].id] then lead = false break end
      end
      -- The mark's lane ends this far from the room's start.
      local dotEnd = -6
      if lead then dotEnd = RV.DotX(s.left, s.left, gap) - s.left - 3 end
      before = floor(dotEnd / 2)
    end
    if nxt and nxt < at and layout[nxt].id == "read" and layout[nxt].shown then
      after = floor((gap - 3) / 2)
    end
  end
  return max(stand + hgap + before - after, 1)
end

-- A packed row's figure `id` (RV.Place): as wide as this mail's own text
-- for it (s.text[id]), measured in the string the list's walk measured the
-- column in and through that walk's frame (s.fonts, s.owner: RV.MeasureIn),
-- whose memo already holds every text the walk saw, so placing a row reads
-- a width rather than measuring one. Where the list named no such string,
-- or its font is not laid out yet, the column's width. Nothing is made.
function RV.OwnWidth(s, id)
  local owner, fonts = s.owner, s.fonts
  local font = fonts and fonts[id]
  if owner and font then
    local own = MeasureWith(owner, font, s.text[id])
    if own > 0 then return own end
  end
  local cols = s.cols
  return cols and cols[id] or 0
end

-- Where a list's packed rows measure their own figures (RV.OwnWidth), set
-- by the walk that measures its columns, into the list's spec: `owner`, the
-- frame it measures with, and the string each figure is measured in (the
-- time left's for History's age). Nothing is made.
function RV.MeasureIn(s, owner, time, money, slots, age)
  s.owner = owner
  local fonts = s.fonts
  fonts.time, fonts.money, fonts.slots, fonts.age = time, money, slots, age
end

-- layout, id -> where the arrangement has that column.
function RV.IndexOf(layout, id)
  for i = 1, #layout do
    if layout[i].id == id then return i end
  end
  return 0
end

-- What an auction mail says where its sender would be, in its own tone, or
-- nil for any other kind of mail. `ground`: where it is read, when not on
-- the lists ("tooltip": the minimap tooltip's arrivals). `short`: the
-- auction house alone (PREVIEW_AH), the outcome told by its tone only, for
-- the options' drawings of the window, whose small rows need the room.
local function OutcomeSender(kind, ground, short)
  local outcome = AUCTION_OUTCOME[kind]
  if not outcome then return nil end
  return Th().Colorize(outcome.role, L()[short and "PREVIEW_AH" or outcome.key], ground)
end

-- Published for the mailbox memory, which draws its rows by these same rules
-- from a snapshot instead of the live inbox. One copy of the rules, so the two
-- windows cannot come to disagree about what a mail row says.
CT.RowRules = {
  Shows = RowShows,
  MoneyShown = MoneyShown,
  DisplaySender = DisplaySender,
  -- Forever's first or last names in the Sender column (RV.Firsts).
  Firsts = RV.Firsts,
  MoneyText = RV.RulesMoneyText, Down = RV.Down,
  Measure = MeasureWith,
  SenderColumn = SenderColumnWidth,
  -- The Sender column's growth with the window (RV.SenderBegin, above).
  SenderBegin = RV.SenderBegin,
  NoteSender = RV.NoteSender,
  SenderCol = RV.SenderCol,
  -- The one placement (RV.Place) and what it reads.
  Place = RV.Place,
  NewSpec = RV.NewSpec,
  MeasureIn = RV.MeasureIn,
  MeasureScale = RV.MeasureScale,
  Anchor = RV.Anchor,
  Wash = RV.Wash,
  ShadeDot = RV.ShadeDot,
  PaintDot = RV.PaintDot,
  WARNING = ROW_WARNING,
  Layout = RV.Layout,
  Focus = RV.Focus,
  IsFigure = function(id) return RV.FIGURE[id] == true end,
  -- Where a two-line row draws the sender in an arrangement.
  SenderLine = RV.SenderLine,
  FIGURE_MIN = RV.FIGURE_MIN,
  DOT = ROW_INDICATOR,
  OutcomeSender = OutcomeSender,
  PaintSender = RV.PaintSender,
  EXPIRY_SOON_DAYS = EXPIRY_SOON_DAYS,
  ExpiryState = ExpiryState,
  META_SHARE = COMPACT_META_SHARE,
  SlotsText = RV.SlotsText,
  QualityMark = RV.MarkOf,
  WithMark = RV.WithMark,
  MarkOnName = RV.MarkOnName,
  PaintQuality = RV.PaintQuality,
  PaintCount = RV.PaintCount,
  HideCount = RV.HideCount,
  SaysCount = RV.SaysCount,
  DropCount = RV.DropCount,
  -- The icon's mark by the list's own rule, for the options' sample rows.
  ShowMark = RV.ShowMark,
  PlaceMark = RV.PlaceMark,
  -- The icon's count by the same rule: font, size and where its digits end.
  StyleCount = RV.IconRule.StyleCount,
  PaintNameMark = RV.PaintNameMark,
  NameMarkRoom = RV.NameMarkRoom,
  FitSubject = RV.FitSubject,
  HoldRange = RV.HoldRange,
  ItemLine = RV.ItemLine,
}

-------------------------------------------------------------
-- Mail rows :: the tooltip
--
-- One format for every mail tooltip (Theme's "Tooltips"): the subject as
-- the title; then the facts, each a muted label and a bright value, in one
-- order -- From, Holds, the invoice's breakdown, Expires, State -- each
-- left out when it is not true for this mail or when the row already shows
-- it in full (Expires, the day and the time, always); then the gestures. Built on hover from the mail as it is now:
-- a bind makes no string for it, and a hover makes no table.
--
-- The Holds line is shared with Mail Memory, whose rows say the same of a
-- remembered mail (CT.RowRules: TipItem, TipMore, TipMoney, TipSender).
-------------------------------------------------------------
do
  -- The Holds line's pieces, filled and joined once per hover.
  local holds = {}
  RV.tipHolds = holds
  -- How many stacks the Holds line names before "+N more".
  RV.TIP_ITEMS = 3
  local DOT = " \194\183 "

  -- sender[, realm] -> the whole name, in its class's colour where Postbox
  -- knows it; plain otherwise, and the line is white.
  function RV.TipSender(sender, realm)
    local CS = ns.ContactService
    local token = (sender and CS and CS.ClassOf) and CS.ClassOf(sender, realm) or nil
    if token and CS.WrapClass then return CS.WrapClass(token, sender) end
    return sender
  end

  -- buf, name, quality, mark, count -> one stack on the Holds line: its
  -- name in its quality's colour, its crafting mark, and its count.
  function RV.TipItem(buf, name, quality, mark, count)
    local n = #buf
    if n > 0 then
      buf[n + 1] = ", "
      n = n + 1
    end
    local hex
    local qualityColor = C_Item and C_Item.GetItemQualityColor
    if quality and type(qualityColor) == "function" then
      local _, _, _, h = qualityColor(quality)
      hex = h
    end
    if hex then
      buf[n + 1], buf[n + 2] = "|c", hex
      n = n + 2
    end
    buf[n + 1] = name or RETRIEVING_ITEM_INFO or "?"
    n = n + 1
    if hex then
      buf[n + 1] = "|r"
      n = n + 1
    end
    if mark then
      buf[n + 1], buf[n + 2] = " ", mark
      n = n + 2
    end
    count = tonumber(count) or 1
    if count > 1 then buf[n + 1], buf[n + 2] = " x", count end
  end

  -- buf, n -> "+N more" after the named stacks.
  function RV.TipMore(buf, n)
    if n <= 0 then return end
    buf[#buf + 1] = " "
    buf[#buf + 1] = ns.Plural("TIP_MORE", n)
  end

  -- buf, money, cod, goldShown -> the gold (green, exact) unless the row
  -- shows exactly that amount (`goldShown`, the row's own text for it),
  -- then the C.O.D. price (warning), each after a dot.
  function RV.TipMoney(buf, money, cod, goldShown)
    local T, H = Th(), Helpers()
    if money > 0 then
      local full = H.FormatMoney(money)
      if full ~= goldShown then
        if #buf > 0 then buf[#buf + 1] = DOT end
        buf[#buf + 1] = T.TipTone("positive", full)
      end
    end
    if cod > 0 then
      if #buf > 0 then buf[#buf + 1] = DOT end
      buf[#buf + 1] = T.TipTone("negative", L()["LABEL_COD"] .. H.FormatMoney(cod))
    end
  end

  -- reason, unread -> the State fact: a stuck mail's reason in the warning
  -- tone (the game's words, or that it refused twice without any), after
  -- "Unread" or "Read" when the read mark's column is hidden (`unread` nil
  -- when it is shown).
  function RV.TipState(reason, unread)
    local T, L0 = Th(), L()
    local read
    if unread ~= nil then read = L0[unread and "STATUS_UNREAD" or "STATUS_READ"] end
    if reason then
      local words = (type(reason) == "string" and reason ~= "") and reason or L0["STUCK_GENERIC"]
      local stuck = T.TipTone("warning", L0("TIP_STUCK", words))
      T.TipFact(L0["TIP_STATE"], read and (read .. DOT .. stuck) or stuck)
    elseif read then
      T.TipFact(L0["TIP_STATE"], read)
    end
  end

  -- kind -> for "auction" ("AH Mail": the auction house's mail whose
  -- subject never arrived), the footnote saying why its row names no
  -- outcome, after the facts; nothing for any other kind. Mail Memory's
  -- rows and History's say it too (CT.RowRules.TipWhy).
  function RV.TipWhy(kind)
    -- The game's own placeholder quoted (RETRIEVING_DATA), as its mailbox
    -- shows it in each language.
    if kind == "auction" then Th().TipNote(L()("TIP_AH_MAIL_WHY", RETRIEVING_DATA or "")) end
  end

  -- subject, quantity -> the title: the mail's own subject, its trailing
  -- count rewritten to what is left, as the row writes it.
  function RV.TipSubject(subject, quantity)
    if quantity and quantity > 0 and subject then
      return (subject:gsub("%(%d+%)%s*$", "(" .. quantity .. ")"))
    end
    return subject
  end

  -- row -> the tooltip of a Mail tab row, on the live inbox. False where
  -- the row no longer names a mail (a sample of Preview mail, or an index
  -- that slid while a refresh was on its way: LiveIndex).
  function RV.RowTip(row)
    local index = LiveIndex(row)
    -- A row remembered past the list names no inbox index: its own; so
    -- does a read letter kept in Done.
    if not index then
      if row.kept then return RV.KeptTip(row) end
      return row.rem ~= nil and RV.RemTip(row) or false
    end
    local T, L0, H = Th(), L(), Helpers()
    local _, _, sender, subject, money, cod, daysLeft, itemCount, wasRead, wasReturned = GetInboxHeaderInfo(index)
    money, cod = tonumber(money) or 0, tonumber(cod) or 0
    local compact = row._compact
    local layout = compact and RV.Layout() or RV.LargeLayout()
    -- A two-line row's second line cut short says none of its figures in
    -- full.
    local lineCut = (not compact) and row.Detail.__pbOverflowText ~= nil

    T.TipRow(row)
    -- The auction house's mail whose subject never arrived: the item it
    -- holds in the placeholder's place, as its row says (RV.PendingSubject).
    local pending = subject == RETRIEVING_DATA and Mail().SubjectPending(sender, subject)
    local title = pending and RV.PendingShown(index) or RV.TipSubject(subject, row.tipQuantity)
    if not title or title == "" then title = sender or L0["SENDER_UNKNOWN"] end
    T.TipTitle(title)
    -- A mail of the player's that came back, as Mail Memory's row and the
    -- reading view say it: the row itself does not.
    if wasReturned then T.TipLine(T.TipTone("muted", RV.ReturnedTip())) end

    -- From: the sender whole, as History says it (f109 A01). An auction
    -- mail's row says its outcome, and its title says it too: its From only
    -- where the row shows less of the sender (shortened, cut, or its column
    -- hidden); on Forever, which has three auction houses (Alliance, Horde,
    -- Blackwater), always, to say which.
    if sender and sender ~= "" and (not AUCTION_OUTCOME[row.tipKind] or not layout.shown.sender or row.tipShort
        or row.Sender.__pbOverflowText or ns.IsForever) then
      T.TipFact(L0["TIP_FROM"], RV.TipSender(sender))
    end

    -- Holds: the stacks, unless the one stack is the one an auction's
    -- subject names; the gold unless the row shows exactly that; the C.O.D.
    -- price.
    local buf = holds
    Clear(buf)
    local stacks = row.iconItems or 0
    local named = false
    if stacks == 1 and row.iconSlot and subject and AUCTION_OUTCOME[row.tipKind] then
      local name = GetInboxItem(index, row.iconSlot)
      named = RV.SubjectNames(subject, name)
    end
    -- A placeholder's title names the one stack whenever the client has its
    -- name (RV.PendingSubject's first source).
    if pending and stacks == 1 and row.iconSlot then
      local name = GetInboxItem(index, row.iconSlot)
      named = type(name) == "string" and name ~= ""
    end
    if stacks > 0 and not named then
      local listed = 0
      for slot = 1, Mail().MAX_ATTACHMENTS do
        local name, _, texture, count, quality = GetInboxItem(index, slot)
        if texture then
          listed = listed + 1
          if listed <= RV.TIP_ITEMS then RV.TipItem(buf, name, quality, RV.QualityMark(index, slot), count) end
        end
      end
      RV.TipMore(buf, listed - RV.TIP_ITEMS)
    end
    local goldShown
    if row.tipMoney == "earned" and money > 0 and not lineCut and (not compact or row.ColMoney:IsShown()) then
      goldShown = ns.Core.Formatting.FormatMoneyCompact(money, RV.Down())
    end
    RV.TipMoney(buf, money, cod, goldShown)
    if #buf > 0 then T.TipFact(L0["TIP_HOLDS"], concat(buf)) end

    -- What Postbox took from it, from History (f109 A01): only on a read
    -- mail that History has exactly one entry for (RV.TookEntry); on one
    -- with nothing left in it, the stacks and the gold it held.
    local took = wasRead and RV.TookEntry(nil, nil, sender, pending and title or subject,
      time() + (tonumber(daysLeft) or 0) * 86400) or nil
    local empty = money == 0 and (tonumber(itemCount) or 0) == 0
    if took then RV.TookFacts(took, empty) end

    -- The invoice's breakdown, where the row does not draw it: a one-line
    -- row never does, a two-line row does on its second line. Here it is
    -- whole, the sale's price first, as History's and Mail Memory's
    -- tooltips give it (the row leaves the price out: `saleTotal`). A won
    -- auction's price is on the row wherever its money is, in its short
    -- form: said here, exact, unless the row shows exactly that amount, by
    -- the rule the gold above follows.
    local invoiceType, bid, deposit, consignment
    if type(GetInboxInvoiceInfo) == "function" then
      invoiceType, _, _, bid, _, deposit, consignment = GetInboxInvoiceInfo(index)
    end
    local figures = invoiceType and INVOICE_FIGURES[invoiceType]
    if figures then
      invoiceAmounts.bid = tonumber(bid) or 0
      invoiceAmounts.deposit = tonumber(deposit) or 0
      invoiceAmounts.consignment = tonumber(consignment) or 0
      local priceShown = row.tipMoney == "spent" and not lineCut and (not compact or row.ColMoney:IsShown())
      for i = 1, #figures do
        local figure = figures[i]
        local amount = invoiceAmounts[figure.field]
        if amount > 0 then
          local price = invoiceType == "buyer"
          if price or compact or lineCut then
            local text = H.FormatMoney(amount)
            if not (price and priceShown and ns.Core.Formatting.FormatMoneyCompact(amount, RV.Down()) == text) then
              T.TipFact(L0[figure.label], price and T.TipTone("negative", text) or text)
            end
          end
        end
      end
    end
    -- When it was collected, as History says it.
    if took and empty then RV.TookTime(took) end

    -- Expires: the day and the time it ends (f117 T01), on every mail, from
    -- the days left the header says, in the warning tone where the row's
    -- time would warn (RV.TipExpires, as History dates Collected). The row
    -- says how long; this says when, which the row cannot.
    if daysLeft then
      local _, warn = ExpiryState(daysLeft, cod > 0, layout)
      RV.TipExpires(time() + (tonumber(daysLeft) or 0) * 86400, warn)
    end

    -- On expiry: what the server will do with it, on any mail that holds
    -- gold or items, short or not, whatever the row shows.
    if money > 0 or (tonumber(itemCount) or 0) > 0 then
      local fate = Mail().ExpiryFate(index)
      if fate then RV.TipFate(fate, DisplaySender(sender), false) end
    end

    -- State: stuck, always; read or unread while the mark's column is
    -- hidden.
    local unread
    if not layout.shown.read then unread = not wasRead end
    RV.TipState(Mail().StuckReason(index), unread)
    -- "AH Mail": why the row names no outcome (RV.TipWhy).
    RV.TipWhy(row.tipKind)
    -- What the letter said, its first lines, where History kept it.
    if took then T.TipWords(took.b, RV.WORDS_LINES) end

    -- The gestures beyond the plain click, as the active mapping has them;
    -- a finished mail's click, which opens it under either mapping (every
    -- button does), since every other row's collects. While the marks
    -- show, held or kept on, the one click the row has then, or why it has
    -- none (RV.Marks.Hint); with no marks up, on a mail that can go back,
    -- holding Alt shows its Return, and on finished mail its delete
    -- (f71 W07), wherever Alt would bring the marks (RV.Marks.Eligible:
    -- the switch on, the Inbox's own list at a mailbox), each a gesture
    -- line of its own.
    -- An unread letter with nothing attached opens on a click, as finished
    -- mail does (PreviewGesture): its hint says so.
    if RV.Marks.goal == 1 then
      RV.Marks.Hint(row, index)
    elseif not row.mailDone and not RV.Marks.Holding() then
      if Mail().IsLetter(money, cod, tonumber(itemCount) or 0, wasRead) then
        T.TipHint(RawKey("HINT_ROW_OPEN"))
      else
        T.TipHint(PreviewOnClick() and RawKey("HINT_ROW_COLLECT") or RawKey("HINT_ROW_PREVIEW"))
      end
      if RV.Marks.goal ~= 1 and RV.Marks.Eligible(row.panel) and RV.Offers(index, cod > 0, money > 0 or (tonumber(itemCount) or 0) > 0, wasRead) then
        T.TipHint(RawKey("HINT_ROW_HOLD_ALT"))
      end
    elseif row.mailDone then
      T.TipHint(RawKey("HINT_ROW_OPEN"))
      if RV.Marks.Eligible(row.panel) then T.TipHint(RawKey("HINT_ROW_HOLD_ALT_DELETE")) end
    end
    T.TipRowShow(row)
    return true
  end

  local R = CT.RowRules
  R.TipSender, R.TipItem, R.TipMore, R.TipMoney = RV.TipSender, RV.TipItem, RV.TipMore, RV.TipMoney
  R.TipState, R.TipSubject, R.TIP_ITEMS = RV.TipState, RV.TipSubject, RV.TIP_ITEMS
  R.TipWhy = RV.TipWhy
  R.MoneyFacts, R.Dressable = RV.MoneyFacts, RV.Dressable
  -- The coins' set for a font (RV.Coins): the options' drawings and the
  -- Send tab draw their coins by it.
  R.Coins = RV.Coins
  -- Mail Memory's rows and the options' drawing of them write their sums as
  -- the rows' arrangement chose (RV.RowCoins), and measure the coins.
  R.RowCoins, R.CoinW = RV.RowCoins, RV.CoinW
  -- The expiry marks (RV.FateText) and their tooltip line, and when a mail
  -- is short, for Mail Memory's rows and its expiry alert.
  R.FateText, R.TipFate, R.ShortDays, R.FateMarkW = RV.FateText, RV.TipFate, RV.ShortDays, RV.FateMarkW
  -- A returned mail's mark (RV.ReturnedText) and its tooltip line.
  R.ReturnedText, R.ReturnedTip = RV.ReturnedText, RV.ReturnedTip
  -- s39 f99: a remembered mail past its date, Expired with its mark.
  R.GoneText = RV.GoneText
  -- kind -> whether it is an auction's mail (its row says the outcome, or
  -- "AH Mail" where none is known).
  function R.IsAuction(kind) return AUCTION_OUTCOME[kind] ~= nil end
  -- index -> what the Mail tab shows of a placeholder subject, for Mail
  -- Memory's capture and History (RV.PendingShown).
  R.PendingShown = RV.PendingShown
end

-------------------------------------------------------------
-- Widths
--
-- A container anchored to its parent's edges measures zero until the first
-- layout pass. Every layout function below asks for its width through this, so
-- the synchronous pass at the end of build produces the same result the first
-- resize would -- which is the whole of the "controls jump into place a frame
-- after opening" defect.
-------------------------------------------------------------

local function UsableWidth(frame, fallback)
  local width = frame and frame:GetWidth() or 0
  if width and width > 10 then return width end
  return fallback
end

local function PanelWidth(panel)
  return UsableWidth(panel, FALLBACK_PANEL_WIDTH)
end

-------------------------------------------------------------
-- The view switch
--
-- A segmented control built from Theme.CreatePlate at its `segment` variant:
-- the same control the window tabs and the compose screen's category bar are
-- drawn from, so the three read as one family and there is one place to change
-- what a plate looks like.
--
-- This file used to carry a SECOND plate implementation. It read the theme's
-- plate TOKENS -- so it inherited the opacity fix when they were raised -- but
-- it drew no bevel, hardcoded the mouse-over wash at 1,1,1,0.05 instead of
-- plateHighlight, hardcoded the selected ring's alpha at 0.9 instead of
-- accentEdge, and painted the selected caption from the RAW accent rather than
-- the derived bright tone. On a dark host accent that last one is the
-- difference between a caption and a smudge, which is exactly what
-- Theme.GetAccentTone("bright") exists to prevent.
--
-- The active accent is still resolved on every repaint and never cached: the
-- factory reads Theme.GetAccentTone each time, and a host-UI skin publishing
-- the user's own accent re-drives this through CT.RepaintViewToggle.
--
-- The underline is the plate's own, not a texture parented to the container.
-- The container-owned one was defensive -- a skin's texture-stripping pass over
-- a button must not be able to take the only indication of which view is
-- showing -- and the factory answers that properly: every texture a plate owns
-- is filed in `__pbPlateArt`, and a skin that wants the selection visual
-- installs `__setSelectedOverride`, which retires that art wholesale rather
-- than stripping half of it. Neither shipped skin touches these buttons at all
-- (SkinTree only restyles frames tagged __postboxButton, which a flat segment
-- deliberately is not).
-------------------------------------------------------------

local function PaintViewToggle(panel)
  local container = panel and panel.ViewToggle
  if not container or not container.buttons then return end
  local T = Th()
  -- Another box on screen (or every box's matches) owns the selection: this
  -- character's segments stand unselected beside it, as the way back.
  local away = AV.Active(panel)
  local active = (not away) and panel.viewMode or nil

  for i = 1, #container.buttons do
    local seg = container.buttons[i]
    T.SetPlateSelected(seg, seg.segId == active)
  end
  local Memory = ns.MailMemory
  -- The ring of Inbox and Done, in the ring the plates would wear at rest,
  -- as History's switch's is (RV.PaintSides).
  if container.segRing then Memory.PaintRing(container.segRing, container.buttons[1]) end
  if container.history then T.SetPlateSelected(container.history, active == VIEW_HISTORY) end
  if container.sides then RV.PaintSides(panel) end
  local alt = container.alt
  if alt then
    -- The cell that names the list on screen is the lit one: the other
    -- box's name while its box is shown, the clock while its History is.
    local lit = AV.Lit(panel)
    T.SetPlateSelected(alt, lit)
    -- Its name inked for the ground it now stands on: measured again only
    -- when that changed, and fitted to the room the row last gave it.
    if alt:IsShown() and alt._lit ~= lit and panel._alt and Memory then
      AV.MeasurePlate(panel, alt, Memory, panel._alt)
      if alt._room then Memory.FitPlate(alt, alt._room) end
    end
    Memory.PaintPlateCount(alt)
  end
end

-- Frozen: Core/Skin_EllesmereUI.lua calls this when the user changes their
-- accent colour live.
function CT.RepaintViewToggle(panel)
  PaintViewToggle(panel)
  -- The find plate's divider, in the ring the look now gives the search,
  -- and the every-character toggle in the accent it now has.
  if panel and panel.Search and panel.Search.PaintJoin then panel.Search.PaintJoin() end
  if panel and panel.Search and panel.Search.PaintToggle then panel.Search.PaintToggle(panel._searchAll) end
end

local SetViewMode  -- forward declaration; the segments call it

-- Out of History, staying on the character being viewed: that character's
-- Inbox, as the lit History button's click has it. The lit click, a
-- right-click on that button and a right-click on Received or Sent all
-- come here; anywhere but History it does nothing. History opens again on
-- the half that was left (`_hside` is kept).
function RV.LeaveHistory(panel)
  if panel.viewMode ~= VIEW_HISTORY then return false end
  -- History in another window (Mail Memory's, HistoryView's HV.Host): that
  -- window's own way back to its box.
  if panel.SetHistory then
    panel.SetHistory(panel, false)
    return true
  end
  SetViewMode(panel, VIEW_COLLECT)
  return true
end

-- The History plate moved along its row (its ruler's width changed, a
-- frame of no size from the row's start to the plate): its clock seated
-- again on whole screen pixels (Theme.SeatGlyph). Nothing while a collect
-- run is going, whose counts move the plate on every take; the window's
-- show, a drag or a resize let go, a change of scale, or the plate's next
-- move outside a run seat it then.
function RV.HistoryMoved(ruler)
  if CT.IsRunning() then return end
  local T = Th()
  if T and T.SeatGlyph then T.SeatGlyph(ruler.glyph) end
end

-- The History clock: a square icon plate, made once by the Mail tab's top
-- row (BuildViewToggle) and by Mail Memory's bar (HistoryView's HV.Host),
-- so the two are one control: the same art, ink, seat and clicks. The
-- caller sizes and places it. -> the plate.
function RV.BuildClock(panel, container)
  local T = Th()
  -- History: a square icon plate after the captions. Kept out of `buttons`,
  -- which the counts and the caption sizing walk -- it has neither.
  local hist = T.CreatePlate(container, "segment")
  hist.segId = VIEW_HISTORY
  -- The history glyph (a clock with a counter-clockwise arrow round it),
  -- its 16-unit cell master at 16 (ink 11 by 11, the sort mark's air round
  -- it on the 24-unit plate), made once with the plate.
  hist.Icon = T.Glyph and T.Glyph(hist, "history-cell", 16, "OVERLAY") or nil
  if hist.Icon then
    hist:SetText("")
    -- Centred on whole screen pixels wherever the plate stands
    -- (Theme.SeatGlyph). The plate moves along the row as the captions
    -- before it change width; a frame of no size from the row's start to
    -- the plate's left edge hears of that (its width is the plate's place)
    -- and seats the clock again, never while a collect run is going
    -- (RV.HistoryMoved): a run's counts move it on every take.
    if T.SeatGlyph then
      T.SeatGlyph(hist.Icon, hist)
      local ruler = CreateFrame("Frame", nil, container)
      ruler:SetHeight(1)
      ruler:SetPoint("LEFT", container, "LEFT", 0, 0)
      ruler:SetPoint("RIGHT", hist, "LEFT", 0, 0)
      ruler.glyph = hist.Icon
      ruler:SetScript("OnSizeChanged", RV.HistoryMoved)
    else
      hist.Icon:SetPoint("CENTER")
    end
    -- Chrome stays neutral: a grey glyph, like the captions beside it --
    -- white on a dark palette, the ink on a light one (Theme.SetGrey). It is
    -- the plate's caption: where the plate is drawn as a tab is, it brightens
    -- under the pointer as their words do (Theme.SetPlateGlyph).
    T.SetPlateGlyph(hist, hist.Icon, function(icon)
      T.SetGrey(icon, 1)
      icon:SetAlpha(0.85)
    end)
  else
    hist:SetText(L()["VIEW_HISTORY"])
  end
  -- A right-click leaves History too, while it shows (RV.LeaveHistory);
  -- otherwise it does nothing.
  hist:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  hist:SetScript("OnClick", function(self, button)
    if button == "RightButton" then
      if RV.LeaveHistory(panel) and self._tipUp then self.ShowTip(self) end
      return
    end
    -- Lit, the clock is the way back: the Inbox of whoever's History it
    -- is, as that cell's own click is.
    if RV.LeaveHistory(panel) then
      if self._tipUp then self.ShowTip(self) end
      return
    end
    -- History in another window (Mail Memory's, HistoryView's HV.Host):
    -- that window's own way in.
    if panel.SetHistory then
      panel.SetHistory(panel, true)
    else
      -- From another character's box, that character's History.
      if not AV.Other(panel) then AV.Leave(panel) end
      SetViewMode(panel, self.segId)
    end
    if self._tipUp then self.ShowTip(self) end
  end)
  -- Its tooltip; while History shows, with its right-click. Shown again
  -- after a click under a pointer that has not moved, so the hint follows.
  hist.ShowTip = function(self)
    local UI = ns.MailboxUI
    local days = UI and type(UI.GetHistoryDays) == "function" and UI.GetHistoryDays() or 7
    local T2 = Th()
    T2.TipBegin(self)
    T2.TipTitle(L()["VIEW_HISTORY"])
    T2.TipLine(ns.Plural("HISTORY_TIP", days))
    if panel.viewMode == VIEW_HISTORY then T2.TipHint(L()["HISTORY_LEAVE_HINT"]) end
    GameTooltip:Show()
  end
  hist:HookScript("OnEnter", function(self)
    self._tipUp = true
    self.ShowTip(self)
  end)
  hist:HookScript("OnLeave", function(self)
    self._tipUp = nil
    GameTooltip:Hide()
  end)
  return hist
end

local function BuildViewToggle(panel)
  local T = Th()
  local container = CreateFrame("Frame", nil, panel)
  container:SetPoint("TOPLEFT", panel, "TOPLEFT", T.Metrics.inset, -T.Metrics.inset)
  container:SetHeight(T.Metrics.segmentHeight)

  container.buttons = {}
  -- The inbox, and -- only when read mail is kept in a tab of its own -- the
  -- Done segment beside it.
  local segments = {
    { id = VIEW_COLLECT, label = L()["VIEW_INBOX"] },
    { id = VIEW_DONE, label = L()["VIEW_DONE"] },
  }

  for i = 1, #segments do
    local seg = T.CreatePlate(container, "segment")
    seg.segId = segments[i].id
    -- The base caption is kept apart from the displayed text so the optional
    -- "(count)" suffix can be added and removed without corrupting the label.
    seg.baseLabel = segments[i].label
    seg:SetText(segments[i].label)
    -- From another character's box, a segment is the way home first.
    seg:SetScript("OnClick", function(self)
      -- From another character's History, Inbox is that character's box:
      -- the picker chose whose mail, the segment chooses which list.
      if not (panel.viewMode == VIEW_HISTORY and AV.Other(panel)) then AV.Leave(panel) end
      SetViewMode(panel, self.segId)
    end)
    -- Hover is the plate's own OnEnter/OnLeave, installed by the factory and
    -- deliberately left alone: these segments carry no tooltip, so there is
    -- nothing to hook and nothing to replace them with.
    container.buttons[i] = seg
  end
  -- Inbox (or the other box's name) and Done in one ring while both stand
  -- in the row (RV.JoinSegs): the row's own texture under the plates, as
  -- History's switch has (RV.BuildSides).
  local segRing = container:CreateTexture(nil, "BACKGROUND", nil, -1)
  segRing:Hide()
  container.segRing = segRing

  container.history = RV.BuildClock(panel, container)
  -- History's two halves, Received and Sent, right of the clock while
  -- History is on screen (RV.LayoutSides).
  RV.BuildSides(panel, container)

  -- Another character's box, while one is on screen: the Inbox cell names
  -- it, its name in its class colour and its count, in this character's
  -- Inbox's place, its crest the plate's portrait cap (MailMemory's
  -- NewNamePlate, the plate Mail Memory's window names its box with). It is
  -- that character's Inbox: a click from its History shows its box. The
  -- picker lies over it while it is shown, and is its click and its
  -- tooltip (the whole name, realm and all: AV.PickerTip).
  local Memory = ns.MailMemory
  local alt = Memory.NewNamePlate(container)
  alt:SetScript("OnClick", function()
    if panel.viewMode ~= VIEW_COLLECT then SetViewMode(panel, VIEW_COLLECT) end
  end)
  alt:Hide()
  container.alt = alt

  panel.ViewToggle = container
end

-------------------------------------------------------------
-- Search
--
-- One box on the top row, right-aligned, narrowing the list to the mails
-- whose sender or subject contains what is typed. It is a view of the same
-- list, not a fourth view: the segment counts still describe the whole
-- inbox, and the totals banner still describes what is listed. While a
-- search is on, each category sweep takes the mails on screen of its own
-- kind, and the full-width button reads "Collect shown" and takes exactly
-- the mails on screen -- "All mail" under a list of three would otherwise
-- take fifty.
-------------------------------------------------------------

local SEARCH_W = 150

local function Trim(text) return ns.Helpers.NormalizeText(text) end

-- The query as typed, trimmed; "" when the box is empty or not built.
local function SearchQuery(panel)
  local box = panel and panel.SearchBox
  if not box then return "" end
  return Trim(box:GetText() or "")
end

local function Searching(panel)
  return SearchQuery(panel) ~= ""
end

-- The case fold the address book uses (Cyrillic-aware, see Lib/Util.lua),
-- so a Russian player searching in lowercase finds a capitalised sender.
local function Fold(text) return ns.Helpers.Lower(text) end

local function BuildSearchBox(panel)
  local T = Th()
  local M = T.Metrics

  -- Theme's search box, as Mail Memory's is: the toggle inside its right end
  -- searches every character's box -- on History, every character's History
  -- (AV.Paint shows it and places the clear button beside it).
  local search = T.CreateSearchBox(panel, SEARCH_W, M.segmentHeight, L()["SEARCH_PLACEHOLDER"], {
    onTextChanged = function(text)
      local searching = Trim(text) ~= ""
      -- Emptied by a switch between Inbox and History (AV.ResetSearch),
      -- which refreshes once itself.
      if panel._searchQuiet then
        panel._searchOn = searching
        return
      end
      -- The footer changes shape only when the search turns on or off, not
      -- on every keystroke inside one.
      if searching ~= (panel._searchOn == true) then
        panel._searchOn = searching
        CT.RefreshCategoryButtons(panel)
        -- With every box searched, a query is what puts the matches on screen.
        if panel._searchAll then AV.Paint(panel) end
      end
      CT.RefreshMailList(panel)
    end,
    onToggle = function()
      panel._searchAll = not panel._searchAll
      if panel.MailListScroll then panel.MailListScroll:SetVerticalScroll(0) end
      AV.Paint(panel)
      CT.RefreshMailList(panel)
    end,
    toggleTip = function()
      local T2 = Th()
      T2.TipTitle(L()["MEMORY_SEARCH_ALL_TITLE"])
      local key = panel._searchAll and "MEMORY_SEARCH_ALL_ON" or "MEMORY_SEARCH_ALL_OFF"
      if AV.History(panel) then
        key = panel._searchAll and "MEMORY_SEARCH_ALL_HISTORY_ON" or "MEMORY_SEARCH_ALL_HISTORY_OFF"
      end
      T2.TipLine(L()[key])
    end,
  })
  local wrap = search.Wrap
  -- Escape, as in every search box here (Manage Recipients', the
  -- options'): with text in the box the first press empties it and the
  -- second lets the keyboard go; an empty box lets it go at once. The box
  -- takes the key only while it has the keyboard, so the window's own
  -- Escape (WhatsNew.lua section 4) is as it was once it has let go.
  search.Box:SetScript("OnEscapePressed", function(self)
    if (self:GetText() or "") ~= "" then
      self:SetText("")
    else
      self:ClearFocus()
    end
  end)
  panel.Search = search
  panel.SearchWrap, panel.SearchBox, panel.SearchPlaceholder = wrap, search.Box, search.Placeholder
  panel.SearchAll, panel.SearchClear = search.All, search.Clear

  -- The sort and filter (RV.NewSortButton, "Sort and filter"): the find
  -- plate's last cell, joined to the search in one ring at the row's right
  -- end (Theme's search.Join), as Mail Memory's and Manage Recipients' are.
  -- Shown, and the search sized round it, by RV.PlaceSort.
  panel.Sort = RV.NewSortButton(panel, M.segmentHeight)
  wrap:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -M.inset, -M.inset)
  search.Join(panel.Sort)
  RV.PlaceSort(panel, true)
  -- The bag's switch, the plate's last cell, after the sort (Core/BagView.lua).
  if ns.BagView then ns.BagView.BuildSwitch(panel) end

  -- The character picker: the plate that names the box on screen -- Inbox,
  -- or the other box's name -- wears the crest of that box as its portrait
  -- cap, always, and the picker lies over the whole plate, one button with
  -- it: whose mail is on screen decides everything after it. It lists every
  -- character with mail to look at (MailMemory's NewPickCell, as Mail
  -- Memory's window has it), while there is one (AV.Paint's `_picking`).
  -- Put onto its plate by AV.Paint (MailMemory.HostPick), which the row's
  -- layout widens by the cap's room (LayoutViewToggle).
  local picker = ns.MailMemory.NewPickCell(panel.ViewToggle, M.segmentHeight)
  -- One click, by the rule the History clock has: on the lit plate -- its
  -- list is the one on screen -- a click opens the character list; on an
  -- unlit one it is the plate's own click, back to that Inbox, and the next
  -- opens the list. With no list to open, every click is the plate's own,
  -- as Inbox's is without a cap. A right-click, while another character's
  -- box is on screen, goes back to this character's own (AV.Back); on this
  -- character's own it does nothing.
  picker:SetScript("OnClick", function(self, button)
    if button == "RightButton" then
      AV.Back(panel)
      return
    end
    local host = self.host
    local own = host and (not host.isSelected or not panel._picking) and host:GetScript("OnClick")
    if own then
      own(host, "LeftButton")
      -- The tooltip under the pointer is said again for where it now is.
      if GameTooltip:IsOwned(self) then AV.PickerTip(self, panel) end
      return
    end
    CT.OpenPicker(panel)
  end)
  picker:HookScript("OnEnter", function(self) AV.PickerTip(self, panel) end)
  picker:HookScript("OnLeave", function() GameTooltip:Hide() end)
  picker:Hide()
  panel.Picker = picker
  -- Every plate the Inbox's ring can hold (RV.JoinSegs).
  local box = panel.ViewToggle
  box.ringCells = { box.alt, box.buttons[1], box.buttons[2] }
end

-------------------------------------------------------------
-- Sort
--
-- The order the list is shown in, from the menu right of the search ("Sort
-- and filter", below the selection): "mailbox", as the box holds them
-- (newest first), "expiry", the least time left first, "gold", the most
-- gold first, or "sender", the senders A to Z -- or any of them turned
-- round: "oldest", "expirylast", "goldleast", "senderza", each the exact
-- mirror of its field's order (RV.SORT_FLIP). Display only: each group is
-- sorted within itself -- the mail to collect, and the read mail under its
-- divider or in the Done tab -- and everything that acts on mail still
-- finds it by index and fingerprint. A selection's range runs down the rows
-- as shown (the list is sorted in place), and a collect run takes its mails
-- in the order shown (RV.RunOrder), finding each again by what it is before
-- its take: an order changes which mail is taken first, never which mails
-- are taken. Another character's box, every box's matches and Preview mail
-- sort by the same choice; History's halves keep one each.
-------------------------------------------------------------

function RV.Sort()
  return RV.SortOf("inbox")
end

do
  -- index -> what the order sorts by -- days left, the gold, or the
  -- sender folded (RV.SortKey) -- written by the list's walk for each mail
  -- it lists while the order is not the box's (and by Preview mail's, for
  -- its samples), and read by the order's comparator, each made once: the
  -- walk sorts in place. One order at a time, so one table.
  local left = {}
  RV.LEFT = left
  -- The least time left first; mails with the same time left keep the
  -- box's order between them.
  function RV.ByLeft(a, b)
    local la, lb = left[a] or 0, left[b] or 0
    if la ~= lb then return la < lb end
    return a < b
  end
  -- The most gold first; mails with the same gold (none, most often) keep
  -- the box's order between them, the newest first.
  function RV.ByMost(a, b)
    local la, lb = left[a] or 0, left[b] or 0
    if la ~= lb then return la > lb end
    return a < b
  end
  -- The senders A to Z, by the folded name (Strings.Lower, so case and
  -- the accented and Cyrillic capitals do not split a name from itself);
  -- one sender's mails keep the box's order between them, the newest first.
  function RV.ByName(a, b)
    local la, lb = left[a], left[b]
    if type(la) ~= "string" then la = "" end
    if type(lb) ~= "string" then lb = "" end
    if la ~= lb then return la < lb end
    return a < b
  end
  -- Each turned round (a sort row clicked again): the exact mirror of its
  -- order, its ties turned with it, so mails with the same time left, gold
  -- or sender stand the oldest first.
  function RV.ByLeftLast(a, b)
    local la, lb = left[a] or 0, left[b] or 0
    if la ~= lb then return la > lb end
    return a > b
  end
  function RV.ByLeast(a, b)
    local la, lb = left[a] or 0, left[b] or 0
    if la ~= lb then return la < lb end
    return a > b
  end
  function RV.ByNameZA(a, b)
    local la, lb = left[a], left[b]
    if type(la) ~= "string" then la = "" end
    if type(lb) ~= "string" then lb = "" end
    if la ~= lb then return la > lb end
    return a > b
  end
  -- The comparator for each order that sorts by a key. The box's order
  -- turned ("oldest") is the walk's list read backwards (RV.Arrange).
  RV.SORTERS = { expiry = RV.ByLeft, gold = RV.ByMost, sender = RV.ByName,
    expirylast = RV.ByLeftLast, goldleast = RV.ByLeast, senderza = RV.ByNameZA }
end

-- A group of the list put in an order other than the box's, in place: by
-- `by`, or with none (the oldest first) turned end for end -- what the walk
-- listed newest first, the exact mirror, and no comparison made.
function RV.Arrange(list, by)
  if by then
    table.sort(list, by)
    return
  end
  local i, j = 1, #list
  while i < j do
    list[i], list[j] = list[j], list[i]
    i, j = i + 1, j - 1
  end
end

-- order, daysLeft, money, sender -> what that order sorts a mail by (either
-- way round).
function RV.SortKey(order, daysLeft, money, sender)
  if order == "gold" or order == "goldleast" then return tonumber(money) or 0 end
  if order == "sender" or order == "senderza" then return RV.NameKey(sender) end
  return tonumber(daysLeft) or 0
end

-- A sender folded for the order A to Z, made once per name and kept: a
-- refresh sorting by sender folds nothing it folded before. Up to 1,024
-- names (a box holds 50 mails; every box's matches a few hundred); full, a
-- name is folded without being kept, since a sort's comparison must never
-- let the others go. Emptied only where a list's build starts.
RV.nameKeys, RV.nameKeyN, RV.NAMEKEY_MAX = {}, 0, 1024
function RV.NameKey(sender)
  if type(sender) ~= "string" then return "" end
  local keys = RV.nameKeys
  local key = keys[sender]
  if key then return key end
  key = ns.Core.Strings.Lower(sender)
  if RV.nameKeyN < RV.NAMEKEY_MAX then
    keys[sender] = key
    RV.nameKeyN = RV.nameKeyN + 1
  end
  return key
end

-- Where a list's build starts (CT.RefreshMailList): a record kept across
-- builds -- the senders folded, the rows' subjects and quality marks, the
-- coin texts, Forever's first names -- is
-- emptied if the last builds filled it. Nothing is let go in the middle of
-- a build, so one list never makes what it already made.
function RV.TrimCaches()
  if RV.nameKeyN >= RV.NAMEKEY_MAX then
    local keys = RV.nameKeys
    for k in pairs(keys) do keys[k] = nil end
    RV.nameKeyN = 0
  end
  if RV.subjectsN >= RV.SUBJECTS_MAX then
    local subjects = RV.subjects
    for k in pairs(subjects) do subjects[k] = nil end
    RV.subjectsN = 0
  end
  if RV.heldN >= RV.SUBJECTS_MAX then
    local held = RV.held
    for k in pairs(held) do held[k] = nil end
    RV.heldN = 0
  end
  if RV.markOfN >= RV.MARKOF_MAX then
    local marks = RV.markOf
    for k in pairs(marks) do marks[k] = nil end
    RV.markOfN = 0
  end
  RV.CoinTrim()
  RV.Firsts.Trim()
end

-- The order a collect run takes mail in: the inbox list's own, as drawn --
-- the sort, the read-mail mode's grouping (mail to collect above the
-- divider; the Done tab's mail is finished and never collected), a search
-- or the stuck filter. It is the very list the rows are bound from
-- (panel._filtered), so the run and the screen can never disagree; a
-- refresh still waiting for the next frame is drawn first. nil while the
-- list on screen is not the inbox's -- the Done tab, History, another
-- character's box -- where no button starts a run: one started there all
-- the same takes the order the inbox's list would show (RV.SortAsListed).
function RV.RunOrder(panel)
  if panel.viewMode ~= VIEW_COLLECT or AV.Active(panel) or panel._preview then return nil end
  if panel._dirty and panel:IsShown() then CT.RefreshMailList(panel) end
  return panel._filtered
end

-- A queue put in the order the inbox's list keeps (RV.Sort), by the list's
-- own rule: the box's order, newest first, or the order's own comparator
-- (RV.SORTERS) over the same keys the walk writes (RV.SortKey). The queue
-- is the same mails in another order.
function RV.SortAsListed(queue)
  local order = RV.Sort()
  local by = RV.SORTERS[order]
  if not by then
    table.sort(queue)
    if order == "oldest" then RV.Arrange(queue) end
    return
  end
  local left = RV.LEFT
  for i = 1, #queue do
    local _, _, sender, _, money, _, daysLeft = GetInboxHeaderInfo(queue[i])
    left[queue[i]] = RV.SortKey(order, daysLeft, money, sender)
  end
  table.sort(queue, by)
end

-- The room the sort adds to the find plate: its cell, the segments'
-- height square, less the column it shares with the search as their one
-- divider (Theme's search.Join). The plate is SEARCH_W and this wide, on
-- the Mail tab's every list.
function RV.SortRoom(panel)
  if not panel.Sort then return 0 end
  -- The bag's switch is a cell of the same size after it (Core/BagView.lua).
  return (Th().Metrics.segmentHeight - 1) * (panel.BagSwitch and 2 or 1)
end

-- The sort shown or not (AV.PaintSearch: on every list): the plate's last
-- cell, or the search widened into its room. Changed only when that
-- changes.
function RV.PlaceSort(panel, shown)
  local sort, wrap = panel.Sort, panel.SearchWrap
  if not wrap then return end
  shown = sort ~= nil and shown and true or false
  if panel._sortPlaced ~= shown then
    panel._sortPlaced = shown
    if panel.Search then panel.Search.SetJoined(shown) end
    RV.SizeSearch(panel, panel._searchGiven or 0)
  end
  if sort then sort:SetShown(shown and not panel._topHidden) end
end

-- The search's width: its share of the row's end, less what it gave back to
-- a row short of room (`given`, from LayoutViewToggle, never more than the
-- sort's room -- so the search is never narrower than SEARCH_W was before
-- there was a sort). `_searchW` is the search's own cell, from the plate's
-- left edge to the divider; the plate is that and the sort's cell. Set only
-- when it changes.
function RV.SizeSearch(panel, given)
  panel._searchGiven = given
  local room = RV.SortRoom(panel)
  local width = SEARCH_W + (panel._sortPlaced and 0 or room) - given
  if panel._searchW ~= width then
    panel._searchW = width
    panel.SearchWrap:SetWidth(width + (panel._sortPlaced and room or 0))
    RV.FitPlaceholder(panel)
  end
end

-- The order or the filter changed: the list shown in it from its top,
-- rebuilt once. The shift-click anchor is a place in the list, so it goes
-- with its mail to that mail's new place.
function RV.SFChanged(panel)
  -- History in another window (HistoryView's HV.Host): drawn by that
  -- window, from its top; it picks nothing.
  if panel.HistRedraw then
    if panel.MailListScroll then panel.MailListScroll:SetVerticalScroll(0) end
    return panel.HistRedraw(panel)
  end
  local filtered, anchor = panel._filtered, panel._selectAnchor
  -- (A place on screen: what it holds, RV.Slot.)
  local at = anchor and filtered and filtered[RV.Slot(panel, anchor)]
  if panel.MailListScroll then panel.MailListScroll:SetVerticalScroll(0) end
  CT.RefreshMailList(panel)
  if at and at ~= DIVIDER then
    panel._selectAnchor = nil
    for i = 1, #filtered do
      if filtered[i] == at then
        panel._selectAnchor = RV.PlaceOf(panel, i)
        break
      end
    end
  end
end

-- What the inbox's search looks in, one folded haystack per mail
-- (Helpers.SearchHaystack, the rule every list's search follows): the
-- sender, the auction outcome the row shows in its place ("AH Sold"), the
-- subject and the name of every item attached. Built only while something
-- is typed, the first time a refresh asks for that mail, and kept until the
-- inbox moves: an index names the same mail for as long as Mail.InboxGen
-- has not, and no longer. So a keystroke folds nothing and builds nothing;
-- each mail is one plain find in a string already made. A haystack built
-- while an item's name was missing (an item the client had not loaded) is
-- built again once a name has arrived (Helpers.SearchNamesFilled).
RV.searchHay = {}       -- index -> folded haystack, or false
RV.searchMissed = {}    -- index -> the names fill it missed one at, or false
RV.searchGen = -1
RV.searchNames = {}     -- one mail's item names, reused

-- Once per walk: a moved inbox lets every haystack go.
function RV.SearchBegin()
  local gen = Mail().InboxGen()
  if RV.searchGen == gen then return end
  RV.searchGen = gen
  local hay, missed = RV.searchHay, RV.searchMissed
  for index in pairs(hay) do hay[index], missed[index] = false, false end
end

-- The mailbox closed: nothing a visit's search built is kept.
function RV.ForgetInboxSearch()
  RV.searchGen = -1
  local hay, missed = RV.searchHay, RV.searchMissed
  for index in pairs(hay) do hay[index], missed[index] = nil, nil end
end

-- index, sender, subject, itemCount (the header's, as the walk read it) ->
-- the mail's haystack. The slots are read up to the header's count of items.
function RV.SearchHay(index, sender, subject, itemCount)
  local H = Helpers()
  local hay = RV.searchHay[index]
  local missed = RV.searchMissed[index]
  if hay and not (missed and missed ~= H.SearchNamesFilled()) then return hay end
  local names, n, miss = RV.searchNames, 0, false
  local attached = tonumber(itemCount) or 0
  if attached > 0 and type(GetInboxItem) == "function" then
    local found = 0
    for slot = 1, Mail().MAX_ATTACHMENTS or 16 do
      local name, itemID, texture = GetInboxItem(index, slot)
      if name or itemID or texture then
        found = found + 1
        if type(name) ~= "string" or name == "" then name = itemID and H.SearchItemName(itemID) or nil end
        if name then
          n = n + 1
          names[n] = name
        else
          miss = true
        end
        if found >= attached then break end
      end
    end
  end
  local outcome = AUCTION_OUTCOME[Mail().ClassifyMail(index)]
  hay = H.SearchHaystack(sender, outcome and L()[outcome.key], subject, names, n)
  for j = n, 1, -1 do names[j] = nil end
  -- A header that has not arrived yet is not kept: the next look has it.
  if sender ~= nil or subject ~= nil then
    RV.searchHay[index] = hay
    RV.searchMissed[index] = miss and H.SearchNamesFilled() or false
  end
  return hay
end

-- Names the client had not loaded have arrived (Helpers.OnSearchNames): the
-- list again, once, if a search is showing on it -- the inbox's, another
-- character's box or History.
function RV.SearchNamesArrived()
  local UI = ns.MailboxUI
  local panel = UI and UI._frame and UI._frame.Tabs and UI._frame.Tabs.collect
  if panel and panel:IsShown() and Searching(panel) then CT.RefreshMailList(panel) end
end
do
  local H = Helpers()
  if H and H.OnSearchNames then H.OnSearchNames(RV.SearchNamesArrived) end
end

-- Frozen: Core/MailboxUI.lua calls this when the mailbox closes. A search is
-- a question about THIS inbox; the next one starts unfiltered.
function CT.ClearSearch(panel)
  local box = panel and panel.SearchBox
  -- Whether the list on screen was narrowed, or was another box: its place
  -- in it means nothing in the whole list the next visit opens on.
  local narrowed = panel ~= nil and ((box and box:GetText() ~= "") or panel._stuckOnly or panel._alt ~= nil)
  if box and box:GetText() ~= "" then box:SetText("") end
  if panel then
    panel._stuckOnly = false
    -- A filter is a question about this visit too (RV.ForgetShows).
    local gen = panel._sfGen
    RV.ForgetShows(panel)
    -- What was narrowed opens at the list's top, as a filter changed puts
    -- it there (RV.SFChanged).
    if (narrowed or gen ~= panel._sfGen) and panel.MailListScroll then
      panel.MailListScroll:SetVerticalScroll(0)
    end
    -- And back to this character's own box: a later visit must never open
    -- on somebody else's mail.
    panel._alt = nil
    panel._searchAll = false
    RV.SenderLetGo(panel)
    AV.Paint(panel)
    if ns.MailMemory and ns.MailMemory.ClosePicker then ns.MailMemory.ClosePicker() end
    -- And the folded text History's search built: kept only while in use.
    if RV.ForgetHistorySearch then RV.ForgetHistorySearch(panel, true) end
    RV.ForgetInboxSearch()
  end
  -- The orders too, while Remember sort order is off: the Inbox and
  -- History's two halves open newest first next visit, and Done follows
  -- the Inbox again (MailboxUI.LetGoListSort; Mail Memory's goes with its
  -- window).
  local UI = ns.MailboxUI
  if UI and type(UI.LetGoListSort) == "function" then
    UI.LetGoListSort("inbox")
    UI.LetGoListSort("done")
    UI.LetGoListSort("history")
    UI.LetGoListSort("sent")
  end
end

-------------------------------------------------------------
-- Selection
--
-- Pick the mails to collect before collecting them. Shift-click a row and
-- it is selected; shift-click another and everything between the two is;
-- ctrl-click picks or unpicks single rows anywhere. The gestures are the
-- file manager's, because that is where everyone learned them. Only mail
-- with something left to collect can be picked -- a finished mail has no
-- part in a collect run -- and a selection can be made inside a search:
-- the range runs over the rows on screen, whatever narrowed them.
--
-- The selection is a set of inbox INDICES, which is the one thing a collect
-- run needs and the one thing an inbox reindex invalidates. So it lives
-- exactly as long as the inbox it was made in: the moment the mail count
-- changes -- a collect, a delete, a return, new mail landing -- or any pick
-- stops naming the mail it was made on (a mail going and another arriving
-- in one update reindexes with the count unchanged), it is dropped rather
-- than allowed to name different mails. Each pick keeps the fingerprint its
-- mail had, and every list refresh checks them (RV.SelectionHolds). A run
-- started from it takes the selected indices through the same queue the
-- sweeps use.
--
-- While anything is selected the footer behaves as it does under a search:
-- the category sweeps withdraw and the one button reads "Collect N
-- selected" and takes exactly those.
-------------------------------------------------------------

local function Selection(panel)
  local set = panel._selected
  if not set then
    set = {}
    panel._selected = set
  end
  return set
end

local function SelectionCount(panel)
  return panel._selectedCount or 0
end

local function Selecting(panel)
  return SelectionCount(panel) > 0
end

-- The selected rows' wash: the accent at low alpha over the stripe, and a
-- bar at the left edge. Separate textures over the row's own background,
-- so the hover repaint (which rewrites that background) leaves them be.
local function PaintRowSelection(panel, row)
  local on = panel._selected ~= nil and row.mailIndex ~= nil
    and panel._selected[row.mailIndex] == true
  if on and not row._selBar then
    local T = Th()
    row._selWash = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    row._selWash:SetAllPoints()
    row._selBar = row:CreateTexture(nil, "ARTWORK")
    row._selBar:SetWidth(2)
    row._selBar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row._selBar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    local r, g, b = T.GetAccent()
    row._selWash:SetColorTexture(r, g, b, 0.14)
    r, g, b = T.GetAccentTone("mark")
    row._selBar:SetColorTexture(r, g, b, 0.9)
  end
  if row._selBar then
    if on then
      -- Re-tinted on every paint: the accent can change under a host skin.
      -- The bar is a mark: the accent's mark tone, legible on a light list.
      local T = Th()
      local r, g, b = T.GetAccent()
      row._selWash:SetColorTexture(r, g, b, 0.14)
      r, g, b = T.GetAccentTone("mark")
      -- On a ground a look laid under its rows, the accent as that ground's
      -- ink (Theme.SetRowInks).
      local rows = T._rowInks
      local ink = rows and rows.Ink("accent")
      if ink then r, g, b = ink[1], ink[2], ink[3] end
      row._selBar:SetColorTexture(r, g, b, 0.9)
    end
    row._selWash:SetShown(on)
    row._selBar:SetShown(on)
  end
end

-- Re-paints every bound row and the footer: the primary button's caption
-- carries the count, so it is redrawn on every change and not only when the
-- selection appears or empties.
local function AfterSelectionChange(panel)
  local rows = panel._rows or {}
  for i = 1, #rows do
    if rows[i].mailIndex then PaintRowSelection(panel, rows[i]) end
  end
  CT.RefreshCategoryButtons(panel)
end

local function ClearSelection(panel)
  if not panel or not Selecting(panel) then return end
  panel._selected, panel._selectedCount = nil, 0
  panel._selectedFp = nil
  panel._selectAnchor = nil
  -- The selection's generation, which its counts are kept against
  -- (RV.SelectionCounts).
  panel._selGen = (panel._selGen or 0) + 1
  AfterSelectionChange(panel)
end

-- `fingerprint`: the picked mail's, as its row showed it -- what the pick is
-- checked against on every refresh (RV.SelectionHolds).
local function SetSelected(panel, index, on, fingerprint)
  local set = Selection(panel)
  if (set[index] == true) == on then return end
  set[index] = on or nil
  local prints = panel._selectedFp
  if not prints then
    prints = {}
    panel._selectedFp = prints
  end
  prints[index] = on and fingerprint or nil
  panel._selectedCount = SelectionCount(panel) + (on and 1 or -1)
  panel._selGen = (panel._selGen or 0) + 1
end

-- Whether every pick still names the mail it was made on. One header read
-- per pick, and a pick that still matches builds no new string: its
-- fingerprint is the one already made, and Lua hands the same one back.
function RV.SelectionHolds(panel)
  local prints = panel._selectedFp
  for index in pairs(panel._selected or RV.NONE) do
    if not prints or prints[index] == nil or Fingerprint(index) ~= prints[index] then return false end
  end
  return true
end

local function SelectToggle(panel, row)
  local index = row.mailIndex
  if not index then return end
  local set = Selection(panel)
  SetSelected(panel, index, not set[index], row.fingerprint)
  -- The row just picked is where the next shift-click measures from,
  -- picked or unpicked: that is the file manager's rule too.
  panel._selectAnchor = row._rowIndex
  AfterSelectionChange(panel)
end

-- Shift-click. A row that is already picked is unpicked -- shift is the
-- only modifier most people will reach for, so it has to be able to undo
-- what it did. Otherwise, with something picked, everything between the
-- anchor and this row is picked; with nothing picked, this row is.
local function SelectRange(panel, row)
  local index = row.mailIndex
  if not index then return end
  local set = Selection(panel)
  local anchor = panel._selectAnchor
  if set[index] or not anchor or not Selecting(panel) then
    SelectToggle(panel, row)
    return
  end
  local from, to = anchor, row._rowIndex or anchor
  if from > to then from, to = to, from end
  local filtered, done = panel._filtered, panel._filteredDone
  for position = from, to do
    -- The places are the list's on screen: the line and the remembered
    -- rows (k <= 0) pick nothing (RV.Slot).
    local k = RV.Slot(panel, position)
    local at = k > 0 and filtered[k]
    if at and not done[k] then SetSelected(panel, at, true, Fingerprint(at)) end
  end
  panel._selectAnchor = row._rowIndex
  AfterSelectionChange(panel)
end

-- The selected indices in the order the list draws them (`order`,
-- RV.RunOrder): the order a collect run takes them in. A pick the list does
-- not name -- none, while the list is the one on screen -- follows in the
-- box's own order; the queue builder takes each index once.
local function SelectionIndices(panel, order)
  local set, out = panel._selected or RV.NONE, {}
  if order then
    for i = 1, #order do
      if set[order[i]] then out[#out + 1] = order[i] end
    end
  end
  local rest = {}
  for index in pairs(set) do rest[#rest + 1] = index end
  table.sort(rest)
  for i = 1, #rest do out[#out + 1] = rest[i] end
  return out
end

-- The title bar's "Stuck: N", clicked (Core/MailboxUI.lua). Toggles the
-- inbox between everything and only the refused mails -- or sets it, when
-- `on` is given -- and puts the inbox on screen if History was.
function CT.ToggleStuckFilter(panel, on)
  if not panel then return end
  -- The stuck mail is this character's: from another box, come home first.
  if panel._alt or panel._searchAll then
    panel._alt, panel._searchAll = nil, false
    AV.Paint(panel)
  end
  if on == nil then on = not StuckOnly(panel) end
  panel._stuckOnly = on and Mail().StuckCount() > 0
  -- A selection made over the whole list would reach rows the filter hides.
  ClearSelection(panel)
  if panel.viewMode ~= VIEW_COLLECT then
    SetViewMode(panel, VIEW_COLLECT)
  else
    if panel.MailListScroll then panel.MailListScroll:SetVerticalScroll(0) end
    CT.RefreshMailList(panel)
  end
  CT.RefreshCategoryButtons(panel)
  local UI = ns.MailboxUI
  if UI and UI.UpdateStatusSummary then UI.UpdateStatusSummary() end
end

function CT.StuckFilterOn(panel)
  return StuckOnly(panel)
end

-------------------------------------------------------------
-- Sort and filter
--
-- The button right of the search opens a small menu in the house's
-- dropdown parts (Lib/UI/Dropdown.lua, Dropdown.Menu; never a Blizzard
-- menu, COMBAT_TAINT.md): Sort, one order, and Show, any of its filters at
-- once, each a tick that turns on or off, the first of them the unfiltered
-- list ("All mail"), which lets every filter go and is the one lit while
-- none is on. Filters on together narrow together: a mail is shown only
-- if every filter on shows it. Each list offers its own (RV.SF): the Mail
-- tab's inbox -- and another character's box and every box's matches,
-- which are the same kind of list -- History's Received, and Sent; the
-- Done tab, read mail with nothing left in it, sorts and never filters.
-- The button is neutral while its list is at its defaults and lit, as a
-- selected plate is, while an order other than the newest first or any
-- filter is on; its tooltip says which. A click opens the menu, a
-- right-click puts the list back to its defaults (GESTURES.md: reset).
-- While a filter is on, a row of chips under the find plate says so, one
-- for each filter and, beside them, one for an order other than the
-- newest first, each with its own x (RV.PaintStrip): a filter hides mail,
-- and an order hides none, so an order alone -- a saved one the player
-- keeps -- puts no row there.
--
-- The order is remembered for each list (MailboxUI.GetListSort: "inbox",
-- "done", "history", "sent"). A filter never is: it is the panel's own
-- (panel._sfShow[list], a set of flags: RV.ShowFlags), let go when the
-- mailbox closes (CT.ClearSearch) and,
-- for History's, when History is left (SetViewMode) or its half is changed
-- (HV.SetSide), so no mail stays out of sight behind a filter the player
-- has forgotten.
--
-- A filter narrows the list exactly as a search does, in the walk that
-- builds it (CT.RefreshMailList): what is not shown is not in
-- panel._filtered, so every button that acts on what is listed -- the
-- full-width one, which reads "Collect shown" (CAT_SHOWN), each sweep and
-- each group's sweep, the bag room All mail's tooltip counts, the read
-- mail's Delete all (DeleteAllDone) -- counts and acts on the rows on
-- screen and nothing else (StartCategoryRun). A filter changed clears the
-- picks, as the stuck filter's does, so a pick can never stand on a row
-- the filter hides.
-------------------------------------------------------------

-- What each list offers, in the menu's order: what it sorts by (each a
-- field, named by its order the right way round) and its filters ("all"
-- the unfiltered list), and which saved order it keeps (`save`,
-- MailboxUI.GetListSort). The Done tab keeps an order of its own once one
-- is picked on it, and until then follows the inbox's (`follows`).
RV.SF = {
  inbox = { save = "inbox", sorts = { "mailbox", "expiry", "gold", "sender" },
    shows = { "all", "unread", "gold", "items" } },
  done = { save = "done", follows = "inbox", sorts = { "mailbox", "expiry", "sender" } },
  received = { save = "history", sorts = { "mailbox", "gold" },
    shows = { "all", "sold", "bought", "expired", "players" } },
  sent = { save = "sent", sorts = { "mailbox", "gold" }, shows = { "all", "gold", "items", "cod" } },
}
-- Every order turns round: a sort row clicked again while it is the one in
-- force puts its field the other way (CT.PickSort). Each order's field (the
-- order the right way round), and each order turned.
RV.SORT_FIELD = { mailbox = "mailbox", oldest = "mailbox", expiry = "expiry", expirylast = "expiry",
  gold = "gold", goldleast = "gold", sender = "sender", senderza = "sender" }
RV.SORT_FLIP = { mailbox = "oldest", oldest = "mailbox", expiry = "expirylast", expirylast = "expiry",
  gold = "goldleast", goldleast = "gold", sender = "senderza", senderza = "sender" }
-- The orders that run ascending, the smallest first: the oldest, the least
-- time left (RV.ByLeft), the least gold, the senders A to Z. Every other
-- runs descending. The sort button's arrow and its menu's mark point up
-- for these and down for the rest.
RV.SORT_UP = { oldest = true, expiry = true, goldleast = true, sender = true }
-- The words for each order and each filter.
RV.SF_SORT_KEYS = { mailbox = "SORT_NEWEST_TITLE", expiry = "SORT_EXPIRY_TITLE", gold = "SF_SORT_GOLD",
  sender = "SF_SORT_SENDER", oldest = "SF_SORT_OLDEST", expirylast = "SF_SORT_EXPIRY_LAST",
  goldleast = "SF_SORT_GOLD_LEAST", senderza = "SF_SORT_SENDER_ZA" }
-- The sort menu's rows are named for what they sort by, in the columns'
-- own words, and keep that name whichever way the field runs: the row's
-- arrow says the way (the tooltip and the chip, which have no arrow, say
-- the order in words, RV.SF_SORT_KEYS).
RV.SF_FIELD_KEYS = { mailbox = "ARRANGE_AGE_DATE", expiry = "OPT_ROW_EXPIRY", gold = "OPT_ROW_GOLD",
  sender = "COL_SENDER" }
RV.SF_SHOW_KEYS = { all = "SF_SHOW_ALL", unread = "SF_SHOW_UNREAD", gold = "SF_SHOW_GOLD", items = "SF_SHOW_ITEMS",
  sold = "SF_SHOW_SOLD", bought = "SF_SHOW_BOUGHT", expired = "SF_SHOW_EXPIRED", players = "SF_SHOW_PLAYERS",
  cod = "SF_SHOW_COD" }

-- The list on screen, as the menu knows it.
function RV.SFList(panel)
  if panel.viewMode == VIEW_HISTORY then return RV.SentShown(panel) and "sent" or "received" end
  if panel.viewMode == VIEW_DONE and not AV.Active(panel) then return "done" end
  return "inbox"
end

-- The order a list is shown in: its saved one. The Done tab's, until one
-- is picked on it, is the inbox's; its read mail holds no gold, so the
-- inbox's Most or Least gold leaves it in the box's order, and says so.
function RV.SortOf(list)
  local def = RV.SF[list]
  local UI = ns.MailboxUI
  if not (def and UI and type(UI.GetListSort) == "function") then return "mailbox" end
  local sort = UI.GetListSort(def.save)
  if sort == nil and def.follows then
    sort = UI.GetListSort(def.follows)
    if RV.SORT_FIELD[sort] == "gold" then return "mailbox" end
  end
  return sort or "mailbox"
end

-- Whether the order a list is shown in is its own: always, but for a list
-- that follows another (the Done tab) while no order has been picked on it.
function RV.SortOwn(list)
  local def = RV.SF[list]
  if not (def and def.follows) then return true end
  local UI = ns.MailboxUI
  return UI ~= nil and type(UI.GetListSort) == "function" and UI.GetListSort(def.save) ~= nil
end

-- A list's filters: one set of flags for each list, made the first time
-- it is asked for and kept on the panel (panel._sfShow[list]). Each filter
-- that is on holds the turn it was set at (panel._sfTurn, counting up), so
-- the chips stand in the order they were set; one that is off is nil.
-- Filters are let go by emptying the set, never by making another.
function RV.ShowFlags(panel, list)
  local shows = panel._sfShow
  if not shows then
    shows = {}
    panel._sfShow = shows
  end
  local flags = shows[list]
  if not flags then
    flags = {}
    shows[list] = flags
  end
  return flags
end

-- The filters on a list, its set of flags while any is on, nil for none:
-- what the walks hand RV.Shows and RV.HistoryShows.
function RV.ShowOf(panel, list)
  local shows = panel and panel._sfShow
  local flags = shows and shows[list]
  if flags and next(flags) ~= nil then return flags end
  return nil
end

-- Every filter on a list let go, quietly; whether any was on. The chips
-- are told by the count of changes (panel._sfGen).
function RV.DropShows(panel, list)
  local flags = panel._sfShow and panel._sfShow[list]
  if not (flags and next(flags) ~= nil) then return false end
  for k in pairs(flags) do flags[k] = nil end
  panel._sfGen = (panel._sfGen or 0) + 1
  return true
end

-- Whether a filter narrows the inbox's list: one of the narrowings a
-- search is (StartCategoryRun, the primary's caption, DeleteAllDone). The
-- Done tab's list is never filtered.
function RV.Filtering(panel)
  return RV.ShowOf(panel, "inbox") ~= nil and panel.viewMode ~= VIEW_DONE
end

-- Whether the list on screen is anything but its defaults: the button lit.
function RV.SFLit(panel)
  local list = RV.SFList(panel)
  return RV.SortOf(list) ~= "mailbox" or RV.ShowOf(panel, list) ~= nil
end

-- Whether Reset has anything to put back (RV.ResetSF): what lights the
-- button, but on the Done tab, which keeps no filter, only an order of its
-- own -- one it shows through the inbox's is not its to reset.
function RV.SFResettable(panel)
  local list = RV.SFList(panel)
  if RV.SF[list].follows then return RV.SortOwn(list) or RV.ShowOf(panel, list) ~= nil end
  return RV.SFLit(panel)
end

-- A mail by the inbox's filters (and another box's), `on` the list's set
-- of flags (RV.ShowOf): money, items and read as its header or its
-- remembered row has them. Shown only if every filter on shows it; one
-- look-up a filter, nothing made.
function RV.Shows(on, money, items, read)
  if on.unread and read then return false end
  if on.gold and (tonumber(money) or 0) <= 0 then return false end
  if on.items and (tonumber(items) or 0) <= 0 then return false end
  return true
end

-- A History entry by its half's filters, `on` as above: Received by what
-- the mail was (an auction's outcome, or none: a player's or another
-- letter), Sent by what it carried. Received's are kinds, and a mail is
-- one kind, so two of them on together show nothing, as asked.
function RV.HistoryShows(on, entry, sent)
  if sent then
    if on.gold and (entry.m or 0) <= 0 then return false end
    if on.items and ns.MailMemory.Stacks(entry) <= 0 then return false end
    -- A mail returned (`r`) asked no C.O.D. of anyone: what it held is the
    -- other character's.
    if on.cod and ((entry.c or 0) <= 0 or entry.r) then return false end
    return true
  end
  local k = entry.k
  if on.sold and k ~= "sold" then return false end
  if on.bought and k ~= "bought" then return false end
  if on.expired and k ~= "expired" and k ~= "canceled" then return false end
  -- "AH Mail" (k "auction", no outcome known) is filtered as a mail of no
  -- outcome is, as builds before it kept one.
  if on.players and k ~= nil and k ~= "auction" then return false end
  return true
end

-- A list's runs sorted in place: each stretch between its headings (a
-- character's name over every box's matches, or the one over the mail sent
-- another box since its last visit), its lines (`line`, the box's own under
-- that mail) and the arrivals Mail Memory puts first (`pending`) is sorted
-- by `by`, which breaks ties by the place
-- each held (RV.POS), so the order is the same every time. The places and
-- a stretch go in tables kept for it, emptied when the sort is done;
-- nothing is made per call. The places are noted a stretch at a time, so
-- they never hold more than one stretch (a character's month of History,
-- not every character's).
RV.POS, RV.RUN = {}, {}
function RV.SortRuns(list, by)
  local pos, run = RV.POS, RV.RUN
  for k in pairs(pos) do pos[k] = nil end
  local i, n = 1, #list
  while i <= n do
    local item = list[i]
    if item.header or item.pending or item.line then
      i = i + 1
    else
      local from, k = i, 0
      while i <= n and not (list[i].header or list[i].pending or list[i].line) do
        k = k + 1
        run[k] = list[i]
        pos[list[i]] = i
        i = i + 1
      end
      for j = #run, k + 1, -1 do run[j] = nil end
      if k > 1 then table.sort(run, by) end
      for j = 1, k do
        list[from + j - 1] = run[j]
        pos[run[j]] = nil
      end
    end
  end
  -- Let go of what was sorted: History's entries are pruned in time, and
  -- nothing but the list should hold them.
  for j = #run, 1, -1 do run[j] = nil end
  for k in pairs(pos) do pos[k] = nil end
end

-- Remembered mail by gold and by sender (Mail Memory's rows: `money`,
-- `sender`), and History's by gold (`m`); ties in the list's own order.
function RV.RowByMost(a, b)
  local ma, mb = tonumber(a.money) or 0, tonumber(b.money) or 0
  if ma ~= mb then return ma > mb end
  return RV.POS[a] < RV.POS[b]
end
function RV.RowByName(a, b)
  local na, nb = RV.NameKey(a.sender), RV.NameKey(b.sender)
  if na ~= nb then return na < nb end
  return RV.POS[a] < RV.POS[b]
end
-- Each turned round: the exact mirror, ties in the list's order backwards.
function RV.RowByLeast(a, b)
  local ma, mb = tonumber(a.money) or 0, tonumber(b.money) or 0
  if ma ~= mb then return ma < mb end
  return RV.POS[a] > RV.POS[b]
end
function RV.RowByNameZA(a, b)
  local na, nb = RV.NameKey(a.sender), RV.NameKey(b.sender)
  if na ~= nb then return na > nb end
  return RV.POS[a] > RV.POS[b]
end
RV.ROW_SORTERS = { gold = RV.RowByMost, sender = RV.RowByName, goldleast = RV.RowByLeast,
  senderza = RV.RowByNameZA }
function RV.HistoryByMost(a, b)
  local ma, mb = a.m or 0, b.m or 0
  if ma ~= mb then return ma > mb end
  return RV.POS[a] < RV.POS[b]
end
function RV.HistoryByLeast(a, b)
  local ma, mb = a.m or 0, b.m or 0
  if ma ~= mb then return ma < mb end
  return RV.POS[a] > RV.POS[b]
end
RV.HISTORY_SORTERS = { gold = RV.HistoryByMost, goldleast = RV.HistoryByLeast }

-- Another character's box, or every box's matches (AV.Build), in the
-- order and through the filter the inbox's list has: Mail Memory's own
-- order where it keeps it (the box's, or expiry), the rest here, in a list
-- kept on the panel. A heading whose matches the filter left none of goes
-- with them; the arrivals Mail Memory lists first stay, as they are not
-- yet known. The rows themselves as given with the defaults.
function RV.ShapeRows(panel, rows, order, show)
  local by = RV.ROW_SORTERS[order]
  if not (by or show) then return rows end
  local out = panel._avShaped
  if not out then
    out = {}
    panel._avShaped = out
  end
  Clear(out)
  local headAt, goneAt
  for i = 1, #rows do
    local mail = rows[i]
    -- s39 f99: the line over a box's expired mail (Mail Memory's GoneTail)
    -- goes when the filter leaves none of that mail, and counts what it
    -- leaves; a box's own heading is not left bare by it.
    if goneAt and mail.header then goneAt = RV.GoneClose(out, goneAt) end
    if mail.gone then
      goneAt = #out + 1
      out[goneAt] = mail
    elseif mail.header then
      if headAt and headAt == #out then out[headAt] = nil end
      out[#out + 1] = mail
      headAt = #out
    elseif mail.line then
      -- The box's own line under the mail sent it since (Mail Memory's
      -- SentBlock): only while some of that mail is still listed; with none,
      -- its heading goes too, and the list says what it says without them.
      local last = out[#out]
      if last and last.sent then
        out[#out + 1] = mail
      elseif headAt and headAt == #out then
        out[headAt] = nil
        headAt = nil
      end
    elseif mail.pending or not show or RV.Shows(show, mail.money, mail.items, mail.read) then
      out[#out + 1] = mail
    end
  end
  if goneAt then RV.GoneClose(out, goneAt) end
  if headAt and headAt == #out then out[headAt] = nil end
  if by then RV.SortRuns(out, by) end
  return out
end

-- out, at -> the expired mail's line at `at` closed (RV.ShapeRows): gone
-- with nothing under it, else saying how many are (Mail Memory's GoneLabel,
-- its words made again only when that moves). Nil, for the caller's mark.
function RV.GoneClose(out, at)
  local n = #out - at
  if n <= 0 then
    out[at] = nil
  elseif ns.MailMemory and ns.MailMemory.GoneLabel then
    ns.MailMemory.GoneLabel(out[at], n)
  end
  return nil
end

-- The menu's ids, "sort:<field>" and "show:<filter>", read back once each.
-- Filled in a function of its own: a loop at the file's level would hold
-- its names among the chunk's locals while it ran.
RV.SF_IDS = {}
function RV.SFIdsFill()
  for _, def in pairs(RV.SF) do
    for i = 1, #def.sorts do RV.SF_IDS["sort:" .. def.sorts[i]] = { "sort", def.sorts[i] } end
    for i = 1, def.shows and #def.shows or 0 do RV.SF_IDS["show:" .. def.shows[i]] = { "show", def.shows[i] } end
  end
end
RV.SFIdsFill()

-- An order chosen for a list (the menu, or a test): remembered, and the
-- list shown in it.
-- An order is known to a list where its field is one the list sorts by.
function CT.SetSort(panel, list, order)
  local def = panel and RV.SF[list]
  if not def then return end
  local field, known = RV.SORT_FIELD[order], false
  for i = 1, #def.sorts do if def.sorts[i] == field then known = true end end
  local UI = ns.MailboxUI
  if not (known and UI and type(UI.SetListSort) == "function") then return end
  -- The list's own saved order, so the Done tab's first pick is kept as its
  -- own even where it shows that order already through the inbox's.
  if UI.GetListSort(def.save) == order then return end
  UI.SetListSort(def.save, order)
  RV.SFChanged(panel)
end

-- A sort row clicked (the menu, or a test): its field the right way round,
-- or, where that field is the one shown as chosen, turned round -- but for
-- the Done tab's stand-in (RV.SortStandIn), which a click chooses. Either
-- way the order is the list's own from then on.
function CT.PickSort(panel, list, field)
  local now = RV.SortOf(list)
  CT.SetSort(panel, list, (RV.SORT_FIELD[now] == field and not RV.SortStandIn(list)) and RV.SORT_FLIP[now] or field)
end

-- Whether the order a list shows is only a stand-in: the Done tab following
-- the inbox's Most or Least gold, which it shows newest first (RV.SortOf).
function RV.SortStandIn(list)
  local def = RV.SF[list]
  if not (def and def.follows) or RV.SortOwn(list) then return false end
  local UI = ns.MailboxUI
  return type(UI.GetListSort) == "function" and RV.SORT_FIELD[UI.GetListSort(def.follows)] == "gold"
end

-- A filter turned on or off for a list (the menu's tick, a chip's x, or a
-- test): `on` true or false, or nil to turn it over; "all" (or nil) lets
-- every filter on the list go. Then the picks let go (a pick must never
-- stand on a row a filter hides), and the list shown through what is on.
function CT.SetShow(panel, list, show, on)
  local def = panel and RV.SF[list]
  if not (def and def.shows) then return end
  if show == "all" or show == nil then
    if not RV.DropShows(panel, list) then return end
  else
    local known = false
    for i = 1, #def.shows do if def.shows[i] == show then known = true end end
    if not known then return end
    local flags = RV.ShowFlags(panel, list)
    if on == nil then on = flags[show] == nil end
    if (flags[show] ~= nil) == (on and true or false) then return end
    if on then
      panel._sfTurn = (panel._sfTurn or 0) + 1
      flags[show] = panel._sfTurn
    else
      flags[show] = nil
    end
    panel._sfGen = (panel._sfGen or 0) + 1
  end
  ClearSelection(panel)
  RV.SFChanged(panel)
end

-- Every filter let go (`which` nil), or History's ("history"): the mailbox
-- closed, or History left. Quiet: the caller draws the list.
function RV.ForgetShows(panel, which)
  local shows = panel and panel._sfShow
  if not shows then return end
  if which == "history" then
    RV.DropShows(panel, "received")
    RV.DropShows(panel, "sent")
  else
    for list in pairs(shows) do RV.DropShows(panel, list) end
  end
end

-- A right-click: the list on screen back to its defaults, the newest first
-- and everything shown; the Done tab back to following the inbox's order.
function RV.ResetSF(panel)
  local list = RV.SFList(panel)
  local def = RV.SF[list]
  local UI = ns.MailboxUI
  local changed = false
  if def.follows then
    if RV.SortOwn(list) and UI and type(UI.SetListSort) == "function" then
      UI.SetListSort(def.save, nil)
      changed = true
    end
  elseif RV.SortOf(list) ~= "mailbox" and UI and type(UI.SetListSort) == "function" then
    UI.SetListSort(def.save, "mailbox")
    changed = true
  end
  if RV.DropShows(panel, list) then
    ClearSelection(panel)
    changed = true
  end
  if changed then RV.SFChanged(panel) end
end

-- The button's tooltip: what the list on screen is in, as facts -- every
-- filter on, in the menu's order -- and the two gestures. The words joined
-- in a table kept for it.
RV.TIP_SHOWS = {}
function RV.SFTip(panel, owner)
  local T, L0 = Th(), L()
  local list = RV.SFList(panel)
  T.TipBegin(owner, "ANCHOR_TOPRIGHT")
  T.TipTitle(L0["SF_TITLE"])
  T.TipFact(L0["SF_TIP_SORT"], L0[RV.SF_SORT_KEYS[RV.SortOf(list)]])
  local def = RV.SF[list]
  if def.shows then
    local on, words = RV.ShowOf(panel, list), RV.TIP_SHOWS
    for i = #words, 1, -1 do words[i] = nil end
    for i = 1, #def.shows do
      if on and on[def.shows[i]] then words[#words + 1] = RV.ShowName(list, def.shows[i]) end
    end
    T.TipFact(L0["SF_TIP_SHOW"], #words > 0 and table.concat(words, " \194\183 ") or RV.ShowName(list, "all"))
    for i = #words, 1, -1 do words[i] = nil end
  end
  T.TipHint(L0["SF_HINT"])
  GameTooltip:Show()
end

-- A filter's words: the unfiltered inbox is "All mail", History's "All".
function RV.ShowName(list, show)
  if show == "all" and list == "inbox" then return L()["SF_SHOW_ALL_MAIL"] end
  return L()[RV.SF_SHOW_KEYS[show]]
end

-- The menu for a list, made on its first open and kept on the panel: a
-- heading and the orders, then a heading and the filters, then Reset. Each pick
-- leaves it open with its marks moved, so an order and any filters can be
-- chosen in one visit to it. The orders are one choice, a row for each
-- field: a click chooses it the right way round, and a click on the one
-- chosen turns it round (CT.PickSort); each row says its order in words,
-- the way it runs now ("Newest first", "Oldest first"), and the chosen one
-- carries the menu's turn mark at its right end (Dropdown.Menu, `flip`),
-- up or down as the button's arrow (RV.SORT_UP).
-- Each filter is a
-- tick of its own, marked while it is on (the select's chosen mark, which
-- any number of rows can wear), and "All mail" is marked while none is.
function RV.SFMenu(panel, list)
  local menus = panel._sfMenus
  if not menus then
    menus = {}
    panel._sfMenus = menus
  end
  if menus[list] then return menus[list] end
  local D = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
  if not (D and type(D.Menu) == "function") then return nil end
  local def, L0 = RV.SF[list], L()
  local items = { { heading = true, name = L0["SF_SORT_HEAD"] } }
  for i = 1, #def.sorts do
    local field = def.sorts[i]
    local words = L0[RV.SF_FIELD_KEYS[field]]
    items[#items + 1] = { id = "sort:" .. field, name = words, flip = words }
  end
  if def.shows then
    items[#items + 1] = { heading = true, name = L0["SF_SHOW_HEAD"] }
    for i = 1, #def.shows do
      items[#items + 1] = { id = "show:" .. def.shows[i], name = RV.ShowName(list, def.shows[i]) }
    end
  end
  -- Last, under a hairline: Reset, as the right-click does it -- an action,
  -- not a choice, so a button of its own in the menu's foot with the house
  -- reset glyph (Dropdown.Menu, `action`), gray while there is nothing to
  -- reset.
  items[#items + 1] = { id = "reset", name = L0["SF_RESET"], rule = true, action = true, glyph = "reset" }
  -- Under the button, its left edge on the button's, out past the window's
  -- edge as the character picker's list opens; the screen keeps it whole.
  local menu = D.Menu(panel.Sort, items, {
    keepOpen = true,
    disabled = function(id) return id == "reset" and not RV.SFResettable(panel) end,
    checked = function(id)
      local pick = RV.SF_IDS[id]
      if not pick then return false end
      if pick[1] == "sort" then return RV.SORT_FIELD[RV.SortOf(list)] == pick[2] end
      local on = RV.ShowOf(panel, list)
      if pick[2] == "all" then return on == nil end
      return on ~= nil and on[pick[2]] ~= nil
    end,
    -- A field's row turned round while its order runs the other way.
    flipped = function(id)
      local pick = RV.SF_IDS[id]
      local now = RV.SortOf(list)
      return pick ~= nil and pick[1] == "sort" and RV.SORT_FIELD[now] == pick[2] and now ~= pick[2]
    end,
    -- Its mark up while the order in force runs ascending, as the button's.
    ascending = function() return RV.SORT_UP[RV.SortOf(list)] == true end,
    onPick = function(id)
      if id == "reset" then return RV.ResetAll(panel) end
      local pick = RV.SF_IDS[id]
      if not pick then return end
      if pick[1] == "sort" then CT.PickSort(panel, list, pick[2]) else CT.SetShow(panel, list, pick[2]) end
      if GameTooltip:IsOwned(panel.Sort) then RV.SFTip(panel, panel.Sort) end
    end,
    onClose = function() if panel._sfOpen == list then panel._sfOpen = nil end end,
  })
  menus[list] = menu
  return menu
end

-- The button clicked: the menu for the list on screen, or shut.
function RV.OpenSFMenu(panel)
  local list = RV.SFList(panel)
  local menu = RV.SFMenu(panel, list)
  if not menu then return end
  if GameTooltip:IsOwned(panel.Sort) then GameTooltip:Hide() end
  menu:Toggle()
  panel._sfOpen = menu:IsShown() and list or nil
end

-- The menu shut where it no longer belongs to the list on screen (a view,
-- a half or a box changed under it).
function RV.SFCloseStale(panel)
  local open = panel._sfOpen
  if not open or open == RV.SFList(panel) then return end
  local menu = panel._sfMenus and panel._sfMenus[open]
  panel._sfOpen = nil
  if menu then menu:Close() end
end

-- The button: a square plate, the segments' height, wearing the sort mark
-- at 16, its master, the same in every language; its name is in its
-- tooltip. The mark says which way the list on screen runs: three bars
-- and an arrow up (Theme.GLYPHS "sort-list") while it is ascending, the
-- smallest first (Oldest first, Expiring first, Least gold, A to Z), the
-- pair's other one, "sort-list-turned", its arrow down, while it is
-- descending (Newest first, Expiring last, Most gold, Z to A); the chosen
-- row in its menu points the same way (RV.SortMarkArt). While the list
-- on screen is not at its defaults (RV.SFLit) it is drawn in the house's
-- selected state, as a chosen segment is -- the plate's wash, ring and
-- underline, and the mark in the accent's bright tone, as a selected
-- caption is (RV.PaintSortMark) -- and, while a filter is on, a chip for
-- each thing on stands under it (RV.PaintStrip). plate.Paint() paints it
-- and the chips for the list on screen, only what changed, and shuts a
-- menu left from another list.
function RV.NewSortButton(panel, size)
  local T = Th()
  local sort = T.CreatePlate(panel, "segment")
  sort:SetSize(size, size)
  sort:SetText("")
  sort.Icon = T.Glyph and T.Glyph(sort, "sort-list", 16, "OVERLAY") or nil
  if sort.Icon then
    -- Its ink in the middle of the cell (Theme.SeatGlyph), as Mail
    -- Memory's sort and the one-bag pouch after it are.
    T.SeatGlyph(sort.Icon, sort)
    T.SetPlateGlyph(sort, sort.Icon, RV.PaintSortMark)
  else
    sort:SetText("v")
  end
  sort:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  sort:SetScript("OnClick", function(self, button)
    if button == "RightButton" then RV.ResetAll(panel) else RV.OpenSFMenu(panel) end
  end)
  -- The plate's own hover paint runs first (Theme.CreatePlate); where a
  -- style's tokens paint the mark as their caption, it is lit again after.
  sort:HookScript("OnEnter", function(self)
    if self.isSelected and self.Icon then RV.PaintSortMark(self.Icon) end
    RV.SFTip(panel, self)
  end)
  sort:HookScript("OnLeave", function(self)
    if self.isSelected and self.Icon then RV.PaintSortMark(self.Icon) end
    GameTooltip:Hide()
  end)
  function sort.Paint()
    local on = RV.SFLit(panel)
    local turned = sort.isSelected ~= on
    if turned then T.SetPlateSelected(sort, on) end
    if sort.Icon then
      T.SetGlyphArt(sort.Icon, RV.SortMarkArt(RV.SortOf(RV.SFList(panel))))
      if on or turned then RV.PaintSortMark(sort.Icon) end
    end
    RV.PaintStrip(panel, RV.ShowOf(panel, RV.SFList(panel)) ~= nil)
    if panel._sfOpen then RV.SFCloseStale(panel) end
  end
  T.SetPlateSelected(sort, false)
  return sort
end

-- The sort mark for `order` (RV.SortOf): the arrow up while the list runs
-- ascending, the smallest first (RV.SORT_UP), down while it runs
-- descending, the largest first -- the way its row's mark in the menu
-- points too.
function RV.SortMarkArt(order)
  return RV.SORT_UP[order] and "sort-list" or "sort-list-turned"
end

-- The sort mark's ink: the accent's bright tone while its plate is
-- selected, as a selected segment's caption; otherwise the chrome's grey
-- (textSecondary), as Mail Memory's sort is drawn -- unless a style's
-- tokens paint it as their caption (Theme.SetPlateGlyph), which then
-- stands.
function RV.PaintSortMark(icon)
  local sort = icon:GetParent()
  if sort.isSelected then
    Th().SetColor(icon, "accentBright")
  elseif not sort.__pbGlyphLit then
    Th().SetColor(icon, "textSecondary")
  end
end

-- Both ways back to the defaults -- the right-click and the menu's Reset --
-- are this one: the list on screen newest first and whole (RV.ResetSF), and
-- the tooltip and an open menu told.
function RV.ResetAll(panel)
  RV.ResetSF(panel)
  RV.SFTold(panel)
end

-- Every filter on the list on screen let go, the order left as it was
-- saved (CT.SetShow "all"), and the tooltip and an open menu told: the
-- empty list's Clear filter.
function RV.ClearFilter(panel)
  CT.SetShow(panel, RV.SFList(panel), "all")
  RV.SFTold(panel)
end

-- The button's tooltip, where it stands, and an open menu: what is on now.
function RV.SFTold(panel)
  if GameTooltip:IsOwned(panel.Sort) then RV.SFTip(panel, panel.Sort) end
  local menu = panel._sfOpen and panel._sfMenus and panel._sfMenus[panel._sfOpen]
  if menu then menu:Repaint() end
end

-- What is in force, as chips, between the toolbar and the list: a slim row
-- right-aligned under the find plate, so it ends under the sort cell it
-- springs from, one chip for each filter on and, while one is, one for an
-- order other than the newest first. Each chip is a plate of the house's
-- kind in its selected state, as the lit sort cell is (its fill held
-- legible at any window opacity, its words in the accent's bright tone),
-- with an x at its right end in the chrome's grey that the pointer lights
-- in the accent; a click anywhere on it lets exactly that thing go -- the
-- filter (CT.SetShow, off), or the order back to the newest first for
-- this list, saved as any order is (CT.SetSort). Right to left: the
-- filters, the last set nearest the sort cell, then the order.
--
-- Where they do not all fit the row's width (a long language, several
-- filters), the measured rule: the chips set first fold, from the left,
-- into one "+N" chip -- as few as leave the rest whole -- whose tooltip
-- lists them and whose click opens the menu, where each can still be let
-- go. Never a second row, never a wider window; only a chip alone that is
-- wider than the row is cut short, with an ellipsis.
--
-- The row is RV.CHIP_H tall, the house's tight gap under the toolbar and
-- over the list, and stands only while a filter is on; then the list
-- starts under it instead of a gap under the toolbar, giving up
-- CHIP_H + 2 * tightGap - gap (18 units). With no filter -- whatever the
-- order -- the window is as it always was. Its chips are made once with
-- the panel, as many as a list can need (an order, Received's four
-- filters and the "+N"), and laid out only when what stands, the row's
-- width or the face changes (RV.PaintStrip); nothing is made per refresh.
RV.CHIP_H = 18
RV.CHIP_PAD = 8      -- the words from the chip's left end
RV.CHIP_X_GAP = 4    -- the words to the x's part
RV.CHIP_X_W = 16     -- the x's part, at the chip's right end
RV.CHIP_MAX = 6
RV.CHIP_X_ART = { "uitools-icon-close", "transmog-icon-remove" }

function RV.BuildStrip(panel)
  local T = Th()
  local M = T.Metrics
  local row = CreateFrame("Frame", nil, panel)
  row:SetPoint("TOPLEFT", panel.ViewToggle, "BOTTOMLEFT", 0, -M.tightGap)
  if panel.SearchWrap then
    row:SetPoint("RIGHT", panel.SearchWrap, "RIGHT", 0, 0)
  else
    row:SetPoint("RIGHT", panel, "RIGHT", -M.inset, 0)
  end
  row:SetHeight(RV.CHIP_H)
  -- What stands, left to right (RV.ChipsFor), and each chip's width.
  row.Chips, row.Kinds, row.Ids, row.Widths = {}, {}, {}, {}
  row.fold = 0
  for i = 1, RV.CHIP_MAX do row.Chips[i] = RV.NewChip(panel, row) end
  -- The window resized: the chips laid out again in the room.
  row:SetScript("OnSizeChanged", function() if panel._stripOn then RV.PaintStrip(panel, true) end end)
  row:Hide()
  panel.SFStrip = row
end

-- One chip: a tile plate (no underline) the row's height, selected for
-- good, its words from its left end, and the x -- the search's own clear
-- art, at the chip's size -- in a part of its own at the right end. Its
-- scripts are shared by every chip; what it stands for is on it (kind,
-- id, list), set as it is laid out.
function RV.NewChip(panel, row)
  local T = Th()
  local chip = T.CreatePlate(row, "tile")
  chip:SetHeight(RV.CHIP_H)
  chip.Text:ClearAllPoints()
  chip.Text:SetPoint("LEFT", chip, "LEFT", RV.CHIP_PAD, 0)
  chip.Text:SetJustifyH("LEFT")
  local art = T.FirstAtlas and T.FirstAtlas(RV.CHIP_X_ART)
  local x
  if art then
    x = chip:CreateTexture(nil, "OVERLAY")
    x:SetAtlas(art, false)
    x:SetSize(7, 7)
  else
    x = T.CreateText(chip, "value")
    x:SetText("\195\151")
  end
  x:SetPoint("CENTER", chip, "RIGHT", -RV.CHIP_X_W / 2, 0)
  chip.X, chip.panel = x, panel
  RV.PaintChipX(chip, false)
  chip:RegisterForClicks("LeftButtonUp")
  chip:SetScript("OnClick", RV.ChipClick)
  chip:HookScript("OnEnter", RV.ChipEnter)
  chip:HookScript("OnLeave", RV.ChipLeave)
  T.SetPlateSelected(chip, true)
  chip:Hide()
  return chip
end

-- The x: the chrome's grey at rest, the accent's bright tone under the
-- pointer.
function RV.PaintChipX(chip, lit)
  Th().SetColor(chip.X, lit and "accentBright" or "textSecondary")
end

function RV.ChipEnter(self)
  RV.PaintChipX(self, true)
  if self.kind == "more" then RV.ChipMoreTip(self) end
end

function RV.ChipLeave(self)
  RV.PaintChipX(self, false)
  if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
end

function RV.ChipClick(self)
  local panel = self.panel
  if self.kind == "more" then return RV.OpenSFMenu(panel) end
  if self.kind == "sort" then
    CT.SetSort(panel, self.list, "mailbox")
  else
    CT.SetShow(panel, self.list, self.id, false)
  end
  RV.SFTold(panel)
end

-- The "+N" chip's tooltip: what it folds, as the sort's tooltip says it.
function RV.ChipMoreTip(chip)
  local row, T, L0 = chip:GetParent(), Th(), L()
  T.TipBegin(chip, "ANCHOR_TOPRIGHT")
  T.TipTitle(L0["SF_TITLE"])
  for i = 1, row.fold or 0 do
    if row.Kinds[i] == "sort" then
      T.TipFact(L0["SF_TIP_SORT"], L0[RV.SF_SORT_KEYS[row.Ids[i]]])
    else
      T.TipFact(L0["SF_TIP_SHOW"], RV.ShowName(chip.list, row.Ids[i]))
    end
  end
  T.TipHint(L0["SF_MORE_HINT"])
  GameTooltip:Show()
end

-- What stands, left to right, in the row's own lists: the order where it
-- is not the newest first, then the filters on, in the order they were set
-- (RV.ShowFlags' turns), so the last set stands nearest the sort cell.
-- -> how many.
function RV.ChipsFor(panel, row, list, sort)
  local kinds, ids = row.Kinds, row.Ids
  local n = 0
  if sort ~= "mailbox" then
    n = 1
    kinds[1], ids[1] = "sort", sort
  end
  local def, on = RV.SF[list], RV.ShowOf(panel, list)
  local from = n + 1
  local shows = on and def and def.shows
  for i = 1, shows and #shows or 0 do
    local id = shows[i]
    if on[id] and n < RV.CHIP_MAX - 1 then
      n = n + 1
      kinds[n] = "show"
      -- In among those placed by its turn.
      local j = n
      while j > from and on[ids[j - 1]] > on[id] do
        ids[j] = ids[j - 1]
        j = j - 1
      end
      ids[j] = id
    end
  end
  for i = #kinds, n + 1, -1 do kinds[i], ids[i] = nil, nil end
  return n
end

-- A chip given what it stands for and its words, its words' width let go
-- where a cut had set one.
function RV.DressChip(chip, kind, id, list, words)
  chip.kind, chip.id, chip.list = kind, id, list
  chip.X:SetShown(kind ~= "more")
  if chip._cut then
    chip._cut = nil
    chip.Text:SetWidth(0)
  end
  chip:SetText(words)
end

-- Its width for its words as they measure now: the words between the pad
-- and the x's part, or between two pads for the "+N".
function RV.ChipWidth(chip)
  local text = ceil(Th().TextWidth(chip.Text))
  if chip.kind == "more" then return RV.CHIP_PAD + text + RV.CHIP_PAD end
  return RV.CHIP_PAD + text + RV.CHIP_X_GAP + RV.CHIP_X_W
end

-- The fold: as few of the first chips as leave the rest whole beside a
-- "+N" in `width`, or all but the last. widths[1..n], the snug gap
-- between chips, and moreW(k), the "+k" chip's width. -> how many fold, and
-- the "+N" chip's width (0 for none). Pure arithmetic, for a test to run.
function RV.FoldChips(widths, n, gap, width, moreW)
  local total = 0
  for i = 1, n do total = total + widths[i] + (i > 1 and gap or 0) end
  if total <= width or n < 2 then return 0, 0 end
  local rest, w = total, 0
  for k = 1, n - 1 do
    rest = rest - widths[k] - gap
    w = moreW(k)
    if w + gap + rest <= width then return k, w end
  end
  return n - 1, w
end

-- The "+k" chip's width, measured on the chip that will wear it.
RV.moreChip = nil
function RV.MoreWidth(k)
  local chip = RV.moreChip
  RV.DressChip(chip, "more", k, chip.list, "+" .. k)
  return RV.ChipWidth(chip)
end

function RV.LayChips(panel, row, list, sort, width)
  local gap = Th().Metrics.space.snug
  local chips, widths, kinds, ids = row.Chips, row.Widths, row.Kinds, row.Ids
  local n = RV.ChipsFor(panel, row, list, sort)
  local L0 = L()
  for i = 1, n do
    local chip = chips[i]
    local words = kinds[i] == "sort" and L0[RV.SF_SORT_KEYS[ids[i]]] or RV.ShowName(list, ids[i])
    RV.DressChip(chip, kinds[i], ids[i], list, words)
    widths[i] = RV.ChipWidth(chip)
  end
  local more = chips[n + 1]
  more.list = list
  RV.moreChip = more
  local fold, moreW = RV.FoldChips(widths, n, gap, width, RV.MoreWidth)
  RV.moreChip = nil
  row.fold = fold
  -- Right to left from the row's right end, under the sort cell.
  local x = 0
  local keep = fold > 0 and (moreW + gap) or 0
  for i = n, fold + 1, -1 do
    local chip, w = chips[i], widths[i]
    local room = width - x - keep
    if w > room then
      -- A chip alone wider than the row: its words cut to what is left.
      w = max(RV.CHIP_PAD + RV.CHIP_X_GAP + RV.CHIP_X_W + 1, floor(room))
      chip._cut = true
      Th().FitText(chip.Text, w - RV.CHIP_PAD - RV.CHIP_X_GAP - RV.CHIP_X_W, chip.Text:GetText(), chip)
    end
    chip:ClearAllPoints()
    chip:SetPoint("RIGHT", row, "RIGHT", -x, 0)
    chip:SetWidth(w)
    chip:Show()
    RV.PaintChipX(chip, chip:IsMouseOver())
    x = x + w + gap
  end
  for i = 1, fold do chips[i]:Hide() end
  local used = n
  if fold > 0 then
    -- The "+N", dressed again for its count (the fold measured others).
    RV.DressChip(more, "more", fold, list, "+" .. fold)
    more:ClearAllPoints()
    more:SetPoint("RIGHT", row, "RIGHT", -x, 0)
    more:SetWidth(moreW)
    more:Show()
    used = n + 1
  end
  for i = used + 1, RV.CHIP_MAX do chips[i]:Hide() end
end

-- The row shown or put away with what it stands for (`on`: a filter on
-- the list on screen), the list re-anchored only when it comes or goes,
-- and the chips laid out only when what stands (the list, its order, the
-- count of filter changes, panel._sfGen), the row's width or the face
-- (Theme.FontGeneration) has changed since they last were.
function RV.PaintStrip(panel, on)
  local row = panel.SFStrip
  if not row then return end
  local T = Th()
  if on ~= (panel._stripOn == true) then
    panel._stripOn = on
    row:SetShown(on and not panel._topHidden)
    local area = panel.MailListArea
    if area then
      local M = T.Metrics
      area:ClearAllPoints()
      if on then
        area:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -M.tightGap)
      else
        area:SetPoint("TOPLEFT", panel.ViewToggle, "BOTTOMLEFT", 0, -M.gap)
      end
      area:SetPoint("RIGHT", panel, "RIGHT", -M.inset, 0)
      area:SetPoint("BOTTOM", panel.Footer, "TOP", 0, M.gap)
    end
    -- History in another window (HistoryView's HV.Host) hangs its list
    -- from the row itself.
    if panel.StripMoved then panel.StripMoved(panel, on) end
  end
  if not on then return end
  local list = RV.SFList(panel)
  local sort, gen = RV.SortOf(list), panel._sfGen or 0
  local width = row:GetWidth() or 0
  local fonts = type(T.FontGeneration) == "function" and T.FontGeneration() or 0
  if row._list == list and row._sort == sort and row._gen == gen and row._width == width
      and row._fonts == fonts then
    return
  end
  row._list, row._sort, row._gen, row._width, row._fonts = list, sort, gen, width, fonts
  RV.LayChips(panel, row, list, sort, width)
end

-- The list empty through a filter: under its words (panel.Empty), the way
-- back to every mail (RV.ClearFilter: every filter on the list; the order
-- stays),
-- placed and sized only when shown.
function RV.PaintEmptyClear(panel, on)
  local clear = panel.EmptyClear
  if not clear then return end
  if on and not clear:IsShown() then
    Th().SizeToText(clear, { padding = 2 * Th().Metrics.gap + 8, height = 22 })
  end
  clear:SetShown(on)
end

-- Sizes every segment to the longest rendered caption -- counts included -- and
-- lays them out. A fixed width sized for English "Read (99+)" is what clipped
-- the German and Russian captions into their neighbour.
-- The segments actually on screen, in order. Hiding one is a layout fact,
-- not a special case: everything below sizes and spaces what this returns.
-- Done is this character's read mail, so it steps out while another box is
-- on screen (`other`), and is back the moment this one is; the Inbox cell
-- then names that box (the other box's plate stands in its place).
-- The list is the container's own, filled again on every layout: a list
-- refresh lays the row out, and nothing reads the list past the layout.
local function VisibleSegments(container, other)
  local shown = container._shownSegs
  if not shown then
    shown = {}
    container._shownSegs = shown
  end
  local n = 0
  local tab = RV.Mode() == "tab"
  for i = 1, #container.buttons do
    local seg = container.buttons[i]
    local on = not other and ((seg.segId ~= VIEW_DONE) or tab)
    seg:SetShown(on)
    if on then
      n = n + 1
      shown[n] = seg
    end
  end
  for i = #shown, n + 1, -1 do shown[i] = nil end
  return shown
end

-- History is offered unless the player chose "Never" (Options > General),
-- which turns it off.
function RV.HistoryOn()
  local UI = ns.MailboxUI
  return not (UI and type(UI.GetHistoryDays) == "function") or UI.GetHistoryDays() > 0
end

-- The segments sized as one, as Theme.SizeRow sizes a row -- each as wide
-- as the longest caption with the buttons' padding, never under the
-- buttons' narrowest -- except that a caption carrying a count is measured
-- with each digit of it as the widest digit of the face (MailMemory.
-- WidestDigit): "Inbox (21)" is as wide as "Inbox (29)", so the row stands
-- still while a collect run counts the box down, and moves only when the
-- count loses a digit. The shape measured, "Inbox (55)", is made only when
-- the number of digits, the digit or the caption changes; the width is
-- measured each time, in the face the caption wears now. A caption with no
-- count is measured as it is. Returns the width of one and of the row.
function RV.SizeSegs(panel, shown, opts)
  if #shown == 0 then return 0, 0 end
  local T = Th()
  local M = T.Metrics
  local longest, digit = 0, nil
  for i = 1, #shown do
    local seg = shown[i]
    local n, w = tonumber(seg._count), nil
    if n and n >= 0 then
      digit = digit or ns.MailMemory.WidestDigit(MeasureWith, panel, seg.Text)
      local digits, k = 1, n
      while k >= 10 do
        k = floor(k / 10)
        digits = digits + 1
      end
      local base = seg.baseLabel or ""
      if seg._shapeN ~= digits or seg._shapeD ~= digit or seg._shapeBase ~= base then
        seg._shapeN, seg._shapeD, seg._shapeBase = digits, digit, base
        seg._shape = base .. " (" .. string.rep(digit, digits) .. ")"
      end
      w = MeasureWith(panel, seg.Text, seg._shape, true)
    else
      w = T.TextWidth(seg)
    end
    if w > longest then longest = w end
  end
  local per = floor(max(longest + M.buttonPadding, opts.minWidth or M.buttonMinWidth) + 0.5)
  for i = 1, #shown do
    shown[i]:SetWidth(per)
    shown[i]:SetHeight(opts.height)
  end
  return per, per * #shown + opts.gap * (#shown - 1)
end

local function LayoutViewToggle(panel)
  local container = panel.ViewToggle
  if not container or not container.buttons then return end
  local T = Th()
  -- The ladder's `snug` rung is defined as "two controls acting as one unit
  -- (the segments of a switch)", which is precisely what these are. It was
  -- tightGap, the padding rung, so the group read a shade tighter than the
  -- design says a switch should.
  local gap = T.Metrics.space.snug
  -- Another character's mail: nothing there can be deleted or collected, so
  -- the row is the character's name in the Inbox's place with the picker in
  -- it (from its History, its box), its History and the search.
  local other = AV.Other(panel)
  local shown = VisibleSegments(container, other)

  -- The sizing's options, the container's own and set afresh each time.
  local opts = container._sizeOpts
  if not opts then
    opts = {}
    container._sizeOpts = opts
  end
  local M = T.Metrics
  -- Whose: the other box's plate in the Inbox's place while one is on
  -- screen, and the picker in the left end of whichever names the box,
  -- always, outside the arrange mode (AV.Paint, MailMemory.HostPick).
  local picker = panel.Picker
  local alt = container.alt
  local named = alt and alt:IsShown() and alt.natW
  local host = picker and picker:IsShown() and ((named and alt) or shown[1]) or nil
  if picker then ns.MailMemory.HostPick(picker, host) end
  -- Inbox (or the name) and Done are one ring (RV.JoinSegs): Done over
  -- Inbox's last column, their divider. Inbox alone stands as a plate of
  -- its own.
  local first = shown[1] or (named and alt) or nil
  local last = (named and alt) or shown[#shown]
  RV.JoinSegs(container, first ~= last, first, last)
  local segGap = #shown > 1 and -1 or gap
  opts.height, opts.gap, opts.minWidth = M.segmentHeight, segGap, M.buttonMinWidth
  -- The row reads in order of meaning: whose mail (the picker's cell, and
  -- the other box's name in the Inbox's place while one is on screen), which
  -- list (the segments, then the History clock), which half (Received and
  -- Sent, joined to the clock), then at the far end find (the search) and
  -- order (the sort). Every square -- the clock, the sort -- is one plate
  -- the segments' height, and the controls of one end stand the snug step
  -- apart. Measured first, placed once the name's room is known.
  local per, total = RV.SizeSegs(panel, shown, opts)
  -- Inbox holding the picker: wider by the cap's room, Done as it was.
  local crest = (host ~= nil and host == shown[1]) and (host.lead or 0) or 0
  if crest > 0 then
    host:SetWidth(per + crest)
    total = total + crest
  end
  -- The clock: square when it wears the icon, its caption's width when it
  -- fell back to text. Out of the row, which closes up without it, while
  -- History is off. Another character's History is as much its own as its
  -- box is, so the clock stays beside the Inbox.
  local hist = container.history
  local histW = 0
  if hist then
    local histShown = RV.HistoryOn()
    hist:SetShown(histShown)
    if histShown then
      histW = hist.Icon and M.segmentHeight or ceil(T.TextWidth(hist)) + 2 * M.tightGap + 8
      hist:SetSize(histW, M.segmentHeight)
      total = total + gap + histW
    end
  end
  -- Received and Sent, while History is on screen: over the clock's last
  -- column, one ring with it.
  local sidesW = RV.LayoutSides(panel, container)
  if sidesW > 0 then total = total + sidesW - 1 end

  -- The row's far end: the find plate, the search and the sort as its last
  -- cell. The other box's name is given the room the rest of the row leaves
  -- it (MailMemory.FitPlate). A row short of room has the search give back the room
  -- the sort's cell takes (RV.SortRoom) before the name is cut, and only
  -- that: `least`, the far end with the search at its narrowest and the
  -- name's, is what the row needed before there was a sort.
  local row = PanelWidth(panel) - 2 * M.inset
  local left = total
  -- The bag's switch in the plate or out of it, as its option says, before
  -- the plate is measured (Core/BagView.lua, BV.PlaceSwitch).
  if ns.BagView and panel.SearchWrap then ns.BagView.PlaceSwitch(panel) end
  -- While History's switch stands in the row, the search may give back more
  -- (RV.SearchYield), down to its floor; its natural width is as before.
  local give = panel.SearchWrap and RV.SortRoom(panel) or 0
  local right = panel.SearchWrap and SEARCH_W + give or 0
  give = give + (panel.SearchWrap and RV.SearchYield(panel) or 0)
  -- Never past what the placeholder needs (RV.SearchLeast): a row short of
  -- more raises the window's floor rather than cutting the search's word.
  if panel.SearchWrap then give = min(give, max(0, SEARCH_W - RV.SearchLeast(panel))) end
  local Memory = ns.MailMemory
  if panel.SearchWrap then
    local want = right + (named and min(alt.natW, Memory.PLATE_MAX + (alt.lead or 0)) or 0)
    local given = min(give, max(0, ceil(want - (row - left - M.gap))))
    RV.SizeSearch(panel, given)
    right = right - given
  end
  local least = right - (give - (panel._searchGiven or 0))
  local altW = 0
  if named then
    altW = Memory.FitPlate(alt, row - left - M.gap - right)
    least = least + alt.minW
  end

  -- Placed: the name or the segments at the row's start, the rest after
  -- them. The container keeps its place (the list and the strip hang from
  -- it) and its width is the whole of the row's start.
  local x = 0
  if named then
    alt:ClearAllPoints()
    alt:SetPoint("LEFT", container, "LEFT", x, 0)
    x = x + altW
  end
  for i = 1, #shown do
    local seg = shown[i]
    seg:ClearAllPoints()
    seg:SetPoint("LEFT", container, "LEFT", x + (i - 1) * (per + segGap) + (i > 1 and crest or 0), 0)
  end
  if histW > 0 then
    local at = x + total - histW - (sidesW > 0 and sidesW - 1 or 0)
    hist:ClearAllPoints()
    hist:SetPoint("LEFT", container, "LEFT", at, 0)
    if sidesW > 0 then
      local holder = container.sides.holder
      holder:ClearAllPoints()
      holder:SetPoint("LEFT", container, "LEFT", at + histW - 1, 0)
    end
  end
  x = x + total
  container:SetWidth(max(x, 1))

  -- The hint shares the top row. It is genuinely optional text, so it is shown
  -- only when it fits beside the segments in full: clipping it would be worse
  -- than not showing it, and it has no frame of its own to hang a tooltip on.
  local hint = panel.Hint
  if hint then
    -- A gap either side of it.
    local room = row - x - M.gap - right - M.gap
    hint:SetShown(room >= T.TextWidth(hint) and not AV.Active(panel) and not other)
  end

  PaintViewToggle(panel)

  -- The width this row needs, whatever the window is now: the row's start
  -- as measured with the name at its narrowest, a gap, and the far end.
  -- Where the window is narrower than that, the window's floor is raised to
  -- it (Core/MailboxUI.lua, UI.RefreshCollectWidth) -- which hears of it only
  -- when it moves. Last, so a resize it causes finds the row already laid.
  -- While the arrange mode's header stands in the row's place, the picker
  -- and the other box's name are hidden with it and were measured out
  -- above; the need the row last had shown stands until it shows again
  -- (RV.ShowTopRow lays it out).
  local need = ceil(left + M.gap + least + 2 * M.inset)
  if need ~= panel._needW and not (panel._topHidden and panel._needW) then
    panel._needW = need
    local UI = ns.MailboxUI
    if UI and type(UI.RefreshCollectWidth) == "function" then UI.RefreshCollectWidth() end
  end
  -- While the arrange mode's column header stands in the row's place, what
  -- was just laid out stays out of sight (CT.ArrangeHost).
  if panel._topHidden then RV.HideTopRow(panel) end
end

-- Frozen: Core/MailboxUI.lua reads this for the window's floor. The panel
-- width the top row needs (see LayoutViewToggle); 0 before the first layout.
function CT.MinPanelWidth(panel)
  return panel and panel._needW or 0
end

-- Frozen: Core/MailboxUI.lua calls this when the read-mail option changes.
-- A hidden segment cannot be the one on screen, so the Done view falls back
-- to the inbox -- and that path re-lays the row on its way through.
function CT.RefreshReadMode(panel)
  if not panel or not panel.ViewToggle then return end
  if RV.Mode() ~= "tab" and panel.viewMode == VIEW_DONE then
    SetViewMode(panel, VIEW_COLLECT)
  end
  CT.UpdateTabCounts(panel)
  RequestRefresh(panel)
end

-- Frozen: Core/MailboxUI.lua calls this when History's days change. The
-- row is laid out again, since at "Never" History's plate leaves it (and
-- comes back after). Off, the view lets go of what it last listed, as the
-- record it came from is gone; and a view that is not offered cannot be
-- the one on screen, so History falls back to the inbox, which lists
-- itself.
function CT.RefreshHistoryDays(panel)
  if not panel or not panel.ViewToggle then return end
  LayoutViewToggle(panel)
  if not RV.HistoryOn() and panel._history then Clear(panel._history) end
  if panel.viewMode == VIEW_HISTORY and not RV.HistoryOn() then
    SetViewMode(panel, VIEW_COLLECT)
  else
    RequestRefresh(panel)
  end
end

-------------------------------------------------------------
-- Segment counts
-------------------------------------------------------------

-- The true count, however large: the segments and buttons are measured from
-- their rendered captions, so three digits cannot push a neighbour out (a
-- "99+" cap used to stand in for that).
local function FormatCount(n)
  return tostring(n)
end

-- The dot that sets quiet words apart from a caption: the list's last line.
RV.SLOT_DOT = " \194\183 "

-- panel -> nothing. The three numbers come from CT.InboxCounts and from nowhere
-- else, which is what guarantees the arithmetic a reader will do on them --
-- Collect + Done = All -- actually holds rather than merely tending to.
function CT.UpdateTabCounts(panel)
  local container = panel and panel.ViewToggle
  if not container or not container.buttons then return end

  -- No count of a list the game has not answered for yet (RV.Cold): the
  -- plate's name alone until it has.
  local show = ShowTabCounts() and not panel._cold
  -- Asked for only when a caption will carry it: with the option off the walk
  -- this can trigger would be paid for a number nobody is shown.
  local toCollect, done, total, server
  if show then toCollect, done, total, server = CT.InboxCounts() end
  local tabbed = RV.Mode() == "tab"

  for i = 1, #container.buttons do
    local seg = container.buttons[i]
    local base = seg.baseLabel or seg:GetText() or ""
    if show then
      -- Each segment counts the mail it holds. The Inbox is the whole box --
      -- read mail with nothing left included, and mail the server holds past
      -- what the client lists -- unless read mail has a Done tab of its own,
      -- which then counts it. What there is to COLLECT is the number on the
      -- button that collects it.
      local n
      if seg.segId == VIEW_DONE then
        -- With the read letters kept in Done it lists (RV.KeptList).
        n = done + RV.keptAll
      elseif tabbed then
        -- The mail past the list, less the read letters kept in Done
        -- (RV.KeptList), which the Done tab counts: Inbox and Done add up
        -- to the box.
        n = toCollect + max(0, server - total - RV.keptAll)
      else
        n = server
      end
      seg:SetText(base .. " (" .. FormatCount(n) .. ")")
      -- The number, for its width's shape (RV.SizeSegs).
      seg._count = n
    else
      seg:SetText(base)
      seg._count = nil
    end
  end

  -- The captions just changed length, so the row has to be measured again.
  LayoutViewToggle(panel)
end

-------------------------------------------------------------
-- Other characters
--
-- The Mail tab shows another character's box, as Mail Memory remembers it:
-- pick a character with the cell at the row's start and the list is that
-- box -- read-only, the same rows, the name in its class colour in the
-- Inbox's cell beside it; this character, first in the list, is the way
-- back. The toggle inside the
-- search box searches every character's box at once, each character's
-- matches under its name. The mailbox closing puts everything back to this
-- character's own box, so a later visit never opens on somebody else's mail.
-------------------------------------------------------------

function AV.Memory()
  local Memory = ns.MailMemory
  if not (Memory and type(Memory.RowsFor) == "function") then return nil end
  local UI = ns.MailboxUI
  if UI and type(UI.GetOption) == "function" and not UI.GetOption("mailMemory") then return nil end
  return Memory
end

-- Showing another box, or every box's matches for a search. On History the
-- toggle widens the search to every character's History instead, which is
-- History's own list (HV.BuildHistoryList), not the boxes'.
function AV.Active(panel)
  if not panel or not AV.Memory() then return false end
  -- History lists whoever's mail the picker chose: its own list, not a box.
  if panel.viewMode == VIEW_HISTORY then return false end
  if panel._alt then return true end
  return panel._searchAll == true and Searching(panel)
end

-- Whether the search box searches History: History on screen, this
-- character's or the one the picker chose.
function AV.History(panel)
  return panel ~= nil and panel.viewMode == VIEW_HISTORY
end

-- Inbox to History or back (SetViewMode): a search is a question about the
-- list on screen, so the next one starts empty and on this character alone.
-- Quiet: the caller refreshes the list once. Neither view is another box, so
-- the row's layout stands and only the box itself is painted again.
function AV.ResetSearch(panel)
  panel._searchAll = false
  local box = panel.SearchBox
  if box and box:GetText() ~= "" then
    panel._searchQuiet = true
    box:SetText("")
    panel._searchQuiet = nil
  end
  panel._searchOn = false
  if panel.Search then AV.PaintSearch(panel, panel._searchOthers) end
end

-- The search box's part of the paint: the every-character toggle, shown
-- while there is another box to search (`others`, as AV.Paint last found)
-- -- on History, another character's History -- and its tint; the
-- placeholder, saying what the box searches; and the sort and filter
-- beside it, on every list (RV.PlaceSort).
function AV.PaintSearch(panel, others)
  panel._searchOthers = others
  local history = AV.History(panel)
  local toggle = others
  if history then
    local Memory = AV.Memory()
    local others = Memory and (RV.SentShown(panel) and Memory.SentOthers or Memory.HistoryOthers)
    toggle = others ~= nil and others()
  end
  panel.Search.PaintToggle(panel._searchAll)
  panel.Search.Place(toggle)
  RV.PlaceSort(panel, true)
  -- Its words follow the list, and the room the toggle just left them.
  panel._searchHistory = history
  RV.FitPlaceholder(panel)
end

-- Showing another character's box -- one box, not every box's matches: the
-- state the plate stands for, and the one this character's Done and History
-- step out of the row for.
function AV.Other(panel)
  return panel ~= nil and panel._alt ~= nil and AV.Memory() ~= nil
end

-- The cell that names the list on screen is lit: the other box's plate
-- while its box is on screen, not while its History is (the clock is).
function AV.Lit(panel)
  return AV.Other(panel) and panel.viewMode ~= VIEW_HISTORY
end

-- The other box's plate, measured when its box is put on screen
-- (MailMemory.MeasurePlate, the rule Mail Memory's window names its box
-- by): its name inked for the ground it stands on, and its count as the
-- Inbox's would be, with Show mail counts.
function AV.MeasurePlate(panel, plate, Memory, who)
  local count = ""
  if ShowTabCounts() then
    -- With mail that came uncounted, "N+" or "new" (MailMemory.CountText).
    local n, uncounted = Memory.BoxCount(who.realm, who.name)
    count = " (" .. ((uncounted and Memory.CountText) and Memory.CountText(n, true) or FormatCount(n)) .. ")"
  end
  Memory.MeasurePlate(plate, who.realm, who.name, count, AV.Lit(panel), MeasureWith, panel)
end

-- The picker's crest, the toggle's tint, the other box's name beside Inbox,
-- and where the hint stops -- everything the state above changes on screen.
function AV.Paint(panel)
  if not (panel and panel.Picker) then return end
  -- A panel nobody sees is painted when it shows (its OnShow), first, as
  -- it would have been: nothing is asked of Mail Memory for it until then.
  if not panel:IsVisible() then
    panel._avStale = true
    return
  end
  panel._avStale = nil
  local T = Th()
  local M = T.Metrics
  local Memory = AV.Memory()
  local others, hidden = false, 0
  if Memory then others, hidden = Memory.HasOthers() end
  local who = panel._alt

  -- The character list while there is another box to pick, one on screen,
  -- or a character the list would offer but the player hid: it then holds
  -- this character and the Hidden foot, the one way back to them from here.
  -- A character with no other box at all, or with Mail Memory off, has no
  -- list, and the picker's clicks are the plate's own.
  local picking = (others and true or false) or who ~= nil or (tonumber(hidden) or 0) > 0
  panel._picking = picking
  -- The cap always: the picker in the plate that names the box, before that
  -- plate is measured, so the crest's room is part of the plate in every
  -- state (MailMemory.HostPick), and that box's class icon on it. With the
  -- Class icons option on None, no cap and no room for it: the picker still
  -- covers the plate, so its click and tooltip are the same.
  panel.Picker:Show()
  local box = panel.ViewToggle
  local MM = ns.MailMemory
  if box and MM then MM.HostPick(panel.Picker, who and box.alt or box.buttons[1]) end
  if MM and MM.PaintCap then
    MM.PaintCap(panel.Picker, who and who.realm or ns.Helpers.PlayerRealm(),
      who and who.name or ns.Helpers.PlayerName())
  end

  -- The every-character toggle shows while there is another box to search
  -- (a hidden character's is not searched), and the box says what it
  -- searches.
  AV.PaintSearch(panel, others and true or false)

  -- The other box's name and count, in the Inbox's cell, the picker that
  -- chose it in its left end. No realm -- the list the name was picked from
  -- said which -- and never wider than the row can give it: a long name is
  -- cut, its count kept (MailMemory.FitPlate, from the row's layout below,
  -- which places it). Measured from the full caption, so a cut never feeds
  -- the next width.
  local plate = panel.ViewToggle and panel.ViewToggle.alt
  if plate then
    if who and Memory then
      AV.MeasurePlate(panel, plate, Memory, who)
      plate:SetHeight(M.segmentHeight)
      plate:Show()
    else
      plate:Hide()
    end
  end
  LayoutViewToggle(panel)
  if RV.ApplyFooter then RV.ApplyFooter(panel) end
end

-- who: { realm, name } of another character, or nil for this one.
function AV.Show(panel, who)
  -- A box picked from History, or History back from one: the search was
  -- asked of the other list (AV.ResetSearch). Refreshed below.
  local history = AV.History(panel)
  panel._alt = who
  if AV.History(panel) ~= history then AV.ResetSearch(panel) end
  ClearSelection(panel)
  if panel.Detail then panel.Detail:Hide() end
  if panel.MailListScroll then panel.MailListScroll:SetVerticalScroll(0) end
  AV.Paint(panel)
  CT.RefreshMailList(panel)
  -- This box's own list again: mail that arrived meanwhile is asked for.
  if who == nil then CT.ArrivalBack() end
end

-- Back to this character's own box. Whether there was anywhere to come back
-- from.
function AV.Leave(panel)
  -- Only from somewhere: the toggle on with nothing typed changes nothing
  -- on screen, and a segment click leaves it be.
  if not (panel and (panel._alt or AV.Active(panel))) then return false end
  panel._searchAll = false
  AV.Show(panel, nil)
  return true
end

-- Mail arrived while the window is open (MailboxUI, InboxAsk.Arrived):
-- what of the tab keeps the list from being asked for now, as a word, or
-- nil. "view": History, another character's box or every box's matches
-- are on screen, where the inbox's list is not; the ask waits for the way
-- back to this box (CT.ArrivalBack). "selection": rows are picked, and a
-- change in the box's count lets every pick go (RV.SelectionHolds); a
-- collect of them asks as its run ends. "samples": Test mail stands in
-- the list's place. Fields and calls only; nothing made.
function CT.ArrivalWaits(panel)
  if not panel then return nil end
  if panel.viewMode == VIEW_HISTORY or AV.Active(panel) then return "view" end
  if SelectionCount(panel) > 0 then return "selection" end
  if panel._preview then return "samples" end
  return nil
end

-- Back on this box's own list from History or another box: an arrival
-- that waited for it is asked for now (MailboxUI, UI.ArrivalOwed, which
-- does nothing when none waits).
function CT.ArrivalBack()
  local UI = ns.MailboxUI
  if UI and type(UI.ArrivalOwed) == "function" then UI.ArrivalOwed() end
end

-- A right-click on the picker: back to this character's own box -- the
-- list closes, and the view on screen before the visit returns. From this
-- character's own box it does nothing. Whether there was anywhere to come
-- back from.
function AV.Back(panel)
  if not AV.Other(panel) then return false end
  local Memory = ns.MailMemory
  if Memory and Memory.ClosePicker then Memory.ClosePicker() end
  AV.Leave(panel)
  -- The tooltip under the pointer spoke of the box just left: the plate's
  -- goes with the plate, the picker's is said again without the way back.
  local plate, picker = panel.ViewToggle and panel.ViewToggle.alt, panel.Picker
  if plate and GameTooltip:IsOwned(plate) then GameTooltip:Hide() end
  if picker and GameTooltip:IsOwned(picker) then
    if picker:IsShown() then AV.PickerTip(picker, panel) else GameTooltip:Hide() end
  end
  return true
end

-- This character, the character list's first row, picked: its own Inbox,
-- from anywhere -- another box, another character's History, its own
-- History or Done. The list on screen changes once.
function AV.Home(panel)
  if panel.viewMode == VIEW_COLLECT then return AV.Leave(panel) end
  if panel._alt or panel._searchAll then
    panel._alt, panel._searchAll = nil, false
    if panel.Detail then panel.Detail:Hide() end
    AV.Paint(panel)
  end
  SetViewMode(panel, VIEW_COLLECT)
  return true
end

-- The tooltip of the plate the picker lies over: what it names -- Inbox,
-- or the other character's whole name, realm and all, since the plate may
-- show only its start -- then its clicks: the list, only while a click
-- opens it (the plate lit, and a list to open: on an unlit one the click is
-- the plate's own, back to that Inbox, and the plate's name says so), and
-- the way back only while there is one to take. With no list at all, none:
-- Inbox without a cap has no tooltip either. Beside the window, its top
-- level with the plate's, as Mail Memory's plate has it (his f109 R03 pick:
-- MM.PlateTipShow, measured on Postbox's own font string).
function AV.PickerTip(picker, panel)
  if not panel._picking then return end
  -- None while its list is open: it would stand over the list (MM.OpenPicker).
  local Memory = AV.Memory()
  if Memory and Memory.PickerOpen and Memory.PickerOpen(picker) then return end
  local T = Th()
  local host = picker.host
  local name = host and host == (panel.ViewToggle and panel.ViewToggle.alt) and host.fullName
  local beside = Memory and Memory.PlateTipShow
  T.TipBegin(picker, beside and "ANCHOR_NONE" or "ANCHOR_TOPRIGHT")
  local title = name or (host and host.baseLabel) or L()["VIEW_INBOX"]
  T.TipTitle(title)
  local width = T.TipTextWidth(title, "head")
  -- The characters the player hid that the list would offer, as its foot
  -- counts them: the list keeps them under that foot.
  if Memory then
    local _, hidden = Memory.HasOthers()
    hidden = tonumber(hidden) or 0
    if hidden > 0 then
      local said = string.format(L()["PICKER_HIDDEN"], hidden)
      T.TipLine(T.TipTone("muted", said))
      width = max(width, T.TipTextWidth(said))
    end
  end
  -- As the picker's click decides it.
  if not (host and not host.isSelected and host:GetScript("OnClick")) then
    T.TipHint(L()["PICKER_SWITCH_HINT"])
    width = max(width, T.TipTextWidth(L()["PICKER_SWITCH_HINT"], "hint"))
  end
  if AV.Other(panel) then
    T.TipHint(L()["PICKER_BACK_HINT"])
    width = max(width, T.TipTextWidth(L()["PICKER_BACK_HINT"], "hint"))
  end
  -- The window: the panel stands in its content frame.
  local content = panel:GetParent()
  local window = content and content:GetParent() or panel
  if beside then beside(window, picker, width) else GameTooltip:Show() end
end

-- A character's heading among every box's matches, clicked: that box.
function AV.OpenHeader(panel, realm, name)
  panel._searchAll = false
  if panel.SearchBox then panel.SearchBox:SetText("") end
  local mine = (realm == ns.Helpers.PlayerRealm() and name == ns.Helpers.PlayerName())
  AV.Show(panel, (not mine) and { realm = realm, name = name } or nil)
end

-- Frozen: Core/MailboxUI.lua calls this when Mail Memory is switched on or
-- off. Off, there is no other box to show, so this character's comes back;
-- `home` brings it back regardless (Reset everything: the others are gone).
function CT.RefreshOthers(panel, home)
  if not panel then return end
  if home or not AV.Memory() then
    panel._alt, panel._searchAll = nil, false
  end
  AV.Paint(panel)
  RequestRefresh(panel)
end

-- Frozen: Core/MailboxUI.lua calls this when Show mail counts changes: the
-- counts the segments and the buttons do not carry -- the read mail's bar,
-- where it stands, and another character's plate -- painted again.
function CT.RepaintBoxCounts(panel)
  if not panel then return end
  local divider, notch, pin = panel.Divider, panel.Notch, panel.DividerPin
  if (divider and divider:IsShown()) or (notch and notch:IsShown()) or (pin and pin:IsShown()) then
    CT.RebindRows(panel)
  end
  if AV.Other(panel) then AV.Paint(panel) end
end

-- Frozen: Core/MailboxUI.lua calls this for every way into Mail Memory while
-- a mailbox is open -- the character list, under its button.
function CT.OpenPicker(panel)
  local Memory = AV.Memory()
  if not (panel and panel.Picker and Memory) then return end
  -- The arrange mode's header stands where the picker's cell would be: its
  -- list waits for the row (RV.HideTopRow).
  if panel._topHidden then return end
  -- Timed on the visit's record (Postbox.lua, 5b): the list's frame is built
  -- on the first.
  local perf = ns.Perf
  local perfAt = perf and perf.visit and perf.Mark()
  if not panel._picking then AV.Paint(panel) end
  if not panel._picking then
    -- No other character has a box to show: say so, not a dead click. A
    -- hidden one the list would offer keeps the list (AV.Paint), the way
    -- back to them, so this is said of none at all.
    local _, hidden = Memory.HasOthers()
    ns.Print(L()[(tonumber(hidden) or 0) > 0 and "MEMORY_NO_OTHERS_HIDDEN" or "MEMORY_NO_OTHERS"])
    return
  end
  -- This character, first in the list, is the way home (AV.Home).
  Memory.OpenPicker(panel.Picker, panel._alt, function(realm, name, isMe)
    if isMe then AV.Home(panel) else AV.Show(panel, { realm = realm, name = name }) end
  end)
  if perfAt then perf.Done("picker", perfAt) end
end

-- Another character's box in the Mail tab, as a pick from its character
-- list shows it: the options' summary, at a mailbox (MailMemory.OpenCharacter).
function CT.ShowCharacter(realm, name)
  local UI = ns.MailboxUI
  local frame = UI and UI._frame
  if not (frame and frame:IsShown() and type(realm) == "string" and type(name) == "string") then return end
  if UI._state.activeTab ~= "collect" and type(UI.SelectTab) == "function" then UI.SelectTab("collect") end
  local panel = frame.Tabs and frame.Tabs.collect
  if not panel then return end
  AV.Show(panel, { realm = realm, name = name })
  -- A box was asked for: from History, the Inbox is the list that shows it
  -- (the picker keeps the list; this is not the picker).
  if panel.viewMode == VIEW_HISTORY then SetViewMode(panel, VIEW_COLLECT) end
end

-- The pool of memory rows, built by Mail Memory (one row construction for
-- both windows) and placed here at the list's own pitch.
function AV.Row(panel, slot)
  local pool = panel._avPool
  local row = pool[slot]
  if row then return row end
  row = ns.MailMemory.NewRow(panel.MailListChild)
  row:SetHeight(COMPACT_ROW_HEIGHT)
  -- A plain click says nothing can be taken here (RV.AwayUp); every click
  -- still passes on to the list, as before.
  if row.SetMouseClickEnabled then
    row._panel = panel
    row:SetMouseClickEnabled(true)
    row:SetScript("OnMouseDown", RV.AwayDown)
    row:SetScript("OnMouseUp", RV.AwayUp)
  end
  pool[slot] = row
  return row
end

function AV.HideRows(panel)
  local pool = panel._avPool or {}
  for i = 1, #pool do pool[i]:Hide() end
end

-- The rows, their columns, the note under them and the totals they carry.
-- Returns earned, spent and how many rows are listed.
function AV.Build(panel, query)
  local Memory = AV.Memory()
  local who = panel._alt
  -- Mail Memory keeps the box's order and expiry; the rest, and the
  -- filter, are put on its rows here (RV.ShapeRows).
  local order = RV.Sort()
  local show = RV.ShowOf(panel, "inbox")
  -- What is asked of the box, in a table kept for it.
  local opts = panel._avOpts
  if not opts then
    opts = {}
    panel._avOpts = opts
  end
  opts.query, opts.all, opts.sort = query, panel._searchAll, order
  local rows, info = Memory.RowsFor(who and who.realm, who and who.name, opts)
  -- The arrange mode's Preview mail: the samples, as remembered mail.
  if panel._preview and Memory.PreviewRows then rows = Memory.PreviewRows(order) end
  rows = RV.ShapeRows(panel, rows, order, show)
  panel._avRows, panel._avInfo = rows, info
  -- The moment the columns are measured at is the one the rows are drawn
  -- at (AV.UpdateRows), so an age measured as "9m" is not drawn as "10m".
  local now = time()
  panel._avNow = now
  panel._avCols = (#rows > 0) and Memory.MeasureRows(panel, rows, now, AV.Row(panel, 1)) or {}

  local earned, spent = 0, 0
  for i = 1, #rows do
    local mail = rows[i]
    -- What the box held when seen: not what is known to have come since,
    -- nor the mail Postbox sent it since (Mail Memory's SentBlock), nor
    -- mail whose time ran out since: it is no longer there to collect.
    if not mail.header and not mail.pending and not mail.sent and not mail.note
        and (tonumber(mail.expires) or 0) > now then
      earned = earned + (tonumber(mail.money) or 0)
      spent = spent + (tonumber(mail.paid) or 0) + (tonumber(mail.cod) or 0)
    end
  end

  -- The note where the sweeps stand: whose box and when it was seen, and
  -- where to go to collect it; or what a search of every box found.
  local note, why, name
  if info.matched and panel._searchAll and query ~= "" then
    -- A count says nothing of where to collect: lit, the line says it.
    why = true
    -- Through a filter, what it left: the rows and their headings.
    local matched, chars = info.matched, info.onCharacters or 0
    if show then
      matched, chars = 0, 0
      for i = 1, #rows do
        -- The line over a box's expired mail (`note`) is no character's.
        if rows[i].header then
          if not rows[i].note then chars = chars + 1 end
        else
          matched = matched + 1
        end
      end
    end
    note = ns.Plural("MEMORY_MATCHES", matched)
    if chars > 1 then
      note = note .. "  " .. ns.Plural("MEMORY_ON_CHARACTERS", chars)
    end
  elseif who and info.snapshot then
    -- The name inked for the window the note stands on (Theme.OnWindow);
    -- handed on as it stands in the words, so a lit line underlines it.
    name = Memory.ClassName(who.realm, who.name, true, "window")
    -- Asked to log in only while mail still waits there (the tally's
    -- `collect`, which every count reads); else said that nothing does.
    if (tonumber(info.collect) or 0) > 0 then
      note = L()("ALT_NOTE", Memory.AgeText(info.snapshot), name)
    elseif info.wayAt and Memory.ClockText then
      -- s40 L01: nothing to collect yet, but sales on their way: when the
      -- first one's gold lands (MailMemory's info.wayAt), the time the
      -- sales line over it shows. Nothing runs for it: once it has landed,
      -- the next refresh counts it to collect and asks to log in.
      note = L()("ALT_NOTE_WAY", Memory.AgeText(info.snapshot), Memory.ClockText(info.wayAt))
      name = nil
    else
      note = L()("ALT_NOTE_NONE", Memory.AgeText(info.snapshot))
      name = nil
    end
  else
    note = Memory.SeenText(info.snapshot)
  end
  -- Through the bag's setter, which keeps a lit line lit (BV.SetNote).
  local Bag = ns.BagView
  if Bag and Bag.SetNote then Bag.SetNote(panel.AltNote, note, why, name) else panel.AltNote:SetText(note) end
  return earned, spent, #rows
end

function AV.UpdateRows(panel)
  local stride = COMPACT_ROW_HEIGHT + ROW_GAP
  panel._rowStride = stride
  local rows = panel._avRows or {}
  local scroll = panel.MailListScroll
  local viewport = scroll:GetHeight() or 0
  local offset = scroll:GetVerticalScroll() or 0
  local first = max(1, floor(offset / stride) + 1)
  local last = first - 1
  if viewport > 0 then last = min(#rows, ceil((offset + viewport) / stride)) end
  local now = panel._avNow or time()
  local used = 0
  -- A heading's click, made once per panel.
  local onHeader = panel._avOnHeader
  if not onHeader then
    onHeader = function(realm, name) AV.OpenHeader(panel, realm, name) end
    panel._avOnHeader = onHeader
  end
  -- The box each row is from, for its sender's class and for where its
  -- items can be taken (MM.RowRealm).
  local Memory = ns.MailMemory
  local realm, name
  if Memory.RowRealm then realm, name = Memory.RowRealm(rows, first, panel._avInfo) end
  for i = first, last do
    used = used + 1
    local row = AV.Row(panel, used)
    local y = -((i - 1) * stride)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", panel.MailListChild, "TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", panel.MailListChild, "TOPRIGHT", 0, y)
    if rows[i].header then realm, name = rows[i].realm, rows[i].name end
    Memory.FillRow(row, rows[i], now, panel._avCols, i, onHeader, realm, name)
  end
  local pool = panel._avPool
  for i = used + 1, #pool do pool[i]:Hide() end
end

-------------------------------------------------------------
-- Mail rows :: the pool
--
-- WoW cannot free a frame. The previous build hid every row and re-parented it
-- to nil on each refresh, then built fresh frames -- so a fifty-mail run, which
-- refreshes once per mail, leaked on the order of 2500 frames for the session.
--
-- Rows are therefore acquired by viewport slot and released by hiding. Every
-- script is installed once, at creation, and reads the mail it is bound to from
-- a field re-written on each bind: a closure per row per refresh is the second
-- leak, and the one that is easy to reintroduce.
-------------------------------------------------------------

local ShowDetail, CollectSingleMail, DeleteOneMail  -- forward declarations

-- ONE reading of a click on a mail row, and the only one. The row, the icon
-- hover area laid on top of it and the row's own tooltip hint all come through
-- here, so what a gesture does and what the tooltip says it does cannot drift
-- apart -- which they would the moment either was decided twice.
--
-- Two mappings, chosen by the `previewOnClick` option, and both are the same
-- pair of verbs the other way round:
--
--                     option OFF (default)      option ON
--   left              collect                   open the mail
--   right             open the mail             collect
--
-- Shift-click used to be a second spelling of right-click. It is a selection
-- gesture now (see "Selection"), which is why it appears in neither column.
--
-- A FINISHED mail has nothing to collect, so every button opens it under either
-- mapping. That is a property of the MAIL and not of the view it is being listed
-- in: the same mail behaves identically under "Done" and under "All", which is
-- what stops a gesture meaning two things depending on which segment is lit.
-- An unread LETTER with nothing attached (MailService, Mail.IsLetter) opens
-- the same way, on either button under either mapping: it has nothing to
-- collect either, and a collect would only read it unseen. Back finds it
-- read, under the bar, as a finished mail's reading ends. Shift and Ctrl
-- still pick it, as any mail still to collect.
--
-- Why an alternate gesture exists at all: when the server refuses a take ("You
-- can't carry any more of those items") the mail stays in the to-collect list,
-- and without this the only way to see what is in it, or read what it says,
-- would be to collect it -- which is the thing that will not work.
--
-- Returns true to preview, false to collect. `index`: the row's mail as the
-- inbox now stands (RV.Acting).
local function PreviewGesture(row, button, index)
  if row.mailDone or Mail().UnreadLetter(index) then return true end
  local alternate = (button == "RightButton")
  if PreviewOnClick() then return not alternate end
  return alternate
end

local function ActivateRow(row, button)
  local panel = row.panel
  if not panel then return end
  -- A read letter kept in Done names no inbox mail: its own click.
  if row.kept then return RV.KeptClick(row, button) end
  -- Only while the row is bound as the inbox now stands (RV.Acting).
  local index = RV.Acting(row)
  if not index then return end
  -- While the columns are being arranged a press on a row takes the column
  -- under it (Core/Arrange.lua lays a cover of its own over the list), and
  -- nothing that reaches a row may collect or open a mail.
  if RV.Arranging(panel) then return end
  -- While Return and Delete show on the rows, held or kept on, a click on
  -- the row or its icon is its mark's: it returns, or deletes finished
  -- mail, and nothing collects or opens; a right-click puts the marks away
  -- and goes on below as the row's own (RV.Marks.Click).
  if RV.Marks.Click(row, button, index) then return end

  -- A modified left-click is a selection gesture, under either mapping and
  -- on either button's verb: shift extends a range from the last row picked,
  -- ctrl picks or unpicks the one row. See "Selection" above.
  if button == "LeftButton" and not row.mailDone then
    if IsShiftKeyDown() then SelectRange(panel, row) return end
    if IsControlKeyDown() then SelectToggle(panel, row) return end
  end

  if not PreviewGesture(row, button, index) then
    -- A run owns the inbox until it ends, between its mails as much as
    -- during a take: a click's collect is no part of it, and taking the
    -- channel from it would stop it. Ignored, as the preview below is.
    if CT.IsRunning() then return end
    CollectSingleMail(panel, index, nil)
    return
  end

  -- A run owns every inbox index for its whole duration, and the overlay is
  -- addressed by index -- CloseDetailIfStale hides it outright while one is
  -- active, so an overlay opened mid-run would appear and vanish. This is the
  -- same "one sequence at a time" the collect path gets for free from
  -- MailService's channel ownership; the preview path issues no command, so it
  -- has to state it.
  if CT.IsRunning() then return end
  ShowDetail(panel, index)
end

-------------------------------------------------------------
-- Mail rows :: the two layouts
--
--   STANDARD  two lines beside a 28px icon: sender and subject on the first,
--             the meta line -- gold, C.O.D., slots left, category, expiry,
--             invoice breakdown -- on the second.
--   COMPACT   one line beside an 18px icon: sender, then subject, with the
--             essentials of the meta line right-aligned at the trailing edge.
--             The category and the invoice breakdown are not drawn at all; the
--             row's hover tooltip carries the WHOLE meta line instead, so
--             nothing a standard row says stops being reachable.
--
-- A row is pooled and recycled between the two, so this re-sizes only when the
-- mode a row is wearing is not the mode it is being bound into -- which for the
-- overwhelmingly common case (the option never changes mid-session) is once, at
-- build. WHERE each column stands is the arrangement's, and RV.Place decides it
-- on every bind for both layouts; everything that depends on the MAIL -- which
-- trailing controls are showing, how wide each string may be -- stays in
-- BindRow.
--
-- `row._compact` starts nil, so a freshly built row is always sized by the
-- first call: BuildRow deliberately leaves every mode-dependent size unset
-- rather than duplicating one of the two branches below.
-------------------------------------------------------------

local function ApplyRowMode(row, compact, height)
  if row._compact == compact then return end
  row._compact = compact

  local iconSize = compact and ROW_ICON_COMPACT or ROW_ICON
  local deleteSize = compact and ROW_DELETE_COMPACT or ROW_DELETE

  row:SetHeight(height)

  -- The hit area is SetAllPoints(row.Icon), so it follows the icon wherever
  -- the arrangement puts it; the stripe is SetAllPoints(row), so it follows
  -- the height.
  row.Icon:SetSize(iconSize, iconSize)

  -- The BUTTON is the hit area and keeps the full size; only its glyph is inset.
  row.Delete:SetSize(deleteSize, deleteSize)
  if row._deleteTexture then
    local glyphSize = max(deleteSize - 2 * DELETE_GLYPH_INSET, 1)
    row.Delete.Glyph:SetSize(glyphSize, glyphSize)
  end
end

local function BuildRow(panel)
  local T = Th()
  local row = CreateFrame("Button", nil, panel.MailListChild)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row.panel = panel
  -- One of the list's rows (RV.Acting: RV.ShutArm's hold).
  row.__listRow = true

  -- The read/unread mark: a flat dot in the theme's two colours. A dot, not
  -- a square, and one pixel smaller than the space it is given -- the row
  -- has two marks at its left edge now (the selection bar sits on the edge
  -- itself) and a square beside a bar read as one shape. Where it stands is
  -- the arrangement's (RV.Place, RV.DotX): first, it is centred between the
  -- row's edge and the icon's column, clear of the bar. A soft shadow under
  -- it holds it over a bright scene.
  row.Indicator = row:CreateTexture(nil, "ARTWORK")
  row.Indicator:SetSize(ROW_INDICATOR - 1, ROW_INDICATOR - 1)
  row.Indicator:SetTexture(WHITE)
  if type(row.CreateMaskTexture) == "function" then
    local mask = row:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask",
                    "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(row.Indicator)
    row.Indicator:AddMaskTexture(mask)
  end
  RV.ShadeDot(row)

  -- Sized by ApplyRowMode, which the virtualiser calls before it binds
  -- anything to this row, and placed by the bind. Same for the texts below
  -- it; the delete control is sized there too.
  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  -- The row's icon IS the first attachment whenever the mail has one -- that is
  -- what Mail().GetMailIcon resolves to -- so hovering it should say which item,
  -- at its real quality, with its real count. A texture cannot take mouse input,
  -- so the hover area is a button laid exactly over it; and because the whole
  -- row surface is clickable, that button has to forward its clicks or the icon
  -- would be a dead hole in the middle of the row.
  row.IconHit = CreateFrame("Button", nil, row)
  row.IconHit:SetAllPoints(row.Icon)
  row.IconHit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row.IconHit:SetScript("OnClick", ns.Guard(function(self, button)
    ActivateRow(self:GetParent(), button)
  end))
  row.IconHit:SetScript("OnEnter", function(self)
    local owner = self:GetParent()
    RV.ptr = self
    -- Moving onto a child that takes the mouse fires the ROW's OnLeave, so the
    -- hover paint is re-asserted here; without it the row visibly unhighlights
    -- while the cursor is still on it.
    Th().StyleMailRow(owner, owner._rowIndex, true)
    RV.Marks.Light(owner)
    local index = LiveIndex(owner)
    -- A sample of Test mail: the same hover from its own items (RV.SampleIcon).
    if not index and owner.fanSource and owner.fanSource == RV.SampleFan then
      return RV.SampleIcon(self, owner)
    end
    -- A row remembered past the list: its own tooltip, from its icon too.
    if not index and owner.rem then return RV.RemTip(owner, self) end
    if not index and owner.kept then return RV.KeptTip(owner, self) end
    if not (index and owner.iconSlot) then return end
    -- A mail with several items lists them all; one item, its own tooltip.
    -- Where the player chose the fan and it may open here, it opens after a
    -- rest instead, and nothing shows before it (RV.FanHover).
    if (owner.iconItems or 0) > 1 then
      if RV.FanHover(owner) then return end
      RV.ItemsTooltip(self, index, owner.iconItems)
      return
    end
    -- The item's own tooltip, then what the row's tooltip would have said
    -- of it beyond that: why it is stuck, and the row's gestures (the icon
    -- is part of the row, and clicks through to it).
    if ShowAttachmentTooltip(self, index, owner.iconSlot) then
      RV.TipState(Mail().StuckReason(index))
      if RV.Marks.goal == 1 then
        RV.Marks.Hint(owner, index)
      elseif not owner.mailDone then
        Th().TipHint(PreviewOnClick() and RawKey("HINT_ROW_COLLECT") or RawKey("HINT_ROW_PREVIEW"))
      end
      GameTooltip:Show()
    end
  end)
  row.IconHit:SetScript("OnLeave", function(self)
    local owner = self:GetParent()
    if RV.ptr == self then RV.ptr = nil end
    Th().StyleMailRow(owner, owner._rowIndex, false)
    RV.Marks.Light(owner)
    GameTooltip:Hide()
    RV.FanLeave(owner)
  end)

  row.Sender = T.CreateText(row, "label")
  row.Sender:SetJustifyH("LEFT")

  row.Subject = T.CreateText(row, "value")
  row.Subject:SetJustifyH("LEFT")

  -- Secondary, never the disabled font object: this line carries the gold, the
  -- C.O.D., the remaining slots, the category and the expiry. It is the densest
  -- line on the screen and it is not inactive.
  row.Detail = T.CreateText(row, "secondary")
  row.Detail:SetJustifyH("LEFT")
  row.Detail:Hide()

  -- The compact row's three figure columns (see "the columns"). Anchored on
  -- bind, because where each stands depends on the list, not on the row.
  row.ColTime = T.CreateText(row, "secondary")
  row.ColMoney = T.CreateText(row, "secondary")
  row.ColSlots = T.CreateText(row, "secondary")
  row.ColTime:SetJustifyH("RIGHT")
  row.ColMoney:SetJustifyH("RIGHT")
  row.ColSlots:SetJustifyH("RIGHT")
  row.ColTime:Hide()
  row.ColMoney:Hide()
  row.ColSlots:Hide()

  -- Shown on a DONE mail, wherever that mail is being listed. Built once and
  -- shown per bind, because a row is recycled between the views. Its anchor is
  -- the same in both layouts; only its size steps down with the row.
  --
  -- A MARK, NOT A PLATE. It sits inside a list of mails, most of which do not
  -- carry it, so it may not have a filled surface of its own in either state:
  -- an opaque square is heavier than the row it annotates and reads as the
  -- loudest thing on the screen. Idle is the same neutral the row's own
  -- secondary text is; hover swaps the tint to `negative`, which is the tone
  -- this addon uses for everything that costs the player something. Nothing is
  -- drawn behind it in either state.
  row.Delete = CreateFrame("Button", nil, row)
  row.Delete:SetPoint("RIGHT", row, "RIGHT", -T.Metrics.tightGap, 0)

  local deleteAtlasName = ProbeAtlas(DELETE_ATLASES)
  if deleteAtlasName then
    row.Delete.Glyph = row.Delete:CreateTexture(nil, "ARTWORK")
    row.Delete.Glyph:SetAtlas(deleteAtlasName, false)
    row.Delete.Glyph:SetPoint("CENTER")
    -- Which of the two representations this row got: ApplyRowMode sizes a
    -- texture and must not constrain the font string, which would clip it.
    row._deleteTexture = true
  else
    row.Delete.Glyph = T.CreateText(row.Delete, "value")
    row.Delete.Glyph:SetPoint("CENTER")
    row.Delete.Glyph:SetText(DELETE_GLYPH)
  end
  -- Theme.SetColor tints a texture and colours a font string, so neither this
  -- nor the hover handlers below has to know which of the two it got.
  T.SetColor(row.Delete.Glyph, "textSecondary")

  row.Delete:SetScript("OnEnter", function(self)
    -- Same reason as the icon hover area: this is a child that takes the mouse,
    -- so the row's own OnLeave has just fired and the hover paint needs
    -- re-asserting or the row dims under the cursor.
    local owner = self:GetParent()
    RV.ptr = self
    -- The faded x of a mail that can be neither returned nor deleted, while
    -- Alt is down: it says why, and never turns red (RV.Marks).
    if owner._mkKind == "faded" then return RV.Marks.FadedEnter(self, owner) end
    local T2 = Th()
    -- A read letter kept in Done: why nothing can delete it yet.
    if owner.kept then
      T2.StyleMailRow(owner, owner._rowIndex, true)
      T2.TipBegin(self)
      RV.KeptXLines(T2)
      GameTooltip:Show()
      return
    end
    T2.StyleMailRow(owner, owner._rowIndex, true)
    T2.SetColor(self.Glyph, "negative", T2.ROW)
    -- Lit, the x takes the light's ink (RV.Marks.XInk) over that.
    RV.Marks.Light(owner)
    -- The house tooltip: the title, then what the click does, which the
    -- glyph alone cannot say.
    T2.TipBegin(self)
    T2.TipTitle(DeleteLabel())
    T2.TipLine(RawKey("HINT_ROW_DELETE"))
    GameTooltip:Show()
  end)
  row.Delete:SetScript("OnLeave", function(self)
    local owner = self:GetParent()
    if RV.ptr == self then RV.ptr = nil end
    local T2 = Th()
    T2.StyleMailRow(owner, owner._rowIndex, false)
    T2.SetColor(self.Glyph, (owner._mkKind == "faded" or owner.kept) and "textDisabled" or "textSecondary", T2.ROW)
    RV.Marks.Light(owner)
    GameTooltip:Hide()
  end)
  -- A right-click on it is the row's while Return and Delete show (it
  -- puts them away and opens the mail, RV.Marks.Click), and nothing on any
  -- other day.
  row.Delete:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row.Delete:SetScript("OnClick", ns.Guard(function(self, button)
    local parent = self:GetParent()
    if button == "RightButton" then
      if RV.Marks.goal == 1 then ActivateRow(parent, button) end
      return
    end
    -- The faded x does nothing (RV.Marks), nor a kept letter's.
    if parent._mkKind == "faded" or parent.kept then return end
    -- Nor delete one, while the columns are being arranged.
    if RV.Arranging(parent.panel) then return end
    -- A mark used with Alt held: that press was no tap (RV.Marks).
    RV.Marks.Used()
    -- Verified, not assumed: deleting is irreversible, so it may only ever act
    -- on the mail this row is bound to as the inbox now stands (RV.Acting),
    -- and goes only while that mail is still finished right before the
    -- command (DeleteOneMail, through the sweep). It asks nothing: a finished
    -- mail loses nothing.
    local index = RV.Acting(parent)
    if not index then return end
    -- While the marks show it is a mark's delete: none under 0.4 s after
    -- the last return or delete (RV.Marks.Calm).
    local marks = RV.Marks
    if marks.goal == 1 then
      if marks.Calm() then return end
      marks.actAt = GetTime()
    end
    DeleteOneMail(parent.panel, index, parent.fingerprint)
  end))

  -- The stuck marker: this mail's attachments were refused by the server
  -- earlier in this visit. Never shown for a mail that merely HAS attachments --
  -- most of the list has those -- so it carries information every time it
  -- appears, and there is nothing to switch off when nothing is wrong.
  --
  -- A texture, not a button. The reason is read from the row's own hover
  -- tooltip, which is already on screen when the cursor is anywhere on the row,
  -- so the marker takes no mouse input and cannot become a dead spot in the
  -- middle of a clickable row the way an inert child frame would.
  --
  -- It stands in the read mark's place, centred on the dot wherever the
  -- arrangement puts it, and RV.Place shows it there (RV.PaintDot): a mail
  -- whose read mark is hidden shows no mark in the row, and its tooltip and
  -- the title bar's "Stuck: N" still say it.
  local warningAtlasName = ProbeAtlas(Th().AtlasSets.warning)
  if warningAtlasName then
    row.Warning = row:CreateTexture(nil, "OVERLAY")
    row.Warning:SetAtlas(warningAtlasName, false)
    -- Only the texture form has a size to give: the fallback is a font
    -- string carrying a single character, and constraining that would clip
    -- it.
    row.Warning:SetSize(ROW_WARNING, ROW_WARNING)
  else
    row.Warning = T.CreateText(row, "value")
    row.Warning:SetText(WARNING_GLYPH)
  end
  row.Warning:SetPoint("CENTER", row.Indicator, "CENTER", 0, 0)
  -- One tone for both representations, from the palette. Theme.SetColor tints a
  -- texture and colours a font string, so the caller does not have to know which
  -- of the two it got.
  T.SetColor(row.Warning, "warning")
  row.Warning:Hide()

  row:SetScript("OnClick", ns.Guard(function(self, button) ActivateRow(self, button) end))

  -- The row's tooltip is built on hover, from the mail as it is now
  -- (RV.RowTip, "Mail rows :: the tooltip").
  row:SetScript("OnEnter", function(self)
    -- Where the pointer is, for the run's rows (RV.Follow).
    RV.ptr = self
    -- An Alt whose release never reached the client (Alt-Tab) is let go
    -- here, before the tooltip says what a click does (RV.Marks).
    RV.Marks.Check()
    Th().StyleMailRow(self, self._rowIndex, true)
    RV.Marks.Light(self)
    RV.RowTip(self)
  end)
  row:SetScript("OnLeave", function(self)
    if RV.ptr == self then RV.ptr = nil end
    Th().StyleMailRow(self, self._rowIndex, false)
    RV.Marks.Light(self)
    GameTooltip:Hide()
  end)
  -- The Return arrow Alt shows in the read dot's place (RV.Marks).
  RV.Marks.Build(row)
  -- Its tooltip, and its icon's and its delete mark's, follow the mail the
  -- row shows after each pass (Theme.TipFollow, UpdateVisibleRows).
  row.__pbTipRow, row.IconHit.__pbTipRow, row.Delete.__pbTipRow = row, row, row

  -- A row is never handed back without a height and without its icon anchored:
  -- the hit area is SetAllPoints(row.Icon) and would have nothing to follow. The
  -- virtualiser applies the mode again before every bind, which is a no-op
  -- unless the option changed in between.
  local compact, height = RowMetrics()
  ApplyRowMode(row, compact, height)

  return row
end

local function AcquireRow(panel, slot)
  local row = panel._rows[slot]
  if row then return row end
  row = BuildRow(panel)
  panel._rows[slot] = row
  return row
end

-------------------------------------------------------------
-- Mail rows :: where a row's facts come from
--
-- A row asks the same few things of every mail it is bound to -- its header,
-- its kind, why it is stuck, its icon, its attachments, its crafting quality
-- mark, its money and its invoice's figures -- through a source: RV.LIVE,
-- the inbox, and RV.SAMPLE, the sample mail the arrange mode's Preview mail
-- lists in its place (below). Each of RV.LIVE's answers is the call the
-- binder has always made, made at call time, so whatever another addon has
-- hooked onto the client's functions is still what is asked.
-------------------------------------------------------------

RV.LIVE = {}
-- An empty list, for a walk that has nothing to walk.
RV.NONE = {}

function RV.LIVE.Header(index) return GetInboxHeaderInfo(index) end
function RV.LIVE.Classify(index) return Mail().ClassifyMail(index) end
function RV.LIVE.Stuck(index) return Mail().StuckReason(index) end
function RV.LIVE.Icon(index) return Mail().GetMailIcon(index) end
function RV.LIVE.Mark(index, slot) return RV.QualityMark(index, slot) end
function RV.LIVE.Fate(index) return (Mail().ExpiryFate(index)) end
RV.LIVE.Money = RowMoneyText
RV.LIVE.Invoice = AppendInvoiceFigures

-- One scan of the attachment slots, not two, and none at all for a mail whose
-- header says it has no attachments. This runs for every visible row on every
-- refresh, and a run refreshes once per mail. Answers the attachments left,
-- their total count, which slot the row's icon came from (so hovering it
-- can raise that item's own tooltip; Mail().GetMailIcon returns the first
-- slot bearing a texture, so this has to find the same one -- and after a
-- partial take that is not necessarily slot 1), that item's count and how
-- many items the mail holds (RV.PaintCount). Then, where every stack is
-- one item, that item's name (nil while the client has none) and ID, from
-- the same reads (RV.HeldSubject); nil, nil for two kinds or none. Last,
-- the quality of the item the icon shows (its border, RV.PaintCount).
function RV.LIVE.Attachments(index, itemCount)
  local remaining, quantity = 0, 0
  local iconSlot, iconQuality = nil, nil
  local iconCount, stacks = 0, 0
  local heldName, heldID, oneKind = nil, nil, true
  local attached = tonumber(itemCount) or 0
  if attached > 0 then
    for slot = 1, Mail().MAX_ATTACHMENTS do
      if GetInboxItemLink(index, slot) then remaining = remaining + 1 end
      local name, itemID, texture, count, quality = GetInboxItem(index, slot)
      if texture then
        stacks = stacks + 1
        if not iconSlot then
          iconSlot, iconCount, heldName, heldID = slot, tonumber(count) or 0, name, itemID
          iconQuality = quality
        elseif itemID ~= heldID then
          oneKind = false
        end
      end
      quantity = quantity + (tonumber(count) or 0)
      -- Every stack the header counts is found: the slots after it are
      -- empty. The header's count only ever trails a take (MailService,
      -- "letting the header catch up"), never runs short of the slots, so a
      -- mail it overcounts is still scanned to the end; Mail Memory's
      -- capture and the bag view stop at the same count.
      if stacks >= attached then break end
    end
  end
  if not (oneKind and heldID) then heldName, heldID = nil, nil end
  return remaining, quantity, iconSlot, iconCount, stacks, heldName, heldID, iconQuality
end

-------------------------------------------------------------
-- Mail rows :: Preview mail
--
-- The arrange mode's Preview mail (Core/Arrange.lua, its overview) lists a
-- set of sample mails in place of the list on screen, so that every column,
-- and every state a row can be in, has something to show while it is being
-- arranged: gold earned and spent, a C.O.D., a short time left and a long
-- one, one slot and many, each auction outcome, a letter with nothing
-- attached, a long item name, items with a crafting quality, read mail and
-- unread, a read mail with nothing left in it (its delete mark), and a mail
-- from one of the player's own characters (in the class colour). A mail
-- without gold or slots sits among mails with both, so Row layout's Columns
-- and Packed visibly differ.
--
-- The rows are this file's own, bound by BindRow through RV.SAMPLE, so a
-- sample is drawn exactly as a real mail is. Nothing is asked of the
-- mailbox for one: a sample row names no inbox index, so nothing can
-- collect, open, delete or select it (and the arrange mode's cover takes
-- every click over the list besides). The counts on the view switch and on
-- the category buttons stay the inbox's, as they do under a search; the
-- totals band totals what is listed, which is the samples.
--
-- The set is made each time the preview is switched on -- its amounts, its
-- times and its items chosen afresh from a seed, and the same for as long as
-- it stays on -- from items the client already has: the item cache, then
-- the bags. The server is never asked for one. Mail Memory draws the same
-- set as its own rows (MailMemory.lua, MM.PreviewRows), and History as the
-- entries collecting it would have made (RV.PreviewHistory).
-------------------------------------------------------------

do
  -- Sample items, by what each is for, as item IDs; the first the client
  -- has cached is used, the bags stand in where none is. Tiered reagents
  -- and crafted goods carry a crafting quality mark; the long names show a
  -- subject cut short.
  local ITEMS = {
    quality = { 241326, 241289, 241308, 238202, 241288, 241309, 271887, 270898 },
    long = { 243991, 273072, 44742, 35183, 35184, 40772 },
    stack = { 6260, 3371, 30817, 2589, 238202 },
    any = { 6948, 6256, 40772, 6260, 3371 },
  }
  -- What a letter and an auction's gold arrive under, as the client's own
  -- stationery draws them.
  local LETTER_ICON, COIN_ICON = 134327, 134939
  -- The other senders' names.
  local NAMES = { "Aldric", "Brynna", "Corwen", "Elowen", "Garrick", "Isolde", "Kaelan", "Maelis", "Oswin", "Tamsin" }
  local GOLD = 10000

  local pv = { mails = nil, history = nil, historyGen = nil, seed = 1, gen = 0 }
  RV.pv = pv

  -- The seed's next step (Park-Miller: exact in a double), 1..n.
  local function Rand(n)
    pv.seed = (pv.seed * 16807) % 2147483647
    return (pv.seed % n) + 1
  end

  -- About `base` gold, a third either way, to the silver.
  local function Gold(base)
    return floor(base * (0.67 + (Rand(67) - 1) / 100) * 100) * (GOLD / 100)
  end

  -- A time left in days, from `lo` up to `hi`.
  local function Days(lo, hi)
    return lo + (hi - lo) * (Rand(100) - 1) / 100
  end

  -- The name an item's link carries, without the quality mark inside it.
  local function Plain(name)
    return (name:gsub("%s*|A:.-|a", ""))
  end

  -- An item the client has cached, or nil. Asked only once the client says
  -- it has it, so the question never becomes a request to the server.
  local function Cached(id)
    if not (C_Item and type(C_Item.GetItemInfo) == "function") then return nil end
    if type(C_Item.IsItemDataCachedByID) == "function" and not C_Item.IsItemDataCachedByID(id) then return nil end
    local name, link, _, _, _, _, _, _, _, icon = C_Item.GetItemInfo(id)
    if type(name) ~= "string" or name == "" then return nil end
    if not icon and type(C_Item.GetItemInfoInstant) == "function" then
      icon = select(5, C_Item.GetItemInfoInstant(id))
    end
    return { id = id, name = Plain(name), link = link, icon = icon }
  end

  -- The bags' items: the client always knows those. Read once per set, and
  -- only when the lists above came up short.
  local function Bags()
    local out = pv.bags
    if out then return out end
    out = {}
    pv.bags = out
    if not (C_Container and type(C_Container.GetContainerNumSlots) == "function"
        and type(C_Container.GetContainerItemInfo) == "function") then return out end
    for bag = 0, 4 do
      for slot = 1, tonumber((C_Container.GetContainerNumSlots(bag))) or 0 do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        local link = type(info) == "table" and info.hyperlink or nil
        local name = type(link) == "string" and link:match("|h%[(.-)%]|h") or nil
        if name and name ~= "" then
          out[#out + 1] = { id = info.itemID, name = Plain(name), link = link, icon = info.iconFileID }
        end
      end
    end
    return out
  end

  -- An item for `role`, not used yet in this set: for a long name the
  -- longest the client has, for any other the first from a place the seed
  -- picks.
  local function Item(role, used)
    local ids = ITEMS[role]
    local start = Rand(#ids)
    local longest
    for k = 0, #ids - 1 do
      local id = ids[((start + k - 1) % #ids) + 1]
      if not used[id] then
        local item = Cached(id)
        if item and role ~= "long" then
          used[id] = true
          return item
        end
        if item and (not longest or #item.name > #longest.name) then longest = item end
      end
    end
    if longest then
      used[longest.id] = true
      return longest
    end
    -- From the bags: for a quality, one that wears a mark; for a long
    -- name, the longest; else the first not used yet.
    local best
    local bags = Bags()
    for i = 1, #bags do
      local item = bags[i]
      local key = item.id or item.name
      if not used[key] then
        if role == "quality" then
          if RV.MarkOf(item.link) then best = item break end
        elseif role == "long" then
          if not best or #item.name > #best.name then best = item end
        elseif not best then
          best = item
        end
      end
    end
    if not best and role == "quality" then return Item("any", used) end
    if best then used[best.id or best.name] = true end
    return best
  end

  -- One of the player's own characters, named as a mail from them names
  -- them -- alone on this realm, Name-Realm on another -- and preferably one
  -- whose class Postbox knows, so it wears the class colour. Nil when the
  -- player has no other character.
  local function Alt()
    local Store = ns.Store
    local alts = Store and Store.Get and Store.Get("alts")
    if type(alts) ~= "table" then return nil end
    local classes = Store.Get("altClasses")
    local myRealm, me = ns.Helpers.PlayerRealm(), ns.Helpers.PlayerName()
    local function Known(realm, name)
      local byRealm = type(classes) == "table" and classes[realm] or nil
      return type(byRealm) == "table" and byRealm[name] ~= nil
    end
    local mine = alts[myRealm]
    if type(mine) == "table" and #mine > 0 then
      local start = Rand(#mine)
      for pass = 1, 2 do
        for k = 0, #mine - 1 do
          local name = mine[((start + k - 1) % #mine) + 1]
          if name ~= me and (pass == 2 or Known(myRealm, name)) then return name end
        end
      end
    end
    for realm, names in pairs(alts) do
      if realm ~= myRealm and type(names) == "table" then
        for i = 1, #names do
          if Known(realm, names[i]) then
            -- On Forever a full name never carries its ruleset.
            if ns.Helpers.TwoPartNames() then return names[i] end
            return names[i] .. "-" .. (realm:gsub("[%s%-]", ""))
          end
        end
      end
    end
    return nil
  end

  -- An auction mail's subject, in the client's own words for it.
  local function AuctionSubject(template, item, count)
    local name = item.name
    if count and count > 1 then name = name .. " (" .. count .. ")" end
    return type(template) == "string" and format(template, name) or name
  end

  -- A mail of the set: what BindRow, Mail Memory and History read of it.
  local function Add(out, m)
    m.money, m.cod = m.money or 0, m.cod or 0
    m.items = m.items or {}
    local quantity = 0
    for i = 1, #m.items do quantity = quantity + (m.items[i].count or 1) end
    m.quantity = quantity
    local first = m.items[1]
    m.icon = m.icon or (first and first.icon) or LETTER_ICON
    m.mark = first and RV.MarkOf(first.link) or nil
    -- What the server would do with it on expiry (RV.SAMPLE.Fate): a
    -- player's mail holding something goes back to them, the rest is
    -- deleted. So the short C.O.D. shows the arrow and the short canceled
    -- auction the bin.
    m.fate = (m.kind == "other" and (m.money > 0 or #m.items > 0)) and "back" or "gone"
    -- How long ago it arrived, for the inbox's order: a C.O.D. lives three
    -- days, every other mail thirty.
    m.age = ((m.cod > 0) and 3 or 30) - m.days
    out[#out + 1] = m
  end

  local function Slot(item, count)
    return { id = item.id, name = item.name, link = item.link, icon = item.icon, count = count }
  end

  local function Newest(a, b) return a.age < b.age end

  -- The set, made afresh: a new seed, the same set until the next.
  function RV.PreviewBuild()
    pv.seed = ((time and time() or 1) % 2147483646) + 1
    pv.gen = pv.gen + 1
    pv.bags = nil
    local L0 = L()
    local ah = L0["MEMORY_FROM_AH"]
    local used = {}
    local out = {}
    local first = Rand(#NAMES)
    local function Name(k) return NAMES[((first + k - 1) % #NAMES) + 1] end
    local alt = Alt() or Name(3)

    -- Sold, unread: the gold alone, and its invoice not fetched yet; its row
    -- shows the item that sold (RV.SoldIcon), as one whose item is known.
    local item = Item("stack", used) or Item("any", used)
    if item then
      Add(out, { kind = "sold", sender = ah, subject = AuctionSubject(AUCTION_SOLD_MAIL_SUBJECT, item, Rand(3)),
        money = Gold(1284), days = Days(29.3, 29.95), read = false, icon = item.icon or COIN_ICON })
    end
    -- Sold, read: its invoice's deposit and the auction house's cut; the
    -- coin, as one whose item cannot be told.
    item = Item("any", used)
    if item then
      local bid = Gold(92)
      local cut = floor(bid * 0.05 / 100) * 100
      local deposit = Gold(3)
      Add(out, { kind = "sold", sender = ah, subject = AuctionSubject(AUCTION_SOLD_MAIL_SUBJECT, item),
        money = bid - cut + deposit, days = Days(26.5, 27.5), read = true, icon = COIN_ICON,
        invoice = { type = "seller", bid = bid, deposit = deposit, consignment = cut } })
    end
    -- Won, read: what it cost, from its invoice, and a quality mark.
    item = Item("quality", used)
    if item then
      local price = Gold(3420)
      Add(out, { kind = "bought", sender = ah, subject = AuctionSubject(AUCTION_WON_MAIL_SUBJECT, item),
        days = Days(29.0, 29.6), read = true, price = price, items = { Slot(item, 1) },
        invoice = { type = "buyer", bid = price } })
    end
    -- Won, unread: no price until its invoice is fetched, as in the inbox.
    item = Item("quality", used)
    if item then
      local n = 5 * Rand(4)
      Add(out, { kind = "bought", sender = ah, subject = AuctionSubject(AUCTION_WON_MAIL_SUBJECT, item, n),
        days = Days(27.8, 28.6), read = false, items = { Slot(item, n) } })
    end
    -- Expired: a long name coming back.
    item = Item("long", used)
    if item then
      Add(out, { kind = "expired", sender = ah, subject = AuctionSubject(AUCTION_EXPIRED_MAIL_SUBJECT, item),
        days = Days(29.7, 29.99), read = false, items = { Slot(item, 1) } })
    end
    -- Canceled, with little time left: the warning tone.
    item = Item("stack", used)
    if item then
      local n = 10 + Rand(10)
      Add(out, { kind = "canceled", sender = ah, subject = AuctionSubject(AUCTION_REMOVED_MAIL_SUBJECT, item, n),
        days = Days(1.6, 2.6), read = false, items = { Slot(item, n) } })
    end
    -- A C.O.D. from another player, on its last day.
    local a, b = Item("quality", used), Item("stack", used)
    if a then
      local slots = { Slot(a, 10 + Rand(10)) }
      if b then slots[2] = Slot(b, Rand(5)) end
      Add(out, { kind = "other", sender = Name(1), subject = a.name, cod = Gold(180),
        days = Days(0.35, 0.85), read = false, items = slots })
    end
    -- From one of the player's own characters: gold, read but not taken.
    Add(out, { kind = "other", sender = alt, subject = L0["PREVIEW_GIFT"], money = Gold(500),
      days = Days(20.5, 22), read = true, icon = LETTER_ICON, me = true })
    -- And their materials: many slots.
    local pool = {}
    for k = 1, 3 do
      local it = Item(k == 2 and "quality" or "stack", used)
      if it then pool[#pool + 1] = it end
    end
    if #pool > 0 then
      local slots = {}
      for k = 1, 8 do slots[k] = Slot(pool[((k - 1) % #pool) + 1], 20 * Rand(10)) end
      Add(out, { kind = "other", sender = alt, subject = pool[1].name, days = Days(25.5, 27),
        read = false, items = slots, me = true })
    end
    -- A letter with nothing attached: no gold, no slots.
    Add(out, { kind = "other", sender = Name(2), subject = L0["PREVIEW_LETTER"], days = Days(11, 13.5),
      read = false, icon = LETTER_ICON })
    -- Read, with nothing left in it: the delete mark.
    item = Item("any", used)
    Add(out, { kind = "other", sender = Name(1), subject = item and item.name or L0["PREVIEW_LETTER"],
      days = Days(17, 19), read = true, done = true, icon = LETTER_ICON })

    table.sort(out, Newest)
    pv.mails = out
    pv.bags = nil
    return out
  end

  function CT.PreviewMails()
    return pv.mails or RV.PreviewBuild()
  end

  function CT.PreviewGen() return pv.gen end
  CT.PreviewBuild = RV.PreviewBuild

  -- The preview switched off: the set and everything made from it let go,
  -- Mail Memory's rows of it too, so nothing of it outlives the preview.
  function CT.PreviewRelease()
    pv.mails, pv.history, pv.historyGen, pv.bags = nil, nil, nil, nil
    local Memory = ns.MailMemory
    if Memory and Memory.PreviewRelease then Memory.PreviewRelease() end
  end

  -- History as collecting the set would have left it, oldest first as
  -- History keeps it: an entry per mail that held something, and the letter,
  -- read. Made once per set.
  function RV.PreviewHistory()
    local mails = CT.PreviewMails()
    if pv.history and pv.historyGen == pv.gen then return pv.history end
    local out, now = {}, time()
    for i = #mails, 1, -1 do
      local m = mails[i]
      if not m.done then
        local entry = { t = now - i * i * 1500, s = m.sender, sub = m.subject,
          k = (m.kind ~= "other") and m.kind or nil }
        if m.money > 0 then entry.m = m.money end
        if m.cod > 0 then entry.c = m.cod end
        if m.price then entry.p = m.price end
        -- A sold sample's item, as History keeps one it could tell.
        if m.kind == "sold" and m.icon ~= COIN_ICON then entry.ic = m.icon end
        local Memory = ns.MailMemory
        for k = 1, #m.items do
          local it = m.items[k]
          if it.link then Memory.AddStack(entry, it.link, it.count or 1) end
        end
        out[#out + 1] = entry
      end
    end
    pv.history, pv.historyGen = out, pv.gen
    return out
  end

  -- The sample source: what BindRow asks, answered from the set.
  local function At(index) return pv.mails and pv.mails[index] end
  RV.SAMPLE = {}
  -- The sample itself: the icon's hover and the fan read its items (RV.SampleFan).
  RV.SAMPLE.Mail = At
  function RV.SAMPLE.Header(index)
    local m = At(index)
    if not m then return nil end
    return m.icon, nil, m.sender, m.subject, m.money, m.cod, m.days, #m.items, m.read
  end
  function RV.SAMPLE.Classify(index)
    local m = At(index)
    return m and m.kind or "other", m ~= nil and m.cod > 0
  end
  function RV.SAMPLE.Stuck() return nil end
  function RV.SAMPLE.Icon(index)
    local m = At(index)
    return m and m.icon or LETTER_ICON
  end
  function RV.SAMPLE.Attachments(index)
    local m = At(index)
    if not (m and #m.items > 0) then return 0, 0, nil, 0, 0 end
    -- The first item's quality, where the icon is its own (RV.PaintCount).
    local first = m.items[1]
    local ask = C_Item and C_Item.GetItemQualityByID
    local quality = (first.id and m.icon == first.icon and type(ask) == "function") and ask(first.id) or nil
    return #m.items, m.quantity, 1, first.count or 0, #m.items, nil, nil, quality
  end
  function RV.SAMPLE.Mark(index)
    local m = At(index)
    return m and m.mark or nil
  end
  function RV.SAMPLE.Fate(index)
    local m = At(index)
    return m and m.fate or nil
  end
  function RV.SAMPLE.Money(index, hasCOD, moneyValue, codValue, brief, coins)
    local m = At(index)
    return MoneyText(hasCOD, moneyValue, codValue, m and m.price or nil, brief, nil, coins, ns.Theme.ROW)
  end
  function RV.SAMPLE.Invoice(parts, index, withSaleTotal)
    local m = At(index)
    local inv = m and m.invoice
    if inv then RV.InvoiceFigures(parts, inv.type, inv.bid, inv.deposit, inv.consignment, withSaleTotal) end
  end
  -- What the one bag reads of the mail on screen (Core/BagView.lua,
  -- BV.TallyInbox), answered from the set as the inbox answers it: the
  -- list the rows are bound from, a slot's item (GetInboxItem's first five:
  -- name, id, icon, count, quality) and its link (GetInboxItemLink's), and
  -- what a run would leave of a mail (Mail.HeldBack's): never anything, as
  -- a sample is never stuck and never waits for bag room.
  function RV.SAMPLE.List(panel) return panel._pvList or RV.NONE, panel._pvDone or RV.NONE end
  function RV.SAMPLE.Item(index, slot)
    local m = At(index)
    local it = m and m.items[slot]
    if not it then return nil end
    local ask = C_Item and C_Item.GetItemQualityByID
    local quality = (it.id and type(ask) == "function") and ask(it.id) or nil
    return it.name, it.id, it.icon or 134400, it.count or 1, quality
  end
  function RV.SAMPLE.ItemLink(index, slot)
    local m = At(index)
    local it = m and m.items[slot]
    return it and it.link or nil
  end
  function RV.SAMPLE.Held() return nil end

  -- The list the rows show, its columns and its totals from the set instead
  -- of the inbox, by the walk's own rules (CT.RefreshMailList): what is
  -- finished goes under the divider, or into Done's own tab, and each
  -- column is as wide as the widest it holds. The list is its own
  -- (panel._pvList, which the virtualiser binds from while previewing): the
  -- walk's panel._filtered stays the inbox's, for everything that counts or
  -- sweeps what is listed -- the character groups' buttons among them.
  -- `sample` is the row the walk measures in. Answers what the band totals.
  function RV.PreviewList(panel, sample, compact, view)
    local mails = CT.PreviewMails()
    local filtered, filteredDone, tail = panel._pvList, panel._pvDone, panel._pvTail
    if not filtered then
      filtered, filteredDone, tail = {}, {}, {}
      panel._pvList, panel._pvDone, panel._pvTail = filtered, filteredDone, tail
    end
    Clear(filtered)
    Clear(filteredDone)
    Clear(tail)
    local cols, markHas = panel._cols, panel._markHas
    local layout = compact and RV.Layout() or RV.LargeLayout()
    local senderCap = layout.shown.sender and SenderColumnWidth(panel, sample.Sender) or 0
    RV.SenderBegin(panel, cols, senderCap)
    cols.money, cols.slots, cols.time, cols.timeMark = 0, 0, 0, 0
    markHas.time, markHas.money, markHas.slots = false, false, false
    local showEarned = compact and MoneyShown("earned")
    local showSpent = compact and MoneyShown("spent")
    local measureSlots = compact and RowShows("slots")
    local measureExpiry = compact and RowShows("time")
    local slotsMost, earned, spent = 0, 0, 0
    -- In the sort's order and through the filter, as the inbox's list
    -- would be (RV.SORTERS, RV.Shows).
    local order = RV.SortOf(view == VIEW_DONE and "done" or "inbox")
    local left = RV.SORTERS[order] and RV.LEFT or nil
    local show = (view ~= VIEW_DONE) and RV.ShowOf(panel, "inbox") or nil
    -- Read mail as the player's Read mail setting leaves it, as at a
    -- mailbox: under the divider, in the Done tab, or -- Delete when done --
    -- gone, deleted the moment it was finished with, so the samples' read
    -- mail is not listed at all and the list has no divider.
    local deleted = RV.Mode() == "delete"
    -- What the samples count, in the walk's own places, so Inbox, All mail
    -- and the category buttons count what is listed (CT.InboxCounts,
    -- RV.GridCount): the box whole, and each sweep what it would take of the
    -- listed samples -- never a C.O.D., nothing finished, no unread letter; from alts and
    -- Other splitting the players' mail. Nothing here collects: the sweeps
    -- still refuse while samples stand (CT.SetSamples).
    local box = panel._pvCounts
    if not box then
      box = {}
      panel._pvCounts = box
    end
    box.toCollect, box.done, box.total = 0, 0, 0
    local cat = panel._catCounts
    for key in pairs(cat) do cat[key] = nil end
    for i = 1, #mails do
      local m = mails[i]
      local finished = m.done == true
      if not (finished and deleted) then
        box.total = box.total + 1
        if finished then box.done = box.done + 1 else box.toCollect = box.toCollect + 1 end
      end
      -- Delete when done: not listed, so nothing of it is drawn, measured
      -- or totalled.
      if not (finished and deleted) and (not show or RV.Shows(show, m.money, #m.items, m.read)) then
        if left then left[i] = RV.SortKey(order, m.days, m.money, m.sender) end
        if finished then
          tail[#tail + 1] = i
        else
          filtered[#filtered + 1] = i
          filteredDone[#filtered] = false
        end
        local hasCOD = m.cod > 0
        if m.kind == "bought" then spent = spent + (m.price or m.money) else earned = earned + m.money end
        if hasCOD and not finished then panel._codDue = panel._codDue + m.cod end
        -- An unread letter with nothing attached, not auction mail, as at a
        -- mailbox: no sweep's (Mail.SweepLeavesLetter).
        if not finished and not hasCOD
           and not Mail().SweepLeavesLetter(m.kind, m.sender, m.money, m.cod, #m.items, m.read, nil) then
          cat.all = (cat.all or 0) + 1
          if m.me then
            cat.alts = (cat.alts or 0) + 1
            if m.kind ~= "other" then cat[m.kind] = (cat[m.kind] or 0) + 1 end
          else
            cat[m.kind] = (cat[m.kind] or 0) + 1
          end
        end
        if cols.sender < senderCap or cols.senderWide < panel._senderTo then
          local label = AUCTION_OUTCOME[m.kind] and L()[AUCTION_OUTCOME[m.kind].key] or DisplaySender(m.sender)
          RV.NoteSender(cols, MeasureWith(panel, sample.Sender, label) + 2, senderCap)
        end
        if compact then
          local text, kind = MoneyText(hasCOD, m.money, m.cod, m.price, panel._down, nil, RV.RowCoins(layout, sample.ColMoney), ns.Theme.ROW)
          local shown = true
          if kind == "earned" then shown = showEarned elseif kind == "spent" then shown = showSpent end
          if text and shown then
            cols.money = max(cols.money, MeasureWith(panel, sample.ColMoney, text))
            if finished then markHas.money = true end
          end
          if measureSlots then slotsMost = max(slotsMost, #m.items) end
          if measureExpiry then
            local expiry = RowExpiryText(m.days, hasCOD, nil, sample.ColTime, RV.SAMPLE, i, m.money > 0 or #m.items > 0)
            if expiry then
              cols.time = max(cols.time, MeasureWith(panel, sample.ColTime, expiry))
              cols.timeMark = max(cols.timeMark, RV.FateMarkW(expiry))
              if finished then markHas.time = true end
            end
          end
        end
      end
    end
    panel._readCount = #tail
    panel._dividerAt = nil
    panel._markAny = #tail > 0 and (view == VIEW_DONE or (RV.Mode() ~= "tab" and not RV.Folded(panel)))
    panel._markRoom = #tail > 0 and (view == VIEW_DONE or RV.Mode() ~= "tab")
    if order ~= "mailbox" then
      local by = RV.SORTERS[order]
      if view ~= VIEW_DONE then RV.Arrange(filtered, by) end
      if panel._markAny then RV.Arrange(tail, by) end
    end
    if view == VIEW_DONE then
      Clear(filtered)
      Clear(filteredDone)
      for i = 1, #tail do
        filtered[i] = tail[i]
        filteredDone[i] = true
      end
      earned, spent, panel._codDue = 0, 0, 0
    elseif #tail > 0 and RV.Mode() ~= "tab" then
      filtered[#filtered + 1] = DIVIDER
      filteredDone[#filtered] = true
      panel._dividerAt = #filtered
      if not RV.Folded(panel) then
        for i = 1, #tail do
          filtered[#filtered + 1] = tail[i]
          filteredDone[#filtered] = true
        end
      end
    end
    if slotsMost > 0 then cols.slots = RV.SlotsWidth(panel, sample.ColSlots, slotsMost) end
    counts.pv = box
    return earned, spent
  end
end

-------------------------------------------------------------
-- Mail rows :: the line, and the mail remembered past it
--
-- The game lists a page of the box and holds the rest back until it is
-- asked again (Postbox asks after every collect run). The list says so in
-- its last line, under everything listed, finished mail too ("45 more mails",
-- then that the game does not list them yet): the number is the server's
-- count less what is listed, and the only count of that mail on the tab.
-- Under the line, the mail of it Postbox remembers (Core/MailMemory.lua, 3c), each as
-- a row like any other -- its ground, its columns, its figures -- in one
-- gray, with Mail Memory's mark in the read dot's place, in the box's order
-- whatever the sort.
--
-- Neither is in panel._filtered: they are entries of the list on screen
-- only, the line one and each row another (panel._remExtra), and only the
-- virtualiser and the list's height read them. So nothing that counts,
-- sweeps, selects or totals what is listed ever sees one. They stand under
-- the mail to collect and over the bar and its Done mail, which are always
-- the list's last (panel._remAt, where the line stands: the bar's place in
-- panel._filtered, or past its end with no bar). RV.Slot says what a place
-- on screen holds and RV.PlaceOf where a mail of panel._filtered stands;
-- every reader of a place goes through them. A remembered row is bound through
-- BindRow by its own source (RV.REM, a negative index), names no inbox
-- index, and so can be neither clicked, picked nor collected; pointing at it
-- says why (RV.RemTip).
--
-- The line stands whenever the game holds mail back, on the inbox's list
-- (not the Done tab's, History's or another box's), and never under the
-- stuck filter. While a search or a filter narrows the list it stands only over
-- the remembered rows it lets through (a search looks in them as in listed
-- mail, the filters read their gold, items and read flag), so a list the
-- search empties still says it found nothing.
-------------------------------------------------------------
do
  -- The remembered rows the list shows under the line, in its order: Mail
  -- Memory's own tables (MM.Remembered), read, never written.
  RV.remShown = {}
  local shown = RV.remShown
  local function At(index) return shown[-index] end

  -- The list on screen's place `i` -> what stands there: k > 0 the entry
  -- panel._filtered[k] (a mail, or the bar), 0 the line, -r the r-th
  -- remembered row under it (RV.REM's index). The line and its rows take
  -- the places from panel._remAt on, and everything of panel._filtered from
  -- there (the bar and its Done mail) stands after them. With no line every
  -- place is its own entry.
  function RV.Slot(panel, i)
    local e = panel._remExtra or 0
    if e <= 0 then return i end
    local at = panel._remAt
    if i < at then return i end
    if i >= at + e then return i - e end
    return at - i
  end
  -- The other way: panel._filtered's entry k -> its place on screen.
  function RV.PlaceOf(panel, k)
    local e = panel._remExtra or 0
    if e > 0 and k >= panel._remAt then return k + e end
    return k
  end

  -- The source BindRow reads a remembered row through (as RV.LIVE and
  -- RV.SAMPLE): `index` is minus its place under the line.
  RV.REM = {}
  RV.REM.Mail = At
  function RV.REM.Header(index)
    local m = At(index)
    if not m then return nil end
    return m.icon, nil, m.sender, m.subject, m.money, m.cod, m.days, m.items, m.read
  end
  function RV.REM.Classify(index)
    local m = At(index)
    return m and m.kind or "other", m ~= nil and m.cod > 0
  end
  function RV.REM.Stuck() return nil end
  function RV.REM.Icon(index)
    local m = At(index)
    return m and m.icon or "Interface\\Icons\\INV_Letter_02"
  end
  function RV.REM.Attachments(index)
    local m = At(index)
    if not (m and m.items > 0) then return 0, 0, nil, 0, 0 end
    return m.items, m.quantity, 1, m.iconCount, m.stacks, nil, nil, RV.REM.Quality(m)
  end
  -- m -> the quality of the item its icon shows, by its id: an auction's
  -- note's or tally's, or the visit's record's first item (its list's, or
  -- the one item of a mail of one); nil for a crate standing for several,
  -- for the letter or coin a note falls back to and the unknown item's
  -- question mark (Theme.SlotQ.NOT_ITEM), and nil while the client does
  -- not know the item yet (asked again at the next bind, which comes with
  -- the next refresh, never in a loop).
  function RV.REM.Quality(m)
    local icon = m.icon
    if (tonumber(m.stacks) or 0) <= 0 or not icon or Th().SlotQ.NOT_ITEM[icon] then return nil end
    local id
    local note, seen = m.note, m.seen
    if type(note) == "table" then
      id = tonumber(note.i)
    elseif type(seen) == "table" then
      local list = seen.it
      if type(list) == "table" then
        id = tonumber(list[1])
      elseif m.stacks == 1 then
        id = tonumber(seen.id)
      end
    end
    local ask = C_Item and C_Item.GetItemQualityByID
    if not id or type(ask) ~= "function" then return nil end
    return ask(id)
  end
  function RV.REM.Mark() return nil end
  function RV.REM.Fate(index)
    local m = At(index)
    return m and m.fate or nil
  end
  function RV.REM.Money(index, hasCOD, moneyValue, codValue, brief, coins)
    local m = At(index)
    return MoneyText(hasCOD, moneyValue, codValue, m and m.price or nil, brief, nil, coins, ns.Theme.ROW)
  end
  function RV.REM.Invoice() end
  -- A tally's row (Mail Memory, s33 tiles: the notes past the cap, an item
  -- a row) -> its count where a row's slots stand, "× 265", or nil for any
  -- other row. Made once a count and kept, bounded.
  RV.times, RV.timesN = {}, 0
  function RV.REM.Times(index)
    local m = At(index)
    if not (m and m.tally) then return nil end
    local n = m.times or 0
    local text = RV.times[n]
    if text then return text end
    if RV.timesN >= 64 then
      for key in pairs(RV.times) do RV.times[key] = nil end
      RV.timesN = 0
    end
    text = L()("ROWS_REM_TIMES", n)
    RV.times[n] = text
    RV.timesN = RV.timesN + 1
    return text
  end

  -- m -> its folded haystack, by the inbox's rule (Helpers.SearchHaystack):
  -- its sender, its outcome's words, its subject. Made once a row.
  function RV.RemHay(m)
    local hay = m.hay
    if hay then return hay end
    local outcome = AUCTION_OUTCOME[m.kind]
    hay = Helpers().SearchHaystack(m.sender, outcome and L()[outcome.key], m.subject, RV.NONE, 0)
    m.hay = hay
    return hay
  end

  -- The list's line and rows, after everything the walk listed (called by
  -- CT.RefreshMailList, which passes what it already read): which rows
  -- show (RV.remShown) and how many entries the two add (panel._remExtra),
  -- the line's words, and the rows' figures measured into the columns as
  -- the walk measures listed mail's. -> slotsMost, raised by theirs.
  function RV.RemList(panel, sample, compact, measuring, senderCap, view, query, show, stuckOnly,
      numItems, totalItems, slotsMost)
    Clear(shown)
    panel._remExtra = 0
    -- The widest "× 265" of a tally's row, for the slots column (s33 tiles).
    panel._remSlotsW = 0
    local more = totalItems - numItems
    if more <= 0 or stuckOnly or panel._preview or view == VIEW_DONE or view == VIEW_HISTORY
        or AV.Active(panel) then
      return slotsMost
    end
    local Memory = ns.MailMemory
    local remembered = Memory and Memory.Remembered
    if remembered then
      -- Never more of them than the game says it holds back: then some are
      -- no longer true and nothing says which, and only what is certain of
      -- a tally past the cap stands (Mail Memory, R.Held).
      local rows = remembered.Rows(time(), more)
      for k = 1, #rows do
        local m = rows[k]
        if (query == "" or Helpers().SearchFinds(RV.RemHay(m), query))
            and (not show or RV.Shows(show, m.money, m.items, m.read)) then
          shown[#shown + 1] = m
        end
      end
    end
    if (query ~= "" or show) and #shown == 0 then return slotsMost end
    panel._remExtra = 1 + #shown
    -- Over the bar and its Done mail, which end the list (RV.Slot).
    panel._remAt = panel._dividerAt or (#panel._filtered + 1)
    -- The line's words, made again only when its number or its ink moved.
    local T = Th()
    local hex = T.InkHex("textSecondary")
    if panel._lineN ~= more or panel._lineHex ~= hex then
      panel._lineN, panel._lineHex = more, hex
      local words, why = ns.Plural("ROWS_MORE", more), L()["ROWS_MORE_WHY"]
      panel._lineText = words .. "|cff" .. hex .. RV.SLOT_DOT .. why .. "|r"
      -- In one ink, for a look that grounds the line (RV.PlaceLine).
      panel._linePlain = words .. RV.SLOT_DOT .. why
    end
    if not measuring or #shown == 0 then return slotsMost end
    -- Their figures, measured as the walk measures listed mail's.
    local cols = panel._cols
    local showEarned, showSpent = compact and MoneyShown("earned"), compact and MoneyShown("spent")
    local slotsOn, timeOn = compact and RowShows("slots"), compact and RowShows("time")
    for k = 1, #shown do
      local m = shown[k]
      if cols.sender < senderCap or cols.senderWide < panel._senderTo then
        local label = AUCTION_OUTCOME[m.kind] and L()[AUCTION_OUTCOME[m.kind].key]
          or DisplaySender(m.sender) or L()["SENDER_UNKNOWN"]
        RV.NoteSender(cols, MeasureWith(panel, sample.Sender, label) + 2, senderCap)
      end
      if compact then
        local hasCOD = m.cod > 0
        local text, kind = MoneyText(hasCOD, m.money, m.cod, m.price, panel._down, nil,
          RV.RowCoins(nil, sample.ColMoney), ns.Theme.ROW)
        local on = true
        if kind == "earned" then on = showEarned elseif kind == "spent" then on = showSpent end
        if text and on then cols.money = max(cols.money, MeasureWith(panel, sample.ColMoney, text)) end
        if slotsOn then slotsMost = max(slotsMost, m.items) end
        -- A tally's row says its count where the slots stand (RV.REM.Times).
        if slotsOn and m.tally then
          panel._remSlotsW = max(panel._remSlotsW, MeasureWith(panel, sample.ColSlots, RV.REM.Times(-k)))
        end
        if timeOn then
          local expiry = RowExpiryText(m.days, hasCOD, nil, sample.ColTime, RV.REM, -k, m.money > 0 or m.items > 0)
          if expiry then
            cols.time = max(cols.time, MeasureWith(panel, sample.ColTime, expiry))
            cols.timeMark = max(cols.timeMark, RV.FateMarkW(expiry))
          end
        end
      end
    end
    return slotsMost
  end

  -- The line, in its slot `y` of the list, a row's `height` tall: its words
  -- centred on the list's own ground, no ground of its own and nothing
  -- under the pointer. Made the first time it shows. A look that grounds a
  -- line of words between its papers (Theme.LineGround: the Blizzard look
  -- on a parchment, as Mail Memory's lines are) lays it here and inks the
  -- words on it, all in its one ink.
  function RV.PlaceLine(panel, y, height)
    local line = panel.MoreLine
    if not line then
      line = CreateFrame("Frame", nil, panel.MailListChild)
      line:EnableMouse(false)
      line.Text = Th().CreateText(line, "value")
      line.Text:SetPoint("CENTER", line, "CENTER", 0, 0)
      line.Text:SetJustifyH("CENTER")
      panel.MoreLine = line
    end
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", panel.MailListChild, "TOPLEFT", 0, y)
    line:SetPoint("TOPRIGHT", panel.MailListChild, "TOPRIGHT", 0, y)
    line:SetHeight(height)
    local T = Th()
    local grounded = T.LineGround and T.LineGround(line) or false
    if line.grounded ~= grounded then
      -- Off the ground again: the words' own ink back.
      if not grounded and line.grounded ~= nil then T.ApplyTextRole(line.Text, "value") end
      line.grounded = grounded
    end
    local inset = T.Metrics.inset
    T.FitText(line.Text, UsableWidth(panel.MailListChild, FALLBACK_PANEL_WIDTH) - 2 * inset,
      grounded and panel._linePlain or panel._lineText, nil)
    line:Show()
    panel._lineUp = true
  end

  -- The quiet look of a remembered row, once BindRow has drawn it as any
  -- mail: every word and figure in one gray (the row ground's quiet ink),
  -- the icon gray and faint, and Mail Memory's mark where the read dot
  -- stands. Each gray text is made once per text and kept, bounded, and
  -- let go when the ink moves; the mark is made once a row. RV.Unquiet puts
  -- a row bound as any other mail after it back as it was.
  RV.quiet, RV.quietN, RV.quietHex = {}, 0, nil
  -- The mark 12 units, the read dot's 7 (his pick on f62).
  RV.QUIET_ICON_A, RV.REM_MARK = 0.55, ROW_INDICATOR + 4
  -- Where the dot leads the row, the mark is wider than the dot and would
  -- stand against the row's left edge: it moves right by what centres it
  -- between that edge and the icon, when that is REM_MIN to REM_MAX, and
  -- by REM_SHIFT otherwise; never onto the icon (a unit kept clear).
  RV.REM_MIN, RV.REM_MAX, RV.REM_SHIFT = 1, 3, 2
  local QUIET = { "Sender", "Subject", "ColTime", "ColMoney", "ColSlots", "Detail" }

  local function Gray(text, hex)
    local known = RV.quiet
    local out = known[text]
    if out then return out end
    if RV.quietN >= 256 then
      for key in pairs(known) do known[key] = nil end
      RV.quietN = 0
    end
    local bare = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    out = "|cff" .. hex .. bare .. "|r"
    known[text] = out
    RV.quietN = RV.quietN + 1
    return out
  end

  function RV.Quiet(row)
    local T = Th()
    local hex = T.InkHex("textSecondary", T.ROW)
    if hex ~= RV.quietHex then
      for key in pairs(RV.quiet) do RV.quiet[key] = nil end
      RV.quietN, RV.quietHex = 0, hex
    end
    for i = 1, #QUIET do
      local fs = row[QUIET[i]]
      if fs and fs:IsShown() then
        local text = fs:GetText()
        if type(text) == "string" and text ~= "" then fs:SetText(Gray(text, hex)) end
      end
    end
    local count = row.IconCount
    if count and count.__pbOn and count.__pbText then count:SetText(Gray(count.__pbText, hex)) end
    row.Icon:SetDesaturated(true)
    row.Icon:SetVertexColor(1, 1, 1, RV.QUIET_ICON_A)
    RV.MemoryMark(row, T)
    if T.RowQuiet then T.RowQuiet(row, true) end
    row._quiet = true
  end

  -- Mail Memory's mark in the read dot's place, the dot put away: on every
  -- row of mail the game is not listing (RV.Quiet's remembered rows, and
  -- the read letters kept in Done, RV.KeptMark). None where the row shows
  -- no dot. Made once a row.
  function RV.MemoryMark(row, T)
    local dot, mark = row.Indicator, row.RemMark
    if dot:IsShown() then
      if not mark and T.Glyph then
        mark = T.Glyph(row, "memory", RV.REM_MARK, "ARTWORK")
        if mark then row.RemMark = mark end
      end
      if mark then
        local dx = RV.RemShift(row)
        if mark.__pbDx ~= dx then
          mark.__pbDx = dx
          mark:ClearAllPoints()
          mark:SetPoint("CENTER", dot, "CENTER", dx, 0)
        end
        T.SetColor(mark, "textSecondary", T.ROW)
        mark:Show()
      end
      dot:Hide()
      if dot.__pbShade then dot.__pbShade:Hide() end
    elseif mark then
      mark:Hide()
    end
  end

  -- row -> how far right of the read dot's middle Mail Memory's mark
  -- stands: 0 where the dot does not lead the row (a bullet before a
  -- column, the mark has room each side), else centred between the row's
  -- left edge and the icon (RV.Place's own offsets, RV.Anchor's), or
  -- REM_SHIFT where that is not REM_MIN to REM_MAX or no icon follows,
  -- and never so far that it comes within a unit of the icon.
  function RV.RemShift(row)
    local M = RV.Marks
    if not (M and M.Leads and M.Leads(row)) then return 0 end
    local dot, icon = row.Indicator, row.Icon
    local dotX = dot.__pbAt == 1 and dot.__pbAtX
    if not dotX then return 0 end
    local mid = dotX + (ROW_INDICATOR - 1) / 2
    local iconX = icon:IsShown() and icon.__pbAt == 1 and icon.__pbAtX
    if not (iconX and iconX > dotX) then return RV.REM_SHIFT end
    local dx = iconX / 2 - mid
    -- A dot already centred there (RV.Place's s.evenDot, Mail Memory's
    -- window): the mark centred on it is too, its left edge on the whole
    -- unit nearer the row's edge (an even mark on an odd dot's middle
    -- would stand on half a unit).
    if dx > -0.5 and dx < 0.5 then
      local left = mid - RV.REM_MARK / 2
      return math.floor(left) - left
    end
    if dx < RV.REM_MIN or dx > RV.REM_MAX then dx = RV.REM_SHIFT end
    local most = iconX - 1 - RV.REM_MARK / 2 - mid
    if dx > most then dx = most end
    return dx > 0 and dx or 0
  end

  function RV.Unquiet(row)
    row._quiet = nil
    row.Icon:SetDesaturated(false)
    row.Icon:SetVertexColor(1, 1, 1, 1)
    if row.RemMark then row.RemMark:Hide() end
    -- The count is written only when it changes (RV.PaintCount): its own
    -- text back.
    local count = row.IconCount
    if count and count.__pbText then count:SetText(count.__pbText) end
    local T = Th()
    if T.RowQuiet then T.RowQuiet(row, false) end
  end

  -- row, owner -> a remembered row's tooltip (from RV.RowTip, or its
  -- icon's hover): its subject; that the game does not list it yet, said
  -- as the one fact it is, with no label (his f109 R01 pick and note); a
  -- tally's how many, in how many mails; when it expires, wherever Postbox
  -- knows it; its money; then two footnotes: where Postbox knows it from,
  -- and why the game does not list it and when Postbox asks again. No
  -- hints: it takes no click. Built on hover, never on a bind.
  local FROM = { sold = "ROWS_REM_SOLD", bought = "ROWS_REM_BOUGHT", canceled = "ROWS_REM_CANCELED",
    expired = "ROWS_REM_EXPIRED", visit = "ROWS_REM_VISIT" }
  function RV.RemTip(row, owner)
    local m = row.rem
    if not m then return false end
    local T, L0 = Th(), L()
    owner = owner or row
    T.TipRow(owner)
    local title = m.subject
    if not title or title == "" then title = m.sender or L0["SENDER_UNKNOWN"] end
    T.TipTitle(title)
    T.TipLine(L0["ROWS_REM_UNLISTED"])
    -- A tally's row (s33 tiles) names no mail: how many, in how many
    -- mails, and no time left.
    if m.tally and m.kind == "sold" then
      -- Its mails hold the gold, not the item.
      T.TipLine(ns.Plural("COUNT_MAILS", m.mails or 0))
    elseif m.tally then
      T.TipLine(L0("BAG_IN_MAILS", tostring(m.times or 0), ns.Plural("COUNT_MAILS", m.mails or 0)))
    end
    local left = (not m.tally) and (m.expires - time()) or 0
    if left > 0 then
      local days = floor(left / 86400)
      local when
      if days >= 1 then
        when = ns.Plural(m.approx and "ROWS_REM_ABOUT_DAYS" or "ROWS_REM_IN_DAYS", days)
      else
        when = ns.Plural(m.approx and "ROWS_REM_ABOUT_HOURS" or "ROWS_REM_IN_HOURS", max(1, floor(left / 3600)))
      end
      T.TipFact(L0["ROWS_REM_EXPIRES"], when)
    end
    -- Its gold, a won auction's price and a C.O.D., exact, each unless the
    -- row's money column shows exactly that amount (as RV.RowTip's).
    local money, price, cod = tonumber(m.money) or 0, tonumber(m.price) or 0, tonumber(m.cod) or 0
    if money > 0 or price > 0 or cod > 0 then
      local H = Helpers()
      local compact = row._compact
      local onRow = (compact and row.ColMoney:IsShown()) or (not compact and row.Detail.__pbOverflowText == nil)
      local short, down = ns.Core.Formatting.FormatMoneyCompact, RV.Down()
      if money > 0 then
        local text = H.FormatMoney(money)
        if not (onRow and row.tipMoney == "earned" and short(money, down) == text) then
          T.TipFact(L0["LABEL_GOLD"], T.TipTone("positive", text))
        end
      end
      if price > 0 then
        local text = H.FormatMoney(price)
        if not (onRow and row.tipMoney == "spent" and short(price, down) == text) then
          T.TipFact(L0["LABEL_PURCHASE"], T.TipTone("negative", text))
        end
      end
      if cod > 0 then
        local text = H.FormatMoney(cod)
        if not (onRow and row.tipMoney == "cod" and short(cod, down) == text) then
          T.TipFact(L0["LABEL_COD"], T.TipTone("negative", text))
        end
      end
    end
    -- s44 f196 U13: a sale whose mail's gold is not known (its price was
    -- learned without its deposit): the price it asked, never as its gold.
    local asked = tonumber(m.asked) or 0
    if asked > 0 and money == 0 then
      T.TipFact(L0["MEMORY_WAY_PRICE"], Helpers().FormatMoney(asked))
    end
    local from = FROM[m.src]
    if from then T.TipNote(L0[from]) end
    T.TipNote(L0["ROWS_REM_WHY"])
    T.TipRowShow(owner)
    return true
  end
end

-------------------------------------------------------------
-- Mail rows :: read letters kept in Done (f165 P04, his pick "With Mail
-- Memory's mark")
--
-- A read letter with nothing in it that the game stops listing (a box
-- holding more than the game lists) stays in Done: Mail Memory keeps it
-- (Core/MailMemory.lua, 3d) and the list's walk adds it to the Done mail
-- (RV.KeptList), so it is sorted, searched, counted by the bar's Done (N)
-- and folded with the rest, and drawn as any Done row with Mail Memory's
-- mark in its read dot's place (RV.KeptMark) and its x faded (RV.KeptX).
-- It is an entry of panel._filtered whose index is past RV.KEPT0, read
-- through its own source (RV.KEPT, as RV.REM): it names no inbox index, so
-- every count, sweep, selection and delete that reads the list's indices
-- (each by its done flag, or by an index the inbox holds) leaves it be.
-- A click opens it to read from what Postbox kept (RV.ShowKept); its x and
-- the view's Delete say why nothing can delete it yet.
-------------------------------------------------------------
do
  -- Past every index the inbox can hold, so a sort's tie (the box's order,
  -- the newest first) leaves them after the listed mail, older than all of
  -- it where the game lists the newest.
  RV.KEPT0 = 1000000
  -- The kept letters this list shows, in its order (Mail Memory's rows,
  -- read, never written); and how many it keeps whatever a search or a
  -- filter shows, for the Done tab's count.
  RV.keptShown, RV.keptAll = {}, 0

  RV.KEPT = {}
  function RV.KEPT.Mail(index) return RV.keptShown[index - RV.KEPT0] end
  function RV.KEPT.Header(index)
    local m = RV.keptShown[index - RV.KEPT0]
    if not m then return nil end
    return m.icon, nil, m.sender, m.subject, 0, 0, m.days, 0, true
  end
  function RV.KEPT.Classify(index)
    local m = RV.keptShown[index - RV.KEPT0]
    return m and m.kind or "other", false
  end
  function RV.KEPT.Stuck() return nil end
  function RV.KEPT.Icon(index)
    local m = RV.keptShown[index - RV.KEPT0]
    return m and m.icon or "Interface\\Icons\\INV_Letter_02"
  end
  function RV.KEPT.Attachments() return 0, 0, nil, 0, 0 end
  function RV.KEPT.Mark() return nil end
  function RV.KEPT.Fate() return nil end
  function RV.KEPT.Money(_, hasCOD, moneyValue, codValue, brief, coins)
    return MoneyText(hasCOD, moneyValue, codValue, nil, brief, nil, coins, ns.Theme.ROW)
  end
  function RV.KEPT.Invoice() end

  -- Before the list's walk: the kinds Mail Memory keeps (sender ->
  -- subject -> its record), each one's count of what the walk lists set
  -- to none, for the walk to count into; nil, and nothing done, while it
  -- keeps none.
  function RV.KeptCount()
    local Memory = ns.MailMemory
    local R = Memory and Memory.Remembered
    local kinds = R and R.KeptKinds and R.KeptKinds()
    if not kinds then return nil end
    local list = R.kept.kinds
    for i = 1, #list do list[i].seen = 0 end
    return kinds
  end

  -- The list's walk let go of them.
  function RV.KeptNone()
    Clear(RV.keptShown)
    RV.keptAll = 0
  end

  -- After the walk (CT.RefreshMailList, which passes what it read): the
  -- kept letters into the Done mail (`tail`), each where the sort puts it
  -- (RV.LEFT), and through the search and the filter as listed mail is;
  -- their sender and time left measured into the columns where Done mail
  -- is (`measure`, `measureTime`). A kind the walk lists more of than Mail
  -- Memory's last look (its `seen` past its `last`) has been listed again:
  -- that many of its newest stand as the game lists them, not here. Listed
  -- only on the inbox's own list and its Done tab, never under the stuck
  -- filter, over Preview mail or another box; counted for the Done tab
  -- whatever the view (`keptAll`, as the captions count the box). None
  -- with Delete when done, whose letters never wait in Done.
  function RV.KeptList(panel, tail, view, query, show, stuckOnly, left, order, measure, measureTime, sample, cols,
      markHas, senderCap, more)
    local shown = RV.keptShown
    Clear(shown)
    RV.keptAll = 0
    if RV.Mode() == "delete" then return end
    local R = ns.MailMemory.Remembered
    local rows = R.Kept(time(), more)
    if rows[1] == nil then return end
    local listing = not (stuckOnly or panel._preview or AV.Active(panel) or (view ~= VIEW_COLLECT and view ~= VIEW_DONE))
    local kinds = R.kept.kinds
    for i = 1, #kinds do
      local kr = kinds[i]
      local over = kr.seen - kr.last
      kr.skip = over > 0 and over or 0
    end
    for k = 1, #rows do
      local m = rows[k]
      local kr = m.kr
      if kr.skip > 0 then
        kr.skip = kr.skip - 1
      else
        RV.keptAll = RV.keptAll + 1
        if listing and (query == "" or Helpers().SearchFinds(RV.RemHay(m), query))
            and (not show or RV.Shows(show, 0, 0, true)) then
          shown[#shown + 1] = m
          local index = RV.KEPT0 + #shown
          tail[#tail + 1] = index
          if left then left[index] = RV.SortKey(order, m.days, 0, m.sender) end
          if measure then
            if cols.sender < senderCap or cols.senderWide < panel._senderTo then
              RV.NoteSender(cols, MeasureWith(panel, sample.Sender, DisplaySender(m.sender) or L()["SENDER_UNKNOWN"]) + 2,
                senderCap)
            end
            if measureTime then
              local text = RowExpiryText(m.days, false, nil, sample.ColTime, RV.KEPT, index, false)
              if text then
                cols.time = max(cols.time, MeasureWith(panel, sample.ColTime, text))
                cols.timeMark = max(cols.timeMark, RV.FateMarkW(text))
                markHas.time = true
              end
            end
          end
        end
      end
    end
  end

  -- m -> whether Mail Memory still keeps it (the reading view on it).
  function RV.KeptHolds(m)
    local Memory = ns.MailMemory
    local R = Memory and Memory.Remembered
    local rows = R and R.kept and R.kept.rows
    if not rows then return false end
    for i = 1, #rows do
      if rows[i] == m then return true end
    end
    return false
  end

  -- A kept letter's x, faded as the Alt marks fade one that can do nothing
  -- (RV.Marks.FADED, as it stands on a row at full alpha: the Done row's
  -- own alpha taken back out), in the third gray.
  function RV.KeptX(row)
    local T = Th()
    T.SetColor(row.Delete.Glyph, "textDisabled", T.ROW)
    row.Delete:SetAlpha(RV.Marks.FADED / (T.DoneRowA or 0.6))
  end

  -- Its look once BindRow has drawn it as any Done row: Mail Memory's mark
  -- where the read dot stands, the x faded. RV.KeptUnmark puts a row bound
  -- as any other mail after it back.
  function RV.KeptMark(row)
    local T = Th()
    RV.MemoryMark(row, T)
    RV.KeptX(row)
    row._keptMark = true
  end

  function RV.KeptUnmark(row)
    row._keptMark = nil
    if row.RemMark and not row.rem then row.RemMark:Hide() end
    row.Delete:SetAlpha(1)
  end

  -- Why it cannot be deleted: Delete in the third gray, then the reason
  -- (the faded x's two lines, RV.Marks.FadedLines, in its own words).
  function RV.KeptXLines(T)
    local r, g, b = T.Ink("textDisabled")
    T.TipTitle(DeleteLabel(), r, g, b)
    T.TipLine(L()["ROWS_KEPT_NO_DELETE"])
  end

  -- row, owner -> a kept letter's tooltip (RV.RowTip, its icon's hover):
  -- its subject; why it cannot be deleted, said once, where a remembered
  -- row says the game does not list it; from whom; when it expires; its
  -- first words where History kept them; and its click. Built on hover.
  function RV.KeptTip(row, owner)
    local m = row.kept
    if not m then return false end
    local T, L0 = Th(), L()
    owner = owner or row
    T.TipRow(owner)
    local title = m.subject
    if not title or title == "" then title = m.sender or L0["SENDER_UNKNOWN"] end
    T.TipTitle(title)
    T.TipLine(T.TipTone("muted", L0["ROWS_KEPT_NO_DELETE"]))
    if m.sender and m.sender ~= "" then T.TipFact(L0["TIP_FROM"], RV.TipSender(m.sender)) end
    local layout = row._compact and RV.Layout() or RV.LargeLayout()
    local _, warn = ExpiryState(m.days, false, layout)
    RV.TipExpires(m.expires, warn)
    local took = RV.TookEntry(nil, nil, m.sender, m.subject, m.expires)
    if took then T.TipWords(took.b, RV.WORDS_LINES) end
    T.TipHint(RawKey("HINT_ROW_OPEN"))
    T.TipRowShow(owner)
    return true
  end

  -- A click on a kept letter's row or icon, either button (GESTURES:
  -- finished mail opens): it opens to read (RV.ShowKept). While the Alt
  -- marks show, a click says why it has no mark to act on (as on a row
  -- whose x is faded, RV.Marks.Why) and a right-click puts the marks away
  -- and opens it (RV.Marks.Click's rules: the press and the release on one
  -- row, with the marks as they were). Nothing while arranging, a run, or
  -- behind the inbox (RV.Current).
  function RV.KeptClick(row, button)
    local panel = row.panel
    if not panel or panel._preview or RV.Arranging(panel) then return end
    if not RV.Current(panel, row._gen) then return end
    local M = RV.Marks
    local same, pressed, pressOn = M.Pressed(row)
    M.Check()
    local live = M.goal == 1
    if pressed and pressOn ~= live then return end
    if live then
      M.Used()
      if M.p < 1 or not same then return end
      if button ~= "RightButton" then
        if M.Calm() or CT.IsRunning() then return end
        local T = Th()
        local owner = RV.ptr
        if not (owner and owner.__pbTipRow == row) then owner = row end
        T.TipRow(owner)
        RV.KeptXLines(T)
        T.TipRowShow(owner)
        return
      end
      M.Drop()
    end
    if CT.IsRunning() then return end
    RV.ShowKept(panel, row.kept)
  end
end

-------------------------------------------------------------
-- A sold auction's item
--
-- A sold auction's mail holds only its gold, and names the item that sold
-- only in its subject ("Auction successful: Silk Cloth (20)"). Its row --
-- the inbox's, History's, Mail Memory's -- shows that item's icon where
-- Postbox can tell which item it was, and the coin where it cannot. The item
-- is found by its name, exactly as this client writes it, never by a guess:
--   1. what was posted (Core/MailMemory.lua, MM.PostedItem): the item each
--      auction this account posted was made from, by its name;
--   2. a mail in this inbox for the same item -- an auction that expired,
--      was canceled or was won -- by the name of the item it holds;
--   3. the player's own records: every item link in any character's
--      History and the first item of every remembered mail, and the items of
--      remembered auction mails by their ids, whose names the client loads
--      (Helpers, H.SearchItemName);
--   4. the client itself, by name: it answers for an item in the bags or the
--      bank this session (GetItemInfo), and is checked to say that name.
-- The count a stack's subject carries is tried with the name and then
-- without. An answer is kept by the subject (`icon`: the icon, or false for
-- none), so a row bind reads one table; one with no answer is asked again
-- only when something that could tell it is new -- an auction posted, an
-- item History records, item names the client was asked for arriving (each
-- binding the rows on screen once more), or an inbox update bringing an
-- auction mail for an item not in the inbox before -- never because a list
-- was built again. Bounded: SOLD.MAX subjects, emptied when an answer would
-- pass it, whoever asks.
-------------------------------------------------------------
do
  local S = { icon = {}, n = 0, miss = 0, MAX = 512, build = nil, index = nil, live = nil, spare = nil, liveAt = nil }
  RV.SOLD = S

  -- link -> its item's id and its name as this client wrote it, or nil.
  local function FromLink(link)
    if type(link) ~= "string" then return nil end
    local id = tonumber((link:match("item:(%d+)")))
    local name = link:match("|h%[(.-)%]|h")
    if id and name and name ~= "" then return id, name end
    return nil
  end

  -- An item's id learned under its name (the first one wins: a later one of
  -- the same name is the same item as far as its name can tell).
  local function Learn(map, id, name)
    if id and name and map[name] == nil then map[name] = id end
  end

  -- The player's own records, by item name: once, the first time a name is
  -- not found elsewhere, and again after asked-for names arrive.
  function RV.SoldIndex()
    if S.index then return S.index end
    local map = {}
    local get = ns.Store and ns.Store.Get
    local history = get and get("mailHistory")
    local Memory = ns.MailMemory
    if type(history) == "table" and Memory then
      for _, byRealm in pairs(history) do
        if type(byRealm) == "table" then
          for _, list in pairs(byRealm) do
            if type(list) == "table" then
              for i = 1, #list do
                local e = list[i]
                if type(e) == "table" then
                  for k = 1, Memory.Stacks(e) do
                    local id, name = FromLink((Memory.Stack(e, k)))
                    Learn(map, id, name)
                  end
                end
              end
            end
          end
        end
      end
    end
    local memory = get and get("mailMemory")
    local H = ns.Helpers
    local named = H and type(H.SearchItemName) == "function" and H.SearchItemName or nil
    if type(memory) == "table" then
      for _, byRealm in pairs(memory) do
        if type(byRealm) == "table" then
          for _, snap in pairs(byRealm) do
            local mails = type(snap) == "table" and snap.mails
            if type(mails) == "table" then
              for i = 1, #mails do
                local mail = mails[i]
                if type(mail) == "table" then
                  local id, name = FromLink(mail.link)
                  Learn(map, id, name)
                  -- An auction's own mail holds the one item the auction
                  -- was: its name, where the client has it (or once it
                  -- loads).
                  local kind, it = mail.kind, mail.it
                  if named and type(it) == "table" and (kind == "expired" or kind == "canceled" or kind == "bought") then
                    local itemID = tonumber(it[1])
                    if itemID then Learn(map, itemID, named(itemID)) end
                  end
                end
              end
            end
          end
        end
      end
    end
    S.index = map
    return map
  end

  -- An item link History just recorded, into the records' index where it
  -- has been built (Core/MailMemory.lua, MM.HistoryTook).
  function CT.SoldLearn(link)
    if not S.index then return end
    local id, name = FromLink(link)
    if id and name and S.index[name] == nil then
      S.index[name] = id
      RV.SoldAgain()
    end
  end

  -- This inbox's auction mails holding an item, by the item's name: made
  -- once per inbox mark, and only when a name was not found before it.
  -- Two maps take turns, so a new one is weighed against the last: the
  -- second result is true when it holds a name the last did not.
  local function Live()
    if S.live and S.liveAt == S.build then return S.live, false end
    local last = S.live
    local map = S.spare or {}
    for key in pairs(map) do map[key] = nil end
    S.live, S.spare, S.liveAt = map, last, S.build
    if type(GetInboxNumItems) ~= "function" or type(GetInboxItem) ~= "function" then return map, false end
    local shown = tonumber((GetInboxNumItems())) or 0
    local service = Mail()
    for index = 1, shown do
      local _, _, _, _, _, _, _, itemCount = GetInboxHeaderInfo(index)
      if (tonumber(itemCount) or 0) > 0 then
        local kind = service and service.ClassifyMail and service.ClassifyMail(index)
        if kind == "expired" or kind == "canceled" or kind == "bought" then
          local name, itemID = GetInboxItem(index, 1)
          Learn(map, tonumber(itemID), type(name) == "string" and name ~= "" and name or nil)
        end
      end
    end
    for name in pairs(map) do
      if not (last and last[name] ~= nil) then return map, true end
    end
    return map, false
  end

  -- name -> the item's icon by the sources above, or nil.
  local function IconFor(name)
    if type(name) ~= "string" or name == "" then return nil end
    local id, noted
    local Memory = ns.MailMemory
    if Memory and type(Memory.PostedItem) == "function" then id, noted = Memory.PostedItem(name) end
    -- The icon of the very item posted (a caged pet's own, not the cage's).
    if noted then return noted end
    if not id and S.build ~= nil then id = Live()[name] end
    if not id then id = RV.SoldIndex()[name] end
    local api = C_Item
    if id then
      local icon = type(api) == "table" and type(api.GetItemIconByID) == "function" and api.GetItemIconByID(id) or nil
      if icon then return icon end
    end
    -- The client, by name, for an item in the bags or bank this session.
    local info = type(api) == "table" and api.GetItemInfo or nil
    if type(info) == "function" then
      local ok, got, _, _, _, _, _, _, _, _, texture = pcall(info, name)
      if ok and got == name and texture then return texture end
    end
    return nil
  end

  -- subject -> the icon of the item a sold auction's mail names, or nil for
  -- the coin. `build`: the inbox's mark the list was built at (nil where a
  -- row has no inbox beside it). At a new mark an unanswered subject is
  -- asked again only when the inbox now holds an auction mail naming an
  -- item it did not before; a list built again at the same mark, or an
  -- update that only took or dropped mail, asks nothing.
  function RV.SoldIcon(subject, build)
    if type(subject) ~= "string" or subject == "" then return nil end
    if build ~= nil and build ~= S.build then
      S.build = build
      if S.miss > 0 then
        local _, new = Live()
        if new then RV.SoldForget() end
      end
    end
    local known = S.icon[subject]
    if known ~= nil then return known or nil end
    local H = ns.Helpers
    local name = H and type(H.ShortSubject) == "function" and H.ShortSubject(subject) or nil
    local icon
    if name and name ~= subject then
      icon = IconFor(name)
      if not icon then
        local base = name:match("^(.-) %(%d+%)$")
        if base then icon = IconFor(base) end
      end
    end
    -- The bound, held wherever the asking came from.
    if S.n >= S.MAX then
      for key in pairs(S.icon) do S.icon[key] = nil end
      S.n, S.miss = 0, 0
    end
    S.icon[subject] = icon or false
    S.n = S.n + 1
    if not icon then S.miss = S.miss + 1 end
    return icon
  end
  CT.SoldIcon = RV.SoldIcon
  CT.SoldShowsItem = RV.SoldShowsItem

  -- The subjects with no answer forgotten, to be asked again.
  function RV.SoldForget()
    for key, value in pairs(S.icon) do
      if value == false then
        S.icon[key] = nil
        S.n = S.n - 1
      end
    end
    S.miss = 0
  end

  -- Something new to find a name by (a post, an item recorded, names the
  -- client loaded): the unanswered subjects asked again, and the rows on
  -- screen bound once more where any showed the coin.
  function RV.SoldAgain()
    if S.miss <= 0 then return end
    RV.SoldForget()
    local UI = ns.MailboxUI
    local frame = UI and UI._frame
    local panel = frame and frame.Tabs and frame.Tabs.collect
    -- A refresh already on its way binds every row on screen (its
    -- UpdateVisibleRows) and asks the forgotten subjects again: a take's
    -- History note lands here, and the take has queued one, so the rows are
    -- not bound twice for it.
    if panel and panel:IsShown() and not (panel._refreshQueued and panel._dirty) then CT.RebindRows(panel) end
    local Memory = ns.MailMemory
    if Memory and type(Memory.Rebind) == "function" then Memory.Rebind() end
  end
  CT.SoldAgain = RV.SoldAgain

  -- The records it learns from were emptied (Options, Reset everything,
  -- through Mail Memory's MM.DataCleared): everything it knew is forgotten,
  -- as a reload would have it.
  function CT.SoldReset()
    for key in pairs(S.icon) do S.icon[key] = nil end
    S.n, S.miss, S.index, S.live, S.spare, S.liveAt = 0, 0, nil, nil, nil, nil
  end

  -- Item names the client was asked for have arrived (Helpers): the records'
  -- index is made again with them.
  local H = ns.Helpers
  if H and type(H.OnSearchNames) == "function" then
    H.OnSearchNames(function()
      if S.miss <= 0 then return end
      S.index = nil
      RV.SoldAgain()
    end)
  end
end

-------------------------------------------------------------
-- Mail rows :: Return and Delete with Alt
--
-- Holding Alt while the inbox's own list is on screen shows, on every row
-- that can act, its one mark: a player's mail that can go back wears the
-- Return arrow IN THE READ DOT'S PLACE (the expiry marks' arrow, in the
-- row's quiet ink), so nothing else on the row is covered; finished mail
-- keeps the x it always wears at the right end; a mail that can be neither
-- returned nor deleted from here -- auction and other system mail still
-- holding something -- wears a faded x there that never turns red, does
-- nothing when clicked, and says why when pointed at. While they show, a
-- chip in the title bar wears the arrow and the x (f63 A01), grey while
-- Alt is held. A double-tap of Alt keeps them on: the chip lights in the
-- accent and a line in it runs along the list's top: one tap, a click on
-- the chip, or the
-- list going away ends it (the mailbox closing, Send, History, the Done
-- tab, another character's box, a mail opened to read, a run, the arrange
-- mode). A return or delete, scrolling, searching and sorting do not.
-- Options, Mail tab: "Return and Delete with Alt" (rowMarks, on by
-- default). Off, none of this is: no marks, no chip, no line, no tap
-- counted, no event watched, the rows' tooltips say nothing of Alt, and
-- an Alt+click is the plain click (M.Wanted, read in M.Eligible);
-- switched off while kept on, the mode ends at once (CT.MarksChanged).
--
-- Which mail gets which: the reading view's own rule (RV.Offers), so a row
-- offers Return exactly where the reading view does. Return goes as the
-- reading view's does (RV.ReturnOne: no question, the game asks none, the
-- mail followed and checked again right before the command); the x is the
-- row's own delete (DeleteOneMail, finished mail only, no question).
--
-- The three rules the dot's place needs: the arrow stands wherever the dot
-- stands, so it moves with it; with the dot's column hidden it stands over
-- the icon, which gives way while the marks show (or at the row's lead with
-- no icon either); on a stuck mail it takes the warning triangle's place,
-- which comes back when the marks go. The arrow takes the pointer from the
-- row's left edge to just past the dot where the dot leads the row.
--
-- While the marks show, HELD or KEPT ON alike (his idea, f57 A01), the whole
-- row is its mark: a click anywhere on it or its icon does what its mark
-- shows (his f89 F02 pick, "mark"), returning a mail that wears the arrow
-- and deleting finished mail, whose x it wears; a row that can do neither
-- does nothing, its tooltip says why, and a click there makes the tooltip
-- the reason alone (M.Why). No mail wears both: Return needs
-- something in it, finished mail holds nothing. Nothing collects, the fan
-- does not open, and "Left-click opens a mail" does not swap anything. A
-- right-click is the row's own right-click, as with no marks (reading the
-- mail, or collecting it where that option swaps the verbs), and it puts
-- the marks away: kept on, the mode ends; held, they stay away until Alt
-- is let go and pressed again (M.Drop). A right-click never returns or
-- deletes. Shift-click and Ctrl-click do nothing while Alt is held and
-- select while kept on, as before. The row under the pointer says what
-- its click will do before it is made (f57 B01; f82 H02 "neutral"): a row
-- a click returns lies evenly in the accent, its arrow in the row's text
-- ink; finished mail is lit as any pointed row is, with only its x in red,
-- drawn whole and keyed in black on a dark ground; and the tooltip ends
-- "Click: return" or "Click: delete" (M.Click, M.Light, M.Hint).
--
-- Built inside the house rules: the game's MODIFIER_STATE_CHANGED is
-- registered only while the inbox's list (or the one bag in its place,
-- BagView 7) is on screen at a mailbox, and
-- dropped the moment it is not (M.Sync, from every list pass, the reading
-- view and the tab's hiding). A double-tap is two numbers compared in the
-- event itself -- when the last short press ended (tapAt) and when this one
-- began (downAt) -- with no OnUpdate and no timer between presses. The
-- marks fade in over 150 ms and out over 90 (the fan's times), on one
-- OnUpdate for the length of the fade, taken off as it lands. Nothing is
-- made per row or per bind: each row's arrow is made with the row, its
-- scripts are shared, and while the marks are off a list pass costs a
-- few comparisons and makes nothing (measured: 0 bytes a pass, marks off
-- or on). Alt is read again at each row's hover and at each click
-- (IsAltKeyDown), so an Alt whose release never reached the client
-- (Alt-Tab) cannot leave the list armed. While a text box has the
-- keyboard an Alt press arms nothing and counts toward no double-tap
-- (AltGr types letters as Alt); an Alt still down once the box lets go
-- brings the marks in at the next hover or click.
-------------------------------------------------------------
do
  local M = {
    -- The fade in and out (the fan's), a tap's longest press and the
    -- longest wait for the second, the faded x's share of its ink.
    IN = 0.15, OUT = 0.09, TAP = 0.3, FADED = 0.5,
    -- After a mark's return or delete, how long a further one does nothing
    -- (the list bound again under a still pointer shows the next mail), and
    -- when the last was sent.
    CALM = 0.4, actAt = nil,
    -- The arrow's art, in units: on one-line rows and on two-line rows.
    SIZE = 9, SIZE_LARGE = 12,
    -- The light on the row under the pointer (f82 H02 "neutral"): on a row
    -- a click returns, the accent evenly over the whole row at WASH. A lit
    -- x on finished mail is drawn whole, in an ink that reads X_NEED on
    -- that row's ground.
    WASH = 0.26, X_NEED = 3.0,
    -- The marks chip (f63 A01 "both"): its width, its glyphs' centres from
    -- its left and the x's size. The line, kept on (f89 F01 "Soft"): its
    -- width and alpha, the glow inside it and the glow's alpha at the line,
    -- its level over the list, and where a look sinks the list under a rim
    -- (the Blizzard style), the rim's depth. Along the list's top, and on
    -- all four edges of the one bag in its place, at the one weight.
    CHIP_W = 39, CHIP_ARROW = 12.5, CHIP_X = 27.5, CHIP_XS = 9,
    LINE_H = 1, LINE_A = 0.8, GLOW_H = 6, GLOW_A = 0.10, LINE_LEVEL = 9, RIM = 3,
    lit = nil, c1 = nil, c2 = nil,
    held = false, latched = false, goal = 0, p = 0, chord = false,
    downAt = nil, tapAt = nil, ended = false, used = false,
    panel = nil, watch = nil, key = nil, watching = false, moving = false,
    -- A one-line row's columns that may stand under the faded x.
    REGION = { time = "ColTime", money = "ColMoney", slots = "ColSlots", sender = "Sender" },
    -- What gives way over the icon, where the arrow stands on it.
    ICON = { "Icon", "StackKey", "StackRing", "StackFace", "QualityHolder" },
  }
  RV.Marks = M

  -- index, isCOD, hasContent, wasRead -> canReturn, canDelete: the reading
  -- view's Return and Delete, at most one of the two, as the game's own
  -- open-mail frame offers one (the client's InboxItemCanDelete, read as
  -- Mail.ExpiryFate). Return: a mail that holds something and is C.O.D.,
  -- or that the client says goes back; Delete: read, not C.O.D., and one
  -- the client deletes (any answer but "back", none included). A row's
  -- Return arrow asks the same. Return is the service's one rule
  -- (Mail.ReturnRule), which the one bag's return asks too.
  function RV.Offers(index, isCOD, hasContent, wasRead)
    local fate, answered = Mail().ExpiryFate(index)
    local canDelete = fate == "gone" or not answered
    return Mail().ReturnRule(isCOD, hasContent, fate, answered),
      (wasRead and not isCOD and canDelete) and true or false
  end

  -- index, isCOD, hasContent -> whether this mail is one the game will not
  -- delete for what it still holds: gold or items, not C.O.D., and one the
  -- client does not send back. The game's own window offers Delete there
  -- and the server answers "You can't delete that." The row's faded x and
  -- the reading view's grayed Delete both ask this, with one reason
  -- (RV.FadedReason).
  function RV.DeleteBlocked(index, isCOD, hasContent)
    if not hasContent or isCOD then return false end
    local fate, answered = Mail().ExpiryFate(index)
    return fate == "gone" or not answered
  end

  -- index, sender -> whether the reading view offers Reply: the game's own
  -- answer, read as the game's open-mail frame reads it (both clients): a
  -- sender, the header's canReply true, and a sender other than the
  -- character being played; and not a game master's mail. Anything else --
  -- no answer, a client without the value -- offers none.
  function RV.CanReply(index, sender)
    if type(sender) ~= "string" or sender == "" then return false end
    local _, _, _, _, _, _, _, _, _, _, _, canReply, isGM = GetInboxHeaderInfo(index)
    if canReply ~= true or isGM then return false end
    local me = type(UnitName) == "function" and UnitName("player") or nil
    if issecretvalue and issecretvalue(me) then return true end
    return me ~= sender
  end

  -- The mail's kind -> the key of the one line that says why it cannot be
  -- deleted or returned.
  function RV.FadedReason(kind)
    return (kind == "auction" or AUCTION_OUTCOME[kind]) and "MARKS_FADED_AUCTION" or "MARKS_FADED_OTHER"
  end

  -- A return's answer: said where it went wrong, and the list as the inbox
  -- now is. The reading view's Return and a row's arrow both end here. One
  -- that went is counted for the visit, and the title bar says the count
  -- (MailboxUI's UI.NoteMarked); "moved", "busy" and "unavailable" add
  -- nothing and say nothing.
  function RV.Returned(panel, status)
    if status == "closed" then
      StatusMailboxClosed()
    elseif status == "timeout" then
      ns.Print(L()["MSG_MAIL_TIMEOUT"])
    elseif status == "done" then
      local UI = ns.MailboxUI
      if UI and UI.NoteMarked then UI.NoteMarked(1, 0) end
    end
    RequestRefresh(panel)
  end

  -- Sends the mail at `index` back, as it was when the player chose to:
  -- `fingerprint` and `stamp` (Mail.Stamp) the mail and the inbox it was
  -- read at, `item` its first item (Mail.FirstItem). The service follows
  -- it to where it is and checks it again right before the command.
  function RV.ReturnOne(panel, index, fingerprint, stamp, item)
    Mail().ReturnMail(index, function(status) RV.Returned(panel, status) end, fingerprint, stamp, item)
  end

  -- Whether Alt is down now; `fallback` where the client cannot say.
  function M.AltDown(fallback)
    if type(IsAltKeyDown) == "function" then return IsAltKeyDown() and true or false end
    return fallback and true or false
  end

  -- Whether the player wants the marks at all (Options, Mail tab: Return
  -- and Delete with Alt; nil reads as the default, on).
  function M.Wanted()
    local UI = ns.MailboxUI
    if not (UI and UI.GetOption) then return true end
    return UI.GetOption("rowMarks") and true or false
  end

  -- panel -> whether its own inbox list is what is on screen, at a
  -- mailbox, with nothing else owning the rows, and the player wants the
  -- marks there.
  function M.Eligible(panel)
    if not panel or panel._preview then return false end
    if not M.Wanted() then return false end
    if not panel:IsVisible() then return false end
    local area = panel.MailListArea
    -- The list's own container, or the one bag drawn in its place (s33
    -- bagalt: a tile's click asks, then returns its mails; BagView 7).
    local BV = ns.BagView
    if not ((area and area:IsShown()) or (BV and BV.Alt and BV.Alt.Shows(panel))) then return false end
    local detail = panel.Detail
    if detail and detail:IsShown() then return false end
    local view = panel.viewMode
    if view == VIEW_HISTORY or view == VIEW_DONE then return false end
    if AV.Active(panel) or RV.Arranging(panel) or CT.IsRunning() then return false end
    local UI = ns.MailboxUI
    local st = UI and UI._state
    if st and not st.mailboxOpen then return false end
    return true
  end

  -- The event watched, or let go, as the list stands; the marks aimed for
  -- it. Every list pass comes here, so it is a few comparisons.
  function M.Sync(panel)
    local ok = M.Eligible(panel)
    if ok then
      M.panel = panel
      if not M.watching then
        local w = M.Watcher()
        w:RegisterEvent("MODIFIER_STATE_CHANGED")
        M.watching = true
        -- A press made before the list came up shows the marks, and is no
        -- tap; unless it is the press a right-click put the marks away
        -- under (M.Drop), which brings nothing until Alt is let go.
        local alt, ctrl = M.AltDown(false), M.Ctrl()
        local dropped = alt and M.drop == true
        M.drop = nil
        M.held = alt and not ctrl and not M.Typing() and not dropped
        M.chord = alt and (ctrl or dropped)
        M.downAt, M.tapAt, M.ended, M.used = nil, nil, M.held, false
      end
    elseif M.watching then
      M.watch:UnregisterEvent("MODIFIER_STATE_CHANGED")
      M.watching = false
      M.held, M.latched, M.downAt, M.tapAt, M.ended, M.used = false, false, nil, nil, false, false
      M.chord = false
    end
    M.Aim(ok and (M.held or M.latched), not ok)
    -- A one bag's question stands only while what it names shows (BagView 7).
    local BV = ns.BagView
    if BV and BV.Alt and BV.Alt.open then BV.Alt.Watch(ok) end
  end

  function M.Watcher()
    local w = M.watch
    if w then return w end
    w = CreateFrame("Frame")
    w:Hide()
    w:SetScript("OnEvent", M.OnEvent)
    M.watch = w
    return w
  end

  -- Alt down or up. A press while kept on ends it; a press starting within
  -- TAP of a short press's end keeps them on; a press ending within TAP of
  -- its start, with no mark clicked in it, is a tap. While a text box has
  -- the keyboard (M.Typing) a press is neither a hold nor a tap: it brings
  -- no marks, counts toward no double-tap and keeps nothing on (AltGr
  -- reports as Alt); like any press it still ends a kept-on mode. The
  -- marks come in once the box lets go with Alt still down (M.Check).
  -- A press that begins with Ctrl down is judged the same way, with or
  -- without a box: AltGr reports as Ctrl+Alt and types letters, @ and €
  -- on many layouts, and Ctrl+Alt is a keybind; that press brings no
  -- marks until Alt is let go (M.chord). Only the press is judged: Ctrl
  -- going down while Alt is already held leaves the marks as they are,
  -- and a release with Ctrl down is no tap.
  function M.OnEvent(_, _, key, down)
    if key ~= "LALT" and key ~= "RALT" then return end
    local panel = M.panel
    if not M.Eligible(panel) then return M.Sync(panel) end
    local now = GetTime()
    local alt = M.AltDown(down == 1)
    if not alt then M.chord, M.drop = false, nil end
    if alt and not M.held and (M.Ctrl() or M.Typing()) then
      M.latched, M.downAt, M.tapAt = false, nil, nil
      if M.Ctrl() then M.chord = true end
    elseif alt and not M.held then
      M.held, M.used = true, false
      if M.latched then
        M.latched, M.ended = false, true
      elseif M.tapAt and now - M.tapAt <= M.TAP then
        M.latched, M.ended, M.tapAt = true, true, nil
      else
        M.downAt, M.ended = now, false
      end
    elseif not alt and M.held then
      -- Let go while typing, or with Ctrl down: no tap.
      M.Release(not M.Typing() and not M.Ctrl() and now or nil)
    end
    M.Aim(M.held or M.latched)
  end

  function M.Ctrl()
    return type(IsControlKeyDown) == "function" and IsControlKeyDown() and true or false
  end

  -- Whether a text box has the keyboard (the Search box, the Send tab's
  -- fields, the chat box, any edit box).
  function M.Typing()
    return type(GetCurrentKeyBoardFocus) == "function" and GetCurrentKeyBoardFocus() ~= nil
  end

  function M.Release(now)
    M.held = false
    if not M.ended and not M.used and M.downAt and now and now - M.downAt <= M.TAP then
      M.tapAt = now
    else
      M.tapAt = nil
    end
    M.downAt, M.ended, M.used = nil, false, false
  end

  -- An Alt the client says is up, though no release came (Alt-Tab): let
  -- go now. An Alt still down that no hold took, as a text box had the
  -- keyboard at its press, and no box has it now: held from here, as a
  -- press made before the list came up (no tap). Read at each row's hover
  -- and each click.
  function M.Check()
    if M.held then
      if not M.AltDown(true) then
        M.Release(nil)
        M.Aim(M.latched)
      end
    elseif M.watching and not M.chord and M.AltDown(false) and not M.Typing() and M.Eligible(M.panel) then
      M.held, M.downAt, M.ended, M.used = true, nil, true, false
      M.Aim(true)
    end
  end

  -- A mark clicked with Alt held: that press is no tap.
  function M.Used()
    if M.held then M.used = true end
  end

  -- Whether Alt is held over the marks now (kept on alone is not).
  function M.Holding()
    return M.goal == 1 and M.held
  end

  -- The marks toward on (true) or off; `instant` with no fade (the list
  -- has gone).
  function M.Aim(on, instant)
    local goal = on and 1 or 0
    M.Key(on)
    if instant then
      M.goal = goal
      if M.p ~= goal or M.moving then
        M.p = goal
        M.Stop()
        if goal == 0 then M.ClearAll() else M.Rows(M.panel) end
      end
      return
    end
    if goal == M.goal then return end
    M.goal = goal
    if goal == 1 then M.Rows(M.panel) end
    -- The row under the pointer says its click as it now is.
    M.Relight()
    if not M.moving then
      M.moving = true
      local w = M.Watcher()
      w:SetScript("OnUpdate", M.Step)
      w:Show()
    end
  end

  function M.Stop()
    if not M.moving then return end
    M.moving = false
    local w = M.watch
    w:SetScript("OnUpdate", nil)
    w:Hide()
  end

  function M.Step(_, elapsed)
    local p = M.p
    if M.goal == 1 then p = p + elapsed / M.IN else p = p - elapsed / M.OUT end
    if p >= 1 then p = 1 elseif p <= 0 then p = 0 end
    M.p = p
    if p == M.goal then
      M.Stop()
      if p == 0 then return M.ClearAll() end
    end
    M.PaintAll()
  end

  -- Every bound row at the fade's place.
  function M.PaintAll()
    local panel = M.panel
    local rows = panel and panel._rows
    if not rows then return end
    local p = M.p
    for i = 1, #rows do
      local row = rows[i]
      if row._mkKind then M.Apply(row, p) end
    end
    local lit = M.lit
    if lit then lit._mkLit:SetAlpha(p) end
    -- The chip and the line come in with the marks.
    local key, line = M.key, panel._mkLine
    if key and key:IsShown() then key:SetAlpha(p) end
    if line and line:IsShown() then line:SetAlpha(p) end
    -- The one bag's tiles, where it is up (BagView 7).
    local BV = ns.BagView
    if BV and BV.Alt then BV.Alt.PaintAll(p) end
  end

  -- What each row bound now wears, from its mail as the inbox now has it,
  -- and painted at the fade's place: the rows a pass bound (`used`), or
  -- every one shown.
  function M.Rows(panel, used)
    local rows = panel and panel._rows
    if not rows then return end
    local p = M.p
    for i = 1, #rows do
      local row = rows[i]
      if (used and i <= used) or (not used and row:IsShown()) then
        M.Kind(row)
        if row._mkKind then M.Apply(row, p) end
      elseif row._mkKind then
        M.Clear(row)
      end
    end
    -- The lit row bound again: lit for the mail it holds now, or not.
    if M.lit then M.Light(M.lit) end
    -- The one bag's tiles read again too, where it is up (BagView 7).
    local BV = ns.BagView
    if not used and BV and BV.Alt then BV.Alt.Kinds() end
  end

  function M.ClearAll()
    if M.lit then M.Unlight(M.lit) end
    local BV = ns.BagView
    if BV and BV.Alt then BV.Alt.ClearAll() end
    local panel = M.panel
    local rows = panel and panel._rows
    if not rows then return end
    for i = 1, #rows do
      if rows[i]._mkKind then M.Clear(rows[i]) end
    end
  end

  -- row -> its mark: "back" (Return), "faded" (neither), or none (a
  -- finished mail keeps its own x; an empty letter not yet read has none).
  function M.Kind(row)
    local kind
    local index = row.mailIndex
    if index and row.fingerprint and not row.mailDone then
      local _, _, _, _, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
      local holds = (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0
      local isCOD = (tonumber(cod) or 0) > 0
      if row.Return and RV.Offers(index, isCOD, holds, wasRead) then
        kind = "back"
      elseif RV.DeleteBlocked(index, isCOD, holds) then
        kind = "faded"
      end
    end
    if row._mkKind and row._mkKind ~= kind then M.Clear(row) end
    row._mkKind = kind
    if kind == "back" then
      M.Seat(row)
    elseif kind == "faded" then
      local T = Th()
      T.SetColor(row.Delete.Glyph, "textDisabled", T.ROW)
      local under = M.UnderOf(row)
      if row._mkUnder and row._mkUnder ~= under then M.Undim(row, row._mkUnder) end
      row._mkUnder = under
    end
  end

  -- The marks on `row` at `p` (0 none, 1 whole); what they stand over
  -- gives way by as much.
  function M.Apply(row, p)
    local kind = row._mkKind
    local q = 1 - p
    if kind == "back" then
      local b = row.Return
      b:SetAlpha(p)
      b:SetShown(p > 0)
      b:EnableMouse(M.goal == 1)
      local dot = row.Indicator
      M.Dim(row, dot, q)
      M.Dim(row, dot.__pbShade, q)
      M.Dim(row, row.Warning, q)
      if row._mkOver then
        local parts = M.ICON
        for i = 1, #parts do M.Dim(row, row[parts[i]], q) end
      end
    elseif kind == "faded" then
      local d = row.Delete
      d:SetAlpha(p * M.FADED)
      d:SetShown(p > 0)
      M.Dim(row, row._mkUnder, q)
    end
  end

  -- A region's alpha at `a` of what it had before the marks came.
  function M.Dim(row, region, a)
    if not region then return end
    local base = row._mkBase
    if not base then
      base = {}
      row._mkBase = base
    end
    local was = base[region]
    if was == nil then
      was = region:GetAlpha() or 1
      base[region] = was
    end
    region:SetAlpha(was * a)
  end

  function M.Undim(row, region)
    local base = row._mkBase
    local was = base and region and base[region]
    if was == nil then return end
    region:SetAlpha(was)
    base[region] = nil
  end

  -- Everything the marks did to `row` undone.
  function M.Clear(row)
    local base = row._mkBase
    if base then
      for region, a in pairs(base) do
        region:SetAlpha(a)
        base[region] = nil
      end
    end
    local b = row.Return
    if b then b:Hide() end
    if row._mkKind == "faded" then
      local d = row.Delete
      d:SetAlpha(1)
      if row.mailDone then
        local T = Th()
        T.SetColor(d.Glyph, "textSecondary", T.ROW)
      else
        d:Hide()
      end
    end
    row._mkKind, row._mkOver, row._mkUnder = nil, nil, nil
    -- A kept letter's x stays faded (RV.KeptX).
    if row.kept then RV.KeptX(row) end
  end

  -- What stands under the faded x on a one-line row: the arrangement's
  -- last column after the subject, where the list keeps no room for the x
  -- (RV.MarkReserve) -- in columns only when this row draws something
  -- there, packed its outermost figure. A two-line row's lines read from
  -- the left, and the subject standing last is only cut short: none.
  function M.UnderOf(row)
    if not row._compact then return nil end
    local panel = row.panel
    if panel and (panel._markReserve or 0) > 0 then return nil end
    local layout = RV.Layout()
    local lined = RV.LinedUp()
    for i = #layout, 1, -1 do
      local id = layout[i].id
      if id == "subject" then return nil end
      if layout[i].shown then
        local name = M.REGION[id]
        if not name then return nil end
        local region = row[name]
        if region and region:IsShown() then return region end
        if lined then return nil end
      end
    end
    return nil
  end

  -- Whether the read dot leads the row: the arrangement's first shown
  -- column.
  function M.Leads(row)
    local layout = row._compact and RV.Layout() or RV.LargeLayout()
    for i = 1, #layout do
      if layout[i].shown then return layout[i].id == "read" end
    end
    return false
  end

  -- The arrow's art for the row's ground and size: the keylined arrow on a
  -- dark ground, its clean twin where the row's ink is dark on light (a
  -- paper look, Postbox Light), as the expiry marks choose (Theme.InkOnLight).
  function M.Art(row)
    local T = Th()
    local g = row.Return.Glyph
    local light = T.InkOnLight("textSecondary", T.ROW)
    local big = not row._compact
    local want = (light and 2 or 0) + (big and 1 or 0)
    if g.__pbMk == want then return end
    local name = light and "expiry-back-clean" or "expiry-back"
    local G = T.GLYPHS and T.GLYPHS[name]
    if not G then return end
    g.__pbMk = want
    if T.SetGlyphArt then T.SetGlyphArt(g, name) end
    local k = (big and M.SIZE_LARGE or M.SIZE) / (G.h - 2 * (G.pad or 0))
    g:SetSize(G.w * k, G.h * k)
  end

  -- The arrow where the dot stands (moving with it), over the icon with
  -- the dot's column hidden, or at the row's lead with neither; and the
  -- part of the row that takes the pointer for it.
  function M.Seat(row)
    local T = Th()
    local b = row.Return
    local g = b.Glyph
    M.Art(row)
    T.SetColor(g, (M.lit == row or b.hover) and "textPrimary" or "textSecondary", T.ROW)
    local dot, icon = row.Indicator, row.Icon
    local at
    if dot:IsShown() then at = dot elseif icon:IsShown() then at = icon end
    row._mkOver = (at ~= nil and at == icon) and icon or nil
    g:ClearAllPoints()
    b:ClearAllPoints()
    local h = row:GetHeight() or 0
    local w = (g:GetWidth() or 11) + 6
    if at == dot and M.Leads(row) then
      g:SetPoint("CENTER", dot, "CENTER", 0, 0)
      b:SetPoint("LEFT", row, "LEFT", 0, 0)
      b:SetPoint("RIGHT", dot, "RIGHT", 4, 0)
      b:SetHeight(h)
    elseif at then
      g:SetPoint("CENTER", at, "CENTER", 0, 0)
      b:SetPoint("CENTER", at, "CENTER", 0, 0)
      b:SetSize(w, h)
    else
      b:SetPoint("LEFT", row, "LEFT", T.Metrics.inset - 3, 0)
      b:SetSize(w, h)
      g:SetPoint("CENTER", b, "CENTER", 0, 0)
    end
  end

  -- Made with the row: the arrow, on a button of its own over the row.
  function M.Build(row)
    -- The mail under the pointer at the press, on the row and on each part
    -- that takes its clicks (M.Down; shared scripts, nothing per press).
    row:HookScript("OnMouseDown", M.Down)
    if row.IconHit then row.IconHit:HookScript("OnMouseDown", M.PartDown) end
    if row.Delete then row.Delete:HookScript("OnMouseDown", M.PartDown) end
    local T = Th()
    if not (T.Glyph and T.GLYPHS and T.GLYPHS["expiry-back"]) then return end
    local b = CreateFrame("Button", nil, row)
    b:SetFrameLevel(row:GetFrameLevel() + 3)
    -- Its right-click is the row's (M.ReturnClick).
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local g = T.Glyph(b, "expiry-back", M.SIZE, "ARTWORK")
    if not g then return end
    b.Glyph = g
    b:Hide()
    b:SetScript("OnEnter", M.ReturnEnter)
    b:SetScript("OnLeave", M.ReturnLeave)
    b:SetScript("OnClick", ns.Guard(M.ReturnClick))
    b:SetScript("OnMouseDown", M.PartDown)
    b.__pbTipRow = row
    row.Return = b
  end

  -- A press on the row, or on its icon, x or arrow: the mail the row shows
  -- now (its fingerprint, as the service follows a mail) and whether the
  -- marks show, kept for the click that ends it (M.Pressed), as a tile's
  -- press keeps them (BagView's Alt.Down).
  -- (A read letter kept in Done has no fingerprint: its kept record names
  -- it, RV.KeptClick.)
  function M.Down(self)
    self._mkPress, self._mkPressOn = self.fingerprint or self.kept, M.goal == 1
  end

  function M.PartDown(self)
    local row = self:GetParent()
    row._mkPress, row._mkPressOn = row.fingerprint or row.kept, M.goal == 1
  end

  -- row -> whether it shows the mail it showed at the press that ends in
  -- this click, whether there was a press, and whether the marks showed at
  -- it; the press is used up either way. A row bound again between press
  -- and release (new mail arriving) shows another mail, and the marks'
  -- click then does nothing.
  function M.Pressed(row)
    local pressed, on = row._mkPress, row._mkPressOn
    row._mkPress, row._mkPressOn = nil, nil
    return pressed ~= nil and pressed == (row.fingerprint or row.kept), on ~= nil, on == true
  end

  -- The house tooltip: the title, what the click does, and how to keep the
  -- marks on.
  function M.ReturnEnter(self)
    local row = self:GetParent()
    local T = Th()
    M.Check()
    self.hover = true
    T.StyleMailRow(row, row._rowIndex, true)
    T.SetColor(self.Glyph, "textPrimary", T.ROW)
    M.Light(row)
    local index = LiveIndex(row)
    if not index then return end
    local _, _, sender = GetInboxHeaderInfo(index)
    T.TipBegin(self)
    T.TipTitle(L()["BTN_RETURN"])
    T.TipLine(format(L()["MARKS_RETURN_TIP"], DisplaySender(sender) or L()["SENDER_UNKNOWN"]))
    if not M.latched then T.TipHint(L()["HINT_MARKS_KEEP"]) end
    GameTooltip:Show()
  end

  function M.ReturnLeave(self)
    local row = self:GetParent()
    local T = Th()
    self.hover = nil
    T.StyleMailRow(row, row._rowIndex, false)
    T.SetColor(self.Glyph, "textSecondary", T.ROW)
    M.Light(row)
    GameTooltip:Hide()
  end

  -- A right-click on the arrow is a right-click on its row (M.Click: the
  -- marks go and the row opens as with none).
  function M.ReturnClick(self, button)
    local row = self:GetParent()
    if button == "RightButton" then return ActivateRow(row, button) end
    if not M.Pressed(row) then return end
    return M.ReturnRow(row)
  end

  -- Return, only while the marks show, on the mail this row is bound to as
  -- the inbox now stands (RV.Acting), and only while the reading view
  -- would offer it there too: the arrow's click and the row's (M.Click).
  function M.ReturnRow(row)
    local panel = row.panel
    if not panel or M.goal ~= 1 then return end
    M.Check()
    if M.goal ~= 1 then return end
    -- Only once the marks are fully in: a click already on its way as
    -- Alt went down does nothing.
    if M.p < 1 or M.Calm() then return end
    if RV.Arranging(panel) or CT.IsRunning() then return end
    local index = RV.Acting(row)
    if not index then return end
    local _, _, _, _, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
    local holds = (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0
    if not RV.Offers(index, (tonumber(cod) or 0) > 0, holds, wasRead) then return end
    M.Used()
    M.actAt = GetTime()
    GameTooltip:Hide()
    RV.ReturnOne(panel, index, row.fingerprint, Mail().Stamp(), Mail().FirstItem(index))
  end

  -- row, button, index (RV.Acting's) -> true where the marks own a click
  -- on the row or its icon (ActivateRow): while they show, held or kept on.
  -- A click does what the row's mark shows (his f89 F02 pick): it returns
  -- what wears the arrow (the arrow's own return) and deletes finished
  -- mail (the x's own delete, DeleteOneMail, with M.Calm); a row that can
  -- do neither does nothing but say why (M.Why), and "Left-click opens a mail" does not swap
  -- them. A right-click puts the marks away (M.Drop) and is then the row's
  -- own (false: ActivateRow goes on as with no marks), on every kind of
  -- row, with or without Shift or Ctrl; it never returns or deletes. Shift-
  -- and Ctrl-click on mail not finished go on to select while kept on;
  -- held, nothing. A click with Alt held uses the marks, so its press is
  -- no tap. While the marks are still coming in (M.p under 1, the first
  -- 150 ms) a click does nothing at all, on either button: it neither acts
  -- nor collects nor opens. A press made with the marks showing and
  -- released without them (Alt let go first), or the other way round (Alt
  -- pressed during the click), is neither the marks' click nor the row's
  -- own: nothing, as on a tile (BagView's Alt.Owns). Every click, the
  -- right one too, acts only on the mail that was under the pointer at
  -- the press.
  function M.Click(row, button, index)
    local same, pressed, pressOn = M.Pressed(row)
    M.Check()
    local live = M.goal == 1
    if pressed and pressOn ~= live then return true end
    if not live then return false end
    M.Used()
    if M.p < 1 then return true end
    if button == "RightButton" then
      if not same then return true end
      M.Drop()
      return false
    end
    if IsShiftKeyDown() or IsControlKeyDown() then
      return M.held or button ~= "LeftButton" or row.mailDone == true
    end
    -- Only on the mail pressed: a row bound again under the pointer
    -- between press and release does nothing.
    if not same then return true end
    if button == "LeftButton" then
      if row.mailDone then
        if not M.Calm() then
          M.actAt = GetTime()
          DeleteOneMail(row.panel, index, row.fingerprint)
        end
      elseif row._mkKind == "back" then
        M.ReturnRow(row)
      else
        M.Why(row, index)
      end
    end
    return true
  end

  -- A right-click with the marks showing: they go, at once and without a
  -- fade's worth of clicks, as Alt let go would take them, and stay away.
  -- Kept on, the mode ends; held, Alt still down brings nothing back until
  -- it is let go and pressed again (M.chord, the rule a Ctrl+Alt press
  -- already keeps; M.drop carries it over the list going away, as the
  -- reading view the click opens takes it away, and is read once the list
  -- is back, M.Sync).
  function M.Drop()
    local alt = M.AltDown(false)
    M.held, M.latched = false, false
    M.downAt, M.tapAt, M.ended, M.used = nil, nil, false, false
    M.chord = alt
    M.drop = alt or nil
    M.Aim(false)
  end

  -- Whether a mark's return or delete was sent under CALM ago: a further
  -- one does nothing yet (one time kept and compared; no timer).
  function M.Calm()
    local at = M.actAt
    return at ~= nil and GetTime() - at < M.CALM
  end

  -- row -> what its click does while the marks show: "back" (a click
  -- returns it) or "gone" (finished mail: a click deletes it); nil
  -- where it does neither, or the marks are off.
  function M.Act(row)
    if M.goal ~= 1 or not (row.mailIndex and row.fingerprint) then return nil end
    if row.mailDone then return "gone" end
    if row._mkKind == "back" then return "back" end
    return nil
  end

  -- The row's light, as the pointer and the marks stand: on the row under
  -- the pointer (row._hovered, StyleMailRow's) while its click acts, else
  -- off. At most one row is lit (M.lit). One texture per row over its
  -- stripe (on the stripe's own bounds, which a look's paper moves) and
  -- under its words, made the first time the row is lit and kept (f82 H02
  -- "neutral"), with no gradient and no edge at either end:
  -- - a row a click returns: the accent's mark tone, evenly at WASH (on a
  --   ground a look laid under its rows, the accent as its ink, as the
  --   selection's bar takes it); the arrow in the row's primary ink, as
  --   pointed at;
  -- - finished mail, which a click deletes: no colour of its
  --   own. The row's own hover wash laid a second time, through the row's
  --   own paint (Theme.StyleMailRow handed this texture as the stripe, on
  --   a table made with it, M.Wash), so it is whatever the look's pointed
  --   row is: one step lighter on a dark ground, one darker on Postbox
  --   Light, one brighter on the Blizzard style's paper. Only its x is
  --   red, drawn whole (M.XInk) and keyed in black on a dark ground (M.KeyX).
  function M.Light(row)
    local act = row._hovered and M.Act(row) or nil
    local lit = M.lit
    if lit and (lit ~= row or not act) then M.Unlight(lit) end
    if not act then return end
    local ground = row._bg
    if not ground then return end
    local T = Th()
    local tex = row._mkLit
    if not tex then
      tex = row:CreateTexture(nil, "BACKGROUND", nil, 2)
      tex:SetAllPoints(ground)
      row._mkLit = tex
      row._mkWash = { _bg = tex }
    end
    if act == "back" then
      local r, g, b = T.GetAccentTone("mark")
      local rows = T._rowInks
      local ink = rows and rows.Ink("accent")
      if ink then r, g, b = ink[1], ink[2], ink[3] end
      tex:SetColorTexture(r, g, b, M.WASH)
    else
      M.Wash(T, row)
    end
    tex:SetAlpha(M.p)
    tex:Show()
    M.lit = row
    if act == "back" then
      if row.Return then T.SetColor(row.Return.Glyph, "textPrimary", T.ROW) end
    elseif row.Delete then
      local x = row.Delete
      local xr, xg, xb = M.XInk(T, row)
      local glyph = x.Glyph
      if type(glyph.SetTextColor) == "function" then
        T.SetTextRGB(glyph, xr, xg, xb, 1)
      else
        glyph:SetVertexColor(xr, xg, xb, 1)
      end
      -- Whole, not at the finished row's own alpha.
      if x.SetIgnoreParentAlpha then x:SetIgnoreParentAlpha(true) end
      M.KeyX(T, row, true)
    end
  end

  -- The pointed row's wash laid on `row`'s light: the row's paint handed
  -- the light as its stripe, hovered, with what a look's paper keeps on the
  -- row (Skin_Blizzard's paint and whether the paper is on) carried over,
  -- so the look paints it as it paints the row under the pointer. The
  -- table is the row's, made with its light; nothing is made here.
  function M.Wash(T, row)
    local wash = row._mkWash
    wash.__pbRowPaint, wash.__pbPaperOn = row.__pbRowPaint, row.__pbPaperOn
    T.StyleMailRow(wash, row._rowIndex, true)
  end

  -- The lit x keyed in black where the row's ink is light on a dark
  -- ground, as the arrow's art is keylined there (M.Art): the x's atlas
  -- drawn again in black under it, a pixel down and to the right (made the
  -- first time, on the x's own button, so it is whole with it), or, where
  -- the x is the font's glyph, the glyph's shadow black at a pixel. On a
  -- light ground (a paper look, Postbox Light) it is drawn clean, as the
  -- arrow's clean twin is. `on` false: the key put away and the glyph's
  -- own shadow back.
  function M.KeyX(T, row, on)
    local x = row.Delete
    local glyph = x and x.Glyph
    if not glyph then return end
    local keyed = on and not T.InkOnLight("textSecondary", T.ROW)
    if not row._deleteTexture then
      if keyed then
        if not row._mkShadow then
          row._mkSx, row._mkSy = glyph:GetShadowOffset()
          row._mkSr, row._mkSg, row._mkSb, row._mkSa = glyph:GetShadowColor()
          row._mkShadow = true
        end
        local o = T.OnePixel(x)
        glyph:SetShadowColor(0, 0, 0, 1)
        glyph:SetShadowOffset(o, -o)
      elseif row._mkShadow then
        row._mkShadow = nil
        glyph:SetShadowColor(row._mkSr or 0, row._mkSg or 0, row._mkSb or 0, row._mkSa or 0)
        glyph:SetShadowOffset(row._mkSx or 0, row._mkSy or 0)
      end
      return
    end
    local key = row._mkXKey
    if not keyed then
      if key then key:Hide() end
      return
    end
    if not key then
      local atlas = ProbeAtlas(DELETE_ATLASES)
      if not atlas then return end
      key = x:CreateTexture(nil, "ARTWORK", nil, -1)
      key:SetAtlas(atlas, false)
      key:SetVertexColor(0, 0, 0, 1)
      row._mkXKey = key
    end
    local o = T.OnePixel(x)
    if row._mkXO ~= o then
      row._mkXO = o
      key:ClearAllPoints()
      key:SetPoint("TOPLEFT", glyph, "TOPLEFT", o, -o)
      key:SetPoint("BOTTOMRIGHT", glyph, "BOTTOMRIGHT", o, -o)
    end
    key:Show()
  end

  -- Whether the client lays a gradient with colour objects: probed once on
  -- `tex`, and the two objects the marks line's glow reuses made then.
  function M.Grads(tex)
    if M.c1 == nil then
      M.c1 = false
      if type(CreateColor) == "function" and type(tex.SetGradient) == "function" then
        local c1, c2 = CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0)
        if pcall(tex.SetGradient, tex, "HORIZONTAL", c1, c2) then M.c1, M.c2 = c1, c2 end
      end
    end
    return M.c1 and true or false
  end

  -- The lit x's ink: the row's negative; on a look's light paper (Theme's
  -- row inks, the Blizzard style's Light parchment), moved toward black
  -- until X_NEED on that paper as a finished row shows it lit: its darker
  -- grain (rows.ground) under the pointer's wash twice (the row's own and
  -- the light's, M.Wash), at the row's own alpha, over black. Worked out
  -- again only when the inks or the row's alpha moved.
  function M.XInk(T, row)
    local r, g, b = T.Ink("negative", T.ROW)
    local rows = T._rowInks
    if not (rows and rows.light and type(rows.ground) == "number" and T.Legible) then return r, g, b end
    local alpha = row:GetAlpha() or 1
    if M.xGen ~= rows.gen or M.xA ~= alpha or M.xR ~= r or M.xG ~= g or M.xB ~= b then
      local v = 1.055 * rows.ground ^ (1 / 2.4) - 0.055
      local wash = T.Colors.stripeHover
      local k = wash and wash[4] or 0
      v = v * (1 - k) + k
      v = (v * (1 - k) + k) * alpha
      M.xGen, M.xA, M.xR, M.xG, M.xB = rows.gen, alpha, r, g, b
      M.xr, M.xg, M.xb = T.Legible(r, g, b, v, v, v, M.X_NEED, false)
    end
    return M.xr, M.xg, M.xb
  end

  -- The light off, and the mark back in its own ink.
  function M.Unlight(row)
    if M.lit == row then M.lit = nil end
    local tex = row._mkLit
    if not tex then return end
    tex:Hide()
    local T = Th()
    local b = row.Return
    if b and row._mkKind == "back" then T.SetColor(b.Glyph, b.hover and "textPrimary" or "textSecondary", T.ROW) end
    local x = row.Delete
    if x then
      if x.SetIgnoreParentAlpha then x:SetIgnoreParentAlpha(false) end
      if row.mailDone then T.SetColor(x.Glyph, "textSecondary", T.ROW) end
      M.KeyX(T, row, false)
    end
  end

  -- The marks came or went: the row under the pointer, lit or not, and
  -- its tooltip built again (Theme.TipFollow), so both say its click as
  -- it now is.
  function M.Relight()
    local panel = M.panel
    if panel and panel.MailListChild then Th().TipFollow(panel.MailListChild) end
    -- A tile's tooltip in the one bag, the same (BagView 7).
    local BV = ns.BagView
    if BV and BV.child then Th().TipFollow(BV.child) end
    if M.lit then M.Light(M.lit) end
  end

  -- The row tooltip's last line while the marks show: the one click the
  -- row has (HINT_MARKS_RETURN, HINT_MARKS_DELETE), or why it has none --
  -- the faded x's words (RV.FadedReason), or, for an unread letter with
  -- nothing in it, which wears no mark, MARKS_NONE_UNREAD.
  function M.Hint(row, index)
    local T = Th()
    if row.mailDone then return T.TipHint(RawKey("HINT_MARKS_DELETE")) end
    local kind = row._mkKind
    if kind == "back" then return T.TipHint(RawKey("HINT_MARKS_RETURN")) end
    if kind == "faded" then return T.TipHint(RawKey(RV.FadedReason(row.tipKind))) end
    local _, _, _, _, money, _, _, itemCount, wasRead = GetInboxHeaderInfo(index)
    if not wasRead and (tonumber(money) or 0) == 0 and (tonumber(itemCount) or 0) == 0 then
      T.TipHint(RawKey("MARKS_NONE_UNREAD"))
    end
  end

  -- The faded x's tooltip: Delete in gray, and why not (M.FadedLines).
  function M.FadedEnter(self, row)
    local T = Th()
    T.StyleMailRow(row, row._rowIndex, true)
    M.Light(row)
    T.TipBegin(self)
    M.FadedLines(T, row)
    GameTooltip:Show()
  end

  -- The faded x's two lines: Delete in the third gray, then the reason.
  function M.FadedLines(T, row)
    local r, g, b = T.Ink("textDisabled")
    T.TipTitle(DeleteLabel(), r, g, b)
    T.TipLine(L()[RV.FadedReason(row.tipKind)])
  end

  -- A left click on a row that can be neither returned nor deleted, with
  -- the marks showing (M.Click): the row's tooltip is built again as the
  -- short one, the reason alone, where the click was made -- the faded x's
  -- own two lines (M.FadedLines), or, on an unread letter with nothing in
  -- it, its line (MARKS_NONE_UNREAD). Owned by the frame under the pointer
  -- (the row, or its icon), placed as the row's tooltip is, so it goes when
  -- the pointer leaves and the row's own comes back at the next enter. Not
  -- in the calm after a mark's return or delete (M.Calm) or while a run
  -- goes: those clicks do nothing on purpose and say nothing. One tooltip
  -- built per click; nothing kept, no timer.
  function M.Why(row, index)
    if M.Calm() or CT.IsRunning() then return end
    local T = Th()
    local owner = RV.ptr
    if not (owner and owner.__pbTipRow == row) then owner = row end
    if row._mkKind == "faded" then
      T.TipRow(owner)
      M.FadedLines(T, row)
    else
      local _, _, _, _, money, _, _, itemCount, wasRead = GetInboxHeaderInfo(index)
      if wasRead or (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0 then return end
      local said = RawKey("MARKS_NONE_UNREAD")
      if not said then return end
      T.TipRow(owner)
      T.TipTitle(said)
    end
    T.TipRowShow(owner)
  end

  -- The marks chip in the title bar, a unit after the cog key, while the
  -- marks show (f63 A01 "both"): the Return arrow and the x, no word, so it
  -- is one width in every language. Held, in the title bar's rest grey
  -- (the cog key's); kept on by a double-tap, lit in the accent, and a line
  -- in the accent runs along the list's top (M.Line). Both go the moment
  -- the marks do, and come in with them (M.PaintAll). Made the first time
  -- the marks show; painted only when its state moves.
  function M.Key(on)
    local key = M.key
    local state = (on and M.watching) and (M.latched and "lit" or "held") or nil
    M.Line(state == "lit")
    if not state then
      if key and key:IsShown() then
        key:Hide()
        key.state = nil
      end
      return
    end
    if not key then
      key = M.MakeKey()
      if not key then return end
    end
    if key.state == state and key:IsShown() then return end
    if not key:IsShown() then
      key:SetAlpha(M.p)
      key:Show()
    end
    key.state = state
    M.PaintKey(key)
    -- A tooltip up on it says the click as it now is.
    if GameTooltip:IsOwned(key) then M.KeyEnter(key) end
  end

  function M.MakeKey()
    local UI, AR = ns.MailboxUI, ns.Arrange
    local frame = UI and UI._frame
    if not (frame and AR and AR.BuildLitKey and AR.PaintChip) then return nil end
    local after = frame.ArrangeButton or frame.OptionsButton
    if not after then return nil end
    local T = Th()
    local key = AR.BuildLitKey(frame, "")
    key:SetPoint("LEFT", after, "RIGHT", 1, 0)
    key:SetWidth(M.CHIP_W)
    key:RegisterForClicks("LeftButtonUp")
    key:SetScript("OnEnter", M.KeyEnter)
    key:SetScript("OnLeave", M.KeyLeave)
    key:SetScript("OnClick", ns.Guard(M.KeyClick))
    -- The row's two marks: the arrow (its art for the ground, M.PaintKey)
    -- and the x's own art.
    local arrow = T.Glyph and T.Glyph(key, "expiry-back", M.SIZE, "ARTWORK")
    local atlas = ProbeAtlas(DELETE_ATLASES)
    local x
    if atlas then
      x = key:CreateTexture(nil, "ARTWORK")
      x:SetAtlas(atlas, false)
      x:SetSize(M.CHIP_XS, M.CHIP_XS)
    else
      x = T.CreateText(key, "value", "ARTWORK")
      x:SetText(DELETE_GLYPH)
    end
    x:SetPoint("CENTER", key, "LEFT", M.CHIP_X, 0)
    key.Glyphs = { x }
    if arrow then
      arrow:SetPoint("CENTER", key, "LEFT", M.CHIP_ARROW, 0)
      key.Glyphs[2] = arrow
      key.Arrow = arrow
    end
    key:Hide()
    M.key = key
    return key
  end

  -- The chip as its state and the pointer stand; the arrow keylined on a
  -- dark palette, its clean twin on a light one (as M.Art chooses on rows).
  function M.PaintKey(key)
    local T = Th()
    local AR = ns.Arrange
    local arrow = key.Arrow
    if arrow then
      local light = AR.Light()
      if arrow.__pbMk ~= light then
        local name = light and "expiry-back-clean" or "expiry-back"
        local G = T.GLYPHS and T.GLYPHS[name]
        if G and T.SetGlyphArt then
          arrow.__pbMk = light
          T.SetGlyphArt(arrow, name)
          local k = M.SIZE / (G.h - 2 * (G.pad or 0))
          arrow:SetSize(G.w * k, G.h * k)
        end
      end
    end
    AR.PaintChip(key, key.state == "lit", key.hover)
  end

  -- The list's line, kept on: the accent's mark tone along the list's top
  -- inside its edge (inside the rim, where a look sinks the list under
  -- one), over the rows, a glow inside it fading to nothing; where the one
  -- bag stands in the list's place (BagView 7), the same line and glow on
  -- all four of its edges, so the bag reads as framed and the list's top
  -- matches it as the two swap. On a frame of its own that takes no
  -- pointer, so the list, its rows and every click stay as they were.
  -- Made the first time it shows; painted each time.
  -- line, side ("TOP" | "BOTTOM" | "LEFT" | "RIGHT"): that edge's line and
  -- its glow, inward from it. The sides run between the top and the foot,
  -- so no two lines cross.
  function M.Edge(line, side)
    local rule = line:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(1, 1, 1, 1)
    local glow = line:CreateTexture(nil, "ARTWORK")
    glow:SetColorTexture(1, 1, 1, 1)
    local h, g = M.LINE_H, M.GLOW_H
    if side == "TOP" or side == "BOTTOM" then
      local s = side == "TOP" and -1 or 1
      rule:SetPoint(side .. "LEFT", line, side .. "LEFT", 0, 0)
      rule:SetPoint(side .. "RIGHT", line, side .. "RIGHT", 0, 0)
      rule:SetHeight(h)
      glow:SetPoint(side .. "LEFT", rule, side .. "LEFT", 0, s * h)
      glow:SetPoint(side .. "RIGHT", rule, side .. "RIGHT", 0, s * h)
      glow:SetHeight(g)
    else
      local s = side == "LEFT" and 1 or -1
      rule:SetPoint("TOP" .. side, line, "TOP" .. side, 0, -h)
      rule:SetPoint("BOTTOM" .. side, line, "BOTTOM" .. side, 0, h)
      rule:SetWidth(h)
      glow:SetPoint("TOP" .. side, rule, "TOP" .. side, s * h, 0)
      glow:SetPoint("BOTTOM" .. side, rule, "BOTTOM" .. side, s * h, 0)
      glow:SetWidth(g)
    end
    rule.__pbSide, glow.__pbSide = side, side
    return rule, glow
  end

  -- The edges, in the accent's mark tone: the line at LINE_A, the glow
  -- GLOW_A at the line fading to nothing inward (a gradient's first colour
  -- is the bottom's, VERTICAL, or the left's, HORIZONTAL).
  function M.PaintEdge(rule, glow, r, g, b)
    rule:SetColorTexture(r, g, b, M.LINE_A)
    local c1, c2 = M.c1, M.c2
    if not c1 then
      glow:SetColorTexture(r, g, b, M.GLOW_A / 2)
      return
    end
    glow:SetColorTexture(1, 1, 1, 1)
    local side = glow.__pbSide
    if side == "TOP" then
      glow:SetGradient("VERTICAL", c1, c2)
    elseif side == "BOTTOM" then
      glow:SetGradient("VERTICAL", c2, c1)
    elseif side == "LEFT" then
      glow:SetGradient("HORIZONTAL", c2, c1)
    else
      glow:SetGradient("HORIZONTAL", c1, c2)
    end
  end

  -- line, area, bag: the frame over `area`, inside its edge (or its rim);
  -- the foot and the sides only on the bag.
  function M.LineOn(line, area, bag)
    local inset = area.__pbBlizzBevel and M.RIM or 1
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", area, "TOPLEFT", inset, -inset)
    line:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", -inset, inset)
    local sides = line.Sides
    for i = 1, #sides do sides[i]:SetShown(bag) end
  end

  function M.Line(on)
    local panel = M.panel
    local line = panel and panel._mkLine
    if not on then
      if line and line:IsShown() then line:Hide() end
      return
    end
    local area = panel and panel.MailListArea
    if not area then return end
    -- Along the top of whichever shows: the list, or the one bag in its
    -- place (BagView 7), all round the bag, the line moved over as the two
    -- swap.
    local BV = ns.BagView
    local bag = BV and BV.Alt and BV.Alt.Shows(panel) and true or false
    if bag then area = BV.area end
    local T = Th()
    if line and line:GetParent() ~= area then
      line:SetParent(area)
      line:SetFrameLevel(area:GetFrameLevel() + M.LINE_LEVEL)
      M.LineOn(line, area, bag)
    end
    if not line then
      line = CreateFrame("Frame", nil, area)
      line:SetFrameLevel(area:GetFrameLevel() + M.LINE_LEVEL)
      local rule, glow = M.Edge(line, "TOP")
      line.Rule, line.Glow = rule, glow
      -- The foot and the sides, rule and glow each.
      local sides = {}
      sides[1], sides[2] = M.Edge(line, "BOTTOM")
      sides[3], sides[4] = M.Edge(line, "LEFT")
      sides[5], sides[6] = M.Edge(line, "RIGHT")
      line.Sides = sides
      M.LineOn(line, area, bag)
      line:Hide()
      panel._mkLine = line
      M.Grads(glow)
    end
    if line:IsShown() then return end
    local r, g, b = T.GetAccentTone("mark")
    local c1, c2 = M.c1, M.c2
    if c1 then
      c1:SetRGBA(r, g, b, 0)
      c2:SetRGBA(r, g, b, M.GLOW_A)
    end
    M.PaintEdge(line.Rule, line.Glow, r, g, b)
    local sides = line.Sides
    for i = 1, #sides, 2 do M.PaintEdge(sides[i], sides[i + 1], r, g, b) end
    line:SetAlpha(M.p)
    line:Show()
  end

  -- Its tooltip, the lit Alt key's: kept on, what it is, what a click and
  -- a right-click on the list now do (f72 B04), and that a click or Alt
  -- turns it off; held, what it is and how to keep it on.
  function M.KeyEnter(self)
    local T = Th()
    self.hover = true
    M.PaintKey(self)
    T.TipBegin(self, "ANCHOR_RIGHT")
    T.TipTitle(L()["MARKS_KEY_TITLE"])
    if self.state == "lit" then
      T.TipLine(L()["MARKS_KEY_TIP"])
      -- The one bag up, what a click on its tiles does (BagView 7).
      local BV = ns.BagView
      local bag = BV and BV.Alt and BV.Alt.Shows(M.panel)
      T.TipLine(L()[bag and "MARKS_KEY_KEPT_BAG" or "MARKS_KEY_KEPT_DOES"])
      T.TipHint(L()["MARKS_KEY_HINT"])
    else
      T.TipHint(L()["HINT_MARKS_KEEP"])
    end
    GameTooltip:Show()
  end

  function M.KeyLeave(self)
    self.hover = nil
    M.PaintKey(self)
    GameTooltip:Hide()
  end

  -- Kept on, a click ends it; held, Alt is down and a click does nothing.
  function M.KeyClick(self)
    if not M.latched then return end
    GameTooltip:Hide()
    self.hover = nil
    M.latched = false
    M.Aim(M.held)
  end

  -- The Options switch moved: the marks follow at once. Off, the event is
  -- let go and the marks, the chip and the line go with no fade, a kept-on
  -- mode ended (M.Sync); on, the watch starts again where the list is up.
  function CT.MarksChanged()
    local panel = M.panel
    if not panel then
      local UI = ns.MailboxUI
      local frame = UI and UI._frame
      panel = frame and frame.Tabs and frame.Tabs.collect
    end
    if panel then M.Sync(panel) end
    -- A row's tooltip up now says Alt's words, or none, as the switch is.
    M.Relight()
    -- Off, a one bag's question to return mail goes, unanswered (BagView 7).
    local BV = ns.BagView
    if not M.Wanted() and BV and BV.Alt then BV.Alt.Hide() end
  end
end

-------------------------------------------------------------
-- Mail rows :: the skip
--
-- A collect run refreshes the list after every take, and every refresh used
-- to bind every row on screen again, though a take changes one mail and,
-- when that mail goes, moves the ones after it. A row a run's refresh finds
-- showing the same mail, at the same place, with every fact it shows the
-- same, and nothing it stands on moved, is left as it is: what a bind would
-- draw there is what is drawn there already.
--
-- What a bind draws comes from two kinds of thing, and both are compared:
--   the row's own (RV.SkipSame, kept on the row as it is bound): the mail's
--     index and place, the row's size, whether it is finished; the
--     header's two icons, sender, subject, gold, C.O.D., item count and read
--     mark; its kind and C.O.D. flag; why it is stuck; the time left as the
--     row writes it (shown or not, warning or not, the words); the slot
--     scan's eight answers (stacks left, items, the icon's slot and count,
--     how many, the one kind's name and id, the quality its icon's border
--     wears); the art in the icon's slot; a
--     sold auction's item; the quality mark; the invoice's type, item,
--     price, deposit and cut, where the row writes any of it; on a mail
--     holding something whose time left warns, what the server does with
--     it at expiry; and the sender's class. Each is read as the
--     bind reads it, so whatever arrives later (an item's name, art or mark,
--     an invoice, a class) is a change like any other.
--   the list's (RV.SkipWorld, once a pass): the settings (MailboxUI's
--     settingsGen, moved by every write to the settings the rows read), the
--     look, its fonts, grounds, skin and the rows' inks, the Theme's row
--     measures, the row size, the list's width and scale, the columns'
--     widths, the room kept for the delete mark, the sender column, and the
--     marks' and coins' state.
-- Anything else that may change what a row shows asks for a refresh, or
-- makes one, or rebinds, and every one of those but a run's own moves
-- RV.SKIP.gen, the mark a row keeps from its last whole bind: such a row is
-- bound in full. A pass made any other way binds every row in full, and so
-- does a pass while the arrange mode is open, over Preview mail, with
-- Forever's first or last names (they read the whole list), or on two-line
-- rows writing the sender on their second line (its colour is baked into the
-- line). A row let go, or bound as anything but the inbox's mail, keeps no
-- mark. The lanes a list in columns publishes for the arrange mode
-- (RV.Place) are the list's, from the list's half alone: a row left as it
-- is leaves them to the next row placed, or to the last pass, which stood
-- on the same.
--
-- What a row left as it is still gets: its inbox mark (row._gen, which
-- every action checks), the hover's end, the selection, its alpha, the
-- delete mark and its idle tint, and the icon's hover area -- the parts of a
-- bind that the pointer, a click or the Alt marks can have changed since.
-------------------------------------------------------------

-- w, i, v -> whether slot i of a stamp held v already; it holds v after.
function RV.SkipPut(w, i, v)
  if w[i] == v then return true end
  w[i] = v
  if RV.SKIP.why then RV.Why(i) end
  return false
end

-- The list's half (above), once a pass: what every row of this pass stands
-- on, compared with the last pass's, and the mark moved where any of it
-- differs. -> true. One stamp and one copy of the columns per panel, made
-- once.
function RV.SkipWorld(panel, compact, height)
  local T = Th()
  local M = T.Metrics
  local UI = ns.MailboxUI
  local inks = T._rowInks
  local w = panel._skWorld
  if not w then
    w = {}
    panel._skWorld = w
  end
  local put = RV.SkipPut
  local same = put(w, 1, UI and UI.settingsGen)
  same = put(w, 2, T) and same
  same = put(w, 3, ns.Skin) and same
  same = put(w, 4, type(T.FontGeneration) == "function" and T.FontGeneration() or nil) and same
  same = put(w, 5, type(T.GroundGeneration) == "function" and T.GroundGeneration() or nil) and same
  same = put(w, 6, type(T.SkinGeneration) == "function" and T.SkinGeneration() or nil) and same
  same = put(w, 7, T.ROW) and same
  same = put(w, 8, inks) and same
  same = put(w, 9, inks and inks.gen) and same
  same = put(w, 10, inks and inks.mode) and same
  same = put(w, 11, M) and same
  same = put(w, 12, M.inset) and same
  same = put(w, 13, M.gap) and same
  same = put(w, 14, M.tightGap) and same
  same = put(w, 15, M.rowHeight) and same
  same = put(w, 16, compact) and same
  same = put(w, 17, height) and same
  same = put(w, 18, UsableWidth(panel.MailListChild, FALLBACK_PANEL_WIDTH - 2 * M.inset)) and same
  same = put(w, 19, panel._markReserve) and same
  same = put(w, 20, RV.SenderCol(panel, panel._cols)) and same
  same = put(w, 21, RV.markGen) and same
  same = put(w, 22, RV.FATE.n > 0) and same
  same = put(w, 23, RV.COIN.n > 0) and same
  same = put(w, 24, panel:GetEffectiveScale()) and same
  same = put(w, 25, panel._measureGen) and same
  same = put(w, 26, compact and RV.Layout() or RV.LargeLayout()) and same
  -- The columns' widths, each (a held record inside is not one).
  local cols, copy = panel._cols, panel._skCols
  if not copy then
    copy = {}
    panel._skCols = copy
  end
  for key, value in pairs(cols) do
    if type(value) ~= "table" and copy[key] ~= value then
      copy[key] = value
      same = false
      if RV.SKIP.why then RV.Why(27) end
    end
  end
  for key in pairs(copy) do
    if cols[key] == nil then
      copy[key] = nil
      same = false
      if RV.SKIP.why then RV.Why(27) end
    end
  end
  if not same then
    RV.SKIP.gen = RV.SKIP.gen + 1
    if RV.SKIP.why then RV.Why("world") end
  end
  return true
end

-- The row's half (above), in two steps. First what the bind has read
-- already -- the mail's place and size, its header, its kind and why it is
-- stuck; where any of it differs from what the row was bound from, it is
-- kept on the row and the answer is false (the bind reads the rest, and
-- RV.SkipKeep keeps it). Only where all of that is the same, the rest: the
-- slot scan, the icon's sources, the quality mark, the invoice, what the
-- server does with the mail at expiry, and the sender's class. Where any of
-- that differs it is kept on the row, for the bind to use rather than ask
-- again, and the answer is "read". `gen` is the mark the pass began at.
-- -> true where the row may be left as it is.
function RV.SkipSame(panel, row, index, position, compact, done, pkgIcon, letterIcon, sender, subject, money,
    cod, daysLeft, itemCount, wasRead, kind, hasCOD, stuck, gen, moved)
  local days = row._skDays
  if not (row._skGen == gen and gen == RV.SKIP.gen
      and (moved or (row._skIndex == index and row._skPos == position))
      and row._skCompact == compact and row._skDone == done and row._skPkg == pkgIcon
      and row._skLetter == letterIcon and row._skSender == sender and row._skSubject == subject
      and row._skMoney == money and row._skCod == cod and row._skItems == itemCount and row._skRead == wasRead
      and row._skKind == kind and row._skCOD == hasCOD and row._skStuck == stuck
      and (days == daysLeft or RV.SkipSameTime(days, daysLeft, hasCOD, compact))) then
    row._skGen = nil
    row._skIndex, row._skPos, row._skCompact, row._skDone = index, position, compact, done
    row._skPkg, row._skLetter, row._skSender, row._skSubject = pkgIcon, letterIcon, sender, subject
    row._skMoney, row._skCod, row._skItems, row._skRead = money, cod, itemCount, wasRead
    row._skKind, row._skCOD, row._skStuck, row._skDays = kind, hasCOD, stuck, daysLeft
    return false
  end
  -- The time left the row writes is the same (above): kept at the figure
  -- the client gives now.
  row._skDays = daysLeft
  local S = RV.LIVE
  local remaining, quantity, iconSlot, iconCount, stacks, heldName, heldID, quality = S.Attachments(index, itemCount)
  local sold = RV.SkipSold(panel, kind, itemCount, subject)
  local texture = RV.SkipTexture(index, iconSlot)
  local mark = (iconSlot and RV.MarkAny()) and S.Mark(index, iconSlot) or nil
  local invType, invName, invBid, invDep, invCon = RV.SkipInvoice(row, index)
  local fate = RV.SkipFate(index, daysLeft, hasCOD, (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0)
  -- The sender's class, asked as the row's paint asks it, against the class
  -- the row's sender wears (RV.PaintSender keeps it on the string).
  local class = false
  local CS = ns.ContactService
  if sender and not AUCTION_OUTCOME[kind] and CS and CS.ClassOf then class = CS.ClassOf(sender, nil) or false end
  if row._skLeft == remaining and row._skQty == quantity and row._skSlot == iconSlot
      and row._skCount == iconCount and row._skStacks == stacks and row._skHeldName == heldName
      and row._skHeldID == heldID and row._skQuality == quality and row._skSold == sold
      and row._skTexture == texture and row._skMark == mark and row._skInvType == invType and row._skInvName == invName and row._skInvBid == invBid
      and row._skInvDep == invDep and row._skInvCon == invCon and row._skFate == fate
      and row.Sender.__pbClass == class then
    return true
  end
  row._skLeft, row._skQty, row._skSlot, row._skCount = remaining, quantity, iconSlot, iconCount
  row._skStacks, row._skHeldName, row._skHeldID, row._skQuality = stacks, heldName, heldID, quality
  row._skSold, row._skTexture, row._skMark = sold, texture, mark
  row._skInvType, row._skInvName, row._skInvBid, row._skInvDep, row._skInvCon = invType, invName, invBid, invDep, invCon
  row._skFate = fate
  return "read"
end

-- was, now (the client's time left at the row's bind, and now), hasCOD,
-- compact -> whether the row writes the two alike: shown or not, in the
-- warning tone or not, and the same words (ExpiryState, Helpers.TimeLeft:
-- all a bind takes from it). Whether the client counts the figure down
-- between two looks is not known; where it does, a row is bound again only
-- when what it writes moves.
function RV.SkipSameTime(was, now, hasCOD, compact)
  if was == nil or now == nil then return false end
  local layout = compact and RV.Layout() or RV.LargeLayout()
  local show1, warn1 = ExpiryState(was, hasCOD, layout)
  local show2, warn2 = ExpiryState(now, hasCOD, layout)
  if show1 ~= show2 or warn1 ~= warn2 then return false end
  local H = Helpers()
  return H.TimeLeft(was) == H.TimeLeft(now)
end

-- The sold auction's item the icon shows, asked as the bind asks it (nil
-- where the bind asks nothing).
function RV.SkipSold(panel, kind, itemCount, subject)
  if kind == "sold" and (tonumber(itemCount) or 0) == 0 and RV.SoldShowsItem() then
    return RV.SoldIcon(subject, panel._bindGen)
  end
  return nil
end

-- The art in the slot the icon comes from (RV.LIVE.Attachments' iconSlot,
-- the first slot with art, the one Mail.GetMailIcon shows), or nil. With
-- the header's own icons and item count, it is all the mail's icon is made
-- from.
function RV.SkipTexture(index, iconSlot)
  if not iconSlot then return nil end
  local _, _, texture = GetInboxItem(index, iconSlot)
  return texture
end

-- row, index -> the invoice's type, item, price, deposit and cut, every
-- part of it a row writes; nothing for a row whose bind reads none of it.
-- A bind reads it for a won auction's price (MoneyText, on a mail with no
-- gold and no C.O.D.), for an auction mail's item (RV.PendingSubject: an
-- "auction" mail, or a subject the game never filled in) and on a two-line
-- row (its second line's figures). Which of those a row is comes from the
-- first step's answers, kept on the row and the same as now (RV.SkipSame).
function RV.SkipInvoice(row, index)
  if row._skCompact and ((tonumber(row._skMoney) or 0) > 0 or row._skCOD) and row._skKind ~= "auction"
      and row._skSubject ~= RETRIEVING_DATA then
    return nil
  end
  if type(GetInboxInvoiceInfo) ~= "function" then return nil end
  local invType, invName, _, invBid, _, invDep, invCon = GetInboxInvoiceInfo(index)
  return invType, invName, invBid, invDep, invCon
end

-- What the server does with the mail at expiry, where a bind reads it: a
-- mail still holding something whose time left warns (ExpiryState's own
-- test); false everywhere else. Whether it warns is compared with the time
-- left (RV.SkipSameTime), so a row that starts to warn is bound again.
function RV.SkipFate(index, daysLeft, hasCOD, holds)
  if not (holds and daysLeft and daysLeft < RV.ShortDays(hasCOD)) then return false end
  return RV.LIVE.Fate(index) or false
end

-- After a whole bind whose first step differed (RV.SkipSame): the rest it
-- read kept, and what it did not, read as RV.SkipSame reads it; then the
-- pass's mark, which lets the next pass leave the row as it is.
function RV.SkipKeep(row, index, remaining, quantity, iconSlot, iconCount, stacks, heldName, heldID, quality, sold,
    mark, fate, gen)
  row._skLeft, row._skQty, row._skSlot, row._skCount = remaining, quantity, iconSlot, iconCount
  row._skStacks, row._skHeldName, row._skHeldID, row._skQuality = stacks, heldName, heldID, quality
  row._skSold, row._skTexture, row._skMark = sold, RV.SkipTexture(index, iconSlot), mark
  row._skInvType, row._skInvName, row._skInvBid, row._skInvDep, row._skInvCon = RV.SkipInvoice(row, index)
  row._skFate = fate
  row._skGen = gen
end

-- A run's take that empties a mail takes it out of the list, and every mail
-- under it comes up one place: none of their rows is "the same mail at the
-- same place", though each shows what the row under it showed. So a run's
-- pass, before it binds the row at `slot` (the list's place `position`, the
-- mail at inbox `index`), looks at the row the pass before bound one place
-- lower, the next in the pool: where it was bound from the mail now due
-- here (its header the same) and this slot's own row was not, the two
-- change places in the pool, and the one that showed this mail is placed
-- and bound here. Its bind then compares all it shows as the skip does
-- (RV.SkipSame, `moved`); where nothing differs, only what goes by the
-- mail's index, the place and the inbox's mark is written (BindRow). The
-- row it changed places with goes down the pool the same way, so only the
-- row that comes into view at the foot is bound from scratch. The pool
-- stays in the list's order: panel._rows[k] is the k-th row shown. The
-- first row stays the first: the list's walk measures its columns with it
-- (its font strings and their memos are that row's, MeasureWith), and a
-- new first row each take would measure every width again on new strings.
-- So the first place's row is bound in full, and the rows follow from the
-- second place down.
-- Never the row the pointer rests on, or the one under its icon or its
-- delete mark (a row moved under a resting pointer would be another frame
-- under it): neither of the two that would change places may be it. The
-- rows away from the pointer follow as before; it held every row of the
-- list still while it rested anywhere on one. Nor while a fan or Alt's lit
-- row stands on one. -> the row for this slot.
function RV.Follow(panel, slot, row, index, position, skip)
  if RV.fanOpen or RV.Marks.lit then return row end
  local rows = panel._rows
  local nxt = rows[slot + 1]
  if not (nxt and nxt._skGen == skip and nxt._skPos == position + 1) then
    if nxt and RV.SKIP.why then RV.Why(nxt._skGen ~= skip and "fnext" or "fpos") end
    return row
  end
  local ptr = RV.ptr
  if ptr then
    local up = ptr.GetParent and ptr:GetParent()
    if ptr == row or ptr == nxt or up == row or up == nxt then
      if RV.SKIP.why then RV.Why("fptr") end
      return row
    end
  end
  local _, _, sender, subject, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  if row._skGen == skip and row._skPos == position and row._skSender == sender and row._skSubject == subject
      and row._skMoney == money and row._skCod == cod and row._skItems == itemCount and row._skRead == wasRead then
    return row
  end
  if not (nxt._skSender == sender and nxt._skSubject == subject and nxt._skMoney == money and nxt._skCod == cod
      and nxt._skItems == itemCount and nxt._skRead == wasRead) then
    if RV.SKIP.why then RV.Why("fother") end
    return row
  end
  rows[slot], rows[slot + 1] = nxt, row
  nxt._skMoved = true
  return nxt
end

-------------------------------------------------------------
-- Mail rows :: the bind
--
-- `position` is the row's DISPLAYED position, not its inbox index. The list is
-- filtered by view mode, so striping by inbox index shows three identically
-- shaded rows in a row in the read view.
--
-- `done` is the verdict the list walk already reached for this mail. It is
-- passed in rather than recomputed: Mail().IsReadPersistent scans all sixteen
-- attachment slots, and the walk that filtered the list has just paid for it.
-- Everything that follows from "this mail is finished" -- the delete control,
-- the click mapping, the tooltip's gesture hint -- reads THIS and never the
-- view, which is the whole of what makes the all view work.
-------------------------------------------------------------

local function BindRow(panel, row, index, position, compact, done, skip, shade)
  local T = Th()
  -- The place whose stripe and paper the row wears: its own, or under Done
  -- mail on the floor the place it stands nearest (UpdateVisibleRows).
  shade = shade or position
  local M = T.Metrics
  -- Where the mail's facts are read from: the inbox, or while the arrange
  -- mode previews sample mail, the sample set (RV.SAMPLE) -- the same
  -- questions, so both are drawn by everything below alike. A negative
  -- index is a row remembered past the list (RV.REM); one past RV.KEPT0 a
  -- read letter Mail Memory keeps in Done (RV.KEPT).
  local S = (index < 0 and RV.REM) or (index > RV.KEPT0 and RV.KEPT) or (panel._preview and RV.SAMPLE) or RV.LIVE

  local pkgIcon, letterIcon, sender, subject, money, cod, daysLeft, itemCount, wasRead = S.Header(index)
  local kind, hasCOD = S.Classify(index)
  local moneyValue = tonumber(money) or 0
  local codValue = tonumber(cod) or 0
  -- A finished mail is the only thing there is to delete from here, and it
  -- carries the control in every view that lists it.
  local showDelete = (done == true)
  -- Free when nothing has been refused this visit -- the domain answers from
  -- an empty registry without touching the inbox.
  local stuckReason = S.Stuck(index)

  -- A run's refresh (`skip`, the mark its pass began at): an inbox mail's
  -- row showing what it would be bound to show is left as it is, but for
  -- what the pointer, a click or the Alt marks may have changed on it since
  -- (RV.SKIP). `known`: the slot scan, the sold item and the quality mark
  -- read there already, kept on the row.
  local keyed = skip ~= nil and S == RV.LIVE
  local known = false
  if keyed then
    local moved = row._skMoved
    row._skMoved = nil
    -- For the frame probe: whether the row's mark was this pass's.
    local stale = row._skGen ~= skip
    local same = RV.SkipSame(panel, row, index, position, compact, showDelete, pkgIcon, letterIcon, sender,
      subject, money, cod, daysLeft, itemCount, wasRead, kind, hasCOD, stuckReason, skip, moved)
    -- Counted on the collect run being recorded (Postbox.lua, 5b): rows left
    -- as they were, and rows that followed their mail.
    local pr = ns.Perf
    pr = pr and pr.run
    if pr then
      if same == true then pr.skipped = pr.skipped + 1 end
      if moved then pr.followed = pr.followed + 1 end
      if same ~= true and RV.SKIP.why then RV.Why(stale and "stale" or (same == "read" and "read" or "head")) end
    end
    if same == true then
      -- A row that followed its mail here (RV.Follow): what goes by the
      -- mail's index and by the place, as a whole bind writes it.
      if moved then
        row.mailIndex = index
        row._skIndex, row._skPos = index, position
      end
      row._gen = panel._bindGen
      T.StyleMailRow(row, shade, false)
      if (moved or row._skShade ~= shade) and T.RowGround then T.RowGround(row, shade, ROW_GAP) end
      row._skShade = shade
      PaintRowSelection(panel, row)
      row:SetAlpha(showDelete and (T.DoneRowA or 0.6) or 1)
      row.Delete:SetShown(showDelete)
      if showDelete then T.SetColor(row.Delete.Glyph, "textSecondary", T.ROW) end
      row.IconHit:SetShown(row.Icon:IsShown())
      row:Show()
      return
    end
    known = (same == "read")
    -- Moved, and bound in full here: its place and index kept as they now are.
    if moved then row._skIndex, row._skPos = index, position end
  else
    row._skGen, row._skMoved = nil, nil
  end

  -- A sample names no mail: nothing can act on it or ask the inbox about it.
  row.mailIndex = (S == RV.LIVE) and index or nil
  -- What its icon's hover and its fan show instead: the sample's own items,
  -- read from the sample (RV.SampleFan), never from the inbox.
  row.fanSource = (S == RV.SAMPLE) and RV.SampleFan or nil
  row.mail = (S == RV.SAMPLE) and S.Mail(index) or nil
  -- A remembered row's own record, which its tooltip reads (RV.RemTip),
  -- and a kept letter's (RV.KeptTip, its click RV.KeptClick).
  row.rem = (S == RV.REM) and S.Mail(index) or nil
  row.kept = (S == RV.KEPT) and S.Mail(index) or nil
  row.mailDone = showDelete
  -- The inbox's mark the list this row comes from was built at (RV.Acting).
  row._gen = panel._bindGen
  -- The arrangement this row follows: the one-line rows', or the two-line
  -- rows' own (RV.LargeLayout).
  local layout = compact and RV.Layout() or RV.LargeLayout()
  -- Written from the header just read, so identity costs no extra API call. Read
  -- back by LiveIndex before anything acts on -- or describes -- this row's
  -- index; see the comment there for the window it closes.
  row.fingerprint = (S == RV.LIVE) and FingerprintOf(sender, subject, cod) or nil
  -- StyleMailRow writes _rowIndex / _hovered, which the hover handlers repaint
  -- from. `position` is the DISPLAYED position, never the inbox index.
  T.StyleMailRow(row, shade, false)
  row._skShade = shade
  -- The ground the look lays under its rows, where it has one.
  if T.RowGround then T.RowGround(row, shade, ROW_GAP) end
  PaintRowSelection(panel, row)
  -- A finished mail is kept, not waiting: it sits back under the divider.
  row:SetAlpha(showDelete and (T.DoneRowA or 0.6) or 1)

  -- The read mark, or on a stuck mail the warning triangle in its place
  -- (RV.PaintDot; RV.Place shows the triangle).
  RV.PaintDot(row.Indicator, wasRead, stuckReason ~= nil, T.ROW)
  -- A sold auction's gold: the item that sold, where it can be told
  -- (RV.SoldIcon); with the coin chosen (RV.SoldShowsItem), the mail's own
  -- icon, and a sample (whose own is the item's) the coin.
  local icon, sold
  if known then
    -- Asked already, as below (RV.SkipSold).
    sold = row._skSold
  elseif kind == "sold" and (tonumber(itemCount) or 0) == 0 then
    if not RV.SoldShowsItem() then
      if S ~= RV.LIVE then icon = "Interface\\Icons\\INV_Misc_Coin_01" end
    elseif S == RV.LIVE then
      sold = RV.SoldIcon(subject, panel._bindGen)
    end
  end
  row.Icon:SetTexture(icon or sold or S.Icon(index))
  row.Delete:SetShown(showDelete)
  -- Back to the idle tint, for the same reason StyleMailRow above re-asserts the
  -- unhovered row: this row is being bound to a different mail, so whatever
  -- hover state the last one left on it is not this one's.
  if showDelete then T.SetColor(row.Delete.Glyph, "textSecondary", T.ROW) end

  -- The tooltip's reason line reads it.
  row.stuckReason = stuckReason

  -- The attachments left, their total count, the slot the row's icon came
  -- from, that item's count and how many items the mail holds, for the
  -- icon's corner (RV.PaintCount) and its tooltip (RV.LIVE.Attachments).
  local remaining, quantity, iconSlot, iconCount, stacks, heldName, heldID, iconQuality
  if known then
    remaining, quantity, iconSlot, iconCount = row._skLeft, row._skQty, row._skSlot, row._skCount
    stacks, heldName, heldID, iconQuality = row._skStacks, row._skHeldName, row._skHeldID, row._skQuality
  else
    remaining, quantity, iconSlot, iconCount, stacks, heldName, heldID, iconQuality = S.Attachments(index, itemCount)
  end
  iconCount, stacks = iconCount or 0, stacks or 0
  row.iconSlot = iconSlot
  row.iconItems = stacks
  -- What the row's tooltip (RV.RowTip) needs from the bind: numbers and
  -- flags, never a string -- the tooltip is built on hover, not on a bind.
  row.tipQuantity, row.tipKind = quantity, kind

  -- What the trailing controls take out of the row, stacking inwards from its
  -- right edge: the inset and its marks (RV.MarkRoom) -- but on a one-line
  -- row in columns the inset and what the list keeps for the delete mark
  -- on every row (RV.MarkReserve, once per pass), the mark itself drawing
  -- over the end of the last column's box, and its own text stopping short
  -- of it (markEnd).
  local markRoom = RV.MarkRoom(compact, showDelete)
  local trailing = M.inset + (compact and panel._markReserve or markRoom)
  local cols = panel._cols

  -- A partially collected auction stack must not keep advertising the quantity
  -- it arrived with, so a parenthesised count is rewritten to what is left.
  -- Only a TRAILING count: that is where the auction house writes it, and a
  -- player-written subject may contain parenthesised numbers of its own.
  -- An auction subject is shown as the item's name alone: the sender column
  -- already says "Auction House" and the category says what kind of mail it
  -- is, so "Auction won:" was the same fact a third time, and the part that
  -- pushed the item's name off the end of the row.
  -- A single stack whose count the icon writes: the subject does not say
  -- it again ("Light's Potential", the icon's 19). A hidden icon, or a
  -- count it shortens, and the subject keeps it. Made once per subject and
  -- count (RV.ShownSubject), so a bind makes no string.
  -- An auction mail holding one kind of item its subject does not name
  -- says the item it holds, as its own subject would (RV.HeldSubject); the
  -- tooltip's title keeps the subject, and its Holds line names the item.
  -- The auction house's mail whose subject never arrived says the item in
  -- the placeholder's place (RV.PendingSubject), and so does its tooltip.
  local shownFrom = subject or ""
  if kind == "auction" then
    shownFrom = RV.PendingSubject(index, subject, heldName, heldID, quantity) or shownFrom
  elseif AUCTION_OUTCOME[kind] then
    if heldName then
      shownFrom = RV.HeldSubject(subject, kind, heldName, heldID, quantity) or shownFrom
    elseif subject == RETRIEVING_DATA and S == RV.LIVE and Mail().SubjectPending(sender, subject) then
      -- Settled by its invoice, its subject still the placeholder.
      shownFrom = RV.PendingSubject(index, subject, nil, nil, quantity) or shownFrom
    end
  end
  local displaySubject = RV.ShownSubject(shownFrom, quantity,
    quantity > 0 and stacks == 1 and RV.SaysCount(iconCount, layout))
  -- The crafting quality mark, as the item's own link draws it: on the
  -- icon's corner, before or after the name, or both.
  local mark
  if known then
    mark = row._skMark
  else
    mark = (iconSlot and RV.MarkAny()) and S.Mark(index, iconSlot) or nil
  end
  if mark and RV.MarkOnName() then displaySubject = RV.WithMark(displaySubject, mark) end
  RV.PaintQuality(row, mark, layout)
  RV.PaintNameMark(row, mark)
  -- The item's quality on its icon's edge: grayed on a remembered row,
  -- whose icon is (RV.Quiet); a Done row's dims with the row. A sale's coin
  -- (`icon`, set above only for it) wears the coin's gold edge.
  RV.PaintCount(row, iconCount, stacks, layout, icon and T.SaleCoinQuality(kind, icon) or (icon == nil and iconQuality or nil),
    (S == RV.REM) and 2 or 0)

  -- The meta line. `parts` is what the standard row draws under the name; the
  -- compact row draws the same figures in its columns and leaves the rest --
  -- the invoice's breakdown -- to its tooltip. A reused table: this runs for
  -- every visible row on every refresh, and a run refreshes once per mail.
  local parts = panel._rowParts
  Clear(parts)

  local showSlots, showExpiry = layout.shown.slots == true, layout.shown.time == true
  local money, moneyKind = S.Money(index, hasCOD, moneyValue, codValue, RV.Down(),
    RV.RowCoins(layout, compact and row.ColMoney or row.Detail))
  local purchaseShown = (moneyKind == "spent")
  -- In the quiet tone the time left wears: a count, not a warning. The
  -- money is the row's one coloured figure. The number alone where the
  -- player chose it and the count stands in its column: a one-line row's.
  -- The two-line row spells its figures out, with no column to say what a
  -- bare "4" counts, and the tooltip always has the words (below).
  local slots = (remaining > 0) and T.Colorize("textSecondary", RV.SlotsText(remaining, showSlots and compact), T.ROW) or nil
  -- A tally's row (Mail Memory, s33 tiles) says its count there instead.
  local times = (S == RV.REM) and RV.REM.Times(index) or nil
  if times then slots = T.Colorize("textSecondary", times, T.ROW) end

  -- Time left is a warning, not a column: on the row only when it is short;
  -- in the tooltip whenever the row does not say it. A short mail that
  -- still holds something carries its expiry mark, sized for the string the
  -- time is drawn in (RV.FateText).
  local expiry = RowExpiryText(daysLeft, hasCOD, layout, compact and row.ColTime or row.Detail, S, index,
    moneyValue > 0 or (tonumber(itemCount) or 0) > 0)

  -- A figure switched off leaves the row; the tooltip says it in full.
  if money and not MoneyShown(moneyKind, layout) then money = nil end
  if slots and not showSlots then slots = nil end
  -- Which money the row shows ("earned", "cod", "spent"), for the tooltip.
  row.tipMoney = money and moneyKind or nil

  -- The standard row reads left to right in full: money, slots, category, the
  -- time left (in the quiet tone, or the warning tone when it is short), then
  -- the invoice's figures -- except a won auction's price, which IS the money.
  -- The time left on a standard row is always there (quiet), and in the
  -- warning tone when short; a compact row carries only the warning.
  -- Both layouts follow the same time-left rule (ExpiryState), each
  -- with its own arrangement's threshold.
  local timeText = nil
  if showExpiry then
    timeText = expiry
  else
    expiry = nil
  end
  local senderText = DisplaySender(sender) or L()["SENDER_UNKNOWN"]
  -- On Forever, the first name alone, or the last, where the arrangement
  -- asks for it and no other sender listed shares it (RV.Firsts), the
  -- whole name or its short form where the column holds it (FN.Flex).
  if ns.IsForever and sender and not AUCTION_OUTCOME[kind] and S ~= RV.REM and S ~= RV.KEPT then
    local whole = senderText
    senderText = RV.Firsts.Inbox(panel, S, layout, senderText)
    RV.Firsts.Flex(panel._rowSpec, whole, senderText)
  else
    RV.Firsts.Flex(panel._rowSpec, nil, nil)
  end
  -- Whether the row shows less of the name than the mail has, for the
  -- tooltip, which then says it whole.
  row.tipShort = (sender ~= nil and senderText ~= sender)
  -- Auction mail says what happened where the sender would be: "Sold",
  -- "Won", "Expired", "Cancelled", each in its own colour, with the item's
  -- name beside it. "Auction House" carried no information the outcome
  -- does not, and the outcome was the one thing the row did not say.
  local outcome = OutcomeSender(kind, T.ROW)
  senderText = outcome or senderText
  -- A player the address book knows the class of, in its colour.
  RV.PaintSender(row.Sender, not outcome and sender or nil, nil, T.ROW)

  -- No category on the line: the sender column already says "AH Sold", and
  -- "Other" says nothing at all. Only the two-line row draws this line, the
  -- figures in the arrangement's order, and the sender among them where
  -- that arrangement puts it on this line (RV.SenderLine); the compact row
  -- gives each figure its own column (RV.Place). Which part each piece is,
  -- for the arrange mode's segments (RV.RecordTwo).
  local ids = panel._rowPartIds
  Clear(ids)
  if not compact then
    local texts = panel._rowTexts
    texts.time, texts.money, texts.slots = timeText, money, slots
    texts.sender = nil
    if layout.shown.sender and RV.SenderLine(layout) == 2 then
      texts.sender = outcome or RV.InlineSender(sender, senderText)
    end
    for i = 1, #layout do
      local id = layout[i].id
      local text = texts[id]
      if text and (RV.FIGURE[id] or id == "sender") then
        parts[#parts + 1] = text
        ids[#parts] = id
      end
    end
    if not purchaseShown then S.Invoice(parts, index, false) end
  end
  -- The two-line row's time left, on its line; the one-line row's is its
  -- column's (RV.RowTip reads that from the column itself).
  row.tipTime = (timeText ~= nil)

  -- Widths derived from the list's own width, so a caption is truncated with a
  -- tooltip rather than clipped, in any locale and at any window size. The
  -- sender keeps its column whatever this mail's name is, so the subjects
  -- start on one line down the whole list.
  local spec = panel._rowSpec
  local el, text = spec.el, spec.text
  el.read, el.icon, el.sender, el.subject = row.Indicator, row.Icon, row.Sender, row.Subject
  el.time, el.money, el.slots, el.detail = row.ColTime, row.ColMoney, row.ColSlots, row.Detail
  el.stuck, spec.stuck = row.Warning, stuckReason ~= nil
  spec.markW = RV.NameMarkRoom()
  text.sender, text.subject = senderText, displaySubject
  text.time, text.money, text.slots = expiry, money, slots
  spec.times = times and true or nil
  spec.size.icon = compact and ROW_ICON_COMPACT or ROW_ICON
  spec.width = UsableWidth(panel.MailListChild, FALLBACK_PANEL_WIDTH - 2 * M.inset)
  spec.left, spec.trail, spec.gap = M.inset, trailing, M.gap
  spec.markEnd = (compact and showDelete) and (M.inset + markRoom) or nil
  spec.cols = cols
  spec.senderCol = RV.SenderCol(panel, cols)
  if spec.senderCol <= 0 then spec.senderCol = SENDER_MIN end
  spec.share = COMPACT_META_SHARE
  -- A C.O.D. price stands on the row even with the gold column hidden.
  spec.force = (moneyKind == "cod" and money) and "money" or nil
  spec.two = not compact
  -- The two-line row's lines sit two above and below its icon's edges.
  local lines = ((row:GetHeight() or 0) - ROW_ICON) / 2 - 2
  spec.top, spec.bottom = -lines, lines
  spec.detailText = (not compact) and concat(parts, ROW_META_JOIN) or nil
  spec.layout = (not compact) and layout or nil
  spec.detailParts = (not compact) and parts or nil
  spec.detailIds = (not compact) and ids or nil
  spec.focus = RV.Focus()
  RV.Place(row, spec)
  -- The icon's hover area goes with the icon.
  row.IconHit:SetShown(row.Icon:IsShown())
  -- A remembered row in its quiet look; any other row out of it, where it
  -- was one (RV.Quiet).
  if row.rem then
    RV.Quiet(row)
  elseif row._quiet then
    RV.Unquiet(row)
  end
  -- A kept letter's mark and faded x (RV.KeptMark); any other row out of
  -- them, where it wore them.
  if row.kept then
    RV.KeptMark(row)
  elseif row._keptMark then
    RV.KeptUnmark(row)
  end

  row:Show()
  -- Bound in full: what the row was bound from kept, with the pass's mark
  -- (RV.SkipSame, RV.SkipKeep).
  if known then
    row._skGen = skip
  elseif keyed then
    RV.SkipKeep(row, index, remaining, quantity, iconSlot, iconCount, stacks, heldName, heldID, iconQuality, sold,
      mark, RV.SkipFate(index, daysLeft, hasCOD, moneyValue > 0 or (tonumber(itemCount) or 0) > 0), skip)
  end
end

-------------------------------------------------------------
-- History
--
-- History's view -- its rows, its columns, its search and its two halves,
-- Received and Sent -- is Core/HistoryView.lua, loaded straight after this
-- file. It is built on HV, made here (this file reads it too), and reads
-- what it shares with the mail list through CT.History: each the one copy
-- of its rule, in this file.
-------------------------------------------------------------

-- One table for the whole section: CollectTab.lua sits near Lua 5.1's
-- two-hundred-local ceiling (see SendTab's history), so a section adds one.
local HV = {}

-- What Core/HistoryView.lua reads of this file, once, as it loads.
-- SetViewMode is declared above and only given its function further down,
-- so it is handed over as a forwarder (made once, here): the plain name
-- would be copied while still nil.
CT.History = {
  HV = HV, RV = RV, AV = AV,
  Helpers = Helpers, L = L, Th = Th,
  AUCTION_OUTCOME = AUCTION_OUTCOME, VIEW_HISTORY = VIEW_HISTORY,
  COMPACT_ROW_HEIGHT = COMPACT_ROW_HEIGHT, ROW_GAP = ROW_GAP, ROW_ICON_COMPACT = ROW_ICON_COMPACT,
  FALLBACK_PANEL_WIDTH = FALLBACK_PANEL_WIDTH, SEARCH_W = SEARCH_W, SENDER_MIN = SENDER_MIN, SENDER_MAX = SENDER_MAX,
  AcquireRow = AcquireRow, Clear = Clear, DisplaySender = DisplaySender, MeasureWith = MeasureWith,
  MoneyShown = MoneyShown, MoneyText = MoneyText, PaintViewToggle = PaintViewToggle, RequestRefresh = RequestRefresh,
  SenderColumnWidth = SenderColumnWidth, UsableWidth = UsableWidth,
  SetViewMode = function(panel, id) return SetViewMode(panel, id) end,
}

-- Another character's box and the matches of a search of every box: the
-- rows are Mail Memory's, hover targets that pass every click to the list
-- under them (the window is dragged by them). On the Mail tab they also
-- hear a plain left click, to say nothing can be taken here (BV.NoTake),
-- and only one: a press that moved (a drag of the window), a modified
-- click, a heading or a line of words, and any other button, do what they
-- did. Shared by every row; nothing is made per click.
function RV.AwayDown(row, button)
  if button ~= "LeftButton" then return end
  RV.awayRow = row
  RV.awayX, RV.awayY = GetCursorPosition()
end

function RV.AwayUp(row, button)
  local down = RV.awayRow
  RV.awayRow = nil
  if button ~= "LeftButton" or down ~= row or not row.mail or RV.Modified() then return end
  local x, y = GetCursorPosition()
  if math.abs((x or 0) - (RV.awayX or 0)) > 4 or math.abs((y or 0) - (RV.awayY or 0)) > 4 then return end
  local arrange = ns.Arrange
  if arrange and arrange.host then return end
  local Bag = ns.BagView
  if Bag and Bag.NoTake then Bag.NoTake(row._panel, row, row.Icon, 12, "mail") end
end

-- Whether the read mail is folded away under its divider: the player's own
-- click, remembered between visits. A search shows it regardless -- a match
-- must not hide behind a fold. Nothing else folds or opens it: not a scroll.
-- Test mail folds and opens as a mailbox does, but on its own (`_pvFolded`,
-- open each time it comes on): a click on the samples' divider never stores
-- the player's fold.
function RV.Folded(panel)
  local folded
  if panel and panel._preview then
    folded = panel._pvFolded == true
  else
    local UI = ns.MailboxUI
    folded = UI and type(UI.GetOption) == "function" and UI.GetOption("readFolded") or false
  end
  return folded and not Searching(panel)
end

function RV.SetFolded(folded, panel)
  if panel and panel._preview then
    panel._pvFolded = folded and true or false
    return
  end
  local UI = ns.MailboxUI
  if UI and type(UI.SetOption) == "function" then UI.SetOption("readFolded", folded and true or false) end
end

-- s40 I01. A mailbox that opens with nothing to collect and only Done mail
-- under the bar: in the Island look the bar waits as the island at the
-- list's foot, the list saying "Nothing to collect." over it, until a click
-- on it or a wheel step down over the list lets it go (RV.Unhold). Its
-- Done mail is not listed meanwhile, as when folded (the fold kept).
-- Decided once a visit, at its open: on every pass until the visit's inbox
-- has come (on what the list then holds) and on the first pass once it
-- has; never again that visit, nor once the player has let it go, the
-- list come or not (RV.Unhold). So a bar let go stays open for the visit,
-- the Send tab and back included; a run that empties the box leaves an
-- open bar open; mail arriving while it waits lists over it and the island
-- stays. Only where the bar can be an island: the Island look, the inbox's
-- own list, no search, no Done tab, not the Preview mail. Hairline and Full
-- row keep their bar at the top as before.
-- This is only where the bar WAITS: how it opens once let go is the list's
-- next pass (DN.Update's flight from the foot to its place), so another
-- opening can stand in RV.Unhold without touching this.
-- `applies`: this pass is such a list; `idle`: it lists nothing to collect
-- and the bar has Done mail under it. -> whether this pass holds the bar.
function RV.HoldBar(panel, applies, idle)
  local UI = ns.MailboxUI
  local st = UI and UI._state
  if not (st and st.mailboxOpen) then
    panel._barHeld = false
    return false
  end
  if panel._heldVisit ~= st.visit then
    panel._barHeld = (applies and idle) and true or false
    if st.inboxSeen then panel._heldVisit = st.visit end
  end
  return applies and panel._barHeld or false
end

-- The bar let go of its wait (a click on the island, a wheel step down over
-- the list): its Done mail listed again, unfolded where it was folded, as a
-- click on the island does (RV.GoToBar), and the list drawn again; the bar
-- and its letters ride up from the foot as one piece, opening as they come
-- (RV.RideMark), to where they rest.
-- The let-go is the visit's decision, whenever it comes: before the visit's
-- list has come too (RV.Early), when the island stands on the list the game
-- still holds from the last visit. It opens at once on that list, and the
-- list's coming decides the hold no more (RV.HoldBar's `_heldVisit`).
function RV.Unhold(panel)
  if not panel._barHeld then return end
  RV.RideMark(panel, false)
  panel._barHeld = false
  local UI = ns.MailboxUI
  local st = UI and UI._state
  if st and st.mailboxOpen then panel._heldVisit = st.visit end
  if RV.Folded(panel) then RV.SetFolded(false, panel) end
  CT.RefreshMailList(panel)
end

-- A visit's list not come yet: from the mailbox's open until the visit's
-- first MAIL_INBOX_UPDATE (MailboxUI, inboxSeen). Until then the game's
-- list is either nothing (its request is out: a session's first visit) or
-- the list it had at the last visit (the server holds back a list asked for
-- again within its half minute). The last one is shown as it is, as the
-- game itself shows it; nothing is said about a list that reads nothing.
function RV.Early()
  local UI = ns.MailboxUI
  local st = UI and UI._state
  return st ~= nil and st.mailboxOpen == true and not st.inboxSeen
end

-- The list reads nothing and the game has not answered for this visit:
-- nothing in it is a fact about the box. The refresh records it
-- (`panel._cold`) and the list's words, the Inbox plate's counts and the
-- one bag's words wait for the answer. A box that is truly empty says so
-- with the answer; a box whose list never comes keeps the title's "No list
-- yet" (MailboxUI, InboxAsk). Test mail lists its samples regardless.
function RV.Cold(panel, numItems, totalItems)
  if numItems > 0 or totalItems > 0 or panel._preview then return false end
  return RV.Early()
end

-- What the bar's motion brings under the pointer (s42). A click on the
-- island, the bar or the copy at the foot, or a wheel step that lets the
-- island go, moves the list: the bar opens or folds, its letters ride up or
-- sink, the list glides. The row that comes up under the pointer takes no
-- click until the motion has landed and a press has begun after it (and at
-- least RV.SHUT.CALM after the click that moved it, the marks' own calm):
-- a second click of a quick double, or a press made while things move,
-- opens, takes, returns and deletes nothing. A list let go before the
-- visit's list has come (RV.Early) is the game's remembered list: its rows
-- stay so until the list has come, and a press after that.
-- `panel._shut`: armed (RV.ShutArm) by RV.RideMark and RV.GoToBar; read by
-- RV.Acting for the list's rows and by Delete all done; let go by a press
-- (GLOBAL_MOUSE_DOWN, registered only while armed) or the list hidden.
RV.SHUT = { CALM = 0.4 }

function RV.ShutArm(panel)
  panel._shut, panel._shutAt = true, GetTime()
  local w = panel.ShutWatch
  if not w then
    w = CreateFrame("Frame", nil, panel)
    w.panel = panel
    w:SetScript("OnEvent", RV.ShutPress)
    panel.ShutWatch = w
  end
  if not w.__on then
    w.__on = true
    w:RegisterEvent("GLOBAL_MOUSE_DOWN")
  end
end

function RV.ShutOff(panel)
  panel._shut = nil
  local w = panel.ShutWatch
  if w and w.__on then
    w.__on = nil
    w:UnregisterEvent("GLOBAL_MOUSE_DOWN")
  end
end

-- Whether the bar or the list is still moving (Core/DividerNotch.lua's
-- springs, the ride, the glide), the pointer's own hover eases aside.
function RV.BarMoving(panel)
  if panel._rideFrom or panel._padRide or panel._glideTo then return true end
  local to = panel._barTo
  return to ~= nil and (panel._barE ~= to or (panel._barYO or 0) ~= 0)
end

-- A press while armed: it lets the rows go when it begins after all of
-- that; a press before keeps them (its click is the one held back).
function RV.ShutPress(w)
  local panel = w.panel
  if not panel._shut then return RV.ShutOff(panel) end
  if GetTime() - (panel._shutAt or 0) < RV.SHUT.CALM or RV.BarMoving(panel) or RV.Early() then return end
  RV.ShutOff(panel)
end

-- A wheel step down over the list while the bar waits (the list's scroll
-- frame's OnMouseWheel, hooked once; nothing scrolls there then).
-- And in the Island look, Done folded by a click in a list that scrolls: a
-- step down that comes while the list already rests at its end unfolds it,
-- as a click on the island there does (RV.GoToBar). So a flick that reaches
-- the end and carries on opens it; a step that only just reaches the end
-- does not, nor does a drag of the scroll bar. This hook runs after the
-- template's own, which has already scrolled for this step, so the list's
-- place before it is the one a step down left at the end (`_wheelAt`),
-- forgotten as soon as the list moves from there (the list's
-- OnVerticalScroll). The end is the scroll bar's top value, the range
-- RV.HoldRange holds the list to. A list that does not scroll has only the
-- click: the fold is the one way to put Done mail out of sight there.
function RV.HeldWheel(scroll, delta)
  local panel = scroll.__pbPanel
  if not panel or (tonumber(delta) or 0) >= 0 then return end
  if panel._barHeldNow then return RV.Unhold(panel) end
  local was = panel._wheelAt
  panel._wheelAt = nil
  -- A list that scrolls, resting at its end, the island's copy standing at
  -- the foot at the last pass (DividerNotch's `_barK`): the cheap part first.
  local bar = scroll.ScrollBar
  if not (bar and panel._dividerAt and (panel._barK or 0) > 0) then return end
  local _, high = bar:GetMinMaxValues()
  high = high or 0
  local now = scroll:GetVerticalScroll() or 0
  if high <= 0 or now < high - 0.5 then return end
  -- The island at the foot: folded, not sinking, not a search (RV.Island);
  -- the inbox's own list, not History or another character's box.
  if not RV.Island(panel) or panel.viewMode == VIEW_HISTORY or AV.Active(panel) or RV.Arranging(panel) then
    return
  end
  if was then return RV.GoToBar(panel) end
  panel._wheelAt = now
end

-------------------------------------------------------------
-- The bar over the read mail (Options, Mail page: Finished mail, Bar says)
--
-- One bar, a little shorter than a row: 22 tall in a 24-unit slot (26 in
-- 28 with Larger mail rows), so it is never taken for a mail. It stands on
-- a fill of the list's own ground (RV.BarRGB: the colour chosen, mixed a
-- little into it), between two faint hairlines. Its words are centred,
-- as a heading's: what Bar says chose (or the player's own words), in the
-- secondary text colour, after the icon Bar icon chose, in the same ink,
-- and the number of read mail in brackets after them while Count is on, a
-- space apart, as the segments write theirs ("Inbox (3)"): its digits in
-- the words' ink, its brackets a step dimmer. Every part's ink stands on
-- the bar's middle (RV.Lifts). The fold sign stands at its left end on the
-- read dot's column, dim, and Delete all at its right in the words' size
-- and ink; Delete all turns red under the pointer.
--
-- While its place is below the view the bar waits at the list's foot as
-- the island, in a room of its own over a see-through shadow
-- (Core/DividerNotch.lua): a capsule as tall as the bar, as wide as its
-- words. Reaching its place, or a click on the island, opens it into the
-- bar: it grows out of both sides to the list's edges, and the fold sign
-- and Delete all are uncovered at its ends.
--
-- Because the slot is shorter than a row's pitch, every row under the bar
-- stands `pitch - slot` units higher (the virtualiser's one extra term,
-- RV.BarAt), and the list is that much shorter (RV.ContentHeight): it ends
-- where its last row ends, with no air under the last finished mail at the
-- scroll's end. (It was once padded by those units to stay whole rows
-- tall, which showed as a gap under the last finished mail.)
-------------------------------------------------------------

RV.BAR = {
  -- The bar's height and its slot, one-line rows and Larger mail rows.
  band = 22, slot = 24, bandL = 26, slotL = 28,
  -- The fill's strength over the rows, and how much of the chosen colour
  -- is mixed into the ground.
  groundA = 0.95, mix = 0.15,
  -- The hairlines' strength, of the chrome ink.
  edgeA = 0.14,
  -- From the words to the number; from the icon to what follows it; the
  -- check mark's size.
  gap = 6, checkGap = 4, check = 8,
  -- The island's room each side of its words.
  pad = 12,
  -- Delete all's height on Hairline and Full row (Hairline's own height at
  -- most).
  deleteH = 18,
  -- The fold sign's canvas (Media/glyph-chevron is 32 square, its visible
  -- part 14 x 24 from x 5, y 3), one-line rows and Larger.
  sign = 12, signL = 13,
}
-- The sign's art, cropped to its visible part, pointing right (folded) and
-- turned a quarter clockwise to point down (open): the eight corners of
-- SetTexCoord, so it turns about its own middle.
RV.SIGN_FILE = "Interface\\AddOns\\Postbox\\Media\\glyph-chevron"
RV.SIGN_SHUT = { 5 / 32, 3 / 32, 5 / 32, 27 / 32, 19 / 32, 3 / 32, 19 / 32, 27 / 32 }
RV.SIGN_OPEN = { 5 / 32, 27 / 32, 19 / 32, 27 / 32, 5 / 32, 3 / 32, 19 / 32, 3 / 32 }

-- What Bar says: each choice's words. "custom" is the player's own
-- (MailboxUI, UI.GetDividerText), none at all where they left it empty.
RV.WORDS = {
  read = "INBOX_DIVIDER_READ_PLAIN",
  nothing = "INBOX_DIVIDER_EMPTY_PLAIN",
  collected = "INBOX_DIVIDER_COLLECTED_PLAIN",
  letters = "INBOX_DIVIDER_LETTERS_PLAIN",
}

-- The bar's size: Small capitals (`/postbox debug divider caps`) or the
-- quiet words, each in the one-line rows' and the larger rows' size. The
-- words' size, and Delete all's.
RV.BAR_FONTS = {
  quiet = { "normal", "small", "medium", "normal" },
  caps = { "tiny", "tiny", "small", "small" },
}

-------------------------------------------------------------
-- The bar's looks (Options, Mail page: Bar look)
--
--   notch     Island, the default, above: a little shorter than a row,
--             its words centred; out of view, the island at the list's
--             foot over its shadow.
--   hairline  small words and a hairline to Delete all on the list's own
--             ground, the fold sign on the rows' read dots and the words
--             where the rows' icons start (RV.BarLanes): a strip measured
--             from its words' font, as much room over them as under them
--             (RV.LineBand), the same in either row size.
--   full      Full row: Hairline at a row's height, its fold sign, words,
--             number and Delete all in the rows' own size.
-- The last two differ only in height and size. While their place is below
-- the view a copy of the bar stands whole at the list's foot
-- (RV.UpdatePin), handing over without moving, a faint edge over it and
-- "+" for its sign. Every look says what Bar says chose, with Bar icon's
-- mark before the words and the number in brackets after them while Count
-- is on; Bar color is the island's and the open bar's fill, and the fill
-- under the other two wherever a colour is chosen (Neutral leaves them on
-- the list's ground) and under their copy at the foot always. A look is
-- an entry here: its words' size, and how far past the row's inset they
-- start where the rows have no column after the read dot.
-------------------------------------------------------------

RV.LOOKS = {
  notch = {},
  hairline = { size = "tiny", fold = 12 },
  full = { size = "normal", fold = 13 },
}
-- The hairline's strength, the least of it left between the words and
-- Delete all where long words are cut, and the strip Hairline's room is
-- measured in (RV.LineBand): 14 units, its height before it was measured
-- from its font. `now`: Hairline's height in the font it is drawn in, as
-- its last typing measured it (RV.LineType), the same in both row sizes.
RV.LINE = { ruleA = 0.22, ruleMin = 12, band = 14, now = false }

-------------------------------------------------------------
-- The bar's ink on its middle
--
-- A string is laid out on its line -- the face's ascent over the baseline
-- and its descent under it -- and the client centres that line on the
-- string's anchor, puts the line's top on the pixel grid, and sets the
-- baseline the ascent under it, on the grid. The game says nothing of a
-- face's metrics at run time, so the faces Postbox is drawn in carry them
-- here, by the name of their file, as the client itself compiles them (its
-- own font files' metrics for Friz Quadrata and Expressway; the faces' own
-- tables for the rest): the line's ascent and descent, the capitals'
-- height, the brackets' reach under and over the baseline (their glyph's
-- own bounds) and the width of a capital's stem, all in ems. A face not
-- here is taken to have the common proportions of these.
--
-- From those, RV.InkLift raises a string by whole units, so its baseline
-- moves exactly that far whatever the client rounds, until its capitals
-- are centred on the bar's middle (custom words may have any letters, and
-- capitals are the one height every word stands on), counted in the rows
-- they cover at least half of; the number's brackets and any descender
-- hang where they hang, as under any heading. Where two whole units are as
-- near as each other, the one with the capitals nearer the middle. The
-- island takes the capitals' parity (Core/DividerNotch.lua, DN.Fit), so
-- the room over them is the room under them. Delete all
-- stands on the words' baseline, the icon on the pixels nearest the
-- capitals (RV.Lifts), so the three always share their rows.
--
-- The client rounds a line's top to the nearest pixel but draws a texture
-- from the pixel its edge falls in, so a bar standing a fraction of a pixel
-- off the grid can show its words a pixel lower against its own edges: in
-- Larger rows at 14 units Expressway's line top falls 0.02 short of a whole
-- unit, and from about half a pixel off it rounded down a row (the open bar
-- a pixel lower than the island, which hangs from the view's foot rather
-- than from the rows). So every string's anchor carries a fraction more
-- (`RV.HOLD`): its line's top just under half a unit before the pixel it
-- rounds to, the same pixel as before, and the same row wherever the bar
-- stands within a pixel. Measured once per face, size and bar height, on a
-- copy's typing; never on a pass.
-------------------------------------------------------------

-- The game's own faces (Friz Quadrata, its Cyrillic cut for ruRU, Arial
-- Narrow; zhCN's and zhTW's, from the client's compiled copies), Postbox's
-- (Barlow, Fira Sans Condensed, Noto Sans, Overpass, Roboto Condensed: their
-- hhea line, capitals, brackets and the I's stem, Noto's from its l as its
-- I has bars, read off the shipped files; Expressway's are EllesmereUI's
-- Expressway and Expressway Bold, the same files), ElvUI's default (PT Sans
-- Narrow) and every face EllesmereUI offers. A face with no capitals (zhCN's, zhTW's) stands on its
-- ideographs' ink box instead, its foot the seventh number (under the
-- baseline; none for capitals).
RV.FACES = {
  frizqt__ = { 0.917, 0.270, 0.706, -0.258, 0.715, 0.120 },
  frizqt___cyr = { 0.917, 0.270, 0.706, -0.258, 0.715, 0.120 },
  arialn = { 0.9355, 0.2119, 0.716, -0.210, 0.728, 0.078 },
  arkai_t = { 0.879, 0.121, 0.842, -0.111, 0.657, 0.100, -0.083 },
  arkai_c = { 0.879, 0.121, 0.842, -0.111, 0.657, 0.100, -0.083 },
  arhei = { 0.879, 0.121, 0.842, -0.111, 0.657, 0.100, -0.083 },
  blei00d = { 0.879, 0.121, 0.842, -0.111, 0.657, 0.100, -0.083 },
  bhei00m = { 0.879, 0.121, 0.842, -0.111, 0.657, 0.100, -0.083 },
  bhei01b = { 0.879, 0.121, 0.842, -0.111, 0.657, 0.100, -0.083 },
  bkai00m = { 0.879, 0.121, 0.842, -0.111, 0.657, 0.100, -0.083 },
  ["barlowsemicondensed-semibold"] = { 1.000, 0.200, 0.700, -0.096, 0.760, 0.116 },
  ["barlowsemicondensed-bold"] = { 1.000, 0.200, 0.700, -0.091, 0.759, 0.141 },
  ["firasanscondensed-regular"] = { 0.935, 0.265, 0.688, -0.144, 0.844, 0.093 },
  ["firasanscondensed-bold"] = { 0.935, 0.265, 0.693, -0.158, 0.858, 0.160 },
  ["notosans-regular"] = { 1.069, 0.293, 0.714, -0.158, 0.714, 0.088 },
  ["notosans-bold"] = { 1.069, 0.293, 0.714, -0.158, 0.714, 0.151 },
  ["overpass-regular"] = { 0.883, 0.383, 0.700, -0.130, 0.712, 0.087 },
  ["overpass-bold"] = { 0.883, 0.383, 0.700, -0.130, 0.712, 0.130 },
  ["robotocondensed-regular"] = { 0.928, 0.244, 0.711, -0.229, 0.802, 0.090 },
  ["robotocondensed-bold"] = { 0.928, 0.244, 0.711, -0.222, 0.790, 0.142 },
  ["expressway-regular"] = { 0.954, 0.192, 0.692, -0.167, 0.691, 0.136 },
  ["expressway-bold"] = { 0.954, 0.192, 0.692, -0.165, 0.691, 0.154 },
  ptsansnarrow = { 0.900, 0.276, 0.700, -0.220, 0.712, 0.126 },
  ["ptsansnarrow-bold"] = { 0.900, 0.276, 0.700, -0.220, 0.712, 0.126 },
  expressway = { 0.954, 0.192, 0.692, -0.167, 0.691, 0.136 },
  ["expressway bold"] = { 0.954, 0.192, 0.692, -0.165, 0.691, 0.154 },
  ["expressway caps"] = { 0.954, 0.192, 0.692, -0.167, 0.691, 0.136 },
  ["arial bold"] = { 0.9053, 0.2119, 0.716, -0.210, 0.728, 0.145 },
  ["arial narrow"] = { 0.9355, 0.2119, 0.716, -0.210, 0.728, 0.078 },
  ["avant garde naowh"] = { 0.740, 0.185, 0.740, -0.257, 0.755, 0.108 },
  ["barlow condensed"] = { 1.000, 0.200, 0.700, -0.100, 0.762, 0.096 },
  changa = { 1.227, 0.613, 0.625, -0.106, 0.730, 0.100 },
  ["cinzel decorative"] = { 0.976, 0.372, 0.700, -0.100, 0.732, 0.120 },
  exo = { 1.002, 0.272, 0.732, -0.210, 0.860, 0.092 },
  ["firasans bold"] = { 0.935, 0.265, 0.693, -0.159, 0.859, 0.164 },
  ["firasans light"] = { 0.935, 0.265, 0.689, -0.145, 0.845, 0.095 },
  ["firasans medium"] = { 0.935, 0.265, 0.691, -0.152, 0.852, 0.132 },
  ["future x black"] = { 0.984, 0.214, 0.700, -0.189, 0.835, 0.230 },
  ["gotham narrow"] = { 0.800, 0.200, 0.700, -0.138, 0.714, 0.116 },
  ["gotham narrow ultra"] = { 0.800, 0.200, 0.700, -0.141, 0.714, 0.216 },
  ["hwt artz"] = { 0.993, 0.007, 0.710, -0.005, 0.705, 0.170 },
  homespun = { 0.900, 0.099, 0.700, 0.000, 0.700, 0.100 },
  ["kmt kimberley"] = { 1.004, 0.206, 0.760, -0.146, 0.893, 0.173 },
  ["kmt ninja naruto"] = { 0.9053, 0.2119, 0.904, -0.002, 0.906, 0.120 },
  poppins = { 1.050, 0.350, 0.698, -0.186, 0.934, 0.091 },
  ["russo one"] = { 0.926, 0.279, 0.700, -0.230, 0.820, 0.150 },
  ubuntu = { 0.932, 0.189, 0.693, -0.185, 0.783, 0.097 },
}
RV.FACE_COMMON = { 0.93, 0.21, 0.70, -0.20, 0.72, 0.12 }
RV.HOLD = 0.45
-- Off the pixel grid (another window or UI scale), where the bar stands at
-- any fraction of a pixel as it scrolls, the hold in pixels: the string keeps
-- its row however far within a pixel the bar stands but the last hundredth.
RV.HOLD_OFF = 0.49
-- The faces by path, as each was first looked up: a handful of paths.
RV.FACE_AT = {}

-- The game's own faces are files a player can replace: a font pack's
-- loose Fonts folder puts its own face at the game's path (one such pack
-- puts Expressway at Friz Quadrata's), and a face's name then says nothing
-- of what the client draws. At those paths the face is told by what the
-- client lays out instead: the advances of J, O, c and w (RV.FACE_RUNS),
-- in ems, against each face below (its file's own, the faces RV.FACES
-- holds for Postbox's and EllesmereUI's fonts), the nearest within
-- RV.FACE_TOL taken (four letters keep every two faces with lines of
-- their own at least 0.05 apart); none that near, the name's face, as
-- before. Measured once a path, on a copy the client never draws.
RV.FACE_GAME = { frizqt__ = true, frizqt___cyr = true, arialn = true }
RV.FACE_FP = {
  ["barlowsemicondensed-semibold"] = { 0.508, 0.528, 0.461, 0.676 },
  ["barlowsemicondensed-bold"] = { 0.518, 0.547, 0.486, 0.698 },
  ["firasanscondensed-regular"] = { 0.273, 0.628, 0.428, 0.655 },
  ["firasanscondensed-bold"] = { 0.290, 0.630, 0.436, 0.687 },
  ["notosans-regular"] = { 0.273, 0.781, 0.480, 0.786 },
  ["notosans-bold"] = { 0.331, 0.791, 0.516, 0.856 },
  ["overpass-regular"] = { 0.546, 0.730, 0.500, 0.715 },
  ["overpass-bold"] = { 0.557, 0.722, 0.541, 0.748 },
  ["robotocondensed-regular"] = { 0.483, 0.601, 0.462, 0.650 },
  ["robotocondensed-bold"] = { 0.490, 0.604, 0.460, 0.633 },
  ["expressway-regular"] = { 0.512, 0.641, 0.477, 0.703 },
  ["expressway-bold"] = { 0.523, 0.645, 0.485, 0.710 },
  ["expressway caps"] = { 0.512, 0.641, 0.593, 0.847 },
  ["arial bold"] = { 0.556, 0.778, 0.556, 0.778 },
  ["arial narrow"] = { 0.410, 0.638, 0.410, 0.592 },
  ["avant garde naowh"] = { 0.483, 0.846, 0.627, 0.785 },
  ["barlow condensed"] = { 0.435, 0.462, 0.413, 0.575 },
  changa = { 0.351, 0.636, 0.453, 0.702 },
  ["cinzel decorative"] = { 0.339, 0.929, 0.760, 0.982 },
  exo = { 0.358, 0.674, 0.498, 0.807 },
  ["firasans bold"] = { 0.317, 0.691, 0.479, 0.749 },
  ["firasans light"] = { 0.305, 0.692, 0.478, 0.717 },
  ["firasans medium"] = { 0.312, 0.691, 0.478, 0.734 },
  ["future x black"] = { 0.552, 0.804, 0.496, 0.814 },
  ["gotham narrow"] = { 0.475, 0.720, 0.481, 0.756 },
  ["gotham narrow ultra"] = { 0.487, 0.704, 0.491, 0.767 },
  ["hwt artz"] = { 0.301, 0.471, 0.369, 0.711 },
  homespun = { 0.500, 0.500, 0.500, 0.800 },
  ["kmt kimberley"] = { 0.464, 0.629, 0.499, 0.902 },
  ["kmt ninja naruto"] = { 0.745, 0.694, 0.609, 0.842 },
  poppins = { 0.530, 0.786, 0.607, 0.820 },
  ["russo one"] = { 0.460, 0.730, 0.550, 0.880 },
  ubuntu = { 0.500, 0.778, 0.465, 0.777 },
}
-- Each letter once and ten times: the client's room past the letters
-- cancels, nine advances left. At 32 units, where a pixel is under 0.02 em.
RV.FACE_RUNS = { "J", "JJJJJJJJJJ", "O", "OOOOOOOOOO", "c", "cccccccccc", "w", "wwwwwwwwww" }
RV.FACE_TOL = 0.02
RV.FACE_ADV = { 0, 0, 0, 0 }

-- A string's face (RV.FACES) and size, from the font it wears.
function RV.FaceOf(fs)
  local path, size = fs:GetFont()
  local face = path and RV.FACE_AT[path]
  if not face then
    local name = type(path) == "string" and path:match("([^\\/]+)%.%w+$")
    name = name and name:lower()
    face = name and RV.FACES[name] or RV.FACE_COMMON
    if name and RV.FACE_GAME[name] then face = RV.FaceDrawn(path) or face end
    if type(path) == "string" then RV.FACE_AT[path] = face end
  end
  return face, tonumber(size) or 12
end

-- Where a one-line string in `face` at `size`, anchored `up` units over the
-- middle of a bar `H` tall, has its line's top and its baseline, in units
-- from the bar's top, by the client's rule; and its line's top unrounded.
function RV.LineAt(face, size, H, up)
  local asc = face[1] * size
  local t = H / 2 - up - (asc + face[2] * size) / 2
  local top = floor(t + 0.5)
  return top, floor(top + asc + 0.5), t
end

-- How far up a one-line string in `face` at `size`, anchored on the middle
-- of a bar `H` tall, is set so its capitals (a face without them: its
-- ideographs' box) are centred on the middle of all the bar shows (the
-- foot `dy` tall under a copy at the list's foot is part of it), counted in
-- the rows they cover at least half of, on whole units; where two are as
-- near, the one with the capitals nearer the middle, then the higher. The
-- number's brackets hang where they hang. Whole units, and the fraction
-- that holds the line's top just under half a unit before the pixel it
-- rounds to (RV.HOLD); then where the baseline stands, from the bar's top,
-- and the capitals' rows over it and under it.
--
-- In screen pixels (`k` of them to a unit, RV.PxOf; 1 at 100% on a
-- pixel-perfect UI scale, where this is exactly the rule in units): the
-- capitals' rows as the font is drawn at k times its size, the baseline on a
-- whole pixel from the bar's top, and the line's top held just under half a
-- pixel before it, so the words keep their rows against the bar's edges
-- wherever the bar stands within a pixel. `fixed`: the bar's height in whole
-- pixels where its shape is drawn that tall (the island, DN.Shape); else the
-- bar is as tall as it stands, and where that is a fraction of a pixel it
-- shows a pixel taller on some rows than on others, so the capitals stand
-- on the middle of the two, a half pixel from either.
function RV.InkLift(face, size, H, dy, k, fixed)
  k = k or 1
  local foot = (face[7] or 0) * size
  local hi, lo = floor(face[3] * size * k + 0.5), floor(-foot * k + 0.5)
  local T = fixed or (H + dy) * k
  local n = floor(T + 1e-6)
  local base
  if T - n < 1e-6 then
    local mid = T / 2
    local want = mid + (hi - lo) / 2
    base = floor(want)
    -- The capitals' (or ideographs') middle under the baseline it stands on.
    local c = (face[3] * size + foot) * k / 2
    if base ~= want and math.abs(base + 1 - c - mid) < math.abs(base - c - mid) then base = base + 1 end
  else
    base = ceil(n / 2 + (hi - lo) / 2 - 1e-6)
  end
  return RV.HeldAt(face, size, H, k, base), base, hi, lo
end

-- How far up a string in `face` at `size`, anchored on the middle of a bar
-- `H` tall, is set so its baseline stands `base` whole pixels under the
-- bar's top: its line's top just under half a pixel (RV.HOLD) before the
-- pixel it rounds to. In units.
function RV.HeldAt(face, size, H, k, base)
  local top = base - floor(face[1] * size * k + 0.5)
  return (H * k / 2 - (face[1] + face[2]) * size * k / 2 - top + ((k == 1) and RV.HOLD or RV.HOLD_OFF)) / k
end

-- How many screen pixels a unit of `f` is: its effective scale against the
-- screen's height (Theme.OnePixel's rule), exactly 1 within a thousandth
-- (a pixel-perfect UI scale). The screen's height is read once and again
-- only after the client says the screen or the UI scale changed; the scale is
-- the copy's own, read on a pass and compared, so a window scale or a host's
-- own UI scale (EllesmereUI sets it with no event) is caught on the next pass.
function RV.PxOf(f)
  local s = type(f.GetEffectiveScale) == "function" and f:GetEffectiveScale()
  if type(s) ~= "number" or s <= 0 then return 1 end
  local h = RV.PXH
  if not h then
    h = 768
    if type(GetPhysicalScreenSize) == "function" then
      local _, ph = GetPhysicalScreenSize()
      if type(ph) == "number" and ph > 0 then h = ph end
    end
    RV.PXH = h
    if not RV.PxWatch and type(CreateFrame) == "function" then
      local w = CreateFrame("Frame")
      w:RegisterEvent("UI_SCALE_CHANGED")
      w:RegisterEvent("DISPLAY_SIZE_CHANGED")
      w:SetScript("OnEvent", RV.PxForget)
      RV.PxWatch = w
    end
  end
  if f.__es == s and f.__esH == h then return f.__k or 1 end
  f.__es, f.__esH = s, h
  local k = s * h / 768
  if math.abs(k - 1) < 0.001 then k = 1 end
  return k
end
function RV.PxForget() RV.PXH = nil end

-- A copy put onto `k` pixels a unit where that moved: everything measured or
-- placed in pixels done again on its next paint -- the letters' span (RV.Span,
-- at the new scale), the lifts, the fit and the shape.
function RV.PxSet(f, k)
  if f.__k == k then return end
  f.__k, f.__one = k, 1 / k
  f.__words, f.__lH, f.__fitW, f.__lineX, f.__sign = nil, nil, nil, nil, nil
  f.__s, f.__R, f.__ro = nil, nil, nil
end

-- `lift` whole units up, and the fraction more that holds the string's
-- line's top just under half a unit before the pixel it rounds to: the
-- same row as `lift` alone, wherever the bar stands within a pixel.
function RV.Held(face, size, H, lift)
  local top, _, t = RV.LineAt(face, size, H, lift)
  return lift + (t - top) + RV.HOLD
end

-- A copy's lifts for a bar `H` tall with a foot `dy` under it: the words'
-- and the number's (theirs, in one string or after them), Delete all's on
-- the words' baseline, the icon's (an icon `__iconH` tall, on the pixels
-- nearest the capitals, or the middle with no words), the rule's top, on
-- the capitals, the capitals' middle (`__capC`, from the bar's top),
-- which Hairline's and Full row's fold sign keeps level with, and their
-- rows (`__capT` to `__capB`, from the bar's top; false with no words or
-- number), which the island takes its parity from. Numbers only; when the
-- type, the words, the icon, the height or the foot moves.
--
-- All of it in the copy's screen pixels (`__k`, RV.PxSet): the baseline and
-- the capitals' rows (`__capT`, `__capB`) whole pixels from the bar's top;
-- the lifts, `__capC` and the icon's and the rule's places in units. The
-- island (`f.Isle`) is drawn a whole number of pixels tall (DN.Fit), so its
-- capitals are centred on that.
function RV.Lifts(f, H, dy)
  local face, size = RV.FaceOf(f.Label)
  local k = f.__k or 1
  local count = (f.__countW or 0) > 0
  local fixed = f.Isle and floor(H * k + 0.5) or nil
  local lift, base, hi, lo = RV.InkLift(face, size, H, dy, k, fixed)
  f.__lift = lift
  local inked = (f.__wordsW or 0) > 0 or count
  f.__capT, f.__capB = inked and (base - hi), inked and (base + lo)
  local dface, dsize = RV.FaceOf(f.Delete.Text)
  f.__liftD = RV.HeldAt(dface, dsize, H, k, base)
  local c = (H / 2 + dy / 2) * k
  if (f.__wordsW or 0) > 0 or count then c = base - (face[3] + (face[7] or 0)) * size * k / 2 end
  f.__capC = c / k
  local h = f.__iconH or 0
  f.__iconUp = (h > 0) and ((H * k / 2 - h * k / 2 - ceil(c - h * k / 2 - 0.5)) / k) or 0
  f.__ruleY = (H * k / 2 - floor(c)) / k
  f.__lH, f.__lDy, f.__lGen, f.__lIcon, f.__lK = H, dy, f.__gen, h, k
end

-- Whether a copy's lifts are for this height and foot, its type, icon and
-- pixels.
function RV.Lifted(f, H, dy)
  return f.__lH == H and f.__lDy == dy and f.__lGen == f.__gen and f.__lIcon == (f.__iconH or 0)
    and f.__lK == (f.__k or 1)
end

-- The foot under the copy at the list's foot: the list's bottom margin.
function RV.FootH()
  return max(1, Th().Metrics.tightGap - 1)
end

-- Hairline's height in the font it is drawn in (`fs`): the room the 14-unit
-- strip leaves under its capitals, the font's line centred in it, and the
-- foot under the copy at the list's foot -- the room under the words there
-- -- over the capitals as under them, so at the foot they stand on the middle
-- of all the bar shows; a whole unit, at least the 14.
function RV.LineBand(fs)
  local face, size = RV.FaceOf(fs)
  local B = RV.LINE.band
  local _, base = RV.LineAt(face, size, B, 0)
  local foot = RV.FootH()
  local room = (B - base) + foot
  return max(B, floor(2 * room + face[3] * size - foot + 0.5))
end

-- What a copy's type is keyed on: the skin's generation and the host face's
-- (a face moved in place leaves every measure of the old one standing).
function RV.TypeGen()
  local T = Th()
  return (type(T.SkinGeneration) == "function" and T.SkinGeneration() or 0)
    + (type(T.FontGeneration) == "function" and T.FontGeneration() or 0)
end

function RV.LookOf()
  local UI = ns.MailboxUI
  local look = UI and type(UI.GetDividerLook) == "function" and UI.GetDividerLook() or "notch"
  return RV.LOOKS[look] and look or "notch"
end

-- The bar's height, and its slot, in this row size and the look chosen:
-- Hairline's own thin height in both, measured from its font, a row's
-- height for Full row, each a row's gap under it; the island's bar and slot.
-- On a list of whole rows (RV.Grid) the island's bar is a row: a row's
-- height in a row's slot, so it fills its row as the rows' paper does and
-- nothing after it stands higher; the island keeps its own size inside it
-- (RV.IsleHeight, Core/DividerNotch.lua's DN.Fit).
function RV.BarHeight(compact)
  local look = RV.LookOf()
  if look == "hairline" then return RV.LINE.now or RV.LINE.band end
  if look == "full" or RV.Grid() then return compact and COMPACT_ROW_HEIGHT or Th().Metrics.rowHeight end
  return compact and RV.BAR.band or RV.BAR.bandL
end
function RV.BarSlotOf(compact)
  if RV.LookOf() ~= "notch" then return RV.BarHeight(compact) + ROW_GAP end
  if RV.Grid() then return (compact and COMPACT_ROW_HEIGHT or Th().Metrics.rowHeight) + ROW_GAP end
  return compact and RV.BAR.slot or RV.BAR.slotL
end

-- The island's own height, closed (in every look: 22, 26 on Larger mail
-- rows); the bar's in the other two looks. The options' drawing of the
-- window sizes its bar by it, so it draws the island as before.
function RV.IsleHeight(compact)
  if RV.LookOf() ~= "notch" then return RV.BarHeight(compact) end
  return compact and RV.BAR.band or RV.BAR.bandL
end

-- Whether the list is laid on whole rows: every slot of it, empty or not,
-- one row's pitch, the rows' paper under each (the Blizzard look's Row
-- texture, Theme.RowGrid; nil in every other look, which lays the list as
-- before).
function RV.Grid()
  local grid = ns.Theme.RowGrid
  return grid ~= nil and grid() == true
end

-- The list's floor is the view's own foot in every look, on whole rows too
-- (s42): the island stands there and Done mail rests on it at any height
-- the window is dragged to. On whole rows the closed island stands on that
-- foot over the rows laid from the top, whatever part of a row the foot
-- cuts (his G31 pick: the real rows behind it, no row of its own); opened,
-- the part row is the gap over the bar, cut where the bar begins
-- (Theme.ListGround lays the gap's paper from its top).

function RV.WordsOf()
  local UI = ns.MailboxUI
  local words = UI and type(UI.GetDividerWords) == "function" and UI.GetDividerWords() or "read"
  return (RV.WORDS[words] or words == "custom") and words or "read"
end

-- Custom's words as the client is to draw them, every bar escaped ("" for
-- none), and the icon before the words ("none", or a glyph's name): each
-- answered from the settings' memory, so a paint makes nothing.
function RV.CustomOf()
  local UI = ns.MailboxUI
  return UI and type(UI.GetDividerTextShown) == "function" and UI.GetDividerTextShown() or ""
end

function RV.IconOf()
  local UI = ns.MailboxUI
  return UI and type(UI.GetDividerIcon) == "function" and UI.GetDividerIcon() or "none"
end

function RV.StyleOf()
  local UI = ns.MailboxUI
  return UI and type(UI.GetDividerStyle) == "function" and UI.GetDividerStyle() or "quiet"
end

-- The number the bar shows, or -1 for none: the finished mail it heads,
-- while the bar's own Count is on (MailboxUI, UI.GetBarCount). The preview
-- window has no inbox to count, as for every box count (ShowTabCounts).
function RV.BarCount(panel)
  local UI = ns.MailboxUI
  if not UI or type(UI.GetBarCount) ~= "function" then return panel._readCount or 0 end
  if UI._state and UI._state.preview then return -1 end
  if UI.GetBarCount() then return panel._readCount or 0 end
  return -1
end

-- Whether a colour other than Neutral is chosen (Bar color): Hairline and
-- Full row then stand on the bar's fill in their place too.
function RV.Tinted()
  local UI = ns.MailboxUI
  return (UI and type(UI.DividerColorRGB) == "function" and UI.DividerColorRGB()) ~= nil
end

-- The list's own colour under a texture: the colour the list's container
-- is painted in (whichever look painted it), else the palette's surface.
function RV.GroundColor(panel)
  local area = panel.MailListArea
  local r, g, b
  if area and type(area.GetBackdropColor) == "function" then r, g, b = area:GetBackdropColor() end
  if type(r) ~= "number" then
    local c = Th().Colors.surface
    r, g, b = c[1], c[2], c[3]
  end
  return r, g, b
end

-- The bar's fill: the list's ground, with the colour chosen (Bar color)
-- mixed a little into it -- Neutral is the ground itself. Arithmetic on
-- numbers, nothing made.
function RV.BarRGB(panel, gr, gg, gb)
  local r, g, b = gr, gg, gb
  if not r then r, g, b = RV.GroundColor(panel) end
  local UI = ns.MailboxUI
  local cr, cg, cb
  if UI and type(UI.DividerColorRGB) == "function" then cr, cg, cb = UI.DividerColorRGB() end
  if type(cr) == "number" then
    local k = RV.BAR.mix
    r, g, b = r + (cr - r) * k, g + (cg - g) * k, b + (cb - b) * k
  end
  return r, g, b
end

-- The bar's tooltip, on either copy: where it shows no words (an icon,
-- the number), the words it stands for; where its words are cut short,
-- the whole of them. Nothing where it says them whole already.
function RV.WordsTip(self)
  local text
  if self.__noWords then
    -- The number as the bar writes it, in brackets after the words.
    local panel = self.__panel
    local n = panel and RV.BarCount(panel) or -1
    text = L()["INBOX_DIVIDER_READ_PLAIN"]
    if n >= 0 then text = text .. " (" .. FormatCount(n) .. ")" end
  elseif self.__placed then
    text = self.__shows
  end
  if not text then return end
  local T = Th()
  T.TipBegin(self)
  T.TipTitle(text)
  GameTooltip:Show()
  self.__tip = true
end

function RV.WordsTipOff(self)
  if not self.__tip then return end
  self.__tip = nil
  GameTooltip:Hide()
end

-- A copy of the bar put into a row size and a type (and the palette, for
-- its inks): its words' and Delete all's sizes, the fold sign's size, the
-- inks; its lifts are measured again after (RV.Lifts). The number in the
-- words' ink, its brackets dimmer (RV.BarText). Only when one of those
-- moves.
function RV.BarType(f, compact, style)
  local T = Th()
  local M = T.Metrics
  local fonts = RV.BAR_FONTS[style] or RV.BAR_FONTS.quiet
  local i = compact and 1 or 3
  local shared = T._sharedTheme
  if shared and type(shared.BindFont) == "function" then
    shared.BindFont(f.Label, fonts[i])
    shared.BindFont(f.Count, fonts[i])
    -- Delete all in the words' own size (the island's copy).
    shared.BindFont(f.Delete.Text, fonts[f.Inner and i or (i + 1)])
  end
  f.__canvas = compact and RV.BAR.sign or RV.BAR.signL
  f.__shadowX = RV.ShadowX(f.Label)
  T.SetColor(f.Label, "textSecondary")
  T.SetColor(f.Count, "textSecondary")
  T.SetColor(f.Mark, "textSecondary")
  T.SetColor(f.Sign, "textDisabled")
  T.SetColor(f.Delete.Text, f.Delete.__hot and "negative" or "textDisabled")
  local edges = f.Edges
  for k = 1, #edges do T.FillChrome(edges[k], RV.BAR.edgeA) end
  local delete = f.Delete
  delete:ClearAllPoints()
  delete:SetPoint("RIGHT", f, "RIGHT", -M.inset, 0)
  f.__folded = nil
  -- The island's own: Delete all on the words' middle in their ink.
  local DN = f.Inner and ns.DividerNotch
  if DN then DN.Type(f) end
  -- A window style that dresses the bar puts its own inks on here (the
  -- Blizzard style's; nil in every other look), as after RV.LineType.
  if f.__pbDress then f.__pbDress(f) end
end

-- How far right of its letters a string's shadow reaches (its font's
-- shadow offset, 0 where it says none): part of what the client measures
-- the string as, none of its letters. When a copy is typed.
function RV.ShadowX(fs)
  if type(fs.GetShadowOffset) ~= "function" then return 0 end
  return tonumber((fs:GetShadowOffset())) or 0
end

-- Where content `width` wide starts so its letters stand centred on `mid`:
-- half its shadow right of centring the width (RV.ShadowX), and a half unit
-- that cannot be split to the right, where every measure of the client's
-- puts the letters in their string (a unit or so left of its middle).
function RV.CentreAt(mid, width, shadow)
  return floor(mid - width / 2 + (shadow or 0) / 2 + 0.5)
end

-- Where the client laid a string's letters out in its own width: the left
-- and right of what it says its whole text covers (FontString's
-- CalculateScreenAreaFromCharacterSpan, from the string's left; byte
-- indices, escape codes included, its end one past the last, as Blizzard's
-- own selection asks it), so its inset and its room past the letters are the
-- client's own, whatever the face, size and flags. nil where the client has
-- no such call, or answers anything but plain numbers (a secret, a string it
-- has not laid out). Answers a fresh table: when the text or the type
-- moves, never on a pass.
--
-- Asked of a copy the client never draws (`probe`), in `fs`'s font, not of
-- `fs` itself: a string the client has drawn can answer from that drawing,
-- so a change of size made live (Larger mail rows) read the old size's
-- letters and held the island off its middle until a reload. The copy
-- answers a live change as a fresh load is answered.
local probe
-- The copy itself, made the first time it is asked for (RV.Span, RV.FaceDrawn).
function RV.Probe()
  if not probe then
    local holder = CreateFrame("Frame")
    holder:Hide()
    probe = holder:CreateFontString(nil, "OVERLAY")
    probe.__holder = holder
  end
  return probe
end

-- The face the client draws at `path` (RV.FACE_FP), told by the advances
-- it lays out; nil where none is near enough or it answers anything but
-- plain numbers. Once a path (RV.FaceOf).
function RV.FaceDrawn(path)
  if type(CreateFrame) ~= "function" then return nil end
  local p = RV.Probe()
  if p:SetFont(path, 32, "") == false then return nil end
  local runs, adv = RV.FACE_RUNS, RV.FACE_ADV
  local secret = type(issecretvalue) == "function" and issecretvalue or nil
  for i = 1, 4 do
    p:SetText(runs[2 * i - 1])
    local one = p:GetStringWidth()
    p:SetText(runs[2 * i])
    local ten = p:GetStringWidth()
    if secret and (secret(one) or secret(ten)) then return nil end
    if type(one) ~= "number" or type(ten) ~= "number" or one ~= one or ten ~= ten then return nil end
    adv[i] = (ten - one) / (9 * 32)
  end
  p:SetText("")
  local best, near = nil, RV.FACE_TOL
  for name, fp in pairs(RV.FACE_FP) do
    local d = 0
    for i = 1, 4 do d = max(d, math.abs(adv[i] - fp[i])) end
    if d < near then best, near = name, d end
  end
  return best and RV.FACES[best] or nil
end

function RV.Span(fs, text)
  local calc = fs.CalculateScreenAreaFromCharacterSpan
  if type(calc) ~= "function" or type(text) ~= "string" or text == "" then return nil end
  if type(fs.GetFont) ~= "function" then return nil end
  local path, size, flags = fs:GetFont()
  if type(path) ~= "string" or type(size) ~= "number" then return nil end
  RV.Probe()
  -- At `fs`'s own effective scale, so the client lays the letters out at
  -- the size in pixels it draws `fs` at, and answers in `fs`'s units (the
  -- areas are offsets from the string's own corner, as Blizzard's chat
  -- selection uses them). A parentless frame's effective scale is its scale.
  local es = type(fs.GetEffectiveScale) == "function" and fs:GetEffectiveScale()
  if type(es) == "number" and es > 0 and probe.__es ~= es then
    probe.__es = es
    probe.__holder:SetScale(es)
  end
  if probe:SetFont(path, size, flags or "") == false then return nil end
  probe:SetText(text)
  local ok, areas = pcall(calc, probe, 1, #text + 1)
  if not ok or type(areas) ~= "table" then return nil end
  local secret = type(issecretvalue) == "function" and issecretvalue or nil
  local l, r
  for i = 1, #areas do
    local a = areas[i]
    if type(a) ~= "table" then return nil end
    local al, aw = a.left, a.width
    if secret and (secret(al) or secret(aw)) then return nil end
    if type(al) ~= "number" or type(aw) ~= "number" or aw ~= aw or al ~= al then return nil end
    l = l and min(l, al) or al
    r = r and max(r, al + aw) or (al + aw)
  end
  if not l or r <= l then return nil end
  return l, r
end

-- A copy's icon: the glyph of that name (Theme.GLYPHS) on its one mark
-- texture, at the glyph's own size, so its whole pixels stay whole. Only
-- when the icon moves. Each glyph's ink fills its box, so its box is
-- centred as its ink (RV.Lifts).
function RV.BarIcon(f, icon)
  if f.__glyph == icon then return end
  local glyphs = Th().GLYPHS
  local g = glyphs and glyphs[icon]
  if not g then return end
  f.__glyph = icon
  local mark = f.Mark
  mark:SetTexture(g.file)
  mark:SetTexCoord(g.l, g.r, g.t, g.b)
  mark:SetSize(g.w, g.h)
end

-- The words and the number as one string where the words are whole, so
-- the client sets the space between them as it sets any space ("Done
-- (1)"); the words alone, cut short (`cut`), with the number its own
-- string a measured space after them. Only where that moves.
function RV.Join(f, cut)
  local joined = f.__joinText
  if not joined then return end
  local join = not cut
  if f.__joined == join then return end
  f.__joined = join
  f.Label:SetText(join and joined or f.__wordsText)
  f.Count:SetShown(not join)
end

-- The bar's icon, words and number: set and measured only when what it
-- says, the icon, the number, the language or the type moves -- a scroll
-- makes no string. Where it would show nothing at all (Custom left empty,
-- no icon, Show mail counts off) it says the default words, Read: the bar
-- never stands empty. The number in the words' ink, its brackets in the
-- dimmer one (`__dimHex`, the palette's as the copy was painted). Placed
-- by RV.BarFit and RV.BarPlace.
function RV.BarText(f, loc, words, n, style, custom, icon)
  local B = RV.BAR
  local text
  if words == "custom" then
    if custom and custom ~= "" then text = custom end
  else
    local key = RV.WORDS[words]
    text = key and loc[key] or nil
  end
  local glyphs = Th().GLYPHS
  if icon ~= "none" and not (glyphs and glyphs[icon]) then icon = "none" end
  if not text and icon == "none" and n < 0 then text = loc["INBOX_DIVIDER_READ_PLAIN"] end
  local deleteText = loc["BTN_DELETE_ALL"]
  if style == "caps" then
    -- The house's capitals: Latin-1 and Cyrillic letters too (Lib/Util).
    local Up = ns.Helpers and ns.Helpers.Upper or string.upper
    if text then text = Up(text) end
    deleteText = Up(deleteText)
  end
  local label, count, mark = f.Label, f.Count, f.Mark
  -- Measured whole: a cut the words were given goes first.
  if f.__placed then
    label:SetWidth(0)
    f.__placed = false
  end
  local wordsW, iconW, countW = 0, 0, 0
  if text then
    label:SetText(text)
    label:Show()
    wordsW = label:GetStringWidth() or 0
  else
    label:Hide()
  end
  f.__iconH = nil
  if icon ~= "none" then
    RV.BarIcon(f, icon)
    mark:Show()
    iconW = mark:GetWidth() or B.check
    f.__iconH = mark:GetHeight() or glyphs[icon].h
  else
    mark:Hide()
  end
  local countText, joined = nil, nil
  if n >= 0 then
    -- In brackets, as the segments and the category buttons write theirs:
    -- the number in the words' ink (the string's own), the brackets dimmer.
    local hex = f.__pbDimHex or f.__dimHex or "8f8f8f"
    countText = "|cff" .. hex .. "(|r" .. FormatCount(n) .. "|cff" .. hex .. ")|r"
    count:SetText(countText)
    count:Show()
    countW = count:GetStringWidth() or 0
  else
    count:Hide()
  end
  -- The space between the words and the number, as the client sets it in
  -- one string: what that string measures past the two alone, whatever its
  -- sign. The client gives every string some room past its letters (in
  -- EllesmereUI's Expressway at 13 about five units, more than a space), so
  -- the one string can measure less than the two: the number after words
  -- cut short then stands where the one string would set it, and the words
  -- and the number whole measure as the one string they are drawn as.
  f.__gap = B.gap
  -- The island's copy centres the letters where the client lays them out
  -- in the string it shows whole (RV.Span): the words and the number as
  -- one, or either alone; nil where it cannot say (DN.Place then centres
  -- the measured width).
  local island = f.Inner ~= nil
  f.__runL, f.__runR = nil, nil
  if text and countText then
    joined = text .. " " .. countText
    label:SetText(joined)
    local whole = label:GetStringWidth() or 0
    if whole > 0 then f.__gap = whole - wordsW - countW end
    if island then f.__runL, f.__runR = RV.Span(label, joined) end
    label:SetText(text)
  elseif island and text then
    f.__runL, f.__runR = RV.Span(label, text)
  elseif island and countText then
    f.__runL, f.__runR = RV.Span(count, countText)
  end
  f.__wordsText, f.__joinText, f.__joined = text, joined, false
  f.__wordsW, f.__iconW, f.__countW = wordsW, iconW, countW
  f.__shows, f.__noWords = text, not text
  local delete = f.Delete
  delete.Text:SetText(deleteText)
  delete:SetSize(max(Th().TextWidth(delete.Text) + 8, 40), f.__deleteH or RV.BAR.deleteH)
  f.__half = nil
  f.__fitW = nil
  -- The icon's lift follows the words' ink, where there are words.
  f.__lH = nil
end

-- What the words have room for, in a copy `W` wide: the icon before them
-- and the number after them always whole, the words cut short with the
-- client's "..." past the room, by measurement. The small tab at the
-- list's foot (the notch) is never more than half the list wide; the open
-- bar keeps its words clear of the fold sign and of Delete all, by its
-- `pad`, centred, so its room is the list less the wider of its two ends
-- each side. A width of 0 (not laid out yet) cuts nothing. The tab's
-- width (`__chipW`), and the width at which the opening fill has room for
-- the bar's words (`__barChip`), where RV.ApplyBar hands them over.
-- Numbers only; run when the words or the list's width move.
function RV.BarFit(f, W)
  local B = RV.BAR
  local wordsW, iconW, countW = f.__wordsW or 0, f.__iconW or 0, f.__countW or 0
  local lead = (iconW > 0) and (iconW + ((wordsW > 0 or countW > 0) and B.checkGap or 0)) or 0
  local tail = (countW > 0) and (((wordsW > 0) and (f.__gap or B.gap) or 0) + countW) or 0
  local tabW, barW = false, false
  if W > 0 and wordsW > 0 then
    local tabRoom = floor(W / 2 - 2 * B.pad - lead - tail)
    local left = (f.__signX or 0) + (f.__canvas or B.sign) / 2
    local right = Th().Metrics.inset + (f.Delete:GetWidth() or 0)
    local barRoom = floor(W - 2 * (max(left, right) + B.pad) - lead - tail)
    if wordsW > tabRoom then tabW = max(1, tabRoom) end
    if wordsW > barRoom then barW = max(1, barRoom) end
  end
  f.__lead, f.__tail, f.__tabW, f.__barW = lead, tail, tabW, barW
  f.__chipW = math.ceil(lead + (tabW or wordsW) + tail) + 2 * B.pad
  f.__barChip = math.ceil(lead + (barW or wordsW) + tail) + 2 * B.pad
  f.__half = nil
  RV.BarPlace(f, f.__wide or false, true)
end

-- The icon, the words and the number centred as one, the words at the
-- tab's room or the open bar's (`wide`): each lifted so its ink is on the
-- bar's middle (RV.Lifts), the check mark's gap after the icon; the number
-- in one string with whole words, or a space after words cut short, or
-- after the icon. Only where the room it is placed at moves (or `again`:
-- what it says, or its room, moved): a copy whose words fit both rooms is
-- placed once.
function RV.BarPlace(f, wide, again)
  local cut
  if wide then cut = f.__barW else cut = f.__tabW end
  cut = cut or false
  local was = f.__placed
  if not again and was == cut then return end
  local B = RV.BAR
  local label, count, mark = f.Label, f.Count, f.Mark
  RV.Join(f, cut)
  if cut then
    label:SetWidth(cut)
  elseif was then
    label:SetWidth(0)
  end
  f.__placed = cut
  local wordsW, iconW = f.__wordsW or 0, f.__iconW or 0
  local width = (f.__lead or 0) + (cut or wordsW) + (f.__tail or 0)
  local lift = f.__lift or 0
  local x = RV.CentreAt(0, width, f.__shadowX)
  if iconW > 0 then
    mark:ClearAllPoints()
    mark:SetPoint("LEFT", f, "CENTER", x, f.__iconUp or 0)
    x = x + iconW + B.checkGap
  end
  if wordsW > 0 then
    label:ClearAllPoints()
    label:SetPoint("LEFT", f, "CENTER", x, lift)
    count:ClearAllPoints()
    count:SetPoint("LEFT", label, "RIGHT", f.__gap or B.gap, 0)
  else
    count:ClearAllPoints()
    count:SetPoint("LEFT", f, "CENTER", x, lift)
  end
end

-- A copy of the bar painted as the list stands: its type, words, fill, fold
-- sign and the sign's place, each only where it moved. Called on every
-- pass that shows it, so at rest it compares a handful of values and sets
-- nothing.
function RV.PaintBar(panel, f, compact)
  local look = RV.LookOf()
  if look ~= "notch" then return RV.PaintLine(panel, f, compact, look) end
  if f.__look ~= "notch" then RV.NotchParts(f) end
  local T = Th()
  local style = RV.StyleOf()
  local gen = RV.TypeGen()
  if f.__compact ~= compact or f.__style ~= style or f.__gen ~= gen then
    f.__compact, f.__style, f.__gen = compact, style, gen
    RV.BarType(f, compact, style)
    f.__words = nil
    -- The island's inks follow the palette's chrome ink.
    if f.Isle then f.__r = nil end
  end
  -- Its screen pixels (the window scale, the UI scale, the screen).
  RV.PxSet(f, RV.PxOf(f))
  local loc = L()
  local words = RV.WordsOf()
  local custom = (words == "custom") and RV.CustomOf() or false
  local icon = RV.IconOf()
  local n = RV.BarCount(panel)
  local hex = T.InkHex("textDisabled")
  if f.__words ~= words or f.__n ~= n or f.__loc ~= loc or f.__custom ~= custom or f.__icon ~= icon
     or f.__dimHex ~= hex then
    f.__words, f.__n, f.__loc, f.__custom, f.__icon, f.__dimHex = words, n, loc, custom, icon, hex
    RV.BarText(f, loc, words, n, style, custom, icon)
  end
  -- The lifts, for the bar's height (the island's band) with no foot.
  local H = f.__isleBand or f:GetHeight() or 0
  if H <= 0 then H = compact and RV.BAR.band or RV.BAR.bandL end
  if not RV.Lifted(f, H, 0) then
    RV.Lifts(f, H, 0)
    f.__fitW = nil
  end
  local gr, gg, gb = RV.GroundColor(panel)
  local r, g, b = RV.BarRGB(panel, gr, gg, gb)
  if f.__r ~= r or f.__g ~= g or f.__b ~= b then
    f.__r, f.__g, f.__b = r, g, b
    -- The island's inks; its room's texture is its shadow (below).
    if f.Isle then ns.DividerNotch.Ink(f, r, g, b) else f.Fill:SetColorTexture(r, g, b, RV.BAR.groundA) end
  end
  -- The island's shadow, in Shadow color, on the same ground.
  if f.Isle then ns.DividerNotch.Shade(panel, f, gr, gg, gb) end
  local folded = RV.Folded(panel)
  if f.__folded ~= folded then
    f.__folded = folded
    if f.Isle then
      -- The island's fold sign turns a quarter on a spring
      -- (Core/DividerNotch.lua).
      ns.DividerNotch.Sign(f, not folded)
    else
      local c = folded and RV.SIGN_SHUT or RV.SIGN_OPEN
      local sign = f.Sign
      sign:SetTexCoord(c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8])
      -- 14 x 24 of the canvas's 32: pointing right, or turned to point down.
      local k = (f.__canvas or RV.BAR.sign) / 32
      if folded then sign:SetSize(14 * k, 24 * k) else sign:SetSize(24 * k, 14 * k) end
    end
  end
  -- (A window style's own place for its mark: the Blizzard style's `__pbSignX`,
  -- nil in every other look.)
  local x = f.__pbSignX or panel._barSignX or (T.Metrics.inset + 4)
  if f.__signX ~= x then
    f.__signX = x
    f.Sign:ClearAllPoints()
    f.Sign:SetPoint("CENTER", f.Inner or f, "LEFT", x, 0)
  end
  -- The words' room, where the words, the list's width or the fold sign's
  -- place moved: the island's own rule on its copy (Core/DividerNotch.lua).
  local W = (f.__wOf or f):GetWidth() or 0
  if f.__fitW ~= W or f.__fitX ~= x then
    f.__fitW, f.__fitX = W, x
    if f.Isle then ns.DividerNotch.Fit(f, W) else RV.BarFit(f, W) end
  end
end

-- How open a copy stands, `e` from 0 (the notch: the fill as wide as the
-- words) to 1 (the bar, edge to edge): the fill's width, growing out of both
-- sides of the notch; the words at the bar's room once the fill has room
-- for them there, at the tab's before (RV.BarFit); the fold sign and Delete
-- all, over the second half; and the pointer taken only over the fill.
-- Numbers only, each set where it moved: every frame of a move comes here,
-- and makes nothing.
function RV.ApplyBar(f, e)
  -- The island's copy draws its own shape (Core/DividerNotch.lua).
  if f.Isle and f.__look == "notch" then return ns.DividerNotch.Apply(f, e) end
  -- As wide as the list it stands in (the list's own width, set where the
  -- window lays it out), or its own where it is sized itself.
  local W = (f.__wOf or f):GetWidth() or 0
  local chip = f.__chipW or 0
  if chip > W then chip = W end
  local half = (chip + (W - chip) * e) / 2
  if f.__half ~= half or f.__W ~= W then
    f.__half, f.__W = half, W
    local fill = f.Fill
    fill:ClearAllPoints()
    fill:SetPoint("TOPLEFT", f, "TOP", -half, 0)
    fill:SetPoint("BOTTOMRIGHT", f, "BOTTOM", half, 0)
    local side = max(0, W / 2 - half)
    f:SetHitRectInsets(side, side, 0, 0)
  end
  local wide = 2 * half >= (f.__barChip or 0)
  if f.__wide ~= wide then
    f.__wide = wide
    RV.BarPlace(f, wide)
  end
  local late = (e <= 0.5) and 0 or min(1, (e - 0.5) * 2)
  if f.__late ~= late then
    f.__late = late
    f.Sign:SetAlpha(late)
    f.Delete:SetAlpha(late)
    local live = late >= 1
    if f.__live ~= live then
      f.__live = live
      f.Delete:EnableMouse(live)
    end
  end
end

-- Where the fold sign stands: centred on the read dot's column, read off a
-- row the pass just placed, so it follows the arrangement and the row size
-- as the rows do; kept on the panel for a pass that places no row. With the
-- dot hidden, a little in from the row's edge. The dot's width as the row
-- draws it (`_barDotW`), Hairline's and Full row's sign's. And where
-- Hairline's and Full row's own content starts (`_barIconX`): where the
-- row's item icon
-- starts, so the bar keeps the row's step from its dot to its icon; with
-- the icon hidden or standing before the dot, where the row's first column
-- after the dot starts (its sender, else its subject); with none of those
-- on the left, nil (RV.PaintLine then keeps the look's own step from the
-- sign).
function RV.BarLanes(panel, row)
  local dot = row and row.Indicator
  local x = Th().Metrics.inset + 4
  local w = ROW_INDICATOR - 1
  if dot and dot:IsShown() and dot.__pbAt == 1 then
    w = dot:GetWidth() or w
    x = dot.__pbAtX + w / 2
  end
  panel._barSignX, panel._barDotW = x, w
  local start
  if row then
    local parts = RV.LANE_PARTS
    for i = 1, #parts do
      local r = row[parts[i]]
      local at = r and r.__pbAt
      if r and r:IsShown() and (at == 1 or at == 3) and r.__pbAtX > x then
        start = r.__pbAtX
        break
      end
    end
  end
  panel._barIconX = start
end
-- The row's parts the bar's content may start at, in their order.
RV.LANE_PARTS = { "Icon", "Sender", "Subject" }

-- A copy put back into the notch's look from another: the parts only the
-- other looks draw put away, the outline back, and everything the notch's
-- paint remembers forgotten, so its next paint and move set each part
-- again exactly as a copy that was never anything else.
function RV.NotchParts(f)
  f.__look = "notch"
  f.SignH:Hide()
  f.SignV:Hide()
  f.Rule:Hide()
  f.Fill:Show()
  local edges = f.Edges
  for i = 1, #edges do edges[i]:Show() end
  f.Sign:Show()
  f.__compact, f.__style, f.__gen, f.__words, f.__folded, f.__signX = nil, nil, nil, nil, nil, nil
  f.__fitW, f.__fitX, f.__half, f.__W, f.__wide, f.__late, f.__live, f.__fadeE = nil, nil, nil, nil, nil, nil, nil, nil
  f.__r, f.__deleteH = nil, nil
  f.__deleteInk = "textDisabled"
  -- The island's copy: its room, outline and shape as its drawing sets them.
  if f.Isle then ns.DividerNotch.Reset(f) end
end

-- Hairline and Full row: a copy put into `look` and the row size (and the
-- palette, for its inks): the look's size for the words, the number and
-- Delete all, the fold sign's ink; Hairline's height measured in that font
-- (RV.LineBand); the fill edge to edge, a faint top edge on the copy at
-- the list's foot (the rows pass under it), Delete all at the right whole
-- and live, as tall as the bar at most; the island's outline and fold sign
-- away. Only when one of those moves; RV.PaintLine does the rest.
function RV.LineType(f, look, compact)
  local T = Th()
  local M = T.Metrics
  local B = RV.LINE
  f.__look = look
  local size = RV.LOOKS[look].size
  local shared = T._sharedTheme
  if shared and type(shared.BindFont) == "function" then
    shared.BindFont(f.Label, size)
    shared.BindFont(f.Count, size)
    shared.BindFont(f.Delete.Text, size)
  end
  if look == "hairline" then B.now = RV.LineBand(f.Label) end
  T.SetColor(f.Label, "textSecondary")
  T.SetColor(f.Count, "textSecondary")
  T.SetColor(f.Mark, "textSecondary")
  T.SetColor(f.SignH, "textSecondary")
  T.SetColor(f.SignV, "textSecondary")
  f.__deleteInk = "textSecondary"
  T.SetColor(f.Delete.Text, f.Delete.__hot and "negative" or "textSecondary")
  T.SetColor(f.Rule, "textSecondary")
  f.Rule:SetAlpha(B.ruleA)
  local edges = f.Edges
  for i = 1, #edges do edges[i]:Hide() end
  if f.__pinned then
    T.FillChrome(edges[1], RV.BAR.edgeA)
    edges[1]:Show()
  end
  f.Sign:Hide()
  f.SignH:Show()
  f.Rule:Show()
  local fill = f.Fill
  fill:ClearAllPoints()
  fill:SetAllPoints()
  f:SetHitRectInsets(0, 0, 0, 0)
  local delete = f.Delete
  delete:ClearAllPoints()
  delete:SetPoint("RIGHT", f, "RIGHT", -M.inset, 0)
  delete.Text:ClearAllPoints()
  f.__deleteH = min(RV.BAR.deleteH, RV.BarHeight(compact))
  delete:SetHeight(f.__deleteH)
  delete:SetAlpha(1)
  delete:EnableMouse(true)
  f.__compact, f.__words, f.__sign, f.__lineX, f.__fitW, f.__tint, f.__r = compact, nil, nil, nil, nil, nil, nil
  f.__half, f.__W, f.__wide, f.__late, f.__live, f.__fadeE, f.__signX = nil, nil, nil, nil, nil, nil, nil
  f.__lH = nil
  if f.__pbDress then f.__pbDress(f) end
end

-- A copy typed for `look` and the row size, where the type, the row size or
-- the palette moved: before anything reads the look's height (the
-- virtualiser's pass, the options' drawing).
function RV.LineReady(f, look, compact)
  local gen = RV.TypeGen()
  if f.__look ~= look or f.__compact ~= compact or f.__gen ~= gen then
    f.__gen = gen
    RV.LineType(f, look, compact)
  end
end

-- Hairline's and Full row's icon, words and number, from `x`, left to
-- right, each lifted so its ink is on the middle of all the bar shows
-- (RV.Lifts): the icon, the words at their room (`f.__lineCut`) with the
-- number in one string, or the number a space after words cut short; Delete
-- all at the right on the same middle; the rule from the last of them to
-- Delete all, on the words' ink.
function RV.LinePlace(f, x)
  local B, M = RV.BAR, Th().Metrics
  local label, count, mark = f.Label, f.Count, f.Mark
  local wordsW, iconW, countW = f.__wordsW or 0, f.__iconW or 0, f.__countW or 0
  local cut = f.__lineCut or false
  RV.Join(f, cut)
  if cut then
    label:SetWidth(cut)
  elseif f.__placed then
    label:SetWidth(0)
  end
  f.__placed = cut
  local lift = f.__lift or 0
  local x0 = x
  if iconW > 0 then
    mark:ClearAllPoints()
    mark:SetPoint("LEFT", f, "LEFT", x, f.__iconUp or 0)
    x = x + iconW + B.checkGap
  end
  if wordsW > 0 then
    label:ClearAllPoints()
    label:SetPoint("LEFT", f, "LEFT", x, lift)
  end
  if countW > 0 then
    count:ClearAllPoints()
    if wordsW > 0 then
      count:SetPoint("LEFT", label, "RIGHT", f.__gap or B.gap, 0)
    else
      count:SetPoint("LEFT", f, "LEFT", x, lift)
    end
  end
  local delete = f.Delete
  delete.Text:SetPoint("RIGHT", delete, "RIGHT", 0, f.__liftD or 0)
  -- The rule from the last of them, on the words' ink: a whole unit's row,
  -- from either end's middle.
  if f.Rule:IsShown() then
    local rule = f.Rule
    local stop = x0 + (f.__lead or 0) + (cut or wordsW) + (f.__tail or 0)
    local y = f.__ruleY or 0
    rule:ClearAllPoints()
    rule:SetPoint("TOPLEFT", f, "LEFT", ceil(stop) + M.gap, y)
    rule:SetPoint("TOPRIGHT", delete.Text, "LEFT", -M.gap, y - (f.__liftD or 0))
  end
end

-- Hairline's and Full row's fold sign, "+" (`plus`) or "-": as wide as the
-- rows' read dot as they draw it (`w`), centred on its middle (`sx`), so
-- the "+" spans the dot's own columns; its strokes as heavy as the words'
-- stems, in whole pixels of the dot's parity, so each stands on the
-- middle; its ink on the middle of all the bar shows (RV.Lifts' height
-- and foot), on whole units, level with the capitals where two are as
-- near. The "-" is the "+"'s crossbar. Only where it moved.
function RV.SignPlace(f, plus, sx, w)
  local face, size = RV.FaceOf(f.Label)
  local one = Th().OnePixel(f)
  local wide = floor(w / one + 0.5)
  local exact = face[6] * size / one
  local s = floor(exact + 0.5)
  if (wide - s) % 2 ~= 0 then s = (exact >= s) and (s + 1) or (s - 1) end
  -- A third of the sign at most (a display face's wide stems), at least a pixel.
  while s > 1 and s * 3 > wide do s = s - 2 end
  if s < 1 then s = s + 2 end
  s = s * one
  -- Its top on a whole screen pixel (the copy's `__k`).
  local px = f.__k or 1
  local mid = ((f.__lH or 0) + (f.__lDy or 0)) / 2
  local c = (f.__capC or mid) * px
  local want = (mid - w / 2) * px
  local top = floor(want)
  if top ~= want and math.abs(top + 1 + w * px / 2 - c) < math.abs(top + w * px / 2 - c) then top = top + 1 end
  top = top / px
  local left, k = sx - w / 2, (w - s) / 2
  local bar, stem = f.SignH, f.SignV
  bar:ClearAllPoints()
  bar:SetPoint("TOPLEFT", f, "TOPLEFT", left, -(top + k))
  bar:SetSize(w, s)
  if plus then
    stem:ClearAllPoints()
    stem:SetPoint("TOPLEFT", f, "TOPLEFT", left + k, -top)
    stem:SetSize(s, w)
  end
  stem:SetShown(plus)
  -- A window style's own mark in the strokes' place (the Blizzard style's;
  -- nil in every other look).
  if f.__pbSign then f.__pbSign(f, not plus) end
end

-- Hairline or Full row painted as the list stands: its look, words, fill
-- and fold sign, each only where it moved. Called on every pass that shows
-- it, so at rest it compares a handful of values and sets nothing. The copy
-- at the foot (`f.__pinned`) always stands on the bar's fill, where rows
-- pass under it; the one in its place only where a colour is chosen, on
-- the list's own ground otherwise. Under the copy at the foot, and under
-- the bar in its place while it stands on the view's foot (`__footUnder`),
-- the foot is part of the bar, so its content stands on the middle of
-- both. The fold sign stands on the rows' read dot, as wide as it
-- (RV.BarLanes, RV.SignPlace): "+" while the copy at the foot stands for
-- the bar, or the finished mail is folded; "-" over it unfolded. The
-- content starts where the rows' icons do.
function RV.PaintLine(panel, f, compact, look)
  local T = Th()
  local M = T.Metrics
  RV.LineReady(f, look, compact)
  RV.PxSet(f, RV.PxOf(f))
  local loc = L()
  local words = RV.WordsOf()
  local custom = (words == "custom") and RV.CustomOf() or false
  local icon = RV.IconOf()
  local n = RV.BarCount(panel)
  local hex = T.InkHex("textDisabled")
  if f.__words ~= words or f.__n ~= n or f.__loc ~= loc or f.__custom ~= custom or f.__icon ~= icon
     or f.__dimHex ~= hex then
    f.__words, f.__n, f.__loc, f.__custom, f.__icon, f.__dimHex = words, n, loc, custom, icon, hex
    RV.BarText(f, loc, words, n, "quiet", custom, icon)
    f.__lineX = nil
  end
  -- The bar's height (a copy sized by a drawing of its own says its own).
  local H = f.__barH or RV.BarHeight(compact)
  local dy = (f.__pinned or f.__footUnder) and (f.__footH or RV.FootH()) or 0
  if not RV.Lifted(f, H, dy) then
    RV.Lifts(f, H, dy)
    f.__lineX, f.__sign = nil, nil
  end
  -- The fill: the bar's colour (the list's ground under Neutral).
  local tint = RV.Tinted()
  local filled = f.__pinned or tint
  if filled then
    local r, g, b = RV.BarRGB(panel)
    if f.__r ~= r or f.__g ~= g or f.__b ~= b then
      f.__r, f.__g, f.__b = r, g, b
      f.Fill:SetColorTexture(r, g, b, RV.BAR.groundA)
    end
  end
  if f.__tint ~= filled then
    f.__tint = filled
    f.Fill:SetShown(filled and true or false)
  end
  local plus = (f.__pinned or RV.Folded(panel)) and true or false
  local sx = panel._barSignX or (M.inset + 4)
  local dotW = panel._barDotW or (ROW_INDICATOR - 1)
  if f.__sign ~= plus or f.__signX ~= sx or f.__signW ~= dotW then
    f.__sign, f.__signX, f.__signW = plus, sx, dotW
    RV.SignPlace(f, plus, sx, dotW)
  end
  -- Where the content starts: where the rows' icons start, else past the
  -- fold sign by the look's own room.
  local x = panel._barIconX or (M.inset + RV.LOOKS[look].fold)
  -- The words' room: the row less where they start, the icon and the
  -- number, Delete all and the least of the rule; cut short past it.
  local W = (f.__wOf or f):GetWidth() or 0
  if f.__lineX ~= x or f.__fitW ~= W then
    f.__lineX, f.__fitW = x, W
    local wordsW, iconW, countW = f.__wordsW or 0, f.__iconW or 0, f.__countW or 0
    local lead = (iconW > 0) and (iconW + ((wordsW > 0 or countW > 0) and RV.BAR.checkGap or 0)) or 0
    local tail = (countW > 0) and (((wordsW > 0) and (f.__gap or RV.BAR.gap) or 0) + countW) or 0
    local deleteW = max(f.Delete:GetWidth() or 0, tonumber((f.Delete.Text:GetStringWidth())) or 0)
    local room = floor(W - x - lead - tail - M.inset - deleteW - 2 * M.gap - RV.LINE.ruleMin)
    f.__lineCut = (W > 0 and wordsW > 0 and wordsW > room) and max(1, room) or false
    f.__lead, f.__tail = lead, tail
    RV.LinePlace(f, x)
  end
end

-- The bar's copy at the list's foot, for Hairline and Full row, while its
-- place is below the view: in a long inbox it is the one sign that
-- finished mail is waiting, and it has to be seen without scrolling down
-- to find out. The moment the bar's own place is in view it stands down
-- and the bar in its place is drawn there. `at`: the bar's place (nil for
-- none), `height`: the bar's (Hairline's thin one, or a row's). Answers
-- whether it stands.
function RV.UpdatePin(panel, at, offset, viewport, stride, height, compact, pad)
  local pin = panel.DividerPin
  if not pin then return false end
  local foot = pin.Foot
  -- Done mail on the floor: the bar's place stands `pad` lower (RV.BarAt).
  pad = pad or 0
  -- The foot fills the list's bottom margin under whichever copy of the
  -- bar is standing on the view's foot -- this one, or the one in its
  -- place at the very end -- so the bar is one height either side of the
  -- hand-over.
  local slotBottom = at and ((at - 1) * stride + pad + height) or 0
  local viewBottom = offset + viewport
  -- Handed over within half a unit of its place, so the bar does not move.
  if not at or viewport <= 0 or slotBottom <= viewBottom + 0.5 then
    if pin.__up then
      pin.__up = false
      pin:Hide()
    end
    if foot then
      local on = RV.OnFoot(at, offset - pad, viewport, stride, height)
      if on then RV.PaintFoot(panel, foot) end
      if foot.__up ~= on then
        foot.__up = on
        foot:SetShown(on)
      end
    end
    return false
  end
  -- Exactly the bar's height, as the bar in its place is, so it hands over
  -- without moving or changing size.
  RV.PaintBar(panel, pin, compact)
  -- In the list itself, a sibling of the rows a few levels above them,
  -- placed at the view's foot on every pass: outside the list it was drawn
  -- under the rows whatever its own level said, and not clipped as they are.
  local child = panel.MailListChild
  local y = -(viewBottom - height)
  if pin.__y ~= y or pin.__h ~= height then
    pin.__y, pin.__h = y, height
    pin:ClearAllPoints()
    pin:SetPoint("TOPLEFT", child, "TOPLEFT", 0, y)
    pin:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, y)
    pin:SetHeight(height)
  end
  local level = child:GetFrameLevel() + 8
  if pin.__level ~= level then
    pin.__level = level
    pin:SetFrameLevel(level)
  end
  if not pin.__up then
    pin.__up = true
    pin:Show()
  end
  if foot then
    RV.PaintFoot(panel, foot)
    if not foot.__up then
      foot.__up = true
      foot:Show()
    end
  end
  return true
end

-- Whether the bar in its place stands on the view's foot, within half a
-- unit (the list's end): the foot is under it then.
function RV.OnFoot(at, offset, viewport, stride, height)
  if not at or viewport <= 0 then return false end
  return math.abs((at - 1) * stride + height - offset - viewport) <= 0.5
end

-- The foot under the copy at the foot: the bar's fill, as its copy wears it.
function RV.PaintFoot(panel, foot)
  local r, g, b = RV.BarRGB(panel)
  if foot.__r ~= r or foot.__g ~= g or foot.__b ~= b then
    foot.__r, foot.__g, foot.__b = r, g, b
    foot.Fill:SetColorTexture(r, g, b, RV.BAR.groundA)
  end
end

-- The copy at the foot and its foot put away (the notch's look, no bar).
function RV.PinOff(panel)
  local pin = panel.DividerPin
  if not pin then return end
  if pin.__up then
    pin.__up = false
    pin:Hide()
  end
  local foot = pin.Foot
  if foot and foot.__up then
    foot.__up = false
    foot:Hide()
  end
end

-- A click on the bar's copy at the foot (the notch, or Hairline's and Full
-- row's whole copy): to the finished mail, unfolding it where it was
-- folded, the list gliding to the bar's place (Core/DividerNotch.lua, a
-- pass of the list each frame as a drag of the scroll bar is).
function RV.GoToBar(panel)
  if RV.Arranging(panel) then return end
  -- The glide brings other rows under the pointer (RV.ShutArm).
  RV.ShutArm(panel)
  if RV.Folded(panel) then
    RV.RideMark(panel, false)
    RV.SetFolded(false, panel)
    CT.RefreshMailList(panel)
  end
  local at = panel._dividerAt
  if not at then return end
  -- Its place on screen, under the line and its rows (RV.Slot).
  at = RV.PlaceOf(panel, at)
  local scroll = panel.MailListScroll
  local _, _, stride = RowMetrics()
  local listed = #((panel._preview and panel._pvList) or panel._filtered) + (panel._remExtra or 0)
  local maxScroll = max(0, RV.ContentHeight(panel, listed, stride) - (scroll:GetHeight() or 0))
  local to = min((at - 1) * stride, maxScroll)
  local DN = ns.DividerNotch
  if DN then return DN.Glide(panel, to) end
  scroll:SetVerticalScroll(to)
  CT.RebindRows(panel)
end

-- What Core/DividerNotch.lua reads of the bar: made once, at load.
-- And the options' drawing of the window (Core/OptionsPanel.lua), which
-- draws the bar with these too.
-- (The drawing's bar is the island's own height: RV.IsleHeight. The list's
-- copy reads the island's from IsleHeight, and its floor and whether the
-- list is on whole rows from Floor and Grid.)
CT.BarParts = {
  Folded = RV.Folded, Paint = RV.PaintBar, Apply = RV.ApplyBar, BarHeight = RV.IsleHeight,
  IsleHeight = RV.IsleHeight, Grid = RV.Grid, isle = RV.BAR.band, isleL = RV.BAR.bandL,
  mix = RV.BAR.mix, Look = RV.LookOf, Ground = RV.GroundColor,
  BarSlot = RV.BarSlotOf, Tip = RV.WordsTip, TipOff = RV.WordsTipOff,
  pad = RV.BAR.pad, gap = RV.BAR.gap, checkGap = RV.BAR.checkGap, edgeA = RV.BAR.edgeA, groundA = RV.BAR.groundA,
  signShut = RV.SIGN_SHUT, signOpen = RV.SIGN_OPEN,
  Join = RV.Join, LineReady = RV.LineReady, CentreAt = RV.CentreAt,
  -- Where the client lays a string's letters out (What's new's placard too).
  Span = RV.Span,
  -- A string's face and size (What's new's game headings), and where its
  -- line and baseline stand (the options' button icons).
  FaceOf = RV.FaceOf, LineAt = RV.LineAt,
}

-------------------------------------------------------------
-- Mail rows :: the virtualiser
--
-- Only the rows the viewport can show are materialised. The pool therefore
-- never grows past one screenful however large the inbox is, and a refresh is a
-- re-bind of frames that already exist rather than a rebuild.
-------------------------------------------------------------

-- The bar over the read mail stands in a slot shorter than a row's pitch
-- (RV.BAR), so every row after it stands `lift` units higher: the one term
-- the bar adds to the rows' arithmetic. -> the bar's place in the list on
-- screen and that lift; nil and 0 with no bar in it (History, another
-- character's box, no finished mail listed). The rows' places and the
-- list's height both read it here.
--
-- Done mail rests on the list's floor (s41, D02): where the whole list is
-- shorter than the view, the room left over goes between the mail to
-- collect and the bar, so the bar, its letters and anything after them end
-- on the view's foot. That room is the pad: the view less the list, never
-- below 0, one subtraction a pass. The bar's place and every entry after
-- it stand pad lower, so the lift handed back is the bar's lift less the
-- pad (every sum after the bar already adds it); the pad itself, for the
-- bar's own place, comes third; and the pad at rest fourth, which the
-- list's height adds (RV.ContentHeight: a list that fits is exactly the
-- view, nothing to scroll). While the bar is the island at the foot (the
-- hold, or the Island look folded: RV.Island) nothing is placed under it
-- and the pad is 0. During a ride (RV.RideStep: the bar and its letters
-- rising from the foot or sinking under it) the pad drawn is the ride's;
-- the list's height stays the rest's.
function RV.BarAt(panel, compact, stride)
  if panel.viewMode == VIEW_HISTORY or AV.Active(panel) then return nil, 0, 0, 0 end
  local at = panel._dividerAt
  local list = (panel._preview and panel._pvList) or panel._filtered
  if not (at and list and list[at] == DIVIDER) then
    -- No bar, no ride: what a ride kept listed goes at the next refresh.
    if panel._padRide then
      panel._padRide, panel._padRideX, panel._padRideV, panel._padRideTo = nil, nil, nil, nil
    end
    if panel._sinking then
      panel._sinking = nil
      RequestRefresh(panel)
    end
    return nil, 0, 0, 0
  end
  -- Hairline's height is its font's: the bar typed before it is read.
  if panel.Divider and RV.LookOf() ~= "notch" then RV.LineReady(panel.Divider, RV.LookOf(), compact) end
  -- Its place on screen: under the line and the remembered rows, where
  -- the list has them (RV.Slot).
  if (panel._remExtra or 0) > 0 then at = RV.PlaceOf(panel, at) end
  local lift = stride - RV.BarSlotOf(compact)
  local rest = 0
  if not RV.Island(panel) then
    rest = (panel.MailListScroll:GetHeight() or 0)
      - (RV.ListHeight(#list + (panel._remExtra or 0), stride) - lift)
    if rest < 0 then rest = 0 end
  end
  local pad = panel._padRide or rest
  return at, lift - pad, pad, rest
end

-- The list's content: `listed` entries at this pitch, less the bar's lift
-- while the bar is one of them, so it ends where its last row (or the bar,
-- last) ends and no air is left under it at the scroll's end; and the pad
-- at rest (RV.BarAt), so a list that fits is the view's height. The child's
-- height and every sum of the scroll's end read it.
-- The bar standing as the island at the foot (RV.Island) and the list's last
-- entry: its slot is not the list's. The island stands over the rows at the
-- view's foot wherever the list is scrolled, so at a long list's end, as at
-- its top, the last row's foot is on the view's foot with the island over it,
-- where its empty slot was kept under the last row (an empty band behind the
-- island, and air under the last row a little short of the end). Only ever
-- down to the view's height: a list that fits stays as it was, and one that
-- scrolled only by that slot no longer scrolls.
function RV.ContentHeight(panel, listed, stride)
  local compact = RowMetrics()
  local at, lift, pad, rest = RV.BarAt(panel, compact, stride)
  local h = max(0, RV.ListHeight(listed, stride) - lift - pad + rest)
  if at == listed then
    local view = panel.MailListScroll:GetHeight() or 0
    if h > view and RV.Island(panel) then h = max(view, h - RV.BarSlotOf(compact)) end
  end
  return h
end

-- Whether the bar stands as the island at the list's foot whatever its
-- place: the hold (RV.HoldBar), and in the Island look the bar folded
-- (s41, D03: shut is always the island at the foot, open always the bar on
-- its letters), but not while its letters are still sinking under it.
function RV.Island(panel)
  if panel._barHeldNow then return true end
  return (RV.LookOf() == "notch" and not panel._sinking and RV.Folded(panel)) and true or false
end

-- The ride (s41, D02/D03): a fold, an unfold or the hold let go moves the
-- bar and its letters as one piece, the pad drawn from where the bar stood
-- to where it now rests, on DN.FLY on the bar's own driver
-- (Core/DividerNotch.lua's DN.Tick, one pass of the list a frame), never
-- while the list is scrolled. Called before the fold changes: where the bar
-- stands now (its place, or the view's foot for the island), and on a
-- fold, where it will rest: the island's place under the floor, or the bar
-- on the floor with no letters under it; its letters stay listed until the
-- ride lands (`_sinking`). An Island look's fold in a scrolled list flies
-- the bar to the foot instead (DN.Update's flight).
function RV.RideMark(panel, folding)
  -- Whatever comes up under the pointer now takes no click yet (RV.ShutArm).
  RV.ShutArm(panel)
  panel._rideFrom, panel._padRideTo = nil, nil
  if not folding then panel._sinking = nil end
  local scroll = panel.MailListScroll
  local view = scroll and scroll:GetHeight() or 0
  local compact, _, stride = RowMetrics()
  local at, lift, pad = RV.BarAt(panel, compact, stride)
  if not at or view <= 0 then return end
  local island = RV.Island(panel)
  if (scroll:GetVerticalScroll() or 0) > 0.5 then
    if folding and not island and RV.LookOf() == "notch" then panel._barFly = true end
    return
  end
  local top = (at - 1) * stride
  local from = island and view or (top + pad)
  if folding then
    local to
    if RV.LookOf() == "notch" then
      to = view + RV.BarHeight(compact)
    else
      -- (The line and its rows stand over the bar: `at` counts them.)
      to = top + max(0, view - (RV.ListHeight(at, stride) - lift - pad))
    end
    if math.abs(to - from) < 0.5 then return end
    panel._padRideTo = to - top
    panel._sinking = true
  end
  panel._rideFrom = from
end

-- The pass after a fold, an unfold or the hold let go (UpdateVisibleRows):
-- the ride set going from where RV.RideMark found the bar, where that is
-- not where it rests.
function RV.RideBegin(panel, compact, stride, offset)
  local from = panel._rideFrom
  panel._rideFrom = nil
  local at, _, _, rest = RV.BarAt(panel, compact, stride)
  local s = at and (from - (at - 1) * stride)
  local to = panel._padRideTo or rest
  if not at or offset > 0.5 or math.abs(s - to) < 0.5 then
    panel._padRide, panel._padRideX, panel._padRideV, panel._padRideTo = nil, nil, nil, nil
    if panel._sinking then
      panel._sinking = nil
      RequestRefresh(panel)
    end
    return
  end
  -- A ride under way keeps its pace.
  if not panel._padRide then panel._padRideV = 0 end
  panel._padRideX, panel._padRide = s, s
  local DN = ns.DividerNotch
  if DN and DN.Start then DN.Start(panel) end
end

-- One frame of the ride (DN.Tick): the pad a spring's step nearer where it
-- rests, drawn on whole units from there. -> whether it still moves, and
-- whether the pad drawn moved (the tick then makes the pass).
function RV.RideStep(panel, dt)
  local x = panel._padRideX
  if not x then
    RV.RideEnd(panel)
    return false, false
  end
  local compact, _, stride = RowMetrics()
  local at, _, _, rest = RV.BarAt(panel, compact, stride)
  if not at then return false, false end
  local DN = ns.DividerNotch
  local to = panel._padRideTo or rest
  local v
  x, v = DN.Spring(x, panel._padRideV or 0, to, DN.FLY, dt)
  if math.abs(x - to) < DN.LAND_Y and math.abs(v) < DN.LAND_YV then
    RV.RideEnd(panel)
    return false, false
  end
  panel._padRideX, panel._padRideV = x, v
  local drawn = to + floor(x - to + 0.5)
  if drawn == panel._padRide then return true, false end
  panel._padRide = drawn
  return true, true
end

-- The ride landed (or the list hidden mid-ride): the pad at rest, and the
-- letters a fold kept listed while they sank let go.
function RV.RideEnd(panel)
  local was = panel._padRide ~= nil
  panel._padRide, panel._padRideX, panel._padRideV, panel._padRideTo = nil, nil, nil, nil
  if panel._sinking then
    panel._sinking = nil
    if panel:IsVisible() then CT.RefreshMailList(panel) else RequestRefresh(panel) end
  elseif was and panel:IsVisible() then
    CT.RebindRows(panel)
  end
end
function RV.RidePass(panel) CT.RebindRows(panel) end
CT.BarParts.RideStep, CT.BarParts.RideEnd, CT.BarParts.RidePass = RV.RideStep, RV.RideEnd, RV.RidePass

-- The list's words ("Nothing to collect.") over a list whose first entry is
-- the bar: shown while the bar is the island, or while its top stands
-- below them (s41, D02: the gap over Done mail on the floor; covered as the
-- bar rides up past them). Not over a search, whose words would be the
-- search's, nor over Preview mail. The refresh shows them by the same
-- answer (panel._floorWords). `top`: the bar's top in the view.
function RV.FloorWords(panel, at, island, top)
  if at ~= 1 or panel._preview or Searching(panel) then
    panel._floorWords = nil
    return
  end
  local words = island
  if not words then
    local scroll, empty = panel.MailListScroll, panel.Empty
    local st, eb = scroll:GetTop(), empty:GetBottom()
    local foot
    if st and eb then
      foot = (st * scroll:GetEffectiveScale() - eb * empty:GetEffectiveScale()) / scroll:GetEffectiveScale()
    else
      local _, _, stride = RowMetrics()
      foot = stride
    end
    words = top >= foot
  end
  if words ~= panel._floorWords then
    panel._floorWords = words
    panel.Empty:SetShown(words)
  end
end

-- The view resized (the list's OnSizeChanged): the pad follows the view, so
-- a list with its bar in it is made as tall as its content again before
-- the pass, and Done mail rides the floor.
function RV.FloorFit(panel)
  local compact, _, stride = RowMetrics()
  if not RV.BarAt(panel, compact, stride) then return end
  local list = (panel._preview and panel._pvList) or panel._filtered
  local h = max(RV.ContentHeight(panel, #list + (panel._remExtra or 0), stride), 1)
  local child = panel.MailListChild
  if math.abs((child:GetHeight() or 0) - h) > 0.01 then child:SetHeight(h) end
end

local function UpdateVisibleRows(panel)
  -- A pass a collect run's refresh makes may leave rows as they are
  -- (RV.SKIP); any other binds every row in full, and so does the next
  -- pass if this one binds none.
  local skip = panel._skipPass
  panel._skipPass = nil
  if not skip then
    RV.SKIP.gen = RV.SKIP.gen + 1
    if RV.SKIP.why then RV.Why("pass") end
  end
  -- While the bag is drawn in the list's place (Core/BagView.lua) the list
  -- is out of sight and its rows are not bound: the bag binds them once as
  -- the list comes back (BV.Refresh, CT.RebindRows). Only the stride is
  -- kept, which a scroll offset is read against (CT.ApplyRowLayout).
  local Bag = ns.BagView
  if Bag and Bag.Active(panel) then
    local _, _, stride = RowMetrics()
    if AV.Active(panel) or panel.viewMode == VIEW_HISTORY then stride = COMPACT_ROW_HEIGHT + ROW_GAP end
    panel._rowStride = stride
    return
  end
  -- Timed, with the rows it binds, while an open is being measured or a
  -- collect run recorded (Postbox.lua, 5b); nil otherwise.
  local perf = ns.Perf
  local perfAt = perf and (perf.cur or perf.run) and perf.Begin and perf.Begin()
  -- While the arrange mode is open over this tab its column header stands on
  -- the lanes this pass publishes (Core/Arrange.lua): told before, so a pass
  -- that places no one-line row leaves none, and after.
  local A = ns.Arrange
  local arranging = A ~= nil and A.host ~= nil and A.host.owner == panel
  if arranging and A.ListPlacing then A.ListPlacing(panel) end
  -- Alt's marks are watched for only while the inbox's own list is what is
  -- on screen, and end with it (RV.Marks).
  RV.Marks.Sync(panel)
  -- Another character's box takes the list: its own rows, and none of these.
  local away = AV.Active(panel)
  if away then AV.UpdateRows(panel) else AV.HideRows(panel) end
  local historyView = (panel.viewMode == VIEW_HISTORY) and not away
  if historyView then
    HV.UpdateHistoryRows(panel)
  else
    for i = 1, #panel._hrows do
      panel._hrows[i].entry = nil
      panel._hrows[i]:Hide()
    end
    HV.HideHeads(panel)
  end
  local compact, height, stride = RowMetrics()
  -- The stride this pass laid the list out at. Read by CT.ApplyRowLayout, which
  -- has to convert a scroll offset taken under one stride into the same place
  -- under the other; nothing else may write it.
  panel._rowStride = stride
  local filtered, filteredDone = panel._filtered, panel._filteredDone
  -- Preview mail's own list (RV.PreviewList), in the inbox's place.
  if panel._preview and panel._pvList then filtered, filteredDone = panel._pvList, panel._pvDone end
  local scroll = panel.MailListScroll
  local viewport = scroll:GetHeight() or 0
  local offset = scroll:GetVerticalScroll() or 0

  -- The bar's place and its lift (RV.BarAt). `split` is where the rows
  -- after it begin. With no bar, both are nothing and every row is where
  -- it always was. A fold, an unfold or the hold let go sets its ride
  -- going first (RV.RideBegin).
  if panel._rideFrom then RV.RideBegin(panel, compact, stride, offset) end
  local at, lift, pad, rest = RV.BarAt(panel, compact, stride)
  -- Whether the bar stands as the island at the foot this pass (RV.Island),
  -- asked once for the pass.
  local isle = at ~= nil and RV.Island(panel)
  local look = RV.LookOf()
  local band = RV.BarHeight(compact)
  local split = at and (at * stride - lift) or 0
  -- Done mail on the floor: the rows after the bar keep the stripe (and
  -- the Blizzard look's paper) of the place they stand nearest, counted as
  -- though the gap were rows, so a row that does not move keeps its look as
  -- the mail above it goes (RV.BarAt; the pad at rest, not a ride's).
  local shade = (at and rest > 0) and floor(rest / stride + 0.5) or 0

  local first = max(1, floor(offset / stride) + 1)
  if at and offset >= split then
    first = at + 1 + floor((offset - split) / stride)
  elseif at and first > at then
    first = at
  end
  local last = first - 1
  -- The line and the mail remembered past it (RV.RemList): entries the list
  -- on screen adds, from place `remAt` on, over the bar and its Done mail
  -- (RV.Slot says what each place from there holds).
  local listEnd = #filtered
  local entries = listEnd + ((historyView or away) and 0 or (panel._remExtra or 0))
  local remAt = (entries > listEnd) and panel._remAt or (entries + 1)
  if viewport > 0 and not historyView and not away then
    local foot = offset + viewport
    if at and foot > split then
      last = min(entries, at + ceil((foot - split) / stride))
    else
      last = min(entries, ceil(foot / stride))
      if at and last > at then last = at end
    end
  end
  if historyView or away then panel._rowStride = COMPACT_ROW_HEIGHT + ROW_GAP end

  local used = 0
  local divider = panel.Divider
  if divider then divider:Hide() end
  -- The list's lanes are its first row's (RV.Place): in columns every
  -- one-line row keeps the same room for the delete mark a read mail draws
  -- over its last column (RV.MarkReserve), from what the list's walk found;
  -- false while they are packed, each row keeping its own mark's room.
  panel._rowSpec.publish = true
  panel._markReserve = (compact and not historyView and not away and RV.LinedUp())
    and RV.MarkReserve(RV.Layout(), panel._cols, panel._markHas, panel._markRoom, true) or false
  -- Whether this pass may leave a row as it is (RV.SKIP): never while the
  -- arrange mode is open anywhere or points at a column, nor over Preview
  -- mail; and what the rows stand on is looked at, a change of it moving
  -- the mark (RV.SkipWorld).
  if skip then
    skip = not (historyView or away or panel._preview or (A ~= nil and A.host ~= nil) or RV.Focus() ~= nil) or nil
    -- Nor where a row's sender reads the whole list (Forever's first or
    -- last names, RV.Firsts) or is written into a two-line row's second
    -- line in its class's colour (RV.InlineSender).
    local layout = compact and RV.Layout() or RV.LargeLayout()
    if skip and (RV.Firsts.On(layout.arrangement)
        or (not compact and layout.shown.sender and RV.SenderLine(layout) == 2)) then
      skip = nil
    end
    if not skip and RV.SKIP.why then RV.Why("noskip") end
    -- The mark this pass binds at, once what the rows stand on is looked at.
    if skip and RV.SkipWorld(panel, compact, height) then skip = RV.SKIP.gen end
  end
  -- The line is put away below unless this pass places it.
  local lineWas = panel._lineUp
  panel._lineUp = false
  -- The Island look draws the bar in its place too (Core/DividerNotch.lua,
  -- the island's one copy), so the bar in the list is Hairline's and Full
  -- row's only.
  for i = first, last do
    -- What place i holds (RV.Slot): itself, up to the line.
    local k = i
    if i >= remAt then k = RV.Slot(panel, i) end
    if k <= 0 then
      -- The line, then each remembered row, bound through its own source
      -- (RV.REM, minus its place under the line); over the bar, where the
      -- list has one.
      local y = -((i - 1) * stride)
      if k == 0 then
        RV.PlaceLine(panel, y, height)
      else
        used = used + 1
        local row = AcquireRow(panel, used)
        ApplyRowMode(row, compact, height)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", panel.MailListChild, "TOPLEFT", 0, y)
        row:SetPoint("TOPRIGHT", panel.MailListChild, "TOPRIGHT", 0, y)
        BindRow(panel, row, k, i, compact, nil, nil, nil)
      end
    elseif filtered[k] == DIVIDER then
      -- At the top of its slot, the bar's own height: the copy at the foot
      -- is that height too, so it hands over without moving. Painted once
      -- the rows are placed (below): its fold sign reads its place off them.
      if look ~= "notch" then
        local y = -((i - 1) * stride) - pad
        divider:SetHeight(band)
        divider:ClearAllPoints()
        divider:SetPoint("TOPLEFT", panel.MailListChild, "TOPLEFT", 0, y)
        divider:SetPoint("TOPRIGHT", panel.MailListChild, "TOPRIGHT", 0, y)
        divider:Show()
      end
    else
    used = used + 1
    local row = AcquireRow(panel, used)
    -- A run's pass: the row that showed this mail a place lower comes up
    -- with it (RV.Follow); never into the first slot, whose row the list's
    -- walk measures with.
    if skip and used > 1 and filtered[k] < RV.KEPT0 then row = RV.Follow(panel, used, row, filtered[k], i, skip) end
    -- Before the bind, and before the row is positioned: this is what gives a
    -- freshly built row its height, and what re-lays a pooled one the first time
    -- it is bound after the option changed.
    ApplyRowMode(row, compact, height)
    local y = -((i - 1) * stride)
    if at and i > at then y = y + lift end
    -- Two corner points on the same edge fix the width and the top without
    -- constraining the vertical centre, which would fight SetHeight.
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", panel.MailListChild, "TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", panel.MailListChild, "TOPRIGHT", 0, y)
    BindRow(panel, row, filtered[k], i, compact, filteredDone[k], skip, (at and i > at) and (i + shade) or nil)
    end
  end
  if lineWas and not panel._lineUp then panel.MoreLine:Hide() end

  for i = used + 1, #panel._rows do
    local row = panel._rows[i]
    -- Everything the row knows about a mail goes with the mail. A released row
    -- names nothing, so nothing it is still holding can act or be described.
    row.mailIndex = nil
    row.mailDone = nil
    row.fingerprint = nil
    row.iconSlot = nil
    row.fanSource, row.mail = nil, nil
    row.rem, row.kept = nil, nil
    row.stuckReason = nil
    row.tipMoney = nil
    -- Bound in full when it is used again (RV.SKIP).
    row._skGen, row._skMoved = nil, nil
    row.Warning:Hide()
    row:Hide()
    if row._mkKind then RV.Marks.Clear(row) end
  end
  -- Alt's marks on the rows just bound, while they show or fade: one
  -- comparison otherwise (RV.Marks).
  if RV.Marks.goal == 1 or RV.Marks.p > 0 then RV.Marks.Rows(panel, used) end
  -- The rows give the fold sign its place; then the bar at the lower of
  -- its place and the foot, the island at the foot, opening as its place
  -- comes up (Core/DividerNotch.lua).
  -- Hairline and Full row (RV.LOOKS): the bar in its place, or its whole
  -- copy at the foot (RV.UpdatePin).
  if used > 0 then RV.BarLanes(panel, panel._rows[1]) end
  local Notch = ns.DividerNotch
  -- A glide to the bar stops where the list stands once anything else
  -- has moved it.
  if Notch then Notch.Watch(panel, offset) end
  if look ~= "notch" then
    if Notch then Notch.Off(panel) end
    if divider and divider:IsShown() then
      -- On the view's foot (the list's end) the foot is under it.
      divider.__footUnder = RV.OnFoot(at, offset - pad, viewport, stride, band)
      RV.PaintBar(panel, divider, compact)
    end
    if RV.UpdatePin(panel, at, offset, (historyView or away) and 0 or viewport, stride, band, compact, pad) and divider then
      divider:Hide()
    end
  elseif Notch then
    RV.PinOff(panel)
    Notch.Update(panel, at, offset, (historyView or away) and 0 or viewport, stride, band, compact,
      at ~= nil and (panel._sinking and "sink" or isle), pad)
  elseif divider and divider:IsShown() then
    RV.PaintBar(panel, divider, compact)
    RV.ApplyBar(divider, 1)
  end
  -- Rows carry no skinnable children -- no tagged push button, no themed panel,
  -- no edit box -- so a newly grown pool entry needs no ns.Skin.Refresh pass.
  -- Adding one here would re-walk the whole panel on every scroll tick.
  if arranging and A.ListPlaced then A.ListPlaced(panel) end
  -- An open fan follows its row: the same mail, drawn again as it now is;
  -- anything else closes it. One comparison while none is open.
  if RV.fanOpen then RV.FanCheck(panel) end
  -- The ground a look lays under the list's empty part, where it has one
  -- (Theme.ListGround); nil in every other look.
  local listGround = ns.Theme.ListGround
  if listGround then
    -- The line and the remembered rows are the list's too (none of them is
    -- finished mail).
    local n, rise = entries, at and lift or 0
    -- Whether the list ends in finished mail (or the bar over it, folded),
    -- by what its last place holds (RV.Slot).
    local done = filteredDone[n >= remAt and RV.Slot(panel, n) or n] == true
    -- Done mail on the floor: the gap over the bar, `pad` units from the
    -- top of the bar's own slot, is the list's empty part too.
    local gap = (at and pad > 0) and pad or nil
    -- The bar standing as the island at the foot leaves its own slot empty.
    -- With nothing listed after it, the list ends on the mail over the bar
    -- and the island stands over the empty rows under that mail: the real
    -- rows, on their pitch from the top down to the view's foot, each with
    -- its line, whole (no finished row shows: his F21 pick), wherever the
    -- foot cuts the last (his G31 pick: no row of the island's own). The
    -- line and the remembered mail stand over the bar (RV.Slot), so nothing
    -- the inbox lists comes after the island; anything that did would leave
    -- its slot a gap in the list.
    -- A ride (RV.RideStep) that has the bar standing at the foot as the
    -- island (its place under its stand, DN.Update's) lays the ground as at
    -- rest, its letters all under the view, so no line moves under the
    -- island through a fold and an unfold.
    if isle and not historyView and not away then
      if entries == at then
        n, rise, done, gap = at - 1, 0, false, nil
      else
        -- (The island's slot: the pitch less what the rows after it rise.)
        gap = stride - lift
      end
    elseif at and (panel._padRide or panel._sinking) and offset < 0.5 and RV.Grid()
        and (at - 1) * stride + pad > viewport - height then
      n, rise, done, gap = at - 1, 0, false, nil
    end
    if historyView then
      n, rise, done = #panel._history, 0, false
    elseif away then
      n, rise, done = panel._avRows and #panel._avRows or 0, 0, false
    end
    listGround(scroll, panel.MailListChild, n, panel._rowStride, rise, ROW_GAP, panel.Empty, done,
      gap and at - 1, gap, panel.MailListChild:GetHeight())
  end
  -- The list's words over a gap at the top (RV.FloorWords).
  if at == 1 or panel._floorWords ~= nil then RV.FloorWords(panel, at, isle, pad - offset) end
  -- A tooltip one of the list's rows owns -- the inbox's, another
  -- character's box's or History's, all standing in the list's child --
  -- follows what that row shows now; one test while none shows.
  Th().TipFollow(panel.MailListChild)
  if perfAt then perf.Rows(perfAt, used) end
end

-------------------------------------------------------------
-- The totals banner
-------------------------------------------------------------

-- The banner's text, at whatever detail its width allows. Two sums with
-- coins outrun a narrow window -- "Total spent: 1309g 62s 0c" ran off the
-- band's right edge -- so the line is tried at falling detail: both labels
-- and every coin, then without the copper, then the short labels, then the
-- largest coin alone. The first that fits is the one shown. Runs again
-- whenever the band's width changes, from the sums it last drew.
-- The helpers and the candidates' list are made once, here, rather than on
-- every refresh.
local FitBanner
do
  local candidates = {}

  -- The C.O.D. still to pay joins the line only while a listed mail asks
  -- one, in the red it wears on the rows: the band otherwise reads as ever.
  -- `coins`: the set for the band's font (RV.Coins).
  local function Line(strings, icons, sums, up, down, parts, coins)
    -- Sent: "Sent: 500g | C.O.D. asked: 180g", both in the red the gold
    -- sent and a C.O.D. wear on the rows.
    if sums.sent then
      return strings["SENT_BANNER_SENT"] .. icons(sums.earned, down, parts, coins)
        .. "   |   " .. strings["SENT_BANNER_COD"] .. icons(sums.spent, down, parts, coins)
    end
    local line = strings["BANNER_EARNED_SHORT"] .. icons(sums.earned, up, parts, coins)
        .. "   |   " .. strings["BANNER_SPENT_SHORT"] .. icons(sums.spent, down, parts, coins)
    if (sums.cod or 0) > 0 then
      line = line .. "   |   " .. strings["LABEL_COD"] .. icons(sums.cod, down, parts, coins)
    end
    return line
  end

  -- How many inline textures a line carries ("|T" escapes), counted in
  -- place.
  local function IconCount(s)
    local n, at = 0, 1
    while true do
      local i = s:find("|T", at, true)
      if not i then return n end
      n, at = n + 1, i + 2
    end
  end

  -- The client's measurement leaves inline textures out -- the fullest
  -- line "fitted" and ran off the band by about the width of its coins --
  -- so each coin is added back at its declared size and gap. Where a client
  -- does count them the line is judged a little wide, which at the worst
  -- costs a coin at a borderline width.
  local function Width(text, candidate, iconSize)
    return (text:GetStringWidth() or 0) + IconCount(candidate) * iconSize
  end

  FitBanner = function(panel)
    local text = panel.BannerText
    local sums = panel._bannerSums
    if not (text and sums) then return end
    local T = Th()
    local icons = ns.Core.Formatting.FormatMoneyIcons
    local strings = L()
    -- The sums' inks on the band they stand on (Theme.InkHex: the palette's
    -- own where a look keeps its colours).
    local up, down = "ff" .. T.InkHex("positive", "band"), "ff" .. T.InkHex("negative", "band")
    -- A window style that lays the band on a light plate (the post box's white
    -- enamel) inks the label and hands back the figures' dark twins.
    local skin = ns.Skin
    if skin and skin.BannerInk then up, down = skin.BannerInk(text, up, down) end

    -- Two coins is the whole of it: "Earned 95g 57s". The copper on a total
    -- of the whole inbox is noise, and "Total" said nothing the band's
    -- position under the list did not. The single coin is for a narrow window.
    local coins = RV.Coins(text)
    candidates[1] = Line(strings, icons, sums, up, down, 2, coins)
    candidates[2] = Line(strings, icons, sums, up, down, 1, coins)
    local iconSize = coins.w

    -- The room is the band's, not the string's: asked for its own width, the
    -- string answered with the width of whatever it was showing, so the
    -- fullest line always "fit" and ran off the band regardless. The band's
    -- width is a fact. No width yet (the first paint) means no verdict: the
    -- fullest line stands, and the size change that follows the layout fits
    -- it. The width is then SET on the string, so a line that still does not
    -- fit is cut with an ellipsis rather than drawn past the edge -- and
    -- whether it was cut is the verdict, textures and all, where the client
    -- can say; the measured width is the fallback where it cannot.
    local room = (panel.Banner:GetWidth() or 0) - (panel._bannerTextLeft or 0) - (panel._bannerTextRight or 0)
    if room <= 0 then
      text:SetText(candidates[1])
      return
    end
    text:SetWidth(room)
    local canAsk = type(text.IsTruncated) == "function"
    for i = 1, #candidates do
      text:SetText(candidates[i])
      if i == #candidates then return end
      -- Both tests, and a line passes only both: the cut flag knows about the
      -- coin textures, the measured width does not depend on the wrap.
      local cut = canAsk and text:IsTruncated()
      local wide = Width(text, candidates[i], iconSize) > room
      if not cut and not wide then return end
    end
  end
end

-- The sums, kept in one table per panel, rewritten in place.
local function UpdateBanner(panel, earned, spent)
  if not panel.Banner then return end
  local sums = panel._bannerSums
  if not sums then
    sums = {}
    panel._bannerSums = sums
  end
  sums.earned, sums.spent = tonumber(earned) or 0, tonumber(spent) or 0
  sums.cod = panel._codDue or 0
  -- Sent on screen: the gold sent and the C.O.D. asked (HV.BuildHistoryList).
  sums.sent = panel.viewMode == VIEW_HISTORY and panel._hsent == true
  FitBanner(panel)
end

-------------------------------------------------------------
-- The list
-------------------------------------------------------------

local CloseDetailIfStale  -- forward declaration

-- The inbox can hold more mail than the server will address at once. Saying so
-- is the difference between "you have collected everything" and "you have
-- collected everything the game would show us".
--
-- The list says it, in its last line ("45 more mails", RV.RemList), with the
-- whole list's width for it. It once stood in the top row as "90 of 135
-- shown", where it came and went with the room the segments left; the top
-- row now says nothing of it. It is also said once in chat, on the
-- transition into the truncated state.
local function UpdateHint(panel, numItems, totalItems)
  local hint = panel.Hint
  if not hint then return end

  local truncated = totalItems > numItems
  if StuckOnly(panel) then
    hint:SetText(Th().Colorize("warning", L()["HINT_STUCK_ONLY"], "window"))
  elseif truncated then
    hint:SetText("")
    if not panel._truncationTold then
      panel._truncationTold = true
      ns.Print(L()("MSG_INBOX_TRUNCATED", numItems, totalItems))
    end
  else
    -- Nothing to say. This line used to carry "C.O.D. mail is never taken
    -- automatically" -- a promise the screen keeps anyway, standing on the
    -- top row of every visit to reassure about something that has not
    -- happened. The confirmation dialog is where that fact belongs, and it
    -- is already there.
    hint:SetText("")
    panel._truncationTold = false
  end
end

-------------------------------------------------------------
-- Done mail folded away: its columns kept
--
-- Folded, the finished mail under the bar is not listed, but it widens the
-- columns as it would listed (its sender, its time left, a won auction's
-- price, and the delete mark's room: panel._markRoom), so nothing moves
-- sideways as the island opens or closes. Its widths are not measured on
-- every refresh: each column's widest over the folded mail is kept
-- (RV.FOLD), and a refresh only lays those numbers into the walk's columns.
-- They are measured again over all the folded mail (the walk's `tail`,
-- through the same text builders as a listed row) only when what they stand
-- on can have moved:
--   - how many are folded, where that is not the mail a collect run has
--     just emptied (below); and the visit (each mailbox opened is measured
--     once), and any walk with the bar open, after which they are not kept;
--   - a folded mail's time left reaching the next value it is written as
--     (a whole day, an hour under a day, its amber, the player's threshold),
--     the earliest of them kept as a time on the game's clock;
--   - the scale the text is measured at, any setting (MailboxUI's
--     settingsGen: the Text size, the row size, which columns show and how,
--     the gold's look) and the host's faces (Theme.FontGeneration).
-- A mail a run empties that stays (a letter) is folded mail from then on:
-- the run notes where it was (Run.OnCollected, RV.FoldJoin, with the inbox
-- log's stamp), and the next walk finds it where it now is (Mail.Rebase),
-- measures that one mail and widens the kept widths by it, where the count
-- has moved by exactly those mails; anything else is measured in full.
-- A refresh with nothing moved compares a few numbers and makes nothing.
-------------------------------------------------------------
RV.FOLD = { n = -1, visit = false, mg = false, sg = false, fg = false, s = 0, t = 0, tm = 0, ht = false, m = 0,
  hm = false, till = 0, best = 0, limit = false, np = 0, pend = {}, pendS = {} }
RV.FOLD_PEND = 32

-- The days from `days` left until the mail's time left is written another
-- way (another whole day, another hour, amber, past the threshold `limit`,
-- or gone), from `best` (the nearest so far).
function RV.FoldNext(days, hasCOD, limit, best)
  local d
  if days >= 1 then
    d = days - floor(days)
    if d <= 0 then d = 1 end
  else
    local h = floor(days * 24)
    d = (h > 1) and (days - h / 24) or days
  end
  local short = RV.ShortDays(hasCOD)
  if days >= short and days - short < d then d = days - short end
  if limit and days >= limit and days - limit < d then d = days - limit end
  if d < best then return d end
  return best
end

-- One folded mail at `index` measured into the kept widths, as the walk
-- measures a listed row.
function RV.FoldOne(F, panel, sample, index, senderCap, compact, measureMoney, showEarned, showSpent, measureExpiry,
    coins)
  local _, _, sender, _, money, cod, daysLeft, itemCount = GetInboxHeaderInfo(index)
  local kind, hasCOD = Mail().ClassifyMail(index)
  if senderCap > 0 then
    local label = AUCTION_OUTCOME[kind] and L()[AUCTION_OUTCOME[kind].key]
      or DisplaySender(sender or L()["SENDER_UNKNOWN"])
    local width = MeasureWith(panel, sample.Sender, label) + 2
    if width > F.s then F.s = width end
  end
  if compact then
    if measureMoney then
      local text, moneyKind = RowMoneyText(index, hasCOD, tonumber(money) or 0, tonumber(cod) or 0, panel._down,
        coins)
      local shown = true
      if moneyKind == "earned" then shown = showEarned elseif moneyKind == "spent" then shown = showSpent end
      if text and shown then
        F.m = max(F.m, MeasureWith(panel, sample.ColMoney, text))
        F.hm = true
      end
    end
    if measureExpiry then
      local text = RowExpiryText(daysLeft, hasCOD, nil, sample.ColTime, RV.LIVE, index,
        (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0)
      if text then
        F.t = max(F.t, MeasureWith(panel, sample.ColTime, text))
        F.tm = max(F.tm, RV.FateMarkW(text))
        F.ht = true
      end
    end
  end
  if daysLeft then F.best = RV.FoldNext(daysLeft, hasCOD, F.limit, F.best) end
end

-- A collect run emptied the mail at `index`, which stays in the box as Done
-- mail if it has words of its own: noted with the inbox log's stamp, for the
-- next walk (RV.FoldColumns). Nothing kept to widen, nothing noted.
function RV.FoldJoin(index)
  local F = RV.FOLD
  if F.n < 0 or type(index) ~= "number" then return end
  local np = F.np + 1
  if np > RV.FOLD_PEND then
    F.n, F.np = -1, 0
    return
  end
  F.pend[np], F.pendS[np] = index, Mail().Stamp()
  F.np = np
end

-- The walk's columns widened by the folded mail (`tail`, the finished mail
-- the walk found, none of it listed), measured again only where what the
-- kept widths stand on moved (above).
function RV.FoldColumns(panel, sample, cols, markHas, tail, senderCap, compact, measureMoney, showEarned, showSpent,
    measureExpiry)
  local F = RV.FOLD
  local n = #tail
  if n == 0 then
    F.n, F.np = -1, 0
    return
  end
  local UI = ns.MailboxUI
  local T = Th()
  local st = UI and UI._state
  local visit = st and st.visit
  local sg = UI and UI.settingsGen
  local fg = type(T.FontGeneration) == "function" and T.FontGeneration() or nil
  local now = GetTime() or 0
  -- The faces the three columns are measured in, as the rows have them now
  -- (the Text size, a style's or a host's fonts).
  local sp, ss, sf = sample.Sender:GetFont()
  local tp, ts, tf = sample.ColTime:GetFont()
  local mp, ms, mf = sample.ColMoney:GetFont()
  local same = F.n >= 0 and F.visit == visit and F.mg == panel._measureGen and F.sg == sg and F.fg == fg
    and now < F.till and F.sp == sp and F.ss == ss and F.sf == sf and F.tp == tp and F.ts == ts and F.tf == tf
    and F.mp == mp and F.ms == ms and F.mf == mf
  local whole = not same or (n ~= F.n and n ~= F.n + F.np)
  if not whole and n ~= F.n then
    -- The mails a run emptied, found where they now are and measured alone.
    local coins = compact and measureMoney and RV.RowCoins(nil, sample.ColMoney) or nil
    F.best = 3650
    for k = 1, F.np do
      local j = Mail().Rebase(F.pend[k], F.pendS[k])
      if not j or not Mail().IsReadPersistent(j) then
        whole = true
        break
      end
      RV.FoldOne(F, panel, sample, j, senderCap, compact, measureMoney, showEarned, showSpent, measureExpiry, coins)
    end
    if not whole then F.till = min(F.till, now + F.best * 86400 + 1) end
  end
  F.np = 0
  if whole then
    local when = UI and UI.GetExpiryWhen and UI.GetExpiryWhen(nil) or "always"
    F.limit = (when ~= "always") and tonumber(when) or nil
    F.s, F.t, F.tm, F.ht, F.m, F.hm, F.best = 0, 0, 0, false, 0, false, 3650
    local coins = compact and measureMoney and RV.RowCoins(nil, sample.ColMoney) or nil
    for i = 1, n do
      RV.FoldOne(F, panel, sample, tail[i], senderCap, compact, measureMoney, showEarned, showSpent, measureExpiry,
        coins)
    end
    -- A second's margin, so the value read then is surely the next one.
    F.till = now + F.best * 86400 + 1
  end
  F.n, F.visit, F.mg, F.sg, F.fg = n, visit, panel._measureGen, sg, fg
  F.sp, F.ss, F.sf, F.tp, F.ts, F.tf, F.mp, F.ms, F.mf = sp, ss, sf, tp, ts, tf, mp, ms, mf
  -- (As the walk notes a listed name: only while the column can still widen.)
  if F.s > 0 and (cols.sender < senderCap or cols.senderWide < panel._senderTo) then
    RV.NoteSender(cols, F.s, senderCap)
  end
  if F.t > cols.time then cols.time = F.t end
  if F.tm > cols.timeMark then cols.timeMark = F.tm end
  if F.ht then markHas.time = true end
  if F.m > cols.money then cols.money = F.m end
  if F.hm then markHas.money = true end
end

function CT.RefreshMailList(panel)
  if not panel then return end
  -- Asked for (RequestRefresh), or made directly: a direct one binds every
  -- row in full, and so does the next pass if this one is not made (RV.SKIP).
  local queued = panel._skipQueued
  panel._skipQueued = nil
  if not queued then
    RV.SKIP.gen = RV.SKIP.gen + 1
    if RV.SKIP.why then RV.Why("direct") end
  end
  if not panel.MailListChild then return end
  -- Refreshing a panel nobody can see is wasted work; the OnShow handler drains
  -- the flag.
  if not panel:IsShown() then
    panel._dirty = true
    return
  end
  panel._dirty = false
  -- Timed while an open is being measured or a collect run recorded
  -- (Postbox.lua, 5b): the whole refresh, and the walk up to the row binds.
  -- nil otherwise.
  local perf = ns.Perf
  local perfAt = perf and (perf.cur or perf.run) and perf.Begin and perf.Begin()
  RV.TrimCaches()

  CloseDetailIfStale(panel)

  local numItems, totalItems = 0, 0
  if type(GetInboxNumItems) == "function" then
    numItems, totalItems = Mail().InboxNumItems()
    numItems = tonumber(numItems) or 0
    totalItems = tonumber(totalItems) or numItems
  end
  -- Nothing read before the visit's list has come (RV.Cold): no words and
  -- no counts said of it.
  panel._cold = RV.Cold(panel, numItems, totalItems)

  -- A selection names inbox indices, and a changed count means those indices
  -- name different mails now -- as does a pick whose index no longer holds
  -- the mail it was made on (RV.SelectionHolds). Dropped before the list is
  -- rebuilt, so no row is ever painted as picked for a mail nobody picked.
  if panel._lastNumItems ~= numItems then
    panel._lastNumItems = numItems
    ClearSelection(panel)
  elseif Selecting(panel) and not RV.SelectionHolds(panel) then
    ClearSelection(panel)
  end
  -- The inbox's mark the rows are bound at (RV.Acting).
  panel._bindGen = Mail().InboxGen()

  local filtered, filteredDone = panel._filtered, panel._filteredDone
  Clear(filtered)
  Clear(filteredDone)

  -- The inbox lists every mail; what is finished goes after the rest, under
  -- the divider. One pass either way.
  local view = panel.viewMode
  local tail, tailDone = panel._tail, panel._tailDone
  Clear(tail)
  -- Nothing stuck any more: the filter has nothing to show and lets go.
  if StuckOnly(panel) and Mail().StuckCount() == 0 then panel._stuckOnly = false end
  local stuckOnly = StuckOnly(panel)
  local earned, spent = 0, 0
  -- The C.O.D. still to pay on the mail listed, for the band (FitBanner).
  panel._codDue = 0
  -- Tallied here rather than by a second walk anywhere else. Every consumer
  -- wants the same verdict for the same mails, and that verdict is the expensive
  -- one: IsReadPersistent scans all sixteen attachment slots of every finished
  -- mail, so a second walk cost a fifty-mail inbox some eight hundred redundant
  -- API calls on every single refresh. This walk is the one that records; see
  -- "The inbox counts".
  local doneCount, toCollectCount, goneCount = 0, 0, 0
  -- The search, folded once. Matched against each mail's haystack (RV.SearchHay:
  -- the sender, the outcome, the subject and the items' names); the counts
  -- above are deliberately NOT narrowed by it, because the segment captions
  -- describe the inbox, not the view.
  local query = Fold(SearchQuery(panel))
  if query ~= "" then RV.SearchBegin() end

  -- The compact row's columns and the category buttons' counts, from this same
  -- walk (see "the columns"). The first pooled row is the font sample, so the
  -- measuring is done in the face the rows actually draw in.
  local cols, counts = panel._cols, panel._catCounts
  for key in pairs(counts) do counts[key] = nil end
  -- A new measuring pass: each distinct text is measured once in it. The
  -- walk's measuring runs from here to the other lists' builds below, and
  -- reads each sample's font once (MeasureWith).
  panel._measurePass = (panel._measurePass or 0) + 1
  panel._measureWalk = panel._measurePass
  RV.MeasureScale(panel)
  local compact = CompactRows()
  -- How far down a one-line row writes its sums, asked once for the walk.
  panel._down = RV.Down()
  local sample = AcquireRow(panel, 1)
  -- A packed row measures its own figures where this walk measures their
  -- columns, from the memo it fills (RV.OwnWidth).
  RV.MeasureIn(panel._rowSpec, panel, sample.ColTime, sample.ColMoney, sample.ColSlots, nil)
  -- The arrangement the inbox's rows follow at this size (BindRow).
  local rowLayout = compact and RV.Layout() or RV.LargeLayout()
  local senderCap = rowLayout.shown.sender and SenderColumnWidth(panel, sample.Sender) or 0
  RV.SenderBegin(panel, cols, senderCap)
  cols.money, cols.slots, cols.time, cols.timeMark = 0, 0, 0, 0
  -- The inbox's own columns are measured only while its rows are what is on
  -- screen: History and another character's box measure their own, and the
  -- walk below still has to run for the counts and the totals. Coming back
  -- to the inbox refreshes the list, which measures again.
  local measuring = not (view == VIEW_HISTORY or AV.Active(panel))
  local measureMoney = compact and measuring
  -- Whether the gold column shows each kind, asked once for the walk rather
  -- than once per mail.
  local showEarned = measureMoney and MoneyShown("earned")
  local showSpent = measureMoney and MoneyShown("spent")
  local measureSlots = compact and measuring and RowShows("slots")
  local measureExpiry = compact and measuring and RowShows("time")
  local slotsMost = 0
  local altKeys = Mail().OwnCharacterKeys()
  -- The figures a finished mail -- a read mail, listed with its delete
  -- mark -- draws on its row (RV.MarkReserve): its time left or a won
  -- auction's price; it holds nothing, so never slots.
  local markHas = panel._markHas
  markHas.time, markHas.money, markHas.slots = false, false, false
  -- Only the mails this view lists are measured here: a finished mail
  -- folded away under the divider (RV.Folded) or waiting in the Done tab is
  -- not, and on the Done tab a mail still to collect is not. Both are known
  -- before the walk, as the split after it reads them. (A fold's letters,
  -- listed while they sink under the floor, are measured until they are
  -- gone: RV.RideMark's `_sinking`.) The folded ones widen the columns all
  -- the same, from widths kept for them (RV.FoldColumns, after the walk), so
  -- the rows stand where they stand open.
  local measureOpen = measuring and view ~= VIEW_DONE
  -- (Read mail in a Done tab of its own: asked once for the walk.)
  local tabbed = view ~= VIEW_DONE and RV.Mode() == "tab"
  local measureDone = measuring
    and (view == VIEW_DONE or (not tabbed and (not RV.Folded(panel) or panel._sinking == true)))
  -- The order the sort keeps (RV.Sort), its plate painted for it: in an
  -- order other than the box's the walk writes what each listed mail is
  -- sorted by where the comparator reads it (RV.LEFT, RV.SortKey), and
  -- only while the inbox's rows are the ones on screen. The Done tab sorts
  -- by the inbox's order as it can (RV.SortOf).
  if panel.Sort then panel.Sort.Paint() end
  local order = (measuring and not panel._preview) and RV.SortOf(view == VIEW_DONE and "done" or "inbox") or "mailbox"
  local left = RV.SORTERS[order] and RV.LEFT or nil
  -- The filter (RV.ShowOf), a narrowing of the list as the search is:
  -- what it does not show is not listed, counted or swept. Never on the
  -- Done tab, whose read mail none of them would show.
  local show = (view ~= VIEW_DONE) and RV.ShowOf(panel, "inbox") or nil
  -- "All mail takes" (Options, Mail tab): the sender kinds All mail takes
  -- over the whole box, nil for every mail -- and while a search, the stuck
  -- filter or the menu's filter narrows the list, where the button is
  -- "Collect shown" and takes what is shown. A mail it leaves is not in its
  -- count, and is counted apart for the run's line (RV.OthersFollow).
  local takes, others = nil, 0
  if query == "" and not stuckOnly and not show then takes = RV.AllTakes() end
  -- Listed mails with a subject and no sender (RV.UNNAMED).
  panel._unnamed = 0
  -- The kinds of the read letters Mail Memory keeps in Done, counted as
  -- they are listed (RV.KeptList); nil, and one test a mail, while it
  -- keeps none.
  local keptKinds = RV.KeptCount()

  for index = 1, numItems do
    -- "Read" alone will not do: collecting marks every mail read as a side
    -- effect of loading its attachments, so a mail that was read but still
    -- holds items -- the normal outcome when bags fill mid-run -- has to stay
    -- in the actionable list.
    -- A mail on its way out is neither: as far as the list and its counts
    -- go, it has already gone (RV.Leaving).
    local leaving = RV.Leaving(index)
    local finished = not leaving and Mail().IsReadPersistent(index)
    if leaving then
      goneCount = goneCount + 1
    elseif finished then
      doneCount = doneCount + 1
    else
      toCollectCount = toCollectCount + 1
    end
    local listed = not leaving and (not stuckOnly or Mail().StuckReason(index) ~= nil)
    local money, cod, daysLeft, itemCount, sender, wasRead
    if listed then
      local _, _, subject
      _, _, sender, subject, money, cod, daysLeft, itemCount, wasRead = GetInboxHeaderInfo(index)
      if sender == nil and subject ~= nil then panel._unnamed = panel._unnamed + 1 end
      if keptKinds then
        local bySender = keptKinds[sender]
        local kr = bySender and bySender[subject]
        if kr then kr.seen = kr.seen + 1 end
      end
      if query ~= "" then
        listed = Helpers().SearchFinds(RV.SearchHay(index, sender, subject, itemCount), query)
      end
      if listed and show then listed = RV.Shows(show, money, itemCount, wasRead) end
    end
    if listed then
      if left then left[index] = RV.SortKey(order, daysLeft, money, sender) end
      -- The verdict travels with the index, so the row binder never repeats the
      -- sixteen-slot scan this walk has already paid for.
      if finished then
        tail[#tail + 1] = index
      else
        filtered[#filtered + 1] = index
        filteredDone[#filtered] = false
      end
      local kind, hasCOD = Mail().ClassifyMail(index)
      local rowEarned, rowSpent = MailEconomy(index, kind, money)
      earned = earned + rowEarned
      spent = spent + rowSpent
      if hasCOD and not finished then panel._codDue = panel._codDue + (tonumber(cod) or 0) end

      -- Under the stuck filter every listed mail is stuck, which no sweep
      -- takes; the primary ("Shown") retries them as a selection would
      -- (StartCategoryRun), so it counts them. The block below never does.
      if stuckOnly and not finished and not hasCOD then counts.all = (counts.all or 0) + 1 end
      -- What each sweep would take: unfinished, never C.O.D., and not held
      -- back -- stuck, or holding items while the bags are full -- the rules
      -- the queue builder applies, so a count is a promise the button keeps.
      -- A mail All mail leaves for who sent it: counted for the run's line,
      -- held back or not, as the queue builder counts it (MailService,
      -- Consider), and not in All mail's count. The sweeps count it as ever.
      -- An unread letter with nothing attached, not auction mail, is no
      -- sweep's (Mail.SweepLeavesLetter, Consider): in no count, nor in the
      -- run's line.
      local open = not finished and not hasCOD
        and not (not wasRead and Mail().SweepLeavesLetter(kind, sender, tonumber(money) or 0, 0,
          tonumber(itemCount) or 0, wasRead, index))
      local stays = takes ~= nil and open
        and not takes[Mail().SenderKind(index, kind, altKeys)]
      if stays then others = others + 1 end
      if open and not Mail().HeldBack(index, tonumber(itemCount) or 0) then
        if not stays then counts.all = (counts.all or 0) + 1 end
        -- From alts and Other split the non-auction mail between them.
        if Mail().FromOwnCharacter(index, altKeys) then
          counts.alts = (counts.alts or 0) + 1
          if kind ~= "other" then counts[kind] = (counts[kind] or 0) + 1 end
        else
          counts[kind] = (counts[kind] or 0) + 1
        end
      end

      -- The sender column is as wide as the widest name it will show, up to
      -- the ceiling; an auction outcome shows its label, not "Auction House".
      -- (senderCap is zero while the arrangement hides the column.)
      local measured = finished and measureDone or (not finished and measureOpen)
      if measured and (cols.sender < senderCap or cols.senderWide < panel._senderTo) then
        local label = AUCTION_OUTCOME[kind] and L()[AUCTION_OUTCOME[kind].key]
          or DisplaySender(sender or L()["SENDER_UNKNOWN"])
        RV.NoteSender(cols, MeasureWith(panel, sample.Sender, label) + 2, senderCap)
      end

      if compact and measured then
        if measureMoney then
          local text, moneyKind = RowMoneyText(index, hasCOD, tonumber(money) or 0, tonumber(cod) or 0, panel._down,
            RV.RowCoins(nil, sample.ColMoney))
          local shown = true
          if moneyKind == "earned" then shown = showEarned elseif moneyKind == "spent" then shown = showSpent end
          if text and shown then
            cols.money = max(cols.money, MeasureWith(panel, sample.ColMoney, text))
            if finished then markHas.money = true end
          end
        end
        if measureSlots then slotsMost = max(slotsMost, tonumber(itemCount) or 0) end
        if measureExpiry then
          local text = RowExpiryText(daysLeft, hasCOD, nil, sample.ColTime, RV.LIVE, index,
            (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0)
          if text then
            cols.time = max(cols.time, MeasureWith(panel, sample.ColTime, text))
            cols.timeMark = max(cols.timeMark, RV.FateMarkW(text))
            if finished then markHas.time = true end
          end
        end
      end
    end
  end
  -- A sender the game has not named yet: read again until it is (RV.UNNAMED).
  if panel._unnamed > 0 then RV.UnnamedSaw(panel._unnamed) end
  -- The finished mails folded away: their columns, kept (RV.FoldColumns).
  if measuring and not measureDone and view ~= VIEW_DONE and not tabbed then
    RV.FoldColumns(panel, sample, cols, markHas, tail, senderCap, compact, measureMoney, showEarned, showSpent,
      measureExpiry)
  elseif RV.FOLD.n >= 0 then
    RV.FOLD.n, RV.FOLD.np = -1, 0
  end
  -- The read letters Mail Memory keeps in Done, now the game no longer
  -- lists them: Done mail like the rest (RV.KeptList), measured wherever
  -- Done mail's columns count, folded or open.
  if keptKinds then
    RV.KeptList(panel, tail, view, query, show, stuckOnly, left, order, measuring and (view == VIEW_DONE or not tabbed),
      measureExpiry, sample, cols, markHas, senderCap, totalItems - numItems)
  elseif RV.keptAll ~= 0 or RV.keptShown[1] ~= nil then
    RV.KeptNone()
  end

  -- The finished mails, after the divider: simply the rest of the list, so
  -- the scroll bar is the whole list from the start -- unless the player has
  -- folded them away with a click (RV.Folded). The bar over them is their
  -- heading, waiting at the list's foot as its notch while its place is
  -- further down (Core/DividerNotch.lua): read mail waiting is seen without
  -- a scroll. (They were once opened and
  -- folded BY the scroll, and the scroll bar jumped each time the list grew;
  -- only a click moves the fold now.)
  -- In a tab of their own they are that tab's whole list, and the inbox has
  -- no divider at all.
  panel._readCount = #tail
  panel._dividerAt = nil
  -- s40 I01: the bar waiting at the foot this pass (RV.HoldBar), its Done
  -- mail not listed meanwhile.
  local held = RV.HoldBar(panel, view ~= VIEW_DONE and view ~= VIEW_HISTORY and not AV.Active(panel)
      and not panel._preview and query == "" and RV.Mode() ~= "tab" and RV.LookOf() == "notch",
    #filtered == 0 and toCollectCount == 0 and #tail > 0)
  panel._barHeldNow = held
  -- Whether a row the list shows carries the delete mark: a finished mail
  -- listed, and not folded away (RV.MarkReserve). By what is listed, never
  -- by what is scrolled into view.
  -- (A fold's letters stay listed while they sink under the floor:
  -- RV.RideMark's `_sinking`.)
  panel._markAny = #tail > 0 and (view == VIEW_DONE
    or (RV.Mode() ~= "tab" and (not RV.Folded(panel) or panel._sinking == true) and not held))
  -- The room the rows keep for that mark is kept folded too, as the
  -- columns are measured (above): the rows stand where they stand open.
  panel._markRoom = #tail > 0 and (view == VIEW_DONE or not tabbed)
  -- Each group in the sort's order, in place: the mail to collect unless
  -- the Done tab is on screen, and the read mail where it is listed.
  if order ~= "mailbox" then
    local by = RV.SORTERS[order]
    if view ~= VIEW_DONE then RV.Arrange(filtered, by) end
    if panel._markAny then RV.Arrange(tail, by) end
  end
  if view == VIEW_DONE then
    Clear(filtered)
    Clear(filteredDone)
    for i = 1, #tail do
      filtered[i] = tail[i]
      filteredDone[i] = true
    end
    -- The band totals what is listed, and read mail with nothing left in it
    -- carries no gold either way.
    earned, spent, panel._codDue = 0, 0, 0
  elseif #tail > 0 and RV.Mode() ~= "tab" then
    filtered[#filtered + 1] = DIVIDER
    filteredDone[#filtered] = true
    panel._dividerAt = #filtered
    if (not RV.Folded(panel) or panel._sinking == true) and not held then
      for i = 1, #tail do
        filtered[#filtered + 1] = tail[i]
        filteredDone[#filtered] = true
      end
    end
  end
  -- Then the line for the mail the game holds back, and the mail Postbox
  -- remembers of it, after everything listed (RV.RemList).
  slotsMost = RV.RemList(panel, sample, compact, measureOpen, senderCap, view, query, show, stuckOnly,
    numItems, totalItems, slotsMost)

  if slotsMost > 0 then
    cols.slots = RV.SlotsWidth(panel, sample.ColSlots, slotsMost)
  end
  if (panel._remSlotsW or 0) > cols.slots then cols.slots = panel._remSlotsW end
  -- The arrange mode's Preview mail lists its samples in the inbox's place
  -- (RV.PreviewList). The walk above has still run: the counts it recorded
  -- stay the inbox's.
  local previewed = nil
  if panel._preview and view ~= VIEW_HISTORY and not AV.Active(panel) then
    panel._codDue = 0
    earned, spent = RV.PreviewList(panel, sample, compact, view)
    previewed = panel._pvList
  end
  -- The sender's column held while this list stands (RV.SenderEnd); the
  -- arrange mode's samples are a list of their own.
  if measuring then RV.SenderEnd(panel, cols, previewed and "preview" or view, query) end
  -- A stuck mail's mark stands in its read mark's place and needs no room;
  -- the room the rows keep for a read mail's delete mark is decided as they
  -- are placed (RV.MarkReserve), from what this walk found.

  local _, _, stride = RowMetrics()
  local listed = #filtered + panel._remExtra
  if previewed then listed = #previewed end
  -- The history view lists the record, not the inbox. The walk above still
  -- ran: the segment counts describe the inbox whichever view is showing.
  if view == VIEW_HISTORY then
    -- The record has no C.O.D. still to pay: one paid is spent.
    panel._codDue = 0
    earned, spent = HV.BuildHistoryList(panel, query)
    stride = COMPACT_ROW_HEIGHT + ROW_GAP
    listed = #panel._history
    -- History's line says what the list is, not that nothing can be taken
    -- here: lit by a click, it says that too (BV.SetNote).
    local Bag = ns.BagView
    if Bag and Bag.SetNote then
      Bag.SetNote(panel.HistoryNote, HV.Note(panel), true)
    else
      panel.HistoryNote:SetText(HV.Note(panel))
    end
  end
  -- Another character's box, or every box's matches: that list instead.
  local away = AV.Active(panel)
  if away then
    panel._codDue = 0
    earned, spent, listed = AV.Build(panel, query)
    stride = COMPACT_ROW_HEIGHT + ROW_GAP
  end
  panel._measureWalk = nil
  RV.ApplyFooter(panel)
  panel.MailListChild:SetHeight(max(RV.ContentHeight(panel, listed, stride), 1))

  -- A shorter list can leave the scroll offset past the new end, which would
  -- render an empty viewport over a list that has content.
  local scroll = panel.MailListScroll
  local maxScroll = max(0, RV.ContentHeight(panel, listed, stride) - (scroll:GetHeight() or 0))
  if (scroll:GetVerticalScroll() or 0) > maxScroll then scroll:SetVerticalScroll(maxScroll) end
  if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end

  if perfAt then perf.Walk(perfAt) end
  -- A refresh a collect run asked for may leave the rows it already drew as
  -- they are (BindRow, RV.SKIP); this pass alone, read and let go by it.
  panel._skipPass = (queued and CT.IsRunning()) and true or nil
  UpdateVisibleRows(panel)

  -- One sentence per view, each true of exactly that view: "nothing to collect"
  -- on a mailbox that still holds finished mail would be right and would read as
  -- a lie on the all view, where those mails are on screen.
  local emptyText = L()["EMPTY_LIST_ALL"]
  -- A filter that leaves nothing says so, and offers the way back to
  -- everything (RV.PaintEmptyClear), so nobody takes their mail for gone.
  local emptyFilter = listed == 0 and RV.ShowOf(panel, RV.SFList(panel)) ~= nil
  if emptyFilter then
    emptyText = L()["SF_EMPTY"]
  elseif query ~= "" then
    emptyText = L()["EMPTY_LIST_SEARCH"]
  elseif away then
    emptyText = ns.MailMemory.SeenText(panel._avInfo and panel._avInfo.snapshot)
  elseif view == VIEW_HISTORY then
    emptyText = HV.SideText(panel, "empty")
  elseif panel._cold then
    -- The game has not answered for this visit yet (RV.Cold).
    emptyText = ""
  elseif view == VIEW_DONE then
    emptyText = L()["EMPTY_LIST_DONE"]
  elseif #tail > 0 then
    -- Read mail waits in the Done tab: the box is not empty, there is just
    -- nothing to collect.
    emptyText = L()["EMPTY_LIST_COLLECT"]
  end
  panel.Empty:SetText(emptyText)
  -- The bar waiting at the foot with nothing to collect over it (RV.HoldBar):
  -- the list's words stand where it would stand open. And over the gap
  -- above Done mail on the floor, or its island folded (RV.FloorWords,
  -- answered by the pass just made).
  -- (The bar first on screen: no line over it, RV.Slot.)
  panel.Empty:SetShown(emptyText ~= "" and (listed == 0 or (panel._dividerAt == 1 and RV.PlaceOf(panel, 1) == 1
    and (held or panel._floorWords == true))))
  RV.PaintEmptyClear(panel, emptyFilter)

  UpdateBanner(panel, earned, spent)
  -- The verdicts this walk reached, published before anything renders them: all
  -- three segment captions are readings of these two numbers, and `numItems` --
  -- what the client can actually address -- is the total they add up to and the
  -- number the all segment carries.
  RecordCounts(toCollectCount, doneCount, numItems, totalItems, goneCount)
  -- More mail on the server than the client lists: the primary stays live.
  panel._moreOnServer = totalItems > numItems
  -- Hint first, counts second: both change the width of something in the top
  -- row, and UpdateTabCounts ends in the one layout pass that measures it.
  UpdateHint(panel, numItems, totalItems)
  CT.UpdateTabCounts(panel)
  -- The category buttons carry counts from this walk too.
  CT.RefreshCategoryButtons(panel)
  -- The stuck registry can have changed under this refresh, so the idle line is
  -- re-rendered rather than left showing whatever the last inbox event computed.
  RefreshIdleSummary()
  -- What a run said All mail left from other senders, counted down as the
  -- player takes them. Not while the list is narrowed: that walk counts none.
  if query == "" and not stuckOnly and not show then RV.OthersFollow(others) end

  -- A run owns the status line for its whole duration. Re-asserting it here
  -- means nothing else can leave a stale idle summary on screen mid-run.
  if CT.IsRunning() then CT.RefreshRunStatus() end

  -- The list just built, drawn as one bag where the player chose that
  -- (Core/BagView.lua): a comparison or two while the switch is off.
  local Bag = ns.BagView
  if Bag then Bag.Refresh(panel) end

  if perfAt then perf.End("refresh", perfAt) end
end

-- The row layout option changed. Frozen: Core/MailboxUI.lua calls this from the
-- options panel's checkbox.
--
-- A refresh IS the relayout -- it re-binds every visible row, and a bind goes
-- through ApplyRowMode -- so the only thing this has to add is the scroll
-- position. That is stored in PIXELS, and the same pixel offset names a
-- different mail the instant the stride changes; carrying it across as the
-- fractional row it was pointing at is what stops the list jumping somewhere
-- else the moment a display option is toggled.
function CT.ApplyRowLayout(panel)
  if not panel or not panel.MailListChild then return end
  -- The rebuild is what applies the new layout and it will not run on a hidden
  -- panel. Mark it instead; the panel's OnShow drains the flag.
  if not panel:IsShown() then
    RequestRefresh(panel)
    return
  end

  local scroll = panel.MailListScroll
  local previous = panel._rowStride or 0
  local anchor = (previous > 0) and ((scroll:GetVerticalScroll() or 0) / previous) or 0

  CT.RefreshMailList(panel)

  local stride = panel._rowStride or 0
  if stride <= 0 then return end
  local listed = #((panel._preview and panel._pvList) or panel._filtered) + (panel._remExtra or 0)
  if AV.Active(panel) then
    listed = #(panel._avRows or {})
  elseif panel.viewMode == VIEW_HISTORY then
    listed = #panel._history
  end
  local maxScroll = max(0, RV.ContentHeight(panel, listed, stride) - (scroll:GetHeight() or 0))
  scroll:SetVerticalScroll(min(anchor * stride, maxScroll))
  if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
  -- Explicit rather than left to the scroll frame's own handler: that fires only
  -- when the offset actually moved, and when it did not the rows the refresh
  -- just bound are already the right ones -- so this is a no-op in the one case
  -- and the whole point in the other.
  UpdateVisibleRows(panel)
end

-- The shell nudges the list on MAIL_SUCCESS. Coalesced like every other
-- refresh, so a burst of successes during a run costs one rebuild per frame.
function CT.OnMailSuccess()
  local UI = ns.MailboxUI
  local panel = UI and UI._frame and UI._frame.Tabs and UI._frame.Tabs.collect
  RequestRefresh(panel, true)
end

-------------------------------------------------------------
-- Single-mail actions
-------------------------------------------------------------

-- andThen -> it run, where there is one: RV.AutoDelete's way on, made once.
function RV.Continue(andThen)
  if andThen then andThen() end
end

-- Read-mail mode "delete": a mail Postbox has just emptied of gold or items,
-- or a letter the reading view's Back has just closed on, goes the moment it
-- is finished with -- read, and nothing left in it. Checked against what
-- RV.Before took before the take: an auction mail the server deleted on its
-- own has moved on, and whatever slid into its index is not this call's to
-- delete. `record` is the mail's
-- History record, so a deleted letter stays listed there with what it said.
-- `andThen` runs whatever happened, told true when a delete of ours went
-- out (the run goes on to its next mail: Run.Next).
function RV.AutoDelete(panel, index, before, record, andThen)
  if RV.Mode() ~= "delete" or not index or type(before) ~= "table" then return RV.Continue(andThen) end
  if not MailboxOpen() or Mail().IsBusy() then return RV.Continue(andThen) end
  -- Where the mail is now: gone (the client deleted it), or not to be told
  -- from another, and there is nothing to delete.
  index = Mail().Rebase(before.index, before.stamp)
  if type(index) ~= "number" then return RV.Continue(andThen) end
  -- Emptiness is the client's word, header and links both. A collect hands
  -- over its mail once the header has caught up with the take (MailService,
  -- "Letting the header catch up"); a mail that still does not read finished
  -- by then is left where it is, under the divider, never deleted on a guess.
  local _, _, sender, subject = GetInboxHeaderInfo(index)
  if (sender == nil and subject == nil) or sender ~= before.sender or subject ~= before.subject
    or not Mail().IsReadPersistent(index) then
    return RV.Continue(andThen)
  end
  -- And the History record is this mail's own: one that says which mail it
  -- was begun for (`at` and `stamp`, the reading view's and the fan's,
  -- RV.RecordFor) is followed there, and must be here. A letter deleted
  -- under another mail's record would leave History without its words.
  if record and record.stamp and Mail().Rebase(record.at, record.stamp) ~= index then
    return RV.Continue(andThen)
  end
  -- Mail with no text of its own that Postbox has just emptied is already
  -- on its way out: the client deletes it itself (MailService, "Mail on its
  -- way out"), and a delete of ours would be a second command for a mail
  -- the server is removing. Nothing waits for it to go: where everything
  -- else then is, is followed.
  if Mail().Leaving(index) then return RV.Continue(andThen) end
  -- The option's promise is that History keeps what a deleted letter said.
  -- With History at Never it keeps nothing, so a letter with words of its
  -- own stays, under the divider, for the player to clear; mail with no
  -- text of its own still goes.
  if not RV.HistoryOn() and Mail().HasOwnText(index) then return RV.Continue(andThen) end
  if record and Mail().HistoryNote then Mail().HistoryNote(record, "read") end
  -- Through the sweep that re-checks the index immediately before its
  -- command: deleting is the irreversible one. The one-mail list, what it
  -- names and the answer are kept on RV, not made per letter: one delete of
  -- this kind at a time, since the sweep owns the channel (and this asked
  -- that it be free, above).
  local list, expected = RV.adList, RV.adExpected
  for key in pairs(expected) do expected[key] = nil end
  list[1], expected[index] = index, Fingerprint(index)
  RV.adPanel, RV.adThen = panel, andThen
  Mail().DeleteMails(list, RV.AutoDeleted, expected)
end

-- RV.AutoDelete's one-mail list and what it names, and its answer.
RV.adList, RV.adExpected = {}, {}

function RV.AutoDeleted(deleted)
  local panel, andThen = RV.adPanel, RV.adThen
  RV.adPanel, RV.adThen = nil, nil
  RequestRefresh(panel)
  if andThen then andThen((tonumber(deleted) or 0) > 0) end
end

-- index -> what RV.AutoDelete checks the mail against once the take is done:
-- its sender and subject, its index and a stamp of the inbox as it stood.
-- Sender and subject alone are not enough: a mail emptied of everything and
-- with no text is deleted by the server, the one above it slides into its
-- index, and two mails from one alt with one subject read alike. So the mail
-- is followed to where it is (MailService, "the inbox, followed"), and one
-- that cannot be is not deleted on a guess.
-- `into`: a table to write it into, kept by a caller that asks once per
-- mail (the collect run), rather than a new one.
function RV.Before(index, into)
  local _, _, sender, subject = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return nil end
  if into then
    into.sender, into.subject, into.index, into.stamp = sender, subject, index, Mail().Stamp()
    return into
  end
  return { sender = sender, subject = subject, index = index, stamp = Mail().Stamp() }
end

-- index -> a History record begun for the mail at `index` as the inbox now
-- stands (the reading view's, the fan's), with where that mail was (`at`, and
-- `stamp`, Mail.Stamp): RV.AutoDelete follows it there before it deletes a
-- mail its takes went to. nil where History begins none.
function RV.RecordFor(index)
  local record = Mail().HistoryRecord and Mail().HistoryRecord(index) or nil
  if record then record.at, record.stamp = index, Mail().Stamp() end
  return record
end

-- paid -> the C.O.D. a confirmed take paid, said in chat with its amount
-- where the player can check it against the bill. `paid` is the service's
-- own evidence (MailService, RunPlan): a take of its seen to land on the mail
-- while it owed, or the character's money down by exactly the amount. Never
-- read off the index, which can name another mail by the time it is asked.
function RV.SayCODPaid(paid)
  if (tonumber(paid) or 0) > 0 then ns.Print(L()("MSG_COD_PAID", Helpers().FormatMoney(paid))) end
end

-- Whether the mail held gold or items, from its header (an unread mail's
-- attachment links are not loaded yet, so the header is the one reading).
function RV.HeldSomething(index)
  local _, _, _, _, money, _, _, itemCount = GetInboxHeaderInfo(index)
  return (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0
end

-- `index`: the one the row or reading view clicked is bound to as the inbox
-- now stands (RV.Acting).
function CollectSingleMail(panel, index, opts)
  ConfirmCOD(index, function(clicked, at)
    -- Where the mail clicked is now, for a C.O.D. the answer waited on.
    index = at or index
    -- The one path allowed to pay a C.O.D. -- the player just confirmed this
    -- exact mail's amount (or it has none). The service refuses everywhere
    -- else, whatever mail an index turns out to name (see Mail.CollectMail),
    -- and pays only while the index still names what was clicked.
    local confirmed = {}
    if type(opts) == "table" then
      for k, v in pairs(opts) do confirmed[k] = v end
    end
    confirmed.allowCOD = true
    confirmed.clicked = clicked
    -- Only a mail that held something is finished by a collect: an unread
    -- letter "collected" was read by the fetch, not by the player.
    local before = RV.HeldSomething(index) and RV.Before(index) or nil
    -- The line under the title bar, as a run of this one mail draws it
    -- (RV.OneLineBegin): its takes step it, its answer ends it.
    confirmed.onTake = RV.OneLineTook
    RV.OneLineBegin(index, confirmed.only)
    Mail().CollectMail(index, function(status, refused, reason, kind, paid)
      -- The mailbox closed: its words first, then the line, as StopRun.
      if status ~= "closed" then RV.OneLineEnd(status, refused, kind) end
      -- A confirmed C.O.D. that changed hands is reported in chat, with the
      -- amount, from the service's own evidence, whatever else is said.
      RV.SayCODPaid(paid)
      -- The gold stayed because the player answered Blizzard's question
      -- about gold from a stranger with Cancel: nothing to report but any
      -- items the server refused.
      if status == "refused" and kind == "stranger" and refused == 0 then
        RequestRefresh(panel)
        return
      end
      -- Emptied: in the "delete" read-mail mode it goes now, not later.
      if status == "collected" then
        RV.AutoDelete(panel, index, before, confirmed.history)
      end
      -- "busy" is a Postbox sequence already owning the channel; that run is
      -- writing its own status and must not be talked over.
      if status == "busy" then return end
      if status == "closed" then
        StatusMailboxClosed()
        RV.OneLineEnd(status)
        return
      end
      -- The index stopped naming what was clicked before a command went:
      -- nothing more was sent. The list shows the box as it now is.
      if status == "moved" then
        RequestRefresh(panel)
        return
      end
      if status == "timeout" then
        ns.Print(L()["MSG_MAIL_TIMEOUT"])
      elseif status == "refused" then
        if refused > 0 then
          -- The money and the other attachments did come through; only the
          -- takes the server declined are left behind.
          ns.Print(MailPartialMessage(refused, reason))
        else
          -- Nothing attributable to a particular take, but the mail is not
          -- empty. Say only that, without guessing why.
          ns.Print(L()["MSG_ITEM_NOT_COLLECTED"])
        end
        -- The domain has just recorded this mail as stuck, so the number in the
        -- title bar is out of date as of this instant.
        RefreshIdleSummary()
      end
      RequestRefresh(panel)
    end, confirmed)
  end)
end

-- A row in the read view is finished by definition -- read, no money, no
-- attachments -- so deleting it loses nothing and needs no confirmation, and
-- the reading view's Delete of a finished mail asks nothing either. Both go
-- through the sweep (Mail.DeleteMails), which asks again right before the
-- command whether the mail is still finished, and leaves it as it is when
-- it is not: a mail that reads like it and still holds something, or has
-- not been read, is never deleted without a question. The reading view's
-- Delete of a mail that still holds something asks first; see BuildDetail.
-- Its answer (`held`) deletes the mail the question was about as it is,
-- still holding the first item it held as asked (`item`, Mail.FirstItem):
-- a twin that reads like it and holds something else is not it.
--
-- `fingerprint` is the mail's as the player saw it when they chose to delete
-- it, and `stamp` the inbox as `index` was read (Mail.Stamp; now where not
-- given). The service follows the mail from then to where it is, checks it
-- there immediately before the command, after any question and any wait
-- for the channel, and leaves a mail that has moved alone ("moved": the
-- refresh shows the list as it now is).
function DeleteOneMail(panel, index, fingerprint, stamp, held, item)
  if not index or not fingerprint then return end
  if held then
    Mail().DeleteMail(index, function(status) RV.Deleted(panel, status) end, fingerprint, stamp, item)
    return
  end
  Mail().DeleteMails({ index }, function(deleted, status) RV.Deleted(panel, status, deleted) end,
    { [index] = fingerprint }, stamp)
end

-- A single delete's answer: said where it went wrong, and the list as the
-- inbox now is. A delete of finished mail that went (`deleted`, the
-- sweep's count, 1) is counted for the visit and the title bar says the
-- count (MailboxUI's UI.NoteMarked); one the sweep skipped (done, 0), any
-- other answer, and the reading view's delete of mail that still holds
-- something (no count: the game may yet refuse it, RV.DeleteWatch) add
-- nothing.
function RV.Deleted(panel, status, deleted)
  if status == "closed" then
    StatusMailboxClosed()
  elseif status == "timeout" then
    ns.Print(L()["MSG_MAIL_TIMEOUT"])
  elseif status == "done" and (tonumber(deleted) or 0) > 0 then
    local UI = ns.MailboxUI
    if UI and UI.NoteMarked then UI.NoteMarked(0, deleted) end
  end
  RequestRefresh(panel)
  RV.DeleteWatch.Answer(panel, status)
end


-- index -> the reading view's question before a mail that still holds
-- something is deleted, naming what the mail holds as the game's own
-- question does: its items, each kind once with how many of it the mail
-- holds ("Bismuth (200)", as its row writes it), then its gold, in the
-- client's DELETE_MAIL_CONFIRMATION; gold alone after the client's
-- DELETE_MONEY_CONFIRMATION, whose amount the game draws under its own
-- question. Both are the client's words, translated for every locale it
-- ships. Postbox's own question, which names nothing, stands wherever the
-- mail's contents cannot all be named: an item the client has no name for
-- yet, a header that counts more items than the mail shows, a mail that
-- shows nothing and is still not finished, or a client without the
-- strings. Asked once, at the click: the text it builds is the question's.
function RV.DeleteQuestion(index)
  local own = RawKey("CONFIRM_DELETE_MAIL") or DeleteLabel()
  local _, _, _, _, money, _, _, itemCount = GetInboxHeaderInfo(index)
  money = tonumber(money) or 0
  local slots = Mail().MAX_ATTACHMENTS
  local held, stacks = nil, 0
  for slot = 1, slots do
    local name, itemID, texture, count = GetInboxItem(index, slot)
    if name ~= nil or itemID ~= nil or texture ~= nil then
      stacks = stacks + 1
      if type(name) ~= "string" or name == "" then return own end
      -- Each kind once, at its first stack, with every stack's count.
      local first, total = true, tonumber(count) or 0
      for other = 1, slots do
        if other ~= slot then
          local otherName, otherID, _, otherCount = GetInboxItem(index, other)
          if otherName == name and otherID == itemID then
            if other < slot then
              first = false
              break
            end
            total = total + (tonumber(otherCount) or 0)
          end
        end
      end
      if first then
        local said = RV.ItemSubject(name, total)
        held = held and (held .. ", " .. said) or said
      end
    end
  end
  if stacks < (tonumber(itemCount) or 0) then return own end
  if held then
    if money > 0 then held = held .. ", " .. Helpers().FormatMoney(money) end
    local native = _G["DELETE_MAIL_CONFIRMATION"]
    if type(native) == "string" and native ~= "" then
      local ok, said = pcall(format, native, held)
      if ok and type(said) == "string" then return said end
    end
  elseif money > 0 then
    local native = _G["DELETE_MONEY_CONFIRMATION"]
    if type(native) == "string" and native ~= "" then
      return native .. " " .. Helpers().FormatMoney(money)
    end
  end
  return own
end

-------------------------------------------------------------
-- Bulk delete
--
-- Irreversible, and the previous build asked nothing at all.
--
-- It deletes what the done view LISTS, which is not the same thing as "every
-- mail with the read flag set": Mail().BuildDeleteQueue requires read AND no
-- money AND no attachments left, the same three tests IsReadPersistent makes. So
-- a mail the server refused -- read, but still holding the items it refused --
-- is never in the queue, and the button cannot reach anything that is still
-- waiting to be collected. That is why it could be renamed to match the done
-- view without touching what it does.
-------------------------------------------------------------

local function DeleteAllDone(panel)
  -- The list holds samples while the arrange mode previews them.
  if panel._preview then return end
  -- Nor while the bar's motion holds the rows (RV.ShutArm): the bar's own
  -- Delete all, opened a moment ago or on the list remembered from the
  -- last visit.
  if panel._shut then return end
  if not MailboxOpen() then
    StatusMailboxClosed()
    return
  end
  -- The divider names the finished mail the list was built with, and a
  -- search narrows the question to the indices it listed (`_tail`): only
  -- while the list is bound as the inbox now stands (RV.Current).
  if not RV.Current(panel, panel._bindGen) then return end
  local queue = Mail().BuildDeleteQueue()
  -- Under a search the divider counts the read mail it lists, so Delete
  -- takes exactly those: the dialog must name the number the divider did.
  -- A filter narrows it the same way (it leaves no read mail listed).
  if Searching(panel) or RV.Filtering(panel) then
    local shown = {}
    for i = 1, #panel._tail do shown[panel._tail[i]] = true end
    local narrowed = {}
    for i = 1, #queue do
      if shown[queue[i]] then narrowed[#narrowed + 1] = queue[i] end
    end
    queue = narrowed
  end
  if #queue == 0 then return end

  local message = ns.Plural("CONFIRM_DELETE_ALL_DONE", #queue)

  -- What each queued index NAMES right now, and a stamp of the inbox as it
  -- stands. Deleting is the irreversible one, and the inbox can reindex both
  -- while the dialog waits and between the sweep's own commands -- so the
  -- sweep follows each from here to where it is, verifies it against this
  -- snapshot immediately before its command and skips any that moved.
  local expected = {}
  for i = 1, #queue do expected[queue[i]] = Fingerprint(queue[i]) end
  local stamp = Mail().Stamp()

  Confirm(POPUP_DELETE_ALL, DeleteLabel(), L()["COD_CONFIRM_CANCEL"],
    message, function()
      Mail().DeleteMails(queue, function(deleted, status)
        -- The mailbox can close between the confirmation and the answer, and
        -- the sweep stops where it is; saying so beats a dialog that dismisses
        -- itself over a half-deleted list.
        if status == "closed" then
          StatusMailboxClosed()
        elseif status == "timeout" then
          ns.Print(L()["MSG_MAIL_TIMEOUT"])
        end
        -- The receipt for an irreversible sweep: how many actually went, in
        -- chat, where it survives the window closing. Zero stays silent --
        -- every deletable mail moved before the answer, nothing happened.
        if (tonumber(deleted) or 0) > 0 then
          ns.Print(L()("MSG_DELETED_COUNT", ns.Plural("COUNT_MAILS", deleted)))
        end
        RequestRefresh(panel)
      end, expected, stamp)
    end)
end

-------------------------------------------------------------
-- The collection run
--
-- MailService owns the handshake for one mail. What a run adds is bookkeeping:
-- how many mails came through, how many attachments the server refused and why,
-- and -- the part that matters -- whether the run reached the end of its queue
-- or was stopped. Reporting "Done" for a stopped run is what made the old
-- silent-loss bug invisible, so the three outcomes are kept apart:
--
--   left > 0      the run was STOPPED and that many queued mails are still in
--                 the mailbox. stopReason says which guard stopped it: the
--                 connection ("timeout"), or bags with no room left ("bags",
--                 which is a state rather than a failure -- see FinishRun),
--                 or the slots "Keep bag slots free" leaves free ("keep").
--   refused > 0   the server would not hand over some attachments, for
--                 reasons of those mails' own (Run.stuck counts the mails).
--                 Nothing was at risk.
--   neither       everything came through.
--
-- The run state lives here rather than on the shell's shared table: the shell
-- renders what this publishes and does not own it.
--
-- It also tallies MONEY, because a run is the only thing that knows which mails
-- it took. The banner above the list totals what is currently LISTED, which is a
-- different question with a different answer -- it changes as the player switches
-- segments and it says nothing about what this particular sweep brought in. The
-- two are the same arithmetic (MailEconomy) applied to two different sets, which
-- is why there is one function and not two definitions of "earned".
-------------------------------------------------------------

local Run = {
  active = false,
  panel = nil,
  -- The queued mails, in the order the run takes them (the order the list
  -- shows): each one's inbox index as the queue was built, and what it is --
  -- sender, subject and C.O.D. (MailService, "A queued mail, found again"),
  -- in parallel arrays kept between runs. `at` is where each is now: moved
  -- as the inbox moves (MailService, "the inbox, followed", from `stamp`),
  -- nil once the mail has gone. `lost` marks a place the inbox's log could
  -- not vouch for -- two alike, one of which went, or nothing lined up --
  -- and `at` is then only where it was: the mail is looked for by what it
  -- is (Run.Find).
  queue = {},
  sender = {},
  subject = {},
  cod = {},
  at = {},
  lost = {},
  stamp = 0,
  -- How many times each place in the queue has been found again after its
  -- take met another mail at its index ("moved", Run.Moved).
  again = {},
  -- Places given up on with their mail still in the box (Run.Moved,
  -- Run.Find): counted as left when the run ends, never as collected.
  dropped = 0,
  -- The mail being taken: its place, its index, and what Delete when done
  -- checks it against (RV.Before, written into `beforeT`).
  step = 0, stepIndex = nil, stepBefore = nil, beforeT = {},
  -- Each place's money, read before its first take (MailEconomy): what it
  -- earns and what it cost, added to the run's once (`tallied`) -- when it
  -- is done with, or, where the run ends or gives it up first, once gold
  -- was seen to come out of it (`took`). And its History record, handed to
  -- each take of it, so a mail taken again after "moved" stays one entry.
  econE = {}, econS = {}, tallied = {}, took = {}, record = {},
  -- The run takes mails the player picked or searched for, not a whole
  -- kind: a mail it cannot place is taken only when nothing else reads as
  -- it (Run.Find).
  subset = false,
  cursor = 0,
  current = nil,
  collected = 0,
  refused = 0,
  -- Mails the server refused for reasons of their own: the outcome's
  -- "Stuck: N", counted by mail as the title bar's is. `refused` counts items.
  stuck = 0,
  earned = 0,
  spent = 0,
  reason = nil,
  reasonMixed = false,
  -- Mails the run left where they are because of who sent them ("All mail
  -- takes"; BeginRun): said in the outcome, never counted as left behind.
  others = 0,
  -- Handed to every CollectMail of the run: { keepFree = N, moves = true }
  -- (BeginRun).
  opts = {},
  -- Mails a run keeping bag slots free left items in once it reached them,
  -- while it went on for the gold and for what fits a special bag or the
  -- reagent bag (RunStep, Run.OnCollected).
  kept = 0,
  -- The line under the title bar counts what there is to take: each
  -- place's share (its stacks, and one for its gold; at least one), the
  -- shares before it, and all of them, read from the headers as the run
  -- begins (Run.Shares). `taken` counts the takes landed in place `takenAt`
  -- (Run.Took), and `lineDone` is what the line was last told: it only
  -- rises (Run.LineTo).
  units = {}, before = {}, unitTotal = 0,
  taken = 0, takenAt = 0, lineDone = 0,
}

function CT.IsRunning()
  return Run.active and true or false
end

-- The queue, from the indices a builder handed over in the order the run
-- takes them, and what each mail is: read now, or as `ids` recorded it when
-- a question about them went up (the bag-space dialog), so the run takes
-- what the question described.
function Run.Load(queue, ids)
  local M = Mail()
  for i = 1, #queue do
    local index = queue[i]
    Run.queue[i], Run.at[i], Run.lost[i] = index, index, false
    if ids then
      Run.sender[i], Run.subject[i], Run.cod[i] = ids.sender[i], ids.subject[i], ids.cod[i]
    else
      Run.sender[i], Run.subject[i], Run.cod[i] = M.QueuedIdentity(index)
    end
  end
  -- What a question described was read when it went up (ids.stamp): its
  -- places are followed from then.
  Run.stamp = (ids and ids.stamp) or M.Stamp()
end

-- Every place followed to where its mail is now (MailService, "the inbox,
-- followed"). A place the log cannot vouch for keeps where it was, lost.
function Run.Follow()
  local M = Mail()
  local at, lost, stamp = Run.at, Run.lost, Run.stamp
  for i = 1, #Run.queue do
    local was = at[i]
    if was then
      local now = M.Rebase(was, stamp)
      if type(now) == "number" then
        at[i] = now
      elseif now == nil and not lost[i] then
        at[i] = nil
      else
        lost[i] = true
      end
    end
  end
  Run.stamp = M.Stamp()
end

-- Whether the mail at `index` is another place's: one still to come that
-- is known to be there, or one the run has handled that is known to be
-- there and still holds something (stuck, or left as it was). A twin of it
-- there is not place `i`'s to take. A place emptied, or lost, claims
-- nothing.
function Run.Claimed(index, i)
  local M, at, lost = Mail(), Run.at, Run.lost
  for j = 1, #Run.queue do
    if j ~= i and at[j] == index and not lost[j]
      and (j > Run.cursor or M.QueuedAt(index, Run.sender[j], Run.subject[j], Run.cod[j])) then
      return true
    end
  end
  return false
end

-- How many places from `i` on, still to come or being taken, read as place
-- `i`'s mail and are lost: the mails a search for it may be finding.
function Run.LostLike(i)
  local n = 0
  for j = i, #Run.queue do
    if (j == i or Run.lost[j]) and Run.sender[j] == Run.sender[i] and Run.subject[j] == Run.subject[i]
      and Run.cod[j] == Run.cod[i] then
      n = n + 1
    end
  end
  return n
end

-- The queued mail at place `i`, found in the inbox as it stands now: where
-- the run has followed it, checked against what it is with no string built.
-- nil when it has gone, or has been taken -- elsewhere, returned, expired:
-- the run passes over it rather than mistake another mail for it. Only a
-- place the inbox's log lost, or one that no longer reads as its mail where
-- it was followed, is looked for, by what it is: the nearest mail that
-- reads as it and is no other place's (twins are one another's). A run of
-- picked or searched mail takes that mail only when every mail that reads
-- as it is one of its own lost places; otherwise the place is given up,
-- its mail left as it is and counted as left (nil, "dropped").
function Run.Find(i)
  local M = Mail()
  Run.Follow()
  local guess = Run.at[i]
  if guess == nil then return nil end
  local sender, subject, cod = Run.sender[i], Run.subject[i], Run.cod[i]
  if not Run.lost[i] and M.QueuedAt(guess, sender, subject, cod) then return guess end
  local listed = tonumber((GetInboxNumItems())) or 0
  local best, gap, found = nil, nil, 0
  for index = 1, listed do
    if M.QueuedAt(index, sender, subject, cod) and not Run.Claimed(index, i) then
      found = found + 1
      local d = math.abs(index - guess)
      if not best or d < gap then best, gap = index, d end
    end
  end
  if not best then
    Run.at[i] = nil
    return nil
  end
  if Run.subset and found > Run.LostLike(i) then
    Run.dropped = Run.dropped + 1
    Run.lost[i] = true
    if Run.took[i] then Run.Tally(i) end
    return nil, "dropped"
  end
  Run.at[i], Run.lost[i] = best, false
  return best
end

-- Whether any of the queued mails can still be found, before a run starts on
-- what a question described.
function Run.AnyHere()
  local M = Mail()
  local listed = tonumber((GetInboxNumItems())) or 0
  for i = 1, #Run.queue do
    for index = 1, listed do
      if M.QueuedAt(index, Run.sender[i], Run.subject[i], Run.cod[i]) then return true end
    end
  end
  return false
end

local function Remaining()
  local left = #Run.queue - Run.cursor
  if Run.current then left = left + 1 end
  return max(left, 0)
end

function CT.RefreshRunStatus()
  if not Run.active then return end
  -- The line under the title bar: the items and gold taken or passed of
  -- all the run has to take (Run.LineTo; MailboxUI, 3b). The words count
  -- mails.
  local UI = ns.MailboxUI
  if UI and UI.RunLineStep then UI.RunLineStep(Run.lineDone, Run.unitTotal) end
  -- While Blizzard asks about gold from a stranger, the line says so.
  if Mail().StrangerAsking and Mail().StrangerAsking() then
    StatusActivity(L()["STATUS_STRANGER_GOLD"], "warning")
    return
  end
  StatusActivity(format(L()["STATUS_REMAINING"], Remaining()))
end

-- Blizzard's own dialog is asking the player about gold from a stranger
-- for a take of Postbox's, or has stopped (MailService, "Gold from a
-- stranger"): the line says so while it asks, and Postbox's window goes
-- below the dialog's layer so it never covers it.
function CT.StrangerAsking(asking)
  local UI = ns.MailboxUI
  if UI and type(UI.YieldToDialog) == "function" then UI.YieldToDialog(asking) end
  if asking then
    StatusActivity(L()["STATUS_STRANGER_GOLD"], "warning")
  elseif Run.active then
    CT.RefreshRunStatus()
  else
    StatusActivity(nil)
  end
end

-- The refusal reasons of a whole run, as the game gave them. Two attachments
-- can be refused for different reasons, and quoting one would misdescribe the
-- other, so a second different reason is said beside the first (and any more
-- after that are left to each mail's own line).
local function NoteReason(reason)
  if not reason or reason == "" or Run.reasonMixed then return end
  if Run.reason == nil then
    Run.reason = reason
  elseif Run.reason ~= reason then
    Run.reason, Run.reasonMixed = Run.reason .. " / " .. reason, true
  end
end

local function ResetRun()
  Run.active = false
  Run.current = nil
  Run.cursor = 0
  -- By pairs: a mail from the game itself has no sender, so the identity
  -- arrays can have holes that a length would stop at.
  for i in pairs(Run.sender) do Run.sender[i] = nil end
  for i in pairs(Run.subject) do Run.subject[i] = nil end
  Clear(Run.cod)
  for i in pairs(Run.at) do Run.at[i] = nil end
  Clear(Run.lost)
  for i in pairs(Run.again) do Run.again[i] = nil end
  Clear(Run.queue)
  Run.dropped, Run.subset, Run.kept = 0, false, 0
  for i in pairs(Run.econE) do Run.econE[i], Run.econS[i] = nil, nil end
  for i in pairs(Run.tallied) do Run.tallied[i] = nil end
  for i in pairs(Run.took) do Run.took[i] = nil end
  for i in pairs(Run.record) do Run.record[i] = nil end
  Run.opts.history, Run.opts.skipFetch, Run.opts.only = nil, nil, nil
  Run.collected = 0
  Run.refused = 0
  Run.stuck = 0
  Run.earned = 0
  Run.spent = 0
  Run.reason = nil
  Run.reasonMixed = false
  Run.others = 0
  Clear(Run.units)
  Clear(Run.before)
  Run.unitTotal, Run.taken, Run.takenAt, Run.lineDone = 0, 0, 0, 0
end

-- One line, at the end of a run, for the money that changed hands during it.
--
-- Both sides or one: a sweep of expired auctions earns nothing and a sweep of
-- purchases costs nothing, and "Earned 0g" is noise on either. Nothing is said
-- at all when neither side moved, which is the ordinary case for a mailbox full
-- of item mail -- a run that moved no gold should not announce that it did not.
--
-- Chat rather than the status line: the status line has one slot and a run's
-- OUTCOME owns it, and the outcome is the thing a player has to read.
--
-- Options > Mail tab > Gold summary in chat (runMoneyChat) switches this line
-- off, and only this line: the outcome's words and a C.O.D.'s receipt
-- (RV.SayCODPaid) are said whatever it is.
local function ReportRunMoney(earned, spent)
  if earned <= 0 and spent <= 0 then return end
  local UI = ns.MailboxUI
  if UI and UI.GetOption and not UI.GetOption("runMoneyChat") then return end

  local fmt = Helpers().FormatMoney
  local template
  if earned > 0 and spent > 0 then
    template = RawKey("MSG_RUN_EARNED_SPENT")
    if template then
      ns.Print(format(template, fmt(earned), fmt(spent)))
      return
    end
  end

  -- Either only one side moved, or the combined key is not in this locale yet.
  -- Two independent sentences say the same facts and cannot render as a broken
  -- template, so the fallback is the same shape as the normal path.
  if earned > 0 then
    local one = RawKey("MSG_RUN_EARNED")
    if one then ns.Print(format(one, fmt(earned))) end
  end
  if spent > 0 then
    local one = RawKey("MSG_RUN_SPENT")
    if one then ns.Print(format(one, fmt(spent))) end
  end
end

-------------------------------------------------------------
-- Run memory (.dev/SPEC-RunMemory.md): one small saved record per character
-- of the last run that ended badly, so the NEXT mailbox visit -- or the next
-- session -- opens with "last visit: N mails could not be taken" instead of
-- silence. A clean finish erases it; an inbox that emptied on its own erases
-- it at read time (Core/MailboxUI.lua, UpdateStatusSummary). Keyed by raw
-- GetRealmName()/UnitName like every other per-character table, stored at
-- the saved-variables root because profile values are boolean-only.
-------------------------------------------------------------

local function LastRunStore(create)
  -- Forever: the ruleset and the full name.
  local realm = ns.Helpers.PlayerRealm()
  local name = ns.Helpers.PlayerName()
  if type(realm) ~= "string" or realm == "" then return nil end
  if type(name) ~= "string" or name == "" then return nil end

  if create then
    local root = ns.Store.EnsurePath("lastRun")
    local byName = root[realm]
    if type(byName) ~= "table" then
      byName = {}
      root[realm] = byName
    end
    return byName, name
  end

  local root = ns.Store.Get("lastRun")
  local byName = type(root) == "table" and root[realm] or nil
  return type(byName) == "table" and byName or nil, name
end

function CT.GetLastRunRecord()
  local byName, name = LastRunStore(false)
  local record = byName and name and byName[name]
  if type(record) == "table" then return record end
  return nil
end

function CT.ClearLastRunRecord()
  local byName, name = LastRunStore(false)
  if byName and name then byName[name] = nil end
end

local function SaveLastRunRecord(collected, refused, left, reason, stopReason)
  local byName, name = LastRunStore(true)
  if not byName then return end
  local M = Mail()
  -- The registry's fingerprints, and what the character held of the items
  -- refused (the service's second value; nil for entries without).
  local stuck, held
  if M and M.StuckSnapshot then stuck, held = M.StuckSnapshot() end
  byName[name] = {
    at         = (type(time) == "function" and time()) or 0,
    collected  = collected,
    refused    = refused,
    left       = left,
    -- The game's own words, kept verbatim so the summary can attribute them
    -- the way every refusal message does.
    reason     = reason,
    stopReason = stopReason,
    -- The stuck registry's fingerprints ride along (capped in the service),
    -- so the next session can revive the per-mail markers, not just the
    -- sentence, and with them what the character held, so a revived marker
    -- still comes down when that drops. See SeedStuckFromRecord below.
    stuck      = stuck,
    held       = held,
  }
end

-- Run-memory bridge, called by the shell on mail open: the saved record's
-- fingerprints revive the live registry once per session, so the row
-- triangles and the Stuck count come back after a relog. After the seed the
-- live registry is the truth -- its entries re-validate against the live
-- inbox on every read, so anything resolved since simply never shows.
local recordSeeded = false

function CT.SeedStuckFromRecord()
  if recordSeeded then return end
  recordSeeded = true
  local record = CT.GetLastRunRecord()
  local M = Mail()
  if record and type(record.stuck) == "table" and M and M.SeedStuck then
    -- `held` is absent from records saved before it was kept; the service
    -- seeds their entries without it.
    M.SeedStuck(record.stuck, record.held)
  end
end

-- The closing half of the bridge, called by the shell when the mailbox
-- shuts: the record's fingerprints re-sync to whatever the registry holds
-- NOW. This is what makes relog survival independent of HOW a refusal
-- happened -- a run that finished wrote its record, but a run the player
-- walked out of writes nothing, a clean sweep of one category erases the
-- record while another category's mail is still stuck, and a single-click
-- take never touches the record at all. One sync at the boundary covers
-- every path. What it saves has been pruned of fingerprints whose mail has
-- gone whenever the whole inbox was in view (Mail.PruneStuck, on each inbox
-- update); with a truncated inbox they ride along, capped, and are filtered
-- at read.
function CT.SyncStuckRecord()
  local M = Mail()
  local snap, held
  if M and type(M.StuckSnapshot) == "function" then snap, held = M.StuckSnapshot() end
  local record = CT.GetLastRunRecord()
  if snap then
    if record then
      -- The stored table itself: writing through updates SavedVariables.
      record.stuck, record.held = snap, held
    else
      -- No run wrote a record this visit (walk-away, or a single take's
      -- refusal). The counts claim nothing -- the fingerprints are the
      -- payload, and /postbox debug is the counts' only reader.
      SaveLastRunRecord(0, 0, 0, nil, nil)
    end
  elseif record then
    record.stuck, record.held = nil, nil
  end
end

local function FinishRun(left, stopReason)
  local refused = Run.refused
  local stuck = Run.stuck
  local collected = Run.collected
  local reason = Run.reason
  local earned, spent = Run.earned, Run.spent
  local panel = Run.panel
  local keepFree = Run.opts.keepFree or 0
  -- Mail All mail left for who sent it: no part of `left`, which is mail
  -- the run was stopped short of, and nothing the record below keeps.
  local others = Run.others or 0
  -- For the line under the title bar: the places queued, and those given up
  -- on; where the line was told last, and all it had to take.
  local queued, dropped = #Run.queue, Run.dropped or 0
  local lineDone, unitTotal = Run.lineDone, Run.unitTotal
  -- The run's record ends here, while recording is on (Postbox.lua, 5b).
  local perf = ns.Perf
  if perf and perf.run then perf.RunEnd(stopReason or "done", collected) end
  ResetRun()
  -- The History clock seated where the run's counts left its plate
  -- (Theme.SeatGlyph): once, here, as RV.HistoryMoved does nothing while a
  -- run is going.
  do
    local hist = panel and panel.ViewToggle and panel.ViewToggle.history
    local T = Th()
    if hist and hist.Icon and T and T.SeatGlyph then T.SeatGlyph(hist.Icon) end
  end
  -- A run that keeps no slot free, filling the bags by its plan (BeginRun,
  -- keepFree 0), stopped at their last general slot: the bags are full, and
  -- it is said and held as a run the bags stopped (MailService, bags full),
  -- with no "Kept free". `filled` keeps its line's glow (below).
  local filled = stopReason == "keep" and keepFree <= 0
  if filled then
    stopReason = "bags"
    Mail().BagsFilled()
  end

  -- A bad ending is written down for next visit; a clean one erases the note.
  if (tonumber(left) or 0) > 0 or (tonumber(refused) or 0) > 0 then
    SaveLastRunRecord(collected, refused, left, reason, stopReason)
  else
    CT.ClearLastRunRecord()
  end

  -- Every outcome leads with what came out: "Collected: 12" alone when the
  -- run was clean, with the problem appended after an em dash when it was
  -- not. The count is this session's report and deliberately does NOT
  -- persist -- a reopen shows only what is still actionable (the summary
  -- layer's Stuck line); what was collected is already in the bags.
  --
  -- Coloured PER SEGMENT with inline escapes, not one layer tone for the
  -- whole line: a green fact and an amber problem sharing one sentence must
  -- not both wear the problem's colour. The em dash carries no colour of
  -- its own, so it renders in the label's default -- a neutral divider.
  local theme = ns.Theme
  local function Tinted(token, text)
    if theme and theme.Colorize then return theme.Colorize(token, text, "strip") end
    return text
  end
  local got = tonumber(collected) or 0
  local JOIN = " \226\128\148 " -- em dash, spaced
  -- The green half leads only when there is anything green to say:
  -- "Collected: 0 — Stuck: 1" buries the one fact that matters under a
  -- zero. A clean run still reports its zero ("Collected: 0" on an empty
  -- category is a truthful nothing-to-do).
  local function WithCollected(problemText)
    if got > 0 then
      return Tinted("positive", format(L()["STATUS_COLLECTED"], got))
        .. JOIN .. problemText
    end
    return problemText
  end

  -- Bags full is the character's state, not this run's alone (MailService,
  -- "Bags full"): whenever it holds as a run ends -- this run stopped on it,
  -- or an earlier one did and this one took what needed no room -- the
  -- outcome says how many mails are waiting for room, and the shell takes
  -- the line down by itself once there is room (MailboxUI.OnBagsFullChanged).
  local waiting = Run.Waiting()

  if left > 0 and stopReason ~= "bags" and stopReason ~= "keep" then
    RV.OthersSay(0)
    StatusOutcome(WithCollected(
      Tinted("negative", format(L()["STATUS_INCOMPLETE"], left))))
    ns.Print(ns.Plural("MSG_COLLECT_INCOMPLETE", left))
  else
    -- What All mail left from other senders ("All mail takes"), in words:
    -- "Not taken: 3 from other players", or nil.
    local note = RV.OthersSay(others)
    -- What stayed behind, by mail: the stuck ones, then the ones waiting for
    -- room, then a stop to keep slots free. Any of them, or none. `stuckPart`
    -- and `bagsPart` say whether the line still names those two: each can
    -- stop being true by itself, and the line is then written again without
    -- it, the rest as it was.
    local function Line(stuckPart, bagsPart)
      local problem
      if stuckPart and stuck > 0 then problem = Tinted("warning", format(L()["STATUS_PARTIAL"], stuck)) end
      if bagsPart and waiting > 0 then
        local full = Tinted("warning", format(L()["STATUS_BAGS_FULL"], waiting))
        problem = problem and (problem .. JOIN .. full) or full
      end
      -- Stopped by "Keep bag slots free": the run did what was asked, so
      -- "Kept free: 6 slots" is said in the line's own colour, as the mail
      -- left for who sent it is (below), and shaped "word: what" so a
      -- narrow line keeps "Kept free" (MailboxUI, 3a). Not a state -- the
      -- next run goes as far. Last, where it is what stayed behind and why;
      -- the tooltip says how many mails wait and where the setting is.
      if stopReason == "keep" then
        local kept = ns.Plural("STATUS_KEPT_FREE", keepFree)
        problem = problem and (problem .. JOIN .. kept) or kept
      end
      -- The mail left for who sent it is said after what came out and
      -- before what went wrong: in the line's own colour, since nothing is
      -- wrong with it, and where a line too long for its room keeps the
      -- problem longest (MailboxUI, 3a). Alone when nothing came out.
      if note then
        local said = note
        if got > 0 then said = Tinted("positive", format(L()["STATUS_COLLECTED"], got)) .. JOIN .. note end
        return problem and (said .. JOIN .. problem) or said
      end
      if problem then return WithCollected(problem) end
      return Tinted("positive", format(L()["STATUS_COLLECTED"], got))
    end
    StatusOutcome(Line(true, true))
    -- When room appears the bags part comes down (MailboxUI.OnBagsFullChanged),
    -- and once no mail is stuck any more -- what the character held of it
    -- dropped (MailboxUI.OnStuckLifted) -- the stuck part does: each by itself,
    -- in whichever order, leaving what the line still has to say.
    local UI = ns.MailboxUI
    if UI and type(UI.TagStatusOutcome) == "function" then
      if waiting > 0 and stuck > 0 then
        UI.TagStatusOutcome("bags", Line(true, false), "stuck", Line(false, true), Line(false, false))
      elseif waiting > 0 then
        UI.TagStatusOutcome("bags", Line(false, false))
      elseif stuck > 0 then
        UI.TagStatusOutcome("stuck", Line(false, false))
      end
    end
    -- The chat keeps the items: which of a mail's attachments stayed is what
    -- the game's words are about.
    if refused > 0 then
      local stayed
      if reason and reason ~= "" then
        stayed = ns.Plural("MSG_ITEMS_REFUSED_REASON", refused, reason)
      else
        stayed = ns.Plural("MSG_ITEMS_REFUSED", refused)
      end
      ns.Print(L()("MSG_COLLECT_PARTIAL", ns.Plural("COUNT_MAILS", collected), stayed))
    end
    if stopReason == "bags" then
      ns.Print(ns.Plural("MSG_COLLECT_STOPPED_BAGS", left))
    elseif stopReason == "keep" then
      -- The chat's sentence, and the words' tooltip under the whole line.
      local said = ns.Plural("MSG_COLLECT_STOPPED_KEEP", left, ns.Plural("COUNT_SLOTS", keepFree))
      ns.Print(said)
      if UI and type(UI.TagStatusKept) == "function" then UI.TagStatusKept(said) end
    end
  end

  -- The line under the title bar ends with the words (Run.LineEnd). The
  -- places it passed: all but those it was stopped short of; a place given
  -- up on was passed.
  Run.LineEnd(left, queued - left + dropped >= queued, stopReason, stuck, waiting, filled, lineDone, unitTotal)

  -- After the outcome, never instead of it: a stopped run's "3 left" is the line
  -- the player has to act on, and the money is context under it.
  ReportRunMoney(earned, spent)

  RequestRefresh(panel)
  Mail().RequestInboxRefresh()
end

-- The mailbox closed under the run. What it had already taken is still taken, so
-- the money is reported here too -- a sweep that is interrupted halfway is
-- exactly when a player wants to know what did come through.
local function StopRun()
  local panel = Run.panel
  local earned, spent = Run.earned, Run.spent
  local perf = ns.Perf
  if perf and perf.run then perf.RunEnd("closed", Run.collected) end
  ResetRun()
  StatusMailboxClosed()
  -- The line holds where the run was, in the words' warning tone (the
  -- window closes with the mailbox, and it with it).
  local UI = ns.MailboxUI
  if UI and UI.RunLineEnd then UI.RunLineEnd(nil, nil, true, "warning", true) end
  ReportRunMoney(earned, spent)
  RequestRefresh(panel)
end

local function RunStep()
  if not Run.active then return end
  if not MailboxOpen() then
    -- The player walked away mid-run. Stop where we are and say so.
    StopRun()
    return
  end

  -- The next queued mail, in the order the list shows, found where it is
  -- now (Run.Find). One no longer in the inbox is passed over, never
  -- mistaken for another mail.
  local index
  repeat
    Run.cursor = Run.cursor + 1
    if Run.cursor > #Run.queue then
      -- The end of the queue: every place given up on is still in the box,
      -- and the mails left to keep bag slots free are said as that stop.
      if Run.kept > 0 then
        FinishRun(Run.dropped + Run.kept, "keep")
      else
        FinishRun(Run.dropped)
      end
      return
    end
    local why
    index, why = Run.Find(Run.cursor)
    -- A mail the run had begun on (its take answered "moved") that has gone
    -- since, or holds nothing now: its takes emptied it, as far as anything
    -- shows, and what came out of it is counted.
    if not index and why ~= "dropped" and Run.record[Run.cursor] then
      Run.collected = Run.collected + 1
      local perf = ns.Perf
      if perf and perf.run then perf.RunEmptied() end
      Run.Tally(Run.cursor)
    end
    -- Past the bag slots the run keeps free, a mail holding only items, none
    -- of which fits a special bag or the reagent bag with room, is passed
    -- over here, as its take would answer it (MailService, Mail.KeptBack):
    -- no command, not marked read, left as it is and counted as kept. Here
    -- in the loop, so a box of such mails is walked in one pass, not by a
    -- take answered and the next step called from inside it, mail by mail.
    if index and Mail().KeptBack(index, Run.opts) then
      if Run.took[Run.cursor] then Run.Tally(Run.cursor) end
      Run.kept = Run.kept + 1
      index = nil
    end
  until index

  Run.current = index
  -- The line: every place before this one is passed, its share whole
  -- (taken, skipped, refused, kept back or given up). A place taken again
  -- after "moved" keeps the takes counted in it.
  if Run.takenAt ~= Run.cursor then Run.takenAt, Run.taken = Run.cursor, 0 end
  Run.LineTo(Run.before[Run.cursor])
  CT.RefreshRunStatus()
  RequestRefresh(Run.panel, true)

  -- Read BEFORE the mail's first take, because the take is what removes the
  -- evidence: a mail emptied of its money reports zero, and one emptied
  -- completely is deleted by the server and its index names a different mail
  -- entirely. A mail taken again after "moved" keeps what was read then, and
  -- its History record.
  local i = Run.cursor
  local _, _, _, _, money, _, _, _, wasRead = GetInboxHeaderInfo(index)
  if Run.econE[i] == nil then
    Run.econE[i], Run.econS[i] = MailEconomy(index, Mail().ClassifyMail(index), money)
    -- A run of one thing alone (Run.opts.only): an item's leaves the gold
    -- where it is, and the gold's brings no purchase out.
    local only = Run.opts.only
    if only == "money" then Run.econS[i] = 0 elseif only ~= nil then Run.econE[i] = 0 end
  end
  Run.opts.history = Run.record[i]
  -- Taken from before and read since: its body came with that take's fetch.
  Run.opts.skipFetch = (Run.record[i] ~= nil and wasRead) and true or nil
  -- The mail being taken, for its answer (Run.OnCollected): its place, its
  -- index and what Delete when done checks it against, kept on the run
  -- rather than in a closure per mail.
  Run.step, Run.stepIndex = i, index
  Run.stepBefore = RV.HeldSomething(index) and RV.Before(index, Run.beforeT) or nil

  Mail().CollectMail(index, Run.OnCollected, Run.opts)
end

-- The answer for the mail being taken (RunStep).
function Run.OnCollected(status, refused, reason, refusal, _, took, record)
  local i, index, before = Run.step, Run.stepIndex, Run.stepBefore
  Run.current = nil
  RequestRefresh(Run.panel, true)

  if not Run.active then return end
  Run.record[i] = record
  if (tonumber(took) or 0) > 0 then Run.took[i] = true end

  if status == "closed" then
    if Run.took[i] then Run.Tally(i) end
    StopRun()
    return
  end

  -- The take met another mail at the index and left it alone, before this
  -- one was emptied: nothing is counted, and the mail is found again.
  if status == "moved" then return Run.Moved() end

  if status == "busy" or status == "timeout" then
    -- Something is wrong with the run itself: the server stopped
    -- acknowledging commands, or the command channel was not ours to use at
    -- all. Either way the next command could be silently discarded. Stop, and
    -- count this mail plus everything still queued as left behind.
    if Run.took[i] then Run.Tally(i) end
    FinishRun(Remaining() + 1 + Run.dropped + Run.kept, "timeout")
    return
  end

  -- The run keeps bag slots free and has reached them (Run.opts.keepFree):
  -- what of this mail fitted above them came out, and the rest stays in it.
  -- Only the gold of a mail that had some came out of it past that point,
  -- so only then is it tallied. The run goes on past this mail, counted as
  -- kept: a later one's gold needs no room, and what fits a special bag or
  -- the reagent bag with room still goes (MailService, Mail.KeepFreeGoesOn).
  -- A mail holding nothing more it may take is passed over before its take
  -- (RunStep, Mail.KeptBack), and the end of the queue says the stop.
  if status == "refused" and refusal == "keep" then
    if Run.took[i] then Run.Tally(i) end
    Run.kept = Run.kept + 1
    return Run.Next()
  end

  -- The player answered Blizzard's question about this mail's gold from a
  -- stranger with Cancel: the gold stays in the mail and none of it came
  -- out. Items the server refused there are counted as ever; then the next.
  if status == "refused" and refusal == "stranger" then
    local n = tonumber(refused) or 0
    if n > 0 then
      Run.refused = Run.refused + n
      Run.stuck = Run.stuck + 1
      NoteReason(reason)
    end
    return Run.Next()
  end

  -- Past the two statuses that mean "the take may not have happened", so the
  -- money did change hands -- including on a REFUSED take, where the server
  -- declines specific attachments and hands over the money and the rest
  -- regardless. Tallied before the bag-space guard below, which can end the
  -- run on this very mail.
  Run.Tally(i)

  if status == "refused" and refusal == "bags" then
    -- The one refusal that stops the run: the bags are full (the service
    -- has set its bags-full state and marked nothing on the mail). Every
    -- further take would be refused too, and each mail walked past would be
    -- marked read for nothing. The mail just refused still holds its items,
    -- so it counts as left alongside everything still queued.
    FinishRun(Remaining() + 1 + Run.dropped + Run.kept, "bags")
    return
  elseif status == "refused" then
    -- A fact about those items, not about the run: record them and keep
    -- going, because one item the player cannot hold must not block every
    -- other mail in the queue. Counted by mail for the outcome, by item for
    -- the chat line. A count of 0 is a mail left as it was with nothing
    -- recorded (a take that never landed, unexplained): it is neither, and
    -- its words, if any, are not the refusals' the chat line quotes.
    local n = tonumber(refused) or 0
    Run.refused = Run.refused + n
    if n > 0 then
      Run.stuck = Run.stuck + 1
      NoteReason(reason)
    end
  else
    Run.collected = Run.collected + 1
    local perf = ns.Perf
    if perf and perf.run then perf.RunEmptied() end
  end

  -- An emptied letter goes before the next mail, in the "delete" read-mail
  -- mode; then the next mail (Run.Next).
  if status == "collected" then
    -- (An emptied letter stays as Done mail: widens the folded columns.)
    RV.FoldJoin(index)
    RV.AutoDelete(Run.panel, index, before, nil, Run.Next)
  else
    Run.Next()
  end
end

-------------------------------------------------------------
-- The run, between two mails
--
-- Nothing waits. A mail the run has emptied may be on its way out -- one
-- with no text of its own, which the client deletes a moment later
-- (MailService, "Mail on its way out") -- and its going moves every mail
-- above it down one; the run takes mail in the order the list shows, so the
-- next one is often above it. The service knows which mails it is waiting
-- on to go and follows every place through their going, and through new
-- mail coming in (MailService, "the inbox, followed"): the next mail is
-- taken at once, where it is, and each take is judged where its mail is.
-------------------------------------------------------------

-- How many times one queued mail is found again after its take met another
-- mail at its index, before the run gives it up for the next press.
Run.AGAIN = 2

-- The take could not follow its mail ("moved": the inbox moved in a way it
-- could not line up). Nothing was counted; the mail is looked for again by
-- what it is (Run.Find) and taken, up to Run.AGAIN times. Past that it is
-- given up, left as it is, and counted as left when the run ends.
function Run.Moved()
  local i = Run.cursor
  local tries = (Run.again[i] or 0) + 1
  Run.again[i] = tries
  Run.lost[i] = true
  if tries <= Run.AGAIN then
    Run.cursor = i - 1
  else
    Run.dropped = Run.dropped + 1
    -- Given up with gold already out of it: that gold came through.
    if Run.took[i] then Run.Tally(i) end
  end
  RunStep()
end

-- The line under the title bar to `n` of the run's shares, never back.
function Run.LineTo(n)
  n = tonumber(n) or 0
  if n <= Run.lineDone then return end
  Run.lineDone = n
  local UI = ns.MailboxUI
  if UI and UI.RunLineStep then UI.RunLineStep(n, Run.unitTotal) end
end

-- A take of the place being taken landed (MailService, opts.onTake): one
-- more of its share, never past it -- a header that counted short leaves the
-- line waiting at the share's end until the run moves on.
function Run.Took()
  -- Counted on the run's record while recording is on (Postbox.lua, 5b).
  local perf = ns.Perf
  if perf and perf.run then perf.RunTake() end
  local i = Run.cursor
  if not Run.active or Run.takenAt ~= i then return end
  local u = Run.units[i]
  if not u then return end
  local n = Run.taken + 1
  Run.taken = n
  Run.LineTo(Run.before[i] + (n < u and n or u))
end
-- One function for every mail of every run, set once.
Run.opts.onTake = Run.Took

-- How many mails wait for bag room while the bags are full (MailService,
-- "Bags full"): 0 when they are not.
function Run.Waiting()
  local M = Mail()
  return (M.BagsFull and M.BagsFull() and M.BagsWaiting and M.BagsWaiting()) or 0
end

-- The line under the title bar ends as its take ended (MailboxUI, 3b): one
-- that took all it queued runs out to the end and glows; one whose words
-- name something holds a beat where it stopped, in the colour they wear
-- (its own for the kept slots alone, which wear none), then fades. `left`,
-- the mails it was stopped short of, `stopReason` and `stuck` as FinishRun
-- has them, `waiting` (Run.Waiting) and `filled` (a run filling the bags by
-- its plan). `passed`: every place passed, and the line has all it had to
-- take, whatever stayed in a mail; stopped short, it stays where it was
-- told last (`lineDone` of `unitTotal`). A run's end (FinishRun) and a
-- take of one mail's (RV.OneLineEnd) are ended by this one rule. `one`, a
-- take of one mail: it writes no outcome whose parts come down by
-- themselves (its stuck mail and its wait for room are said by the line's
-- summary), so its held line keeps its whole beat (`lasting`, MailboxUI).
function Run.LineEnd(left, passed, stopReason, stuck, waiting, filled, lineDone, unitTotal, one)
  local UI = ns.MailboxUI
  if not (UI and UI.RunLineEnd) then return end
  local done = passed and unitTotal or lineDone
  if left > 0 and stopReason ~= "bags" and stopReason ~= "keep" then
    UI.RunLineEnd(done, unitTotal, true, "negative", true)
  elseif filled and stuck == 0 and Run.planGot >= unitTotal then
    -- Filled to the last slot, all its plan said taken: it runs out to the
    -- end as a kept-free run's line does (below), whatever "Bags full" says.
    UI.RunLineEnd(unitTotal, unitTotal)
  elseif stuck > 0 or waiting > 0 then
    UI.RunLineEnd(done, unitTotal, true, "warning", stopReason == "keep" or one == true)
  elseif stopReason == "keep" and Run.planned and Run.planGot >= unitTotal then
    -- A run the player was asked about took all its plan said (Run.Shares,
    -- Run.TookPlanned; kept as they were by ResetRun): it runs out to the
    -- end as a finished run's line does, its words saying the kept slots.
    -- Short of its plan, it holds where it stopped, as below.
    UI.RunLineEnd(unitTotal, unitTotal)
  elseif stopReason == "keep" then
    UI.RunLineEnd(done, unitTotal, true, nil, true)
  else
    UI.RunLineEnd(done, unitTotal)
  end
end

-- A take of one mail that is no run -- a row's click, the reading view's
-- Take all, a C.O.D. mail's tile in the one bag -- draws the line as a run
-- of that one mail would: begun on its share (Run.Share), so a take of two
-- things or more draws it and a take of one does not; a step for each take
-- that lands (MailService, opts.onTake: RV.OneLineTook, one function for
-- every such take); and ended by the run's own rule (Run.LineEnd), from the
-- take's answer. Begun only where the take will have the channel (no run,
-- nothing else taking), right before it is sent. Its count lives on the
-- run's table, apart from the run's own.
Run.oneOn, Run.oneTotal, Run.oneDone = false, 0, 0

function RV.OneLineBegin(index, only)
  if Run.active or Run.oneOn or Mail().IsBusy() or not MailboxOpen() then return end
  Run.oneOn, Run.oneTotal, Run.oneDone = true, Run.Share(index, only), 0
  local UI = ns.MailboxUI
  if UI and UI.RunLineBegin then UI.RunLineBegin(Run.oneTotal, 2) end
end

-- One more of the mail's share, never past it (as Run.Took).
function RV.OneLineTook()
  if not Run.oneOn then return end
  local n = Run.oneDone + 1
  if n > Run.oneTotal then return end
  Run.oneDone = n
  local UI = ns.MailboxUI
  if UI and UI.RunLineStep then UI.RunLineStep(n, Run.oneTotal) end
end

-- The take's answer (status, refused, kind: Mail.CollectMail's), read as
-- Run.OnCollected reads it for a run of this one mail: the mailbox closed
-- under it as StopRun ends; the bags full, a mail left; a timeout, left
-- with the run stopped; items refused, one stuck; else the mail passed.
-- An answer no run of it gives ("moved", "busy") ends where it stands with
-- nothing said.
function RV.OneLineEnd(status, refused, kind)
  if not Run.oneOn then return end
  Run.oneOn = false
  local UI = ns.MailboxUI
  if not (UI and UI.RunLineEnd) then return end
  local done, total = Run.oneDone, Run.oneTotal
  if status == "closed" then
    UI.RunLineEnd(nil, nil, true, "warning", true)
  elseif status == "timeout" then
    Run.LineEnd(1, false, "timeout", 0, Run.Waiting(), false, done, total, true)
  elseif status == "refused" and kind == "bags" then
    Run.LineEnd(1, false, "bags", 0, Run.Waiting(), false, done, total, true)
  elseif status == "collected" or status == "refused" then
    local stuck = (status == "refused" and (tonumber(refused) or 0) > 0) and 1 or 0
    Run.LineEnd(0, true, nil, stuck, Run.Waiting(), false, done, total, true)
  else
    UI.RunLineEnd(done, total)
  end
end

-- One mail's share of the line, from its header and its item ids before
-- its first take: its stacks and one for its gold, at least one (a letter,
-- a C.O.D. the run leaves); where one thing alone is taken (MailService,
-- opts.only), the stacks of that item, at least one, and one for the gold
-- alone. The run's places and a take of one mail (RV.OneLineBegin) are
-- counted by this one rule.
function Run.Share(index, only)
  if only == "money" then return 1 end
  if only ~= nil then
    local n = Mail().OnlyCount(index, only)
    return n > 1 and n or 1
  end
  local _, _, _, _, money, _, _, items = GetInboxHeaderInfo(index)
  local u = (tonumber(items) or 0) + (((tonumber(money) or 0) > 0) and 1 or 0)
  return u > 1 and u or 1
end

-- Each place's share of the line as the run begins (Run.Share). In place,
-- in the run's own arrays: `before[i]` the shares ahead of place i, and
-- `before[#queue + 1]` all of them.
-- `planned`, for a run the player was asked about first (RV.AskKept): each
-- place's share is what the plan the question counted takes of it, its
-- stacks and one for its gold (MailService, Mail.KeepFreePlan), and a mail
-- it passes over whole has none, so the line's end is where the plan ends.
function Run.Shares(only, planned)
  local units, before, sum = Run.units, Run.before, 0
  for i = 1, #Run.queue do
    local u
    if planned then
      u = planned[i] or 0
    else
      u = Run.Share(Run.at[i] or Run.queue[i], only)
    end
    units[i], before[i] = u, sum
    sum = sum + u
  end
  before[#Run.queue + 1] = sum
  Run.unitTotal = sum
end

-- A run on a plan (Run.Shares' `planned`) counts every take that lands, the
-- line's own count aside (which stops at each place's share): `planGot`. A
-- run whose takes reach its plan's total ran its plan out, the line goes to
-- its end (FinishRun), and one that took more than planned (a stack joined
-- one in the bags) does too. Both set by BeginRun for every run.
Run.planned, Run.planGot = false, 0
function Run.TookPlanned()
  if Run.active then Run.planGot = Run.planGot + 1 end
  return Run.Took()
end

-- Place `i`'s money into the run's, once.
function Run.Tally(i)
  if Run.tallied[i] or Run.econE[i] == nil then return end
  Run.tallied[i] = true
  Run.earned = Run.earned + Run.econE[i]
  Run.spent = Run.spent + Run.econS[i]
end

-- The next mail, once this one is done with (and, in the "delete" read-mail
-- mode, deleted: RV.AutoDelete).
function Run.Next()
  if not Run.active then return end
  RunStep()
end

-- `subset`: the queue is mail the player picked or searched for, not a
-- whole kind (Run.Find). `others`: how many mails the queue's builder left
-- out for who sent them (All mail's, info.left), for the outcome. `only`:
-- the one thing the run takes from each mail (MailService, opts.only).
local function BeginRun(panel, queue, ids, subset, others, only)
  ResetRun()
  Run.Load(queue, ids)
  Run.subset = subset and true or false
  Run.others = tonumber(others) or 0
  -- What a question described has all gone while it waited: nothing to run.
  if ids and not Run.AnyHere() then
    ResetRun()
    RequestRefresh(panel)
    return
  end
  Run.active = true
  Run.panel = panel
  -- "Keep bag slots free", read once for the run: the service stops before
  -- the item take that would go below it (MailService, RunPlan). One table
  -- for every mail of every run, not one per mail. And a take that meets
  -- another mail at its index answers "moved": the run finds it again.
  -- With none kept (Never), a run the player was asked about (RV.AskKept,
  -- ids.units) fills the bags to their last general slot by the same rule,
  -- 0 kept, and stops there before the game is asked for a stack with no
  -- slot; every other run keeps nothing (nil) and goes as it always has.
  local keep = RV.KeepFreeSlots()
  Run.opts.keepFree = (keep > 0 or (ids and ids.units)) and keep or nil
  -- And the general slots free as it begins: a run that begins below the
  -- kept number still takes what fits a special bag (MailService,
  -- Mail.KeepFreeGoesOn), as its question counted.
  Mail().KeepFreeFloor((Mail().FreeBagSlots()))
  Run.opts.moves = true
  Run.opts.only = only
  -- Indices shift under a run; an overlay addressed by index cannot survive it.
  if panel.Detail then panel.Detail:Hide() end
  RV.FanClose(true)
  -- The line under the title bar, by the items and gold there are to take,
  -- for a run with more than one (MailboxUI, 3b): one mail of many stacks
  -- draws it, one stack or one mail's gold alone does not. A run the player
  -- was asked about counts what the question counted (ids.units).
  local planned = ids and ids.units or nil
  Run.planned, Run.planGot = planned ~= nil, 0
  Run.opts.onTake = planned and Run.TookPlanned or Run.Took
  Run.Shares(only, planned)
  local UI = ns.MailboxUI
  if UI and UI.RunLineBegin then UI.RunLineBegin(Run.unitTotal, 2) end
  -- The visit's count of mail sent back or deleted by hand starts again,
  -- as the run's line takes the last outcome off (UI.NoteMarked).
  if UI and UI.TallyReset then UI.TallyReset() end
  CT.RefreshRunStatus()
  -- Recorded whole while recording is on (Postbox.lua, 5b), from here to
  -- FinishRun or StopRun.
  local perf = ns.Perf
  if perf and perf.RunBegin then perf.RunBegin() end
  RunStep()
end

-- A run that fills the bags and will not take everything its queue holds.
-- The run's plan (MailService, Mail.KeepFreePlan) says how many of the
-- queue's stacks it takes -- those that join a stack of their item in the
-- bags, those above the kept slots and those that fit a special bag or the
-- reagent bag -- and the same plan is the line's total once it begins
-- (Run.Shares), so the two never disagree. Keeping bag slots free (1 to 12)
-- is the player's answer already: the run begins unasked, takes what fits
-- above them and says where it stopped. With none kept (Never) the player is
-- asked first, and nothing is taken or marked read before the answer.
-- -> true where the question went up or the run began; false where the plan
-- takes every stack, and the run begins as it would have.
--
-- The dialog is not modal, so the question snapshots the whole queue it
-- describes and what each mail is: the run finds each again by what it is
-- (Run.Find). Another run or take started meanwhile keeps the channel; the
-- answer then starts nothing. Cancel leaves every mail as it is. A run begun
-- unasked follows the same snapshot.
function RV.AskKept(panel, queue, subset, others, only, free, keep, reagent)
  local M = Mail()
  local units = {}
  local usable = math.max(0, free - keep)
  local taken, total, gold = M.KeepFreePlan(queue, usable, only, units)
  if taken >= total then return false end
  local planned = {}
  local ids = { sender = {}, subject = {}, cod = {}, stamp = M.Stamp(), units = units }
  for i = 1, #queue do
    planned[i] = queue[i]
    ids.sender[i], ids.subject[i], ids.cod[i] = M.QueuedIdentity(queue[i])
  end
  if keep > 0 then
    BeginRun(panel, planned, ids, subset, others, only)
    return true
  end
  -- "Room for 6 of 13 stacks: you have 6 slots free (+4 kept free)."; with
  -- none kept (Never) the kept part is not said (RV.KeptExtra). The
  -- special bags' part is what the plan put in them. The gold needs no slot
  -- and all of it comes out: said, so it is not read as left behind.
  local extra = RV.KeptExtra(free, keep) .. RV.ReagentExtra(reagent) .. RV.SpecialExtra()
  Confirm(POPUP_BAGSPACE, L()["BAGSPACE_CONFIRM_ACCEPT"], L()["COD_CONFIRM_CANCEL"],
    ns.Plural("MSG_KEEPFREE_PARTIAL", taken, ns.Plural("COUNT_STACKS", total),
      ns.Plural("COUNT_SLOTS", usable), extra, gold and L()["MSG_KEEPFREE_GOLD"] or ""),
    function()
      if Run.active or Mail().IsBusy() then return end
      BeginRun(panel, planned, ids, subset, others, only)
    end)
  return true
end

-- Bag space is checked before a single mail is marked read. Collecting marks
-- every queued mail read, which resets its expiry clock and moves it out of the
-- actionable view, so doing that for mails whose attachments cannot physically
-- fit is the damaging part.
-- `only`, `indices`: a run that takes one thing alone -- an item's id, every
-- stack of it, or "money", the gold -- from the mails at `indices`, in their
-- order (the bag view's tile, Core/BagView.lua). Every rule below holds for
-- it as for any run; the bags are asked for those stacks only.
local function StartCategoryRun(panel, category, only, indices)
  if Run.active or Mail().IsBusy() then return end
  -- While the arrange mode previews sample mail the list holds samples, not
  -- inbox indices: nothing may be queued from it.
  if panel._preview then return end
  if not MailboxOpen() then
    ns.Print(L()["ERR_OPEN_MAILBOX_LOOT"])
    return
  end

  -- Under a search the primary takes the mails on screen -- the list this
  -- panel last built -- and nothing else. The category buttons are withdrawn
  -- while a search is on, so `all` is the only category that can arrive here
  -- in that state. Whichever mails a run takes, it takes them in the order
  -- the list draws them (RV.RunOrder).
  local order = RV.RunOrder(panel)
  local queue, info
  -- Picked or searched mail, or the stuck filter's: a subset of the box,
  -- where a twin of a queued mail is not the run's to take (Run.Find).
  local subset = Selecting(panel) or Searching(panel) or StuckOnly(panel) or RV.Filtering(panel)
  if only ~= nil then
    -- The mails that hold it, as the list shows them: a narrowing like a
    -- search's. An item's stacks in mail held back (stuck, or waiting for
    -- bag room) stay, as a sweep leaves them; the gold needs no room and is
    -- taken wherever it is, as a click on each mail would take it. Never a
    -- C.O.D. either way.
    queue, info = Mail().BuildQueueFor(indices, "all", only == "money")
    subset = true
  elseif Selecting(panel) then
    -- The picked rows, and of those only the ones the button names: the
    -- primary takes them all, a category button the picked mail of its
    -- kind, a group's button the picked mail from its characters (never a
    -- C.O.D.). The selection is the narrowing that counts, over a search as
    -- well: the primary under a selection takes every pick, so a button
    -- takes its kind of every pick. The selection is spent by the run
    -- whatever comes of it: collecting moves the inbox's indices, and a
    -- refused run leaves ordinary uncollected mail, which the next press
    -- picks up as such. Picked one by one, they are tried as a click on
    -- each row would be, stuck or not.
    queue, info = Mail().BuildQueueFor(SelectionIndices(panel, order), category, true)
    ClearSelection(panel)
  elseif Searching(panel) or StuckOnly(panel) or RV.Filtering(panel) then
    -- The rows on screen, narrowed again by the sweep's own category. The
    -- stuck filter and the menu's filter (RV.Filtering) are narrowings
    -- like a search: the buttons count what they show, so they take what
    -- they show. The stuck filter's rows are the stuck mails the
    -- player asked to see, so the primary ("Shown") retries them as it
    -- would a selection; the category sweeps still leave them be.
    queue, info = Mail().BuildQueueFor(order or panel._filtered, category,
      StuckOnly(panel) and category == "all")
  else
    -- All mail over the whole box takes what "All mail takes" names
    -- (RV.AllTakes: nil for every mail). A sweep takes its own kind.
    queue, info = Mail().BuildQueue(category, order, category == "all" and RV.AllTakes() or nil)
  end
  if not order and only == nil then RV.SortAsListed(queue) end

  -- The inbox is still arriving: GetInboxNumItems reports 0 between MAIL_SHOW
  -- and the first MAIL_INBOX_UPDATE while a request for it is out (with none
  -- out it holds the game's last list), and an index whose header has not
  -- landed is left out of the queue. Running now would sweep a truncated list
  -- and then report a clean finish over the mails it never saw.
  if info.unloaded > 0 or (info.numItems == 0 and info.totalItems > 0) then
    StatusOutcome(L()["STATUS_READY"])
    Mail().RequestInboxRefresh()
    RequestRefresh(panel)
    return
  end

  -- One thing alone, and none of it a run may take: held back, or gone
  -- since its tile was drawn. Nothing is said of the box.
  if only ~= nil and #queue == 0 then
    if (info.heldBack or 0) > 0 then RefreshIdleSummary() end
    RequestRefresh(panel)
    return
  end

  -- Everything the client shows is dealt with but the server holds more:
  -- the click asks for the next batch rather than answering "Nothing to
  -- collect".
  if #queue == 0 and (tonumber(info.totalItems) or 0) > (tonumber(info.numItems) or 0) then
    StatusOutcome(L()["STATUS_READY"])
    Mail().RequestInboxRefresh()
    RequestRefresh(panel)
    return
  end

  if #queue == 0 then
    -- Everything it matched is stuck or waiting for bag room: not "Nothing
    -- to collect", and the status line already says which.
    if (info.heldBack or 0) > 0 then
      RefreshIdleSummary()
    elseif (info.left or 0) > 0 then
      -- Nothing for All mail to take, and mail it leaves for who sent it
      -- ("All mail takes"): the line says how many, not "Nothing to
      -- collect".
      StatusOutcome(RV.OthersSay(info.left))
    else
      -- The press found nothing to take: said as the empty list says it.
      StatusOutcome(L()["STATUS_NOTHING"], "positive")
    end
    RequestRefresh(panel)
    return
  end

  -- The general bags, and of the special bags and the reagent bag only what
  -- the queued attachments fit (MailService.QueueRoom: a reagent in the
  -- reagent bag, an herb in an herb bag; a soul bag takes nothing mail
  -- brings). What it says is the general bags' number, as All mail's tooltip
  -- does, with the reagent bag's room and what special bags take said apart
  -- (RV.ReagentExtra, RV.SpecialExtra).
  local free, reagent = Mail().FreeBagSlots()
  if free ~= nil then
    -- "Keep bag slots free": the run fills only the general slots above
    -- that, so they are the room it has (0 keeps none). Said as the slots it
    -- may fill, with the kept ones after them: "you have 3 slots free (+2
    -- kept free)".
    local keep = RV.KeepFreeSlots()
    local usable = math.max(0, free - keep)
    local fits, needed, general = Mail().QueueRoom(queue, usable, only)
    -- Not everything fitting: the run fills the general slots down to the
    -- kept ones (with none kept, Never, to the last one, 0 kept) in the
    -- order the list shows, stack by stack, a mail's stacks included, and
    -- goes on past them for the gold, for what joins a stack of its item in
    -- the bags and for what fits a special bag or the reagent bag (RunStep,
    -- Run.OnCollected; MailService, RunPlan): it takes every mail of the
    -- queue as far as the bags allow and says where it stopped. At Never it
    -- asks first, in stacks; with slots kept it begins unasked (RV.AskKept,
    -- below). It does not begin at all where nothing could come out (below).
    local filling = general > usable
    if filling and (fits > 0 or usable > 0 or needed > general) then
      filling = "run"
    elseif filling and only == nil then
      -- No slot above the kept ones, no mail that fits whole and nothing for
      -- a special bag: only a mail's gold could still come out.
      for i = 1, #queue do
        local _, _, _, _, money = GetInboxHeaderInfo(queue[i])
        if (tonumber(money) or 0) > 0 then
          filling = "run"
          break
        end
      end
    end
    if filling and filling ~= "run" then
      if usable < free then
        -- Nothing could come out above the slots kept free (`filling`), and
        -- there are free slots: no dialog about bag space the player can see
        -- is there, just the run's own stop, before anything is marked
        -- read. Said as a run
        -- stopped by it says it ("Kept free: 6 slots", in the line's own
        -- colour), with nothing collected before it and no run's line.
        StatusOutcome(ns.Plural("STATUS_KEPT_FREE", keep))
        local said = ns.Plural("MSG_COLLECT_STOPPED_KEEP", #queue, ns.Plural("COUNT_SLOTS", keep))
        ns.Print(said)
        local UI = ns.MailboxUI
        if UI and type(UI.TagStatusKept) == "function" then UI.TagStatusKept(said) end
        RequestRefresh(panel)
        return
      end
      if keep > 0 then
        -- No general slot free at all, slots kept, and nothing that needs
        -- none: the bags are full. Said as a run they stopped says it ("Bags
        -- full: 3 left", in the warning tone, and its chat line), before
        -- anything is marked read, with no popup and no run's line, and held
        -- as such until a slot frees (MailService, Mail.BagsFilled); the
        -- line's part comes down with it.
        local M = Mail()
        M.BagsFilled()
        local text = format(L()["STATUS_BAGS_FULL"], M.BagsWaiting())
        local T = ns.Theme
        if T and T.Colorize then text = T.Colorize("warning", text, "strip") end
        StatusOutcome(text)
        local UI = ns.MailboxUI
        if UI and type(UI.TagStatusOutcome) == "function" then UI.TagStatusOutcome("bags", nil) end
        ns.Print(ns.Plural("MSG_COLLECT_STOPPED_BAGS", #queue))
        RequestRefresh(panel)
        return
      end
      -- Nothing at all would fit (Never). Refuse before anything is marked
      -- read.
      local need, have = ns.Plural("COUNT_SLOTS", needed), ns.Plural("COUNT_SLOTS", usable)
      local extra = RV.KeptExtra(free, keep) .. RV.ReagentExtra(reagent) .. RV.SpecialExtra()
      ShowNotice(L()("MSG_BAGS_FULL", need, have, extra))
      return
    end
    -- The run fills down to the kept slots (or, with none kept, to the last
    -- slot) and will not take all of its queue: asked first at Never, begun
    -- unasked with slots kept (RV.AskKept), unless its plan takes every
    -- stack.
    if filling == "run" and RV.AskKept(panel, queue, subset, info.left, only, free, keep, reagent) then return end
  end

  BeginRun(panel, queue, nil, subset, info.left, only)
end
-- For a sweep drawn outside this file: a character group's button starts its
-- run here with the token "group:<id>" (Core/CharacterGroups.lua).
CT.StartCategoryRun = StartCategoryRun

-- The Mail tab's own parts the bag view is built from (Core/BagView.lua),
-- read there at call time: one copy of each rule, in this file.
CT.Bag = {
  RV = RV, AV = AV, HV = HV,
  VIEW_COLLECT = VIEW_COLLECT, VIEW_HISTORY = VIEW_HISTORY, VIEW_DONE = VIEW_DONE, DIVIDER = DIVIDER,
  EMPTY_SLOT_ART = EMPTY_SLOT_ART, ROW_WARNING = ROW_WARNING, WARNING_GLYPH = WARNING_GLYPH,
  ProbeAtlas = ProbeAtlas, PinScrollBar = PinScrollBar, ConfirmCOD = ConfirmCOD,
  ItemRefusedMessage = ItemRefusedMessage, StatusMailboxClosed = StatusMailboxClosed, StuckLine = StuckLine,
  RefreshIdleSummary = RefreshIdleSummary, MailboxOpen = MailboxOpen, ExpiryState = ExpiryState,
  ClearSelection = ClearSelection, StatusActivity = StatusActivity, StatusOutcome = StatusOutcome,
}

-------------------------------------------------------------
-- The detail view
--
-- An overlay over the collect screen: at the 520px window minimum there is no
-- room for a two-pane layout.
--
-- Three bands, bottom-anchored in this order: the action row, then the
-- attachment row, then the body. They are separate frames and the body's bottom
-- inset follows the two below it, which is what makes the Delete control
-- reachable -- in the previous build it sat at the bottom-left underneath the
-- first three attachment slots, which were created later at the same frame
-- level and therefore ate every click on it.
-------------------------------------------------------------

local DETAIL_ACTIONS = { "Back", "Collect", "Reply", "Return", "Delete" }

local function LayoutDetailActions(detail)
  local T = Th()
  local M = T.Metrics
  local shown = detail._shownActions
  Clear(shown)
  for i = 1, #DETAIL_ACTIONS do
    local button = detail[DETAIL_ACTIONS[i]]
    if button:IsShown() then shown[#shown + 1] = button end
  end
  if #shown == 0 then
    detail.ActionRow:SetHeight(1)
    return
  end

  local available = UsableWidth(detail.ActionRow, FALLBACK_PANEL_WIDTH - 2 * M.inset)
  -- Measured, longest-member-wins, and it wraps rather than overflowing: the
  -- four fixed-width buttons this replaces needed ~456px of a ~460px panel in
  -- English, and German "Zurueckschicken" did not fit its 100px allowance at
  -- all.
  local per, lines = T.LayoutRow(shown, available, {
    height = M.controlHeight,
    gap = M.tightGap,
    minWidth = M.buttonMinWidth,
  })
  local perLine = ceil(#shown / max(lines, 1))

  for i = 1, #shown do
    local line = floor((i - 1) / perLine)
    local column = (i - 1) - line * perLine
    shown[i]:ClearAllPoints()
    shown[i]:SetPoint("TOPLEFT", detail.ActionRow, "TOPLEFT",
      column * (per + M.tightGap), -line * (M.controlHeight + M.tightGap))
  end

  detail.ActionRow:SetHeight(lines * M.controlHeight + (lines - 1) * M.tightGap)
end

local function LayoutDetailSlots(detail)
  local T = Th()
  local M = T.Metrics
  -- The tiles in row order: the coin first when there is gold, then the
  -- item slots that hold something.
  local tiles = detail._tiles
  if not tiles then
    tiles = {}
    detail._tiles = tiles
  end
  Clear(tiles)
  if detail.MoneySlot and (detail._money or 0) > 0 then tiles[#tiles + 1] = detail.MoneySlot end
  for i = 1, detail._slotCount or 0 do tiles[#tiles + 1] = detail.Slots[i] end

  local count = #tiles
  if count <= 0 then
    detail.SlotRow:SetHeight(1)
    detail.SlotRow:Hide()
    return
  end

  local available = UsableWidth(detail.SlotRow, FALLBACK_PANEL_WIDTH - 2 * M.inset)
  local step = M.slotSize + M.tightGap
  local perLine = max(1, floor((available + M.tightGap) / step))
  local lines = ceil(count / perLine)

  for i = 1, count do
    local slot = tiles[i]
    local line = floor((i - 1) / perLine)
    local column = (i - 1) - line * perLine
    slot:ClearAllPoints()
    slot:SetPoint("TOPLEFT", detail.SlotRow, "TOPLEFT", column * step, -line * step)
  end

  detail.SlotRow:SetHeight(lines * step - M.tightGap)
  detail.SlotRow:Show()
end

-- The header is two stacked strings beside a fixed-size icon, so where the
-- metadata line starts is the taller of the two -- which no anchor can express.
-- Recomputed whenever the text or the width changes; the subject wraps, so its
-- height is a function of both.
local function LayoutDetailHeader(detail)
  local T = Th()
  local M = T.Metrics
  local headerHeight = (detail.Sender:GetStringHeight() or 0)
    + M.tightGap + (detail.Subject:GetStringHeight() or 0)
  detail.Info:ClearAllPoints()
  detail.Info:SetPoint("TOPLEFT", detail, "TOPLEFT", M.inset, -(M.inset + headerHeight + M.gap))
  detail.Info:SetPoint("RIGHT", detail, "RIGHT", -M.inset, 0)
end

local function LayoutDetail(detail)
  LayoutDetailActions(detail)
  LayoutDetailSlots(detail)
  LayoutDetailHeader(detail)
end

-- Forward declared: a refused take has to repaint the metadata line, and the
-- painter is defined further down beside the rest of the overlay's content.
local PaintDetailContent

-- The reading view across the C.O.D. its own tile pays. The overlay names its
-- mail by fingerprint, C.O.D. included, and the header reads the C.O.D. as 0
-- once the first take has paid it: a mail with several items is the same
-- mail afterwards, still holding the rest (RunPlan follows the same change
-- for Take all). A tile take on a C.O.D. the player has just confirmed is
-- armed before it is issued; a refresh that finds the mail reading as that
-- take's paid form leaves the overlay up until the take reports; the report
-- adopts the paid fingerprint, once, or the overlay closes as it always has.

-- detail, index, cod -> the tile take about to be issued, armed on the
-- overlay; nil where there is nothing to follow: no C.O.D., a take that
-- would empty the mail (one item, which goes as any emptied mail does), or a
-- channel another take owns (the click is answered "busy", nothing issued).
function RV.ArmPaidTake(detail, index, cod)
  if (tonumber(cod) or 0) <= 0 or Mail().IsBusy() then return nil end
  local _, _, sender, subject, money, _, _, itemCount = GetInboxHeaderInfo(index)
  if (tonumber(itemCount) or 0) < 2 and (tonumber(money) or 0) <= 0 then return nil end
  local take = { index = index, from = detail.fingerprint, paid = FingerprintOf(sender, subject, 0) }
  detail._paidTake = take
  return take
end

-- detail -> whether the overlay waits for its armed take to report: the mail
-- at its index reads as the take's paid form (same sender and subject,
-- nothing owed) and still holds something.
function RV.AwaitsPaidTake(detail)
  local take = detail._paidTake
  if not take or detail.fingerprint ~= take.from or detail.mailIndex ~= take.index then return false end
  if Fingerprint(take.index) ~= take.paid or not RV.HeldSomething(take.index) then return false end
  take.held = true
  return true
end

-- detail, take, landed -> whether the overlay now follows the paid mail. The
-- one place the paid form is adopted: the take landed, the overlay still
-- shows the mail it was confirmed on, and that mail is at its index, paid and
-- holding something. From then on the fingerprint reads nothing owed, so a
-- mail that owes a C.O.D. never matches it, and every take still goes through
-- ConfirmCOD. Anything else disarms, and an overlay held for this report is
-- checked now, as the refresh it waited through would have.
function RV.SettlePaidTake(detail, take, landed)
  if not take or detail._paidTake ~= take then return false end
  detail._paidTake = nil
  if landed and detail:IsShown() and detail.fingerprint == take.from
    and detail.mailIndex == take.index and Fingerprint(take.index) == take.paid
    and RV.HeldSomething(take.index) then
    detail.fingerprint = take.paid
    return true
  end
  if take.held then CloseDetailIfStale(detail._panel) end
  return false
end

-- Whether the click being handled is a modified one.
function RV.Modified()
  if type(IsModifiedClick) == "function" then return IsModifiedClick() and true or false end
  return (IsShiftKeyDown() or IsControlKeyDown() or IsAltKeyDown()) and true or false
end

-- A modified click on a mail's item tile is the game's item rules, as on
-- its own mail tiles: Shift links, Ctrl tries on (HandleModifiedItemClick),
-- and whatever it leaves is nothing, never the plain click's take. The link
-- where the body is not loaded yet is the item's own, by id. `slot` nil is
-- the gold tile, which has no item to link. True when a modifier was held.
function RV.ModifiedItemClick(index, slot)
  if not RV.Modified() then return false end
  if not slot or type(HandleModifiedItemClick) ~= "function" then return true end
  local link = GetInboxItemLink(index, slot)
  if not link then
    local _, itemID = GetInboxItem(index, slot)
    if itemID and C_Item and type(C_Item.GetItemInfo) == "function" then
      local _, generic = C_Item.GetItemInfo(itemID)
      link = generic
    end
  end
  if link then HandleModifiedItemClick(link) end
  return true
end

local function TakeOneAttachment(detail, slot)
  -- RV.Acting, not detail.mailIndex: a take is a command, and it may only be
  -- aimed at an index the overlay is bound to as the inbox now stands, that
  -- still names the mail it is showing.
  --
  -- The itemLink guard carries the case where no fetch landed. A mail's links
  -- are not loaded until its body is fetched, and the fetch declines while
  -- another sequence owns the command channel -- so in an overlay opened at that
  -- moment the slots show what the client knows and stay inert, rather than
  -- firing a take the service would answer "collected" to and blanking a slot
  -- whose item never moved.
  local index, slotIndex = RV.Acting(detail), slot.slotIndex
  if not index or not slotIndex then return end
  -- Shift- and Ctrl-click link and try on, as the fan's tiles do.
  if RV.ModifiedItemClick(index, slotIndex) then return end
  if not slot.itemLink then return end

  -- The FIRST take from a C.O.D. mail pays the whole amount, so the same
  -- confirmation the Collect button gets stands in front of a slot click too.
  -- For everything else ConfirmCOD calls straight through. Its accept
  -- re-verifies the mail's identity against the fingerprint read at the
  -- click; the take is aimed at that index and goes only while the overlay
  -- still shows that same mail there. The dialog is not modal, and the
  -- overlay can be turned to another mail under it (Back, another row), so
  -- what it shows after the wait is not the mail the player answered for.
  local clicked = detail.fingerprint
  ConfirmCOD(index, function(what, at)
    -- Where the mail is as the answer comes: the view follows it there.
    index = at or index
    if not detail:IsShown() or detail.fingerprint ~= clicked or LiveIndex(detail) ~= index then return end
    local _, _, _, _, _, codBefore = GetInboxHeaderInfo(index)
    codBefore = tonumber(codBefore) or 0
    local paying = RV.ArmPaidTake(detail, index, codBefore)

    Mail().TakeAttachment(index, slotIndex, function(status, refused, reason, _, paid)
      local panel = detail._panel
      -- The view bound again to where its mail is now, before anything is
      -- painted: an inbox update while the take held the channel can have
      -- moved it, and the index the take went to may name another mail by
      -- now. Everything below paints from the view's own binding.
      if status ~= "busy" and status ~= "closed" then CloseDetailIfStale(panel) end
      local followed = RV.SettlePaidTake(detail, paying, status == "collected")
      -- A confirmed C.O.D. that was just paid, from the service's evidence.
      RV.SayCODPaid(paid)
      -- The slot is cleared only once the item has actually left the mailbox.
      -- Blanking it on a timeout, or on a take the server refused, would tell
      -- the player it was collected while it is still sitting there. It stays
      -- clickable, so a retry is their decision rather than an automatic one.
      if status == "busy" then return end
      if status == "closed" then
        StatusMailboxClosed()
        return
      end
      -- Every other answer binds the list, the fan and the view again on the
      -- next frame, so no click on them is left behind an update this take
      -- held the channel through. The index stopped naming the mail before
      -- the take went ("moved"): nothing was sent, and the refresh closes the
      -- view if its mail has gone.
      RequestRefresh(panel)
      if status == "moved" then return end
      if status == "timeout" then
        ns.Print(L()["MSG_MAIL_TIMEOUT"])
        return
      end
      local live = LiveIndex(detail)
      if status == "refused" or (tonumber(refused) or 0) > 0 then
        ns.Print(ItemRefusedMessage(reason))
        -- The domain has just recorded this mail as stuck, and the overlay is
        -- still the screen the player is looking at. Repainting puts the
        -- reason in the metadata line where the click was, instead of only in
        -- a chat message and on a row hidden behind this frame.
        if live then
          PaintDetailContent(detail, live)
          LayoutDetail(detail)
        end
        RefreshIdleSummary()
        return
      end

      -- Taking one attachment can compact the others downwards, so never
      -- assume the slot is now empty: re-read it, where the mail is now.
      local link = live and GetInboxItemLink(live, slotIndex)
      if link then
        local _, _, texture, count, quality = GetInboxItem(live, slotIndex)
        if texture then slot.Icon:SetTexture(texture) end
        Th().SlotQuality(slot, quality, 0)
        slot.Count:SetText((tonumber(count) or 0) > 1 and tostring(count) or "")
        RV.ShowMark(slot.Mark, slot.MarkShadow, RV.MarkOnIcon() and RV.AtlasOf(RV.MarkOf(link)) or nil)
        slot.itemLink = link
      else
        slot.Icon:Hide()
        slot.Count:SetText("")
        slot.itemLink = nil
        slot:Hide()
      end
      -- The same mail, paid: repainted as it reads now, with nothing owed.
      if followed and live then
        PaintDetailContent(detail, live)
        LayoutDetail(detail)
      end
    end, { allowCOD = true, history = detail._history, clicked = what })
  end)
end

local function BuildDetailSlot(detail, i)
  local T = Th()
  local slot = CreateFrame("Button", nil, detail.SlotRow, "BackdropTemplate")
  slot:SetSize(T.Metrics.slotSize, T.Metrics.slotSize)
  slot.slotIndex = i

  -- The native empty-slot art IS the look. Nothing opaque goes over it: the
  -- previous build laid this down, shaded it, then applied a full-alpha card
  -- surface above both, so the art was dead pixels.
  local art = slot:CreateTexture(nil, "BACKGROUND")
  art:SetAllPoints()
  art:SetTexture(EMPTY_SLOT_ART)
  art:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  slot.Icon = slot:CreateTexture(nil, "ARTWORK")
  slot.Icon:SetAllPoints()
  slot.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  slot.Icon:Hide()

  -- The item's quality mark and the count over it, by the icons' rules
  -- (RV.PlaceMark, RV.IconRule.EnsureCount), on a frame over the slot,
  -- as a fan tile has them.
  local over = CreateFrame("Frame", nil, slot)
  over:SetAllPoints(slot)
  slot.Mark, slot.MarkShadow = RV.NewMark(over)
  RV.PlaceMark(slot.Mark, slot.MarkShadow, slot.Icon, T.Metrics.slotSize)
  slot.Count = RV.IconRule.NewCount(over)
  slot.Count:Show()
  RV.IconRule.EnsureCount(slot.Count, slot.Icon, T.Metrics.slotSize)

  -- The client's own square slot highlight, additively blended -- the same one
  -- the compose screen's attachment slots use, so the two grids of item slots
  -- hover identically. It was a flat 15% white wash: a colour this file chose
  -- for itself, and the last one in it.
  local highlight = slot:CreateTexture(nil, "HIGHLIGHT")
  highlight:SetAllPoints()
  highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
  highlight:SetBlendMode("ADD")

  -- The card border and nothing else: no fill, no grain, and NOT tagged as a
  -- themed panel -- an item slot is not a panel and both skins would paint over
  -- its art if it claimed to be one.
  T.ApplySlot(slot)

  -- SetInboxItem rather than SetHyperlink on the stored link: the link is nil
  -- until the mail's body has been fetched, so a link-based tooltip is dead on
  -- exactly the mails a preview exists for. Addressed by mail and slot, and the
  -- mail is re-verified on every hover -- indices slide down whenever a mail
  -- below this one is emptied.
  -- No "does this slot hold anything" guard: a slot is shown only while it does,
  -- and a hidden frame receives no OnEnter.
  slot:SetScript("OnEnter", function(self)
    local index = LiveIndex(detail)
    if not index then return end
    -- The hint line the fan's tiles carry: what the tile does beyond a click.
    if ShowAttachmentTooltip(self, index, self.slotIndex) then
      Th().TipHint(RV.TileHint(index, self.slotIndex))
      GameTooltip:Show()
    end
  end)
  slot:SetScript("OnLeave", function() GameTooltip:Hide() end)
  slot:SetScript("OnClick", ns.Guard(function(self) TakeOneAttachment(detail, self) end))
  slot:Hide()

  return slot
end

local function HideDetail(panel)
  if panel.Detail then panel.Detail:Hide() end
end

-- The detail is addressed by inbox index, and an index stops naming its mail
-- the moment the mail is emptied. Rather than closing on every refresh -- which
-- used to need a timer, because reading a mail marks it read and refreshes the
-- list underneath the thing just opened -- the overlay follows its mail to
-- where it is on every refresh and closes only when its mail has actually
-- gone (or cannot be told from another), or when a run is shifting indices
-- wholesale. A tile take paying the mail's C.O.D. is waited for
-- (RV.AwaitsPaidTake).
--
-- An overlay that stays keeps its line about why the mail is still here: the
-- stuck registry can let a refusal go while nothing else about the mail moves
-- (the character now holds fewer of what was refused, MailService held.Check),
-- and its lift repaints through this refresh. The line is written again only
-- when the registry's verdict differs from the one it shows (detail._stuck).
function CloseDetailIfStale(panel)
  local detail = panel.Detail
  if not detail or not detail:IsShown() then return end
  -- A read letter kept in Done follows no index: it stays while Mail Memory
  -- keeps it (RV.KeptHolds), and goes as any view does when a run starts.
  if detail._kept then
    if Run.active or not RV.KeptHolds(detail._kept) then detail:Hide() end
    return
  end
  if Run.active then
    detail:Hide()
    return
  end
  -- The view follows its mail to where it is now (MailService, "the inbox,
  -- followed"), whatever the count says -- two updates can move it and
  -- leave the count as it was -- and closes when the mail has gone or
  -- cannot be told from another: a twin of it sliding into its index reads
  -- exactly as it does. `_gen` is the inbox's mark it is bound at
  -- (RV.Acting), and its History record follows with it (RV.RecordFor).
  local was = detail.mailIndex
  local at = Mail().Rebase(was, detail._stamp)
  if type(at) ~= "number" then
    detail:Hide()
    return
  end
  detail.mailIndex = at
  local take = detail._paidTake
  if take and take.index == was then take.index = at end
  detail._stamp, detail._gen = Mail().Stamp(), Mail().InboxGen()
  local record = detail._history
  if record and record.stamp then record.at, record.stamp = at, detail._stamp end
  local index = LiveIndex(detail)
  if not index then
    if not RV.AwaitsPaidTake(detail) then detail:Hide() end
    return
  end
  -- And the view as a whole is painted again when the mail emptied (or
  -- filled) under it -- the last tile or the coin taken here, or a take from
  -- anywhere else: Collect stands while it holds something
  -- (PaintDetailContent), so Collect showing or not is what the bar was
  -- painted for, and the repaint gives the bar reopening the mail would
  -- show (Return giving way to Delete). Once per change, never per refresh.
  -- So is it when the mail's kind moved since it was painted (`_kind`): an
  -- invoice the body's fetch brought, which settles an auction's outcome
  -- and its figures, lands after the view was painted.
  if Mail().StuckReason(index) ~= detail._stuck
    or RV.HeldSomething(index) ~= (detail.Collect:IsShown() and true or false)
    or Mail().ClassifyMail(index) ~= detail._kind then
    PaintDetailContent(detail, index)
    LayoutDetail(detail)
  end
end

-------------------------------------------------------------
-- The detail view :: the body
--
-- Opening a mail shows the mail, all of it, immediately. There is no longer a
-- "Show message" gate in front of the body of an unread one.
--
-- The gate was never about the text. GetInboxText fetches the body AND marks the
-- mail read, and while the screen's headline numbers counted the READ FLAG that
-- meant a peek silently moved a number the player was not looking at -- so the
-- cost had to be stated and consented to. The numbers count CONTENT now (see
-- "One taxonomy" at the top of this file): reading a mail moves nothing it was
-- not already true of, the row's unread dot goes out on the next refresh, and
-- that is the whole of the effect. Which is exactly how every mail client the
-- player has ever used behaves.
--
-- `_bodyFetched` survives, because it is not friction: Collect's `skipFetch` is
-- a claim that this mail's attachment links are already loaded, and only a fetch
-- that actually WENT OUT can make it. Mail().FetchMailBody declines while
-- another sequence owns the command channel, so the flag follows what happened
-- rather than what was intended.
-------------------------------------------------------------

-- The body area, showing whatever the fetch returned. nil is "no fetch went
-- out"; "" is "the mail genuinely has no text". Both read the same to the
-- player, and only the first leaves `skipFetch` unclaimable.
local function ShowBody(detail, text)
  detail._bodyFetched = (text ~= nil)
  detail.BodyText:SetText((text and text ~= "") and text or L()["DETAIL_NO_BODY"])
  detail.BodyChild:SetHeight(max(detail.BodyText:GetStringHeight() or 10, 10))
  detail.BodyScroll:SetVerticalScroll(0)
  detail.BodyScroll:Show()
end

-------------------------------------------------------------
-- The detail view :: its own ground
--
-- One mail, read on its own. Nothing behind it may show through -- not a row of
-- the list, not the segment captions it covers, not the totals banner. Two
-- separate things were letting them:
--
--   THE SURFACE FOLLOWED THE WINDOW'S OPACITY. The overlay is a card, and a
--   card is part of the window's surface -- which under a host-UI skin is
--   painted at whatever background opacity the user set, so at 70% the list
--   underneath was legible THROUGH the mail's own header. Theme's popup floor
--   exists for exactly this, but it is applied to cards that FLOAT (toplevel or
--   raised out of their parent's strata) and this one deliberately does not
--   float: it is a panel-sized overlay, not a dialog. So it lays its own ground.
--
--   THE LIST WAS STILL THERE. Even an all-but-opaque ground composites what is
--   under it, and a list of rows is high-contrast text. It is hidden outright
--   while the overlay is up -- which is both cheaper and more honest than
--   trimming the last few per cent of alpha out of a stack of frames.
--
-- The ground is a texture on a HOLDER FRAME one level below the overlay, and
-- that is not tidiness. A host skin's first act on one of our panels is to fade
-- every texture region the frame owns to alpha 0 so that its own art is what
-- shows (Core/Skin_EllesmereUI.lua, ShimFadeRegions); a region of a CHILD frame
-- is not a region of the overlay, so the sweep never reaches it, and a child one
-- level down draws beneath everything the skin then paints on top. Same
-- construction as Core/Theme.lua's popup floor, for the same reason.
-------------------------------------------------------------

-- Above the popup floor's 0.95: this one covers a dense list rather than a
-- couple of controls, and the last two per cent are the difference between "very
-- faint" and "not there".
local DETAIL_GROUND_ALPHA = 0.98

-- The host's own window fill where a skin publishes one, so the ground is the
-- colour that skin would have used rather than a Postbox grey under its art.
-- Re-resolved on every paint: EllesmereUI's baseline moves on a profile switch.
local function DetailGroundColor()
  local skin = ns.Skin
  if skin and type(skin.GetHostBaseline) == "function" then
    local ok, r, g, b = pcall(skin.GetHostBaseline)
    if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then
      return r, g, b
    end
  end
  local fill = Th().Colors.surface
  return fill[1], fill[2], fill[3]
end

local function PaintDetailGround(detail)
  local art = detail and detail.__pbGround
  if not art then return end
  local r, g, b = DetailGroundColor()
  art:SetColorTexture(r, g, b, DETAIL_GROUND_ALPHA)
  -- Region alpha and colour alpha MULTIPLY, so the line above is only half of
  -- it: anything that faded this region would otherwise survive the repaint.
  art:SetAlpha(1)
end

local function BuildDetailGround(detail)
  local level = tonumber((detail.GetFrameLevel and detail:GetFrameLevel())) or 1
  local holder = CreateFrame("Frame", nil, detail)
  holder:SetAllPoints(detail)
  holder:SetFrameLevel(max(0, level - 1))
  detail.__pbGroundHolder = holder

  detail.__pbGround = holder:CreateTexture(nil, "BACKGROUND", nil, -8)
  detail.__pbGround:SetAllPoints(holder)
  PaintDetailGround(detail)
end

local function BuildDetail(panel)
  local T = Th()
  local M = T.Metrics

  local detail = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  -- Inset like the list it covers: the same margin the top row, the list
  -- area and the footer keep from the panel's edges, so the overlay is
  -- exactly as wide as the tabs above it rather than running to the window.
  detail:SetPoint("TOPLEFT", panel, "TOPLEFT", M.inset, -M.inset)
  detail:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -M.inset, M.inset)
  detail:SetFrameLevel(panel:GetFrameLevel() + 20)
  detail:EnableMouse(true)
  T.ApplyCard(detail)
  BuildDetailGround(detail)
  detail._panel = panel
  detail._shownActions = {}
  detail._infoParts = {}
  detail.Slots = {}

  -- Bottom band 1: the actions. Anchored to the panel's own bottom edge, so
  -- nothing created later can be drawn over them.
  detail.ActionRow = CreateFrame("Frame", nil, detail)
  detail.ActionRow:SetPoint("BOTTOMLEFT", detail, "BOTTOMLEFT", M.inset, M.inset)
  detail.ActionRow:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", -M.inset, M.inset)
  detail.ActionRow:SetHeight(M.controlHeight)

  -- Bottom band 2: the attachments, above the actions and never overlapping.
  detail.SlotRow = CreateFrame("Frame", nil, detail)
  detail.SlotRow:SetPoint("BOTTOMLEFT", detail.ActionRow, "TOPLEFT", 0, M.gap)
  detail.SlotRow:SetPoint("BOTTOMRIGHT", detail.ActionRow, "TOPRIGHT", 0, M.gap)
  detail.SlotRow:SetHeight(M.slotSize)

  for i = 1, Mail().MAX_ATTACHMENTS do
    detail.Slots[i] = BuildDetailSlot(detail, i)
  end

  -- The coin tile: gold in a mail, shown where the items are and taken the
  -- way an item is. It used to be a number in the metadata line only, and
  -- a sale's proceeds read as a fact about the mail rather than as the
  -- thing there was to collect from it. First in the row, before any item.
  local money = CreateFrame("Button", nil, detail.SlotRow, "BackdropTemplate")
  money:SetSize(M.slotSize, M.slotSize)
  local moneyArt = money:CreateTexture(nil, "BACKGROUND")
  moneyArt:SetAllPoints()
  moneyArt:SetTexture(EMPTY_SLOT_ART)
  moneyArt:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  money.Icon = money:CreateTexture(nil, "ARTWORK")
  money.Icon:SetAllPoints()
  money.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  money.Icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
  money.Count = RV.IconRule.NewCount(money)
  money.Count:Show()
  -- Where an item tile's count stands (RV.IconRule.EnsureCount), as the
  -- fan's gold tile has it.
  RV.IconRule.EnsureCount(money.Count, money.Icon, M.slotSize)
  local moneyHighlight = money:CreateTexture(nil, "HIGHLIGHT")
  moneyHighlight:SetAllPoints()
  moneyHighlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
  moneyHighlight:SetBlendMode("ADD")
  T.ApplySlot(money)
  money:SetScript("OnEnter", function(self)
    -- As the fan's gold tile says it: the sum, and what a click does.
    local T2 = Th()
    T2.TipBegin(self)
    T2.TipTitle(L()["LABEL_GOLD"] .. Helpers().FormatMoney(detail._money or 0))
    T2.TipHint(L()["FAN_GOLD_HINT"])
    GameTooltip:Show()
  end)
  money:SetScript("OnLeave", function() GameTooltip:Hide() end)
  money:SetScript("OnClick", ns.Guard(function()
    local index = RV.Acting(detail)
    if not index then return end
    -- A modified click is never the plain click's take, as on the item tiles
    -- beside it and the fan's coin; with no item to link, it does nothing.
    if RV.ModifiedItemClick(index, nil) then return end
    -- The mail the view is bound to: its fingerprint and the stamp its index
    -- was read at, held to until the command goes (Mail.TakeMoney).
    Mail().TakeMoney(index, function(status)
      if status == "busy" then return end
      if status == "closed" then
        StatusMailboxClosed()
        return
      end
      if status == "timeout" then
        ns.Print(L()["MSG_MAIL_TIMEOUT"])
        RequestRefresh(panel)
        return
      end
      -- Re-read rather than assumed: the header says whether the gold went,
      -- where the view's mail is now. Painted once: where the gold was all
      -- the mail held, the refresh has painted its going already, and the
      -- view shows the gold the header does (detail._money).
      CloseDetailIfStale(panel)
      local live = LiveIndex(detail)
      if live then
        local _, _, _, _, left = GetInboxHeaderInfo(live)
        if (tonumber(left) or 0) ~= detail._money then
          PaintDetailContent(detail, live)
          LayoutDetail(detail)
        end
      end
      RequestRefresh(panel)
    end, detail._history, detail.fingerprint, detail._stamp)
  end))
  money:Hide()
  detail.MoneySlot = money

  for i = 1, #DETAIL_ACTIONS do
    detail[DETAIL_ACTIONS[i]] = T.CreateButton(nil, detail.ActionRow)
  end
  detail.Back:SetText(L()["BTN_BACK"])
  detail.Collect:SetText(L()["BTN_TAKE_ALL"])
  detail.Reply:SetText(L()["BTN_REPLY"])
  detail.Return:SetText(L()["BTN_RETURN"])
  detail.Delete:SetText(DeleteLabel())

  -- Back on a letter that is finished with -- read, and nothing left in it --
  -- deletes it in the "delete" read-mail mode; History keeps what it said.
  -- Back only: Escape and the tab switching away also hide this, and neither
  -- is a player saying they are done with the letter. And only a letter
  -- History holds from this reading -- read here for the first time, or
  -- emptied here -- which is also what makes "History keeps what it said"
  -- true. An old letter opened again stays under the divider until the
  -- player clears it, as the option's description promises.
  --
  -- Every button below acts on the mail the view is bound to as the inbox
  -- now stands (RV.Acting): behind an update, a click does nothing, and the
  -- view is bound again for the next.
  detail.Back:SetScript("OnClick", function()
    -- A read letter kept in Done (RV.ShowKept) names no inbox mail.
    if detail._kept then
      detail:Hide()
      return
    end
    local index, behind = RV.Acting(detail)
    if behind then return end
    detail:Hide()
    local record = detail._history
    if index and record and record.entry then
      RV.AutoDelete(panel, index, RV.Before(index), record)
    end
  end)

  detail.Collect:SetScript("OnClick", ns.Guard(function()
    local index = RV.Acting(detail)
    if not index then return end
    detail:Hide()
    -- skipFetch is a claim that this mail's attachment links are already loaded,
    -- and only a fetch that actually went out can make it. Opening the overlay
    -- asks for one, but the service declines while another sequence owns the
    -- command channel -- so the flag follows what happened rather than what was
    -- asked for. MailService re-checks it anyway; a caller should still not be
    -- asserting something it does not know.
    CollectSingleMail(panel, index, {
      skipFetch = detail._bodyFetched and true or false,
      history = detail._history,
    })
  end))

  detail.Reply:SetScript("OnClick", ns.Guard(function()
    -- While a send is under way the form is that send's: said in chat, and
    -- the letter stays open.
    local Send = ns.SendTab
    if Send and type(Send.ReplyWaits) == "function" and Send.ReplyWaits() then return end
    -- A read letter kept in Done (RV.ShowKept): to the sender Postbox kept
    -- with it, which no index can move.
    local kept = detail._kept
    if kept then
      detail:Hide()
      CT.RequestReply(kept.sender, detail.Subject:GetText() or "")
      return
    end
    -- Verified like the rest: this reads a sender off an index, and addressing a
    -- reply to whoever slid into that slot is the one way this button can be
    -- quietly wrong.
    local index = RV.Acting(detail)
    if not index then return end
    local _, _, sender = GetInboxHeaderInfo(index)
    detail:Hide()
    CT.RequestReply(sender, detail.Subject:GetText() or "")
  end))

  detail.Return:SetScript("OnClick", ns.Guard(function()
    -- Verified: returning a mail is irreversible and reindexes the inbox, so it
    -- may only ever be aimed at an index that still names this mail.
    local index = RV.Acting(detail)
    if not index then return end
    local fingerprint, stamp = detail.fingerprint, detail._stamp
    local item = Mail().FirstItem(index)
    detail:Hide()
    -- Followed from the view's binding, and checked again right before the
    -- command goes (Mail.ReturnMail): the same mail, holding what it held.
    RV.ReturnOne(panel, index, fingerprint, stamp, item)
  end))

  detail.Delete:SetScript("OnClick", ns.Guard(function()
    local index = RV.Acting(detail)
    if not index then return end
    -- Grayed where the game will not delete it, and asked again here.
    if detail.Delete.__pbWhy then return end
    -- The mail as the view is bound to it: its index, fingerprint and the
    -- stamp of the inbox they were read at, carried through the question.
    -- The view stays on it while the delete is out: a delete that went
    -- closes it with the next refresh, one the game refused is said on it
    -- (RV.DeleteWatch).
    local fingerprint, stamp = detail.fingerprint, detail._stamp
    -- Delete is offered on read mail, and a read mail can still hold items when
    -- the bags filled mid-run. Deleting that loses them, so it confirms -- in
    -- the client's own words where it has them. Anything not finished asks:
    -- the links (HasContent) are nil for an item whose body never loaded, and
    -- the header can count one the links no longer show; without a question
    -- the delete goes only to a mail still finished right before the command
    -- (DeleteOneMail).
    if Mail().HasContent(index) or not Mail().IsReadPersistent(index) then
      -- What the mail holds as the question asks, for the answer to delete
      -- only that mail (DeleteOneMail).
      local item = Mail().FirstItem(index)
      -- The client's own wording where it has it -- already translated for
      -- every locale -- naming what the mail holds as the game's own
      -- question does (RV.DeleteQuestion).
      Confirm(POPUP_DELETE_ONE, DeleteLabel(), L()["COD_CONFIRM_CANCEL"],
        RV.DeleteQuestion(index), function()
          -- The mail the question was about, by the index, fingerprint and
          -- stamp read at the click, never whatever the overlay shows now:
          -- it can be turned to another mail while the dialog stands. The
          -- inbox can reindex between the question and the answer too, and
          -- this is the irreversible one, so the service follows the mail
          -- from the click and checks it once more right before the command
          -- (DeleteOneMail).
          if detail.fingerprint == fingerprint and Mail().Rebase(index, stamp) == detail.mailIndex then
            RV.DeleteWatch.Open(fingerprint)
          end
          DeleteOneMail(panel, index, fingerprint, stamp, true, item)
        end)
      return
    end
    RV.DeleteWatch.Open(fingerprint)
    DeleteOneMail(panel, index, fingerprint, stamp)
  end))
  -- Grayed, its pointer says why (the row's faded x's words): the title in
  -- the third gray, then the reason. Hooked, so a skin's own scripts on
  -- the button stay.
  detail.Delete:HookScript("OnEnter", function(self)
    local why = self.__pbWhy
    if not why or self:IsEnabled() then return end
    local T = Th()
    T.TipBegin(self)
    local r, g, b = T.Ink("textDisabled")
    T.TipTitle(DeleteLabel(), r, g, b)
    T.TipLine(L()[why])
    GameTooltip:Show()
    self.__pbTip = true
  end)
  detail.Delete:HookScript("OnLeave", function(self)
    if self.__pbTip then
      self.__pbTip = nil
      GameTooltip:Hide()
    end
  end)

  -- Header: sender, subject, then the metadata line, flush with the panel's
  -- left edge. There used to be a 36px icon box at the top-left with the
  -- text hanging off its right; the same icon sits in the attachment row
  -- below, so up here it was a square of nothing that looked like a slot
  -- waiting for an item.
  detail.Sender = T.CreateText(detail, "heading")
  detail.Sender:SetPoint("TOPLEFT", detail, "TOPLEFT", M.inset, -M.inset)
  detail.Sender:SetPoint("RIGHT", detail, "RIGHT", -M.inset, 0)
  detail.Sender:SetJustifyH("LEFT")
  detail.Sender:SetWordWrap(false)

  -- The full panel width. It used to stop 148px short, pinned to the left edge
  -- of a button sitting 22px higher that could not have collided with it, so a
  -- long auction subject wrapped into the metadata line below.
  detail.Subject = T.CreateText(detail, "body")
  detail.Subject:SetPoint("TOPLEFT", detail.Sender, "BOTTOMLEFT", 0, -M.tightGap)
  detail.Subject:SetPoint("RIGHT", detail, "RIGHT", -M.inset, 0)
  detail.Subject:SetJustifyH("LEFT")
  detail.Subject:SetWordWrap(true)

  detail.Info = T.CreateText(detail, "secondary")
  detail.Info:SetJustifyH("LEFT")
  detail.Info:SetWordWrap(true)

  -- Body, between the header and the two bottom bands, on its own surface:
  -- the list surface the mail rows sit on, so the message reads as content
  -- inside the card and the header as the card's own chrome. The scroll
  -- frame sits inside it with the rows' padding, and its bar is pinned to
  -- the surface's edge and hidden until the text needs it.
  detail.BodyCard = CreateFrame("Frame", nil, detail, "BackdropTemplate")
  detail.BodyCard:SetPoint("TOPLEFT", detail.Info, "BOTTOMLEFT", 0, -M.gap)
  detail.BodyCard:SetPoint("RIGHT", detail, "RIGHT", -M.inset, 0)
  detail.BodyCard:SetPoint("BOTTOM", detail.SlotRow, "TOP", 0, M.gap)
  T.ApplyList(detail.BodyCard)

  detail.BodyScroll = CreateFrame("ScrollFrame", nil, detail.BodyCard, "UIPanelScrollFrameTemplate")
  detail.BodyScroll:SetPoint("TOPLEFT", detail.BodyCard, "TOPLEFT", M.gap, -M.gap)
  detail.BodyScroll:SetPoint("BOTTOMRIGHT", detail.BodyCard, "BOTTOMRIGHT", -M.scrollGutter, M.gap)
  PinScrollBar(detail.BodyScroll, detail.BodyCard)

  detail.BodyChild = CreateFrame("Frame", nil, detail.BodyScroll)
  detail.BodyChild:SetSize(FALLBACK_PANEL_WIDTH, 10)
  detail.BodyScroll:SetScrollChild(detail.BodyChild)

  detail.BodyText = T.CreateText(detail.BodyChild, "bodySmall")
  detail.BodyText:SetPoint("TOPLEFT", detail.BodyChild, "TOPLEFT", 0, 0)
  detail.BodyText:SetJustifyH("LEFT")
  detail.BodyText:SetWordWrap(true)
  detail.BodyText:SetWidth(FALLBACK_PANEL_WIDTH)

  detail.BodyScroll:HookScript("OnSizeChanged", function(_, width)
    if not width or width <= 10 then return end
    detail.BodyChild:SetWidth(width)
    detail.BodyText:SetWidth(width)
    detail.BodyChild:SetHeight(max(detail.BodyText:GetStringHeight() or 10, 10))
  end)

  detail:SetScript("OnSizeChanged", function(self) LayoutDetail(self) end)

  -- The list goes away while one mail is being read, and comes back whichever
  -- way the overlay closed -- Back, Collect, Return, Delete, a stale index, a
  -- run starting, or the whole panel being hidden underneath it. Driven from the
  -- overlay's own visibility rather than from each of those call sites, because
  -- there are seven of them and a missed one would leave the screen empty.
  --
  -- The refresh running underneath is unaffected: CT.RefreshMailList gates on
  -- the PANEL being shown, not the list container, and a hidden frame keeps its
  -- rect -- so the virtualiser's viewport maths, the scroll clamp and the row
  -- binds all still produce the list that is waiting when it reappears.
  -- A look that lays the letter on a ground of its own (the Blizzard look's
  -- open letter: Theme.DetailGround) is handed the view after the ground is
  -- painted, and again as it closes.
  detail:SetScript("OnShow", function(self)
    PaintDetailGround(self)
    panel.MailListArea:Hide()
    if Th().DetailGround then Th().DetailGround(self) end
    -- A mail opened to read ends Alt's marks, kept on or held (RV.Marks).
    RV.Marks.Sync(panel)
  end)
  detail:SetScript("OnHide", function(self)
    panel.MailListArea:Show()
    if Th().DetailGround then Th().DetailGround(self, true) end
    RV.Marks.Sync(panel)
  end)
  detail:Hide()

  panel.Detail = detail
end

-- Builds the metadata line. One pass, one table, reused: this is the densest
-- string in the addon and it is rebuilt whenever the overlay opens.
local function DetailInfoText(detail, index, kind, hasCOD)
  local T = Th()
  local fmt = Helpers().FormatMoney
  local labels = Labels()
  local _, _, _, _, money, cod, daysLeft, itemCount, wasRead, wasReturned = GetInboxHeaderInfo(index)

  local parts = detail._infoParts
  Clear(parts)

  local moneyValue = tonumber(money) or 0
  local codValue = tonumber(cod) or 0
  if moneyValue > 0 then parts[#parts + 1] = L()["LABEL_GOLD"] .. fmt(moneyValue) end
  if hasCOD and codValue > 0 then
    parts[#parts + 1] = T.Colorize("negative", L()["LABEL_COD"] .. fmt(codValue))
  end
  parts[#parts + 1] = labels[kind] or kind
  itemCount = tonumber(itemCount) or 0
  if itemCount > 0 then parts[#parts + 1] = ns.Plural("COUNT_ITEMS", itemCount) end
  parts[#parts + 1] = wasRead and L()["STATUS_READ"] or L()["STATUS_UNREAD"]
  if wasReturned then parts[#parts + 1] = L()["STATUS_RETURNED"] end
  if daysLeft then parts[#parts + 1] = Helpers().ExpiresIn(daysLeft) end

  AppendInvoiceFigures(parts, index, true)

  -- Last, and in the warning tone: everything above describes what the mail IS,
  -- and this says why it is still here. The line wraps, so a long quotation from
  -- the server pushes the body down rather than being cut off -- which is the
  -- right trade for the one sentence that explains the whole screen.
  local stuckReason = Mail().StuckReason(index)
  if stuckReason then
    parts[#parts + 1] = T.Colorize("warning", StuckLine(stuckReason))
  end
  -- What the line says of it, for the refresh that keeps it so
  -- (CloseDetailIfStale).
  detail._stuck = stuckReason
  -- A delete of this mail the game refused, pressed here (RV.DeleteWatch).
  if detail._refused and detail._refused == detail.fingerprint then
    parts[#parts + 1] = T.Colorize("warning", L()["DETAIL_DELETE_REFUSED"])
  end

  return concat(parts, "  |  ")
end

-- Everything the overlay shows EXCEPT the body, from data the client already
-- holds. Split out because it has two callers: opening the overlay -- where it
-- runs AFTER the body fetch, which is what makes the read status, the icon and
-- the attachment links it reads the current ones -- and a refused take, which
-- has to put the reason in the metadata line under the click that produced it.
function PaintDetailContent(detail, index)
  local _, _, sender, subject, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  local kind, hasCOD = Mail().ClassifyMail(index)
  local codValue = tonumber(cod) or 0
  local isCOD = hasCOD and codValue > 0
  local hasContent = (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0

  detail.Sender:SetText(sender or L()["SENDER_UNKNOWN"])
  RV.PaintSender(detail.Sender, sender, nil)
  -- The item an auction mail holds, where its subject names another, as
  -- the mail's row says it (RV.HeldSubject).
  local _, quantity, _, _, _, heldName, heldID = RV.LIVE.Attachments(index, itemCount)
  -- The auction house's mail whose subject never arrived, the item it holds
  -- in the placeholder's place, as its row says (RV.PendingSubject).
  local shown
  if Mail().SubjectPending(sender, subject) then
    shown = RV.PendingSubject(index, subject, heldName, heldID, quantity)
  elseif heldName then
    shown = RV.HeldSubject(subject, kind, heldName, heldID, quantity)
  end
  detail.Subject:SetText(shown or Helpers().ShortSubject(subject or ""))
  -- The kind the view is painted for, for the refresh that repaints it when
  -- the kind moves under it (CloseDetailIfStale).
  detail._kind = kind
  detail.Info:SetText(DetailInfoText(detail, index, kind, hasCOD))

  -- Reply stands on every mail the game says can be answered (RV.CanReply),
  -- and on a C.O.D. mail that still holds something, to hand it back, as it
  -- always has. Return is offered wherever the
  -- client would offer it in place of Delete: a mail from a player that still
  -- holds something -- the client's InboxItemCanDelete answers false for
  -- exactly those, and its own OpenMail frame swaps its Delete button for
  -- Return on the same test. Once a mail has been emptied there is nothing to
  -- return, and a system mail (auction house, quest reward) cannot be. Delete
  -- is never offered on a C.O.D. mail, nor on one the client says to return.
  -- The client's answer is the mail's fate on expiry (Mail().ExpiryFate).
  -- Read as Blizzard's own frame reads it: any answer but true offers
  -- Return, nil included; a client without the function, or one that
  -- throws for the index, offers Delete.
  -- The one reading of it, which a row's Return arrow shares (RV.Offers).
  local canReturn, canDelete = RV.Offers(index, isCOD, hasContent, wasRead)
  -- Collect stands only while the mail holds something it would take: gold,
  -- or items, a C.O.D. mail's included (its click still asks first). A
  -- letter with nothing in it reads with Back and Delete alone, and the bar
  -- closes up (LayoutDetailActions lays out the shown buttons). The view's
  -- refresh keeps it so as the mail is emptied under it (CloseDetailIfStale).
  detail.Collect:SetShown(hasContent)
  detail.Reply:SetShown((isCOD and hasContent) or RV.CanReply(index, sender))
  detail.Return:SetShown(canReturn)
  detail.Delete:SetShown(canDelete)
  -- Grayed, with its reason on the pointer, where the game will not delete
  -- the mail for what it still holds: the rule and the words the row's
  -- faded x has (RV.DeleteBlocked, RV.FadedReason).
  local blocked = canDelete and RV.DeleteBlocked(index, isCOD, hasContent)
  detail.Delete.__pbWhy = blocked and RV.FadedReason(kind) or nil
  detail.Delete:SetEnabled(not blocked)

  local shownSlots = 0
  local marks = RV.MarkOnIcon()
  for i = 1, Mail().MAX_ATTACHMENTS do
    local slot = detail.Slots[i]
    local _, _, texture, count, quality = GetInboxItem(index, i)
    if texture then
      shownSlots = i
      slot.Icon:SetTexture(texture)
      slot.Icon:Show()
      -- The item's quality on the slot's edge, as the bag's tile has it.
      Th().SlotQuality(slot, quality, 0)
      RV.IconRule.EnsureCount(slot.Count, slot.Icon, Th().Metrics.slotSize)
      slot.Count:SetText((tonumber(count) or 0) > 1 and tostring(count) or "")
      RV.ShowMark(slot.Mark, slot.MarkShadow, marks and RV.AtlasOf(RV.QualityMark(index, i)) or nil)
      -- nil where no fetch has landed for this mail -- the channel was busy when
      -- the overlay opened. The slot still shows the item and still raises its
      -- tooltip (SetInboxItem needs no link); what the link decides is whether
      -- clicking it can take anything -- see TakeOneAttachment.
      slot.itemLink = GetInboxItemLink(index, i)
      slot:Show()
    else
      slot.Icon:Hide()
      slot.Count:SetText("")
      slot.itemLink = nil
      slot:Hide()
    end
  end
  detail._slotCount = shownSlots

  -- The coin tile, with the amount's leading denomination on it ("25g");
  -- the whole sum is in its tooltip and in the metadata line above.
  local moneyValue = tonumber(money) or 0
  detail._money = moneyValue
  if detail.MoneySlot then
    if moneyValue > 0 then
      local text = Helpers().FormatMoney(moneyValue)
      RV.IconRule.EnsureCount(detail.MoneySlot.Count, detail.MoneySlot.Icon, Th().Metrics.slotSize)
      detail.MoneySlot.Count:SetText(text:match("^%S+") or text)
      detail.MoneySlot:Show()
    else
      detail.MoneySlot:Hide()
    end
  end
end

-------------------------------------------------------------
-- A delete the game refuses, pressed in the reading view
--
-- The server can refuse a delete the client offered: the game's own window
-- makes one test before its Delete (InboxItemCanDelete) and the server
-- answers some mails with the red "You can't delete that."
-- (ERR_MAIL_DELETE_ITEM_ERROR, the same words on retail and WoW Forever).
-- The reading view stays open on its mail while the delete is out -- a
-- delete that went closes it with the next refresh, as any mail leaving
-- does (CloseDetailIfStale) -- and where the game's refusal came, its line
-- of facts says so (DETAIL_DELETE_REFUSED), in the warning tone a stuck
-- mail's reason wears there.
--
-- The game's words are heard on UI_ERROR_MESSAGE, which is registered only
-- from the moment the view's delete is sent until its answer, and a grace
-- after it (the error and the answer race, as a take's do: MailService's
-- ErrorWatch); only those exact words count, and only while the view is
-- still on the mail the delete was for. Nothing else listens, and nothing
-- runs at a mailbox where no delete is out.
-------------------------------------------------------------
do
  local W = { frame = nil, fingerprint = nil, heard = false, GRACE = 0.25 }
  RV.DeleteWatch = W

  function W.OnEvent(_, _, a1, a2)
    -- Words the game keeps secret are not ours: looked at before anything
    -- tests them.
    if issecretvalue and (issecretvalue(a1) or issecretvalue(a2)) then return end
    -- Retail passes (errorType, message); older clients the message alone.
    local said = (type(a2) == "string" and a2) or (type(a1) == "string" and a1) or nil
    if not said then return end
    if said == _G["ERR_MAIL_DELETE_ITEM_ERROR"] then W.heard = true end
  end

  -- The view's delete for the mail `fingerprint` is about to go.
  function W.Open(fingerprint)
    local words = _G["ERR_MAIL_DELETE_ITEM_ERROR"]
    if type(words) ~= "string" or words == "" or type(CreateFrame) ~= "function" then return end
    if not W.frame then
      W.frame = CreateFrame("Frame")
      W.frame:SetScript("OnEvent", W.OnEvent)
    end
    W.fingerprint, W.heard = fingerprint, false
    W.frame:RegisterEvent("UI_ERROR_MESSAGE")
  end

  -- -> whether the game refused it; the listener goes.
  function W.Close()
    if W.frame then W.frame:UnregisterEvent("UI_ERROR_MESSAGE") end
    local heard = W.heard
    W.heard = false
    return heard
  end

  -- The delete's answer (RV.Deleted): its refusal heard now, or within the
  -- grace, is said on the view.
  function W.Answer(panel, status)
    local fingerprint = W.fingerprint
    if not fingerprint then return end
    if status ~= "done" or W.heard or not (C_Timer and C_Timer.After) then
      W.Settle(panel)
      return
    end
    W.panel = panel
    C_Timer.After(W.GRACE, W.Late)
  end

  function W.Late()
    local panel = W.panel
    W.panel = nil
    if panel then W.Settle(panel) end
  end

  function W.Settle(panel)
    local fingerprint = W.fingerprint
    W.fingerprint = nil
    if not W.Close() or not panel then return end
    local detail = panel.Detail
    if not (detail and detail:IsShown() and detail.fingerprint == fingerprint) then return end
    -- Bound again where the mail is now, and said only of that mail.
    CloseDetailIfStale(panel)
    local index = detail:IsShown() and LiveIndex(detail)
    if not index then return end
    detail._refused = fingerprint
    PaintDetailContent(detail, index)
    LayoutDetail(detail)
  end
end

function ShowDetail(panel, index)
  local detail = panel.Detail
  if not detail then return end

  local fingerprint = Fingerprint(index)
  if not fingerprint then return end
  -- The reading view covers the list, and the fan with it.
  RV.FanClose(true)

  detail._kept = nil
  detail.mailIndex = index
  detail.fingerprint = fingerprint
  detail._refused = nil
  -- A stamp of the inbox as the view was bound to the index, and its mark:
  -- the view follows its mail from here (CloseDetailIfStale), and acts only
  -- while nothing has moved since it was last bound (RV.Acting). `index` is
  -- the clicked row's, bound as the inbox now stands.
  detail._stamp = Mail().Stamp()
  detail._gen = Mail().InboxGen()

  -- Read BEFORE the fetch, because the fetch is what changes it, and it is the
  -- one thing that decides whether the list underneath needs rebuilding at all.
  local _, _, _, _, _, _, _, _, wasRead = GetInboxHeaderInfo(index)

  -- THE BODY FIRST, and everything else painted from what the fetch left behind.
  -- The fetch marks the mail read, loads its attachment links and can turn a
  -- generic package icon into the first attachment's own art -- so a paint taken
  -- before it would say "Unread" beside a mail that no longer is, and leave every
  -- slot inert (TakeOneAttachment needs the link). Run.active is re-checked here
  -- rather than trusted to the row gate, because this is where the command would
  -- actually be issued, and a fetch mid-run would be read by the run's own
  -- sequence as its acknowledgement.
  -- One History record for this mail, however many separate takes follow
  -- from here: the coin, each tile, Take all. Taken before the fetch, while
  -- the header still says what arrived.
  detail._history = RV.RecordFor(index)
  local body = (not Run.active) and Mail().FetchMailBody(index) or nil
  if detail._history and type(body) == "string" and body ~= "" then detail._history.body = body end
  ShowBody(detail, body)
  PaintDetailContent(detail, index)

  LayoutDetail(detail)
  detail:Show()

  -- Opening an unread mail read it, so the row this came from is now wrong: its
  -- unread dot, and -- for a mail that held nothing else -- which of the two
  -- views it belongs in. Nothing changed for a mail that was already read, and a
  -- rebuild of a list currently hidden behind this overlay is not free.
  --
  -- Coalesced, and it cannot close the overlay: the fingerprint is sender +
  -- subject + C.O.D., none of which reading alters.
  if not wasRead then
    -- A letter with nothing to take is "collected" by reading it: History
    -- lists it, so the record is every mail dealt with, not only the ones
    -- that held something. Only when the fetch went out -- a declined fetch
    -- read nothing, and the letter is still unread.
    local _, _, _, _, money, _, _, items = GetInboxHeaderInfo(index)
    if body ~= nil and (tonumber(money) or 0) == 0 and (tonumber(items) or 0) == 0 and Mail().HistoryNote then
      Mail().HistoryNote(detail._history, "read")
    end
    RequestRefresh(panel)
  end
end
-- The bag's line for letters with nothing attached opens its one letter here
-- (Core/BagView.lua, BV.LettersClick). Set after ShowDetail is defined: CT.Bag
-- is built above it, where the forward local is still nil.
CT.Bag.ShowDetail = ShowDetail

-- A read letter Mail Memory keeps in Done, opened (RV.KeptClick): the
-- reading view painted from what Postbox kept, since the game cannot be
-- asked about a mail it does not list. Its sender and subject; its facts
-- with "Not listed by the game yet" where Read stands; its words where
-- History kept them (RV.TookEntry, the rule a row's tooltip reads), else a
-- line saying Postbox did not keep them. Back; Reply where the game said
-- the letter can be answered (kept at the capture, MailMemory 3d, by
-- RV.CanReply's rule); Delete grayed with its reason on the pointer, as
-- where the game will not delete a listed mail (RV.FadedReason's way). No
-- tile, no Collect, no Return. The view names no inbox index
-- (mailIndex nil): every button but Back and Reply goes through RV.Acting
-- and does nothing.
do
  function RV.KeptCanReply(m)
    if not m.reply or type(m.sender) ~= "string" or m.sender == "" then return false end
    local me = type(UnitName) == "function" and UnitName("player") or nil
    if issecretvalue and issecretvalue(me) then return true end
    return me ~= m.sender
  end

  function RV.ShowKept(panel, m)
    local detail = panel.Detail
    if not (detail and m) then return end
    RV.FanClose(true)
    detail._kept = m
    detail.mailIndex, detail.fingerprint = nil, nil
    detail._refused, detail._history, detail._stuck, detail._paidTake = nil, nil, nil, nil
    detail._stamp, detail._gen = nil, Mail().InboxGen()
    detail._kind = m.kind
    local took = RV.TookEntry(nil, nil, m.sender, m.subject, m.expires)
    local body = took and took.b
    if type(body) == "string" and body ~= "" then
      ShowBody(detail, body)
    else
      ShowBody(detail, L()["ROWS_KEPT_NO_WORDS"])
    end
    -- Nothing was fetched (Collect's skipFetch reads this).
    detail._bodyFetched = false
    detail.Sender:SetText(m.sender or L()["SENDER_UNKNOWN"])
    RV.PaintSender(detail.Sender, m.sender, nil)
    detail.Subject:SetText(Helpers().ShortSubject(m.subject or ""))
    local parts = detail._infoParts
    Clear(parts)
    parts[#parts + 1] = Labels()[m.kind] or m.kind
    parts[#parts + 1] = L()["ROWS_REM_UNLISTED"]
    if m.days then parts[#parts + 1] = Helpers().ExpiresIn(m.days) end
    detail.Info:SetText(concat(parts, "  |  "))
    detail.Collect:Hide()
    detail.Return:Hide()
    detail.Reply:SetShown(RV.KeptCanReply(m))
    detail.Delete:Show()
    detail.Delete.__pbWhy = "ROWS_KEPT_NO_DELETE"
    detail.Delete:SetEnabled(false)
    for i = 1, Mail().MAX_ATTACHMENTS do
      local slot = detail.Slots[i]
      slot.Icon:Hide()
      slot.Count:SetText("")
      slot.itemLink = nil
      slot:Hide()
    end
    detail._slotCount = 0
    detail._money = 0
    if detail.MoneySlot then detail.MoneySlot:Hide() end
    LayoutDetail(detail)
    detail:Show()
  end
end

-------------------------------------------------------------
-- Reply
--
-- The compose screen owns its own fields. Ask it to prepare a reply where it
-- offers an entry point, and fall back to writing the boxes directly where it
-- does not.
-------------------------------------------------------------

function CT.RequestReply(recipient, originalSubject)
  local UI = ns.MailboxUI
  if not UI or not UI._frame then return end

  local prefix = RawKey("REPLY_PREFIX")
  local subject
  if originalSubject and originalSubject ~= "" then
    subject = prefix and format(prefix, originalSubject) or ("Re: " .. originalSubject)
  else
    subject = L()["DEFAULT_SUBJECT"]
  end

  if type(UI.SelectTab) == "function" then UI.SelectTab("send") end

  local Send = ns.SendTab
  if Send and type(Send.PrepareReply) == "function" then
    Send.PrepareReply(recipient, subject)
    return
  end

  local panel = UI._frame.Tabs and UI._frame.Tabs.send
  if not panel or not panel.ToBox then return end
  panel.ToBox:SetText(recipient or "")
  panel.ToBox:SetCursorPosition(0)
  if panel.SubjectBox then
    panel.SubjectBox:SetText(subject)
    panel.SubjectBox:SetCursorPosition(0)
  end
  if panel.BodyBox then
    panel.BodyBox:SetText(L()["DEFAULT_BODY"])
    panel.BodyBox:SetCursorPosition(0)
  end
end

-------------------------------------------------------------
-- The category grid
--
-- The full-width primary, then the sweeps tiling in rows of three: six of
-- them, three shown as the grid comes and three hidden (MailboxUI's
-- GRID_DEFAULT; one row), and a character group's own button for
-- each group the player has made (ns.CharacterGroups.GridButtons), wrapping
-- onto as many rows as they need. Which sweeps show and in what order is the
-- player's (MailboxUI.GetGridLayout), arranged in the arrange mode; the
-- primary is not part of it -- it is the one button that takes everything,
-- and it always stands first. Column edges are derived from the usable width
-- so the right-hand column lands exactly on the grid edge -- flooring one
-- button width instead discards up to a pixel per column and the right
-- margin visibly shifts as the window resizes.
-------------------------------------------------------------

-- The built-in sweeps, in the grid's own order: CATEGORY_ORDER after "all".
function RV.BuiltinGridIds()
  local out = {}
  for i = 2, #CATEGORY_ORDER do out[#out + 1] = CATEGORY_ORDER[i] end
  return out
end

-- The character groups' buttons, or nil when there is no groups module to
-- ask. Their failure must not take the grid with it: it is reported, and
-- the grid stands without them.
function RV.GroupSpecs(panel)
  local groups = ns.CharacterGroups
  if not (groups and type(groups.GridButtons) == "function") then return nil end
  local ok, specs = pcall(groups.GridButtons, panel)
  if not ok then
    if ns.NoteError then ns.NoteError(specs) end
    if type(geterrorhandler) == "function" then geterrorhandler()(specs) end
    return nil
  end
  return type(specs) == "table" and specs or {}
end

-- Character groups' buttons ("group:<id>") in the order the groups were
-- made: their ids are handed out one after another and never used again
-- (CharacterGroups, nextId). An id that is not a number goes after those
-- that are.
function RV.ByCreation(a, b)
  local x, y = tonumber(a:sub(7)), tonumber(b:sub(7))
  if x and y then return x < y end
  if x or y then return x ~= nil end
  return a < b
end
CT.GroupsByCreation = RV.ByCreation
CT.BuiltinGridIds = RV.BuiltinGridIds

-- stored, available, known [, keep] -> the grid's entries { {id=, shown=},
-- ... } and whether the stored list named a button that no longer exists.
-- The stored order first, for the ids that exist; then every id it has never
-- seen, at the end and shown: the built-ins in the order `available` gives
-- them, then the groups' buttons in the order the groups were made
-- (RV.ByCreation) -- never the groups list's order, which is that list's
-- own: a button's place is set in Arrange and nowhere else. A group's
-- id can only be judged gone when the groups module answered (`known`);
-- until then it is kept for later rather than forgotten. `keep(id)`, where
-- given, names an id the grid cannot draw now that is not gone either -- an
-- empty group's, whose button comes back with its first member.
function RV.ReconcileGrid(stored, available, known, keep)
  local isAvailable, seen, out = {}, {}, {}
  for i = 1, #available do isAvailable[available[i]] = true end
  local stale = false
  for i = 1, #(stored or {}) do
    local entry = stored[i]
    local id = type(entry) == "table" and entry.id or nil
    if id ~= nil and isAvailable[id] and not seen[id] then
      seen[id] = true
      out[#out + 1] = { id = id, shown = entry.shown ~= false }
    elseif id ~= nil and not isAvailable[id] then
      if (known or not (type(id) == "string" and id:sub(1, 6) == "group:")) and not (keep and keep(id)) then
        stale = true
      end
    end
  end
  local groups = nil
  for i = 1, #available do
    local id = available[i]
    if not seen[id] then
      if type(id) == "string" and id:sub(1, 6) == "group:" then
        groups = groups or {}
        groups[#groups + 1] = id
      else
        out[#out + 1] = { id = id, shown = true }
      end
    end
  end
  if groups then
    table.sort(groups, RV.ByCreation)
    for i = 1, #groups do out[#out + 1] = { id = groups[i], shown = true } end
  end
  return out, stale
end
-- The options' drawing of the Mail tab lays its buttons out by this rule.
CT.ReconcileGrid = RV.ReconcileGrid

-- The grid's entries now: the built-ins, the groups' buttons, and the
-- player's arrangement of them. Kept on the panel for the layout passes a
-- resize makes; read afresh on every refresh. A button the stored list names
-- that is gone for good is forgotten there too; an empty group's is not
-- gone (RV.KeepGone), and a deleted group's is forgotten by the deletion
-- itself (CharacterGroups, CG.Delete), whichever tab is open.
--
-- Read afresh, but not rebuilt when nothing it is built from has moved: the
-- same stored arrangement (MailboxUI hands back the same table while the
-- saved string is the same), the same ids in the same order, the groups
-- module answering or not as before, and the list on the panel still the
-- one made here. Then the entries made last time are the answer; they are
-- never edited in place (the arrange mode copies them, RV.CopyEntries, and
-- stores a new list, RV.StoreGrid), so they are still exactly what
-- reconciling again would give. The ids go into one list kept on the panel,
-- noting as they are written whether any differs from last time.
function RV.GridEntries(panel)
  local specs = RV.GroupSpecs(panel)
  local available = panel._gridAvailable or {}
  panel._gridAvailable = available
  local before, n, changed = #available, 0, false
  for i = 2, #CATEGORY_ORDER do
    n = n + 1
    if available[n] ~= CATEGORY_ORDER[i] then available[n] = CATEGORY_ORDER[i]; changed = true end
  end
  local bySpec = panel._gridSpecs or {}
  panel._gridSpecs = bySpec
  for id in pairs(bySpec) do bySpec[id] = nil end
  if specs then
    -- An id is one button: a group's that repeats another's, or a
    -- built-in's, is not a second one. The groups' ids taken so far are
    -- bySpec's keys; the built-ins' are the first `builtins` of the list.
    local builtins = n
    for i = 1, #specs do
      local spec = specs[i]
      local id = type(spec) == "table" and spec.id or nil
      local taken = type(id) ~= "string" or id == "" or bySpec[id] ~= nil
      for k = 1, builtins do
        if taken then break end
        if available[k] == id then taken = true end
      end
      if not taken then
        bySpec[id] = spec
        n = n + 1
        if available[n] ~= id then available[n] = id; changed = true end
      end
    end
  end
  for i = before, n + 1, -1 do available[i] = nil end
  if before ~= n then changed = true end

  local UI = ns.MailboxUI
  local stored = UI and type(UI.GetGridLayout) == "function" and UI.GetGridLayout() or {}
  local known = specs ~= nil
  local last = panel._gridLast
  if last and not changed and last.stored == stored and last.known == known
      and last.entries == panel._gridEntries then
    return last.entries
  end
  local groups = ns.CharacterGroups
  local keep = groups and type(groups.Exists) == "function" and groups.Exists or nil
  local entries, stale = RV.ReconcileGrid(stored, available, known, keep)
  if stale and known and UI and UI.SetGridLayout then UI.SetGridLayout(RV.KeepGone(entries)) end
  panel._gridEntries = entries
  last = last or {}
  panel._gridLast = last
  last.stored, last.known, last.entries = stored, known, entries
  return entries
end

-- How many sweeps the grid shows outside the arrange mode. Without a panel
-- (the window's floor is asked for before the grid exists), from the stored
-- arrangement and the built-ins alone; the first refresh corrects it.
function RV.GridShownCount(panel)
  local entries = panel and panel._gridEntries
  if not entries then
    local UI = ns.MailboxUI
    local stored = UI and type(UI.GetGridLayout) == "function" and UI.GetGridLayout() or {}
    entries = RV.ReconcileGrid(stored, RV.BuiltinGridIds(), false)
  end
  local n = 0
  for i = 1, #entries do
    if entries[i].shown then n = n + 1 end
  end
  return n
end

-- Rows of sweeps on screen: every button while arranging, the shown ones
-- otherwise, none with the option off.
function RV.GridRows(panel)
  if not ShowCategoryButtons() then return 0 end
  local n = RV.GridShownCount(panel)
  if panel and panel._gridArranging and panel._gridEntries then n = #panel._gridEntries end
  return ceil(n / GRID_COLUMNS)
end

-- The rows the window's floor is taken at (CT.MinPanelHeight), remembered so
-- the grid can tell when a hidden button or a new group has moved it.
function RV.FloorGridRows()
  local UI = ns.MailboxUI
  local frame = UI and UI._frame
  local panel = frame and frame.Tabs and frame.Tabs.collect
  local rows = ceil(RV.GridShownCount(panel) / GRID_COLUMNS)
  RV._floorRows = rows
  return rows
end

-- While rows are picked, what each button would collect of them: the rules
-- a run over the picks applies (MailService's BuildQueueFor, picked) --
-- nothing finished, no C.O.D., stuck or not -- counted by kind, as the list
-- walk counts (From alts and Other split what is not auction mail), and by
-- sender, for the groups. One pass over the picks, into tables kept on the
-- panel, again only when the selection or the list has changed since.
function RV.SelectionCounts(panel)
  local sc = panel._selCounts
  if not sc then
    sc = { senders = {} }
    panel._selCounts = sc
  end
  if sc.gen == panel._selGen and sc.pass == panel._measurePass then return sc end
  local senders = sc.senders
  for key in pairs(senders) do senders[key] = nil end
  for key in pairs(sc) do
    if key ~= "senders" then sc[key] = nil end
  end
  local M = Mail()
  local altKeys = M.OwnCharacterKeys()
  for index in pairs(panel._selected or senders) do
    if M.HeaderLoaded(index) and not M.IsReadPersistent(index) then
      local kind, hasCOD = M.ClassifyMail(index)
      if not hasCOD then
        sc.all = (sc.all or 0) + 1
        if M.FromOwnCharacter(index, altKeys) then
          sc.alts = (sc.alts or 0) + 1
          if kind ~= "other" then sc[kind] = (sc[kind] or 0) + 1 end
        else
          sc[kind] = (sc[kind] or 0) + 1
        end
        local key = M.SenderKey(index)
        if key then senders[key] = (senders[key] or 0) + 1 end
      end
    end
  end
  sc.gen, sc.pass = panel._selGen, panel._measurePass
  return sc
end

-- What a sweep would collect: the walk's own count for a built-in, the
-- group's answer for a group's button -- and while rows are picked, what
-- it would collect of them (RV.SelectionCounts): a button with none of
-- them greys as an empty one does.
function RV.GridCount(panel, id)
  if Selecting(panel) then
    local sc = RV.SelectionCounts(panel)
    local set = Mail().SenderSet(id)
    if not set then return sc[id] or 0 end
    local n = 0
    for key in pairs(set) do n = n + (sc.senders[key] or 0) end
    return n
  end
  local spec = panel._gridSpecs[id]
  -- Test mail's samples are what is listed: a group's button counts none of
  -- them (RV.PreviewList counts the built-in sweeps').
  if spec and panel._preview then return 0 end
  if spec then
    if type(spec.count) ~= "function" then return 0 end
    local ok, n = pcall(spec.count, panel)
    return (ok and tonumber(n)) or 0
  end
  return (panel._catCounts or {})[id] or 0
end

-- A sweep's click: its run, or the group's own collect.
function RV.GridClick(panel, id)
  if panel._gridArranging then return end
  local spec = panel._gridSpecs[id]
  if spec then
    if CT.IsRunning() then return end
    if type(spec.collect) == "function" then
      local ok, err = pcall(spec.collect, panel)
      if not ok and ns.NoteError then ns.NoteError(err) end
      if not ok and type(geterrorhandler) == "function" then geterrorhandler()(err) end
    end
    return
  end
  StartCategoryRun(panel, id)
end

-- A sweep's right-click: the groups window beside the Postbox window, on
-- this group for a group's button, on the one it last showed for From alts.
-- Nothing for the other sweeps, and nothing while arranging, where a click
-- in the grid means the arrangement.
function RV.GridEdit(panel, id)
  if panel._gridArranging then return end
  if not (panel._gridSpecs[id] or id == "alts") then return end
  local groups = ns.CharacterGroups
  if not (groups and type(groups.OpenEditor) == "function") then return end
  local UI = ns.MailboxUI
  local ok, err = pcall(groups.OpenEditor, id ~= "alts" and id or nil, UI and UI._frame)
  if not ok and ns.NoteError then ns.NoteError(err) end
  if not ok and type(geterrorhandler) == "function" then geterrorhandler()(err) end
end

-- index [, picked] -> the attachments a sweep would take from this mail: its
-- header's count, or 0 for a mail no sweep takes -- not arrived, C.O.D., or
-- held back (stuck, or waiting for bag room). The player's picks are taken
-- held back or not, as their run takes them.
function RV.RoomItems(index, picked)
  local _, _, sender, subject, _, cod, _, itemCount = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return 0 end
  if (tonumber(cod) or 0) > 0 then return 0 end
  local n = tonumber(itemCount) or 0
  if n > 0 and not picked and Mail().HeldBack(index, n) then return 0 end
  return n
end

-- All mail's own line: whether what it would collect fits the bags -- "Up to
-- 23 items · 12 bag slots free", in the warning colour when the items are
-- more than the slots. "Up to", because the header counts attachments and a
-- stack that joins one already in the bags needs no slot of its own. The
-- mails are the ones its count is of: the picked rows under a selection,
-- otherwise the unfinished rows the list walk kept (panel._filtered, the
-- whole inbox when nothing narrows it) -- one header read each, only while
-- the tooltip is up, and nothing kept but the lines themselves. The slots are
-- the general bags' (MailService.FreeBagSlots: backpack and bag slots), the
-- room every attachment can use; a reagent bag with room says so on a line
-- of its own, since only reagents can go there, and so do special bags (an
-- herb bag, a quiver) for the attachments that fit them, never for room
-- nothing in the mail fits (a soul bag). The warning compares with the
-- general slots what those bags do not take.
-- The reagent bag's room as the bags-full messages add it after the
-- general slots: " (+10 in the reagent bag, for reagents only)", or "".
function RV.ReagentExtra(reagent)
  if (tonumber(reagent) or 0) <= 0 then return "" end
  return L()("BAGS_REAGENT_EXTRA", reagent)
end

-- What special bags take of the attachments just counted
-- (MailService.QueueRoom), as the bags-full messages add it, by the bag's
-- own name where one bag takes them all: " (+4 in Herb Pouch)"; where two or
-- more do, or the client gives no name, " (+4 in special bags, for the items
-- that fit them)", one number in a sentence already full of them (All mail's
-- tooltip names each bag); or "".
function RV.SpecialExtra()
  local M = Mail()
  local used = M.SpecialRoomUsed and M.SpecialRoomUsed() or 0
  if used <= 0 then return "" end
  if M.SpecialRoomBags and M.SpecialRoomBags() == 1 then
    local n, name = M.SpecialRoomBag(1)
    if name then return L()("BAGS_SPECIAL_BAG_EXTRA", n, name) end
  end
  return L()("BAGS_SPECIAL_EXTRA", used)
end

-- All mail's tooltip: what the special bags take of the attachments just
-- counted (RV.RoomCount), one line for each bag by the client's own name for
-- it ("8 of these items fit in Herb Pouch"), in the order of the bag slots;
-- two bags of one name are one line. At most one line a bag slot, so never
-- more than five. A bag the client gives no name keeps the general line.
-- The reagent bag is never one of them: its room has its own line.
function RV.SpecialLines(tooltip, muted)
  local M = Mail()
  for i = 1, M.SpecialRoomBags() do
    local n, name = M.SpecialRoomBag(i)
    if name then
      tooltip:AddLine(ns.Plural("ROOM_SPECIAL_BAG", n, name), muted, muted, muted, true)
    else
      tooltip:AddLine(ns.Plural("ROOM_SPECIAL", n), muted, muted, muted, true)
    end
  end
end

-- panel, scan -> the attachments All mail would take (RV.AllMailRoom's
-- mails), and with `scan` how many of them the special bags and the reagent
-- bag take, in the count MailService.SpecialRoom began.
function RV.RoomCount(panel, scan)
  local M = Mail()
  local items, fitted = 0, 0
  if Selecting(panel) and panel._selected then
    for index in pairs(panel._selected) do
      local n = RV.RoomItems(index, true)
      items = items + n
      if scan and n > 0 then fitted = fitted + math.min(n, M.SpecialRoomMail(index)) end
    end
  else
    -- Under the stuck filter the rows are retried as picks would be. A list
    -- of samples (Preview mail) holds no mail to ask about.
    local list, done, retry = panel._filtered, panel._filteredDone, StuckOnly(panel)
    if panel._preview then list = RV.NONE end
    -- Over the whole box, not the mail it leaves for who sent it ("All
    -- mail takes"): its items are not its sweep's to find room for.
    local takes = nil
    if not (retry or Searching(panel) or RV.Filtering(panel)) then takes = RV.AllTakes() end
    for i = 1, #list do
      local index = list[i]
      if done[i] == false and type(index) == "number" and not (takes and not takes[M.SenderKind(index)]) then
        local n = RV.RoomItems(index, retry)
        items = items + n
        if scan and n > 0 then fitted = fitted + math.min(n, M.SpecialRoomMail(index)) end
      end
    end
  end
  return items, fitted
end

-- "Keep bag slots free" (Options, Mail tab): the general bag slots a collect
-- run leaves free, 0 when it leaves none.
function RV.KeepFreeSlots()
  local UI = ns.MailboxUI
  local n = UI and type(UI.GetKeepFreeSlots) == "function" and UI.GetKeepFreeSlots() or 0
  return tonumber(n) or 0
end

-- "All mail takes" (Options, Mail tab): the sender kinds All mail takes as
-- a set (kind -> true), or nil when it takes every mail, the default. The
-- shell keeps the set (MailboxUI.GetAllMailTakes): asked on every list
-- refresh, it builds nothing. Whether a narrowing sets it aside is each
-- caller's to know: the list walk, the run's start and All mail's tooltip.
function RV.AllTakes()
  local UI = ns.MailboxUI
  if UI and type(UI.GetAllMailTakes) == "function" then return UI.GetAllMailTakes() end
  return nil
end

-- The words for the mail All mail left, as true as the kinds it takes
-- allow: "Not taken: 3 from other players" while it leaves other players'
-- mail alone (its old second choice), "Not taken: 3" for any other mix.
-- A key of the locale's counted strings, for ns.Plural.
function RV.OthersKey()
  local takes = RV.AllTakes()
  if takes and takes.ah and takes.game and takes.own and not takes.players then return "STATUS_LEFT_OTHERS" end
  return "STATUS_LEFT_KINDS"
end

-- n -> what a run's outcome says of the mail All mail left for who sent it,
-- "Not taken: 3 from other players", or nil for none (RV.OthersKey). The words
-- are kept, so the line can follow the inbox (RV.OthersFollow), and named
-- to the shell as the line's note, the part a title bar too narrow for the
-- whole line lets go before it shortens what went wrong (MailboxUI, 3a).
-- Called before the outcome is written.
function RV.OthersSay(n)
  n = tonumber(n) or 0
  local text = nil
  if n > 0 then text = ns.Plural(RV.OthersKey(), n) else n = 0 end
  RV.othersText, RV.othersN = text, n
  local UI = ns.MailboxUI
  if UI and type(UI.SetStatusNote) == "function" then UI.SetStatusNote(text) end
  return text
end

-- n: how many mails All mail would leave as the inbox now stands (the list
-- walk's count). Fewer than the line says -- the player took some by hand,
-- or they went -- and the line says the new number, or lets the part go at
-- none. One comparison on a refresh where nothing changed; a line that no
-- longer holds the words is no longer followed.
function RV.OthersFollow(n)
  local said = RV.othersText
  if not said or n >= (RV.othersN or 0) then return end
  local UI = ns.MailboxUI
  local now = (n > 0) and ns.Plural(RV.OthersKey(), n) or nil
  local swapped = UI and type(UI.SwapStatusPart) == "function" and UI.SwapStatusPart(said, now)
  if swapped and now then
    RV.othersText, RV.othersN = now, n
  else
    RV.othersText, RV.othersN = nil, 0
  end
end

-- The general slots a run may fill: the free ones less those it keeps free.
-- " (+2 kept free)", or "", for the messages that quote the room.
function RV.KeptExtra(free, keep)
  if keep <= 0 or (tonumber(free) or 0) <= 0 then return "" end
  return L()("BAGS_KEPT_EXTRA", math.min(keep, free))
end

function RV.AllMailRoom(panel, tooltip)
  local M = Mail()
  local free, reagent = M.FreeBagSlots()
  if not free then return end
  -- A run keeping slots free fills only the rest, so the warning compares
  -- the items with those; the line under it says how many are kept.
  local keep = RV.KeepFreeSlots()
  local usable = math.max(0, free - keep)
  local items, fitted = RV.RoomCount(panel, false)
  -- What the special bags and the reagent bag take of it is asked of each
  -- attachment only where it can matter: a special bag has room (its line
  -- names what fits it), or the reagent bag has and the items are more than
  -- the general slots (the warning).
  local specials, reagentRoom = 0, false
  if items > 0 and M.SpecialRoom then specials, reagentRoom = M.SpecialRoom() end
  local special = 0
  if specials > 0 or (reagentRoom and items > usable) then
    items, fitted = RV.RoomCount(panel, true)
    special = M.SpecialRoomUsed()
  end
  local text = ns.Plural("ROOM_FREE", free)
  if items > 0 then text = ns.Plural("ROOM_ITEMS", items) .. " \194\183 " .. text end
  local T = Th()
  local muted = T.TIP_MUTED or 0.7
  T.TipLine(items - fitted > usable and T.TipTone("warning", text) or text)
  if keep > 0 then tooltip:AddLine(ns.Plural("ROOM_KEPT", keep), muted, muted, muted, true) end
  if (reagent or 0) > 0 then tooltip:AddLine(ns.Plural("ROOM_REAGENT", reagent), muted, muted, muted, true) end
  if special > 0 then RV.SpecialLines(tooltip, muted) end
  -- While the bags are full the mails with items wait, and the count above
  -- is only what needs no room: say why.
  if M.BagsFull and M.BagsFull() then tooltip:AddLine(L()["BAGS_FULL_TIP"], muted, muted, muted, true) end
end

-- The tooltip a sweep says: a group's own, the two sweeps whose names do
-- not say exactly what they cover, or the whole of a cut caption; All mail
-- adds the bag room its sweep needs (RV.AllMailRoom). In the arrange mode
-- the pointer never reaches a button: each wears a card that takes it and
-- says the mode's own (RV.HandleTip), and the primary is under the All mail
-- block's card.
function RV.GridTip(panel, button)
  local spec = panel._gridSpecs[button.gridId]
  local plain = not (spec and type(spec.tooltip) == "function") and not button.tip
    and button.gridId ~= "all"
  if plain and not button.__pbOverflowText then return end
  local T = Th()
  T.TipBegin(button)
  if spec and type(spec.tooltip) == "function" then
    local ok = pcall(spec.tooltip, GameTooltip)
    if not ok then T.TipTitle(button.caption or "") end
  elseif button.tip then
    T.TipTitle(button.caption)
    T.TipLine(button.tip)
    -- From alts says it can be split into the player's own groups.
    local groups = ns.CharacterGroups
    if button.gridId == "alts" and groups and type(groups.AltsTooltip) == "function" then
      pcall(groups.AltsTooltip, GameTooltip)
    end
  else
    -- The whole caption, where the button cut it.
    T.TipTitle(button.__pbOverflowText or button.caption or "")
  end
  if button.gridId == "all" then RV.AllMailRoom(panel, GameTooltip) end
  GameTooltip:Show()
end

-- The button for a sweep, made on first use: the built-ins at build, a
-- group's when it first appears. A group's name can change, so its caption
-- is read again on every layout.
function RV.GridButton(panel, id)
  local button = panel._gridById[id]
  local spec = panel._gridSpecs[id]
  if button then
    if spec then button.caption = tostring(spec.label or id) end
    return button
  end
  local T = Th()
  button = T.CreateButton(nil, panel.Grid)
  button.gridId = id
  button.caption = spec and tostring(spec.label or id) or (Labels()[id] or id)
  button:SetText(button.caption)
  if id == "alts" then button.tip = L()["CAT_ALTS_TIP"] end
  if id == "other" then button.tip = L()["CAT_OTHER_TIP"] end
  button:SetScript("OnClick", ns.Guard(function(self) RV.GridClick(panel, self.gridId) end))
  button:SetScript("OnEnter", function(self) RV.GridTip(panel, self) end)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- The right-click rides on the mouse-up, which a button greyed at 0 still
  -- gets and its click does not: a group with nothing to collect right now
  -- is still one to edit. Those two buttons say so on hover when greyed too.
  button:HookScript("OnMouseUp", ns.Guard(function(self, mouse)
    if mouse == "RightButton" and self:IsMouseOver() then RV.GridEdit(panel, self.gridId) end
  end))
  if (spec or id == "alts") and button.SetMotionScriptsWhileDisabled then
    button:SetMotionScriptsWhileDisabled(true)
  end
  button:Hide()
  panel._gridById[id] = button
  -- Made after the window's skin pass: it takes the host's look now, as its
  -- neighbours did then.
  if panel._gridBuilt and ns.Skin and ns.Skin.Refresh then pcall(ns.Skin.Refresh, panel.Grid) end
  return button
end

-- All mail's figure: the free bag slots, at its button's right end, while
-- the player has them shown (MailboxUI.GetAllMailRoom: Options > Mail tab,
-- under the list, and the All mail card while arranging). Off, the default.
-- The count it weighs is RV.RoomCount's, the walk All mail's tooltip says
-- "Up to N items" from, so the two never differ: each attachment of what
-- the click would take, a slot it needs at most (no C.O.D., nothing stuck
-- or waiting for bag room, nothing the game has not listed; the picks
-- under a selection, the rows shown under a search). Against it the
-- general bag slots free (MailService, FreeBagSlots: six counts, the
-- reagent bag and special bags apart, as the tooltip's first line) and the
-- slots Keep bag slots free keeps:
--   no free slot: "bags full", in the warning ink;
--   all of it fits above the kept slots: "66 free", and "· 4 kept" after
--   it while slots are kept;
--   it does not: "fits 36 · 4 kept", the number in the warning ink only
--   while the bags themselves are short (more items than free slots),
--   never for the kept slots alone, which are the player's own choice;
--   fewer free than kept: "fits 0 · 3 kept" (kept: at most what is free).
-- Drawn as the Send button's Ctrl+Enter is (SendTab, ST.BuildSendHint): a
-- step under the caption in the game's tiny face, the numbers in the
-- lighter grey and the words in the quieter one. Where the caption leaves
-- no room for it whole, "· 4 kept" goes, then the whole figure: the
-- caption comes first. The options' drawing of the window draws it by the
-- same rule (CT.DrawFigure).
-- What it costs: counted once per change of the list or the picks
-- (CT.RefreshCategoryButtons), never while it is off; laid on every
-- layout from that count. While anything is at work on the mail
-- (Mail.AtWork: a collect run, between its takes too; a take, the gold, a
-- return or delete pass; a command out; a send) nothing is read, counted
-- or drawn for it: it stands as it was, owed, and is counted once the work
-- is over (the next refresh, or the bags' next signal). Between changes of
-- the list, the bags' own changes come by the game's BAG_UPDATE_DELAYED,
-- listened to only while the figure is on and the Mail tab's list is on
-- screen (RV.FigListen), and let go at the first signal that finds work
-- going on: one read of the six counts, and a repaint only where the
-- number moved. No timer, nothing per frame.
do
  -- The look, in one place: at the button's right end as the Ctrl+Enter
  -- hint stands, the caption centred as ever (his pick on f64). `pad`: from
  -- the button's right edge; `gap`: clear of the caption (both the hint's,
  -- ST.HINT). `font`: the hint's face, in its host copy.
  -- The inks where the look proves each to its ground (Theme's grounds:
  -- the Postbox style and the styles built on it), and one step lighter
  -- elsewhere (the Blizzard look's red art, EllesmereUI, ElvUI), where the
  -- hint keeps the secondary grey. `sep`: between the figure's parts.
  RV.SLOTS = {
    pad = 8, gap = 12, y = 0, font = "GameFontWhiteTiny",
    num = "textSecondary", word = "textDisabled",
    numBare = "textPrimary", wordBare = "textSecondary",
    warn = "warning", sep = " \194\183 ",
  }

  function RV.FigureOn()
    local UI = ns.MailboxUI
    return UI and type(UI.GetAllMailRoom) == "function" and UI.GetAllMailRoom()
  end

  -- Whether anything is at work on the mail (Mail.AtWork), the run first.
  function RV.FigBusy()
    if Run.active then return true end
    local M = Mail()
    return M and type(M.AtWork) == "function" and M.AtWork() ~= nil or false
  end

  -- panel -> nothing. The count the next layouts draw, or nil while the
  -- figure is off (nothing is walked or read then); while work goes on,
  -- nothing, and the figure owed.
  function RV.CountAllSlots(panel)
    if not RV.FigureOn() then
      panel._allSlots, panel._figOwed = nil, nil
      if RV.figOn then RV.FigListen(panel, false) end
      return
    end
    if Run.active or RV.FigBusy() then
      panel._figOwed = true
      return
    end
    panel._figOwed = nil
    if not (type(panel._filtered) == "table" and type(panel._filteredDone) == "table") then
      panel._allSlots = nil
      return
    end
    panel._allSlots = (RV.RoomCount(panel, false))
    panel._allFree = (Mail().FreeBagSlots())
    panel._allKeep = RV.KeepFreeSlots()
    RV.FigListen(panel, panel.Grid ~= nil and panel.Grid:IsVisible() and true or false)
  end

  -- The bags' signal, while the figure is on and the Mail tab's list is on
  -- screen: registered here, and let go when the figure is turned off, the
  -- list leaves the screen (the grid's OnHide: another tab or view, the
  -- window closed with the mailbox), or a signal finds work going on. One
  -- frame, made on first use.
  function RV.FigListen(panel, on)
    if on then
      local f = RV.figFrame
      if not f then
        f = CreateFrame("Frame")
        f:SetScript("OnEvent", RV.FigBags)
        RV.figFrame = f
      end
      RV.figPanel = panel
      if not RV.figOn then
        RV.figOn = true
        f:RegisterEvent("BAG_UPDATE_DELAYED")
      end
    elseif RV.figOn then
      RV.figOn = false
      RV.figFrame:UnregisterEvent("BAG_UPDATE_DELAYED")
    end
  end

  -- BAG_UPDATE_DELAYED: the six counts read, and the figure drawn again
  -- only where the free slots moved; the mail is not walked again. Work
  -- going on: the signal is let go and the figure owed. Owed from before:
  -- counted once, as a list change counts it.
  function RV.FigBags()
    local panel = RV.figPanel
    local button = panel and panel._gridButtons and panel._gridButtons[1]
    if not button then return end
    if Run.active or RV.FigBusy() then
      panel._figOwed = true
      RV.FigListen(panel, false)
      return
    end
    if panel._figOwed then
      RV.CountAllSlots(panel)
      RV.PlaceAllSlots(panel, button)
      return
    end
    local free = (Mail().FreeBagSlots())
    if free == panel._allFree then return end
    panel._allFree = free
    RV.PlaceAllSlots(panel, button)
  end

  -- The grid shown again (the Mail tab, its list view, the window): the
  -- signal heard again while the figure is on, and the bags read now, as a
  -- signal reads them. Hidden: let go.
  function RV.FigShown(grid)
    local panel = grid._figPanel
    if not panel or not RV.FigureOn() then return end
    RV.FigListen(panel, true)
    RV.FigBags()
  end
  function RV.FigHidden()
    if RV.figOn then RV.FigListen(nil, false) end
  end

  -- The figure's texts, made on first use, each a part in its own ink:
  -- 1-3 the room ("fits ", "36", ""), 4 the mark between, 5-7 the kept
  -- ("", "4", " kept"). fig.top: the highest made.
  local function Part(holder, fig, i)
    local fs = fig[i]
    if fs then return fs end
    local T, S = Th(), RV.SLOTS
    local face = _G[S.font]
    fs = T.CreateText(holder, "secondary")
    if face then fs:SetFontObject(T.HostFont(face)) end
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    fs:Hide()
    fig[i] = fs
    if i > fig.top then fig.top = i end
    return fs
  end

  local function Hide(fig)
    for i = 1, fig.top do
      local fs = fig[i]
      if fs then fs:Hide() end
    end
  end

  -- Part i says `text` in `token`, the colour set only when it moves.
  local function Say(holder, fig, i, text, token)
    local fs = Part(holder, fig, i)
    if fs._tok ~= token then
      fs._tok = token
      Th().SetColor(fs, token, "button")
    end
    fs:SetText(text)
  end

  -- Parts a, a+1, a+2: the words around a number, as the language puts
  -- them ("fits 36", "36 free"), the number in `numTok`; words with no
  -- number whole in `wordTok`.
  local function SayNumber(holder, fig, a, words, numTok, wordTok)
    local pre, num, post = words:match("^(.-)(%d+)(.*)$")
    if not num then pre, num, post = words, "", "" end
    Say(holder, fig, a, pre, wordTok)
    Say(holder, fig, a + 1, num, numTok)
    Say(holder, fig, a + 2, post, wordTok)
  end

  -- The words, written only when what they say moves: `n` items, `free`
  -- slots, `keep` kept. Sets whether the kept part is there (fig.k).
  local function Words(holder, fig, n, free, keep)
    local T, S = Th(), RV.SLOTS
    local on = T._Grounds and T._Grounds.on
    local numTok, wordTok = on and S.num or S.numBare, on and S.word or S.wordBare
    fig.k = false
    Say(holder, fig, 4, S.sep, wordTok)
    if free <= 0 then
      SayNumber(holder, fig, 1, L()["MAIL_FIG_FULL"], S.warn, S.warn)
      return
    end
    local kept = math.min(keep, free)
    local room = free - kept
    if n <= room then
      SayNumber(holder, fig, 1, L()("MAIL_FIG_FREE", free), numTok, wordTok)
    else
      SayNumber(holder, fig, 1, L()("MAIL_FIG_FITS", room), n > free and S.warn or numTok, wordTok)
    end
    if kept > 0 then
      fig.k = true
      SayNumber(holder, fig, 5, L()("MAIL_FIG_KEPT", kept), numTok, wordTok)
    end
  end

  -- The width of parts a to b, each kept in fig.w.
  local function Width(fig, a, b)
    local w, sum = fig.w, 0
    for i = a, b do
      local one = fig[i]:GetStringWidth() or 0
      w[i] = one
      sum = sum + one
    end
    return sum
  end

  -- holder (a button, or the drawing's copy of one), its caption `cap`,
  -- `n` items against `free` slots, `keep` kept[, `bw` the holder's width
  -- where its caller laid it] -> nothing. The figure drawn at the holder's
  -- right end, or put away where the caption leaves it no room, or `n` is
  -- nil. The words are written only when a number in them moves.
  function RV.DrawFigure(holder, cap, n, free, keep, bw)
    local fig = holder._slotFig
    if not n then
      if fig then Hide(fig) end
      return
    end
    if not fig then
      fig = { w = {}, top = 0 }
      holder._slotFig = fig
    end
    local S = RV.SLOTS
    if fig.n ~= n or fig.free ~= free or fig.keep ~= keep then
      fig.n, fig.free, fig.keep = n, free, keep
      Words(holder, fig, n, free, keep)
    end
    -- Each part's width, kept on the figure (fig.w), read once a layout.
    local w, k = fig.w, fig.k
    local width = Width(fig, 1, 3)
    local wK = k and (Width(fig, 4, 4) + Width(fig, 5, 7)) or 0
    -- Either side of the centred caption: room for it, its inset and the
    -- gap. Too long, the kept part goes, then the whole figure.
    bw = bw or holder:GetWidth() or 0
    local half = (bw - (cap and cap:GetStringWidth() or 0)) / 2
    if k and width + wK + S.pad + S.gap > half then k = false end
    if k then width = width + wK end
    if width + S.pad + S.gap > half then
      Hide(fig)
      return
    end
    local x = bw - S.pad - width
    for i = 1, fig.top do
      local fs = fig[i]
      if fs then
        if (i <= 3 or k) and w[i] and w[i] > 0 then
          fs:ClearAllPoints()
          fs:SetPoint("LEFT", holder, "LEFT", x, S.y)
          x = x + w[i]
          fs:Show()
        else
          fs:Hide()
        end
      end
    end
  end
  -- For the options' drawing of the window (OptionsPanel, MW.PaintMail).
  CT.DrawFigure = RV.DrawFigure

  -- panel, button (All mail's) -> nothing. The figure drawn, or put away;
  -- one comparison while it is off, and none at all while it is owed.
  function RV.PlaceAllSlots(panel, button)
    if panel._figOwed then return end
    local n = panel._allSlots
    if not n or panel._allFree == nil or not button:IsEnabled() then
      local fig = button._slotFig
      if fig then Hide(fig) end
      return
    end
    RV.DrawFigure(button, button:GetFontString(), n, panel._allFree, panel._allKeep or 0)
  end
end

local function LayoutGrid(panel)
  local grid = panel.Grid
  if not grid or not panel._gridButtons then return end
  local T = Th()
  local M = T.Metrics
  local width = UsableWidth(grid, PanelWidth(panel) - 2 * M.inset)
  local primary = panel._gridButtons[1]
  local arranging = panel._gridArranging
  local drag = panel._gridDrag

  -- The primary in its slot of the stack, the sweeps in theirs (RV.StackY:
  -- the blocks under the list).
  primary:ClearAllPoints()
  primary:SetSize(width, GRID_PRIMARY_HEIGHT)
  primary:SetPoint("TOPLEFT", grid, "TOPLEFT", 0, -RV.StackY(panel, "all"))
  local gridY = RV.StackY(panel, "grid")

  -- Neither a search nor a selection withdraws the sweeps. Under a search
  -- each sweep acts on the rows on screen of its own kind -- "All sold"
  -- over a search for one seller is the sold mail from that seller -- so
  -- they still mean what they say; and a footer that changed shape under a
  -- keystroke or a shift-click read as the screen moving for no reason, and
  -- pushed the list a half-row off its whole-row floor.
  local extras = ShowCategoryButtons()
  if Selecting(panel) then
    -- The picks it will take, by the run's own rules (RV.SelectionCounts):
    -- not a C.O.D. one, nor one finished since it was picked.
    primary.caption = L()("CAT_SELECTED", RV.SelectionCounts(panel).all or 0)
  elseif Searching(panel) or StuckOnly(panel) or RV.Filtering(panel) then
    primary.caption = L()["CAT_SHOWN"]
  else
    primary.caption = Labels().all or "all"
  end

  -- The sweeps the arrangement shows, in its order, filling the rows of
  -- three -- every one of them while it is being arranged, the hidden ones
  -- greyed and struck through, so one can be brought back where it was.
  -- The one in the hand stands where the cursor holds it; its cell takes
  -- the ghost.
  local columns = T.ColumnEdges(width, GRID_COLUMNS, M.gap, panel._gridColumns)
  local entries = panel._gridEntries or RV.GridEntries(panel)
  local placed = panel._gridPlaced
  for id in pairs(placed) do placed[id] = nil end
  local slot = 0
  for i = 1, #entries do
    local entry = entries[i]
    local button = RV.GridButton(panel, entry.id)
    if extras and (entry.shown or arranging) then
      local line = floor(slot / GRID_COLUMNS)
      local edge = columns[slot - line * GRID_COLUMNS + 1]
      -- From the grid block's top.
      local y = -(line * (GRID_BUTTON_HEIGHT + M.gap))
      button:SetSize(edge.width, GRID_BUTTON_HEIGHT)
      button._cellX, button._cellY = edge.left, y
      if drag and drag.button == button then
        local ghost = panel._gridGhost
        if ghost and ns.Arrange then
          ghost:ClearAllPoints()
          ghost:SetPoint("TOPLEFT", grid, "TOPLEFT", edge.left, y - gridY)
          ghost:SetSize(edge.width, GRID_BUTTON_HEIGHT)
          ns.Arrange.PaintGhost(ghost)
          ghost:Show()
        end
      else
        RV.PlaceSweep(panel, button, gridY)
      end
      button.hiddenInGrid = not entry.shown
      button:Show()
      placed[entry.id] = true
      slot = slot + 1
    else
      button:Hide()
    end
  end
  -- A group's button whose group is gone.
  for id, button in pairs(panel._gridById) do
    if not placed[id] then button:Hide() end
  end
  if panel._gridGhost and not drag then panel._gridGhost:Hide() end

  -- Captions are measured against the column they landed in. A caption that
  -- does not fit is truncated and its full text goes to the button's tooltip;
  -- it is never clipped, and word wrap is never left on inside a 26px button.
  --
  -- Each button also says how many mails it would collect, and one that would
  -- collect nothing is disabled: a sweep that can only answer "Done" is not
  -- worth a click, and the grey says so before the click rather than after.
  -- The count follows the segments' own switch; the disabling does not. The
  -- primary under a selection names its own count already. In the arrange
  -- mode the grey means hidden instead.
  local counts = panel._catCounts or {}
  local withCounts = ShowTabCounts()
  local picked = Selecting(panel)
  -- A window style that dresses the sweeps by what they hold (the counter's
  -- drawer and pigeonholes) is handed each button and its count here.
  local dress = ns.Skin and ns.Skin.DressSweep
  do
    -- The primary also stays live while the server holds mail the client
    -- has not shown yet: its click fetches the next batch.
    local n = counts.all or 0
    local caption = primary.caption
    if withCounts and n > 0 and not picked then caption = caption .. " (" .. FormatCount(n) .. ")" end
    -- Under a selection, live while it names any pick it will take.
    if picked then
      primary:SetEnabled((RV.SelectionCounts(panel).all or 0) > 0)
    else
      primary:SetEnabled(panel._moreOnServer or n > 0)
    end
    T.FitText(primary:GetFontString(), primary:GetWidth() - M.gap, caption, primary)
    RV.PlaceAllSlots(panel, primary)
    if dress then dress(primary, n, true) end
  end
  for i = 1, #entries do
    local button = panel._gridById[entries[i].id]
    if button and placed[entries[i].id] then
      local n = RV.GridCount(panel, entries[i].id)
      local caption = button.caption
      if withCounts and n > 0 then caption = caption .. " (" .. FormatCount(n) .. ")" end
      local room = button:GetWidth() - M.gap
      if arranging then
        button:SetEnabled(not button.hiddenInGrid)
        room = button:GetWidth() - 2 * RV.EYE_ROOM
      else
        button:SetEnabled(n > 0)
      end
      T.FitText(button:GetFontString(), room, caption, button)
      if dress then dress(button, n, false) end
    end
  end
  RV.PaintGridHandles(panel)
end

-------------------------------------------------------------
-- The blocks under the list
--
-- Three blocks stand between the list and the panel's foot: the totals band
-- ("band"), while its option shows it; the full-width primary ("all"),
-- whose place the Done view's Delete, History's note and another
-- character's note take in those views; and the category buttons ("grid"),
-- in the inbox view only and only while the option shows them. Their
-- order, top down, is the player's (MailboxUI.GetStackOrder, arranged in
-- the arrange mode). Every order is the same height, so the list above --
-- the one elastic part -- and the window's floor (CT.MinPanelHeight) do not
-- depend on it; a hidden block is simply not in the stack, the others
-- close up, and the floor leaves it out.
--
-- All three stand in the footer, placed from its top, and the list's foot
-- is the footer's top. panel._stack holds each block's offset and height
-- for the view on screen, filled in place (RV.StackBlocks); RV.PlaceStack
-- anchors the band and the primary's slot from it, and LayoutGrid the
-- sweeps. In the default order every block stands exactly where it stood
-- when the band was anchored over the footer on its own.
--
-- While arranging, every block is a card (Core/Arrange.lua, "Lift"),
-- rising a unit and ringed in white when pointed at. The grid sits in a
-- tray, a card of its own four units out on every side -- further while
-- the pointer is over the grid, so it is easy to reach (RV.TrayPads) --
-- which is what takes it; its buttons are smaller cards on it. The
-- mode's one gesture model holds on every card: a drag moves the block, a
-- click on a block's card, or on the tray, selects the block, and the
-- arrange mode's inspector shows its card -- Move up and down, and for the
-- grid its own eye, which is the "Show category buttons" option itself --
-- and a right-click hides or shows it (All mail cannot be hidden: its
-- right-click does nothing). While the option hides the grid, or the
-- totals, a folded placeholder stands in its slot, so it can still be
-- moved, or selected, or brought back with a right-click. The placeholder
-- wears the crossed eye, and the totals' card, pointed at, its open eye:
-- signs of what a right-click does, never controls of their own. The tray
-- itself wears no eye: its rim has no room for one beside the buttons,
-- each of which has its own. Outside the mode the option works as it
-- always has, and a hidden grid simply is not there.
-- Opening the mode moves no block: the cards appear over the blocks where
-- they stand. Only what the mode adds takes room -- a hidden block's
-- placeholder, a hidden button shown dimmed in its cell -- and the list
-- gives it up, so the blocks above that room step up by it.
-- The cards are made the first time the mode opens, and the whole of it
-- costs one comparison per layout while the mode is shut.
-------------------------------------------------------------

RV.STACK_IDS = { "band", "all", "grid" }
-- What each block is, in its card in the arrange mode's inspector.
RV.BLOCK_TEXT = {
  band = "ARRANGE_BLOCK_TOTALS_DESC", all = "ARRANGE_BLOCK_ALL_DESC", grid = "ARRANGE_BLOCK_GRID_DESC",
}
RV.TRAY_PAD = 4
RV.FOLD_HEIGHT = 22
-- A sweep's eye, in from its right edge, and the room its caption keeps
-- clear of it on both sides while arranging, so a centred caption never
-- runs under it.
RV.EYE_RIGHT = 13
RV.EYE_ROOM = 22

-- The order, top down: the player's, or the default when there is no
-- settings module to ask. Shared; never written to.
function RV.StackOrder()
  local UI = ns.MailboxUI
  local order = UI and type(UI.GetStackOrder) == "function" and UI.GetStackOrder() or nil
  return type(order) == "table" and order or RV.STACK_IDS
end

-- Each block's offset from the footer's top and its height, for the view
-- on screen, into panel._stack; the total height is the answer (the
-- footer's height). A block the view does not have has no offset.
function RV.StackBlocks(panel)
  local M = Th().Metrics
  local s = panel._stack
  if not s then
    s = { y = {}, h = {}, placed = {} }
    panel._stack = s
  end
  local y, h = s.y, s.h
  local away, view = AV.Active(panel), panel.viewMode
  -- The band, or while the arrange mode is open and its option hides it,
  -- its folded placeholder -- in every view, as the band is.
  h.band = nil
  s.bandFolded = false
  if RV.ShowTotals() then
    h.band = M.controlHeight
  elseif panel._gridArranging then
    h.band = RV.FOLD_HEIGHT
    s.bandFolded = true
  end
  h.all = (away or view == VIEW_HISTORY) and GRID_BUTTON_HEIGHT or GRID_PRIMARY_HEIGHT
  h.grid = nil
  s.folded = false
  if not away and view == VIEW_COLLECT then
    local rows = RV.GridRows(panel)
    if rows > 0 then
      h.grid = rows * GRID_BUTTON_HEIGHT + (rows - 1) * M.gap
    elseif panel._gridArranging and not ShowCategoryButtons() then
      h.grid = RV.FOLD_HEIGHT
      s.folded = true
    end
  end
  y.band, y.all, y.grid = nil, nil, nil
  local order, top = RV.StackOrder(), 0
  for i = 1, #order do
    local id = order[i]
    local height = h[id]
    if height and not y[id] then
      y[id] = top
      top = top + height + M.gap
    end
  end
  s.total = top > 0 and top - M.gap or 0
  return s.total
end

-- Where a block's content stands now, from the footer's top: its slot, a
-- unit higher while it is pointed at in the arrange mode, or wherever the
-- hand holds it while it is dragged.
function RV.StackY(panel, id)
  local s = panel._stack
  local y = s and s.y[id]
  if not y then return 0 end
  local drag = panel._stackDrag
  if drag and drag.id == id then return drag.y end
  if panel._stackHover == id then return y - 1 end
  return y
end

-- The band and whatever holds the primary's slot, anchored from their
-- offsets -- again only where an offset moved -- and, while arranging, the
-- cards over them.
function RV.PlaceStack(panel)
  local s, footer = panel._stack, panel.Footer
  if not (s and footer and panel.Banner) then return end
  local placed = s.placed
  -- The band is on screen where the stack has it, and not while it is
  -- hidden or stands folded; shown or hidden again only when that changes.
  local band = s.y.band ~= nil and not s.bandFolded
  if placed.bandShown ~= band then
    placed.bandShown = band
    panel.Banner:SetShown(band)
  end
  local y = RV.StackY(panel, "band")
  if band and placed.band ~= y then
    placed.band = y
    panel.Banner:SetPoint("TOPLEFT", footer, "TOPLEFT", 0, -y)
    panel.Banner:SetPoint("TOPRIGHT", footer, "TOPRIGHT", 0, -y)
  end
  y = RV.StackY(panel, "all")
  if placed.all ~= y then
    placed.all = y
    local primary = panel._gridButtons and panel._gridButtons[1]
    if primary then primary:SetPoint("TOPLEFT", panel.Grid, "TOPLEFT", 0, -y) end
    local done = panel.DoneFooter
    if done then
      done:SetPoint("TOPLEFT", footer, "TOPLEFT", 0, -y)
      done:SetPoint("TOPRIGHT", footer, "TOPRIGHT", 0, -y)
    end
    -- The notes stand in the middle of the slot, as tall as a button.
    local inset, mid = Th().Metrics.inset, -(y + GRID_BUTTON_HEIGHT / 2)
    local note = panel.HistoryNote
    if note then
      note:SetPoint("LEFT", footer, "TOPLEFT", inset, mid)
      note:SetPoint("RIGHT", footer, "TOPRIGHT", -inset, mid)
    end
    note = panel.AltNote
    if note then
      note:SetPoint("LEFT", footer, "TOPLEFT", inset, mid)
      note:SetPoint("RIGHT", footer, "TOPRIGHT", -inset, mid)
    end
  end
  RV.PlaceCards(panel)
end

-- A sweep at its cell: `gridY` is the grid block's top, from the footer's.
-- A unit higher while it is pointed at in the arrange mode.
function RV.PlaceSweep(panel, button, gridY)
  local raise = (panel._sweepHover == button) and 1 or 0
  button:ClearAllPoints()
  button:SetPoint("TOPLEFT", panel.Grid, "TOPLEFT", button._cellX or 0, (button._cellY or 0) - gridY + raise)
end

-- Every sweep on screen at its cell again, the one in the hand apart: the
-- grid block moved, or rose.
function RV.PlaceSweeps(panel)
  local placed, byId = panel._gridPlaced, panel._gridById
  if not (placed and byId) then return end
  local gridY = RV.StackY(panel, "grid")
  local drag = panel._gridDrag
  for id in pairs(placed) do
    local button = byId[id]
    if button and not (drag and drag.button == button) then RV.PlaceSweep(panel, button, gridY) end
  end
end

-- The blocks moved, rose or settled: placed and painted again.
function RV.StackChanged(panel)
  RV.PlaceStack(panel)
  RV.PlaceSweeps(panel)
end

-- The tray's rim, from the buttons out (top, bottom, sides): TRAY_PAD at
-- rest; while the pointer is over the grid -- the tray or any button on it
-- -- as far out as the gaps and margins round it allow, two units short of
-- what stands beyond: the block or the list above and below it (the
-- stack's gap), the panel's edge at the sides and under the stack's last
-- block (the panel's inset). Drawn outward only: nothing else moves.
function RV.TrayPads(panel)
  local pad = RV.TRAY_PAD
  if not panel._gridOver then return pad, pad, pad end
  local M = Th().Metrics
  local near, edge = M.gap - 2, M.inset - 2
  local order, y = RV.StackOrder(), panel._stack.y
  local last
  for i = #order, 1, -1 do
    if y[order[i]] then
      last = order[i]
      break
    end
  end
  return near, (last == "grid") and edge or near, edge
end

-- The pointer came to the grid or left it: the tray's rim follows
-- (RV.TrayPads). Asked on every enter and leave of the tray and of its
-- buttons; the tray's own rect holds its buttons, so it answers for both.
function RV.GridOver(panel)
  local tray = panel._stackCards and panel._stackCards.grid
  local over = (panel._gridArranging and tray and tray:IsShown() and tray:IsMouseOver()) and true or nil
  if over == panel._gridOver then return end
  panel._gridOver = over
  RV.PlaceCards(panel)
end

-- The cards, while arranging: over the band and the primary's slot, and the
-- tray under the grid. Shut, they are hidden once and then left alone.
function RV.PlaceCards(panel)
  local cards = panel._stackCards
  if not panel._gridArranging then
    if panel._stackCardsOn then
      panel._stackCardsOn = nil
      panel._stackHover, panel._gridOver = nil, nil
      for _, card in pairs(cards) do card:Hide() end
    end
    return
  end
  local A = ns.Arrange
  if not (A and A.NewCard) then return end
  if not cards then
    cards = {}
    panel._stackCards = cards
  end
  panel._stackCardsOn = true
  local s, ids = panel._stack, RV.STACK_IDS
  for i = 1, #ids do
    local id = ids[i]
    local key = id
    if id == "grid" then
      -- The tray, or the placeholder while the option hides the grid.
      key = s.folded and "fold" or "grid"
      local other = cards[s.folded and "grid" or "fold"]
      if other then other:Hide() end
    elseif id == "band" then
      -- The band's card, or its placeholder while the option hides it.
      key = s.bandFolded and "bandFold" or "band"
      local other = cards[s.bandFolded and "band" or "bandFold"]
      if other then other:Hide() end
    end
    local card = cards[key]
    if s.y[id] then
      card = card or RV.NewStackCard(panel, key)
      local above, below, side = 0, 0, 0
      if key == "grid" then above, below, side = RV.TrayPads(panel) end
      local top = RV.StackY(panel, id) - above
      card:SetPoint("TOPLEFT", panel.Footer, "TOPLEFT", -side, -top)
      card:SetPoint("TOPRIGHT", panel.Footer, "TOPRIGHT", side, -top)
      card:SetHeight(s.h[id] + above + below)
      RV.PaintStackCard(panel, card)
      card:Show()
    elseif card then
      card:Hide()
    end
  end
end

-- A block's card, made the first time the mode shows the block. Over the
-- band and the primary's slot it stands above what it lifts and takes the
-- mouse, so nothing there collects or deletes while arranging; the tray
-- stands under the sweeps, whose own cards take the mouse over them, and
-- takes it in the gaps and at its rim.
-- Keys: "band", "all", "grid" (the tray), and the placeholders "fold" (the
-- grid's) and "bandFold" (the totals').
RV.FOLD_OF = { fold = "grid", bandFold = "band" }

function RV.NewStackCard(panel, key)
  local A, T = ns.Arrange, Th()
  local folds = RV.FOLD_OF[key]
  local kind = (key == "grid" and "tray") or (folds and "fold") or "block"
  local card = A.NewCard(panel.Footer, kind)
  card.stackId, card.panel = folds or key, panel
  local base = panel.Footer:GetFrameLevel()
  card:SetFrameLevel(key == "grid" and base or base + 8)
  card:EnableMouse(true)
  card:SetScript("OnEnter", RV.StackCardEnter)
  card:SetScript("OnLeave", RV.StackCardLeave)
  card:SetScript("OnMouseDown", RV.StackCardDown)
  card:SetScript("OnMouseUp", RV.StackCardUp)
  if folds then
    -- A crossed eye and the block's name, together in the middle.
    card.Text = T.CreateText(card, "secondary", "OVERLAY")
    card.Text:SetWordWrap(false)
    card.Text:SetText(L()[folds == "grid" and "ARRANGE_BLOCK_GRID" or "ARRANGE_BLOCK_TOTALS"])
    card.Text:SetPoint("CENTER", card, "CENTER", 9, 0)
    card.Eye = T.Glyph and T.Glyph(card, "eye-off", 8, "OVERLAY") or nil
    if card.Eye then card.Eye:SetPoint("RIGHT", card.Text, "LEFT", -6, 0) end
  elseif key == "band" and T.Glyph then
    -- The totals can be hidden: their open eye at the right end, as a
    -- category button's stands, only while pointed at (RV.PaintStackCard).
    card.Eye = T.Glyph(card, "eye", 8, "OVERLAY")
    if card.Eye then
      card.Eye:SetPoint("CENTER", card, "RIGHT", -RV.EYE_RIGHT, 0)
      card.Eye:Hide()
    end
  end
  panel._stackCards[key] = card
  return card
end

function RV.PaintStackCard(panel, card)
  local A = ns.Arrange
  if not (A and A.PaintCard) then return end
  local id, drag = card.stackId, panel._stackDrag
  local over = panel._stackHover == id
  local state = "rest"
  if drag and drag.id == id then
    state = "hand"
  elseif A.Selected and A.Selected("block", id) then
    state = over and "selHover" or "sel"
  elseif over then
    state = "hover"
  end
  A.PaintCard(card, state)
  if card.Text then
    local token = (state == "rest") and "textDisabled" or "textSecondary"
    Th().SetColor(card.Text, token)
    if card.Eye then Th().SetColor(card.Eye, token) end
  elseif card.Eye then
    -- A shown block's open eye, only while it is pointed at.
    local show = over and not drag
    card.Eye:SetShown(show and true or false)
    if show then Th().SetColor(card.Eye, "textSecondary") end
  end
end

-- Every card on screen painted again: the selection moved.
function RV.PaintStackCards(panel)
  local cards = panel._stackCards
  if not (cards and panel._gridArranging) then return end
  for _, card in pairs(cards) do
    if card:IsShown() then RV.PaintStackCard(panel, card) end
  end
end

-- What the primary's slot holds, in words, for its card's tooltip.
function RV.SlotName(panel)
  if AV.Active(panel) then return panel.AltNote and panel.AltNote:GetText() or "" end
  if panel.viewMode == VIEW_HISTORY then return L()["VIEW_HISTORY"] end
  if panel.viewMode == VIEW_DONE then return L()["BTN_DELETE_ALL_DONE"] end
  return Labels().all or "all"
end

-- What the primary's slot is in each view, for its card in the inspector:
-- All mail in the inbox, History's note, Done's Delete, and the note under
-- another character's box.
function RV.SlotTextKey(panel)
  if AV.Active(panel) then return "ARRANGE_BLOCK_ALT_DESC" end
  if panel.viewMode == VIEW_HISTORY then return "ARRANGE_BLOCK_HISTORY_DESC" end
  if panel.viewMode == VIEW_DONE then return "ARRANGE_BLOCK_DONE_DESC" end
  return "ARRANGE_BLOCK_ALL_DESC"
end

-- A block's name, for its tooltip and its card in the inspector.
function RV.BlockName(panel, id)
  if id == "band" then return L()["ARRANGE_BLOCK_TOTALS"] end
  if id == "grid" then return L()["ARRANGE_BLOCK_GRID"] end
  return RV.SlotName(panel)
end

-- Whether a right-click shows the block ("show"), hides it ("hide"), or
-- does nothing to it ("fixed"): the mode's words for its gestures
-- (Arrange.lua's AR.GestureLine).
function RV.BlockGesture(panel, id)
  if id == "grid" then return (panel._stack and panel._stack.folded) and "show" or "hide" end
  if id == "band" then return (panel._stack and panel._stack.bandFolded) and "show" or "hide" end
  return "fixed"
end

function RV.StackTip(panel, card)
  local id = card.stackId
  -- Clear of the arrange mode's inspector beside the window.
  local A, T = ns.Arrange, Th()
  if A and A.TipOwner then A.TipOwner(card, "ANCHOR_CURSOR") else T.TipBegin(card, "ANCHOR_CURSOR") end
  T.TipTitle(RV.BlockName(panel, id))
  if A and A.GestureLine then T.TipHint(A.GestureLine(RV.BlockGesture(panel, id))) end
  GameTooltip:Show()
end

-- Pointed at: the block rises a unit, its ring goes white, the pointer is
-- the move cross. Not while something is in the hand, whose drag decides
-- what is lifted.
function RV.StackCardEnter(card)
  local panel = card.panel
  if panel._stackDrag or panel._gridDrag then return end
  panel._stackHover = card.stackId
  -- On the tray, the pointer is over the grid: its rim grows as it rises.
  if card == panel._stackCards.grid then panel._gridOver = true end
  RV.StackChanged(panel)
  local A = ns.Arrange
  if A and A.MoveCursor then A.MoveCursor(true) end
  RV.StackTip(panel, card)
end

function RV.StackCardLeave(card)
  local panel = card.panel
  GameTooltip:Hide()
  if panel._stackDrag or panel._gridDrag then return end
  if panel._stackHover == card.stackId then
    panel._stackHover = nil
    RV.StackChanged(panel)
  end
  RV.GridOver(panel)
  local A = ns.Arrange
  if A and A.MoveCursor then A.MoveCursor(false) end
end

function RV.StackCardDown(card, mouse)
  if mouse ~= "LeftButton" then return end
  RV.StackPress(card.panel, card.stackId, card)
end

-- A right-click let go over a block's card hides or shows the block
-- (RV.BlockToggle); not while something is in the hand.
function RV.StackCardUp(card, mouse)
  if mouse ~= "RightButton" or not card:IsMouseOver() then return end
  local A = ns.Arrange
  if A and A.Dragging and A.Dragging() then return end
  RV.BlockToggle(card.panel, card.stackId)
end

-- A block taken by its card. A press that moves four units is a drag (the
-- shared gesture, Core/Arrange.lua's AR.Press): the block follows the
-- pointer up and down the stack, over the others, its slot ringed where it
-- will land; past the middle of the block above or below, the two change
-- places -- in the stored order itself, so the rest of the stack steps
-- aside as it goes. A press let go where it began is a click, wherever on
-- the card it landed: it selects the block. The handlers are one table per
-- panel, made on the first press, and what they act on is written into it:
-- nothing is made per press.
function RV.StackPress(panel, id, card)
  local A = ns.Arrange
  if not (A and A.Press) then return end
  local h = panel._stackPress
  if not h then
    h = {}
    function h.start(_, y0) RV.StackStart(h.panel, h.id, y0) end
    function h.move(_, y) RV.StackDrag(h.panel, y) end
    function h.drop() RV.StackDrop(h.panel) end
    function h.cancel() RV.StackCancel(h.panel) end
    function h.click() RV.StackClick(h.panel, h.id) end
    panel._stackPress = h
  end
  h.panel, h.id, h.name = panel, id, RV.BlockName(panel, id)
  A.Press(card, h)
end

-- Escape during a drag: the order as it was when the block was taken.
function RV.StackCancel(panel)
  local drag, UI = panel._stackDrag, ns.MailboxUI
  if drag and drag.before and UI and type(UI.SetStackOrder) == "function" then UI.SetStackOrder(drag.before) end
  RV.StackDrop(panel)
end

-- A click on a block selects it, and the inspector shows its card; a
-- second click lets it go. A click anywhere on the grid's tray, the gaps
-- between its buttons included, selects the grid and moves nothing, and so
-- does one on its placeholder while the option hides the grid: the card's
-- switch shows it.
function RV.StackClick(panel, id)
  if not panel._gridArranging then return end
  local A = ns.Arrange
  if A and A.Select then A.Select("block", id) end
end

-- A block's right-click: the grid or the totals hidden or shown (the block,
-- or its placeholder). All mail has nothing to hide.
function RV.BlockToggle(panel, id)
  if not panel._gridArranging then return end
  if id == "grid" then
    RV.SetGridShown(panel, not ShowCategoryButtons())
  elseif id == "band" then
    RV.SetTotalsShown(panel, not RV.ShowTotals())
  end
end

-- The grid's eye: the "Show category buttons" option itself, and the
-- window's floor follows it as it follows the option.
function RV.SetGridShown(panel, show)
  local UI = ns.MailboxUI
  if not (UI and type(UI.SetOption) == "function") then return end
  show = show and true or false
  GameTooltip:Hide()
  panel._stackHover = nil
  UI.SetOption("showCategoryButtons", show)
  RV.BlockOptionChanged(panel, show)
end

-- The totals' eye: the "Show totals" option itself, as the grid's is Show
-- category buttons, and the window's floor follows it the same way.
function RV.SetTotalsShown(panel, show)
  local UI = ns.MailboxUI
  if not (UI and type(UI.SetOption) == "function") then return end
  show = show and true or false
  GameTooltip:Hide()
  panel._stackHover = nil
  UI.SetOption("showTotals", show)
  RV.BlockOptionChanged(panel, show)
end

-- A block's option written from the mode: the stack and the floor after it
-- (MailboxUI's refresh moves a window standing on its floor), the options
-- panel's switch where it is open, the switch's sound, and whatever card is
-- under the pointer now.
function RV.BlockOptionChanged(panel, show)
  local UI = ns.MailboxUI
  if UI and type(UI.RefreshCollectCategoryButtons) == "function" then
    UI.RefreshCollectCategoryButtons()
  else
    CT.RefreshCategoryButtons(panel)
  end
  local options = ns.OptionsPanel
  if options and type(options.RefreshControls) == "function" then options.RefreshControls() end
  if type(SOUNDKIT) == "table" and type(PlaySound) == "function" then
    PlaySound(show and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
  end
  RV.Rehover(panel)
end

-- Move up (-1) or down (1) from the inspector: the block changes places
-- with the next one the view has that way, as a drag past it would.
function RV.MoveBlock(panel, id, step)
  local UI = ns.MailboxUI
  if not (panel._stack and UI and type(UI.SetStackOrder) == "function") then return end
  local order = RV.StackOrder()
  local k
  for i = 1, #order do
    if order[i] == id then k = i break end
  end
  if not k then return end
  local _, j = RV.StackNeighbour(panel, order, k, step)
  if not j then return end
  local moved = { order[1], order[2], order[3] }
  moved[k], moved[j] = moved[j], moved[k]
  UI.SetStackOrder(moved)
  CT.RefreshCategoryButtons(panel)
end

function RV.CanMoveBlock(panel, id, step)
  if not panel._stack then return false end
  local order = RV.StackOrder()
  for i = 1, #order do
    if order[i] == id then return RV.StackNeighbour(panel, order, i, step) ~= nil end
  end
  return false
end

function RV.StackStart(panel, id, y0)
  local s = panel._stack
  local top = panel.Footer:GetTop()
  if not (panel._gridArranging and s and s.y[id] and top) then return end
  GameTooltip:Hide()
  local order = RV.StackOrder()
  -- The tray in the hand at its rest rim, as its slot's ring is drawn.
  panel._stackHover, panel._sweepHover, panel._gridOver = nil, nil, nil
  panel._stackDrag = {
    id = id, y = s.y[id],
    -- The pointer's distance under the block's top, kept as it moves.
    grab = (top - s.y[id]) - y0,
    -- The order as it was, for Escape to put back (Arrange.lua, section 5).
    before = { order[1], order[2], order[3] },
  }
  RV.StackRaise(panel, id, true)
  local A = ns.Arrange
  if A and A.MoveCursor then A.MoveCursor(true) end
  RV.StackMoved(panel)
end

-- The present block next to `id` in the order, above (step -1) or below
-- (step 1), and its index; nil where there is none.
function RV.StackNeighbour(panel, order, k, step)
  local y = panel._stack.y
  local j = k + step
  while order[j] do
    if y[order[j]] then return order[j], j end
    j = j + step
  end
  return nil
end

-- The block in the hand changes places with the one above when its top edge
-- crosses that block's middle, and with the one below when its foot does.
-- By its edges, not its middle: the hand stops at the stack's ends, and a
-- block taller than the one at the end it is dragged to could never bring
-- its own middle past that one's. Crossing back takes the gap between the
-- blocks again, so a hand held still at the line does not flip them.
function RV.StackDrag(panel, cursorY)
  local drag, s = panel._stackDrag, panel._stack
  local top = panel.Footer:GetTop()
  if not (drag and s and top) then return end
  local h = s.h[drag.id] or 0
  drag.y = min(max(top - cursorY - drag.grab, 0), max(s.total - h, 0))
  local foot = drag.y + h
  local UI = ns.MailboxUI
  -- A quick hand can cross more than one block in a frame.
  for _ = 1, #RV.STACK_IDS do
    local order = RV.StackOrder()
    local k
    for i = 1, #order do
      if order[i] == drag.id then k = i break end
    end
    if not k then break end
    local prev, pj = RV.StackNeighbour(panel, order, k, -1)
    local nxt, nj = RV.StackNeighbour(panel, order, k, 1)
    local j
    if prev and drag.y < s.y[prev] + s.h[prev] / 2 then
      j = pj
    elseif nxt and foot > s.y[nxt] + s.h[nxt] / 2 then
      j = nj
    end
    if not (j and UI and type(UI.SetStackOrder) == "function") then break end
    local moved = { order[1], order[2], order[3] }
    moved[k], moved[j] = moved[j], moved[k]
    UI.SetStackOrder(moved)
    RV.StackBlocks(panel)
  end
  RV.StackMoved(panel)
end

-- The gesture's end, however it ends: levels back, the ghost gone.
function RV.StackEnd(panel)
  local drag = panel._stackDrag
  panel._stackDrag = nil
  if not drag then return nil end
  RV.StackRaise(panel, drag.id, false)
  if panel._stackGhost then panel._stackGhost:Hide() end
  return drag
end

function RV.StackDrop(panel)
  if not RV.StackEnd(panel) then return end
  RV.StackBlocks(panel)
  RV.StackMoved(panel)
  -- The sweeps' cards back at their buttons' levels.
  LayoutGrid(panel)
  RV.Rehover(panel)
end

-- Everything placed again while a block is in the hand: the others in
-- their slots, the one in the hand where it is held, the ghost in its slot.
function RV.StackMoved(panel)
  RV.PlaceStack(panel)
  RV.PlaceSweeps(panel)
  local drag, A = panel._stackDrag, ns.Arrange
  local ghost = panel._stackGhost
  if not drag then
    if ghost then ghost:Hide() end
    return
  end
  if not (A and A.NewGhost) then return end
  if not ghost then
    ghost = A.NewGhost(panel.Footer)
    panel._stackGhost = ghost
  end
  local s = panel._stack
  local slot = s.y[drag.id]
  if not slot then
    ghost:Hide()
    return
  end
  local pad = (drag.id == "grid") and RV.TRAY_PAD + 1 or 1
  local y = slot - pad
  ghost:ClearAllPoints()
  ghost:SetPoint("TOPLEFT", panel.Footer, "TOPLEFT", -pad, -y)
  ghost:SetPoint("TOPRIGHT", panel.Footer, "TOPRIGHT", pad, -y)
  ghost:SetHeight(s.h[drag.id] + 2 * pad)
  ghost:SetFrameLevel(panel.Footer:GetFrameLevel() + 7)
  A.PaintGhost(ghost)
  ghost:Show()
end

-- The block in the hand is drawn over the others it crosses: its content
-- and its card lifted above theirs for the gesture, each frame's own level
-- kept to be put back after.
function RV.LiftLevel(panel, frame, level)
  if not frame then return end
  local levels = panel._stackLevels
  if not levels then
    levels = {}
    panel._stackLevels = levels
  end
  if levels[frame] == nil then levels[frame] = frame:GetFrameLevel() end
  frame:SetFrameLevel(level)
end

function RV.StackRaise(panel, id, on)
  local levels = panel._stackLevels
  if not on then
    if levels then
      for frame, level in pairs(levels) do
        frame:SetFrameLevel(level)
        levels[frame] = nil
      end
    end
    return
  end
  local base = panel.Footer:GetFrameLevel()
  local cards = panel._stackCards
  if id == "band" and panel._stack.bandFolded then
    RV.LiftLevel(panel, cards and cards.bandFold, base + 25)
    return
  elseif id == "band" then
    RV.LiftLevel(panel, panel.Banner, base + 20)
  elseif id == "all" then
    RV.LiftLevel(panel, panel._gridButtons and panel._gridButtons[1], base + 20)
    RV.LiftLevel(panel, panel.DoneFooter, base + 20)
  elseif id == "grid" and panel._stack.folded then
    RV.LiftLevel(panel, cards and cards.fold, base + 25)
    return
  elseif id == "grid" then
    local placed, byId, handles = panel._gridPlaced, panel._gridById, panel._gridHandles
    for gridId in pairs(placed) do
      local button = byId[gridId]
      RV.LiftLevel(panel, button, base + 20)
      RV.LiftLevel(panel, handles and handles[button], base + 25)
    end
    RV.LiftLevel(panel, cards and cards.grid, base + 19)
    return
  end
  RV.LiftLevel(panel, cards and cards[id], base + 25)
end

-- The footer's height is the stack's: every block the view has, and the
-- gaps between them.
local function FooterHeight(panel)
  return RV.StackBlocks(panel)
end

-- Frozen: Core/MailboxUI.lua calls this when the category-buttons option
-- changes, and the list's refresh calls it for the counts. The window's
-- floor is sized for the grid's rows (see CT.MinPanelHeight); when those
-- rows change without the option moving -- a button hidden in the arrange
-- mode, a group's button come or gone -- the floor is asked to follow, as
-- the option's change moves it.
function CT.RefreshCategoryButtons(panel)
  if not panel or not panel.Footer then return end
  RV.GridEntries(panel)
  panel.Footer:SetHeight(FooterHeight(panel))
  RV.PlaceStack(panel)
  -- All mail's figure, counted here and not on every layout (RV.SLOTS).
  RV.CountAllSlots(panel)
  LayoutGrid(panel)
  if not panel._gridArranging and ShowCategoryButtons() and RV._floorRows ~= nil then
    local rows = ceil(RV.GridShownCount(panel) / GRID_COLUMNS)
    local UI = ns.MailboxUI
    if rows ~= RV._floorRows and UI and type(UI.RefreshCollectFloor) == "function" then
      RV._floorRows = rows
      UI.RefreshCollectFloor()
    end
  end
  -- While arranging, the inspector says what the blocks and the buttons are
  -- now: their order, what is hidden, the view's own block names.
  if panel._gridArranging then
    local A = ns.Arrange
    if A and A.Inspect then A.Inspect() end
  end
end

-- Each view's own footer: the sweeps under the inbox, Delete under Done, a
-- note under History, and a note under another character's box -- which
-- nothing here can collect from.
function RV.ApplyFooter(panel)
  if not (panel and panel.Footer and panel.Grid) then return end
  local away = AV.Active(panel)
  local id = panel.viewMode
  panel.Footer:SetHeight(FooterHeight(panel))
  RV.PlaceStack(panel)
  panel.Grid:SetShown(not away and id == VIEW_COLLECT)
  if panel.HistoryNote then panel.HistoryNote:SetShown(not away and id == VIEW_HISTORY) end
  if panel.DoneFooter then panel.DoneFooter:SetShown(not away and id == VIEW_DONE) end
  if panel.AltNote then panel.AltNote:SetShown(away) end
end

local function BuildGrid(panel)
  local T = Th()
  local labels = Labels()

  panel.Grid = CreateFrame("Frame", nil, panel.Footer)
  panel.Grid:SetAllPoints()
  -- All mail's figure hears the bags only while the grid is on screen
  -- (RV.FigListen).
  panel.Grid._figPanel = panel
  panel.Grid:HookScript("OnShow", RV.FigShown)
  panel.Grid:HookScript("OnHide", RV.FigHidden)

  panel._gridButtons = {}
  panel._gridColumns = {}
  panel._gridById = {}
  panel._gridSpecs = {}
  panel._gridPlaced = {}

  -- The primary: everything, always first.
  local primary = T.CreateButton(nil, panel.Grid)
  primary.caption = labels.all or "all"
  primary.gridId = "all"
  primary:SetText(primary.caption)
  primary:SetScript("OnClick", ns.Guard(function()
    if panel._gridArranging then return end
    StartCategoryRun(panel, "all")
  end))
  primary:SetScript("OnEnter", function(self) RV.GridTip(panel, self) end)
  primary:SetScript("OnLeave", function() GameTooltip:Hide() end)
  panel._gridButtons[1] = primary

  local builtins = RV.BuiltinGridIds()
  for i = 1, #builtins do RV.GridButton(panel, builtins[i]) end
  panel._gridBuilt = true
end

-------------------------------------------------------------
-- The category grid :: arranged
--
-- While the arrange mode is open over the tab (Core/Arrange.lua) every sweep
-- shows, the hidden ones dimmed with their eye crossed, and each wears a
-- small card over it (Arrange.lua's "Lift") that takes the mouse instead of
-- the button: a drag moves the button through the grid, its cell ringed
-- where it will land, the others stepping aside; a click selects it, for
-- its card in the inspector; a right-click hides or shows it. Pointed at, a
-- card rises a unit and its ring goes white. Nothing collects while this is
-- open: the primary's slot is under a card of its own (the blocks under the
-- list).
-------------------------------------------------------------

function RV.GridHandle(panel, button)
  local handles = panel._gridHandles
  if not handles then
    handles = {}
    panel._gridHandles = handles
  end
  local handle = handles[button]
  if handle then return handle end
  local A = ns.Arrange
  handle = (A and A.NewCard) and A.NewCard(panel.Grid, "small") or CreateFrame("Frame", nil, panel.Grid)
  handle:SetAllPoints(button)
  handle:EnableMouse(true)
  handle.button, handle.panel = button, panel
  -- Its eye: crossed while the button is hidden, always; open while it
  -- shows only while it is pointed at. Either is a sign of what a
  -- right-click does, never a control of its own: a click anywhere on the
  -- card, the eye included, selects the button.
  local T = Th()
  if T.Glyph then
    handle.Eye = T.Glyph(handle, "eye", 8, "OVERLAY")
    handle.EyeOff = T.Glyph(handle, "eye-off", 8, "OVERLAY")
    if handle.Eye then handle.Eye:SetPoint("CENTER", handle, "RIGHT", -RV.EYE_RIGHT, 0) end
    if handle.EyeOff then handle.EyeOff:SetPoint("CENTER", handle, "RIGHT", -RV.EYE_RIGHT, 0) end
  end
  handle:SetScript("OnEnter", RV.HandleEnter)
  handle:SetScript("OnLeave", RV.HandleLeave)
  handle:SetScript("OnMouseDown", RV.HandleDown)
  handle:SetScript("OnMouseUp", RV.HandleUp)
  handle:Hide()
  handles[button] = handle
  return handle
end

-- A sweep's card in its state: in the hand, hidden, selected, both, or
-- neither, each pointed at or not.
function RV.PaintGridHandle(panel, handle)
  local A = ns.Arrange
  if not (A and A.PaintCard and handle.Ring) then return end
  local button, drag = handle.button, panel._gridDrag
  local over = panel._sweepHover == button
  local sel = A.Selected and A.Selected("button", button.gridId)
  local state = "rest"
  if drag and drag.button == button then
    state = "hand"
  elseif button.hiddenInGrid and sel then
    state = over and "hiddenSelHover" or "hiddenSel"
  elseif button.hiddenInGrid then
    state = over and "hiddenHover" or "hidden"
  elseif sel then
    state = over and "selHover" or "sel"
  elseif over then
    state = "hover"
  end
  A.PaintCard(handle, state)
  local hidden, T = button.hiddenInGrid and true or false, Th()
  if handle.Eye then
    handle.Eye:SetShown(over and not hidden)
    if over then T.SetColor(handle.Eye, "textSecondary") end
  end
  if handle.EyeOff then
    handle.EyeOff:SetShown(hidden)
    T.SetColor(handle.EyeOff, (over or state == "hand") and "textSecondary" or "textDisabled")
  end
end

-- Pointed at: the sweep rises a unit, its ring goes white, the pointer is
-- the move cross. Not while something is in the hand.
function RV.HandleEnter(handle)
  local panel = handle.panel
  if panel._gridDrag or panel._stackDrag then return end
  panel._sweepHover = handle.button
  RV.PlaceSweep(panel, handle.button, RV.StackY(panel, "grid"))
  RV.PaintGridHandle(panel, handle)
  RV.GridOver(panel)
  local A = ns.Arrange
  if A and A.MoveCursor then A.MoveCursor(true) end
  RV.HandleTip(panel, handle.button)
end

-- A sweep's tooltip while arranging: its whole name, what it collects where
-- the name does not say, and the mode's gestures -- clear of the inspector
-- beside the window.
function RV.HandleTip(panel, button)
  local A, T = ns.Arrange, Th()
  if A and A.TipOwner then A.TipOwner(button, "ANCHOR_RIGHT") else T.TipBegin(button, "ANCHOR_RIGHT") end
  T.TipTitle(button.caption or "")
  if button.tip then T.TipLine(button.tip) end
  if A and A.GestureLine then T.TipHint(A.GestureLine(button.hiddenInGrid and "show" or "hide")) end
  GameTooltip:Show()
end

function RV.HandleLeave(handle)
  local panel = handle.panel
  GameTooltip:Hide()
  if panel._gridDrag or panel._stackDrag then return end
  if panel._sweepHover == handle.button then
    panel._sweepHover = nil
    RV.PlaceSweep(panel, handle.button, RV.StackY(panel, "grid"))
    RV.PaintGridHandle(panel, handle)
  end
  RV.GridOver(panel)
  local A = ns.Arrange
  if A and A.MoveCursor then A.MoveCursor(false) end
end

function RV.HandleDown(handle, mouse)
  if mouse ~= "LeftButton" then return end
  RV.GridPress(handle.panel, handle.button)
end

-- A right-click let go over a sweep hides it, or shows it again.
function RV.HandleUp(handle, mouse)
  if mouse ~= "RightButton" or not handle:IsMouseOver() then return end
  local panel, A = handle.panel, ns.Arrange
  if not panel._gridArranging or (A and A.Dragging and A.Dragging()) then return end
  RV.SweepToggle(panel, handle.button.gridId)
end

-- A sweep hidden or shown from the mode, with the switch's sound.
function RV.SweepToggle(panel, id)
  GameTooltip:Hide()
  local hidden = false
  local entries = panel._gridEntries or RV.GridEntries(panel)
  for i = 1, #entries do
    if entries[i].id == id then hidden = not entries[i].shown end
  end
  RV.GridToggle(panel, id)
  if type(SOUNDKIT) == "table" and type(PlaySound) == "function" then
    PlaySound(hidden and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
  end
  RV.Rehover(panel)
end

-- After a drop: whatever card is under the pointer now takes it, as if it
-- had just been pointed at -- its hover was held off while the hand was
-- full. None, and the pointer is the pointer again.
function RV.Rehover(panel)
  RV.GridOver(panel)
  local handles = panel._gridHandles
  if handles then
    for _, handle in pairs(handles) do
      if handle:IsShown() and handle:IsMouseOver() then
        RV.HandleEnter(handle)
        return
      end
    end
  end
  local cards = panel._stackCards
  if cards then
    for _, card in pairs(cards) do
      if card:IsShown() and card:IsMouseOver() then
        RV.StackCardEnter(card)
        return
      end
    end
  end
  local A = ns.Arrange
  if A and A.MoveCursor then A.MoveCursor(false) end
end

function RV.PaintGridHandles(panel)
  local arranging = panel._gridArranging and ShowCategoryButtons()
  for id, button in pairs(panel._gridById) do
    if arranging and button:IsShown() then
      local handle = RV.GridHandle(panel, button)
      local drag = panel._gridDrag
      if not (drag and drag.button == button) then handle:SetFrameLevel(button:GetFrameLevel() + 5) end
      RV.PaintGridHandle(panel, handle)
      handle:Show()
    elseif panel._gridHandles and panel._gridHandles[button] then
      panel._gridHandles[button]:Hide()
    end
  end
end

-- The arrange mode opening or closing over this tab's grid.
function RV.ArrangeGrid(panel, on)
  panel._gridArranging = on and true or nil
  panel._sweepHover, panel._stackHover, panel._gridOver = nil, nil, nil
  if on then
    local A = ns.Arrange
    if not panel._gridGhost and A and A.NewGhost then panel._gridGhost = A.NewGhost(panel.Grid) end
  else
    local drag = panel._gridDrag
    panel._gridDrag = nil
    if drag then drag.button:SetFrameLevel(drag.level) end
    if panel._gridGhost then panel._gridGhost:Hide() end
    RV.StackEnd(panel)
  end
  CT.RefreshCategoryButtons(panel)
end

-- The arrangement with one button's place or visibility changed: stored,
-- and the grid laid out from it.
function RV.StoreGrid(panel, entries)
  local UI = ns.MailboxUI
  if UI and type(UI.SetGridLayout) == "function" then UI.SetGridLayout(RV.KeepGone(entries)) end
  panel._gridEntries = entries
end

-- The arrangement to store for `entries` -- the grid's, which name only the
-- buttons it can draw now -- with every stored entry the grid does not draw
-- but must not forget put back after the entry it followed: an empty
-- group's, whose button comes back where it was, hidden or shown as it
-- was, when the group has someone in it again. Only a group's deletion
-- drops its entry (CharacterGroups, CG.Delete). `entries` itself, when
-- there is nothing to keep.
function RV.KeepGone(entries)
  local UI, groups = ns.MailboxUI, ns.CharacterGroups
  local keep = groups and groups.Exists
  local stored = UI and type(UI.GetGridLayout) == "function" and UI.GetGridLayout()
  if type(keep) ~= "function" or type(stored) ~= "table" then return entries end
  local drawn = RV._drawn or {}
  RV._drawn = drawn
  for id in pairs(drawn) do drawn[id] = nil end
  for i = 1, #entries do drawn[entries[i].id] = true end
  -- Each kept entry under the drawn one it followed (false: at the front).
  local after, prev = nil, false
  for i = 1, #stored do
    local entry = stored[i]
    if drawn[entry.id] then
      prev = entry.id
    elseif keep(entry.id) then
      after = after or {}
      local list = after[prev]
      if not list then
        list = {}
        after[prev] = list
      end
      list[#list + 1] = entry
    end
  end
  if not after then return entries end
  local out = {}
  local lead = after[false]
  if lead then
    for k = 1, #lead do out[#out + 1] = lead[k] end
  end
  for i = 1, #entries do
    out[#out + 1] = entries[i]
    local list = after[entries[i].id]
    if list then
      for k = 1, #list do out[#out + 1] = list[k] end
    end
  end
  return out
end

function RV.CopyEntries(entries)
  local out = {}
  for i = 1, #entries do out[i] = { id = entries[i].id, shown = entries[i].shown } end
  return out
end

function RV.GridToggle(panel, id)
  local entries = RV.CopyEntries(panel._gridEntries or RV.GridEntries(panel))
  for i = 1, #entries do
    if entries[i].id == id then entries[i].shown = not entries[i].shown end
  end
  RV.StoreGrid(panel, entries)
  CT.RefreshCategoryButtons(panel)
end

-- What is hidden under the list, for the inspector's overview: the totals
-- while their option hides them; the grid itself while the option hides it
-- (its own hidden buttons wait with it), else each hidden button, in the
-- grid's order. put(kind, key, name).
function RV.ListHidden(panel, put)
  if not RV.ShowTotals() then put("band", "band", L()["ARRANGE_BLOCK_TOTALS"]) end
  if not ShowCategoryButtons() then
    put("grid", "grid", L()["ARRANGE_BLOCK_GRID"])
    return
  end
  local entries = panel._gridEntries or RV.GridEntries(panel)
  for i = 1, #entries do
    local entry = entries[i]
    if not entry.shown then
      local button = panel._gridById[entry.id]
      put("button", entry.id, button and button.caption or entry.id)
    end
  end
end

function RV.ShowHidden(panel, kind, key)
  if kind == "grid" then
    RV.SetGridShown(panel, true)
  elseif kind == "band" then
    RV.SetTotalsShown(panel, true)
  elseif kind == "button" then
    RV.GridToggle(panel, key)
  end
end

-- A sweep's card in the inspector (Arrange.lua, section 9): where it stands
-- in the grid's order, whether it shows, what it collects, and a step
-- along the order either way.
function RV.SweepIndex(panel, id)
  local entries = panel._gridEntries or RV.GridEntries(panel)
  for i = 1, #entries do
    if entries[i].id == id then return i, entries end
  end
  return nil, entries
end

function RV.SweepShown(panel, id)
  local k, entries = RV.SweepIndex(panel, id)
  return k ~= nil and entries[k].shown and true or false
end

function RV.SweepText(panel, id)
  local button = panel._gridById[id]
  if button and button.tip then return button.tip end
  return L()[panel._gridSpecs[id] and "ARRANGE_BUTTON_GROUP_DESC" or "ARRANGE_BUTTON_DESC"]
end

function RV.CanMoveSweep(panel, id, step)
  local k, entries = RV.SweepIndex(panel, id)
  return k ~= nil and entries[k + step] ~= nil
end

function RV.MoveSweep(panel, id, step)
  local k, entries = RV.SweepIndex(panel, id)
  if not (k and entries[k + step]) then return end
  local moved = RV.CopyEntries(entries)
  moved[k], moved[k + step] = moved[k + step], moved[k]
  RV.StoreGrid(panel, moved)
  CT.RefreshCategoryButtons(panel)
end

-- A sweep taken by its card: a drag moves it (RV.GridStart, below), a
-- click selects it. The handlers are one table per panel, made on the
-- first press, and the button they act on is written into it: nothing is
-- made per press.
function RV.GridPress(panel, button)
  local A = ns.Arrange
  if not (A and A.Press) then return end
  local h = panel._gridPress
  if not h then
    h = {}
    function h.start(x0, y0) RV.GridStart(h.panel, h.button, x0, y0) end
    function h.move(x, y) RV.GridDrag(h.panel, x, y) end
    function h.drop() RV.GridDrop(h.panel) end
    function h.cancel()
      local drag = h.panel._gridDrag
      if drag and drag.before then RV.StoreGrid(h.panel, drag.before) end
      RV.GridDrop(h.panel)
    end
    function h.click() RV.SweepClick(h.panel, h.button.gridId) end
    panel._gridPress = h
  end
  h.panel, h.button, h.name = panel, button, button.caption
  A.Press(button, h)
end

function RV.GridStart(panel, button, x0, y0)
  if not panel._gridArranging then return end
  GameTooltip:Hide()
  panel._gridDrag = {
    button = button, level = button:GetFrameLevel(),
    dx = x0 - (button:GetLeft() or x0), dy = y0 - (button:GetTop() or y0),
    -- The arrangement as it was, for Escape to put back.
    before = RV.CopyEntries(panel._gridEntries or RV.GridEntries(panel)),
  }
  button:SetFrameLevel(panel.Grid:GetFrameLevel() + 30)
  -- The button in the hand is a card in the hand: ringed in the accent,
  -- as its cell is, and over everything it crosses.
  local handle = RV.GridHandle(panel, button)
  handle:SetFrameLevel(button:GetFrameLevel() + 5)
  local A = ns.Arrange
  if A and A.MoveCursor then A.MoveCursor(true) end
  LayoutGrid(panel)
end

-- A sweep's click selects it for its card in the inspector; a second click
-- lets it go.
function RV.SweepClick(panel, id)
  if not panel._gridArranging then return end
  local A = ns.Arrange
  if A and A.Select then A.Select("button", id) end
end

-- The button follows the cursor over the grid; the cell under its middle is
-- where it goes, and the others step along to make room -- in the stored
-- arrangement itself, so what is on screen is what is kept.
function RV.GridDrag(panel, x, y)
  local drag = panel._gridDrag
  if not drag then return end
  local grid, button = panel.Grid, drag.button
  local left, top = grid:GetLeft(), grid:GetTop()
  if not (left and top) then return end
  local M = Th().Metrics
  local width = grid:GetWidth() or 0
  local w, h = button:GetWidth() or 0, button:GetHeight() or 0
  local rows = max(RV.GridRows(panel), 1)
  local firstY = RV.StackY(panel, "grid")
  local lastY = firstY + (rows - 1) * (GRID_BUTTON_HEIGHT + M.gap)
  local bx = min(max(x - left - drag.dx, 0), max(width - w, 0))
  local by = min(max(top - y + drag.dy, firstY), lastY)
  button:ClearAllPoints()
  button:SetPoint("TOPLEFT", grid, "TOPLEFT", bx, -by)

  local columns = panel._gridColumns
  local cx = bx + w / 2
  local column = GRID_COLUMNS
  for c = 1, GRID_COLUMNS do
    local edge = columns[c]
    if edge and cx < edge.right + M.gap / 2 then
      column = c
      break
    end
  end
  local line = floor((by + h / 2 - firstY) / (GRID_BUTTON_HEIGHT + M.gap))
  line = min(max(line, 0), rows - 1)
  local entries = panel._gridEntries or {}
  local target = min(max(line * GRID_COLUMNS + column, 1), #entries)
  local k
  for i = 1, #entries do
    if panel._gridById[entries[i].id] == button then k = i break end
  end
  if not k or k == target then return end
  local moved = RV.CopyEntries(entries)
  table.insert(moved, target, table.remove(moved, k))
  RV.StoreGrid(panel, moved)
  LayoutGrid(panel)
end

function RV.GridDrop(panel)
  local drag = panel._gridDrag
  panel._gridDrag = nil
  if not drag then return end
  drag.button:SetFrameLevel(drag.level)
  if panel._gridGhost then panel._gridGhost:Hide() end
  panel._sweepHover = nil
  LayoutGrid(panel)
  RV.Rehover(panel)
end

-------------------------------------------------------------
-- View mode
-------------------------------------------------------------

function SetViewMode(panel, id)
  if panel.viewMode == id then return end
  -- Timed on the visit's record (Postbox.lua, 5b): History's rows are first
  -- built here.
  local perf = ns.Perf
  local perfAt = perf and perf.visit and perf.Mark()
  local crossed = (panel.viewMode == VIEW_HISTORY) ~= (id == VIEW_HISTORY)
  panel.viewMode = id
  -- A selection was made over one view's rows; the next view lists others.
  ClearSelection(panel)
  -- The stuck filter is about the inbox.
  if id ~= VIEW_COLLECT then panel._stuckOnly = false end
  -- The search finds mail on the inbox and entries on History: into History
  -- or out of it, what was typed was asked of the other list.
  if crossed then AV.ResetSearch(panel) end
  -- History left: its filters go, so neither half hides anything at the
  -- next look (RV.ForgetShows).
  if crossed and id ~= VIEW_HISTORY then
    RV.ForgetShows(panel, "history")
    -- And what History's search held (HV.ForgetSearch).
    RV.ForgetHistorySearch(panel)
  end

  RV.ApplyFooter(panel)

  panel.MailListScroll:SetVerticalScroll(0)
  PaintViewToggle(panel)
  CT.RefreshMailList(panel)
  if perfAt then perf.Done(id == VIEW_HISTORY and "history" or "view", perfAt) end
  -- Out of History: mail that arrived meanwhile is asked for.
  if crossed and id ~= VIEW_HISTORY then CT.ArrivalBack() end
end

-- The top row -- the view switch, the other box's name, the hint, the
-- character picker and the search -- steps aside while the arrange mode's
-- column header stands in its place, and comes back as the tab's own
-- layout has it: the view switch and the search are always there, and the
-- rest is laid out again from where things stand (AV.Paint), so nothing the
-- mode did is left on it. Hidden, not moved: the list under it stays where
-- it is. LayoutViewToggle hides it again whenever it lays the row out
-- while the header stands there.
function RV.HideTopRow(panel)
  panel._topHidden = true
  local toggle = panel.ViewToggle
  if toggle then
    toggle:Hide()
    if toggle.alt then toggle.alt:Hide() end
  end
  if panel.Hint then panel.Hint:Hide() end
  if panel.Picker then panel.Picker:Hide() end
  -- The keyboard never stays with a box nobody can see.
  if panel.SearchBox and panel.SearchBox.ClearFocus then panel.SearchBox:ClearFocus() end
  if panel.SearchWrap then panel.SearchWrap:Hide() end
  if panel.Sort then panel.Sort:Hide() end
  -- And the chips (empty here: CT.ArrangeHost lets the filters go first).
  if panel.SFStrip then panel.SFStrip:Hide() end
end

function RV.ShowTopRow(panel)
  if not panel._topHidden then return end
  panel._topHidden = nil
  if panel.ViewToggle then panel.ViewToggle:Show() end
  if panel.SearchWrap then panel.SearchWrap:Show() end
  if panel.SFStrip then panel.SFStrip:SetShown(panel._stripOn == true) end
  AV.Paint(panel)
end

-- Test mail (MailboxUI.SetTestMail, from the options or the arrange mode's
-- overview): a new sample set in the list's place, from its top; switched
-- off, the list as it was, at the place it was scrolled to when the list is
-- still the one it was (the same view, the same box), carried across a
-- change of row size as CT.ApplyRowLayout carries it. `quiet`: the window is
-- going (the preview window closing, the mailbox shutting), and nothing is
-- drawn again for it; its next show draws it.
--
-- A sample row stands on an index that may be a real mail's, so going on
-- lets go of everything that could still act on the inbox from before --
-- the selection, the reading view, the fan, a question still asked -- and
-- holds the mail service (Mail.Hold) for as long as samples are listed.
-- The rows themselves are bound to no mail (BindRow), and the tab's
-- sweeps and deletes refuse while `_preview` stands.
function CT.SetSamples(panel, on, quiet)
  on = on and true or false
  if not panel or (panel._preview == true) == on then return end
  local scroll = panel.MailListScroll
  local keep = panel._previewKeep or {}
  panel._previewKeep = keep
  local M = Mail()
  if M.Hold then M.Hold(on) end
  -- The one bag over the samples is Test mail's own, begun as the list and
  -- let go with it; the inbox's choice of the bag is never touched by it
  -- (Core/BagView.lua, BV.Samples).
  if ns.BagView then ns.BagView.Samples(panel, on) end
  if on then
    ClearSelection(panel)
    HideDetail(panel)
    RV.FanClose(true)
    RV.HideQuestions()
    keep.offset, keep.stride = scroll:GetVerticalScroll() or 0, panel._rowStride or 0
    keep.view, keep.alt = panel.viewMode, panel._alt
    RV.PreviewBuild()
    panel._preview = true
    panel._pvFolded = nil
    scroll:SetVerticalScroll(0)
    if not quiet then CT.RefreshMailList(panel) end
    return
  end
  panel._preview = nil
  panel._pvList, panel._pvDone, panel._pvTail = nil, nil, nil
  -- The inbox's own counts again (CT.InboxCounts).
  counts.pv = nil
  -- A fan out over a sample goes with the samples.
  RV.FanClose(true)
  CT.PreviewRelease()
  if quiet then
    panel._dirty = true
    return
  end
  CT.RefreshMailList(panel)
  local stride = panel._rowStride or 0
  local offset = 0
  if keep.view == panel.viewMode and keep.alt == panel._alt and stride > 0 and (keep.stride or 0) > 0 then
    offset = (keep.stride == stride) and keep.offset or keep.offset / keep.stride * stride
  end
  local listed = #panel._filtered + (panel._remExtra or 0)
  if AV.Active(panel) then
    listed = #(panel._avRows or {})
  elseif panel.viewMode == VIEW_HISTORY then
    listed = #panel._history
  end
  local maxScroll = max(0, RV.ContentHeight(panel, listed, stride) - (scroll:GetHeight() or 0))
  scroll:SetVerticalScroll(min(offset, maxScroll))
  if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
  if panel:IsShown() then UpdateVisibleRows(panel) end
end

-- The arrange mode over this tab (Core/Arrange.lua): its column header
-- stands in the top row's place, over the list's lanes, and the list does
-- not move; the blocks under the list become cards, and the category grid
-- takes its drags and clicks instead of collecting. The top row comes back
-- as it was when the mode ends. Built once per panel.
function CT.ArrangeHost(panel)
  if not (panel and panel.MailListArea) then return nil end
  if panel._arrangeHost then return panel._arrangeHost end
  local host = { owner = panel }
  -- The header's left edge is the rows' own (the list's inset inside its
  -- container), so a lane's x is a heading's; its right edge is theirs
  -- while nothing scrolls, the same inset in from the container's edge,
  -- whether the list scrolls now or not; its top is the top row's.
  function host.PlaceStrip(strip)
    local M = Th().Metrics
    strip:SetPoint("TOPLEFT", panel.ViewToggle, "TOPLEFT", M.tightGap, 0)
    strip:SetPoint("RIGHT", panel.MailListArea, "RIGHT", -M.tightGap, 0)
  end
  -- Before the mode takes the list: the search is cleared, as its clear
  -- button clears it, so the rows the header arranges are the whole list
  -- (and a search of every box ends with its query); and the selection is
  -- let go, since a click on a row now takes a column, not a mail, and a
  -- collect button under the mode is a card. The filters go as the search
  -- does (RV.ForgetShows; never saved, so nothing is lost), and their chips
  -- with them, before the mode reads where the list stands. None of it
  -- comes back when the mode ends. The saved order stays: it hides no mail.
  function host.Prepare()
    ClearSelection(panel)
    RV.ForgetShows(panel)
    local box = panel.SearchBox
    if box then
      if box:GetText() ~= "" then box:SetText("") end
      if box.ClearFocus then box:ClearFocus() end
    end
    -- The list drawn whole once more where the search's own refresh did
    -- not, so the chips' row is put away (RV.PaintStrip) and the list hangs
    -- from the top row again.
    if panel._stripOn then CT.RefreshMailList(panel) end
  end
  function host.OnEnter()
    -- The reading view is over the list the header describes.
    HideDetail(panel)
    RV.FanClose(true)
    RV.HideTopRow(panel)
    if RV.ArrangeGrid then RV.ArrangeGrid(panel, true) end
    -- The arrange mode arranges the list's rows: the bag stands aside for
    -- it, and is back as it leaves (Core/BagView.lua).
    if ns.BagView then ns.BagView.Yield(panel, true) end
  end
  function host.OnLeave()
    RV.ShowTopRow(panel)
    if RV.ArrangeGrid then RV.ArrangeGrid(panel, false) end
    if ns.BagView then ns.BagView.Yield(panel, false) end
  end
  -- What the header and the rows' marks read, for the list on screen: its
  -- placement table (whose lanes RV.Place publishes), its row pool, its
  -- scroll frame and the frame its rows stand in, and whether its rows are
  -- the two-line ones, which have no lanes.
  function host.Spec()
    if AV.Active(panel) then
      local Memory = ns.MailMemory
      return Memory and Memory.PlaceSpec and Memory.PlaceSpec(panel.MailListChild) or nil
    end
    if panel.viewMode == VIEW_HISTORY then return panel._histSpec end
    return panel._rowSpec
  end
  function host.Pool()
    if AV.Active(panel) then return panel._avPool end
    if panel.viewMode == VIEW_HISTORY then return panel._hrows end
    return panel._rows
  end
  function host.Scroll() return panel.MailListScroll end
  function host.List() return panel.MailListChild end
  -- Whether the list is the tab's own mail rows, whose icon's hover the
  -- Icon card chooses (the fan); not History, not another character's box.
  function host.AttachHover()
    return not AV.Active(panel) and panel.viewMode ~= VIEW_HISTORY
  end
  function host.TwoLine()
    return not AV.Active(panel) and panel.viewMode ~= VIEW_HISTORY and not RowMetrics()
  end
  -- Test mail, from the overview (Arrange.lua): the one switch the options
  -- have too (MailboxUI.SetTestMail), which lists the samples here
  -- (CT.SetSamples). Answers false where it was refused (a collect under
  -- way), and the overview's switch then stays as it was.
  function host.Preview(on)
    local UI = ns.MailboxUI
    if UI and UI.SetTestMail then return UI.SetTestMail(on) end
    CT.SetSamples(panel, on)
    return true
  end
  -- Whether Test mail is on as the mode opens: it stays on into the mode.
  function host.PreviewOn() return panel._preview == true end
  -- The preview window, away from a mailbox (MailboxUI, 5c): the samples are
  -- the list for the whole mode, and stay when it ends, the window with
  -- them, as Test mail's.
  function host.PreviewLocked()
    local UI = ns.MailboxUI
    return UI and UI.IsPreview and UI.IsPreview() or false
  end
  function host.Left()
    local UI = ns.MailboxUI
    if UI and UI.PreviewModeEnded then UI.PreviewModeEnded() end
  end
  -- Which arrangement the list on screen follows: History's own while
  -- History shows, the mail rows' otherwise (another character's box
  -- included). The mode arranges that one, and while this character's box
  -- shows and History is kept, the inspector offers the other: the list is
  -- switched under the mode, which follows it.
  function host.History() return panel.viewMode == VIEW_HISTORY and not AV.Active(panel) end
  function host.CanSwitch() return not AV.Active(panel) and RV.HistoryOn() end
  function host.ShowHistory(on)
    if host.History() == (on and true or false) then return end
    SetViewMode(panel, on and VIEW_HISTORY or VIEW_COLLECT)
  end
  -- The inspector docks beside the Postbox window, level with this tab's
  -- top row -- the header, while it stands there -- and answers for the
  -- blocks under the list (Arrange.lua, section 9).
  function host.Dock()
    local UI = ns.MailboxUI
    return UI and UI._frame or panel
  end
  function host.DockTop() return host.strip or panel.ViewToggle end
  function host.ListHidden(put) RV.ListHidden(panel, put) end
  function host.ShowHidden(kind, key) RV.ShowHidden(panel, kind, key) end
  function host.BlockPresent(id) return panel._stack ~= nil and panel._stack.y[id] ~= nil end
  function host.BlockName(id) return RV.BlockName(panel, id) end
  function host.BlockText(id)
    if id == "all" then return L()[RV.SlotTextKey(panel)] end
    return L()[RV.BLOCK_TEXT[id] or "ARRANGE_BLOCK_ALL_DESC"]
  end
  -- The card's own choices (Arrange's FillBlock): what All mail's button
  -- shows at its right end, while the slot is All mail.
  function host.BlockToggles(id)
    if id == "all" and RV.SlotTextKey(panel) == "ARRANGE_BLOCK_ALL_DESC" then return "all" end
    return nil
  end
  function host.BlockNote(id)
    if id == "grid" then return L()["ARRANGE_GRID_FOLD_NOTE"] end
    if id == "band" then return L()["ARRANGE_TOTALS_FOLD_NOTE"] end
    return nil
  end
  function host.BlockShown(id)
    if id == "grid" then return ShowCategoryButtons() end
    if id == "band" then return RV.ShowTotals() end
    return nil
  end
  function host.SetBlockShown(id, on)
    if id == "grid" then
      RV.SetGridShown(panel, on)
    elseif id == "band" then
      RV.SetTotalsShown(panel, on)
    end
  end
  function host.CanMoveBlock(id, step) return RV.CanMoveBlock(panel, id, step) end
  function host.MoveBlock(id, step) RV.MoveBlock(panel, id, step) end
  function host.StackOrder() return RV.StackOrder() end
  function host.PaintBlocks()
    RV.PaintStackCards(panel)
    if panel._gridArranging then RV.PaintGridHandles(panel) end
  end
  -- And for the category buttons, each by its grid id.
  function host.ButtonPresent(id) return panel._gridArranging ~= nil and panel._gridPlaced[id] == true end
  function host.ButtonName(id)
    local button = panel._gridById[id]
    return button and button.caption or tostring(id)
  end
  function host.ButtonText(id) return RV.SweepText(panel, id) end
  function host.ButtonShown(id) return RV.SweepShown(panel, id) end
  function host.SetButtonShown(id, on)
    if RV.SweepShown(panel, id) ~= (on and true or false) then RV.GridToggle(panel, id) end
  end
  function host.CanMoveButton(id, step) return RV.CanMoveSweep(panel, id, step) end
  function host.MoveButton(id, step) RV.MoveSweep(panel, id, step) end
  -- The block a button stands in, for the link up from its card; and the
  -- grid's own way to the character groups, whose buttons stand in it.
  function host.ButtonBlock() return "grid" end
  function host.BlockLink(id) return id == "grid" and L()["ARRANGE_GROUPS_OPEN"] or nil end
  function host.FollowBlockLink(id)
    local groups = ns.CharacterGroups
    if id ~= "grid" or not (groups and type(groups.OpenEditor) == "function") then return end
    -- Beside the inspector, on its side away from the window.
    local A = ns.Arrange
    local insp = A and A._insp
    local UI = ns.MailboxUI
    local anchor = (insp and insp:IsShown()) and insp or (UI and UI._frame)
    local ok, err = pcall(groups.OpenEditor, nil, anchor, insp and insp:IsShown() and insp.side or nil)
    if not ok and ns.NoteError then ns.NoteError(err) end
    if not ok and type(geterrorhandler) == "function" then geterrorhandler()(err) end
  end
  panel._arrangeHost = host
  return host
end

-- The rows on screen bound again where they are -- the arrange mode's pointer
-- moved -- without the walk a refresh makes.
function CT.RebindRows(panel)
  -- Bound in full (RV.SKIP), and so is the next pass if this one is not made.
  RV.SKIP.gen = RV.SKIP.gen + 1
  if RV.SKIP.why then RV.Why("rebind") end
  if panel and panel.MailListChild and panel:IsShown() then UpdateVisibleRows(panel) end
end

-------------------------------------------------------------
-- Build
-------------------------------------------------------------

-- The bar over the read mail: its fill and outline, the fold sign, the
-- icon, the words and the number, and Delete all at its right.
-- Built three times: the one in the list and the copy at the list's foot
-- (Hairline's and Full row's), and the island (`foot`: the Island look's
-- one copy, its room's texture its shadow, its fold sign, words and Delete
-- all held in its shape, Core/DividerNotch.lua). Every texture is given its
-- colour in the call that makes it, so nothing can stand white for a frame
-- whichever pass shows it first. The caller sets the click.
function RV.BuildBar(panel, parent, foot)
  local T = Th()
  local B = RV.BAR
  local f = CreateFrame("Button", nil, parent)
  f:RegisterForClicks("LeftButtonUp")
  f.__panel = panel
  f.__wOf = parent
  -- What the shape holds is made in it (the island), else on the bar.
  local host = f
  local DN = foot and ns.DividerNotch
  if DN then host = DN.Build(f) end
  -- The fill: untagged and plain, so no host skin repaints it or fades it
  -- with the window's opacity (under EllesmereUI the rows once read through
  -- a ground it faded).
  local r, g, b = RV.BarRGB(panel)
  f.__r, f.__g, f.__b = r, g, b
  f.Fill = f:CreateTexture(nil, "BACKGROUND", nil, -8)
  f.Fill:SetColorTexture(r, g, b, B.groundA)
  f.Fill:SetPoint("TOPLEFT", f, "TOP", 0, 0)
  f.Fill:SetPoint("BOTTOMRIGHT", f, "BOTTOM", 0, 0)
  -- The outline, on the fill's edges: the notch's edge, the bar's top and
  -- bottom hairlines as it opens.
  local fill = f.Fill
  local edges = {}
  for i = 1, 4 do
    local t = f:CreateTexture(nil, "BORDER")
    T.FillChrome(t, B.edgeA)
    edges[i] = t
  end
  edges[1]:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, 0)
  edges[1]:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
  edges[1]:SetHeight(1)
  edges[2]:SetPoint("BOTTOMLEFT", fill, "BOTTOMLEFT", 0, 0)
  edges[2]:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
  edges[2]:SetHeight(1)
  edges[3]:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, -1)
  edges[3]:SetPoint("BOTTOMLEFT", fill, "BOTTOMLEFT", 0, 1)
  edges[3]:SetWidth(1)
  edges[4]:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, -1)
  edges[4]:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 1)
  edges[4]:SetWidth(1)
  f.Edges = edges
  -- The fold sign: a click here folds the read mail away or brings it back.
  f.Sign = host:CreateTexture(nil, "ARTWORK")
  f.Sign:SetTexture(RV.SIGN_FILE)
  T.SetColor(f.Sign, "textDisabled")
  f.Sign:SetAlpha(0)
  f.Label = T.CreateText(host, "secondary")
  f.Label:SetWordWrap(false)
  f.Count = T.CreateText(host, "secondary")
  f.Count:SetWordWrap(false)
  T.SetColor(f.Count, "textDisabled")
  -- Bar icon's mark, in the words' ink from the moment it exists: the
  -- check mark's glyph until another is chosen (RV.BarIcon).
  f.Mark = T.Glyph(host, "check", B.check, "ARTWORK")
  if f.Mark then
    f.__glyph = "check"
  else
    f.Mark = host:CreateTexture(nil, "ARTWORK")
  end
  T.SetColor(f.Mark, "textSecondary")
  f.Mark:Hide()
  -- Hairline's and Full row's own parts (RV.LineType), hidden until one of
  -- them is chosen: the fold sign, a "+" or a "-" of two strokes on whole
  -- pixels (RV.SignPlace), and the rule from the words to Delete all.
  f.SignH = f:CreateTexture(nil, "ARTWORK")
  f.SignV = f:CreateTexture(nil, "ARTWORK")
  for i = 1, 2 do
    local t = (i == 1) and f.SignH or f.SignV
    t:SetTexture(WHITE)
    T.SetColor(t, "textSecondary")
    if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(true) end
    if t.SetTexelSnappingBias then t:SetTexelSnappingBias(0) end
    t:Hide()
  end
  f.Rule = f:CreateTexture(nil, "ARTWORK")
  f.Rule:SetTexture(WHITE)
  f.Rule:SetHeight(1)
  T.SetColor(f.Rule, "textSecondary")
  f.Rule:Hide()
  f.__deleteInk = "textDisabled"
  -- "Delete all", not the one-mail "Delete": this button takes every read
  -- mail with nothing left, and the word has to say so before the click.
  f.Delete = CreateFrame("Button", nil, host)
  f.Delete.Text = T.CreateText(f.Delete, "secondary")
  f.Delete.Text:SetPoint("RIGHT")
  T.SetColor(f.Delete.Text, "textDisabled")
  f.Delete:SetAlpha(0)
  f.Delete:EnableMouse(false)
  f.__live = false
  -- Nothing is deleted from the list while its columns are being arranged.
  f.Delete:SetScript("OnClick", ns.Guard(function()
    if not RV.Arranging(panel) then DeleteAllDone(panel) end
  end))
  f.Delete:SetScript("OnEnter", function(self)
    self.__hot = true
    Th().SetColor(self.Text, "negative")
    local T2 = Th()
    T2.TipBegin(self)
    T2.TipTitle(L()["BTN_DELETE_ALL"])
    T2.TipLine(RawKey("HINT_DELETE_READ"))
    GameTooltip:Show()
  end)
  f.Delete:SetScript("OnLeave", function(self)
    self.__hot = nil
    Th().SetColor(self.Text, f.__deleteInk or "textDisabled")
    GameTooltip:Hide()
  end)
  -- The words an icon stands for, or words cut short, in a tooltip
  -- (RV.WordsTip); nothing otherwise.
  f:SetScript("OnEnter", RV.WordsTip)
  f:SetScript("OnLeave", RV.WordsTipOff)
  -- The island's shape under what it holds, its shadow over the rows at the
  -- list's foot, and its pointer.
  if DN then DN.Skin(f) end
  f:Hide()
  return f
end
CT.BuildBar = RV.BuildBar

-------------------------------------------------------------
-- The fan (Options, Mail tab: Attachments on hover, Fan out)
--
-- Where the player chose it, resting the pointer on the item icon of a mail
-- holding two items or more (RV.FanHover, from the icon's own hover) opens,
-- after Fan.DWELL, a plate beside the icon on the same row: the gold first,
-- as the reading view has it, then one tile per item with its count. It is
-- a tooltip the player can use -- its own ground at any window opacity
-- (Theme's popup floor), over the rows and under the reading view -- and a
-- click on a tile takes that item through the reading view's own path:
-- ConfirmCOD first, RV.ArmPaidTake across the C.O.D. its take pays, and
-- MailService's TakeAttachment, which fetches the body first where the
-- mail was never opened (opts.fetch). Shift- and Ctrl-click do what they
-- do on Blizzard's own mail tiles (HandleModifiedItemClick); right-click
-- does nothing; the gold tile takes the gold. A tile the server refused,
-- or every item's while the bags are full, is dimmed with the warning
-- triangle, says why, and takes no click.
--
-- Placed by rule: past the icon's far edge, or before its near edge when
-- the icon stands in the list's far half (the row's end); a second line
-- past Fan.PER_LINE tiles, or where the room runs out; across, clamped
-- inside the list; up and down, its first line of tiles always on the row,
-- the C.O.D. line over it and further lines under it reaching past the
-- list's edges where they must, the plate kept whole on the screen. It
-- closes on leaving the icon and the plate (Fan.GRACE for the
-- step between them), a press anywhere else (GLOBAL_MOUSE_DOWN, registered
-- only while it is open), any scroll, a row pass that binds its row to
-- other mail (RV.FanCheck), a run, the reading view, the arrange mode and
-- the tab hiding. It never opens during a run, while arranging, with the
-- reading view up, over Preview mail's samples, on a row half scrolled out
-- or for a mail with one item (that keeps the item's own tooltip). After a
-- take it follows its row in place, and closes once the mail holds nothing.
--
-- Mail Memory's rows open it too, in Mail Memory's window and over another
-- character's box on this tab, from what a snapshot says a mail held: the
-- row carries the source its tiles come from (`fanSource`, MM.FanSource).
-- Read-only -- a record, often of another character's box, holds nothing
-- to take: a plain click does nothing, Shift- and Ctrl-click link and try
-- on, and each tile says where it can be taken. Each list keeps its own
-- plate and tiles (Fan.Use), the fan standing in the list it opens over.
--
-- Nothing runs while it is shut. The plate and its tiles are made the first
-- time one opens and reused after; the dwell and the grace are single
-- C_Timer.After calls on shared functions, told apart by counters rather
-- than closures (timers of one length fire in the order they were set), so
-- a rest, an open and a close allocate nothing once the texts are known.
-- Motion: the plate grows out of the icon's edge with its
-- tiles as one piece -- from the room of the first tile, beside the icon,
-- the ground widens and deepens to its place while every tile spreads from
-- that first place to its own, each always inside the ground, so nothing is
-- scaled and no icon or number blurs -- and a close draws it all back into
-- that first place, quicker, fading as it goes. One OnUpdate on the plate
-- for the length of a move, taken off as it lands or the fan is put away.
-------------------------------------------------------------
do
  local Fan = {
    DWELL = 0.25, GRACE = 0.1, QUICK = 0.5,
    -- The plate stands GAP past the icon; PAD inside its edge, tiles TILE
    -- (TILE_LARGE on Larger mail rows) square and TILE_GAP apart.
    GAP = 3, PAD = 3, TILE = 28, TILE_LARGE = 32, TILE_GAP = 2, PER_LINE = 12,
    -- A line of tiles is kept on a short row's room only while it holds at
    -- least this many, or all of them; past that it takes the list's width.
    MIN_LINE = 4,
    -- The motion's open and close in seconds, the ground whole by this
    -- share of the open, the C.O.D. line coming up over the last half.
    GROW = 0.15, SHRINK = 0.09, SOLID = 0.4,
    moving = false, mT = 0, mDir = 1, mP = 0, mP0 = 1,
    COIN = "Interface\\Icons\\INV_Misc_Coin_02",
    tiles = {}, n = 0,
    -- Refusals met from this fan, by item link, for the mail `fp` names.
    refused = {},
    armN = 0, fireN = 0, graceN = 0, graceFireN = 0, graceOn = false,
    open = false, closedAt = -1,
    -- The gold tile's count and the C.O.D. line, one text per amount.
    golds = {}, cods = {}, textsN = 0, TEXTS_MAX = 64,
  }
  RV.Fan = Fan
  RV.fanOpen = false

  -- Whether the player chose the fan (MailboxUI.GetAttachHover).
  function Fan.Wanted()
    local UI = ns.MailboxUI
    return UI ~= nil and type(UI.GetAttachHover) == "function" and UI.GetAttachHover() == "fan"
  end

  -- row -> whether a fan may stand over it at all: a live mail of the inbox,
  -- no run, no arranging, no reading view, no sample mail. A row of
  -- remembered mail carries the source its tiles come from (`fanSource`,
  -- Mail Memory's rows: MM.FanSource), which answers for itself.
  function Fan.Allowed(row)
    local src = row.fanSource
    if src then return src.Allowed(row) end
    local panel = row.panel
    if not panel or panel._preview or Run.active then return false end
    if RV.Arranging(panel) then return false end
    -- Nor while the marks show, held or kept on: the icon's click is its
    -- row's mark's then (RV.Marks.Click).
    if RV.Marks.goal == 1 then return false end
    local detail = panel.Detail
    if detail and detail:IsShown() then return false end
    return true
  end

  -- row -> the list it stands in: the fan opens there, and within it.
  function Fan.ScrollOf(row)
    local src = row.fanSource
    if src then return src.Scroll(row) end
    return row.panel.MailListScroll
  end

  -- row -> what tells the mail it shows from another: the inbox mail's
  -- fingerprint, or the remembered mail itself.
  function Fan.Identity(row)
    if row.fanSource then return row.mail end
    return row.fingerprint
  end

  -- row -> whether one may open over it now: allowed, a mail of two items
  -- or more, and its icon wholly inside the visible list.
  function Fan.MayOpen(row)
    if (row.iconItems or 0) < 2 or not Fan.Allowed(row) or not row:IsVisible() then return false end
    if not row.fanSource and not LiveIndex(row) then return false end
    local scroll = Fan.ScrollOf(row)
    if not scroll then return false end
    local top, bottom = row.Icon:GetTop(), row.Icon:GetBottom()
    local sTop, sBottom = scroll:GetTop(), scroll:GetBottom()
    if not (top and bottom and sTop and sBottom) then return false end
    return top <= sTop + 0.5 and bottom >= sBottom - 0.5
  end

  -- cod, amount -> the C.O.D. line ("C.O.D.: 45g", in the warning tone) or
  -- the gold tile's count ("250g"), each made once per amount and kept,
  -- bounded as RV.counts is.
  function Fan.MoneyText(cod, amount)
    local memo = cod and Fan.cods or Fan.golds
    local text = memo[amount]
    if text then return text end
    if Fan.textsN >= Fan.TEXTS_MAX then
      for key in pairs(Fan.golds) do Fan.golds[key] = nil end
      for key in pairs(Fan.cods) do Fan.cods[key] = nil end
      Fan.textsN = 0
    end
    if cod then
      text = MoneyText(true, 0, amount, nil, false) or ""
    else
      text = ns.Core.Formatting.FormatMoneyCompact(amount, true)
    end
    memo[amount] = text
    Fan.textsN = Fan.textsN + 1
    return text
  end

  -- scroll, panel -> the plate for the list `scroll` scrolls, in the frame
  -- that holds it; `panel` is the Mail tab's, for its list (nil elsewhere).
  function Fan.Build(scroll, panel)
    local T = Th()
    local plate = CreateFrame("Frame", nil, scroll:GetParent(), "BackdropTemplate")
    -- Over the rows, their quality marks and the bar's notch
    -- (MailListChild + 8), under the reading view (the panel's + 20). Set
    -- before the card is painted: the popup floor's holder takes its level
    -- from it.
    plate:SetFrameLevel(scroll:GetScrollChild():GetFrameLevel() + 10)
    plate:EnableMouse(true)
    plate:Hide()
    plate.__pbPopupAlways = true
    T.ApplyCard(plate)
    plate._panel = panel
    plate.Cod = T.CreateText(plate, "secondary")
    plate.Cod:SetJustifyH("LEFT")
    plate.Cod:SetWordWrap(false)
    plate.Cod:SetPoint("TOPLEFT", plate, "TOPLEFT", Fan.PAD + 1, -Fan.PAD)
    plate.Cod:Hide()
    plate:SetScript("OnEnter", Fan.Hold)
    plate:SetScript("OnLeave", Fan.Leaving)
    plate:SetScript("OnEvent", Fan.MouseDown)
    if ns.Skin and ns.Skin.Refresh then pcall(ns.Skin.Refresh, plate) end
    return plate
  end

  -- scroll, panel -> the plate and tiles of that list in use (Fan.plate,
  -- Fan.tiles), made the first time a fan opens there: a fan stands in the
  -- list it opens over, and each list keeps its own -- the Mail tab's, and
  -- Mail Memory's window. Called only while no fan is open; the last one
  -- used is put away if it is another.
  Fan.sets = {}
  function Fan.Use(scroll, panel)
    local set = Fan.sets[scroll]
    if not set then
      set = { plate = Fan.Build(scroll, panel), tiles = {} }
      Fan.sets[scroll] = set
    end
    -- The Mail tab's list is also where another character's remembered box
    -- is shown, whose rows name no panel: the plate keeps the tab's.
    if panel then set.plate._panel = panel end
    local last = Fan.plate
    if last and last ~= set.plate then
      Fan.Halt()
      if last:IsShown() then
        last:Hide()
      end
    end
    Fan.plate, Fan.tiles, Fan.scroll = set.plate, set.tiles, scroll
  end

  -- The i-th tile, made on first use: the reading view's slot, with the
  -- quality mark at its top-left and the warning triangle at its top-right.
  function Fan.Tile(i)
    local tile = Fan.tiles[i]
    if tile then return tile end
    local T = Th()
    tile = CreateFrame("Button", nil, Fan.plate, "BackdropTemplate")
    tile:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local art = tile:CreateTexture(nil, "BACKGROUND")
    art:SetAllPoints()
    art:SetTexture(EMPTY_SLOT_ART)
    art:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    tile.Icon = tile:CreateTexture(nil, "ARTWORK")
    tile.Icon:SetAllPoints()
    tile.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- The quality mark and the count over it, by the icons' rules
    -- (RV.PlaceMark, RV.IconRule.EnsureCount, from Fan.Place at the tile's
    -- size), on a frame over the tile: a level above every tile, as the
    -- mark overhangs its tile's corner.
    local over = CreateFrame("Frame", nil, tile)
    over:SetAllPoints(tile)
    tile.Mark, tile.MarkShadow = RV.NewMark(over)
    tile.Count = RV.IconRule.NewCount(over)
    tile.Count:Show()
    local warning = ProbeAtlas(T.AtlasSets.warning)
    if warning then
      tile.Warn = tile:CreateTexture(nil, "OVERLAY", nil, 2)
      tile.Warn:SetAtlas(warning, false)
      tile.Warn:SetSize(ROW_WARNING + 1, ROW_WARNING + 1)
    else
      tile.Warn = T.CreateText(tile, "value")
      tile.Warn:SetText(WARNING_GLYPH)
    end
    tile.Warn:SetPoint("TOPRIGHT", tile, "TOPRIGHT", -1, -1)
    T.SetColor(tile.Warn, "warning")
    tile.Warn:Hide()
    local highlight = tile:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    highlight:SetBlendMode("ADD")
    T.ApplySlot(tile)
    tile:SetScript("OnEnter", Fan.TileEnter)
    tile:SetScript("OnLeave", Fan.TileLeave)
    tile:SetScript("OnClick", ns.Guard(Fan.TileClick))
    Fan.tiles[i] = tile
    return tile
  end

  -- tile, texture, count text, mark, why[, quality] -> the tile as it
  -- should read; whether anything about it changed. Only what changed is
  -- set. The item's quality border (Theme.SlotQuality, dimmed with the
  -- tile) keeps its own record of what it painted and moves nothing.
  function Fan.Paint(tile, texture, text, mark, why, quality)
    local atlas = RV.AtlasOf(mark)
    local dim = why ~= nil
    Th().SlotQuality(tile, quality, dim and 1 or 0)
    if tile.pbTex == texture and tile.pbText == text and tile.pbAtlas == atlas and tile.pbDim == dim then
      return false
    end
    tile.pbTex, tile.pbText, tile.pbAtlas, tile.pbDim = texture, text, atlas, dim
    tile.Icon:SetTexture(texture)
    tile.Count:SetText(text)
    RV.ShowMark(tile.Mark, tile.MarkShadow, atlas)
    -- Dimmed in colour and alpha together, so it reads at any opacity.
    tile.Icon:SetDesaturated(dim)
    tile.Icon:SetVertexColor(dim and 0.6 or 1, dim and 0.6 or 1, dim and 0.6 or 1)
    tile.Icon:SetAlpha(dim and 0.6 or 1)
    tile.Warn:SetShown(dim)
    return true
  end

  -- index[, row] -> the tiles for the mail as it is now, gold first; how
  -- many, and whether anything differs from what they showed. With a source
  -- open (Fan.src), the remembered mail `row` shows, as the source tells it
  -- -- a tile's `slot` is then the item's place in the mail's list -- with
  -- nothing refused and nothing held back by full bags: nothing is taken.
  function Fan.Fill(index, row)
    local plate = Fan.plate
    local src = Fan.src
    local money, cod, items
    if src then
      money, cod, items = src.Totals(row)
    else
      local _, _, _, _, m, c = GetInboxHeaderInfo(index)
      money, cod = tonumber(m) or 0, tonumber(c) or 0
    end
    local n, changed = 0, false
    if money > 0 then
      n = 1
      local tile = Fan.Tile(1)
      if not tile.gold then changed = true end
      tile.gold, tile.slot, tile.why = true, nil, nil
      if Fan.Paint(tile, Fan.COIN, Fan.MoneyText(false, money), nil, nil) then changed = true end
    end
    local marks = RV.MarkOnIcon()
    if src then
      for k = 1, items do
        local texture, count, mark, quality = src.Item(row, k)
        if texture then
          n = n + 1
          local tile = Fan.Tile(n)
          if tile.gold or tile.slot ~= k then changed = true end
          tile.gold, tile.slot, tile.why = false, k, nil
          if Fan.Paint(tile, texture, RV.CountText(count) or "", marks and mark or nil, nil, quality) then changed = true end
        end
      end
    else
      local bags = Mail().BagsFull()
      for slot = 1, Mail().MAX_ATTACHMENTS do
        local _, _, texture, count, quality = GetInboxItem(index, slot)
        if texture then
          n = n + 1
          local tile = Fan.Tile(n)
          if tile.gold or tile.slot ~= slot then changed = true end
          tile.gold, tile.slot = false, slot
          local link = GetInboxItemLink(index, slot)
          local refused = link and Fan.refused[link] or nil
          tile.why = refused or (bags and "bags") or nil
          local mark = marks and RV.QualityMark(index, slot) or nil
          if Fan.Paint(tile, texture, RV.CountText(count) or "", mark, tile.why, quality) then changed = true end
        end
      end
    end
    if n ~= Fan.n then changed = true end
    for i = n + 1, #Fan.tiles do
      local tile = Fan.tiles[i]
      tile.gold, tile.slot, tile.why = false, nil, nil
      tile:Hide()
    end
    local codShown = cod > 0
    if codShown then plate.Cod:SetText(Fan.MoneyText(true, cod)) end
    if codShown ~= plate.codShown then
      changed = true
      plate.codShown = codShown
      plate.Cod:SetShown(codShown)
    end
    Fan.n = n
    return n, changed
  end

  -- A tile at its place.
  function Fan.Landed(tile)
    tile:ClearAllPoints()
    tile:SetPoint("TOPLEFT", Fan.plate, "TOPLEFT", tile.fx or 0, tile.fy or 0)
    tile:SetAlpha(1)
  end

  -- row, n, animate -> the plate and its n tiles placed by the rules above;
  -- false where the geometry is not known yet.
  function Fan.Place(row, n, animate)
    local plate, P, G = Fan.plate, Fan.PAD, Fan.TILE_GAP
    local scroll = Fan.scroll
    local icon = row.Icon
    local sL, sR, sT, sB = scroll:GetLeft(), scroll:GetRight(), scroll:GetTop(), scroll:GetBottom()
    local iL, iR = icon:GetLeft(), icon:GetRight()
    local rT, rB = row:GetTop(), row:GetBottom()
    if not (sL and sR and sT and sB and iL and iR and rT and rB) then return false end
    local size = row._compact and Fan.TILE or Fan.TILE_LARGE
    local step = size + G
    -- The icon in the list's far half stands at the row's end: leftward.
    local leftward = (iL + iR) > (sL + sR)
    local room = leftward and (iL - Fan.GAP - sL) or (sR - iR - Fan.GAP)
    local per = floor((room - 2 * P + G) / step)
    if per < min(n, Fan.MIN_LINE) then per = floor((sR - sL - 2 * P + G) / step) end
    per = max(1, min(Fan.PER_LINE, per, n))
    local lines = ceil(n / per)
    local codH, codW = 0, 0
    if plate.codShown then
      codH = ceil(plate.Cod:GetStringHeight() or 0) + 2
      codW = Th().TextWidth(plate.Cod) + 2 * P + 2
    end
    local w = max(2 * P + per * size + (per - 1) * G, codW)
    local h = 2 * P + lines * size + (lines - 1) * G + codH
    local x = leftward and (iL - Fan.GAP - w - sL) or (iR + Fan.GAP - sL)
    x = max(0, min(x, (sR - sL) - w))
    -- The first line of tiles centred on the row, the C.O.D. line above it
    -- and any further line below it, wherever that stands against the
    -- list's edges (the plate is over the toolbar and the totals, and takes
    -- every press on it); kept whole on the screen only (UIParent's edges in
    -- the list's units).
    local mid = (rT + rB) / 2
    local y = sT - (mid + size / 2 + P + codH)
    local k = (UIParent:GetEffectiveScale() or 1) / (scroll:GetEffectiveScale() or 1)
    local uT, uB = UIParent:GetTop(), UIParent:GetBottom()
    if uT and uB then y = max(sT - uT * k, min(y, sT - h - uB * k)) end
    -- Placed anew: a move under way is over (its tiles and plate stand where
    -- this places them).
    Fan.Halt()
    plate:ClearAllPoints()
    plate:SetPoint("TOPLEFT", scroll, "TOPLEFT", x, -y)
    plate:SetSize(w, h)
    -- The hit area reaches back over the gap to the icon, so the step from
    -- one to the other crosses no dead strip.
    if leftward then plate:SetHitRectInsets(0, -Fan.GAP, 0, 0) else plate:SetHitRectInsets(-Fan.GAP, 0, 0, 0) end
    for k = 1, n do
      local tile = Fan.tiles[k]
      local line, col = floor((k - 1) / per), (k - 1) % per
      if leftward then col = per - 1 - col end
      tile:SetSize(size, size)
      -- The mark and the count follow the tile's size (Larger mail rows'
      -- tiles are larger), each placed again only when that, or the mark's
      -- rule, changed.
      RV.PlaceMark(tile.Mark, tile.MarkShadow, tile.Icon, size)
      RV.IconRule.EnsureCount(tile.Count, tile.Icon, size)
      tile.fx, tile.fy = P + col * step, -(P + codH + line * step)
      if animate then
        -- Grown with the plate (Fan.Draw, from Fan.Open's first frame).
        tile:ClearAllPoints()
        tile:SetAlpha(1)
        tile:Show()
      else
        Fan.Landed(tile)
        tile:Show()
      end
    end
    -- The plate's place and the first tile's room beside the icon, in the
    -- list's terms (x right, y down from its top-left): where the plate
    -- grows to and from. The first tile is the one nearest the icon, on the
    -- row's line, and its room is a tile with the plate's padding round it.
    Fan.zx, Fan.zy, Fan.zw, Fan.zh = x, y, w, h
    local first = Fan.tiles[1]
    Fan.t1x, Fan.t1y = x + first.fx, y - first.fy
    Fan.ax, Fan.ay, Fan.aw, Fan.ah = Fan.t1x - P, Fan.t1y - P, size + 2 * P, size + 2 * P
    -- Placed where it stands (a take, a refresh): whole at once.
    if not animate then plate:SetAlpha(1) end
    if not animate then plate.Cod:SetAlpha(1) end
    return true
  end

  -- p -> the plate and its tiles drawn p of the way from the first tile's
  -- room beside the icon (0) to their places (1): the ground's edges and
  -- every tile's place each moved p of their way, so each tile, inside the
  -- ground at both ends, is inside it all the way; the ground solid by
  -- Fan.SOLID of the way (its tiles with it), the C.O.D. line over the last
  -- half. Numbers only, set in place: every frame of a move comes here.
  function Fan.Draw(p)
    local plate, scroll = Fan.plate, Fan.scroll
    local x = Fan.ax + (Fan.zx - Fan.ax) * p
    local y = Fan.ay + (Fan.zy - Fan.ay) * p
    plate:SetPoint("TOPLEFT", scroll, "TOPLEFT", x, -y)
    plate:SetSize(Fan.aw + (Fan.zw - Fan.aw) * p, Fan.ah + (Fan.zh - Fan.ah) * p)
    local x1, y1, zx, zy = Fan.t1x, Fan.t1y, Fan.zx, Fan.zy
    local tiles = Fan.tiles
    for i = 1, Fan.n do
      local tile = tiles[i]
      local tx, ty = zx + tile.fx, zy - tile.fy
      tile:SetPoint("TOPLEFT", plate, "TOPLEFT", x1 + (tx - x1) * p - x, y - (y1 + (ty - y1) * p))
    end
    local a = p / Fan.SOLID
    plate:SetAlpha((a < 1) and a or 1)
    local c = (p - 0.5) * 2
    plate.Cod:SetAlpha((c <= 0) and 0 or ((c < 1) and c or 1))
  end

  -- One frame of a move (the plate's OnUpdate, only while one runs): the
  -- open eased out, landing on the places Fan.Place set; the close eased
  -- in from wherever it stood, the plate put away as it reaches the icon.
  function Fan.Step(_, elapsed)
    Fan.mT = Fan.mT + min(elapsed or 0, 0.05)
    if Fan.mDir > 0 then
      local t = Fan.mT / Fan.GROW
      if t >= 1 then
        Fan.Halt()
        Fan.Draw(1)
        return
      end
      local u = 1 - t
      Fan.mP = 1 - u * u * u
    else
      local t = Fan.mT / Fan.SHRINK
      if t >= 1 then
        Fan.Halt()
        Fan.mP = 0
        if not Fan.open then Fan.plate:Hide() end
        return
      end
      Fan.mP = Fan.mP0 * (1 - t * t)
    end
    Fan.Draw(Fan.mP)
  end

  -- A move set going: `dir` 1 opens from the icon's edge, -1 closes from
  -- where the fan stands.
  function Fan.Move(dir)
    Fan.mDir, Fan.mT = dir, 0
    if dir > 0 then
      Fan.mP = 0
    else
      Fan.mP0 = Fan.moving and Fan.mP or 1
      Fan.mP = Fan.mP0
    end
    Fan.Draw(Fan.mP)
    if not Fan.moving then
      Fan.moving = true
      Fan.plate:SetScript("OnUpdate", Fan.Step)
    end
  end

  -- A move taken off where it stands (landed, placed anew, put away).
  function Fan.Halt()
    if not Fan.moving then return end
    Fan.moving = false
    local plate = Fan.plate
    if plate then plate:SetScript("OnUpdate", nil) end
  end

  function Fan.Open(row)
    local panel = row.panel
    local src = row.fanSource
    local index
    if not src then
      index = LiveIndex(row)
      if not index then return end
    end
    local scroll = Fan.ScrollOf(row)
    if not scroll then return end
    Fan.Use(scroll, panel)
    local plate = Fan.plate
    -- The remembered mail it shows, or none: the inbox's.
    Fan.src, Fan.mail = src, src and row.mail or nil
    if src then
      -- Nothing here names an inbox mail: nothing can be taken from it.
      plate.mailIndex, plate.fingerprint, plate._paidTake = nil, nil, nil
    else
      -- Another mail: the refusals and the History record were the last one's.
      if Fan.fp ~= row.fingerprint or Fan.index ~= index then
        for key in pairs(Fan.refused) do Fan.refused[key] = nil end
        Fan.fp, Fan.index, Fan.history, Fan.bagsWhy = row.fingerprint, index, nil, nil
      end
      plate.mailIndex, plate.fingerprint, plate._paidTake = index, row.fingerprint, nil
    end
    -- Bound as its row is (RV.Acting), and again at each row pass (RV.FanCheck).
    plate._gen = row._gen
    if Fan.Fill(index, row) == 0 then return end
    if not Fan.Place(row, Fan.n, true) then return end
    Fan.row = row
    Fan.open, RV.fanOpen, Fan.graceOn = true, true, false
    Fan.offset = scroll:GetVerticalScroll()
    -- Grown out of the icon's edge (Fan.Move), drawn at its start before
    -- it shows.
    Fan.Move(1)
    plate:Show()
    plate:RegisterEvent("GLOBAL_MOUSE_DOWN")
    Th().StyleMailRow(row, row._rowIndex, true)
  end

  -- [instant] -> the fan closed: faded out, or at once where it is hidden
  -- anyway or its row has gone (a scroll, the reading view, the tab). A
  -- pending rest is dropped too.
  function Fan.Close(instant)
    Fan.armRow = nil
    if not Fan.open then
      -- Still fading out as the tab hides: gone now, or it would come back
      -- with the tab (a stopped fade leaves the plate as it was).
      local plate = Fan.plate
      if instant and plate and plate:IsShown() then
        Fan.Halt()
        plate:Hide()
      end
      return
    end
    Fan.open, RV.fanOpen, Fan.graceOn = false, false, false
    Fan.closedAt = GetTime()
    local plate, row = Fan.plate, Fan.row
    Fan.row = nil
    plate:UnregisterEvent("GLOBAL_MOUSE_DOWN")
    local now = instant or not plate:IsVisible()
    for i = 1, Fan.n do
      local tile = Fan.tiles[i]
      if now then Fan.Landed(tile) end
    end
    local owner = GameTooltip.GetOwner and GameTooltip:GetOwner()
    if owner and (owner == plate or owner:GetParent() == plate) then GameTooltip:Hide() end
    if row and not row:IsMouseOver() then Th().StyleMailRow(row, row._rowIndex, false) end
    if now then
      Fan.Halt()
      plate:Hide()
    else
      -- Drawn back into the first tile's room beside the icon from where it
      -- stands, and put away there (Fan.Step).
      Fan.Move(-1)
    end
  end

  -- The pointer is on the icon, the plate or a tile: no grace running, and
  -- the row painted as hovered while its fan is out.
  function Fan.Hold()
    Fan.graceOn = false
    local row = Fan.row
    if row then Th().StyleMailRow(row, row._rowIndex, true) end
  end

  -- The pointer left one of them: closed after the grace unless it is on
  -- another by then.
  function Fan.Leaving()
    if not Fan.open then return end
    Fan.graceOn = true
    Fan.graceN = Fan.graceN + 1
    C_Timer.After(Fan.GRACE, Fan.GraceDue)
  end

  function Fan.GraceDue()
    Fan.graceFireN = Fan.graceFireN + 1
    if Fan.graceFireN ~= Fan.graceN or not (Fan.open and Fan.graceOn) then return end
    local row = Fan.row
    if Fan.plate:IsMouseOver() or (row and row.IconHit:IsMouseOver()) then
      Fan.graceOn = false
      return
    end
    Fan.Close()
  end

  -- The rest is over: the fan opens if the pointer is still on the icon of
  -- the mail it rested on and nothing has come to stop it. Only the last
  -- rest's timer counts.
  function Fan.Due()
    Fan.fireN = Fan.fireN + 1
    if Fan.fireN ~= Fan.armN then return end
    local row = Fan.armRow
    Fan.armRow = nil
    if not row or Fan.open or Fan.Identity(row) ~= Fan.armFp then return end
    if not row.IconHit:IsMouseOver() then return end
    if not (Fan.Wanted() and Fan.MayOpen(row)) then return end
    Fan.Open(row)
  end

  -- A press while it is open: anywhere but the plate closes it.
  function Fan.MouseDown(plate, event)
    if event ~= "GLOBAL_MOUSE_DOWN" or not Fan.open or plate:IsMouseOver() then return end
    Fan.Close()
  end

  -- Hovering a tile: the item's own tooltip (SetInboxItem, by mail and
  -- slot, the mail checked on every hover), or the gold's sum, and what a
  -- click does -- or why it does nothing. Above the plate, or under it
  -- where the list has no room above; never over the other tiles.
  function Fan.TileEnter(tile)
    Fan.Hold()
    if not Fan.open then return end
    local plate = Fan.plate
    -- A remembered mail's tile: what its source says, and where it can be
    -- taken.
    local T = Th()
    if Fan.src then
      T.TipBegin(tile, "ANCHOR_NONE")
      Fan.src.TileTip(Fan.row, not tile.gold and tile.slot or nil)
      GameTooltip:Show()
      Fan.PlaceTip(plate)
      return
    end
    local index = LiveIndex(plate)
    if not index then return end
    T.TipBegin(tile, "ANCHOR_NONE")
    if tile.gold then
      local _, _, _, _, money = GetInboxHeaderInfo(index)
      T.TipTitle(L()["LABEL_GOLD"] .. Helpers().FormatMoney(tonumber(money) or 0))
      T.TipHint(L()["FAN_GOLD_HINT"])
    else
      if type(GameTooltip.SetInboxItem) == "function" then GameTooltip:SetInboxItem(index, tile.slot) end
      -- Why a dimmed tile takes nothing, as the item's last fact; then the
      -- gestures it still has.
      if tile.why then GameTooltip:AddLine(T.TipTone("warning", Fan.Why(tile.why)), 1, 1, 1, true) end
      T.TipHint(RV.TileHint(index, tile.slot, tile.why ~= nil))
    end
    GameTooltip:Show()
    Fan.PlaceTip(plate)
  end

  -- why -> the reason line: the game's words where it gave any.
  function Fan.Why(why)
    if why == "bags" then
      local words = Fan.bagsWhy
      if type(words) == "string" and words ~= "" then return StuckLine(words) end
      return L()["FAN_TILE_BAGS"]
    end
    return StuckLine(why)
  end

  function Fan.PlaceTip(plate)
    local scroll = Fan.scroll
    local top, sTop = plate:GetTop(), scroll:GetTop()
    local ps, ts = plate:GetEffectiveScale(), GameTooltip:GetEffectiveScale()
    -- The shared tooltip's scale can be a secret too: then read as 1.
    if issecretvalue and issecretvalue(ts) then ts = 1 end
    GameTooltip:ClearAllPoints()
    local below = false
    -- The shared tooltip's height can be a secret (Theme's tipGap): then above.
    local th = GameTooltip:GetHeight()
    if top and sTop and ps and ts and ps > 0 and not (issecretvalue and issecretvalue(th)) then
      below = top + 2 + (th or 0) * ts / ps > sTop
    end
    if below then
      GameTooltip:SetPoint("TOPLEFT", plate, "BOTTOMLEFT", 0, -2)
    else
      GameTooltip:SetPoint("BOTTOMLEFT", plate, "TOPLEFT", 0, 2)
    end
  end

  function Fan.TileLeave()
    GameTooltip:Hide()
    Fan.Leaving()
  end

  -- A click on a tile. Modified, the game's item rules, as on its own mail
  -- tiles (the link where the body is not loaded yet is the item's own, by
  -- id); plain, the take, unless the tile says why not; right, nothing. On a
  -- remembered mail's tile there is nothing to take: a plain click does
  -- nothing, a modified one follows the game's item rules on the link its
  -- source gives, and the gold tile swallows both.
  function Fan.TileClick(tile, button)
    if not Fan.open or button ~= "LeftButton" then return end
    local plate = Fan.plate
    if Fan.src then
      if not tile.gold and RV.Modified() and type(HandleModifiedItemClick) == "function" then
        local link = Fan.src.Link(Fan.row, tile.slot)
        if link then HandleModifiedItemClick(link) end
      end
      return
    end
    -- Only while the plate is bound as the inbox now stands (RV.Acting).
    local index = RV.Acting(plate)
    if not index then return end
    if RV.ModifiedItemClick(index, not tile.gold and tile.slot or nil) then return end
    if tile.gold then return Fan.TakeGold(plate, index) end
    if tile.why then return end
    Fan.TakeItem(plate, index, tile.slot)
  end

  -- One History record for the fan's mail, however many takes follow.
  function Fan.Record(index)
    if not Fan.history then Fan.history = RV.RecordFor(index) end
    return Fan.history
  end

  -- The reading view's tile take (TakeOneAttachment), from the plate: the
  -- C.O.D. confirmed first, the mail re-checked after the wait, the take
  -- that pays armed so the fan follows the paid mail, the body fetched
  -- first where it never was.
  --
  -- The take is aimed at the mail the tile was clicked on, by the index
  -- and fingerprint read at the click. The question is not modal and the
  -- plate is re-bound whenever the fan opens over another mail, so what
  -- the plate names after the wait is not evidence of anything: the take
  -- goes only while the plate still shows that same mail at that index,
  -- and ConfirmCOD has checked the inbox itself.
  function Fan.TakeItem(plate, index, slot)
    local panel = plate._panel
    local clicked = plate.fingerprint
    -- The plate follows its row, which the list bound at its last build.
    ConfirmCOD(index, function(what, at)
      -- The row pass re-binds the plate to where the mail is now.
      index = at or index
      if plate.mailIndex ~= index or plate.fingerprint ~= clicked or LiveIndex(plate) ~= index then return end
      local _, _, _, _, _, codBefore = GetInboxHeaderInfo(index)
      codBefore = tonumber(codBefore) or 0
      local paying = RV.ArmPaidTake(plate, index, codBefore)
      local record = Fan.Record(index)
      -- What Delete when done checks the mail against once the take is done,
      -- as a row click's collect does (RV.AutoDelete).
      local before = RV.Before(index)
      Mail().TakeAttachment(index, slot, function(status, refused, reason, kind, paid)
        if RV.SettlePaidTake(plate, paying, status == "collected") then Fan.fp = plate.fingerprint end
        -- A confirmed C.O.D. that was just paid, from the service's evidence.
        RV.SayCODPaid(paid)
        if status == "busy" then return end
        if status == "closed" then
          StatusMailboxClosed()
          return
        end
        -- Every other answer binds the list and the fan again on the next
        -- frame (RV.Acting): an update this take held the channel through
        -- leaves no tile or row behind it. "moved": nothing was sent, and the
        -- row pass redraws the fan from the mailbox.
        RequestRefresh(panel)
        if status == "moved" then return end
        if status == "timeout" then
          ns.Print(L()["MSG_MAIL_TIMEOUT"])
          return
        end
        if status == "refused" or (tonumber(refused) or 0) > 0 then
          ns.Print(ItemRefusedMessage(reason))
          -- Bags full dims every item (Mail.BagsFull); anything else, the
          -- item refused, by its link, which the take has loaded -- read
          -- only while the plate is bound as the inbox now stands.
          if kind == "bags" then
            Fan.bagsWhy = reason
          else
            local live = RV.Acting(plate)
            local link = live and GetInboxItemLink(live, slot)
            if link then Fan.refused[link] = reason or true end
          end
          RefreshIdleSummary()
          RV.FanCheck(panel)
          return
        end
        -- The last tile of a letter emptied tile by tile: in the "delete"
        -- read-mail mode it goes now, as a collected mail does. Only a mail
        -- that reads finished is touched (RV.AutoDelete). The row pass
        -- redraws the fan from the mailbox (RV.FanCheck): a take can move
        -- the other items down a slot.
        RV.AutoDelete(panel, index, before, record)
      end, { allowCOD = true, history = record, fetch = true, clicked = what })
    end)
  end

  -- The reading view's coin tile, from the plate, which the tile's click
  -- has found bound as the inbox now stands (RV.Acting): the gold goes from
  -- the mail the plate shows (its fingerprint, held to until the command
  -- goes).
  function Fan.TakeGold(plate, index)
    local panel = plate._panel
    local record = Fan.Record(index)
    local before = RV.Before(index)
    Mail().TakeMoney(index, function(status)
      if status == "busy" then return end
      if status == "closed" then
        StatusMailboxClosed()
        return
      end
      if status == "timeout" then
        ns.Print(L()["MSG_MAIL_TIMEOUT"])
        RequestRefresh(panel)
        return
      end
      -- The gold the last thing left in it: Delete when done, as above.
      if status == "done" then RV.AutoDelete(panel, index, before, record) end
      RequestRefresh(panel)
    end, record, plate.fingerprint)
  end

  -- row -> whether the fan answers the icon's hover: a rest begun, or the
  -- fan already out over this row, or opened at once when one closed a
  -- moment ago (as tooltips do). False, and the icon shows its tooltip.
  function RV.FanHover(row)
    if not (Fan.Wanted() and Fan.MayOpen(row)) then return false end
    if Fan.open then
      if Fan.row == row then
        Fan.Hold()
        return true
      end
      Fan.Close(true)
    end
    if GetTime() - Fan.closedAt < Fan.QUICK then
      Fan.Open(row)
      if Fan.open then return true end
    end
    Fan.armRow, Fan.armFp = row, Fan.Identity(row)
    Fan.armN = Fan.armN + 1
    C_Timer.After(Fan.DWELL, Fan.Due)
    return true
  end

  -- The pointer left a row's icon: its rest is over, and its fan's grace
  -- begins.
  function RV.FanLeave(row)
    if Fan.armRow == row then Fan.armRow = nil end
    if Fan.open and Fan.row == row then Fan.Leaving() end
  end

  RV.FanClose = Fan.Close
  function CT.CloseFan() Fan.Close(true) end

  -- The list scrolled: the row under the fan holds other mail now.
  function RV.FanScrolled(scroll)
    if not Fan.open or scroll ~= Fan.scroll then return end
    if scroll:GetVerticalScroll() ~= Fan.offset then Fan.Close(true) end
  end

  -- The list went away (its window hid): a fan standing in it goes with it.
  function RV.FanGone(scroll)
    if Fan.open and scroll == Fan.scroll then Fan.Close(true) end
  end

  -- After every row pass while a fan is open: its row still holding its
  -- mail (or that mail as its confirmed take paid it), it is drawn again as
  -- the mail now is, and placed again where anything changed; its row bound
  -- to other mail, the mail empty, or a state it cannot stand in, it closes.
  -- Over remembered mail, which does not change, it stays while its row
  -- still shows that mail and the fan may stand there, from any list's pass
  -- (`panel` nil: Mail Memory's window).
  function RV.FanCheck(panel)
    if not Fan.open then return end
    local plate, row = Fan.plate, Fan.row
    if Fan.src then
      if not (row and row:IsShown() and row.mail == Fan.mail and Fan.Wanted() and Fan.Allowed(row)) then
        Fan.Close(true)
      end
      return
    end
    if plate._panel ~= panel then return end
    if not (row and row:IsShown() and row.mailIndex == plate.mailIndex) then return Fan.Close(true) end
    if row.fingerprint ~= plate.fingerprint and not RV.AwaitsPaidTake(plate) then return Fan.Close(true) end
    if not (Fan.Wanted() and Fan.Allowed(row)) then return Fan.Close(true) end
    local index = LiveIndex(row)
    if not index then return Fan.Close(true) end
    plate._gen = row._gen
    local n, changed = Fan.Fill(index)
    if n == 0 then return Fan.Close() end
    if changed then Fan.Place(row, n, false) end
  end

  -- Test mail's samples (CT.SetSamples): resting on a sample's item icon
  -- shows what resting on a mail's shows at a mailbox, under the player's
  -- Attachments on hover -- the list of its items, or the fan -- from the
  -- sample's own items, never the inbox's. A sample row carries this as
  -- its `fanSource` and its sample as `row.mail` (BindRow), as Mail
  -- Memory's rows carry theirs, so the fan is the same fan, read-only:
  -- nothing in a sample can be taken, so a plain click on a tile does
  -- nothing (the status line already says none of it can be collected),
  -- and Shift- and Ctrl-click link and try on, as on any item.
  local SampleFan = {}
  RV.SampleFan = SampleFan

  function SampleFan.Allowed(row)
    local panel = row.panel
    if not (panel and panel._preview and row.mail) or Run.active or RV.Arranging(panel) then return false end
    local detail = panel.Detail
    return not (detail and detail:IsShown())
  end

  function SampleFan.Scroll(row) return row.panel.MailListScroll end

  function SampleFan.Totals(row)
    local m = row.mail
    return m.money, m.cod, #m.items
  end

  function SampleFan.Item(row, k)
    local it = row.mail.items[k]
    local quality = it.id and C_Item and type(C_Item.GetItemQualityByID) == "function"
      and C_Item.GetItemQualityByID(it.id) or nil
    return it.icon, it.count, RV.MarkOf(it.link), quality
  end

  function SampleFan.Link(row, k)
    local it = row.mail.items[k]
    return it and it.link or nil
  end

  -- One item's own tooltip, on the tooltip being built: by its link, or
  -- by its id where it has none.
  function SampleFan.ItemTip(it)
    if it.link then
      GameTooltip:SetHyperlink(it.link)
    elseif it.id and type(GameTooltip.SetItemByID) == "function" then
      GameTooltip:SetItemByID(it.id)
    end
  end

  -- What a tile says: the item's own tooltip or the gold's sum, that none
  -- of it can be collected, and the gestures it still has.
  function SampleFan.TileTip(row, k)
    local T, L0 = Th(), L()
    if not k then
      T.TipTitle(L0["LABEL_GOLD"] .. Helpers().FormatMoney(row.mail.money))
      T.TipLine(L0["TEST_MAIL_STATUS"])
      return
    end
    local it = row.mail.items[k]
    if not it then return end
    SampleFan.ItemTip(it)
    T.TipLine(L0["TEST_MAIL_STATUS"])
    T.TipHint(L0[RV.Dressable(it.id) and "TILE_HINT_LINK_DRESS" or "TILE_HINT_LINK"])
  end

  -- hit, row -> the sample's icon hovered: a sample of several items opens
  -- the fan where the player chose it (RV.FanHover), else lists them; one
  -- item shows its own tooltip. Each ends saying none of it can be
  -- collected, where a mail's says how to take it.
  function RV.SampleIcon(hit, row)
    local m = row.mail
    if not (m and row.iconSlot) then return end
    local T, L0 = Th(), L()
    local items = row.iconItems or 0
    if items > 1 then
      if RV.FanHover(row) then return end
      T.TipBegin(hit)
      T.TipTitle(ns.Plural("COUNT_ITEMS", items))
      local quality = C_Item and C_Item.GetItemQualityByID
      for k = 1, #m.items do
        local it = m.items[k]
        local q = (it.id and type(quality) == "function") and quality(it.id) or nil
        RV.ItemLine(it.icon, it.name, q, RV.MarkOf(it.link), it.count)
      end
      RV.MoneyFacts(m.money, m.cod)
    else
      local it = m.items[row.iconSlot]
      if not it then return end
      T.TipBegin(hit)
      SampleFan.ItemTip(it)
    end
    T.TipLine(L0["TEST_MAIL_STATUS"])
    GameTooltip:Show()
  end

  -- Mail Memory's rows open the fan over remembered mail too, read-only
  -- (MailMemory.lua, MM.FanSource), through the row rules it draws with.
  CT.RowRules.FanHover, CT.RowRules.FanLeave, CT.RowRules.FanCheck = RV.FanHover, RV.FanLeave, RV.FanCheck
  CT.RowRules.FanScrolled, CT.RowRules.FanGone = RV.FanScrolled, RV.FanGone
  -- And its gray rows of the mail past the game's 100 (s41 f113 P02, MM.Rest)
  -- wear the remembered rows' quiet look and tooltip.
  CT.RowRules.Quiet, CT.RowRules.Unquiet, CT.RowRules.RemTip = RV.Quiet, RV.Unquiet, RV.RemTip
end

local function LayoutPanel(panel)
  LayoutViewToggle(panel)
  RV.PlaceStack(panel)
  LayoutGrid(panel)
  if panel.Detail then LayoutDetail(panel.Detail) end
end

function CT.Build(parent)
  local T = ns.Theme
  local M = T.Metrics

  local panel = CreateFrame("Frame", nil, parent)
  panel:SetAllPoints()
  panel.viewMode = VIEW_COLLECT
  panel._filtered = {}
  -- Parallel to _filtered: the list walk's verdict for each listed mail, so the
  -- row binder can dress a row from the mail rather than from the view.
  panel._filteredDone = {}
  panel._rows = {}
  panel._rowParts = {}
  -- The two-line row's figure texts, in the arrangement's order.
  panel._rowTexts = {}
  -- Which part each piece of the two-line row's second line is.
  panel._rowPartIds = {}
  -- What RV.Place is handed for each mail row, and for each History row.
  panel._rowSpec = RV.NewSpec()
  panel._histSpec = RV.NewSpec()
  -- The list's column widths, measured by RefreshMailList for every row it
  -- binds (see "the columns").
  panel._cols = {}
  -- Which figures a read mail listed with its delete mark draws, and
  -- whether one is listed at all (RV.MarkReserve), from the same walk.
  panel._markHas, panel._markAny = {}, false
  -- What each category button would collect right now, from the same walk.
  panel._catCounts = {}
  -- The inbox's finished mails, gathered by the walk to go after the divider.
  panel._tail = {}
  panel._tailDone = {}
  -- The history view: its listed entries, row pool and columns.
  panel._history = {}
  panel._hrows = {}
  panel._hheads = {}
  panel._hcols = {}
  -- Another character's box: its row pool (Mail Memory's rows).
  panel._avPool = {}

  -- Top row: the view switch, the search box at the far right, and the hint
  -- between them.
  BuildViewToggle(panel)
  BuildSearchBox(panel)

  -- Blank until something needs saying: this line's only remaining job is
  -- the truncated-inbox notice (see UpdateHint).
  panel.Hint = T.CreateText(panel, "secondary")
  panel.Hint:SetPoint("LEFT", panel.ViewToggle, "RIGHT", M.gap, 0)
  panel.Hint:SetPoint("RIGHT", panel.SearchWrap, "LEFT", -M.gap, 0)
  panel.Hint:SetJustifyH("RIGHT")
  panel.Hint:SetWordWrap(false)
  panel.Hint:SetText("")
  -- On the window itself: a plate under its words where the window cannot
  -- carry them (Theme.OnWindow).
  if T.OnWindow then T.OnWindow(panel.Hint, "window", "RIGHT") end

  -- Bottom: one footer holding the blocks under the list -- the totals band,
  -- the primary's slot and the category grid, in the player's order (RV,
  -- "The blocks under the list"). Its height is the only thing a view change
  -- moves.
  panel.Footer = CreateFrame("Frame", nil, panel)
  panel.Footer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", M.inset, M.inset)
  panel.Footer:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -M.inset, M.inset)
  panel.Footer:SetHeight(FooterHeight(panel))

  BuildGrid(panel)

  -- The history view has nothing to act on, so its footer says what the list
  -- is instead: whose, and how far back.
  panel.HistoryNote = T.CreateText(panel.Footer, "secondary")
  panel.HistoryNote:SetPoint("LEFT", panel.Footer, "LEFT", M.inset, 0)
  panel.HistoryNote:SetPoint("RIGHT", panel.Footer, "RIGHT", -M.inset, 0)
  panel.HistoryNote:SetJustifyH("CENTER")
  panel.HistoryNote:SetWordWrap(false)
  panel.HistoryNote:SetText(ns.Plural("HISTORY_NOTE", HV.Days()))
  panel.HistoryNote:Hide()
  -- The foot line rests a step over textSecondary (Theme.FOOT_LIFT), as
  -- AltNote below and BagView's BV.NoTakeEnd put it back.
  T.SetColorLift(panel.HistoryNote, "textSecondary", T.FOOT_LIFT, "window")
  if T.OnWindow then T.OnWindow(panel.HistoryNote, "window", "CENTER") end

  -- The Done view's footer: its one action, full width, where the inbox has
  -- its primary.
  panel.DoneFooter = T.CreateButton(nil, panel.Footer)
  panel.DoneFooter:SetPoint("TOPLEFT", panel.Footer, "TOPLEFT", 0, 0)
  panel.DoneFooter:SetPoint("TOPRIGHT", panel.Footer, "TOPRIGHT", 0, 0)
  panel.DoneFooter:SetHeight(GRID_PRIMARY_HEIGHT)
  panel.DoneFooter:SetText(L()["BTN_DELETE_ALL_DONE"])
  panel.DoneFooter:SetScript("OnClick", ns.Guard(function() DeleteAllDone(panel) end))
  panel.DoneFooter:SetScript("OnEnter", function(self)
    local T2 = Th()
    T2.TipBegin(self)
    T2.TipTitle(L()["BTN_DELETE_ALL_DONE"])
    T2.TipLine(RawKey("HINT_DELETE_READ"))
    GameTooltip:Show()
  end)
  panel.DoneFooter:SetScript("OnLeave", function() GameTooltip:Hide() end)
  panel.DoneFooter:Hide()

  -- Under another character's box: whose it is, when it was seen, and where
  -- to go to collect it -- nothing here can.
  panel.AltNote = T.CreateText(panel.Footer, "secondary")
  panel.AltNote:SetPoint("LEFT", panel.Footer, "LEFT", M.inset, 0)
  panel.AltNote:SetPoint("RIGHT", panel.Footer, "RIGHT", -M.inset, 0)
  panel.AltNote:SetJustifyH("CENTER")
  panel.AltNote:SetWordWrap(false)
  panel.AltNote:Hide()
  T.SetColorLift(panel.AltNote, "textSecondary", T.FOOT_LIFT, "window")
  if T.OnWindow then T.OnWindow(panel.AltNote, "window", "CENTER") end


  -- The totals banner: a divider, not a panel, aligned to the same inset as the
  -- grid below it so the columns line up. Its fill is `bandFill`, which is held
  -- at the plate opacity floor -- it carries the run's gold earned/spent
  -- figures, and a text-bearing surface may not depend on the window's own fill
  -- to stay legible. It is a block of the stack under the list, which the
  -- footer holds: placed from the footer's top by RV.PlaceStack, and at its
  -- top until then, which is where the default order has it.
  panel.Banner = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  panel.Banner:SetPoint("TOPLEFT", panel.Footer, "TOPLEFT", 0, 0)
  panel.Banner:SetPoint("TOPRIGHT", panel.Footer, "TOPRIGHT", 0, 0)
  panel.Banner:SetHeight(M.controlHeight)
  T.ApplyBand(panel.Banner)

  panel.BannerText = T.CreateText(panel.Banner, "value")
  -- One anchor and an explicit width (set by FitBanner from the band's
  -- width), not a right anchor: the fit has to know exactly what room the
  -- string has, and has to be able to make the string honour it. Centred
  -- in the band: two sums with their own coins need no coin at the edge
  -- to introduce them, and a line that starts at the left edge of a wide
  -- band reads as a label rather than a total.
  panel.BannerText:SetPoint("LEFT", panel.Banner, "LEFT", M.inset, 0)
  panel.BannerText:SetJustifyH("CENTER")
  -- A font string never clips its own text: with wrapping off, a line
  -- wider than the string simply runs past it (which is what was seen).
  -- Wrapping ON with one line allowed is the client's own way to hold a
  -- line to a width -- whatever does not fit goes to a second line that is
  -- not drawn, an ellipsis marks the cut, and IsTruncated() says so.
  panel.BannerText:SetWordWrap(true)
  panel.BannerText:SetNonSpaceWrap(false)
  panel.BannerText:SetMaxLines(1)
  panel._bannerTextLeft  = M.inset
  panel._bannerTextRight = M.inset
  -- The sums are re-fitted to whatever width the band ends up with: the
  -- window resizing, or the first layout after a paint that had none.
  panel.Banner:SetScript("OnSizeChanged", function() FitBanner(panel) end)

  -- The list absorbs everything between the top row and the blocks under it.
  panel.MailListArea = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  panel.MailListArea:SetPoint("TOPLEFT", panel.ViewToggle, "BOTTOMLEFT", 0, -M.gap)
  panel.MailListArea:SetPoint("RIGHT", panel, "RIGHT", -M.inset, 0)
  panel.MailListArea:SetPoint("BOTTOM", panel.Footer, "TOP", 0, M.gap)
  T.ApplyList(panel.MailListArea)
  -- What sort and filter are in force, as chips under the find plate
  -- while a filter is on (RV.PaintStrip).
  RV.BuildStrip(panel)

  -- The list runs to the container's inner edge while nothing scrolls, and
  -- stops a gutter short of it only while the bar is there (Theme's slim bar
  -- calls this as it shows and hides). Set before the bar is built: the
  -- build's own first show calls it too.
  local scroll = CreateFrame("ScrollFrame", nil, panel.MailListArea, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel.MailListArea, "TOPLEFT", M.tightGap, -M.tightGap)
  scroll:SetPoint("BOTTOMRIGHT", panel.MailListArea, "BOTTOMRIGHT", -M.scrollGutter, M.tightGap)
  scroll.__pbGutter = function(scrolling)
    scroll:SetPoint("BOTTOMRIGHT", panel.MailListArea, "BOTTOMRIGHT",
      -(scrolling and M.scrollGutter or M.tightGap), M.tightGap)
  end
  PinScrollBar(scroll, panel.MailListArea)
  -- The rows end at the list's edge. A row partly scrolled out drew on past
  -- it, into the padding under the bar's notch and below the list.
  if scroll.SetClipsChildren then scroll:SetClipsChildren(true) end
  panel.MailListScroll = scroll

  panel.MailListChild = CreateFrame("Frame", nil, scroll)
  -- The scroll frame has no measured width until the first layout pass; the
  -- child must not start wider than it, or the list scrolls sideways.
  local childWidth = scroll:GetWidth() or 0
  if childWidth <= 10 then childWidth = FALLBACK_PANEL_WIDTH - M.scrollGutter end
  panel.MailListChild:SetSize(childWidth, 1)
  scroll:SetScrollChild(panel.MailListChild)

  -- The bar over the read mail (RV.BuildBar), in the list in a slot of its
  -- own, so the virtualiser places it as it places a row; a frame of its
  -- own, because nothing about it is a mail. A click folds the read mail
  -- away or brings it back, and it stays so.
  local divider = RV.BuildBar(panel, panel.MailListChild)
  divider:SetScript("OnClick", function()
    -- A search shows it regardless; a click then would flip it unseen. The
    -- arrange mode's list folds nothing either.
    if Searching(panel) or RV.Arranging(panel) then return end
    -- Its letters sink under the floor, or rise from it (RV.RideMark).
    RV.RideMark(panel, not RV.Folded(panel))
    RV.SetFolded(not RV.Folded(panel), panel)
    CT.RefreshMailList(panel)
  end)
  panel.Divider = divider

  -- The Island look's one copy: the island at the list's foot while the
  -- bar's place is below it, the bar in its place once the place carries
  -- it (Core/DividerNotch.lua), in the list with the rows. At the foot a
  -- click on it or its room goes to the read mail -- unfolding it if it was
  -- folded -- the list gliding there and the island opening as its place
  -- comes up; in its place a click folds, as the bar's does. Its Delete all
  -- is the same Delete all.
  local notch = RV.BuildBar(panel, panel.MailListChild, true)
  notch:SetScript("OnClick", function()
    -- Waiting at the foot (RV.HoldBar): let go, and it flies up open.
    if panel._barHeldNow then return RV.Unhold(panel) end
    if (panel._barK or 0) > 0 then return RV.GoToBar(panel) end
    if Searching(panel) or RV.Arranging(panel) then return end
    -- Its letters sink under the floor, or rise from it (RV.RideMark).
    RV.RideMark(panel, not RV.Folded(panel))
    RV.SetFolded(not RV.Folded(panel), panel)
    CT.RefreshMailList(panel)
  end)
  panel.Notch = notch

  -- Hairline's and Full row's copy at the foot (RV.UpdatePin): the bar
  -- whole, standing on its fill over the rows passing under it. A click goes
  -- to the read mail as the notch's does; its Delete all is the same Delete
  -- all. Under it, its foot: the list's bottom margin in the bar's fill, so
  -- the bar reaches the container's edge instead of stopping the margin
  -- short of it -- outside the scroll area, where nothing scrolls.
  local pin = RV.BuildBar(panel, panel.MailListChild)
  pin.__pinned = true
  pin:SetScript("OnClick", function() RV.GoToBar(panel) end)
  pin.__up = false
  panel.DividerPin = pin
  local foot = CreateFrame("Frame", nil, panel.MailListArea)
  foot:SetPoint("TOPLEFT", scroll, "BOTTOMLEFT", 0, 0)
  foot:SetPoint("TOPRIGHT", scroll, "BOTTOMRIGHT", 0, 0)
  foot:SetHeight(RV.FootH())
  foot.Fill = foot:CreateTexture(nil, "BACKGROUND")
  foot.Fill:SetAllPoints()
  RV.PaintFoot(panel, foot)
  foot:Hide()
  foot.__up = false
  pin.Foot = foot

  -- HookScript, not SetScript: the template installs its own handlers here and
  -- replacing them desynchronises the scroll bar.
  scroll:HookScript("OnSizeChanged", function(_, width)
    if width and width > 10 then panel.MailListChild:SetWidth(width) end
    -- The width added to the window, for the sender's column (RV.SenderCol).
    RV.SenderResized(panel)
    -- Done mail on the floor rides it (RV.FloorFit).
    RV.FloorFit(panel)
    UpdateVisibleRows(panel)
  end)
  scroll:HookScript("OnVerticalScroll", function(_, off)
    -- The end a wheel step found the list resting on (RV.HeldWheel),
    -- forgotten once the list moves from it.
    local w = panel._wheelAt
    if w then
      off = off or 0
      if off - w > 0.5 or w - off > 0.5 then panel._wheelAt = nil end
    end
    UpdateVisibleRows(panel)
  end)
  -- Any scroll closes the fan: its row is bound to other mail.
  scroll:HookScript("OnVerticalScroll", RV.FanScrolled)
  -- And ends a lock on a row now bound to other mail (BagView's BV.NoTake).
  if ns.BagView and ns.BagView.NoTakeCheck then scroll:HookScript("OnVerticalScroll", ns.BagView.NoTakeCheck) end
  -- After the template's own handler, which sets the bar from the client's
  -- measure of the list (RV.HoldRange).
  scroll:HookScript("OnScrollRangeChanged", RV.HoldRange)
  -- A wheel step down lets the bar waiting at the foot go, and past a
  -- long list's end unfolds the island (RV.HeldWheel).
  scroll.__pbPanel = panel
  scroll:HookScript("OnMouseWheel", RV.HeldWheel)

  panel.Empty = T.CreateText(panel.MailListArea, "secondary")
  panel.Empty:SetPoint("TOPLEFT", panel.MailListArea, "TOPLEFT", M.inset * 2, -M.inset * 2)
  panel.Empty:SetPoint("RIGHT", panel.MailListArea, "RIGHT", -M.inset * 2, 0)
  panel.Empty:SetJustifyH("LEFT")
  panel.Empty:Hide()
  -- Under it while a filter has left the list empty: Clear filter, a house
  -- button over the list's scroll frame (RV.PaintEmptyClear).
  panel.EmptyClear = T.CreateButton(nil, panel.MailListArea)
  panel.EmptyClear:SetText(L()["SF_CLEAR"])
  panel.EmptyClear:SetPoint("TOPLEFT", panel.Empty, "BOTTOMLEFT", 0, -M.gap)
  panel.EmptyClear:SetFrameLevel(scroll:GetFrameLevel() + 10)
  panel.EmptyClear:SetScript("OnClick", function() RV.ClearFilter(panel) end)
  panel.EmptyClear:Hide()

  BuildDetail(panel)

  -- Synchronous, at the end of build: the grid used to be positioned only by a
  -- size-change hook plus a next-frame callback, so six buttons visibly jumped
  -- into place after the window appeared. Genuine resizes still arrive through
  -- OnSizeChanged.
  LayoutPanel(panel)
  AV.Paint(panel)

  panel:SetScript("OnSizeChanged", function(self) LayoutPanel(self) end)
  panel:SetScript("OnShow", function(self)
    -- A paint asked for while hidden, before the layout that reads it.
    if self._avStale then AV.Paint(self) end
    LayoutPanel(self)
    -- Whether there is another character to pick changes between visits.
    AV.Paint(self)
    CT.RefreshMailList(self)
  end)
  panel:SetScript("OnHide", function(self)
    HideDetail(self)
    RV.FanClose(true)
    if ns.MailMemory and ns.MailMemory.ClosePicker then ns.MailMemory.ClosePicker() end
    -- The arrange mode ends with the tab: the Send tab, the window closing,
    -- the mailbox going away.
    if ns.Arrange and ns.Arrange.LeaveIf then ns.Arrange.LeaveIf(self) end
    -- Alt's marks end with the list: the Send tab, the window closing, the
    -- mailbox going away (RV.Marks).
    RV.Marks.Sync(self)
    -- The bar's next drawing, the list shown again, stands as the list
    -- then is (Core/DividerNotch.lua, DN.Forget).
    if ns.DividerNotch then ns.DividerNotch.Forget(self) end
    -- And its rows take clicks again (RV.ShutArm).
    if self._shut then RV.ShutOff(self) end
  end)

  return panel
end
