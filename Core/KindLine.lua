local _, ns = ...

-------------------------------------------------------------
-- Attach shortcuts: the side rack
--
-- Options > Send tab > Attach shortcuts decides how the kinds in the bags
-- are offered (Core/SendTab.lua, 18b, the Kind section):
--   off    nothing: no "+" after Attachments, no rack
--   menu   the kinds menu under the "+" (the default, nil when saved)
--   rack   the side rack, in the "+"'s place: a square for each group of
--          kinds the bags hold now (Materials, Consumables, Gems and
--          recipes, Unbound gear), against the window, always out on the
--          Send tab; no "+". Saved "rack"; "mats" and "every", the two
--          racks of the 2.2 builds before it, read as the rack.
-- A click on a group's square attaches every stack of every kind under it,
-- as its heading's row in the menu does (Kind.Pick). Resting the pointer on
-- it opens its kinds beside it, away from the window: the menu's own rows
-- (the group's row first, a click on it takes all; then its kinds with
-- their counts; the same tooltips and picks), one list filtered to the one
-- group and moved to the square, kept open so several can be taken. A
-- group that is a single kind on this client (`single`) does not open: its
-- square takes it, and has the kind's tooltip. The open group's square
-- wears the accent's underline; at rest no square is lit.
--
-- Where it stands is the player's (profile.rackPlace, nil = right, from the
-- bottom): any side of the window, from either end of that side or centred on
-- it, growing along the window's edge from its end, or out both ways from
-- the middle, never past the window's corner. Where the screen has no room
-- for it on the side chosen and has room on the opposite one, it stands
-- there, at the same end. Its size is too (profile.rackSize, nil = normal):
-- squares 22 (the tile plate's height) with icons 16; large 28 and 22;
-- extra large 34 and 28. Room 3 to every square, squares 3 apart.
--
-- The join is his f211 pick, a drawer: the strip starts exactly at the
-- window's edge and comes out of it, open toward it, so the window keeps
-- its whole border and nothing of the strip lies over it. The window's own
-- frame, size, minimum, hit area and docking are not touched: the strip is
-- a frame of the Send tab's (it goes with the tab) anchored beside the
-- window. It wears the look in use (KL.Dress): the Postbox style,
-- EllesmereUI and ElvUI each paint it as a drawer of their own lines and a
-- ground a step lighter than the window's, open on whichever side faces the
-- window (Skin.PaintDrawer); the Blizzard look (both games) lays the
-- frame's own metal round it, under the window's (KL.DressBlizzard), on the
-- window's right or left only: above and below it stands on the nearest
-- of those (KL.PLACE's `near`), the choice kept.
--
-- Fed by the kinds menu's own look of the bags (Kind.Fresh, Kind.Look):
-- the same lines, counts, icons, tooltips and picks, no second list. While
-- the rack shows, a change to the bags, the slots or the queue (Kind.Stale)
-- asks for ONE look on the next frame, however many changes the frame
-- brings; hidden, with the Mail tab showing, or with Off or the menu
-- chosen, nothing here runs. The squares are pooled and bound by place; a
-- refresh or a hover makes no table, closure or string. While the pointer
-- is on the rack, or a group's list is open, the squares hold their places
-- and only their counts move (a click must never land on the square that
-- slid under the pointer); the rack is laid out again once both are left.
-------------------------------------------------------------
local KL = {
  -- Across, from the window's edge: the room (from the window's own line,
  -- `lead`, more where the Blizzard look's metal stands out past the
  -- window), the square, room again and the drawer's own lines (`ring`, the
  -- look's line depth). Along: ring and room, the squares, room and ring.
  -- Set by the look and the size (KL.Geometry).
  CELL = 22, GAP = 3, ROOM = 3, ICON = 16,
  ring = 2, lead = 3, width = 30, reach = 30, pad = 5,
  -- Each size's square and icon (profile.rackSize).
  SIZES = { normal = { 22, 16 }, large = { 28, 22 }, xlarge = { 34, 28 } },
  -- The window's title bar, over the tabs (MailboxUI's TITLE_BAR_HEIGHT).
  TITLE = 24,
  -- The square of art a kind's icon is cropped to, as the game's own icons.
  CROP = 0.08,
  -- A square set aside (its group just taken): as the menu draws a row.
  FAINT = 0.4,
  -- A group's list: it opens after the pointer has rested DWELL seconds on
  -- its square, at once where another is open or one closed under QUICK
  -- seconds ago, and closes GRACE seconds after the pointer has left both
  -- the square and the list (the Mail tab's fan's own rule, CollectTab).
  DWELL = 0.25, QUICK = 0.5, GRACE = 0.1,
  armN = 0, fireN = 0, graceN = 0, graceFireN = 0, graceOn = false, closedAt = -10,
  -- The list's rows and padding (Dropdown.Menu's DEFAULT_ROW_HEIGHT and
  -- LIST_PADDING), so its first row stands level with the square, and its
  -- gap from the drawer.
  LIST_ROW = 20, LIST_PAD = 4, LIST_GAP = 2,
  active = false,
  squares = {},
  caps = {},
}
KL.STEP = KL.CELL + KL.GAP
ns.KindLine = KL

-- The twelve places, in the options' order: the side, and where along it
-- the rack starts (start: the top, or the left; end: the bottom, or the
-- right; middle: centred on the side), its words in the options (`word`).
-- `near`: where the Blizzard look, whose metal is laid on the window's
-- right and left only, stands it instead: the side nearest that end.
KL.PLACES = {
  "right-start", "right-middle", "right-end",
  "left-start", "left-middle", "left-end",
  "above-start", "above-middle", "above-end",
  "below-start", "below-middle", "below-end",
}
KL.PLACE = {
  ["right-start"] = { word = "OPT_RACK_RIGHT_START", side = "right", at = "start" },
  ["right-middle"] = { word = "OPT_RACK_RIGHT_MIDDLE", side = "right", at = "middle" },
  ["right-end"] = { word = "OPT_RACK_RIGHT_END", side = "right", at = "end" },
  ["left-start"] = { word = "OPT_RACK_LEFT_START", side = "left", at = "start" },
  ["left-middle"] = { word = "OPT_RACK_LEFT_MIDDLE", side = "left", at = "middle" },
  ["left-end"] = { word = "OPT_RACK_LEFT_END", side = "left", at = "end" },
  ["above-start"] = { word = "OPT_RACK_ABOVE_START", side = "above", at = "start", near = "left-start" },
  ["above-middle"] = { word = "OPT_RACK_ABOVE_MIDDLE", side = "above", at = "middle", near = "right-start" },
  ["above-end"] = { word = "OPT_RACK_ABOVE_END", side = "above", at = "end", near = "right-start" },
  ["below-start"] = { word = "OPT_RACK_BELOW_START", side = "below", at = "start", near = "left-end" },
  ["below-middle"] = { word = "OPT_RACK_BELOW_MIDDLE", side = "below", at = "middle", near = "right-end" },
  ["below-end"] = { word = "OPT_RACK_BELOW_END", side = "below", at = "end", near = "right-end" },
}
KL.OPPOSITE = { right = "left", left = "right", above = "below", below = "above" }
-- The drawer's open side, toward the window.
KL.OPEN = { right = "LEFT", left = "RIGHT", above = "BOTTOM", below = "TOP" }

