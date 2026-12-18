local _, ns = ...

-------------------------------------------------------------
-- Attach shortcuts: the kinds beside the Send window
--
-- Options > Send tab > Attach shortcuts decides what the "+" after
-- Attachments (Core/SendTab.lua, 18b, the Kind section) offers:
--   off    no "+" at all: the Send tab as it was before the key
--   menu   the kinds menu under the "+" (the default, nil when saved)
--   mats   a line of squares joined to the window's right side: Materials'
--          own square, a square for each kind of material, then one square
--          each for Consumables, Gems and recipes and Unbound gear
--   every  the same line with a square for every kind: each heading's own
--          square, then its kinds, in the menu's order
-- With a line chosen the "+" shows or hides it, and whether it shows is
-- remembered (profile.kindLineHidden, nil while it shows). A square stands
-- only for a kind the bags hold now, as the menu lists only those.
--
-- The squares are his f202 A10 pick, in the window's units: room 3 to every
-- square, squares 22 (the tile plate's height) 3 apart, each kind's icon 16
-- in its square. The join is his f211 pick, a drawer: the strip starts
-- exactly at the window's edge and comes out of it, open toward it, so the
-- window keeps its whole border and nothing of the strip lies over it
-- (A17, "A drawer open to the window"; A18, "The frame's metal, tucked
-- under", in the Blizzard look). The strip starts level with the tabs' top
-- and is as long as its squares, never past the foot of Send mail. Where
-- the squares do not all fit, the last place is "+N": a click on it opens
-- the kinds that did not fit as the menu lists them, and it stays open, so
-- several can be taken. Materials' line keeps its three heading squares at
-- the foot and cuts the materials from their end; Every kind cuts the line
-- from its end. Each group's first square is its heading, lit.
--
-- The window's own frame, size, minimum, hit area and docking are not
-- touched: the strip is a frame of the Send tab's (it goes with the tab)
-- anchored beside the window, in the 32 units the game leaves free beside
-- a docked window. It wears the look in use (KL.Dress): the Postbox style,
-- EllesmereUI and ElvUI each paint it as a drawer of their own lines and a
-- ground a step lighter than the window's (Skin.PaintDrawer); the Blizzard
-- look (both games) lays the frame's own metal round it, under the
-- window's (KL.DressBlizzard).
--
-- Fed by the kinds menu's own look of the bags (Kind.Fresh, Kind.Look):
-- the same lines, counts, icons, tooltips and picks, no second list. While
-- the line shows, a change to the bags, the slots or the queue (Kind.Stale)
-- asks for ONE look on the next frame, however many changes the frame
-- brings; hidden, with the Mail tab showing, or with Off or the menu chosen,
-- nothing here runs. The squares are pooled and bound by place; a refresh
-- makes no table, closure or string. While the pointer is on the line, or
-- "+N"'s list is open, the squares hold their places and only their counts
-- move (a click must never land on the square that slid under the pointer);
-- the line is laid out again once the pointer leaves it.
-------------------------------------------------------------
local KL = {
  -- Across, from the window's edge: the room (from the window's own line,
  -- `lead`, more where the Blizzard look's metal stands out past the
  -- window), the square, room again and the drawer's own lines (`ring`, the
  -- look's line depth). Down: ring and room, the squares, room and ring.
  -- Set by the look (KL.Geometry): the Postbox style's Thin border 30 wide
  -- at one pixel a unit, EllesmereUI and ElvUI 29.
  CELL = 22, GAP = 3, ROOM = 3, ICON = 16,
  ring = 2, lead = 3, width = 30, reach = 30, padY = 5,
  -- The window's title bar, over the tabs (MailboxUI's TITLE_BAR_HEIGHT).
  TITLE = 24,
  -- The square of art a kind's icon is cropped to, as the game's own icons.
  CROP = 0.08,
  -- A square set aside (its kind just taken): as the menu draws one.
  FAINT = 0.4,
  active = false,
  squares = {},
  plus = {},
  caps = {},
}
KL.STEP = KL.CELL + KL.GAP
ns.KindLine = KL

-------------------------------------------------------------
-- The setting
-------------------------------------------------------------

-- "off", "menu", "mats" or "every"; nil saved (and anything else) is the menu.
function KL.GetMode()
  local Store = ns.Store
  local v = Store and Store.Get and Store.Get("profile.attachShortcuts")
  if v == "off" or v == "mats" or v == "every" then return v end
  return "menu"
end

