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
-- The geometry is his f202 A10 pick, "Nothing between", in the window's
-- units: a strip 32 wide whose outer edge lies one unit over the window's
-- own (the two borders meet as one shared line, f201 A08), its ring 2, room
-- 3 to every square, squares 22 (the tile plate's height) 3 apart, each
-- kind's icon 16 in its square. The strip starts level with the tabs' top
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
-- a docked window (31 used). It wears the look in use: the Postbox style's
-- window shell, ElvUI's own template, EllesmereUI's fill, opacity and
-- border, each through the call the window itself is painted with. The
-- Blizzard look (both games) has a provisional dressing (KL.DressBlizzard).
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
  -- Across, from the window's right edge: the strip's outer line lies on
  -- the window's own (LAP), then ring and room (PAD), the square, room and
  -- ring again: WIDE in all, 31 of them past the window's edge.
  CELL = 22, GAP = 3, ROOM = 3, RING = 2, LAP = 1, ICON = 16, WIDE = 32,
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
KL.PAD = KL.RING + KL.ROOM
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
  f:SetSize(KL.WIDE, 2 * KL.PAD + KL.CELL)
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
  KL.Dress(f)
  return true
end

-- The squares fit between the tabs' top and the foot of Send mail (the
-- panel's inset and the window's under it).
function KL.Capacity()
  local win = KL.win
  local h = win and tonumber((win:GetHeight())) or 0
  local inset = KL.Inset()
  local room = h - 2 * inset - (KL.TITLE + inset)
  local n = math.floor((room - 2 * KL.PAD + KL.GAP) / KL.STEP)
  return (n > 1) and n or 1
end

function KL.Resized()
  if KL.active and KL.Capacity() ~= KL.cap then KL.Stale() end
end

function KL.Moved()
  if KL.active and KL.frame and KL.frame:IsShown() then KL.Place() end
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
  local out = KL.WIDE - KL.LAP
  return (edge * k - right) < out and left >= out
end

function KL.Place()
  local f, win = KL.frame, KL.win
  local left = KL.LeftSide()
  local top = -(KL.TITLE + KL.Inset())
  if f.side == left and f.top == top then return end
  f.side, f.top = left, top
  f:ClearAllPoints()
  if left then
    f:SetPoint("TOPRIGHT", win, "TOPLEFT", KL.LAP, top)
  else
    f:SetPoint("TOPLEFT", win, "TOPRIGHT", -KL.LAP, top)
  end
  -- +N's list opens over the window, whichever side the line stands on.
  if KL.moreOpts then KL.moreOpts.alignRight = not left end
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
  local plus = KL.plusSq
  if plusAt then
    local new
    plus, new = KL.Plus()
    if new then KL.made = true end
    if plus.at ~= plusAt then
      plus.at = plusAt
      plus:ClearAllPoints()
      plus:SetPoint("TOPLEFT", f, "TOPLEFT", KL.PAD, -(KL.PAD + (plusAt - 1) * KL.STEP))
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
      sq:SetPoint("TOPLEFT", f, "TOPLEFT", KL.PAD, -(KL.PAD + (i - 1) * KL.STEP))
    end
  end
  local h = 2 * KL.PAD + n * KL.CELL + (n - 1) * KL.GAP
  if f.h ~= h then
    f.h = h
    f:SetHeight(h)
  end
  KL.Place()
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

function KL.Enter(sq)
  local T = ns.Theme
  if sq.isPlus then
    if KL.more and KL.more:IsShown() then return end
    T.TipBegin(sq, "ANCHOR_RIGHT")
    T.TipTitle(ns.Plural("KIND_MORE", KL.behind or 0))
    GameTooltip:Show()
    return
  end
  local Kind = ns.SendTab and ns.SendTab.Kind
  if Kind then Kind.RowTip(sq, sq.item) end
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
-- The look: the strip wears the window's ordinary edge and ground
-------------------------------------------------------------