-------------------------------------------------------------
-- The settings
-------------------------------------------------------------

-- "off", "menu" or "rack"; nil saved (and anything else) is the rack (since
-- 2.2.1; until then the menu, which a player of before keeps:
-- Postbox.lua, SettleRackDefault).
function KL.GetMode()
  local Store = ns.Store
  local v = Store and Store.Get and Store.Get("profile.attachShortcuts")
  if v == "off" or v == "menu" then return v end
  return "rack"
end

function KL.SetMode(mode)
  local Store = ns.Store
  local profile = Store and Store.EnsurePath and Store.EnsurePath("profile")
  if not profile then return end
  if mode == "off" or mode == "menu" then
    profile.attachShortcuts = mode
  else
    profile.attachShortcuts = nil
  end
  KL.Apply()
end

function KL.IsRack()
  return KL.GetMode() == "rack"
end

-- One of KL.PLACES; nil saved (and anything unknown) is right, from the
-- bottom (since 2.2.1; until then from the top).
function KL.GetPlace()
  local Store = ns.Store
  local v = Store and Store.Get and Store.Get("profile.rackPlace")
  if v ~= nil and KL.PLACE[v] then return v end
  return "right-end"
end

function KL.SetPlace(place)
  local Store = ns.Store
  local profile = Store and Store.EnsurePath and Store.EnsurePath("profile")
  if not profile then return end
  if place ~= "right-end" and KL.PLACE[place] then
    profile.rackPlace = place
  else
    profile.rackPlace = nil
  end
  KL.Apply()
end

-- "normal", "large" or "xlarge"; nil saved (and anything else) is normal.
function KL.GetSize()
  local Store = ns.Store
  local v = Store and Store.Get and Store.Get("profile.rackSize")
  if v == "large" or v == "xlarge" then return v end
  return "normal"
end

function KL.SetSize(size)
  local Store = ns.Store
  local profile = Store and Store.EnsurePath and Store.EnsurePath("profile")
  if not profile then return end
  if size == "large" or size == "xlarge" then
    profile.rackSize = size
  else
    profile.rackSize = nil
  end
  KL.Apply()
end

-- A setting moved (its row, a reset): the "+", the menu and the rack as the
-- settings now say, on a Send tab already built. A group's list closes.
function KL.Apply()
  local Kind = ns.SendTab and ns.SendTab.Kind
  if not Kind then return end
  if Kind.menu and KL.GetMode() ~= "menu" then Kind.menu:Close() end
  KL.Shut()
  local key = Kind.key
  if key and key.panel then
    KL.panel = KL.panel or key.panel
    Kind.Place(key.panel)
    ns.SendTab.SyncClear(key.panel)
  end
  if KL.frame then KL.Geometry() end
  KL.Sync()
end

-------------------------------------------------------------
-- Showing and hiding
-------------------------------------------------------------

-- The Send tab shown or hidden (its own OnShow and OnHide).
function KL.PanelShown(panel)
  KL.panel = panel
  if KL.IsRack() then KL.Sync() end
end

function KL.PanelHidden()
  if not KL.active then return end
  KL.active, KL.later = false, false
  KL.Shut()
end

-- On, where the rack is chosen on a Send tab that shows; else off, and
-- nothing of it runs.
function KL.Sync()
  local Kind = ns.SendTab and ns.SendTab.Kind
  local panel = KL.panel or (Kind and Kind.key and Kind.key.panel)
  KL.panel = panel
  local want = (Kind and Kind.key and panel and panel:IsShown() and KL.IsRack()) and true or false
  if want and not KL.frame then want = KL.Build() end
  if want then
    KL.active = true
    KL.Refresh()
  elseif KL.active or KL.frame then
    KL.active, KL.later = false, false
    KL.Shut()
    if KL.frame then KL.frame:Hide() end
  end
  if Kind and Kind.key then Kind.Ink(Kind.key) end
end

-- Something moved what a look would find (Kind.Stale): one look, next frame.
function KL.Stale()
  if KL.queued or not KL.active then return end
  KL.queued = true
  C_Timer.After(0, KL.Run)
end

function KL.Run()
  KL.queued = false
  if KL.active then KL.Refresh() end
end

-- The pointer on the rack, or a group's list open: the squares hold their
-- places.
function KL.Holding()
  local menu = KL.groupMenu
  if menu and menu:IsShown() then return true end
  local f = KL.frame
  return (f and f:IsShown() and f:IsMouseOver()) and true or false
end

-- The pointer left the rack (a square, the strip) or a group's list
-- closed: a layout that waited is made now, a frame later.
function KL.Left()
  if KL.later and KL.active and not KL.Holding() then KL.Stale() end
end