function KL.SetMode(mode)
  local Store = ns.Store
  local profile = Store and Store.EnsurePath and Store.EnsurePath("profile")
  if not profile then return end
  if mode == "off" or mode == "mats" or mode == "every" then
    profile.attachShortcuts = mode
  else
    profile.attachShortcuts = nil
  end
  KL.Apply()
end

function KL.IsLine()
  local mode = KL.GetMode()
  return mode == "mats" or mode == "every"
end

function KL.Hidden()
  local Store = ns.Store
  return (Store and Store.Get and Store.Get("profile.kindLineHidden")) == true
end

function KL.SetHidden(on)
  local Store = ns.Store
  local profile = Store and Store.EnsurePath and Store.EnsurePath("profile")
  if profile then profile.kindLineHidden = on and true or nil end
end

-- The setting moved (its row, a reset): the "+", the menu and the line as
-- the setting now says, on a Send tab already built.
function KL.Apply()
  local Kind = ns.SendTab and ns.SendTab.Kind
  if not Kind then return end
  if Kind.menu and KL.GetMode() ~= "menu" then Kind.menu:Close() end
  local key = Kind.key
  if key and key.panel then
    KL.panel = KL.panel or key.panel
    Kind.Place(key.panel)
  end
  KL.Sync()
end

-------------------------------------------------------------
-- Showing and hiding
-------------------------------------------------------------

-- The Send tab shown or hidden (its own OnShow and OnHide).
function KL.PanelShown(panel)
  KL.panel = panel
  if KL.IsLine() then KL.Sync() end
end

function KL.PanelHidden()
  if not KL.active then return end
  KL.active, KL.later = false, false
  if KL.more then KL.more:Close() end
end

-- The "+" clicked with a line chosen: the line shown or hidden, remembered.
function KL.Toggle(panel)
  KL.panel = panel or KL.panel
  KL.SetHidden(not KL.Hidden())
  KL.Sync()
end

-- On, where a line is chosen and not hidden on a Send tab that shows; else
-- off, and nothing of it runs.
function KL.Sync()
  local Kind = ns.SendTab and ns.SendTab.Kind
  local panel = KL.panel or (Kind and Kind.key and Kind.key.panel)
  KL.panel = panel
  local want = (Kind and Kind.key and panel and panel:IsShown() and KL.IsLine() and not KL.Hidden()) and true or false
  if want and not KL.frame then want = KL.Build() end
  if want then
    KL.active = true
    KL.Refresh()
  elseif KL.active or KL.frame then
    KL.active, KL.later = false, false
    if KL.more then KL.more:Close() end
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

-- The pointer on the line, or +N's list open: the squares hold their places.
function KL.Holding()
  local more = KL.more
  if more and more:IsShown() then return true end
  local f = KL.frame
  return (f and f:IsShown() and f:IsMouseOver()) and true or false
end

-- The pointer left the line (a square, the strip) or +N's list closed: a
-- layout that waited is made now, a frame later.
function KL.Left()
  if KL.later and KL.active and not KL.Holding() then KL.Stale() end
end

-- One look, and the squares laid out from it. While a mail is with the
-- server (Kind.Busy) a look sees nothing, so the line stands as it is until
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
    if KL.more then KL.more:Repaint() end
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
  f:SetSize(KL.width, 2 * KL.padY + KL.CELL)
  -- The gaps are the line's own: a press there reaches nothing behind it,
  -- and the pointer leaving the strip is heard (KL.Left).
  f:EnableMouse(true)
  f:SetScript("OnLeave", KL.Left)
  f:Hide()
  KL.frame, KL.win = f, win
  -- The window's height, heard only while the line shows (its child): the
  -- count of squares that fit is worked out again, and the line laid out
  -- again only when that count moved (KL.Resized).
  local gauge = CreateFrame("Frame", nil, f)
  gauge:SetWidth(1)
  gauge:SetPoint("TOP", win, "TOP", 0, 0)
  gauge:SetPoint("BOTTOM", win, "BOTTOM", 0, 0)
  gauge:SetScript("OnSizeChanged", KL.Resized)
  KL.gauge = gauge
  -- A window let go at the screen's edge: the side the line stands on.
  if type(win.HookScript) == "function" then win:HookScript("OnDragStop", KL.Moved) end
  -- The drawer opens toward the window: on its right side, open on the left.
  f.__pbDrawerOpen = "LEFT"
  f.__pbDrawerMoved = KL.RingMoved
  KL.Dress(f)
  KL.Geometry()
  return true
end