-- Once, when the strip is made, by the look the window was dressed in.
function KL.Dress(f)
  local by, skin = ns.SkinAppliedBy, ns.Skin
  if by == "postbox" and skin and type(skin.PaintShell) == "function" then
    -- The Postbox style's own window shell (fill at the window's opacity,
    -- the keyline, the corners), painted by the code that paints the
    -- window, with no title strip and no sheen; on its windows' list, so a
    -- change of the opacity, the border, the colors or the scale repaints
    -- it with them and the squares (Skin.ApplyAppearance, ApplyLook).
    if pcall(skin.PaintShell, f, 0, 0) then
      if type(skin._windows) == "table" then skin._windows[f] = true end
      KL.look = "postbox"
      return
    end
  elseif by == "elvui" and type(f.SetTemplate) == "function" then
    -- ElvUI's own template, the window's ("Transparent"); its color and
    -- strength are ElvUI's to keep. On the skin's list for an accent sweep.
    if pcall(f.SetTemplate, f, "Transparent") then
      if skin and type(skin._windows) == "table" then skin._windows[f] = true end
      KL.look = "elvui"
      return
    end
  elseif by == "ellesmereui" and skin and type(skin.ApplyBgOpacity) == "function" then
    KL.DressEllesmere(f, skin)
    KL.look = "ellesmereui"
    return
  end
  KL.DressBlizzard(f)
  KL.look = "blizzard"
end

-- EllesmereUI (either backend): the fill the window's own is (the windows
-- beside Postbox's color, at the window's opacity), and its border, both
-- through the skin's own calls, which keep them with the window's
-- (Skin.ApplyBgOpacity, Skin.ApplyBorder walk its windows' list). Where
-- that border draws nothing (Match on the api backend, whose window edge
-- is the host's shell), EllesmereUI's one-pixel black line.
function KL.DressEllesmere(f, skin)
  local fill = f:CreateTexture(nil, "BACKGROUND", nil, -8)
  fill:SetAllPoints(f)
  fill:SetColorTexture(0, 0, 0, 1)
  f.__pbEuiShellArt = fill
  local edge = {}
  for i = 1, 4 do
    local t = f:CreateTexture(nil, "BORDER", nil, 7)
    t:SetColorTexture(0, 0, 0, 1)
    if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(true) end
    edge[i] = t
  end
  KL.euiEdge = edge
  if type(skin._windows) == "table" then skin._windows[f] = true end
  pcall(skin.ApplyBgOpacity, f)
  if type(skin.ApplyBorder) == "function" then pcall(skin.ApplyBorder, f) end
end

-- PROVISIONAL (f210 A16 decides): the Blizzard look (retail and WoW
-- Forever, and a window no skin dressed) has no approved drawing for the
-- line yet. Until it has, the strip wears that look's own sunken panel, as
-- Skin_Blizzard sinks a list or card into its windows: the game's dark
-- marble (Interface\FrameGeneral\UI-Background-Marble, InsetFrameTemplate's
-- ground, as the Mail tab's totals strip has it) inside the game's inset
-- bevel (InsetFrameTemplate's UI-Frame-Inner* corners and tiles), at the
-- window's Background opacity. No art of Postbox's own; a piece the client
-- lacks is left out.
KL.MARBLE = "Interface\\FrameGeneral\\UI-Background-Marble"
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

local function HasAtlas(name)
  local T = ns.Theme
  return T and type(T.AtlasExists) == "function" and T.AtlasExists(name) or false
end

function KL.DressBlizzard(f)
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
-- nothing moved): the Blizzard look's strength, and EllesmereUI's black line
-- where its own border draws none.
function KL.Ground()
  local f = KL.frame
  if KL.look == "blizzard" and KL.marble then
    local UI = ns.MailboxUI
    local a = UI and type(UI.GetBlizzOpacity) == "function" and tonumber((UI.GetBlizzOpacity())) or 1
    if KL.marbleA ~= a then
      KL.marbleA = a
      KL.marble:SetAlpha(a)
    end
  elseif KL.look == "ellesmereui" and KL.euiEdge then
    local skin = ns.Skin
    local style = skin and type(skin.GetBorderStyle) == "function" and skin.GetBorderStyle() or nil
    local own = f.__pbEuiEdge
    local host = f.__pbEuiBorderHost
    local drawn = (own and own:IsShown()) or (host and host:IsShown())
    local show = style ~= "none" and not drawn
    local T = ns.Theme
    local px = (T and type(T.OnePixel) == "function" and T.OnePixel(f)) or 1
    local e = KL.euiEdge
    if KL.euiPx ~= px then
      KL.euiPx = px
      e[1]:ClearAllPoints(); e[1]:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0); e[1]:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0); e[1]:SetHeight(px)
      e[2]:ClearAllPoints(); e[2]:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0); e[2]:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0); e[2]:SetHeight(px)
      e[3]:ClearAllPoints(); e[3]:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0); e[3]:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0); e[3]:SetWidth(px)
      e[4]:ClearAllPoints(); e[4]:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0); e[4]:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0); e[4]:SetWidth(px)
    end
    for i = 1, 4 do e[i]:SetShown(show) end
  end
end