-- One look, and the squares laid out from it. While a mail is with the
-- server (Kind.Busy) a look sees nothing, so the rack stands as it is until
-- the send is settled (its slots' refresh asks again). Held (KL.Holding),
-- the kinds are counted again where they stand, as an open menu's are.
function KL.Refresh()
  local panel = KL.panel
  local Kind = ns.SendTab and ns.SendTab.Kind
  if not (KL.active and panel and Kind and KL.frame) then return end
  -- Nor while the queue is filling the slots, a stack a frame: the pass's
  -- end asks again (Q.FinishFill's refresh), so a sweep costs one look.
  local ST = ns.SendTab
  if Kind.Busy(panel) or (ST.QueuePassActive and ST.QueuePassActive()) then
    KL.later = true
    return
  end
  if KL.Holding() and KL.bound then
    Kind.Look(panel, true)
    KL.Paint()
    if KL.groupMenu then KL.groupMenu:Repaint() end
    KL.later = true
    return
  end
  KL.later = false
  Kind.Fresh(panel)
  KL.Layout()
end

-------------------------------------------------------------
-- Building
-------------------------------------------------------------

-- The window's inset (its title gap and its bottom margin).
function KL.Inset()
  local M = ns.Theme and ns.Theme.Metrics
  return (M and tonumber(M.inset)) or 10
end

function KL.Build()
  local UI = ns.MailboxUI
  local win = UI and UI._frame
  local panel = KL.panel
  local T = ns.Theme
  if not (win and panel and T and T.CreatePlate) then return false end
  local f = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  f:SetSize(KL.width, 2 * KL.pad + KL.CELL)
  -- The gaps are the rack's own: a press there reaches nothing behind it,
  -- and the pointer leaving the strip is heard (KL.Leave).
  f:EnableMouse(true)
  f:SetScript("OnLeave", KL.Leave)
  f:Hide()
  KL.frame, KL.win = f, win
  -- The window's size, heard only while the rack shows (its child): the
  -- count of squares that fit is worked out again, and the rack laid out
  -- again only when that count moved (KL.Resized).
  local gauge = CreateFrame("Frame", nil, f)
  gauge:SetAllPoints(win)
  gauge:SetScript("OnSizeChanged", KL.Resized)
  KL.gauge = gauge
  -- A window let go at the screen's edge: the side the rack stands on.
  if type(win.HookScript) == "function" then win:HookScript("OnDragStop", KL.Moved) end
  -- The drawer opens toward the window: on its right side, open on the left.
  f.__pbDrawerOpen = "LEFT"
  f.__pbDrawerMoved = KL.RingMoved
  KL.Dress(f)
  KL.Geometry()
  return true
end

-- The size's numbers, and the look's for the drawer: the depth of its lines
-- (ring), the room from the window's edge to the squares (lead), its depth
-- out from the window (width), and how far its art reaches past the window
-- (reach, for the side it stands on).
function KL.Geometry()
  local size = KL.SIZES[KL.GetSize()]
  KL.CELL, KL.ICON = size[1], size[2]
  KL.STEP = KL.CELL + KL.GAP
  local f = KL.frame
  local ring, lead, reach
  local metal = KL.metal
  if metal then
    ring, lead = metal.edge, metal.out + KL.ROOM
  elseif KL.look == "blizzard" then
    ring, lead = 2, 2 + KL.ROOM
  else
    ring = tonumber(f and f.__pbDrawerRing) or 0
    lead = KL.ROOM
  end
  local width = lead + KL.CELL + KL.ROOM + ring
  reach = width
  if metal then reach = width + metal.past end
  KL.ring, KL.lead, KL.width, KL.reach = ring, lead, width, reach
  KL.pad = ring + KL.ROOM
end

-- A look's line depth moved (a border, a scale): the squares are seated
-- again where they stand, and the strip laid out again next frame.
function KL.RingMoved()
  if not KL.frame then return end
  KL.Geometry()
  KL.seatAt = nil
  KL.Stale()
end

-- How many squares fit along the window's side, from the tabs' top to the
-- foot of Send mail (the panel's inset and the window's under it), or
-- along its top or foot, its inset twice in from each corner; never more
-- than there are groups.
function KL.Capacity()
  local win, f = KL.win, KL.frame
  local inset = KL.Inset()
  local room
  if f.side == "above" or f.side == "below" then
    room = (win and tonumber((win:GetWidth())) or 0) - 4 * inset
  else
    room = (win and tonumber((win:GetHeight())) or 0) - 2 * inset - (KL.TITLE + inset)
  end
  local n = math.floor((room - 2 * KL.pad + KL.GAP) / KL.STEP)
  local G = ns.SendTab.Kind.GROUPS
  if n > #G then n = #G end
  return (n > 1) and n or 1
end

-- (A centred rack is placed again too: its half unit, KL.Place.)
function KL.Resized()
  if not KL.active then return end
  if KL.frame.at == "middle" then KL.Place() end
  if KL.Capacity() ~= KL.cap then KL.Stale() end
end

function KL.Moved()
  if KL.active and KL.frame and KL.frame:IsShown() then
    KL.Place()
    KL.Seat()
    KL.Ground()
  end
end

-- Units from the window's edge to the screen's on `side`, in the window's
-- units; nil where either cannot be read.
function KL.Room(side)
  local win, screen = KL.win, UIParent
  if not (win and screen) then return nil end
  local v, edge
  if side == "right" then
    v, edge = win:GetRight(), screen:GetRight()
  elseif side == "left" then
    v, edge = win:GetLeft(), 0
  elseif side == "above" then
    v, edge = win:GetTop(), screen:GetTop()
  else
    v, edge = win:GetBottom(), 0
  end
  if type(v) ~= "number" or type(edge) ~= "number" then return nil end
  if issecretvalue and (issecretvalue(v) or issecretvalue(edge)) then return nil end
  if side == "left" or side == "below" then return v end
  local k = (screen:GetEffectiveScale() or 1) / (win:GetEffectiveScale() or 1)
  return edge * k - v
end

-- -> the side and the end the rack stands at now: the place chosen (in the
-- Blizzard look, never above or below: its `near`), on the opposite side
-- where the screen has no room for it on that one and has room there.
function KL.Where()
  local p = KL.PLACE[KL.GetPlace()]
  if KL.look == "blizzard" and p.near then p = KL.PLACE[p.near] end
  local side = p.side
  local room = KL.Room(side)
  if room and room < KL.reach then
    local other = KL.OPPOSITE[side]
    local there = KL.Room(other)
    if there and there >= KL.reach then side = other end
  end
  return side, p.at
end

-- The strip starts exactly at the window's edge (no overlap: the window's
-- border is never under or over it), on the side it stands on, at its end
-- of that side or centred on it: on the right or left from the tabs' top,
-- or up from the foot of Send mail; above or below from the window's
-- inset twice in from either corner. A move to another side turns the
-- drawer (its open side toward the window); the squares are seated again
-- from the new side and end (KL.Seat).
function KL.Place()
  local f, win = KL.frame, KL.win
  local side, at = KL.Where()
  local inset = KL.Inset()
  local top, foot = -(KL.TITLE + inset), 2 * inset
  -- Centred, half a unit off where the run and the strip differ by an odd
  -- number of units, so its edges stand on whole units as an end's do.
  local nudge = 0
  if at == "middle" then
    local run
    if side == "above" or side == "below" then
      run = (tonumber((win:GetWidth())) or 0) - (f.w or 0)
    else
      run = (tonumber((win:GetHeight())) or 0) + top - foot - (f.h or 0)
    end
    nudge = (math.floor(run + 0.5) % 2) / 2
  end
  if f.side == side and f.at == at and f.top == top and f.foot == foot and f.nudge == nudge then return end
  local turned = f.side ~= side
  f.side, f.at, f.top, f.foot, f.nudge = side, at, top, foot, nudge
  f:ClearAllPoints()
  if side == "right" then
    if at == "start" then
      f:SetPoint("TOPLEFT", win, "TOPRIGHT", 0, top)
    elseif at == "end" then
      f:SetPoint("BOTTOMLEFT", win, "BOTTOMRIGHT", 0, foot)
    else
      f:SetPoint("LEFT", win, "RIGHT", 0, (top + foot) / 2 + nudge)
    end
  elseif side == "left" then
    if at == "start" then
      f:SetPoint("TOPRIGHT", win, "TOPLEFT", 0, top)
    elseif at == "end" then
      f:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", 0, foot)
    else
      f:SetPoint("RIGHT", win, "LEFT", 0, (top + foot) / 2 + nudge)
    end
  elseif side == "above" then
    if at == "start" then
      f:SetPoint("BOTTOMLEFT", win, "TOPLEFT", foot, 0)
    elseif at == "end" then
      f:SetPoint("BOTTOMRIGHT", win, "TOPRIGHT", -foot, 0)
    else
      f:SetPoint("BOTTOM", win, "TOP", nudge, 0)
    end
  else
    if at == "start" then
      f:SetPoint("TOPLEFT", win, "BOTTOMLEFT", foot, 0)
    elseif at == "end" then
      f:SetPoint("TOPRIGHT", win, "BOTTOMRIGHT", -foot, 0)
    else
      f:SetPoint("TOP", win, "BOTTOM", nudge, 0)
    end
  end
  if turned then
    f.__pbDrawerOpen = KL.OPEN[side]
    KL.Turn()
  end
end

-- The drawer turned to another side of the window: its look painted open
-- toward the window there.
function KL.Turn()
  local f = KL.frame
  if KL.look == "blizzard" then
    KL.metalAt = nil
  else
    local skin = ns.Skin
    if skin and type(skin.PaintDrawer) == "function" then pcall(skin.PaintDrawer, f) end
  end
end

-- Every square of the pool seated again where the geometry moved (a side,
-- an end, a size, a ring), each in its own place.
function KL.Seat()
  local f = KL.frame
  if KL.seatSide == f.side and KL.seatAt == f.at and KL.seatCell == KL.CELL
     and KL.seatLead == KL.lead and KL.seatPad == KL.pad then
    return
  end
  KL.seatSide, KL.seatAt, KL.seatCell, KL.seatLead, KL.seatPad = f.side, f.at, KL.CELL, KL.lead, KL.pad
  local squares = KL.squares
  for i = 1, #squares do KL.SeatOne(squares[i], i) end
end

-- Square `i` in its place: across, the room from the window's edge on the
-- side toward the window; along, the `i`th from the end the rack is
-- anchored by (from the top, or the left, where it is centred).
function KL.SeatOne(sq, i)
  local f = KL.frame
  local cell = KL.CELL
  if sq.cell ~= cell then
    sq.cell = cell
    sq:SetSize(cell, cell)
    local inset = (cell - KL.ICON) / 2
    local icon = sq.Icon
    icon:ClearAllPoints()
    icon:SetPoint("TOPLEFT", sq, "TOPLEFT", inset, -inset)
    icon:SetPoint("BOTTOMRIGHT", sq, "BOTTOMRIGHT", -inset, inset)
  end
  local side, along = f.side, KL.pad + (i - 1) * KL.STEP
  sq:ClearAllPoints()
  if side == "right" or side == "left" then
    local x = (side == "right") and KL.lead or (KL.ring + KL.ROOM)
    if f.at == "end" then
      sq:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, along)
    else
      sq:SetPoint("TOPLEFT", f, "TOPLEFT", x, -along)
    end
  else
    local y = (side == "below") and KL.lead or (KL.ring + KL.ROOM)
    if f.at == "end" then
      sq:SetPoint("TOPRIGHT", f, "TOPRIGHT", -along, -y)
    else
      sq:SetPoint("TOPLEFT", f, "TOPLEFT", along, -y)
    end
  end