-- The look's numbers for the drawer: the depth of its lines (ring), the
-- room from the window's edge to the squares (lead), its width, and how far
-- its art reaches past the window (reach, for the side it stands on).
function KL.Geometry()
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
  KL.padY = ring + KL.ROOM
end

-- A look's line depth moved (a border, a scale): the squares are seated
-- again where they stand, and the strip laid out again next frame.
function KL.RingMoved()
  if not KL.frame then return end
  KL.Geometry()
  KL.seatX = nil
  KL.Stale()
end

-- The squares fit between the tabs' top and the foot of Send mail (the
-- panel's inset and the window's under it).
function KL.Capacity()
  local win = KL.win
  local h = win and tonumber((win:GetHeight())) or 0
  local inset = KL.Inset()
  local room = h - 2 * inset - (KL.TITLE + inset)
  local n = math.floor((room - 2 * KL.padY + KL.GAP) / KL.STEP)
  return (n > 1) and n or 1
end

function KL.Resized()
  if KL.active and KL.Capacity() ~= KL.cap then KL.Stale() end
end

function KL.Moved()
  if KL.active and KL.frame and KL.frame:IsShown() then
    KL.Place(KL.LeftSide())
    KL.Ground()
  end
end

-- Whether the line stands on the window's left: only where the screen has
-- no room for it on the right (a window let go at the screen's right edge)
-- and has room on the left.
function KL.LeftSide()
  local win, screen = KL.win, UIParent
  if not (win and screen) then return false end
  local right, left, edge = win:GetRight(), win:GetLeft(), screen:GetRight()
  if type(right) ~= "number" or type(left) ~= "number" or type(edge) ~= "number" then return false end
  if issecretvalue and (issecretvalue(right) or issecretvalue(left) or issecretvalue(edge)) then return false end
  local k = (screen:GetEffectiveScale() or 1) / (win:GetEffectiveScale() or 1)
  local out = KL.reach
  return (edge * k - right) < out and left >= out
end

-- The strip starts exactly at the window's edge (no overlap: the window's
-- border is never under or over it), on the side it stands on; a move to
-- the other side turns the drawer (its open side toward the window) and
-- seats its squares again.
function KL.Place(left)
  local f, win = KL.frame, KL.win
  local top = -(KL.TITLE + KL.Inset())
  if f.side == left and f.top == top then return end
  local turned = f.side ~= left
  f.side, f.top = left, top
  f:ClearAllPoints()
  if left then
    f:SetPoint("TOPRIGHT", win, "TOPLEFT", 0, top)
  else
    f:SetPoint("TOPLEFT", win, "TOPRIGHT", 0, top)
  end
  if turned then
    f.__pbDrawerOpen = left and "RIGHT" or "LEFT"
    KL.Turn()
  end
  -- +N's list opens over the window, whichever side the line stands on.
  if KL.moreOpts then KL.moreOpts.alignRight = not left end
end

-- The drawer turned to the window's other side: its look painted open on
-- its new side, its squares seated from the new side.
function KL.Turn()
  local f = KL.frame
  if KL.look == "blizzard" then
    KL.metalAt = nil
  else
    local skin = ns.Skin
    if skin and type(skin.PaintDrawer) == "function" then pcall(skin.PaintDrawer, f) end
  end
  KL.Seat()
end

-- Each square's place across: the room from the window's edge on the side
-- toward the window, ring and room from the outer side.
function KL.SquareX()
  local f = KL.frame
  if f and f.side then return KL.ring + KL.ROOM end
  return KL.lead
end

-- Every bound square and +N seated again where the geometry moved (a turn,
-- a ring), in its own place.
function KL.Seat()
  local x, y = KL.SquareX(), KL.padY
  if KL.seatX == x and KL.seatY == y then return end
  KL.seatX, KL.seatY = x, y
  local f = KL.frame
  local squares = KL.squares
  for i = 1, #squares do
    local sq = squares[i]
    sq:ClearAllPoints()
    sq:SetPoint("TOPLEFT", f, "TOPLEFT", x, -(y + (i - 1) * KL.STEP))
    sq.at = i
  end
  local plus = KL.plusSq
  if plus and plus.at then
    plus:ClearAllPoints()
    plus:SetPoint("TOPLEFT", f, "TOPLEFT", x, -(y + (plus.at - 1) * KL.STEP))
  end
end

