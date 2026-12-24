local _, ns = ...

-------------------------------------------------------------
-- Postbox :: History, the Mail tab's record of what Postbox collected and
-- what it sent (Core/MailMemory.lua 2c and 2d keep the records): its rows,
-- its columns, its search and its two halves, Received and Sent.
--
-- Part of the Mail tab, in a file of its own: Core/CollectTab.lua makes HV
-- and reads it, and hands over what the two share in CT.History (the mail
-- list's measures, its row pool's parts, its words), read once here as this
-- file loads, straight after that one (Postbox.toc). Nothing here runs
-- until History is on screen.
-------------------------------------------------------------

local CT = ns.CollectTab
local Parts = CT and CT.History
if not Parts then return end

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format = string.format

local HV, RV, AV = Parts.HV, Parts.RV, Parts.AV
local Helpers, L, Th = Parts.Helpers, Parts.L, Parts.Th
local AUCTION_OUTCOME, VIEW_HISTORY = Parts.AUCTION_OUTCOME, Parts.VIEW_HISTORY
local COMPACT_ROW_HEIGHT, ROW_GAP, ROW_ICON_COMPACT = Parts.COMPACT_ROW_HEIGHT, Parts.ROW_GAP, Parts.ROW_ICON_COMPACT
local FALLBACK_PANEL_WIDTH, SEARCH_W = Parts.FALLBACK_PANEL_WIDTH, Parts.SEARCH_W
local SENDER_MIN, SENDER_MAX = Parts.SENDER_MIN, Parts.SENDER_MAX
local AcquireRow, Clear, DisplaySender, MeasureWith = Parts.AcquireRow, Parts.Clear, Parts.DisplaySender, Parts.MeasureWith
local MoneyShown, MoneyText, PaintViewToggle = Parts.MoneyShown, Parts.MoneyText, Parts.PaintViewToggle
local RequestRefresh, SenderColumnWidth = Parts.RequestRefresh, Parts.SenderColumnWidth
local SetViewMode, UsableWidth = Parts.SetViewMode, Parts.UsableWidth

-------------------------------------------------------------
-- History :: rows
--
-- One line per mail collected, newest first: how long ago, who from (or the
-- auction outcome), what came out of it, and what it was worth. Rows of their
-- own, not mail rows: a mail row collects on a click, and nothing here may.
-- Pooled and virtualised exactly like the mail list, in the same scroll.
-------------------------------------------------------------


-- Nothing, for a record or a list there is none of: one table, not one per
-- call.
HV.NONE = {}

-- How many days History keeps (Options, Mail tab): 7 unless the player chose more.
function HV.Days()
  local UI = ns.MailboxUI
  return UI and type(UI.GetHistoryDays) == "function" and UI.GetHistoryDays() or 7
end

-- History's arrangement (MailboxUI.GetHistoryLayout), and how it writes
-- when a mail was collected (GetHistoryAge: "plain", "short", "long",
-- "date_dm", "date_md", "num_dm" or "num_md").
function HV.Layout()
  local UI = ns.MailboxUI
  if UI and type(UI.GetHistoryLayout) == "function" then return UI.GetHistoryLayout() end
  return HV.DEFAULT_LAYOUT
end
HV.DEFAULT_LAYOUT = { shown = {}, arrangement = "history" }
for _, id in ipairs({ "age", "icon", "sender", "subject", "money" }) do
  HV.DEFAULT_LAYOUT[#HV.DEFAULT_LAYOUT + 1] = { id = id, shown = true }
  HV.DEFAULT_LAYOUT.shown[id] = true
end

function HV.AgeStyle()
  local UI = ns.MailboxUI
  return UI and type(UI.GetHistoryAge) == "function" and UI.GetHistoryAge() or "short"
end

-- How long ago, as History writes it: in minutes under an hour, hours under
-- a day, days after -- "3d" plain, "3d ago" short, "3 days ago" long, each
-- language in its own words and the long one in its plural forms. `unit` is
-- 1, 2 or 3 (minutes, hours, days). Each string is made once per value,
-- unit and style and kept (HV.ages, a table per style keyed by unit and
-- value), so a row bind and the list's measuring pass make nothing: a list
-- holds a few dozen distinct ages. The locale is fixed for the session, so
-- nothing goes stale; a table past AGE_MAX strings (days beyond History's
-- month, which only a wrong clock gives) is emptied and filled again.
HV.AGE_KEYS = {
  plain = { "HISTORY_AGE_M", "HISTORY_AGE_H", "HISTORY_AGE_D" },
  short = { "HISTORY_AGO_M", "HISTORY_AGO_H", "HISTORY_AGO_D" },
  long  = { "HISTORY_AGO_MINUTES", "HISTORY_AGO_HOURS", "HISTORY_AGO_DAYS" },
}
HV.ages = { plain = {}, short = {}, long = {}, date_dm = {}, date_md = {}, num_dm = {}, num_md = {} }
HV.agesN = { plain = 0, short = 0, long = 0, date_dm = 0, date_md = 0, num_dm = 0, num_md = 0 }
HV.AGE_MAX = 200

function HV.AgeText(value, unit, style)
  if not HV.AGE_KEYS[style] then style = "short" end
  local cache = HV.ages[style]
  local key = unit * 100000 + value
  local text = cache[key]
  if text then return text end
  if HV.agesN[style] >= HV.AGE_MAX then
    for k in pairs(cache) do cache[k] = nil end
    HV.agesN[style] = 0
  end
  local name = HV.AGE_KEYS[style][unit] or HV.AGE_KEYS[style][3]
  if style == "long" then
    text = ns.Plural(name, value)
  else
    text = format(L()[name], value)
  end
  cache[key] = text
  HV.agesN[style] = HV.agesN[style] + 1
  return text
end

-- seconds [, style] -> the age as History writes it (above).
function HV.HistoryAge(seconds, style)
  seconds = max(0, seconds)
  style = style or HV.AgeStyle()
  if seconds < 3600 then return HV.AgeText(max(1, floor(seconds / 60)), 1, style) end
  if seconds < 86400 then return HV.AgeText(floor(seconds / 3600), 2, style) end
  return HV.AgeText(floor(seconds / 86400), 3, style)
end
-- The day instead: "30 Sep" (date_dm, the day first) or "Sep 30" (date_md,
-- the month first), and the year after only for a mail from another year.
-- The month is a word, never a number, so neither order can be read as the
-- other: the client's own name for it (the full date's form, which some
-- languages decline), shortened to its first three letters, and lengthened
-- where another month begins the same way (juin, juil). How a day and a
-- month stand together is each language's own (HISTORY_DATE_DM, _MD and
-- their _YEAR forms: {d} the day, {m} the month's name, {n} its number, {y}
-- the year): "30. Sep" in German, the month's number and day in Chinese.
-- Or in numbers (num_dm and num_md, HISTORY_DATE_NUM_*): {dd} and {nn} the
-- day and the month's number in two digits, {yy} the year's last two, in
-- each language's own order and marks -- "30/09", "30.09." in German,
-- "09-30" in Chinese. The year only for a mail from another year, as the
-- words have it, and in two digits where the language allows, so the
-- column stays narrow ("30/09/25").
-- Each date is written once and kept, keyed by the day (HV.ages[style], as
-- the ages are), so a bind makes nothing; the tables are written again
-- when the year turns, which moves the year in or out.
HV.MONTH_KEYS = { "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY",
  "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER" }
HV.MONTH_EN = { "January", "February", "March", "April", "May", "June", "July",
  "August", "September", "October", "November", "December" }