end

-- Square `i` of the pool, made the first time it is asked for, standing in
-- its place in the rack for good (-> the square, and whether it is new).
function KL.Square(i)
  local sq = KL.squares[i]
  if sq then return sq, false end
  sq = ns.Theme.CreatePlate(KL.frame, "tile")
  sq:SetText("")
  sq:RegisterForClicks("LeftButtonUp")
  -- Its pointer scripts are the plate's own, with the rack's after them.
  sq:HookScript("OnEnter", KL.Enter)
  sq:HookScript("OnLeave", KL.Leave)
  local icon = sq:CreateTexture(nil, "ARTWORK", nil, 2)
  icon:SetTexCoord(KL.CROP, 1 - KL.CROP, KL.CROP, 1 - KL.CROP)
  sq.Icon = icon
  local count = ns.Theme.CreateText(sq, "numberSmall")
  count:SetPoint("BOTTOMRIGHT", sq, "BOTTOMRIGHT", 0, 1)
  count:SetJustifyH("RIGHT")
  count:Hide()
  sq.Count = count
  -- Its group's list open: the accent's underline, as on a lit key's plate.
  local mark = sq:CreateTexture(nil, "ARTWORK", nil, 3)
  mark:SetHeight(2)
  mark:SetPoint("BOTTOMLEFT", sq, "BOTTOMLEFT", 1, 1)
  mark:SetPoint("BOTTOMRIGHT", sq, "BOTTOMRIGHT", -1, 1)
  mark:Hide()
  sq.Mark = mark
  -- The menu id of the group it stands for (Kind.Of): its pick and, for a
  -- group of one kind, its tooltip are the menu's own (Kind.Pick,
  -- Kind.RowTip).
  sq.item = { id = 0 }
  sq:SetScript("OnClick", KL.Click)
  KL.squares[i] = sq
  KL.SeatOne(sq, i)
  return sq, true
end

-------------------------------------------------------------
-- Laying out
-------------------------------------------------------------

-- How many stacks (gear: items) a square counts, its number on it.
function KL.Count(sq, n)
  if sq.n == n then return end
  sq.n = n
  if n > 0 then
    sq.Count:SetText(n)
    sq.Count:Show()
  else
    sq.Count:Hide()
  end
end

-- A square whose group is gone for now (just taken, the rack held): faint,
-- as the menu draws a row with nothing left to take.
function KL.Faint(sq, off)
  if sq.faint == off then return end
  sq.faint = off
  sq.Icon:SetDesaturated(off)
  sq.Icon:SetAlpha(off and KL.FAINT or 1)
end

-- The open group's square: the underline in the accent and the plate held
-- lit; else neither.
function KL.Mark(sq, on)
  if sq.lit == on then return end
  sq.lit = on
  sq.Mark:SetShown(on)
  if on then
    local r, g, b = ns.Theme.GetAccentTone("mark")
    sq.Mark:SetColorTexture(r or 1, g or 0.82, b or 0, 1)
    sq:LockHighlight()
  else
    sq:UnlockHighlight()
  end
end

-- Square `i` bound to a group.
function KL.Bind(i, group, id)
  local sq, new = KL.Square(i)
  if new then KL.made = true end
  sq.on, sq.group = true, group
  sq.item.id = id
  local file = group.icon
  if sq.file ~= file then
    sq.file = file
    sq.Icon:SetTexture(file)
  end
  local count = group.stacks or 0
  KL.Count(sq, count)
  KL.Faint(sq, count == 0)
  if not sq:IsShown() then sq:Show() end
  return i
end

-- The counts again where the squares stand (a held rack).
function KL.Paint()
  local squares = KL.squares
  for i = 1, #squares do
    local sq = squares[i]
    if sq.on then
      local count = sq.group.stacks or 0
      KL.Count(sq, count)
      KL.Faint(sq, count == 0)
    end
  end
end

-- The rack from the look in force: a square for each group the bags hold,
-- in the menu's order from the end the rack starts at, the strip as long as
-- them; no square, no strip.
function KL.Layout()
  local f = KL.frame
  local Kind = ns.SendTab.Kind
  local G = Kind.GROUPS
  -- The side and end first: the squares' places and how many fit follow.
  KL.Place()
  KL.Seat()
  local cap = KL.Capacity()
  KL.cap = cap
  local squares = KL.squares
  for i = 1, #squares do squares[i].on = false end
  KL.made = false
  local n = 0
  local STEP = Kind.STEP
  for g = 1, #G do
    local group = G[g]
    if not group.off and n < cap then n = KL.Bind(n + 1, group, g * STEP) end
  end
  for i = 1, #squares do
    if not squares[i].on then squares[i]:Hide() end
  end
  KL.bound = n > 0
  if n == 0 then
    f:Hide()
    return
  end
  local len = 2 * KL.pad + n * KL.CELL + (n - 1) * KL.GAP
  local w, h = KL.width, len
  if f.side == "above" or f.side == "below" then w, h = len, KL.width end
  if f.w ~= w or f.h ~= h then
    f.w, f.h = w, h
    f:SetSize(w, h)
    if f.at == "middle" then KL.Place() end
  end
  KL.Ground()
  f:Show()
  -- New squares wear the look: the skins dress what a walk finds.
  if KL.made then
    KL.made = false
    local T = ns.Theme
    if T and T.SkinChanged then T.SkinChanged() end
    local skin = ns.Skin
    if skin and skin.Refresh then pcall(skin.Refresh, f) end
  end
end

-------------------------------------------------------------
-- Clicks, rests and tooltips
-------------------------------------------------------------