-- Square `i` of the pool, made the first time it is asked for, standing in
-- its place in the line for good (-> the square, and whether it is new).
function KL.Square(i)
  local sq = KL.squares[i]
  if sq then return sq, false end
  sq = KL.NewPlate()
  local icon = sq:CreateTexture(nil, "ARTWORK", nil, 2)
  local inset = (KL.CELL - KL.ICON) / 2
  icon:SetPoint("TOPLEFT", sq, "TOPLEFT", inset, -inset)
  icon:SetPoint("BOTTOMRIGHT", sq, "BOTTOMRIGHT", -inset, inset)
  icon:SetTexCoord(KL.CROP, 1 - KL.CROP, KL.CROP, 1 - KL.CROP)
  sq.Icon = icon
  local count = ns.Theme.CreateText(sq, "numberSmall")
  count:SetPoint("BOTTOMRIGHT", sq, "BOTTOMRIGHT", 0, 1)
  count:SetJustifyH("RIGHT")
  count:Hide()
  sq.Count = count
  -- The menu id of what it stands for (Kind.Of): its tooltip and its pick
  -- are the menu's own (Kind.RowTip, Kind.Pick).
  sq.item = { id = 0 }
  sq:SetScript("OnClick", KL.Click)
  KL.squares[i] = sq
  return sq, true
end

-- A tile plate the size of a square, as the recipient bar's tiles are made
-- (Theme.CreatePlate): every look dresses it as it dresses its tiles. Its
-- pointer scripts are the plate's own, with the line's added after them.
function KL.NewPlate()
  local sq = ns.Theme.CreatePlate(KL.frame, "tile")
  sq:SetSize(KL.CELL, KL.CELL)
  sq:SetText("")
  sq:RegisterForClicks("LeftButtonUp")
  sq:HookScript("OnEnter", KL.Enter)
  sq:HookScript("OnLeave", KL.Leave)
  return sq
end

-- The "+N" square, one for the line: it is +N's list's owner.
function KL.Plus()
  local sq = KL.plusSq
  if sq then return sq, false end
  sq = KL.NewPlate()
  sq.isPlus = true
  -- Its list open: the accent's underline, as on a lit key's plate.
  local mark = sq:CreateTexture(nil, "ARTWORK", nil, 3)
  mark:SetHeight(2)
  mark:SetPoint("BOTTOMLEFT", sq, "BOTTOMLEFT", 1, 1)
  mark:SetPoint("BOTTOMRIGHT", sq, "BOTTOMRIGHT", -1, 1)
  mark:Hide()
  sq.Mark = mark
  sq:SetScript("OnClick", KL.PlusClick)
  KL.plusSq = sq
  return sq, true
end

-- "+N", made once for each N.
function KL.PlusText(n)
  local s = KL.plus[n]
  if not s then
    s = "+" .. n
    KL.plus[n] = s
  end
  return s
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

-- A square whose kind is gone for now (just taken, the line held): faint,
-- as the menu draws a row with nothing left to take.
function KL.Faint(sq, off)
  if sq.faint == off then return end
  sq.faint = off
  sq.Icon:SetDesaturated(off)
  sq.Icon:SetAlpha(off and KL.FAINT or 1)
end

-- +N's place in the line: the pool's square there is made all the same
-- (left unbound, hidden), so the pool has no gap.
function KL.Hole(i)
  local _, new = KL.Square(i)
  if new then KL.made = true end
end

-- Square `i` bound to a heading (`line` nil) or to one of its lines.
function KL.Bind(i, group, line, id)
  local sq, new = KL.Square(i)
  if new then KL.made = true end
  sq.on, sq.group, sq.line = true, group, line
  sq.item.id = id
  local file = line and line.icon or group.icon
  if sq.file ~= file then
    sq.file = file
    sq.Icon:SetTexture(file)
  end
  local count = (line or group).stacks or 0
  KL.Count(sq, count)
  KL.Faint(sq, count == 0)
  local lit = line == nil
  if sq.isSelected ~= lit then ns.Theme.SetPlateSelected(sq, lit) end
  if not sq:IsShown() then sq:Show() end
  return i
end

-- The counts again where the squares stand (a held line).
function KL.Paint()
  local squares = KL.squares
  for i = 1, #squares do
    local sq = squares[i]
    if sq.on then
      local count = (sq.line or sq.group).stacks or 0
      KL.Count(sq, count)
      KL.Faint(sq, count == 0)
    end
  end
end