-- The twelve short names, found once.
function HV.Months()
  if HV.months then return HV.months end
  local chars, n = {}, {}
  for i = 1, 12 do
    local key = HV.MONTH_KEYS[i]
    local name = _G["FULLDATE_MONTH_" .. key]
    if type(name) ~= "string" or name == "" then name = _G["MONTH_" .. key] end
    if type(name) ~= "string" or name == "" then name = HV.MONTH_EN[i] end
    local list = {}
    for ch in name:gmatch("[%z\1-\127\194-\244][\128-\191]*") do list[#list + 1] = ch end
    chars[i] = list
    n[i] = min(#list, 3)
  end
  -- A short name another month's name also begins with could be either:
  -- it is lengthened by a letter until no other month's does (juin and
  -- juillet: "juin", "juil"), or it is the whole name.
  local short = {}
  for i = 1, 12 do
    local mine = chars[i]
    local ambiguous = true
    while ambiguous and n[i] < #mine do
      ambiguous = false
      for j = 1, 12 do
        local other = chars[j]
        if j ~= i and #other >= n[i] then
          local same = true
          for k = 1, n[i] do
            if other[k] ~= mine[k] then same = false break end
          end
          if same then ambiguous = true break end
        end
      end
      if ambiguous then n[i] = n[i] + 1 end
    end
    short[i] = table.concat(mine, "", 1, n[i])
  end
  HV.months = short
  return short
end

-- ymd ("20260930"), style, year now -> the date as History writes it.
HV.DATE_KEYS = {
  date_dm = { "HISTORY_DATE_DM", "HISTORY_DATE_DM_YEAR" },
  date_md = { "HISTORY_DATE_MD", "HISTORY_DATE_MD_YEAR" },
  num_dm  = { "HISTORY_DATE_NUM_DM", "HISTORY_DATE_NUM_DM_YEAR" },
  num_md  = { "HISTORY_DATE_NUM_MD", "HISTORY_DATE_NUM_MD_YEAR" },
}
function HV.FormatDate(ymd, style, year)
  local y, m, d = ymd:sub(1, 4), tonumber((ymd:sub(5, 6))), tonumber((ymd:sub(7, 8)))
  local key = (HV.DATE_KEYS[style] or HV.DATE_KEYS.date_dm)[(y ~= year) and 2 or 1]
  local parts = { d = tostring(d), m = HV.Months()[m] or tostring(m), n = tostring(m), y = y,
    dd = ymd:sub(7, 8), nn = ymd:sub(5, 6), yy = y:sub(3, 4) }
  return (L()[key]:gsub("{(%a+)}", parts))
end

-- t -> "YYYYMMDD", the day `t` fell on. Each day's bounds are kept once
-- found -- its midnight and the next, from the client's own clock, so a day
-- of 23 or 25 hours is its own length -- and any time between them reads as
-- that day without asking the clock again: a month of History asked for
-- its date once per entry on every refresh. The walk is in time order, so
-- the day used last answers nearly every entry, and the few others are
-- searched. Bounded: past HV.DAY_MAX days they are let go and found again.
HV.dayLo, HV.dayHi, HV.dayYmd, HV.dayN, HV.dayAt = {}, {}, {}, 0, 0
HV.DAY_MAX = 64
HV.dayT = {}
function HV.Ymd(t)
  local lo, hi = HV.dayLo, HV.dayHi
  local at = HV.dayAt
  if at > 0 and t >= lo[at] and t < hi[at] then return HV.dayYmd[at] end
  for i = 1, HV.dayN do
    if t >= lo[i] and t < hi[i] then
      HV.dayAt = i
      return HV.dayYmd[i]
    end
  end
  local ymd = date("%Y%m%d", t)
  local n = tonumber(ymd)
  if not n or type(time) ~= "function" then return ymd end
  -- Midnight, and the next: the day's fields set whole before each ask, as
  -- a client may write its answer back into them.
  local day = HV.dayT
  local y, m, d = floor(n / 10000), floor(n / 100) % 100, n % 100
  day.year, day.month, day.day, day.hour, day.min, day.sec, day.isdst = y, m, d, 0, 0, 0, nil
  local from = time(day)
  day.year, day.month, day.day, day.hour, day.min, day.sec, day.isdst = y, m, d + 1, 0, 0, 0, nil
  local to = time(day)
  -- Kept only when it holds `t`, as a day must.
  if not (from and to and from <= t and t < to) then return ymd end
  if HV.dayN >= HV.DAY_MAX then HV.dayN = 0 end
  at = HV.dayN + 1
  HV.dayN, HV.dayAt = at, at
  lo[at], hi[at], HV.dayYmd[at] = from, to, ymd
  return ymd
end

-- t, style, now -> the day `t` fell on, as History writes it (above).
function HV.DateText(t, style, now)
  if now ~= HV.dateNow then
    HV.dateNow = now
    local year = date("%Y", now)
    if year ~= HV.dateYear then
      HV.dateYear = year
      for s in pairs(HV.DATE_KEYS) do
        for key in pairs(HV.ages[s]) do HV.ages[s][key] = nil end
        HV.agesN[s] = 0
      end
      -- And the days found: a new year is as good a time as any to find
      -- them again (a clock set to another zone is otherwise never noticed).
      HV.dayN, HV.dayAt = 0, 0
    end
  end
  if not HV.DATE_KEYS[style] then style = "date_dm" end
  local cache = HV.ages[style]
  local ymd = HV.Ymd(t)
  local text = cache[ymd]
  if text then return text end
  if HV.agesN[style] >= HV.AGE_MAX then
    for key in pairs(cache) do cache[key] = nil end
    HV.agesN[style] = 0
  end
  text = HV.FormatDate(ymd, style, HV.dateYear)
  cache[ymd] = text
  HV.agesN[style] = HV.agesN[style] + 1
  return text
end

-- entry, now, style -> what the age column says for a History entry: how
-- long ago it was collected, or the day it was.
function HV.EntryAge(entry, now, style)
  local t = tonumber(entry.t) or now
  if HV.DATE_KEYS[style] then return HV.DateText(t, style, now) end
  return HV.HistoryAge(now - t, style)
end

-- For the arrange mode's age card, which shows each wording as it reads,
-- and for Mail Memory, whose ages read as History's short form.
CT.HistoryAgeText = HV.AgeText
CT.HistoryAge = HV.HistoryAge
CT.HistoryDateText = HV.DateText

function HV.ItemName(link)
  local name = type(link) == "string" and link:match("%[(.-)%]") or nil
  -- The crafting quality mark rides inside the link's name; the option that
  -- hides it in the list hides it here too.
  if name and not RV.MarkOnName() then
    name = (name:gsub("%s*|A:.-|a", ""))
  end
  return name
end

-- entry[, iconSays] -> what came out of it, as one short line: the first
-- item and its count, "+N" for the rest, or the subject when only money
-- came out. The count is left to the icon when `iconSays` (it writes it:
-- RV.SaysCount).
function HV.HistoryWhat(entry, iconSays)
  local Memory = ns.MailMemory
  local n = Memory.Stacks(entry)
  if n > 0 then
    local link, count = Memory.Stack(entry, 1)
    local text = HV.ItemName(link) or ""
    if (count or 1) > 1 and not iconSays then text = text .. " x" .. count end
    if n > 1 then text = text .. "  +" .. (n - 1) end
    return text
  end
  return Helpers().ShortSubject(entry.sub or "")
end

-- entry, brief -> the money line in its tone, or nil: gold in green, a
-- C.O.D. paid and a won auction's price in red, money that left.
-- `coins`: History's coin set where it writes sums with coins
-- (RV.RowCoins), nil for the letters.
function HV.HistoryMoney(entry, brief, coins, passing)
  local T = Th()
  if coins then
    if (entry.m or 0) > 0 then return RV.CoinText(coins, "gain", entry.m, brief, ns.Theme.ROW) end
    if (entry.c or 0) > 0 then return RV.CoinText(coins, "loss", entry.c, brief, ns.Theme.ROW) end
    if (entry.p or 0) > 0 then return RV.CoinText(coins, "loss", entry.p, brief, ns.Theme.ROW) end
    return nil
  end
  -- A row's short form: each text made once (HV.LetterText).
  if brief then
    if (entry.m or 0) > 0 then return HV.LetterText(1, entry.m, passing, brief) end
    if (entry.c or 0) > 0 then return HV.LetterText(2, entry.c, passing, brief) end
    if (entry.p or 0) > 0 then return HV.LetterText(2, entry.p, passing, brief) end
    return nil
  end
  local compactMoney = ns.Core.Formatting.FormatMoneyCompact
  if (entry.m or 0) > 0 then return T.Colorize("positive", "+" .. compactMoney(entry.m, brief), T.ROW) end
  if (entry.c or 0) > 0 then return T.Colorize("negative", "-" .. compactMoney(entry.c, brief), T.ROW) end
  if (entry.p or 0) > 0 then return T.Colorize("negative", "-" .. compactMoney(entry.p, brief), T.ROW) end
  return nil
end

function HV.BuildHistoryRow(panel)
  local T = Th()
  local M = T.Metrics
  local row = CreateFrame("Button", nil, panel.MailListChild)
  row:SetHeight(COMPACT_ROW_HEIGHT)

  -- How long ago: a column as wide as the widest age listed
  -- (BuildHistoryList measures it), and one line always: "23 d" wrapped at
  -- a fixed 30px and pushed its row to two.
  row.Age = T.CreateText(row, "secondary")
  row.Age:SetPoint("LEFT", row, "LEFT", M.inset, 0)
  row.Age:SetWidth(30)
  row.Age:SetJustifyH("RIGHT")
  row.Age:SetWordWrap(false)

  -- Every column follows History's arrangement, placed on bind (RV.Place):
  -- the age leads by default, as the list is by time.
  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetSize(ROW_ICON_COMPACT, ROW_ICON_COMPACT)
  row.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  row.Sender = T.CreateText(row, "label")
  row.Sender:SetJustifyH("LEFT")

  row.Subject = T.CreateText(row, "value")
  row.Subject:SetJustifyH("LEFT")

  row.Money = T.CreateText(row, "secondary")
  row.Money:SetJustifyH("RIGHT")

  row:SetScript("OnEnter", function(self)
    Th().StyleMailRow(self, self._rowIndex, true)
    HV.RowTip(self)
  end)
  row:SetScript("OnLeave", function(self)
    Th().StyleMailRow(self, self._rowIndex, false)
    GameTooltip:Hide()
  end)
  -- Its tooltip follows the entry it shows after each pass (Theme.TipFollow).
  row.__pbTipRow = row
  -- Nothing is taken from History: a plain click is answered with the lock
  -- on the row's icon and the line at the foot lit (HV.RowClick). A Button
  -- hears the left button only, so a right-click is still nothing.
  row._panel = panel
  row:SetScript("OnClick", ns.Guard(HV.RowClick))
  -- A host's own rule for its rows (HV.Host: Mail Memory's, hover only).
  if panel.OnHistRow then panel.OnHistRow(row) end
  return row
end

-- A plain click on a History row takes nothing and says so (BagView's
-- BV.NoTake). Shift and Ctrl do nothing, as before; nor does a click while
-- the columns are being arranged.
function HV.RowClick(row, button)
  if button ~= "LeftButton" or RV.Modified() or not row.entry then return end
  local arrange = ns.Arrange
  if arrange and arrange.host then return end
  local Bag = ns.BagView
  if Bag and Bag.NoTake then Bag.NoTake(row._panel, row, row.Icon, 12, "entry") end
end