-- A modifier held: a click on the rack does nothing (it is not an item, so
-- the game's item rules have nothing for it either).
function KL.Modified()
  local held = IsModifierKeyDown
  return type(held) == "function" and held() and true or false
end

-- A square: every stack of every kind in its group, as the menu's heading
-- row picks it (Kind.Pick); a modified click does nothing. An open list
-- stays, its rows counted again.
function KL.Click(sq, button)
  if button ~= "LeftButton" or KL.Modified() then return end
  local Kind = ns.SendTab and ns.SendTab.Kind
  if not Kind or sq.n == 0 then return end
  Kind.Pick(sq.item.id)
  KL.Picked()
end

-- After a pick: the counts where they stand, the rack laid out again once
-- the pointer has left it and its list.
function KL.Picked()
  KL.Paint()
  if KL.groupMenu then KL.groupMenu:Repaint() end
  KL.later = true
end

-- Whether a kinds tooltip stands on its owner's left (Kind.TipShow): beside
-- a rack on the window's left, away from it; elsewhere as the screen has
-- room.
function KL.TipLeft()
  local f = KL.frame
  return (f and f.side == "left") and true or false
end

-- The pointer on a square. A group of one kind has its tooltip, as the
-- menu's row; any other opens its list after a rest (KL.FanDue), or at once
-- where a list is open or one closed a moment ago, and shows no tooltip of
-- its own: its list is what it would say.
function KL.Enter(sq)
  local Kind = ns.SendTab and ns.SendTab.Kind
  if not (Kind and sq.on) then return end
  if sq.group.single then
    Kind.RowTip(sq, sq.item, KL.TipLeft())
    return
  end
  if KL.openSq == sq then
    KL.graceOn = false
    return
  end
  local menu = KL.groupMenu
  if (menu and menu:IsShown()) or GetTime() - KL.closedAt < KL.QUICK then
    KL.OpenGroup(sq)
    return
  end
  KL.armSq = sq
  KL.armN = KL.armN + 1
  C_Timer.After(KL.DWELL, KL.FanDue)
end

-- The pointer left a square or the strip: its rest is over, an open list's
-- grace begins.
function KL.Leave(sq)
  if sq and sq.group and sq.group.single then GameTooltip:Hide() end
  if sq and KL.armSq == sq then KL.armSq = nil end
  KL.Leaving()
  KL.Left()
end

-- The rest is over: the list opens if the pointer is still on the square it
-- rested on. Only the last rest's timer counts.
function KL.FanDue()
  KL.fireN = KL.fireN + 1
  if KL.fireN ~= KL.armN then return end
  local sq = KL.armSq
  KL.armSq = nil
  if not (sq and sq.on and KL.active and sq:IsVisible() and sq:IsMouseOver()) then return end
  KL.OpenGroup(sq)
end

-- The pointer left the open square or its list: it closes GRACE later
-- unless the pointer is on either by then.
function KL.Leaving()
  if not KL.openSq then return end
  KL.graceOn = true
  KL.graceN = KL.graceN + 1
  C_Timer.After(KL.GRACE, KL.FanGrace)
end

function KL.FanGrace()
  KL.graceFireN = KL.graceFireN + 1
  if KL.graceFireN ~= KL.graceN or not (KL.graceOn and KL.openSq) then return end
  local list = KL.list
  if KL.openSq:IsMouseOver() or (list and list:IsShown() and list:IsMouseOver()) then
    KL.graceOn = false
    return
  end
  KL.Shut()
end

-- The group's list closed, by whatever closed it: the setting, the Send tab
-- hiding, a press elsewhere (the menu's own, GLOBAL_MOUSE_DOWN only while it
-- is open), Escape, or the pointer gone.
function KL.Shut()
  KL.armSq, KL.graceOn = nil, false
  local menu = KL.groupMenu
  if menu and menu:IsShown() then menu:Close() end
end

-------------------------------------------------------------
-- A group's list: the menu's rows for one group
-------------------------------------------------------------

-- Its rows: the kinds menu's places (Kind.Menu's ids), each shown only for
-- the open group; the rest of the menu's hooks are its own (Kind.Icon,
-- Kind.Off), and a row's tooltip stands beside it away from the rack.
function KL.GroupCaption(item)
  local Kind = ns.SendTab.Kind
  if Kind.Of(item.id) ~= KL.openGroup then return nil end
  return Kind.Caption(item)
end

function KL.GroupTip(row, item)
  ns.SendTab.Kind.RowTip(row, item, KL.TipLeft())
end

function KL.GroupLeave()
  GameTooltip:Hide()
  KL.Leaving()
end

function KL.GroupPick(id)
  ns.SendTab.Kind.Pick(id)
  KL.Picked()
end

function KL.GroupOpened()
  if KL.openSq then KL.Mark(KL.openSq, true) end
end

-- Shut (not while it moves from one square to another): its square unlit,
-- and a layout that waited is made.
function KL.GroupClosed()
  if KL.switching then return end
  local sq = KL.openSq
  if sq then KL.Mark(sq, false) end
  KL.openSq, KL.openGroup = nil, nil
  KL.closedAt = GetTime()
  KL.Left()
end