-- The line from the look in force: which kinds get a square, which go
-- behind +N (each line's and heading's `more`, a heading's `headOn` where
-- its own square stands), the squares bound in order, the strip as long as
-- them; no square, no strip.
function KL.Layout()
  local f = KL.frame
  local Kind = ns.SendTab.Kind
  local G = Kind.GROUPS
  local mats = KL.GetMode() == "mats"
  local cap = KL.Capacity()
  KL.cap = cap
  -- What there is: the squares of the run that is cut where it must be
  -- (Materials' run, or the whole line), and Materials' other headings.
  local run, others = 0, 0
  for g = 1, #G do
    local group = G[g]
    local lines = group.lines
    group.more, group.headOn = false, false
    for i = 1, #lines do lines[i].more = false end
    if not group.off then
      if mats and g ~= 1 then
        others = others + 1
      else
        run = run + 1
        if not group.single then
          for i = 1, #lines do
            if not lines[i].off then run = run + 1 end
          end
        end
      end
    end
  end
  local cut = run + others > cap
  -- The squares the cut run keeps before +N.
  local keep = run
  if cut then keep = math.max(1, cap - others) - 1 end
  local squares = KL.squares
  for i = 1, #squares do squares[i].on = false end
  KL.made = false
  local n, seen, behind, plusAt = 0, 0, 0, nil
  local STEP = Kind.STEP
  for g = 1, #G do
    local group = G[g]
    if not group.off then
      if mats and g ~= 1 then
        n = KL.Bind(n + 1, group, nil, g * STEP)
        group.headOn = true
      else
        seen = seen + 1
        if seen <= keep then
          n = KL.Bind(n + 1, group, nil, g * STEP)
          group.headOn = true
        else
          group.more = true
          -- A heading of one kind stands for that kind (Kind.Caption).
          if group.single then behind = behind + 1 end
        end
        if not group.single then
          local lines = group.lines
          for i = 1, #lines do
            local line = lines[i]
            if not line.off then
              seen = seen + 1
              if seen <= keep then
                n = KL.Bind(n + 1, group, line, g * STEP + i)
              else
                line.more, group.more = true, true
                behind = behind + 1
              end
            end
          end
        end
        -- Materials' line: +N at the end of the materials.
        if cut and mats and g == 1 then
          n = n + 1
          plusAt = n
          KL.Hole(n)
        end
      end
    end
  end
  if cut and not mats then
    n = n + 1
    plusAt = n
    KL.Hole(n)
  end
  for i = 1, #squares do
    if not squares[i].on then squares[i]:Hide() end
  end
  KL.behind = behind
  -- The side it stands on, then every square's place from it (KL.Seat).
  KL.Place(KL.LeftSide())
  KL.Seat()
  local x, y = KL.seatX, KL.seatY
  local plus = KL.plusSq
  if plusAt then
    local new
    plus, new = KL.Plus()
    if new then KL.made = true end
    if plus.at ~= plusAt then
      plus.at = plusAt
      plus:ClearAllPoints()
      plus:SetPoint("TOPLEFT", f, "TOPLEFT", x, -(y + (plusAt - 1) * KL.STEP))
    end
    local words = KL.PlusText(behind)
    if plus.words ~= words then
      plus.words = words
      plus:SetText(words)
    end
    plus:Show()
  elseif plus then
    plus:Hide()
    if KL.more then KL.more:Close() end
  end
  KL.bound = n > 0
  if n == 0 then
    f:Hide()
    return
  end
  -- Each square in its place (made once; the place is its number's).
  for i = 1, #squares do
    local sq = squares[i]
    if sq.on and sq.at ~= i then
      sq.at = i
      sq:ClearAllPoints()
      sq:SetPoint("TOPLEFT", f, "TOPLEFT", x, -(y + (i - 1) * KL.STEP))
    end
  end
  local h = 2 * KL.padY + n * KL.CELL + (n - 1) * KL.GAP
  if f.h ~= h then
    f.h = h
    f:SetHeight(h)
  end
  if f.w ~= KL.width then
    f.w = KL.width
    f:SetWidth(KL.width)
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
-- Clicks and tooltips
-------------------------------------------------------------

-- A modifier held: a click on the line does nothing (it is not an item, so
-- the game's item rules have nothing for it either).
function KL.Modified()
  local held = IsModifierKeyDown
  return type(held) == "function" and held() and true or false
end

-- A square: every stack of its kind, or of every kind under its heading,
-- as the menu's row picks it (Kind.Pick); a modified click does nothing.
function KL.Click(sq, button)
  if button ~= "LeftButton" or KL.Modified() then return end
  local Kind = ns.SendTab and ns.SendTab.Kind
  if not Kind or sq.n == 0 then return end
  Kind.Pick(sq.item.id)
  KL.Picked()
end

-- After a pick: the counts where they stand, the line laid out again once
-- the pointer leaves it.
function KL.Picked()
  KL.Paint()
  if KL.more then KL.more:Repaint() end
  KL.later = true
end

-- A square's tooltip and +N's stand beside it, top level with its top, on
-- the side away from the window (Kind.TipShow).
function KL.Enter(sq)
  local Kind = ns.SendTab and ns.SendTab.Kind
  if not Kind then return end
  local left = KL.frame and KL.frame.side
  if sq.isPlus then
    if KL.more and KL.more:IsShown() then return end
    local T = ns.Theme
    T.TipBegin(sq, "ANCHOR_NONE")
    T.TipTitle(ns.Plural("KIND_MORE", KL.behind or 0))
    Kind.TipShow(sq, left)
    return
  end
  Kind.RowTip(sq, sq.item, left)
end

function KL.Leave()
  GameTooltip:Hide()
  KL.Left()
end

-------------------------------------------------------------
-- +N: the kinds that did not fit, as the menu lists them
-------------------------------------------------------------

-- Its rows: the kinds menu's places (Kind.Menu's ids), each shown only for
-- a kind behind +N, a heading over them; a heading whose own square stands
-- on the line is their caption only (faint, no pick).
function KL.MoreCaption(item)
  local Kind = ns.SendTab.Kind
  local group, line = Kind.Of(item.id)
  if not group then return nil end
  if line == nil then
    if not group.more then return nil end
  elseif not (line and line.more) then
    return nil
  end
  return Kind.Caption(item)
end

function KL.MoreOff(id)
  local Kind = ns.SendTab.Kind
  local group, line = Kind.Of(id)
  if group and line == nil and group.headOn then return true end
  return Kind.Off(id)
end

function KL.MoreTip(row, item)
  local Kind = ns.SendTab.Kind
  local group, line = Kind.Of(item.id)
  if group and line == nil and group.headOn then return end
  Kind.RowTip(row, item)
end

function KL.MorePick(id)
  local Kind = ns.SendTab.Kind
  Kind.Pick(id)
  KL.Picked()
end

-- Its square: the underline and the plate held lit while it is open; shut,
-- a layout that waited is made.
function KL.MoreMoved()
  local sq = KL.plusSq
  if sq then
    local open = KL.more ~= nil and KL.more:IsShown()
    sq.Mark:SetShown(open)
    if open then
      local r, g, b = ns.Theme.GetAccentTone("mark")
      sq.Mark:SetColorTexture(r, g, b, 1)
      sq:LockHighlight()
    else
      sq:UnlockHighlight()
    end
  end
  KL.Left()
end

-- The list, made the first time and again, larger, only when a heading has
-- more lines than it has rows for (as Kind.Menu grows its own).
function KL.MoreMenu()
  local Kind = ns.SendTab.Kind
  local G = Kind.GROUPS
  local grow = KL.more == nil
  for g = 1, #G do
    if #G[g].lines > (KL.caps[g] or 0) then grow = true end
  end
  if not grow then return KL.more end
  local D = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
  if not (D and type(D.Menu) == "function") then return nil end
  if KL.more then KL.more:Close() end
  local items = {}
  for g = 1, #G do
    local cap = math.max(G[g].cap or 0, #G[g].lines + ((g == 1) and Kind.ROWS or 0))
    KL.caps[g] = cap
    local base = g * Kind.STEP
    items[#items + 1] = { id = base, name = "", heading = true, pick = true }
    for i = 1, cap do items[#items + 1] = { id = base + i, name = "" } end
  end
  KL.moreOpts = KL.moreOpts or {
    keepOpen = true,
    caption = KL.MoreCaption,
    icon = Kind.Icon,
    disabled = KL.MoreOff,
    onPick = KL.MorePick,
    onEnter = KL.MoreTip,
    onLeave = Kind.RowLeave,
    onOpen = KL.MoreMoved,
    onClose = KL.MoreMoved,
  }
  KL.moreOpts.alignRight = not (KL.frame and KL.frame.side)
  KL.more = D.Menu(KL.plusSq, items, KL.moreOpts)
  return KL.more
end

function KL.PlusClick(sq, button)
  if button ~= "LeftButton" or KL.Modified() then return end
  GameTooltip:Hide()
  local menu = KL.MoreMenu()
  if menu then menu:Toggle() end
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
  local left = f.side and true or false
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