function HV.BindHistoryRow(panel, row, entry, position, now, style, realm)
  local T = Th()
  local M = T.Metrics
  local R = CT.RowRules
  local layout = HV.Layout()
  row.entry = entry
  T.StyleMailRow(row, position, false)
  if T.RowGround then T.RowGround(row, position, ROW_GAP) end

  local icon, quality
  local Memory = ns.MailMemory
  local stacks = Memory.Stacks(entry)
  local first, firstN = Memory.Stack(entry, 1)
  if first then
    if C_Item and type(C_Item.GetItemIconByID) == "function" then
      icon = C_Item.GetItemIconByID(first)
    end
    -- The item's quality, for its icon's edge; nil while the client does
    -- not know it (the next bind asks again, never a loop of its own).
    -- None on the unknown item's question mark (Theme.SlotQ.NOT_ITEM).
    if icon and not Th().SlotQ.NOT_ITEM[icon] and type(C_Item.GetItemQualityByID) == "function" then
      quality = C_Item.GetItemQualityByID(first)
    end
  end
  -- A sold auction's gold: the item that sold, kept with the entry when it
  -- was recorded (`ic`), else told by its subject (RV.SoldIcon); the coin
  -- below where that is chosen (RV.SoldShowsItem).
  if not icon and entry.k == "sold" and RV.SoldShowsItem() then
    icon = tonumber(entry.ic) or RV.SoldIcon(entry.sub, panel._bindGen)
  end
  if not icon and (entry.m or 0) > 0 then
    icon = "Interface\\Icons\\INV_Misc_Coin_01"
    -- A sale's coin wears the coin's gold edge; other gold's coin none.
    quality = T.SaleCoinQuality(entry.k, icon)
  end
  row.Icon:SetTexture(icon or "Interface\\Icons\\INV_Letter_02")
  -- The first item's quality mark on the icon's corner or before its name,
  -- as the list has it.
  local mark = stacks > 0 and RV.MarkOf(first) or nil
  RV.PaintQuality(row, mark, layout)
  RV.PaintNameMark(row, mark)
  -- Its count on the icon, the stack edge for more than one item, and the
  -- item's quality on the icon's edge.
  local firstCount = stacks > 0 and firstN or 0
  RV.PaintCount(row, firstCount, stacks, layout, quality, 0)

  -- History's arrangement (HV.Layout), with the columns History has: the
  -- age, the icon, the sender, what came out, and the money. Lined up, the
  -- money keeps its column on every row, so the list reads as a ledger, and
  -- what came out runs on into the money's column on a row with none, as a
  -- mail row's subject does; packed, each row's own (RV.Place).
  local cols = panel._hcols
  -- Sent (HV.Sent): the recipient where the sender goes, after a dim "to";
  -- the gold sent as spent, the C.O.D. asked as a C.O.D.
  local sent = panel._hsent == true
  -- A mail returned to one of the player's characters (`r`, Sent only):
  -- its mark where the money stands, no sum (RV.ReturnedText).
  local returned = sent and entry.r == true
  local kind = (not returned) and (sent and HV.SentKind(entry) or HV.MoneyKind(entry)) or nil
  row.sentRow = sent
  -- A system mail's sender is recorded as "": that is "unknown", not a name.
  local named = (entry.s ~= "" and entry.s) or nil
  local spec = panel._histSpec
  local el, text = spec.el, spec.text
  el.age, el.icon, el.sender, el.subject, el.money = row.Age, row.Icon, row.Sender, row.Subject, row.Money
  text.age = HV.EntryAge(entry, now, style)
  local outcome = R.OutcomeSender(entry.k, T.ROW)
  text.sender = outcome or (sent and HV.SentWho(entry)) or R.DisplaySender(named) or L()["SENDER_UNKNOWN"]
  -- On Forever, the first name alone, or the last, where History's
  -- arrangement asks for it and no other name listed shares it
  -- (RV.Firsts); a Sent row's after its "to".
  local firstName = ns.IsForever and named and not outcome and RV.Firsts.History(panel, named, sent) or nil
  if firstName then text.sender = sent and RV.Firsts.SentTo(firstName) or firstName end
  -- Received: the whole name or its short form where the column holds it
  -- (FN.Flex); a Sent row's names are never cut, and step not.
  RV.Firsts.Flex(spec, (firstName and not sent) and RV.Firsts.named or nil, firstName)
  -- Coloured by the class it has on the realm its record is from (`realm`:
  -- nil, this character's own).
  RV.PaintSender(row.Sender, not outcome and named or nil, realm, T.ROW)
  text.subject = HV.HistoryWhat(entry, RV.SaysCount(firstCount, layout))
  -- Written down to the coin the one-line rows are set to (RV.Down), so a
  -- mail reads here as it did in the Mail tab.
  local coins, down = RV.RowCoins(layout, row.Money), RV.Down()
  if returned then
    text.money = RV.ReturnedText(row.Money, T.ROW)
  else
    text.money = MoneyShown(kind, layout)
      and (sent and HV.SentMoney(entry, down, coins) or HV.HistoryMoney(entry, down, coins)) or nil
  end
  -- For the tooltip (HV.RowTip): whether the row shows less of the sender
  -- than the record has, the realm the record is from, and which money the
  -- row shows.
  row.tipShort = named ~= nil and not outcome and text.sender ~= named
  row.tipRealm, row.tipMoney = realm, text.money and kind or nil
  spec.layout = layout
  spec.size.icon = ROW_ICON_COMPACT
  spec.width = UsableWidth(panel.MailListChild, FALLBACK_PANEL_WIDTH - 2 * M.inset)
  spec.left, spec.trail, spec.gap = M.inset, M.inset, M.gap
  spec.cols = cols
  spec.senderCol = cols.sender and RV.SenderCol(panel, cols) or SENDER_MIN
  -- Sent: the name is never cut; another realm gives way first (RV.Place).
  spec.senderLeast = sent and cols.senderLeast or nil
  spec.senderBare = sent and not outcome and (firstName and text.sender or HV.SentWho(entry, true)) or nil
  spec.share, spec.two = nil, false
  spec.force = (kind == "cod") and "money" or nil
  spec.markW = RV.NameMarkRoom()
  spec.focus = RV.Focus()
  RV.Place(row, spec)
  row:Show()
end

-- entry -> what its money is, as a mail row's money is: "earned", "cod"
-- (a C.O.D. paid) or "spent" (a won auction's price), or nil.
function HV.MoneyKind(entry)
  if (entry.m or 0) > 0 then return "earned" end
  if (entry.c or 0) > 0 then return "cod" end
  if (entry.p or 0) > 0 then return "spent" end
  return nil
end

-- row, kind, amount -> whether the row's money column shows this amount of
-- this kind exactly (it shows one amount, in its short form).
function HV.MoneyOnRow(row, kind, amount)
  if row.tipMoney ~= kind or not row.Money:IsShown() then return false end
  return ns.Core.Formatting.FormatMoneyCompact(amount, RV.Down()) == Helpers().FormatMoney(amount)
end

-- entry -> one line per stack a History entry kept (MailMemory's
-- MM.Stack), as the Mail tab's icon lists a mail's (RV.ItemLine): its icon,
-- its name in its quality's colour with the crafting mark its link's name
-- carries, its count. Received and Sent alike; nothing for none.
function HV.TipStacks(entry)
  local Memory = ns.MailMemory
  local n = Memory.Stacks(entry)
  if n == 0 then return end
  local iconOf = C_Item and C_Item.GetItemIconByID
  local qualityOf = C_Item and C_Item.GetItemQualityByID
  for i = 1, n do
    local link, count = Memory.Stack(entry, i)
    local itemName = type(link) == "string" and link:match("%[(.-)%]") or nil
    local icon = (type(iconOf) == "function" and link) and iconOf(link) or nil
    local quality = (itemName and type(qualityOf) == "function") and qualityOf(link) or nil
    RV.ItemLine(icon or "Interface\\Icons\\INV_Misc_QuestionMark", itemName, quality, nil, count)
  end
end

-- label, t -> a History tooltip's time fact: the day, as the player's own
-- choice of date writes it (the day and the month's name, in the
-- language's order, where the row says an age), and the time. `tone`,
-- optional: the value in that tone ("warning").
function HV.TipTime(label, t, tone)
  t = tonumber(t)
  if not t or type(date) ~= "function" then return end
  local style = HV.AgeStyle()
  if not HV.DATE_KEYS[style] then style = (GetLocale() == "enUS") and "date_md" or "date_dm" end
  local T = Th()
  local text = HV.DateText(t, style, time()) .. " " .. date("%H:%M", t)
  T.TipFact(label, tone and T.TipTone(tone, text) or text)
end

-- f109 A01, A02: what Postbox took from a mail, said on the mail's own
-- tooltip (the Mail tab's RV.RowTip, Mail Memory's MM.RowTip) as History
-- says it. The inbox tells only what is left in a mail; what was taken,
-- when, and the letter's words are in the History entry its take wrote
-- (MailMemory's MM.HistoryTook). No guess: the entry is the one of the
-- box's character's History for the same sender and subject, written no
-- earlier than the mail could have arrived (`expires` less a mail's
-- longest life, MAIL_DAYS), and only where exactly one is
-- (MM.HistoryFind). The caller asks only for a read mail: a take reads a
-- mail, so an unread one was never taken from. Nothing here calls the
-- game, and a hover makes no table.
RV.MAIL_DAYS = 30
-- How many lines of the letter's words a mail's tooltip shows (his f109
-- A02 pick, "two"); History's shows the whole letter.
RV.WORDS_LINES = 2

-- realm, name (nil, nil: this character), sender, subject, expires -> the
-- History entry, or nil.
function RV.TookEntry(realm, name, sender, subject, expires)
  local Memory = ns.MailMemory
  if not (Memory and Memory.HistoryFind) then return nil end
  return Memory.HistoryFind(realm, name, sender, subject, (tonumber(expires) or 0) - RV.MAIL_DAYS * 86400)
end

-- entry, empty -> on a mail with nothing left in it (`empty`), what it
-- held: each stack a line (HV.TipStacks), the gold (Held, positive), the
-- C.O.D. it cost (negative), as History's tooltip has them. A mail still
-- holding something says what it holds now (Holds), and nothing here.
function RV.TookFacts(entry, empty)
  if not empty then return end
  local T, L0, H = Th(), L(), Helpers()
  HV.TipStacks(entry)
  local m, c = tonumber(entry.m) or 0, tonumber(entry.c) or 0
  if m > 0 then T.TipFact(L0["TIP_HELD"], T.TipTone("positive", H.FormatMoney(m))) end
  if c > 0 then T.TipFact(L0["LABEL_COD"], T.TipTone("negative", H.FormatMoney(c))) end
end

-- entry -> Collected: the day and the time, as History writes them.
function RV.TookTime(entry)
  HV.TipTime(L()["TIP_COLLECTED"], entry.t)
end

-- expires, warn -> a waiting mail's Expires: the day and the time it ends,
-- dated as Collected is (f117 T01), in the warning tone where the row's
-- time would warn. The Mail tab's RV.RowTip (from the header's days left)
-- and Mail Memory's MM.RowTip (from the record) say it where Time left
-- stood.
function RV.TipExpires(expires, warn)
  HV.TipTime(L()["ROWS_REM_EXPIRES"], expires, warn and "warning" or nil)
end

do
  local R = CT.RowRules
  R.TookEntry, R.TookFacts, R.TookTime, R.WORDS_LINES = RV.TookEntry, RV.TookFacts, RV.TookTime, RV.WORDS_LINES
  R.TipExpires = RV.TipExpires
end

-- row -> the tooltip of a History row, in the mail rows' format (RV.RowTip).
-- History is the record, so it repeats who and what the mail held whatever
-- the row shows: the subject; From, the sender whole; every stack, a line
-- each (HV.TipStacks); Held, the gold, exact; a sold auction's Sale,
-- Deposit and AH fee where its invoice was kept (`dp`, `ct`); the C.O.D.
-- paid and a won auction's price, each unless the row shows exactly that;
-- Collected, the day and the time; then what the letter said, kept because
-- the mail itself may be gone. A History row takes nothing on a click (the
-- lock answers it, HV.RowClick): no hint.
function HV.RowTip(row)
  local entry = row.entry
  if not entry then return false end
  if row.sentRow then return HV.SentRowTip(row) end
  local T, L0, H = Th(), L(), Helpers()
  local named = (entry.s ~= "" and entry.s) or nil
  T.TipRow(row)
  T.TipTitle((entry.sub and entry.sub ~= "") and entry.sub or named or L0["SENDER_UNKNOWN"])
  -- A mail of the player's that came back, as the Inbox tooltip said it
  -- (`rt`, kept from the header when the entry was written).
  if entry.rt then T.TipLine(T.TipTone("muted", RV.ReturnedTip())) end
  if named then T.TipFact(L0["TIP_FROM"], RV.TipSender(named, row.tipRealm)) end
  HV.TipStacks(entry)
  local m, c, p = entry.m or 0, entry.c or 0, entry.p or 0
  if m > 0 then T.TipFact(L0["TIP_HELD"], T.TipTone("positive", H.FormatMoney(m))) end
  -- A sale's breakdown, from its invoice as it was kept when the gold was
  -- taken: the deposit that came back and the auction house's cut, so the
  -- price it sold for is the gold less the one plus the other. A sale
  -- recorded before these were kept has neither and reads as before.
  if entry.k == "sold" and m > 0 then
    local dp, ct = tonumber(entry.dp) or 0, tonumber(entry.ct) or 0
    if dp > 0 or ct > 0 then
      T.TipFact(L0["LABEL_SALE"], H.FormatMoney(m - dp + ct))
      if dp > 0 then T.TipFact(L0["LABEL_DEPOSIT"], H.FormatMoney(dp)) end
      if ct > 0 then T.TipFact(L0["LABEL_AH_COMMISSION"], H.FormatMoney(ct)) end
    end
  end
  if c > 0 and not HV.MoneyOnRow(row, "cod", c) then
    T.TipFact(L0["LABEL_COD"], T.TipTone("negative", H.FormatMoney(c)))
  end
  if p > 0 and not HV.MoneyOnRow(row, "spent", p) then
    T.TipFact(L0["LABEL_PURCHASE"], T.TipTone("negative", H.FormatMoney(p)))
  end
  HV.TipTime(L0["TIP_COLLECTED"], entry.t)
  RV.TipWhy(entry.k)

  if type(entry.b) == "string" and entry.b ~= "" then
    T.TipBlank()
    GameTooltip:AddLine(entry.b, T.TIP_MUTED, T.TIP_MUTED, T.TIP_MUTED, true)
  end
  T.TipRowShow(row)
  return true
end

-- History's search, by the rule every list's search follows (Helpers.
-- SearchHaystack, H.SearchFinds): an entry is found by its sender (on Sent,
-- the recipient), the auction outcome its row says in the sender's place,
-- its subject, or any item's name. Each piece is tested where it stands,
-- by a pattern that matches it in either case (Strings.FoldPattern), so
-- nothing is folded and nothing is kept per entry: a search of every
-- character's History -- forty months of a thousand entries -- makes no
-- copy of what it reads. A match is one piece's, as the haystack's
-- separator kept it. Only an item name the rows write without its quality
-- mark (RV.MarkOnName off) is folded first, since the mark it drops sits
-- inside the name: once per link, in HV.names, the one table the search
-- keeps -- bounded, let go whole only where a list's build starts, and
-- with everything else the search holds when the search is cleared,
-- History is left or the mailbox closes (HV.ForgetSearch).
HV.NAMES_MAX = 2048
HV.names, HV.namesN = {}, 0
HV.labels = {}
-- The last search's list, which a longer query narrows (HV.BuildHistoryList).
HV.prev = {}
-- A list of every character's matches longer than this is let go with the
-- search: a table keeps every slot it ever grew to.
HV.LONG = 2048

function HV.ForgetSearch(panel, closing)
  if HV.namesN > 0 then HV.names, HV.namesN = {}, 0 end
  -- The mailbox closed: the widths and texts History keeps (below) go too.
  if closing then
    HV.widths = {}
    HV.mtext = { t = {}, n = 0, hexP = false, hexN = false }
  end
  if HV.prev.q then HV.prev = {} end
  -- The long list is let go where it was built: `HV.long` is its owner,
  -- the Mail tab's panel or a host (HV.Host).
  if panel and HV.long == panel then
    HV.long = nil
    panel._history = {}
  end
end
RV.ForgetHistorySearch = HV.ForgetSearch

-- Where a build with a query starts: the folded names let go if the
-- quality-mark option changed what a name carries, or they filled the table.
-- -> whether names are written without their mark.
function HV.SearchFresh()
  local mode = RV.MarkOnName()
  if HV.searchMode ~= mode or HV.namesN >= HV.NAMES_MAX then
    HV.searchMode = mode
    if HV.namesN > 0 then HV.names, HV.namesN = {}, 0 end
  end
  return not mode
end

-- link, markOff -> how its name is searched, kept in HV.names: the name as
-- the list writes it, folded (HV.ItemName), where the rows drop a quality
-- mark from inside it (`markOff`); false, searched where it stands.
function HV.LinkName(link, markOff)
  local name = false
  if markOff then
    local open = link:find("[", 1, true)
    local close = open and link:find("]", open + 1, true)
    local mark = close and link:find("|A:", open + 1, true)
    if mark and mark < close then name = Helpers().Lower(HV.ItemName(link) or "") end
  end
  if HV.namesN < HV.NAMES_MAX then
    HV.names[link] = name
    HV.namesN = HV.namesN + 1
  end
  return name
end

-- An auction outcome's words, as the haystack has them: without colour
-- codes, folded. One per outcome; the locale is fixed for the session.
function HV.LabelFold(k)
  local label = HV.labels[k]
  if label then return label end
  label = L()[AUCTION_OUTCOME[k].key]
  if type(label) ~= "string" then
    label = ""
  elseif label:find("|", 1, true) then
    label = (label:gsub("|c%x%x%x%x%x%x%x%x", ""))
    label = (label:gsub("|r", ""))
  end
  label = Helpers().Lower(label)
  HV.labels[k] = label
  return label
end

-- The haystack itself, made and not kept: for a query FoldPattern cannot
-- read (not whole UTF-8), which a search box never gives.
HV.searchParts = {}
function HV.Haystack(entry)
  local Memory = ns.MailMemory
  local n = Memory.Stacks(entry)
  local outcome = AUCTION_OUTCOME[entry.k]
  local names = HV.searchParts
  for j = 1, n do names[j] = HV.ItemName((Memory.Stack(entry, j))) or "" end
  local text = Helpers().SearchHaystack(entry.s, outcome and L()[outcome.key], entry.sub, names, n)
  for j = n, 1, -1 do names[j] = nil end
  return text
end

-- Per build, whether each outcome's words hold the query (HV.LabelFold):
-- four answers, asked of every entry.
HV.hit = {}
function HV.LabelHits(query)
  for k in pairs(AUCTION_OUTCOME) do
    HV.hit[k] = HV.LabelFold(k):find(query, 1, true) ~= nil
  end
end

-- entry -> whether the query (folded; `pat` and `cross` its FoldPattern,
-- `markOff` from HV.SearchFresh) is in it. HV.find is Strings.FoldFind
-- and HV.hit the outcomes' answers, both set where the build starts. Where
-- the pattern cannot over-match (no `cross`), a piece it is not found in
-- anywhere is done with in one find.
function HV.Finds(entry, query, pat, cross, markOff)
  if not pat then return Helpers().SearchFinds(HV.Haystack(entry), query) end
  local text = entry.s
  if type(text) == "string" then
    if cross then
      if HV.find(text, query, pat, true) then return true end
    elseif text:find(pat) then
      return true
    end
  end
  local k = entry.k
  if k and HV.hit[k] then return true end
  text = entry.sub
  if type(text) == "string" then
    if cross then
      if HV.find(text, query, pat, true) then return true end
    elseif text:find(pat) then
      return true
    end
  end
  local Memory = ns.MailMemory
  local items = Memory.Stacks(entry)
  if items == 0 then return false end
  local names = HV.names
  -- An item's link is always a string: History records an item only by
  -- its link (MailMemory's HistoryTook), and Sent by the links it posted.
  for j = 1, items do
    local link = (Memory.Stack(entry, j))
    local name = names[link]
    if name == nil then name = HV.LinkName(link, markOff) end
    if name then
      if name:find(query, 1, true) then return true end
    -- A link the query is nowhere in holds no match in its name: only the
    -- rest is looked at closer (HV.ItemFinds).
    elseif link:find(pat) and HV.ItemFinds(link, query, pat, cross) then
      return true
    end
  end
  return false
end

-- link -> whether the item's name holds the query: the link's first [...]
-- (HV.ItemName), searched where it stands.
function HV.ItemFinds(link, query, pat, cross)
  local open = link:find("[", 1, true)
  local close = open and link:find("]", open + 1, true)
  if not close then return false end
  return HV.find(link, query, pat, cross, open + 1, close - 1)
end

-------------------------------------------------------------
-- History's columns, measured once
--
-- A list's columns are its widest texts, and a month of History is a
-- thousand of them. What each entry's texts measure is kept, by what makes
-- the text rather than by the entry: a sum by its kind and its reading
-- (Formatting.CompactKey: 1373g and 1373g 50s are one text), a sender by
-- its name, an age by the stretch of time it reads the same for. So a
-- refresh measures nothing it measured before and makes no text: the
-- widths are kept until what they were measured in moves -- the measuring
-- generation (RV.MeasureScale), the host's face (Theme.FontGeneration),
-- the sample's font and shadow, the coins' set and whether this client
-- counts their room (RV.CoinExtra) -- and let go whole then, or where a
-- build starts once full; never in the middle of one.
-------------------------------------------------------------

-- The sums' texts in letters, made once per kind and reading (the coins'
-- are RV.CoinText's): 1 earned (+, the positive ink), 2 spent (-, the
-- negative), 3 a C.O.D. asked on Sent (its label, the negative); `brief`,
-- down to which coin (RV.Down). Kept for
-- the rows drawn, which a rebind draws again; a text the list's measuring
-- makes (`passing`) is not kept, since its width is (HV.Widths). Let go
-- when the inks move, where a build starts once full, and when the mailbox
-- closes.
HV.MONEY_MAX = 256
HV.mtext = { t = {}, n = 0, hexP = false, hexN = false }
function HV.LetterText(class, amount, passing, brief)
  local T = Th()
  local C = HV.mtext
  local hexP, hexN = T.InkHex("positive", T.ROW), T.InkHex("negative", T.ROW)
  if hexP ~= C.hexP or hexN ~= C.hexN then
    C.t, C.n, C.hexP, C.hexN = {}, 0, hexP, hexN
  end
  local Fm = ns.Core.Formatting
  local key = class * 1e10 + Fm.CompactKey(amount, brief)
  local text = C.t[key]
  if text then return text end
  local figure = Fm.FormatMoneyCompact(amount, brief or true)
  if class == 1 then
    text = T.Colorize("positive", "+" .. figure, T.ROW)
  elseif class == 2 then
    text = T.Colorize("negative", "-" .. figure, T.ROW)
  else
    text = T.Colorize("negative", L()["LABEL_COD"] .. figure, T.ROW)
  end
  if C.n < HV.MONEY_MAX and not passing then
    C.t[key] = text
    C.n = C.n + 1
  end
  return text
end

-- One record of widths per column ("money", "age", "sender", and Sent's
-- "to", whose names are keyed as Received's are): `w`, keyed as above; `n`
-- how many; the stamp of what they were measured in.
HV.W_MAX = 4096
HV.widths = {}

-- panel, column, sample[, coins] -> the widths of that column measured in
-- `sample` for this build, let go first if they were measured in anything
-- else (above).
function HV.Widths(panel, column, sample, coins)
  local W = HV.widths[column]
  if not W then
    W = { w = {}, n = 0 }
    HV.widths[column] = W
  end
  local path, size, flags = sample:GetFont()
  local shadow = sample.GetShadowOffset and sample:GetShadowOffset() or 0
  local T = Th()
  local face = type(T.FontGeneration) == "function" and T.FontGeneration() or 0
  local gen, counted = panel._measureGen or 0, RV.COIN.counted
  if W.gen ~= gen or W.face ~= face or W.path ~= path or W.size ~= size or W.flags ~= flags
      or W.shadow ~= shadow or W.counted ~= counted or W.coins ~= coins or W.sample ~= sample
      or W.n >= HV.W_MAX then
    if W.n > 0 then W.w, W.n = {}, 0 end
    W.gen, W.face, W.path, W.size, W.flags, W.shadow, W.counted, W.coins = gen, face, path, size, flags, shadow,
      counted, coins
    W.sample = sample
  end
  return W
end

-- W, key, width -> the width kept (a font not laid out yet measures zero,
-- which is never kept, as MeasureWith keeps none).
function HV.Keep(W, key, width)
  if width > 0 and W.n < HV.W_MAX then
    W.w[key] = width
    W.n = W.n + 1
  end
  return width
end

-- An outcome's key among the senders' widths: a mark no name holds first.
HV.OKEY = {}
function HV.FillKeys()
  for k in pairs(AUCTION_OUTCOME) do HV.OKEY[k] = "\001" .. k end
end
HV.FillKeys()

-- How long an age reads the same: after HV.EntryAge(entry, now, style)
-- wrote `t`'s, the times either side of it that read the same, as
-- `lo`, `hi` and how they bound it (1: lo < t <= hi, the ages; 2: lo <= t
-- < hi, the days). nil where it cannot say.
function HV.AgeSpan(t, now, style)
  if HV.DATE_KEYS[style] then
    local at = HV.dayAt
    local lo, hi = HV.dayLo[at], HV.dayHi[at]
    if at > 0 and lo and t >= lo and t < hi then return lo, hi, 2 end
    return nil
  end
  local s = max(0, now - t)
  local from, to
  if s < 3600 then
    local v = max(1, floor(s / 60))
    from, to = (v == 1) and 0 or v * 60, v * 60 + 60
  elseif s < 86400 then
    local v = floor(s / 3600)
    from, to = v * 3600, min(v * 3600 + 3600, 86400)
  else
    local v = floor(s / 86400)
    from, to = v * 86400, v * 86400 + 86400
  end
  -- s in [from, to): t in (now - to, now - from], and every later t where
  -- the age is the least there is (a clock behind the record).
  return now - to, (from == 0) and math.huge or now - from, 1
end

-- Whether History's list is every character's (HV.BuildHistoryList): the
-- toggle on, something typed, and Mail Memory there to say who they are.
function HV.SearchingAll(panel, query)
  local Memory = AV.Memory()
  return query ~= "" and panel._searchAll == true
    and Memory ~= nil and Memory.HistoryCharacters ~= nil
end

-- The history view's list, newest first, narrowed by the search; its totals
-- for the banner; its columns, measured as the mail list measures its own.
-- Searching every character's History (HV.SearchingAll), each character's
-- matches follow a heading with its name, this character's first, as a
-- search of every box lists them. The headings are Mail Memory's list of
-- those characters, whose items are made to be drawn as headings, so a
-- keystroke builds nothing; `_hmatched` and `_hchars` count what it found.
--
-- A query that holds the last one (typing on, "sto" after "st") can find
-- nothing the last did not, so it is asked only of the last one's list,
-- narrowed where it stands -- when that list was built from records nothing
-- has written to since (MailMemory's recordWrites), on the same half, the
-- same characters, order and filters (told by their count of changes,
-- panel._sfGen). The order needs no sorting again: the
-- most gold first breaks its ties by the place each held, which a
-- narrowing keeps. Anything else walks the records.
function HV.BuildHistoryList(panel, query)
  local out = panel._history
  -- A search let go: what it held goes with it.
  if query == "" and (HV.prev.q or HV.namesN > 0 or HV.long == panel) then
    HV.ForgetSearch(panel)
    out = panel._history
  end
  local Memory = ns.MailMemory
  -- Received or Sent (HV.Sent), the rows' rule for this list.
  local sent = HV.Sent(panel)
  panel._hsent = sent
  -- Its order and its filter (RV.SortOf, RV.ShowOf): the newest first
  -- walks each record from its end, the oldest first from its start, and
  -- the most or least gold sorts what was listed (RV.SortRuns).
  local half = sent and "sent" or "received"
  local order = RV.SortOf(half)
  local show = RV.ShowOf(panel, half)
  local step = (order == "oldest") and 1 or -1
  local chars = HV.SearchingAll(panel, query)
    and (sent and Memory.SentCharacters or Memory.HistoryCharacters)() or nil
  local found = 0
  local pat, cross, never, markOff
  if query ~= "" then
    markOff = HV.SearchFresh()
    pat, cross, never = ns.Core.Strings.FoldPattern(query)
    HV.find = ns.Core.Strings.FoldFind
    HV.LabelHits(query)
  end
  local list = HV.NONE
  -- The arrange mode's Preview mail: History's samples (RV.PreviewHistory).
  if not chars then
    list = panel._preview and RV.PreviewHistory() or HV.Record(panel, Memory, sent)
  end
  -- The last search's list, narrowed (above)?
  local writes = Memory and Memory.recordWrites or 0
  -- The record walked (every character's: none here, each taken up in turn).
  local record = list
  local prev = HV.prev
  local narrow = query ~= "" and prev.q ~= nil and prev.out == out and prev.n == #out
    and query:find(prev.q, 1, true) ~= nil and prev.sent == sent and prev.chars == chars
    and prev.list == record and prev.order == order and prev.show == show and prev.writes == writes
    and prev.markOff == markOff and prev.alt == panel._alt and prev.gen == panel._sfGen
  if not narrow then Clear(out) end
  local R = CT.RowRules
  -- The measuring sample: the Mail tab's first mail row, or a host's own
  -- row in the same faces (HV.Host: Mail Memory's).
  local sample = panel.HistSample and panel.HistSample(panel) or AcquireRow(panel, 1)
  local cap = SenderColumnWidth(panel, sample.Sender)
  local cols = panel._hcols
  -- A packed row measures its own figures as the columns are measured here.
  RV.MeasureIn(panel._histSpec, panel, nil, sample.ColMoney, nil, sample.ColTime)
  cols.sender, cols.money, cols.age, cols.senderLeast = 0, 0, 0, 0
  local layout = HV.Layout()
  local showSender, showAge = layout.shown.sender, layout.shown.age
  -- Received only: a sent row's names are never cut (RV.Place).
  -- The width added past the window's smallest: the Mail tab's, or a
  -- host's own (HV.Host).
  RV.SenderBegin(panel, cols, (showSender and not sent) and cap or 0, panel.SenderPast and panel.SenderPast(panel) or nil)
  local style = HV.AgeStyle()
  -- Whether the gold column shows each kind, asked once for the list rather
  -- than once per entry: a month of History is a thousand of them.
  local showEarned, showSpent = MoneyShown("earned", layout), MoneyShown("spent", layout)
  local coins = RV.RowCoins(layout, sample.ColMoney)
  -- The widths kept for each column (HV.Widths); the letters' texts let go
  -- here if they filled their record.
  if HV.mtext.n >= HV.MONEY_MAX then HV.mtext.t, HV.mtext.n = {}, 0 end
  local moneyW = HV.Widths(panel, "money", sample.ColMoney, coins)
  local senderW = showSender and HV.Widths(panel, sent and "to" or "sender", sample.Sender) or nil
  local ageW = showAge and HV.Widths(panel, "age", sample.ColTime) or nil
  local look = coins and 5e9 or 0
  local CompactKey, down = ns.Core.Formatting.CompactKey, RV.Down()
  local earned, spent = 0, 0
  -- The ages are drawn at the moment they are measured at (HV.UpdateHistoryRows).
  local now = time()
  panel._hNow = now
  -- The stretch the last age measured reads the same for (HV.AgeSpan).
  local ageLo, ageHi, ageHow = 0, -1, 1
  -- What is listed: a walk over this character's record, or over each
  -- character's in turn, each character's matches under its heading. Or,
  -- narrowing, over the last list itself, written back over its own front.
  local Finds = HV.Finds
  local searching = query ~= ""
  local head, headed, w = nil, false, 0
  if never then
    -- A letter no folded text holds: nothing is found.
    Clear(out)
  elseif narrow then
    local n = #out
    for r = 1, n do
      local entry = out[r]
      if entry.header then
        head, headed = entry, false
      elseif Finds(entry, query, pat, cross, markOff) then
        if head and not headed then
          headed = true
          found = found + 1
          w = w + 1
          out[w] = head
        end
        w = w + 1
        out[w] = entry
      end
    end
    for k = n, w + 1, -1 do out[k] = nil end
  else
    local c, records = 0, chars and #chars or 1
    -- At most the newest History holds of each record: one runs a little
    -- past it between trims (MailMemory's PruneHistory).
    local held = HV.Holds()
    while c < records do
      c = c + 1
      if chars then
        head = chars[c]
        list = (sent and (Memory.SentListedOf or Memory.SentOf) or Memory.HistoryOf)(head) or HV.NONE
      end
      headed = false
      local first, last = max(1, #list - held + 1), #list
      if step < 0 then first, last = last, first end
      for i = first, last, step do
        local entry = list[i]
        local keep = not searching or Finds(entry, query, pat, cross, markOff)
        if keep and show then keep = RV.HistoryShows(show, entry, sent) end
        if keep then
          if head and not headed then
            headed = true
            found = found + 1
            w = w + 1
            out[w] = head
          end
          w = w + 1
          out[w] = entry
        end
      end
    end
  end
  -- Then what it adds up to, and the columns: each entry listed, once. The
  -- widest so far are held here and written to the columns after.
  local colSender, colLeast, colMoney, colAge = 0, 0, 0, 0
  local sw, mw, aw = senderW and senderW.w, moneyW.w, ageW and ageW.w
  for k = 1, #out do
    local entry = out[k]
    if not entry.header then
      -- A mail returned (`r`) is no money of this character's either way.
      if not entry.r then
        earned = earned + (entry.m or 0)
        spent = spent + (entry.c or 0) + (entry.p or 0)
      end
      local to = entry.s
      if sent and showSender then
        -- Sent: every recipient whole, so the column is its widest name
        -- (with another realm), past the cap; and the widest without a
        -- realm is the least a row may cut it to (RV.Place, RV.FitSender).
        -- Each kept by the name as addressed: the full one under it, the
        -- bare one under the name and a mark no name holds.
        if type(to) == "string" and to ~= "" then
          local width = sw[to]
          if not width then
            width = HV.Keep(senderW, to, MeasureWith(panel, sample.Sender, HV.SentWho(entry)) + 2)
          end
          if width > colSender then colSender = width end
          if width > colLeast then
            local key = to .. "\001"
            local least = sw[key]
            if not least then
              least = HV.Keep(senderW, key, MeasureWith(panel, sample.Sender, HV.SentWho(entry, true)) + 2)
            end
            if least > colLeast then colLeast = least end
          end
        end
      elseif showSender and (colSender < cap or cols.senderWide < panel._senderTo) then
        -- An outcome's words, kept under the outcome; a sender's, under
        -- the name as recorded (a system mail's "" among them). Never past
        -- the cap.
        local k = AUCTION_OUTCOME[entry.k] and entry.k or nil
        local key = k and HV.OKEY[k] or to or ""
        local width = sw[key]
        if not width then
          local label = (k and L()[AUCTION_OUTCOME[k].key]) or R.DisplaySender(to) or ""
          width = HV.Keep(senderW, key, MeasureWith(panel, sample.Sender, label) + 2)
        end
        if width > colSender then colSender = min(width, cap) end
        if width > cols.senderWide then cols.senderWide = min(width, SENDER_MAX) end
      end
      -- Its sum's class (HV.LetterText), and whether the column shows its
      -- kind: earned and spent as the column's choice says, a C.O.D. always.
      local class, amount, shown = nil, entry.m or 0, true
      if entry.r then
        -- A mail returned: its mark where the money stands (HV.Returned),
        -- the arrow's width with it (RV.FateExtra, from MeasureWith).
        local text = RV.ReturnedText(sample.ColMoney, ns.Theme.ROW)
        local width = mw[text]
        if not width then width = HV.Keep(moneyW, text, MeasureWith(panel, sample.ColMoney, text)) end
        if width > colMoney then colMoney = width end
        amount = 0
      elseif amount > 0 then
        if sent then class, shown = 2, showSpent else class, shown = 1, showEarned end
      else
        amount = entry.c or 0
        if amount > 0 then
          class = sent and 3 or 2
        elseif not sent then
          amount = entry.p or 0
          if amount > 0 then class, shown = 2, showSpent end
        end
      end
      if class then
        if shown then
          local key = class * 1e10 + look + CompactKey(amount, down)
          local width = mw[key]
          if not width then
            local text = sent and HV.SentMoney(entry, down, coins, true) or HV.HistoryMoney(entry, down, coins, true)
            width = HV.Keep(moneyW, key, MeasureWith(panel, sample.ColMoney, text))
          end
          if width > colMoney then colMoney = width end
        end
      end
      -- The age's column is as wide as the widest age listed, in the words
      -- chosen: whatever the language and wording, no age is cut. Written
      -- and measured again only where an entry's age reads otherwise than
      -- the last one's.
      if showAge then
        local t = tonumber(entry.t) or now
        local same
        if ageHow == 1 then same = t > ageLo and t <= ageHi else same = t >= ageLo and t < ageHi end
        if not same then
          local age = HV.EntryAge(entry, now, style)
          local width = aw[age]
          if not width then width = HV.Keep(ageW, age, MeasureWith(panel, sample.ColTime, age) + 2) end
          if width > colAge then colAge = width end
          local lo, hi, how = HV.AgeSpan(t, now, style)
          if lo then ageLo, ageHi, ageHow = lo, hi, how else ageLo, ageHi, ageHow = 0, -1, 1 end
        end
      end
    end
  end
  cols.sender, cols.senderLeast, cols.money, cols.age = colSender, colLeast, colMoney, colAge
  RV.SenderEnd(panel, cols, sent and "sent" or VIEW_HISTORY, query)
  -- Whether this client counts the coins' room is found (RV.CoinExtra)
  -- before the first coin text is measured, so what was measured here was
  -- measured knowing it.
  moneyW.counted = RV.COIN.counted
  -- A narrowed list keeps its order (above).
  if RV.HISTORY_SORTERS[order] and not narrow then RV.SortRuns(out, RV.HISTORY_SORTERS[order]) end
  panel._hmatched = chars and (#out - found) or nil
  panel._hchars = chars and found or nil
  -- What a longer query may narrow (above), kept only for a search.
  if query ~= "" then
    prev.q, prev.out, prev.n, prev.sent, prev.chars, prev.list = query, out, #out, sent, chars, record
    -- Read after the walk: a record pruned as it was read moved it.
    -- The filters are one set of flags for the whole visit, so a change to
    -- them is told by its count (panel._sfGen), never by the set.
    prev.order, prev.show, prev.markOff, prev.alt, prev.gen = order, show, markOff, panel._alt, panel._sfGen
    prev.writes = Memory and Memory.recordWrites or 0
    if chars and #out > HV.LONG then HV.long = panel end
  elseif prev.q then
    HV.prev = {}
  end
  return earned, spent
end

-- The note under History: the days it keeps; or, over every character's
-- History, what the search found and on how many characters, as the note
-- over a search of every box says (AV.Build).
function HV.Note(panel)
  local matched = panel._hmatched
  if not matched then return HV.SideText(panel, "note") end
  local note = ns.Plural("MEMORY_MATCHES", matched)
  if (panel._hchars or 0) > 1 then
    note = note .. "  " .. ns.Plural("MEMORY_ON_CHARACTERS", panel._hchars)
  end
  return note
end

-- The headings of a search of every character's History: Mail Memory's
-- rows, as the search of every box has them, pooled by slot apart from
-- History's own.
function HV.Head(panel, slot)
  local heads = panel._hheads
  local row = heads[slot]
  if row then return row end
  row = ns.MailMemory.NewRow(panel.MailListChild)
  row:SetHeight(COMPACT_ROW_HEIGHT)
  heads[slot] = row
  return row
end

function HV.HideHeads(panel, from)
  local heads = panel._hheads
  for i = from or 1, #heads do heads[i]:Hide() end
end

function HV.UpdateHistoryRows(panel)
  local stride = COMPACT_ROW_HEIGHT + ROW_GAP
  panel._rowStride = stride
  local list = panel._history
  local scroll = panel.MailListScroll
  local viewport = scroll:GetHeight() or 0
  local offset = scroll:GetVerticalScroll() or 0
  local first = max(1, floor(offset / stride) + 1)
  local last = first - 1
  if viewport > 0 then last = min(#list, ceil((offset + viewport) / stride)) end

  local pool = panel._hrows
  local now = panel._hNow or time()
  local style = HV.AgeStyle()
  local used, heads = 0, 0
  -- The realm of the record each entry is from, for its sender's class:
  -- over every character's History, the heading's it stands under -- the
  -- one above the first entry bound, then each heading passed -- as Mail
  -- Memory's search of every box has it (MM.RowRealm); nil, this
  -- character's own.
  local realm
  -- Whose record each entry is from, for a Sent row's tooltip: the heading
  -- it stands under, the character picked, or nil (this one).
  local who = panel._alt
  if who then realm = who.realm end
  if panel._hchars then
    for k = first, 1, -1 do
      local e = list[k]
      if e and e.header then
        realm, who = e.realm, e
        break
      end
    end
  end
  for i = first, last do
    local entry = list[i]
    local y = -((i - 1) * stride)
    local row
    if entry.header then
      -- A character's heading, over every character's History: not a
      -- button, since History has no view of another character's own.
      heads = heads + 1
      realm, who = entry.realm, entry
      row = HV.Head(panel, heads)
    else
      used = used + 1
      row = pool[used]
      if not row then
        row = HV.BuildHistoryRow(panel)
        pool[used] = row
      end
    end
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", panel.MailListChild, "TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", panel.MailListChild, "TOPRIGHT", 0, y)
    if entry.header then
      ns.MailMemory.FillRow(row, entry, now, nil, i, nil, entry.realm)
    else
      HV.BindHistoryRow(panel, row, entry, i, now, style, realm)
      row.tipWho = who
    end
  end
  for i = used + 1, #pool do
    pool[i].entry = nil
    pool[i]:Hide()
  end
  HV.HideHeads(panel, heads + 1)
end

-------------------------------------------------------------
-- History :: Received and Sent
--
-- History has two halves: what Postbox collected (Received, as it always
-- was) and what it sent (Sent, Core/MailMemory.lua 2d). While History is on
-- screen the two halves stand joined to the clock that opened it, clock,
-- Received and Sent in one ring, so the switch reads as part of History; it
-- is not there otherwise, and the clock stands alone. Received is the
-- start, and the choice is kept for the session (`_hside`).
--
-- Sent's rows are History's rows -- the same pool, arrangement, options,
-- search and every-character search -- with the recipient where the sender
-- goes, after a dim "to", the gold sent in the spent red and a C.O.D.
-- asked as every C.O.D. is written; the band totals the two. Its rows do nothing
-- on a click, as Received's do not.
--
-- And whose: the character picker chooses whose mail is on screen, the
-- segments which list. Another character's History and Sent are view-only,
-- as its box is.
-------------------------------------------------------------

-- The search's narrowest while the switch is on screen: it gives up width
-- down to this before the window is made wider for the switch.
RV.SEARCH_FLOOR = 96

-- The room the every-character toggle takes in the search box
-- (Theme.CreateSearchBox, Place: the clear button 22 in from the end with
-- it and 4 without). History's placeholder is fitted as if it were there on
-- both halves (RV.FitPlaceholder).
RV.TOGGLE_ROOM = 18

-- Whether Sent is the half on screen (Preview mail is History's samples,
-- which are Received's).
function HV.Sent(panel)
  return panel._hside == "sent" and not panel._preview
end

-- For the search box (AV.PaintSearch): Sent is the list on screen.
function RV.SentShown(panel)
  return panel ~= nil and panel.viewMode == VIEW_HISTORY and HV.Sent(panel)
end

-- The switch, built once with the row (BuildViewToggle): one control with
-- the clock, as the mockup draws it. The ring round the clock and both
-- halves is the row's own (a texture of the container, so it is always
-- under the plates); the halves are the house's segment plates on a holder
-- with their own rings put away, each overlapping the plate before it by
-- the ring's width, and the clock puts its own away while joined
-- (RV.JoinClock), so each line between two parts is the ring showing
-- through the one column neither fill covers -- one ring, single dividers,
-- whatever a skin or style paints the plates with (every look leaves these
-- plates Postbox's own: neither host skin takes a segment over). The chosen
-- half is selected as any segment is: its fill, its caption in the accent
-- and its underline; the clock is selected as the list on screen is, its
-- fill and its underline, as the Inbox is while the Inbox is on screen.
function RV.BuildSides(panel, container)
  local T = Th()
  local sides = { opts = {} }
  local holder = CreateFrame("Frame", nil, container)
  -- The row's height: the Mail tab's segments', or a host's own bar's
  -- (`_sideH`, Mail Memory's: HV.Host).
  holder:SetHeight(panel._sideH or T.Metrics.segmentHeight)
  local ring = container:CreateTexture(nil, "BACKGROUND", nil, -1)
  ring:SetPoint("TOPLEFT", container.history, "TOPLEFT", 0, 0)
  ring:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
  ring:Hide()
  holder.Ring = ring
  holder:Hide()
  sides.holder = holder
  local ids = { "received", "sent" }
  local keys = { "SENT_VIEW_RECEIVED", "SENT_VIEW_SENT" }
  for i = 1, 2 do
    local seg = T.CreatePlate(holder, "segment")
    -- Its ring is the holder's; hidden, a repaint only recolours it.
    if seg._edge then seg._edge:Hide() end
    seg.sideId = ids[i]
    seg:SetText(L()[keys[i]])
    -- A right-click on either half leaves History, as the History
    -- button's does (RV.LeaveHistory); it opens again on this half.
    seg:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    seg:SetScript("OnClick", function(self, button)
      if button == "RightButton" then
        RV.LeaveHistory(panel)
        return
      end
      HV.SetSide(panel, self.sideId)
    end)
    sides[i] = seg
  end
  container.sides = sides
end

-- The halves' selection and the holder's ring, in the ring the plates
-- would wear at rest: their tokens' (a style's, Theme.PlateTokens) or the
-- palette's. Run with every repaint of the row, which every change of
-- accent, Mode or host looks reaches (Theme.RepaintAccentIcons).
function RV.PaintSides(panel)
  local sides = panel.ViewToggle.sides
  local on = HV.Sent(panel) and 2 or 1
  local T = Th()
  for i = 1, 2 do T.SetPlateSelected(sides[i], i == on) end
  local c = (T.PlateTokens(sides[1]) or T.Colors).plateEdge
  if c then sides.holder.Ring:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
end

-- The switch measured, while History is on screen: each half as wide as
-- its own caption needs, the second over the first's last column (the
-- divider), and the clock joined to them (RV.JoinClock). Returns the
-- holder's width, 0 while the switch is not there; the row places the
-- holder over the clock's last column (LayoutViewToggle).
function RV.LayoutSides(panel, container)
  local sides = container.sides
  if not sides then return 0 end
  local hist = container.history
  local on = panel.viewMode == VIEW_HISTORY and hist ~= nil and hist:IsShown()
  panel._sidesOn = on
  local holder = sides.holder
  holder:SetShown(on)
  holder.Ring:SetShown(on)
  if hist then RV.JoinClock(hist, on) end
  if not on then return 0 end
  local T = Th()
  local M = T.Metrics
  local opts = sides.opts
  opts.height, opts.minWidth = panel._sideH or M.segmentHeight, 0
  local x = 0
  for i = 1, 2 do
    local seg = sides[i]
    if i > 1 then x = x - 1 end
    local width = T.SizeToText(seg, opts)
    seg:ClearAllPoints()
    seg:SetPoint("LEFT", holder, "LEFT", x, 0)
    x = x + width
  end
  holder:SetWidth(x)
  RV.PaintSides(panel)
  return x
end

-- The clock joined to the halves (`on`) or standing alone: joined, its own
-- ring is put away for the row's (RV.BuildSides); alone, it comes back.
-- Either way it keeps its underline, lit while History is on screen, as
-- every segment's is while its list is: the one column between it and
-- Received is the ring's, so the two lines stand apart. Only on a change.
function RV.JoinClock(hist, on)
  if (hist._joined == true) == on then return end
  hist._joined = on
  if hist._edge then hist._edge:SetShown(not on) end
  Th().SetPlateSelected(hist, hist.isSelected)
end

-- Inbox (or the other box's name) and Done joined in one ring (`on`: both
-- in the row, `first` to `last`) or Inbox standing
-- as a plate of its own: joined, each puts its own ring away for the row's
-- (BuildViewToggle's segRing, painted with the row by PaintViewToggle) and
-- keeps its fill, hover, selected wash and underline; apart, the rings come
-- back (MailMemory.JoinRing). Only on a change.
function RV.JoinSegs(container, on, first, last)
  local ring, cells = container.segRing, container.ringCells
  if not (ring and cells) then return end
  ns.MailMemory.JoinRing(ring, cells, on, first, last)
end

-- The width the search may give back to the switch beyond the sort's room:
-- down to RV.SEARCH_FLOOR, and only while the switch is on screen. The
-- normal case keeps its width; a long language takes it from the search.
-- Never so far that the plain placeholder ("Search", "Rechercher") is cut:
-- measured, with the box's own insets either side of it (Theme.
-- CreateSearchBox); past that the window's floor is raised instead. History's
-- longer one stands where it fits (RV.FitPlaceholder).
function RV.SearchYield(panel)
  if not panel._sidesOn then return 0 end
  return max(0, SEARCH_W - RV.SearchLeast(panel))
end

-- The search's narrowest: RV.SEARCH_FLOOR, or its plain placeholder whole
-- with the box's insets, whichever is wider.
function RV.SearchLeast(panel)
  local least = RV.SEARCH_FLOOR
  local wrap, placeholder = panel.SearchWrap, panel.SearchPlaceholder
  if wrap and placeholder and wrap.__pbTextChrome then
    least = max(least, ceil(MeasureWith(panel, placeholder, L()["SEARCH_PLACEHOLDER"]) + wrap.__pbTextChrome))
  end
  return least
end

-- The search's placeholder: History's own words ("Search History") where
-- they fit the box as wide as it now is, the plain "Search" where a row
-- short of room narrowed the box past them. Received and Sent say the same
-- words: one half may have the every-character toggle and the other not
-- (no other character has sent mail yet), so the longer words are asked to
-- fit beside the toggle whether it stands there or not. Set only when it
-- changes.
function RV.FitPlaceholder(panel)
  local placeholder, wrap = panel.SearchPlaceholder, panel.SearchWrap
  if not (placeholder and wrap) then return end
  local key = "SEARCH_PLACEHOLDER"
  if panel._searchHistory then
    local room = (panel._searchW or SEARCH_W) - (wrap.__pbTextChrome or 0)
    local all = panel.Search and panel.Search.All
    if not (all and all:IsShown()) then room = room - RV.TOGGLE_ROOM end
    if MeasureWith(panel, placeholder, L()["SEARCH_HISTORY_PLACEHOLDER"]) <= room then key = "SEARCH_HISTORY_PLACEHOLDER" end
  end
  local text = L()[key]
  if placeholder:GetText() ~= text then placeholder:SetText(text) end
end

-- One half or the other, from the switch (or the Send tab, CT.OpenSent).
-- The search stays: it is a question asked of either list. A filter does
-- not: each half has its own, and one left on the half behind would hide
-- entries at the next look there (RV.ForgetShows; the list is drawn below).
function HV.SetSide(panel, side)
  if panel._hside == side or (side == "received" and panel._hside == nil) then return end
  panel._hside = side
  RV.ForgetShows(panel, "history")
  if panel.MailListScroll then panel.MailListScroll:SetVerticalScroll(0) end
  -- History in another window (HV.Host): that window draws its bar and
  -- its list.
  if panel.HistRedraw then return panel.HistRedraw(panel) end
  if panel.Search then AV.PaintSearch(panel, panel._searchOthers) end
  PaintViewToggle(panel)
  CT.RefreshMailList(panel)
end

-- How many of each record's newest History lists: what it holds
-- (Options > General: History holds, MailboxUI.GetHistoryCap).
function HV.Holds()
  local UI = ns.MailboxUI
  return tonumber(UI and type(UI.GetHistoryCap) == "function" and UI.GetHistoryCap()) or 1000
end

-- The record History lists without a search of every character: the
-- picked character's, or this one's, of the half on screen.
function HV.Record(panel, Memory, sent)
  if not Memory then return HV.NONE end
  local who = panel._alt
  -- Sent lists the mail returned to one of the player's characters too
  -- (MailMemory.SentListed, marked by HV.Returned).
  if who then
    return (sent and (Memory.SentListedOf or Memory.SentOf) or Memory.HistoryOf)(who) or HV.NONE
  end
  if sent then return (Memory.SentListed or Memory.Sent) and (Memory.SentListed or Memory.Sent)() or HV.NONE end
  return Memory.History and Memory.History() or HV.NONE
end

-- entry -> its money's kind on a Sent row: gold sent is "spent" (the gold
-- column's choice of which applies to it), a C.O.D. asked "cod" (always
-- shown, as a C.O.D. is).
function HV.SentKind(entry)
  if (entry.m or 0) > 0 then return "spent" end
  if (entry.c or 0) > 0 then return "cod" end
  return nil
end

-- entry, brief -> its money line: the gold sent in red, as Spent is; a
-- C.O.D. asked as every C.O.D. is written, by the mail rows' own MoneyText.
function HV.SentMoney(entry, brief, coins, passing)
  if (entry.m or 0) > 0 then
    if coins then return RV.CoinText(coins, "loss", entry.m, brief, ns.Theme.ROW) end
    if brief then return HV.LetterText(2, entry.m, passing, brief) end
    return Th().Colorize("negative", "-" .. ns.Core.Formatting.FormatMoneyCompact(entry.m, brief), ns.Theme.ROW)
  end
  if (entry.c or 0) > 0 then
    if brief and not coins then return HV.LetterText(3, entry.c, passing, brief) end
    return (MoneyText(true, 0, entry.c, nil, brief, nil, coins, ns.Theme.ROW))
  end
  return nil
end

-- to -> the realm a Sent row names after the recipient: another realm's,
-- as it was addressed; none for this character's own realm, and none where
-- names have two parts (Forever: a hyphen there joins the names).
function HV.SentRealm(to)
  local H = Helpers()
  if H.TwoPartNames() then return nil end
  local dash = to:find("-", 1, true)
  if not dash or dash == 1 or dash == #to then return nil end
  local realm = to:sub(dash + 1)
  local own, plain = H.PlayerRealm(true), H.PlayerRealm()
  if realm == own or realm == plain then return nil end
  if own and (realm:gsub("[%s%-]", "")) == (own:gsub("[%s%-]", "")) then return nil end
  return realm
end

-- entry[, bare] -> the sender column of a Sent row: a dim "to" and the
-- recipient's whole name, as a row names a sender (DisplaySender), with
-- another realm after it; `bare`, the name alone, which a row too narrow
-- for the realm shows instead (RV.FitSender): the realm gives way, never
-- the name. Kept per recipient, so a bind and the list's measuring make
-- nothing; let go past HV.AGE_MAX names, and when the dim's ink changes.
HV.sentWho, HV.sentBare, HV.sentWhoN = {}, {}, 0
function HV.SentWho(entry, bare)
  local to = entry.s
  if type(to) ~= "string" or to == "" then return nil end
  local prefix = Th().Colorize("textSecondary", L()["SENT_ROW_TO"], ns.Theme.ROW)
  if HV.sentPrefix ~= prefix or HV.sentWhoN >= HV.AGE_MAX then
    for k in pairs(HV.sentWho) do HV.sentWho[k] = nil end
    for k in pairs(HV.sentBare) do HV.sentBare[k] = nil end
    HV.sentWhoN, HV.sentPrefix = 0, prefix
  end
  local cache = bare and HV.sentBare or HV.sentWho
  local text = cache[to]
  if text then return text end
  text = prefix .. " " .. (DisplaySender(to) or to)
  local realm = not bare and HV.SentRealm(to) or nil
  if realm then text = text .. "-" .. realm end
  cache[to] = text
  HV.sentWhoN = HV.sentWhoN + 1
  return text
end

-- A recipient in full, "Name - Realm", the name in its class's colour where
-- Postbox knows it; on a client with two-part names, the full name alone.
function HV.SentFull(to)
  if type(to) ~= "string" then return "" end
  local name, realm = to, nil
  if not Helpers().TwoPartNames() then
    local dash = to:find("-", 1, true)
    if dash and dash > 1 then name, realm = to:sub(1, dash - 1), to:sub(dash + 1) end
  end
  local CS = ns.ContactService
  local token = (CS and CS.ClassOf) and CS.ClassOf(to) or nil
  if token and CS.WrapClass then name = CS.WrapClass(token, name) end
  if realm and realm ~= "" then return name .. " - " .. realm end
  return name
end

-- owner, entries, who, hint -> the house tooltip of what one press sent
-- (or one Sent row: one entry): To, the recipient in full; Sent, when and
-- by which character (`who`, Mail Memory's character item, nil for this
-- one); each mail's items, one line each with its count, and its gold or
-- C.O.D.; "Arrives in about an hour" while one of them, by the delivery
-- rule the Send tab's line says (MailRules: `h`), plausibly has not; then
-- the hint, where the owner has one. Built on hover.
function HV.SentTip(owner, entries, who, hint)
  local first = entries and entries[1]
  if not first then return false end
  local T, L0, H = Th(), L(), Helpers()
  local now = time()
  T.TipBegin(owner)
  T.TipTitle(L0("SENT_TIP_TO", HV.SentFull(first.s)))
  local realm = (who and who.realm) or H.PlayerRealm()
  local name = (who and who.name) or H.PlayerName()
  local Memory = ns.MailMemory
  local by = (Memory and Memory.ClassName) and Memory.ClassName(realm, name, true, "tooltip") or H.ShownName(name)
  local last = entries[#entries]
  T.TipLine(L0("SENT_TIP_BY", HV.HistoryAge(now - (tonumber(last.t) or now), "short"), by))
  local many = #entries > 1
  local iconOf = C_Item and C_Item.GetItemIconByID
  local qualityOf = C_Item and C_Item.GetItemQualityByID
  local arriving = false
  for k = 1, #entries do
    local e = entries[k]
    if many then GameTooltip:AddLine(L0("SENT_TIP_MAIL", k), T.TIP_MUTED, T.TIP_MUTED, T.TIP_MUTED) end
    for i = 1, Memory.Stacks(e) do
      local link, count = Memory.Stack(e, i)
      local itemName = type(link) == "string" and link:match("%[(.-)%]") or nil
      local icon = (type(iconOf) == "function" and link) and iconOf(link) or nil
      local quality = (itemName and type(qualityOf) == "function") and qualityOf(link) or nil
      RV.ItemLine(icon or "Interface\\Icons\\INV_Misc_QuestionMark", itemName, quality, nil, count)
    end
    -- A mail returned (`r`): said so, with the arrow its row wears; its
    -- gold the other character's, not spent; no C.O.D. said, since nothing
    -- establishes one stays on a mail sent back.
    if e.r then
      GameTooltip:AddLine(RV.ReturnedTip(), T.TIP_MUTED, T.TIP_MUTED, T.TIP_MUTED)
      if (e.m or 0) > 0 then T.TipFact(L0["LABEL_GOLD"], H.FormatMoney(e.m)) end
    else
      if (e.m or 0) > 0 then T.TipFact(L0["LABEL_GOLD"], T.TipTone("negative", H.FormatMoney(e.m))) end
      if (e.c or 0) > 0 then T.TipFact(L0["LABEL_COD"], T.TipTone("negative", H.FormatMoney(e.c))) end
    end
    if e.h and now - (tonumber(e.t) or now) < 3600 then arriving = true end
  end
  if arriving then GameTooltip:AddLine(L0["SENT_TIP_ARRIVES"], T.TIP_MUTED, T.TIP_MUTED, T.TIP_MUTED, true) end
  if hint then T.TipHint(hint) end
  GameTooltip:Show()
  return true
end
CT.SentTip = HV.SentTip

-- A Sent row's tooltip, read as a Received row's is (HV.RowTip): the
-- subject the player wrote as its title (with none, "To X", as the Send
-- tab's line titles a press); To, the recipient in full, where the title
-- does not already say it; every stack, a line each; the gold and the
-- C.O.D. asked, or that it came back (`r`); Sent, the day and the time;
-- "Arrives in about an hour" under it while that applies. The Send tab's
-- line after a press keeps HV.SentTip. Built on hover, no table.
function HV.SentRowTip(row)
  local e = row.entry
  if not e then return false end
  local T, L0, H = Th(), L(), Helpers()
  T.TipRow(row)
  local sub = e.sub
  if type(sub) == "string" and sub ~= "" then
    T.TipTitle(sub)
    T.TipFact(L0["TIP_TO"], HV.SentFull(e.s))
  else
    T.TipTitle(L0("SENT_TIP_TO", HV.SentFull(e.s)))
  end
  HV.TipStacks(e)
  -- A mail returned (`r`): said so, with the arrow its row wears; its gold
  -- the other character's, not spent; no C.O.D. said (HV.SentTip).
  if e.r then
    GameTooltip:AddLine(RV.ReturnedTip(), T.TIP_MUTED, T.TIP_MUTED, T.TIP_MUTED)
    if (e.m or 0) > 0 then T.TipFact(L0["LABEL_GOLD"], H.FormatMoney(e.m)) end
  else
    if (e.m or 0) > 0 then T.TipFact(L0["LABEL_GOLD"], T.TipTone("negative", H.FormatMoney(e.m))) end
    if (e.c or 0) > 0 then T.TipFact(L0["LABEL_COD"], T.TipTone("negative", H.FormatMoney(e.c))) end
  end
  HV.TipTime(L0["TIP_SENT"], e.t)
  local t = tonumber(e.t)
  if e.h and t and time() - t < 3600 then T.TipNote(L0["SENT_TIP_ARRIVES"]) end
  T.TipRowShow(row)
  return true
end

-- What the list says of itself, as `what` ("note" under it, "empty" in
-- its place): this character's Received in History's own words; Sent, and
-- another character's, by name and the days kept.
HV.SIDE_KEYS = {
  note = { "HISTORY_NOTE", "SENT_NOTE", "SENT_HISTORY_NOTE_OF", "SENT_NOTE_OF" },
  empty = { "EMPTY_LIST_HISTORY", "SENT_EMPTY", "SENT_HISTORY_EMPTY_OF", "SENT_EMPTY_OF" },
}
function HV.SideText(panel, what)
  local who = panel._alt
  local Memory = AV.Memory()
  if not Memory then who = nil end
  local which = (who and 3 or 1) + (panel._hsent and 1 or 0)
  local text = ns.Plural(HV.SIDE_KEYS[what][which], HV.Days())
  if who then
    local name = Memory.ClassName(who.realm, who.name, true, "window")
    text = text:gsub("{name}", function() return name end)
  end
  return text
end

-- The Send tab's way in (its clock and its line, SendTab 8d): the Mail tab,
-- History, Sent, this character's. The draft on the Send tab is left as
-- it is: the tab is switched as its own button switches it.
function CT.OpenSent()
  local UI = ns.MailboxUI
  local frame = UI and UI._frame
  if not (frame and frame:IsShown() and RV.HistoryOn()) then return end
  if UI._state.activeTab ~= "collect" and type(UI.SelectTab) == "function" then UI.SelectTab("collect") end
  local panel = frame.Tabs and frame.Tabs.collect
  if not panel then return end
  -- This character's own.
  AV.Leave(panel)
  panel._hside = "sent"
  if panel.viewMode ~= VIEW_HISTORY then
    SetViewMode(panel, VIEW_HISTORY)
  else
    if panel.MailListScroll then panel.MailListScroll:SetVerticalScroll(0) end
    if panel.Search then AV.PaintSearch(panel, panel._searchOthers) end
    PaintViewToggle(panel)
    CT.RefreshMailList(panel)
  end
end

-- A send was recorded (SendTab 8d): Sent on screen lists it.
function CT.SentChanged()
  local UI = ns.MailboxUI
  local panel = UI and UI._frame and UI._frame.Tabs and UI._frame.Tabs.collect
  if panel and panel.viewMode == VIEW_HISTORY and HV.Sent(panel) then RequestRefresh(panel) end
end

-------------------------------------------------------------
-- History :: in another window (f212 U15)
--
-- History's list in a window of its own, away from a mailbox: Mail
-- Memory's (MailMemory 3g). The window hands over a host -- a frame of its
-- own standing for the Mail tab's panel, with the fields History reads of
-- the panel (the list's child and scroll frame, its row pools, columns and
-- placement table, the half on screen, whose History, the search's state,
-- the sort and its filters) -- and every rule above runs on it as it runs
-- on the Mail tab's: the rows, the columns, the search, the every-character
-- search, the halves, the sort and its filters and their chips. What is the
-- window's own it says through the host's functions:
--   HistSample(host)     a row in the faces History's list is measured in
--   SenderPast(host)     the width the window stands past its smallest
--   HistRedraw(host)     the window's bar and list drawn again
--   SetHistory(host, on) History in or out (the clock, the halves'
--                        right-click, the lit clock's click)
--   OnHistRow(row)       its rule for a History row (Mail Memory's: hover
--                        only, so the window is dragged by it)
--   StripMoved(host, on) the chips' row came or went
-- Nothing here reads the mailbox: a character's History is a read of the
-- saved records (MailMemory 2c, 2d), so it works wherever the window does.
-------------------------------------------------------------

do
  local Host = {}
  HV.Host = Host
  CT.HistoryHost = Host

  -- frame (the window), bar (its top row, where the clock and the halves
  -- stand), opts -> the host. `opts`: height (the bar's), list, scroll,
  -- search (Theme.CreateSearchBox's), sort (the find plate's last cell),
  -- card (the list's frame), empty (the list's words), and the functions
  -- above (sample, past, redraw, set, rowRule, stripMoved). Made once,
  -- with the window.
  function Host.New(frame, bar, opts)
    local T = Th()
    local h = CreateFrame("Frame", nil, frame)
    h:SetSize(1, 1)
    h:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    h:EnableMouse(false)
    h.owner = frame
    h.MailListChild, h.MailListScroll = opts.list, opts.scroll
    h._history, h._hrows, h._hheads, h._hcols = {}, {}, {}, {}
    h._histSpec = RV.NewSpec()
    h._sideH = opts.height
    h.ViewToggle = bar
    local search = opts.search
    h.Search, h.SearchWrap, h.SearchBox, h.SearchPlaceholder = search, search.Wrap, search.Box, search.Placeholder
    h.Sort = opts.sort
    h._searchW = SEARCH_W
    h.HistSample, h.SenderPast, h.HistRedraw = opts.sample, opts.past, opts.redraw
    h.SetHistory, h.OnHistRow, h.StripMoved = opts.set, opts.rowRule, opts.stripMoved
    -- The clock, the Mail tab's own (RV.BuildClock), and Received and Sent
    -- joined to it (RV.BuildSides): the halves' holder over the clock's last
    -- column, as the Mail tab's row places it.
    local clock = RV.BuildClock(h, bar)
    bar.history = clock
    RV.BuildSides(h, bar)
    bar.sides.holder:SetPoint("LEFT", clock, "RIGHT", -1, 0)
    -- The chips under the find plate while a filter is on (RV.BuildStrip).
    RV.BuildStrip(h)
    -- Under the list's words while a filter has left it empty: Clear
    -- filter, as the Mail tab's (RV.PaintEmptyClear).
    local card, empty = opts.card, opts.empty
    if card and empty and T.CreateButton then
      local clear = T.CreateButton(nil, card)
      clear:SetText(L()["SF_CLEAR"])
      clear:SetPoint("TOP", empty, "CENTER", 0, -(T.Metrics.gap + 6))
      clear:SetFrameLevel((opts.scroll:GetFrameLevel() or 0) + 10)
      clear:SetScript("OnClick", function() RV.ClearFilter(h) end)
      clear:Hide()
      h.EmptyClear = clear
    end
    -- The sort cell's ways while History is on screen: the Mail tab's sort
    -- and filter (MailMemory's NewSortButton reads `over`).
    h.SortOver = {
      lit = function() return RV.SFLit(h) end,
      ascending = function() return RV.SORT_UP[RV.SortOf(RV.SFList(h))] == true end,
      click = function(_, button)
        if button == "RightButton" then RV.ResetAll(h) else RV.OpenSFMenu(h) end
      end,
      tip = function(owner) RV.SFTip(h, owner) end,
      paint = function()
        RV.PaintStrip(h, RV.ShowOf(h, RV.SFList(h)) ~= nil)
        if h._sfOpen then RV.SFCloseStale(h) end
      end,
    }
    return h
  end

  -- Whether History is on screen in the host's window.
  function Host.On(h)
    return h ~= nil and h.viewMode == VIEW_HISTORY
  end

  -- Whether the clock stands: History is kept (Options > General).
  function Host.Offered()
    return RV.HistoryOn()
  end

  -- History in: its list, Received or the half last left (`_hside`, kept
  -- for the session as the Mail tab keeps its own). The caller clears the
  -- search and draws.
  function Host.Enter(h)
    h.viewMode = VIEW_HISTORY
  end

  -- History out: its filters, its search's folded names and its chips go,
  -- as they do when the Mail tab leaves it (SetViewMode), the halves step
  -- out of the row, the clock unjoins and unlights, and its rows are put
  -- away. The half stays for the next time. The caller draws the box.
  function Host.Leave(h)
    h.viewMode = nil
    RV.ForgetShows(h, "history")
    HV.ForgetSearch(h)
    if h._sfOpen then RV.SFCloseStale(h) end
    RV.PaintStrip(h, false)
    RV.PaintEmptyClear(h, false)
    Host.Sides(h)
    h._searchHistory = false
    RV.FitPlaceholder(h)
    Host.Hide(h)
  end

  -- The halves laid out for where History stands (RV.LayoutSides), the
  -- clock lit while it is on screen. -> the halves' width, 0 without them.
  function Host.Sides(h)
    local bar = h.ViewToggle
    local width = RV.LayoutSides(h, bar)
    if bar.history then Th().SetPlateSelected(bar.history, Host.On(h)) end
    return width
  end

  -- The search's narrowest beside the halves (RV.SearchLeast), and its
  -- placeholder for the width it stands at (`_searchW`, RV.FitPlaceholder):
  -- History's words where they fit.
  function Host.SearchLeast(h)
    return RV.SearchLeast(h)
  end
  function Host.FitPlaceholder(h, width)
    h._searchW = width
    h._searchHistory = Host.On(h)
    RV.FitPlaceholder(h)
  end

  -- The every-character toggle in the search while History shows: another
  -- character has History (or Sent) to search, as AV.PaintSearch asks it.
  function Host.Toggle(h)
    local Memory = AV.Memory()
    local others = Memory and (HV.Sent(h) and Memory.SentOthers or Memory.HistoryOthers)
    return others ~= nil and others() and true or false
  end

  -- The search box's words as the Mail tab's list reads them: trimmed and
  -- folded (CollectTab's SearchQuery and Fold).
  function Host.Query(text)
    local H = Helpers()
    return H.Lower(H.NormalizeText(text or ""))
  end

  -- The list built for `query` (HV.BuildHistoryList), in a measuring pass
  -- of the host's own, as CT.RefreshMailList makes one for the Mail tab's.
  -- -> how many it lists, headings included.
  function Host.Build(h, query)
    RV.TrimCaches()
    h._measurePass = (h._measurePass or 0) + 1
    h._measureWalk = h._measurePass
    RV.MeasureScale(h)
    HV.BuildHistoryList(h, query)
    h._measureWalk = nil
    return #h._history
  end

  -- The rows the viewport shows, bound (HV.UpdateHistoryRows).
  function Host.Bind(h)
    HV.UpdateHistoryRows(h)
  end

  -- Its rows and headings put away.
  function Host.Hide(h)
    local pool = h._hrows
    for i = 1, #pool do
      pool[i].entry = nil
      pool[i]:Hide()
    end
    HV.HideHeads(h)
  end

  -- The line under the list (HV.Note), and the list's words with nothing
  -- listed: a search's, a filter's (with Clear filter under them) or
  -- History's own (HV.SideText), as the Mail tab's list says them. ->
  -- the note, the words, and whether a filter left it empty.
  function Host.Words(h, count, query)
    local filter = count == 0 and RV.ShowOf(h, RV.SFList(h)) ~= nil
    local empty
    if filter then
      empty = L()["SF_EMPTY"]
    elseif query ~= "" then
      empty = L()["EMPTY_LIST_SEARCH"]
    else
      empty = HV.SideText(h, "empty")
    end
    RV.PaintEmptyClear(h, filter)
    return HV.Note(h), empty, filter
  end

  -- The arrange mode takes the list: History's filters go, as the Mail
  -- tab's arrange host lets them go. -> whether the chips stood, so the
  -- caller draws the list once more without them.
  function Host.Prepare(h)
    RV.ForgetShows(h)
    return h._stripOn == true
  end

  -- The bar's ring and the halves in the look's tones again (a change of
  -- accent, Mode or look: MailMemory.RepaintLook).
  function Host.Repaint(h)
    if h and h.ViewToggle and h.ViewToggle.sides then RV.PaintSides(h) end
  end

  -- The chips' row's height, for the window that hangs its list under it.
  Host.CHIP_H = RV.CHIP_H
end
