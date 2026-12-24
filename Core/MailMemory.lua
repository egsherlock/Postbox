local _, ns = ...

-- =====================================================================
-- Postbox :: Mail Memory
-- ---------------------------------------------------------------------
-- "What was in my mailbox?", answered away from any mailbox: a snapshot
-- of the inbox as it looked the last time each character had it open.
-- Shown in a small read-only window (the minimap icon, the addon
-- compartment, /postbox mail) and, for the other characters, in the Postbox
-- window's own Mail tab while a mailbox is open.
--
-- The snapshot is HISTORY and the window never pretends otherwise: it
-- leads with how long ago it was taken, flags new arrivals since, and
-- greys mails whose expiry has passed in the meantime.
--
-- Cost discipline (the reason this file is small): the capture rides the
-- MAIL_INBOX_UPDATE walks the mailbox session performs anyway, coalesced
-- to one pass per frame; the record keeps at most MAX_MAILS however many
-- hundreds a hoarder character holds, so a pass is bounded; the snapshot
-- is written once per visit, at close (History and the arrival notices add
-- a small write per event); and the window does not exist until the first
-- time it is asked for. Away from a mailbox this module is idle, and the
-- "Mail Memory" option (on by default) turns even that idle wiring into
-- one-comparison no-ops.
-- =====================================================================

ns.MailMemory = ns.MailMemory or {}
local MM = ns.MailMemory

local L = ns.L

-- Our own bound on the saved record. It was 50 -- the page the client used
-- to show -- and the client now shows more, so a full box was cut off at 50
-- while the Collect tab counted 56. The client's inbox holds at most 100.
local MAX_MAILS = 100

-- The Mail tab's one-line row, so a row reads the same in both windows: 26
-- tall (CollectTab's COMPACT_ROW_HEIGHT) with the Mail tab's gap under it
-- (its ROW_GAP), at their sum's pitch. The list shows what the Mail tab's
-- shows between two rows: the list's own ground, the dark line between
-- two papers on a parchment. Every row but the plain divider is a row's
-- height, as every row of the Mail tab's view of another box is.
local ROW_HEIGHT = 26
local ROW_GAP = 2
local ROW_PITCH = ROW_HEIGHT + ROW_GAP
-- The plain divider under the mail sent a box since its last visit, in the
-- window whose foot says when the box was seen (SentBlock): a band this
-- tall holding a one-unit line, standing in its slot's top (after the gap
-- under the row above), so the rows under it stand higher.
local RULE_H = 9
-- Narrowest and widest: the grip stretches it between the two.
local WINDOW_WIDTH = 400
local WINDOW_MAX_WIDTH = 640
local PAD = 12

-- The window's fixed chrome: title bar plus the top row (whose box, the
-- picker, the search) above the card, and the strip below it that holds the
-- seen-when line and the resize grip. The card fills whatever is between
-- the two, which is what makes the resize grip work with no per-drag layout
-- code at all.
local CHROME_TOP = 56
local CHROME_BOTTOM = 26

-- Six rows: the default AND the floor -- enough to be useful, small enough
-- to stay a note rather than a second mail window; the grip only ever
-- grows it toward the content.
local DEFAULT_ROWS = 6
local MIN_ROWS = 6

-- The window that shows `rows` whole rows: the chrome, the card's ring (1
-- unit top and foot), and the rows at their pitch less the gap after the
-- last one (the list ends where its last row ends, as the Mail tab's does).
local function RowsHeight(rows)
  return CHROME_TOP + CHROME_BOTTOM + rows * ROW_PITCH - ROW_GAP + 2
end

-- A hover target takes MOTION and never clicks. This window is dragged from
-- anywhere on it, so a child that swallows the mouse-down is a patch the
-- window cannot be dragged by -- which is exactly what the main window's
-- status label did to its own title bar. Nothing here wants a click.
local function HoverOnly(frame)
  if frame.SetMouseMotionEnabled and frame.SetMouseClickEnabled then
    frame:SetMouseClickEnabled(false)
    frame:SetMouseMotionEnabled(true)
    ns.Core.UI.Helpers.PassClicks(frame)
  else
    frame:EnableMouse(false)
  end
end

-- The refusal marker's art. The candidate list is Theme.AtlasSets.warning --
-- literally the same table Core/CollectTab.lua probes, not a matching copy --
-- so the two screens cannot land on different art on a client that has only the
-- second choice. Theme memoises the probe per name.
local function WarningAtlas()
  return ns.Theme.FirstAtlas(ns.Theme.AtlasSets.warning)
end

-------------------------------------------------------------
-- 1. Capture
--
-- `live` is this visit's latest look, refilled in place on every coalesced
-- capture and persisted (then dropped) when the session closes. MAIL_CLOSED
-- and the interaction manager's hide event both fire for one close; dropping
-- `live` on the first persist is what makes the second arrival a no-op, and
-- what keeps a later capture from ever writing into the saved record.
-------------------------------------------------------------

local live = nil
local captureQueued = false
-- What the last look of this visit counted: the whole box (every mail
-- listed and the mail unlisted), and of it the mail still waiting
-- (CaptureNow tells the minimap icon when either moves); nil between visits.
local liveCounted, liveWaiting = nil, nil

-- The search's folded text, kept per mail table (Matches, section 3d). Weak
-- keys, so a snapshot dropped takes its entries with it -- and never a field
-- on the mail itself, which is saved variables. Here because a capture that
-- puts another mail into one of this visit's tables drops that table's text.
local searchText = setmetatable({}, { __mode = "k" })
-- Beside it, for text built while an item's name was not loaded yet: the
-- names fill it was built at (Helpers.SearchNamesFilled).
local searchMissed = setmetatable({}, { __mode = "k" })

-- One mail's items as the capture's slot scan reads them, id and count in
-- turn, before they are copied into that mail's own list (`it`). One table
-- for every mail of every capture.
local scanned = {}
-- Lists of items a capture let go -- a table of this visit's look now holds
-- a mail with none -- emptied and kept for the next that has some. A collect
-- run moves every mail's index as it empties them, so the tables' mails
-- change from one look to the next, and a list made for each change was
-- garbage at every inbox update. Never more than a look holds.
local spareLists = {}

-- MM.Characters is memoised (section 2b); this generation says its list is
-- stale. Everything in this file that writes what the list reads -- a
-- snapshot saved, an arrival or auction noted, a watch settled, a character
-- hidden or shown -- calls CharactersChanged. Nothing outside the file
-- writes mailMemory, mailWatch or hiddenChars, but for the options' Reset
-- everything, which empties them and says so (MM.DataCleared).
local charactersGen = 0
local function CharactersChanged()
  charactersGen = charactersGen + 1
  -- The minimap icon reads the list too (Core/MinimapButton.lua, 1b); it
  -- asks again once this write has settled, and only if it reads it at all.
  local Icon = ns.MinimapButton
  if Icon and Icon.MemoryChanged then Icon.MemoryChanged() end
end

-- Session timestamps for the arrival watch (section 5): the client fires
-- UPDATE_PENDING_MAIL at login to establish state and churns it around a
-- mailbox close, and neither is an arrival.
local loginAt = nil
local closedAt = 0

-- What the last pending-mail event did, for /postbox debug: "does the event
-- even fire here" was undiagnosable from the outside for two releases.
local lastPendingAt = nil
local lastPendingVerdict = "never fired"

-- Filled by the event wiring (section 5); read by Diagnose, which is why it
-- is declared here rather than beside the Register calls.
local registered = {}

local function MailboxState()
  return ns.MailboxUI and ns.MailboxUI._state or nil
end

local function MemoryEnabled()
  local UI = ns.MailboxUI
  if UI and type(UI.GetOption) == "function" then
    return UI.GetOption("mailMemory")
  end
  return true
end

-- The last look as the capture made it, to line the next one up against
-- (CaptureNow). While Postbox follows the inbox (MailService, "the inbox,
-- followed"), its log says where each mail of the last look is now
-- (Mail.LinedUp), and that mail keeps its record: the same table, moved to
-- its new place. A mail the log names whose header reads exactly as it did,
-- whose invoice reads as it did, and whose slots were wholly read last time
-- (every item the header counts, each with its art and id, so nothing more
-- can arrive for them while the header stands) holds what it held: its
-- slots are not read again, its kind is not asked again, and its record is
-- not written again but for what moves without the mail moving (whether it
-- is stuck, its fate, its expiry). A first item the client had no link for
-- is asked again. Anything else is read in full, as before.
--   mark   the log's mark the last look was read at; nil, not followed
--   n      how many indices the last look went through
--   recOf  index -> the record the last look made there (false: none)
--   the rest: by record, what the look read for it (weak keys, so a record
--   let go takes its entries with it)
local rawLook = { mark = nil, n = 0, gen = 0, map = {}, inv = {}, recOf = {}, order = {}, free = {} }
do
  local weak = { __mode = "k" }
  for _, key in ipairs({ "claimed", "s", "j", "m", "c", "i", "r", "pk", "st", "tok", "done", "first", "ic" }) do
    rawLook[key] = setmetatable({}, weak)
  end
end

local function CaptureNow()
  captureQueued = false

  local state = MailboxState()
  if not (state and state.mailboxOpen) then return end
  -- Between MAIL_SHOW and the first real update the inbox reads empty while
  -- a request for it is out, or the game's last list when none went out; a
  -- capture there would overwrite a genuine snapshot with a phantom "the box
  -- was empty", or an old list. inboxSeen is MailboxUI's own record of
  -- that boundary -- the same one its status line trusts.
  if not state.inboxSeen then return end

  -- Timed while an open is being measured or a collect run recorded
  -- (Postbox.lua, 5b); nil otherwise.
  local perf = ns.Perf
  local perfAt = perf and (perf.cur or perf.run) and perf.Begin and perf.Begin()

  -- The box's counts as every count of it reads them: the server's count
  -- less the mails seen to leave the list before it was told again
  -- (MailService.InboxNumItems).
  local service = ns.MailService
  local numItems, totalItems
  if service and type(service.InboxNumItems) == "function" then
    numItems, totalItems = service.InboxNumItems()
  else
    numItems, totalItems = GetInboxNumItems()
  end
  numItems = tonumber(numItems) or 0
  totalItems = tonumber(totalItems) or numItems

  local now = time()
  -- This visit's tables, filled again: a burst of inbox updates reuses one
  -- set of mails rather than building a fresh set on every frame. Nothing
  -- outside this file ever holds them (RowsFor hands out copies).
  local prev = live
  local mails = prev and prev.mails or {}
  local count, waiting = 0, 0
  -- The dates of the mail holding something (MM.Characters' warnings read
  -- them): a sum that moves when one is taken or comes.
  local held = 0
  -- The last look lined up with this one (rawLook): inv[index] is the
  -- record of the mail now at `index`, or false. Records no mail of this
  -- look claims are free for the mail that has none (`free`).
  local RL = rawLook
  RL.gen = RL.gen + 1
  local G = RL.gen
  local inv, recOf, order, free, claimed = RL.inv, RL.recOf, RL.order, RL.free, RL.claimed
  for y = 1, numItems do inv[y] = false end
  if prev and RL.mark and service and type(service.LinedUp) == "function"
      and service.LinedUp(RL.mark, RL.n, RL.map) then
    local map = RL.map
    for x = 1, RL.n do
      local y, rec = map[x], recOf[x]
      if rec and y and y > 0 and y <= numItems then
        inv[y] = rec
        claimed[rec] = G
      end
    end
  end
  local nFree = 0
  for p = #mails, 1, -1 do
    local rec = mails[p]
    if claimed[rec] ~= G then
      nFree = nFree + 1
      free[nFree] = rec
    end
  end
  local check = MM.check
  local looked = 0
  -- Asked once for the look rather than once a mail.
  local rDone, rS, rJ, rM, rC, rI = RL.done, RL.s, RL.j, RL.m, RL.c, RL.i
  local rR, rPk, rSt, rTok, rIc, rFirst = RL.r, RL.pk, RL.st, RL.tok, RL.ic, RL.first
  local invoiceFn = type(GetInboxInvoiceInfo) == "function" and GetInboxInvoiceInfo or nil
  local linkFn = type(GetInboxItemLink) == "function" and GetInboxItemLink or nil
  local stuckFn = service and type(service.StuckReason) == "function" and service.StuckReason or nil
  local fateFn = service and type(service.ExpiryFate) == "function" and service.ExpiryFate or nil
  local floor = math.floor
  for index = 1, numItems do
    looked = index
    recOf[index] = false
    local packageIcon, stationeryIcon, sender, subject, money, cod, daysLeft,
      itemCount, wasRead, _, _, canReply, isGM = GetInboxHeaderInfo(index)
    -- A header that has not arrived yet answers all-nil; recording it would
    -- save a blank row for a mail the next look would fill in properly.
    if sender ~= nil or subject ~= nil then
      -- The invoice's first answer, which the line-up compares (and the
      -- kind is read from).
      local token
      if invoiceFn then
        local ok, t = pcall(invoiceFn, index)
        if ok then token = t end
      end
      -- This mail's record from the last look, and whether it reads the same.
      local rec = inv[index]
      local same = false
      if rec and rDone[rec] and subject ~= RETRIEVING_DATA and rec.kind ~= "bought"
          and rS[rec] == sender and rJ[rec] == subject and rM[rec] == money and rC[rec] == cod
          and rI[rec] == itemCount and rR[rec] == wasRead and rPk[rec] == packageIcon
          and rSt[rec] == stationeryIcon and rTok[rec] == token then
        same = true
        if rIc[rec] and rec.link == nil and linkFn and linkFn(index, rFirst[rec]) ~= nil then
          same = false
        end
      end
      -- Whether the server refused this mail's attachments on a previous
      -- attempt. Read from the domain's registry at capture time, because
      -- it is session state -- the record has to carry it or a reopened
      -- memory could not tell a stuck mail from an ordinary one.
      local stuck = false
      if stuckFn then
        local ok, reason = pcall(stuckFn, index)
        stuck = (ok and reason) and true or false
      end
      -- What the server does with it when it expires (MailService's
      -- ExpiryFate), for the rows' expiry mark: true, it goes back to its
      -- sender; false, it is deleted; nil where the client cannot say, as
      -- every record saved before this was asked, which then shows no mark.
      local back
      if fateFn then
        local fate = fateFn(index)
        if fate then back = (fate == "back") end
      end
      count = count + 1
      local mail
      if same and not check then
        mail = rec
      else
        -- The harness's check (MM.check): what the line-up kept, against
        -- the full read below.
        local kIcon, kLink, kCount, kKind, kPaid, kList
        if same then
          kIcon, kLink, kCount, kKind, kPaid, kList = rec.icon, rec.link, rec.count, rec.kind, rec.paid, rec.it
          kList = type(kList) == "table" and table.concat(kList, ",") or tostring(kList)
        end
        -- What the mail holds, from one scan of its slots. The first item is
        -- the one the Mail tab's row shows (Mail.GetMailIcon): its own icon --
        -- the header's package icon is a generic crate for a mail of several
        -- items -- its link, when the client has it, which buys the row the
        -- item's real tooltip, and its count for the row's icon (nil for 1,
        -- as the row writes nothing for it). Then every item's id and count,
        -- in slot order, for what the icon's hover lists (section 3): numbers,
        -- not links, so a mail of sixteen stacks costs thirty-two of them.
        -- The scan stops at the header's count of items: a mail of one item
        -- in its first slot costs one read, as it did before the list.
        local itemIcon, link, stack, first
        local held, found = 0, 0
        local attached = tonumber(itemCount) or 0
        if attached > 0 and type(GetInboxItem) == "function" then
          for slot = 1, (ns.MailService and ns.MailService.MAX_ATTACHMENTS) or 16 do
            local _, itemID, texture, n = GetInboxItem(index, slot)
            if texture then
              n = tonumber(n) or 1
              if not itemIcon then
                itemIcon = texture
                first = slot
                if n > 1 then stack = n end
                if type(GetInboxItemLink) == "function" then link = GetInboxItemLink(index, slot) end
              end
              itemID = tonumber(itemID)
              if itemID then
                scanned[held + 1], scanned[held + 2] = itemID, n
                held = held + 2
              end
              found = found + 1
              if found >= attached then break end
            end
          end
        end
        -- What kind of mail it is, so the row can say "AH Sold" in its tone as
        -- the mail list does; and what a won auction cost, which only its
        -- invoice knows. "other" is not stored: it is what a missing kind means.
        -- "auction", the auction house's mail whose subject never arrived
        -- (MailService's Mail.SubjectPending), is, so its row says "AH Mail".
        local kind, paid
        if service and type(service.ClassifyMail) == "function" then
          local ok, k = pcall(service.ClassifyMail, index)
          if ok and k ~= "other" then kind = k end
        end
        -- Such a mail is kept under what the Mail tab shows in the
        -- placeholder's place: the item it holds (CollectTab's
        -- RV.PendingShown). One comparison for every other mail.
        local shownSubject = subject
        if subject == RETRIEVING_DATA and service and type(service.SubjectPending) == "function"
            and service.SubjectPending(sender, subject) then
          local R = ns.CollectTab and ns.CollectTab.RowRules
          local ok, shown = false, nil
          if R and type(R.PendingShown) == "function" then ok, shown = pcall(R.PendingShown, index) end
          if ok and type(shown) == "string" and shown ~= "" then shownSubject = shown end
        end
        if kind == "bought" and type(GetInboxInvoiceInfo) == "function" then
          local ok, invoiceType, _, _, bid = pcall(GetInboxInvoiceInfo, index)
          bid = ok and tonumber(bid) or 0
          if invoiceType == "buyer" and bid > 0 then paid = bid end
        end

        local senderText, subjectText = tostring(sender or ""), tostring(shownSubject or "")
        -- The record: this mail's own from the last look; or, for a mail it
        -- has none for, the one this place held if no mail claims it, else
        -- any the look let go.
        mail = rec
        if not mail then
          mail = mails[count]
          if mail and claimed[mail] == G then mail = nil end
          if not mail then
            while nFree > 0 and not mail do
              local f = free[nFree]
              free[nFree] = nil
              nFree = nFree - 1
              if claimed[f] ~= G then mail = f end
            end
          end
        end
        if not mail then
          -- Sized for all its fields at once; each is set just below.
          mail = { stuck = false, icon = false, sender = "", subject = "", money = 0, cod = 0, items = 0,
            read = false, link = false, kind = false, paid = false, expires = 0, count = false, it = false,
            back = false }
        elseif mail.sender ~= senderText or mail.subject ~= subjectText or mail.kind ~= kind then
          -- Another mail in this slot now: the text a search folded is not its.
          searchText[mail] = nil
        end
        claimed[mail] = G
        -- The items, into the list this slot's mail kept from the last look;
        -- none is no list at all, so a letter or gold alone saves nothing.
        local list = mail.it
        if held > 0 then
          if type(list) ~= "table" then
            list = spareLists[#spareLists] or {}
            spareLists[#spareLists] = nil
            mail.it = list
            -- Items the text a search folded did not have: it names them now.
            searchText[mail] = nil
          elseif #list ~= held then
            searchText[mail] = nil
          end
          for k = 1, held do
            if list[k] ~= scanned[k] then
              -- Another item in a slot (an odd place; the even ones are
              -- counts): the search's text may not name it.
              if k % 2 == 1 then searchText[mail] = nil end
              list[k] = scanned[k]
            end
          end
          for k = #list, held + 1, -1 do list[k] = nil end
        else
          if type(list) == "table" then searchText[mail] = nil end
          if type(list) == "table" and #spareLists < MAX_MAILS then
            for k = #list, 1, -1 do list[k] = nil end
            spareLists[#spareLists + 1] = list
          end
          mail.it = nil
        end
        mail.icon    = itemIcon or packageIcon or stationeryIcon
        mail.sender  = senderText
        mail.subject = subjectText
        mail.money   = tonumber(money) or 0
        mail.cod     = tonumber(cod) or 0
        mail.items   = tonumber(itemCount) or 0
        mail.read    = wasRead and true or false
        mail.link    = link
        mail.count   = stack
        mail.kind    = kind
        mail.paid    = paid
        -- What this look read of it, for the next to line up against.
        RL.s[mail], RL.j[mail], RL.m[mail], RL.c[mail], RL.i[mail] = sender, subject, money, cod, itemCount
        RL.r[mail], RL.pk[mail], RL.st[mail], RL.tok[mail] = wasRead, packageIcon, stationeryIcon, token
        RL.ic[mail], RL.first[mail] = itemIcon, first
        -- Wholly read: every item the header counts was found, with its id.
        RL.done[mail] = attached == 0 or (found >= attached and held == found * 2)
        if same then
          local nowList = type(mail.it) == "table" and table.concat(mail.it, ",") or tostring(mail.it)
          if kIcon ~= mail.icon or kLink ~= mail.link or kCount ~= mail.count or kKind ~= mail.kind
              or kPaid ~= mail.paid or kList ~= nowList then
            MM.checkMisses = (MM.checkMisses or 0) + 1
          end
          MM.checkLined = (MM.checkLined or 0) + 1
        end
      end
      order[count] = mail
      recOf[index] = mail
      mail.stuck   = stuck
      mail.back    = back
      -- Absolute, so "has this expired since I saw it" is answerable in a
      -- later session without trusting a stale daysLeft.
      mail.expires = now + floor((tonumber(daysLeft) or 0) * 86400)
      -- A read letter with nothing in it that the game says can be answered
      -- (the reading view's RV.CanReply, on its header): kept for the letter
      -- Mail Memory keeps in Done once the game stops listing it (3d). Only
      -- there, so no other record grows a field.
      if wasRead and mail.items == 0 and mail.money == 0 and mail.cod == 0 and canReply == true and not isGM then
        mail.reply = true
      elseif mail.reply ~= nil then
        mail.reply = nil
      end
      -- Still waiting, by the rule every count follows (Holds, section 2b).
      if mail.items > 0 or mail.money > 0 or mail.cod > 0 or not mail.read then waiting = waiting + 1 end
      if mail.items > 0 or mail.money > 0 or mail.cod > 0 then held = held + mail.expires end
      if count >= MAX_MAILS then break end
    end
  end
  for k = nFree, 1, -1 do free[k] = nil end

  -- The records in this look's order. A box that shrank keeps nothing past
  -- its new end.
  for i = 1, count do mails[i] = order[i] end
  for i = #mails, count + 1, -1 do mails[i] = nil end
  for i = #order, count + 1, -1 do order[i] = nil end
  -- This look is the one the next lines up against, at the log's mark now.
  RL.n = looked
  RL.mark = service and type(service.LogMark) == "function" and service.LogMark() or nil
  if prev then
    prev.seenAt, prev.total = now, totalItems
  else
    live = { seenAt = now, total = totalItems, mails = mails }
  end
  -- The minimap icon counts this look while the box is open (MM.LiveCount):
  -- told when what it would count has moved, and only then: the mail of it
  -- still waiting (the tally's `collect`, which its kinds and its tooltip
  -- read), or the whole box (its number: every mail listed and the mail the
  -- server holds past them), whose part held past the list is waiting too.
  -- And the character list, whose entry for this character is this look
  -- (MM.Characters): its count, and the warnings, from the mail holding
  -- something (`held`), read again.
  local counted = count + math.max(0, totalItems - count)
  if counted ~= liveCounted or waiting ~= liveWaiting or held ~= RL.held then
    liveCounted, liveWaiting, RL.held = counted, waiting, held
    charactersGen = charactersGen + 1
    local Icon = ns.MinimapButton
    -- The frame probe's "icon and words wait" mode (Postbox.lua, "The frame
    -- probe"; Perf.lean is nil but during a probed run): the icon is told
    -- when the mode ends. The look itself is taken as ever.
    local lean = perf and perf.lean
    if lean and lean.quiet then
      lean.icon = true
    elseif Icon and Icon.MemoryChanged then
      Icon.MemoryChanged()
    end
  end
  -- The mail remembered past the list, read against this look (3c).
  local remembered = MM.Remembered
  if remembered then remembered.Look(mails, count, totalItems) end
  if perfAt then perf.End("capture", perfAt) end
end

local function QueueCapture()
  local state = MailboxState()
  if not (state and state.mailboxOpen) or captureQueued then return end
  if not MemoryEnabled() then return end
  captureQueued = true
  local ok = pcall(C_Timer.After, 0, CaptureNow)
  if not ok then
    captureQueued = false
    CaptureNow()
  end
end
-- For the Mail tab, once a sender the game had not named arrives without an
-- inbox update (CollectTab's RV.UNNAMED): the look, as an update asks for it.
MM.QueueCapture = QueueCapture

-- -> hasNew, a, b, c, sendersKnown: the client's unread-mail indicators,
-- read the one way every caller here reads them. The minimap tooltip asks
-- for these anywhere, combat included, and a restricted context may hand
-- insecure code a secret value, which throws the moment it is tested,
-- compared or concatenated. So each read is protected and a secret counts
-- as unknown: hasNew is true/false, or nil when the flag cannot be read;
-- the senders are plain values, or all nil with sendersKnown false when
-- any of them cannot be (a partial line would compare as a change).
local function Plain(v)
  if type(issecretvalue) == "function" and issecretvalue(v) then return nil, false end
  return v, true
end

function MM.ReadMailFlags()
  local hasNew
  if type(HasNewMail) == "function" then
    local ok, flag = pcall(HasNewMail)
    local plain
    if ok then flag, plain = Plain(flag) end
    if ok and plain then hasNew = flag and true or false end
  end
  if type(GetLatestThreeSenders) ~= "function" then return hasNew, nil, nil, nil, false end
  local ok, a, b, c = pcall(GetLatestThreeSenders)
  if not ok then return hasNew, nil, nil, nil, false end
  local pa, pb, pc
  a, pa = Plain(a)
  b, pb = Plain(b)
  c, pc = Plain(c)
  if not (pa and pb and pc) then return hasNew, nil, nil, nil, false end
  return hasNew, a, b, c, true
end

-- The senders of the latest unread mails, as one comparable string. This is
-- the arrival detector that needs no event: any mail landing -- even while
-- logged out -- reshuffles this triple, and the snapshot remembers what it
-- was at close. nil when the line cannot be read.
local function SenderTriple()
  local _, a, b, c, known = MM.ReadMailFlags()
  if not known then return nil end
  if a == nil and b == nil and c == nil then return "" end
  return tostring(a) .. "\001" .. tostring(b) .. "\001" .. tostring(c)
end

-- The latest senders as a list for the badge's "from", or nil.
local function SendersList()
  local _, a, b, c = MM.ReadMailFlags()
  if a == nil and b == nil and c == nil then return nil end
  local from = {}
  if a then from[#from + 1] = tostring(a) end
  if b then from[#from + 1] = tostring(b) end
  if c then from[#from + 1] = tostring(c) end
  return from
end

local function PersistOnClose()
  if not live then return end
  local snapshot = live
  live = nil
  liveCounted, liveWaiting, rawLook.held = nil, nil, nil

  -- The arrival baseline, taken at the boundary the badge measures from:
  -- what the client's unread indicators said the moment the box closed.
  -- Either can be unknown (nil) where the client will not say; each
  -- detector below stands down on an unknown baseline rather than guess.
  snapshot.baseNew = (MM.ReadMailFlags())
  snapshot.baseFrom = SenderTriple()
  -- (s42 R02: `staleAt`, written on a record later where its unread mail
  -- was opened elsewhere, MM.Stale; a new record has none.)

  -- Forever: the ruleset and the full name (Helpers.PlayerRealm/PlayerName).
  local realm = ns.Helpers.PlayerRealm()
  local name = ns.Helpers.PlayerName()
  if not (realm and name) then return end

  -- The read letters kept in Done past the list (3d) go with the record,
  -- read from the one it replaces where this visit never weighed them.
  local remembered = MM.Remembered
  if remembered and remembered.KeptSave then remembered.KeptSave(snapshot) end

  -- Raw realm key, same convention as alts/lastRun (see Postbox.lua schema).
  local root = ns.Store.EnsurePath("mailMemory")
  root[realm] = root[realm] or {}
  root[realm][name] = snapshot
  -- A snapshot written: what is read from every one (MM.Returning) is read again.
  MM.snapWrites = (MM.snapWrites or 0) + 1
  CharactersChanged()
  -- Defined in section 2b, below this function in the file.
  if MM._SettleWatch then MM._SettleWatch(realm, name, snapshot.seenAt or time(), snapshot) end
  -- What was held for this box (2d, MM.SentHold) that this visit listed.
  if MM.SentHeldPrune then MM.SentHeldPrune() end
end

local function StoredSnapshot()
  local realm = ns.Helpers.PlayerRealm()
  local name = ns.Helpers.PlayerName()
  if not (realm and name) then return nil end
  local root = ns.Store and ns.Store.Get and ns.Store.Get("mailMemory")
  local byRealm = root and root[realm]
  return byRealm and byRealm[name] or nil
end

-- A snapshot from before the baseline fields existed cannot support the
-- flip/triple detectors. Heal it at the first away-from-box look: the sender
-- line's baseline becomes NOW, so arrivals from this moment on are detectable
-- without demanding a fresh mailbox visit first. Run at login too, so an
-- arrival between login and the first window-open is not folded into the
-- healed baseline.
--
-- The unread flag's baseline is read from the snapshot itself rather than
-- from the flag now: any unread mail in it held the flag up at close, and
-- none means it was down. The flag NOW would fold mail that arrived while
-- the character was logged out into the baseline, and the flip detector
-- could then never see it. A snapshot cut short by the record's cap may
-- have had unread mail past the cut, so it counts as up.
local function EnsureBaseline(snap)
  if not snap or snap.baseFrom ~= nil then return end
  local state = MailboxState()
  if state and state.mailboxOpen then return end
  snap.baseFrom = SenderTriple()
  local mails = snap.mails or {}
  local unread = (tonumber(snap.total) or #mails) > #mails
  for i = 1, #mails do
    if not mails[i].read then
      unread = true
      break
    end
  end
  snap.baseNew = unread
end

-------------------------------------------------------------
-- 2. Words for a snapshot's age
--
-- As History writes its short form ("3d ago": CollectTab's HistoryAge, its
-- strings kept there), and "just now" under a minute. Time REMAINING is
-- the Mail tab's own (Helpers.TimeLeft).
-------------------------------------------------------------

local function AgeText(seenAt)
  local age = math.max(0, time() - (tonumber(seenAt) or 0))
  local collect = ns.CollectTab
  if age < 60 or not (collect and collect.HistoryAge) then return L["MEMORY_AGO_NOW"] end
  return collect.HistoryAge(age, "short")
end

-- Mail that still HOLDS something -- items, gold or a C.O.D. -- grouped by
-- sender, biggest group first. This is the one summary in the addon built
-- from mails actually read rather than inferred: every count is a fact
-- about a mail in the record.
--
-- Deliberately not "unread": a mail that was opened but whose attachment
-- the server refused is read AND still waiting, which is exactly the stuck
-- Postmaster mail an unread test silently dropped. An opened text-only
-- mail holds nothing and is correctly absent.
-- `wantStuck` selects which half is being asked for: nil counts every mail
-- that holds something, false only the ones the server has not refused,
-- true only the refused ones.
local function WaitingBySender(snap, wantStuck)
  local counts, order = {}, {}
  local mails = snap and snap.mails or {}
  local now = time()
  for i = 1, #mails do
    local mail = mails[i]
    local expires = tonumber(mail.expires)
    local holds = (mail.items or 0) > 0 or (mail.money or 0) > 0 or (mail.cod or 0) > 0
      or not mail.read
    -- Past its date it is gone, whatever it held.
    if expires and expires > 0 and expires <= now then holds = false end
    if wantStuck ~= nil then
      holds = holds and ((mail.stuck and true or false) == wantStuck)
    end
    if holds then
      local who = (mail.sender ~= "" and mail.sender) or L["MEMORY_SENDER_UNKNOWN"]
      if counts[who] then
        counts[who] = counts[who] + 1
      else
        counts[who] = 1
        order[#order + 1] = who
      end
    end
  end
  table.sort(order, function(a, b)
    if counts[a] ~= counts[b] then return counts[a] > counts[b] end
    return a < b
  end)
  return order, counts
end

local function ExpiryText(expires, now)
  local left = (tonumber(expires) or 0) - now
  if left <= 0 then return L["MEMORY_EXPIRED"], true end
  return ns.Helpers.TimeLeft(left / 86400), false
end

-------------------------------------------------------------
-- 2b. Every character's mailbox
--
-- The memory is account-wide already (realm -> name -> snapshot), so what
-- every other character's box held is on disk. Two things a snapshot cannot
-- know are kept beside it, in `mailWatch` (realm -> name):
--
--   newAt          the first time since that character's last mailbox visit
--                  that mail is KNOWN to have arrived: an arrival event, an
--                  auction bought or expired, the unread flag up at login
--                  when it was down at the last close, or Postbox sending it
--                  mail from another character.
--   auctionAt /    an auction was posted, and its mail -- the gold, or the
--   auctionsUntil  item back -- has had no visit to land in yet. Until is the
--                  latest such auction could end: the latest real end (s42:
--                  its post's time and the length it was listed for), or
--                  48h on, the longest listing, where the post went unheard.
--   auctionAfter   the first auction posted after the last visit, while
--                  auctionAt is carried over that visit (_SettleWatch): what
--                  Uncounted reads then. Cleared by the next visit.
--   auctionEnd     s42: the soonest real end of the auctions posted since
--                  the last visit: what Uncounted reads where it is kept.
--                  Cleared by the next visit.
--   ends,          s42 ah: the soonest ends of this character's auctions,
--   endsMore       end and auction id in turn (`ends`), at most ENDS of
--                  them, from the auction house's own list (MM.Owned) and
--                  every post heard; `endsMore` the soonest end past those
--                  kept. A notice of an auction takes its end away; what
--                  Uncounted reads in auctionEnd's place where it is kept.
--   endsX, endsW   s43: beside `ends`, each end again with its item (where
--                  one of one) and when it was known running, and when the
--                  list was last read whole (MM.Owned): an auction that
--                  ended unheard is then one mail counted (AH Ended).
--   bids, bidsAt   s42 ah2: the auctions this character's bid was winning
--                  at the auction house's last list of its bids (MM.Bids):
--                  auction id, item id and the bid in turn, at most 16, and
--                  when that list was read. One that leaves it is a mail.
--   uncountedAt    the last time mail arrived that no notice named: the
--                  unread flag up at login, an arrival or expiry event with
--                  no auction house notice to go with it, a purchase, mail
--                  Postbox sent from another character. The count says
--                  "new" or "N+" while it stands (MM.CountText): how many
--                  came is not known, only that some did. An auction
--                  posted since the visit says the same once it has
--                  surely ended (Uncounted): every ending sends mail.
--   leftAt         s41: when the player last logged out of that character
--                  while its auctions ran on past that moment (MM.NoteLeft):
--                  they can end unheard, so its count says "N+" from then
--                  until its next visit (MM.EndedAway). Cleared by the visit.
--
-- Mail lives thirty days. Either time is therefore the earliest that unseen
-- mail could start to be lost, and a character is flagged a week before it.
-- A character whose snapshot holds mail under three days from expiring (one
-- for C.O.D., as the rows turn amber) is flagged too. That is the whole of it: nothing is guessed, and a character
-- with nothing on the way says nothing, however long it has been idle.
-------------------------------------------------------------

local DAY = 86400
local SOON = 3 * DAY
local UNSEEN_WARN = 23 * DAY
local AUCTION_LONGEST = 48 * 3600
-- Past this the mail the watch guarded has been returned or deleted: a
-- warning then could only nag, about a character that may no longer exist.
local MAIL_LIFE = 30 * DAY
local UNSEEN_STOP = MAIL_LIFE + AUCTION_LONGEST

-- realm, name: exactly two values (UnitName's realm, or Forever's surname,
-- never rides along as a third).
local function Me()
  return ns.Helpers.PlayerRealm(), ns.Helpers.PlayerName()
end

local function WatchFor(realm, name, create)
  if not (realm and name) then return nil end
  local root
  if create then
    root = ns.Store.EnsurePath("mailWatch")
  else
    root = ns.Store and ns.Store.Get and ns.Store.Get("mailWatch")
  end
  if type(root) ~= "table" then return nil end
  local byRealm = root[realm]
  if type(byRealm) ~= "table" then
    if not create then return nil end
    byRealm = {}
    root[realm] = byRealm
  end
  local watch = byRealm[name]
  if type(watch) ~= "table" and create then
    watch = {}
    byRealm[name] = watch
    -- A character the list may not have had.
    CharactersChanged()
  end
  return watch
end

local function SnapshotFor(realm, name)
  local root = ns.Store and ns.Store.Get and ns.Store.Get("mailMemory")
  local byRealm = type(root) == "table" and root[realm] or nil
  return type(byRealm) == "table" and byRealm[name] or nil
end

-- Mail is known to have arrived for this character -- at `at` at the latest
-- (default now; the earliest it could have landed is the safer guess when
-- all that is known is "since the last visit"). `uncounted`: nothing named
-- it, so the count cannot include it (uncountedAt).
local function NoteArrival(realm, name, at, uncounted)
  if not MemoryEnabled() then return end
  local watch = WatchFor(realm, name, true)
  if not watch then return end
  local changed = false
  if not watch.newAt then
    watch.newAt = tonumber(at) or time()
    changed = true
  end
  if uncounted then
    watch.uncountedAt = time()
    changed = true
  end
  if changed then CharactersChanged() end
end

-- An arrival on the character being played that says neither what nor how
-- many: the client's pending-mail event, the auctions-expired event, a
-- purchase. The auction house names its own outcomes in a notice
-- (NotePending, section 5), and the same mail raises both, in either order
-- and some seconds apart. So the arrival is counted already when a note can
-- be it; only when none can is it an uncounted one. s42: a purchase's, an
-- expiry's and a cancel's mail comes at once, so only such a note made in
-- the seconds either side of the arrival (NOTICE_PAIR) is it; a sale's gold
-- comes SALE_LANDS after its notice, so only a sale landing about now
-- (MM.SaleLandsNow). A note from earlier in the hour has had its mail
-- already: it says nothing of this one. One timer for an event the client
-- sends a handful of times an hour at most.
do
  local NOTICE_PAIR = 10

  -- watch, at -> whether a note other than a sale was made since at -
  -- NOTICE_PAIR (the newest last), or a sale's gold lands about `at`.
  local function Explained(watch, at)
    local pending = watch and type(watch.pending) == "table" and watch.pending or nil
    if pending then
      for i = #pending, 1, -1 do
        local e = pending[i]
        if (tonumber(e.t) or 0) < at - NOTICE_PAIR then break end
        if e.k ~= "sold" then return true end
      end
      -- s42 ah F11: a purchase or cancel whose mail lands about now.
      for i = #pending, 1, -1 do
        local lt = tonumber(pending[i].lt)
        if lt and lt >= at - NOTICE_PAIR and lt <= at + NOTICE_PAIR then return true end
      end
    end
    return MM.SaleLandsNow(at)
  end

  -- s44: and the event ends a quiet (MM._QuietHeard) where it is mail: a
  -- note's at once, as ever, unless a sale's gold lands about now; one the
  -- sales on their way can be (MM.SalesExplain: the game raises it at the
  -- sale, an hour before the gold) neither counts nor wakes; one nothing
  -- explains, once the pair's seconds have passed with no notice for it,
  -- is mail nothing named, and wakes.
  function MM._NoteSignal()
    if not MemoryEnabled() then return end
    local realm, name = Me()
    NoteArrival(realm, name)
    local at = time()
    local watch = WatchFor(realm, name, false)
    if Explained(watch, at) then
      if not MM.SaleLandsNow(at) then MM._QuietHeard(at) end
      return
    end
    if MM.SalesExplain(watch, SnapshotFor(realm, name), at, watch and watch.quietFrom) then return end
    C_Timer.After(NOTICE_PAIR, function()
      local watch = WatchFor(realm, name, false)
      if not watch then return end
      if Explained(watch, at) then
        if not MM.SaleLandsNow(at) then MM._QuietHeard(at) end
        return
      end
      -- A visit since then holds the mail in its record.
      local snap = SnapshotFor(realm, name)
      if snap and (tonumber(snap.seenAt) or 0) >= at then return end
      if MM.SalesExplain(watch, snap, time(), watch.quietFrom) then return end
      MM._QuietHeard(at)
      NoteArrival(realm, name, nil, true)
      -- The window, where it is showing, says "and more" with its count now.
      if MM.Refresh then MM.Refresh() end
    end)
  end
end

-- s33 mmcount. A sale is mail only once its gold lands: the auction house
-- sends it SALE_LANDS after the sale (an hour, on Retail and on WoW
-- Forever), where a purchase, an expiry and a cancel send theirs at once.
-- Until then the sale's note (2g) is "on its way": in no count, said apart
-- where there is room (the minimap tooltip's On its way, Mail Memory's row).
-- Read from the note's own time at each reading, so nothing runs for it;
-- the minimap icon arms one timer for the next landing while it is up
-- (MM.NextLanding). A visit that lists its mail settles it sooner (A.Settle).
MM.SALE_LANDS = 3600
-- The soonest landing the last count read saw, or false (MM.NextLanding).
MM._landNext = false

-- s42 R03. e (a sale noted, 2g) -> when its gold lands: where the auction
-- house's own list of this character's auctions showed the sale, the time
-- it gave (`gl`, MM.Owned's O.Lands: believed only from the sale itself to
-- SALE_LANDS after its notice, never later), else the notice's time and
-- SALE_LANDS. The one place every reading of a sale's landing asks.
function MM.SaleLands(e)
  return e.gl or (tonumber(e.t) or 0) + MM.SALE_LANDS
end
-- row -> the same for a row of Mail Memory's (Arrivals.Row, WayLine:
-- `lands`), or one that keeps only its notice's time (`at`).
function MM.RowLands(row)
  return tonumber(row.lands) or (tonumber(row.at) or 0) + MM.SALE_LANDS
end

-- e, now -> whether a noted auction is a sale whose gold has not landed yet.
function MM.OnItsWay(e, now)
  if e.k ~= "sold" then return false end
  -- (MM.SaleLands, written out: every count reads it, for each sale noted.)
  local lands = e.gl or (tonumber(e.t) or 0) + MM.SALE_LANDS
  if lands <= now then return false end
  local soonest = MM._landNext
  if not soonest or lands < soonest then MM._landNext = lands end
  return true
end

-- s42 ah F11. e, now -> whether a purchase or a cancel noted has not landed
-- yet: the auction house can announce a delivery delay for them
-- (AUCTION_HOUSE_ITEM_DELIVERY_DELAY_UPDATE, A.Delay), and its note then
-- keeps when its mail lands (`lt`). Until then it is no mail of the box:
-- in no count and no list. Nil `lt`, the normal case: false at once.
function MM.Waits(e, now)
  local lt = e.lt
  return lt ~= nil and e.k ~= "sold" and (tonumber(lt) or 0) > now
end

-- s39 f100. t -> the time of day t falls at, as the game's own clock writes
-- it (its GameTime_GetFormattedTime's rule, done here, never called): 24-hour
-- or 12-hour with AM and PM by the game's clock setting, in the game's own
-- strings for each language; local time, as History's times are. Written
-- once per minute and kept (MM.CLOCK), the whole memo let go when the
-- setting moves or it holds 64, so a row's bind makes nothing. Nothing runs
-- for it: a time of day stays true until it comes.
MM.CLOCK = { n = 0, mil = nil, at = {} }
function MM.ClockText(t)
  t = math.floor(tonumber(t) or 0)
  local C = MM.CLOCK
  local cvar = type(C_CVar) == "table" and C_CVar.GetCVarBool or nil
  local mil = true
  if cvar then mil = cvar("timeMgrUseMilitaryTime") and true or false end
  if C.mil ~= mil or C.n >= 64 then
    for k in pairs(C.at) do C.at[k] = nil end
    C.n, C.mil = 0, mil
  end
  local key = math.floor(t / 60)
  local text = C.at[key]
  if text then return text end
  local hour, minute = tonumber((date("%H", t))) or 0, tonumber((date("%M", t))) or 0
  if mil then
    text = string.format(TIMEMANAGER_TICKER_24HOUR or "%02d:%02d", hour, minute)
  else
    local fmt = TIME_TWELVEHOURAM or "%d:%02d AM"
    if hour == 0 then
      hour = 12
    elseif hour == 12 then
      fmt = TIME_TWELVEHOURPM or "%d:%02d PM"
    elseif hour > 12 then
      fmt = TIME_TWELVEHOURPM or "%d:%02d PM"
      hour = hour - 12
    end
    text = string.format(fmt, hour, minute)
  end
  C.at[key] = text
  C.n = C.n + 1
  return text
end

-- s33 tiles: t (a sale's note time), now -> whether that sale's gold has not
-- landed yet, by MM.OnItsWay's rule, for what keeps a time and not a note
-- (a tally's newest sale, the sales let go past the cap). One table, kept.
MM._landProbe = { k = "sold", t = 0 }
function MM.LandsLater(t, now)
  local probe = MM._landProbe
  probe.t = t or 0
  return MM.OnItsWay(probe, now)
end

-- s40 L01. watch, now -> when the first sale noted there that is still on
-- its way lands (MM.SaleLands): the time the box's sales
-- line shows (Arrivals.WayLine's `at`), counted from one sale too. Sales let
-- go past the cap (`pendingMoreWayAt`, the newest of them) answer only where
-- no noted one is on its way. nil when none is. Reads only; makes nothing.
function MM.FirstLanding(watch, now)
  if type(watch) ~= "table" then return nil end
  local pending = type(watch.pending) == "table" and watch.pending or nil
  local first
  if pending then
    for i = 1, #pending do
      local e = pending[i]
      if MM.OnItsWay(e, now) then
        -- (s42 R03: its own landing, MM.SaleLands.)
        local lands = MM.SaleLands(e)
        if not first or lands < first then first = lands end
      end
    end
  end
  if not first then
    local way, at = tonumber(watch.pendingMoreWay), tonumber(watch.pendingMoreWayAt)
    if way and way > 0 and at and MM.LandsLater(at, now) then first = at + MM.SALE_LANDS end
  end
  return first
end

-- s45. e (a sale noted) -> whether the mail its gold comes in is known, so
-- its count needs no "+": a stackable's sales at one price share one mail
-- (2g, `j`), and its price was noted. Not where that mail was only matched
-- by its gold in the record (`j` 2). On WoW Forever only: there 333 mails
-- say so; on Retail it is Blizzard's word (A.Joins) and no mail seen yet,
-- so the count is the same and keeps its "+".
function MM.MailKnown(e)
  return ns.IsForever and type(e.each) == "number" and e.j ~= 2 or false
end

-- The notifications' rows still describing mail that exists: an auction's
-- mail lands within the hour and lives thirty days. `landed`: only the
-- ones that are mail by now (a sale on its way left out).
-- s45: nor a sale whose gold joined a mail already told of (2g, `j`), once
-- it has landed: that mail's own note stands for it.
local function LivePending(watch, now, landed)
  local out = {}
  local pending = watch and type(watch.pending) == "table" and watch.pending or {}
  now = now or time()
  local cutoff = now - MAIL_LIFE
  for i = 1, #pending do
    -- (s43: an auction's end noted as ended, 2h's Ended, lives from its end, `te`.)
    if (tonumber(pending[i].te or pending[i].t) or 0) > cutoff and not (landed and MM.OnItsWay(pending[i], now))
        and (pending[i].lt == nil or not MM.Waits(pending[i], now))
        and (pending[i].j == nil or MM.OnItsWay(pending[i], now)) then
      out[#out + 1] = pending[i]
    end
  end
  return out
end

-- How many LivePending would list, by its rule, without the list: the
-- character list counts every character's. And the ones the list let go to
-- stay bounded (2g, `pendingMore`: how many, and when the newest of them
-- came), so the count is every auction noted, however many. Second: the
-- sales of those still on their way, which the first leaves out.
-- Third: whether a sale noted is one of several parts (2g, `f`): how many
-- mails its gold comes in is not known, so the count is "N+" (Status).
-- Only once its gold has landed: before, no mail of it can be there, and
-- the count holds none of it.
-- s43: `seenAt` (that box's last visit, 0 for none; nil: not asked) and
-- `mine` (the character being played): and the auctions of one item that
-- ended since, unheard, counted as they are read (MM.Owned.Ended), never
-- written; with no `endsX` kept, none.
-- Fourth: the sales heard of those on their way, a note of several parts
-- counting each (`f`); the second counts their mails.
local function LivePendingCount(watch, now, seenAt, mine)
  local ended = (seenAt and watch and watch.endsX) and MM.Owned.Ended(watch, seenAt, now, mine) or 0
  local pending = watch and type(watch.pending) == "table" and watch.pending or nil
  if not pending then return ended, 0, false, 0 end
  local cutoff = now - MAIL_LIFE
  local count, onWay, parts, sales = ended, 0, false, 0
  for i = 1, #pending do
    local e = pending[i]
    if (tonumber(e.te or e.t) or 0) > cutoff and (e.lt == nil or not MM.Waits(e, now)) then
      if MM.OnItsWay(e, now) then
        onWay = onWay + 1
        sales = sales + (tonumber(e.f) or 1)
      else
        -- (s45: a sale whose gold joined a mail counted already, `j`.)
        if not e.j then count = count + 1 end
        if (e.f or e.j) and not MM.MailKnown(e) then parts = true end
      end
    end
  end
  local more = tonumber(watch.pendingMore)
  if more and more > 0 and (tonumber(watch.pendingMoreAt) or 0) > cutoff then
    -- s33 tiles: sales let go past the cap before their gold landed are on
    -- their way until the newest of them lands (`pendingMoreWay`, at
    -- `pendingMoreWayAt`), as their item's tally is hidden till then.
    -- When each of them lands is not kept, so the ones landed by now are
    -- in no count: "N+" till then (the third value).
    local way = tonumber(watch.pendingMoreWay)
    if way and way > 0 and MM.LandsLater(tonumber(watch.pendingMoreWayAt), now) then
      if way > more then way = more end
      count, onWay, parts, sales = count + more - way, onWay + way, true, sales + way
    else
      count = count + more
    end
  end
  return count, onWay, parts, sales
end

-- Mail the server holds past what it listed at the last look: `total`, the
-- server's count, less the mails the look listed. Counted, never described:
-- the record keeps what was listed. "Unlisted" throughout this file (the
-- Mail tab's "held back" is another thing: mail a sweep steps over). Gone
-- once that look is as old as mail lives: by then every mail it counted has
-- been returned or deleted.
-- s42: and counted only until the first of the listed mail expires (a
-- C.O.D. left out: it lives three days, which says nothing of the rest).
-- Nothing says when the unlisted mail expires; from then it may have, so
-- it is counted no more and the second value is true: the count is "N+"
-- (Status) until that look is as old as mail lives.
local function Unlisted(snap, now)
  if not snap then return 0, false end
  local mails = snap.mails
  local listed = type(mails) == "table" and #mails or 0
  local n = (tonumber(snap.total) or listed) - listed
  if n <= 0 then return 0, false end
  if now - (tonumber(snap.seenAt) or now) >= MAIL_LIFE then return 0, false end
  for i = 1, listed do
    local mail = mails[i]
    local expires = tonumber(mail.expires)
    if expires and expires > 0 and expires <= now and (tonumber(mail.cod) or 0) <= 0 then return 0, true end
  end
  return n, false
end

-- This character's box was opened and recorded: what the watch guarded is in
-- the snapshot now. An auction still running can send mail after the visit,
-- so it stays watched -- from now. `snapshot`: the visit's last look, which
-- the auctions noted since the visit before are settled against (2g).
function MM._SettleWatch(realm, name, now, snapshot)
  local watch = WatchFor(realm, name, false)
  if not watch then return end
  watch.newAt = nil
  -- A visit ends a quiet (MM.Quiet).
  watch.quietAt, watch.quietFrom, watch.lastNewAt = nil, nil, nil
  -- s43: the auctions known running this session are running at the
  -- visit too (MM.Owned.Visit), read before the notes are settled.
  if watch.endsX then MM.Owned.Visit(watch, now) end
  -- What the notifications said had arrived is in the snapshot now, and so
  -- is what nothing named; but for the auctions whose mail the visit never
  -- listed, kept as mail known to be unlisted (MM.Auctions.Settle).
  if MM.Auctions and MM.Auctions.Settle then
    MM.Auctions.Settle(watch, snapshot, now)
  else
    watch.pending, watch.pendingMore, watch.pendingMoreAt = nil, nil, nil
    watch.pendingMoreWay, watch.pendingMoreWayAt = nil, nil
  end
  watch.uncountedAt, watch.auctionAfter, watch.auctionEnd = nil, nil, nil
  -- What came while it was left is in this visit's record (MM.EndedAway).
  watch.leftAt = nil
  if watch.auctionsUntil and watch.auctionsUntil > now then
    watch.auctionAt = now
  else
    watch.auctionAt, watch.auctionsUntil = nil, nil
  end
  CharactersChanged()
end

-- A mail waits while it holds anything, or is unread: the Collect tab's rule
-- -- and only until its date. Past it the server has returned or deleted it,
-- and a character idle for months must not keep counting mail that is gone.
local function Holds(mail, now)
  local expires = tonumber(mail.expires)
  if expires and expires > 0 and expires <= (now or time()) then return false end
  return (mail.items or 0) > 0 or (mail.money or 0) > 0 or (mail.cod or 0) > 0 or not mail.read
end

-- The warnings' rule, in one place: Warn about (MailboxUI.GetMemoryWarn)
-- says which mail every warning speaks of -- the line in chat at login, the
-- minimap marker and the minimap icon tooltip's words, each switched where
-- it lives -- and all read it here (MM.Warns). Three decisions, each a
-- line below:
--   * Which mail counts: only mail holding gold or items, or a C.O.D.
--     (Counts). An unread letter that holds nothing is still waiting (Holds)
--     and still amber in the rows, but it is not worth a warning.
--   * Which characters count: every character Mail Memory knows, the one
--     being played included; only the hidden are left out (MM.Warns).
--   * What each choice warns of: "deleted", mail the server deletes when
--     its time runs out (`gone`, the bin), or whose fate the record cannot
--     say (saved before 1.60); "any", that and mail going back
--     to its sender (the arrow) or long unopened on its way (`warn`); "off",
--     nothing (asked by a warning that is switched off: the marker's
--     Evaluate, the tooltip's TIP.Warned).
local function Counts(mail)
  return (mail.items or 0) > 0 or (mail.money or 0) > 0 or (mail.cod or 0) > 0
end

-- Why a count is "N+" (f205 M41): the tally's `moreWhy` adds up the causes
-- that hold, one bit each, in the order their lines are said
-- (MM.MoreWhy): mail came that nothing named (`uncountedAt`, or an arrival
-- drawn that no count holds, MM.Tally); auctions ended that nothing heard
-- (the ends kept); auctions that could end while the character was left,
-- or ended past the ends kept (MM.EndedAway, `endsMore`, a build before's
-- `auctionEnd`); mail past the list that may have run out (Unlisted); one
-- buyer's gold in more mails than one (a sale in parts). Numbers only: the
-- words are made when a tooltip asks.
MM.WHY = { ARRIVED = 1, ENDED = 2, AWAY = 4, UNLISTED = 8, PARTS = 16, ORDER = { 1, 2, 4, 8, 16 }, MOST = 2 }

-- watch, seenAt, now -> whether mail nothing named has come since the last
-- visit (uncountedAt), while it can still be there: 0 for none, else the
-- first cause found (MM.WHY), as it was looked for.
local function Uncounted(watch, seenAt, now, mine)
  if not watch then return 0 end
  local at = tonumber(watch.uncountedAt)
  if at ~= nil and now - at < MAIL_LIFE then return MM.WHY.ARRIVED end
  -- s43 f195: a sale in parts the last visit let go before its newest
  -- part's gold had landed (A.Settle, `partsAt`): that gold may be a mail
  -- of its own, so from its hour on, "+" until the next visit. Before it,
  -- the icon is told when (MM._landNext, as a sale's landing).
  local parts = tonumber(watch.partsAt)
  if parts ~= nil then
    if parts <= now then
      if now - parts < MAIL_LIFE then return MM.WHY.PARTS end
    elseif not MM._landNext or parts < MM._landNext then
      MM._landNext = parts
    end
  end
  -- An auction posted since the last visit has ended by 48 hours on, and
  -- every ending, sold, expired or canceled, sends mail. Only one posted
  -- AFTER the visit: one carried over a visit (auctionAt is then the
  -- visit, _SettleWatch) may have sold and been collected already; the
  -- first posted after it is kept apart then (auctionAfter).
  -- s42 ah: where the auctions' own ends are kept (`ends`, MM.Owned: the
  -- auction house's list of them, and every post heard), by those: an end
  -- after the visit that has passed, with no notice of that auction heard
  -- (a notice takes its end away), sent mail nothing named. A little
  -- slack, so a notice a few seconds late is never read as unheard.
  -- (MM.Owned.Unheard, asked for the first only.)
  local kept = watch.ends
  if type(kept) == "table" then
    local seen, by = tonumber(seenAt) or 0, now - MM.Owned.SLACK
    if MM.Owned.Unheard(watch, seen, now, mine, false) > 0 then return MM.WHY.ENDED end
    -- Past the ends kept, how many is not known: as if left (MM.WHY).
    local more = tonumber(watch.endsMore)
    return (more and more > seen and more <= by and now - more < MAIL_LIFE) and MM.WHY.AWAY or 0
  end
  -- s42: by the soonest real end of those (`auctionEnd`, the length each
  -- was listed for), where it was kept; else, as a build before kept it,
  -- the longest any listing runs.
  local ends = tonumber(watch.auctionEnd)
  if ends then return (now >= ends and now - ends < MAIL_LIFE) and MM.WHY.AWAY or 0 end
  local seen = tonumber(seenAt) or 0
  local posted = tonumber(watch.auctionAt)
  if posted ~= nil and posted <= seen then posted = tonumber(watch.auctionAfter) end
  return (posted ~= nil and posted > seen
    and now - posted >= AUCTION_LONGEST and now - posted < UNSEEN_STOP) and MM.WHY.AWAY or 0
end

-- s41 f113 P01. watch, seenAt, now -> whether that character's auctions
-- could still end after the player last left it, so mail may have come that
-- nothing told this client of: the time it was left (`leftAt`, written at
-- logout by MM.NoteLeft, only while its auctions ran on) before the latest
-- they can end (`auctionsUntil`), and after its last visit (a time left
-- before it, written by a build that does not clear it at a visit, says
-- nothing); while that mail can still be there. Cleared by the next visit
-- (_SettleWatch). Reads two numbers; makes nothing.
function MM.EndedAway(watch, seenAt, now)
  local left, untilAt = tonumber(watch.leftAt), tonumber(watch.auctionsUntil)
  if not (left and untilAt) or untilAt <= left then return false end
  if left < (tonumber(seenAt) or 0) then return false end
  return now - untilAt < MAIL_LIFE
end

-- s41 f113 P01. At logout (and a /reload, where the game sends it then): the
-- character being played is left now. Kept only while its auctions run on
-- past this moment, else taken away: one number a character at most.
function MM.NoteLeft()
  if not MemoryEnabled() then return end
  local realm, name = Me()
  local watch = WatchFor(realm, name, false)
  if not watch then return end
  local now = time()
  local untilAt = tonumber(watch.auctionsUntil)
  watch.leftAt = (untilAt and untilAt > now) and now or nil
end

-- realm, name, now -> what there is to say about that character's mail: the
-- one tally every count is read from. The character list, Mail Memory's
-- top and another box's plate on the Mail tab say one number for a box,
-- read mail kept in it included, `count` (`box` is the same number); the
-- options' summary its parts that hold mail it can list; the minimap icon
-- its kinds from the mail waiting, `collect` (never Done mail), and its
-- number from `count`, as the lists; the minimap tooltip the
-- box in its parts, the mail to collect (`collect`, less the stuck) apart
-- from the read mail kept (`finished`).
--   waiting    mails in its snapshot still waiting (Holds)
--   stuck      of those, the ones the server refused
--   finished   mails in its snapshot still in date, read and holding nothing
--   unlisted   mail the server held past what the visit listed (Unlisted)
--   pending    the auctions noted since the visit, one each (2g), and `sent`;
--              a sale only once its gold has landed (MM.OnItsWay)
--   onWay      the sales noted whose gold has not landed yet: in no count
--   waySales   the sales heard of those, a note of several parts each one
--   sent       the mail Postbox sent it from another character since
--              (MM.SentSince; not at a mailbox, whose look holds it)
--   returning  the mail it sent another character that ran out there
--              unopened and comes back (MM.Returning; not at a mailbox)
--   collect    the mail to collect: waiting + unlisted + pending
--   count      the whole box: collect + finished
--   box        the same as `count` (the name its list-heading readers use)
--   uncounted  mail came since that nothing named (Uncounted): the count
--              is `count` and more (MM.CountText)
--   more       what a window says with the count: `uncounted`, or for the
--              character being played an arrival drawn that the count
--              cannot hold (MM.Tally)
--   soon       how many of them are short (three days, one for C.O.D.) and
--              worth a warning (Counts), and `soonest`
--   held       when the first of its waiting mail holding something
--              (Counts) expires, short or not; nil where none does (the
--              character list's Expiring soonest, MM.CharactersInOrder)
--   unseenDays set when mail known to be on the way has gone unopened
--              long enough to be a week from its earliest loss
-- `look`: this visit's look, for the character being played at a mailbox:
-- read in the record's place, and nothing noted since is added to it (the
-- look holds what came). `st`: a table to fill again, in a new one's place.
local function Status(realm, name, now, look, st)
  local snap = look or SnapshotFor(realm, name)
  if st then
    st.realm, st.name, st.waiting, st.pending, st.sent = realm, name, 0, 0, 0
    st.soon, st.soonest, st.held, st.unseenDays, st.warn = nil, nil, nil, nil, false
    st.gone, st.goneSoonest, st.goneText, st.uncounted = nil, nil, nil, false
    st.stuck, st.finished, st.onWay, st.waySales, st.partsOnly = 0, 0, 0, 0, false
  else
    -- Every field it will carry, here and in MM.Characters, named at once so
    -- the table is sized once rather than grown twice; the ones left nil are
    -- set below, or there, when they apply.
    st = { realm = realm, name = name, waiting = 0, seenAt = nil,
      soon = nil, soonest = nil, held = nil, pending = 0, sent = 0, uncounted = false, unseenDays = nil, warn = false,
      gone = nil, goneSoonest = nil, goneText = nil,
      me = nil, hidden = nil, label = nil, text = nil,
      stuck = 0, finished = 0, unlisted = 0, collect = 0, count = 0, box = 0, more = false, onWay = 0, waySales = 0,
      returning = 0, partsOnly = false, moreWhy = 0 }
  end
  st.seenAt = snap and snap.seenAt or nil
  local mails = snap and snap.mails or {}
  -- Soon by the rows' own rule (the Mail tab's RV.ShortDays, its amber):
  -- under three days, or one for a C.O.D. mail, which only lives three.
  -- Mail that goes back to its sender counts as well; a letter holding
  -- nothing does not (Counts).
  local CT = ns.CollectTab
  local shortDays = CT and CT.RowRules and CT.RowRules.ShortDays
  for i = 1, #mails do
    local mail = mails[i]
    if Holds(mail, now) then
      st.waiting = st.waiting + 1
      if mail.stuck then st.stuck = st.stuck + 1 end
      local left = (tonumber(mail.expires) or 0) - now
      local cod = (tonumber(mail.cod) or 0) > 0
      local soon = shortDays and shortDays(cod) * DAY or (cod and DAY or SOON)
      local counts = Counts(mail)
      if left > 0 and counts and (not st.held or mail.expires < st.held) then st.held = mail.expires end
      if left > 0 and left < soon and counts then
        st.soon = (st.soon or 0) + 1
        if not st.soonest or mail.expires < st.soonest then st.soonest = mail.expires end
        -- Of those, the ones the server deletes rather than sends back,
        -- still holding gold or items (the bin, the rows' expiry mark): what
        -- Warn about's "Deleted" speaks of. A record that cannot
        -- say (`back` nil: every one saved before 1.60 asked) counts too,
        -- since it already holds something (Counts): a warning that turns
        -- out needless beats a silent loss. Only the warning reads it so;
        -- the rows and the summary card show no mark for an unknown fate.
        local back = mail.back
        if back == nil or (back == false and ((mail.money or 0) > 0 or (mail.items or 0) > 0)) then
          st.gone = (st.gone or 0) + 1
          if not st.goneSoonest or mail.expires < st.goneSoonest then st.goneSoonest = mail.expires end
        end
      end
    else
      -- Read and holding nothing, and still in date: in the box, with
      -- nothing to collect. Past its date it is counted nowhere.
      local expires = tonumber(mail.expires)
      if not (expires and expires > 0 and expires <= now) then st.finished = st.finished + 1 end
    end
  end
  local unlistedGone
  st.unlisted, unlistedGone = Unlisted(snap, now)
  -- The read letters kept in Done past the list (3d) are mail past the
  -- list too: Done mail, as the Mail tab lists and counts them (its Done
  -- tab, its bar), so they leave the unlisted for the finished. At a
  -- mailbox this visit's (R.Kept, as the Mail tab reads them), away the
  -- record's, as its close saved them; never more than the unlisted. The
  -- box's count is the same either way.
  if st.unlisted > 0 then
    local kept = 0
    if look then
      local rows = MM.Remembered.Kept(now, st.unlisted)
      kept = #rows
    else
      local list = snap.kept
      for i = 1, type(list) == "table" and #list or 0 do
        if (tonumber(list[i].e) or 0) > now then kept = kept + 1 end
      end
    end
    if kept > st.unlisted then kept = st.unlisted end
    st.unlisted, st.finished = st.unlisted - kept, st.finished + kept
  end
  local watch = WatchFor(realm, name, false)
  -- At a mailbox the look holds what came since the visit before: counted
  -- once, there.
  -- (A sale on its way is on its way at a mailbox too: the look holds
  -- only what has landed.)
  -- (s43: and the auctions that ended since, MM.Owned.Ended.)
  local mine = false
  if watch and watch.endsX then
    local myRealm, myName = Me()
    mine = realm == myRealm and name == myName
  end
  local noted, onWay, parts, sales = LivePendingCount(watch, now, tonumber(st.seenAt) or 0, mine)
  st.pending, st.onWay, st.waySales = look and 0 or noted, onWay, sales
  -- And the mail Postbox sent it from another of the player's characters
  -- since its last visit (MM.SentSince), counted with the mail known to
  -- be on its way: the character being played's too, until a visit lists
  -- it (at a mailbox the look holds it).
  if not look and MM.SentSince then
    st.sent = MM.SentSince(realm, name, st.seenAt, now)
    st.pending = st.pending + st.sent
  end
  -- s42: and the mail it sent another of them that ran out there unopened
  -- and comes back to it (MM.Returning), from that mail's date.
  st.returning = 0
  if not look and MM.Returning then
    st.returning = MM.Returning(realm, name, st.seenAt, now)
    st.pending = st.pending + st.returning
  end
  st.collect = st.waiting + st.unlisted + st.pending
  st.count = st.collect + st.finished
  st.box = st.count
  -- At a mailbox the look is the box as it stands: nothing came that it
  -- does not hold, and the box is open now, so no "+" and no "unopened"
  -- warning from the watch (MM.Characters builds this character's entry
  -- from the look too, so its warnings say what is listed).
  local why = 0
  if watch and not look then
    why = Uncounted(watch, st.seenAt, now, mine)
    st.uncounted = why ~= 0
    -- s41 f113 P01: a character left with auctions still running, whose
    -- endings this client could not hear (MM.EndedAway): "N+" too, on a
    -- count above 0 only. With nothing counted it would read "new", and no
    -- mail is known to have come; the count of 0 stays as it is. The
    -- character being played too: what ended while it was logged out was
    -- heard by no one, and the time it was left stands until its next
    -- visit, across the login. (At a mailbox the look holds it.)
    -- s43: unless every auction it had is told for (MM.Owned.Clear).
    if not st.uncounted and not look and st.collect > 0 and MM.EndedAway(watch, st.seenAt, now)
        and not (watch.endsW and MM.Owned.Clear(watch, tonumber(st.seenAt) or 0, now, mine)) then
      st.uncounted = true
      why = MM.WHY.AWAY
    end
    local since = watch.newAt
    if watch.auctionAt and (not since or watch.auctionAt < since) then since = watch.auctionAt end
    if since and now - since >= UNSEEN_WARN and now - since < UNSEEN_STOP then
      st.unseenDays = math.floor((now - (st.seenAt or since)) / DAY)
    end
  end
  -- s42: the mail past the list counted no more, as it may have expired
  -- (Unlisted): "N+" for what may still be there. On a count above 0 only,
  -- as for an ending unheard (above): with nothing counted it would read
  -- "new", and nothing is known to have come.
  if unlistedGone and st.count > 0 then
    st.uncounted = true
    why = why + MM.WHY.UNLISTED
  end
  -- A sale noted in parts (2g): its gold may come in more mails than one.
  -- `partsOnly`: that is the whole of the "+", so it says how many mails
  -- the count may still grow by and nothing more: no mail has come that the
  -- count does not hold (the minimap icon's kinds, Evaluate, read it so).
  if parts and not look then
    st.partsOnly = not st.uncounted
    st.uncounted = true
    -- (Once, where a sale let go in parts said it already, Uncounted.)
    if why % 32 < 16 then why = why + MM.WHY.PARTS end
  end
  st.warn = (st.soon ~= nil) or (st.unseenDays ~= nil)
  st.more = st.uncounted
  -- The causes of the "+" (MM.WHY), 0 for none: a number, nothing made.
  st.moreWhy = why
  return st
end

-- f205 M41. why (a tally's `moreWhy`), k[, realm, name] -> the k-th cause
-- of a "+" in words, for a tooltip, as one muted line and, for auctions
-- ended unheard, a note under it; nil past the last, and past MM.WHY.MOST
-- (two causes at most, three lines). The box of the character being played
-- unless named. Made only when a tooltip asks: the ended auctions are
-- counted then (MM.Owned.Unheard, every one), in the AH Ended line's own
-- words (MM.EndedLineTip); with none kept to count, "ended while you were
-- away", as for a character left with auctions running.
function MM.MoreWhy(why, k, realm, name)
  why = tonumber(why) or 0
  if why <= 0 or k > MM.WHY.MOST then return nil end
  local W, found, cause = MM.WHY, 0, nil
  for i = 1, #W.ORDER do
    local b = W.ORDER[i]
    if math.floor(why / b) % 2 == 1 then
      found = found + 1
      if found == k then cause = b break end
    end
  end
  if not cause then return nil end
  if cause == W.ARRIVED then return L["MEMORY_PLUS_ARRIVED"] end
  if cause == W.PARTS then return L["MEMORY_PLUS_PARTS"] end
  local myRealm, myName = Me()
  realm, name = realm or myRealm, name or myName
  local now = time()
  local snap = SnapshotFor(realm, name)
  if cause == W.UNLISTED then
    local listed = snap and type(snap.mails) == "table" and #snap.mails or 0
    return ns.Plural("MEMORY_PLUS_UNLISTED", listed)
  end
  if cause == W.ENDED then
    local watch = WatchFor(realm, name, false)
    local mine = realm == myRealm and name == myName
    -- (Counted as Status reads them; the icon's next landing, which the
    -- count may set, is left as Status left it.)
    local landNext = MM._landNext
    local n = watch and MM.Owned.Unheard(watch, snap and tonumber(snap.seenAt) or 0, now, mine, true) or 0
    MM._landNext = landNext
    if n > 0 then
      local note = mine and L["MEMORY_ENDED_HERE"]
        or L("MEMORY_ENDED_ON", MM.ClassName(realm, name, true, "tooltip"))
      return ns.Plural("MEMORY_ENDED_LINE", n), note
    end
  end
  return L["MEMORY_PLUS_AWAY"]
end

-- The status as a phrase, in the warning tone; nil when there is none.
-- At most two phrases, joined as they come: no list per character.
local function WarningText(st, now)
  local text
  if st.soon then
    text = ns.Plural("OVERVIEW_EXPIRE", st.soon, (ExpiryText(st.soonest, now)))
  end
  if st.unseenDays then
    -- Counted from the last visit where there was one ("mailbox last opened
    -- 24 days ago"), otherwise from the first mail known to be on its way
    -- ("mail waiting 24 days").
    local unseen = ns.Plural(st.seenAt and "OVERVIEW_UNSEEN" or "OVERVIEW_UNVISITED", st.unseenDays)
    text = text and (text .. "; " .. unseen) or unseen
  end
  return text
end

-- A character's count as every list says it. `n` is what is counted (the
-- tally's `count`: the snapshot's mail waiting and read mail kept, the
-- mail unlisted and the auctions noted since); `uncounted`, that
-- more came which nothing named (Status). Then it is "N+", or "new" where
-- nothing was counted: never a bare 0 beside mail known to be there.
-- CountText is the bare number (the minimap tooltip, the Mail tab's
-- plate); MailsText says "mails" with it (the character list).
-- s42 R02: `uncounted` "?" (the tally's `more` so, MM.Stale): the number
-- may be out of date, "N?".
function MM.CountText(n, uncounted)
  n = tonumber(n) or 0
  if not uncounted then return tostring(n) end
  if n <= 0 then return L["OVERVIEW_COUNT_NEW"] end
  return string.format(L[uncounted == "?" and "OVERVIEW_COUNT_STALE" or "OVERVIEW_COUNT_MORE"], n)
end

function MM.MailsText(n, uncounted)
  n = tonumber(n) or 0
  if not uncounted then return ns.Plural("COUNT_MAILS", n) end
  if n <= 0 then return L["OVERVIEW_MAILS_NEW"] end
  return ns.Plural("OVERVIEW_MAILS_MORE", n)
end

-- The last seven days by mail, for the options' General tab: `who` "me"
-- (the character being played) or "all" (every character with a record,
-- a hidden one left out as the lists of every box leave it out). Read from
-- History (2c: `m` gold taken, `c` C.O.D. paid, `p` a won auction's price,
-- `dp` and `ct` a sale's deposit and the auction house's cut, one entry a
-- mail collected), Sent (2d: `m` gold sent, one entry a mail sent) and the
-- deposits paid (2f: hour, copper pairs):
--   earned     copper taken from mail: sales + other
--     sales      from sold auctions' mail, the deposits returned in it
--       depBack    of which deposits returned (sales whose invoice was read)
--     other      from every other mail
--     cut        the auction house's cut of those sales, never in a mail
--     unopened   sales taken without their invoice: deposit and cut unknown
--   spent      copper out for mail and auctions: bought + cod + gold + depPaid
--     bought     won auctions' prices    cod      C.O.D. paid
--     gold       gold sent               depPaid  deposits paid on posts
--   collected  mails in History gold or items were taken from (`m`, `it`,
--              or `c`), not letters only read; sent  mails in Sent
--   chars      the characters counted under "all": this one and every other
--              with a record, the hidden left out (asked of either scope)
--   partial    the week reaches back past a counted character's first run of
--              the deposits' record: its deposits and cut start there
--   short      a counted character's History or Sent is at its cap (History
--              holds) and begins inside the week: the cap cut its first days
--   walked     the entries read, for a cost check
-- Each record is oldest first, so it is read from its newest end back to
-- the first entry older than the week and no further: one walk per
-- character and record, nothing pruned, written or built. The answer is
-- one table, filled again on each call; the caller says when to ask
-- (OptionsPanel's Week: on General's show, MM.recordWrites, the switch).
do
  local WEEK = { earned = 0, spent = 0, collected = 0, sent = 0, walked = 0,
    sales = 0, depBack = 0, other = 0, cut = 0, unopened = 0,
    bought = 0, cod = 0, gold = 0, depPaid = 0, chars = 0, partial = false, short = false }
  local HOUR = 3600
  local KEYS = { "mailHistory", "mailSent", "auctionDeposits" }
  local roots = {}

  -- A History or Sent list: whether any of it was in the week.
  local function WeekWalk(list, cutoff, sent)
    local w = WEEK
    local any = false
    for i = #list, 1, -1 do
      local e = list[i]
      w.walked = w.walked + 1
      local t = type(e) == "table" and tonumber(e.t) or nil
      if not t or t < cutoff then return any end
      any = true
      if sent then
        w.gold = w.gold + (tonumber(e.m) or 0)
        w.sent = w.sent + 1
      else
        local m, c = tonumber(e.m) or 0, tonumber(e.c) or 0
        w.cod = w.cod + c
        w.bought = w.bought + (tonumber(e.p) or 0)
        if e.k == "sold" then
          w.sales = w.sales + m
          -- An invoice read has `dp` or `ct`, `ct = 0` where it held
          -- neither; a sale with neither was never read.
          local dp, ct = tonumber(e.dp), tonumber(e.ct)
          if dp or ct then
            w.depBack, w.cut = w.depBack + (dp or 0), w.cut + (ct or 0)
          elseif m > 0 then
            w.unopened = w.unopened + 1
          end
        else
          w.other = w.other + m
        end
        -- Collected: a mail gold or items were taken from (a C.O.D. paid
        -- gave its items); a letter only read is in History, not here.
        if m > 0 or c > 0 or MM.Stacks(e) > 0 then
          w.collected = w.collected + 1
        end
      end
    end
    return any
  end

  -- A deposits record: hour, copper pairs, oldest first. The hour the week
  -- starts in is counted whole.
  local function DepositWalk(list, cutoffH)
    local w = WEEK
    for i = #list - 1, 1, -2 do
      w.walked = w.walked + 1
      local h = tonumber(list[i])
      if not h or h < cutoffH then return end
      w.depPaid = w.depPaid + (tonumber(list[i + 1]) or 0)
    end
  end

  local function ListOf(root, realm, name)
    local byRealm = root and root[realm]
    local list = type(byRealm) == "table" and byRealm[name] or nil
    return type(list) == "table" and list or nil
  end

  -- A record that holds something: an empty one (a deposits record begun,
  -- nothing paid) does not make its character one of "all".
  local function Holds(list)
    return type(list) == "table" and list[1] ~= nil
  end

  -- A History or Sent list at its cap (History holds) whose oldest entry
  -- is inside the week: the cap, not the days kept, has cut the week short.
  local function CutShort(list, cap, cutoff)
    if not (list and #list >= cap) then return false end
    local first = list[1]
    return (type(first) == "table" and tonumber(first.t) or 0) > cutoff
  end

  -- One character's three records, whether its week reaches back past
  -- the start of its deposits' record, and whether History's cap cut it.
  local function WeekCharacter(realm, name, cutoff)
    local hist, sent, deps = ListOf(roots[1], realm, name), ListOf(roots[2], realm, name), ListOf(roots[3], realm, name)
    local any = false
    if hist then any = WeekWalk(hist, cutoff, false) end
    if sent then any = WeekWalk(sent, cutoff, true) or any end
    local UI = ns.MailboxUI
    local cap = tonumber(UI and type(UI.GetHistoryCap) == "function" and UI.GetHistoryCap()) or 1000
    if CutShort(hist, cap, cutoff) or CutShort(sent, cap, cutoff) then WEEK.short = true end
    if deps then DepositWalk(deps, math.floor(cutoff / HOUR)) end
    -- The record's start: the character's own (written before 1.70's
    -- release) or the account's, whichever is earlier.
    local since = deps and tonumber(deps.s) or nil
    local began = roots[3] and tonumber(roots[3].s) or nil
    if began and (not since or began < since) then since = began end
    if any and (not since or since > cutoff) then WEEK.partial = true end
  end

  function MM.Week(who)
    local w = WEEK
    w.earned, w.spent, w.collected, w.sent, w.walked = 0, 0, 0, 0, 0
    w.sales, w.depBack, w.other, w.cut, w.unopened = 0, 0, 0, 0, 0
    w.bought, w.cod, w.gold, w.depPaid, w.chars, w.partial, w.short = 0, 0, 0, 0, 1, false, false
    local myRealm, myName = Me()
    if not (myRealm and myName) then return w end
    local get = ns.Store and ns.Store.Get
    for k = 1, 3 do
      local root = get and get(KEYS[k])
      roots[k] = type(root) == "table" and root or false
    end
    local cutoff, all = time() - 7 * DAY, who == "all"
    WeekCharacter(myRealm, myName, cutoff)
    -- The others: counted once each, whichever record names them first,
    -- and added up only under "all".
    for k = 1, 3 do
      local root = roots[k]
      if root then
        for realm, byRealm in pairs(root) do
          if type(byRealm) == "table" then
            for name, list in pairs(byRealm) do
              if Holds(list) and not (realm == myRealm and name == myName)
                  and not (k > 1 and Holds(ListOf(roots[1], realm, name)))
                  and not (k > 2 and Holds(ListOf(roots[2], realm, name)))
                  and not MM.IsHidden(realm, name) then
                w.chars = w.chars + 1
                if all then WeekCharacter(realm, name, cutoff) end
              end
            end
          end
        end
      end
    end
    for k = 1, 3 do roots[k] = false end
    w.earned = w.sales + w.other
    w.spent = w.bought + w.cod + w.gold + w.depPaid
    return w
  end
end

-- st (one of MM.Characters) -> whether it has mail to show: counted, or
-- known to have come uncounted. What decides whether a list names it.
function MM.HasMail(st)
  return (st.count or 0) > 0 or st.uncounted == true
end

-- A character's name as the lists show it: the realm only when it is not
-- `myRealm`, the one being played.
-- On Forever a full name says whose box it is on its own: no ruleset after
-- it, and the character being played as the player has chosen to see it
-- (Helpers.ShownName).
local function CharacterLabel(realm, name, myRealm)
  if ns.Helpers.TwoPartNames() then return ns.Helpers.ShownName(name) end
  if realm ~= myRealm then return name .. " - " .. realm end
  return name
end

-- The characters the player has hidden: `hiddenChars`, realm -> name -> true,
-- keyed exactly as mailMemory is, and kept at the saved-variable root because
-- it is something the player made, not a setting. Hidden is about what is
-- OFFERED, never about what is recorded: a hidden character's box is still
-- captured, watched and kept. It is only left out of the lists of other
-- characters -- the character list, the search of every box, the minimap
-- tooltip's warnings and the login line -- so showing it again brings back
-- everything, as if it had never gone. The character being played is never
-- hidden from itself.
local function HiddenSet(create)
  if create then return ns.Store.EnsurePath("hiddenChars") end
  local set = ns.Store and ns.Store.Get and ns.Store.Get("hiddenChars")
  return type(set) == "table" and set or nil
end

local function InHiddenSet(set, realm, name)
  local byRealm = set and set[realm]
  return type(byRealm) == "table" and byRealm[name] and true or false
end

function MM.IsHidden(realm, name)
  return InHiddenSet(HiddenSet(false), realm, name)
end

-- Characters by name, then realm: how the hidden ones are listed.
local function ByName(a, b)
  if a.name ~= b.name then return a.name < b.name end
  return a.realm < b.realm
end

-- The last list MM.Characters built, and what it was built from.
local charactersMemo = {}

-- Every character Postbox knows a mailbox for: this one first, then those
-- with something to say, then by name. Each carries `hidden`, read from the
-- set once here, so every list built from this one filters for nothing.
--
-- One list serves every caller until something it reads is written
-- (charactersGen, section 1), the saved roots themselves are replaced, or
-- the minute turns: its counts and warnings are read against the clock, and
-- a minute is as stale as they get. Callers read it and never change it.
function MM.Characters()
  local now = time()
  local myRealm, myName = Me()
  local get = ns.Store and ns.Store.Get
  local memory = get and get("mailMemory")
  local watches = get and get("mailWatch")
  local hiddenRoot = get and get("hiddenChars")
  local minute = math.floor(now / 60)
  -- At an open mailbox the character being played is this visit's look, as
  -- the tally reads it (MM.Tally): its count, its warnings and the expiry
  -- marker say what is listed now, not what the last visit left. The
  -- capture moves charactersGen when what it counts or warns of changes
  -- (CaptureNow); a look a missed close left behind is not read here.
  local state = MailboxState()
  local look = (state and state.mailboxOpen) and live or nil
  local memo = charactersMemo
  if memo.list and memo.gen == charactersGen and memo.minute == minute and memo.memory == memory
    and memo.watches == watches and memo.hiddenRoot == hiddenRoot
    and memo.realm == myRealm and memo.name == myName and memo.look == look then
    return memo.list
  end
  local seen, list = {}, {}
  -- The soonest sale to land, as this reading finds them (MM.OnItsWay).
  MM._landNext = false
  local function Add(realm, name)
    local key = realm .. "\001" .. name
    if seen[key] then return end
    seen[key] = true
    list[#list + 1] = Status(realm, name, now)
  end
  -- The character being played is always a choice, recorded or not: a
  -- character that has never opened a mailbox is exactly the one that
  -- comes here for its alts', and needs a way back to its own. At an open
  -- mailbox, its look (above).
  if myRealm and myName then
    seen[myRealm .. "\001" .. myName] = true
    list[1] = Status(myRealm, myName, now, look)
  end
  for _, rootName in ipairs({ "mailMemory", "mailWatch" }) do
    local root = ns.Store and ns.Store.Get and ns.Store.Get(rootName)
    if type(root) == "table" then
      for realm, byRealm in pairs(root) do
        if type(byRealm) == "table" then
          for name in pairs(byRealm) do Add(realm, name) end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    local aMe = (a.realm == myRealm and a.name == myName)
    local bMe = (b.realm == myRealm and b.name == myName)
    if aMe ~= bMe then return aMe end
    if a.warn ~= b.warn then return a.warn end
    if a.name ~= b.name then return a.name < b.name end
    return a.realm < b.realm
  end)
  local hidden = HiddenSet(false)
  for i = 1, #list do
    local st = list[i]
    st.me = (st.realm == myRealm and st.name == myName)
    st.hidden = (not st.me) and InHiddenSet(hidden, st.realm, st.name)
    st.label = CharacterLabel(st.realm, st.name, myRealm)
    st.text = WarningText(st, now)
    if st.gone then st.goneText = ns.Plural("OVERVIEW_EXPIRE", st.gone, (ExpiryText(st.goneSoonest, now))) end
  end
  memo.list, memo.gen, memo.minute = list, charactersGen, minute
  memo.memory, memo.watches, memo.hiddenRoot = memory, watches, hiddenRoot
  memo.realm, memo.name, memo.look = myRealm, myName, look
  return list
end

-- s33 mmcount. The next sale to land, for a count that must rise when it
-- does: ONE one-shot timer, armed only by a caller showing the count (the
-- minimap icon while it is up), for a second past the soonest landing the
-- last reading found; when it fires, the list is read again
-- (CharactersChanged) and the caller may arm it for the next. Never more
-- than one, never repeating; none while no sale is on its way.
do
  local armed = false
  local function Landed()
    armed = false
    CharactersChanged()
  end
  function MM.ArmLanding()
    if armed then return true end
    local at = MM._landNext
    if not at then return false end
    armed = true
    C_Timer.After(math.max(1, at - time() + 1), Landed)
    return true
  end
  function MM.LandingArmed() return armed end
end

-- Whether `st` (one of MM.Characters) is warned of under `mode`, Warn
-- about's choice (MailboxUI.GetMemoryWarn): the one rule both warnings read
-- (see Counts, above). A hidden character says nothing: the player hid it,
-- most often an alt that was deleted or moved, and a warning about it could
-- only nag. The character being played counts like any other.
function MM.Warns(st, mode)
  if mode == "off" or st.hidden then return false end
  if mode == "deleted" then return st.gone ~= nil end
  return st.warn and true or false
end

-- The characters with something to say, for the login line, by MM.Warns.
-- Empty when memory is off. Under "deleted" a character's words are
-- `goneText`, otherwise `text`.
function MM.Warnings(mode)
  local out = {}
  if not MemoryEnabled() or mode == "off" then return out end
  local all = MM.Characters()
  for i = 1, #all do
    local st = all[i]
    if MM.Warns(st, mode) then out[#out + 1] = st end
  end
  return out
end

-- The options' summary (OptionsPanel, the General tab's "Mail in your
-- mailboxes"): each character's box as it was last seen, added up. Only
-- what MM.Characters already reads, and one more walk of each box with mail
-- for what it does not keep: the gold waiting, and the soonest mail with its
-- fate. Read by the panel only while its General tab is shown, and made
-- again only when the list it is made from is (a write, the minute turning:
-- MM.Characters' own rule) or Mail Memory is switched; otherwise the same
-- tables come back untouched, and `gen` says when they changed. The row
-- tables are kept and refilled, never let go.
--
--   enabled   Mail Memory on
--   recorded  some character's box has been seen
--   n         the characters with mail waiting, the hidden left out: every
--             one of them is in the totals
--   listed    the rows filled, at most DASH_CAP of them: the mail short of
--             time first, the soonest of it first (so an alt not seen for
--             months whose mail is about to go back or be deleted is always
--             a line), then the most recently seen. Picked as the walk goes,
--             into a list never longer than the cap: hundreds of characters
--             are never sorted.
--   mails, gold, soonest, fate, amber   the totals over all n, and the
--             soonest mail of all (its expiry time, "back" / "gone" / nil,
--             short of time)
-- Each row: realm, name, mails, gold (copper), seenAt and the same three
-- for its own soonest mail.
local DASH_CAP = 20
local dash = { gen = 0, rows = {}, n = 0, listed = 0, from = false, enabled = false, recorded = false,
  mails = 0, gold = 0, soonest = nil, fate = nil, amber = false,
  -- The character being weighed, before it is known whether it is listed.
  cand = { realm = "", name = "", mails = 0, gold = 0, seenAt = 0, soonest = nil, fate = nil, amber = false } }

-- Whether `a` lists before `b`.
local function DashOrder(a, b)
  if a.amber ~= b.amber then return a.amber end
  if a.amber and a.soonest ~= b.soonest then return (a.soonest or 0) < (b.soonest or 0) end
  if a.seenAt ~= b.seenAt then return a.seenAt > b.seenAt end
  if a.name ~= b.name then return a.name < b.name end
  return a.realm < b.realm
end

-- `cand` into the list of `k` rows kept in order, when it lists before the
-- last of them or the list is short of the cap; answers the new length.
-- The row table it takes is a spare one, or the one it pushes out.
local function DashKeep(rows, k, cand)
  if k >= DASH_CAP and not DashOrder(cand, rows[k]) then return k end
  if k < DASH_CAP then k = k + 1 end
  local row = rows[k]
  if not row then
    row = { realm = "", name = "", mails = 0, gold = 0, seenAt = 0, soonest = nil, fate = nil, amber = false }
  end
  row.realm, row.name, row.mails, row.gold, row.seenAt = cand.realm, cand.name, cand.mails, cand.gold, cand.seenAt
  row.soonest, row.fate, row.amber = cand.soonest, cand.fate, cand.amber
  local i = k
  while i > 1 and DashOrder(row, rows[i - 1]) do
    rows[i] = rows[i - 1]
    i = i - 1
  end
  rows[i] = row
  return k
end

function MM.Dashboard()
  local enabled = MemoryEnabled() and true or false
  local all = MM.Characters()
  if dash.from == all and dash.enabled == enabled then return dash end
  dash.from, dash.enabled, dash.gen = all, enabled, dash.gen + 1
  local now = time()
  local CT = ns.CollectTab
  local shortDays = CT and CT.RowRules and CT.RowRules.ShortDays
  local rows, cand, n, k = dash.rows, dash.cand, 0, 0
  dash.recorded, dash.mails, dash.gold = false, 0, 0
  dash.soonest, dash.fate, dash.amber = nil, nil, false
  for i = 1, #all do
    local st = all[i]
    if st.seenAt then dash.recorded = true end
    -- What the box held: its mail waiting; the read mail kept in it (the
    -- tally's `finished`, counted as the icon counts it, holding nothing to
    -- add); and the mail the server held past what the visit listed (the
    -- tally's `unlisted`), which has no gold or date to add.
    local held = st.waiting + (st.finished or 0) + (st.unlisted or 0)
    if not st.hidden and held > 0 then
      local mails = (SnapshotFor(st.realm, st.name) or {}).mails or {}
      local gold, soonest, fate, amber = 0, nil, nil, false
      for j = 1, #mails do
        local mail = mails[j]
        if Holds(mail, now) then
          gold = gold + (tonumber(mail.money) or 0)
          local at = tonumber(mail.expires) or 0
          local cod = (tonumber(mail.cod) or 0) > 0
          local short = shortDays and shortDays(cod) * DAY or (cod and DAY or SOON)
          local isShort = at > now and at - now < short
          -- The short mail first, then the soonest: the row's amber is the
          -- list's own, and a mail that is not short never outranks one that is.
          if at > 0 and ((isShort and not amber) or (isShort == amber and (not soonest or at < soonest))) then
            soonest, amber = at, isShort
            fate = nil
            if mail.back ~= nil and ((mail.money or 0) > 0 or (mail.items or 0) > 0) then
              fate = mail.back and "back" or "gone"
            end
          end
        end
      end
      n = n + 1
      cand.realm, cand.name, cand.mails, cand.gold, cand.seenAt = st.realm, st.name, held, gold, st.seenAt or 0
      cand.soonest, cand.fate, cand.amber = soonest, fate, amber
      k = DashKeep(rows, k, cand)
      dash.mails, dash.gold = dash.mails + held, dash.gold + gold
      if soonest and ((amber and not dash.amber) or (amber == dash.amber and (not dash.soonest or soonest < dash.soonest))) then
        dash.soonest, dash.fate, dash.amber = soonest, fate, amber
      end
    end
  end
  -- Rows past `listed` are spares, kept for the next walk.
  dash.n, dash.listed = n, k
  return dash
end

-- realm, name -> that character's box in Mail Memory: its window away from a
-- mailbox, the Mail tab's own view of it at one; nil for this character's
-- own (at a mailbox, the character list, as the minimap's way in has it).
function MM.OpenCharacter(realm, name)
  if not MemoryEnabled() then
    ns.Print(L["MEMORY_OFF"])
    return
  end
  local myRealm, myName = Me()
  local mine = not realm or (realm == myRealm and name == myName)
  local state = MailboxState()
  if state and state.mailboxOpen then
    local UI, CT = ns.MailboxUI, ns.CollectTab
    if not mine and CT and type(CT.ShowCharacter) == "function" then
      CT.ShowCharacter(realm, name)
    elseif UI and type(UI.ShowCharacterPicker) == "function" then
      UI.ShowCharacterPicker()
    end
    return
  end
  local frame = MM._frame
  if not (frame and frame:IsShown()) then
    MM.Toggle()
    frame = MM._frame
  end
  if not (frame and frame:IsShown()) then return end
  -- A box was asked for: from History, the box (3g).
  MM.Hist.Leave(frame)
  frame.viewing = (not mine) and { realm = realm, name = name } or nil
  frame.searchAll = false
  if frame.SearchAllButton then frame.SearchAllButton.Paint() end
  if frame.SearchBox then frame.SearchBox:SetText("") end
  if frame.Scroll then frame.Scroll:SetVerticalScroll(0) end
  MM.Refresh()
  frame:Raise()
end

-- Hiding a character is about the lists of other characters alone: who is
-- offered as a recipient is the Send tab's and Manage Recipients' own
-- (Recipients.SetHidden), and hiding or showing a character here never
-- changes it, as hiding a recipient never changes this list. Two kinds of
-- hiding, each undone where it was done.
--
-- Builds of 1.70 before this kept a second mark in `hiddenChars`,
-- RECIPIENT_HID ("recipient"), where hiding the character had hidden its
-- recipient too (plain true where it had not: the recipient was hidden by
-- hand already, or a favorite). MM.SettleRecipientMarks undoes that once,
-- at load (Postbox.lua, 4b). Both marks are truthy, which is all any other
-- reader asks.
local RECIPIENT_HID = "recipient"

-- realm, name -> the character's recipient key and its address with realm
-- (Recipients.CharacterKey: on Forever the full name alone), or nil before
-- the client knows the realm.
local function RecipientOf(realm, name)
  local R = ns.Recipients
  if type(R) ~= "table" or type(R.CharacterKey) ~= "function" then return nil end
  local key = R.CharacterKey(name, realm)
  if type(key) ~= "string" or key == "" then return nil end
  local H = ns.Helpers
  local twoPart = H and type(H.TwoPartNames) == "function" and H.TwoPartNames()
  return key, twoPart and name or (name .. "-" .. realm)
end

-- Once, at load: each recipient a hidden character's RECIPIENT_HID mark
-- says was hidden with it is offered again (shown only if it is still
-- hidden), and the mark becomes plain true. A recipient hidden by hand
-- (marked true) stays as it is. -> true when every mark was settled, false
-- where a recipient could not be named yet (no Recipients, no realm), so
-- the caller tries again at the next load.
function MM.SettleRecipientMarks()
  local set = HiddenSet(false)
  if not set then return true end
  local R = ns.Recipients
  local readable = type(R) == "table" and type(R.SetHidden) == "function" and type(R.IsHidden) == "function"
  local done = true
  for realm, byRealm in pairs(set) do
    if type(realm) == "string" and type(byRealm) == "table" then
      for name, mark in pairs(byRealm) do
        if mark == RECIPIENT_HID and type(name) == "string" then
          local key, address
          if readable then key, address = RecipientOf(realm, name) end
          if key then
            if R.IsHidden(key) then R.SetHidden(address, false) end
            byRealm[name] = true
          else
            done = false
          end
        end
      end
    end
  end
  return done
end

-- realm, name, hidden -> the character hidden from the lists of other
-- characters, or shown in them again; as a recipient it stays as it was
-- (above). The caller repaints (MM.HiddenChanged); the character list does
-- that once, when it closes.
function MM.SetHidden(realm, name, hidden)
  if type(realm) ~= "string" or type(name) ~= "string" then return end
  if hidden then
    local set = HiddenSet(true)
    if type(set[realm]) ~= "table" then set[realm] = {} end
    set[realm][name] = true
    CharactersChanged()
    return
  end
  local set = HiddenSet(false)
  local byRealm = set and set[realm]
  if type(byRealm) ~= "table" then return end
  byRealm[name] = nil
  if next(byRealm) == nil then set[realm] = nil end
  CharactersChanged()
end

-- Every hidden character, by name, as { realm, name }: the options panel's
-- list, which is the way back that is always there -- even once nobody is
-- left for the character list to offer.
function MM.HiddenCharacters()
  local out = {}
  local set = HiddenSet(false)
  if not set then return out end
  for realm, byRealm in pairs(set) do
    if type(realm) == "string" and type(byRealm) == "table" then
      for name, on in pairs(byRealm) do
        if on and type(name) == "string" then out[#out + 1] = { realm = realm, name = name } end
      end
    end
  end
  table.sort(out, ByName)
  return out
end

-- Everything that lists other characters, repainted after a hide or a show:
-- the memory window, the Mail tab (its character button, its search of every
-- box) and the options panel's list. The minimap tooltip and the login line
-- read the set whenever they are built.
function MM.HiddenChanged()
  if MM.Refresh then MM.Refresh() end
  local UI = ns.MailboxUI
  if UI and type(UI.RefreshMemoryState) == "function" then UI.RefreshMemoryState() end
  local Panel = ns.OptionsPanel
  if Panel and type(Panel.RefreshControls) == "function" then Panel.RefreshControls() end
end

-- Every hidden character shown again. `quiet`: the caller repaints
-- (MM.HiddenChanged), as the options' list does once it closes.
function MM.ShowAllHidden(quiet)
  local set = HiddenSet(false)
  if set then
    for realm in pairs(set) do set[realm] = nil end
  end
  CharactersChanged()
  if not quiet then MM.HiddenChanged() end
end

-- Postbox just sent mail to `toName`. If that is one of the player's own
-- characters, mail is now waiting in its box -- and nothing else would know,
-- if that character is not played for a month. `recorded`: the Sent entry
-- the send wrote (2d), or nil where none was (History off). A mail with a
-- record is counted where that character's box is listed (MM.SentSince),
-- so it is noted as an arrival only; one without is noted uncounted ("new",
-- "N+": nothing names it to that character's count). On Forever mail stays
-- on its ruleset, so only the characters on this one are looked at.
function MM.NoteSentTo(toName, recorded)
  if not MemoryEnabled() or type(toName) ~= "string" or toName == "" then return end
  local myRealm, myName = Me()
  if type(recorded) == "table" and MM.SentTarget then
    local realm, name = MM.SentTarget(recorded, myRealm, myName)
    if realm then
      NoteArrival(realm, name, nil, false)
      -- The count it shows under is read where the list is built.
      CharactersChanged()
      return
    end
  end
  local R = ns.Recipients
  if not (R and type(R.Key) == "function") then return end
  local key = R.Key(toName)
  local alts = ns.Store and ns.Store.Get and ns.Store.Get("alts")
  if not key or type(alts) ~= "table" then return end
  local two = ns.Helpers.TwoPartNames()
  for realm, names in pairs(alts) do
    if type(names) == "table" and not (two and realm ~= myRealm) then
      for i = 1, #names do
        local name = names[i]
        if not (realm == myRealm and name == myName)
           and (R.CharacterKey and R.CharacterKey(name, realm) or R.Key(name .. "-" .. realm)) == key then
          -- One mail, but nothing names it to that character's count.
          NoteArrival(realm, name, nil, true)
          return
        end
      end
    end
  end
end

-------------------------------------------------------------
-- 2c. What an entry carried: its stacks
--
-- A History, Sent or Returned entry keeps what it carried in itself, from
-- [1] on, each stack its link and then its count:
--   { t = ..., s = ..., sub = ..., "|cff...|Hitem:...|h[Mycobloom]|h|r", 200, <link>, 5 }
-- Before 2.1 the stacks were a list of tables, `it` = { { l = link, n =
-- count }, ... }: three tables an entry where one does. Every entry is made
-- lean once (MM.LeanRecords, at load: Postbox.lua, 4b) and each new one as
-- it is kept; one an older Postbox writes, after a player goes back to it,
-- keeps `it` until the next load makes it lean. So no reader knows which
-- shape an entry has: each asks here. A count the entry never held is kept
-- as false and read back as nil, and so is a missing link, as `it` had them.
-- Nothing here makes a table.
-------------------------------------------------------------

do
  local floor = math.floor

  -- entry -> how many stacks it holds.
  function MM.Stacks(e)
    local it = e.it
    if it ~= nil then return type(it) == "table" and #it or 0 end
    return floor(#e / 2)
  end
end

-- entry, k -> the k-th stack's link and count (each nil where the entry has
-- none).
function MM.Stack(e, k)
  local it = e.it
  if it ~= nil then
    local s = type(it) == "table" and it[k] or nil
    if type(s) ~= "table" then return nil, nil end
    return s.l, s.n
  end
  local l, n = e[2 * k - 1], e[2 * k]
  if l == false then l = nil end
  if n == false then n = nil end
  return l, n
end

-- entry, link, count[, merge] -> one more stack on the entry, after the
-- others; `merge`: onto the stack of that link where it has one, its count
-- added (a nil count counted as 1).
function MM.AddStack(e, link, count, merge)
  local it = e.it
  if type(it) == "table" then
    if merge then
      for i = 1, #it do
        if it[i].l == link then
          it[i].n = (it[i].n or 1) + count
          return
        end
      end
    end
    it[#it + 1] = { l = link, n = count }
    return
  end
  local n = #e
  if merge then
    for k = 1, n - 1, 2 do
      if e[k] == link then
        e[k + 1] = (e[k + 1] or 1) + count
        return
      end
    end
  end
  if link == nil then link = false end
  if count == nil then count = false end
  e[n + 1], e[n + 2] = link, count
end

-- entry -> its `it` list into the entry itself, and `it` let go; true when
-- it was made lean. Only a plain list of { l = link, n = count } (a string
-- or nothing, a number or nothing) is: anything else is left as it is and
-- read as before. The stacks are written before `it` goes, so an entry
-- caught between the two still reads by its `it`, and is written over the
-- next time.
function MM.LeanEntry(e)
  local it = e.it
  if type(it) ~= "table" then return false end
  local n, keys = #it, 0
  for _ in pairs(it) do keys = keys + 1 end
  if keys ~= n then return false end
  for i = 1, n do
    local s = it[i]
    if type(s) ~= "table" then return false end
    local l, c = s.l, s.n
    if (l ~= nil and type(l) ~= "string") or (c ~= nil and type(c) ~= "number") then return false end
    for key in pairs(s) do
      if key ~= "l" and key ~= "n" then return false end
    end
  end
  for i = 1, n do
    local s = it[i]
    local l, c = s.l, s.n
    if l == nil then l = false end
    if c == nil then c = false end
    e[2 * i - 1], e[2 * i] = l, c
  end
  for i = #e, 2 * n + 1, -1 do e[i] = nil end
  e.it = nil
  return true
end

do
  local ROOTS = { "mailHistory", "mailSent", "mailReturned" }

  -- Every character's History, Sent and Returned entries made lean
  -- (MM.LeanEntry), in place; at load, before anything has read them
  -- (Postbox.lua, 4b). -> how many were made lean, and how many were left
  -- as they were (not a plain list). An entry already lean is passed over.
  function MM.LeanRecords()
    local made, left = 0, 0
    local get = ns.Store and ns.Store.Get
    for r = 1, #ROOTS do
      local root = get and get(ROOTS[r])
      if type(root) == "table" then
        for _, byRealm in pairs(root) do
          if type(byRealm) == "table" then
            for _, list in pairs(byRealm) do
              if type(list) == "table" then
                for i = 1, #list do
                  local e = list[i]
                  if type(e) == "table" and e.it ~= nil then
                    if MM.LeanEntry(e) then made = made + 1 else left = left + 1 end
                  end
                end
              end
            end
          end
        end
      end
    end
    if made > 0 then
      MM.recordWrites = MM.recordWrites + 1
      MM.sentGen = MM.sentGen + 1
    end
    return made, left
  end
end

-------------------------------------------------------------
-- 2c. What came out of the box
--
-- A short record of what Postbox collected on each character: as many days
-- of it as the player chose, at most as many entries as History holds
-- (PruneHistory), one entry per mail
-- however many takes that mail needed -- the caller holding one record per
-- mail is what makes it one. Written by Core/MailService.lua as each take is
-- CONFIRMED -- never when the command is sent, since the server may refuse
-- it -- and read by the Mail tab's History view. Pruned on every write, so
-- it never holds more than the days it shows.
-------------------------------------------------------------

-- Kept as long as the player chose (Options, General: 7 days by default, up
-- to a year, or "Never", which records nothing and prunes everything away), and
-- never much more than the entries History holds (Options, General: 1000 by
-- default, 2500 or 5000; MailboxUI.GetHistoryCap) however busy the box: the
-- record is saved per character, and a month of a busy auction goblin's mail
-- must not become megabytes of saved variables. A record may run a twentieth
-- over its cap and is then cut back to the cap in one pass,
-- so a mail recorded at the cap moves no list; History's view lists at most
-- the cap's newest (HistoryView, HV.BuildHistoryList).
local function HistoryCap()
  local UI = ns.MailboxUI
  return tonumber(UI and type(UI.GetHistoryCap) == "function" and UI.GetHistoryCap()) or 1000
end
-- The longest letter text a History entry keeps, in BYTES. The game caps a
-- mail's body at 500 characters, which is up to 1500 bytes of Chinese or
-- 1000 of Cyrillic; this keeps all of any of them.
local HISTORY_BODY_MAX = 1600

-- text, bytes -> the text cut to at most that many bytes, never inside a
-- character: the cut steps back past UTF-8 continuation bytes.
local function CutUtf8(text, bytes)
  if #text <= bytes then return text end
  local cut = bytes
  while cut > 0 do
    local b = text:byte(cut + 1)
    if not b or b < 0x80 or b >= 0xC0 then break end
    cut = cut - 1
  end
  return text:sub(1, cut)
end

local function HistoryKeep()
  local UI = ns.MailboxUI
  local days = UI and type(UI.GetHistoryDays) == "function" and UI.GetHistoryDays() or 7
  return (tonumber(days) or 7) * DAY
end

local function HistoryList(create)
  local realm, name = Me()
  if not (realm and name) then return nil end
  local root
  if create then
    root = ns.Store.EnsurePath("mailHistory")
  else
    root = ns.Store and ns.Store.Get and ns.Store.Get("mailHistory")
  end
  if type(root) ~= "table" then return nil end
  local byRealm = root[realm]
  if type(byRealm) ~= "table" then
    if not create then return nil end
    byRealm = {}
    root[realm] = byRealm
  end
  local list = byRealm[name]
  if type(list) ~= "table" and create then
    list = {}
    byRealm[name] = list
    -- A record made: the list of every character's (MM.HistoryCharacters)
    -- has one more.
    MM.HistoryChanged()
  end
  return list
end

-- Every write to a History or Sent record -- an entry made, an entry
-- added to, entries dropped, a record made or let go -- moves this count,
-- so a list built from the records (CollectTab's History) knows exactly
-- when what it built from has changed.
MM.recordWrites = 0
-- The same for the Sent records alone: an entry written, entries dropped, a
-- record made or let go. What is built from them for the player's own
-- characters' boxes (2d, MM.SentSince) is built again when it moves; a
-- collect, which writes History, leaves it be.
MM.sentGen = 0

-- What runs past the cap before it is cut back: a twentieth of it (50 at
-- 1000, 250 at 5000), so the pass that moves the list comes once in that
-- many mails and each mail's share of it stays the same at any cap.
-- `list`, `now` -> the entries older than the days kept dropped and, once
-- the record runs past cap + slack, its oldest down to the cap. `sent`:
-- the list is a Sent or Returned record (2d), which MM.sentGen follows;
-- `realm`, `name`: the character whose record it is, for a Sent or
-- Returned record, so what it sent another of the player's characters that
-- is still in that box is held for its count, not dropped (MM.SentHold).
local function PruneHistory(list, now, sent, realm, name)
  local keep = HistoryKeep()
  local cutoff = now - keep
  local n = #list
  local drop = 0
  -- "Never": History is off, and nothing it held stays.
  if keep <= 0 then drop = n end
  while list[drop + 1] and (tonumber(list[drop + 1].t) or 0) < cutoff do
    drop = drop + 1
  end
  local cap = HistoryCap()
  if n - drop > cap + math.floor(cap / 20) then drop = n - cap end
  if drop > 0 then
    MM.recordWrites = MM.recordWrites + 1
    -- And the mail sent to the player's own characters, read from the
    -- records (2d, MM.SentSince), is read again: a Sent or Returned
    -- record's, never History's, which none of that reads.
    if sent and realm and keep > 0 and MM.SentHold then MM.SentHold(list, drop, realm, name, now) end
    for i = 1, n - drop do list[i] = list[i + drop] end
    for i = n, n - drop + 1, -1 do list[i] = nil end
    -- (Moved once the list has: what SentHold read is built again.)
    if sent then MM.sentGen = MM.sentGen + 1 end
  end
end

-- Every character's History, pruned to the days the player chose. A list is
-- otherwise pruned only when its own character reads or writes it, so an alt
-- not played for months kept all it had -- and a lower "Keep History" never
-- reached it. Once per login, and the moment "Never" is chosen (below);
-- each list is in date order, so this touches only what goes. A list left
-- empty is dropped, so "Never" leaves no character's record behind, and a
-- record already empty costs one lookup and allocates nothing.
-- What was sent (2d) is kept and pruned by the same rule, in its own root,
-- and so is what was returned to the player's own characters (2d,
-- MM.ReturnRecord), in its own.
local function PruneAllHistory()
  for pass = 1, 3 do
    local key = (pass == 1) and "mailHistory" or (pass == 2) and "mailSent" or "mailReturned"
    local root = ns.Store and ns.Store.Get and ns.Store.Get(key)
    if type(root) == "table" then
      local now = time()
      for realm, byRealm in pairs(root) do
        if type(byRealm) == "table" then
          for name, list in pairs(byRealm) do
            if type(list) == "table" then
              PruneHistory(list, now, pass ~= 1, realm, name)
              if #list == 0 then
                byRealm[name] = nil
                if pass == 1 then MM.HistoryChanged() else MM.SentChanged() end
              end
            end
          end
          if next(byRealm) == nil then root[realm] = nil end
        end
      end
    end
  end
  -- And what is held of them for the player's own characters' boxes (2d,
  -- MM.SentHold): only while it can still be there.
  if MM.SentHeldPrune then MM.SentHeldPrune() end
  -- And the deposits paid (2f), kept and emptied with History.
  if MM.PruneDeposits then MM.PruneDeposits() end
end

-- Frozen: Core/MailboxUI.lua calls this when History is set to "Never", so
-- the saved record is emptied then, not at the next login. Safe at any
-- time: it reads only the saved record and the stored choice.
MM.PruneAllHistory = PruneAllHistory

-- This character's record, oldest first, pruned to the week; empty when
-- there is none.
function MM.History()
  local list = HistoryList(false)
  if not list then return {} end
  PruneHistory(list, time())
  return list
end

-- realm, name, sender, subject, after -> the one History entry of that
-- character (nil: this one's realm, name) for a mail from `sender` titled
-- `subject`, taken from at `after` or later (no earlier than the mail
-- could have arrived), or nil where none or more than one is. What a
-- mail's tooltip says of what Postbox took from it (CollectTab's
-- RV.TookFacts). Read from the newest back, stopping at the first entry
-- older than `after` or than the days History keeps; nothing is pruned,
-- made or written.
function MM.HistoryFind(realm, name, sender, subject, after)
  if type(sender) ~= "string" or sender == "" or type(subject) ~= "string" then return nil end
  local keep = HistoryKeep()
  if keep <= 0 then return nil end
  local myRealm, myName = Me()
  realm, name = realm or myRealm, name or myName
  local root = ns.Store and ns.Store.Get and ns.Store.Get("mailHistory")
  local byRealm = type(root) == "table" and realm and root[realm] or nil
  local list = type(byRealm) == "table" and byRealm[name] or nil
  if type(list) ~= "table" then return nil end
  local since = time() - keep
  if (tonumber(after) or 0) > since then since = after end
  local found
  for i = #list, 1, -1 do
    local entry = list[i]
    if type(entry) == "table" then
      if (tonumber(entry.t) or 0) < since then break end
      if entry.s == sender and entry.sub == subject then
        if found then return nil end
        found = entry
      end
    end
  end
  return found
end

-- Every character's History, for the Mail tab's search of all of them
-- (HistoryView's HV.BuildHistoryList): this character first, then the others
-- by name, a hidden character left out as the search of every box leaves it
-- out. Each item is also the heading its matches list under -- `header`,
-- `realm`, `name` and `label` are what MM.FillRow draws for one -- so a
-- keystroke builds nothing. One list until the record's root is replaced, a
-- character's record is made or dropped (MM.HistoryChanged), the hidden set
-- changes (charactersGen) or another character is played.
-- What was sent (2d) is listed by the same rule from its own root: one memo
-- per root, each with its own generation.
do
  local memos = { mailHistory = {}, mailSent = {} }
  local gens = { mailHistory = 0, mailSent = 0 }

  function MM.HistoryChanged()
    gens.mailHistory = gens.mailHistory + 1
    MM.recordWrites = MM.recordWrites + 1
  end
  function MM.SentChanged()
    gens.mailSent = gens.mailSent + 1
    MM.recordWrites = MM.recordWrites + 1
    -- A record made or let go ("Never" empties them all): the counts of the
    -- mail sent to the player's own characters move with it.
    MM.sentGen = MM.sentGen + 1
    CharactersChanged()
  end

  local function MeFirst(a, b)
    if a.me ~= b.me then return a.me end
    if a.name ~= b.name then return a.name < b.name end
    return a.realm < b.realm
  end

  local function Characters(key)
    local memo, historyGen = memos[key], gens[key]
    local root = ns.Store and ns.Store.Get and ns.Store.Get(key)
    local myRealm, myName = Me()
    if memo.list and memo.root == root and memo.gen == historyGen and memo.chars == charactersGen
      and memo.realm == myRealm and memo.name == myName then
      return memo.list
    end
    local list = {}
    if myRealm and myName then list[1] = { header = true, me = true, realm = myRealm, name = myName } end
    if type(root) == "table" then
      local hidden = HiddenSet(false)
      for realm, byRealm in pairs(root) do
        if type(byRealm) == "table" then
          for name, entries in pairs(byRealm) do
            if type(entries) == "table" and not (realm == myRealm and name == myName)
              and not InHiddenSet(hidden, realm, name) then
              list[#list + 1] = { header = true, me = false, realm = realm, name = name }
            end
          end
        end
      end
    end
    table.sort(list, MeFirst)
    for i = 1, #list do list[i].label = MM.ClassName(list[i].realm, list[i].name) end
    memo.list, memo.root, memo.gen, memo.chars = list, root, historyGen, charactersGen
    memo.realm, memo.name = myRealm, myName
    return list
  end

  function MM.HistoryCharacters() return Characters("mailHistory") end
  function MM.SentCharacters() return Characters("mailSent") end

  -- An item of that list -> its character's record, oldest first, pruned to
  -- the days kept as this character's is on every read; nil when it has
  -- none.
  local function RecordOf(key, item)
    local root = ns.Store and ns.Store.Get and ns.Store.Get(key)
    local byRealm = type(root) == "table" and root[item.realm] or nil
    local list = type(byRealm) == "table" and byRealm[item.name] or nil
    if type(list) ~= "table" then return nil end
    PruneHistory(list, time(), key ~= "mailHistory", item.realm, item.name)
    return list
  end

  function MM.HistoryOf(item)
    if item.me then return MM.History() end
    return RecordOf("mailHistory", item)
  end
  function MM.SentOf(item)
    if item.me then return MM.Sent() end
    return RecordOf("mailSent", item)
  end

  -- The Sent half as History lists it (HistoryView, HV.Record and the search
  -- of every character): a character's Sent record with the mail it
  -- returned to another of the player's characters among it, in time order
  -- (MM.ReturnRecord; each such entry carries r = true, set again here for
  -- one kept before it did). Without returns, the Sent record itself, as
  -- before. A merged list is made once per write and kept, one per
  -- character, until either record moves (MM.sentGen, which a collect
  -- leaves be, or another list); a refresh makes nothing. Read only:
  -- neither record is written but by its pruning, as every read of them
  -- prunes.
  local listed = {}
  local NONE_SENT = {}
  local function Listed(realm, name, sent)
    local root = ns.Store and ns.Store.Get and ns.Store.Get("mailReturned")
    local byRealm = type(root) == "table" and root[realm] or nil
    local back = type(byRealm) == "table" and byRealm[name] or nil
    if type(back) ~= "table" or back[1] == nil then return sent end
    PruneHistory(back, time(), true, realm, name)
    if back[1] == nil then return sent end
    sent = sent or NONE_SENT
    local mine = listed[realm]
    if not mine then
      mine = {}
      listed[realm] = mine
    end
    local kept = mine[name]
    if kept and kept.gen == MM.sentGen and kept.sent == sent and kept.back == back
        and kept.ns == #sent and kept.nb == #back then
      return kept.list
    end
    local list, i, j = {}, 1, 1
    local ns_, nb = #sent, #back
    while i <= ns_ or j <= nb do
      local a, b = sent[i], back[j]
      if b and (not a or (tonumber(b.t) or 0) < (tonumber(a.t) or 0)) then
        b.r = true
        list[#list + 1] = b
        j = j + 1
      else
        list[#list + 1] = a
        i = i + 1
      end
    end
    mine[name] = { gen = MM.sentGen, sent = sent, back = back, ns = ns_, nb = nb, list = list }
    return list
  end

  function MM.SentListed()
    local realm, name = Me()
    if not (realm and name) then return MM.Sent() end
    return Listed(realm, name, MM.Sent())
  end
  function MM.SentListedOf(item)
    if item.me then return MM.SentListed() end
    return Listed(item.realm, item.name, RecordOf("mailSent", item))
  end

  -- Whether another character (not hidden) has History to search: asked
  -- whenever History comes on screen, so read straight off the record,
  -- building nothing.
  local function Others(key)
    local root = ns.Store and ns.Store.Get and ns.Store.Get(key)
    if type(root) ~= "table" then return false end
    local myRealm, myName = Me()
    local hidden = HiddenSet(false)
    for realm, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for name, entries in pairs(byRealm) do
          if type(entries) == "table" and #entries > 0 and not (realm == myRealm and name == myName)
            and not InHiddenSet(hidden, realm, name) then
            return true
          end
        end
      end
    end
    return false
  end

  function MM.HistoryOthers() return Others("mailHistory") end
  function MM.SentOthers() return Others("mailSent") end
end

-------------------------------------------------------------
-- 2d. What went out of the box
--
-- History's other half: each mail a send of Postbox's put in the post, one
-- entry per mail (a run of mails from one press makes one each), written
-- when the server CONFIRMS the send (Core/SendTab.lua, on its
-- MAIL_SEND_SUCCESS) and never when it is asked, since the server may
-- refuse it. Kept per character beside History, under its days and its
-- cap, at the root `mailSent`, realm -> name -> entries oldest first:
--   t    when the server took it
--   s    the recipient as addressed, its realm resolved and kept
--        (Recipients.Qualify: "Name-Realm"; Forever's full name)
--   sub  the subject it went with
--   [1]  what it carried, a link and a count per stack, as History's
--        (2c, MM.Stack)
--   m    the gold it carried, c the C.O.D. it asked (copper)
--   h    true when the game takes about an hour to deliver it (MailRules:
--        items, gold or C.O.D. to someone not known as the player's own)
-- "Never" records nothing and clears it with History (PruneAllHistory).
-- Nothing runs between sends: one write per mail the server took.
-------------------------------------------------------------
do
  -- No record: one empty list, read and never written.
  local NONE = {}

  local function SentList(create)
    local realm, name = Me()
    if not (realm and name) then return nil end
    local root
    if create then
      root = ns.Store.EnsurePath("mailSent")
    else
      root = ns.Store and ns.Store.Get and ns.Store.Get("mailSent")
    end
    if type(root) ~= "table" then return nil end
    local byRealm = root[realm]
    if type(byRealm) ~= "table" then
      if not create then return nil end
      byRealm = {}
      root[realm] = byRealm
    end
    local list = byRealm[name]
    if type(list) ~= "table" and create then
      list = {}
      byRealm[name] = list
      MM.SentChanged()
    end
    return list
  end

  -- This character's record of what it sent, oldest first, pruned to the
  -- days kept; empty when there is none.
  function MM.Sent()
    local list = SentList(false)
    if not list then return NONE end
    PruneHistory(list, time(), true, Me())
    return list
  end

  -- One mail the server took: `entry` as above, built by the send that
  -- posted it, kept as given. Returns it, or nil when History is off.
  function MM.SentRecord(entry)
    if type(entry) ~= "table" or HistoryKeep() <= 0 then return nil end
    local list = SentList(true)
    if not list then return nil end
    entry.t = entry.t or time()
    -- Its stacks into the entry (2c), as every entry keeps them.
    MM.LeanEntry(entry)
    list[#list + 1] = entry
    MM.recordWrites = MM.recordWrites + 1
    -- What is built from the records for the player's own characters'
    -- boxes takes the one entry (below); a cut back to the cap builds it
    -- again.
    local gen = MM.sentGen
    MM.sentGen = gen + 1
    if MM._SentAdded then MM._SentAdded(entry, gen) end
    -- Sent to another of the player's characters: its count moves now (the
    -- character list, the minimap), not at the next minute, as a return's.
    local realm, name = Me()
    if MM.SentTarget and MM.SentTarget(entry, realm, name) then CharactersChanged() end
    PruneHistory(list, entry.t, true, Me())
    return entry
  end

  -- When each recipient was last mailed, for Manage Recipients' Mailed
  -- column: `into` emptied and filled with key -> the newest `t` any
  -- character's record holds for that recipient, each `s` turned into a key
  -- by `keyOf` (Recipients.Key) once and kept in `memo` (s -> key, or false),
  -- so the window's next open turns none again. Read only: nothing is
  -- pruned or written. -> into, or nil (into left empty) while History is
  -- off, when what is recorded no longer says when anyone was last mailed.
  function MM.LastMailedInto(into, keyOf, memo)
    for k in pairs(into) do into[k] = nil end
    if HistoryKeep() <= 0 then return nil end
    local root = ns.Store and ns.Store.Get and ns.Store.Get("mailSent")
    if type(root) ~= "table" then return into end
    for _, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for _, list in pairs(byRealm) do
          if type(list) == "table" then
            for i = 1, #list do
              local e = list[i]
              local s = type(e) == "table" and e.s
              local t = type(s) == "string" and tonumber(e.t)
              if t then
                local key = memo and memo[s]
                if key == nil then
                  key = keyOf(s)
                  if type(key) ~= "string" or key == "" then key = false end
                  if memo then memo[s] = key end
                end
                if key and (into[key] or 0) < t then into[key] = t end
              end
            end
          end
        end
      end
    end
    return into
  end

  -- How often each recipient was mailed, for the order of the Send tab's
  -- typing list (ContactService, Rank): `count` and `last` emptied, then
  -- filled with name -> the Sent records any character holds for that
  -- recipient within History's days, and the newest one's `t`; the name is
  -- `nameOf(s)` (false: none), turned once per `s` and kept in `memo`. The
  -- caller builds it once per change of the records (MM.sentGen), never per
  -- keystroke. Read only. -> count, last; both empty while History is off.
  function MM.MailedInto(count, last, nameOf, memo)
    for k in pairs(count) do count[k] = nil end
    for k in pairs(last) do last[k] = nil end
    local keep = HistoryKeep()
    if keep <= 0 then return count, last end
    local root = ns.Store and ns.Store.Get and ns.Store.Get("mailSent")
    if type(root) ~= "table" then return count, last end
    local cutoff = time() - keep
    for _, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for _, list in pairs(byRealm) do
          if type(list) == "table" then
            for i = 1, #list do
              local e = list[i]
              local s = type(e) == "table" and e.s
              local t = type(s) == "string" and tonumber(e.t)
              if t and t >= cutoff then
                local name = memo[s]
                if name == nil then
                  name = nameOf(s)
                  memo[s] = name
                end
                if name then
                  count[name] = (count[name] or 0) + 1
                  if (last[name] or 0) < t then last[name] = t end
                end
              end
            end
          end
        end
      end
    end
    return count, last
  end

  -- Mail sent to the player's own characters, by the character it went
  -- to: what that character's box holds that its last snapshot cannot
  -- know. Read from the records above, every character's (several may
  -- have mailed one alt), and from the mail returned to one
  -- (MM.ReturnRecord, below): each entry whose `s` is one of the characters
  -- in the census (`alts`), by the census's own key (Recipients.
  -- CharacterKey, as Mail.OwnCharacterKeys keys them), and not the one
  -- that sent it. On Forever mail cannot cross a ruleset, so an entry is
  -- matched only to the characters on its sender's.
  --
  -- Each character it went to (a target) holds one part per character
  -- that sent it some: the entries themselves, oldest first as the record
  -- has them, so nothing is sorted. Built when first asked and kept until
  -- the records move (MM.sentGen: entries dropped, a record made or let
  -- go), the census grows, or the roots are replaced; a mail sent adds its
  -- one entry where it goes (MM._SentAdded) rather than build again. Never
  -- per refresh. A row is made for an entry the first time a box lists it
  -- (SentRow) and kept while the entry is (weak keys), so a refresh makes
  -- nothing.
  local built = { gen = -1, root = false, alts = false, altsN = -1, two = false, targets = false, own = false,
    keys = false }
  local rowOf = setmetatable({}, { __mode = "k" })
  local LETTER = "Interface\\Icons\\INV_Letter_02"
  -- Where the newest-first walk over a target's parts stands in each part
  -- (SentWalk): one table for every walk, emptied after it.
  local cursor = {}

  local function CensusCount(alts)
    local n = 0
    for _, names in pairs(alts) do
      if type(names) == "table" then n = n + #names end
    end
    return n
  end

  -- An address as written in a record (`s`) -> its recipient key, or false.
  -- Kept per build: a record names few recipients many times.
  local function KeyOf(s)
    local keys = built.keys
    local key = keys[s]
    if key == nil then
      local R = ns.Recipients
      key = (R and type(R.Key) == "function") and (R.Key(s)) or false
      if type(key) ~= "string" or key == "" then key = false end
      keys[s] = key
    end
    return key
  end

  -- entry, realm, name (of the character whose record holds it) -> the
  -- target it went to, or nil.
  local function TargetOf(e, sRealm, sName)
    local s = type(e) == "table" and e.s or nil
    if type(s) ~= "string" or not tonumber(e.t) then return nil end
    local own = built.own
    local mine = (not built.two) and own or own[sRealm]
    local key = mine and KeyOf(s)
    local target = key and mine[key]
    if target and not (target.realm == sRealm and target.name == sName) then return target end
    return nil
  end

  -- One entry onto its target, in the part of the character that sent it:
  -- a part per sender and per record, sent (2d) or returned
  -- (MM.ReturnRecord), so a part's entries stay in their record's order.
  local function Add(target, e, sRealm, sName, returned)
    local parts = target.parts
    if not parts then
      parts = {}
      target.parts = parts
    end
    returned = returned and true or false
    local part
    for i = 1, #parts do
      local p = parts[i]
      if p.realm == sRealm and p.name == sName and p.returned == returned then
        part = p
        break
      end
    end
    if not part then
      part = { realm = sRealm, name = sName, returned = returned }
      parts[#parts + 1] = part
    end
    part[#part + 1] = e
  end

  -- (A held entry, MM.SentHold, says itself whether it was returned: `r`.)
  local function AddRecords(root, returned)
    if type(root) ~= "table" then return end
    for sRealm, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for sName, list in pairs(byRealm) do
          if type(list) == "table" then
            for i = 1, #list do
              local e = list[i]
              local target = TargetOf(e, sRealm, sName)
              if target then Add(target, e, sRealm, sName, returned or e.r == true) end
            end
          end
        end
      end
    end
  end

  local function Build(root, returns, alts, two, held)
    local b = built
    b.targets, b.own, b.keys, b.two = {}, {}, {}, two
    local R = ns.Recipients
    if not (R and type(R.Key) == "function") then return end
    for realm, names in pairs(alts) do
      if type(names) == "table" then
        for i = 1, #names do
          local name = names[i]
          local key = type(name) == "string" and name ~= "" and ((type(R.CharacterKey) == "function")
            and R.CharacterKey(name, realm) or (R.Key(name .. "-" .. realm))) or nil
          if type(key) == "string" and key ~= "" then
            local target = { realm = realm, name = name, parts = false }
            b.targets[realm] = b.targets[realm] or {}
            b.targets[realm][name] = target
            if two then
              b.own[realm] = b.own[realm] or {}
              b.own[realm][key] = target
            else
              b.own[key] = target
            end
          end
        end
      end
    end
    -- What is held first: older than any its records still keep, so each
    -- part stays oldest first.
    AddRecords(held, false)
    AddRecords(root, false)
    AddRecords(returns, true)
  end

  -- -> `built`, current, or nil without a census. The Sent records, the
  -- returns' (MM.ReturnRecord) and what is held of them (MM.SentHold) are
  -- each read where there are any.
  local function Fresh()
    local get = ns.Store and ns.Store.Get
    local root = get and get("mailSent")
    local returns = get and get("mailReturned")
    local held = get and get("mailSentHeld")
    local alts = get and get("alts")
    if type(alts) ~= "table" then return nil end
    if type(root) ~= "table" then root = false end
    if type(returns) ~= "table" then returns = false end
    if type(held) ~= "table" then held = false end
    local n = CensusCount(alts)
    local two = ns.Helpers.TwoPartNames() and true or false
    local b = built
    if not (b.targets and b.gen == MM.sentGen and b.root == root and b.returns == returns and b.alts == alts
        and b.altsN == n and b.two == two and b.held == held) then
      Build(root, returns, alts, two, held)
      b.gen, b.root, b.returns, b.alts, b.altsN, b.held = MM.sentGen, root, returns, alts, n, held
    end
    return b
  end

  local function TargetFor(realm, name)
    local b = Fresh()
    local byRealm = b and b.targets[realm]
    return byRealm and byRealm[name] or nil
  end

  -- A record of the character played took `entry` (MM.SentRecord, or
  -- MM.ReturnRecord with `returned`), and `gen` is what MM.sentGen was
  -- before: what is built stays current with the entry added where it goes,
  -- if it was current before.
  function MM._SentAdded(entry, gen, returned)
    local b = built
    if not (b.targets and b.gen == gen) then return end
    local realm, name = Me()
    local target = TargetOf(entry, realm, name)
    if target then Add(target, entry, realm, name, returned) end
    b.gen = MM.sentGen
  end

  -- What one of the player's characters sent another stays in that box
  -- until the box is opened, or for as long as mail lives (MAIL_LIFE), and
  -- is counted there that long (MM.SentSince), whatever History keeps. So
  -- an entry History's days or its cap let go of while it may still be
  -- there is held at the root `mailSentHeld`, realm -> name (the character
  -- whose record it was) -> entries oldest first, as they were: the Sent
  -- record's, and the Returned record's with their `r`. History lists
  -- none of it (its records are as before); only the counts and the box's
  -- sent rows read it. Let go once that box's visit has listed it, past
  -- MAIL_LIFE, or with History off (MM.SentHeldPrune: at login, at each
  -- mailbox close and when History is set to Never). Nothing while History
  -- is Never: nothing is recorded then.

  -- entry, realm, name (whose record it is), now -> whether it may still
  -- be in the box of the player's character it went to.
  function MM.SentThere(e, realm, name, now)
    local t = type(e) == "table" and tonumber(e.t)
    if not t or now - t >= MAIL_LIFE or not Fresh() then return false end
    local target = TargetOf(e, realm, name)
    if not target then return false end
    local snap = SnapshotFor(target.realm, target.name)
    return not (snap and (tonumber(snap.seenAt) or 0) >= t)
  end

  -- list, drop, realm, name, now: PruneHistory is letting go of list[1 ..
  -- drop] (realm, name: whose record it is); those still in a box of the
  -- player's are held. In date order, as they go.
  function MM.SentHold(list, drop, realm, name, now)
    local into
    for i = 1, drop do
      local e = list[i]
      if MM.SentThere(e, realm, name, now) then
        if not into then
          local root = ns.Store.EnsurePath("mailSentHeld")
          root[realm] = type(root[realm]) == "table" and root[realm] or {}
          into = root[realm][name]
          if type(into) ~= "table" then
            into = {}
            root[realm][name] = into
          end
        end
        into[#into + 1] = e
      end
    end
  end

  -- What is held, let go where it is no longer there (MM.SentThere), all
  -- of it while History is off. Read only where something is held.
  function MM.SentHeldPrune()
    local root = ns.Store and ns.Store.Get and ns.Store.Get("mailSentHeld")
    if type(root) ~= "table" or next(root) == nil then return end
    local off, now, gone = HistoryKeep() <= 0, time(), false
    for realm, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for name, list in pairs(byRealm) do
          local w = 0
          if type(list) == "table" and not off then
            for i = 1, #list do
              local e = list[i]
              if MM.SentThere(e, realm, name, now) then
                w = w + 1
                list[w] = e
              end
            end
            if w < #list then gone = true end
            for i = #list, w + 1, -1 do list[i] = nil end
          end
          if w == 0 then
            byRealm[name] = nil
            gone = true
          end
        end
        if next(byRealm) == nil then root[realm] = nil end
      end
    end
    if gone then MM.sentGen = MM.sentGen + 1 end
  end

  -- entry, realm, name (of the character that sent it, the one played) ->
  -- the realm and name of the player's own character it went to, or nil.
  function MM.SentTarget(entry, realm, name)
    if type(entry) ~= "table" or not (realm and name) or not Fresh() then return nil end
    local target = TargetOf(entry, realm, name)
    if not target then return nil end
    return target.realm, target.name
  end

  -- target, after, cutoff -> the newest entry of its parts newer than both
  -- (the walk's cursor moved past it) and its part, or nil when none is.
  -- The cursor starts at each part's end (SentWalk).
  local function NextNewest(parts, after, cutoff)
    local best, bestPart, bestAt, bestT = nil, nil, 0, nil
    for p = 1, #parts do
      local at = cursor[p]
      local e = at > 0 and parts[p][at] or nil
      local t = e and (tonumber(e.t) or 0)
      if t and t > after and t >= cutoff and (not bestT or t > bestT) then
        best, bestPart, bestAt, bestT = e, p, at, t
      end
    end
    if not best then return nil end
    cursor[bestPart] = bestAt - 1
    return best, parts[bestPart]
  end

  -- A mail Postbox returned, the server CONFIRMED (Core/MailService.lua,
  -- Mail.ReturnMail: the mail has left the inbox by that command), as read
  -- just before the command went: `entry` { s = its sender as the inbox
  -- named it, sub, it = { { l = link, n = count } }, m = gold, c = C.O.D. },
  -- its stacks moved into the entry as it is kept (2c).
  -- Kept only when that sender is one of the player's own characters (by
  -- the census's key, as a Sent entry's recipient is matched), so its box
  -- lists the mail on its way back with what was sent it (SentRow, marked
  -- returned). Kept apart from Sent, which lists what this character sent,
  -- at the root `mailReturned`, realm -> name (the character that returned
  -- it) -> entries oldest first, `s` turned into the address a Sent entry
  -- keeps; under History's days and cap as Sent is (PruneHistory), and
  -- nothing while History is Never. What the game does to a C.O.D. or
  -- gold on a mail sent back is not established here: what it held is
  -- recorded, and its row shows no C.O.D. -> the entry, or nil.
  function MM.ReturnRecord(entry)
    if type(entry) ~= "table" or type(entry.s) ~= "string" or entry.s == "" or HistoryKeep() <= 0 then return nil end
    local realm, name = Me()
    if not (realm and name) then return nil end
    local R = ns.Recipients
    local to = R and type(R.Qualify) == "function" and R.Qualify(entry.s) or ""
    if type(to) ~= "string" or to == "" then return nil end
    entry.s = to
    entry.t = entry.t or time()
    -- Told apart from a mail sent where History > Sent lists both
    -- (MM.SentListed).
    entry.r = true
    if not Fresh() then return nil end
    local target = TargetOf(entry, realm, name)
    if not target then return nil end
    local root = ns.Store.EnsurePath("mailReturned")
    local byRealm = root[realm]
    if type(byRealm) ~= "table" then
      byRealm = {}
      root[realm] = byRealm
    end
    local list = byRealm[name]
    if type(list) ~= "table" then
      list = {}
      byRealm[name] = list
      MM.SentChanged()
    end
    MM.LeanEntry(entry)
    list[#list + 1] = entry
    MM.recordWrites = MM.recordWrites + 1
    local gen = MM.sentGen
    MM.sentGen = gen + 1
    MM._SentAdded(entry, gen, true)
    PruneHistory(list, entry.t, true, Me())
    -- Mail on its way to that character, counted where its box is listed.
    NoteArrival(target.realm, target.name, nil, false)
    CharactersChanged()
    return entry
  end

  -- realm, name, seenAt, now -> how many of the mails sent to that
  -- character are newer than `seenAt` (its box's last visit; nil: none
  -- recorded, every one) and still within the days History keeps, and no
  -- older than mail lives (MAIL_LIFE): past that the game has sent it back.
  -- 0 while History is off: nothing is recorded then.
  function MM.SentSince(realm, name, seenAt, now)
    local keep = HistoryKeep()
    if keep <= 0 then return 0 end
    local target = TargetFor(realm, name)
    local parts = target and target.parts
    if not parts then return 0 end
    local after, cutoff = tonumber(seenAt) or -1, (now or time()) - MAIL_LIFE
    local n = 0
    for p = 1, #parts do
      local part = parts[p]
      for i = #part, 1, -1 do
        local t = tonumber(part[i].t) or 0
        if t <= after or t < cutoff then break end
        n = n + 1
      end
    end
    return n
  end

  -- s42: mail one of the player's characters sent another that runs out
  -- unopened comes back to it. Each snapshot keeps its mail's sender, its
  -- date (`expires`) and whether the game sends it back then (`back`), so
  -- the mail coming back to each of the player's characters is read from
  -- them: by target (built.targets' tables), its dates and the boxes it
  -- comes back from, in turn. Built when first asked and again only when a
  -- snapshot is written (MM.snapWrites), the roots are replaced or the
  -- census is built again; never per reading.
  local backs = { memory = false, writes = -1, own = false, by = false }

  -- sender (as a box's record names it), the box's realm -> the target of
  -- that character of the player's, or nil.
  local function OwnSender(sender, boxRealm)
    local b = built
    local R = ns.Recipients
    if not (R and type(R.Key) == "function") then return nil end
    local key
    if b.two or sender:find("-", 1, true) then
      key = R.Key(sender)
    else
      key = R.Key(sender .. "-" .. boxRealm)
    end
    if type(key) ~= "string" or key == "" then return nil end
    local mine = b.two and b.own[boxRealm] or (not b.two and b.own) or nil
    return mine and mine[key] or nil
  end

  local function Backs()
    local get = ns.Store and ns.Store.Get
    local memory = get and get("mailMemory")
    if type(memory) ~= "table" then return nil end
    local b = Fresh()
    if not b then return nil end
    local k = backs
    if k.by and k.memory == memory and k.writes == (MM.snapWrites or 0) and k.own == b.own then return k.by, b end
    local by = {}
    for bRealm, byRealm in pairs(memory) do
      if type(byRealm) == "table" then
        for bName, snap in pairs(byRealm) do
          local mails = type(snap) == "table" and snap.mails or nil
          for i = 1, type(mails) == "table" and #mails or 0 do
            local mail = mails[i]
            local at = mail.back == true and tonumber(mail.expires) or nil
            if at and at > 0 and type(mail.sender) == "string" and mail.sender ~= "" then
              local target = OwnSender(mail.sender, bRealm)
              if target and not (target.realm == bRealm and target.name == bName) then
                local list = by[target]
                if not list then
                  list = {}
                  by[target] = list
                end
                list[#list + 1] = at
                list[#list + 1] = bName
              end
            end
          end
        end
      end
    end
    k.by, k.memory, k.writes, k.own = by, memory, MM.snapWrites or 0, b.own
    return by, b
  end

  -- realm, name -> the list of mail coming back to that character (Backs),
  -- or nil.
  local function BacksOf(realm, name)
    local by, b = Backs()
    local byRealm = by and b.targets[realm]
    local target = byRealm and byRealm[name]
    return target and by[target] or nil
  end

  -- realm, name, seenAt, now[, into] -> how many mails of that character's
  -- are on their way back to it: past their date in the box they went to,
  -- since its own last visit (`seenAt`; nil: none recorded), and no older
  -- than mail lives from then. `into`: the names of the boxes they come
  -- back from, appended one a mail.
  function MM.Returning(realm, name, seenAt, now, into)
    local list = BacksOf(realm, name)
    if not list then return 0 end
    local after, n = tonumber(seenAt) or -1, 0
    for i = 1, #list, 2 do
      local at = list[i]
      if at <= now and at > after and now - at < MAIL_LIFE then
        n = n + 1
        if into then into[#into + 1] = list[i + 1] end
      end
    end
    return n
  end

  -- realm, name, sender, seenAt, now -> whether mail MM.Returning counts
  -- comes back from the box of that name (`sender` as the latest-senders
  -- line writes it, its realm left aside).
  function MM.ReturningFrom(realm, name, sender, seenAt, now)
    if type(sender) ~= "string" or sender == "" then return false end
    local list = BacksOf(realm, name)
    if not list then return false end
    local bare = sender:match("^([^%-]+)%-") or sender
    local after = tonumber(seenAt) or -1
    for i = 1, #list, 2 do
      local at = list[i]
      if list[i + 1] == bare and at <= now and at > after and now - at < MAIL_LIFE then return true end
    end
    return false
  end

  -- realm, name, sender, seenAt, now -> whether `sender` (a name as the
  -- client's latest-senders line writes it: bare, or "Name-Realm") is one
  -- of the player's characters whose mail to that box MM.SentSince counts:
  -- that mail is counted, so the sender says no more than it. By the name
  -- alone, the realm where the line gives one. Asked only where an arrival
  -- is drawn for the character being played.
  function MM.SentFrom(realm, name, sender, seenAt, now)
    if type(sender) ~= "string" or sender == "" or HistoryKeep() <= 0 then return false end
    local target = TargetFor(realm, name)
    local parts = target and target.parts
    if not parts then return false end
    local bare, from = sender:match("^([^%-]+)%-(.+)$")
    bare = bare or sender
    local after, cutoff = tonumber(seenAt) or -1, (now or time()) - MAIL_LIFE
    for p = 1, #parts do
      local part = parts[p]
      local e = part[#part]
      local t = e and tonumber(e.t) or 0
      if part.name == bare and t > after and t >= cutoff
          and (not from or (part.realm:gsub("[%s%-]", "")) == (from:gsub("[%s%-]", ""))) then
        return true
      end
    end
    return false
  end

  -- entry, part (its sender), realm (of the box) -> the row a box lists
  -- for it: a mail as a snapshot keeps one (section 1), with `sent` set
  -- and no `expires` (nothing here says when it goes), its sender the
  -- character that sent it, as a box names a sender: bare on the box's own
  -- realm, "Name-Realm" from another; on Forever the full name. Its items
  -- as a capture lists them, id and count in turn; its subject the one it
  -- went with, or its first item's name.
  local function SentRow(e, part, toRealm)
    local row = rowOf[e]
    if row then return row end
    local sender = part.name
    if part.realm ~= toRealm and not ns.Helpers.TwoPartNames() then
      sender = part.name .. "-" .. (part.realm:gsub("[%s%-]", ""))
    end
    local list, first, firstN, firstId = nil, nil, nil, nil
    for k = 1, MM.Stacks(e) do
      local link, n = MM.Stack(e, k)
      local id = type(link) == "string" and tonumber((link:match("item:(%d+)"))) or nil
      if id then
        list = list or {}
        local at = #list
        list[at + 1] = id
        list[at + 2] = tonumber(n) or 1
        if not first then first, firstN, firstId = link, n, id end
      end
    end
    local subject = type(e.sub) == "string" and e.sub or ""
    if subject == "" and first then subject = first:match("|h%[(.-)%]|h") or "" end
    local icon
    if firstId and C_Item and type(C_Item.GetItemIconByID) == "function" then icon = C_Item.GetItemIconByID(firstId) end
    -- A mail returned to the box (MM.ReturnRecord) says so, and shows no
    -- C.O.D.: nothing here establishes that one stays on a mail sent back.
    local returned = part.returned and true or false
    row = { sent = true, returned = returned, t = tonumber(e.t), stuck = false, icon = icon or LETTER, sender = sender,
      subject = subject, money = tonumber(e.m) or 0, cod = (not returned) and (tonumber(e.c) or 0) or 0,
      items = list and #list / 2 or 0, read = false, link = first or false, id = firstId, kind = false,
      paid = false, count = first and (tonumber(firstN) or 1) or false, it = list }
    rowOf[e] = row
    return row
  end

  -- out, realm, name, seenAt, now, oldest -> how many rows were appended
  -- to `out`: the mails MM.SentSince counts, newest first whoever sent
  -- them (`oldest`: the other way round).
  function MM.SentRowsInto(out, realm, name, seenAt, now, oldest)
    local keep = HistoryKeep()
    if keep <= 0 then return 0 end
    local target = TargetFor(realm, name)
    local parts = target and target.parts
    if not parts then return 0 end
    local after, cutoff = tonumber(seenAt) or -1, (now or time()) - MAIL_LIFE
    for p = 1, #parts do cursor[p] = #parts[p] end
    local at, n = #out, 0
    while true do
      local e, part = NextNewest(parts, after, cutoff)
      if not e then break end
      n = n + 1
      out[at + n] = SentRow(e, part, realm)
    end
    for p = #cursor, 1, -1 do cursor[p] = nil end
    if oldest then
      for i = 1, math.floor(n / 2) do
        out[at + i], out[at + n + 1 - i] = out[at + n + 1 - i], out[at + i]
      end
    end
    return n
  end

  -- realm, name -> the heading over that character's sent rows and the
  -- line under them (its box's own, MM.SeenText), made once per build and
  -- kept on its target, so a refresh makes neither. The heading is a
  -- heading of the box it stands in (header, its realm and name), drawn as
  -- words alone (`note`); the line's words are set by the list that shows
  -- it. Third, the plain divider that stands in the line's place where the
  -- list's foot says those words (`rule`: no words, no mail).
  function MM.SentNotes(realm, name)
    local target = TargetFor(realm, name)
    if not target then return nil end
    local head = target.head
    if not head then
      head = { header = true, note = true, realm = realm, name = name, label = L["MEMORY_SENT_SINCE"] }
      target.head = head
      target.line = { note = true, line = true, label = "" }
      target.rule = { note = true, rule = true, label = "" }
    end
    return head, target.line, target.rule
  end
end

-- index -> what is known about the mail before anything is taken from it,
-- or nil when its header has not arrived. Its first confirmed take turns it
-- into an entry.
function MM.HistoryBegin(index)
  local _, _, sender, subject, _, cod, daysLeft, _, _, wasReturned = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return nil end
  local service = ns.MailService
  local kind = service and service.ClassifyMail and service.ClassifyMail(index) or "other"
  -- (s43: `left`, its days left, so the auctions settled at the close
  -- can tell when a mail taken was sent, A.Taken.)
  local ctx = {
    sender = tostring(sender or ""), subject = tostring(subject or ""),
    kind = kind, cod = tonumber(cod) or 0,
    left = not (issecretvalue and issecretvalue(daysLeft)) and tonumber(daysLeft) or nil,
  }
  -- A mail of the player's that came back (the header's 10th answer, as the
  -- Inbox tooltip reads it): its entry keeps `rt` (MM.HistoryTook).
  if not (issecretvalue and issecretvalue(wasReturned)) and wasReturned then ctx.returned = true end
  -- The auction house's mail whose subject never arrived (MailService's
  -- Mail.SubjectPending) is recorded under what the Mail tab shows in the
  -- placeholder's place (MM.HistoryShown); `raw` keeps the game's subject,
  -- which the mail is still known by.
  if subject == RETRIEVING_DATA and service and type(service.SubjectPending) == "function"
      and service.SubjectPending(sender, subject) then
    ctx.raw = ctx.subject
    MM.HistoryShown(ctx, index)
  end
  MM.HistoryInvoice(ctx, index)
  return ctx
end

-- ctx, index -> the placeholder's record (`raw`, MM.HistoryBegin) takes the
-- Mail tab's words for it where it still has the placeholder: the item the
-- mail holds, or the item its invoice names once the body's fetch brought
-- one (CollectTab's RV.PendingShown); on its entry too, once there is one.
-- Left as it is where neither is known.
function MM.HistoryShown(ctx, index)
  if ctx.subject ~= ctx.raw then return end
  local R = ns.CollectTab and ns.CollectTab.RowRules
  if not (R and type(R.PendingShown) == "function") then return end
  local ok, shown = pcall(R.PendingShown, index)
  if not (ok and type(shown) == "string" and shown ~= "") then return end
  ctx.subject = shown
  if ctx.entry then ctx.entry.sub = shown end
end

-- ctx, index -> a record begun while the game had not named the mail's
-- sender yet (MM.HistoryBegin keeps ""; CollectTab's RV.UNNAMED) takes the
-- name where the header gives one now, and so does its entry, once there is
-- one. Only while the index still reads as the mail the record began for:
-- its subject and its C.O.D.
function MM.HistoryNamed(ctx, index)
  if type(ctx) ~= "table" or ctx.sender ~= "" then return end
  local _, _, sender, subject, _, cod = GetInboxHeaderInfo(index)
  if type(sender) ~= "string" or sender == "" then return end
  if tostring(subject or "") ~= (ctx.raw or ctx.subject) or (tonumber(cod) or 0) ~= ctx.cod then return end
  ctx.sender = sender
  if ctx.entry then ctx.entry.s = sender end
end

-- kind -> what an entry keeps of it (`k`): nothing for "other", what a
-- missing kind means. "auction", an auction mail whose outcome nothing has
-- told, is kept, so its row says "AH Mail"; History's filters and the
-- week's sums read it as they read a mail of no kind.
function MM.HistoryKind(kind)
  if kind == "other" then return nil end
  return kind
end

-- ctx, index -> a record that began as "other" or "auction" is classified
-- again where the collect has fetched the body: the invoice the fetch
-- brings can say sold or won, and the record and its entry, once there is
-- one, take the outcome (and the invoice's figures, MM.HistoryInvoice). Only
-- while the index still reads as the mail the record began for.
function MM.HistoryReclassify(ctx, index)
  local service = ns.MailService
  if not (service and type(service.ClassifyMail) == "function") then return end
  local _, _, sender, subject = GetInboxHeaderInfo(index)
  if tostring(sender or "") ~= ctx.sender or tostring(subject or "") ~= (ctx.raw or ctx.subject) then return end
  if ctx.raw then MM.HistoryShown(ctx, index) end
  local kind = service.ClassifyMail(index)
  if kind == ctx.kind then return end
  ctx.kind = kind
  if ctx.entry then ctx.entry.k = MM.HistoryKind(kind) end
end

-- What an auction mail's invoice says, onto the record `ctx` of the mail at
-- `index`: a won auction's price (`price`), a sale's deposit returned and
-- the auction house's cut (`deposit`, `cut`), read once. The game answers
-- GetInboxInvoiceInfo only once the mail's body has been fetched, so this
-- is asked when the record begins and again where the collect has fetched
-- it (MailService's HistoryRecord, before the takes): a won auction opened
-- unread has its price from the second. Amounts as the invoice gives them,
-- no rate assumed. Only a settled sale ("seller") is read: a pending one
-- holds no gold yet.
-- A record that began as "other" or "auction" is first classified again
-- (MM.HistoryReclassify): its invoice may have come with the fetch.
function MM.HistoryInvoice(ctx, index)
  if type(ctx) ~= "table" or ctx.invoiced or type(GetInboxInvoiceInfo) ~= "function" then return end
  if ctx.kind == "other" or ctx.kind == "auction" then MM.HistoryReclassify(ctx, index) end
  if ctx.kind ~= "bought" and ctx.kind ~= "sold" then return end
  local ok, invoiceType, _, _, bid, _, deposit, consignment = pcall(GetInboxInvoiceInfo, index)
  if not ok then return end
  local secret = type(issecretvalue) == "function" and issecretvalue or nil
  if secret and (secret(invoiceType) or secret(bid) or secret(deposit) or secret(consignment)) then return end
  bid, deposit, consignment = tonumber(bid) or 0, tonumber(deposit) or 0, tonumber(consignment) or 0
  if invoiceType == "buyer" and ctx.kind == "bought" then
    if bid > 0 then ctx.price, ctx.invoiced = bid, true end
  elseif invoiceType == "seller" and ctx.kind == "sold" then
    ctx.deposit, ctx.cut, ctx.invoiced = deposit, consignment, true
  end
end

-- One confirmed take from the mail `ctx` describes: "money" and a sum in
-- copper, or "item", a link and a count. The first take of a C.O.D. mail is
-- the one that paid the price.
function MM.HistoryTook(ctx, what, value, count)
  -- A mail taken is a mail this visit listed, whether or not History keeps
  -- it: said once a mail, for the auctions noted to be settled against at
  -- the close (2g, A.Taken).
  if ctx and not ctx.told then
    ctx.told = true
    local A = MM.Auctions
    if A and A.Taken then A.Taken(ctx.kind, ctx.subject, ctx.left) end
  end
  -- "Never": History is off, and nothing is recorded.
  if not ctx or HistoryKeep() <= 0 then return end
  local list = HistoryList(true)
  if not list then return end
  MM.recordWrites = MM.recordWrites + 1
  local entry = ctx.entry
  if not entry then
    entry = {
      t = time(),
      s = ctx.sender,
      k = MM.HistoryKind(ctx.kind),
      sub = ctx.subject,
    }
    -- Returned: kept only on a mail that came back, so History's tooltip
    -- can say so (HV.RowTip); nothing on any other entry, and an entry
    -- written before it was kept has none and says nothing.
    if ctx.returned then entry.rt = true end
    list[#list + 1] = entry
    ctx.entry = entry
    PruneHistory(list, entry.t)
  end
  -- What the letter said, when Postbox read it: the mail itself may be
  -- deleted (the "delete" read-mail mode), and this is then the only copy.
  if not entry.b and type(ctx.body) == "string" and ctx.body ~= "" then
    entry.b = CutUtf8(ctx.body, HISTORY_BODY_MAX)
  end
  if what == "money" then
    entry.m = (entry.m or 0) + (tonumber(value) or 0)
    -- A sale's invoice, where it was read: the deposit that came back in
    -- this gold and the cut taken before it, each only when not zero
    -- (MM.Week). An invoice read that holds neither keeps `ct = 0`, so the
    -- week can tell it from one never read.
    if entry.k == "sold" and ctx.invoiced and entry.dp == nil and entry.ct == nil then
      if (ctx.deposit or 0) > 0 then entry.dp = ctx.deposit end
      if (ctx.cut or 0) > 0 then entry.ct = ctx.cut end
      if entry.dp == nil and entry.ct == nil then entry.ct = 0 end
    end
    -- A sold auction's gold: the item that sold, kept with the entry where
    -- it can be told now (CollectTab, CT.SoldIcon), so its row needs no
    -- telling again.
    if entry.k == "sold" and entry.ic == nil then
      local CT = ns.CollectTab
      local ok, icon = false, nil
      if CT and type(CT.SoldIcon) == "function" then ok, icon = pcall(CT.SoldIcon, entry.sub) end
      if ok and type(icon) == "number" then entry.ic = icon end
    end
    return
  end
  -- A letter read: the entry is the whole record.
  if what == "read" then return end
  if ctx.cod > 0 and not ctx.codPaid then
    entry.c = ctx.cod
    ctx.codPaid = true
  end
  if ctx.price and not entry.p then entry.p = ctx.price end
  if type(value) ~= "string" then return end
  -- An item now in the record: a sold auction's row can be told by it
  -- (CollectTab, CT.SoldLearn).
  local CT = ns.CollectTab
  if CT and type(CT.SoldLearn) == "function" then pcall(CT.SoldLearn, value) end
  MM.AddStack(entry, value, tonumber(count) or 1, true)
end

-------------------------------------------------------------
-- 2e. What was put up for auction
--
-- A sold auction's mail names its item only by name, and holds only gold,
-- so its row cannot show the item unless something knows which item that
-- name was. Every auction this account posts is noted as it goes up, in
-- `auctionPosts` (realm -> name -> item name -> { i = item id, t = when,
-- c = the posted item's own icon, only where its id's icon is another }):
-- the name exactly as this client wrote it, from the item the post was made
-- from (C_AuctionHouse.PostItem and PostCommodity, post-hooked; an item's
-- auction is noted again from AUCTION_HOUSE_AUCTION_CREATED where the client
-- can say what it was). Nothing else: no price, no count. Kept POSTS_KEEP,
-- longer than an auction runs and its mail lives, at most POSTS_MAX names a
-- character, pruned as History is at login and as each post is noted.
-- Read by CollectTab's RV.SoldIcon, through MM.PostedItem.
-------------------------------------------------------------
do
  local POSTS_KEEP, POSTS_MAX = 33 * DAY, 200
  local postsGen = 0

  local function Posts(create)
    local realm, name = Me()
    if not (realm and name) then return nil end
    local root
    if create then
      root = ns.Store.EnsurePath("auctionPosts")
    else
      root = ns.Store and ns.Store.Get and ns.Store.Get("auctionPosts")
    end
    if type(root) ~= "table" then return nil end
    local byRealm = root[realm]
    if type(byRealm) ~= "table" then
      if not create then return nil end
      byRealm = {}
      root[realm] = byRealm
    end
    local list = byRealm[name]
    if type(list) ~= "table" then
      if not create then return nil end
      list = {}
      byRealm[name] = list
    end
    return list
  end

  -- One character's notes past POSTS_KEEP dropped, and the oldest past
  -- POSTS_MAX.
  local function Prune(list, now)
    local count, oldest, oldestAt = 0, nil, nil
    for item, note in pairs(list) do
      local t = type(note) == "table" and tonumber(note.t) or nil
      if not t or t < now - POSTS_KEEP then
        list[item] = nil
      else
        count = count + 1
        if not oldestAt or t < oldestAt then oldest, oldestAt = item, t end
      end
    end
    if count > POSTS_MAX and oldest then list[oldest] = nil end
  end

  -- An item put up for auction, by its id and its name as this client wrote
  -- it: noted for this character. `icon`: the icon the game gave the very
  -- item posted, kept (`c`) only where its id's own icon differs -- a caged
  -- pet's id is the Pet Cage's -- so an ordinary note stays { i, t }.
  local function Note(itemID, itemName, icon)
    itemID = tonumber(itemID)
    if not itemID or type(itemName) ~= "string" or itemName == "" then return end
    local secret = type(issecretvalue) == "function" and issecretvalue or nil
    if secret and secret(itemName) then return end
    if icon ~= nil and secret and secret(icon) then icon = nil end
    if type(icon) ~= "number" then icon = nil end
    if icon and C_Item and type(C_Item.GetItemIconByID) == "function" then
      local ok, own = pcall(C_Item.GetItemIconByID, itemID)
      if ok and own == icon then icon = nil end
    end
    local list = Posts(true)
    if not list then return end
    local now = time()
    local note = list[itemName]
    if type(note) == "table" then
      -- An icon kept for another item of this name is not this one's.
      if icon or tonumber(note.i) ~= itemID then note.c = icon end
      note.i, note.t = itemID, now
    else
      note = { i = itemID, t = now }
      if icon then note.c = icon end
      list[itemName] = note
    end
    Prune(list, now)
    postsGen = postsGen + 1
    -- A sold row that showed the coin for it may show it now.
    local CT = ns.CollectTab
    if CT and type(CT.SoldAgain) == "function" then pcall(CT.SoldAgain) end
  end

  -- The post-hook on C_AuctionHouse.PostItem / PostCommodity: the item the
  -- auction is made from, by the bag slot it was posted from, with the icon
  -- the game gives that very item.
  local function Posted(location)
    local api = C_Item
    if type(api) ~= "table" or type(location) ~= "table" then return end
    if type(api.DoesItemExist) == "function" and not api.DoesItemExist(location) then return end
    if type(api.GetItemID) ~= "function" or type(api.GetItemName) ~= "function" then return end
    local icon
    if type(api.GetItemIcon) == "function" then
      local ok, got = pcall(api.GetItemIcon, location)
      if ok then icon = got end
    end
    Note(api.GetItemID(location), api.GetItemName(location), icon)
  end
  -- The deposit a post would cost (2f): what the game answers for that item,
  -- duration and quantity, rounded up to the silver where the house takes
  -- no copper, as its own sell frame shows it, and the item's id. Nothing
  -- when it cannot say. Asked at the hook, while the item is still in its
  -- bag slot.
  local function DepositOf(commodity, location, duration, quantity)
    local house, api = C_AuctionHouse, C_Item
    if type(house) ~= "table" or type(location) ~= "table" then return end
    local secret = type(issecretvalue) == "function" and issecretvalue or nil
    local itemID
    if type(api) == "table" and type(api.GetItemID) == "function" then
      local got, id = pcall(api.GetItemID, location)
      if got and type(id) == "number" and not (secret and secret(id)) then itemID = id end
    end
    local ok, cost
    if commodity then
      if type(house.CalculateCommodityDeposit) ~= "function" or not itemID then return end
      ok, cost = pcall(house.CalculateCommodityDeposit, itemID, duration, quantity)
    else
      if type(house.CalculateItemDeposit) ~= "function" then return end
      ok, cost = pcall(house.CalculateItemDeposit, location, duration, quantity)
    end
    if not ok or (secret and secret(cost)) or type(cost) ~= "number" or cost <= 0 then return end
    if type(house.SupportsCopperValues) == "function" then
      local fine, copper = pcall(house.SupportsCopperValues)
      if fine and copper == false then cost = math.ceil(cost / 100) * 100 end
    end
    return cost, itemID
  end
  -- For one auction's own deposit, kept on its note (A.Posted): what its
  -- sale's mail brings back.
  MM.DepositOf = DepositOf

  -- Deposits waiting for their auction. A post's deposit is worked out at
  -- the hook and held here; it is added to the record (MM.NoteDeposit) only
  -- when the game says an auction was made (AUCTION_HOUSE_AUCTION_CREATED,
  -- MM.DepositCreated), the oldest waiting one for that item first, so
  -- several posts in a row each count once. One the game asks the player
  -- about first (AUCTION_HOUSE_POST_WARNING) waits as a question: no
  -- auction is credited to it until the confirm. Dropped, never counted:
  -- a question when a newer post is made (it was answered no), a post the
  -- game reports an error for, anything older than PENDING_AGE seconds, and
  -- all of them when the auction house closes. At most PENDING_MAX, in
  -- parallel arrays reused for the session: nothing is built per post.
  local PENDING_MAX, PENDING_AGE, FAIL_WINDOW = 16, 30, 5
  local qCost, qItem, qAt, qAsk = {}, {}, {}, {}
  local qN = 0
  -- A warning or error, by its frame's time (GetTime holds still through a
  -- frame): raised inside PostItem / PostCommodity, it is claimed by that
  -- call's hook in the same frame; one that arrives later is matched to the
  -- post before it the next time the queue is used (Settle).
  local warnedAt, failedAt = false, false

  local function Now() return type(GetTime) == "function" and GetTime() or 0 end

  local function QRemove(i)
    for j = i, qN - 1 do
      qCost[j], qItem[j], qAt[j], qAsk[j] = qCost[j + 1], qItem[j + 1], qAt[j + 1], qAsk[j + 1]
    end
    qN = qN - 1
  end

  local function QPush(cost, itemID, asking, now)
    if qN >= PENDING_MAX then QRemove(1) end
    qN = qN + 1
    qCost[qN], qItem[qN], qAt[qN], qAsk[qN] = cost, itemID or false, now, asking == true
  end

  -- Signals from an earlier frame settled against the posts made before
  -- them, and anything too old dropped.
  local function Settle(now)
    if warnedAt and warnedAt ~= now then
      for i = qN, 1, -1 do
        if qAt[i] <= warnedAt then qAsk[i] = true break end
      end
      warnedAt = false
    end
    if failedAt and failedAt ~= now then
      for i = qN, 1, -1 do
        if qAt[i] <= failedAt then
          if not qAsk[i] and failedAt - qAt[i] <= FAIL_WINDOW then QRemove(i) end
          break
        end
      end
      failedAt = false
    end
    local i = 1
    while i <= qN do
      if now - qAt[i] > PENDING_AGE or now < qAt[i] then QRemove(i) else i = i + 1 end
    end
  end

  function MM.PostWarned() warnedAt = Now() end
  function MM.PostFailed() failedAt = Now() end
  function MM.PostsClosed() qN, warnedAt, failedAt = 0, false, false end

  -- PostItem / PostCommodity's hook: the post's deposit, waiting.
  local function PostMade(commodity, location, duration, quantity)
    local now = Now()
    local asked, failed = warnedAt == now, failedAt == now
    if asked then warnedAt = false end
    if failed then failedAt = false end
    Settle(now)
    -- A question still standing was answered no: this is a new post.
    local i = 1
    while i <= qN do
      if qAsk[i] then QRemove(i) else i = i + 1 end
    end
    if failed then return end
    local cost, itemID = DepositOf(commodity, location, duration, quantity)
    if cost then QPush(cost, itemID, asked, now) end
  end

  -- ConfirmPostItem / ConfirmPostCommodity's hook: the question answered
  -- yes, its deposit waiting for the auction from now. Where no question
  -- was seen, a post of the same item and deposit already waiting is this
  -- one, so it is not held twice.
  local function PostConfirmed(commodity, location, duration, quantity)
    local now = Now()
    Settle(now)
    local cost, itemID = DepositOf(commodity, location, duration, quantity)
    for i = qN, 1, -1 do
      if qAsk[i] then
        qAsk[i], qAt[i] = false, now
        if cost then qCost[i], qItem[i] = cost, itemID or false end
        return
      end
    end
    if not cost then return end
    for i = qN, 1, -1 do
      if qCost[i] == cost and qItem[i] == (itemID or false) then
        qAt[i] = now
        return
      end
    end
    QPush(cost, itemID, false, now)
  end

  -- An auction the game made: the oldest deposit waiting for its item (or
  -- the oldest waiting, where the game cannot say which item), counted.
  function MM.DepositCreated(itemID)
    Settle(Now())
    itemID = tonumber(itemID)
    for i = 1, qN do
      if not qAsk[i] and (not itemID or qItem[i] == itemID) then
        local cost = qCost[i]
        QRemove(i)
        if MM.NoteDeposit then MM.NoteDeposit(cost) end
        return
      end
    end
  end

  -- Each also tells 2g what was posted and what is asked for it (A.Posted),
  -- for the auction's row when it sells, runs out or is canceled: an item's
  -- bid and buyout, a commodity's price each.
  local function Asked(commodity, location, quantity, bid, buyout, duration)
    local A = MM.Auctions
    if A and A.Posted then pcall(A.Posted, commodity, location, quantity, bid, buyout, duration) end
  end
  local function ItemPosted(location, duration, quantity, bid, buyout)
    pcall(Posted, location)
    pcall(PostMade, false, location, duration, quantity)
    Asked(false, location, quantity, bid, buyout, duration)
  end
  local function CommodityPosted(location, duration, quantity, unitPrice)
    pcall(Posted, location)
    pcall(PostMade, true, location, duration, quantity)
    Asked(true, location, quantity, unitPrice, nil, duration)
  end
  local function ItemConfirmed(location, duration, quantity, bid, buyout)
    pcall(PostConfirmed, false, location, duration, quantity)
    Asked(false, location, quantity, bid, buyout, duration)
  end
  local function CommodityConfirmed(location, duration, quantity, unitPrice)
    pcall(PostConfirmed, true, location, duration, quantity)
    Asked(true, location, quantity, unitPrice, nil, duration)
  end

  -- What is bought and canceled, heard the same way for 2g (MM.Auctions):
  -- post-hooks that read their arguments and return, each behind a pcall,
  -- so nothing of Postbox's can stand in the way of the call it follows.
  local function BidPlaced(auctionID, amount)
    local A = MM.Auctions
    if A and A.BidPlaced then pcall(A.BidPlaced, auctionID, amount) end
  end
  local function CommodityAsked(itemID, quantity)
    local A = MM.Auctions
    if A and A.CommodityAsked then pcall(A.CommodityAsked, itemID, quantity) end
  end
  local function CancelPlaced(auctionID)
    local A = MM.Auctions
    if A and A.CancelPlaced then pcall(A.CancelPlaced, auctionID) end
  end

  -- Hooked once, the first time the auction house opens: nothing is hooked
  -- for a player who never uses it.
  local hooked = false
  function MM.WatchPosts()
    if hooked then return end
    local house = C_AuctionHouse
    if type(house) ~= "table" or type(hooksecurefunc) ~= "function" then return end
    hooked = true
    if type(house.PostItem) == "function" then hooksecurefunc(house, "PostItem", ItemPosted) end
    if type(house.PostCommodity) == "function" then hooksecurefunc(house, "PostCommodity", CommodityPosted) end
    if type(house.ConfirmPostItem) == "function" then hooksecurefunc(house, "ConfirmPostItem", ItemConfirmed) end
    if type(house.ConfirmPostCommodity) == "function" then
      hooksecurefunc(house, "ConfirmPostCommodity", CommodityConfirmed)
    end
    if type(house.PlaceBid) == "function" then hooksecurefunc(house, "PlaceBid", BidPlaced) end
    if type(house.StartCommoditiesPurchase) == "function" then
      hooksecurefunc(house, "StartCommoditiesPurchase", CommodityAsked)
    end
    if type(house.ConfirmCommoditiesPurchase) == "function" then
      hooksecurefunc(house, "ConfirmCommoditiesPurchase", CommodityAsked)
    end
    if type(house.CancelAuction) == "function" then hooksecurefunc(house, "CancelAuction", CancelPlaced) end
  end

  -- An auction the client says was made (AUCTION_HOUSE_AUCTION_CREATED):
  -- its item, where the client can say what it was. Returns the item's id
  -- (for its deposit, MM.DepositCreated) and the auction's link where the
  -- game gave one (its name is the one the auction's mail will say: a
  -- Forever suffix, "of Shadow Wrath", is in it and not in the id's name;
  -- 2g's A.Created), or nil.
  function MM.PostCreated(auctionID)
    local house, api = C_AuctionHouse, C_Item
    if type(house) ~= "table" or type(house.GetAuctionInfoByID) ~= "function" then return end
    local ok, info = pcall(house.GetAuctionInfoByID, auctionID)
    local key = ok and type(info) == "table" and info.itemKey or nil
    local itemID = type(key) == "table" and tonumber(key.itemID) or nil
    if not itemID then return end
    local link = type(info.itemLink) == "string" and info.itemLink or nil
    local name = link and link:match("|h%[(.-)%]|h") or nil
    if not name and type(api) == "table" and type(api.GetItemNameByID) == "function" then
      local got, n = pcall(api.GetItemNameByID, itemID)
      if got then name = n end
    end
    Note(itemID, name)
    return itemID, link
  end

  -- An item name -> the id of the item this character (else any on the
  -- account) last put up for auction under exactly that name, and the icon
  -- noted with it where one was (nil for a note without one), or nil.
  function MM.PostedItem(itemName)
    if type(itemName) ~= "string" or itemName == "" then return nil end
    local own = Posts(false)
    local note = own and own[itemName]
    if type(note) == "table" and tonumber(note.i) then return tonumber(note.i), tonumber(note.c) end
    local root = ns.Store and ns.Store.Get and ns.Store.Get("auctionPosts")
    if type(root) ~= "table" then return nil end
    for _, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for _, list in pairs(byRealm) do
          note = type(list) == "table" and list[itemName]
          if type(note) == "table" and tonumber(note.i) then return tonumber(note.i), tonumber(note.c) end
        end
      end
    end
    return nil
  end

  -- MM.PostedItem's answer for a name, held for the rows of mail on its way
  -- (3b, PendingIcon), which ask on every refresh: the walk over the
  -- account's notes is made once per name, not per row per refresh. One
  -- entry per name asked (its id, or false), at most MEMO_MAX, all dropped
  -- when a note is written or pruned (postsGen) or the bound is reached.
  local MEMO_MAX = 64
  local memo = { id = {}, icon = {}, n = 0, gen = -1 }
  function MM.PostedItemHeld(itemName)
    if type(itemName) ~= "string" or itemName == "" then return nil end
    local ids, icons = memo.id, memo.icon
    if memo.gen ~= postsGen or (memo.n >= MEMO_MAX and ids[itemName] == nil) then
      for key in pairs(ids) do ids[key] = nil end
      for key in pairs(icons) do icons[key] = nil end
      memo.n, memo.gen = 0, postsGen
    end
    local id = ids[itemName]
    if id == nil then
      local got, icon = MM.PostedItem(itemName)
      id = got or false
      ids[itemName], icons[itemName] = id, icon or false
      memo.n = memo.n + 1
    end
    return id or nil, icons[itemName] or nil
  end

  -- Every character's notes pruned (at login, with History), a character
  -- left with none dropped.
  function MM.PrunePosts()
    local root = ns.Store and ns.Store.Get and ns.Store.Get("auctionPosts")
    if type(root) ~= "table" then return end
    postsGen = postsGen + 1
    local now = time()
    for realm, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for name, list in pairs(byRealm) do
          if type(list) == "table" then Prune(list, now) end
          if type(list) ~= "table" or next(list) == nil then byRealm[name] = nil end
        end
        if next(byRealm) == nil then root[realm] = nil end
      end
    end
  end

  function MM.PostsGen() return postsGen end
end

-------------------------------------------------------------
-- 2f. Deposits paid
--
-- What posting auctions cost, for the options' 7-day card (MM.Week): no mail
-- ever says it. Each post's deposit (2e's hooks: the game's own answer for
-- that item, duration and quantity, held until the game says the auction
-- was made) is added to the hour it was paid in,
-- per character, at the root `auctionDeposits`, realm -> name -> a list of
-- hour, copper pairs, oldest first (hour = time / 3600, whole), and `s`, when
-- the record began (at the root for the account, set at login; in a list,
-- when that character's first deposit began it): the week reaches back past
-- the earlier, and the card says its deposits count from then. Not tied to any auction: "paid in the last
-- seven days" is a plain sum. Kept DEPOSITS_KEEP hours (a day more than
-- the week), so a list never holds more than that many pairs however many
-- auctions are posted. Written only while History is kept, and emptied with
-- it ("Never"); pruned at login with History.
-------------------------------------------------------------
do
  local HOUR, DEPOSITS_KEEP = 3600, 8 * 24

  local function Deposits(create)
    local realm, name = Me()
    if not (realm and name) then return nil end
    local root
    if create then
      root = ns.Store.EnsurePath("auctionDeposits")
    else
      root = ns.Store and ns.Store.Get and ns.Store.Get("auctionDeposits")
    end
    if type(root) ~= "table" then return nil end
    local byRealm = root[realm]
    if type(byRealm) ~= "table" then
      if not create then return nil end
      byRealm = {}
      root[realm] = byRealm
    end
    local list = byRealm[name]
    if type(list) ~= "table" then
      if not create then return nil end
      list = { s = time() }
      byRealm[name] = list
    end
    return list
  end

  -- Pairs older than DEPOSITS_KEEP hours dropped, the rest moved down.
  local function Prune(list, now)
    local keep = math.floor(now / HOUR) - DEPOSITS_KEEP
    local n, first = #list, 1
    while first < n and (tonumber(list[first]) or 0) < keep do first = first + 2 end
    if first == 1 then return end
    local j = 1
    for i = first, n do
      list[j] = list[i]
      j = j + 1
    end
    for i = j, n do list[i] = nil end
  end

  -- `copper` paid as a deposit, now.
  function MM.NoteDeposit(copper)
    copper = tonumber(copper)
    if not copper or copper <= 0 or HistoryKeep() <= 0 then return end
    local list = Deposits(true)
    if not list then return end
    local now = time()
    local h, n = math.floor(now / HOUR), #list
    if n >= 2 and list[n - 1] == h then
      list[n] = (tonumber(list[n]) or 0) + copper
    else
      list[n + 1], list[n + 2] = h, copper
    end
    Prune(list, now)
    MM.recordWrites = MM.recordWrites + 1
  end

  -- At login: every character's record pruned, and the record begun (`s` at
  -- the root, beside the realms) where it has not been, so deposits count
  -- from this account's first run of this; with History off, none kept. No
  -- character's record is made here: one is begun by its first deposit.
  function MM.PruneDeposits()
    local root = ns.Store and ns.Store.Get and ns.Store.Get("auctionDeposits")
    if HistoryKeep() <= 0 then
      if type(root) == "table" then
        for realm in pairs(root) do root[realm] = nil end
      end
      return
    end
    root = ns.Store.EnsurePath("auctionDeposits")
    if type(root) ~= "table" then return end
    if not tonumber(root.s) then root.s = time() end
    local now = time()
    for _, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for _, list in pairs(byRealm) do
          if type(list) == "table" then Prune(list, now) end
        end
      end
    end
  end
end

-------------------------------------------------------------
-- 2g. Auctions as they happen
--
-- Every auction this character wins, sells, cancels or lets run out sends
-- one mail, and the game says so as it happens, wherever the player is. Each
-- is noted then, in `mailWatch[realm][name].pending`, oldest first: one
-- entry an auction, which the tally counts as one mail (Status) and Mail
-- Memory lists as the mail it will be (3b). An entry:
--   k     "bought", "sold", "canceled" or "expired", the Mail tab's kinds
--         (s42 ah2: or a bid's, "outbid" or "bid", MM.Bids: no outcome
--         the Mail tab names, the auction house's letter)
--   t     when it was noted
--   item  the item's name, as the game wrote it (set later where the game
--         had not loaded it: A.Name)
--   i, l  its id and its link, where the game gave them; c, its own icon
--         where its id's is another (2e)
--   n     how many, where more than one and known
--   m     copper: what a won auction cost, or what a sold one asked (its
--         buyout: the mail holds that less the house's cut, plus the
--         deposit returned)
--   d, x  a sold one's deposit (copper) and the house's cut (per cent),
--         where its posting said them (A.Rate): its row then says the gold
--         its mail will hold (A.Net)
--   a     the auction's id, where the game gave one
--   s     which signals have said it (SRC, added up)
--   gl    s42 R03: a sale's, when its gold lands, as the auction house's own
--         list of this character's auctions gave it (MM.Owned's O.Lands,
--         MM.SaleLands); unset, its notice's time and SALE_LANDS
--   j     s45, WoW Forever: a sale whose gold joins a mail told of already,
--         so it is no mail of its own (A.Joins): true, a sale noted before it;
--         2, a mail the last visit left in the box
--
-- Heard, never asked for: the game's own events, and post-hooks
-- (hooksecurefunc) on the calls that place a bid, buy a commodity, cancel
-- and post, which say what the events leave out. Whoever makes the call,
-- the game's own window or another addon's, it is the one call. Nothing is
-- replaced or wrapped, nothing of another addon's is read, and no request
-- is sent.
--
-- One auction can be said twice: a purchase by its completed event and by
-- the auction house's notice, a commodity purchase by two events, an expiry
-- by its event and its notice. AUCTION_CANCELED is no outcome of its own:
-- the game sends it as any auction leaves the list, beside each sale of this
-- character's (seen on Forever: every sale, the same id, the same second),
-- so it says a cancel only where this character's cancel was heard (A.Ended).
-- Two signals are one auction when they carry
-- one auction id and are not the same signal again (the same one again
-- within SAME seconds is an echo; later it is another part of that auction
-- selling), or when neither denies the other within PAIR seconds: the same
-- outcome, the same item where both name one, different auctions' ids in
-- neither, and not the same signal twice. So no auction is counted twice
-- whichever signals arrive, in whichever order.
--
-- Bounded: PENDING_MAX entries a character; past that the oldest is let go
-- and counted on (`pendingMore`, `pendingMoreAt`), so the count stays every
-- auction noted, and what it was is kept in its item's tally (`over`, A.Over:
-- a few numbers an item, never a record a mail). A visit to the mailbox
-- settles them (A.Settle): the record of the visit takes their place.
--
-- Beside them, `up`: this character's auctions as they were posted, by
-- auction id (the item, how many, the price asked; for an item's, its own
-- deposit `d` and, on Forever, its house `h`), so a sale, an expiry or
-- a cancel can say what the game's signal does not. At most UP_MAX, each
-- dropped when its auction ends or UP_KEEP after it was posted. (s42 ah2:
-- `o`, a note the auction house's own list made for an auction posted
-- elsewhere, MM.Owned's Price.)
-------------------------------------------------------------
MM.Auctions = {}
do
  local A = MM.Auctions
  local PENDING_MAX, UNLISTED_MAX = 100, 100
  local PAIR, SAME = 30, 2
  local UP_MAX, UP_KEEP = 200, AUCTION_LONGEST + DAY
  -- What the hooks heard waits this long, in seconds, for its event.
  local INTENT_AGE = 60
  -- (`list`: the auction house's list of this character's bids, MM.Bids.)
  local SRC = { event = 1, notice = 2, commodity = 4, list = 8 }
  A.SRC = SRC

  local function Now() return type(GetTime) == "function" and GetTime() or 0 end

  -- A number the game gave, or nil: never a secret value, which cannot be
  -- compared or kept.
  local function Num(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    return tonumber(v)
  end

  local function Text(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    if type(v) ~= "string" or v == "" then return nil end
    return v
  end

  -- s42 ah F11: the delivery delays the auction house announces for a
  -- purchase's and a cancel's mail (AUCTION_HOUSE_ITEM_DELIVERY_DELAY_UPDATE),
  -- in seconds; 0, the normal case, where it said none or never spoke.
  -- Only a delay up to a sale's hour is believed: anything else is read as
  -- none, and the note counts at once, as before.
  A.delay = { bought = 0, canceled = 0 }
  function A.Delay(bought, canceled)
    local d = A.delay
    bought, canceled = Num(bought), Num(canceled)
    d.bought = (bought and bought > 0 and bought <= MM.SALE_LANDS) and bought or 0
    d.canceled = (canceled and canceled > 0 and canceled <= MM.SALE_LANDS) and canceled or 0
  end

  local function Has(sources, src)
    return math.floor((tonumber(sources) or 0) / src) % 2 == 1
  end

  -- A link's name, without the quality mark the game writes into it.
  local function LinkName(link)
    local name = type(link) == "string" and link:match("|h%[(.-)%]|h") or nil
    if name then name = name:gsub("%s*|A:.-|a", "") end
    if name == "" then return nil end
    return name
  end

  local function NameOfID(itemID)
    local api = C_Item
    if not itemID or type(api) ~= "table" or type(api.GetItemNameByID) ~= "function" then return nil end
    local ok, name = pcall(api.GetItemNameByID, itemID)
    return ok and Text(name) or nil
  end

  -- p -> the entry's item name: its own, or, where the game had not loaded
  -- the item when it was noted, asked again by its link or id and kept.
  function A.Name(p)
    local item = p.item
    if type(item) == "string" and item ~= "" then return item end
    local name = LinkName(p.l) or NameOfID(tonumber(p.i))
    if name then p.item = name end
    return name
  end

  -- p -> the bag slots its mail takes: one, or as many stacks as its count
  -- makes where the game says how many of the item stack.
  function A.Slots(p)
    local n, id = tonumber(p.n) or 1, tonumber(p.i)
    local api = C_Item
    if n <= 1 or not id or type(api) ~= "table" or type(api.GetItemMaxStackSizeByID) ~= "function" then return 1 end
    local ok, stack = pcall(api.GetItemMaxStackSizeByID, id)
    stack = ok and Num(stack) or nil
    if not stack or stack < 1 or n <= stack then return 1 end
    return math.ceil(n / stack)
  end

  -- A name as the game wrote it, bare: no color, no texture or atlas (a
  -- crafting reagent's name carries its quality's atlas in some of the
  -- game's strings and not in others, "Light's Potential |A:...|a"), no
  -- space at either end. Asked only when two names are compared.
  local function Bare(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("|A:.-|a", ""):gsub("|T.-|t", ""):gsub("|c[nN].-:", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    name = name:match("^%s*(.-)%s*$")
    if name == "" then return nil end
    return name
  end

  -- Whether an entry and a signal can be one auction's, by their items:
  -- the ids where both have one, else the names, bare, where both have
  -- one; with nothing to compare, nothing denies it.
  local function SameItem(e, itemID, name)
    local id = tonumber(e.i)
    if itemID and id then return itemID == id end
    local item = A.Name(e)
    if name and item then return Bare(name) == Bare(item) end
    return true
  end

  -- Whether a sale's note and a sale's signal are one item's by what both
  -- name (the ids, else the bare names); with nothing to compare, not.
  local function SameSoldItem(e, itemID, name)
    local id = tonumber(e.i)
    if itemID and id then return itemID == id end
    local item = A.Name(e)
    if name and item then return Bare(name) == Bare(item) end
    return false
  end

  -- What a signal knows, onto an entry that lacks it.
  local function Fill(e, src, auctionID, itemID, name, qty, money, link, deposit, rate)
    local grew = false
    if deposit and rate and not e.x then
      e.d, e.x = deposit, rate
      grew = true
    end
    if not Has(e.s, src) then e.s = (tonumber(e.s) or 0) + src end
    if auctionID and not e.a then e.a = auctionID end
    if itemID and not e.i then e.i = itemID end
    if link and not e.l then e.l = link end
    if name and not (type(e.item) == "string" and e.item ~= "") then
      e.item = name
      grew = true
    end
    if qty and qty > 1 and not e.n then
      e.n = qty
      grew = true
    end
    if money and money > 0 and not e.m then
      e.m = money
      grew = true
    end
    return grew
  end

  -- s45. The game puts a stackable's sales in one mail an item and price:
  -- gold that lands while a mail of that item at that price is still in the
  -- box is added to it, and once that one is taken the next starts a new one
  -- (measured on WoW Forever, on 333 such mails: 330 so, the other three
  -- taken as they landed). s51: Retail by the same rule. Blizzard's preview
  -- of its auction house (8.3, October 2019) says the mail of sold auctions
  -- of one item at one price is made one; until then one saved box with
  -- three such mails side by side had it left out. The count there keeps
  -- its "+" (MM.MailKnown).
  -- mails (a box's record), item, each -> whether a sale mail of that item at
  -- that price is in it: its gold is the price of its count less the house's
  -- cut, and the deposit back, a small part of it.
  local function InBox(mails, item, each)
    if type(mails) ~= "table" or not item then return false end
    for i = 1, #mails do
      local mail = mails[i]
      if mail.kind == "sold" and A.SubjectItem(mail.subject) == item then
        local gross = each * A.QtyOf(mail.subject)
        local over = (tonumber(mail.money) or 0) - (gross - math.floor(gross * A.CUT / 100))
        if over >= 0 and over <= gross / 100 then return true end
      end
    end
    return false
  end

  -- pending, i, mails -> pending[i]'s `j`: true where a sale noted before it
  -- is of its item and price, 2 where the box's record holds that mail, else
  -- nil. Asked as a sale is noted, and again as a visit ends.
  function A.Joins(pending, i, mails)
    local e = pending[i]
    local id, each = tonumber(e.i), e.each
    if e.k ~= "sold" or not id or type(each) ~= "number" then return nil end
    for k = 1, i - 1 do
      local o = pending[k]
      if o.k == "sold" and o.each == each and tonumber(o.i) == id then return true end
    end
    return InBox(mails, A.Name(e), each) and 2 or nil
  end

  -- One signal that an auction of this character's ended in mail: the
  -- entry it is noted in, a new one or the one another signal already made
  -- for that auction (above), and whether it is new. Nil while Mail Memory
  -- is off.
  local function Note(kind, src, auctionID, itemID, name, qty, money, link, deposit, rate, each)
    if not MemoryEnabled() then return nil end
    local realm, who = Me()
    local watch = WatchFor(realm, who, true)
    if not watch then return nil end
    if type(watch.pending) ~= "table" then watch.pending = {} end
    local pending = watch.pending
    local now = time()
    if auctionID and auctionID <= 0 then auctionID = nil end
    if qty and qty <= 1 then qty = nil end
    -- s42 ah: this character's auction ended where it was heard: its end
    -- says nothing unheard any more (MM.Owned, Uncounted).
    if auctionID and kind ~= "bought" then MM.Owned.Heard(watch, auctionID) end
    -- s43: an auction noted as ended (A.NoteEnded, from the auction house's
    -- list) whose own notice comes after all: one auction, one mail, and the
    -- notice says what it is. The ended note is let go and the notice noted
    -- as if it had come alone (a sale on its way from now, joined and
    -- settled as any), keeping the item the ended note knew. Its end was
    -- taken away when it was noted (Heard): nothing of MM.Owned's to undo.
    local was
    if auctionID and (kind == "sold" or kind == "expired" or kind == "canceled") then
      for i = #pending, 1, -1 do
        if pending[i].k == "ended" and pending[i].a == auctionID then
          was = table.remove(pending, i)
          CharactersChanged()
          break
        end
      end
    end
    local found
    if auctionID then
      for i = #pending, 1, -1 do
        local e = pending[i]
        if e.k == kind and e.a == auctionID then
          if not Has(e.s, src) or now - (tonumber(e.t) or 0) <= SAME then found = e end
          break
        end
      end
    end
    if not found then
      for i = #pending, 1, -1 do
        local e = pending[i]
        if now - (tonumber(e.t) or 0) > PAIR then break end
        if e.k == kind and not Has(e.s, src) and not (auctionID and e.a and e.a ~= auctionID)
            and SameItem(e, itemID, name) then
          found = e
          break
        end
      end
    end
    if found then
      -- Said already: what this signal adds is shown, and nothing counted.
      if Fill(found, src, auctionID, itemID, name, qty, money, link, deposit, rate) and MM.Refresh then MM.Refresh() end
      return found, false
    end
    -- s42: a commodity sells part by part, a notice a part. The game sends
    -- one mail a buyer's purchase: one purchase that empties several
    -- auctions of an item (or several parts of one) sends its notices
    -- within seconds and its gold in one mail; another buyer's purchase,
    -- minutes later, is a mail of its own. So a sold notice joins a sale
    -- noted and still on its way only within PAIR seconds of that note's
    -- newest part (`ft`, else its own time): the same auction (its id), or
    -- for a commodity's sale another auction of its item. Then one mail is
    -- counted, `f` the parts, `ft` the newest one's time, and the count
    -- says "N+" from when its gold lands while the note stands
    -- (LivePendingCount's third value), as how the parts were bought is
    -- not known. Later than that, it is a
    -- sale of its own: a note, a mail. Across auctions only by the item's
    -- id (two items can share a name, a reagent's qualities); by its name
    -- only where one of the two has no auction id. `each` false: a stack
    -- whose parts were asked at different prices each (A.Sold).
    -- (s45: two prices are two mails, never joined.)
    if kind == "sold" then
      local apart = each or nil
      for i = #pending, 1, -1 do
        local e = pending[i]
        if e.k == "sold" and now - (tonumber(e.ft) or tonumber(e.t) or 0) <= PAIR
            and MM.OnItsWay(e, now) and not (apart and tonumber(e.each) and e.each ~= apart)
            and ((auctionID and e.a == auctionID)
            or (e.each ~= nil and ((itemID and tonumber(e.i) == itemID)
              or (not (auctionID and e.a) and SameSoldItem(e, itemID, name))))) then
          -- (s42 R03: in parts, its gold's time is the notices' hour again,
          -- O.Lands: still on its way, so still in no count.)
          e.f, e.ft, e.gl = (tonumber(e.f) or 1) + 1, now, nil
          Fill(e, src, auctionID, itemID, name, nil, nil, link, nil, nil)
          CharactersChanged()
          if MM.Refresh then MM.Refresh() end
          return e, false
        end
      end
    end
    local entry = { k = kind, t = now, s = 0 }
    Fill(entry, src, auctionID, itemID, name, qty, money, link, deposit, rate)
    -- (The item an ended note of this auction knew, above, where the notice
    -- did not say it.)
    if was then
      if not entry.i then entry.i = tonumber(was.i) end
      if not entry.l then entry.l = was.l end
      if not (type(entry.item) == "string" and entry.item ~= "") then entry.item = A.Name(was) end
    end
    -- The item's id, and its own icon where one was noted, where this
    -- account put it up for auction (2e): its row's icon (PendingIcon) then
    -- needs no asking by name.
    if not entry.i and entry.item then
      local id, icon = MM.PostedItem(entry.item)
      if id then entry.i, entry.c = id, icon end
    end
    if kind == "sold" and each then entry.each = each end
    if #pending >= PENDING_MAX then
      local gone = table.remove(pending, 1)
      -- (s45: one that is no mail of its own is let go uncounted.)
      if gone and gone.j then gone = nil end
      if gone then
        watch.pendingMore = (tonumber(watch.pendingMore) or 0) + 1
        watch.pendingMoreAt = math.max(tonumber(watch.pendingMoreAt) or 0, tonumber(gone.t) or 0)
        -- What it was stays told, in its item's tally (A.Over).
        A.Over(watch, gone)
        -- A sale whose gold has not landed is on its way, not yet counted
        -- (LivePendingCount).
        if MM.OnItsWay(gone, now) then
          watch.pendingMoreWay = (tonumber(watch.pendingMoreWay) or 0) + 1
          watch.pendingMoreWayAt = math.max(tonumber(watch.pendingMoreWayAt) or 0, tonumber(gone.t) or 0)
        end
      end
    end
    -- s42 ah F11: a purchase's or a cancel's mail the auction house said
    -- it holds back a while (A.Delay) lands then (MM.Waits).
    local wait = (kind == "bought" or kind == "canceled") and A.delay[kind] or 0
    if wait > 0 then entry.lt = now + wait end
    pending[#pending + 1] = entry
    if entry.each then
      local box = StoredSnapshot()
      entry.j = A.Joins(pending, #pending, box and box.mails)
    end
    CharactersChanged()
    -- s46: worked out, not said by the game: what this note marked as new
    -- goes with it, should the auction house's list say otherwise (A.ListSays).
    local guess = kind == "ended" or (kind == "canceled" and src == SRC.notice)
    if guess and not watch.newAt then entry.na = 1 end
    NoteArrival(realm, who)
    -- A sale is new mail when its gold lands (MM.OnItsWay, Arrived), not at
    -- its notice; every other outcome's mail comes at once, or when its
    -- delay is over (Arrived).
    -- (s43: an auction noted as ended, A.NoteEnded, marks nothing: its mail
    -- came while nobody heard, as its count read before it said.)
    local snap = StoredSnapshot()
    if snap and kind ~= "sold" and kind ~= "ended" and not entry.lt then
      if guess and not snap.newSince then entry.nw = 1 end
      snap.newSince = true
    end
    if MM.Refresh then MM.Refresh() end
    return entry, true
  end

  -- s43 AH Ended. auctionID, itemID, endAt, lt: one of this character's
  -- auctions of one item that ended and was heard by no notice (MM.Owned:
  -- counted at its end's hour, or gone from the auction house's whole
  -- list), noted as the mail it is: kind "ended" (sold or ran out, not
  -- known which), its item, its id (so nothing counts it twice, and its end
  -- is taken away), `te` its end, from which it lives as mail does, and
  -- `lt` where its mail may still be an hour off (MM.Waits).
  function A.NoteEnded(auctionID, itemID, endAt, lt)
    auctionID, itemID, endAt = tonumber(auctionID), tonumber(itemID), tonumber(endAt)
    if not (auctionID and auctionID > 0 and itemID and itemID > 0 and endAt) then return nil end
    local entry, new = Note("ended", SRC.list, auctionID, itemID, NameOfID(itemID))
    if entry and new then
      entry.te = endAt
      if lt then entry.lt = lt end
      -- Known arrived no later than its end's hour (the watch's newAt).
      local realm, who = Me()
      local watch = WatchFor(realm, who, false)
      local at = endAt + MM.SALE_LANDS
      if watch and tonumber(watch.newAt) and at < watch.newAt then watch.newAt = at end
    end
    return entry, new
  end

  -- s42 ah2: a bid's mail (MM.Bids): "outbid", the bid back, or "bid", an
  -- auction that ended with this character's bid on it unheard (the item,
  -- or the bid back). Noted as every outcome is, by its auction's id, so a
  -- notice and the list saying one bid's mail are one mail.
  -- `name`: the notice's, where one said it (a link gives the name in it).
  function A.NoteBid(kind, src, auctionID, itemID, money, name)
    name = Text(name)
    if name and name:find("|Hitem:", 1, true) then name = LinkName(name) end
    return Note(kind, src, auctionID, itemID, name or NameOfID(itemID), nil, money, nil)
  end

  ---------------------------------------------------------
  -- What the hooks heard, for the event that follows: session only, in
  -- tables made once.
  ---------------------------------------------------------
  -- RING: a cancel of many auctions at once (an addon's "cancel all")
  -- calls CancelAuction for each before the first AUCTION_CANCELED comes,
  -- so the ring holds as many as one such run; past it the oldest go.
  local RING = 32
  -- s45: how long a cancel waits for the game's own word of it (A.CancelsDue).
  local CANCEL_WAIT = 3
  -- The last bids placed and auctions canceled, by auction id.
  local function NewRing()
    local ring = { at = 0 }
    for i = 1, RING do ring[i] = { a = false, i = false, l = false, item = false, m = false, low = false, t = 0, w = 0, held = false, n = false, back = false, up = false } end
    return ring
  end
  local bids, cancels = NewRing(), NewRing()

  local function RingPut(ring, auctionID)
    for i = 1, RING do
      if ring[i].a == auctionID then return ring[i] end
    end
    ring.at = ring.at % RING + 1
    return ring[ring.at]
  end

  local function RingFind(ring, auctionID)
    if not auctionID then return nil end
    local now = Now()
    for i = 1, RING do
      local slot = ring[i]
      if slot.a == auctionID and now - slot.t <= INTENT_AGE and now >= slot.t then return slot end
    end
    return nil
  end

  -- auctionID -> what the game says of that auction now: its item's id and
  -- link, its buyout, and whether it answered at all.
  local function AuctionFacts(auctionID)
    local house = C_AuctionHouse
    if type(house) ~= "table" or type(house.GetAuctionInfoByID) ~= "function" then return nil, nil, nil, false end
    local ok, info = pcall(house.GetAuctionInfoByID, auctionID)
    if not ok or type(info) ~= "table" then return nil, nil, nil, false end
    local key = info.itemKey
    return type(key) == "table" and Num(key.itemID) or nil, Text(info.itemLink), Num(info.buyoutAmount), true
  end

  -- C_AuctionHouse.PlaceBid's hook: a bid or a buyout placed, by the game's
  -- window or any addon's. `low`: surely a bid under the buyout (or on an
  -- auction with none), whose mail comes only if it wins.
  function A.BidPlaced(auctionID, amount)
    auctionID, amount = Num(auctionID), Num(amount)
    if not auctionID then return end
    local itemID, link, buyout, answered = AuctionFacts(auctionID)
    local slot = RingPut(bids, auctionID)
    slot.a, slot.i, slot.l, slot.item = auctionID, itemID or false, link or false, LinkName(link) or false
    slot.m, slot.t = amount or false, Now()
    slot.low = answered and amount ~= nil and (buyout == nil or buyout <= 0 or amount < buyout) or false
  end

  -- C_AuctionHouse.CancelAuction's hook: which of this character's auctions
  -- is being canceled, while the game can still say what it is.
  -- (s46) `heard`: this session's cancels as /postbox debug says them: how
  -- many were placed, how often the game said AUCTION_CANCELED, how often
  -- for one placed here, and the id it said last.
  A.heard = { placed = 0, said = 0, ours = 0, id = "none" }
  function A.CancelPlaced(auctionID)
    auctionID = Num(auctionID)
    if not auctionID then return end
    A.heard.placed = A.heard.placed + 1
    local itemID, link = AuctionFacts(auctionID)
    local slot = RingPut(cancels, auctionID)
    slot.a, slot.i, slot.l, slot.item = auctionID, itemID or false, link or false, LinkName(link) or false
    slot.m, slot.low, slot.t = false, false, Now()
    slot.w, slot.held = time(), false
    slot.n, slot.back, slot.up = false, false, false
    C_Timer.After(CANCEL_WAIT, A.CancelsDue)
  end

  -- s45. The game's own word of a cancel (AUCTION_CANCELED with the auction's
  -- id) comes for an item's auction and not, on WoW Forever, for a
  -- stackable's. So a cancel placed that nothing said more of CANCEL_WAIT
  -- seconds on is noted by its placing: one mail, by its auction's id, so
  -- the event coming late is no second one (A.Ended lets the slot go).
  -- Not where a mailbox is open or was visited since (that visit lists its
  -- mail), nor where the auction house answered with an error
  -- (A.CancelFailed). One one-shot wait a cancel; the function is one for all.
  function A.CancelsDue()
    local now, state = Now(), MailboxState()
    local snap = StoredSnapshot()
    local seen = snap and tonumber(snap.seenAt) or 0
    for i = 1, RING do
      local slot = cancels[i]
      if slot.a and not slot.held and now - slot.t >= CANCEL_WAIT - 0.1 then
        if now - slot.t > INTENT_AGE or (state and state.mailboxOpen) or seen >= (slot.w or 0) then
          slot.a = false
        else
          A.Ended("canceled", SRC.notice, slot.a)
        end
      end
    end
  end

  -- The auction house reported an error: the oldest cancel still waiting is
  -- the one it answers, most likely, and only the game's event says it now.
  function A.CancelFailed()
    local now, first = Now(), nil
    for i = 1, RING do
      local slot = cancels[i]
      if slot.a and not slot.held and now - slot.t <= CANCEL_WAIT and (not first or slot.t < first.t) then first = slot end
    end
    if first then first.held = true end
  end

  -- A commodity purchase under way: what and how many (the hooks on
  -- StartCommoditiesPurchase and ConfirmCommoditiesPurchase), and the sum the
  -- game quoted for it (COMMODITY_PRICE_UPDATED).
  local buy = { i = false, n = false, m = false, t = 0 }

  function A.CommodityAsked(itemID, quantity)
    itemID, quantity = Num(itemID), Num(quantity)
    if not itemID then return end
    if buy.i ~= itemID or buy.n ~= (quantity or false) then buy.m = false end
    buy.i, buy.n, buy.t = itemID, quantity or false, Now()
  end

  function A.CommodityPrice(_, total)
    total = Num(total)
    local now = Now()
    if buy.i and total and total > 0 and now - buy.t <= INTENT_AGE and now >= buy.t then buy.m = total end
  end

  local function Buying()
    local now = Now()
    return buy.i and now - buy.t <= INTENT_AGE and now >= buy.t
  end

  -- The purchase under way has been said: it stands a few seconds more, for
  -- its other signal, and then answers for no later event.
  local function Bought()
    buy.t = math.min(buy.t, Now() - INTENT_AGE + 5)
  end

  -- AUCTION_HOUSE_PURCHASE_COMPLETED's auction is a bid this session placed
  -- under the buyout: no mail until it wins, and the auction house's notice
  -- says when.
  function A.OnlyBid(auctionID)
    local slot = RingFind(bids, Num(auctionID))
    return slot ~= nil and slot.low == true
  end

  -- AUCTION_HOUSE_PURCHASE_COMPLETED: an auction bought out. The game sends
  -- it for a commodity purchase too, which then is the purchase under way.
  function A.Bought(auctionID)
    auctionID = Num(auctionID)
    local slot = RingFind(bids, auctionID)
    if slot then
      if slot.low then return nil end
      local itemID, link, item, paid = slot.i or nil, slot.l or nil, slot.item or nil, slot.m or nil
      slot.a = false
      return Note("bought", SRC.event, auctionID, itemID, item or NameOfID(itemID), nil, paid, link)
    end
    if Buying() then
      local itemID, quantity, paid = buy.i, buy.n or nil, buy.m or nil
      Bought()
      return Note("bought", SRC.event, auctionID, itemID, NameOfID(itemID), quantity, paid, nil)
    end
    -- A purchase whose placing was not heard: one mail all the same.
    return Note("bought", SRC.event, auctionID)
  end

  -- COMMODITY_PURCHASE_SUCCEEDED: the commodity purchase under way went
  -- through.
  function A.CommodityBought()
    if Buying() then
      local itemID, quantity, paid = buy.i, buy.n or nil, buy.m or nil
      Bought()
      return Note("bought", SRC.commodity, nil, itemID, NameOfID(itemID), quantity, paid, nil)
    end
    return Note("bought", SRC.commodity)
  end

  -- The auction house's notice that an auction was won (by its id, for an
  -- item's) or a commodity bought (how many).
  -- A name that is a whole link gives its item's id and the name in it.
  function A.Won(name, auctionID, quantity)
    name = Text(name)
    local itemID = name and tonumber((name:match("|Hitem:(%d+)"))) or nil
    if itemID then name = LinkName(name) end
    return Note("bought", SRC.notice, Num(auctionID), itemID, name, Num(quantity))
  end

  ---------------------------------------------------------
  -- This character's auctions, as they were posted.
  ---------------------------------------------------------
  -- The posts the hooks heard, waiting for the game to say each auction was
  -- made: parallel arrays, reused. `left`: the auctions a post still has to
  -- make (an item posted five times is five auctions of one).
  local POSTS, POST_AGE = 8, 30
  -- `d`, `h`: an item's own deposit and house (A.Posted), or false. `e`:
  -- how long the post was listed for, in seconds (A.Listed).
  local posts = { n = 0, i = {}, q = {}, m = {}, u = {}, left = {}, t = {}, d = {}, h = {}, e = {} }

  local function PostDrop(k)
    local p = posts
    for j = k, p.n - 1 do
      p.i[j], p.q[j], p.m[j], p.u[j], p.left[j], p.t[j] = p.i[j + 1], p.q[j + 1], p.m[j + 1], p.u[j + 1], p.left[j + 1], p.t[j + 1]
      p.d[j], p.h[j], p.e[j] = p.d[j + 1], p.h[j + 1], p.e[j + 1]
    end
    p.n = p.n - 1
  end

  -- s42: a post's duration (the index PostItem and PostCommodity take, 1 to
  -- 3) -> how long it is listed, in seconds, as the client's own sell frame
  -- names it (AUCTION_DURATION_ONE/TWO/THREE: "12 Hours", "24 Hours", "48
  -- Hours" on Retail, "2 Hours", "8 Hours", "24 Hours" on Forever; the hours
  -- are the number in the client's own words, in any language). Where the
  -- client does not say, the longest any listing runs (AUCTION_LONGEST).
  local DURATION_NAMES = { "AUCTION_DURATION_ONE", "AUCTION_DURATION_TWO", "AUCTION_DURATION_THREE" }
  function A.Listed(duration)
    local key = DURATION_NAMES[tonumber(duration) or 0]
    local text = key and _G[key]
    local hours = type(text) == "string" and tonumber((text:match("(%d+)"))) or nil
    if hours and hours >= 1 and hours * 3600 <= AUCTION_LONGEST then return hours * 3600 end
    return AUCTION_LONGEST
  end
  -- The end of the auction A.Created last noted (its post's time + A.Listed),
  -- for the event's own handler (section 5); false where it noted none.
  A.lastEnd = false
  -- s43: and its item, where it is one of one item (else false).
  A.lastItem = false

  -- The auction house's cut of a sale, in per cent: 5 on Retail, at every
  -- house. On Forever, 5 at the Alliance and Horde houses and 15 at the
  -- neutral Blackwater houses (Booty Bay, Gadgetzan, Everlook), told by the
  -- auctioneer's faction as the post is made (A.House): `house` "f" or "n".
  -- Nil where it cannot be told.
  A.CUT, A.CUT_NEUTRAL = 5, 15
  function A.Rate(house)
    if not ns.IsForever then return A.CUT end
    if house == "f" then return A.CUT end
    if house == "n" then return A.CUT_NEUTRAL end
    return nil
  end

  -- Forever: the house the auction house open now is, by its auctioneer
  -- (the "npc" unit while the window is open): "f" for one of the Alliance
  -- or the Horde, "n" for one of neither (the Blackwater houses' goblins),
  -- false where the game cannot say. Retail: false, never asked.
  function A.House()
    if not ns.IsForever or type(UnitExists) ~= "function" or type(UnitFactionGroup) ~= "function" then return false end
    local secret = type(issecretvalue) == "function" and issecretvalue or nil
    local ok, here = pcall(UnitExists, "npc")
    if not ok or (secret and secret(here)) or not here then return false end
    local fine, faction = pcall(UnitFactionGroup, "npc")
    if not fine or (secret and secret(faction)) then return false end
    if faction == "Alliance" or faction == "Horde" then return "f" end
    if faction == nil or faction == "Neutral" then return "n" end
    return false
  end

  -- price, deposit, rate -> the gold a sale's mail holds: the price less the
  -- house's cut, rounded down to the copper, plus the deposit back; and that
  -- cut. As the game sums it (Blizzard's MailFrame: bid + deposit -
  -- consignment); the cut's rounding measured on Forever's sales.
  function A.Net(price, deposit, rate)
    local cut = math.floor(price * rate / 100)
    return price - cut + deposit, cut
  end

  -- e (an auction noted) -> the gold its sale's mail holds (A.Net), where
  -- its posting said the price, the deposit and the house; else nil: no
  -- sale, or an auction Postbox did not see posted (its price learned from
  -- the owned list, Price, says no deposit), or a house not told. Never the
  -- price alone: that is not what the mail holds.
  function A.NoteNet(e)
    local price, deposit, rate = tonumber(e.m), tonumber(e.d), tonumber(e.x)
    if e.k ~= "sold" or not (price and price > 0 and deposit and rate) then return nil end
    return (A.Net(price, deposit, rate))
  end

  -- PostItem / PostCommodity and their confirms (2e's hooks): the item, how
  -- many an auction and what is asked for it. A commodity is one auction of
  -- the whole quantity at a price each; an item is `quantity` auctions of
  -- one. An item's asking price is kept only where its sale can go for
  -- nothing else: a buyout, and no lower bid to win it by. With it, the
  -- deposit of one of its auctions, the game's own answer (the sale's mail
  -- brings back that auction's), and on Forever which house it is.
  function A.Posted(commodity, location, quantity, bid, buyout, duration)
    local api = C_Item
    if type(api) ~= "table" or type(location) ~= "table" or type(api.GetItemID) ~= "function" then return end
    local ok, itemID = pcall(api.GetItemID, location)
    itemID = ok and Num(itemID) or nil
    quantity, bid, buyout = Num(quantity) or 1, Num(bid), Num(buyout)
    if not itemID or quantity < 1 then return end
    local each, asked, unit, left
    if commodity then
      -- `bid` is the price of one here (PostCommodity's unitPrice).
      unit = (bid and bid > 0) and bid or false
      each, asked, left = quantity, unit and unit * quantity or false, 1
    else
      unit = false
      each, left = 1, quantity
      asked = (buyout and buyout > 0 and (not bid or bid <= 0 or bid >= buyout)) and buyout or false
    end
    local deposit, house = false, false
    if asked and not commodity then
      local cost = MM.DepositOf and MM.DepositOf(false, location, duration, 1)
      deposit = Num(cost) or false
      house = A.House()
    end
    local p, now = posts, Now()
    local listed = A.Listed(duration)
    -- The same post again (its confirm): it waits from now.
    for k = p.n, 1, -1 do
      if p.i[k] == itemID and p.q[k] == each and p.m[k] == asked and p.u[k] == unit and p.left[k] == left then
        p.t[k], p.e[k] = now, listed
        if deposit then p.d[k] = deposit end
        if house then p.h[k] = house end
        return
      end
    end
    if p.n >= POSTS then PostDrop(1) end
    local k = p.n + 1
    p.n = k
    p.i[k], p.q[k], p.m[k], p.u[k], p.left[k], p.t[k] = itemID, each, asked, unit, left, now
    p.d[k], p.h[k], p.e[k] = deposit, house, listed
  end

  function A.PostsClosed() posts.n = 0 end

  local function Up(create)
    local realm, who = Me()
    local watch = WatchFor(realm, who, create)
    if not watch then return nil end
    if type(watch.up) ~= "table" then
      if not create then return nil end
      watch.up = {}
    end
    return watch.up
  end

  -- AUCTION_HOUSE_AUCTION_CREATED: the auction the game made, noted by its
  -- id from the oldest post still waiting for its item (`itemID`: the item
  -- where the game could say it, 2e's MM.PostCreated; else the oldest
  -- waiting). Its name is the one in the auction's `link` where the game
  -- gave one, as its mail will name it (a Forever suffix is in the link and
  -- not in the id's name), else the id's.
  function A.Created(auctionID, itemID, link)
    A.lastEnd, A.lastItem = false, false
    auctionID, itemID = Num(auctionID), Num(itemID)
    local p, now = posts, Now()
    local k = 1
    while k <= p.n do
      if now - p.t[k] > POST_AGE or now < p.t[k] then PostDrop(k) else k = k + 1 end
    end
    local at
    for j = 1, p.n do
      if not itemID or p.i[j] == itemID then
        at = j
        break
      end
    end
    if not at or not auctionID or auctionID <= 0 or not MemoryEnabled() then return end
    local up = Up(true)
    if not up then return end
    local stamp = time()
    -- Bounded: the ones past their time dropped, then the oldest.
    local count, oldest, oldestAt = 0, nil, nil
    for id, note in pairs(up) do
      local t = type(note) == "table" and tonumber(note.t) or nil
      if not t or stamp - t > UP_KEEP then
        up[id] = nil
      else
        count = count + 1
        if not oldestAt or t < oldestAt then oldest, oldestAt = id, t end
      end
    end
    if count >= UP_MAX and oldest then up[oldest] = nil end
    local note = { i = p.i[at], t = stamp }
    -- s42: when it ends, by the length it was listed for.
    local ends = stamp + (p.e[at] or AUCTION_LONGEST)
    note.e = ends
    A.lastEnd = ends
    -- s43: an item's auction of one (no price each, one a post): its item,
    -- for the ends kept (MM.Owned.Add, AH Ended).
    A.lastItem = (not p.u[at] and p.q[at] == 1) and p.i[at] or false
    if p.q[at] > 1 then note.n = p.q[at] end
    if p.m[at] then note.m = p.m[at] end
    if p.u[at] then note.u = p.u[at] end
    if p.m[at] and p.d[at] then note.d = p.d[at] end
    if p.h[at] then note.h = p.h[at] end
    local name = itemID and LinkName(Text(link)) or NameOfID(p.i[at])
    if name then note.item = name end
    up[auctionID] = note
    p.left[at] = p.left[at] - 1
    if p.left[at] <= 0 then PostDrop(at) end
  end

  local function UpOf(auctionID)
    local up = auctionID and Up(false) or nil
    local note = up and up[auctionID]
    return type(note) == "table" and note or nil, up
  end

  -- The auction house's notice that an auction sold. An item's auction is
  -- over and its mail is its asking price less the house's cut, plus its
  -- deposit back (above; noted with the price where the posting said both);
  -- a commodity's may sell again, part by part, and nothing says how many
  -- went.
  function A.Sold(name, auctionID)
    auctionID, name = Num(auctionID), Text(name)
    local note, up = UpOf(auctionID)
    local asked, deposit, rate
    if note and not note.u then
      asked = tonumber(note.m)
      deposit = tonumber(note.d)
      rate = deposit and A.Rate(note.h) or nil
      up[auctionID] = nil
    end
    -- (s45: its price each goes with it: which mail its gold comes in.)
    local unit = note and tonumber(note.u)
    if unit and unit <= 0 then unit = nil end
    local entry, new = Note("sold", SRC.notice, auctionID, note and tonumber(note.i) or nil, name or (note and Text(note.item)),
      nil, asked, nil, deposit, rate, unit)
    -- s39 f100: a commodity's price each, as it was posted, for its row's
    -- tooltip while its gold is on its way (how many went is not known).
    local each = note and tonumber(note.u)
    -- (s43 f195: a stack joined from another auction asked at another
    -- price each says none, false, rather than the wrong one: still a
    -- stack's note, which more parts join.)
    if entry and each and each > 0 then
      if new or entry.each == nil then
        entry.each = each
      elseif entry.each ~= each then
        entry.each = false
      end
    end
    return entry, new
  end

  -- An auction ran out (`kind` "expired": its event, AUCTION_HOUSE_AUCTIONS_EXPIRED,
  -- or the auction house's notice, which names it) or was canceled
  -- ("canceled": AUCTION_CANCELED): the item comes back by mail. How many
  -- only for an item's auction: a commodity's may have sold in part.
  -- AUCTION_CANCELED says only that an auction left the list, whoever ended
  -- it: the game sends it beside each sale of this character's auctions (the
  -- same id, the same second), and for auctions that are no cancel of this
  -- character's at all. So it is a cancel only where this character's cancel
  -- of that auction was heard (CancelPlaced); any other is the auction's
  -- other signals' to say, or no mail of this character's.
  -- Its name as its mail will say it: the notice's, else the link's the
  -- cancel was heard with, else the posting's (A.Created), else the id's.
  function A.Ended(kind, src, auctionID, name)
    auctionID, name = Num(auctionID), Text(name)
    local slot = kind == "canceled" and RingFind(cancels, auctionID) or nil
    if kind == "canceled" and src == SRC.event then
      local heard = A.heard
      heard.said, heard.id = heard.said + 1, tostring(auctionID)
      if slot then heard.ours = heard.ours + 1 end
    end
    if kind == "canceled" and not slot then
      -- (s46: the game's own word, after the note by its placing: said now,
      -- so no list still catching up takes it away, A.ListSays.)
      local watch = WatchFor(ns.Helpers.PlayerRealm(), ns.Helpers.PlayerName(), false)
      local pending = watch and type(watch.pending) == "table" and watch.pending or nil
      for i = pending and #pending or 0, 1, -1 do
        local e = pending[i]
        if auctionID and e.k == "canceled" and e.a == auctionID and not Has(e.s, src) then
          e.s = (tonumber(e.s) or 0) + src
        end
      end
      return nil
    end
    local note, up = UpOf(auctionID)
    local itemID = (note and tonumber(note.i)) or (slot and slot.i) or nil
    local link = slot and slot.l or nil
    name = name or (slot and slot.item) or (note and Text(note.item)) or NameOfID(itemID)
    if note then up[auctionID] = nil end
    -- (s46: which auction the slot was, and its posting, for A.ListSays.)
    if slot then slot.a, slot.n, slot.back, slot.up = false, auctionID, false, note or false end
    -- (s45: canceled twice in a row, one auction: one mail.)
    if kind == "canceled" then
      local watch = WatchFor(ns.Helpers.PlayerRealm(), ns.Helpers.PlayerName(), false)
      local pending = watch and type(watch.pending) == "table" and watch.pending or nil
      for i = pending and #pending or 0, 1, -1 do
        if pending[i].k == "canceled" and pending[i].a == auctionID then return pending[i], false end
      end
    end
    return Note(kind, src, auctionID, itemID, name or nil, nil, nil, link or nil)
  end

  -- s46. The auction house's own list of this character's auctions, read
  -- (MM.Owned's Pass), is believed over what Postbox worked out by itself.
  -- On a busy evening the house can be minutes behind: a cancel it had not
  -- answered (A.CancelsDue) is refused after all or goes through late, and
  -- an auction it had not listed yet was taken for one that ended.
  -- shown: auction id -> 2 where the list shows it running, 1 where it holds
  -- only a sold part of it; whole: the list is read whole; at: when it last
  -- came. A note older than the list of an auction the list shows running is
  -- let go, with what it marked as new: that auction has sent no mail. And a
  -- cancel let go so, gone from a whole list within BACK seconds of its
  -- placing, did go through: noted again, one mail. Never a note the game's
  -- own word made.
  local BACK = 600
  function A.ListSays(watch, shown, whole, at)
    local pending = type(watch.pending) == "table" and watch.pending or nil
    for i = pending and #pending or 0, 1, -1 do
      local e = pending[i]
      local id = tonumber(e.a)
      if id and shown[id] == 2 and (tonumber(e.t) or 0) < at
          and (e.k == "ended" or (e.k == "canceled" and e.s == SRC.notice)) then
        table.remove(pending, i)
        if #pending == 0 then
          watch.pending = nil
          local quiet = (tonumber(watch.uncountedAt) or 0) < (tonumber(e.t) or 0)
          if quiet and e.na then watch.newAt = nil end
          if quiet and e.nw and MM.ReadMailFlags() ~= true then
            local snap = StoredSnapshot()
            if snap then snap.newSince = false end
          end
        end
        if e.k == "canceled" then
          for j = 1, RING do
            local slot = cancels[j]
            if slot.n == id then
              -- The game's own word of it may still come (AUCTION_CANCELED).
              slot.a, slot.t, slot.held, slot.back = id, Now(), true, true
              local _, up = UpOf(id)
              if up and slot.up and not up[id] then up[id] = slot.up end
            end
          end
        end
        CharactersChanged()
        if MM.Refresh then MM.Refresh() end
      end
    end
    if not whole then return end
    for j = 1, RING do
      local slot = cancels[j]
      if slot.back and shown[slot.n] ~= 2 then
        -- (s47: not one another note stands for already: it sold since.)
        if time() - (slot.w or 0) <= BACK and not MM.Owned.Held(watch, slot.n) then
          slot.a, slot.t = slot.n, Now()
          A.Ended("canceled", SRC.notice, slot.n)
        else
          slot.back = false
        end
      end
    end
  end

  ---------------------------------------------------------
  -- A visit to the mailbox.
  ---------------------------------------------------------
  -- The auction mail taken from the box this visit, by kind and item: a
  -- mail taken is a mail the visit listed, though its last look no longer
  -- holds it. Session only; emptied as a visit begins and as it is settled.
  local taken = {}
  local seen = {}
  -- s43: the sale mails the visit listed or took, with when each was
  -- sent (its expiry less MAIL_LIFE), in turn as kind, item, time: what a
  -- sale still on its way at the look can be answered by (A.Fresh). `took`:
  -- those taken this visit, `n` of them; `list`: the settle's own, `m`.
  -- Made once, filled again each visit.
  A.sent = { took = {}, n = 0, list = {}, m = 0 }

  -- An auction mail's item, from its subject as a row shows it: without the
  -- game's words around it and without a count after it.
  local function SubjectItem(subject)
    local H = ns.Helpers
    if type(subject) ~= "string" or subject == "" or not (H and H.ShortSubject) then return nil end
    local item = H.ShortSubject(subject)
    if type(item) ~= "string" then return nil end
    return (item:gsub("%s*%(%d+%)%s*$", ""))
  end
  -- And for the mail remembered past the list (3c), told apart by it too.
  A.SubjectItem = SubjectItem

  local function Count(set, kind, item, n)
    if not (kind and item) then return end
    local byKind = set[kind]
    if not byKind then
      byKind = {}
      set[kind] = byKind
    end
    byKind[item] = (byKind[item] or 0) + (n or 1)
  end

  local function Uncount(set, kind, item)
    local byKind = set[kind]
    local n = byKind and byKind[item]
    if not n or n <= 0 then return false end
    byKind[item] = n - 1
    return true
  end

  local function Empty(set)
    for _, byKind in pairs(set) do
      for item in pairs(byKind) do byKind[item] = nil end
    end
  end

  local AUCTION_KINDS = { bought = true, sold = true, canceled = true, expired = true, auction = true }
  -- The last settle's counts (A.Settle), for the visit's record (MM.VisitLog).
  A.settled = { at = 0, n = 0, matched = 0, kept = 0 }

  ---------------------------------------------------------
  -- s33 tiles: the tallies past the cap.
  --
  -- A note let go past PENDING_MAX, or past UNLISTED_MAX at a visit's end,
  -- is kept as a count in its item's tally, `over` beside `pending`, oldest
  -- notes in it: one entry an outcome and item (the item's id where noted,
  -- else its name), at most OVER_MAX a character, a new item past that only
  -- counted (`pendingMore`) as before. An entry:
  --   k, item, i, l, c   as a note's (the outcome, the item's name, id,
  --                      link and own icon)
  --   n     how many mails (one a note)
  --   q     how many of the item they hold in all (a sale's: how many sold)
  --   w     the most one of them holds, so a part gone can be held to what
  --         can be true (A.Left)
  --   m     copper, as a note's, summed; nil once any note had none or a part
  --         is gone (the rest's is not known)
  --   t, u  the oldest note's time and the newest's: the tally is let go
  --         once its newest is as old as mail lives
  -- Nothing in it names a mail: no sender's time, no expiry. Settled as the
  -- notes are (A.SettleOver), and listed by the Mail tab as one gray row and
  -- one gray tile an item (MM.Remembered).
  ---------------------------------------------------------
  local OVER_MAX = 40
  -- Beside the counts of mails, the items they hold: of the mail taken
  -- this visit, of what a visit listed, and of what the notes answered for.
  local takenQ, listedQ, answered = {}, {}, {}

  -- subject -> how many its trailing "(N)" says, else one.
  function A.QtyOf(subject)
    local n = type(subject) == "string" and tonumber((subject:match("%((%d+)%)%s*$"))) or nil
    return (n and n > 0) and n or 1
  end

  -- watch, e (a note let go) -> into its item's tally, made where it has
  -- none (and room is left).
  function A.Over(watch, e)
    if type(e) ~= "table" or not AUCTION_KINDS[e.k] or e.k == "auction" then return end
    local id = tonumber(e.i)
    local name = A.Name(e)
    if not (id or name) then return end
    local over = watch.over
    if type(over) ~= "table" then
      over = {}
      watch.over = over
    end
    local found
    for i = 1, #over do
      local o = over[i]
      if o.k == e.k then
        local oid = tonumber(o.i)
        if (id and oid) and id == oid or not (id and oid) and name ~= nil and A.Name(o) == name then
          found = o
          break
        end
      end
    end
    local n, t, m = tonumber(e.n) or 1, tonumber(e.t) or 0, tonumber(e.m)
    if n < 1 then n = 1 end
    if m and m <= 0 then m = nil end
    if not found then
      if #over >= OVER_MAX then return end
      found = { k = e.k, item = name, i = id, l = e.l, c = e.c, n = 0, q = 0, w = 0, m = m, t = t, u = t }
      over[#over + 1] = found
    else
      if found.m then found.m = m and (found.m + m) or nil end
      if not found.i and id then found.i = id end
      if not found.l and e.l then found.l = e.l end
      if not found.c and e.c then found.c = e.c end
      if t < (tonumber(found.t) or t) then found.t = t end
      if t > (tonumber(found.u) or 0) then found.u = t end
    end
    found.n = (tonumber(found.n) or 0) + 1
    found.q = (tonumber(found.q) or 0) + n
    if n > (tonumber(found.w) or 0) then found.w = n end
  end

  -- over -> how many mails its tallies stand for.
  function A.OverMails(over)
    local sum = 0
    for i = 1, #over do sum = sum + (tonumber(over[i].n) or 0) end
    return sum
  end

  -- n mails holding q items, at most w in one; c of them gone, `est` of the
  -- items gone by what was listed -> the items the rest hold: `est` held
  -- to what can be true (each mail one item at least, w at most), so a
  -- tally of one size a mail is exact whatever was listed.
  function A.Left(n, q, w, c, est)
    local rest = n - c
    if rest <= 0 then return 0 end
    if w < 1 then w = 1 end
    local lo, hi = math.max(rest, q - c * w), math.min(q - c, rest * w)
    if hi < lo then hi = lo end
    local left = q - (est or c)
    if left < lo then left = lo elseif left > hi then left = hi end
    return left
  end

  function A.VisitBegan()
    Empty(taken)
    Empty(takenQ)
    A.sent.n = 0
  end

  -- A mail's first take this visit (MM.HistoryTook): noted only while this
  -- character has auctions noted to settle, so any other visit pays one
  -- lookup a mail. `left`: its days left as it was taken, where the game
  -- said (s43: a sale's, for when it was sent, A.Fresh).
  function A.Taken(kind, subject, left)
    if not AUCTION_KINDS[kind] then return end
    local realm, who = Me()
    local watch = WatchFor(realm, who, false)
    local over = watch and type(watch.over) == "table"
    if not (watch and (type(watch.pending) == "table" or type(watch.unlisted) == "table" or over)) then return end
    local item = SubjectItem(subject)
    Count(taken, kind, item)
    -- How many it held, for a tally's part gone (A.SettleOver).
    if over then Count(takenQ, kind, item, A.QtyOf(subject)) end
    left = tonumber(left)
    if (kind == "sold" or kind == "auction") and item and left then
      local S = A.sent
      local b = 3 * S.n
      S.took[b + 1], S.took[b + 2], S.took[b + 3] = kind, item, time() + math.floor(left * DAY) - MAIL_LIFE
      S.n = S.n + 1
    end
  end

  -- s43. snapshot, seenAt: the settle's list of the sale mails the
  -- visit listed (by their expiry) or took (A.Taken), each with when it was
  -- sent; one whose time is not known (a record without an expiry, a take
  -- the game gave no days left for) as sent at the look, as any mail was
  -- read before.
  function A.SentList(snapshot, seenAt)
    local S = A.sent
    local list, m = S.list, 0
    local mails = type(snapshot.mails) == "table" and snapshot.mails or nil
    for i = 1, mails and #mails or 0 do
      local mail = mails[i]
      if mail.kind == "sold" or mail.kind == "auction" then
        local item = SubjectItem(mail.subject)
        if item then
          local expires = tonumber(mail.expires)
          list[3 * m + 1], list[3 * m + 2] = mail.kind, item
          list[3 * m + 3] = (expires and expires > 0) and expires - MAIL_LIFE or seenAt
          m = m + 1
        end
      end
    end
    local took = S.took
    for j = 1, S.n do
      local b = 3 * (j - 1)
      list[3 * m + 1], list[3 * m + 2], list[3 * m + 3] = took[b + 1], took[b + 2], took[b + 3]
      m = m + 1
    end
    S.m = m
  end

  -- s43. e (a sale noted) -> whether a sale mail of its item the visit
  -- listed or took was sent after its notice (MM.Owned.SLACK for the
  -- clocks), the oldest such first, which then answers for no other: a
  -- mail older than the sale is another sale's, left in the box, and never
  -- this one's gold (A.Settle).
  function A.Fresh(e)
    local S = A.sent
    local item = A.Name(e)
    if not item or S.m == 0 then return false end
    local list, from = S.list, (tonumber(e.t) or 0) - MM.Owned.SLACK
    local best
    for j = 0, S.m - 1 do
      local at = list[3 * j + 3]
      if at and at >= from and list[3 * j + 2] == item and (not best or at < list[3 * best + 3]) then best = j end
    end
    if not best then return false end
    list[3 * best + 3] = false
    return true
  end

  -- e -> whether a mail the visit listed is this auction's: one of its kind
  -- and item, or one whose outcome the game never said ("auction") holding
  -- that item. Each listed mail answers for one entry (and so many items,
  -- for the tallies: `answered`).
  local function Listed(e)
    local item = A.Name(e)
    if not item then return false end
    if Uncount(seen, e.k, item) or Uncount(seen, "auction", item) then
      Count(answered, e.k, item, tonumber(e.n) or 1)
      return true
    end
    -- s43: an auction noted as ended (A.NoteEnded) sold or ran out: a sale's,
    -- an expiry's or a cancel's mail of its item is it.
    if e.k == "ended" and (Uncount(seen, "sold", item) or Uncount(seen, "expired", item)
        or Uncount(seen, "canceled", item)) then
      return true
    end
    return false
  end

  -- watch, snapshot, room, cutoff, filled -> the tallies settled against
  -- the visit as its notes were (A.Settle, after them: the tallies are the
  -- oldest notes, and a listed mail answers for the newest first), or nil
  -- where none is left. With every mail listed (no room) all are let go;
  -- one as old as mail lives is let go; of each, as many as the listed
  -- mails of its kind and item that no note answered for go, and the items
  -- they held by what was listed and taken (A.Left). `filled`: whether
  -- A.Settle counted the visit's mails already.
  function A.SettleOver(watch, snapshot, room, cutoff, filled)
    local over = type(watch.over) == "table" and watch.over or nil
    if not over then return nil end
    if room <= 0 then
      watch.over = nil
      return nil
    end
    Empty(listedQ)
    local mails = snapshot and type(snapshot.mails) == "table" and snapshot.mails or nil
    for i = 1, mails and #mails or 0 do
      local mail = mails[i]
      if AUCTION_KINDS[mail.kind] then
        local item = SubjectItem(mail.subject)
        if not filled then Count(seen, mail.kind, item) end
        if mail.kind ~= "auction" then Count(listedQ, mail.kind, item, A.QtyOf(mail.subject)) end
      end
    end
    for kind, byKind in pairs(taken) do
      for item, n in pairs(byKind) do
        if not filled then Count(seen, kind, item, n) end
      end
    end
    for kind, byKind in pairs(takenQ) do
      for item, n in pairs(byKind) do Count(listedQ, kind, item, n) end
    end
    local write = 0
    for i = 1, #over do
      local o = over[i]
      local n, item = tonumber(o.n) or 0, A.Name(o)
      if n > 0 and item and (tonumber(o.u) or 0) > cutoff then
        -- The mails of its kind the last visit left listed (`r`, A.OverStamp)
        -- answered then: listed or taken again now, they answer for nothing.
        -- (Taken off `seen` already where A.Settle counted it: A.Unrepeat.)
        local again = filled and 0 or (tonumber(o.r) or 0)
        local mine, any = seen[o.k], seen.auction
        local c = ((mine and mine[item]) or 0) + ((any and any[item]) or 0) - again
        if c > n then c = n end
        for _ = 1, c do
          if not Uncount(seen, o.k, item) then Uncount(seen, "auction", item) end
        end
        if c > 0 then
          local q = tonumber(o.q) or n
          local byKind, done = listedQ[o.k], answered[o.k]
          local est = ((byKind and byKind[item]) or 0) - ((done and done[item]) or 0) - (tonumber(o.rq) or 0)
          local left = A.Left(n, q, tonumber(o.w) or 1, c, est)
          -- What this one answered for, should another tally be of its item.
          Count(answered, o.k, item, q - left)
          o.n, o.q, o.m = n - c, left, nil
        end
        if o.n > 0 then
          write = write + 1
          over[write] = o
        end
      end
    end
    for i = #over, write + 1, -1 do over[i] = nil end
    if write == 0 then
      watch.over = nil
      return nil
    end
    return over
  end

  -- watch, snapshot -> each tally told how many mails of its kind the
  -- visit's last look listed, and the items they held (`r`, `rq`): those
  -- answered for notes at this visit, and stay in the box, so the next
  -- visit, listing them again, cannot have them answer twice
  -- (A.SettleOver).
  -- s33 relist: the same for the notes kept one by one (`unlisted`, and those
  -- still in `pending`, a sale on its way among them): `relist`, beside them,
  -- [outcome][item] = how many mails of that kind the last look listed, only
  -- for the kinds a note still stands for. Nil where none.
  function A.OverStamp(watch, snapshot)
    local over = type(watch.over) == "table" and watch.over or nil
    local known = type(watch.unlisted) == "table" and watch.unlisted or nil
    local pending = type(watch.pending) == "table" and watch.pending or nil
    watch.relist = nil
    if not (over or known or pending) then return end
    -- Counted once a mail, into two of the visit's sets (both emptied as
    -- the settle ends): mails in `answered`, items in `listedQ`.
    Empty(answered)
    Empty(listedQ)
    local mails = snapshot and type(snapshot.mails) == "table" and snapshot.mails or nil
    for j = 1, mails and #mails or 0 do
      local mail = mails[j]
      if AUCTION_KINDS[mail.kind] and mail.kind ~= "auction" then
        local item = SubjectItem(mail.subject)
        Count(answered, mail.kind, item)
        Count(listedQ, mail.kind, item, A.QtyOf(mail.subject))
      end
    end
    for i = 1, over and #over or 0 do
      local o = over[i]
      local item = A.Name(o)
      local byN, byQ = answered[o.k], listedQ[o.k]
      o.r = item and byN and byN[item] or nil
      o.rq = item and byQ and byQ[item] or nil
    end
    local relist
    for pass = 1, 2 do
      local list = (pass == 1) and known or pending
      for i = 1, list and #list or 0 do
        local e = list[i]
        local item = A.Name(e)
        local byN = item and answered[e.k]
        local n = byN and byN[item]
        if n and n > 0 then
          relist = relist or {}
          relist[e.k] = relist[e.k] or {}
          relist[e.k][item] = n
        end
      end
    end
    watch.relist = relist
  end

  -- watch -> the visit's listed and taken mails (`seen`) less those the last
  -- visit left listed of each kind a note stands for (`relist`, a tally's
  -- `r`): those answered for notes then, and a second visit listing them
  -- again (or taking them) cannot have them answer twice. Run once `seen`
  -- is counted, before any note is answered (A.Settle).
  function A.Unrepeat(watch)
    local relist = type(watch.relist) == "table" and watch.relist or nil
    if relist then
      for kind, byKind in pairs(relist) do
        local m = seen[kind]
        if m and type(byKind) == "table" then
          for item, n in pairs(byKind) do
            if m[item] then m[item] = math.max(0, m[item] - (tonumber(n) or 0)) end
          end
        end
      end
    end
    local over = type(watch.over) == "table" and watch.over or nil
    for i = 1, over and #over or 0 do
      local o = over[i]
      local item = A.Name(o)
      local m = item and seen[o.k]
      if m and m[item] then
        local done = relist and relist[o.k] and tonumber(relist[o.k][item]) or 0
        local more = (tonumber(o.r) or 0) - done
        if more > 0 then m[item] = math.max(0, m[item] - more) end
      end
    end
  end

  -- watch, snapshot, now -> the auctions noted, settled against a visit
  -- that just ended (`snapshot`, its last look):
  --   * one noted after that look stays as it is: the look cannot hold its
  --     mail;
  --   * with every mail in the box listed (nothing unlisted), the rest are
  --     in the record or were taken: all let go;
  --   * with mail unlisted, each of the rest that no listed mail answers for
  --     (in the last look, or taken this visit) is kept in `unlisted`: mail
  --     known to be in the box that the visit never listed. Never counted
  --     again -- the server's count already holds it (the tally's
  --     `unlisted`) -- and never more of them than that count: if there
  --     are, some are no longer true and nothing says which, so none is
  --     kept.
  --   * s33 mmcount: a sale whose gold had not landed by that look (MM.SALE_LANDS
  --     from its notice) stays as it is, on its way, unless a sale's mail of
  --     that item the visit listed or took answers for it (the older notes
  --     answered first; a house that sends sooner): it becomes mail when it
  --     lands, and the next visit lists it. (s42 R03: its landing the
  --     auction house's list gave, MM.SaleLands, where it gave one: never
  --     later than the hour, so a sale landed by the look by it is in the
  --     look, and is let go as every mail there is.)
  function A.Settle(watch, snapshot, now)
    local seenAt = snapshot and tonumber(snapshot.seenAt) or now
    local pending = type(watch.pending) == "table" and watch.pending or nil
    local known = type(watch.unlisted) == "table" and watch.unlisted or nil
    watch.pendingMore, watch.pendingMoreAt = nil, nil
    watch.pendingMoreWay, watch.pendingMoreWayAt = nil, nil
    local room = Unlisted(snapshot, now)
    -- A sale noted before the look whose gold had not landed by it.
    local landsAfter = seenAt - MM.SALE_LANDS
    local onWay = false
    if pending then
      for i = 1, #pending do
        local t = tonumber(pending[i].t) or 0
        if pending[i].k == "sold" and t <= seenAt and t > landsAfter and (pending[i].gl or t + MM.SALE_LANDS) > seenAt then
          onWay = true
          break
        end
      end
    end
    if (room > 0 and (known or pending)) or onWay then
      Empty(seen)
      local mails = type(snapshot.mails) == "table" and snapshot.mails or {}
      for i = 1, #mails do
        local mail = mails[i]
        if AUCTION_KINDS[mail.kind] then Count(seen, mail.kind, SubjectItem(mail.subject)) end
      end
      for kind, byKind in pairs(taken) do
        for item, n in pairs(byKind) do
          for _ = 1, n do Count(seen, kind, item) end
        end
      end
    end
    -- s43: and with a sale on its way, the sale mails with when each
    -- was sent, which alone can be its gold (A.Fresh).
    A.sent.m = 0
    if onWay then A.SentList(snapshot, seenAt) end
    -- s33 relist: what the last visit left listed answers for nothing again.
    A.Unrepeat(watch)
    local kept, cutoff = nil, now - MAIL_LIFE
    -- s41 f113 P03: what this settle did with the notes, for the visit's
    -- record (MM.VisitLog): how many it settled, how many a mail the visit
    -- listed or took answered for, or that a box listed whole holds ("matched"),
    -- and, below, how many it kept as known unlisted. Counted, never kept.
    local S = A.settled
    S.at, S.n, S.matched, S.kept = time(), 0, 0, 0
    if room > 0 and known then
      for i = 1, #known do
        local e = known[i]
        if (tonumber(e.t) or 0) > cutoff then
          S.n = S.n + 1
          if Listed(e) then
            S.matched = S.matched + 1
          else
            kept = kept or {}
            kept[#kept + 1] = e
          end
        end
      end
    elseif known then
      for i = 1, #known do
        if (tonumber(known[i].t) or 0) > cutoff then S.n, S.matched = S.n + 1, S.matched + 1 end
      end
    end
    -- s43 f195: a sale in parts (2g, `f`) is judged here by its first
    -- notice's hour, and its newest part's (`ft`) can land after the look:
    -- one let go then is told on (`partsAt`, the soonest a part's gold
    -- can still land, below: "+" from it until a visit after it,
    -- Uncounted), as that gold may be a mail of its own.
    -- Never a count: it may as well be in the mail the look holds. One
    -- told by the visit before and landed by this look is in this look.
    -- s44: one told from a look (parts between) is told on from this one
    -- while its newest part's gold can still land (`partsUntil`).
    local later, untilAt = tonumber(watch.partsAt), tonumber(watch.partsUntil)
    if untilAt and untilAt <= seenAt then untilAt = nil end
    if later and later <= seenAt then later = untilAt and seenAt or nil end
    if pending then
      local n, write = #pending, 0
      for i = 1, n do
        local e = pending[i]
        local t = tonumber(e.t) or 0
        local held = write
        -- (s42 ah F11: or whose mail lands after the look, `lt`. s47: never an
        -- auction noted as ended: the auction house's list shows a sale until
        -- its gold is sent, so one gone from it has its mail in the box, and
        -- this look has seen or taken it. Kept, its `lt` lit the icon an hour
        -- later over a box already emptied.)
        if t > seenAt or ((tonumber(e.lt) or 0) > seenAt and e.k ~= "ended") then
          write = write + 1
          pending[write] = e
        elseif onWay and e.k == "sold" and t > landsAfter and (e.gl or t + MM.SALE_LANDS) > seenAt then
          -- On its way at the look, and no mail the visit had is it: one
          -- sent since its notice (A.Fresh; an older one of its item is
          -- another sale's, left in the box). (s45: one that joins a mail
          -- told of already is never that mail: still on its way.)
          if e.j or not (A.Fresh(e) and Listed(e)) then
            write = write + 1
            pending[write] = e
          else
            S.n, S.matched = S.n + 1, S.matched + 1
          end
        elseif e.j then
          -- s45: its gold is in a mail another note stands for. Let go.
          S.n, S.matched = S.n + 1, S.matched + 1
        elseif onWay and room <= 0 then
          -- In the visit's record; its mail answers for it first.
          if Listed(e) and e.k == "sold" then A.Fresh(e) end
          S.n, S.matched = S.n + 1, S.matched + 1
        elseif room > 0 and t > cutoff then
          S.n = S.n + 1
          if Listed(e) then
            S.matched = S.matched + 1
            -- (Its own mail, sent since its notice, answers no sale on its
            -- way after it, A.Fresh.)
            if e.k == "sold" then A.Fresh(e) end
          elseif e.k ~= "outbid" and e.k ~= "bid" then
            kept = kept or {}
            kept[#kept + 1] = e
          end
          -- (s42 ah2: a bid's mail, MM.Bids, is never kept as unlisted: the
          -- box lists it as the auction house's letter no outcome names, so
          -- no listed mail answers for it. Let go.)
        else
          -- Let go: in a box listed whole, or past its date.
          S.n = S.n + 1
          if room <= 0 then S.matched = S.matched + 1 end
        end
        -- (Not kept in `pending`, its newest part's hour after the look: from
        -- that hour, or with parts between whose times are not kept, from the
        -- look; of several, the soonest, from which the "+" is true.)
        local ft = write == held and e.k == "sold" and tonumber(e.ft)
        if ft and ft + MM.SALE_LANDS > seenAt then
          local from = (tonumber(e.f) or 2) > 2 and seenAt or ft + MM.SALE_LANDS
          if not later or from < later then later = from end
          if from == seenAt and (not untilAt or ft + MM.SALE_LANDS > untilAt) then untilAt = ft + MM.SALE_LANDS end
        end
      end
      for i = n, write + 1, -1 do pending[i] = nil end
      -- s45: of those left, which come in a mail of their own now: a mail the
      -- visit took holds no more gold, one it left in the box does.
      for i = 1, write do pending[i].j = A.Joins(pending, i, snapshot and snapshot.mails) end
      if write == 0 then watch.pending = nil end
    end
    watch.partsAt, watch.partsUntil = later, later and untilAt or nil
    -- The tallies past the cap, settled after the notes (A.SettleOver).
    local over = A.SettleOver(watch, snapshot, room, cutoff, known ~= nil or pending ~= nil)
    -- More than the server holds back: some are no longer true and nothing
    -- says which. Where a tally stands, the notes join it (A.Over), so the
    -- Mail tab can hold what it shows to what is certain (MM.Remembered,
    -- R.Rows); else none is kept, as ever.
    -- (Kept, for the visit's record: in `unlisted`, or joined to a tally.)
    S.kept = kept and #kept or 0
    if kept and #kept + (over and A.OverMails(over) or 0) > room then
      if over then
        for i = 1, #kept do A.Over(watch, kept[i]) end
      else
        S.kept = 0
      end
      kept = nil
    end
    if kept then
      for _ = 1, #kept - UNLISTED_MAX do A.Over(watch, table.remove(kept, 1)) end
    end
    watch.unlisted = kept
    A.OverStamp(watch, snapshot)
    Empty(seen)
    Empty(taken)
    Empty(takenQ)
    Empty(answered)
    A.sent.n, A.sent.m = 0, 0
  end

  -- realm, name -> the auctions known to be mail in that character's box
  -- that its last visit never listed (A.Settle), oldest first, or nil. For
  -- what lists them; no count reads it.
  function A.Unlisted(realm, name)
    local watch = WatchFor(realm, name, false)
    local known = watch and watch.unlisted
    return type(known) == "table" and known[1] ~= nil and known or nil
  end
end

-------------------------------------------------------------
-- 2h. The auction house's own list of this character's auctions (s42 ah)
--
-- Whenever the game has the list of this character's auctions (the
-- auction house's own Auctions tab asks for it, auction addons ask on
-- their own tabs or at open; OWNED_AUCTIONS_UPDATED says it came), it is
-- read once, the next frame: each auction's time left, and for a sold one
-- the time until its gold comes. Listened to only while the auction house
-- is open, and at most once each GAP seconds; nothing is asked for,
-- nothing of the auction house's is touched or hooked, and the list is
-- read through C_AuctionHouse alone. The same on Retail and on WoW
-- Forever (one API on both).
--
-- Kept, in the watch (2b): `ends`, the ENDS soonest moments mail comes
-- from them -- a running auction's end, a sale's gold no notice of this
-- client named -- each with its auction's id, sorted; `endsMore`, the
-- soonest past those kept. Posts heard add their own end (Add). A notice
-- of an auction takes its end away (Heard), so only an end nobody heard
-- says "and more" (Uncounted). And the latest of them, `auctionsUntil`
-- (MM.NoteLeft, MM.EndedAway), now covering auctions posted before
-- Postbox, on another computer or with it off. Bounded: READ auctions a
-- pass at most; the rest are known only to end within AUCTION_LONGEST.
-- Never a count: an end says "and more", never "one more", so no mail is
-- counted twice whatever the notices did.
--
-- s42 ah2: and of the auctions kept, one whose post this client never
-- heard gets 2g's note of it (`up`) from the list, with the one price it
-- can sell for where there is one (Certain, Price), so its sale's row says
-- its price by 2g's own path. At most ENDS such notes; never one a post made.
-------------------------------------------------------------
-- (s46) LATE: how long the auction house may take to list an auction just
-- posted before its absence from a whole list means anything (Listen).
MM.Owned = { SLACK = 120, LATE = 900 }
do
  local O = MM.Owned
  -- READ: a list past it is read in part (the game's own tables for each
  -- auction are about 1 KB of garbage); GAP: seconds between two passes,
  -- however often the list comes (a cancel at the Auctions tab asks again).
  local ENDS, READ, GAP = 16, 200, 10
  -- The pass's own tables, made once: the soonest ends found and their
  -- auctions' ids, sorted; the sales heard, by auction id and, for one
  -- without (a commodity's), by item.
  -- (s43: and beside each end its item, where its auction is one of one
  -- item, else 0, and when it was known running, `kX`, `kC`.)
  local kE, kI, kX, kC = {}, {}, {}, {}
  local heardID, heardItem = {}, {}
  -- s42 ah2: the price each auction read can only sell for, and its item,
  -- by auction id (Price): made once, emptied each pass.
  local price, itemOf = {}, {}
  -- s44: the sold rows nobody heard, by auction id: their soonest and
  -- latest end and how many (Pass). Made once, emptied each pass.
  -- (And the item each of them is one of, soldX, as OneItem.)
  local soldLo, soldHi, soldN, soldX = {}, {}, {}, {}
  local queued, on, lastAt = false, false, -GAP

  -- s43 AH Ended (f173 U06). Beside `ends`, in a key of its own that a
  -- build before never reads, `endsX`: each kept end again, in turn with
  -- `ends`, as end, auction id, item and confirmed, four numbers an end:
  --   item       the item's id where the auction is one of one item (a
  --              post of an item, or a list row with a link and one of
  --              it), else 0: a stack, or not known
  --   confirmed  when the auction was last known running: its post, the
  --              list read showing it, or a visit this session while it
  --              ran on (O.Visit)
  -- An end the two do not say alike (a file a build before wrote, or one
  -- written half) is never counted: its "+" stays, as before.
  -- `endsW`: when the list was last read whole (O.Clear); nil since a read
  -- in part, or Mail Memory switched off (O.Forget).
  -- O.since: when this session began, as the file loaded (a /reload begins
  -- one): never saved, never the loading screen's time.
  O.since = time()
  -- The ids the pass read (Listen), and the ends it notes or spends, made
  -- once and emptied each time.
  local inList = {}
  local lI, lX, lE = {}, {}, {}
  local sI, sX, sE = {}, {}, {}
  -- s44: the auctions whose ends Spend let go to the "+" (0: an end with no
  -- id to hear it by), false once the list's pass noted it as ended.
  local gI = {}
  -- What /postbox debug says of the list (O.Report): session only.
  local stat = { reads = 0, at = 0, n = 0, read = 0, whole = false, told = "?", noted = 0, err = false }
  -- When the list last came (OWNED_AUCTIONS_UPDATED, the first of a burst).
  O.listAt = 0
  -- (s46) And when it came last, whichever of a burst (A.ListSays).
  O.lastAt = 0

  local function Num(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    return tonumber(v)
  end

  -- An end (and its auction's id, its item and when it was known running)
  -- into kE/kI/kX/kC, holding n, sorted, ENDS at most: -> the new n, and
  -- the end that is not kept (this one, or the latest kept, pushed out), or
  -- nil.
  local function Keep(n, e, id, item, conf)
    local out
    if n >= ENDS then
      if e >= kE[n] then return n, e end
      out, n = kE[n], n - 1
    end
    local j = n
    while j > 0 and kE[j] > e do
      kE[j + 1], kI[j + 1], kX[j + 1], kC[j + 1] = kE[j], kI[j], kX[j], kC[j]
      j = j - 1
    end
    kE[j + 1], kI[j + 1], kX[j + 1], kC[j + 1] = e, id, item or 0, conf or 0
    return n + 1, out
  end

  -- watch, j -> the j-th end kept: its item, when it was known running, its
  -- end and its auction's id; nil where `endsX` does not say it as `ends`
  -- does (a file a build before wrote, a half-written or hand-edited one).
  local function Fact(watch, j)
    local ends, x = watch.ends, watch.endsX
    if type(ends) ~= "table" or type(x) ~= "table" then return nil end
    local e, id = ends[2 * j - 1], ends[2 * j]
    local b = 4 * j
    local item, c = x[b - 1], x[b]
    if type(e) ~= "number" or type(id) ~= "number" or x[b - 3] ~= e or x[b - 2] ~= id
        or type(item) ~= "number" or type(c) ~= "number" then
      return nil
    end
    return item, c, e, id
  end
  O.Fact = Fact

  -- watch, id -> whether a note of any kind holds that auction's id (2g's
  -- `pending`, or the ones known unlisted): that note is its mail.
  function O.Held(watch, id)
    local list = watch.pending
    if type(list) == "table" then
      for i = 1, #list do
        local e = list[i]
        if type(e) == "table" and tonumber(e.a) == id then return true end
      end
    end
    list = watch.unlisted
    if type(list) == "table" then
      for i = 1, #list do
        local e = list[i]
        if type(e) == "table" and tonumber(e.a) == id then return true end
      end
    end
    return false
  end

  -- The outcomes of this character's own auctions, as 2g notes them.
  local OUTCOME = { sold = true, expired = true, canceled = true }

  -- watch, item, from -> whether a notice heard since `from` (a little
  -- slack before) could be this item's auction's without saying which: an
  -- outcome noted with no auction id, of this item or of none named, or
  -- one let go past the notes' cap. Its end is then never counted: the
  -- note counts that mail, or a "+" stays.
  function O.Unsure(watch, item, from)
    from = from - O.SLACK
    local list = watch.pending
    for pass = 1, 2 do
      if type(list) == "table" then
        for i = 1, #list do
          local e = list[i]
          if type(e) == "table" and OUTCOME[e.k] and not ((tonumber(e.a) or 0) > 0)
              and (tonumber(e.t) or 0) >= from then
            local id = tonumber(e.i)
            if not id or id == item then return true end
          end
        end
      end
      list = (pass == 1) and watch.unlisted or nil
    end
    return (tonumber(watch.pendingMore) or 0) > 0 and (tonumber(watch.pendingMoreAt) or 0) >= from
  end

  -- THE RULE. watch, j, seen (the box's last visit), now, mine (the
  -- character being played) -> whether the j-th end kept is one mail come
  -- since that visit that nothing else counts: its auction one of one item,
  -- known running after the visit, its end an hour (and the slack) past
  -- and within mail's life, no note holding its id or able to be it, and
  -- on the character being played, an end before this session began (one
  -- since was this client's to hear). One that will count once its hour
  -- is out gives the icon its next landing (MM._landNext, as a sale's).
  function O.Counts(watch, j, seen, now, mine)
    local item, c, e, id = Fact(watch, j)
    if not item or item <= 0 or c < seen then return false end
    if mine and e >= O.since then return false end
    if now - e >= MAIL_LIFE then return false end
    if O.Held(watch, id) or O.Unsure(watch, item, c) then return false end
    local at = e + MM.SALE_LANDS + O.SLACK
    if at > now then
      local soonest = MM._landNext
      if not soonest or at < soonest then MM._landNext = at end
      return false
    end
    return true
  end

  -- watch, seen, at, now -> whether an end of the character being played
  -- counts now (O.Counts) and began to count after `at` (a quiet's time):
  -- its end's hour and the slack past it.
  function O.Woke(watch, seen, at, now)
    local ends = watch.ends
    if type(ends) ~= "table" or type(watch.endsX) ~= "table" then return false end
    for j = 1, math.floor(#ends / 2) do
      local e = ends[2 * j - 1]
      if type(e) == "number" and e + MM.SALE_LANDS + O.SLACK > at and O.Counts(watch, j, seen, now, true) then
        return true
      end
    end
    return false
  end

  -- watch, seen, now, mine, all -> how many ends kept passed after the
  -- visit `seen`, within mail's life and a little slack, with no notice of
  -- their auction heard (a notice takes its end away) and not counted as
  -- ended (O.Counts): each sent mail nothing named (Uncounted's "+").
  -- Stops at the first unless `all` (the "+"'s line, MM.MoreWhy).
  function O.Unheard(watch, seen, now, mine, all)
    local kept = watch.ends
    if type(kept) ~= "table" then return 0 end
    local by, x, n = now - O.SLACK, watch.endsX, 0
    for j = 1, #kept, 2 do
      local e = kept[j]
      if type(e) ~= "number" or e > by then break end
      if e > seen and now - e < MAIL_LIFE and not (x and O.Counts(watch, (j + 1) / 2, seen, now, mine)) then
        n = n + 1
        if not all then return n end
      end
    end
    return n
  end

  -- watch, seen, now, mine -> how many of its ends count (O.Counts). Read,
  -- never written: any character's.
  function O.Ended(watch, seen, now, mine)
    local ends = watch.ends
    if type(ends) ~= "table" or type(watch.endsX) ~= "table" then return 0 end
    local n = 0
    for j = 1, math.floor(#ends / 2) do
      if O.Counts(watch, j, seen, now, mine) then n = n + 1 end
    end
    return n
  end

  -- watch, seen, now, mine -> whether every auction it had is told for, so
  -- the "+" of a character left with auctions running (MM.EndedAway) can
  -- go: the list read whole since (`endsW`) and nothing past the ends kept,
  -- and each end kept counted (O.Counts) or still to come and known
  -- running after the character was left. Anything else keeps the "+".
  function O.Clear(watch, seen, now, mine)
    if watch.endsMore ~= nil or not tonumber(watch.endsW) then return false end
    local ends = watch.ends
    if type(ends) ~= "table" or #ends % 2 ~= 0 then return false end
    local left = tonumber(watch.leftAt) or 0
    for j = 1, #ends / 2 do
      local item, c, e = Fact(watch, j)
      if not item then return false end
      if not (O.Counts(watch, j, seen, now, mine) or (e > now and c >= left)) then return false end
    end
    return true
  end

  -- watch, now: a visit of the character being played (_SettleWatch, before
  -- its notes are settled). Every auction known running this session that
  -- ends after the visit ran on through it: this client heard every notice
  -- since, and one heard by its id took its end away. Known running from
  -- the visit then, unless a notice since could be its own without saying
  -- (O.Unsure).
  function O.Visit(watch, now)
    local ends, x = watch.ends, watch.endsX
    if type(ends) ~= "table" or type(x) ~= "table" then return end
    for j = 1, math.floor(#ends / 2) do
      local item, c, e = Fact(watch, j)
      if item and item > 0 and e > now and c >= O.since and c <= now and not O.Unsure(watch, item, c) then
        x[4 * j] = now
      end
    end
  end

  -- At logout (and a /reload, where the game sends it too): the ends that
  -- passed this session were this client's to hear. Those still kept were
  -- not heard by their id: let go to the "+" (uncountedAt), as Spend lets
  -- an unheard end go, so no later session counts them.
  function O.Logout()
    if not MemoryEnabled() then return end
    local realm, who = Me()
    local watch = WatchFor(realm, who, false)
    local ends = watch and watch.ends
    if type(ends) ~= "table" then return end
    local now = time()
    local snap = SnapshotFor(realm, who)
    local seen = snap and tonumber(snap.seenAt) or 0
    local x = type(watch.endsX) == "table" and watch.endsX or nil
    local n, write, last = math.floor(#ends / 2), 0, nil
    for j = 1, n do
      local e, id = ends[2 * j - 1], ends[2 * j]
      if type(e) == "number" and e >= O.since and e <= now then
        if e > seen and (not last or e > last) then last = e end
      else
        write = write + 1
        if write ~= j then
          ends[2 * write - 1], ends[2 * write] = e, id
          if x then
            for m = 3, 0, -1 do x[4 * write - m] = x[4 * j - m] end
          end
        end
      end
    end
    if write == n then return end
    for m = #ends, 2 * write + 1, -1 do ends[m] = nil end
    if x then
      for m = #x, 4 * write + 1, -1 do x[m] = nil end
    end
    if last and now - last < MAIL_LIFE and (tonumber(watch.uncountedAt) or 0) < last then watch.uncountedAt = last end
  end

  -- Mail Memory switched off: visits made while it is off are not
  -- recorded, so no end kept can be counted later: every character's
  -- `endsX` and `endsW` let go (their "+" stays, as before).
  function O.Forget()
    local root = ns.Store and ns.Store.Get and ns.Store.Get("mailWatch")
    if type(root) ~= "table" then return end
    for _, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        for _, watch in pairs(byRealm) do
          if type(watch) == "table" then watch.endsX, watch.endsW = nil, nil end
        end
      end
    end
    CharactersChanged()
  end

  -- Before the ends are written again: one already past since the visit,
  -- that no notice took away, sent mail nothing named, as Uncounted read
  -- it; kept as such (uncountedAt) until the next visit. (And auctionEnd,
  -- a build before's, where no ends were kept yet.)
  -- s43: one that counts (O.Counts) is noted as ended instead (2g, A.NoteEnded:
  -- this character's own notes, Pass and O.Add being its own), so a list
  -- read in part or a post never takes a counted one away.
  -- (s44: each end let go within mail's life into gI, for Pass.)
  local function Spend(watch, now, seen)
    local by, last = now - O.SLACK, nil
    local ends = watch.ends
    local m, g = 0, 0
    for i = #gI, 1, -1 do gI[i] = nil end
    if type(ends) == "table" then
      local x = type(watch.endsX) == "table" and watch.endsX or nil
      for j = 1, #ends, 2 do
        local e = ends[j]
        if type(e) ~= "number" or e > by then break end
        if x and O.Counts(watch, (j + 1) / 2, seen, now, true) then
          m = m + 1
          sI[m], sX[m], sE[m] = ends[j + 1], x[2 * j + 1], e
        elseif e > seen then
          last = e
          if now - e < MAIL_LIFE then
            g = g + 1
            gI[g] = tonumber(ends[j + 1]) or 0
          end
        end
      end
    else
      local e = tonumber(watch.auctionEnd)
      if e and e > seen and e <= by then
        last = e
        g = g + 1
        gI[g] = 0
      end
    end
    local more = tonumber(watch.endsMore)
    if more and more > seen and more <= by and (not last or more > last) then
      last = more
      g = g + 1
      gI[g] = 0
    end
    if last and now - last < MAIL_LIFE and (tonumber(watch.uncountedAt) or 0) < last then watch.uncountedAt = last end
    local A = MM.Auctions
    for i = 1, m do
      if A and A.NoteEnded then A.NoteEnded(sI[i], sX[i], sE[i], nil) end
    end
  end

  -- kE/kI's first n, and the soonest end not kept, as the watch's.
  -- (s43: and kX/kC with them, in `endsX`.)
  local function Write(watch, n, cut)
    local ends = watch.ends
    if type(ends) ~= "table" then
      ends = {}
      watch.ends = ends
    end
    local m = #ends
    for j = 1, n do ends[2 * j - 1], ends[2 * j] = kE[j], kI[j] end
    for j = m, 2 * n + 1, -1 do ends[j] = nil end
    local x = watch.endsX
    if type(x) ~= "table" then
      x = {}
      watch.endsX = x
    end
    m = #x
    for j = 1, n do
      local b = 4 * j
      x[b - 3], x[b - 2], x[b - 1], x[b] = kE[j], kI[j], kX[j], kC[j]
    end
    for j = m, 4 * n + 1, -1 do x[j] = nil end
    watch.endsMore = cut
  end

  -- s42 ah2: info (a running auction of the list) -> the one price it can
  -- sell for, or nil: an item's auction (the list gives a commodity's no
  -- link, and its price is each), one of it, with a buyout and no bid to
  -- win it by (the list gives a bid amount wherever bidding is open, the
  -- game's own Auctions tab draws it so). As 2e keeps a post's asking price.
  local function Certain(info)
    if type(info.itemLink) ~= "string" or Num(info.quantity) ~= 1 then return nil end
    -- (A secret one, never compared: no price.)
    local bid = info.bidAmount
    if type(issecretvalue) == "function" and issecretvalue(bid) then return nil end
    if bid ~= nil then return nil end
    local buyout = Num(info.buyoutAmount)
    return (buyout and buyout > 0) and buyout or nil
  end

  -- s43. info (a row of the list) -> its item's id where the auction is one
  -- of one item (a link, one of it, an item key: as Certain), else 0.
  local function OneItem(info)
    local link = info.itemLink
    if type(issecretvalue) == "function" and issecretvalue(link) then return 0 end
    if type(link) ~= "string" or Num(info.quantity) ~= 1 then return 0 end
    local key = info.itemKey
    local id = type(key) == "table" and Num(key.itemID) or nil
    return (id and id > 0) and id or 0
  end

  -- s42 R03. e (a sale this client heard, 2g, by its auction's id), info
  -- (that auction's Sold row in the list), now: the time left the list
  -- gives a sold auction, most likely the time until its gold comes (the
  -- game's own Auctions tab draws it in the normal color there; nothing
  -- says so outright), kept on the note as when the gold lands (`gl`,
  -- MM.SaleLands). Believed only where it can mean that: an item's auction
  -- (a link: a commodity sells in parts, and one time cannot speak for each
  -- part's gold), a sale in one part (no `f`), the seconds themselves (not
  -- a band's), 0 to SALE_LANDS of them, landing no sooner than the sale was
  -- heard and no later than the notice's hour (SLACK for the clocks; held to
  -- the hour). A landing already passed is kept. Anything else leaves the
  -- note as it was: the notice's hour. Only the time moves: the note is
  -- one mail either way (Status), counted once its gold has landed.
  function O.Lands(e, info, now)
    if e.f or type(info.itemLink) ~= "string" then return end
    local gl = tonumber(e.gl)
    if gl and gl <= now then return end
    local secs = Num(info.timeLeftSeconds)
    if not secs or secs < 0 or secs > MM.SALE_LANDS then return end
    local t = tonumber(e.t) or 0
    local at, hour = now + secs, t + MM.SALE_LANDS
    if at < t or at > hour + O.SLACK then return end
    if at > hour then at = hour end
    e.gl = at
  end

  -- watch, n, now: the auctions the pass kept (kI's first n) whose post this
  -- client never heard (no note of 2g's `up`: posted on another computer,
  -- before Postbox or with it off) get one from the list, their item, end
  -- and certain price, so their sale's row says its price by 2g's own path
  -- (A.Sold). Marked `o`; those of the last pass no longer kept are let go
  -- first, so the list adds ENDS notes at most. A note a post made is never
  -- touched.
  local function Price(watch, n, now)
    local up = watch.up
    if type(up) == "table" then
      for id, note in pairs(up) do
        if type(note) == "table" and note.o then
          local kept = false
          for j = 1, n do
            if kI[j] == id then
              kept = true
              break
            end
          end
          if not kept then up[id] = nil end
        end
      end
    end
    for j = 1, n do
      local id = kI[j]
      local m = price[id]
      if m and not (type(up) == "table" and up[id]) then
        if type(up) ~= "table" then
          up = {}
          watch.up = up
        end
        up[id] = { i = itemOf[id], t = now, e = kE[j], m = m, o = 1 }
      end
    end
  end

  -- s43 Listen (f164 U04, "Read it when you open Auctions"). watch, k, cut,
  -- now, seen: a list read whole (the game says so, every row read and
  -- named, at least one), and the ends kept that it does not show:
  --   * known only since the list came (a post after it, O.SLACK either
  --     side), or posted within O.LATE and in no list yet (s46: a busy
  --     auction house lists late): the list cannot speak for it, kept as it
  --     is (into kE);
  --   * one of one item, known running after the last visit, not one this
  --     session saw pass (the notices'), no note holding its id or able to
  --     be it: it ended, and its mail is one: noted as ended (lI/lX/lE, after
  --     the write), counted an hour on (its `lt`: a sale's gold may be an
  --     hour behind its row);
  --   * any other still to come, known running after the last visit, that
  --     no note holds: ended unheard, how is not known: the "+"
  --     (uncountedAt) until the next visit. (s50: one last known before the
  --     visit ended before it as far as anyone can say, and that visit had
  --     its mail: a sale whose gold is still on its way is in the list. It
  --     lit the icon over a box just emptied.)
  -- -> k, cut, and how many to note.
  local function Listen(watch, k, cut, now, seen)
    local ends = watch.ends
    if type(ends) ~= "table" then return k, cut, 0 end
    local listAt = tonumber(O.listAt) or now
    local up = type(watch.up) == "table" and watch.up or nil
    local m, flag = 0, false
    for j = 1, math.floor(#ends / 2) do
      local e, id = ends[2 * j - 1], ends[2 * j]
      if type(e) == "number" and type(id) == "number" and id > 0 and not inList[id] then
        local item, c = Fact(watch, j)
        local post = up and up[id]
        local unlisted = type(post) == "table" and not post.s and not post.o
          and listAt - (tonumber(post.t) or 0) < O.LATE
        if item and (c >= listAt - O.SLACK or unlisted) then
          local out
          k, out = Keep(k, e, id, item, c)
          if out and (not cut or out < cut) then cut = out end
        elseif item and item > 0 and c >= seen and not (e <= now and e >= O.since) and now - e < MAIL_LIFE
            and not O.Held(watch, id) and not O.Unsure(watch, item, c) then
          m = m + 1
          lI[m], lX[m], lE[m] = id, item, e
        elseif e > now and (c or 0) >= seen and not O.Held(watch, id) then
          flag = true
        end
      end
    end
    if flag and (tonumber(watch.uncountedAt) or 0) < now then watch.uncountedAt = now end
    return k, cut, m
  end

  -- The list, read: one pass, at most READ auctions.
  local function Pass()
    if not MemoryEnabled() then return end
    local house = C_AuctionHouse
    if type(house) ~= "table" or type(house.GetNumOwnedAuctions) ~= "function"
        or type(house.GetOwnedAuctionInfo) ~= "function" then return end
    local n = Num(house.GetNumOwnedAuctions())
    if not n or n < 0 then return end
    local realm, who = Me()
    local watch = WatchFor(realm, who, n > 0)
    if not watch then return end
    local full = true
    -- s43: whether the game itself said the list is whole (compat MUST 6):
    -- only then are its absences read (Listen).
    local told = false
    if type(house.HasFullOwnedAuctionResults) == "function" then
      local all = house.HasFullOwnedAuctionResults()
      full = not (type(issecretvalue) == "function" and issecretvalue(all)) and all == true
      told = full
      stat.told = full and "true" or "false"
    else
      stat.told = "missing"
    end
    local now = time()
    local snap = SnapshotFor(realm, who)
    local seen = snap and tonumber(snap.seenAt) or 0
    -- s44: the "+" as it was, and as Spend left it (put back below).
    local was = watch.uncountedAt
    Spend(watch, now, seen)
    local spent = watch.uncountedAt
    -- The sales this client heard whose gold is still on its way (or came
    -- in the last minutes, a row the list may still hold): their notes
    -- count it when it lands.
    for id in pairs(heardID) do heardID[id] = nil end
    for id in pairs(heardItem) do heardItem[id] = nil end
    local pending = type(watch.pending) == "table" and watch.pending or nil
    -- (By the notice's own hour, whatever the list said of its gold, O.Lands:
    -- a row the list still holds is never taken for a sale nobody heard.)
    for i = 1, pending and #pending or 0 do
      local e = pending[i]
      if e.k == "sold" and (tonumber(e.t) or 0) + MM.SALE_LANDS + 600 > now then
        local id = tonumber(e.a)
        if id then
          -- s42 R03: the note itself, for its gold's time (O.Lands).
          heardID[id] = e
        elseif tonumber(e.i) then
          heardItem[tonumber(e.i)] = true
        end
      end
    end
    local E = type(Enum) == "table" and Enum.AuctionStatus or nil
    local SOLD = E and E.Sold or 1
    local band = type(house.GetTimeLeftBandInfo) == "function" and house.GetTimeLeftBandInfo or nil
    local read, k, cut, latest = n, 0, nil, nil
    if read > READ then read, full = READ, false end
    -- (s43: whole, for Listen: told so, all read, at least one; and below,
    -- every row a table naming its auction.)
    local whole = told and full and n > 0
    for id in pairs(inList) do inList[id] = nil end
    for id in pairs(price) do price[id], itemOf[id] = nil, nil end
    for id in pairs(soldLo) do soldLo[id], soldHi[id], soldN[id], soldX[id] = nil, nil, nil, nil end
    for i = 1, read do
      local info = house.GetOwnedAuctionInfo(i)
      if type(info) == "table" then
        local id = Num(info.auctionID) or 0
        -- (s46: 2, running; 1, a sold row of it alone.)
        if id > 0 then
          if Num(info.status) == (E and E.Active or 0) then
            inList[id] = 2
            local post = type(watch.up) == "table" and watch.up[id]
            if type(post) == "table" then post.s = 1 end
          elseif not inList[id] then
            inList[id] = 1
          end
        else
          whole = false
        end
        -- (A row whose item key is not a table is not read as whole either.)
        if type(info.itemKey) ~= "table" then whole = false end
        local left = Num(info.timeLeftSeconds)
        if not left and band then
          local which = Num(info.timeLeft)
          if which then
            local _, most = band(which)
            left = Num(most)
          end
        end
        if left then
          local heard, sold = false, Num(info.status) == SOLD
          if sold then
            local key = info.itemKey
            local itemID = type(key) == "table" and Num(key.itemID) or nil
            heard = heardID[id] or (itemID ~= nil and heardItem[itemID]) or false
            -- s42 R03: a sale heard by its id: when its gold lands.
            if type(heard) == "table" then O.Lands(heard, info, now) end
          end
          if not heard and sold and id > 0 then
            -- s44: the list gives a row for each sold part of a commodity's
            -- auction, all under its id; they are kept after the list, the
            -- soonest and the latest of them (below), so one auction's parts
            -- take two ends at most and push no running auction's end out.
            local e = now + (left > 0 and left or 0)
            if not latest or e > latest then latest = e end
            local lo = soldLo[id]
            if not lo then soldX[id] = OneItem(info) end
            if not lo or e < lo then soldLo[id] = e end
            if not lo or e > soldHi[id] then soldHi[id] = e end
            soldN[id] = (soldN[id] or 0) + 1
          elseif not heard then
            local e = now + (left > 0 and left or 0)
            if not latest or e > latest then latest = e end
            local out
            k, out = Keep(k, e, id, OneItem(info), now)
            if out and (not cut or out < cut) then cut = out end
            -- s42 ah2: a running auction kept so far: its one price, for
            -- Price (one pushed out later is only never asked).
            if out ~= e and not sold and id > 0 then
              local m = Certain(info)
              if m then
                local key = info.itemKey
                price[id], itemOf[id] = m, type(key) == "table" and Num(key.itemID) or nil
              end
            end
          end
        end
      else
        whole = false
      end
    end
    -- s44: each auction's sold rows: its soonest end, and its latest where
    -- there were two or more (the ones between land before the latest).
    for id, lo in pairs(soldLo) do
      local out
      k, out = Keep(k, lo, id, soldX[id], now)
      if out and (not cut or out < cut) then cut = out end
      if soldN[id] > 1 then
        k, out = Keep(k, soldHi[id], id, soldX[id], now)
        if out and (not cut or out < cut) then cut = out end
      end
    end
    local notes = 0
    -- s46: what was worked out and the list says otherwise, first.
    if MM.Auctions and MM.Auctions.ListSays then MM.Auctions.ListSays(watch, inList, whole, O.lastAt) end
    if whole then k, cut, notes = Listen(watch, k, cut, now, seen) end
    if not full then
      -- What was not read ends within the longest listing.
      local most = now + AUCTION_LONGEST
      if not cut or most < cut then cut = most end
      if not latest or most > latest then latest = most end
    end
    Write(watch, k, cut)
    Price(watch, k, now)
    -- s43: read whole, the ends kept are all its auctions (O.Clear).
    watch.endsW = whole and now or nil
    if latest then
      local untilAt = tonumber(watch.auctionsUntil)
      watch.auctionsUntil = (full or not untilAt or latest > untilAt) and latest or untilAt
      if not watch.auctionAt then watch.auctionAt = now end
    elseif tonumber(watch.auctionsUntil) and watch.auctionsUntil > now then
      -- Nothing runs any more, and no sale's gold is on its way unheard.
      watch.auctionsUntil = now
    end
    -- s43: the ends Listen found gone, noted now the ends are written.
    local A = MM.Auctions
    for i = 1, notes do
      local e = lE[i]
      local lt = now + MM.SALE_LANDS
      if e <= now and e + MM.SALE_LANDS + O.SLACK < lt then lt = e + MM.SALE_LANDS + O.SLACK end
      local noted = A and A.NoteEnded and A.NoteEnded(lI[i], lX[i], e, lt)
      if noted then
        for g = 1, #gI do
          if gI[g] == lI[i] then gI[g] = false end
        end
      end
    end
    -- s44: an end Spend let go and the list noted as ended is one mail, held
    -- once: where every end Spend let go was so noted, and nothing since
    -- raised the "+", it is as before Spend.
    if spent ~= was and watch.uncountedAt == spent then
      local all = true
      for g = 1, #gI do
        if gI[g] ~= false then
          all = false
          break
        end
      end
      if all then watch.uncountedAt = was end
    end
    stat.reads, stat.at, stat.n, stat.read, stat.whole = stat.reads + 1, now, n, read, whole
    stat.noted = stat.noted + notes
    CharactersChanged()
  end

  -- Read only while the auction house is open: a list read after it
  -- closed could be the game's emptied one.
  -- (s43, compat MUST 2: a fault is Postbox's own record's, ns.NoteError,
  -- never the game's error handler.)
  local function Run()
    queued = false
    if not on then return end
    lastAt = GetTime()
    local ok, err = pcall(Pass)
    if not ok then
      stat.err = true
      if ns.NoteError then ns.NoteError(err) end
    end
  end

  -- OWNED_AUCTIONS_UPDATED: read once, the next frame, however often it
  -- comes in one; and then at most once each GAP seconds, the list as it
  -- stands by then (one one-shot timer).
  -- (s43: when the first of a burst came, O.listAt: Listen's "known before
  -- the list came".)
  local function Updated()
    O.lastAt = time()
    if queued then return end
    queued = true
    O.listAt = O.lastAt
    local wait = lastAt + GAP - GetTime()
    C_Timer.After(wait > 0 and wait or 0, Run)
  end

  -- AUCTION_HOUSE_SHOW / AUCTION_HOUSE_CLOSED: listened to only between.
  function O.Open()
    if on or not MemoryEnabled() or not ns.Events then return end
    on = ns.Events.Register("OWNED_AUCTIONS_UPDATED", Updated) and true or false
    registered.ownedList = on
  end

  function O.Close()
    if not on then return end
    on = false
    ns.Events.Unregister("OWNED_AUCTIONS_UPDATED", Updated)
  end

  -- s43 (compat MUST 9): one line for /postbox debug: the list's reads
  -- this session, the last one's time, its count, whether the game said it
  -- was whole, the rows read, and the ends noted as ended from it.
  function O.Report()
    local realm, who = Me()
    local watch = WatchFor(realm, who, false)
    local ends = watch and type(watch.ends) == "table" and math.floor(#watch.ends / 2) or 0
    local heard = MM.Auctions and MM.Auctions.heard
    return string.format("auctions list: %d read%s this session%s; %d ends kept, %s; ended noted %d%s%s",
      stat.reads, stat.reads == 1 and "" or "s",
      stat.reads > 0 and string.format(", last %ds ago, %d auctions, game says whole %s, %d rows read%s",
        time() - stat.at, stat.n, stat.told, stat.read, stat.whole and ", read whole" or "") or "",
      ends, (watch and type(watch.endsX) == "table") and "with items" or "old layout",
      stat.noted, stat.err and ", a pass failed (see errors)" or "",
      heard and string.format("; cancels: %d placed, the game said %d, %d of them ours in time, last id %s",
        heard.placed, heard.said, heard.ours, heard.id) or "")
  end

  -- watch, auctionID: a notice of that auction was heard (2g's Note).
  -- (s43: its `endsX` entry with it; one not said alike lets `endsX` go.)
  function O.Heard(watch, auctionID)
    local ends = watch and watch.ends
    if type(ends) ~= "table" then return end
    local n = #ends
    for j = 2, n, 2 do
      if ends[j] == auctionID then
        for m = j - 1, n - 2 do ends[m] = ends[m + 2] end
        ends[n], ends[n - 1] = nil, nil
        local x = watch.endsX
        if type(x) == "table" then
          if x[2 * j - 2] == auctionID then
            local nx = #x
            for m = 2 * j - 3, nx - 4 do x[m] = x[m + 4] end
            for m = nx, nx - 3, -1 do x[m] = nil end
          else
            watch.endsX = nil
          end
        end
        return
      end
    end
  end

  -- watch, e, auctionID, now: a post heard (AUCTION_HOUSE_AUCTION_CREATED),
  -- its end into the ends kept, sorted, ENDS at most.
  -- (s43: `item`, the post's item where it is one of one, A.lastItem.)
  function O.Add(watch, e, auctionID, now, item)
    local realm, who = Me()
    local snap = SnapshotFor(realm, who)
    local seen = snap and tonumber(snap.seenAt) or 0
    Spend(watch, now, seen)
    local id = tonumber(auctionID) or 0
    local k, cut, out = 0, tonumber(watch.endsMore), nil
    if cut and cut <= now then cut = nil end
    local ends = watch.ends
    if type(ends) == "table" then
      for j = 1, #ends, 2 do
        if type(ends[j]) == "number" and ends[j] > now and ends[j + 1] ~= id then
          local was, conf = Fact(watch, (j + 1) / 2)
          k, out = Keep(k, ends[j], ends[j + 1], was, conf)
          if out and (not cut or out < cut) then cut = out end
        end
      end
    elseif type(watch.up) == "table" then
      -- The first kept: the running posts' own ends, by auction (2g's `up`).
      for upID, note in pairs(watch.up) do
        local t = type(note) == "table" and tonumber(note.e) or nil
        if t and t > now and upID ~= id then
          local one = not note.u and not note.n and tonumber(note.i) or 0
          k, out = Keep(k, t, upID, one, tonumber(note.t) or 0)
          if out and (not cut or out < cut) then cut = out end
        end
      end
    end
    k, out = Keep(k, e, id, tonumber(item) or 0, now)
    if out and (not cut or out < cut) then cut = out end
    Write(watch, k, cut)
  end
end

-------------------------------------------------------------
-- 2i. The auction house's list of this character's bids (s42 ah2)
--
-- A bid that is outbid comes back by mail, and one that wins brings the
-- item: one mail of the auction house's either way. The outbid notice says
-- so wherever the player is, but nothing told which bid, nor whether it was
-- one this character was winning, so it could only say "and more". The
-- auction house's own list of this character's bids says which are its
-- winning ones (a bid's bidder is this character): the game asks for it the
-- first time the auction house opens each session and on its Bids tab, an
-- auction addon may ask (BIDS_UPDATED), and a bid placed joins it
-- (BID_ADDED). Read as MM.Owned reads the auctions: listened to only while
-- the auction house is open, once the next frame however often it comes,
-- then at most once each GAP seconds; nothing is asked for, nothing of the
-- auction house's is touched or hooked; the same on Retail and on WoW
-- Forever (one API on both).
--
-- Kept, in the watch (2b): `bids`, the auctions this character's bid was
-- winning at the last reading -- auction id, item id and the bid, in turn,
-- BIDS of them at most -- and `bidsAt`, when. One of them that a later
-- reading proves no longer its winning bid sent one mail, noted as the
-- auctions' outcomes are (2g, A.NoteBid): "outbid" where the list shows
-- another's bid on it (the bid back), "bid" where it is gone from a whole
-- list (it ended: the item, or the bid back). Only where no visit came
-- between the two readings (it may hold that mail), and never where the
-- notice that it was won was heard (that note counts it). The outbid notice
-- of one of them is its "outbid" at once (B.Outbid) and takes it out of
-- `bids`, so nothing counts it twice; any other outbid notice says "and
-- more", as before. A list read in part (HasFullBidResults, or past READ)
-- proves only what it shows. Only BIDS_UPDATED brings a whole list; a bid
-- added only adds.
-------------------------------------------------------------
MM.Bids = {}
do
  local B = MM.Bids
  local BIDS, READ, GAP = 16, 100, 10
  -- The pass's own tables, made once: this reading's bids by auction id (1
  -- this character's winning one, 2 another's, 3 nobody's it can tell), and
  -- the winning ones to keep, in turn as `bids` keeps them.
  local state, nI, nItem, nBid = {}, {}, {}, {}
  -- `whole`: a whole list came (BIDS_UPDATED) since the last pass.
  local queued, on, whole, lastAt = false, false, false, -GAP

  local function Num(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    return tonumber(v)
  end

  local function Plain(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    return v
  end

  -- watch, id -> whether the notice that this auction was won was heard: its
  -- note (2g, "bought" by the notice's auction id) counts its mail.
  local function Won(watch, id)
    local pending = type(watch.pending) == "table" and watch.pending or nil
    for i = 1, pending and #pending or 0 do
      local e = pending[i]
      if e.k == "bought" and e.a == id then return true end
    end
    return false
  end

  -- watch, j: the bid at j (of `bids`) taken out.
  local function Drop(watch, j)
    local held = watch.bids
    local n = #held
    for m = j, n - 3 do held[m] = held[m + 3] end
    held[n], held[n - 1], held[n - 2] = nil, nil, nil
    if n <= 3 then watch.bids, watch.bidsAt = nil, nil end
  end

  -- The list, read: one pass, at most READ bids.
  local function Pass()
    if not MemoryEnabled() then return end
    local house = C_AuctionHouse
    if type(house) ~= "table" or type(house.GetNumBids) ~= "function"
        or type(house.GetBidInfo) ~= "function" or type(_G.UnitGUID) ~= "function" then return end
    local me = Plain(_G.UnitGUID("player"))
    if type(me) ~= "string" or me == "" then return end
    local n = Num(house.GetNumBids())
    if not n or n < 0 then return end
    local realm, who = Me()
    local watch = WatchFor(realm, who, false)
    local held = watch and type(watch.bids) == "table" and watch.bids or nil
    local full = whole
    if full and type(house.HasFullBidResults) == "function" then full = Plain(house.HasFullBidResults()) == true end
    local read = n
    if read > READ then read, full = READ, false end
    for id in pairs(state) do state[id] = nil end
    local k = 0
    for i = 1, read do
      local info = house.GetBidInfo(i)
      if type(info) == "table" then
        local id = Num(info.auctionID)
        if id and id > 0 then
          local bidder = Plain(info.bidder)
          if type(bidder) == "string" and bidder == me then
            state[id] = 1
            if k < BIDS then
              k = k + 1
              local key = info.itemKey
              nI[k], nItem[k] = id, type(key) == "table" and Num(key.itemID) or false
              nBid[k] = Num(info.bidAmount) or false
            end
          elseif type(bidder) == "string" and bidder ~= "" then
            state[id] = 2
          elseif not state[id] then
            state[id] = 3
          end
        end
      end
    end
    if k == 0 and not held then return end
    if not watch then watch = WatchFor(realm, who, true) end
    if not watch then return end
    local now = time()
    local snap = SnapshotFor(realm, who)
    -- No visit since the last reading: what left the list since came after
    -- the box was last seen.
    local since = (tonumber(watch.bidsAt) or 0) >= (snap and tonumber(snap.seenAt) or 0)
    local carried = false
    local A = MM.Auctions
    for j = 1, held and #held or 0, 3 do
      local id = held[j]
      local s = state[id]
      if s == 2 or (s == nil and full) then
        if since and not Won(watch, id) then
          A.NoteBid(s == 2 and "outbid" or "bid", A.SRC.list, id, tonumber(held[j + 1]),
            s == 2 and tonumber(held[j + 2]) or nil)
        end
      elseif s ~= 1 and k < BIDS then
        -- Not shown (a list in part), or shown with no bidder it can tell:
        -- kept as it was.
        k = k + 1
        nI[k], nItem[k], nBid[k] = id, held[j + 1], held[j + 2]
        carried = true
      end
    end
    if k == 0 then
      watch.bids, watch.bidsAt = nil, nil
    else
      local list = type(watch.bids) == "table" and watch.bids or {}
      local m = #list
      for j = 1, k do list[3 * j - 2], list[3 * j - 1], list[3 * j] = nI[j], nItem[j], nBid[j] end
      for j = m, 3 * k + 1, -1 do list[j] = nil end
      watch.bids = list
      -- One carried is as old as its last reading: the whole set dated then.
      watch.bidsAt = (carried and tonumber(watch.bidsAt)) or now
    end
  end

  local function Run()
    queued = false
    if not on then return end
    lastAt = GetTime()
    -- (s43, compat MUST 2: a fault into Postbox's own record.)
    local ok, err = pcall(Pass)
    if not ok and ns.NoteError then ns.NoteError(err) end
    whole = false
  end

  -- BIDS_UPDATED / BID_ADDED: read once, the next frame, however often
  -- they come in one; then at most once each GAP seconds (one one-shot
  -- timer), as MM.Owned.
  local function Updated(event)
    if event == "BIDS_UPDATED" then whole = true end
    if queued then return end
    queued = true
    local wait = lastAt + GAP - GetTime()
    C_Timer.After(wait > 0 and wait or 0, Run)
  end

  -- AUCTION_HOUSE_SHOW / AUCTION_HOUSE_CLOSED: listened to only between.
  function B.Open()
    if on or not MemoryEnabled() or not ns.Events then return end
    local a = ns.Events.Register("BIDS_UPDATED", Updated)
    local b = ns.Events.Register("BID_ADDED", Updated)
    on = (a or b) and true or false
    registered.bidsList = on
  end

  function B.Close()
    if not on then return end
    on, whole = false, false
    ns.Events.Unregister("BIDS_UPDATED", Updated)
    ns.Events.Unregister("BID_ADDED", Updated)
  end

  -- auctionID, won, name -> the auction house's notice of one of this
  -- character's bids (`name`, the item as it says it): outbid (its bid back:
  -- one mail, noted at once where the list had it as this character's
  -- winning bid; -> whether it was) or won (`won`: the won note counts it).
  -- Either way it leaves `bids`.
  function B.Heard(auctionID, won, name)
    auctionID = Num(auctionID)
    if not auctionID or auctionID <= 0 or not MemoryEnabled() then return false end
    local realm, who = Me()
    local watch = WatchFor(realm, who, false)
    local held = watch and type(watch.bids) == "table" and watch.bids or nil
    for j = 1, held and #held or 0, 3 do
      if held[j] == auctionID then
        local item, bid = tonumber(held[j + 1]), tonumber(held[j + 2])
        Drop(watch, j)
        if won then return false end
        local A = MM.Auctions
        A.NoteBid("outbid", A.SRC.notice, auctionID, item, bid, name)
        return true
      end
    end
    return false
  end
end

-------------------------------------------------------------
-- 3. Rows
--
-- A memory row is a mail row drawn from a snapshot instead of the live
-- inbox: the same columns, words and colours (Core/CollectTab.lua's
-- CT.RowRules), read-only. Built here and used by both windows -- this one,
-- and the Postbox window's Mail tab when it shows another character's box.
-------------------------------------------------------------

local ROW_ICON = 18

-- The mail row rules, or nil when the collect screen has not loaded -- in
-- which case the row falls back to plain text, which is still a correct if
-- plainer row.
local function Rules()
  return ns.CollectTab and ns.CollectTab.RowRules or nil
end

-- A character's class, as Postbox recorded it at that character's login.
local function ClassOf(realm, name)
  local classes = ns.Store and ns.Store.Get and ns.Store.Get("altClasses")
  local byRealm = type(classes) == "table" and classes[realm] or nil
  return type(byRealm) == "table" and byRealm[name] or nil
end

-- realm, name [, noRealm [, ground]] -> the name in its class colour (plain
-- where the class is not known), and the realm after it, quieter, when it is
-- not the one being played -- unless `noRealm`: where a box is already on
-- screen, picked from a list that named the realm, the name alone says
-- whose. `ground`: where the name is read when not on the lists -- "tooltip"
-- for a tooltip, which stays dark in Light mode: both colours are inked for
-- it (Theme section 2c).
function MM.ClassName(realm, name, noRealm, ground)
  local text = tostring(name or "")
  -- Forever: no ruleset after a full name, and the player's own as they
  -- have chosen to see it.
  local forever = ns.Helpers.TwoPartNames()
  if forever then text = ns.Helpers.ShownName(text) end
  local CS = ns.ContactService
  local token = ClassOf(realm, name)
  if token and CS and CS.WrapClass then text = CS.WrapClass(token, text, ground) end
  if not noRealm and not forever and realm and realm ~= ns.Helpers.PlayerRealm() then
    text = text .. " " .. ns.Theme.Colorize("textSecondary", "- " .. realm, ground)
  end
  return text
end

-- realm, name -> the atlas for that character's class crest, or a generic
-- figure where the class is not known. The character picker wears the crest
-- of the box on screen, so the control says whose box it is.
local CLASS_FALLBACK = { "groupfinder-icon-friend", "socialqueuing-icon-group" }
function MM.ClassIcon(realm, name)
  local T = ns.Theme
  local token = ClassOf(realm, name)
  if type(token) == "string" and token ~= "" then
    local H = ns.Helpers
    local lower = (H and H.Lower) and H.Lower(token) or token
    local atlas = T.FirstAtlas({ "classicon-" .. lower, "groupfinder-icon-class-" .. lower })
    if atlas then return atlas end
  end
  return T.FirstAtlas(CLASS_FALLBACK)
end

-------------------------------------------------------------
-- 3c'. Class icons
--
-- One place decides how a character's class is drawn wherever the
-- switcher shows one: the Inbox button's cap on the Mail tab, Mail Memory's
-- own plate, each row of the character list both open, and the heading
-- over a character's matches in a search of every box (MM.FillRow). The
-- style is the player's choice (Options > Window, "Class icons";
-- profile.classIcons, UI.GetClassIcons):
--   game      the game's ability-style class icons,
--             Interface\Icons\ClassIcon_*, cropped as an item's icon is
--             (the default; until 1.70 "Game: square", whose saved id
--             "square" reads as game)
--   round     the game's gold-ringed portraits, UI-Classes-Circles cut
--             with CLASS_ICON_TCOORDS
--   painted, pixel, comic, glyphs
--             Postbox's own sheets (Media/ClassIcons), 4 x 4 cells in
--             SHEET_CELL's order; glyphs is white art worn in the class
--             colour the names in the list wear (ContactService)
--   eui:<s>   one of EllesmereUI's class icon sets, only while EllesmereUI
--             is loaded: the sheet path, the style list and each class's
--             cell are asked of EllesmereUI itself (EUI below), so Postbox
--             carries none of its art or data and follows its updates.
-- A style the client cannot draw for a character's class (Game included,
-- where the client has no ClassIcon_ file for it) draws that one in the
-- game's class crest (MM.ClassIcon's atlas; on a cap cropped, MM.SetCrest);
-- a saved style that is not offered now (EllesmereUI not
-- loaded) is read as game and left as saved, so it returns with it. A
-- character whose class is not known wears the generic figure in every
-- style. Every answer is kept per class the first time it is worked out:
-- a repaint makes no tables and no strings.
-------------------------------------------------------------
do
  local Icons = {}
  MM.Icons = Icons

  local SHEET_DIR = "Interface\\AddOns\\Postbox\\Media\\ClassIcons\\"
  -- Postbox's own sheets. `cell`: the art's box inside a cell of the sheet,
  -- as a share of the cell: the art fills that box, the gutter round it
  -- keeps the next cell's texels out of the small mips. comic and glyphs:
  -- 58 of 64 texels; pixel: 28 of 32, one texel an art pixel; painted: 52
  -- of 64, cut past the frame its pictures were painted with (three texels
  -- of it inside the gutter), so the icon shows the picture, not a frame
  -- inside whatever border the look gives it.
  -- Each is drawn from its box, so the art runs to the icon's edges as the
  -- game's crest does, and sampled with the client's own filtering and mip
  -- chain (no filter given): pixel's sheet is the art's own 32 x 32 grid per
  -- cell, so at 18 and 22 it is softened evenly rather than having single
  -- art pixels dropped or doubled, as NEAREST would.
  local SHEETS = {
    painted = { file = SHEET_DIR .. "painted.tga", gutter = 6 / 64 },
    pixel   = { file = SHEET_DIR .. "pixel.tga",   gutter = 2 / 32 },
    comic   = { file = SHEET_DIR .. "comic.tga",   gutter = 3 / 64 },
    glyphs  = { file = SHEET_DIR .. "glyphs.tga",  gutter = 3 / 64, tint = true },
  }
  local SHEET_CELL = {
    WARRIOR = 0, PALADIN = 1, HUNTER = 2, ROGUE = 3, PRIEST = 4, DEATHKNIGHT = 5, SHAMAN = 6, MAGE = 7,
    WARLOCK = 8, MONK = 9, DRUID = 10, DEMONHUNTER = 11, EVOKER = 12,
  }
  -- The order the option lists them in; EllesmereUI's after these. None,
  -- the last of Postbox's own: no class icon anywhere, the names in their
  -- class colours alone, and every place that kept the icon's room gives it
  -- back (Icons.Off).
  Icons.ORDER = { "game", "round", "painted", "pixel", "comic", "glyphs", "none" }
  Icons.NAMES = {
    game = "CLASS_ICONS_GAME", round = "CLASS_ICONS_ROUND",
    painted = "CLASS_ICONS_PAINTED", pixel = "CLASS_ICONS_PIXEL", comic = "CLASS_ICONS_COMIC",
    glyphs = "CLASS_ICONS_GLYPHS", none = "CLASS_ICONS_NONE",
  }
  -- None's item in the option's list: no art, its square kept empty, so
  -- its name starts where the others' names do (Lib/UI/Dropdown.lua).
  local NONE_SPEC = { blank = true }

  -- The game's art. The portraits' sheet and the class icons' folder (Game);
  -- a class icon is cropped as an item's icon is (MM.CREST_CROP), its own
  -- frame cut away, the same on a cap, a list's row and the option's items.
  local CIRCLES = "Interface\\TargetingFrame\\UI-Classes-Circles"
  local SQUARE_DIR = "Interface\\Icons\\ClassIcon_"

  -- Whether the client holds a file: its file id, where the client can say
  -- (the way Arrange's coin is looked up). Without the API, nothing is
  -- claimed.
  local function HasFile(path)
    if type(GetFileIDFromPath) ~= "function" then return false end
    local ok, id = pcall(GetFileIDFromPath, path)
    return ok and type(id) == "number" and id > 0
  end

  -- Per class, worked out once: the crest's atlas (false where none), the
  -- class icon's path (false where the client has no such file).
  local crestOf, squareOf = {}, {}
  local fallback
  local function Crest(token)
    if not token then
      if fallback == nil then fallback = ns.Theme.FirstAtlas(CLASS_FALLBACK) or false end
      return fallback or nil
    end
    local atlas = crestOf[token]
    if atlas == nil then
      local H = ns.Helpers
      local lower = (H and H.Lower) and H.Lower(token) or token
      atlas = ns.Theme.FirstAtlas({ "classicon-" .. lower, "groupfinder-icon-class-" .. lower }) or false
      crestOf[token] = atlas
    end
    if atlas then return atlas end
    return Crest(nil)
  end
  local function Square(token)
    local path = squareOf[token]
    if path == nil then
      path = SQUARE_DIR .. token
      if not HasFile(path) then path = false end
      squareOf[token] = path
    end
    return path or nil
  end
  local circlesHeld
  local function Round(token)
    local all = CLASS_ICON_TCOORDS
    local c = type(all) == "table" and all[token] or nil
    if type(c) ~= "table" or type(c[4]) ~= "number" then return nil end
    if circlesHeld == nil then circlesHeld = HasFile(CIRCLES) end
    return circlesHeld and c or nil
  end

  -- EllesmereUI, asked at run time: its class -> cell table
  -- (EllesmereUI.CLASS_ICON_SPRITE_COORDS, { left, right, top, bottom } per
  -- class file, shared by every EllesmereUI module) and its Class Icon
  -- Theme list and sheet paths (EllesmereUI.FriendsKit: ICON_STYLE_ORDER,
  -- ICON_STYLE_VALUES, ClassIconSprite). nil while any of it is missing.
  local EUI = {}
  function EUI.Get()
    local eui = _G.EllesmereUI
    if type(eui) ~= "table" then return nil end
    local coords, kit = eui.CLASS_ICON_SPRITE_COORDS, eui.FriendsKit
    if type(coords) ~= "table" or type(kit) ~= "table" or type(kit.ClassIconSprite) ~= "function"
        or type(kit.ICON_STYLE_ORDER) ~= "table" then
      return nil
    end
    return coords, kit
  end
  -- An EllesmereUI style's sheet, as EllesmereUI names it, kept once: a
  -- path into EllesmereUI's own folder, or false. "blizzard" is the game's
  -- art, not a sheet of EllesmereUI's.
  local euiPath = {}
  function EUI.Path(style, kit)
    local path = euiPath[style]
    if path == nil then
      path = false
      if style ~= "blizzard" then
        local ok, p = pcall(kit.ClassIconSprite, style)
        if ok and type(p) == "string" and p:lower():find("^interface\\addons\\ellesmereui\\") then path = p end
      end
      euiPath[style] = path
    end
    return path or nil
  end
  -- "eui:<style>" -> <style>, once per id seen; false for any other id.
  local euiStyleOf = {}
  function EUI.StyleOf(id)
    local s = euiStyleOf[id]
    if s == nil then
      s = (type(id) == "string" and id:sub(1, 4) == "eui:" and #id > 4) and id:sub(5) or false
      euiStyleOf[id] = s
    end
    return s
  end
  -- Whether EllesmereUI lists `style` now.
  function EUI.Lists(kit, style)
    local order = kit.ICON_STYLE_ORDER
    for i = 1, #order do
      if order[i] == style then return true end
    end
    return false
  end

  -- The style saved, as it can be drawn now: the id, and for an
  -- EllesmereUI one its style and sheet. A style not on offer reads as game,
  -- "square" (Game: square until 1.70, now Game's own art) among them.
  local function Current()
    local UI = ns.MailboxUI
    local id = UI and UI.GetClassIcons and UI.GetClassIcons() or "game"
    if SHEETS[id] or id == "round" or id == "none" then return id end
    local style = EUI.StyleOf(id)
    if style then
      local _, kit = EUI.Get()
      local path = kit and EUI.Lists(kit, style) and EUI.Path(style, kit)
      if path then return id, style, path end
    end
    return "game"
  end
  Icons.Current = Current

  -- Whether None is chosen: no class icon anywhere, and no room kept for
  -- one (the plates' cap, the character list's rows).
  function Icons.Off()
    return Current() == "none"
  end

  -- style id, class file -> how that class is drawn in that style:
  --   "atlas", atlas
  --   "file", file, left, right, top, bottom, tinted
  -- The game's crest where the style has nothing for the class (Game too,
  -- where the client has no ClassIcon_ file for it) or the class is unknown.
  local function Resolve(id, token, euiStyle, euiFile)
    if token then
      local sheet = SHEETS[id]
      if sheet then
        local cell = SHEET_CELL[token]
        if cell then
          local g = sheet.gutter / 4
          local l, t = (cell % 4) / 4, math.floor(cell / 4) / 4
          return "file", sheet.file, l + g, l + 0.25 - g, t + g, t + 0.25 - g, sheet.tint
        end
      elseif id == "round" then
        local c = Round(token)
        if c then return "file", CIRCLES, c[1], c[2], c[3], c[4], false end
      elseif id == "game" then
        local path = Square(token)
        if path then
          local k = MM.CREST_CROP
          return "file", path, k, 1 - k, k, 1 - k, false
        end
      elseif euiFile then
        local coords = EUI.Get()
        local c = coords and coords[token]
        if type(c) == "table" and type(c[4]) == "number" then
          return "file", euiFile, c[1], c[2], c[3], c[4], false
        end
      end
    end
    return "atlas", Crest(token)
  end

  -- texture, class file [, size [, how]] -> the texture wears that class's
  -- icon in the chosen style: its file or atlas, its crop, its colour.
  -- `size`: the size it is drawn at (one sheet serves every size today).
  -- `how`: nil, a list's icon (the crest, where it is the fallback, whole);
  -- "cap", a plate's portrait cap (the crest cropped, MM.SetCrest; its
  -- colour is the cap's to paint, MM.PaintPickIcon, which multiplies in the
  -- tint kept here); "muted", a hidden character's row (a tinted style
  -- white, so the row's grey reads as grey). Builds nothing.
  -- Returns whether there is an icon to show: false with None, which leaves
  -- the texture empty and holding nothing a later style could trip on (no
  -- file or atlas kept, no colour), for its caller to hide.
  function Icons.Apply(tex, token, size, how)
    if not tex then return false end
    if token == "" then token = nil end
    local id, euiStyle, euiFile = Current()
    if id == "none" then
      tex.__pbIconFile, tex.__pbAtlas = nil, nil
      tex:SetTexture(nil)
      if how == "cap" then
        tex.__pbTintR, tex.__pbTintG, tex.__pbTintB = 1, 1, 1
      elseif tex.__pbIconTinted then
        tex.__pbIconTinted = nil
        tex:SetVertexColor(1, 1, 1)
      end
      return false
    end
    local kind, file, l, r, t, b, tinted = Resolve(id, token, euiStyle, euiFile)
    local tr, tg, tb = 1, 1, 1
    if kind == "atlas" then
      tex.__pbIconFile = nil
      if how == "cap" then
        if file then MM.SetCrest(tex, file) end
      else
        tex.__pbAtlas = nil
        if file then MM.WearAtlas(tex, file, 0) else tex:SetTexture(nil) end
      end
    else
      -- SetCrest keeps the atlas it set; another file is not it.
      tex.__pbAtlas = nil
      if tex.__pbIconFile ~= file then
        tex.__pbIconFile = file
        tex:SetTexture(file)
      end
      tex:SetTexCoord(l, r, t, b)
      if tinted and how ~= "muted" then
        local CS = ns.ContactService
        local cr, cg, cb
        if CS and CS.ClassColour then cr, cg, cb = CS.ClassColour(token) end
        if cr then tr, tg, tb = cr, cg, cb end
      end
    end
    if how == "cap" then
      -- The cap's painter multiplies these in (MM.PaintPickIcon).
      tex.__pbTintR, tex.__pbTintG, tex.__pbTintB = tr, tg, tb
    elseif tr ~= 1 or tg ~= 1 or tb ~= 1 then
      tex.__pbIconTinted = true
      tex:SetVertexColor(tr, tg, tb)
    elseif tex.__pbIconTinted then
      tex.__pbIconTinted = nil
      tex:SetVertexColor(1, 1, 1)
    end
    return true
  end

  -- texture -> another painter is about to draw on it (a row that was a
  -- character's heading and is now a mail, MM.FillRow): what Apply kept of
  -- it no longer holds. Without this, the row's next turn as a heading in
  -- the same sheet style would skip setting the sheet and cut its cell out
  -- of the mail's icon, and a tinted style's colour would stay on the mail.
  function Icons.Release(tex)
    tex.__pbIconFile, tex.__pbAtlas = nil, nil
    if tex.__pbIconTinted then
      tex.__pbIconTinted = nil
      tex:SetVertexColor(1, 1, 1)
    end
  end

  -- The styles the client can draw now for the class of the character being
  -- played, in the option's order: ids, EllesmereUI's as "eui:<style>".
  -- For the options, when their page is built.
  function Icons.Styles()
    local out = {}
    local _, token = UnitClass("player")
    for i = 1, #Icons.ORDER do
      local id = Icons.ORDER[i]
      local ok = true
      if id == "round" then ok = token ~= nil and Round(token) ~= nil end
      if ok then out[#out + 1] = id end
    end
    local coords, kit = EUI.Get()
    if kit and token and type(coords[token]) == "table" then
      local order = kit.ICON_STYLE_ORDER
      for i = 1, #order do
        local style = order[i]
        if type(style) == "string" and EUI.Path(style, kit) then out[#out + 1] = "eui:" .. style end
      end
    end
    return out
  end

  -- id -> the style's name in the option's list.
  function Icons.Name(id)
    local key = Icons.NAMES[id]
    if key then return L[key] end
    local style = EUI.StyleOf(id)
    if style then
      local _, kit = EUI.Get()
      local names = kit and kit.ICON_STYLE_VALUES
      local name = type(names) == "table" and names[style] or nil
      return string.format(L["CLASS_ICONS_EUI"], type(name) == "string" and name or style)
    end
    return tostring(id)
  end

  -- id, class file -> the art a dropdown item shows for that style
  -- (Lib/UI/Dropdown.lua: texture or atlas, coords, color).
  function Icons.Spec(id, token)
    if id == "none" then return NONE_SPEC end
    local style = EUI.StyleOf(id)
    local _, kit = EUI.Get()
    local path = style and kit and EUI.Path(style, kit) or nil
    local kind, file, l, r, t, b, tinted = Resolve(id, token, style, path)
    if kind == "atlas" then return file and { atlas = file } or nil end
    local spec = { texture = file, coords = { l, r, t, b } }
    if tinted then
      local CS = ns.ContactService
      local cr, cg, cb
      if CS and CS.ClassColour then cr, cg, cb = CS.ClassColour(token) end
      if cr then spec.color = { cr, cg, cb } end
    end
    return spec
  end

  -- The choice changed: every place that wears a class icon, painted again
  -- at once -- the open character list, Mail Memory's window, the Mail
  -- tab's Inbox cap.
  function Icons.Changed()
    local list = MM._picker
    if list and list:IsShown() and MM.RepaintPicker then MM.RepaintPicker(list) end
    if MM.Refresh then MM.Refresh() end
    local UI = ns.MailboxUI
    if UI and type(UI.RefreshMemoryState) == "function" then UI.RefreshMemoryState() end
  end
end

-- texture, realm, name [, size [, how]] -> that character's class icon on
-- the texture, in the chosen style (MM.Icons.Apply). -> whether it has one
-- to show (false with None).
function MM.PaintClassIcon(tex, realm, name, size, how)
  return MM.Icons.Apply(tex, ClassOf(realm, name), size, how)
end

-- picker, realm, name -> the picker's cap wears that character's class icon
-- (nil, nil: the generic figure), painted with the cap's own colour; with
-- None, no cap (its room is given back where the plate is hosted,
-- MM.HostPick).
function MM.PaintCap(zone, realm, name)
  if not (zone and zone.Icon) then return end
  zone.Icon:SetShown(MM.Icons.Apply(zone.Icon, realm and ClassOf(realm, name) or nil, zone.lead, "cap"))
  MM.PaintPickIcon(zone)
end

-- mail -> the icon its row shows: the first item's own, as the Mail tab's
-- row has it. A record saved before the capture kept that icon (it has no
-- `it`, its list of items) holds the header's package icon, which for a mail
-- of several items is a generic crate; where it kept the item's link, the
-- icon is the item's, by that link. A number either way: nothing is made.
function MM.MailIcon(mail)
  -- A sold auction's gold: the item that sold, where it can be told
  -- (CollectTab, CT.SoldIcon, kept by its subject), else the coin; the
  -- coin always where that is chosen (CT.SoldShowsItem).
  -- A sale still on its way: its own, the coin (Arrivals.Row).
  if mail.kind == "sold" and (mail.items or 0) == 0 then
    if mail.onWay then return mail.icon end
    local CT = ns.CollectTab
    if CT and type(CT.SoldShowsItem) == "function" and not CT.SoldShowsItem() then return mail.icon end
    local icon = CT and type(CT.SoldIcon) == "function" and CT.SoldIcon(mail.subject) or nil
    if icon then return icon end
  end
  if mail.it == nil and mail.link and C_Item and type(C_Item.GetItemIconByID) == "function" then
    local icon = C_Item.GetItemIconByID(mail.link)
    if icon then return icon end
  end
  return mail.icon
end

-- row, mail, icon -> the quality of the item the row's icon (`icon`,
-- MM.MailIcon's choice) shows, for the icon's edge: by the item's link
-- where the icon is the link's, else the first of the snapshot's list, else
-- the mail's one item (or an auction's, whose icon is the item's); a sale's
-- coin its own (Theme.SlotQ.COIN); nil for
-- an icon that is not an item's (the letter or coin a note
-- falls back to, the unknown item's question mark: Theme.SlotQ.NOT_ITEM;
-- the crate a mail of several items kept), and nil while the client does
-- not know the item yet (the next bind asks again, never a loop of its
-- own). A number: nothing made.
function MM.IconQuality(row, mail, icon)
  local items = tonumber(mail.items) or 0
  local ask = C_Item and C_Item.GetItemQualityByID
  local T = ns.Theme
  -- A sale's coin: the coin's gold edge (Theme.SlotQ.COIN).
  if items <= 0 and T and T.SaleCoinQuality then return T.SaleCoinQuality(mail.kind, icon) end
  if items <= 0 or not icon or not (T and T.SlotQ) or T.SlotQ.NOT_ITEM[icon] or type(ask) ~= "function" then
    return nil
  end
  local list = row.itemList
  local id
  if mail.it == nil and mail.link then
    -- A caged pet's link is not an item's: no border.
    if MM.PetLink(mail.link) then return nil end
    id = mail.link
  elseif list then
    id = list[1]
  elseif mail.id and (items == 1 or mail.pending) then
    id = mail.id
  end
  if not id then return nil end
  return ask(id)
end

-- The crafting quality mark for a remembered mail's item: its own link where
-- the snapshot kept one, the item's generic link by id otherwise.
local function MailMark(mail)
  local R = Rules()
  if not (R and R.QualityMark) then return nil end
  local mark = R.QualityMark(mail.link)
  if not mark and mail.id and C_Item and type(C_Item.GetItemInfo) == "function" then
    local _, link = C_Item.GetItemInfo(mail.id)
    mark = R.QualityMark(link)
  end
  return mark
end

-- row, k -> what the row's mail held k-th, from the snapshot's list: its
-- icon, its name, its quality, its crafting mark and a link for it -- the
-- first item's own link where the snapshot kept it, the item's by id
-- otherwise, so a tiered reagent still wears its tier. Its count is the
-- list's. Asked on hover, never on a bind.
function MM.ItemFacts(row, k)
  local list = row.itemList
  local id = list and list[2 * k - 1]
  if not id then return nil end
  local own = (k == 1) and row.itemLink or nil
  local name, generic, quality
  if C_Item and type(C_Item.GetItemInfo) == "function" then name, generic, quality = C_Item.GetItemInfo(id) end
  local link = own or generic
  if not name and type(link) == "string" then
    name = link:match("|h%[(.-)%]|h")
    if name then name = name:gsub("%s*|A:.-|a", "") end
  end
  if not quality and C_Item and type(C_Item.GetItemQualityByID) == "function" then
    quality = C_Item.GetItemQualityByID(id)
  end
  local icon = (C_Item and type(C_Item.GetItemIconByID) == "function") and C_Item.GetItemIconByID(id) or nil
  local R = Rules()
  local mark = R and R.QualityMark and R.QualityMark(link) or nil
  return icon, name, quality, mark, link
end

-- row, tile, dress -> where what the row's mail held can be taken: at the
-- mailbox of the character whose box it is, named, or at a mailbox, for the
-- one being played. `tile`: a fan tile's line, which adds the link gesture,
-- and the try-on where `dress` (an item there is something to try on). A
-- tooltip's hint: the name inked for the tooltip.
function MM.TakeHint(row, tile, dress)
  -- s39 f99: a mail past its date has nothing left to take: a tile keeps
  -- its item's gestures, anything else says nothing (nil).
  local mail = row.mail
  if mail and MM.IsGone(mail, time()) then
    if tile then return L[dress and "TILE_HINT_LINK_DRESS" or "TILE_HINT_LINK"] end
    return nil
  end
  -- s39 f100: a sale's gold can be taken once it lands.
  if mail and mail.onWay and not tile then
    return L("MEMORY_WAY_HINT", MM.ClockText(MM.RowLands(mail)))
  end
  -- A mail holding nothing (a plain letter, or one already emptied) has
  -- nothing to collect: no hint. A sale noted before its mail (`pending`)
  -- holds the gold its mail will bring.
  if mail and not tile and not mail.pending and (tonumber(mail.money) or 0) == 0
      and (tonumber(mail.items) or 0) == 0 and (tonumber(mail.cod) or 0) == 0 then
    return nil
  end
  local myRealm, myName = Me()
  local realm, name = row.boxRealm or myRealm, row.boxName
  local on = name and not (name == myName and realm == myRealm)
  if tile then
    if on then return L(dress and "MEMORY_TILE_ON_DRESS" or "MEMORY_TILE_ON", MM.ClassName(realm, name, true, "tooltip")) end
    return L[dress and "MEMORY_TILE_HERE_DRESS" or "MEMORY_TILE_HERE"]
  end
  if on then return L("MEMORY_TAKE_ON", MM.ClassName(realm, name, true, "tooltip")) end
  return L["MEMORY_TAKE_HERE"]
end

-- R, row[, withRead] -> the State fact of a remembered mail (the rules'
-- TipState): stuck as the snapshot recorded it, with the possibilities for
-- a reason, as the Mail tab says it; and, for the row's own tooltip
-- (`withRead`), read or unread while the read mark's column is hidden.
local function TipState(R, row, withRead)
  if not (R and R.TipState) then return end
  local mail = row.mail
  local unread
  if withRead and R.Shows and not R.Shows("read") then unread = not (mail.read and not mail.pending) end
  R.TipState(row.stuck and true or nil, unread)
end

-- owner, row -> the tooltip of the icon of a remembered mail that held
-- several items, as the Mail tab's icon has one (RV.ItemsTooltip): how
-- many, one line per item in the Mail tab's own words (the rules'
-- ItemLine), the gold and the C.O.D. price, why it is stuck, and where it
-- can be taken. Whether there was a list to show.
function MM.ItemsTooltip(owner, row)
  local R = Rules()
  local T = ns.Theme
  local mail = row.mail
  if not (mail and row.itemList and R and R.ItemLine) then return false end
  T.TipBegin(owner)
  T.TipTitle(ns.Plural("COUNT_ITEMS", row.iconItems))
  local list = row.itemList
  for k = 1, row.iconItems do
    local icon, name, quality, mark = MM.ItemFacts(row, k)
    R.ItemLine(icon, name, quality, mark, list[2 * k])
  end
  if R.MoneyFacts then R.MoneyFacts(tonumber(mail.money) or 0, tonumber(mail.cod) or 0) end
  TipState(R, row)
  T.TipHint(MM.TakeHint(row))
  GameTooltip:Show()
  return true
end

-- The Holds line's pieces, filled and joined once per hover.
local tipHolds = {}

-- s42. from, to (two clock texts, MM.ClockText) -> the range the "sales on
-- the way" tooltip writes: one time where both are the same; else both,
-- by MEMORY_WAY_SPAN, the first without the marker that follows its digits
-- where the second ends in the very same one ("4:36 – 4:37 PM"). Told from
-- the texts alone: a 24-hour clock has nothing after its digits, a marker
-- written first (上午4:36) is not after them, and two different markers
-- ("11:58 AM – 12:03 PM") stay; in each of those both times stay whole.
function MM.WaySpan(from, to)
  if from == to then return from end
  local tail = from:match("%d(%D+)$")
  if tail and tail:find("%S") and to:match("%d(%D+)$") == tail then
    from = from:sub(1, #from - #tail)
  end
  return L("MEMORY_WAY_SPAN", from, to)
end

-- s39 f100. row[, owner] -> the tooltip of the line of sales on the way
-- (Arrivals.WayLine): how many, then a line per item, in the order its
-- first sale lands: the item, how many sales, and when their gold lands
-- (from the first to the last); and the auction house's hour, muted.
-- Built on hover from the line's notes; the items gathered in tables kept
-- for it, emptied after.
do
  local names, counts, firsts, lasts = {}, {}, {}, {}

  function MM.WayLineTip(row, owner)
    local line = row.mail
    local T = ns.Theme
    owner = owner or row
    T.TipRow(owner)
    T.TipTitle(ns.Plural("MEMORY_WAY_LINE", line.n or 0))
    local A = MM.Auctions
    local list, k = line.list or {}, 0
    for i = 1, #list do
      local e = list[i]
      local item = (A and A.Name(e)) or e.item or L["MEMORY_NEW_UNOPENED"]
      local lands = MM.SaleLands(e)
      -- A note of several parts (`f`) is that many sales, its last part's
      -- gold an hour after its newest notice (`ft`).
      local last = tonumber(e.ft)
      last = last and last + MM.SALE_LANDS or lands
      if last < lands then last = lands end
      if not counts[item] then
        k = k + 1
        names[k], counts[item], firsts[item], lasts[item] = item, 0, lands, last
      end
      counts[item] = counts[item] + (tonumber(e.f) or 1)
      if lands < firsts[item] then firsts[item] = lands end
      if last > lasts[item] then lasts[item] = last end
    end
    table.sort(names, function(a, b)
      if firsts[a] ~= firsts[b] then return firsts[a] < firsts[b] end
      return a < b
    end)
    -- s42 (his f122 N02 pick): one line per item, the item and its muted
    -- count on the left, its times on the right, lined up; the tooltip as
    -- wide as its widest line (Theme.TipWiden measures both halves).
    for i = 1, k do
      local item = names[i]
      local left = item .. T.TipTone("muted", " \194\183 " .. ns.Plural("MEMORY_WAY_PART", counts[item]))
      local span = MM.WaySpan(MM.ClockText(firsts[item]), MM.ClockText(lasts[item]))
      GameTooltip:AddDoubleLine(left, span, 1, 1, 1, 1, 1, 1)
      T.TipWiden(left, nil, span)
    end
    for i = k, 1, -1 do
      local item = names[i]
      names[i], counts[item], firsts[item], lasts[item] = nil, nil, nil, nil
    end
    T.TipNote(L["MEMORY_WAY_NOTE"])
    T.TipRowShow(owner)
    return true
  end
end

-- s43 AH Ended (f173 U06, f175 U07). row[, owner] -> the tooltip of an AH
-- Ended line (Arrivals.Ended), the same on each of them: how many ended,
-- one line an item (the item, its count muted), then why the outcome is not
-- told: on the box of the character being played, until a mailbox is
-- visited; on another's, until that character logs in (its name in its
-- class color, as MM.TakeHint names it); then to relist what came back. Text
-- only: no item's tooltip is asked for (compat MUST 8). Built on hover.
MM.ENDED_TIP_MAX = 16
function MM.EndedLineTip(row, owner)
  local line = row.mail
  local g = line and line.group
  if not g then return false end
  local T = ns.Theme
  owner = owner or row
  T.TipRow(owner)
  local total = tonumber(g.total) or 0
  T.TipTitle(ns.Plural("MEMORY_ENDED_LINE", total))
  for k = 1, math.min(g.n or 0, MM.ENDED_TIP_MAX) do
    local id = g.ids[k]
    local item = (id and id > 0 and ns.Helpers.SearchItemName(id)) or L["MEMORY_NEW_UNOPENED"]
    GameTooltip:AddLine(item .. T.TipTone("muted", " \194\183 " .. ns.Plural("MEMORY_ENDED_PART", g.cnt[k] or 1)),
      1, 1, 1)
  end
  local myRealm, myName = Me()
  local realm, name = row.boxRealm or myRealm, row.boxName
  if name and not (name == myName and realm == myRealm) then
    T.TipNote(L("MEMORY_ENDED_ON", MM.ClassName(realm, name, true, "tooltip")))
  else
    T.TipNote(L["MEMORY_ENDED_HERE"])
  end
  T.TipNote(L["MEMORY_ENDED_RELIST"])
  T.TipRowShow(owner)
  return true
end

-- row[, owner] -> the tooltip of a remembered mail's row, in the Mail tab
-- rows' format (CollectTab's RV.RowTip): the subject; From, where the row
-- shows less of the sender; Holds, what the snapshot says it held; the
-- price a won auction cost, where the row does not show it; Expires, the
-- day and the time; State; then where it can be collected. Read
-- from the record on hover; a bind makes no string for it. Whether there
-- was a mail to describe.
function MM.RowTip(row, owner)
  local mail = row.mail
  local R = Rules()
  if not (mail and R and R.TipItem) then return false end
  if mail.wayLine then return MM.WayLineTip(row, owner) end
  if mail.endedLine then return MM.EndedLineTip(row, owner) end
  -- s41 f113 P02: a row of the rest of a box (MM.Rest) says what the Mail
  -- tab's remembered row says (the rules' RemTip, RV.RemTip): "Not listed
  -- by the game yet", and where Postbox knows it from.
  if mail.rem then
    if not R.RemTip then return false end
    row.rem = mail
    return R.RemTip(row, owner)
  end
  local T = ns.Theme
  owner = owner or row
  T.TipRow(owner)
  local subject = mail.subject
  local named = (mail.sender ~= "" and mail.sender) or nil
  local title = (subject and subject ~= "") and subject or named or L["MEMORY_SENDER_UNKNOWN"]
  T.TipTitle(title)
  -- A mail the box had returned to it (MM.ReturnRecord), whether or not the
  -- row's time column shows it so.
  if mail.returned then
    T.TipLine(T.TipTone("muted", (R.ReturnedTip and R.ReturnedTip()) or L["STATUS_RETURNED"]))
  end

  -- From: the sender whole, as History says it (f109 A01). An auction's
  -- row says its outcome: its From only where the row shows less of the
  -- sender; on Forever always, to say which of its three houses (the Mail
  -- tab's RV.RowTip).
  local auction = R.IsAuction and R.IsAuction(mail.kind)
  if named and (not auction or not R.Shows("sender") or row.tipShort or row.Sender.__pbOverflowText
      or ns.IsForever) then
    T.TipFact(L["TIP_FROM"], R.TipSender(named, row.boxRealm))
  end

  -- Holds: the stacks the snapshot listed (the first item's own link and
  -- the slot count, on a record saved before it kept a list), unless the
  -- one stack is the one an auction's subject names; the gold unless the
  -- row shows exactly that; the C.O.D. price.
  local buf = tipHolds
  for i = #buf, 1, -1 do buf[i] = nil end
  local stacks = row.iconItems > 0 and row.iconItems or (tonumber(mail.items) or 0)
  local first
  if stacks == 1 and subject and R.IsAuction and R.IsAuction(mail.kind) then
    local _, name = MM.ItemFacts(row, 1)
    if not name and type(mail.link) == "string" then name = mail.link:match("|h%[(.-)%]|h") end
    first = name and name:gsub("%s*|A:.-|a", "")
  end
  if stacks > 0 and not (first and subject:find(first, 1, true)) then
    if row.iconItems > 0 then
      local list = row.itemList
      for k = 1, math.min(row.iconItems, R.TIP_ITEMS) do
        local _, name, quality, mark = MM.ItemFacts(row, k)
        R.TipItem(buf, name, quality, mark, list[2 * k])
      end
      R.TipMore(buf, row.iconItems - R.TIP_ITEMS)
    elseif type(mail.link) == "string" then
      local name = mail.link:match("|h%[(.-)%]|h")
      name = name and name:gsub("%s*|A:.-|a", "")
      local quality = C_Item and type(C_Item.GetItemQualityByID) == "function" and mail.id
        and C_Item.GetItemQualityByID(mail.id) or nil
      R.TipItem(buf, name, quality, R.QualityMark and R.QualityMark(mail.link) or nil, mail.count)
      R.TipMore(buf, stacks - 1)
    end
  end
  local money, cod = tonumber(mail.money) or 0, tonumber(mail.cod) or 0
  local moneyOnRow = row.ColMoney:IsShown()
  local goldShown
  if money > 0 and moneyOnRow and R.MoneyShown("earned") then
    goldShown = ns.Core.Formatting.FormatMoneyCompact(money, R.Down())
  end
  R.TipMoney(buf, money, cod, goldShown)
  if #buf > 0 then T.TipFact(L["TIP_HOLDS"], table.concat(buf)) end

  -- What Postbox took from it, from the box's character's History (f109
  -- A01, the Mail tab's RV.RowTip): only on a read mail that History has
  -- exactly one entry for; on one with nothing left in it, what it held.
  local took = R.TookEntry and mail.read and not mail.pending and mail.expires
    and R.TookEntry(row.boxRealm, row.boxName, named, subject, mail.expires) or nil
  local empty = money == 0 and cod == 0 and (tonumber(mail.items) or 0) == 0
  if took then R.TookFacts(took, empty) end

  -- What a won auction cost, exact, unless the row shows exactly that
  -- amount (its short form drops the smaller coins), as the gold above.
  local paid = tonumber(mail.paid) or 0
  if paid > 0 and money == 0 and cod == 0 then
    local text = ns.Helpers.FormatMoney(paid)
    if not (moneyOnRow and R.MoneyShown("spent") and ns.Core.Formatting.FormatMoneyCompact(paid, R.Down()) == text) then
      T.TipFact(L["LABEL_PURCHASE"], T.TipTone("negative", text))
    end
  end

  -- s39 f100: a sale whose gold is on its way: when it sold, and about when
  -- its gold comes (the auction house's hour, not something Postbox sees).
  local onWay = mail.pending and mail.onWay
  if onWay then
    local at = tonumber(mail.at) or 0
    T.TipFact(L["MEMORY_WAY_SOLD"], MM.ClockText(at))
    T.TipFact(L["MEMORY_WAY_ARRIVES"], L("MEMORY_WAY_ABOUT", MM.ClockText(MM.RowLands(mail))))
  end

  -- A sale noted before its mail, whose row says the gold the mail will
  -- hold (Arrivals.Row): what makes it up, in the reading view's words for
  -- a sale's mail (CollectTab's RV.InvoiceFigures), none of them when zero.
  if mail.pending and mail.net then
    local fmt = ns.Helpers.FormatMoney
    T.TipFact(L["LABEL_SALE"], fmt(mail.asked))
    if mail.deposit > 0 then T.TipFact(L["LABEL_DEPOSIT"], fmt(mail.deposit)) end
    if mail.cut > 0 then T.TipFact(L["LABEL_AH_COMMISSION"], fmt(mail.cut)) end
  end

  -- s39 f100: on its way with no amount known (a commodity: the notice
  -- never says how many sold): its price each where its posting said it,
  -- and that the amount shows once the mail lands. Never a total.
  if onWay and not mail.net and not mail.asked then
    if mail.each then
      T.TipFact(L["MEMORY_WAY_PRICE"], L("MEMORY_WAY_EACH", ns.Helpers.FormatMoney(mail.each)))
    end
    T.TipNote(L["MEMORY_WAY_QTY"])
  end
  -- s44 f196 U13: a sale whose price was noted without its deposit or its
  -- house (an auction Postbox did not see posted, its price from the
  -- owned list): no gold on the row until its mail lands; its price here,
  -- and that note.
  if mail.pending and mail.asked and not mail.net then
    T.TipFact(L["MEMORY_WAY_PRICE"], ns.Helpers.FormatMoney(mail.asked))
    T.TipNote(L["MEMORY_WAY_GOLD"])
  end
  -- When it was collected, as History says it.
  if took and empty then R.TookTime(took) end

  -- Expires: the day and the time it ends, on every mail the record dates
  -- (f117 T01, the Mail tab's RV.RowTip), in the warning tone where the
  -- row's time would warn; past its date, "expired". s39 f99: past its
  -- date, how long ago it expired, always (the row's cell says only that
  -- it did).
  local expiry = row.expiryTip
  if MM.IsGone(mail, time()) then
    T.TipFact(L["TIP_EXPIRED"], AgeText(mail.expires))
  elseif expiry and R.TipExpires then
    local left = (tonumber(mail.expires) or 0) - time()
    local warn = left <= 0
    if not warn and R.ExpiryState then
      local _, short = R.ExpiryState(left / 86400, cod > 0)
      warn = short
    end
    R.TipExpires(mail.expires, warn)
  end

  -- On expiry: what the server does with it, as the visit recorded it, on
  -- a mail that held gold or items; past its date, what it did. A record
  -- from before the visits asked says nothing (mail.back nil).
  if mail.back ~= nil and R.TipFate and (money > 0 or (tonumber(mail.items) or 0) > 0) then
    local past = (tonumber(mail.expires) or 0) <= time()
    R.TipFate(mail.back and "back" or "gone", named and R.DisplaySender(named) or nil, past)
  end

  TipState(R, row, true)
  -- "AH Mail": why the row names no outcome (CollectTab's RV.TipWhy).
  if R.TipWhy then R.TipWhy(mail.kind) end
  -- What the letter said, its first lines, where History kept it.
  if took then T.TipWords(took.b, R.WORDS_LINES) end
  T.TipHint(MM.TakeHint(row))
  T.TipRowShow(owner)
  return true
end

-- The fan over a remembered mail (CollectTab.lua, "The fan"), where the
-- player chose it: the tiles of what the snapshot says the mail held, the
-- gold first. Read-only: a record, often of another character's box, holds
-- nothing to take. A plain click does nothing; Shift-click links and
-- Ctrl-click tries on, as on any item (the fan's own TileClick); each
-- tile's tooltip says where it can be taken. A row whose mail held a list
-- carries this table as its `fanSource`: the fan asks it, never the inbox.
MM.FanSource = {}

-- link -> whether it is a caged pet's: not an item's link, so it is never
-- handed to the game's tooltip; the pet's name (MM.PetName) stands as the
-- title instead.
function MM.PetLink(link)
  return type(link) == "string" and link:find("battlepet:", 1, true) ~= nil
end

function MM.PetName(link)
  return link:match("|h%[(.-)%]|h") or RETRIEVING_ITEM_INFO or "?"
end

-- row -> whether a fan may stand over it: not while the arrange mode is
-- open, whose Preview mail these rows may be showing.
function MM.FanSource.Allowed(row)
  local A = ns.Arrange
  return row.mail ~= nil and not (A and A.host)
end

-- row -> the list it stands in: its rows are children of the scroll
-- frame's child, in this window and on the Mail tab alike.
function MM.FanSource.Scroll(row)
  local child = row:GetParent()
  return child and child:GetParent() or nil
end

-- row -> the mail's gold, its C.O.D. price and how many items it held.
function MM.FanSource.Totals(row)
  local mail = row.mail
  return tonumber(mail.money) or 0, tonumber(mail.cod) or 0, row.iconItems
end

-- row, k -> the k-th item's icon, count, crafting mark and quality (the
-- tile's border; nil while the item is not known yet).
function MM.FanSource.Item(row, k)
  local icon, _, quality, mark = MM.ItemFacts(row, k)
  return icon, row.itemList[2 * k], mark, quality
end

-- row, k -> a link for the k-th item, for a modified click.
function MM.FanSource.Link(row, k)
  local _, _, _, _, link = MM.ItemFacts(row, k)
  return link
end

-- row, k -> the tooltip being built for the k-th item's tile (nil: the
-- gold's), after the fan's TipBegin: the item's own, by the link the
-- snapshot kept or by its id, or the gold's sum; the stuck state where the
-- mail was refused; and where it can be taken, with the tile's gestures.
function MM.FanSource.TileTip(row, k)
  local T = ns.Theme
  local mail = row.mail
  if not k then
    T.TipTitle(L["LABEL_GOLD"] .. ns.Helpers.FormatMoney(tonumber(mail.money) or 0))
    T.TipHint(MM.TakeHint(row))
    return
  end
  local own = (k == 1) and row.itemLink or nil
  local id = row.itemList and row.itemList[2 * k - 1]
  if MM.PetLink(own) then
    T.TipTitle(MM.PetName(own))
  elseif own then
    GameTooltip:SetHyperlink(own)
  elseif id and type(GameTooltip.SetItemByID) == "function" then
    GameTooltip:SetItemByID(id)
  end
  local R = Rules()
  TipState(R, row)
  T.TipHint(MM.TakeHint(row, true, R and R.Dressable and R.Dressable(id) or false))
end

-- parent -> a row for the pool; the caller places it.
function MM.NewRow(parent)
  local T = ns.Theme
  local row = CreateFrame("Frame", nil, parent)
  row:SetHeight(ROW_HEIGHT)
  -- How many items the bound mail held, as the snapshot listed them (FillRow).
  row.iconItems = 0
  -- A compact row, whose fan's tiles are the compact rows' (the fan's
  -- Fan.TILE).
  row._compact = true

  -- Every column is placed on fill, where the mail rows' arrangement puts
  -- it (the Mail tab's RV.Place, through the row rules): the read mark, the
  -- icon, the sender, the subject and the three figure columns -- time
  -- left, money, slots -- whose widths depend on the whole list (see
  -- MeasureRows).
  row.Indicator = row:CreateTexture(nil, "ARTWORK")
  local dot = ((Rules() and Rules().DOT) or 8) - 1
  row.Indicator:SetSize(dot, dot)
  row.Indicator:SetTexture("Interface\\AddOns\\Postbox\\Media\\white8x8.tga")
  if type(row.CreateMaskTexture) == "function" then
    local mask = row:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask",
                    "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(row.Indicator)
    row.Indicator:AddMaskTexture(mask)
  end
  row.Indicator:Hide()
  -- Its soft shadow, as the Mail tab's rows have it (RV.Place shows it).
  if Rules() and Rules().ShadeDot then Rules().ShadeDot(row) end

  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetSize(ROW_ICON, ROW_ICON)
  row.Icon:SetPoint("LEFT", row, "LEFT", 6, 0)
  row.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  row.ColTime = T.CreateText(row, "secondary")
  row.ColMoney = T.CreateText(row, "secondary")
  row.ColSlots = T.CreateText(row, "secondary")
  row.ColTime:SetJustifyH("RIGHT")
  row.ColMoney:SetJustifyH("RIGHT")
  row.ColSlots:SetJustifyH("RIGHT")

  -- The same marker the mail list puts on a refused mail, from the same art
  -- and at its size, in the same place: centred on the read mark, which it
  -- stands in for (the rules' PaintDot; the placement shows it).
  local atlas = WarningAtlas()
  if atlas then
    row.Warning = row:CreateTexture(nil, "OVERLAY")
    row.Warning:SetAtlas(atlas, false)
    local size = (Rules() and Rules().WARNING) or 11
    row.Warning:SetSize(size, size)
  else
    row.Warning = T.CreateText(row, "value")
    row.Warning:SetText("!")
  end
  row.Warning:SetPoint("CENTER", row.Indicator, "CENTER", 0, 0)
  T.SetColor(row.Warning, "warning")
  row.Warning:Hide()

  row.Sender = T.CreateText(row, "label")
  row.Sender:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
  row.Sender:SetJustifyH("LEFT")
  row.Sender:SetWordWrap(false)

  row.Subject = T.CreateText(row, "value")
  row.Subject:SetPoint("LEFT", row.Sender, "RIGHT", 6, 0)
  row.Subject:SetJustifyH("LEFT")
  row.Subject:SetWordWrap(false)
  -- The two anchors above are the fallback for a client without the row
  -- rules; with them, FillRow places everything.

  -- The row says what the mail was in the Mail tab rows' format (MM.RowTip),
  -- as a hover target that takes motion and never clicks: this window is
  -- dragged from anywhere on it, and on the Mail tab the list under it takes
  -- the clicks. Lit under the pointer, as a Mail tab row is.
  HoverOnly(row)
  row:SetScript("OnEnter", function(self)
    -- The pointer is on the window: its foot's age, as of now.
    MM.FootAgain()
    if not self.mail then return end
    ns.Theme.StyleMailRow(self, self._rowIndex, true)
    MM.RowTip(self)
  end)
  row:SetScript("OnLeave", function(self)
    if self._rowIndex then ns.Theme.StyleMailRow(self, self._rowIndex, false) end
    GameTooltip:Hide()
  end)

  -- The icon says what the mail held. A mail that held several items lists
  -- them, as the Mail tab's icon does (MM.ItemsTooltip); one item shows its
  -- own tooltip, where the snapshot kept its link or id; anything else the
  -- row's own tooltip. Each ends where it can be collected.
  local hit = CreateFrame("Frame", nil, row)
  hit:SetPoint("TOPLEFT", row.Icon, "TOPLEFT", -2, 2)
  hit:SetPoint("BOTTOMRIGHT", row.Icon, "BOTTOMRIGHT", 2, -2)
  HoverOnly(hit)
  hit:SetScript("OnEnter", function(self)
    -- A child that takes the mouse ends the row's own hover: its light is
    -- put back, as on a Mail tab row.
    if row.mail then ns.Theme.StyleMailRow(row, row._rowIndex, true) end
    -- Where the player chose the fan and it may open here, it opens after a
    -- rest instead, and nothing shows before it (the fan's own rules).
    if row.iconItems > 1 then
      local R = Rules()
      if R and R.FanHover and R.FanHover(row) then return end
      if MM.ItemsTooltip(self, row) then return end
    end
    local T = ns.Theme
    local item = row.itemLink or (row.itemID and type(GameTooltip.SetItemByID) == "function")
    if not item then
      MM.RowTip(row, self)
      return
    end
    T.TipBegin(self)
    if MM.PetLink(row.itemLink) then
      T.TipTitle(MM.PetName(row.itemLink))
    elseif row.itemLink then
      GameTooltip:SetHyperlink(row.itemLink)
    else
      GameTooltip:SetItemByID(row.itemID)
    end
    -- A mail the server refused, as it was remembered: its mark in the row
    -- is the read mark's, and the arrangement may hide that.
    TipState(Rules(), row)
    T.TipHint(MM.TakeHint(row))
    GameTooltip:Show()
  end)
  hit:SetScript("OnLeave", function()
    if row.mail and row._rowIndex then ns.Theme.StyleMailRow(row, row._rowIndex, false) end
    GameTooltip:Hide()
    -- A rest ends; an open fan's grace begins.
    local R = Rules()
    if R and R.FanLeave then R.FanLeave(row) end
  end)
  row.IconHit = hit

  -- A character's name heading its matches in a search of every box: a
  -- click opens that box.
  row.HeaderHit = CreateFrame("Button", nil, row)
  row.HeaderHit:SetAllPoints()
  row.HeaderHit:RegisterForClicks("LeftButtonUp")
  row.HeaderHit:SetScript("OnClick", function(self)
    local owner = self:GetParent()
    -- No other box opens under a list whose columns are being arranged.
    local arrange = ns.Arrange
    if arrange and arrange.host then return end
    if owner.onHeader then owner.onHeader(owner.headerRealm, owner.headerName) end
  end)
  row.HeaderHit:SetScript("OnEnter", function(self)
    local owner = self:GetParent()
    local T = ns.Theme
    T.StyleMailRow(owner, owner._rowIndex, true)
    -- Whose matches these are, and what the heading does: nothing on it
    -- looks like a button.
    T.TipBegin(self)
    T.TipTitle(MM.ClassName(owner.headerRealm, owner.headerName, nil, "tooltip"))
    T.TipHint(L["MEMORY_HEADER_TIP"])
    GameTooltip:Show()
  end)
  row.HeaderHit:SetScript("OnLeave", function(self)
    local owner = self:GetParent()
    ns.Theme.StyleMailRow(owner, owner._rowIndex, false)
    GameTooltip:Hide()
  end)
  row.HeaderHit:Hide()
  -- Its tooltips follow what the row shows after each pass, in this window
  -- and on the Mail tab (Theme.TipFollow).
  row.__pbTipRow, hit.__pbTipRow, row.HeaderHit.__pbTipRow = row, row, row

  return row
end

-- mail, now, fs -> the row's three figures as coloured text (or nil each),
-- what the switches keep off the row for its tooltip, and the time-left
-- line. `fs`: the string the time is drawn in, which sizes its expiry mark.
local function Figures(mail, now, fs)
  local R = Rules()
  local T = ns.Theme
  local hasCOD = (mail.cod or 0) > 0
  local money, moneyKind
  -- With coins where the Mail tab's rows have them (they share an
  -- arrangement), made for `fs`, the rows' figures' font.
  if R then
    money, moneyKind = R.MoneyText(hasCOD, mail.money or 0, mail.cod or 0, mail.paid, true, nil,
      R.RowCoins and R.RowCoins(nil, fs) or nil, T.ROW)
  end
  -- The slot count in the quiet tone, and as the player chose it written, as
  -- the Mail tab has it: in the words when it goes to the tooltip (below).
  local slots
  if (mail.items or 0) > 0 then
    local onRow = not R or R.Shows("slots")
    local text = (R and R.SlotsText) and R.SlotsText(mail.items, onRow) or ns.Plural("COUNT_SLOTS", mail.items)
    slots = T.Colorize("textSecondary", text, T.ROW)
  end

  -- Mail sent the box since its last visit (MM.SentRowsInto): nothing
  -- recorded says when it goes, so no time is shown for it. One the box
  -- had returned to it says Returned where the time would stand, after the
  -- expiry marks' arrow back, in the row's quiet ink (the rules'
  -- ReturnedText, as History > Sent writes it).
  if mail.sent then
    if R and money and not R.MoneyShown(moneyKind) then money = nil end
    if R and slots and not R.Shows("slots") then slots = nil end
    local mark = nil
    if mail.returned and not (R and not R.Shows("time")) then
      mark = (R and R.ReturnedText) and R.ReturnedText(fs, ns.Theme.ROW) or T.Colorize("textSecondary", L["STATUS_RETURNED"], ns.Theme.ROW)
    end
    return money, slots, mark, nil, nil, false, moneyKind == "cod" and money ~= nil
  end

  -- Time left by the mail list's own rule (ExpiryState): the player's
  -- threshold, amber when genuinely short -- and "expired" always shows.
  local expiryText, expired = ExpiryText(mail.expires, now)
  local left = (tonumber(mail.expires) or 0) - now
  -- Short, or past its date, a mail that held gold or items carries the
  -- expiry mark the visit recorded (the Mail tab's RV.FateText): where it
  -- goes, or where it went. None on a record from before the visits asked.
  local fate
  if mail.back ~= nil and R and R.FateText and ((mail.money or 0) > 0 or (mail.items or 0) > 0) then
    fate = mail.back and "back" or "gone"
  end
  local expiry
  if expired then
    -- s39 f99: Expired, in the row's quiet ink with the mark of what the
    -- game did with it (the rules' GoneText): gone, not a warning.
    expiry = (R and R.GoneText) and R.GoneText(expiryText, fate, fs, T.ROW)
      or T.Colorize("textSecondary", expiryText, T.ROW)
  elseif R then
    local show, warn = R.ExpiryState(left / 86400, hasCOD)
    if show then
      expiry = (warn and fate) and R.FateText(expiryText, fate, fs, T.ROW)
        or T.Colorize(warn and "warning" or "textSecondary", expiryText, T.ROW)
    end
  end

  -- A figure switched off leaves the row; the row's tooltip says it in full
  -- (MM.RowTip), from the record, on hover.
  if R and money and not R.MoneyShown(moneyKind) then money = nil end
  if R and slots and not R.Shows("slots") then slots = nil end
  if R and not R.Shows("time") then expiry = nil end
  return money, slots, expiry, nil, expiryText, expired, moneyKind == "cod" and money ~= nil
end

-- The last figure the arrangement shows, left to right, or nil. `texts`:
-- the last one shown that those texts leave empty.
local function LastShownFigure(R, texts)
  local layout = R and R.Layout and R.Layout()
  if not layout then return "slots" end
  for i = #layout, 1, -1 do
    local id = layout[i].id
    if R.IsFigure(id) and layout[i].shown and not (texts and texts[id]) then return id end
  end
  return nil
end

-- One row's figure texts, keyed by column, and the time left in words.
-- A row known to have arrived but never opened says "New" where the row's
-- last figure would stand, and nothing else.
--
-- One table, filled again for every row: both callers read it before they
-- ask for the next row, and neither keeps it. The figure ids are the three
-- columns (the rules' IsFigure), so the fields cleared here are all it holds.
local rowTexts = {}
local function RowTexts(mail, now, fs)
  local R = Rules()
  local texts = rowTexts
  texts.time, texts.money, texts.slots, texts.facts = nil, nil, nil, nil
  texts.expiryText, texts.expired, texts.cod = nil, nil, nil
  if mail.header or mail.note then return texts end
  if mail.pending then
    local T = ns.Theme
    -- s43: an AH Ended line (Arrivals.Ended): its count where the slots
    -- stand, "× 4" (none for one), and nothing else: no mail to time yet.
    if mail.endedLine then
      if (tonumber(mail.n) or 0) > 1 and R and R.Shows("slots") then texts.slots = MM.TimesText(mail.n) end
      -- s43 f182 U10 ("A dash"): where a time left would stand, a dash in
      -- the rows' quiet ink (MEMORY_ENDED_CELL, the same in every language):
      -- nothing to time yet, and it claims neither sold nor expired. Made
      -- once an ink and kept with the counts (MM.Rest.times); left out with
      -- the time column off (it is no fact to move to another figure).
      if R and R.Shows("time") then
        local times = MM.Rest.times
        local hex = T.InkHex("textSecondary", T.ROW)
        if times.hex ~= hex then
          for key in pairs(times) do times[key] = nil end
          times.n, times.hex = 0, hex
        end
        local dash = times.dash
        if not dash then
          dash = T.Colorize("textSecondary", L["MEMORY_ENDED_CELL"], T.ROW)
          times.dash = dash
        end
        texts.time = dash
      end
      return texts
    end
    -- An auction noted as it happened (3b, Arrivals.Row) says what its mail
    -- will: what a won one cost, or the gold a sold one's mail will hold
    -- (where its posting said the deposit and the house; else none until
    -- its mail lands, s44 f196 U13: its price is the tooltip's), in the
    -- gold's column, and the slots it takes, each where the switches leave
    -- it on the row.
    if mail.auction and R then
      local money, moneyKind = R.MoneyText(false, tonumber(mail.net) or 0, 0, tonumber(mail.paid), true, nil,
        R.RowCoins and R.RowCoins(nil, fs) or nil, T.ROW)
      if money and R.MoneyShown(moneyKind) then texts.money = money end
      if (mail.items or 0) > 0 and R.Shows("slots") then
        local text = R.SlotsText and R.SlotsText(mail.items, true) or ns.Plural("COUNT_SLOTS", mail.items)
        texts.slots = T.Colorize("textSecondary", text, T.ROW)
      end
    end
    -- "New" where a mail's time left stands: it has none to show yet. With
    -- that column off, in the last figure shown that the row leaves empty;
    -- with none, the unread mark says it alone.
    local at
    if R and R.Shows("time") then
      at = "time"
    else
      at = LastShownFigure(R, texts)
    end
    if at then
      if mail.onWay then
        -- s39 f100: the time of day its gold comes (MM.ClockText), the
        -- first to come for the line of sales on the way.
        texts[at] = T.Colorize("textSecondary", MM.ClockText(MM.RowLands(mail)), T.ROW)
      else
        texts[at] = T.Colorize("positive", L["MEMORY_NEW_ROW"], T.ROW)
      end
    end
    return texts
  end
  texts.money, texts.slots, texts.time, texts.facts, texts.expiryText, texts.expired, texts.cod = Figures(mail, now, fs)
  -- s41 f113 P02: a tally's row in the rest of a box (MM.Rest) names no
  -- mail: no time left, and its count where the slots stand, "× 265", as
  -- the Mail tab's (RV.REM.Times), made once a count and kept, bounded.
  if mail.tally then
    texts.time, texts.expiryText = nil, nil
    if R and R.Shows("slots") then
      texts.slots = MM.TimesText(tonumber(mail.times) or 0)
    else
      texts.slots = nil
    end
  end
  return texts
end

-- s41 f113 P02 / s43. n -> "× n" in the rows' quiet ink, made once a count
-- and kept, bounded (MM.Rest.times): a tally's row in the rest of a box,
-- and an AH Ended line's count (Arrivals.Ended).
function MM.TimesText(n)
  local T, times = ns.Theme, MM.Rest.times
  local hex = T.InkHex("textSecondary", T.ROW)
  local text = times.hex == hex and times[n] or nil
  if not text then
    if times.n >= 64 or times.hex ~= hex then
      for key in pairs(times) do times[key] = nil end
      times.n, times.hex = 0, hex
    end
    text = T.Colorize("textSecondary", L("ROWS_REM_TIMES", n), T.ROW)
    times[n] = text
    times.n = times.n + 1
  end
  return text
end

-- The list's column widths, measured over every row in it: the mail list's
-- "widest entry anywhere" rule, so nothing twitches as the list scrolls.
-- `owner` is a frame to measure with; `sample` a built row, for its fonts.
do
  -- The figure columns, in the order they are measured.
  local FIGURES = { "time", "money", "slots" }

  -- Each distinct text measured once per pass: a list of every box's
  -- matches repeats "AH Sold", "2 slots" and "29 d" hundreds of times, and
  -- each measure is a SetText and a width read. The widths are kept on the
  -- owner, one table per font string, and emptied as each pass begins (a
  -- font or a scale can change between passes); the tables stay, so a
  -- pass over texts already seen makes nothing.
  local function Width(widths, owner, R, fs, text)
    local byFont = widths[fs]
    if not byFont then
      byFont = {}
      widths[fs] = byFont
    end
    local width = byFont[text]
    if not width then
      width = R.Measure(owner, fs, text)
      byFont[text] = width
    end
    return width
  end

  function MM.MeasureRows(owner, rows, now, sample)
    local R = Rules()
    local cols = owner._memCols or {}
    owner._memCols = cols
    cols.money, cols.slots, cols.time, cols.timeMark = 0, 0, 0, 0
    if not R then
      cols.sender = 92
      return cols
    end
    local cap = R.SenderColumn(owner, sample.Sender)
    cols.sender = 0
    -- The list's packed rows measure their own figures as its columns are
    -- measured here (the rules' MeasureIn), and read what this pass measured
    -- from the owner's memo: a window of its own keeps one too, emptied when
    -- its drawing scale moves (the rules' MeasureScale); the Mail tab's
    -- view of a box measures with the tab's own.
    local spec = MM.PlaceSpec(sample:GetParent())
    if spec and R.MeasureIn then R.MeasureIn(spec, owner, sample.ColTime, sample.ColMoney, sample.ColSlots, nil) end
    if owner._measurePass == nil then owner._measurePass = 0 end
    if R.MeasureScale then R.MeasureScale(owner) end
    local fsFor = owner._memFsFor
    if not fsFor then
      fsFor = {}
      owner._memFsFor = fsFor
    end
    fsFor.time, fsFor.money, fsFor.slots = sample.ColTime, sample.ColMoney, sample.ColSlots
    local widths = owner._memWidths
    if not widths then
      widths = {}
      owner._memWidths = widths
    end
    for _, byFont in pairs(widths) do
      for text in pairs(byFont) do byFont[text] = nil end
    end
    -- The sender column is measured only while the arrangement shows it.
    if not R.Shows("sender") then cap = 0 end
    -- (s32 widths) Up to the labels' ceiling as always; past it only while
    -- the window is wider than its smallest, a name too long for the column
    -- then taking half of the width added, by the Mail tab's own rule (its
    -- rules' SenderBegin / NoteSender / SenderCol): this window measured
    -- from its own 400, another character's box from the Mail tab's 520.
    cols.owner = owner
    if R.SenderBegin then
      R.SenderBegin(owner, cols, cap, owner == MM._frame and MM.SenderPast(owner, true) or nil)
    end
    local to = owner._senderTo or 0
    for i = 1, #rows do
      local mail = rows[i]
      if not (mail.header or mail.note) and (cols.sender < cap or (cols.senderWide or 0) < to) then
        local label = MM.OutcomeWords(mail, R, ns.Theme.ROW) or R.DisplaySender(mail.sender) or ""
        local width = Width(widths, owner, R, sample.Sender, label) + 2
        if R.NoteSender then
          R.NoteSender(cols, width, cap)
        else
          cols.sender = math.min(math.max(cols.sender, width), cap)
        end
      end
      local texts = RowTexts(mail, now, sample.ColTime)
      for k = 1, #FIGURES do
        local id = FIGURES[k]
        local text = texts[id]
        if text then cols[id] = math.max(cols[id], Width(widths, owner, R, fsFor[id], text)) end
        if id == "time" and text and R.FateMarkW then cols.timeMark = math.max(cols.timeMark, R.FateMarkW(text)) end
      end
    end
    -- Slot counts written as the number alone can measure narrower than any
    -- column is drawn: the column stands at the narrowest, as the Mail tab's.
    if cols.slots > 0 then cols.slots = math.max(cols.slots, R.FIGURE_MIN or 12) end
    -- On World of Warcraft: Forever, which first names this list shares,
    -- or which surnames, where the rows write the one or the other (the
    -- rules' Firsts); MM.FillRow reads it from here. Never on retail.
    local FN = R.Firsts
    local half = FN and FN.On("rows")
    cols.firsts = nil
    if half then
      local owners = owner._memFirsts or {}
      owner._memFirsts = owners
      FN.Begin(owners, half)
      for i = 1, #rows do
        local mail = rows[i]
        if not (mail.header or mail.note) then FN.Note(owners, R.DisplaySender(mail.sender)) end
      end
      cols.firsts = owners
    end
    return cols
  end
end

-- (s32 widths) Mail Memory's own window -> how much wider than its smallest
-- (WINDOW_WIDTH) it stands, kept on it for the rows' binds. A window first
-- made wider after a list measured at its smallest asks for one refresh on
-- the next frame, so the names past the labels are measured (MeasureRows,
-- which reads it `walking`, asking nothing).
function MM.SenderPast(frame, walking)
  local past = math.floor((frame:GetWidth() or WINDOW_WIDTH) - WINDOW_WIDTH + 0.5)
  if past < 0 then past = 0 end
  local was = frame._senderPast or 0
  frame._senderPast = past
  if not walking and past > 0 and was <= 0 and frame._senderFull == false and not frame._senderAsk
      and C_Timer and C_Timer.After then
    frame._senderAsk = true
    C_Timer.After(0, MM.SenderRefresh)
  end
  return past
end

function MM.SenderRefresh()
  local frame = MM._frame
  if frame then frame._senderAsk = false end
  MM.Refresh()
end

-- list -> the placement table (the rules' NewSpec) for one list of these
-- rows: this window's, or the Mail tab's view of another character's box.
-- Made on the list's first row and kept on the list's own frame, so each
-- list's lanes (RV.Place) are its own. Nil without the row rules.
function MM.PlaceSpec(list)
  local spec = list and list.__pbPlaceSpec
  if spec then return spec end
  local R = Rules()
  spec = list and R and R.NewSpec and R.NewSpec() or nil
  if spec then list.__pbPlaceSpec = spec end
  return spec
end

-- row -> its heading's band and the hairline above it, made the first time
-- the row is a heading (a character's, or the line over a box's expired
-- mail), neutral; every other bind hides them.
function MM.HeadParts(row)
  if row.HeaderWash then return end
  row.HeaderWash = row:CreateTexture(nil, "BACKGROUND", nil, 2)
  row.HeaderWash:SetAllPoints()
  ns.Theme.FillChrome(row.HeaderWash, 0.07)
  row.HeaderRule = row:CreateTexture(nil, "ARTWORK")
  row.HeaderRule:SetHeight(1)
  row.HeaderRule:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.HeaderRule:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
  ns.Theme.FillChrome(row.HeaderRule, 0.16)
end

-- s42 f125 N08. mail, R (the row rules), ground -> what an auction's row says
-- where its sender would be, or nil for any other mail: a sale whose gold
-- has not landed (a row of its own, or the line for two or more) "On its
-- way" in the hourglass's quiet ink; any other its outcome in its own tone
-- (the rules' OutcomeSender: "AH Sold" once the gold is in). MM.FillRow and
-- MM.MeasureRows both ask here, so the column is measured for the words the
-- row draws. A search still reads the kind's words (Matches): "sold" finds
-- a sale on its way.
function MM.OutcomeWords(mail, R, ground)
  if mail.onWay then return ns.Theme.Colorize("textSecondary", L["MEMORY_ON_WAY"], ground) end
  return R and R.OutcomeSender(mail.kind, ground) or nil
end

-- s39 f100. row, quiet, way -> the read mark of a mail with nothing to read
-- yet or any more: `quiet` (a sale on its way, a mail past its date) draws
-- no dot and no shadow, its column kept, as a stuck mail's is; `way` (a
-- sale on its way) an hourglass in the dot's place, in the row's quiet
-- ink, where the arrangement shows the dot. The hourglass is made the first
-- time a row shows one (Theme.Glyph), hidden by every other bind (FillRow).
function MM.QuietMark(row, quiet, way)
  local dot = row.Indicator
  if not quiet then return end
  if dot.__pbShade then dot.__pbShade:Hide() end
  if not (way and dot:IsShown()) then return end
  local T = ns.Theme
  local mark = row.WayMark
  if not mark then
    mark = T.Glyph and T.Glyph(row, "hourglass", nil, "ARTWORK") or nil
    if not mark then return end
    mark:SetPoint("CENTER", dot, "CENTER", 0, 0)
    row.WayMark = mark
  end
  T.SetColor(mark, "textSecondary", T.ROW)
  mark:Show()
end

-- row, mail, now, cols, position [, onHeader [, realm [, name]]] -> the row
-- bound to the mail. `onHeader(realm, name)` answers a click on a
-- character's heading; `realm` is the realm of the box the mail is in (nil:
-- the one being played), which a sender without a realm of its own is on,
-- and `name` whose box it is, which the icon's hover says its items can be
-- taken at (nil: the one being played).
function MM.FillRow(row, mail, now, cols, position, onHeader, realm, name)
  local R = Rules()
  local T = ns.Theme
  -- s41 f113 P02: a row last a gray row of the rest (MM.Rest) is put back
  -- as it was before it binds anything else (the rules' Unquiet), and one
  -- last the line over them has its words to the left again.
  if row._quiet and not mail.rem and R and R.Unquiet then R.Unquiet(row) end
  if row._restLine and not mail.restLine then
    row._restLine = nil
    row.Sender:SetJustifyH("LEFT")
  end
  T.StyleMailRow(row, position, false)
  -- The ground the look lays under its mail rows, where it has one; a
  -- character's heading and a line of words are not mail and stand on none.
  if T.RowGround then T.RowGround(row, (not (mail.header or mail.note)) and position or nil) end
  -- A line of words is not a row of the list: no band of its own.
  if row._bg then row._bg:SetShown(not mail.note) end
  row.onHeader = onHeader
  -- A sale's hourglass is shown again by the bind that wants it (MM.QuietMark).
  if row.WayMark then row.WayMark:Hide() end
  if row.Divider then row.Divider:SetShown(mail.rule == true) end
  if mail.rule then
    -- The plain divider under the mail sent a box since its last visit
    -- (MM.SentNotes), where the window's foot says when the box was seen:
    -- a line in the list's edge ink across the row (BindRows makes the row
    -- RULE_H tall), no words, nothing under the pointer.
    row.itemLink, row.itemID = nil, nil
    row.expiryTip, row.stuck = nil, nil
    row.mail, row.itemList, row.iconItems, row.fanSource = nil, nil, 0, nil
    row.headerRealm, row.headerName = nil, nil
    if row.HeaderWash then
      row.HeaderWash:Hide()
      row.HeaderRule:Hide()
    end
    row.HeaderHit:Hide()
    MM.Icons.Release(row.Icon)
    row.Icon:Hide()
    if row.IconHit then row.IconHit:Hide() end
    row.Indicator:Hide()
    if row.Indicator.__pbShade then row.Indicator.__pbShade:Hide() end
    row.Warning:Hide()
    row.ColTime:Hide()
    row.ColMoney:Hide()
    row.ColSlots:Hide()
    if R and R.Wash then R.Wash(row, nil) end
    if R and R.PaintSender then R.PaintSender(row.Sender, nil) end
    T.FitText(row.Sender, 1, "", nil)
    T.FitText(row.Subject, 1, "", nil)
    if R and R.PaintQuality then R.PaintQuality(row, nil) end
    if R and R.PaintNameMark then R.PaintNameMark(row, nil) end
    if R and R.PaintCount then R.PaintCount(row, nil, nil) end
    local line = row.Divider
    if not line then
      -- Made the first time this row is the divider; the palette's repaint
      -- paints it again (Theme.FillColor keeps its token). In the middle
      -- of the room between the mail row over it and the one under it: the
      -- band and the gap under the mail row above (ROW_GAP), 5 units each
      -- side of the line.
      line = row:CreateTexture(nil, "ARTWORK")
      line:SetHeight(1)
      line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, ROW_GAP / 2 - math.floor((RULE_H - 1) / 2))
      line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, ROW_GAP / 2 - math.floor((RULE_H - 1) / 2))
      T.FillColor(line, "surfaceBorder")
      row.Divider = line
    end
    line:Show()
    -- A look that draws the divider's line itself lays its own (the
    -- Blizzard style's, on a parchment); nil in every other look.
    if T.RuleGround then T.RuleGround(row) end
    row:SetAlpha(1)
    row:Show()
    return
  end
  if mail.note then
    -- Words of the list's own (MM.SentNotes): the heading over the mail
    -- sent a box since its last visit, and the box's own line under it.
    -- No icon, no mark, no figure, nothing under the pointer.
    row.itemLink, row.itemID = nil, nil
    row.expiryTip, row.stuck = nil, nil
    row.mail, row.itemList, row.iconItems, row.fanSource = nil, nil, 0, nil
    row.headerRealm, row.headerName = nil, nil
    if row.HeaderWash then
      row.HeaderWash:Hide()
      row.HeaderRule:Hide()
    end
    -- s39 f99: the line over a box's expired mail stands under a hairline,
    -- a heading's (MM.GoneTail), apart from the mail above it; first in
    -- the list, it has none to stand apart from.
    if mail.gone and (tonumber(position) or 1) > 1 then
      MM.HeadParts(row)
      row.HeaderRule:Show()
    end
    row.HeaderHit:Hide()
    MM.Icons.Release(row.Icon)
    row.Icon:Hide()
    if row.IconHit then row.IconHit:Hide() end
    row.Indicator:Hide()
    if row.Indicator.__pbShade then row.Indicator.__pbShade:Hide() end
    row.Warning:Hide()
    row.ColTime:Hide()
    row.ColMoney:Hide()
    row.ColSlots:Hide()
    local width = row:GetParent():GetWidth() or 0
    if width < 100 then width = WINDOW_WIDTH - 44 end
    if R and R.Anchor then
      R.Anchor(row, row.Sender, 1, 6, 0)
      R.Wash(row, nil)
    end
    if R and R.PaintSender then R.PaintSender(row.Sender, nil) end
    -- s41 f113 P02: the line over the rest of a box is the Mail tab's
    -- (RV.PlaceLine): centred across the row, its count bright and its
    -- reason in the quiet ink (MM.Rest.Line); in the look's one ink where
    -- the look lays it a ground of its own.
    T.SetColor(row.Sender, mail.restLine and "textPrimary" or "textSecondary")
    -- A look that draws such a line as a plate of its own lays it and inks
    -- the words on it (the Blizzard style's, between its papers).
    if T.NoteGround then T.NoteGround(row) end
    row.Sender:Show()
    row.Subject:Show()
    if mail.restLine then
      if not row._restLine then
        row._restLine = true
        row.Sender:SetJustifyH("CENTER")
      end
      T.FitText(row.Sender, width - 12, row.__pbNoteOn and mail.plain or mail.label, nil)
    else
      T.FitText(row.Sender, width - 12, mail.label, nil)
    end
    T.FitText(row.Subject, 1, "", nil)
    if R and R.PaintQuality then R.PaintQuality(row, nil) end
    if R and R.PaintNameMark then R.PaintNameMark(row, nil) end
    if R and R.PaintCount then R.PaintCount(row, nil, nil) end
    row:SetAlpha(1)
    row:Show()
    return
  end
  if mail.header then
    -- A search across characters: the name the matches below belong to.
    row.itemLink, row.itemID = nil, nil
    row.expiryTip, row.stuck = nil, nil
    row.mail, row.itemList, row.iconItems, row.fanSource = nil, nil, 0, nil
    row.headerRealm, row.headerName = mail.realm, mail.name
    -- The character's class icon, in the chosen style (MM.Icons); with None,
    -- none, and its column kept empty, as a mail without an icon keeps it,
    -- so the heading's name starts on the line the names under it start on.
    local crest = MM.PaintClassIcon(row.Icon, mail.realm, mail.name, ROW_ICON)
    -- A heading, not a mail: a quiet band of its own and a hairline above it,
    -- neutral (the name's class colour is the only colour it needs).
    MM.HeadParts(row)
    row.HeaderWash:Show()
    row.HeaderRule:Show()
    row.Icon:SetShown(crest)
    row.Indicator:Hide()
    if row.Indicator.__pbShade then row.Indicator.__pbShade:Hide() end
    row.Warning:Hide()
    row.ColTime:Hide()
    row.ColMoney:Hide()
    row.ColSlots:Hide()
    local width = row:GetParent():GetWidth() or 0
    if width < 100 then width = WINDOW_WIDTH - 44 end
    -- A heading is a crest and a name, whatever the arrangement: it is not
    -- a mail. Through the rules' own anchor, so a row reused for a mail
    -- afterwards is placed from where it really stands.
    if R and R.Anchor then
      R.Anchor(row, row.Icon, 1, 6, 0)
      R.Anchor(row, row.Sender, 1, 6 + ROW_ICON + 6, 0)
      R.Wash(row, nil)
    end
    row.Sender:Show()
    row.Subject:Show()
    -- The heading's name carries its own class colour: the string's own is
    -- the role's, whatever mail the row showed before.
    if R and R.PaintSender then R.PaintSender(row.Sender, nil) end
    T.FitText(row.Sender, width - 40, mail.label, nil)
    T.FitText(row.Subject, 1, "", nil)
    row.HeaderHit:SetShown(onHeader ~= nil)
    local R0 = Rules()
    if R0 and R0.PaintQuality then R0.PaintQuality(row, nil) end
    if R0 and R0.PaintNameMark then R0.PaintNameMark(row, nil) end
    if R0 and R0.PaintCount then R0.PaintCount(row, nil, nil) end
    row:SetAlpha(1)
    row:Show()
    return
  end
  row.HeaderHit:Hide()
  if row.HeaderWash then
    row.HeaderWash:Hide()
    row.HeaderRule:Hide()
  end
  row.itemLink = mail.link
  -- What the mail held, for the icon's hover: the snapshot's list of its
  -- items (ids and counts), nil for a record saved before it kept one; and
  -- whose box it is. Fields, not closures: a bind makes nothing.
  local list = mail.it
  if type(list) ~= "table" or #list < 2 then list = nil end
  row.mail, row.itemList = mail, list
  row.iconItems = list and math.floor(#list / 2) or 0
  -- The fan's tiles come from the list, never the inbox (MM.FanSource).
  row.fanSource = list and MM.FanSource or nil
  row.itemID = mail.id or (list and list[1]) or nil
  row.boxRealm, row.boxName = realm, name

  -- No icon of its own (a letter the snapshot kept none for): the column
  -- keeps its place, empty, so the names still start on one line.
  MM.Icons.Release(row.Icon)
  row.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local iconArt = MM.MailIcon(mail)
  row.Icon:SetTexture(iconArt)

  -- The read mark, as the Mail tab has it: mail known to have arrived and
  -- not yet opened is unread by definition. On a mail remembered as stuck,
  -- the warning triangle stands in its place (the rules' PaintDot; the
  -- placement shows it).
  local stuck = mail.stuck and true or false
  row.stuck = stuck
  local read = mail.read and not mail.pending
  -- s39: a sale on its way has nothing to read yet, a mail past its date
  -- nothing any more: no dot (MM.QuietMark), its column kept.
  local way = mail.onWay and true or false
  -- (s43: an AH Ended line too: nothing to read yet, Arrivals.Ended.)
  local quiet = way or mail.endedLine or MM.IsGone(mail, now)
  if quiet and not stuck then
    row.Indicator:SetVertexColor(1, 1, 1, 0)
  elseif R and R.PaintDot then
    R.PaintDot(row.Indicator, read, stuck, T.ROW)
  else
    T.SetColor(row.Indicator, read and "read" or "unread")
  end

  -- Read at once: RowTexts fills the same table for the next row.
  local texts = RowTexts(mail, now, row.ColTime)
  local timeText, moneyText, slotsText = texts.time, texts.money, texts.slots
  local codShown, expired = texts.cod, texts.expired
  -- The time left in words, for the row's tooltip (MM.RowTip).
  row.expiryTip = texts.expiryText

  local list = row:GetParent()
  local width = list:GetWidth() or 0
  if width < 100 then width = WINDOW_WIDTH - 44 end
  -- The trailing inset. No mark keeps room at the row's end: the stuck mark
  -- stands in the read mark's place.
  local trail = 6

  local named = (mail.sender ~= "" and mail.sender) or nil
  local outcome = MM.OutcomeWords(mail, R, T.ROW)
  local senderText = (R and (outcome or R.DisplaySender(named)))
    or named or L["MEMORY_SENDER_UNKNOWN"]
  -- On Forever, the first name alone, or the last, where no other sender
  -- listed shares it (the rules' Firsts, noted as the list was measured).
  local wholeName = senderText
  if cols and cols.firsts and named and not outcome then senderText = R.Firsts.Pick(cols.firsts, senderText) end
  -- Whether the row shows less of the name than the mail has, for the
  -- tooltip, which then says it whole.
  row.tipShort = named ~= nil and not outcome and senderText ~= named
  -- A player the address book knows the class of, in its colour, as on the
  -- Mail tab.
  if R and R.PaintSender then R.PaintSender(row.Sender, not outcome and named or nil, realm, T.ROW) end
  local subject = (ns.Helpers and ns.Helpers.ShortSubject) and ns.Helpers.ShortSubject(mail.subject or "")
    or (mail.subject or "")
  -- The crafting quality mark: on the icon's corner, after the name, both,
  -- or before the name -- wherever the Mail tab puts it.
  local mark = (not mail.pending) and MailMark(mail) or nil
  -- The first item's count on the icon, and the stack edge for more than
  -- one item, as on the Mail tab. A single stack's count the icon writes is
  -- not said again by an auction's subject; one the mail no longer holds
  -- all of is (the counts differ).
  if R and R.SaysCount and (mail.items or 0) <= 1 and R.SaysCount(mail.count) then
    subject = R.DropCount(subject, mail.count)
  end
  if R and R.WithMark and R.MarkOnName and R.MarkOnName() then subject = R.WithMark(subject, mark) end
  if R and R.PaintQuality then R.PaintQuality(row, mark) end
  if R and R.PaintNameMark then R.PaintNameMark(row, mark) end
  -- A number for every mail, so its icon wears the rows' edge whatever it
  -- holds (a heading passes none); and the item's quality on that edge.
  if R and R.PaintCount then R.PaintCount(row, mail.count, mail.items or 0, nil, MM.IconQuality(row, mail, iconArt), 0) end

  local spec = R and R.Place and MM.PlaceSpec(list)
  if spec then
    -- The Mail tab's own placement, at this window's spacing: every column
    -- where the arrangement puts it, the figures in columns or packed by
    -- the mail list's own rule (the Row layout option), the subject taking
    -- the rest. No mark keeps room at a row's end here (markEnd unset).
    local el, text = spec.el, spec.text
    el.read, el.icon, el.sender, el.subject = row.Indicator, row.Icon, row.Sender, row.Subject
    el.time, el.money, el.slots = row.ColTime, row.ColMoney, row.ColSlots
    el.stuck, spec.stuck = row.Warning, stuck
    text.sender, text.subject = senderText, subject
    -- WoW Forever's First name / Last name: the whole name or its short
    -- form where the column holds it (the rules' Firsts.Flex, RV.Place).
    if R.Firsts and R.Firsts.Flex then R.Firsts.Flex(spec, wholeName, senderText) end
    text.time, text.money, text.slots = timeText, moneyText, slotsText
    -- A tally's or an AH Ended line's count stands from its column's start
    -- (RV.Place).
    spec.times = (mail.tally or mail.endedLine) and true or nil
    spec.size.icon = ROW_ICON
    spec.width, spec.left, spec.trail, spec.gap = width, 6, trail, 6
    -- This window's rows start right at the list's edge (the card's ring;
    -- the Mail tab's stand a step in from theirs): a read mark leading the
    -- row stands as far from that edge as from the icon after it. The
    -- Mail tab's view of a box keeps its own list's place.
    local mine = MM._frame
    spec.evenDot = (mine ~= nil and list == mine.ListChild) or nil
    spec.cols = cols
    -- The column as the window stands now (the rules' SenderCol): this
    -- window's width read again here, so a drag moves it with no measuring.
    local owner = cols.owner
    if owner and R.SenderCol then
      if owner == MM._frame then MM.SenderPast(owner) end
      spec.senderCol = R.SenderCol(owner, cols)
      if spec.senderCol <= 0 then spec.senderCol = cols.sender or 92 end
    else
      spec.senderCol = cols.sender or 92
    end
    spec.share, spec.two = R.META_SHARE, false
    -- A C.O.D. price shows with the gold column hidden, as on the Mail tab.
    spec.force = codShown and "money" or nil
    -- "Before the name": the mark's room before every row's subject.
    spec.markW = R.NameMarkRoom and R.NameMarkRoom() or nil
    spec.focus = R.Focus and R.Focus() or nil
    R.Place(row, spec)
    -- The icon's hover goes with the icon.
    if row.IconHit then row.IconHit:SetShown(row.Icon:IsShown()) end
  else
    -- No row rules (the Mail tab's file did not load): the names alone.
    row.Warning:Hide()
    local textWidth = width - (6 + ROW_ICON + 6) - trail
    local senderWidth = math.min(cols.sender or 92, math.floor(textWidth / 2))
    T.FitText(row.Sender, senderWidth, senderText, nil)
    T.FitText(row.Subject, math.max(textWidth - senderWidth - 6, 20), subject, nil)
  end
  MM.QuietMark(row, quiet and not stuck, way)

  -- A mail past its date is PROBABLY gone (returned or deleted by the
  -- server); the row stays listed -- it was true when seen -- but visibly
  -- belongs to the past.
  row:SetAlpha(expired and 0.45 or 1)
  -- s41 f113 P02: an auction known to be in the rest of the box (MM.Rest),
  -- drawn as any mail, then quiet as the Mail tab's remembered rows are:
  -- every word and figure gray, the icon gray and faint, Mail Memory's mark
  -- where the read dot stands (the rules' Quiet, RV.Quiet).
  if mail.rem and R and R.Quiet then R.Quiet(row) end
  row:Show()
end

-------------------------------------------------------------
-- 3b. Mail that arrived after the snapshot
--
-- Shown as rows at the top of the list, not as a badge: what is known about
-- it is shown the way the rest of the box is. The auction house names the
-- item when an auction sells, expires or is won (its notification, which
-- reaches the client wherever the player is), so those rows say "AH Sold --
-- Lightning Etched Specs". Anything else that is known to have arrived --
-- the client's latest-senders line, the unread flag -- is a row from that
-- sender, "not opened yet". Everything a visit will show properly, and a
-- visit clears it.
-------------------------------------------------------------

-- entry -> its row's icon: the item's, found the way a sold row in the inbox
-- finds it (CollectTab's IconFor), else the coin for a sale, the letter for
-- the rest. First the auction's note (2e): its id and icon kept on the entry
-- when the notice came (NotePending), else asked by the name, once per name
-- (MM.PostedItemHeld), and the icon taken by the NUMBER id. Then the client
-- by exact name, for an item seen in the bags or bank this session. Asked by
-- a name it has not loaded, the client answers with its question mark, not
-- nil: never asked so, and the question mark counts as not known wherever it
-- comes back. What is found is held for its entry (a saved table, the same
-- one every refresh, weakly keyed) until a note is written or pruned
-- (MM.PostsGen): the icon, or that the note gave none, so a refresh asks
-- the note nothing again and the client only for an item it did not know.
local PendingIcon
do
  local held = setmetatable({}, { __mode = "k" })
  local heldGen = nil

  -- gen: MM.PostsGen(), read once for the list.
  function PendingIcon(entry, gen)
    -- A sale with the coin chosen (CollectTab, CT.SoldShowsItem): the coin.
    if entry.k == "sold" then
      local CT = ns.CollectTab
      if CT and type(CT.SoldShowsItem) == "function" and not CT.SoldShowsItem() then
        return "Interface\\Icons\\INV_Misc_Coin_01"
      end
    end
    if gen ~= heldGen then
      for key in pairs(held) do held[key] = nil end
      heldGen = gen
    end
    local known = held[entry]
    if known then return known end
    local api = type(C_Item) == "table" and C_Item or nil
    local item = type(entry.item) == "string" and entry.item ~= "" and entry.item or nil
    -- false: the note was asked and gave nothing.
    if known == nil then
      local id, noted = tonumber(entry.i), tonumber(entry.c)
      if not id and item and MM.PostedItemHeld then id, noted = MM.PostedItemHeld(item) end
      if noted and noted ~= 134400 then
        held[entry] = noted
        return noted
      end
      -- By a number id the client answers from its own data, as IconFor asks it.
      if id and api and type(api.GetItemIconByID) == "function" then
        local icon = api.GetItemIconByID(id)
        if icon and icon ~= 134400 and icon ~= "Interface\\Icons\\INV_Misc_QuestionMark" then
          held[entry] = icon
          return icon
        end
      end
      held[entry] = false
    end
    -- Asked again on each refresh until the client knows it: an item it
    -- loads later is found then.
    if item and api and type(api.GetItemInfo) == "function" then
      local ok, got, _, _, _, _, _, _, _, _, icon = pcall(api.GetItemInfo, item)
      if ok and got == item and icon and icon ~= 134400 and icon ~= "Interface\\Icons\\INV_Misc_QuestionMark" then
        held[entry] = icon
        return icon
      end
    end
    if entry.k == "sold" then return "Interface\\Icons\\INV_Misc_Coin_01" end
    return "Interface\\Icons\\INV_Letter_02"
  end
end

-- watch, arrived, from, snap -> the rows for mail known to have arrived,
-- newest first. The client's latest-senders line names every UNREAD sender,
-- not only new ones, so a sender with unread mail already in the snapshot is
-- that mail, not an arrival.
--
-- A row for each auction noted (2g) reads as the mail it will be: the
-- outcome where the sender stands, the item, its count on the icon, what was
-- paid for a won one or asked for a sold one, the slots it takes. One table
-- an entry, kept while the entry is (weakly keyed) and filled again on each
-- list, so a list of the same auctions makes none.
local Arrivals = { rowOf = setmetatable({}, { __mode = "k" }) }

-- snap, sender -> whether the snapshot holds unread mail from that sender.
function Arrivals.UnreadFrom(snap, sender)
  local mails = snap and snap.mails
  if not mails then return false end
  for i = 1, #mails do
    if not mails[i].read and mails[i].sender == sender then return true end
  end
  return false
end

-- sender, snap, named -> whether a sender the client names is a row of its
-- own: not the auction house while its arrivals are already rows by item
-- (`named`; the auction house by its own name or, on Forever, its
-- faction's, Helpers.IsAuctionHouse), and not one whose unread mail the
-- snapshot holds.
function Arrivals.Named(sender, snap, named)
  if named and ns.Helpers.IsAuctionHouse(sender) then return false end
  -- One of the player's characters that Postbox sent this box mail from
  -- since the visit: that mail is counted (MM.SentSince). Only the
  -- character being played's arrivals are drawn.
  if MM.SentFrom then
    local realm, name = Me()
    if MM.SentFrom(realm, name, sender, snap and snap.seenAt, time()) then return false end
    -- Or the box its mail to another of them comes back from (MM.Returning).
    if MM.ReturningFrom(realm, name, sender, snap and snap.seenAt, time()) then return false end
  end
  return not Arrivals.UnreadFrom(snap, sender)
end

-- arrived, from, snap, named -> how many rows say only that mail arrived,
-- which no count can hold (PendingRows draws exactly these): one for each
-- sender that is a row of its own, or the one that stands for an arrival
-- nothing names.
function Arrivals.Unnamed(arrived, from, snap, named)
  if not arrived then return 0 end
  local n = 0
  if type(from) == "table" then
    for i = 1, #from do
      if Arrivals.Named(from[i], snap, named) then n = n + 1 end
    end
  end
  if n == 0 and not named then return 1 end
  return n
end

-- s44 early wake. sender (one of the latest-senders line's, or nil), snap,
-- from -> whether that sender is mail no sale on its way can be: not the
-- auction house, and a row of its own (Arrivals.Named: no unread mail of
-- theirs in the record, not mail Postbox sent); with `from`, a line as
-- SenderTriple wrote it earlier (the quiet's), not one of its senders
-- either. Makes nothing.
function Arrivals.Other(sender, snap, from)
  if sender == nil then return false end
  sender = tostring(sender)
  -- A sender the game gives no name is nobody this can tell apart; and an
  -- empty needle below is found again at the line's end for ever (Lua 5.1).
  if sender == "" then return false end
  if not Arrivals.Named(sender, snap, true) then return false end
  if from then
    local i, last = 1, #from
    while true do
      local a, b = string.find(from, sender, i, true)
      if not a then break end
      if (a == 1 or string.byte(from, a - 1) == 1) and (b == last or string.byte(from, b + 1) == 1) then return false end
      i = a + 1
    end
  end
  return true
end

-- s44 early wake. watch, snap, now[, from] -> whether the game's new-mail
-- signals can all be the sales noted on their way, which it raises at the
-- sale, an hour before their gold can be collected: a sale on its way
-- (MM.FirstLanding), and no sender in the latest-senders line that is
-- other mail (Arrivals.Other; a line that cannot be read tells none
-- apart). Until the first of them lands those signals say nothing: no
-- arrival, no "+", no wake from a quiet; from then the landing is mail
-- as ever (MM.OnItsWay). Mail from anyone else still shows at once, by
-- its sender; what is held back until then is mail the line cannot tell
-- from the sales: the auction house's mail that no notice named, and a
-- letter from a sender whose unread mail the record already holds.
-- Reads only; asked once the signals have fired, while sales are noted.
function MM.SalesExplain(watch, snap, now, from)
  if type(watch) ~= "table" or MM.FirstLanding(watch, now) == nil then return false end
  local _, a, b, c, known = MM.ReadMailFlags()
  if not known then return true end
  return not (Arrivals.Other(a, snap, from) or Arrivals.Other(b, snap, from) or Arrivals.Other(c, snap, from))
end

-- p (an auction noted, 2g), gen -> its row.
function Arrivals.Row(p, gen)
  local row = Arrivals.rowOf[p]
  if not row then
    row = { pending = true, auction = true, sender = "", subject = "", read = false, stuck = false,
      kind = false, icon = false, count = false, items = 0, money = 0, cod = 0, paid = false, asked = false,
      net = false, deposit = false, cut = false, link = false, id = false, at = false, onWay = false, each = false,
      lands = false }
    Arrivals.rowOf[p] = row
  end
  -- s39 f100: a commodity's price each, from its posting (A.Sold).
  row.each = tonumber(p.each) or false
  -- When the notice came: what Mail Memory's wash reads (MM.Wash).
  row.at = tonumber(p.t) or false
  -- s33 mmcount: a sale whose gold has not landed (MM.OnItsWay) says so
  -- where its time left would stand, and is in no count.
  row.onWay = MM.OnItsWay(p, time())
  -- s42 R03: a sale's, when its gold lands (MM.SaleLands), the time its
  -- row and tooltip say.
  row.lands = p.k == "sold" and MM.SaleLands(p) or false
  local A = MM.Auctions
  local item = A and A.Name(p) or p.item
  local n = tonumber(p.n)
  local subject = item or L["MEMORY_NEW_UNOPENED"]
  if item and (n or 1) > 1 then subject = item .. " (" .. n .. ")" end
  -- s42 ah2: a bid's mail (MM.Bids) is the auction house's letter, as the
  -- box will list it: "outbid" in the game's own subject for it, holding
  -- the bid; "bid" (won, or the bid back) by its item alone.
  local bid = p.k == "outbid" or p.k == "bid"
  if bid and item and p.k == "outbid" and type(_G.AUCTION_OUTBID_MAIL_SUBJECT) == "string" then
    local ok, text = pcall(string.format, _G.AUCTION_OUTBID_MAIL_SUBJECT, item)
    if ok and type(text) == "string" then subject = text end
  end
  row.sender = bid and (L["MEMORY_FROM_AH"] or "") or ""
  if row.subject ~= subject or row.kind ~= p.k then
    -- The text a search folded was another's.
    searchText[row] = nil
    row.subject = subject
  end
  -- s42: a sale still on its way wears the coin whatever the AH Sold icon
  -- says, as the line for two or more does; once its gold has landed, the
  -- row follows the setting (PendingIcon).
  local icon = (p.k == "sold" and row.onWay) and "Interface\\Icons\\INV_Misc_Coin_01" or PendingIcon(p, gen)
  row.kind, row.icon, row.count = p.k, icon, n
  row.link, row.id = p.l or false, tonumber(p.i) or false
  -- A sale's mail holds gold alone; every other outcome brings the item.
  -- (A bid's: the bid back where it was outbid; nothing said where not known.)
  row.items = (p.k ~= "sold" and not bid) and (A and A.Slots(p) or 1) or 0
  local sum = tonumber(p.m)
  if sum and sum <= 0 then sum = nil end
  row.paid = (p.k == "bought") and sum or false
  row.asked = (p.k == "sold") and sum or false
  row.money = (p.k == "outbid") and sum or 0
  -- A sale whose deposit and house were noted with its price: the gold its
  -- mail will hold (A.Net), which the row says; the price, the deposit and
  -- the cut are its tooltip's (MM.RowTip). Otherwise no gold on the row
  -- (RowTexts), and the price asked in its tooltip.
  local deposit, rate = tonumber(p.d), tonumber(p.x)
  if row.asked and deposit and rate and A and A.Net then
    row.net, row.cut = A.Net(row.asked, deposit, rate)
    row.deposit = deposit
  else
    row.net, row.cut, row.deposit = false, false, false
  end
  return row
end

-- s39 f100. watch, pending (LivePending's), now -> the one line that stands
-- for this box's sales on their way, from two of them on (sales heard, a
-- note of several parts counting each), or nil: "On its
-- way | 12 sales" (s42 f125 N08: the sender in the hourglass's gray,
-- MM.OutcomeWords), the hourglass in the dot's place, and when the
-- first lands where a time left stands (`at`, the oldest notice: RowTexts).
-- Its tooltip lists them by item (MM.WayLineTip, from `list`); `ways` says
-- which notes it holds, so their rows are not listed too. A sale whose gold
-- has landed is not in it, and has its own row again. One table a box,
-- kept while its watch is (weakly keyed) and filled again on each list;
-- its words made again only when its count moves.
Arrivals.lineOf = setmetatable({}, { __mode = "k" })
function Arrivals.WayLine(watch, pending, now)
  if not watch then return nil end
  -- (s42 R03: and the first to land, MM.SaleLands: the time it shows.)
  local n, first, lands = 0, nil, nil
  for i = 1, #pending do
    local e = pending[i]
    if MM.OnItsWay(e, now) then
      -- Every sale heard counts, a note joined from one purchase's parts
      -- (`f`) as many as it holds: the mail it comes in is one.
      n = n + (tonumber(e.f) or 1)
      local t = tonumber(e.t) or 0
      if not first or t < first then first = t end
      local l = MM.SaleLands(e)
      if not lands or l < lands then lands = l end
    end
  end
  if n < 2 then return nil end
  local line = Arrivals.lineOf[watch]
  if not line then
    line = { pending = true, auction = true, wayLine = true, onWay = true, kind = "sold", sender = "",
      subject = "", read = false, stuck = false, icon = "Interface\\Icons\\INV_Misc_Coin_01", count = false,
      items = 0, money = 0, cod = 0, paid = false, asked = false, net = false, deposit = false, cut = false,
      link = false, id = false, at = false, n = 0, ways = {}, list = {}, lands = false }
    Arrivals.lineOf[watch] = line
  end
  local ways, list = line.ways, line.list
  for e in pairs(ways) do ways[e] = nil end
  for k = #list, 1, -1 do list[k] = nil end
  for i = 1, #pending do
    local e = pending[i]
    if MM.OnItsWay(e, now) then
      ways[e] = true
      list[#list + 1] = e
    end
  end
  line.at, line.lands = first, lands
  if line.n ~= n then
    line.n = n
    line.subject = ns.Plural("MEMORY_WAY_PART", n)
    searchText[line] = nil
  end
  return line
end

-- s43 AH Ended (f173 U06). watch, pending (LivePending's), seen (the box's
-- last visit), now, mine -> the box's auctions that ended since, unheard,
-- by item, or nil where none did: the ends counted as they are read
-- (MM.Owned.Counts) and the notes made of them (2g, "ended"), grouped by
-- item, newest end first. Their lines: one an item while three or fewer
-- items ended, else one for all ("%d items"); "AH Ended" in gray where the
-- sender stands, no dot (nothing to read yet), "× N" where the slots stand,
-- the item's icon (the newest one's for the line of all). Every line's
-- tooltip lists them all (MM.EndedLineTip). `skip` says which notes they
-- hold, so their rows are not listed too. One holder a box, kept while its
-- watch is (weakly keyed), its tables and lines filled again on each list;
-- a line's words made again only when its item or count moves.
Arrivals.endedOf = setmetatable({}, { __mode = "k" })
Arrivals.ENDED_LINES = 3
-- g, id, at: one more ended of that item, its end at `at`.
function Arrivals.EndedAdd(g, id, at)
  local ids, cnt, last = g.ids, g.cnt, g.last
  g.total = g.total + 1
  for k = 1, g.n do
    if ids[k] == id then
      cnt[k] = cnt[k] + 1
      if at > last[k] then last[k] = at end
      return
    end
  end
  local k = g.n + 1
  g.n = k
  ids[k], cnt[k], last[k] = id, 1, at
end
function Arrivals.Ended(watch, pending, seen, now, mine)
  if not watch then return nil end
  local O = MM.Owned
  local x = type(watch.endsX) == "table" and watch.endsX or nil
  local any = false
  if not x then
    for i = 1, #pending do
      if pending[i].k == "ended" then
        any = true
        break
      end
    end
    if not any then return nil end
  end
  local g = Arrivals.endedOf[watch]
  if not g then
    g = { skip = {}, ids = {}, cnt = {}, last = {}, n = 0, total = 0, lines = {}, nl = 0 }
    Arrivals.endedOf[watch] = g
  end
  local skip, ids, cnt, last = g.skip, g.ids, g.cnt, g.last
  for e in pairs(skip) do skip[e] = nil end
  g.n, g.total = 0, 0
  local Add = Arrivals.EndedAdd
  local ends = x and watch.ends
  if type(ends) == "table" then
    for j = 1, math.floor(#ends / 2) do
      if O.Counts(watch, j, seen, now, mine) then
        local item, _, e = O.Fact(watch, j)
        Add(g, item, e)
      end
    end
  end
  for i = 1, #pending do
    local p = pending[i]
    if p.k == "ended" then
      skip[p] = true
      Add(g, tonumber(p.i) or 0, tonumber(p.te or p.t) or 0)
    end
  end
  if g.n == 0 then return nil end
  -- Newest end first (a few items: insertion, in place).
  for a = 2, g.n do
    local id, c, at = ids[a], cnt[a], last[a]
    local b = a - 1
    while b > 0 and last[b] < at do
      ids[b + 1], cnt[b + 1], last[b + 1] = ids[b], cnt[b], last[b]
      b = b - 1
    end
    ids[b + 1], cnt[b + 1], last[b + 1] = id, c, at
  end
  local apart = g.n <= Arrivals.ENDED_LINES
  g.nl = apart and g.n or 1
  for k = 1, g.nl do
    local line = g.lines[k]
    if not line then
      line = { pending = true, auction = true, endedLine = true, kind = "ended", sender = "", subject = "",
        read = false, stuck = false, icon = "Interface\\Icons\\INV_Letter_02", count = false, items = 0, money = 0,
        cod = 0, paid = false, asked = false, net = false, deposit = false, cut = false, link = false, id = false,
        at = false, onWay = false, each = false, lands = false, n = 0, item = false, said = false, group = g }
      g.lines[k] = line
    end
    local id = ids[k]
    line.n = apart and cnt[k] or g.total
    -- The item's name as the game has it, asked once where not loaded
    -- (Helpers.SearchItemName); the arrival's own words meanwhile.
    local subject
    if apart then
      subject = (id > 0 and ns.Helpers.SearchItemName(id)) or L["MEMORY_NEW_UNOPENED"]
    elseif line.said == g.n then
      subject = line.subject
    else
      line.said = g.n
      subject = ns.Plural("MEMORY_ENDED_ITEMS", g.n)
    end
    if apart then line.said = false end
    if line.subject ~= subject then
      line.subject = subject
      searchText[line] = nil
    end
    if line.item ~= id then
      line.item = id
      local icon
      local api = type(C_Item) == "table" and C_Item or nil
      if id > 0 and api and type(api.GetItemIconByID) == "function" then
        local ok, got = pcall(api.GetItemIconByID, id)
        if ok and got and got ~= 134400 and got ~= "Interface\\Icons\\INV_Misc_QuestionMark" then icon = got end
      end
      line.icon = icon or "Interface\\Icons\\INV_Letter_02"
      if not icon then line.item = false end
    end
  end
  return g
end

-- The rows (above): the auctions noted, newest first, then one for each
-- sender the client names that is a row of its own, or the one that stands
-- for an arrival nothing names -- under the auction house's name where the
-- client says it is the auction house's.
-- s39 f100: from two sales on their way, those sales are one line at the
-- top (Arrivals.WayLine), each leaving it for its own row as its gold
-- lands; `apart` (a search) lists them as rows, so an item can be found.
-- s43: `mine`, the box is the character being played's; the auctions that
-- ended since, unheard, are lines of their own under the sales' line
-- (Arrivals.Ended), and name the auction house's arrival as a note does.
local function PendingRows(watch, arrived, from, snap, apart, sent, mine)
  local out = {}
  local pending = LivePending(watch)
  local now = time()
  local ended = Arrivals.Ended(watch, pending, snap and tonumber(snap.seenAt) or 0, now, mine)
  -- `sent`: mail Postbox sent this box is counted too (MM.SentSince).
  local named = #pending > 0 or sent == true or ended ~= nil
  local gen = MM.PostsGen and MM.PostsGen() or 0
  local line = (not apart) and Arrivals.WayLine(watch, pending, now) or nil
  if line then out[1] = line end
  if ended then
    for k = 1, ended.nl do out[#out + 1] = ended.lines[k] end
  end
  for i = #pending, 1, -1 do
    local p = pending[i]
    if not (line and line.ways[p]) and not (ended and ended.skip[p]) then out[#out + 1] = Arrivals.Row(p, gen) end
  end
  if arrived then
    -- The auction house, where the client names it among the senders: the
    -- name the row that stands for an unnamed arrival then takes.
    local house
    -- When such mail came, as far as the watch knows: the first arrival
    -- since the visit, or the last one nothing named, whichever is later
    -- (false where neither was noted). What the wash reads (MM.Wash).
    local at = watch and math.max(tonumber(watch.newAt) or 0, tonumber(watch.uncountedAt) or 0) or 0
    if at <= 0 then at = false end
    if type(from) == "table" then
      for i = 1, #from do
        local sender = from[i]
        if not house and ns.Helpers.IsAuctionHouse(sender) then house = sender end
        if Arrivals.Named(sender, snap, named) then
          out[#out + 1] = { pending = true, sender = sender, subject = L["MEMORY_NEW_UNOPENED"],
            icon = "Interface\\Icons\\INV_Letter_02", at = at }
        end
      end
    end
    if #out == 0 then
      out[1] = { pending = true, sender = house or L["MEMORY_SENDER_UNKNOWN"], subject = L["MEMORY_NEW_UNOPENED"],
        icon = "Interface\\Icons\\INV_Letter_02", at = at }
    end
  end
  return out
end

-------------------------------------------------------------
-- 3c. The mail remembered past the list
--
-- The game lists a page of the box and holds the rest back until it is
-- asked again. Under its line for that rest, the Mail tab draws the mail of
-- it Postbox can describe (CollectTab, RV.RemList): the auctions noted that
-- no visit listed (2g, watch.unlisted), the auctions noted since the last
-- visit, and the mail the last visit listed that still waits (Holds).
--
-- Worked out once a visit, at its first look, against what that look
-- lists. Mail is told apart by an auction's outcome and item, or by any
-- other mail's sender and subject (a "kind" below): of each kind, as many
-- are remembered as the candidates outnumber the mails listed, the oldest
-- of them. After that the rows only ever leave: a look that lists more of a
-- kind than the look before stands for one of them listed now (the newest
-- of that kind goes first), and nothing ever adds one back. Nothing here
-- counts, collects or is saved: a visit's rows are let go as it ends.
-- Never shown past their date; the Mail tab shows none while they would
-- outnumber what the game says it holds back, but for the rows of the
-- tallies past the cap, which then show what is certain (R.Held).
-------------------------------------------------------------
MM.Remembered = {}
do
  local R = MM.Remembered
  local AH = { sold = true, bought = true, canceled = true, expired = true }
  -- The game's own subject for each outcome, by its global's name.
  local SUBJECT = { sold = "AUCTION_SOLD_MAIL_SUBJECT", bought = "AUCTION_WON_MAIL_SUBJECT",
    canceled = "AUCTION_REMOVED_MAIL_SUBJECT", expired = "AUCTION_EXPIRED_MAIL_SUBJECT" }
  -- The visit's rows, newest first; how many of each kind the rows hold
  -- (`want`), and how many of each the last look listed (`last`; `now` is
  -- the look being read, the two swapped after it). Each a pair of maps:
  -- an auction's [outcome][item], any other mail's [sender][subject].
  -- `aq`: the items the listed mails of a tally's kind hold, [outcome][item]
  -- (s33 tiles: only those kinds, `tk`, are counted there).
  local function Pair() return { ah = {}, other = {}, aq = {} } end
  local st = { started = false, rows = {}, gen = 0, want = Pair(), last = Pair(), now = Pair(), tk = {}, recq = {}, empty = {} }
  -- An auction subject's item (A.SubjectItem), kept by the subject: a look
  -- reads every listed mail's, and a run looks once a mail.
  local items, itemsN, ITEMS_MAX = {}, 0, 512

  local function ItemOf(subject)
    if type(subject) ~= "string" then return nil end
    local item = items[subject]
    if item == nil then
      local A = MM.Auctions
      item = (A and A.SubjectItem and A.SubjectItem(subject)) or false
      if itemsN >= ITEMS_MAX then
        for k in pairs(items) do items[k] = nil end
        itemsN = 0
      end
      items[subject] = item
      itemsN = itemsN + 1
    end
    return item or nil
  end

  local function Bump(map, a, b, n)
    local m = map[a]
    if not m then
      m = {}
      map[a] = m
    end
    m[b] = (m[b] or 0) + (n or 1)
  end

  local function Get(map, a, b)
    local m = map[a]
    return m and m[b] or 0
  end

  local function Empty(pair)
    for _, map in pairs(pair) do
      for _, m in pairs(map) do
        for k in pairs(m) do m[k] = nil end
      end
    end
  end

  -- The listed mails of a look, counted by kind into `pair`: only the kinds
  -- the rows hold, so a look of mail none of them is makes nothing.
  local function Tally(mails, count, pair)
    Empty(pair)
    local want = st.want
    for i = 1, count do
      local mail = mails[i]
      local kind = mail.kind
      if AH[kind] then
        if want.ah[kind] then
          local item = ItemOf(mail.subject)
          if item and want.ah[kind][item] then
            Bump(pair.ah, kind, item)
            local tk = st.tk[kind]
            if tk and tk[item] then Bump(pair.aq, kind, item, R.Qty(mail.subject)) end
          end
        end
      elseif kind ~= "auction" then
        local bySender = want.other[mail.sender]
        if bySender and bySender[mail.subject] then Bump(pair.other, mail.sender, mail.subject) end
      end
    end
  end

  -- e (an auction noted, 2g), now, gen -> its row, or nil for one that
  -- cannot be told or is past its date. Its time left is the game's thirty
  -- days from the notice: about, never exact.
  local function NoteRow(e, now, gen)
    local kind = e.k
    if not AH[kind] then return nil end
    local A = MM.Auctions
    local item = A and A.Name(e)
    local t = tonumber(e.t) or 0
    if not item or now - t >= MAIL_LIFE then return nil end
    local n = tonumber(e.n) or 1
    local said = (n > 1) and (item .. " (" .. n .. ")") or item
    local template = _G[SUBJECT[kind]]
    local subject = said
    if type(template) == "string" then
      local ok, text = pcall(string.format, template, said)
      if ok and type(text) == "string" then subject = text end
    end
    local sum = tonumber(e.m)
    if sum and sum <= 0 then sum = nil end
    local slots = (kind ~= "sold") and (A.Slots(e) or 1) or 0
    -- `note`: the entry itself, read (never written) by the bag view for the
    -- item's id and link (Core/BagView.lua).
    -- s44 f196 U13: a sale's gold is what its mail holds (A.NoteNet), else
    -- none; the price it asked (`asked`) is its tooltip's (RV.RemTip).
    return { src = kind, kind = kind, ah = true, a = kind, b = item, note = e,
      sender = L["MEMORY_FROM_AH"], subject = subject,
      money = (kind == "sold") and A.NoteNet(e) or 0, asked = (kind == "sold") and sum or nil,
      cod = 0, price = (kind == "bought") and sum or nil,
      items = slots, quantity = (slots > 0) and n or 0, stacks = (slots > 0) and 1 or 0,
      iconCount = (slots > 0) and n or 0, read = false, icon = PendingIcon(e, gen),
      expires = t + MAIL_LIFE, fate = nil, approx = true, days = 0, hay = false }
  end

  -- mail (one of the last visit's look), now -> its row, or nil for mail
  -- that no longer waits, or that cannot be told (an auction's mail whose
  -- subject never came).
  local function VisitRow(mail, now)
    if type(mail) ~= "table" or not Holds(mail, now) then return nil end
    local expires = tonumber(mail.expires) or 0
    if expires <= now then return nil end
    local kind = mail.kind or "other"
    local a, b, ah
    if AH[kind] then
      a, b, ah = kind, ItemOf(mail.subject), true
      if not b then return nil end
    elseif kind == "auction" then
      return nil
    else
      a, b, ah = tostring(mail.sender or ""), tostring(mail.subject or ""), false
    end
    local slots = tonumber(mail.items) or 0
    local first = tonumber(mail.count) or 1
    local fate = nil
    if mail.back == true then fate = "back" elseif mail.back == false then fate = "gone" end
    -- `seen`: the visit's record of the mail, read (never written) by the
    -- bag view for every item it held (Core/BagView.lua).
    return { src = "visit", kind = kind, ah = ah, a = a, b = b, seen = mail,
      sender = tostring(mail.sender or ""), subject = tostring(mail.subject or ""),
      money = tonumber(mail.money) or 0, cod = tonumber(mail.cod) or 0, price = tonumber(mail.paid) or nil,
      items = slots, quantity = (slots == 1) and first or 0, stacks = slots,
      iconCount = (slots > 0) and first or 0, read = mail.read and true or false,
      icon = mail.icon or "Interface\\Icons\\INV_Letter_02",
      expires = expires, fate = fate, approx = false, days = 0, hay = false }
  end

  ---------------------------------------------------------
  -- s33 tiles: a tally's row.
  --
  -- The notes let go past the cap are kept as counts an item (2g, A.Over),
  -- the oldest notes of all. Of a kind (outcome and item) with a tally,
  -- the visit shows ONE row: the tally's mails left once the look's listed
  -- mails of that kind have answered (the newest first, so the records
  -- before the tally), with what remains of the records of that kind
  -- folded into it. It names no mail: no time left, no sender's own; its
  -- figures are counts (`n0` mails, `q0` items, `w` the most in one mail,
  -- `m0` a sale's copper where every part of it is known), and what the
  -- Mail tab shows of them is set by R.Show (the whole, or only what is
  -- certain, R.Held).
  ---------------------------------------------------------
  -- subject -> how many its trailing "(N)" says (A.QtyOf), kept by the
  -- subject as ItemOf keeps the item.
  R.qtys, R.qtysN = {}, 0
  function R.Qty(subject)
    if type(subject) ~= "string" then return 1 end
    local n = R.qtys[subject]
    if not n then
      local A = MM.Auctions
      n = (A and A.QtyOf) and A.QtyOf(subject) or 1
      if R.qtysN >= ITEMS_MAX then
        for k in pairs(R.qtys) do R.qtys[k] = nil end
        R.qtysN = 0
      end
      R.qtys[subject] = n
      R.qtysN = R.qtysN + 1
    end
    return n
  end

  -- o (a tally, 2g), now -> its item's name, or nil for one that cannot be
  -- told, holds nothing or is past its date.
  function R.OverItem(o, now)
    if type(o) ~= "table" or not AH[o.k] or (tonumber(o.n) or 0) <= 0 then return nil end
    if now - (tonumber(o.u) or 0) >= MAIL_LIFE then return nil end
    -- A sale is mail once its gold lands: an item's sold tally stays hidden
    -- until its newest sale's has (MM.LandsLater, the count's own rule).
    if o.k == "sold" and MM.LandsLater(tonumber(o.u), now) then return nil end
    local A = MM.Auctions
    return A and A.Name(o) or nil
  end

  -- o, n mails, q items, now, gen -> its row.
  function R.OverRow(o, n, q, now, gen)
    local kind, item = o.k, R.OverItem(o, now)
    local template = _G[SUBJECT[kind]]
    local subject = item
    if type(template) == "string" then
      local ok, text = pcall(string.format, template, item)
      if ok and type(text) == "string" then subject = text end
    end
    local sold = (kind == "sold")
    local w = tonumber(o.w) or 1
    if w < 1 then w = 1 end
    -- `note`: the tally, read (never written) by the bag view for the
    -- item's id and link, as a note's (Core/BagView.lua).
    -- s44 f196 U13: no gold (m0 nil): a tally sums its notes' prices and
    -- keeps no deposit, so what its mails hold is not known.
    return { src = kind, kind = kind, ah = true, a = kind, b = item, note = o, tally = true,
      sender = L["MEMORY_FROM_AH"], subject = subject,
      money = 0, cod = 0, price = nil,
      items = sold and 0 or 1, quantity = 0, stacks = sold and 0 or 1, iconCount = 0,
      read = false, icon = PendingIcon(o, gen),
      expires = (tonumber(o.u) or now) + MAIL_LIFE, fate = nil, approx = true, days = nil, hay = false,
      n0 = n, q0 = q, w = w, m0 = nil, mails = n, times = q }
  end

  -- row (a tally's), cut -> its figures as the Mail tab shows them: the
  -- whole, or `cut` mails fewer and the fewest items those can hold.
  function R.Show(row, cut)
    local q = row.q0
    if cut > 0 then q = MM.Auctions.Left(row.n0, row.q0, row.w, cut, cut * row.w) end
    local sold = (row.kind == "sold")
    row.mails, row.times = row.n0 - cut, q
    row.quantity = sold and 0 or q
    row.iconCount = row.quantity
    row.money = (cut == 0 and sold and row.m0) or 0
  end

  -- rows, c (a record the visit keeps) -> whether a tally's row of its kind
  -- took it in: its id's where two are of one name.
  function R.Fold(rows, c)
    local into
    for i = 1, #rows do
      local row = rows[i]
      if row.tally and row.a == c.a and row.b == c.b then
        if not into then into = row end
        local id = c.note and tonumber(c.note.i) or (c.seen and tonumber(c.seen.id))
        if id and tonumber(row.note.i) == id then
          into = row
          break
        end
      end
    end
    if not into then return false end
    local q = R.Qty(c.subject)
    into.n0, into.q0 = into.n0 + 1, into.q0 + q
    if q > into.w then into.w = q end
    if into.m0 and (c.money or 0) > 0 then into.m0 = into.m0 + c.money else into.m0 = nil end
    if c.expires > into.expires then into.expires = c.expires end
    return true
  end

  -- over (watch.over), all, last, want, rows, cands, now, gen: at the first
  -- look, after `all` counted them: each tally's row, as many of its mails
  -- as the look's listed mails of its kind leave (the newest answer
  -- first), and its items by what those listed mails held (A.Left).
  function R.OverRows(over, all, last, want, rows, cands, now, gen)
    local recq, tk = st.recq, st.tk
    for _, m in pairs(recq) do
      for k in pairs(m) do m[k] = nil end
    end
    for i = 1, #cands do
      local c = cands[i]
      local m = c.ah and tk[c.a]
      if m and m[c.b] then Bump(recq, c.a, c.b, R.Qty(c.subject)) end
    end
    for i = 1, #over do
      local o = over[i]
      local item = R.OverItem(o, now)
      if item then
        local n = tonumber(o.n) or 0
        local keep = Get(all.ah, o.k, item) - Get(last.ah, o.k, item) - Get(want.ah, o.k, item)
        if keep > n then keep = n end
        if keep > 0 then
          Bump(want.ah, o.k, item, keep)
          local q = tonumber(o.q) or n
          local left = q
          if keep < n then
            local est = Get(last.aq, o.k, item) - Get(recq, o.k, item)
            left = MM.Auctions.Left(n, q, tonumber(o.w) or 1, n - keep, est)
            -- So much answered for, should another tally be of this item.
            Bump(recq, o.k, item, q - left)
          end
          rows[#rows + 1] = R.OverRow(o, keep, left, now, gen)
        end
      end
    end
  end

  -- over, all, now -> whether a tally stands: each counted into `all` as
  -- its mails, and its kind marked (`tk`).
  function R.CountOver(over, all, now)
    local any = false
    for i = 1, #over do
      local o = over[i]
      local item = R.OverItem(o, now)
      if item then
        Bump(all.ah, o.k, item, tonumber(o.n) or 0)
        local m = st.tk[o.k]
        if not m then
          m = {}
          st.tk[o.k] = m
        end
        m[item] = true
        any = true
      end
    end
    return any
  end

  local function Oldest(x, y) return x.expires < y.expires end
  local function Newest(x, y) return x.expires > y.expires end

  -- The Mail tab, told the rows moved: it lists them again once.
  local function Tell()
    st.gen = st.gen + 1
    -- The tally counts the letters kept in Done (Status): the lists that
    -- read it are read again.
    CharactersChanged()
    local UI = ns.MailboxUI
    local panel = UI and UI._frame and UI._frame.Tabs and UI._frame.Tabs.collect
    local CT = ns.CollectTab
    if panel and CT and CT.RequestRefresh then CT.RequestRefresh(panel) end
  end

  -- The first look of a visit: the rows, from the candidates.
  local function Begin(mails, count, total)
    if total <= count or not MemoryEnabled() then return end
    local realm, name = Me()
    local now = time()
    local gen = MM.PostsGen and MM.PostsGen() or 0
    local cands = {}
    local watch = WatchFor(realm, name, false)
    local known = watch and type(watch.unlisted) == "table" and watch.unlisted or nil
    if known then
      for i = 1, #known do cands[#cands + 1] = NoteRow(known[i], now, gen) end
    end
    -- Only what is mail by now: a sale on its way (MM.OnItsWay) is no mail of
    -- the box, so it neither shows here nor answers for a listed one.
    local pending = LivePending(watch, now, true)
    for i = 1, #pending do cands[#cands + 1] = NoteRow(pending[i], now, gen) end
    local snapshot = StoredSnapshot()
    local seen = snapshot and type(snapshot.mails) == "table" and snapshot.mails or nil
    if seen then
      for i = 1, #seen do cands[#cands + 1] = VisitRow(seen[i], now) end
    end
    -- The tallies past the cap (2g, A.Over): the oldest notes of all.
    local over = watch and type(watch.over) == "table" and watch.over[1] ~= nil and watch.over or nil
    if #cands == 0 and not over then return end
    -- How many candidates of each kind, and how many of each the look lists.
    local all = Pair()
    for i = 1, #cands do
      local c = cands[i]
      Bump(c.ah and all.ah or all.other, c.a, c.b)
    end
    if over and not R.CountOver(over, all, now) then over = nil end
    st.want = all
    Tally(mails, count, st.last)
    -- Of each kind, the oldest past what the look lists.
    table.sort(cands, Oldest)
    local want = Pair()
    st.want = want
    local rows, last = st.rows, st.last
    if over then R.OverRows(over, all, last, want, rows, cands, now, gen) end
    for i = 1, #cands do
      local c = cands[i]
      local half = c.ah and "ah" or "other"
      if Get(want[half], c.a, c.b) < Get(all[half], c.a, c.b) - Get(last[half], c.a, c.b) then
        Bump(want[half], c.a, c.b)
        -- Of a kind with a tally, in the tally's row (R.Fold).
        if not (over and c.ah and R.Fold(rows, c)) then rows[#rows + 1] = c end
      end
    end
    if #rows == 0 then return end
    table.sort(rows, Newest)
    Tell()
  end

  -- mails, count, total: a look of the visit (CaptureNow), its mails and
  -- the game's count of the whole box.
  function R.Look(mails, count, total)
    if not st.started then
      st.started = true
      -- The visit's first look, for its record (MM.VisitLog, s41 f113 P03):
      -- once a visit, never during a run.
      local log = MM.VisitLog
      if log then log.FirstLook(mails, count, total) end
      R.KeptBegin(mails, count, total)
      return Begin(mails, count, total)
    end
    -- The read letters kept in Done (3d): one comparison while there are none.
    if R.keptN > 0 then R.KeptLook(mails, count, total) end
    local rows = st.rows
    if #rows == 0 then return end
    local now, last = st.now, st.last
    Tally(mails, count, now)
    local gone = false
    for half, map in pairs(now) do
      local before = last[half]
      -- (`aq` holds items, read with its kind's mails below.)
      for a, m in pairs(half ~= "aq" and map or st.empty) do
        for b, n in pairs(m) do
          local more = n - Get(before, a, b)
          local ah = (half == "ah")
          -- Items listed more, for a tally's row (s33 tiles).
          local est = ah and (Get(now.aq, a, b) - Get(last.aq, a, b)) or 0
          -- The newest of that kind first: the rows stand newest first.
          local i = 1
          while more > 0 and i <= #rows do
            local row = rows[i]
            if row.ah == ah and row.a == a and row.b == b then
              local take = 1
              if row.tally then
                -- A tally's row: so many of its mails fewer, and their
                -- items by what was listed (A.Left).
                take = (more < row.n0) and more or row.n0
                local q = row.q0
                row.q0 = MM.Auctions.Left(row.n0, q, row.w, take, est)
                row.n0, row.m0 = row.n0 - take, nil
                est = est - (q - row.q0)
              end
              if not row.tally or row.n0 <= 0 then
                table.remove(rows, i)
              else
                i = i + 1
              end
              local held = st.want[half][a]
              if held and held[b] then held[b] = held[b] - take end
              more = more - take
              gone = true
            else
              i = i + 1
            end
          end
        end
      end
    end
    st.now, st.last = last, now
    if gone then Tell() end
  end

  -- now -> the rows, newest first, their time left as of `now` (days, as a
  -- row reads it), and those past their date let go; and the mark that
  -- moves whenever the rows do. Read, never written, by the Mail tab.
  -- now, more -> the rows, newest first, their time left as of `now` (days,
  -- as a row reads it; a tally's row has none), and those past their date
  -- let go; and the mark that moves whenever the rows do. With `more`, the
  -- game's count of the mail it holds back, only the rows that count can
  -- bear (R.Held). Read, never written, by the Mail tab.
  local NONE = {}
  function R.Rows(now, more)
    local rows = st.rows
    -- Mail Memory switched off: Postbox remembers nothing.
    if rows[1] == nil or not MemoryEnabled() then return NONE, st.gen end
    for i = #rows, 1, -1 do
      local row = rows[i]
      local left = row.expires - now
      if left <= 0 then
        table.remove(rows, i)
        st.gen = st.gen + 1
      elseif not row.tally then
        row.days = left / 86400
      end
    end
    if not more then return rows, st.gen end
    return R.Held(rows, more), st.gen
  end

  -- rows, more -> what of them stands under a line of `more` mails. Each
  -- row claims a mail, a tally's its mails. Claiming no more than `more`:
  -- all of them, as they are. Claiming more: some are no longer true (taken
  -- elsewhere, returned, gone) and nothing says which, so no row naming one
  -- mail stands; a tally's row stands for what is certain whichever they
  -- are, its mails less the excess and the fewest items those can hold
  -- (R.Show), and none where that leaves nothing. With no tally that is
  -- none at all, as ever. Into one table, kept.
  R.held = {}
  function R.Held(rows, more)
    local out = R.held
    for i = #out, 1, -1 do out[i] = nil end
    local claimed, tallies = 0, false
    for i = 1, #rows do
      local row = rows[i]
      if row.tally then
        claimed = claimed + row.n0
        tallies = true
      else
        claimed = claimed + 1
      end
    end
    if not tallies then
      if claimed <= more then return rows end
      return NONE
    end
    local cut = claimed - more
    if cut < 0 then cut = 0 end
    for i = 1, #rows do
      local row = rows[i]
      if row.tally then
        if row.n0 > cut then
          R.Show(row, cut)
          out[#out + 1] = row
        end
      elseif cut == 0 then
        out[#out + 1] = row
      end
    end
    return out
  end

  -- A visit begins or ends: nothing of the last one is kept.
  function R.Reset()
    st.started = false
    local rows = st.rows
    for i = #rows, 1, -1 do rows[i] = nil end
    Empty(st.want)
    Empty(st.last)
    Empty(st.now)
    for _, m in pairs(st.tk) do
      for k in pairs(m) do m[k] = nil end
    end
    st.gen = st.gen + 1
    -- And the letters kept in Done (3d), after the close has saved them.
    R.KeptClear()
  end

  ---------------------------------------------------------
  -- 3d. Read letters kept in Done (f165 P04, his pick "With Mail Memory's
  -- mark").
  --
  -- A letter read and holding nothing -- no gold, no items, no C.O.D. -- is
  -- the Mail tab's Done mail. Where the box holds more than the game lists
  -- and such a letter of the last visit is no longer listed, it is kept
  -- here, and the Mail tab lists it in Done all the same (CollectTab's
  -- RV.KEPT), wearing Mail Memory's mark in its read dot's place: it opens
  -- to read from what Postbox kept, and nothing can delete it until the
  -- game lists it again.
  --
  -- Which letters: at a visit's first look, those kept before and the read
  -- empty letters of the last visit's record, of each kind (sender and
  -- subject) the oldest past what the look lists of that kind, as Begin
  -- tells the remembered rows; a listed mail with no sender yet answers for
  -- any kind of its subject. None while the look lists the whole box; none
  -- from a record closed so soon after a delete that it may still hold the
  -- letter (`keptOff`, R.KeptSave). At most KEPT_MAX, the newest. Each
  -- later look that lists more of a kind than the last lets go of as many
  -- of its newest (R.Look's rule), and a look of the whole box lets go of
  -- them all; so does a letter's date. The Mail tab's walk counts the same
  -- kinds as it lists (R.KeptKinds), so a letter listed again never stands
  -- twice, not even for the frame before this look. Never more of them,
  -- with the remembered rows, than the game says it holds back (R.Kept).
  --
  -- Saved with the visit's record, `kept` (PersistOnClose): a list of
  -- { s = sender, j = subject, e = expires, r = true where it can be
  -- answered, i = its icon, k = its kind where not "other" }, no words
  -- (History keeps those). Nothing at all while Mail Memory is off, and a
  -- visit with it off drops the list (R.KeptForget): what it held can no
  -- longer be told.
  ---------------------------------------------------------
  R.keptN, R.KEPT_MAX, R.KEPT_SETTLE = 0, 100, 3
  -- rows: the visit's, newest first (read, never written, by the Mail
  -- tab); kinds: a record per kind {n, took, last, now, seen, skip}, and
  -- want[sender][subject] the same records; saved: the list the close
  -- saves (nil: not weighed this visit; KEPT_NONE: none).
  local K = { rows = {}, kinds = {}, want = {}, saved = nil }
  local KEPT_NONE = {}
  R.kept = K

  -- A record of a visit's look, now -> whether it is a letter of Done.
  local function DoneLetter(mail, now)
    if type(mail) ~= "table" or not mail.read then return false end
    if (tonumber(mail.items) or 0) > 0 or (tonumber(mail.money) or 0) > 0 or (tonumber(mail.cod) or 0) > 0 then
      return false
    end
    local kind = mail.kind
    if AH[kind] or kind == "auction" then return false end
    if type(mail.sender) ~= "string" or mail.sender == "" or type(mail.subject) ~= "string" then return false end
    return (tonumber(mail.expires) or 0) > now
  end

  local function Valid(e, now)
    return type(e) == "table" and type(e.s) == "string" and e.s ~= "" and type(e.j) == "string"
      and (tonumber(e.e) or 0) > now
  end

  local function ByOldest(x, y) return x.e < y.e end
  local function ByNewest(x, y) return x.e > y.e end

  -- sender, subject -> its kind's record, made the first time.
  local function KindOf(s, j)
    local bySender = K.want[s]
    if not bySender then
      bySender = {}
      K.want[s] = bySender
    end
    local kr = bySender[j]
    if not kr then
      kr = { n = 0, took = 0, last = 0, now = 0, seen = 0, skip = 0 }
      bySender[j] = kr
      K.kinds[#K.kinds + 1] = kr
    end
    return kr
  end

  function R.KeptClear()
    local rows, kinds = K.rows, K.kinds
    for i = #rows, 1, -1 do rows[i] = nil end
    for i = #kinds, 1, -1 do kinds[i] = nil end
    for s in pairs(K.want) do K.want[s] = nil end
    -- (The list saved is the record's now: let go, never emptied.)
    K.saved = nil
    R.keptN = 0
  end

  -- The rows as they now stand, into a list for the close to save.
  function R.KeptSaved()
    local rows, saved = K.rows, {}
    for i = 1, #rows do saved[i] = rows[i].rec end
    K.saved = saved
    R.keptN = #rows
  end

  -- The first look of a visit (R.Look): which letters are kept.
  function R.KeptBegin(mails, count, total)
    R.KeptClear()
    if not MemoryEnabled() then return end
    K.saved = KEPT_NONE
    if total <= count then return end
    local snapshot = StoredSnapshot()
    if type(snapshot) ~= "table" then return end
    local now = time()
    local cands = {}
    local old = snapshot.kept
    if type(old) == "table" then
      for i = 1, #old do
        if Valid(old[i], now) then cands[#cands + 1] = old[i] end
      end
    end
    local seen = snapshot.mails
    if type(seen) == "table" and not snapshot.keptOff then
      for i = 1, #seen do
        local mail = seen[i]
        if DoneLetter(mail, now) then
          local kind = mail.kind
          cands[#cands + 1] = { s = mail.sender, j = mail.subject, e = tonumber(mail.expires),
            r = (mail.reply == true) or nil, i = mail.icon or nil,
            k = (kind and kind ~= "other") and kind or nil }
        end
      end
    end
    if #cands == 0 then return end
    -- How many of each kind, and how many of each the look lists.
    local subjects = {}
    for i = 1, #cands do
      local c = cands[i]
      local kr = KindOf(c.s, c.j)
      kr.n = kr.n + 1
      subjects[c.j] = true
    end
    local unnamed
    local want = K.want
    for i = 1, count do
      local mail = mails[i]
      local s, j = mail.sender, mail.subject
      if s == "" then
        if subjects[j] then
          unnamed = unnamed or {}
          unnamed[j] = (unnamed[j] or 0) + 1
        end
      else
        local bySender = want[s]
        local kr = bySender and bySender[j]
        if kr then kr.last = kr.last + 1 end
      end
    end
    -- Of each kind, the oldest past what the look lists.
    table.sort(cands, ByOldest)
    local kept = {}
    for i = 1, #cands do
      local c = cands[i]
      local kr = want[c.s][c.j]
      if kr.took < kr.n - kr.last - (unnamed and unnamed[c.j] or 0) then
        kr.took = kr.took + 1
        kept[#kept + 1] = c
      end
    end
    if #kept == 0 then return end
    table.sort(kept, ByNewest)
    for i = #kept, R.KEPT_MAX + 1, -1 do kept[i] = nil end
    K.saved = kept
    local rows = K.rows
    for i = 1, #kept do
      local e = kept[i]
      rows[i] = { src = "kept", kind = e.k or "other", sender = e.s, subject = e.j, expires = e.e,
        reply = e.r == true, icon = e.i or "Interface\\Icons\\INV_Letter_02", money = 0, cod = 0, items = 0,
        read = true, days = 0, hay = false, rec = e, kr = want[e.s][e.j] }
    end
    R.keptN = #rows
    Tell()
  end

  -- A later look of the visit (R.Look): a kind listed more lets go of as
  -- many of its newest; the whole box listed, of every one.
  function R.KeptLook(mails, count, total)
    local rows = K.rows
    if total <= count then
      R.KeptClear()
      K.saved = KEPT_NONE
      Tell()
      return
    end
    local kinds, want = K.kinds, K.want
    for i = 1, #kinds do kinds[i].now = 0 end
    for i = 1, count do
      local mail = mails[i]
      local bySender = want[mail.sender]
      local kr = bySender and bySender[mail.subject]
      if kr then kr.now = kr.now + 1 end
    end
    local gone = false
    for i = 1, #kinds do
      local kr = kinds[i]
      local more = kr.now - kr.last
      kr.last = kr.now
      local r = 1
      while more > 0 and r <= #rows do
        if rows[r].kr == kr then
          table.remove(rows, r)
          more = more - 1
          gone = true
        else
          r = r + 1
        end
      end
    end
    if gone then
      R.KeptSaved()
      Tell()
    end
  end

  -- now, more (the game's count of the mail it holds back) -> the rows,
  -- newest first, their time left as of `now` (days), those past their
  -- date let go; none while Mail Memory is off, or while they and the
  -- remembered rows (R.Rows) would claim more than `more`: then some are
  -- no longer true and nothing says which. Read, never written, by the
  -- Mail tab.
  function R.Kept(now, more)
    local rows = K.rows
    if rows[1] == nil or not MemoryEnabled() then return NONE end
    local gone = false
    for i = #rows, 1, -1 do
      local row = rows[i]
      local left = row.expires - now
      if left <= 0 then
        table.remove(rows, i)
        gone = true
      else
        row.days = left / 86400
      end
    end
    if gone then R.KeptSaved() end
    if rows[1] == nil then return NONE end
    local claimed = #rows
    local others = st.rows
    for i = 1, #others do
      local o = others[i]
      if o.expires > now then claimed = claimed + (o.tally and (o.n0 or 0) or 1) end
    end
    if claimed > (tonumber(more) or 0) then return NONE end
    return rows
  end

  -- The kinds kept, sender -> subject -> its record, for the Mail tab's
  -- walk to count what it lists into (`seen`); nil while none is kept.
  function R.KeptKinds()
    if R.keptN <= 0 then return nil end
    return K.want
  end

  -- The close (PersistOnClose): the list onto the record about to be
  -- saved, and whether a delete went so lately that the record may still
  -- hold its letter.
  function R.KeptSave(snapshot)
    local list = K.saved
    if list == nil then
      local old = StoredSnapshot()
      list = type(old) == "table" and old.kept or nil
    end
    snapshot.kept = (type(list) == "table" and list[1] ~= nil) and list or nil
    local S = ns.MailService
    local at = S and tonumber(S.deleteAt)
    local t = type(GetTime) == "function" and GetTime() or nil
    snapshot.keptOff = (at and t and t - at < R.KEPT_SETTLE) and true or nil
  end

  -- A visit with Mail Memory off: the list goes.
  function R.KeptForget()
    local snapshot = StoredSnapshot()
    if type(snapshot) == "table" and snapshot.kept ~= nil then snapshot.kept = nil end
  end
end

-- For the minimap tooltip's "arrived" section: what the notifications named,
-- newest first, as { label = outcome in its tone, item = name }; the tone
-- inked for the tooltip, which stays dark in Light mode. At most `most`
-- (nil: all), and how many there are in all.
function MM.PendingSummary(most)
  local realm, name = Me()
  local watch = WatchFor(realm, name, false)
  -- What has arrived: a sale on its way is not yet (MM.OnItsWay).
  local pending = LivePending(watch, nil, true)
  local R = Rules()
  local A = MM.Auctions
  local out = {}
  -- s43: first the auctions that ended since, unheard, one line an item
  -- ("AH Ended", "Runecloth Belt × 4": Arrivals.Ended), as Mail Memory
  -- lists them; `grouped`, how many of them those lines stand for past one
  -- each (MM.MailboxSummary's count of lines left out).
  local snap = StoredSnapshot()
  local now = time()
  local g = Arrivals.Ended(watch, pending, snap and tonumber(snap.seenAt) or 0, now, true)
  local grouped = 0
  if g then
    local label = (R and R.OutcomeSender("ended", "tooltip")) or L["MEMORY_FROM_AH"]
    for k = 1, g.n do
      local id, n = g.ids[k], g.cnt[k] or 1
      if not most or #out < most then
        local item = (id and id > 0 and ns.Helpers.SearchItemName(id)) or L["MEMORY_NEW_UNOPENED"]
        if n > 1 then item = item .. " " .. L("ROWS_REM_TIMES", n) end
        out[#out + 1] = { label = label, item = item }
      end
      grouped = grouped + n - 1
    end
  end
  local skip = g and g.skip
  for i = #pending, 1, -1 do
    if most and #out >= most then break end
    local p = pending[i]
    if not (skip and skip[p]) then
      local item = (A and A.Name(p)) or p.item or ""
      if item ~= "" and (tonumber(p.n) or 1) > 1 then item = item .. " (" .. p.n .. ")" end
      out[#out + 1] = { label = (R and R.OutcomeSender(p.k, "tooltip")) or L["MEMORY_FROM_AH"], item = item }
    end
  end
  return out, LivePendingCount(watch, now, snap and tonumber(snap.seenAt) or 0, true), grouped
end

-------------------------------------------------------------
-- 3c. Characters
--
-- Who has a box worth looking at -- the one being played, and any other
-- whose box held mail, has mail on the way, or has a warning -- and the
-- picker that lists them. One picker for both windows: it opens under the
-- button that asked for it, lists names in class colour with their counts in
-- a column, marks the box on screen, and closes on a pick or a click
-- anywhere else.
--
-- A right-click hides a character (section 2b). It does not vanish: it drops
-- under "Hidden (N)" at the foot of the list, which unfolds to show it greyed
-- with Show beside it -- the undo, one click away, in the list it left.
-------------------------------------------------------------

local PICK_ROW_H = 20
local PICK_MAX = 14

-- all -> the characters the picker offers, and the ones it would offer but
-- the player hid. Everything else about a hidden character is as it was.
local function SwitchChoices(all)
  all = all or MM.Characters()
  local out, hidden = {}, {}
  for i = 1, #all do
    local st = all[i]
    if st.me or MM.HasMail(st) or st.warn then
      if st.hidden then hidden[#hidden + 1] = st else out[#out + 1] = st end
    end
  end
  return out, hidden
end

-- Whether there is another character's box to look at, and how many more
-- there would be but for the ones the player hid. `all` is an
-- MM.Characters() list the caller has already built, where it has one.
--
-- Without `all` it is answered straight off the saved roots, by the rule
-- SwitchChoices applies to MM.Characters (MM.HasMail, or a warning), and
-- builds nothing: the Mail tab asks it on every paint, the mailbox's close
-- among them, just after the list was let go.
do
  -- Whether that character's box would be offered (SwitchChoices): mail in
  -- its record still waiting (Holds), mail the notices named, mail come
  -- uncounted, or a box unopened long enough to warn of (Status). Mail
  -- going soon is waiting mail, so it is in the first.
  local function Offered(realm, name, now)
    local snap = SnapshotFor(realm, name)
    local mails = snap and snap.mails
    if mails then
      for i = 1, #mails do
        if Holds(mails[i], now) then return true end
      end
    end
    -- Mail the server held past what its last visit listed (Status).
    if Unlisted(snap, now) > 0 then return true end
    -- Mail sent it from another character since its last visit (Status).
    if MM.SentSince(realm, name, snap and snap.seenAt or nil, now) > 0 then return true end
    local watch = WatchFor(realm, name, false)
    if not watch then return false end
    -- (s43: and its auctions that ended since, MM.Owned.Ended; another
    -- character's, never the one being played's here.)
    if LivePendingCount(watch, now, snap and tonumber(snap.seenAt) or 0, false) > 0 then return true end
    if Uncounted(watch, snap and snap.seenAt or nil, now, false) ~= 0 then return true end
    local since = watch.newAt
    if watch.auctionAt and (not since or watch.auctionAt < since) then since = watch.auctionAt end
    return (since and now - since >= UNSEEN_WARN and now - since < UNSEEN_STOP) and true or false
  end

  -- One root's characters (mailMemory, then mailWatch's not in it, as
  -- MM.Characters adds them once each), other than this one: whether one
  -- shown is offered, and how many hidden are, added to `hiddenN`.
  local function Scan(root, skip, myRealm, myName, hiddenSet, now, hiddenN)
    if type(root) ~= "table" then return false, hiddenN end
    for realm, byRealm in pairs(root) do
      if type(byRealm) == "table" then
        local skipRealm = type(skip) == "table" and skip[realm] or nil
        for name in pairs(byRealm) do
          if not (realm == myRealm and name == myName)
              and not (type(skipRealm) == "table" and skipRealm[name] ~= nil) then
            if InHiddenSet(hiddenSet, realm, name) then
              if Offered(realm, name, now) then hiddenN = hiddenN + 1 end
            elseif Offered(realm, name, now) then
              return true, hiddenN
            end
          end
        end
      end
    end
    return false, hiddenN
  end

  -- How many hidden characters would be offered, whatever else is.
  local function CountHidden(root, skip, myRealm, myName, hiddenSet, now, hiddenN)
    if type(root) ~= "table" or not hiddenSet then return hiddenN end
    for realm, names in pairs(hiddenSet) do
      local byRealm = type(names) == "table" and root[realm] or nil
      if type(byRealm) == "table" then
        local skipRealm = type(skip) == "table" and skip[realm] or nil
        for name in pairs(names) do
          if byRealm[name] ~= nil and names[name] and not (realm == myRealm and name == myName)
              and not (type(skipRealm) == "table" and skipRealm[name] ~= nil)
              and Offered(realm, name, now) then
            hiddenN = hiddenN + 1
          end
        end
      end
    end
    return hiddenN
  end

  function MM.HasOthers(all)
    if not MemoryEnabled() then return false, 0 end
    if all then
      local choices, hidden = SwitchChoices(all)
      for i = 1, #choices do
        if not choices[i].me then return true, #hidden end
      end
      return false, #hidden
    end
    local get = ns.Store and ns.Store.Get
    local memory = get and get("mailMemory")
    local watches = get and get("mailWatch")
    local myRealm, myName = Me()
    local hiddenSet = HiddenSet(false)
    local now = time()
    local found, hiddenN = Scan(memory, nil, myRealm, myName, hiddenSet, now, 0)
    if not found then found, hiddenN = Scan(watches, memory, myRealm, myName, hiddenSet, now, hiddenN) end
    if not found then return false, hiddenN end
    -- One is offered: the hidden counted again whole, since the scan
    -- stopped at the first.
    hiddenN = CountHidden(memory, nil, myRealm, myName, hiddenSet, now, 0)
    hiddenN = CountHidden(watches, memory, myRealm, myName, hiddenSet, now, hiddenN)
    return true, hiddenN
  end
end

-- realm, name -> what the picker says of that character: its count of mail
-- (the whole box, with what is known to be on the way), whether it warns, the
-- warning's words, and whether more came than the count holds (Status's
-- `uncounted`; MM.CountText says them together).
function MM.CountFor(realm, name)
  local myRealm, myName = Me()
  local st = Status(realm or myRealm, name or myName, time())
  return st.count, st.warn, WarningText(st, time()), st.uncounted
end

-- realm, name -> a box's whole count, for the list that heads it (Mail
-- Memory's top, another box's plate on the Mail tab): the tally's `box`, as
-- the Mail tab's Inbox counts its own -- every mail in the record still in
-- date, read or not, holding anything or not; the mail unlisted, as the
-- server counted it; the auctions noted since, one each, and the mail sent
-- it since its last visit (MM.SentSince). Only mail past its date is left
-- out: the server has returned or deleted it. And whether more came than it
-- holds (the tally's `more`; MM.CountText says them together).
function MM.BoxCount(realm, name)
  local t = MM.Tally(realm, name)
  return t.box, t.more
end

-- The foot of the list, standing for the characters the player hid: one
-- shared marker, told apart from a character by `foot`.
local PICK_FOOT = { foot = true }

-- The characters in the order the list offers them (Options > General >
-- Characters: Character order, MailboxUI.GetCharacterOrder), the one being
-- played always first. Warnings first is MM.Characters' own order, and is
-- that list itself; the others are a copy of it, sorted once and kept
-- until MM.Characters makes a new list (its own rule: a write, the minute
-- turning) or the order changes. Every other reader of MM.Characters keeps
-- its order. The comparators are made once, here.
do
  local memo = { list = {}, from = false, order = false }
  -- Last played, for the build under way: each character's login time
  -- (Recipients' altMeta, as Manage Recipients' Played column reads it),
  -- false where none is recorded.
  local played = {}

  -- x, y: a key each, nil where the character has none (after the others);
  -- `less`: whether x lists first. Ties by name, then realm (ByName).
  local function By(a, b, x, y, less)
    if x ~= y then
      if not x then return false end
      if not y then return true end
      if less then return x < y end
      return x > y
    end
    return ByName(a, b)
  end

  local ORDERS = {
    expiring = function(a, b)
      if a.me ~= b.me then return a.me end
      return By(a, b, a.held, b.held, true)
    end,
    mail = function(a, b)
      if a.me ~= b.me then return a.me end
      return By(a, b, a.count, b.count, false)
    end,
    name = function(a, b)
      if a.me ~= b.me then return a.me end
      return ByName(a, b)
    end,
    played = function(a, b)
      if a.me ~= b.me then return a.me end
      return By(a, b, played[a] or nil, played[b] or nil, false)
    end,
    -- Warnings first while Warn about is Deleted: the characters it warns
    -- of (MM.Warns), then by name and realm, as MM.Characters' own sort.
    deleted = function(a, b)
      if a.me ~= b.me then return a.me end
      local x, y = MM.Warns(a, "deleted"), MM.Warns(b, "deleted")
      if x ~= y then return x end
      return ByName(a, b)
    end,
  }

  function MM.CharactersInOrder()
    local all = MM.Characters()
    local UI = ns.MailboxUI
    local order = UI and type(UI.GetCharacterOrder) == "function" and UI.GetCharacterOrder() or "warnings"
    -- Warnings first under Deleted: the warnings it gives lead
    -- (ORDERS.deleted). (Until 2.1 Warn about's Off sorted it by name; a
    -- player on Off had it written as Name once: Postbox.lua,
    -- SettleWarnSwitches.)
    if order == "warnings" and UI and type(UI.GetMemoryWarn) == "function" and UI.GetMemoryWarn() == "deleted" then
      order = "deleted"
    end
    local sortBy = ORDERS[order]
    if not sortBy then return all end
    local list = memo.list
    if memo.from == all and memo.order == order then return list end
    for i = #list, #all + 1, -1 do list[i] = nil end
    for i = 1, #all do list[i] = all[i] end
    if order == "played" then
      for st in pairs(played) do played[st] = nil end
      local R = ns.Recipients
      local metaOf = type(R) == "table" and type(R.AltMeta) == "function" and R.AltMeta or nil
      for i = 1, #all do
        local st = all[i]
        local key = metaOf and RecipientOf(st.realm, st.name)
        local meta = key and metaOf(key)
        played[st] = type(meta) == "table" and tonumber(meta.lastSeen) or false
      end
    end
    table.sort(list, sortBy)
    memo.from, memo.order = all, order
    return list
  end
end

-- The list's entries, read afresh -- a hide or a show moves a character
-- from one half to the other: the characters it offers, then, while any are
-- hidden, the foot that folds them away and, unfolded, the hidden ones under
-- it by name. The offset stays inside what is left.
local function LoadPicker(list)
  local choices, hidden = SwitchChoices(MM.CharactersInOrder())
  table.sort(hidden, ByName)
  list.choices, list.hidden = choices, hidden
  local entries = {}
  for i = 1, #choices do entries[#entries + 1] = choices[i] end
  if #hidden > 0 then
    entries[#entries + 1] = PICK_FOOT
    if list.showHidden then
      for i = 1, #hidden do entries[#entries + 1] = hidden[i] end
    end
  end
  list.entries = entries
  list.offset = math.max(0, math.min(list.offset or 0, #entries - PICK_MAX))
end

-- A row's tooltip: whose it is and what it has to say, then the gesture the
-- row cannot show by itself -- the Mail tab's rows teach theirs the same way.
-- The character being played has no gesture, so it says something only when
-- it has something to say.
local function PickerTip(row)
  local kind = row.kind
  if kind == "character" and row.isMe and not row.reason then
    GameTooltip:Hide()
    return
  end
  local T = ns.Theme
  T.TipBegin(row)
  if kind == "foot" then
    T.TipTitle(L["HIDDEN_TITLE"])
    T.TipLine(ns.Summary(L["HIDDEN_DESC"]))
  else
    T.TipTitle(MM.ClassName(row.realm, row.charName, nil, "tooltip"))
    if kind == "hidden" then
      T.TipHint(L["PICKER_SHOW_TIP"])
    else
      -- The reason the character is listed is a warning: mail about to
      -- expire, or unseen too long.
      if row.reason then T.TipLine(T.TipTone("warning", row.reason)) end
      if not row.isMe then T.TipHint(L["PICKER_HIDE_HINT"]) end
    end
  end
  GameTooltip:Show()
end

-- The list is drawn as the house's menus are (Lib/UI/Dropdown.lua): its rows
-- PICK_PAD in from the card's edges, the count PICK_GUTTER in from the
-- row's right edge, the crest at the menus' art size, and the row under the pointer in
-- the menus' hover wash (MenuColors.hover, which the palette recolours in
-- place), painted as it is entered so it follows the look. The crest is 18
-- in the 20-unit row, a unit of air above and below it.
local PICK_PAD, PICK_GUTTER, PICK_CREST = 4, 8, 18
-- The chosen row's marker, a bar PICK_BAR wide at the row's left edge, and
-- the crest's place on every row, PICK_LEAD in: straight after the bar's
-- place, a unit clear of it, as the Inbox plate's cap stands a unit in
-- from the plate's edge (MM.NewPickCell). The foot's words start there too.
MM.PICK_BAR = 2
MM.PICK_LEAD = MM.PICK_BAR + 1
-- From a row's icon to its name: close, as a label stands by its icon.
MM.PICK_GAP = 3

local function PaintPickHover(texture)
  -- A look with a hover of its own for a menu's row lays it (the Blizzard
  -- style's, the game's menu highlight).
  local lit = ns.Theme.MenuHover
  if lit and lit(texture) then return end
  local shared = ns.Core and ns.Core.UI and ns.Core.UI.Theme
  local h = shared and shared.MenuColors and shared.MenuColors.hover
  if h then
    texture:SetColorTexture(h[1], h[2], h[3], h[4] or 1)
  else
    texture:SetColorTexture(0.90, 0.78, 0.30, 0.18)
  end
end

local function PaintPicker(list)
  local T = ns.Theme
  local entries = list.entries or {}
  local cur = list.current
  local first = list.offset + 1
  local shown = math.min(#entries, PICK_MAX)
  local nameW, countW, footW = 0, 0, 0
  for i = 1, shown do
    local st = entries[first + i - 1]
    local row = list.rows[i]
    if not row then
      row = CreateFrame("Button", nil, list)
      row:SetHeight(PICK_ROW_H)
      row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      row.Hover = row:CreateTexture(nil, "BACKGROUND")
      row.Hover:SetAllPoints()
      row.Hover:Hide()
      -- The box on screen wears the one mark every list and menu gives a
      -- chosen row: an accent wash over the row and an accent bar at its
      -- left edge (its name keeps its class colour, which says whose it
      -- is); the row under the pointer, the lighter neutral wash alone.
      row.Wash = row:CreateTexture(nil, "BACKGROUND", nil, 1)
      row.Wash:SetAllPoints()
      row.Wash:SetTexture("Interface\\AddOns\\Postbox\\Media\\white8x8.tga")
      row.Wash:Hide()
      row.Bar = row:CreateTexture(nil, "ARTWORK")
      row.Bar:SetWidth(MM.PICK_BAR)
      row.Bar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
      row.Bar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
      row.Bar:SetTexture("Interface\\AddOns\\Postbox\\Media\\white8x8.tga")
      -- The hairline over the foot: the names above it are offered, the ones
      -- below it are not. Neutral, the row's width, as a menu's rule is.
      row.Rule = row:CreateTexture(nil, "ARTWORK")
      row.Rule:SetHeight(1)
      row.Rule:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
      row.Rule:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
      ns.Theme.FillChrome(row.Rule, 0.12)
      row.Rule:Hide()
      row.Crest = row:CreateTexture(nil, "ARTWORK")
      row.Crest:SetSize(PICK_CREST, PICK_CREST)
      row.Crest:SetPoint("LEFT", row, "LEFT", MM.PICK_LEAD, 0)
      row.Name = T.CreateText(row, "value")
      row.Name:SetJustifyH("LEFT")
      row.Name:SetWordWrap(false)
      row.Count = T.CreateText(row, "secondary")
      row.Count:SetPoint("RIGHT", row, "RIGHT", -PICK_GUTTER, 0)
      row.Count:SetJustifyH("RIGHT")
      row:SetScript("OnEnter", function(self)
        PaintPickHover(self.Hover)
        self.Hover:Show()
        PickerTip(self)
      end)
      row:SetScript("OnLeave", function(self)
        self.Hover:Hide()
        GameTooltip:Hide()
      end)
      -- A left click on a character picks it. A right click hides it, and it
      -- drops under the foot, unfolded, so where it went is on screen and so
      -- is the way back. A click on the foot folds or unfolds it; one on a
      -- hidden character shows it again. The list stays up for all three.
      row:SetScript("OnClick", function(self, button)
        local kind = self.kind
        if kind == "character" and button ~= "RightButton" then
          local pick = list.onPick
          list:Hide()
          if pick then pick(self.realm, self.charName, self.isMe) end
          return
        end
        if kind == "foot" then
          list.showHidden = not list.showHidden
        elseif kind == "hidden" then
          MM.SetHidden(self.realm, self.charName, false)
          list.dirty = true
        elseif not self.isMe then
          MM.SetHidden(self.realm, self.charName, true)
          list.dirty = true
          list.showHidden = true
        else
          return
        end
        LoadPicker(list)
        PaintPicker(list)
        -- The row under the pointer may stand for another entry now.
        if self:IsShown() and self:IsMouseOver() then PickerTip(self) else GameTooltip:Hide() end
      end)
      list.rows[i] = row
    end

    row.Name:ClearAllPoints()
    row.Name:SetWidth(0)
    local current = false
    if st.foot then
      row.kind = "foot"
      row.realm, row.charName, row.isMe, row.reason = nil, nil, false, nil
      row.Crest:Hide()
      row.Rule:Show()
      row.Name:SetPoint("LEFT", row, "LEFT", MM.PICK_LEAD, 0)
      row.Name:SetText(string.format(L["PICKER_HIDDEN"], #(list.hidden or {})))
      -- Brighter while unfolded: its state rises in colour, not alpha alone.
      T.SetColor(row.Name, list.showHidden and "textPrimary" or "textSecondary")
      row.Name:SetAlpha(1)
      row.Count:SetText("")
      footW = math.max(footW, row.Name:GetStringWidth() or 0)
    else
      row.kind = st.hidden and "hidden" or "character"
      row.realm, row.charName, row.isMe = st.realm, st.name, st.me
      row.reason = (not st.hidden) and st.text or nil
      row.Rule:Hide()
      -- With None, no crest: the name starts where the crest did.
      if MM.PaintClassIcon(row.Crest, st.realm, st.name, PICK_CREST, st.hidden and "muted" or nil) then
        row.Crest:Show()
        row.Name:SetPoint("LEFT", row.Crest, "RIGHT", MM.PICK_GAP, 0)
      else
        row.Crest:Hide()
        row.Name:SetPoint("LEFT", row, "LEFT", MM.PICK_LEAD, 0)
      end
      if st.hidden then
        -- A step back: no class colour, the name in the disabled grey (at
        -- full strength: a text dimmed by its alpha reads on whatever it
        -- lets through), a crest without its hue and faded -- and Show
        -- beside it at full strength, the one thing on the row to do.
        row.Crest:SetDesaturated(true)
        row.Crest:SetAlpha(0.5)
        T.SetColor(row.Name, "textDisabled")
        row.Name:SetAlpha(1)
        row.Name:SetText(st.label)
        row.Count:SetText(L["PICKER_SHOW"])
      else
        row.Crest:SetDesaturated(false)
        row.Crest:SetAlpha(1)
        T.SetColor(row.Name, "textPrimary")
        row.Name:SetAlpha(1)
        row.Name:SetText(MM.ClassName(st.realm, st.name))
        if st.me then
          -- The character being played, always first: the way back to its
          -- own box, said in words where the others have their counts.
          row.Count:SetText(L["PICKER_THIS_CHARACTER"])
        else
          local count = MM.MailsText(st.count, st.uncounted)
          row.Count:SetText(st.warn and T.Colorize("warning", count) or count)
        end
      end
      -- A hairline under it, between this character and the others.
      local above = first + i - 2 >= 1 and entries[first + i - 2] or nil
      row.Rule:SetShown(above ~= nil and above.me == true and not st.hidden)
      nameW = math.max(nameW, row.Name:GetStringWidth() or 0)
      countW = math.max(countW, row.Count:GetStringWidth() or 0)
      current = (cur == nil and st.me) or (cur ~= nil and cur.realm == st.realm and cur.name == st.name)
    end
    if current and T.GetAccentTone then
      local r, g, b = T.GetAccent()
      row.Wash:SetVertexColor(r, g, b, 0.14)
      r, g, b = T.GetAccentTone("mark")
      row.Bar:SetVertexColor(r, g, b, 0.9)
    end
    row.Wash:SetShown(current and true or false)
    row.Bar:SetShown(current and true or false)
    -- A look with a mark of its own for the chosen row (the Blizzard style's).
    if T.PickChosen then T.PickChosen(row, current) end
  end
  -- A row no longer needed keeps no hover wash for the next time it is.
  for i = shown + 1, #list.rows do
    list.rows[i].Hover:Hide()
    list.rows[i]:Hide()
  end

  -- The row's width: its contents with the gutters; the card's, the rows
  -- and the padding either side, as a menu's. With None, no crest's room.
  local inner = MM.PICK_LEAD
  local crest = MM.Icons.Off() and 0 or (PICK_CREST + MM.PICK_GAP)
  local width = inner + crest + math.ceil(nameW) + 20 + math.ceil(countW) + PICK_GUTTER
  width = math.max(width, inner + math.ceil(footW) + PICK_GUTTER)
  for i = 1, shown do
    local row = list.rows[i]
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", list, "TOPLEFT", PICK_PAD, -PICK_PAD - (i - 1) * PICK_ROW_H)
    row:SetWidth(width)
    row.Name:SetWidth(math.ceil(row.kind == "foot" and footW or nameW) + 2)
    row:Show()
  end
  list:SetSize(width + 2 * PICK_PAD, 2 * PICK_PAD + shown * PICK_ROW_H)
end
-- An open list painted again where it stands (MM.Icons.Changed).
MM.RepaintPicker = PaintPicker

-- The open list, if any, read again and painted: its characters in the
-- order just chosen (MailboxUI.SetCharacterOrder).
function MM.ReloadPicker()
  local list = MM._picker
  if not (list and list:IsShown()) then return end
  LoadPicker(list)
  PaintPicker(list)
end

-- anchor -> the character list that hangs from `anchor`, made the first
-- time it opens there. Each button the list opens from has its own, a child
-- of that button as a menu is of the button it opens from (Lib/UI/
-- Dropdown.lua), so it wears what that window's menus wear: the house card
-- with the popups' opacity floor under it (a menu is never see-through,
-- whatever the window's opacity), and the skins' pass from the button, which
-- dresses it as they dress that window's menus. Above the window by the
-- menus' margin, at the window's own scale.
local function NewPickList(anchor)
  local T = ns.Theme
  local list = CreateFrame("Frame", nil, anchor, "BackdropTemplate")
  list.__pbPopupAlways = true
  T.ApplyCard(list)
  list:SetFrameStrata("FULLSCREEN_DIALOG")
  list:SetClampedToScreen(true)
  list:EnableMouse(true)
  list:EnableMouseWheel(true)
  list.rows = {}
  list.anchor = anchor
  -- Closes on any click outside it -- the list and the button that opened
  -- it excepted, so that button's own click can close it. No full-screen
  -- catcher frame: one swallowed the very click that chose a character.
  -- Its button holds its lit look while it is open (MM.PaintPickIcon).
  list:SetScript("OnShow", function(self)
    self:RegisterEvent("GLOBAL_MOUSE_DOWN")
    MM.PaintPickIcon(self.anchor)
  end)
  list:SetScript("OnHide", function(self)
    -- An unroll under way lands first (Dropdown.Land), as a menu's does.
    ns.Core.UI.Dropdown.Land(self)
    self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
    -- Put away with its button (a row stepping aside, the window closing),
    -- it stays closed when the button comes back.
    if self:IsShown() then self:Hide() end
    MM.PaintPickIcon(self.anchor)
    -- A hide or a show made while the list was up repaints everything that
    -- lists characters now, once: until the list closes, the button it
    -- hangs from has to stay where it is.
    if self.dirty then
      self.dirty = false
      MM.HiddenChanged()
    end
  end)
  list:SetScript("OnEvent", function(self)
    if self:IsMouseOver() or self.anchor:IsMouseOver() then return end
    -- When, so a click that closed it here and then reaches a way in
    -- (the minimap icon, the addon menu) reads as the second click of a
    -- toggle, not as a request to open it again (MM.Toggle).
    self.closedAt = type(GetTime) == "function" and GetTime() or nil
    self:Hide()
  end)
  -- Past PICK_MAX names the wheel moves the list a name at a time.
  list:SetScript("OnMouseWheel", function(self, delta)
    local most = math.max(0, #(self.entries or {}) - PICK_MAX)
    local offset = math.max(0, math.min(most, self.offset - delta))
    if offset ~= self.offset then
      self.offset = offset
      PaintPicker(self)
    end
  end)
  anchor.__pbPickList = list
  -- One Escape closes it before the window (Helpers.RegisterEscPopup);
  -- after its own OnShow and OnHide, which are set above.
  ns.Core.UI.Helpers.RegisterEscPopup(list)
  -- The skins' pass, from the button: they walk a frame's children.
  if ns.Skin and ns.Skin.Refresh then pcall(ns.Skin.Refresh, anchor) end
  -- A new frame starts SHOWN, so the Show below would not fire OnShow and
  -- the click-away would never be registered on the first open.
  list:Hide()
  return list
end

-- anchor, current, onPick -> the character list under `anchor`. `current` is
-- the box on screen ({ realm, name }, or nil for the one being played);
-- onPick(realm, name, isMe) answers a pick. A second click on the same
-- anchor closes it; one list is open at a time (MM._picker, the last).
function MM.OpenPicker(anchor, current, onPick)
  local open, list = MM._picker, anchor.__pbPickList
  if open and open:IsShown() then
    open:Hide()
    if open == list then return end
  end
  list = list or NewPickList(anchor)
  MM._picker = list
  list.onPick, list.current = onPick, current
  list.offset = 0
  -- The hidden characters folded away -- unless the box on screen is one of
  -- them, when the mark that says which box it is has to be seen.
  list.showHidden = current ~= nil and MM.IsHidden(current.realm, current.name)
  LoadPicker(list)
  PaintPicker(list)
  -- Hanging from the button's left edge and growing right, as a menu opens
  -- from what was clicked, the menus' gap under it -- out past the window's
  -- edge where it must; it is clamped to the screen, not the window.
  list:ClearAllPoints()
  list:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
  list:SetFrameLevel((ns.Theme.LevelOf(anchor) or 0) + 40)
  list:Show()
  -- Laid out whole, placed and shown: it unrolls as every menu does
  -- (Dropdown.Unroll; a wheel turn or a row's click mid-way, which sizes
  -- it again, lands it whole).
  ns.Core.UI.Dropdown.Unroll(list)
  -- The button's own tooltip would stand over the list's first rows: it
  -- goes with the click that opened it, and its OnEnter says nothing while
  -- the list is open (MM.PickerOpen); the next time the pointer comes onto
  -- the button after the list has closed, it is said again.
  if GameTooltip:IsOwned(anchor) then GameTooltip:Hide() end
end

-- anchor -> whether the character list hanging from it is open.
function MM.PickerOpen(anchor)
  local list = anchor and anchor.__pbPickList
  return list ~= nil and list:IsShown()
end

function MM.ClosePicker()
  local list = MM._picker
  if not list then return end
  list:Hide()
  -- Its unroll lands even where the hide raised no OnHide (its window
  -- already hidden), as a menu's does (Dropdown's CloseList).
  ns.Core.UI.Dropdown.Land(list)
end

-------------------------------------------------------------
-- 3d. What a box shows
--
-- The rows for one character's box, narrowed by a search; or, searching every
-- character, each character's matches under a heading with its name. Sorted
-- as the box has them (newest first) or with the soonest to expire first.
-------------------------------------------------------------

local function Fold(text) return ns.Helpers.Lower(text) end

-- One matcher for every list a search narrows, by the rule every list's
-- search follows (Helpers.SearchHaystack): the sender as written, the sender
-- as the row shows it (an auction outcome, "AH Sold"), the subject, and the
-- name of every item the mail holds, from the IDs its record keeps
-- (Helpers.SearchItemName: the client's item cache; names are never saved).
--
-- The folded text is kept per mail table (`searchText`, section 1): a search
-- of every box used to colour, uncolour and fold every remembered mail on
-- every keystroke. Text built while an item's name was not loaded yet is
-- built again once names have arrived (`searchMissed`, the fill it missed
-- one at).
local hayNames = {}
local function Matches(mail, query)
  local H = ns.Helpers
  local hay = searchText[mail]
  local missed = searchMissed[mail]
  if not hay or (missed and missed ~= H.SearchNamesFilled()) then
    local R = Rules()
    local outcome = R and R.OutcomeSender and mail.kind and R.OutcomeSender(mail.kind) or nil
    local items, n, miss = mail.it, 0, false
    if type(items) == "table" then
      -- Pairs of item ID and count.
      for k = 1, #items, 2 do
        local name = H.SearchItemName(items[k])
        if name then
          n = n + 1
          hayNames[n] = name
        else
          miss = true
        end
      end
    end
    hay = H.SearchHaystack(mail.sender, outcome, mail.subject, hayNames, n)
    for j = n, 1, -1 do hayNames[j] = nil end
    -- Kept only once the row rules could name the outcome.
    if R then
      searchText[mail] = hay
      searchMissed[mail] = miss and H.SearchNamesFilled() or nil
    end
  end
  return H.SearchFinds(hay, query)
end
MM.Fold = Fold

-- The order "expiry": the soonest to go first, and what has already gone
-- last. One comparator for every sort, made once; `Order.now` is the moment
-- the order is taken at, set before each sort. The mails are sorted in
-- `Order.list`, kept for it, and handed on from there, so a refresh makes no
-- table and no function for its order ("mailbox" is the box's own, and
-- sorts nothing).
local Order = { now = 0, list = {} }
function Order.ByExpiry(a, b)
  local now = Order.now
  local ea, eb = tonumber(a.expires) or 0, tonumber(b.expires) or 0
  local ga, gb = ea <= now, eb <= now
  if ga ~= gb then return gb end
  if ea ~= eb then return ea < eb end
  return (a.subject or "") < (b.subject or "")
end
-- "expirylast", the order turned round (a sort row clicked again): the
-- most time left first, its ties turned with it. What has already gone
-- stays last: it is no longer in the box to expire.
function Order.ByExpiryLast(a, b)
  local now = Order.now
  local ea, eb = tonumber(a.expires) or 0, tonumber(b.expires) or 0
  local ga, gb = ea <= now, eb <= now
  if ga ~= gb then return gb end
  if ea ~= eb then return ea > eb end
  return (a.subject or "") > (b.subject or "")
end
-- The orders that shape the record here: the two by expiry, and "oldest",
-- the box's order read backwards (no comparison made).
Order.BY = { expiry = Order.ByExpiry, expirylast = Order.ByExpiryLast }
Order.SHAPED = { expiry = true, expirylast = true, oldest = true }

-- Appends to `rows` the first `n` mails of Order.list in `order` (one of
-- Order.SHAPED; nil is "expiry"), each through `copy` where one is given,
-- and empties the list for the next.
function Order.Append(rows, n, now, copy, order)
  local list = Order.list
  -- Nothing past the n given: a sort that threw part-way left its mails.
  for i = #list, n + 1, -1 do list[i] = nil end
  local by = Order.BY[order or "expiry"]
  if by and n > 1 then
    Order.now = now
    table.sort(list, by)
  end
  local at, back = #rows, order == "oldest"
  for i = 1, n do
    local mail = list[back and (n + 1 - i) or i]
    rows[at + i] = copy and copy(mail) or mail
  end
  for i = 1, n do list[i] = nil end
end

-- A mail of this visit's look, as a list may keep it: the next capture fills
-- that look's tables again (section 1), and a list built from them must go on
-- showing what it was built from.
local function Frozen(mail)
  local copy = {}
  for key, value in pairs(mail) do copy[key] = value end
  -- Its list of items is refilled in place too.
  local items = mail.it
  if type(items) == "table" then
    local list = {}
    for k = 1, #items do list[k] = items[k] end
    copy.it = list
  end
  return copy
end

-- A visit that ended without either close event reaching this module
-- stranded `live`: settle it now exactly as the close handler would,
-- carrying marks made against the prior record across the late persist.
local function HealLive()
  local state = MailboxState()
  if not live or (state and state.mailboxOpen) then return end
  local prior = StoredSnapshot()
  local priorMark = prior and prior.newSince and prior.newFrom or nil
  local priorMarked = prior and prior.newSince == true
  if closedAt == 0 then closedAt = time() end
  PersistOnClose()
  local healed = StoredSnapshot()
  if healed and priorMarked then
    healed.newSince = true
    healed.newFrom = priorMark
  end
end

local function SnapshotOf(realm, name)
  local myRealm, myName = Me()
  if realm == myRealm and name == myName then return live or StoredSnapshot() end
  return SnapshotFor(realm, name)
end

-- The mail Postbox sent another of the player's characters since its last
-- visit (MM.SentRowsInto), gathered here on its way into a list: one table
-- for every list, emptied as it is read.
local sentScratch = {}

-- s39 f99. mail, now -> whether a remembered mail's time ran out since its
-- box was seen: the record says when it goes, and that is past. The rule
-- the row's time cell follows (ExpiryText); never an arrival, a line of
-- the list's own or the mail sent the box since.
function MM.IsGone(mail, now)
  -- (Nor a row of the rest the box held back, MM.Rest: none is past its date.)
  if mail.pending or mail.sent or mail.header or mail.note or mail.rem then return false end
  return (tonumber(mail.expires) or 0) <= now
end

-- Mail past its date, at the foot of its box's rows under a line of its
-- own, "Expired since its last visit (7)", in whatever order the rest is:
-- none of it waits any more, so it never stands among mail that does. The
-- line is a heading of the box (header, its realm and name, as MM.SentNotes'
-- is), drawn as words with a hairline over it (`gone`); one per record,
-- kept while the record is (weakly keyed), its words made again only when
-- its count moves. Listed until that character's next visit.
do
  local heads = setmetatable({}, { __mode = "k" })
  local scratch = {}

  -- head, n -> the line's words for n mails, made only when n moved.
  function MM.GoneLabel(head, n)
    if head.n ~= n then
      head.n = n
      head.label = string.format(L["MEMORY_EXPIRED_SINCE"], n)
    end
  end

  -- rows, from, now, realm, name, snapshot -> rows[from..] with the mail
  -- past its date moved, in its order, under its line at the end, in place;
  -- how many moved. One table for every list, emptied as it is read.
  function MM.GoneTail(rows, from, now, realm, name, snapshot)
    if not snapshot then return 0 end
    local n, k, w = #rows, 0, from - 1
    for i = from, n do
      local row = rows[i]
      if MM.IsGone(row, now) then
        k = k + 1
        scratch[k] = row
      else
        w = w + 1
        rows[w] = row
      end
    end
    if k == 0 then return 0 end
    local head = heads[snapshot]
    if not head then
      head = { header = true, note = true, gone = true, realm = realm, name = name, label = "", n = false }
      heads[snapshot] = head
    end
    MM.GoneLabel(head, k)
    rows[w + 1] = head
    for i = 1, k do
      rows[w + 1 + i] = scratch[i]
      scratch[i] = nil
    end
    return k
  end
end

-- rows, realm, name, snapshot, now, query, order -> rows with the mail sent
-- that character since its last visit at their top, under their heading
-- and over the box's own line (MM.SentNotes), each through the search as
-- the box's own mail goes; and how many. In the box's order, newest first
-- ("oldest": the other way round); they have no expiry to sort by. `rows`
-- is the list RowsFor made for this call, moved down in place.
-- `footSeen`: the list's own foot says when the box was seen (the Mail
-- Memory window's, MM.SeenText), so while no search is on (the foot then
-- says what the search found) the line says nothing: a plain divider
-- stands in its place over the rest of the box, and with nothing under the
-- sent mail, nothing does. The Mail tab's view of the box has no such foot.
local function SentBlock(rows, realm, name, snapshot, now, query, order, footSeen)
  local sc = sentScratch
  local n = MM.SentRowsInto(sc, realm, name, snapshot and snapshot.seenAt or nil, now, order == "oldest")
  local k = 0
  for i = 1, n do
    local row = sc[i]
    sc[i] = nil
    if query == "" or Matches(row, query) then
      k = k + 1
      sc[k] = row
    end
  end
  if k == 0 then return rows, 0 end
  local head, line, rule = MM.SentNotes(realm, name)
  local m = #rows
  if footSeen and query == "" then
    line = (m > 0) and rule or nil
  else
    line.label = MM.SeenText(snapshot, true)
  end
  local shift = line and k + 2 or k + 1
  for i = m, 1, -1 do rows[i + shift] = rows[i] end
  rows[1] = head
  for i = 1, k do
    rows[i + 1] = sc[i]
    sc[i] = nil
  end
  if line then rows[k + 2] = line end
  return rows, k
end

-- Every character's matches, each under a heading with its name. A hidden
-- character is not searched: the search of every box browses the other
-- characters, and the player took that one out of them. The mail sent
-- another character since its last visit is searched with its box, and
-- listed first under its heading (SentBlock's order).
local function SearchAll(query, now, order, all)
  local rows, characters = {}, 0
  all = all or MM.Characters()
  -- In an order of its own (Order.SHAPED) each box's matches are gathered
  -- in Order.list and put in it there, under the box's heading.
  local byExpiry, list = Order.SHAPED[order], Order.list
  for i = 1, #all do
    local st = all[i]
    local snap = (not st.hidden) and SnapshotOf(st.realm, st.name) or nil
    local mails = snap and snap.mails
    local copy = (snap ~= nil and snap == live) and Frozen or nil
    local found = 0
    local headed = false
    local start = #rows + 1
    if not st.hidden and not st.me and (st.sent or 0) > 0 then
      local sc = sentScratch
      local n = MM.SentRowsInto(sc, st.realm, st.name, snap and snap.seenAt or nil, now, order == "oldest")
      for j = 1, n do
        local row = sc[j]
        sc[j] = nil
        if Matches(row, query) then
          if not headed then
            headed = true
            characters = characters + 1
            rows[#rows + 1] = { header = true, realm = st.realm, name = st.name,
              label = MM.ClassName(st.realm, st.name) }
          end
          rows[#rows + 1] = row
        end
      end
    end
    for j = 1, mails and #mails or 0 do
      local mail = mails[j]
      if Matches(mail, query) then
        if found == 0 and not headed then
          characters = characters + 1
          rows[#rows + 1] = { header = true, realm = st.realm, name = st.name,
            label = MM.ClassName(st.realm, st.name) }
        end
        found = found + 1
        if byExpiry then
          list[found] = mail
        else
          rows[#rows + 1] = copy and copy(mail) or mail
        end
      end
    end
    if byExpiry and found > 0 then Order.Append(rows, found, now, copy, order) end
    -- s39 f99: its mail past its date under its own line (MM.GoneTail).
    if found > 0 and not copy then MM.GoneTail(rows, start, now, st.realm, st.name, snap) end
  end
  return rows, characters
end

-- snapshot -> arrived, from: whether mail is known to have landed since this
-- character's snapshot, and who from, where the client says. Three
-- independent detectors, ANY suffices, each sound on its own:
--
--   1. The arrival watch's stored mark (the pending-mail event, guarded).
--   2. The flag FLIP: HasNewMail() is "unread mail exists", so its value
--      proves nothing -- but false at close and true now can only mean an
--      arrival in between.
--   3. The sender-triple CHANGE: the latest-unread-senders line the
--      client keeps reshuffles whenever mail lands, including while
--      logged out; the snapshot remembers what it said at close.
--
-- A mailbox visit replaces the record and re-baselines all three. Only the
-- character being played can be asked, and only away from a mailbox (at one,
-- the live look holds the mail itself). Mail Memory's rows and the minimap
-- tooltip both ask here: the tooltip used to read the stored mark alone, and
-- told a character back after days away "nothing waiting" over mail that had
-- landed while it was logged out.
-- The answer alone, with no list of senders made (Arrived); ArrivedSince
-- adds who from.
-- s44: and second, whether the three said mail came but the sales on their
-- way are all they can be (MM.SalesExplain): no arrival then, and the
-- game's flag that is up is theirs (the minimap icon's Mail waiting here).
-- A sale is heard at once and its gold can be collected an hour later, but
-- the game raises its new-mail signals around the sale itself: its unread
-- flag, its pending-mail event, the auction house in its latest-senders
-- line. Mail from anyone else still shows at once, by its sender.
local function Arrived(snapshot)
  EnsureBaseline(snapshot)
  local state = MailboxState()
  local away = not (state and state.mailboxOpen)
  local flagNow = away and MM.ReadMailFlags() == true
  local tripleNow = away and SenderTriple() or nil
  -- s42 ah2: but a line emptied while the unread flag is down is the
  -- unread mail opened elsewhere (another computer, or Postbox off), not
  -- mail come. Asked only once the line has moved. (s42 R02: and on a
  -- record that says so, MM.Stale, any line while the flag is down: the
  -- "?" and "arrived" never stand on one reading.)
  local arrived = snapshot.newSince == true
    or (flagNow and snapshot.baseNew == false)
    or (tripleNow ~= nil and snapshot.baseFrom ~= nil and tripleNow ~= snapshot.baseFrom
      and not ((tripleNow == "" or snapshot.staleAt ~= nil) and MM.ReadMailFlags() == false))
  -- (Not where an auction's mail is counted since the visit, LivePendingCount:
  -- an expiry, a cancel, a win, a purchase, or a sale's gold landed. That is
  -- mail come, and they can be its.)
  local sales = false
  if arrived and away then
    local realm, name = Me()
    local watch, now = WatchFor(realm, name, false), time()
    if MM.SalesExplain(watch, snapshot, now)
        and LivePendingCount(watch, now, tonumber(snapshot.seenAt) or 0, true) == 0 then
      arrived, sales = false, true
    end
  end
  -- s33 mmcount. A sale noted whose gold has landed since the visit (its
  -- notice set no mark: MM.OnItsWay).
  if not arrived and away then
    local realm, name = Me()
    local watch = WatchFor(realm, name, false)
    local pending = watch and type(watch.pending) == "table" and watch.pending or nil
    if pending then
      local now, seenAt = time(), tonumber(snapshot.seenAt) or 0
      for i = #pending, 1, -1 do
        local e = pending[i]
        local lands = e.k == "sold" and (e.gl or (tonumber(e.t) or 0) + MM.SALE_LANDS) or tonumber(e.lt)
        -- s43: an auction noted as ended (A.NoteEnded), by its end's hour.
        if not lands and e.k == "ended" then lands = (tonumber(e.te) or 0) + MM.SALE_LANDS end
        if lands and lands <= now and lands > seenAt then
          arrived = true
          break
        end
      end
    end
    -- s43: an auction that ended since, counted as it is read (MM.Owned.Ended).
    if not arrived and watch and watch.endsX
        and MM.Owned.Ended(watch, tonumber(snapshot.seenAt) or 0, time(), true) > 0 then
      arrived = true
    end
  end
  return arrived and true or false, sales and not arrived
end

local function ArrivedSince(snapshot)
  if not snapshot then return false, nil end
  local arrived = Arrived(snapshot)
  local from = snapshot.newFrom
  if arrived and not from then from = SendersList() end
  return arrived, from
end

-- s42 R02. Mail opened somewhere else: on another computer, or with Postbox
-- off. The record of the character being played still holds unread mail
-- (in date) and its close left the game's unread flag up, but the flag now
-- reads down: some of that mail was opened since, and the record's number
-- may be out of date, most likely too high. One saved time on the record
-- when first seen (`staleAt`), so it stands if new mail raises the flag
-- again later; the next visit writes a new record without it. The counts
-- say "N?" while it stands (MM.Tally's `stale`, MM.CountText) and one line
-- says why (MEMORY_STALE_WHY); s42 T03: hidden, not cleared, while a new
-- arrival is announced (MM.Tally), back once it is quieted.
-- Read once a login, where the login's own flag check reads the flags
-- (section 5, once the client has settled its mail state): never during
-- the settle, nor on a drop around an auction house notice (the flag can
-- read down and up again then; MinimapButton's held drop), which a reading
-- at any later moment could take for this. Mail cannot be opened elsewhere
-- while this character is logged in here, so the login is where it shows.
-- Only this character: the flag answers for the one being played.
MM.Stale = {}
-- snap (the stored record), flag (MM.ReadMailFlags' first value), now ->
-- whether the record is out of date now; marks it so the first time.
function MM.Stale.Check(snap, flag, now)
  if type(snap) ~= "table" then return false end
  if snap.staleAt then return true end
  if snap.baseNew ~= true or flag ~= false then return false end
  local mails = type(snap.mails) == "table" and snap.mails or nil
  for i = 1, mails and #mails or 0 do
    local mail = mails[i]
    local expires = tonumber(mail.expires)
    if not mail.read and not (expires and expires > 0 and expires <= now) then
      snap.staleAt = now
      CharactersChanged()
      return true
    end
  end
  return false
end

-- s42 T03. snap (the stored record, marked) -> whether its "?" stands aside
-- now: while an arrival is announced -- arrived since the visit (Arrived)
-- and New mail not quieted (MM.Quieted), as the minimap icon's New mail
-- reads it -- the number reads as for any arrival ("249+", MM.Tally) and
-- the line saying why is not shown; once it is quieted, the "?" and its
-- line come back. The mark itself stays: only a visit clears it. Asked
-- only on a marked record, so no other reading pays for it.
function MM.Stale.Aside(snap)
  return Arrived(snap) and not MM.Quieted()
end

-- [realm, name[, now]] -> the tally of that character's box (Status), the
-- character being played by default: one table, filled again on each call,
-- so a caller reads what it needs before it asks again. Every count shown
-- for a box is one of its fields, so no two places can add a box up
-- differently.
--
-- The character being played is read as it stands: at a mailbox, this
-- visit's look, and nothing noted since the visit before on top of it (the
-- look holds that mail); away from one, its record, and `more` also where
-- an arrival is drawn that no count can hold (Arrivals.Unnamed: the row
-- that says only "arrived", by the three detectors of Arrived). s42 R02:
-- `more` is "?" instead where the record's number may be out of date
-- (MM.Stale), on a count above 0: every reader of `more` says it so.
do
  local TALLY = {}

  function MM.Tally(realm, name, now)
    local myRealm, myName = Me()
    realm, name = realm or myRealm, name or myName
    now = now or time()
    local me = (realm == myRealm and name == myName)
    -- A look a missed close left behind is the record now (HealLive).
    if me then HealLive() end
    local state = MailboxState()
    local look = me and live or nil
    local t = Status(realm, name, now, look, TALLY)
    if look then
      t.more = false
    elseif me and not (state and state.mailboxOpen) then
      local snapshot = StoredSnapshot()
      if snapshot then
        if snapshot.staleAt and t.count > 0 and not MM.Stale.Aside(snapshot) then
          -- s42 R02: "?", the record's number may be out of date (MM.Stale),
          -- in `more`'s place: more or fewer, so it wins over a "+" -- but
          -- not while an arrival is announced (s42 T03, MM.Stale.Aside).
          t.more = "?"
        elseif not t.more then
          local arrived, from = ArrivedSince(snapshot)
          if arrived then
            local named = LivePendingCount(WatchFor(realm, name, false), now, tonumber(snapshot.seenAt) or 0, true) > 0
              or (t.sent or 0) > 0
              or (t.returning or 0) > 0
            t.more = Arrivals.Unnamed(true, from, snapshot, named) > 0
            -- (f205: mail came that nothing named, MM.WHY.)
            if t.more then t.moreWhy = MM.WHY.ARRIVED end
          end
        end
      end
    end
    return t
  end

  -- The mail of the character being played while its mailbox is open, for
  -- the minimap icon, which reads the others from MM.Characters: this
  -- visit's look as the tally counts it, so the icon and its tooltip agree
  -- through a visit. Two numbers from the one reading: the mail waiting
  -- (`collect`: unread, or still holding gold, items or a C.O.D., and the
  -- mail the server holds past the list; never Done mail), which decides
  -- the icon's kinds, then the whole box (`count`: that and the Done mail
  -- kept), the icon's number. Nil away from a mailbox or before the first
  -- look, where the list's own entry stands.
  function MM.LiveCount()
    if not live then return nil end
    local t = MM.Tally()
    -- Still this visit's look (not one just settled as the record).
    if not live then return nil end
    return t.collect, t.count
  end
end

-- Whether mail has come to the character being played since its mailbox
-- was last opened, by the same three detectors (Arrived): the minimap
-- icon's New since last visit. False at a mailbox, where that visit is
-- under way; nil where it cannot be said -- Mail Memory off, or no visit
-- recorded for this character yet. Makes nothing.
-- s44: second, whether the sales on their way are all that raised the
-- game's flag (Arrived): its unread flag then says no mail waiting here.
function MM.NewSinceVisit()
  if not MemoryEnabled() then return nil end
  local state = MailboxState()
  if state and state.mailboxOpen then return false end
  local snapshot = StoredSnapshot()
  if not snapshot then return nil end
  return Arrived(snapshot)
end

-- Quiet: the minimap icon's Alt-click settles its mail without a visit
-- (MinimapButton, Evaluate): from any kind above Nothing waiting (s43
-- f176), the icon then wears Nothing waiting's look, as if no mail were
-- waiting anywhere, until more mail comes for this character or another
-- (MM.QuietAll). Nothing is
-- marked read and nothing is sent to the server: one saved time on this
-- character's watch (`quietAt`, with the latest-senders line as it stood,
-- `quietFrom`), compared whenever the icon reads, with no timer of its own.
-- It survives a /reload, and a short logout or character switch (the watch
-- is saved, per character); a login an hour or more after this character
-- was left ends it (MM.QuietLogin), as mail that came meanwhile can leave
-- no trace. Else it ends at the next mailbox visit (_SettleWatch) or once
-- more mail comes, as Postbox learns of it:
--   * a pending-mail event that is not a noted sale's gold landing
--     (`lastNewAt`, written by MM._NoteSignal while a quiet stands), nor
--     one the sales on their way can be (s44, MM.SalesExplain);
--   * a new sender in the latest-senders line (one that changes as a
--     noted sale's gold lands, or with only the auction house new while
--     sales are on their way, is taken in instead: that mail was heard);
--   * an auction house note after the quiet: an expiry, a cancel, a win or
--     a purchase at once, a sale once its gold lands (MM.SaleLands),
--     whether it was heard before the quiet (s45) or after it, but not
--     where its gold joins a mail there already (2g, `j`) (the icon's one
--     landing timer is armed while quiet: MinimapButton's Evaluate);
--   * notes let go past the list's cap since the quiet;
--   * the other characters' mail to collect rising above the lowest it has
--     been since the quiet, a sale's gold landing for one of them included
--     (`quietAlts`, MM.QuietAll).
-- With Remember mailboxes off there is no quiet: New mail is the game's
-- flag alone then.
do
  local function MyWatch(create)
    local realm, name = Me()
    return WatchFor(realm, name, create)
  end

  -- on -> whether it was done: quiet New mail now, or (false) show it as
  -- new again.
  function MM.Quiet(on)
    if not MemoryEnabled() then return false end
    local watch = MyWatch(on and true or false)
    if not watch then return not on end
    if on then
      watch.quietAt, watch.quietFrom, watch.lastNewAt = time(), SenderTriple(), nil
    else
      watch.quietAt, watch.quietFrom, watch.lastNewAt = nil, nil, nil
    end
    -- The other characters' floor is taken at the icon's next reading
    -- (MM.QuietAll), which the click makes at once.
    watch.quietAlts = nil
    -- s42 T03: on a record out of date (MM.Stale) the quiet decides "+" or
    -- "?" (MM.Tally), so the window's plate and foot are read again, if
    -- it is showing. Nothing otherwise: no other count reads the quiet.
    local snap = StoredSnapshot()
    if snap and snap.staleAt then MM.Refresh() end
    return true
  end

  -- -> when the quiet began, or nil while there is none (Remember
  -- mailboxes off, none set, or one more mail has ended).
  function MM.QuietAt()
    if not MemoryEnabled() then return nil end
    local watch = MyWatch(false)
    local at = watch and tonumber(watch.quietAt)
    if not at then return nil end
    -- A visit since: settled there (a close that was missed included).
    local snap = StoredSnapshot()
    if snap and (tonumber(snap.seenAt) or 0) > at then return nil end
    if (tonumber(watch.lastNewAt) or 0) > at then return nil end
    local now = time()
    local from = watch.quietFrom
    if from ~= nil then
      local triple = SenderTriple()
      -- (s42 ah2: emptied with the unread flag down is no mail come, Arrived;
      -- s42 R02: any line so on a record out of date, MM.Stale.)
      if (triple == "" or (snap and snap.staleAt ~= nil)) and MM.ReadMailFlags() == false then triple = nil end
      if triple ~= nil and triple ~= from then
        -- (s44: or one only the sales on their way can have moved, no
        -- sender in it new since the quiet, MM.SalesExplain: taken in.)
        if not (MM.SaleLandsNow(now) or MM.SalesExplain(watch, snap, now, from)) then return nil end
        watch.quietFrom = triple
      end
    end
    local pending = watch.pending
    if type(pending) == "table" then
      -- s45: by when each became mail, not when it was heard: a sale made
      -- before the quiet wakes it as its gold lands. (Not one whose gold
      -- joins a mail there already, `j`: no more mail than there was.)
      for i = #pending, 1, -1 do
        local e = pending[i]
        if (tonumber(e.t) or 0) <= at - MM.SALE_LANDS - MM.SALE_QUIET then break end
        -- (s43: an auction noted as ended, A.NoteEnded, by when its mail
        -- counts: its `lt`, else its end's hour.)
        local lands
        if e.k == "sold" then
          lands = MM.SaleLands(e)
        elseif e.k == "ended" then
          lands = tonumber(e.lt) or ((tonumber(e.te) or 0) + MM.SALE_LANDS + MM.Owned.SLACK)
        else
          lands = tonumber(e.lt) or tonumber(e.t) or 0
        end
        if lands > at and lands <= now and not (e.j and MM.MailKnown(e)) then return nil end
      end
    end
    -- s43: an auction of this character's that ended unheard and began to
    -- count since the quiet (MM.Owned.Woke): more mail to collect.
    if watch.endsX and MM.Owned.Woke(watch, snap and tonumber(snap.seenAt) or 0, at, now) then return nil end
    local more = tonumber(watch.pendingMoreAt)
    if more and more > at and more + MM.SALE_LANDS <= now then return nil end
    -- (s45: and the sales let go before the quiet, by the newest's gold.)
    local way = tonumber(watch.pendingMoreWayAt)
    if way and way + MM.SALE_LANDS > at and way + MM.SALE_LANDS <= now then return nil end
    return at
  end

  function MM.Quieted() return MM.QuietAt() ~= nil end

  -- s48. How long away, from logout to login, ends a quiet: an hour, a
  -- sale's gold's own delay (MM.SALE_LANDS), so no quick relog ends one.
  MM.QUIET_AWAY = 3600

  -- At logout (and a /reload, where the game sends it then): while a quiet
  -- stands, when this character was left (`quietLeft`).
  function MM.QuietLeft()
    local watch = MyWatch(false)
    if watch then watch.quietLeft = watch.quietAt and time() or nil end
  end

  -- login: whether the player has just logged in (false: a /reload or a
  -- loading screen, which end nothing). The quiet ends where this character
  -- was away QUIET_AWAY or more; one saved without the time it was left (by
  -- an older build) is counted from when it began.
  function MM.QuietLogin(login)
    local watch = MyWatch(false)
    if not watch then return end
    local left = tonumber(watch.quietLeft) or tonumber(watch.quietAt)
    watch.quietLeft = nil
    if login and left and watch.quietAt and time() - left >= MM.QUIET_AWAY then
      MM.Quiet(false)
      -- The icon is read again, should it have been drawn first.
      CharactersChanged()
    end
  end

  -- A pending-mail event that is new mail (PendingWatch): while a quiet
  -- stands, its time, which ends it.
  function MM._QuietHeard(now)
    local watch = MyWatch(false)
    if watch and watch.quietAt then watch.lastNewAt = now end
  end

  -- s43 f176: the quiet as the minimap icon reads it (Evaluate), every
  -- kind. `sum`: the other characters' mail to collect, not hidden (a sale
  -- of theirs counts once its gold lands, s45; collecting lowers it). The quiet keeps the lowest sum seen since it
  -- began (`quietAlts`; a quiet saved without one, by 2.1, takes the first
  -- it sees) and ends once the sum rises above it: more mail came for
  -- another character. -> whether a quiet stands.
  function MM.QuietAll(sum)
    local watch = MyWatch(false)
    if not watch then return false end
    -- (A visit clears the quiet, _SettleWatch: its floor goes here.)
    local at = watch.quietAt and MM.QuietAt()
    if not at then
      if watch.quietAlts ~= nil then watch.quietAlts = nil end
      return false
    end
    sum = tonumber(sum) or 0
    local low = tonumber(watch.quietAlts)
    if low and sum > low then
      watch.quietAt, watch.quietFrom, watch.lastNewAt, watch.quietAlts = nil, nil, nil, nil
      return false
    end
    if not low or sum < low then watch.quietAlts = sum end
    return true
  end
end

-------------------------------------------------------------
-- 3d'. The rest of a box, in Mail Memory (s41 f113 P02)
--
-- A box bigger than the game lists: after the mails its last visit listed,
-- Mail Memory's list ends as the Mail tab's does, under the Mail tab's own
-- line ("150 more mails · the game lists 100 at a time", ROWS_MORE and
-- ROWS_MORE_WHY), with the auctions Postbox knows are in that rest: the
-- notes the visit never listed (2g, watch.unlisted, A.Settle) and the
-- tallies past the cap (watch.over), newest first, gray, each with Mail
-- Memory's mark (the Mail tab's RV.Quiet, through the row rules), and none
-- naming one mail while they would claim more mail than the box held back
-- (the Mail tab's rule, MM.Remembered's R.Held). Nothing is saved, counted
-- or collected; a click on one does nothing, and its tooltip is the Mail
-- tab's for such a row (RV.RemTip). Away from a mailbox only, in this
-- window only (MM.RowsFor's opts.rest).
--
-- One row a note or tally, kept while it is (weakly keyed) and filled again
-- only when what the rows stand on moved (the list's generation: a watch
-- written, a visit settled, an hour gone by, or another count held back);
-- one line a box, its words made again only when its count or ink moved.
-------------------------------------------------------------
MM.Rest = {}
do
  local Rest = MM.Rest
  local SUBJECT = { sold = "AUCTION_SOLD_MAIL_SUBJECT", bought = "AUCTION_WON_MAIL_SUBJECT",
    canceled = "AUCTION_REMOVED_MAIL_SUBJECT", expired = "AUCTION_EXPIRED_MAIL_SUBJECT" }
  local DOT = " \194\183 "
  local rowOf = setmetatable({}, { __mode = "k" })
  local lineOf = setmetatable({}, { __mode = "k" })
  local keptOf = setmetatable({}, { __mode = "k" })
  -- A tally's "× 265" by its count, in the ink it was made in (RowTexts).
  Rest.times = { n = 0, hex = false }

  local function Newest(x, y) return x.expires > y.expires end

  -- kind, said -> the game's subject for that outcome around `said`.
  local function Subject(kind, said)
    local template = _G[SUBJECT[kind]]
    if type(template) == "string" then
      local ok, text = pcall(string.format, template, said)
      if ok and type(text) == "string" then return text end
    end
    return said
  end

  local function RowFor(key)
    local row = rowOf[key]
    if not row then
      row = { rem = true, tally = false, src = "sold", kind = "sold", ah = true, entry = key,
        sender = "", subject = "", money = 0, cod = 0, paid = false, price = nil, asked = false,
        items = 0, count = false, read = false, stuck = false, icon = false, expires = 0, approx = true,
        n0 = 0, q0 = 0, w = 1, m0 = nil, mails = 0, times = 0, quantity = 0, iconCount = 0, stacks = 0 }
      rowOf[key] = row
    end
    return row
  end

  -- e (a note the visit never listed), now, gen -> its row, or nil for one
  -- that cannot be told or is past its date (the Mail tab's NoteRow).
  function Rest.NoteRow(e, now, gen)
    local kind = e.k
    if not SUBJECT[kind] then return nil end
    local A = MM.Auctions
    local item = A and A.Name(e)
    local t = tonumber(e.t) or 0
    if not item or now - t >= MAIL_LIFE then return nil end
    local row = RowFor(e)
    local n = tonumber(e.n) or 1
    local slots = (kind ~= "sold") and (A.Slots(e) or 1) or 0
    local sum = tonumber(e.m)
    if sum and sum <= 0 then sum = nil end
    row.tally, row.src, row.kind = false, kind, kind
    row.sender = L["MEMORY_FROM_AH"]
    local subject = Subject(kind, (n > 1) and (item .. " (" .. n .. ")") or item)
    if row.subject ~= subject then
      searchText[row] = nil
      row.subject = subject
    end
    -- s44 f196 U13: a sale's gold is what its mail holds (A.NoteNet), else
    -- none; the price it asked is its tooltip's (RV.RemTip).
    row.money = (kind == "sold") and A.NoteNet(e) or 0
    row.asked = (kind == "sold") and sum or false
    row.paid = (kind == "bought") and sum or false
    row.price = (kind == "bought") and sum or nil
    row.items, row.stacks = slots, (slots > 0) and 1 or 0
    row.count = (slots > 0) and n or false
    row.quantity, row.iconCount = (slots > 0) and n or 0, (slots > 0) and n or 0
    row.icon = PendingIcon(e, gen)
    row.expires = t + MAIL_LIFE
    return row
  end

  -- o (a tally past the cap), now, gen -> its row, the whole of it, or nil
  -- (the Mail tab's R.OverRow, by its R.OverItem).
  function Rest.TallyRow(o, now, gen)
    local R = MM.Remembered
    local item = R.OverItem(o, now)
    if not item then return nil end
    local row = RowFor(o)
    local kind = o.k
    local sold = (kind == "sold")
    local n = tonumber(o.n) or 0
    local w = tonumber(o.w) or 1
    if w < 1 then w = 1 end
    row.tally, row.src, row.kind = true, kind, kind
    row.sender = L["MEMORY_FROM_AH"]
    local subject = Subject(kind, item)
    if row.subject ~= subject then
      searchText[row] = nil
      row.subject = subject
    end
    row.money, row.paid, row.price, row.cod = 0, false, nil, 0
    row.items, row.stacks = sold and 0 or 1, sold and 0 or 1
    row.icon = PendingIcon(o, gen)
    row.expires = (tonumber(o.u) or now) + MAIL_LIFE
    row.n0, row.q0, row.w = n, tonumber(o.q) or n, w
    -- (s44 f196 U13: no gold, as the Mail tab's R.OverRow.)
    row.m0 = nil
    row.mails, row.times = n, row.q0
    return row
  end

  -- realm, name, hidden (the mail the box held back), now -> its rows as
  -- they stand under the line, newest first, in one table kept for the
  -- box: the same table, unfilled again, while nothing they stand on moved.
  function Rest.Rows(realm, name, hidden, now)
    local watch = WatchFor(realm, name, false)
    if not watch then return nil end
    local kept = keptOf[watch]
    if not kept then
      kept = { gen = false, hidden = false, hour = false, all = {}, out = {} }
      keptOf[watch] = kept
    end
    local hour = math.floor(now / 3600)
    local posts = MM.PostsGen and MM.PostsGen() or 0
    if kept.gen == charactersGen and kept.hidden == hidden and kept.hour == hour and kept.posts == posts then
      return kept.out
    end
    kept.gen, kept.hidden, kept.hour, kept.posts = charactersGen, hidden, hour, posts
    local all, out = kept.all, kept.out
    for i = #all, 1, -1 do all[i] = nil end
    for i = #out, 1, -1 do out[i] = nil end
    local known = type(watch.unlisted) == "table" and watch.unlisted or nil
    for i = 1, known and #known or 0 do all[#all + 1] = Rest.NoteRow(known[i], now, posts) end
    local over = type(watch.over) == "table" and watch.over or nil
    for i = 1, over and #over or 0 do all[#all + 1] = Rest.TallyRow(over[i], now, posts) end
    if #all == 0 then return out end
    table.sort(all, Newest)
    -- What stands under a line of `hidden` mails: the Mail tab's rule.
    local held = MM.Remembered.Held(all, hidden)
    for i = 1, #held do
      local row = held[i]
      if row.tally then
        -- Its figures as R.Show left them: the count on its icon, the
        -- times where the slots stand (RowTexts).
        row.count = (row.quantity or 0) > 0 and row.quantity or false
      end
      out[#out + 1] = row
    end
    return out
  end

  -- snapshot, n, grounded -> the line over the rest: the Mail tab's words,
  -- the reason in the quiet ink; in one ink where a look grounds the line.
  function Rest.Line(snapshot, n)
    local line = lineOf[snapshot]
    if not line then
      line = { note = true, restLine = true, label = "", plain = "", n = false, hex = false }
      lineOf[snapshot] = line
    end
    local T = ns.Theme
    local hex = T.InkHex("textSecondary", T.ROW)
    if line.n ~= n or line.hex ~= hex then
      line.n, line.hex = n, hex
      local words, why = ns.Plural("ROWS_MORE", n), L["ROWS_MORE_WHY"]
      line.label = words .. "|cff" .. hex .. DOT .. why .. "|r"
      line.plain = words .. DOT .. why
    end
    return line
  end

  -- rows, realm, name, snapshot, hidden, query, now -> the line and the
  -- rows appended to `rows` (with a search, only the rows it finds, and the
  -- line only over some); how many rows.
  function Rest.Into(rows, realm, name, snapshot, hidden, query, now)
    local list = Rest.Rows(realm, name, hidden, now)
    local n = list and #list or 0
    if query == "" then
      rows[#rows + 1] = Rest.Line(snapshot, hidden)
      for i = 1, n do rows[#rows + 1] = list[i] end
      return n
    end
    local at, found = #rows + 1, 0
    for i = 1, n do
      local row = list[i]
      if Matches(row, query) then
        found = found + 1
        rows[at + found] = row
      end
    end
    if found > 0 then rows[at] = Rest.Line(snapshot, hidden) end
    return found
  end
end

-- realm, name, opts -> rows, info. `realm`/`name` nil for the character
-- being played. opts.query: the search, folded ("" for none); opts.all:
-- search every character's box; opts.sort: "expiry" for the soonest first,
-- "expirylast" for the latest first, "oldest" for the box's order turned;
-- opts.characters: an MM.Characters() list already built for this refresh;
-- opts.footSeen: the list's foot says when the box was seen (SentBlock).
-- info: realm, name, me, snapshot, total (mails in the snapshot), hidden
-- (in the box but past the record's cap), box (the whole box, the tally's,
-- whatever the search) and more (more came than it holds), matched,
-- onCharacters, sent (the mail sent another
-- character since its last visit listed at the top, SentBlock).
function MM.RowsFor(realm, name, opts)
  opts = opts or {}
  local myRealm, myName = Me()
  realm, name = realm or myRealm, name or myName
  local me = (realm == myRealm and name == myName)
  local now = time()
  local state = MailboxState()
  if me then HealLive() end
  local snapshot = SnapshotOf(realm, name)

  -- Mail known to have arrived after the snapshot (ArrivedSince). Only the
  -- character being played can be asked; another's watch says the rest.
  local arrived, from = false, nil
  if snapshot and me then arrived, from = ArrivedSince(snapshot) end

  -- At a mailbox the live look already holds what arrived: rows for it
  -- would list those mails twice.
  local atBox = me and state and state.mailboxOpen
  -- Mail sent it since, counted (MM.SentSince): an arrival it explains.
  local sentMe = me and not atBox and MM.SentSince(realm, name, snapshot and snapshot.seenAt or nil, now) > 0
  local rows = atBox and {} or PendingRows(WatchFor(realm, name, false), arrived, from, snapshot,
    (opts.query or "") ~= "", sentMe, me)
  -- The record after the arrivals: as the box has it, or sorted in
  -- Order.list on its way (the arrivals stay first either way).
  local mails = snapshot and snapshot.mails
  local count = mails and #mails or 0
  if Order.SHAPED[opts.sort] then
    local list = Order.list
    for i = 1, count do list[i] = mails[i] end
    Order.Append(rows, count, now, nil, opts.sort)
  else
    for i = 1, count do rows[#rows + 1] = mails[i] end
  end

  local info = { realm = realm, name = name, me = me, snapshot = snapshot, total = count, sent = 0 }
  -- The foot's "+N more": what the counts call unlisted (Unlisted), gone
  -- with them once the look is as old as mail lives.
  info.hidden = Unlisted(snapshot, now)
  -- The mail sent the box since its last visit, which the box holds too
  -- (MM.SentSince), listed at the top below; the character being played's
  -- as well, away from a mailbox (at one, the look lists it).
  local sentN = atBox and 0 or MM.SentSince(realm, name, snapshot and snapshot.seenAt or nil, now)
  -- The box's count, and whether more came than it holds: the tally's, as
  -- every other place reads them (MM.Tally), not the rows drawn here. An
  -- auction noted is one each; a row that says only "arrived" is "and more".
  local tally = MM.Tally(realm, name, now)
  -- (s42 R02: `more` "?" where that number may be out of date, MM.Stale.)
  info.box, info.more = tally.box, tally.more
  -- s39 f99: what still waits there (the tally's `collect`), for a line
  -- that asks to log in only while something does.
  info.collect = tally.collect
  -- s40 L01: the sales still on their way there (the tally's `onWay`, in no
  -- count) and when the first one's gold lands (MM.FirstLanding), for the
  -- line under a box that holds nothing else to collect.
  info.onWay = tonumber(tally.onWay) or 0
  info.wayAt = info.onWay > 0 and MM.FirstLanding(WatchFor(realm, name, false), now) or nil

  local query = opts.query or ""
  if query ~= "" then
    if opts.all then
      rows, info.onCharacters = SearchAll(query, now, opts.sort, opts.characters)
      local matched = 0
      for i = 1, #rows do if not rows[i].header then matched = matched + 1 end end
      info.matched = matched
    else
      local kept = {}
      for i = 1, #rows do
        if Matches(rows[i], query) then kept[#kept + 1] = rows[i] end
      end
      rows = kept
      info.matched = #rows
    end
  end
  -- s41 f113 P02: a box bigger than the game listed ends, in this window, as
  -- the Mail tab's list does: its line, and the auctions known to be in the
  -- rest (MM.Rest), before the mail past its date (below). Away from a
  -- mailbox: there this character's box is the visit's own look, and the
  -- Mail tab lists the rest itself.
  if opts.rest and (info.hidden or 0) > 0 and not atBox and not (query ~= "" and opts.all) then
    local found = MM.Rest.Into(rows, realm, name, snapshot, info.hidden, query, now)
    if info.matched then info.matched = info.matched + found end
  end
  -- s39 f99: the mail past its date at the foot, under its own line
  -- (MM.GoneTail; a search of every box does it under each box's heading).
  -- This visit's look holds only mail the server still lists.
  if not (query ~= "" and opts.all) and not (live and snapshot == live) then
    MM.GoneTail(rows, 1, now, realm, name, snapshot)
  end
  -- The sent mail over the box (SentBlock), but in a search of every box,
  -- which lists it under each box's heading (SearchAll). `info.sent`: how
  -- many it lists.
  if sentN > 0 and not (query ~= "" and opts.all) then
    rows, info.sent = SentBlock(rows, realm, name, snapshot, now, query, opts.sort, opts.footSeen)
    if info.matched then info.matched = info.matched + info.sent end
  end
  -- This character's box at a mailbox is this visit's look (SearchAll makes
  -- its own copies).
  if live and snapshot == live and not (query ~= "" and opts.all) then
    for i = 1, #rows do rows[i] = Frozen(rows[i]) end
  end
  return rows, info
end

-- rows, i, info -> the realm and name of the box row i of MM.RowsFor's list
-- came from, MM.FillRow's `realm` and `name`: the box shown, or in a search
-- of every box the box whose heading the row is under. A binder asks once,
-- for the first row it binds, and takes each heading's as it passes it --
-- so the list carries nothing extra and a bind builds nothing.
function MM.RowRealm(rows, i, info)
  if info and info.onCharacters and rows then
    for k = i, 1, -1 do
      local row = rows[k]
      if row and row.header then return row.realm, row.name end
    end
  end
  return info and info.realm or nil, info and info.name or nil
end

-- The arrange mode's Preview mail (CollectTab.lua, "Preview mail") as rows
-- of this kind: the Mail tab's sample set, each mail as a snapshot would
-- have remembered it. Made once per set; read, never written, by the rows.
-- `order` "expiry": the same rows, the soonest to go first -- a second list,
-- sorted once per set; likewise each order of Order.SHAPED.
function MM.PreviewRows(order)
  local CT = ns.CollectTab
  local mails = CT and CT.PreviewMails and CT.PreviewMails() or {}
  local gen = CT and CT.PreviewGen and CT.PreviewGen() or 0
  local kept = MM._previewRows
  if not (kept and kept.gen == gen) then
    local now = time()
    local rows = {}
    for i = 1, #mails do
      local m = mails[i]
      local first = m.items[1]
      -- Its items as a capture lists them (section 1): id and count in turn.
      local list, n = nil, 0
      for k = 1, #m.items do
        local item = m.items[k]
        if item.id then
          list = list or {}
          list[n + 1], list[n + 2] = item.id, tonumber(item.count) or 1
          n = n + 2
        end
      end
      rows[i] = {
        sender = m.sender, subject = m.subject, money = m.money, cod = m.cod, paid = m.price,
        items = #m.items, expires = now + math.floor(m.days * 86400), read = m.read,
        kind = m.kind, icon = m.icon, link = first and first.link or nil, id = first and first.id or nil,
        stuck = false, it = list, back = (m.fate == "back"),
      }
    end
    kept = { gen = gen, rows = rows }
    MM._previewRows = kept
  end
  if not Order.SHAPED[order] then return kept.rows end
  local shaped = kept.shaped
  if not shaped then
    shaped = {}
    kept.shaped = shaped
  end
  local sorted = shaped[order]
  if not sorted then
    sorted = {}
    local list, rows = Order.list, kept.rows
    for i = 1, #rows do list[i] = rows[i] end
    Order.Append(sorted, #rows, time(), nil, order)
    shaped[order] = sorted
  end
  return sorted
end

function MM.PreviewRelease()
  MM._previewRows = nil
end

-- snapshot -> "Last seen 27 min ago." or the words for none / an empty box.
-- `sentAbove`: the mail sent the box since stands over it (MM.RowsFor), and
-- an empty box was empty then.
function MM.SeenText(snapshot, sentAbove)
  if not snapshot then return L["MEMORY_EMPTY"] end
  if #(snapshot.mails or {}) == 0 then
    return string.format(L[sentAbove and "MEMORY_ASOF_EMPTY_THEN" or "MEMORY_ASOF_EMPTY"], AgeText(snapshot.seenAt))
  end
  return string.format(L["MEMORY_LASTSEEN"], AgeText(snapshot.seenAt))
end

-- snapshot -> just the age, "27 min ago".
function MM.AgeText(snapshot)
  return snapshot and AgeText(snapshot.seenAt) or ""
end

-------------------------------------------------------------
-- 3e. The window
--
-- Mail Memory: what the boxes held, for when there is no mailbox to open. A
-- Blizzard window template (skins re-point or strip it), the addon's frame
-- theme, Escape to close, and a themed card whose children both host skins
-- can find. Laid out as the Mail tab is: whose box on the left of the top
-- row, the character picker and the search at its right, the list, and a
-- quiet line at the foot saying when the box was seen.
-------------------------------------------------------------

local HEADER_Y = -28
local HEADER_H = 22
local SEARCH_W = 150

local Refresh

local function SearchQuery(frame)
  local box = frame.SearchBox
  local text = box and box:GetText() or ""
  return Fold((text:match("^%s*(.-)%s*$")))
end

-- Whose box: one control for both windows, the Mail tab's top row and this
-- one's. The plate that names the box on screen -- the Mail tab's Inbox, or
-- another character's name and count in its class colour; here, always the
-- name -- wears the crest of that box as its left end, a portrait cap: the
-- crest square, edge to edge inside the plate's ring, as tall as the ring
-- leaves room for, and the caption centred in the rest. One button, one
-- state, one click: the picker (MM.NewPickCell) lies over the whole plate,
-- lights it whole under the pointer, and is the plate's click. A click on
-- the plate while it is the lit one -- the list it names is the one on
-- screen -- opens the character list; while it is not, it is the plate's
-- own click (the way back to that Inbox), and the next opens the list, as
-- a click on the lit History clock is its way back. Right-click, while
-- another character's box is on screen, goes back to this character's own.
MM.PLATE_MAX = 160
-- The letters of a name the plate keeps however narrow it has to go.
-- Three: with the class colour and the crest beside them they tell a
-- roster's characters apart, where two letters too often do not; a name no
-- longer than that is never cut at all.
MM.PLATE_LETTERS = 3

-- The crest's quiet cue that it opens something: a step dimmer at rest,
-- whole under the pointer and while its list is open. Solid either way: a
-- cap that faded would let the window's ground through it. A class icon
-- worn in its class colour (MM.Icons.Apply, the cap's __pbTint*) keeps it,
-- dimmed the same step.
function MM.PaintPickIcon(zone)
  local icon = zone and zone.Icon
  if not icon then return end
  local list = zone.__pbPickList
  local lit = (zone.__pbOver or (list ~= nil and list:IsShown())) and true or false
  local tr, tg, tb = icon.__pbTintR or 1, icon.__pbTintG or 1, icon.__pbTintB or 1
  if lit == zone.__pbLit and tr == zone.__pbTR and tg == zone.__pbTG and tb == zone.__pbTB then return end
  zone.__pbLit, zone.__pbTR, zone.__pbTG, zone.__pbTB = lit, tr, tg, tb
  local v = lit and 1 or 0.85
  icon:SetVertexColor(v * tr, v * tg, v * tb)
  icon:SetAlpha(1)
end

-- texture, atlas, crop -> the atlas on the texture, `crop` of its width
-- and height cut from each edge (0: whole), set as its file and its own
-- coordinates rather than by SetAtlas. Seen in game (2026-11-13): a list's
-- icon that had worn a cell of a sheet (another class icon style) and was
-- then given the crest by SetAtlas came out as a corner of the crest, the
-- old crop still standing, while the cap, set this way, was whole. So no
-- class icon relies on SetAtlas to clear a crop. Where the client cannot
-- say an atlas's coordinates: SetAtlas, the old crop cleared first. Each
-- atlas's place is asked once and kept (the classes' crests: a dozen
-- entries), so a repaint builds nothing.
MM.atlasPlace = {}
function MM.WearAtlas(tex, atlas, crop)
  local place = MM.atlasPlace[atlas]
  if place == nil then
    place = false
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
    local file = info and (info.file or info.filename)
    if file and info.leftTexCoord and info.rightTexCoord and info.topTexCoord and info.bottomTexCoord
        and not (info.tilesHorizontally or info.tilesVertically) then
      place = { file, info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord }
    end
    MM.atlasPlace[atlas] = place
  end
  if place then
    local l, r, t, b = place[2], place[3], place[4], place[5]
    local dx, dy = (r - l) * crop, (b - t) * crop
    tex:SetTexture(place[1])
    tex:SetTexCoord(l + dx, r - dx, t + dy, b - dy)
  else
    tex:SetTexCoord(0, 1, 0, 1)
    tex:SetAtlas(atlas, false)
  end
end

-- texture, atlas -> the crest as the cap wears it: square, its own frame's
-- edge cropped away so the class's picture runs to the cap's edges, as an
-- item's icon is cropped on a row (MM.WearAtlas). Only on a change.
MM.CREST_CROP = 0.08
function MM.SetCrest(tex, atlas)
  if not (tex and atlas) or tex.__pbAtlas == atlas then return end
  tex.__pbAtlas = atlas
  MM.WearAtlas(tex, atlas, MM.CREST_CROP)
end

-- The pointer anywhere on the plate is on the button: the plate lit whole,
-- its wash and caption as under the pointer.
local function PickOver(zone, over)
  zone.__pbOver = over
  local host = zone.host
  if host then
    ns.Theme.SetPlateHover(host, over)
    if over then host:LockHighlight() else host:UnlockHighlight() end
  end
  MM.PaintPickIcon(zone)
end
local function PickEnter(self) PickOver(self, true) end
local function PickLeave(self) PickOver(self, false) end

-- parent, height -> the picker: laid over the whole of the plate it is
-- given (MM.HostPick), with no art of its own but the crest, the plate's
-- portrait cap. Clicks and tooltip are the caller's (HookScript for the
-- tooltip: the enter and leave here light the plate).
MM.CAP_TUCK = 4
function MM.NewPickCell(parent, height)
  local zone = CreateFrame("Button", nil, parent)
  zone:SetHeight(height)
  -- The cap: square, as tall as the plate's ring leaves room for, a unit in
  -- from its top, bottom and left edges, so the ring runs round it.
  local cap = height - 2
  zone.Icon = zone:CreateTexture(nil, "OVERLAY")
  zone.Icon:SetSize(cap, cap)
  if zone.Icon.SetSnapToPixelGrid then zone.Icon:SetSnapToPixelGrid(true) end
  -- The room the cap takes in a plate's width: the cap less CAP_TUCK, so
  -- the caption stands that much nearer the cap than the plate's far edge
  -- and the plate is that much narrower.
  zone.lead = cap
  zone.room = cap - MM.CAP_TUCK
  zone:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  zone:SetScript("OnEnter", PickEnter)
  zone:SetScript("OnLeave", PickLeave)
  MM.PaintPickIcon(zone)
  return zone
end

-- The caption where its plate holds the cap, or not: half the cap's room
-- right of the middle, so the caption stands centred in the rest of the
-- plate; a name plate from its fit (MM.FitPlate), measured with the room.
local function PlaceCaption(plate)
  if plate.pad then
    plate._whole = nil
    if plate._room then MM.FitPlate(plate, plate._room) end
    return
  end
  plate.Text:ClearAllPoints()
  plate.Text:SetPoint("CENTER", plate, "CENTER", (plate.lead or 0) / 2, 0)
end

-- The picker onto `plate` (nil: onto none, while it is hidden): the
-- plate's caption makes room for the cap (`plate.lead`, which its owner
-- adds to its width), the cap fills the plate's left end inside its ring,
-- and the picker's click and tooltip cover the whole plate. Only on a
-- change, but for its level over the plate. With None (MM.Icons.Off) there
-- is no cap: the plate keeps no room for it, its caption centred as a
-- plain plate's, and the picker still covers it whole, so its click, its
-- tooltip and its hover are the same. A change of style changes the room
-- on the plate already hosted; its owner measures and lays it out after.
function MM.HostPick(zone, plate)
  local old = zone.host
  if old == plate then
    if plate then
      local room = MM.Icons.Off() and 0 or (zone.room or zone.lead)
      if plate.lead ~= room then
        plate.lead = room
        PlaceCaption(plate)
      end
    end
  else
    if old then
      if zone.__pbOver then
        ns.Theme.SetPlateHover(old, false)
        old:UnlockHighlight()
      end
      old.lead = nil
      PlaceCaption(old)
    end
    zone.host = plate
    if plate then
      plate.lead = MM.Icons.Off() and 0 or (zone.room or zone.lead)
      PlaceCaption(plate)
      zone.Icon:ClearAllPoints()
      zone.Icon:SetPoint("TOPLEFT", plate, "TOPLEFT", 1, -1)
      zone:ClearAllPoints()
      zone:SetAllPoints(plate)
      if zone.__pbOver then
        ns.Theme.SetPlateHover(plate, true)
        plate:LockHighlight()
      end
    else
      zone.__pbOver = nil
      MM.PaintPickIcon(zone)
    end
  end
  if plate then
    local level = ns.Theme.LevelOf(plate)
    if level and ns.Theme.LevelOf(zone) ~= level + 2 then zone:SetFrameLevel(level + 2) end
  end
  -- A look that seats the cap on its own art (Skin.SeatCap); nil in every
  -- other look.
  local seat = ns.Skin and ns.Skin.SeatCap
  if seat then seat(zone, plate) end
end

-- parent -> the plate that names a box. The count has a caption of its own,
-- used only while a long name is cut: the ellipsis then falls in the name
-- and the number stays whole beside it (MM.FitPlate).
function MM.NewNamePlate(parent)
  local T = ns.Theme
  local plate = T.CreatePlate(parent, "segment")
  plate.Count = T.CreateText(plate, "segment")
  plate.Count:SetPoint("LEFT", plate.Text, "RIGHT", 0, 0)
  plate.Count:SetWordWrap(false)
  plate.Count:Hide()
  return plate
end

-- owner, sample, text -> the width `text` takes in `sample`'s face, on a
-- string of the owner's kept for it, so the plate's own words are never
-- set to be measured.
function MM.MeasureWith(owner, sample, text)
  local fs = owner._pbMeasure
  if not fs then
    fs = owner:CreateFontString(nil, "ARTWORK")
    fs:Hide()
    owner._pbMeasure = fs
  end
  local path, size, flags = sample:GetFont()
  if path and (fs.__pbPath ~= path or fs.__pbSize ~= size or fs.__pbFlags ~= flags) then
    fs:SetFont(path, size, flags)
    fs.__pbPath, fs.__pbSize, fs.__pbFlags = path, size, flags
  end
  fs:SetText(text or "")
  local width = fs:GetStringWidth()
  return (type(width) == "number" and width > 0) and width or 0
end

-- measure, owner, sample -> the digit, "0" to "9", that runs widest in
-- `sample`'s face: a count is measured with it in every place, so a plate
-- is as wide for 21 as for 29 and moves only when the count gains or loses
-- a digit. Found once per face (its file, size and outline, and the host
-- face's generation, Theme.FontGeneration) and kept on the owner; a face
-- still loading measures nothing and is asked again next time.
-- `measure(owner, sample, text, exact)` is the caller's measure.
MM.DIGITS = { "0", "1", "2", "3", "4", "5", "6", "7", "8", "9" }
function MM.WidestDigit(measure, owner, sample)
  if not (owner and sample) then return "0" end
  local path, size, flags = sample:GetFont()
  local T = ns.Theme
  local gen = T and type(T.FontGeneration) == "function" and T.FontGeneration() or 0
  if owner._pbDigit and owner._pbDigitPath == path and owner._pbDigitSize == size
      and owner._pbDigitFlags == flags and owner._pbDigitGen == gen then
    return owner._pbDigit
  end
  local digits, best, bestW = MM.DIGITS, "0", 0
  for i = 1, #digits do
    local w = measure(owner, sample, digits[i], true) or 0
    if w > bestW then best, bestW = digits[i], w end
  end
  if bestW > 0 then
    owner._pbDigit, owner._pbDigitPath, owner._pbDigitSize, owner._pbDigitFlags, owner._pbDigitGen =
      best, path, size, flags, gen
  end
  return best
end

-- The plate's caption, measured when a box is put on screen: whole, as it
-- is shown while it fits; and the name and the count apart, with the
-- narrowest the name may go, for when it does not. `count` is the caption's
-- " (N)", or ""; `lit`, whether the plate is drawn selected, which its ink
-- is made for; `measure(owner, fs, text)` the caller's measure. `minW` is
-- the narrowest the plate itself may be. The count is measured with each
-- digit as the widest (MM.WidestDigit), so the plate keeps its width while
-- the count changes and keeps its number of digits.
function MM.MeasurePlate(plate, realm, name, count, lit, measure, owner)
  local T = ns.Theme
  local M = T.Metrics
  local shown = MM.ClassName(realm, name, true, T.PlateGround(plate, lit))
  local fs = plate:GetFontString()
  plate.pad = 2 * M.tightGap + 12
  plate.caption, plate.nameText = shown .. count, shown
  plate.fullName = MM.ClassName(realm, name, nil, "tooltip")
  plate._lit = lit
  plate.Count:SetText(count)
  -- The cap's room, where the plate holds the picker (MM.HostPick).
  local lead = plate.lead or 0
  plate._mLead = lead
  local shape = count
  if count ~= "" then shape = (count:gsub("%d", MM.WidestDigit(measure, owner, fs))) end
  plate.natW = measure(owner, fs, shown .. shape) + plate.pad + lead
  plate.nameW = measure(owner, fs, shown)
  plate.countW = (count ~= "") and measure(owner, fs, shape) or 0
  -- The first letters, by character: a name can be accented or Cyrillic.
  local raw = tostring(name or "")
  local cut, letters = 0, 0
  for letter in raw:gmatch("[^\128-\191][\128-\191]*") do
    letters = letters + 1
    cut = cut + #letter
    if letters >= MM.PLATE_LETTERS then break end
  end
  -- A pixel over the measure, so the client's own cut leaves them standing.
  local least = measure(owner, fs, raw:sub(1, cut) .. "...") + 1
  plate.minNameW = math.min(plate.nameW, least)
  plate.minW = math.min(plate.natW, plate.pad + lead + plate.minNameW + plate.countW)
end

-- The plate at the width a row can give it (`room`), capped at PLATE_MAX
-- and the crest's room (`lead`, MM.HostPick). While its whole caption fits
-- it is drawn whole, centred beside the crest; past that the name gives way
-- -- an ellipsis, down to its first letters -- and the count stays whole
-- beside it, the full name in the tooltip. Never narrower than `minW`: a
-- row that cannot give it that much is made wider instead. Returns the
-- width.
function MM.FitPlate(plate, room)
  local T = ns.Theme
  local fs, pad, lead = plate.Text, plate.pad, plate.lead or 0
  local cap = math.min(MM.PLATE_MAX + lead, room)
  local whole = plate.natW <= cap
  if whole ~= plate._whole then
    plate._whole = whole
    fs:ClearAllPoints()
    if whole then
      fs:SetPoint("CENTER", plate, "CENTER", lead / 2, 0)
      fs:SetJustifyH("CENTER")
    else
      fs:SetPoint("LEFT", plate, "LEFT", lead + pad / 2, 0)
      fs:SetJustifyH("LEFT")
    end
    plate.Count:SetShown(not whole)
  end
  local width
  if whole then
    width = plate.natW
    -- The whole caption on a string with no width of its own, centred where
    -- it was: the client never cuts an unbounded string, so the count can
    -- never be the part that gives way, whatever the measure said (a face
    -- drawn a hair wider than its measure, a host font come late). Any
    -- width the cut state left is taken off first.
    fs:SetWidth(0)
    T.FitText(fs, 0, plate.caption, plate)
  else
    local nameW = math.min(plate.nameW, math.max(plate.minNameW, math.floor(cap - pad - lead - plate.countW)))
    T.FitText(fs, nameW, plate.nameText, plate)
    width = pad + lead + nameW + plate.countW
  end
  plate._room = room
  plate:SetWidth(width)
  return width
end

-- The count beside a cut name wears the caption's colour, as it does
-- inside the whole caption, inked for the plate's own ground.
function MM.PaintPlateCount(plate)
  local T = ns.Theme
  local tokens, selected = T.PlateTokens(plate), plate.isSelected
  T.SetColor(plate.Count, selected and "accentBright" or (tokens and tokens.captionToken) or "plateCaption",
    T.PlateGround(plate, selected))
end

-- The cells of one ring (`first` .. `last`, every plate in `cells` between
-- them) in one ring: each cell's own ring put away for the ring texture
-- under them, anchored from the first to the last; or (`on` false) each its
-- own again. `cells` is the caller's list of every plate the ring can hold.
-- Only on a change.
function MM.JoinRing(ring, cells, on, first, last)
  if ring._on == on and ring._first == first and ring._last == last then return end
  ring._on, ring._first, ring._last = on, first, last
  for i = 1, #cells do
    local edge = cells[i]._edge
    if edge then edge:SetShown(not on) end
  end
  if on and first and last then
    ring:ClearAllPoints()
    ring:SetPoint("TOPLEFT", first, "TOPLEFT", 0, 0)
    ring:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", 0, 0)
  end
  ring:SetShown(on and first ~= nil)
end

-- The ring texture in the ring the plates would wear at rest: their
-- tokens' (a style's, Theme.PlateTokens) or the palette's.
function MM.PaintRing(ring, plate)
  local T = ns.Theme
  local c = (T.PlateTokens(plate) or T.Colors).plateEdge
  if c then ring:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
end

-- The palette, the Mode or the look changed (Theme.RepaintAccentIcons, as
-- the Mail tab's top row hears it): this window's divider between its
-- search and its sort, in the ring the look gives it now, without waiting
-- for the next refresh.
function MM.RepaintLook()
  local frame = MM._frame
  if not frame then return end
  if frame.Search and frame.Search.PaintJoin then frame.Search.PaintJoin() end
  -- The every-character toggle, in the accent it now has.
  if frame.SearchAllButton then frame.SearchAllButton.Paint() end
  -- History's halves and their ring (3g).
  if frame.hist and MM.Hist.On(frame) then
    local G = MM.Hist.Glue()
    if G then G.Repaint(frame.hist) end
  end
end

-- The order a list is shown in, from its sort (MailboxUI.GetListSort):
-- "mailbox" or "expiry". `list` is "memory" for this window, "inbox" for
-- the Mail tab's.
function MM.SortOf(list)
  local UI = ns.MailboxUI
  return UI and type(UI.GetListSort) == "function" and UI.GetListSort(list) or "mailbox"
end

-- The sort button of a window that sorts and has no filters on it -- this
-- one, and Manage Recipients (Core/RecipientManager.lua) -- built as the
-- Mail tab's sort-and-filter button is (CollectTab's RV.NewSortButton),
-- from the same parts: a square segment plate wearing the sort mark at 16
-- on its middle -- three bars and an arrow up (Theme.GLYPHS "sort-list")
-- while the order runs ascending, the smallest first, the pair's other one
-- ("sort-list-turned", the arrow down) while it runs descending, as the
-- chosen row's mark in its menu points; drawn in the house's selected
-- state while the order is not the window's default, the mark then in the
-- accent's bright tone (MM.PaintSortMark); a click opens the menu, a
-- right-click puts the default back. `spec`:
--   lit()        whether the order on screen is not the default
--   ascending()  whether it runs ascending, the smallest first
--   reset()      the default order back (the right-click and the menu's Reset)
--   menu(sort)   the menu to open now (MM.SortMenu), or nil
--   tip()        the tooltip's lines between its title and its hint
-- sort.Paint() paints the plate for lit(), only what changed; sort.Told()
-- paints it and tells the tooltip and an open menu; sort.Toggle(menu) opens
-- that menu or shuts it; sort.open is the menu open now, or nil.
function MM.NewSortButton(parent, size, spec)
  local T = ns.Theme
  local sort = T.CreatePlate(parent, "segment")
  sort:SetSize(size, size)
  sort:SetText("")
  sort.Icon = T.Glyph and T.Glyph(sort, "sort-list", 16, "OVERLAY") or nil
  if sort.Icon then
    -- Its ink in the middle of the cell, as the Mail tab's (Theme.SeatGlyph).
    T.SeatGlyph(sort.Icon, sort)
    T.SetPlateGlyph(sort, sort.Icon, MM.PaintSortMark)
  else
    sort:SetText("v")
  end
  -- `spec.over()`, where given: a table of ways that stand in for the
  -- spec's own while it answers one (Mail Memory's window while History is
  -- on screen: the Mail tab's sort and filter for History, HistoryView's
  -- HV.Host) -- lit(), ascending(), click(self, button), tip(self) and
  -- paint(), which Paint runs after its own.
  local function Over()
    return spec.over and spec.over() or nil
  end
  -- The house's form: the control's name, what is in force, the gestures.
  local function Tip(self)
    local over = Over()
    if over then return over.tip(self) end
    T.TipBegin(self, "ANCHOR_TOPRIGHT")
    T.TipTitle(L["SF_SORT_HEAD"])
    spec.tip()
    T.TipHint(L["SORT_MENU_HINT"])
    GameTooltip:Show()
  end
  function sort.Paint()
    local over = Over()
    local on = (over or spec).lit() and true or false
    local turned = sort.isSelected ~= on
    if turned then T.SetPlateSelected(sort, on) end
    if sort.Icon then
      T.SetGlyphArt(sort.Icon, (over or spec).ascending() and "sort-list" or "sort-list-turned")
      if on or turned then MM.PaintSortMark(sort.Icon) end
    end
    if over then over.paint() end
  end
  function sort.Told()
    sort.Paint()
    if GameTooltip:IsOwned(sort) then Tip(sort) end
    if sort.open then sort.open:Repaint() end
  end
  function sort.Toggle(menu)
    if GameTooltip:IsOwned(sort) then GameTooltip:Hide() end
    menu:Toggle()
    sort.open = menu:IsShown() and menu or nil
  end
  sort:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  sort:SetScript("OnClick", function(self, button)
    local over = Over()
    if over then return over.click(self, button) end
    if button == "RightButton" then
      if spec.lit() then spec.reset() end
      return
    end
    local menu = spec.menu(self)
    if menu then sort.Toggle(menu) end
  end)
  -- The plate's own hover paint runs first (Theme.CreatePlate); where a
  -- style's tokens paint the mark as their caption, it is lit again after.
  sort:HookScript("OnEnter", function(self)
    if self.isSelected and self.Icon then MM.PaintSortMark(self.Icon) end
    Tip(self)
  end)
  sort:HookScript("OnLeave", function(self)
    if self.isSelected and self.Icon then MM.PaintSortMark(self.Icon) end
    GameTooltip:Hide()
  end)
  T.SetPlateSelected(sort, false)
  sort.Paint()
  return sort
end

-- The sort mark's ink, as the Mail tab's (CollectTab's RV.PaintSortMark):
-- the accent's bright tone while its plate is selected, otherwise the
-- chrome's grey -- unless a style's tokens paint it as their caption
-- (Theme.SetPlateGlyph), which then stands.
function MM.PaintSortMark(icon)
  local sort = icon:GetParent()
  if sort.isSelected then
    ns.Theme.SetColor(icon, "accentBright")
  elseif not sort.__pbGlyphLit then
    ns.Theme.SetColor(icon, "textSecondary")
  end
end

-- A sort button's menu (Dropdown.Menu), as the Mail tab's is made: `items`
-- its groups and Reset last under a hairline, an action row (`action`, a
-- button of its own in the foot); a pick leaves it open with its
-- dots moved; Reset grayed while there is nothing to reset. `checked(id)`,
-- `disabled(id)`, `onPick(id)`, `flipped(id)` (a field's row turned
-- round, reading its `flip` words) and `ascending(id)` (its mark up, as
-- the button's arrow) as Dropdown.Menu takes them. It opens
-- under the button, left edges lined up, free to pass the window's edge;
-- with `alignRight` its right edge is on the button's and it opens
-- leftward, over its own window (Manage Recipients).
function MM.SortMenu(sort, items, checked, disabled, onPick, flipped, alignRight, ascending)
  local D = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
  if not (D and type(D.Menu) == "function") then return nil end
  local menu
  menu = D.Menu(sort, items, {
    keepOpen = true,
    checked = checked,
    disabled = disabled,
    onPick = onPick,
    flipped = flipped,
    ascending = ascending,
    alignRight = alignRight and true or nil,
    onClose = function() if sort.open == menu then sort.open = nil end end,
  })
  return menu
end

-- This window's menu: Sort, Newest first (the default) and Expiring first,
-- then Reset. Its ids, each to the field it picks: a click chooses that
-- field the right way round, and a click on the one chosen turns it round
-- ("Oldest first", "Expiring last"), as the Mail tab's menu does. Each
-- order's field, each order turned, and each order's words.
MM.MEMORY_SORT_PICKS = { ["sort:mailbox"] = "mailbox", ["sort:expiry"] = "expiry" }
MM.SORT_FIELD = { mailbox = "mailbox", oldest = "mailbox", expiry = "expiry", expirylast = "expiry" }
MM.SORT_FLIP = { mailbox = "oldest", oldest = "mailbox", expiry = "expirylast", expirylast = "expiry" }
MM.SORT_WORDS = { mailbox = "SORT_NEWEST_TITLE", oldest = "SF_SORT_OLDEST", expiry = "SORT_EXPIRY_TITLE",
  expirylast = "SF_SORT_EXPIRY_LAST" }
-- The orders that run ascending, the smallest first: the oldest, and the
-- soonest to expire (Order.ByExpiry). The button's arrow and the menu's
-- mark point up for these, down for the rest.
MM.SORT_UP = { oldest = true, expiry = true }
function MM.MemorySortUp() return MM.SORT_UP[MM.SortOf("memory")] == true end

-- The order kept for this window (MailboxUI.SetListSort, "memory"), and the
-- list shown in it from its top; the button and an open menu told.
local function SetMemorySort(frame, order)
  if MM.SortOf("memory") == order then return end
  local UI = ns.MailboxUI
  if UI and type(UI.SetListSort) == "function" then UI.SetListSort("memory", order) end
  if frame.Scroll then frame.Scroll:SetVerticalScroll(0) end
  Refresh(frame)
  frame.Sort.Told()
end

local function BuildSearch(frame)
  local T = ns.Theme
  -- The sort, the find plate's last cell (MM.NewSortButton): the order is
  -- remembered (MailboxUI.GetListSort, "memory").
  local sort
  sort = MM.NewSortButton(frame, HEADER_H, {
    lit = function() return MM.SortOf("memory") ~= "mailbox" end,
    ascending = MM.MemorySortUp,
    reset = function() SetMemorySort(frame, "mailbox") end,
    menu = function()
      if not frame._sortMenu then
        local picks = MM.MEMORY_SORT_PICKS
        frame._sortMenu = MM.SortMenu(sort, {
          { heading = true, name = L["SF_SORT_HEAD"] },
          -- Named for what they sort by, as the Mail tab's rows are; the
          -- row's arrow says the way.
          { id = "sort:mailbox", name = L["ARRANGE_AGE_DATE"], flip = L["ARRANGE_AGE_DATE"] },
          { id = "sort:expiry", name = L["OPT_ROW_EXPIRY"], flip = L["OPT_ROW_EXPIRY"] },
          { id = "reset", name = L["SF_RESET"], rule = true, action = true, glyph = "reset" },
        }, function(id)
          return picks[id] ~= nil and MM.SORT_FIELD[MM.SortOf("memory")] == picks[id]
        end, function(id)
          return id == "reset" and MM.SortOf("memory") == "mailbox"
        end, function(id)
          if id == "reset" then return SetMemorySort(frame, "mailbox") end
          local field, now = picks[id], MM.SortOf("memory")
          if not field then return end
          SetMemorySort(frame, MM.SORT_FIELD[now] == field and MM.SORT_FLIP[now] or field)
        end, function(id)
          local now = MM.SortOf("memory")
          return picks[id] ~= nil and MM.SORT_FIELD[now] == picks[id] and now ~= picks[id]
        end, nil, MM.MemorySortUp)
      end
      return frame._sortMenu
    end,
    -- The order as a fact, in the Mail tab's form (RV.SFTip).
    tip = function()
      T.TipFact(L["SF_TIP_SORT"], L[MM.SORT_WORDS[MM.SortOf("memory")] or "SORT_NEWEST_TITLE"])
    end,
    -- While History is on screen: the Mail tab's sort and filter for it
    -- (3g, HistoryView's HV.Host).
    over = function()
      local h = frame.hist
      return MM.Hist.On(frame) and h.SortOver or nil
    end,
  })
  frame.Sort = sort
  -- Theme's search box, as the Mail tab's is: the toggle inside its right end
  -- searches every character's box (Refresh shows it and places the clear
  -- button beside it).
  local search
  search = T.CreateSearchBox(frame, SEARCH_W, HEADER_H, L["SEARCH_PLACEHOLDER"], {
    -- Emptied as History comes or goes (3g), which draws once itself.
    onTextChanged = function() if not frame._searchQuiet then Refresh(frame) end end,
    onToggle = function()
      frame.searchAll = not frame.searchAll
      search.PaintToggle(frame.searchAll)
      Refresh(frame)
    end,
    toggleTip = function()
      T.TipTitle(L["MEMORY_SEARCH_ALL_TITLE"])
      local key = frame.searchAll and "MEMORY_SEARCH_ALL_ON" or "MEMORY_SEARCH_ALL_OFF"
      -- Over History, every character's History, as the Mail tab's says.
      if MM.Hist.On(frame) then
        key = frame.searchAll and "MEMORY_SEARCH_ALL_HISTORY_ON" or "MEMORY_SEARCH_ALL_HISTORY_OFF"
      end
      T.TipLine(L[key])
    end,
  })
  -- One find plate at the row's right end, as the Mail tab's: the search,
  -- then the sort as its last cell in the same ring (Theme's search.Join).
  search.Wrap:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(PAD - 2), HEADER_Y)
  search.Join(sort)
  search.Wrap:SetWidth(SEARCH_W + search.endW)
  -- Escape, as in every search box here: with text in the box the first
  -- press empties it and the second lets the keyboard go; an empty box
  -- lets it go at once. Once it has, Escape closes as it always did.
  search.Box:SetScript("OnEscapePressed", function(self)
    if (self:GetText() or "") ~= "" then
      self:SetText("")
    else
      self:ClearFocus()
    end
  end)
  frame.Search = search
  frame.SearchWrap, frame.SearchBox, frame.SearchClear = search.Wrap, search.Box, search.Clear
  -- Repaints the toggle for frame.searchAll, wherever that is set from.
  search.All.Paint = function() search.PaintToggle(frame.searchAll) end
  frame.SearchAllButton = search.All
end

-- The plate's tooltip stands beside the window, never over the plate or the
-- list it is for: to its left, its right edge TIP_GAP from the window's
-- left edge and its top level with the plate's; to its right where the
-- screen has no room on the left for it. The room is told from Postbox's
-- own frames and from the tooltip's words measured on Postbox's own font
-- string (Theme.TipTextWidth, `width`), never from the game's tooltip.
-- TIP_GAP: units between the window and the tooltip; TIP_INSET: the
-- tooltip's own room either side of its words.
function MM.PlateTipShow(frame, owner, width)
  local TIP_GAP, TIP_INSET = 6, 24
  local tip = GameTooltip
  local fs = frame:GetEffectiveScale() or 1
  local ts = tip:GetEffectiveScale()
  if type(issecretvalue) == "function" and issecretvalue(ts) then ts = nil end
  ts = ts or UIParent:GetEffectiveScale() or 1
  local top, ftop = owner:GetTop(), frame:GetTop()
  local left, right = frame:GetLeft(), frame:GetRight()
  tip:ClearAllPoints()
  if not (top and ftop and left and right) then
    tip:SetPoint("BOTTOMLEFT", owner, "TOPRIGHT", 0, 0)
    tip:Show()
    return
  end
  local dy = (top * (owner:GetEffectiveScale() or fs) - ftop * fs) / ts
  local need = ((width or 0) + TIP_INSET + TIP_GAP) * ts
  local screen = (UIParent:GetRight() or 0) * (UIParent:GetEffectiveScale() or 1)
  local roomL, roomR = left * fs, screen - right * fs
  if need <= roomL or roomL >= roomR then
    tip:SetPoint("TOPRIGHT", frame, "TOPLEFT", -TIP_GAP * fs / ts, dy)
  else
    tip:SetPoint("TOPLEFT", frame, "TOPRIGHT", TIP_GAP * fs / ts, dy)
  end
  tip:Show()
end

-- f205 M41. plate (the header's, PaintWho) -> while its count wears a "+",
-- why, under the name: each cause a muted line (MM.MoreWhy), the ended
-- auctions' note under theirs, as the minimap tooltip says them under In
-- the mailbox. The box's tally is read now, for its causes. -> the widest
-- line's width (0 for none), for the tooltip's side (MM.PlateTipShow).
function MM.MoreWhyTip(plate)
  if not (plate and plate._uncounted == true and plate._name) then return 0 end
  local why = MM.Tally(plate._realm, plate._name).moreWhy
  local T, width = ns.Theme, 0
  for k = 1, MM.WHY.MOST do
    local line, note = MM.MoreWhy(why, k, plate._realm, plate._name)
    if not line then break end
    T.TipLine(T.TipTone("muted", line))
    width = math.max(width, T.TipTextWidth(line))
    if note then
      T.TipNote(note)
      width = math.max(width, T.TipTextWidth(note, "hint"))
    end
  end
  return width
end

-- The plate's tooltip while the picker lies over it: the whole name, realm
-- and all (the plate may show only its start), then its clicks -- the way
-- back only while there is one to take. Beside the window (MM.PlateTipShow).
-- (f205: and why its count is "N+", MM.MoreWhyTip.)
local function PickerButtonTip(frame)
  -- None while its list is open: it would stand over the list (MM.OpenPicker).
  if MM.PickerOpen(frame.Picker) then return end
  local T = ns.Theme
  T.TipBegin(frame.Picker, "ANCHOR_NONE")
  local title = frame.Who and frame.Who.fullName or L["PICKER_TITLE"]
  T.TipTitle(title)
  local width = math.max(T.TipTextWidth(title, "head"), MM.MoreWhyTip(frame.Who))
  -- With no list to open (Refresh's `picking`), the name alone, as the
  -- plate's own tooltip has it.
  if frame.picking then
    -- The characters the player hid that the list would offer, as its foot
    -- counts them (the Mail tab's Inbox says the same, AV.PickerTip).
    local _, hidden = MM.HasOthers()
    hidden = tonumber(hidden) or 0
    if hidden > 0 then
      local said = string.format(L["PICKER_HIDDEN"], hidden)
      T.TipLine(T.TipTone("muted", said))
      width = math.max(width, T.TipTextWidth(said))
    end
    -- Not while History is on screen: the plate is not the lit one, and
    -- its click goes back to the box (3g), as the Mail tab's does.
    if not MM.Hist.On(frame) then
      T.TipHint(L["PICKER_SWITCH_HINT"])
      width = math.max(width, T.TipTextWidth(L["PICKER_SWITCH_HINT"], "hint"))
    end
  end
  if frame.viewing then
    T.TipHint(L["PICKER_BACK_HINT"])
    width = math.max(width, T.TipTextWidth(L["PICKER_BACK_HINT"], "hint"))
  end
  MM.PlateTipShow(frame, frame.Picker, width)
end

-- A right-click on the picker while another character's box is on screen:
-- back to this character's own, as picking its own name, first in the
-- list, is, and the list closes. A search of every box ends with the visit,
-- as it does on the Mail tab's way back (AV.Back); what is typed stays. On
-- this character's own box it does nothing.
local function Back(frame)
  if not frame.viewing then return end
  MM.ClosePicker()
  frame.viewing = nil
  frame.searchAll = false
  if frame.SearchAllButton then frame.SearchAllButton.Paint() end
  if frame.Scroll then frame.Scroll:SetVerticalScroll(0) end
  Refresh(frame)
  -- The tooltip under the pointer spoke of the box just left: the name's
  -- goes with the name, the picker's is said again for this box.
  if GameTooltip:IsOwned(frame.Who) then GameTooltip:Hide() end
  if GameTooltip:IsOwned(frame.Picker) then
    if frame.Picker:IsShown() then PickerButtonTip(frame) else GameTooltip:Hide() end
  end
end

-- Whose box, at the top row's start, as the Mail tab has it: the plate
-- naming the box on screen, its name in its class colour and its count,
-- the crest of that box its portrait cap, the picker (MM.NewPickCell) over
-- the whole of it. The plate always names the list on screen, so it is the
-- lit one. The cap is always there; with no other box to show and none
-- hidden, there is no list, and a click on it does nothing.
local function BuildHeader(frame)
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, HEADER_Y)
  bar:SetSize(1, HEADER_H)
  frame.WhoBar = bar

  local picker = MM.NewPickCell(bar, HEADER_H)
  MM.PaintCap(picker, nil, nil)
  -- The plate here always names the box on screen, so a click on it opens
  -- the character list. A right-click, while another character's box is on
  -- screen, goes back to this character's own (Back); on this character's
  -- own it does nothing. A left-drag moves the window, as on the plate
  -- under it.
  picker:RegisterForDrag("LeftButton")
  picker:SetScript("OnDragStart", function() frame:StartMoving() end)
  picker:SetScript("OnDragStop", function() frame:StopMovingOrSizing() end)
  picker:SetScript("OnClick", function(self, button)
    if button == "RightButton" then
      Back(frame)
      return
    end
    -- While History is on screen the plate is not the lit one: its click
    -- is its own, back to the box it names, as the Mail tab's plate's is
    -- (its picker's rule); the next opens the list.
    if MM.Hist.On(frame) then
      MM.Hist.Set(frame, false)
      if GameTooltip:IsOwned(self) then PickerButtonTip(frame) end
      return
    end
    if not frame.picking then return end
    MM.OpenPicker(self, frame.viewing, function(realm, name, isMe)
      frame.viewing = (not isMe) and { realm = realm, name = name } or nil
      -- This character picked is the way home, as Back is: a search of
      -- every box ends with it (the Mail tab's AV.Home).
      if isMe and frame.searchAll then
        frame.searchAll = false
        if frame.SearchAllButton then frame.SearchAllButton.Paint() end
      end
      if frame.Scroll then frame.Scroll:SetVerticalScroll(0) end
      Refresh(frame)
    end)
  end)
  picker:HookScript("OnEnter", function() PickerButtonTip(frame) end)
  picker:HookScript("OnLeave", function() GameTooltip:Hide() end)
  frame.Picker = picker

  -- The plate: the whole name, realm and all, in its tooltip, since a long
  -- one shows only its start. A left-drag on it moves the window, which is
  -- dragged from anywhere.
  local plate = MM.NewNamePlate(bar)
  plate:SetHeight(HEADER_H)
  plate:RegisterForDrag("LeftButton")
  plate:SetScript("OnDragStart", function() frame:StartMoving() end)
  plate:SetScript("OnDragStop", function() frame:StopMovingOrSizing() end)
  plate:HookScript("OnEnter", function(self)
    if not self.fullName then return end
    local T = ns.Theme
    T.TipBegin(self, "ANCHOR_NONE")
    T.TipTitle(self.fullName)
    MM.PlateTipShow(frame, self, math.max(T.TipTextWidth(self.fullName, "head"), MM.MoreWhyTip(self)))
  end)
  plate:HookScript("OnLeave", function(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  plate:SetPoint("LEFT", bar, "LEFT", 0, 0)
  frame.Who = plate
  -- Each opening measures the plate afresh: its ink follows the looks.
  frame:HookScript("OnShow", function() frame._whoGen = (frame._whoGen or 0) + 1 end)
end

-- The plate names the box on screen: measured again only when what it says
-- changed (another box, its count, the picker in it or not), so a
-- keystroke in the search makes nothing.
local function PaintWho(frame, info, picking)
  local T = ns.Theme
  local plate, picker = frame.Who, frame.Picker
  -- The cap always, so the plate is measured with its room in every state;
  -- the list only while there is one to open.
  frame.picking = picking
  picker:Show()
  MM.HostPick(picker, plate)
  local _, warn = MM.CountFor(info.realm, info.name)
  -- More came than the count holds (the tally's `more`, MM.RowsFor); s42
  -- R02: or "?", the number may be out of date (MM.Stale).
  local uncounted = info.more == "?" and "?" or (info.more and true or false)
  local n = tonumber(info.box) or 0
  -- Lit while its box is the list on screen; not while History is (3g),
  -- as the Mail tab's Inbox is not while its History is.
  local lit = not MM.Hist.On(frame)
  if plate._realm ~= info.realm or plate._name ~= info.name or plate._n ~= n
      or plate._uncounted ~= uncounted or plate._warn ~= warn or plate._gen ~= frame._whoGen
      or plate._mLead ~= (plate.lead or 0) or plate._lit ~= lit then
    plate._realm, plate._name, plate._n, plate._uncounted, plate._warn = info.realm, info.name, n, uncounted, warn
    plate._gen = frame._whoGen
    -- Counts always show here, "N+" or "new" with mail come uncounted, "N?"
    -- where it may be out of date, in the warning tone when the box needs a
    -- look.
    local count = " (" .. (uncounted and MM.CountText(n, uncounted) or tostring(n)) .. ")"
    if warn then count = T.Colorize("warning", count) end
    MM.MeasurePlate(plate, info.realm, info.name, count, lit, MM.MeasureWith, frame)
    -- Fitted again below, to the room its row leaves it.
    plate._fitAt = nil
  end
  T.SetPlateSelected(plate, lit)
  MM.PaintPlateCount(plate)
  -- The rest of the row, and the plate fitted to what it leaves (3g).
  MM.Hist.Bar(frame)
end

-------------------------------------------------------------
-- 3f. New since Mail Memory was last open
--
-- The rows of mail that came since this window was last open wear a soft
-- wash across the whole row as it opens: held a moment, then eased out,
-- and nothing is left behind. Which rows: an arrival (a row that says
-- "New") whose notice came after the stamp kept for the character
-- (`lookedAt`, beside the arrival watch in mailWatch). The stamp is written
-- once the window has been open for the hold, as the fade begins; a window
-- shut sooner leaves the rows new for next time.
--
-- One texture on a row of the window's own pool, made the first time that
-- row is lit and kept, and one animation on it, played once at the open: a
-- hold, then the fade, whose end hides the texture. Nothing of Postbox's
-- runs to drive it, nothing is left running once it ends, and nothing at
-- all when no row is new. A row bound to other mail (a scroll past it, a
-- search, a sort) or the window shut ends every mark at once.
-------------------------------------------------------------
MM.Wash = { HOLD = 0.8, FADE = 2.0, ALPHA = 0.20, lit = {}, n = 0 }
do
  local W = MM.Wash
  -- On the game's parchment (the Blizzard look's Row texture) the accent
  -- would be lost on the paper: a warm gold laid over it, as a highlighter
  -- marks a page.
  local PAPER_R, PAPER_G, PAPER_B, PAPER_A = 0.91, 0.74, 0.26, 0.5

  -- The hold ended on a lit row: the rows lit at this open are seen. The
  -- first of the rows to get here writes it; the rest find it written.
  local function Held()
    local at = W.at
    if not at then return end
    W.at = nil
    local watch = WatchFor(W.realm, W.name, false)
    if watch then watch.lookedAt = at end
  end

  -- A row's fade ended: its wash goes. The last one lets the list go.
  local function Faded(group)
    group.__pbTex:Hide()
    W.left = W.left - 1
    if W.left <= 0 then W.Stop() end
  end

  local function Mark(row)
    local tex = row.__pbWash
    if not tex then
      tex = row:CreateTexture(nil, "BORDER", nil, -8)
      tex:SetAllPoints(row)
      local group = tex:CreateAnimationGroup()
      local hold = group:CreateAnimation("Alpha")
      hold:SetFromAlpha(1)
      hold:SetToAlpha(1)
      hold:SetDuration(W.HOLD)
      hold:SetOrder(1)
      hold:SetScript("OnFinished", Held)
      local fade = group:CreateAnimation("Alpha")
      fade:SetFromAlpha(1)
      fade:SetToAlpha(0)
      fade:SetDuration(W.FADE)
      fade:SetOrder(2)
      fade:SetSmoothing("IN_OUT")
      group:SetScript("OnFinished", Faded)
      group.__pbTex = tex
      tex.__pbGroup = group
      row.__pbWash = tex
    end
    -- The accent, or on the parchment the gold: read at each open, so it
    -- follows a host UI's accent and the look's Row texture.
    if row.__pbPaperOn then
      tex:SetColorTexture(PAPER_R, PAPER_G, PAPER_B, PAPER_A)
    else
      local r, g, b = ns.Theme.GetAccent()
      tex:SetColorTexture(r, g, b, W.ALPHA)
    end
    tex:SetAlpha(1)
    tex:Show()
    return tex
  end

  -- Every mark ends now, the stamp unwritten if the hold had not ended.
  function W.Stop()
    local lit = W.lit
    for i = 1, W.n do
      local row = lit[i]
      lit[i] = nil
      local tex = row.__pbWash
      if tex then
        tex.__pbGroup:Stop()
        tex:Hide()
      end
      row.__pbWashMail = nil
    end
    W.n, W.left, W.at, W.frame = 0, 0, nil, nil
  end

  -- The window just opened on the character being played (MM.Toggle): the
  -- arrivals on screen that came after its stamp are lit.
  function W.Start(frame)
    if W.n > 0 then W.Stop() end
    local info = frame._info
    if not info or frame._preview or info.matched then return end
    local watch = WatchFor(info.realm, info.name, false)
    if not watch then return end
    local seen = tonumber(watch.lookedAt) or 0
    local lit, n = W.lit, 0
    local rows = frame.Rows
    for i = 1, #rows do
      local row = rows[i]
      local mail = row:IsShown() and row.mail
      local at = mail and mail.pending and tonumber(mail.at)
      if at and at > seen then
        n = n + 1
        lit[n] = row
        row.__pbWashMail = mail
        Mark(row)
      end
    end
    if n == 0 then return end
    W.n, W.left, W.frame = n, n, frame
    W.realm, W.name, W.at = info.realm, info.name, time()
    for i = 1, n do lit[i].__pbWash.__pbGroup:Play() end
  end

  -- After each bind of `frame`'s rows: a lit row that holds other mail now,
  -- or none, ends every mark (BindRows). Compares only.
  function W.Check(frame)
    if W.frame ~= frame then return end
    local lit = W.lit
    for i = 1, W.n do
      local row = lit[i]
      local was, mail = row.__pbWashMail, row.mail
      if not row:IsShown() or not mail or (mail ~= was and not (mail.pending and was.pending
          and mail.at == was.at and mail.sender == was.sender and mail.subject == was.subject)) then
        W.Stop()
        return
      end
    end
  end
end

-- A search across every box lists each character under a heading; a click
-- on one opens that character's box.
-- The rows the viewport can show, bound and placed by position -- the Mail
-- tab's own virtualiser. Every row is re-anchored on every bind: rows placed
-- once at creation, down a list that a resize or a reset had just rebuilt,
-- drew only the first of them until something forced a redraw.
local function BindRows(frame)
  -- History on screen: its rows instead (3g).
  if MM.Hist.On(frame) then return MM.Hist.Bind(frame) end
  local rows = frame._list or {}
  local scroll = frame.Scroll
  local viewport = scroll:GetHeight() or 0
  if viewport <= 0 then viewport = DEFAULT_ROWS * ROW_PITCH end
  local offset = scroll:GetVerticalScroll() or 0
  -- One row may be the plain divider (frame._rule), RULE_H tall: the rows
  -- under it stand `cut` higher than a row's pitch would put them, so a
  -- place below its foot is found as if it were a whole row.
  local rule = frame._rule
  local cut = rule and (ROW_PITCH - RULE_H) or 0
  local foot = rule and rule * ROW_PITCH - cut
  local bottom = offset + viewport
  local first = math.max(1, math.floor(((rule and offset >= foot) and offset + cut or offset) / ROW_PITCH) + 1)
  local last = math.min(#rows, math.ceil(((rule and bottom > foot) and bottom + cut or bottom) / ROW_PITCH))
  local now = frame._now or time()
  local onHeader = frame._onHeader
  -- While the arrange mode is open over this window its column header stands
  -- on the lanes this pass publishes (Core/Arrange.lua).
  local A = ns.Arrange
  local arranging = A ~= nil and A.host ~= nil and A.host.owner == frame
  if arranging and A.ListPlacing then A.ListPlacing(frame) end
  local used = 0
  local realm, name = MM.RowRealm(rows, first, frame._info)
  for i = first, last do
    used = used + 1
    if rows[i].header then realm, name = rows[i].realm, rows[i].name end
    local row = frame.Rows[used]
    if not row then
      row = MM.NewRow(frame.ListChild)
      frame.Rows[used] = row
    end
    local y = -(i - 1) * ROW_PITCH
    if rule and i > rule then y = y + cut end
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", frame.ListChild, "TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", frame.ListChild, "TOPRIGHT", 0, y)
    -- The divider's row its own height, and a row that was it a row's
    -- again, before it is filled (a look reads the height as it lays it);
    -- only when it is another.
    local h = (i == rule) and RULE_H or ROW_HEIGHT
    if row._h ~= h then
      row._h = h
      row:SetHeight(h)
    end
    MM.FillRow(row, rows[i], now, frame._cols or {}, i, onHeader, realm, name)
  end
  for i = used + 1, #frame.Rows do frame.Rows[i]:Hide() end
  -- A wash still on (MM.Wash) stays only on the mail it lit.
  if MM.Wash.n > 0 then MM.Wash.Check(frame) end
  if arranging and A.ListPlaced then A.ListPlaced(frame) end
  -- An open fan stays only while its row still shows its mail.
  local R = Rules()
  if R and R.FanCheck then R.FanCheck() end
  -- The ground a look lays under the list's empty part, where it has one
  -- (Theme.ListGround); nil in every other look. The rows under the plain
  -- divider stand `cut` higher, and that ground starts under the last row;
  -- the mail rows' gap told, as the Mail tab tells its own.
  local listGround = ns.Theme.ListGround
  if listGround then listGround(scroll, frame.ListChild, #rows, ROW_PITCH, cut, ROW_GAP, frame.Empty) end
  -- A row's tooltip follows what the row shows now (Theme.TipFollow).
  ns.Theme.TipFollow(frame.ListChild)
end

-- The foot: when the box was seen, or what a search found. Written by each
-- refresh, and again, with no refresh, at the moments its age is read
-- beside another's (MM.FootAgain): the same stamp reads the same age here
-- and in the minimap icon's tooltip. Set only when the words have changed.
local function PaintFoot(frame, info)
  local text = MM.SeenText(info.snapshot, (info.sent or 0) > 0)
  -- s42 R02: why its number wears a "?" (MM.Stale), right after the age,
  -- before the "+N more" (the foot is cut from its end).
  if info.more == "?" then text = text .. " " .. L["MEMORY_STALE_WHY"] end
  if (info.hidden or 0) > 0 then text = text .. "  " .. string.format(L["MEMORY_MORE"], info.hidden) end
  if info.matched then
    text = ns.Plural("MEMORY_MATCHES", info.matched)
    if (info.onCharacters or 0) > 1 then
      text = text .. "  " .. ns.Plural("MEMORY_ON_CHARACTERS", info.onCharacters)
    end
  end
  -- The whole minutes since the box was seen: what the age is written from.
  local seenAt = info.snapshot and tonumber(info.snapshot.seenAt)
  frame._footAge = seenAt and math.floor((time() - seenAt) / 60) or nil
  if frame._footText ~= text then
    frame._footText = text
    frame.Status:SetText(text)
  end
end

-- The foot's age written again where the window is showing a box (not a
-- search's result, which has no age): when the pointer comes onto the
-- window or one of its rows, and when the minimap icon's tooltip is shown
-- (MinimapButton), which writes the same age at that moment. No timer:
-- between those moments nobody is reading the two side by side. Nothing is
-- made unless another whole minute has passed since the foot was written.
function MM.FootAgain()
  local frame = MM._frame
  local info = frame and frame._info
  if not (info and frame:IsShown()) or info.matched or MM.Hist.On(frame) then return end
  local seenAt = info.snapshot and tonumber(info.snapshot.seenAt)
  if not seenAt or frame._footAge == math.floor((time() - seenAt) / 60) then return end
  PaintFoot(frame, info)
end

local function OnHeader(frame, realm, name)
  local myRealm, myName = Me()
  frame.viewing = (realm == myRealm and name == myName) and nil or { realm = realm, name = name }
  frame.searchAll = false
  if frame.SearchAllButton then frame.SearchAllButton.Paint() end
  if frame.SearchBox then frame.SearchBox:SetText("") end
  if frame.Scroll then frame.Scroll:SetVerticalScroll(0) end
  Refresh(frame)
end

function Refresh(frame)
  -- History on screen: its list instead (3g).
  if MM.Hist.On(frame) then return MM.Hist.Refresh(frame) end
  local T = ns.Theme
  local v = frame.viewing
  local query = SearchQuery(frame)
  -- One character list for the whole refresh: the search of every box and
  -- the picker's "anyone else?" both read it.
  local characters = MM.Characters()
  -- In the order the sort keeps for this window, its plate painted for it.
  local order = MM.SortOf("memory")
  frame.Sort.Paint()
  -- The find plate's divider in the ring the look gives the search now.
  if frame.Search then frame.Search.PaintJoin() end
  -- What is asked of the box, in a table kept for it.
  local opts = frame._rowsOpts
  if not opts then
    opts = {}
    frame._rowsOpts = opts
  end
  opts.query, opts.all, opts.sort, opts.characters = query, frame.searchAll, order, characters
  -- The foot below says when the box was seen (SentBlock).
  opts.footSeen = true
  -- A box bigger than the game listed ends under the Mail tab's line, with
  -- the auctions known to be in the rest (MM.Rest).
  opts.rest = true
  local rows, info = MM.RowsFor(v and v.realm, v and v.name, opts)
  opts.characters = nil
  -- The arrange mode's Preview mail: the samples in the box's place.
  if frame._preview then rows = MM.PreviewRows(order) end
  local now = time()
  local count = #rows

  -- The top row: whose box, and its count, where the Mail tab has Inbox:
  -- the whole box, as Inbox counts its own (counts always show), on the
  -- plate after the picker's cell, as the Mail tab names another box.
  MM.PaintCap(frame.Picker, info.realm, info.name)
  -- The Mail tab's rule: the cap always, and a list while there is another
  -- box with mail to show (the list holds only those), while one is on
  -- screen, or while a character the list would offer is hidden (the list
  -- then holds this character and the Hidden foot). The search of every
  -- box only while there is another box to search.
  local others, hiddenN = MM.HasOthers(characters)
  others = (others and true or false) or v ~= nil
  frame.Search.Place(others)
  PaintWho(frame, info, others or (tonumber(hiddenN) or 0) > 0)
  -- The arrange mode's column header stands where this row is.
  if frame._topHidden then MM.HideTopRow(frame) end

  -- The foot: when the box was seen, or what a search found.
  PaintFoot(frame, info)

  -- A search that finds nothing says so where the list stands, in the
  -- house's one line (the Mail tab's words), the list's card kept under it.
  local noMatch = count == 0 and query ~= "" and not frame._preview
  frame.Card:SetShown(count > 0 or noMatch)
  frame.Empty:SetShown(noMatch)
  if count > 0 and not frame.Rows[1] then frame.Rows[1] = MM.NewRow(frame.ListChild) end
  frame._list = rows
  frame._info = info
  frame._now = now
  -- The plain divider in this list, if it has one: under the sent mail and
  -- its heading (SentBlock). The list is that much shorter than its rows
  -- at a row's pitch (BindRows).
  local under = (not frame._preview) and (info.sent or 0) > 0 and rows[info.sent + 2] or nil
  frame._rule = (under and under.rule) and info.sent + 2 or nil
  local cutH = frame._rule and (ROW_PITCH - RULE_H) or 0
  local listH = count * ROW_PITCH - ROW_GAP - cutH
  frame._cols = (count > 0) and MM.MeasureRows(frame, rows, now, frame.Rows[1]) or nil
  frame.ListChild:SetHeight(math.max(1, listH))
  -- The scroll frame re-reads its child the moment the child's height is
  -- set, as the Mail tab's list does, and the offset stays inside the list.
  local scroll = frame.Scroll
  if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
  local most = math.max(0, listH - (scroll:GetHeight() or 0))
  if (scroll:GetVerticalScroll() or 0) > most then scroll:SetVerticalScroll(most) end
  BindRows(frame)

  -- Height: six rows by default, the user's own height once they have
  -- dragged the grip, and never taller than the content or shorter than six
  -- rows. Width: the user's, between the window's narrowest and widest.
  -- Rows as the list holds them, the divider at its own height.
  local contentRows = math.max(count, 1)
  local maxH = RowsHeight(contentRows) - cutH
  local minH = math.min(RowsHeight(MIN_ROWS), maxH)
  frame:SetResizeBounds(WINDOW_WIDTH, minH, WINDOW_MAX_WIDTH, math.max(maxH, minH))
  -- Mid-drag the grip owns the size: a refresh the drag itself caused (the
  -- rows re-fill as the width changes) must not pull the window back.
  if frame.sizing then return end
  local wanted = frame.userHeight or math.min(RowsHeight(DEFAULT_ROWS), maxH)
  if wanted < minH then wanted = minH end
  if wanted > maxH then wanted = maxH end
  local width = math.max(WINDOW_WIDTH, math.min(WINDOW_MAX_WIDTH, frame:GetWidth() or WINDOW_WIDTH))
  frame:SetSize(width, wanted)
end

-- The top row -- whose box, the character picker, the search and its sort --
-- steps aside while the arrange mode's column header stands in its place,
-- and comes back as it was: each part as Refresh last left it, shown or
-- not (Refresh, while the header stands, records what it lays out and
-- hides it again). `set` is what Refresh shows or hides by itself; the rest
-- is always there.
MM.TOP_ROW = { "WhoBar", "SearchWrap", "Sort", set = {} }

function MM.HideTopRow(frame)
  local kept = frame._topKept
  if not kept then
    kept = {}
    frame._topKept = kept
  end
  local parts = MM.TOP_ROW
  for i = 1, #parts do
    local key = parts[i]
    local part = frame[key]
    if part then
      -- Recorded as the header first stands there; after that only what
      -- Refresh has just laid out again.
      if not frame._topHidden or parts.set[key] then kept[key] = part:IsShown() and true or false end
      part:Hide()
    end
  end
  if frame.SearchBox and frame.SearchBox.ClearFocus then frame.SearchBox:ClearFocus() end
  frame._topHidden = true
end

function MM.ShowTopRow(frame)
  if not frame._topHidden then return end
  frame._topHidden = nil
  local kept, parts = frame._topKept, MM.TOP_ROW
  for i = 1, #parts do
    local part = frame[parts[i]]
    if part and kept then part:SetShown(kept[parts[i]] and true or false) end
  end
end

-- The arrange mode over this window (Core/Arrange.lua): its column header
-- stands in the top row's place, over the list's lanes, and the list does
-- not move; the top row comes back as it was when the mode ends. The header
-- takes no more width than the rows do, so the window keeps its own.
function MM.ArrangeHost(frame)
  if not (frame and frame.Card) then return nil end
  if frame._arrangeHost then return frame._arrangeHost end
  local host = { owner = frame }
  -- The header's left edge is the rows' own (a unit inside the card's
  -- edge), so a lane's x is a heading's; its right edge is theirs while
  -- nothing scrolls, a unit inside the card's other edge, whether the list
  -- scrolls now or not; its top is the top row's.
  function host.PlaceStrip(strip)
    strip:SetPoint("TOPLEFT", frame, "TOPLEFT", 11, HEADER_Y)
    strip:SetPoint("RIGHT", frame.Card, "RIGHT", -1, 0)
  end
  -- Before the mode takes the list: the search is cleared, as its clear
  -- button clears it, so the rows the header arranges are the whole box.
  -- It does not come back when the mode ends.
  function host.Prepare()
    -- History's filters go as the search does, as on the Mail tab (3g).
    MM.Hist.Prepare(frame)
    local box = frame.SearchBox
    if box then
      if box:GetText() ~= "" then box:SetText("") end
      if box.ClearFocus then box:ClearFocus() end
    end
  end
  function host.OnEnter()
    MM.ClosePicker()
    MM.HideTopRow(frame)
  end
  function host.OnLeave()
    MM.ShowTopRow(frame)
  end
  -- What the header and the rows' marks read: the list's placement table
  -- (whose lanes RV.Place publishes), its rows, its scroll frame and the
  -- frame its rows stand in. Its rows are always one line.
  -- History's own while it is on screen (3g).
  function host.Spec()
    if MM.Hist.On(frame) then return frame.hist._histSpec end
    return MM.PlaceSpec(frame.ListChild)
  end
  function host.Pool()
    if MM.Hist.On(frame) then return frame.hist._hrows end
    return frame.Rows
  end
  function host.Scroll() return frame.Scroll end
  function host.List() return frame.ListChild end
  function host.TwoLine() return false end
  -- Which arrangement the list on screen follows: History's own while
  -- History shows (3g), and the mode may switch the list under it, as the
  -- Mail tab's own box does (its CanSwitch, ShowHistory).
  function host.History() return MM.Hist.On(frame) end
  function host.CanSwitch() return MM.Hist.Offered(frame) end
  function host.ShowHistory(on) MM.Hist.Set(frame, on) end
  -- Preview mail, from the overview (Arrange.lua): a new sample set in the
  -- box's place, from its top; switched off -- or the mode ending, which
  -- switches it off -- the box as it was, at the place it was scrolled to.
  -- The window sizes itself to its rows either way (Refresh), and so comes
  -- back to the size it had.
  function host.Preview(on)
    on = on and true or false
    if (frame._preview == true) == on then return end
    local scroll = frame.Scroll
    if on then
      frame._previewOffset = scroll:GetVerticalScroll() or 0
      local CT = ns.CollectTab
      if CT and CT.PreviewBuild then CT.PreviewBuild() end
      frame._preview = true
      scroll:SetVerticalScroll(0)
      Refresh(frame)
      return
    end
    frame._preview = nil
    local CT = ns.CollectTab
    if CT and CT.PreviewRelease then CT.PreviewRelease() end
    Refresh(frame)
    local most = math.max(0, (frame.ListChild:GetHeight() or 0) - (scroll:GetHeight() or 0))
    scroll:SetVerticalScroll(math.min(frame._previewOffset or 0, most))
    BindRows(frame)
  end
  -- The inspector docks beside this window, level with its top row -- the
  -- header, while it stands there.
  function host.Dock() return frame end
  function host.DockTop() return host.strip or frame.SearchWrap end
  frame._arrangeHost = host
  return host
end

-- The cog's click: the options below this window (OptionsPanel.Toggle),
-- standing by it while docking is on.
local function OpenOptions()
  local panel = ns.OptionsPanel
  if panel and type(panel.Toggle) == "function" then panel.Toggle(MM._frame, "memory") end
end

-- The grip's size of the player's own, as the Postbox window's grip keeps
-- one (UI.KeptWindowSize and its neighbours): Shift-click keeps the
-- size on screen in profile.mmWindow (keptW, keptH), so Reset settings
-- clears it with the other settings; a right-click goes back to it, and at
-- it, or with nothing kept, to the default width and six rows. Back at it,
-- the kept height is the player's height again, which Refresh honours
-- within the content's bounds as it does a dragged one.
MM.Grip = {}

-- The stored size, as stored: width, height, or nil with nothing kept.
function MM.Grip.Stored()
  local store = ns.Store.Get("profile.mmWindow")
  if type(store) ~= "table" then return nil end
  local w, h = tonumber(store.keptW), tonumber(store.keptH)
  if not (w and h) then return nil end
  return w, h
end

-- The kept size held to the window's bounds as Refresh last set them (the
-- height to the content), which is the size a right-click back to it
-- stands at. -> width, height, or nil with nothing kept.
function MM.Grip.Kept(frame)
  local w, h = MM.Grip.Stored()
  if not w then return nil end
  w = math.max(WINDOW_WIDTH, math.min(WINDOW_MAX_WIDTH, w))
  local minH, maxH
  if frame and frame.GetResizeBounds then
    local _
    _, minH, _, maxH = frame:GetResizeBounds()
  end
  minH, maxH = tonumber(minH), tonumber(maxH)
  if maxH and maxH > 0 and h > maxH then h = maxH end
  if minH and h < minH then h = minH end
  return w, h
end

-- Whether the window stands at the kept size (within half a unit).
function MM.Grip.AtKept(frame)
  local w, h = MM.Grip.Kept(frame)
  if not (w and frame) then return false end
  return math.abs((frame:GetWidth() or 0) - w) < 0.5 and math.abs((frame:GetHeight() or 0) - h) < 0.5
end

-- Shift-click: the size on screen kept as the player's own. Nothing
-- moves.
function MM.Grip.Keep(frame)
  local store = ns.Store.EnsurePath("profile.mmWindow", {})
  if type(store) ~= "table" or not frame then return end
  local w, h = frame:GetWidth() or WINDOW_WIDTH, frame:GetHeight() or RowsHeight(DEFAULT_ROWS)
  store.keptW = math.floor(math.max(WINDOW_WIDTH, math.min(WINDOW_MAX_WIDTH, w)) + 0.5)
  store.keptH = math.floor(math.max(1, h) + 0.5)
  MM.Grip.Hint(frame.ResizeButton, "saved")
end

-- Right-click: back to the kept size, or, at it or with nothing kept, the
-- default width and six rows (or the content, if less).
function MM.Grip.Reset(frame)
  local keptW, keptH = MM.Grip.Stored()
  local toKept = keptW ~= nil and not MM.Grip.AtKept(frame)
  frame.sizing = false
  frame.userHeight = toKept and keptH or nil
  frame.Scroll:SetVerticalScroll(0)
  frame:SetWidth(toKept and math.max(WINDOW_WIDTH, math.min(WINDOW_MAX_WIDTH, keptW)) or WINDOW_WIDTH)
  Refresh(frame)
  -- Once more after the layout has settled at the new size.
  C_Timer.After(0, MM.Grip.Settle)
  MM.Grip.Hint(frame.ResizeButton)
end

function MM.Grip.Settle()
  local frame = MM._frame
  if frame and frame:IsShown() then Refresh(frame) end
end

-- The grip's hint: the Postbox window's (UI.ShowGripHint), on this
-- window's kept size, its lists in a table of its own; `saved` is "saved"
-- just after a Shift-click kept it (OnEnter passes its own second
-- argument here, a boolean).
function MM.Grip.Hint(grip, saved)
  local UI = ns.MailboxUI
  if not (grip and UI and type(UI.ShowGripHint) == "function") then return end
  local frame = grip:GetParent()
  local w, h = MM.Grip.Kept(frame)
  local H = MM.Grip.H
  if not H then
    H = {}
    MM.Grip.H = H
  end
  UI.ShowGripHint(grip, H, w and math.floor(w + 0.5), h and math.floor(h + 0.5),
    w ~= nil and MM.Grip.AtKept(frame), saved == "saved")
end

-------------------------------------------------------------
-- 3g. History in this window (f212 U15)
--
-- The Mail tab's History clock in the top row, right of the name: the same
-- plate, art and clicks (CollectTab's RV.BuildClock), square at this row's
-- height. A click lists the History of the character whose box is on
-- screen -- the clock lit, Received and Sent joined to it, the search
-- narrowed as the Mail tab's is while they stand, History's rows, its line
-- at the foot -- and the lit clock's click, a right-click on it or on a
-- half, or a click on the name (no longer the lit plate) goes back to the
-- box. Every rule of the list is the Mail tab's History's, through its own
-- code (HistoryView's HV.Host): the rows and their columns, the search and
-- the every-character search, the halves, the sort and its filters and
-- their chips, the tooltips, the arrange mode over History's columns.
-- What stays this window's own: its height (six rows by default and at the
-- least, the player's after a drag, never taller than the list, the chips'
-- row added while it stands), its rows hover only (the window is dragged by
-- them, and away from a mailbox a click on a row answers nothing, as on
-- the box), Escape closing it, the picker on the name, and every way in
-- opening on the box: History ends as the window closes. Nothing here
-- reads the mailbox: the records are read as they were saved.
--
-- The row, left to right: the name (fitted to the room the row leaves it,
-- its count always whole: MM.FitPlate), the clock the snug step after it,
-- the halves over the clock's last column while History shows, then the
-- find plate at the far end, the base gap before it. At the narrowest
-- window the name gives way first in the box; in History the search gives
-- back what the name needs, down to its narrowest (the Mail tab's
-- RV.SearchLeast), before the name is cut. No wider window: 400 still.
-------------------------------------------------------------
MM.Hist = {}
do
  local HI = MM.Hist

  -- What HistoryView lends this window (its HV.Host), nil where it did not
  -- load.
  function HI.Glue()
    local CT = ns.CollectTab
    return CT and CT.HistoryHost or nil
  end

  -- Whether History is on screen in the window.
  function HI.On(frame)
    local h = frame and frame.hist
    return h ~= nil and h.viewMode == "history"
  end

  -- Whether the clock stands: History is kept (Options > General).
  function HI.Offered(frame)
    local G = HI.Glue()
    return frame ~= nil and frame.hist ~= nil and G ~= nil and G.Offered()
  end

  -- The search emptied without a draw, every-character search off, and
  -- what was open over the row shut: a search is a question about the
  -- list on screen, so the next one starts empty and on this character
  -- alone, as the Mail tab's does between its Inbox and History
  -- (AV.ResetSearch).
  local function Quiet(frame)
    frame.searchAll = false
    if frame.SearchAllButton then frame.SearchAllButton.Paint() end
    local box = frame.SearchBox
    if box and box:GetText() ~= "" then
      frame._searchQuiet = true
      box:SetText("")
      frame._searchQuiet = nil
    end
    if frame.Sort and frame.Sort.open then frame.Sort.open:Close() end
    MM.ClosePicker()
  end

  -- History in or out, from the top of the list, drawn once.
  function HI.Set(frame, on)
    local h, G = frame and frame.hist, HI.Glue()
    if not (h and G) then return end
    on = on and true or false
    if HI.On(frame) == on then return end
    if on and not G.Offered() then return end
    Quiet(frame)
    if on then
      G.Enter(h)
      -- The box's rows step aside, and with them the wash over its new
      -- mail (MM.Wash) and a fan open over one.
      MM.Wash.Stop()
      for i = 1, #frame.Rows do frame.Rows[i]:Hide() end
      local R = Rules()
      if R and R.FanCheck then R.FanCheck() end
      frame.Empty:SetWordWrap(true)
    else
      HI.Out(frame)
    end
    frame.Scroll:SetVerticalScroll(0)
    Refresh(frame)
  end

  -- The host's way in and out (the clock, the halves, RV.LeaveHistory).
  function HI.SetFrom(h, on) HI.Set(h.owner, on) end

  -- History let go, and the list's words the box's again. Drawn by the
  -- caller.
  function HI.Out(frame)
    HI.Glue().Leave(frame.hist)
    frame.Empty:SetWordWrap(false)
    frame.Empty:SetText(L["EMPTY_LIST_SEARCH"])
  end

  -- Out of History without a draw: the window closing, a box asked for
  -- (MM.OpenCharacter), the records emptied (MM.DataCleared). Their
  -- caller draws, or the next open does.
  function HI.Leave(frame)
    if not HI.On(frame) then return end
    Quiet(frame)
    HI.Out(frame)
    if frame.Scroll then frame.Scroll:SetVerticalScroll(0) end
  end

  -- The arrange mode takes the list (MM.ArrangeHost's Prepare): History's
  -- filters go as the search does, and their chips with them, as on the
  -- Mail tab.
  function HI.Prepare(frame)
    if not HI.On(frame) then return end
    if HI.Glue().Prepare(frame.hist) then Refresh(frame) end
  end

  -- The host's measuring sample: a row of this window's, in the faces the
  -- Mail tab's rows are measured in (the box's first, or one made for it,
  -- out of sight until the box binds it).
  function HI.Sample(h)
    local frame = h.owner
    local row = frame.Rows[1]
    if not row then
      row = MM.NewRow(frame.ListChild)
      row:Hide()
      frame.Rows[1] = row
    end
    return row
  end

  -- The width the window stands past its smallest (MM.SenderPast's).
  function HI.Past(h)
    local past = math.floor((h.owner:GetWidth() or WINDOW_WIDTH) - WINDOW_WIDTH + 0.5)
    return past > 0 and past or 0
  end

  function HI.Redraw(h) Refresh(h.owner) end

  -- The chips' row's room over the list: the Mail tab's tight gap either
  -- side of it, less this window's own gap under its top row.
  function HI.Strip()
    local G = HI.Glue()
    local tight = ns.Theme.Metrics.tightGap or 4
    return -HEADER_Y + HEADER_H + 2 * tight + (G and G.CHIP_H or 18) - CHROME_TOP
  end

  -- The chips came or went (RV.PaintStrip): the list hangs under them.
  -- The window's height follows in the draw that showed them.
  function HI.StripMoved(h, on)
    local frame = h.owner
    frame.Card:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -(CHROME_TOP + (on and HI.Strip() or 0)))
  end

  -- Built with the window (Build), after its row, list and words.
  function HI.Build(frame)
    local G = HI.Glue()
    if not G or frame.hist then return end
    frame.hist = G.New(frame, frame.WhoBar, {
      height = HEADER_H, list = frame.ListChild, scroll = frame.Scroll, search = frame.Search,
      sort = frame.Sort, card = frame.Card, empty = frame.Empty,
      sample = HI.Sample, past = HI.Past, redraw = HI.Redraw, set = HI.SetFrom,
      rowRule = HoverOnly, stripMoved = HI.StripMoved,
    })
    local clock = frame.WhoBar.history
    clock:SetSize(HEADER_H, HEADER_H)
    clock:SetPoint("LEFT", frame.Who, "RIGHT", ns.Theme.Metrics.space.snug, 0)
    clock:SetShown(G.Offered())
    -- The row laid out again as the window's width changes (HI.Bar).
    frame:HookScript("OnSizeChanged", HI.Resized)
  end

  function HI.Resized(frame, width)
    if width and frame._barW ~= width then
      frame._barW = width
      HI.Bar(frame)
    end
  end

  -- The row after the name (PaintWho measured it): the clock, the halves
  -- while History shows, the search's width, and the name fitted to the
  -- room that leaves it. Only what changed is set.
  function HI.Bar(frame)
    local plate = frame.Who
    if not (plate and plate.natW and frame.Search) then return end
    local M = ns.Theme.Metrics
    local h, G = frame.hist, HI.Glue()
    local on = HI.On(frame)
    -- The row: from the name's left end (PAD) to the find plate's right
    -- (PAD - 2 in from the window's edge).
    local row = (frame:GetWidth() or WINDOW_WIDTH) - PAD - (PAD - 2)
    local left = 0
    local clock = h and G and frame.WhoBar.history
    if clock then
      local offered = G.Offered()
      if clock:IsShown() ~= offered then clock:SetShown(offered) end
      if offered then left = M.space.snug + HEADER_H end
      local sidesW = G.Sides(h)
      if sidesW > 0 then left = left + sidesW - 1 end
    end
    -- While History's halves stand, the search gives back what the name
    -- needs, down to its narrowest (the Mail tab's rule, LayoutViewToggle).
    local endW = frame.Search.endW or 0
    local searchW = SEARCH_W
    if on then
      local want = SEARCH_W + endW + math.min(plate.natW, MM.PLATE_MAX + (plate.lead or 0))
      local give = math.max(0, SEARCH_W - G.SearchLeast(h))
      searchW = SEARCH_W - math.min(give, math.max(0, math.ceil(want - (row - left - M.gap))))
    end
    if frame._searchW ~= searchW then
      frame._searchW = searchW
      frame.SearchWrap:SetWidth(searchW + endW)
    end
    -- Its words for that width: History's where they fit.
    if h and G then G.FitPlaceholder(h, searchW) end
    local room = row - left - M.gap - searchW - endW
    if plate._fitAt == nil or plate._fitRoom ~= room then
      plate._fitAt, plate._fitRoom = true, room
      MM.FitPlate(plate, room)
    end
  end

  -- The plate's words for whose History is on screen: the box's count, as
  -- the box's draw has it (the tally's, MM.RowsFor). One table, kept.
  local INFO = {}
  function HI.Info(v)
    local myRealm, myName = Me()
    local realm, name = v and v.realm or myRealm, v and v.name or myName
    local t = MM.Tally(realm, name)
    INFO.realm, INFO.name, INFO.box, INFO.more = realm, name, t.box, t.more
    return INFO
  end

  -- Refresh while History is on screen: the row as the box's draw lays it,
  -- the list, the foot and the window's height by this window's rule.
  function HI.Refresh(frame)
    local h, G = frame.hist, HI.Glue()
    -- History no longer kept (Options > General, Never): the box.
    if not G.Offered() then
      HI.Leave(frame)
      return Refresh(frame)
    end
    local v = frame.viewing
    -- What the host reads of the window, as it stands now.
    h._alt, h._searchAll, h._preview, h._topHidden = v, frame.searchAll == true, frame._preview, frame._topHidden
    local characters = MM.Characters()
    local info = HI.Info(v)
    MM.PaintCap(frame.Picker, info.realm, info.name)
    local others, hiddenN = MM.HasOthers(characters)
    others = (others and true or false) or v ~= nil
    -- History's sort and filter, and its chips (the sort's `over`).
    frame.Sort.Paint()
    frame.Search.PaintJoin()
    -- The every-character toggle while another character has History (or
    -- Sent) to search.
    frame.Search.Place(G.Toggle(h))
    PaintWho(frame, info, others or (tonumber(hiddenN) or 0) > 0)
    if frame._topHidden then MM.HideTopRow(frame) end

    local query = G.Query(frame.SearchBox and frame.SearchBox:GetText() or "")
    local count = G.Build(h, query)
    local note, empty, filtered = G.Words(h, count, query)
    -- The foot: History's own line, as the Mail tab's.
    if frame._footText ~= note then
      frame._footText = note
      frame.Status:SetText(note)
    end
    frame._footAge = nil
    -- With nothing listed, the list's words where it stands.
    frame.Card:Show()
    if count == 0 then frame.Empty:SetText(empty) end
    frame.Empty:SetShown(count == 0)
    frame._list = h._history
    frame._rule = nil
    local listH = count * ROW_PITCH - ROW_GAP
    frame.ListChild:SetHeight(math.max(1, listH))
    local scroll = frame.Scroll
    if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
    local most = math.max(0, listH - (scroll:GetHeight() or 0))
    if (scroll:GetVerticalScroll() or 0) > most then scroll:SetVerticalScroll(most) end
    HI.Bind(frame)

    -- This window's height rule (Refresh's), with the chips' row's room
    -- while it stands. With nothing listed the list is its words, one row;
    -- three while Clear filter stands under them.
    local extra = h._stripOn and HI.Strip() or 0
    local maxH = RowsHeight(count > 0 and count or (filtered and 3 or 1)) + extra
    local minH = math.min(RowsHeight(MIN_ROWS) + extra, maxH)
    frame:SetResizeBounds(WINDOW_WIDTH, minH, WINDOW_MAX_WIDTH, math.max(maxH, minH))
    if frame.sizing then return end
    local wanted = frame.userHeight or math.min(RowsHeight(DEFAULT_ROWS) + extra, maxH)
    if wanted < minH then wanted = minH end
    if wanted > maxH then wanted = maxH end
    local width = math.max(WINDOW_WIDTH, math.min(WINDOW_MAX_WIDTH, frame:GetWidth() or WINDOW_WIDTH))
    frame:SetSize(width, wanted)
  end

  -- BindRows while History is on screen: its rows the viewport shows, as
  -- the box's are bound (the arrange mode told before and after, the
  -- look's ground under the empty part, the tooltip following its row).
  function HI.Bind(frame)
    local h, G = frame.hist, HI.Glue()
    local A = ns.Arrange
    local arranging = A ~= nil and A.host ~= nil and A.host.owner == frame
    if arranging and A.ListPlacing then A.ListPlacing(frame) end
    -- The width past the smallest, for the sender's column as the window
    -- is dragged (the Mail tab's RV.SenderResized): a list walked at the
    -- smallest is walked once more as the window first grows past it.
    local past = HI.Past(h)
    if past > 0 and (h._senderPast or 0) <= 0 and h._senderFull == false and not frame._senderAsk
        and C_Timer and C_Timer.After then
      frame._senderAsk = true
      C_Timer.After(0, MM.SenderRefresh)
    end
    h._senderPast = past
    G.Bind(h)
    if arranging and A.ListPlaced then A.ListPlaced(frame) end
    local listGround = ns.Theme.ListGround
    if listGround then listGround(frame.Scroll, frame.ListChild, #h._history, ROW_PITCH, 0, ROW_GAP, frame.Empty) end
    ns.Theme.TipFollow(frame.ListChild)
  end
end

local function Build()
  if MM._frame then return MM._frame end

  local frame = CreateFrame("Frame", "PostboxMailMemoryFrame", UIParent,
                            "BasicFrameTemplateWithInset")
  frame:SetSize(WINDOW_WIDTH, RowsHeight(DEFAULT_ROWS))
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:SetResizable(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  -- The pointer comes onto the window: the foot says how long ago the box
  -- was seen as of now (MM.FootAgain).
  frame:HookScript("OnEnter", MM.FootAgain)
  frame:Hide()

  -- A floating note over the game world: readable always, whatever opacity
  -- the main window runs at. Skin.ApplyBgOpacity honours this flag.
  frame.__pbEuiAlwaysOpaque = true

  -- TitleText is not guaranteed on this template across the two declared
  -- interface versions; same guard as the options panel.
  if frame.SetTitle then
    frame:SetTitle(L["MEMORY_TITLE"])
  elseif frame.TitleText then
    frame.TitleText:SetText(L["MEMORY_TITLE"])
  end
  ns.Theme.ApplyFrameTheme(frame)
  ns.Core.UI.Helpers.RegisterEscClose(frame)

  -- The foot: when the box was seen, left-aligned, stopping short of the grip.
  -- Truncates with an ellipsis; the whole line is the tooltip when it did.
  frame.Status = ns.Theme.CreateText(frame, "secondary")
  frame.Status:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 8)
  frame.Status:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -26, 8)
  frame.Status:SetJustifyH("LEFT")
  frame.Status:SetWordWrap(false)
  if ns.Theme.OnWindow then ns.Theme.OnWindow(frame.Status, "solid", "LEFT") end
  frame.StatusHit = CreateFrame("Frame", nil, frame)
  frame.StatusHit:SetAllPoints(frame.Status)
  HoverOnly(frame.StatusHit)
  frame.StatusHit:SetScript("OnEnter", function(self)
    MM.FootAgain()
    if not (frame.Status.IsTruncated and frame.Status:IsTruncated()) then return end
    ns.Theme.TipBegin(self)
    ns.Theme.TipTitle(frame.Status:GetText())
    GameTooltip:Show()
  end)
  frame.StatusHit:SetScript("OnLeave", function() GameTooltip:Hide() end)

  BuildSearch(frame)
  BuildHeader(frame)

  local card = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  card:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -CHROME_TOP)
  card:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -10, CHROME_BOTTOM)
  ns.Theme.ApplyList(card)
  frame.Card = card

  -- The rows run to the card's edge while nothing scrolls, and stop short of
  -- the bar only while it is there (Theme's slim bar calls this).
  local gutter = ns.Theme.Metrics.scrollGutter or 16
  frame.Scroll = CreateFrame("ScrollFrame", nil, card, "UIPanelScrollFrameTemplate")
  frame.Scroll:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
  frame.Scroll:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -gutter, 1)
  frame.Scroll.scrollBarHideable = 1
  -- As the Mail tab's list: rows end at the card's edge.
  if frame.Scroll.SetClipsChildren then frame.Scroll:SetClipsChildren(true) end
  frame.Scroll.__pbGutter = function(scrolling)
    frame.Scroll:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -(scrolling and gutter or 1), 1)
  end
  ns.Theme.SlimScrollBar(frame.Scroll, card, 1)

  -- "Nothing matches.", centred in the card while a search finds nothing
  -- (Refresh): the Mail tab's line for it, in its words.
  frame.Empty = ns.Theme.CreateText(card, "secondary")
  frame.Empty:SetPoint("TOPLEFT", card, "TOPLEFT", 8, 0)
  frame.Empty:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -8, 0)
  frame.Empty:SetJustifyH("CENTER")
  frame.Empty:SetJustifyV("MIDDLE")
  frame.Empty:SetWordWrap(false)
  frame.Empty:SetText(L["EMPTY_LIST_SEARCH"])
  frame.Empty:Hide()

  -- The rows are the scroll frame's full width: the child follows it.
  frame.ListChild = CreateFrame("Frame", nil, frame.Scroll)
  frame.ListChild:SetWidth(WINDOW_WIDTH - 20 - 2 - gutter)
  frame.Scroll:SetScrollChild(frame.ListChild)
  -- A size change re-binds the rows (never a rebuild from inside the
  -- resize): the width reaches the rows through the child, and the offset
  -- stays inside the list.
  frame.Scroll:HookScript("OnSizeChanged", function(self, width, height)
    if width and width > 10 and math.abs((frame.ListChild:GetWidth() or 0) - width) > 0.5 then
      frame.ListChild:SetWidth(width)
    end
    local most = math.max(0, (frame.ListChild:GetHeight() or 0) - (height or self:GetHeight() or 0))
    if (self:GetVerticalScroll() or 0) > most then self:SetVerticalScroll(most) end
    if frame:IsShown() then BindRows(frame) end
  end)
  frame.Scroll:HookScript("OnVerticalScroll", function(self)
    BindRows(frame)
    -- Any scroll closes a fan standing in the list: its row holds other mail.
    local R = Rules()
    if R and R.FanScrolled then R.FanScrolled(self) end
  end)
  -- The list ends where its rows end, as the Mail tab's does: a quality mark
  -- reaching past the last row's foot does not lengthen the scroll.
  frame.Scroll:HookScript("OnScrollRangeChanged", function(self)
    local R = Rules()
    if R and R.HoldRange then R.HoldRange(self) end
  end)

  frame.Rows = {}
  -- A click on a character's heading, among every box's matches.
  frame._onHeader = function(realm, name) OnHeader(frame, realm, name) end
  -- History in this window: its clock in the top row, its list in this
  -- one (3g).
  MM.Hist.Build(frame)

  -- The grip changes both: once the user has chosen a size it is theirs for
  -- the session; Refresh keeps honouring it within the content's bounds.
  -- The same three gestures as the Postbox window's grip (MM.Grip):
  -- Shift-click keeps the size as the player's own, a right-click
  -- goes back to it, and from it to the default width and six rows (or the
  -- content, if less).
  local grip = ns.Core.UI.Helpers.CreateResizeButton(frame, function(self)
    self.sizing = false
    self.userHeight = self:GetHeight()
  end, function(self)
    self.sizing = true
  end, nil, MM.Grip.Reset, nil, MM.Grip.Keep)
  frame.ResizeButton = grip
  -- Its hint shows as the Postbox window's does (UI.FollowGripHint).
  if grip and ns.MailboxUI and ns.MailboxUI.FollowGripHint then
    ns.MailboxUI.FollowGripHint(grip, MM.Grip.Hint)
  end
  frame:HookScript("OnHide", function()
    MM.ClosePicker()
    -- History ends with the window: the next open is the box (3g).
    MM.Hist.Leave(frame, true)
    -- The wash over new mail ends with the window (MM.Wash).
    MM.Wash.Stop()
    -- A fan open over the window's rows goes with it.
    local R = Rules()
    if R and R.FanGone then R.FanGone(frame.Scroll) end
    -- The arrange mode ends with the window it was opened in.
    if ns.Arrange and ns.Arrange.LeaveIf then ns.Arrange.LeaveIf(frame) end
    -- Its order back to the newest first, while Remember sort order is off.
    local UI = ns.MailboxUI
    if UI and type(UI.LetGoListSort) == "function" then UI.LetGoListSort("memory") end
  end)
  -- Shown while the arrange mode is open over the Postbox window: this
  -- window's Escape entry, added as it was built, is taken by the mode as
  -- the ones it found when it began were, so an Escape in combat steps the
  -- mode back rather than closing this window (Arrange.lua, section 5).
  frame:HookScript("OnShow", function()
    local arrange = ns.Arrange
    if arrange and arrange.host and arrange.GuardEscape then arrange.GuardEscape() end
  end)

  -- Same expression as the options panel and the recipient manager: let an
  -- active host-UI skin restyle the shell, whichever entry point it offers.
  local applyWindow = ns.Skin and (ns.Skin.ApplyWindow or ns.Skin.Apply)
  if applyWindow then applyWindow(frame) end

  -- The cog and its key, as the Postbox window has them: the same cog
  -- (MailboxUI's, so the two look and answer alike in every style), opening
  -- the options below this window, and right of it the key, since the rows
  -- here are the Mail tab's rows and arranging them is as close as the
  -- window. After the skin, so they stand in the bar the skin drew. The
  -- Postbox style centres its bar's children on the strip it draws (and
  -- seats the cog there again on every refresh); the other looks keep the
  -- template's bar, where the cog's own offsets are right.
  local UI = ns.MailboxUI
  if UI and type(UI.BuildOptionsButton) == "function" then
    frame.OptionsButton = UI.BuildOptionsButton(frame, ns.Theme, OpenOptions)
    local strip = frame.__pbModernStrip
    if strip and UI.SeatCog then
      UI.SeatCog(frame.OptionsButton, strip)
    elseif strip then
      frame.OptionsButton:ClearAllPoints()
      frame.OptionsButton:SetPoint("LEFT", strip, "LEFT", 5, 0)
    end
  end
  -- The key anchored to the cog by its left edge, so it follows the cog
  -- wherever a skin seats it and its lit Done widens to the right.
  local arrange = ns.Arrange
  if arrange and arrange.BuildToggle then
    frame.ArrangeButton = arrange.BuildToggle(frame, function(button)
      local cog = frame.OptionsButton
      if cog then
        -- AR.COG_GAP clear of the cog's box, as on the Postbox window.
        button:SetPoint("LEFT", cog, "RIGHT", arrange.COG_GAP or 1, 0)
        return
      end
      local strip = frame.__pbModernStrip
      if strip then
        button:SetPoint("LEFT", strip, "LEFT", 5, 0)
      else
        local hostBar = (not ns.Theme.NativeLook() and (_G.EllesmereUI or _G.ElvUI)) and true or false
        button:SetPoint("TOPLEFT", frame, "TOPLEFT", 5, hostBar and -4 or -2)
      end
    end, function() return MM.ArrangeHost(frame) end)
  end
  -- Its glyph before its title, clear of the cog and the key beside it.
  if ns.Theme.TitleGlyph then ns.Theme.TitleGlyph(frame, "memory") end

  MM._frame = frame
  return frame
end

-------------------------------------------------------------
-- 4. Public API
-------------------------------------------------------------

-- The options panel's row switches: repaint the window if it is showing. A
-- hidden window is filled fresh on its next open anyway.
function MM.Refresh()
  local frame = MM._frame
  if frame and frame:IsShown() then Refresh(frame) end
end

-- Item names a search was missing have arrived (Helpers.OnSearchNames): the
-- window again, once, if it is showing a search. Nothing otherwise.
function MM.SearchNamesArrived()
  local frame = MM._frame
  if frame and frame:IsShown() and SearchQuery(frame) ~= "" then Refresh(frame) end
end
if ns.Helpers and ns.Helpers.OnSearchNames then ns.Helpers.OnSearchNames(MM.SearchNamesArrived) end

-- The rows on screen bound again where they stand, without re-reading the
-- box: the arrange mode's pointer moved (Core/Arrange.lua).
function MM.Rebind()
  local frame = MM._frame
  if frame and frame:IsShown() and frame._list then BindRows(frame) end
end

-- What this file keeps -- mailMemory, mailWatch, mailHistory, mailSent, hiddenChars, auctionPosts --
-- was emptied from outside it (Options, Reset everything), each table where
-- it stands. The character list is remembered against those same tables,
-- so it is told here; the character list's popup closes, and the window,
-- which may be on a box that no longer exists, goes back to the character
-- being played. This visit's own look at an open mailbox is not a record
-- and stays. The caller repaints (MM.Refresh).
function MM.DataCleared()
  CharactersChanged()
  -- What a sold auction's row was told by (2e, History, the memory).
  local CT = ns.CollectTab
  if CT and type(CT.SoldReset) == "function" then CT.SoldReset() end
  MM.HistoryChanged()
  MM.SentChanged()
  MM.ClosePicker()
  -- The mail remembered past the Mail tab's list was read from those
  -- records: let go, and read again at the next look from what is left (3c).
  MM.Remembered.Reset()
  local frame = MM._frame
  if not frame then return end
  -- The records History lists were emptied with the rest: the box (3g).
  MM.Hist.Leave(frame)
  frame.viewing = nil
  frame.searchAll = false
  if frame.SearchAllButton then frame.SearchAllButton.Paint() end
  if frame.Scroll then frame.Scroll:SetVerticalScroll(0) end
end

-- Every way in -- the minimap icon, the addon compartment, /postbox mail --
-- comes here, and all of them do the same thing. Away from a mailbox: this
-- window, on the character being played, beside the minimap. At a mailbox
-- the Postbox window already shows the other characters (its Mail tab's
-- character picker), so that is what opens. And with Mail Memory switched
-- off, a line saying where to switch it on, rather than a dead click.
function MM.Toggle()
  if not MemoryEnabled() then
    ns.Print(L["MEMORY_OFF"])
    return
  end
  local state = MailboxState()
  if state and state.mailboxOpen then
    -- The press of this very click just closed the character list (its
    -- click-away): that was the toggle, and it is done.
    local picker = MM._picker
    local now = type(GetTime) == "function" and GetTime() or nil
    if picker and picker.closedAt and now and now - picker.closedAt < 0.5 then
      picker.closedAt = nil
      return
    end
    local UI = ns.MailboxUI
    if UI and type(UI.ShowCharacterPicker) == "function" then UI.ShowCharacterPicker() end
    return
  end

  local frame = Build()
  if frame:IsShown() then
    frame:Hide()
    return
  end

  -- Every open starts on the character being played, unsearched, on its
  -- box (History is left as the window closes, 3g).
  frame.viewing = nil
  frame.searchAll = false
  if frame.SearchAllButton then frame.SearchAllButton.Paint() end
  if frame.SearchBox then frame.SearchBox:SetText("") end
  frame.Scroll:SetVerticalScroll(0)
  Refresh(frame)
  frame:ClearAllPoints()
  local minimap = _G.Minimap
  if minimap then
    frame:SetPoint("TOPRIGHT", minimap, "TOPLEFT", -10, 0)
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
  end
  frame:Show()
  frame:Raise()
  if ns.Skin and ns.Skin.Refresh then pcall(ns.Skin.Refresh, frame) end
  -- The mail that came since it was last open, lit for a moment (MM.Wash).
  MM.Wash.Start(frame)
end

-- Everything the minimap tooltip needs to describe the mailbox in one read,
-- or nil when there is nothing recorded to describe. Assembled here rather
-- than in the icon so the tooltip and the memory window can never tell
-- different stories about the same snapshot.
-- `most`: how many of the auctions noted since to list (`pending`; nil, all
-- of them); `pendingN` says how many there are.
function MM.MailboxSummary(most)
  if not MemoryEnabled() then return nil end
  -- The one tally (MM.Tally), read before anything else asks for it: at a
  -- mailbox this visit's look, away from one the record and what was noted
  -- since. It settles a look a missed close left behind, so the record read
  -- next is the one it counted.
  local t = MM.Tally()
  local count, stuck, unlisted, noted, more = t.collect, t.stuck, t.unlisted, t.pending, t.more
  local finished = t.finished
  -- The mail Postbox sent it since (the tally's `sent`, in `pending`): by
  -- the character that sent it, not the auction house's.
  local sent = tonumber(t.sent) or 0
  local returning = tonumber(t.returning) or 0
  noted = noted - sent - returning
  local myRealm, myName, seenAt = t.realm, t.name, t.seenAt
  local snap = live or StoredSnapshot()
  if not snap then return nil end

  -- Two lists, not one with a footnote: a refused mail is still holding
  -- your item, but "waiting to collect" and "the server would not give me
  -- this" are different problems with different answers, and reading a
  -- sender under the first heading and then a count under a separate
  -- refusal line made one mail look like two. So `waiting` is the tally's
  -- mail to collect (`collect`) less the refused ones, which `stuck`
  -- says: the mail in the record still waiting, by sender (`groups`); the
  -- mail the server held past what the visit listed (`unlisted`); and the
  -- auctions noted since, which are the auction house's and are counted in
  -- its group. The read mail kept is `finished`, its own line.
  local mails = snap.mails or {}

  local function GroupsFor(wantStuck)
    local order, counts = WaitingBySender(snap, wantStuck)
    if #order == 0 then return nil end
    local out = {}
    for i = 1, #order do
      out[i] = { name = order[i], count = counts[order[i]] }
    end
    return out
  end

  local groups = GroupsFor(false)
  if noted > 0 then
    groups = groups or {}
    local house
    for i = 1, #groups do
      if ns.Helpers.IsAuctionHouse(groups[i].name) then
        house = groups[i]
        break
      end
    end
    if house then
      house.count = house.count + noted
    else
      groups[#groups + 1] = { name = L["MEMORY_FROM_AH"], count = noted }
    end
  end
  if sent > 0 and MM.SentRowsInto then
    groups = groups or {}
    local rows = {}
    MM.SentRowsInto(rows, myRealm, myName, seenAt, time())
    for i = 1, #rows do
      local who = rows[i].sender or L["MEMORY_SENDER_UNKNOWN"]
      local found
      for j = 1, #groups do
        if groups[j].name == who then found = groups[j] break end
      end
      if found then found.count = found.count + 1 else groups[#groups + 1] = { name = who, count = 1 } end
    end
  end
  -- The mail coming back, by the box it comes back from (MM.Returning).
  if returning > 0 and MM.Returning then
    groups = groups or {}
    local from = {}
    MM.Returning(myRealm, myName, seenAt, time(), from)
    for i = 1, #from do
      local who = from[i]
      local found
      for j = 1, #groups do
        if groups[j].name == who then found = groups[j] break end
      end
      if found then found.count = found.count + 1 else groups[#groups + 1] = { name = who, count = 1 } end
    end
  end
  if noted > 0 or sent > 0 or returning > 0 then
    table.sort(groups, function(a, b)
      if a.count ~= b.count then return a.count > b.count end
      return a.name < b.name
    end)
  end

  -- By all three detectors, as Mail Memory's rows are (ArrivedSince).
  local arrived, newFrom = ArrivedSince(snap)

  local pending, grouped
  if MM.PendingSummary then
    local list, _, lines = MM.PendingSummary(most)
    pending, grouped = list, lines
  end
  -- s43: auctions ended of one item are one arrival line (PendingSummary):
  -- the tooltip's "and N more" counts the lines it leaves out.
  local pendingN = noted - (tonumber(grouped) or 0)

  return {
    groups      = groups,
    stuckGroups = GroupsFor(true),
    waiting     = count - stuck,
    stuck       = stuck,
    unlisted    = unlisted,
    -- Read mail holding nothing, still in date: in the box, nothing to take.
    finished    = finished,
    -- (s42 R02: "?" where its number may be out of date, MM.Stale.)
    more        = more,
    total       = #mails,
    seenAt      = snap.seenAt,
    arrived     = arrived,
    newFrom     = arrived and newFrom or nil,
    pending     = pending,
    pendingN    = pendingN,
    -- s33 mmcount: the sales noted whose gold has not landed, in no count.
    onWay       = t.onWay,
    -- And the sales heard of them, a note of several parts each one.
    waySales    = t.waySales,
    -- f205: why the count is "N+" (MM.WHY, MM.MoreWhy); 0 without one.
    moreWhy     = more == true and t.moreWhy or 0,
  }
end

-- One line for /postbox debug: everything needed to see why a badge did or
-- did not show, without asking for a reproduction.
function MM.Diagnose()
  local snap = live or StoredSnapshot()
  local parts = {}
  parts[#parts + 1] = MemoryEnabled() and "on" or "OFF"
  if snap then
    parts[#parts + 1] = string.format("%d mails, seen %ds ago",
      #(snap.mails or {}), math.max(0, time() - (tonumber(snap.seenAt) or 0)))
    parts[#parts + 1] = "newSince " .. tostring(snap.newSince == true)
    -- s42 R02: its unread mail opened elsewhere (MM.Stale), and how long ago.
    if snap.staleAt then parts[#parts + 1] = string.format("stale %ds ago", time() - (tonumber(snap.staleAt) or 0)) end
    local triple = SenderTriple()
    parts[#parts + 1] = string.format("baseNew %s | tripleChanged %s",
      tostring(snap.baseNew),
      tostring(snap.baseFrom ~= nil and triple ~= nil and triple ~= snap.baseFrom))
  else
    parts[#parts + 1] = "no snapshot"
  end
  parts[#parts + 1] = "pending evt " ..
    (lastPendingAt and string.format("%ds ago (%s)", time() - lastPendingAt, lastPendingVerdict)
     or lastPendingVerdict)
  -- The auctions noted since the last visit (2g), and for the newest which
  -- signals said it: 1 its event, 2 the auction house's notice, 4 the
  -- commodity purchase's own event, added up. What each client sends for a
  -- buyout, a sale, a cancel is read here, not guessed.
  do
    local realm, name = Me()
    local watch = WatchFor(realm, name, false)
    local pending = watch and type(watch.pending) == "table" and watch.pending or nil
    local last = pending and pending[#pending]
    -- And the one before it, with how long before: two entries for one
    -- purchase show here as the same kind seconds apart.
    local prior = pending and pending[#pending - 1]
    local over = watch and type(watch.over) == "table" and watch.over or nil
    -- (Every sale heard; where one purchase's parts are one mail, its mails.)
    local landed, onWay, _, sales = LivePendingCount(watch, time(), snap and tonumber(snap.seenAt) or 0, true)
    parts[#parts + 1] = string.format("auctions noted %d, sales on their way %d%s%s%s%s%s", landed, sales,
      sales ~= onWay and string.format(" in %d mails", onWay) or "",
      last and string.format(" (last %s, signals %s, id %s)", tostring(last.k), tostring(last.s), tostring(last.a)) or "",
      (last and prior) and string.format(" (before it %s, signals %s, %ds earlier)", tostring(prior.k), tostring(prior.s),
        (tonumber(last.t) or 0) - (tonumber(prior.t) or 0)) or "",
      (watch and type(watch.unlisted) == "table") and string.format(", %d known unlisted", #watch.unlisted) or "",
      -- s33 tiles: the notes past the cap, in their items' tallies (2g).
      over and string.format(", %d in %d item tallies", MM.Auctions.OverMails(over), #over) or "")
  end
  -- The two structural tells: a stranded live capture means a close signal
  -- was missed; a false registration means this client refused an event
  -- name outright.
  parts[#parts + 1] = "liveHeld " .. tostring(live ~= nil)
  local failed = {}
  for name, ok in pairs(registered) do
    if not ok then failed[#failed + 1] = name end
  end
  parts[#parts + 1] = (#failed == 0) and "events ok"
    or ("events FAILED: " .. table.concat(failed, ","))
  local hasNew, a, b, c = MM.ReadMailFlags()
  parts[#parts + 1] = "HasNewMail " .. tostring(hasNew)
  parts[#parts + 1] = string.format("login %s | closed %ds ago",
    loginAt and string.format("%ds ago", time() - loginAt) or "unseen",
    math.max(0, time() - closedAt))
  parts[#parts + 1] = "senders " .. table.concat({ tostring(a), tostring(b), tostring(c) }, "/")
  return table.concat(parts, " | ")
end

-------------------------------------------------------------
-- 5. Event wiring
--
-- Registered once at load; every handler stands down in one comparison
-- while no mailbox session is open, which is this module's idle state.
-------------------------------------------------------------

-- The arrival watch. UPDATE_PENDING_MAIL fires when the client's pending
-- set CHANGES -- the only arrival signal the API offers once unread mail
-- already sits in the box (HasNewMail stays true throughout, so its VALUE
-- proves nothing; only the event does). Two time guards keep the event
-- honest: the client fires one at login to establish state (not an
-- arrival), and closing the mailbox churns the pending set (also not an
-- arrival). Marking the SAVED record costs one field write per real event,
-- of which the client sends a handful an hour at most.
local LOGIN_SETTLE = 10
local CLOSE_SETTLE = 5

-- s33 mmcount: when a mailbox last closed this session (0: none), for the
-- minimap icon's held drop (MinimapButton, Reevaluate).
function MM.ClosedAt() return closedAt end

-- The last pending-mail events of this session, for /postbox debug: each
-- one's verdict, whether the sound played, how long since the mailbox
-- closed and since the loading screen, whether unread mail was left at the
-- last close (the saved record's baseNew) and whether the latest-senders
-- line has changed since (Arrived's comparison). Eight records made once
-- and written over in turn; nothing is saved, so a /reload empties it.
-- The sound's word is MB.NotifyArrival's: yes or no, or why (f88 S01, S06):
-- "held" while it waits for a sale's notice, then how the wait ended
-- (log.Resolve: played after it, or a sale's sound took its place);
-- "after sale", the echo of a notice; "sale lands", quiet for a sale's
-- gold. A sold notice's line says what MB.NotifySale played. Every word is
-- a constant string, so a record costs what it did.
do
  local SIZE = 8
  local ring = {}
  -- (`a`, `made`, `f`: a sold notice's auction id and what it made, log.Sold.)
  for i = 1, SIZE do ring[i] = { at = 0, bare = false, a = false, made = false, f = false } end
  -- `n`: events written this session. `played`: the event being handled
  -- played the sound (OnPendingMail, MB.NotifyArrival's answer). `held`:
  -- the event whose sound is waiting (its `n`), or nil.
  local log = { n = 0, played = false, held = nil }
  MM.PendingLog = log

  -- `bare`: an auction house notice, recorded for its moment only (the
  -- record's mail fields are a pending-mail event's).
  function log.Note(verdict, played, bare)
    local n = log.n + 1
    log.n = n
    local e = ring[(n - 1) % SIZE + 1]
    local now = time()
    if type(played) ~= "string" then played = played and true or false end
    e.at, e.verdict, e.played = now, verdict, played
    -- A sound left waiting: its wait's end is written on this record.
    if played == "held" then log.held = n end
    e.closed = closedAt > 0 and now - closedAt or nil
    e.loaded = loginAt and now - loginAt or nil
    e.bare = bare and true or false
    e.a, e.made, e.f = false, false, false
    if bare then return end
    local snap = StoredSnapshot()
    e.unread = snap and snap.baseNew
    e.changed = nil
    if snap and snap.baseFrom ~= nil then
      local triple = SenderTriple()
      if triple ~= nil then e.changed = triple ~= snap.baseFrom end
    end
  end

  -- The held event's sound, as its wait ended (MinimapButton's HoldDue
  -- and MB.NotifySale), on its record while the ring still holds it.
  function log.Resolve(word)
    local n = log.held
    log.held = nil
    if not n or log.n - n >= SIZE then return end
    ring[(n - 1) % SIZE + 1].played = word
  end

  -- s44: a sold notice's auction id and what its note did (A.Sold's entry
  -- and whether it is new), on that notice's record, the newest: "new", a
  -- note of its own; "joined", a part joined to a sale on its way (the
  -- note's `ft` is this second), with its parts `f`; "said", a signal of
  -- that sale heard already. Numbers and constant words only.
  function log.Sold(auctionID, entry, new)
    if log.n == 0 then return end
    local e = ring[(log.n - 1) % SIZE + 1]
    if not e.bare or type(entry) ~= "table" then return end
    if type(issecretvalue) == "function" and issecretvalue(auctionID) then auctionID = nil end
    e.a = tonumber(auctionID) or false
    if new then
      e.made = "new"
    elseif entry.f and tonumber(entry.ft) == time() then
      e.made, e.f = "joined", tonumber(entry.f) or false
    else
      e.made = "said"
    end
  end

  local function YesNo(v)
    if v == nil then return "?" end
    if type(v) == "string" then return v end
    return v and "yes" or "no"
  end

  -- -> the events, newest first, one line each.
  function MM.PendingReportLines()
    local out = {}
    for k = 0, math.min(log.n, SIZE) - 1 do
      local e = ring[(log.n - 1 - k) % SIZE + 1]
      -- A notice says only when it came, and a sold notice what it played.
      if e.bare and e.made then
        -- s44: a sold notice's auction and its note (log.Sold).
        out[#out + 1] = string.format("  %s %s | sound %s | auction %s %s%s", date("%H:%M:%S", e.at), tostring(e.verdict),
          YesNo(e.played), e.a and tostring(e.a) or "?", e.made, e.f and (" f=" .. e.f) or "")
      elseif e.bare and type(e.played) == "string" then
        out[#out + 1] = string.format("  %s %s | sound %s", date("%H:%M:%S", e.at), tostring(e.verdict), e.played)
      elseif e.bare then
        out[#out + 1] = string.format("  %s %s", date("%H:%M:%S", e.at), tostring(e.verdict))
      else
      out[#out + 1] = string.format("  %s %s | sound %s | closed %s | loaded %s | unread left %s | senders changed %s",
        date("%H:%M:%S", e.at), tostring(e.verdict), YesNo(e.played),
        e.closed and (e.closed .. "s ago") or "never", e.loaded and (e.loaded .. "s ago") or "?",
        YesNo(e.unread), YesNo(e.changed))
      end
    end
    return out
  end
end

-- s41 f113 P03. The last ten mailbox visits of each character, numbers only,
-- for /postbox debug (MM.VisitReportLines): what the count said as the box
-- opened, what the box held and listed at the visit's first look, what was
-- taken, what the close's settle did with the auctions noted, and so the gap
-- a count could not see. Read from what is held already: the tally once as
-- the box opens, the first look's list once (MM.Remembered's R.Look), and at
-- the close History's entries since the open and the settle's counts
-- (A.settled); nothing during a collect run. One string a visit, written
-- once, at the close (MAIL_CLOSED, or PLAYER_LOGOUT for a /reload or a
-- logout at an open mailbox), into `mailVisits` [realm][name], a ring of ten
-- rewritten in place, `n` the visits written. Its fields, in order (VISIT):
--   1 the record's own version (1)       2 when the box opened
--   3 shown: the tally's count           4 of it left in the record
--   5 unlisted                           6 noted since (`pending`)
--   7-10 of the noted: bought, sold, canceled, expired (the rest "other")
--   11 sales on their way                12 1 where the count wore a "+"
--   13 the box: the server's count       14 listed
--   15-18 of the listed: bought, sold, canceled, expired
--   19 took (History's mails with gold, items or a C.O.D. taken; -1: History
--      off)                              20-23 of them by the same kinds
--   24 notes settled (-1: none was)      25 of them matched   26 kept
--   27 how it ended: 1 closed, 2 a /reload or a logout
-- How much there is, never who: no name, sender or subject is kept.
do
  local KEEP = 10
  local KINDS = { bought = 1, sold = 2, canceled = 3, expired = 4 }
  local log = { open = false, looked = false, at = 0, v = {} }
  local v = log.v
  MM.VisitLog = log

  local function Zero(from, to)
    for i = from, to do v[i] = 0 end
  end

  -- The box opens: what its count said, before any look of this visit.
  function log.Open()
    if not MemoryEnabled() then return end
    local now = time()
    -- MAIL_SHOW and the interaction's show both say it, a moment apart.
    if log.open and now - log.at <= 2 then return end
    log.open, log.looked, log.at = true, false, now
    Zero(1, 27)
    v[1], v[2] = 1, now
    local t = MM.Tally(nil, nil, now)
    v[3], v[4], v[5], v[6] = t.count, t.waiting + t.finished, t.unlisted, t.pending
    v[11], v[12] = t.onWay, t.uncounted and 1 or 0
    local realm, name = Me()
    local watch = WatchFor(realm, name, false)
    local pending = watch and type(watch.pending) == "table" and watch.pending or nil
    local cutoff = now - MAIL_LIFE
    for i = 1, pending and #pending or 0 do
      local e = pending[i]
      local k = KINDS[e.k]
      if k and (tonumber(e.t) or 0) > cutoff and not e.j and not MM.OnItsWay(e, now) and not MM.Waits(e, now) then v[6 + k] = v[6 + k] + 1 end
    end
  end

  -- The visit's first look (R.Look): the server's count and what it listed.
  function log.FirstLook(mails, count, total)
    if not log.open or log.looked then return end
    log.looked = true
    v[13], v[14] = math.max(tonumber(total) or 0, count), count
    for i = 1, count do
      local k = KINDS[mails[i].kind]
      if k then v[14 + k] = v[14 + k] + 1 end
    end
  end

  -- The visit ends (`how`: 1 closed, 2 a /reload or a logout), after its
  -- look was saved and settled: its record, once.
  function log.Close(how)
    if not log.open then return end
    log.open = false
    if not (log.looked and MemoryEnabled()) then return end
    local realm, name = Me()
    if not (realm and name) then return end
    if HistoryKeep() > 0 then
      local list = HistoryList(false)
      for i = list and #list or 0, 1, -1 do
        local e = list[i]
        if (tonumber(e.t) or 0) < log.at then break end
        if e.m or e.c or MM.Stacks(e) > 0 then
          v[19] = v[19] + 1
          local k = KINDS[e.k]
          if k then v[19 + k] = v[19 + k] + 1 end
        end
      end
    else
      v[19] = -1
    end
    local S = MM.Auctions and MM.Auctions.settled
    if S and S.at >= log.at then
      v[24], v[25], v[26] = S.n, S.matched, S.kept
    else
      v[24], v[25], v[26] = -1, 0, 0
    end
    v[27] = how
    local root = ns.Store.EnsurePath("mailVisits")
    local byRealm = root[realm]
    if type(byRealm) ~= "table" then
      byRealm = {}
      root[realm] = byRealm
    end
    local ring = byRealm[name]
    if type(ring) ~= "table" then
      ring = { n = 0 }
      byRealm[name] = ring
    end
    local n = (tonumber(ring.n) or 0) + 1
    ring.n = n
    ring[(n - 1) % KEEP + 1] = table.concat(v, " ", 1, 27)
  end

  -- -> the record's lines for /postbox debug, newest first, two a visit:
  -- built only when the report is asked for.
  local function Kinds(f, at, rest)
    local parts, sum = nil, 0
    local names = { "bought", "sold", "canceled", "expired" }
    for k = 1, 4 do
      local c = f[at + k] or 0
      if c > 0 then
        parts = parts or {}
        parts[#parts + 1] = c .. " " .. names[k]
        sum = sum + c
      end
    end
    if rest and rest - sum > 0 then
      parts = parts or {}
      parts[#parts + 1] = (rest - sum) .. " other"
    end
    return parts and (" (" .. table.concat(parts, ", ") .. ")") or ""
  end

  function MM.VisitReportLines()
    local out = {}
    local realm, name = Me()
    local root = ns.Store and ns.Store.Get and ns.Store.Get("mailVisits")
    local ring = type(root) == "table" and type(root[realm]) == "table" and root[realm][name] or nil
    local n = type(ring) == "table" and tonumber(ring.n) or 0
    if n <= 0 then
      out[1] = "Mail memory visits on this character: none kept yet."
      return out
    end
    local shown = math.min(n, KEEP)
    out[1] = string.format("Mail memory, the last %d visit%s on this character, newest first (numbers only):",
      shown, shown == 1 and "" or "s")
    for j = 0, shown - 1 do
      local text = ring[(n - 1 - j) % KEEP + 1]
      local f = {}
      for num in tostring(text or ""):gmatch("%-?%d+") do f[#f + 1] = tonumber(num) end
      if #f >= 27 then
        local gap = f[13] - f[3]
        out[#out + 1] = string.format("%2d. %s  shown %d%s = %d left + %d unlisted + %d noted%s%s",
          j + 1, date("%m-%d %H:%M", f[2]), f[3], f[12] == 1 and "+" or "", f[4], f[5], f[6], Kinds(f, 6, f[6]),
          f[11] > 0 and (" \194\183 on way " .. f[11]) or "")
        local took = f[19] < 0 and "took ? (History off)" or ("took " .. f[19] .. Kinds(f, 19, f[19]))
        local notes = ""
        if f[24] > 0 then
          if f[25] == f[24] then
            notes = " \194\183 notes " .. f[24] .. " matched"
          else
            notes = string.format(" \194\183 notes %d: %d matched, %d kept unlisted, %d let go", f[24], f[25], f[26],
              f[24] - f[25] - f[26])
          end
        end
        out[#out + 1] = string.format("    box %d: %d listed%s \194\183 %s%s%s%s", f[13], f[14], Kinds(f, 14, f[14]),
          took, notes, gap ~= 0 and string.format(" \194\183 gap %+d", gap) or "",
          f[27] == 2 and " \194\183 ended by /reload or logout" or "")
      else
        out[#out + 1] = string.format("%2d. (unreadable)", j + 1)
      end
    end
    return out
  end
end

-- f88 S06: whether a noted sale's gold lands about now, SALE_QUIET either
-- side of its note's time and SALE_LANDS: the event it raises plays no
-- sound (its sale's was heard at the notice); the icon's swell and the count are
-- as for any mail. One pass over this character's notes (2g), and the
-- newest sale let go past their cap; nothing is built. With Mail Memory off
-- no sale is noted, and the gold's mail sounds as any mail. A letter that
-- lands in the same minute is quiet too.
MM.SALE_QUIET = 60
function MM.SaleLandsNow(now)
  local H = ns.Helpers
  local realm, name = H.PlayerRealm(), H.PlayerName()
  local watch = realm and name and WatchFor(realm, name, false)
  if type(watch) ~= "table" then return false end
  local quiet, lands = MM.SALE_QUIET, MM.SALE_LANDS
  local pending = watch.pending
  if type(pending) == "table" then
    for i = #pending, 1, -1 do
      local e = pending[i]
      if e.k == "sold" then
        local d = (tonumber(e.t) or 0) + lands - now
        if d <= quiet and d >= -quiet then return true end
        -- s42 R03: or at the time the auction house's list gave its gold
        -- (MM.SaleLands); the notice's hour still answers too, so a list
        -- that meant something else never makes its gold unexplained.
        local gl = tonumber(e.gl)
        if gl then
          d = gl - now
          if d <= quiet and d >= -quiet then return true end
        end
        -- A sale in parts: its newest part's gold too (2g, `ft`).
        local ft = tonumber(e.ft)
        if ft then
          d = ft + lands - now
          if d <= quiet and d >= -quiet then return true end
        end
      end
    end
  end
  local way = tonumber(watch.pendingMoreWayAt)
  if way then
    local d = way + lands - now
    if d <= quiet and d >= -quiet then return true end
  end
  return false
end

local function PendingWatch()
  lastPendingAt = time()
  lastPendingVerdict = "at mailbox"
  local state = MailboxState()
  if state and state.mailboxOpen then return end
  lastPendingVerdict = "login settle"
  if not loginAt or (time() - loginAt) < LOGIN_SETTLE then return end
  lastPendingVerdict = "close settle"
  if (time() - closedAt) < CLOSE_SETTLE then return end
  lastPendingVerdict = "flag false"
  if MM.ReadMailFlags() ~= true then return end

  -- An arrival. The minimap icon's sound and swell answer it whether or not
  -- Mail Memory is on to record it: they are alerts, not memory.
  -- A noted sale's gold landing: quiet (MM.SaleLandsNow).
  local Icon = ns.MinimapButton
  if Icon and type(Icon.NotifyArrival) == "function" then
    MM.PendingLog.played = Icon.NotifyArrival(MM.SaleLandsNow(time()) and "landing" or nil)
  end

  lastPendingVerdict = "memory off"
  if not MemoryEnabled() then return end

  -- Arrived, whatever else is known: the watch needs no snapshot. Counted
  -- only where a notice names it (MM._NoteSignal). New mail ends a quiet;
  -- a noted sale's gold does not, nor the sales on their way (MM.Quiet):
  -- MM._NoteSignal says which.
  MM._NoteSignal()

  lastPendingVerdict = "no snapshot"
  local snap = StoredSnapshot()
  if not snap then return end
  lastPendingVerdict = "marked"
  snap.newSince = true
  local from = SendersList()
  if from then snap.newFrom = from end

  -- Mail can land while the window is on screen -- the exact moment the
  -- badge is worth something. One row-refill against the ≤50 cached mails,
  -- only when visible.
  local frame = MM._frame
  if frame and frame:IsShown() then Refresh(frame) end
end

-- The watch, then its record (MM.PendingLog), whichever way it ended.
local function OnPendingMail()
  local log = MM.PendingLog
  log.played = false
  PendingWatch()
  log.Note(lastPendingVerdict, log.played)
end

-- The fourth detector watches the CAUSE instead of the effect. The server
-- sends no new-mail push while the mail flag is already up, so an auction
-- purchase on top of existing unread mail -- the single most common arrival
-- -- can be completely silent on the mail side. But the purchase itself is
-- loudly announced to the buyer, and a completed purchase IS mail in
-- transit. Witnessed cause, honest badge.
--
-- The purchase is one mail, and is noted as one (2g): the item, how many
-- and what it cost, where the placing of it was heard, in a row of its own
-- and one more in every count. A commodity purchase raises both events and
-- is noted once (2g's rule for two signals). A bid placed under the buyout
-- is no purchase yet: nothing is noted or swelled for it, and the auction
-- house's notice says when it wins.
local function OnPurchaseCompleted(event, auctionID)
  local A = MM.Auctions
  local commodity = event == "COMMODITY_PURCHASE_SUCCEEDED"
  if not commodity and A.OnlyBid(auctionID) then
    MM.PendingLog.Note("bid", false)
    return
  end
  -- The alert first: it does not depend on the memory. Your own purchase:
  -- the icon counts it (and swells, where New mail glows), the sound stays quiet (MB.NotifyArrival).
  local Icon = ns.MinimapButton
  local played = false
  if Icon and type(Icon.NotifyArrival) == "function" then played = Icon.NotifyArrival("purchase") end
  MM.PendingLog.Note("purchase", played)
  if not MemoryEnabled() then return end
  -- The entry, the mark on the record and the window's refresh are A's.
  if commodity then A.CommodityBought() else A.Bought(auctionID) end
end

-- Same dual close coverage as Core/MailboxUI.lua, for the same reason: the
-- two close signals do not both arrive on every close path, and a session
-- whose end this module misses strands `live` (see the heal in Refresh).

local function OnMailboxClosed()
  closedAt = time()
  -- The first handler to hear of a close, so the close's timing starts here
  -- (Postbox.lua, 5b); the shell ends it.
  local perf = ns.Perf
  if perf and type(perf.CloseBegin) == "function" then perf.CloseBegin() end
  local perfAt = perf and perf.visit and perf.Mark()
  PersistOnClose()
  if perfAt then perf.ClosePart("memory", perfAt) end
  -- The visit's record, from what the close just saved (MM.VisitLog).
  pcall(MM.VisitLog.Close, 1)
  -- The visit's remembered rows go with it (3c).
  MM.Remembered.Reset()
end

-- The real mailbox supersedes its memory: the moment a mail session opens,
-- the memory window closes itself rather than sitting beside the truth
-- going stale.
local function OnMailboxOpened()
  local frame = MM._frame
  if frame and frame:IsShown() then frame:Hide() end
  -- A visit begins: nothing has been taken in it yet (2g), and nothing is
  -- remembered past its list until its first look (3c).
  MM.Auctions.VisitBegan()
  MM.Remembered.Reset()
  -- A visit Mail Memory does not see: the letters it kept in Done can no
  -- longer be told (3d).
  if not MemoryEnabled() then MM.Remembered.KeptForget() end
  -- What its count says now, for the visit's record (MM.VisitLog).
  pcall(MM.VisitLog.Open)
end

-- Registration results surface in Diagnose (`registered`, declared in
-- section 1): a name this client does not know is refused by the bus, and
-- an invisible refusal cost three blind releases of detector archaeology.
local bus = ns.Events
if bus then
  registered.inbox = bus.Register("MAIL_INBOX_UPDATE", QueueCapture)
  registered.closed = bus.Register("MAIL_CLOSED", OnMailboxClosed)
  registered.interaction = bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
    if ns.Helpers.IsMailInteraction(kind) then OnMailboxClosed() end
  end)
  -- A /reload or a logout at an open mailbox sends neither close event:
  -- the visit is saved as a close saves it, before the game writes the
  -- saved variables. PersistOnClose returns at once with no visit open;
  -- what it reads of the game (MM.ReadMailFlags) is protected and secret-
  -- checked already.
  -- Then the time this character is left, where its auctions run on
  -- (MM.NoteLeft, s41 f113 P01), after the visit's save, which clears it.
  registered.logout = bus.Register("PLAYER_LOGOUT", function()
    pcall(PersistOnClose)
    pcall(MM.VisitLog.Close, 2)
    pcall(MM.NoteLeft)
    pcall(MM.QuietLeft)
    -- s43: the auctions' ends that passed this session let go to the "+"
    -- (MM.Owned.Logout), so no later session counts them as ended.
    pcall(MM.Owned.Logout)
  end)
  registered.show = bus.Register("MAIL_SHOW", OnMailboxOpened)
  registered.showInteraction = bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind)
    if ns.Helpers.IsMailInteraction(kind) then OnMailboxOpened() end
  end)
  registered.pending = bus.Register("UPDATE_PENDING_MAIL", OnPendingMail)
  -- Item purchases and commodity purchases announce themselves on different
  -- events; both end as mail.
  registered.purchase = bus.Register("AUCTION_HOUSE_PURCHASE_COMPLETED", OnPurchaseCompleted)
  registered.commodity = bus.Register("COMMODITY_PURCHASE_SUCCEEDED", OnPurchaseCompleted)
  -- Posting an auction starts mail on its way: the gold when it sells, the
  -- item when it does not. An expiry while online is that mail arriving.
  -- The auction house opened: what is put up for auction is noted from
  -- here on (2e).
  -- And the auction house's own list of this character's auctions is read
  -- whenever the game has it, while the auction house is open (MM.Owned).
  registered.auctionShow = bus.Register("AUCTION_HOUSE_SHOW", function()
    pcall(MM.WatchPosts)
    pcall(MM.Owned.Open)
    -- s42 ah2: and the list of its bids (MM.Bids), the same way.
    pcall(MM.Bids.Open)
  end)
  registered.auctionPosted = bus.Register("AUCTION_HOUSE_AUCTION_CREATED", function(_, auctionID)
    -- Its item, for a sold auction's row (2e), whether or not Mail Memory is
    -- on, and the deposit that was waiting for it (2f).
    local ok, itemID, link = pcall(MM.PostCreated, auctionID)
    pcall(MM.DepositCreated, ok and itemID or nil)
    -- And the auction itself, by its id: what it is and what is asked for
    -- it, named as its link names it, for its row when it sells, runs out or
    -- is canceled (2g).
    pcall(MM.Auctions.Created, auctionID, ok and itemID or nil, ok and link or nil)
    if not MemoryEnabled() then return end
    local watch = WatchFor(ns.Helpers.PlayerRealm(), ns.Helpers.PlayerName(), true)
    if not watch then return end
    local now = time()
    -- Auctions carried over the last visit (auctionAt no later than it):
    -- the first post since is kept apart, for Uncounted.
    local carried = watch.auctionAt
    if carried and not watch.auctionAfter then
      local snap = StoredSnapshot()
      local seen = snap and tonumber(snap.seenAt)
      if seen and carried <= seen and now > seen then watch.auctionAfter = now end
    end
    watch.auctionAt = carried or now
    -- s42: its real end, by the length it was listed for (MM.Auctions.
    -- Listed, the post heard by its hook), else the longest any runs.
    local ends = tonumber(MM.Auctions.lastEnd) or (now + AUCTION_LONGEST)
    -- (s43: and its item where it is one of one, for AH Ended.)
    local one = MM.Auctions.lastItem
    MM.Auctions.lastEnd, MM.Auctions.lastItem = false, false
    watch.auctionsUntil = math.max(watch.auctionsUntil or 0, ends)
    -- And the soonest end of those posted since the last visit (Uncounted).
    local first = tonumber(watch.auctionEnd)
    if not first or ends < first then watch.auctionEnd = ends end
    -- s42 ah: and among the ends kept by auction (MM.Owned), which a
    -- notice of that auction takes away.
    pcall(MM.Owned.Add, watch, ends, auctionID, now, one)
    CharactersChanged()
  end)
  -- A post the game asks the player about first: its deposit waits for the
  -- confirm (2e, 2f). A post the game reports an error for, and every one
  -- still waiting when the auction house closes: their deposits are dropped.
  registered.postWarning = bus.Register("AUCTION_HOUSE_POST_WARNING", function() MM.PostWarned() end)
  registered.postError = bus.Register("AUCTION_HOUSE_POST_ERROR", function() MM.PostFailed() end)
  registered.auctionError = bus.Register("AUCTION_HOUSE_SHOW_ERROR", function()
    MM.PostFailed()
    MM.Auctions.CancelFailed()
  end)
  registered.auctionClosed = bus.Register("AUCTION_HOUSE_CLOSED", function()
    MM.PostsClosed()
    MM.Auctions.PostsClosed()
    MM.Owned.Close()
    MM.Bids.Close()
  end)
  -- An auction ran out, or was canceled: its item comes back by mail, one
  -- mail an auction, noted as it happens (2g). The game names the auction
  -- by its id; what it was is known from its posting, from the cancel as it
  -- was placed, or from the auction house's notice below. AUCTION_CANCELED
  -- comes for auctions that sold or were never this character's too: only
  -- a cancel this character placed is noted (A.Ended).
  registered.auctionExpired = bus.Register("AUCTION_HOUSE_AUCTIONS_EXPIRED", function(_, auctionID)
    MM.Auctions.Ended("expired", MM.Auctions.SRC.event, auctionID)
  end)
  registered.auctionCanceled = bus.Register("AUCTION_CANCELED", function(_, auctionID)
    MM.Auctions.Ended("canceled", MM.Auctions.SRC.event, auctionID)
  end)
  -- The sum the game quotes for a commodity purchase under way: what it
  -- costs, for its row (2g). Nothing while none is under way.
  registered.commodityPrice = bus.Register("COMMODITY_PRICE_UPDATED", function(_, unit, total)
    MM.Auctions.CommodityPrice(unit, total)
  end)

  -- The auction house's own notices -- sold, expired, won -- name the item
  -- (and an item's auction, by its id), and reach the client wherever the
  -- player is. Each is one mail, noted as the auction it is (2g), and the
  -- memory's new-mail rows say what (section 3b).
  registered.ahNotice = bus.Register("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(_, notification, item, auctionID)
    local E = type(Enum) == "table" and Enum.AuctionHouseNotification or nil
    if not E then return end
    local A = MM.Auctions
    -- In the pending-mail events' record too, so /postbox debug shows what
    -- the client sent around a notice, in order.
    if notification == E.AuctionSold then
      -- Sound on a sale, in place of the mail sound (MB.NotifySale).
      local Icon = ns.MinimapButton
      local said = false
      if Icon and type(Icon.NotifySale) == "function" then said = Icon.NotifySale() end
      MM.PendingLog.Note("sold notice", said, true)
      MM.PendingLog.Sold(auctionID, A.Sold(item, auctionID))
    elseif notification == E.AuctionExpired then
      MM.PendingLog.Note("expired notice", false, true)
      A.Ended("expired", A.SRC.notice, auctionID, item)
    elseif notification == E.AuctionWon then
      MM.PendingLog.Note("won notice", false, true)
      A.Won(item, auctionID)
      -- s42 ah2: a bid the list kept as winning is the won note's now.
      pcall(MM.Bids.Heard, auctionID, true)
    elseif E.AuctionOutbid and notification == E.AuctionOutbid then
      -- Outbid: the bid comes back by mail. Counted where the auction
      -- house's list had that bid as this character's winning one (s42 ah2,
      -- MM.Bids); else no note stands for it, so the count says "and more"
      -- (uncountedAt) until the next visit.
      MM.PendingLog.Note("outbid notice", false, true)
      if MemoryEnabled() then
        local ok, counted = pcall(MM.Bids.Heard, auctionID, false, item)
        if not (ok and counted) then
          local realm, name = Me()
          NoteArrival(realm, name, nil, true)
        end
        if MM.Refresh then MM.Refresh() end
      end
    end
  end)
  registered.commodityWon = bus.Register("AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION", function(_, item, quantity)
    MM.Auctions.Won(item, nil, quantity)
  end)
  -- s42 ah F11: a delay the auction house announces for a purchase's and a
  -- cancel's mail (A.Delay, MM.Waits).
  registered.deliveryDelay = bus.Register("AUCTION_HOUSE_ITEM_DELIVERY_DELAY_UPDATE", function(_, bought, canceled)
    MM.Auctions.Delay(bought, canceled)
  end)
  registered.login = bus.Register("PLAYER_ENTERING_WORLD", function(_, isInitialLogin)
    loginAt = time()
    if MemoryEnabled() then
      EnsureBaseline(StoredSnapshot())
      pcall(MM.QuietLogin, isInitialLogin)
    end
    if not isInitialLogin then return end
    -- History is kept whether or not Mail Memory is on; so is its pruning,
    -- and the auctions' notes' with it (2e).
    pcall(PruneAllHistory)
    pcall(MM.PrunePosts)
    -- Once the client has settled its mail state: mail that arrived while
    -- logged out raised the unread flag that was down at the last close.
    -- Then, once per login, the one line about your characters' mail.
    C_Timer.After(LOGIN_SETTLE + 5, function()
      if not MemoryEnabled() then return end
      local snap = StoredSnapshot()
      local read = MM.ReadMailFlags()
      local flag = read == true
      -- s42 R02: down over unread mail the record holds: opened elsewhere.
      if read == false and snap and not snap.staleAt and MM.Stale.Check(snap, read, time()) and MM.Refresh then
        MM.Refresh()
      end
      if flag and (not snap or snap.baseNew == false) then
        -- It landed some time since the last visit: dated from that visit,
        -- the earliest it could have, so a warning never comes late.
        -- Uncounted, unless the auction house's notices since the visit
        -- or the mail Postbox sent it can be what raised it: their mail is
        -- counted already.
        local realm, name = Me()
        -- (s44: a sale on its way names the auction house too: the game
        -- raises its flag at the sale, MM.SalesExplain.)
        local landed, onWay = LivePendingCount(WatchFor(realm, name, false), time(), snap and tonumber(snap.seenAt) or 0, true)
        local named = landed > 0 or onWay > 0
          or MM.SentSince(realm, name, snap and snap.seenAt or nil, time()) > 0
          or MM.Returning(realm, name, snap and snap.seenAt or nil, time()) > 0
        -- s44 f196 U14: and beside those, a sender among the game's latest
        -- that none of them names (the live count's rule, MM.Tally:
        -- Arrivals.Unnamed): mail they cannot be, uncounted.
        local uncounted = Arrivals.Unnamed(true, SendersList(), snap, named) > 0
        NoteArrival(realm, name, snap and snap.seenAt, uncounted)
      end

      -- Chat line at login, its own switch, and Warn about's rule for
      -- which mail it names (MM.Warns).
      local UI = ns.MailboxUI
      if UI and type(UI.GetOption) == "function" and not UI.GetOption("warnAtLogin") then return end
      local mode = UI and type(UI.GetMemoryWarn) == "function" and UI.GetMemoryWarn() or "any"
      local warned = MM.Warnings(mode)
      if #warned == 0 then return end
      local parts = {}
      for i = 1, #warned do
        local text = (mode == "deleted") and warned[i].goneText or warned[i].text
        parts[#parts + 1] = warned[i].label .. " (" .. text .. ")"
      end
      ns.Print(L("OVERVIEW_LOGIN", table.concat(parts, ", ")))
    end)
  end)
end