-- Beside the open square, away from the window, its first row level with
-- the square (Dropdown.Menu's opts.place, called each time it opens); kept
-- on the screen by the list's own clamp. Its own leave is heard too: the
-- pointer can leave the list from its padding, past every row.
function KL.PlaceList(list)
  KL.list = list
  if not list.__pbRack then
    list.__pbRack = true
    list:HookScript("OnLeave", KL.Leaving)
  end
  local sq, f = KL.openSq, KL.frame
  if not sq then
    list:SetPoint("TOPLEFT", f, "TOPRIGHT", 0, 0)
    return
  end
  local metal = KL.metal
  local gap = KL.ROOM + KL.ring + KL.LIST_GAP + (metal and metal.past or 0)
  local side = f.side
  if side == "right" then
    list:SetPoint("TOPLEFT", sq, "TOPRIGHT", gap, KL.LIST_PAD - (KL.CELL - KL.LIST_ROW) / 2)
  elseif side == "left" then
    list:SetPoint("TOPRIGHT", sq, "TOPLEFT", -gap, KL.LIST_PAD - (KL.CELL - KL.LIST_ROW) / 2)
  elseif side == "below" then
    list:SetPoint("TOPLEFT", sq, "BOTTOMLEFT", -KL.LIST_PAD, -gap)
  else
    list:SetPoint("BOTTOMLEFT", sq, "TOPLEFT", -KL.LIST_PAD, gap)
  end
end

-- The list, made the first time and again, larger, only when a group has
-- more kinds than it has rows for (as Kind.Menu grows its own). The rack's
-- strip is its owner: a press on the rack is not a press elsewhere.
function KL.GroupMenu()
  local Kind = ns.SendTab.Kind
  local G = Kind.GROUPS
  local grow = KL.groupMenu == nil
  for g = 1, #G do
    if #G[g].lines > (KL.caps[g] or 0) then grow = true end
  end
  if not grow then return KL.groupMenu end
  local D = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
  if not (D and type(D.Menu) == "function") then return nil end
  if KL.groupMenu then
    KL.switching = true
    KL.groupMenu:Close()
    KL.switching = false
  end
  local items = {}
  for g = 1, #G do
    local cap = math.max(G[g].cap or 0, #G[g].lines + ((g == 1) and Kind.ROWS or 0))
    KL.caps[g] = cap
    local base = g * Kind.STEP
    items[#items + 1] = { id = base, name = "", heading = true, pick = true }
    for i = 1, cap do items[#items + 1] = { id = base + i, name = "" } end
  end
  KL.groupOpts = KL.groupOpts or {
    keepOpen = true,
    caption = KL.GroupCaption,
    icon = Kind.Icon,
    disabled = Kind.Off,
    onPick = KL.GroupPick,
    onEnter = KL.GroupTip,
    onLeave = KL.GroupLeave,
    onOpen = KL.GroupOpened,
    onClose = KL.GroupClosed,
    place = KL.PlaceList,
  }
  KL.groupMenu = D.Menu(KL.frame, items, KL.groupOpts)
  return KL.groupMenu
end

-- Square `sq`'s group's list open beside it; one open beside another square
-- moves to this one.
function KL.OpenGroup(sq)
  local menu = KL.GroupMenu()
  if not menu then return end
  local was = KL.openSq
  if was == sq and menu:IsShown() then return end
  GameTooltip:Hide()
  if menu:IsShown() then
    KL.switching = true
    menu:Close()
    KL.switching = false
  end
  if was and was ~= sq then KL.Mark(was, false) end
  KL.openSq, KL.openGroup, KL.graceOn = sq, sq.group, false
  menu:Toggle()
  if not menu:IsShown() then
    KL.Mark(sq, false)
    KL.openSq, KL.openGroup = nil, nil
  end
end

-------------------------------------------------------------
-- The options' pictures (Options > Send tab, Attach shortcuts and Rack
-- position: Dropdown's paintArt, on each open of the list)
-------------------------------------------------------------

-- `item.icon.art`: "key", the "+" key itself as the Send tab draws it (the
-- house's segment plate, lit, its "+" two bars painted with the plate:
-- Kind.Fit, Kind.Mirror); "rack", the window with the rack where it stands
-- now; "place", the window with the rack at `item.icon.place`. A window is
-- an outline of the house's chrome, the rack a bar of the accent, both of
-- Postbox's own white tile, made once on the row's art holder.
function KL.PaintArt(holder, item, size)
  local spec = item and item.icon
  if type(spec) ~= "table" then return end
  if spec.art == "key" then return KL.KeyArt(holder, size) end
  local place = (spec.art == "rack") and KL.GetPlace() or spec.place
  KL.PlaceArt(holder, size, KL.PLACE[place] or KL.PLACE["right-start"])
end

function KL.KeyArt(holder, size)
  local Kind = ns.SendTab and ns.SendTab.Kind
  local T = ns.Theme
  if not (Kind and T and T.CreatePlate) then return end
  local key = holder.pbKey
  if not key then
    key = T.CreatePlate(holder, "segment")
    key:SetText("")
    key:EnableMouse(false)
    local plus = { key = key }
    for i = 1, 2 do
      local bar = key:CreateTexture(nil, "OVERLAY")
      bar:SetTexture("Interface\\AddOns\\Postbox\\Media\\white8x8.tga")
      if bar.SetSnapToPixelGrid then bar:SetSnapToPixelGrid(true) end
      if bar.SetTexelSnappingBias then bar:SetTexelSnappingBias(0) end
      plus[i] = bar
    end
    key.Plus = plus
    local fs = key.Text
    if fs and Kind.Mirror then
      Kind.TextColor = Kind.TextColor or fs.SetTextColor
      fs.__pbPlus = plus
      fs.SetTextColor = Kind.Mirror
    end
    key:SetPoint("CENTER", holder, "CENTER", 0, 0)
    holder.pbKey = key
  end
  Kind.Fit(key, size - 2)
  T.SetPlateSelected(key, true)
  local fs = key.Text
  if fs and Kind.Mirror then
    local r, g, b, a = fs:GetTextColor()
    Kind.Mirror(fs, r or 1, g or 1, b or 1, a)
  end
end

KL.WHITE = "Interface\\AddOns\\Postbox\\Media\\white8x8.tga"

function KL.PlaceArt(holder, size, p)
  local T = ns.Theme
  local art = holder.pbPlace
  if not art then
    art = {}
    for i = 1, 5 do
      local t = holder:CreateTexture(nil, "ARTWORK")
      t:SetTexture(KL.WHITE)
      if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(true) end
      art[i] = t
    end
    holder.pbPlace = art
  end
  -- In units of a 16 square: the window 3 to 13 each way, a line 1 thick;
  -- the rack 2 deep against it, 4 long, from an end of the window's inside
  -- (4 to 12) or in its middle.
  local u = size / 16
  local lo, hi = 3 * u, 13 * u
  for i = 1, 4 do art[i]:ClearAllPoints() end
  art[1]:SetPoint("TOPLEFT", holder, "TOPLEFT", lo, -lo)
  art[1]:SetSize(hi - lo, u)
  art[2]:SetPoint("TOPLEFT", holder, "TOPLEFT", lo, -(hi - u))
  art[2]:SetSize(hi - lo, u)
  art[3]:SetPoint("TOPLEFT", holder, "TOPLEFT", lo, -(lo + u))
  art[3]:SetSize(u, hi - lo - 2 * u)
  art[4]:SetPoint("TOPLEFT", holder, "TOPLEFT", hi - u, -(lo + u))
  art[4]:SetSize(u, hi - lo - 2 * u)
  for i = 1, 4 do
    if T and T.FillChrome then T.FillChrome(art[i], 0.7) else art[i]:SetVertexColor(0.6, 0.6, 0.6, 1) end
    art[i]:Show()
  end
  local a = 4 * u
  if p.at == "middle" then a = 6 * u elseif p.at == "end" then a = 8 * u end
  local bar = art[5]
  bar:ClearAllPoints()
  if p.side == "right" then
    bar:SetPoint("TOPLEFT", holder, "TOPLEFT", hi, -a)
    bar:SetSize(2 * u, 4 * u)
  elseif p.side == "left" then
    bar:SetPoint("TOPLEFT", holder, "TOPLEFT", lo - 2 * u, -a)
    bar:SetSize(2 * u, 4 * u)
  elseif p.side == "above" then
    bar:SetPoint("TOPLEFT", holder, "TOPLEFT", a, -(lo - 2 * u))
    bar:SetSize(4 * u, 2 * u)
  else
    bar:SetPoint("TOPLEFT", holder, "TOPLEFT", a, -hi)
    bar:SetSize(4 * u, 2 * u)
  end
  if T and T.FillColor then T.FillColor(bar, "accent") else bar:SetVertexColor(1, 0.82, 0, 1) end
  bar:Show()
end

-------------------------------------------------------------
-- The look: a drawer that comes out of the window
-------------------------------------------------------------

-- Once, when the strip is made, by the look the window was dressed in. The
-- Postbox style, EllesmereUI and ElvUI paint it themselves (Skin.PaintDrawer:
-- its own lines on top, outer side and foot, a ground a step lighter than
-- the window's, at its opacity), and keep it on their windows' list so a
-- change of the border, the opacity, the colors or the scale repaints it
-- with the window (ElvUI keeps no such list: KL.Ground paints it again at
-- each layout). Anything else is the Blizzard look.
function KL.Dress(f)
  local by, skin = ns.SkinAppliedBy, ns.Skin
  if (by == "postbox" or by == "ellesmereui" or by == "elvui")
     and skin and type(skin.PaintDrawer) == "function" and pcall(skin.PaintDrawer, f) then
    if type(skin._windows) == "table" then skin._windows[f] = true end
    KL.look = by
    return
  end
  KL.look = "blizzard"
  KL.DressBlizzard(f)
end

-- The Blizzard look (retail and WoW Forever): his f211 A18 pick, "The
-- frame's metal, tucked under". The window's metal frame stays whole and
-- the drawer comes out from under it: the frame's own pieces, as the
-- window's are laid (Skin_Blizzard's Parts.SeatFrame: the metal's inner
-- edge EDGE in from the drawer's side), on an art frame one level below the
-- window, so wherever the two meet the window's metal is on top. Down the
-- outer side the frame's side edge; along the foot its foot corner (and
-- foot edge where the corner is short), and the same turned over along the
-- top; the top and foot run on under the window's metal. The game's darker
-- marble inside, from where the window's rock ends to under the drawer's
-- metal, at the window's Background opacity. All the game's own art, by
-- atlas name, as the window's.
--
-- Every piece shows the same thin dark rim outside its metal that the
-- window's side edge has (his f211 note): the frame's foot carries a deeper
-- shadow than its sides, so the foot pieces are cropped to the side's
-- depth past the metal (`foot.crop`; WoW Forever's 5 of its 100), and so
-- are the top ones, which turned over would otherwise carry it above the
-- drawer; the marble ends under the metal, never outside it; retail's side
-- edge is cropped of its faintest tail (`crop`, under 0.12 alpha) so
-- nothing passes the 32 units the game leaves.
--
-- Per client, keyed as Skin_Blizzard's METAL by the side piece's own width,
-- for the drawer on the window's right (R) and on its left (L): out, how
-- far the window's metal stands out past its edge (the squares keep their
-- room from it); under, how far the drawer's top and foot run under the
-- window's metal; ground, where the window's rock ends (the marble starts
-- there); u, how far the marble runs under the drawer's own side metal;
-- blank, the units of empty art on the side piece's outer side.
-- Measured from each client's art (2 texels a unit) and the window's own
-- seat. A client whose art was not measured keeps the game's inset panel
-- (KL.DressInset).
KL.METAL = {
  [75] = {
    R = { out = 0, under = 3, ground = 2, u = 1, crop = 2.5, blank = 0 },
    L = { out = 0, under = 2.5, ground = 2, u = 1.5, crop = 0, blank = 12 },
    foot = { u = 1, crop = 0 },
  },
  [95] = {
    R = { out = 3, under = 0, ground = 0, u = 2, crop = 0, blank = 0 },
    L = { out = 3, under = 0, ground = 0, u = 2, crop = 0, blank = 10 },
    foot = { u = 2, crop = 5 },
  },
}
KL.MARBLE = "Interface\\FrameGeneral\\UI-Background-Marble"
KL.PIECES = {
  R = { side = "!UI-Frame-Metal-EdgeRight", corner = "UI-Frame-Metal-CornerBottomRight" },
  L = { side = "!UI-Frame-Metal-EdgeLeft", corner = "UI-Frame-Metal-CornerBottomLeft" },
  foot = "_UI-Frame-Metal-EdgeBottom",
}

local function HasAtlas(name)
  local T = ns.Theme
  return T and type(T.AtlasExists) == "function" and T.AtlasExists(name) or false
end

function KL.DressBlizzard(f)
  local B = ns.BlizzardSkin
  local win = KL.win
  local m, edge, key
  if B and type(B.FrameMetal) == "function" and type(B.AtlasSize) == "function" then m, edge, key = B.FrameMetal() end
  local spec = key and KL.METAL[key]
  local pieces = KL.PIECES
  local ok = m and spec and edge and win and win.__pbBlizzFrame and HasAtlas(pieces.foot)
  if ok then
    local names = { pieces.R.side, pieces.R.corner, pieces.L.side, pieces.L.corner, pieces.foot }
    for i = 1, #names do
      if not (HasAtlas(names[i]) and B.AtlasSize(names[i])) then ok = false end
    end
  end
  if not ok then return KL.DressInset(f) end
  -- The art one level below the window (KL.Ground keeps it there): the
  -- strip itself, its squares and their clicks stay where they were.
  local art = CreateFrame("Frame", nil, f)
  art:SetAllPoints(f)
  art:EnableMouse(false)
  local marble = art:CreateTexture(nil, "BACKGROUND", nil, -8)
  marble:SetTexture(KL.MARBLE, "REPEAT", "REPEAT")
  marble:SetHorizTile(true)
  marble:SetVertTile(true)
  KL.marble = marble
  local t = {}
  -- 1 the foot corner, 2 the top corner (turned over), 3 the foot edge,
  -- 4 the top edge (turned over), 5 the side edge.
  for i = 1, 5 do t[i] = art:CreateTexture(nil, "BORDER", nil, (i <= 2) and 2 or 1) end
  KL.metalArt, KL.metalTex = art, t
  -- How far past the strip's outer side its art reaches, on either side:
  -- the side piece's outer side, less its crop or the blank art on its
  -- outer side, whichever is more.
  local past = 0
  for s = 1, 2 do
    local side = (s == 1) and spec.R or spec.L
    local p = ((s == 1) and m.right or m.left) - edge - math.max(side.crop, side.blank)
    if p > past then past = p end
  end
  KL.metal = { m = m, edge = edge, spec = spec, out = spec.R.out, past = past }
end

-- One piece of the metal, laid over [x0, x1] x [y0, y1] of the strip
-- (units, y down from its top) with its art's [l, r] x [t, b]; a piece left
-- with no room is hidden. Reset to `name` only when that moved.
function KL.Piece(tex, name, tile, x0, x1, y0, y1, l, r, t, b)
  if x1 - x0 <= 0 or y1 - y0 <= 0 then
    tex:Hide()
    return
  end
  if tex.name ~= name or tex.tile ~= tile then
    tex.name, tex.tile = name, tile
    tex:SetAtlas(name, false)
    tex:SetTexCoord(0, 1, 0, 1)
    tex:SetVertTile(tile)
  end
  local f = KL.frame
  tex:ClearAllPoints()
  tex:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -y0)
  tex:SetSize(x1 - x0, y1 - y0)
  if not tile then tex:SetTexCoord(l, r, t, b) end
  tex:Show()
end

-- Across, `s` counts outward from the window's edge: the strip's x for
-- [s0, s1] (on the window's left, its width less `s`), and the art's own
-- [l, r] for a piece whose outer side is at `outer` and `aw` wide (the left
-- pieces' art runs outward from its right to its left).
function KL.SpanX(left, w, s0, s1)
  if left then return w - s1, w - s0 end
  return s0, s1
end

function KL.SpanU(left, s0, s1, outer, aw)
  local a0, a1 = (s0 - (outer - aw)) / aw, (s1 - (outer - aw)) / aw
  if left then return 1 - a1, 1 - a0 end
  return a0, a1
end

-- The metal laid for the strip's size and side, made again only when one
-- of them moved (a compare at each layout).
function KL.LayMetal()
  local f, M = KL.frame, KL.metal
  local w, h = KL.width, f.h or 0
  local left = f.side == "left"
  if KL.metalAt == h and KL.metalW == w and KL.metalLeft == left then return end
  KL.metalAt, KL.metalW, KL.metalLeft = h, w, left
  local B = ns.BlizzardSkin
  local m, edge, spec = M.m, M.edge, M.spec
  local side = left and spec.L or spec.R
  local names = left and KL.PIECES.L or KL.PIECES.R
  local foot = spec.foot
  local mSide = left and m.left or m.right
  local sw = B.AtlasSize(names.side)
  local cw, ch = B.AtlasSize(names.corner)
  local fw, fh = B.AtlasSize(KL.PIECES.foot)
  local inner = w - edge
  local po = inner + mSide
  local topIn, footIn = edge, h - edge
  local pb, pt = footIn + m.bottom, topIn - m.bottom
  local mid = (pt + pb) / 2
  local tex = KL.metalTex
  -- The corners: the foot corner, and turned over along the top.
  local s0, s1 = math.max(-side.under, po - cw), po - side.crop
  local x0, x1 = KL.SpanX(left, w, s0, s1)
  local l, r = KL.SpanU(left, s0, s1, po, cw)
  local y0, y1 = math.max(pb - ch, mid), pb - foot.crop
  KL.Piece(tex[1], names.corner, false, x0, x1, y0, y1, l, r, (y0 - (pb - ch)) / ch, (y1 - (pb - ch)) / ch)
  y0, y1 = pt + foot.crop, math.min(pt + ch, mid)
  KL.Piece(tex[2], names.corner, false, x0, x1, y0, y1, l, r, (ch - (y0 - pt)) / ch, (ch - (y1 - pt)) / ch)
  -- The foot and top edges, from under the window's metal to the corners.
  s0, s1 = -side.under, po - cw
  x0, x1 = KL.SpanX(left, w, s0, s1)
  local span = math.min(1, (s1 - s0) / fw)
  y0, y1 = pb - fh, pb - foot.crop
  KL.Piece(tex[3], KL.PIECES.foot, false, x0, x1, y0, y1, 0, span, 0, (fh - foot.crop) / fh)
  y0, y1 = pt + foot.crop, pt + fh
  KL.Piece(tex[4], KL.PIECES.foot, false, x0, x1, y0, y1, 0, span, (fh - foot.crop) / fh, 0)
  -- The side edge between the corners: tiled down as the window's, whole;
  -- where its outer tail is cropped (retail), its plain line drawn once
  -- over the run, from just inside its metal.
  y0, y1 = pt + ch, pb - ch
  if side.crop > 0 then
    s0, s1 = inner - 3, po - side.crop
    x0, x1 = KL.SpanX(left, w, s0, s1)
    l, r = KL.SpanU(left, s0, s1, po, sw)
    KL.Piece(tex[5], names.side, false, x0, x1, y0, y1, l, r, 0, 1)
  else
    x0, x1 = KL.SpanX(left, w, po - sw, po)
    KL.Piece(tex[5], names.side, true, x0, x1, y0, y1)
  end
  -- The marble: from where the window's rock ends to under the drawer's
  -- metal on its three sides.
  x0, x1 = KL.SpanX(left, w, -side.ground, inner + side.u)
  KL.marble:ClearAllPoints()
  KL.marble:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -(topIn - foot.u))
  KL.marble:SetPoint("BOTTOMRIGHT", f, "TOPLEFT", x1, -(footIn + foot.u))
end

-- A client whose frame art was not measured (or lacks a piece): the strip
-- wears the game's sunken panel, its marble inside the game's inset bevel
-- (InsetFrameTemplate's UI-Frame-Inner* corners and tiles), at the window's
-- Background opacity, from the window's edge as every drawer does.
KL.BEVEL = {
  { "UI-Frame-InnerTopLeft", "TOPLEFT" }, { "UI-Frame-InnerTopRight", "TOPRIGHT" },
  { "UI-Frame-InnerBotLeftCorner", "BOTTOMLEFT" }, { "UI-Frame-InnerBotRight", "BOTTOMRIGHT" },
}
KL.BEVEL_EDGES = {
  { "_UI-Frame-InnerTopTile", true, "TOPLEFT", 1, "TOPRIGHT", "TOPRIGHT", 2, "TOPLEFT" },
  { "_UI-Frame-InnerBotTile", true, "BOTTOMLEFT", 3, "BOTTOMRIGHT", "BOTTOMRIGHT", 4, "BOTTOMLEFT" },
  { "!UI-Frame-InnerLeftTile", false, "TOPLEFT", 1, "BOTTOMLEFT", "BOTTOMLEFT", 3, "TOPLEFT" },
  { "!UI-Frame-InnerRightTile", false, "TOPRIGHT", 2, "BOTTOMRIGHT", "BOTTOMRIGHT", 4, "TOPRIGHT" },
}

function KL.DressInset(f)
  local marble = f:CreateTexture(nil, "BACKGROUND", nil, -8)
  marble:SetTexture(KL.MARBLE, "REPEAT", "REPEAT")
  marble:SetHorizTile(true)
  marble:SetVertTile(true)
  marble:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -2)
  marble:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
  KL.marble = marble
  local corners = {}
  for i = 1, #KL.BEVEL do
    local spec = KL.BEVEL[i]
    local t = f:CreateTexture(nil, "BORDER", nil, 6)
    if HasAtlas(spec[1]) and pcall(t.SetAtlas, t, spec[1], true) then
      t:SetPoint(spec[2], f, spec[2], 0, 0)
      corners[i] = t
    else
      t:Hide()
    end
  end
  for i = 1, #KL.BEVEL_EDGES do
    local spec = KL.BEVEL_EDGES[i]
    local a, b = corners[spec[4]], corners[spec[7]]
    if a and b and HasAtlas(spec[1]) then
      local t = f:CreateTexture(nil, "BORDER", nil, 6)
      if pcall(t.SetAtlas, t, spec[1], true) then
        if spec[2] then t:SetHorizTile(true) else t:SetVertTile(true) end
        t:SetPoint(spec[3], a, spec[5], 0, 0)
        t:SetPoint(spec[6], b, spec[8], 0, 0)
      else
        t:Hide()
      end
    end
  end
end

-- What the look keeps no list of, set again at each layout (a compare where
-- nothing moved): the Blizzard look's strength, its metal for the strip's
-- size and side and its art's level under the window; ElvUI's drawer.
function KL.Ground()
  if KL.look == "blizzard" then
    if KL.metal then
      KL.LayMetal()
      -- One level below the window, whatever level the window is raised
      -- to: its metal over the drawer's wherever they meet.
      local level = KL.win:GetFrameLevel()
      if type(level) == "number" and not (issecretvalue and issecretvalue(level)) then
        level = (level > 0) and (level - 1) or 0
        if KL.artLevel ~= level then
          KL.artLevel = level
          KL.metalArt:SetFrameLevel(level)
        end
      end
    end
    if KL.marble then
      local UI = ns.MailboxUI
      local a = UI and type(UI.GetBlizzOpacity) == "function" and tonumber((UI.GetBlizzOpacity())) or 1
      if KL.marbleA ~= a then
        KL.marbleA = a
        KL.marble:SetAlpha(a)
      end
    end
  elseif KL.look == "elvui" then
    local skin = ns.Skin
    if skin and type(skin.PaintDrawer) == "function" then pcall(skin.PaintDrawer, KL.frame) end
  end
end
