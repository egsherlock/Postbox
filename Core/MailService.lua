local _, ns = ...

-------------------------------------------------------------
-- The mail domain: everything Postbox knows about the inbox that is not a
-- frame. Two layers, and the split matters.
--
--   QUERY LAYER   pure, synchronous questions about a mail at an inbox index --
--                 what kind of mail is it, what should it look like, is there
--                 anything left in it -- plus the ordered work list that bulk
--                 collection consumes.
--
--   COMMAND LAYER the asynchronous half. Every mail command is a round trip and
--                 THE SERVER HANDLES ONE AT A TIME. Issuing a second while one
--                 is outstanding does not error and does not fire a failure
--                 event: the command is discarded, the item stays in the
--                 mailbox, and an addon that assumed otherwise reports success.
--                 That failure mode is why this layer exists as a module rather
--                 than as a set of helpers inside a tab file, and why nothing
--                 outside it may call TakeInboxItem / TakeInboxMoney /
--                 DeleteInboxItem / ReturnInboxItem / GetInboxText directly.
--
-- No frames, no printing, no locale strings beyond the category label table.
-- Every command reports a status code and lets the UI choose the words.
-------------------------------------------------------------

ns.MailService = ns.MailService or {}
local Mail = ns.MailService

-------------------------------------------------------------
-- Constants
-------------------------------------------------------------

-- Inbox attachment slots. Blizzard's own constant, with the current value as a
-- fallback for a client that has not defined it yet. Slots are NOT compacted
-- when an item is taken, so every scan runs the full range.
local MAX_ATTACHMENTS = 16
if type(ATTACHMENTS_MAX_RECEIVE) == "number" and ATTACHMENTS_MAX_RECEIVE > 0 then
  MAX_ATTACHMENTS = ATTACHMENTS_MAX_RECEIVE
end
Mail.MAX_ATTACHMENTS = MAX_ATTACHMENTS

local FALLBACK_ICON = "Interface\\Icons\\INV_Letter_02"

-- Gold from a stranger: what the command layer knows of Blizzard's own
-- question about it, declared here because the queue builders, the
-- handshake and the takes all read it. The section that works it is
-- further down ("Command layer :: gold from a stranger").
local stranger = {
  -- A gold take of Postbox's is out and not yet decided: "plan" (a whole
  -- mail's takes, RunPlan) or "single" (the coin alone, Mail.TakeMoney),
  -- with the mail it went to and the gold it held as it went.
  armed = nil, fingerprint = nil, index = nil, amount = 0,
  -- Blizzard's dialog stands for that take (since `askedAt`, GetTime), and
  -- the handshake wait under way is parked while it does.
  asking = false, askedAt = nil, parked = false,
  -- fingerprint -> true: gold the player left in a mail by answering Cancel,
  -- for the rest of the run (a run takes nothing more from it).
  declined = {},
}

-- The category vocabulary, and the only place it is written down. Six of the
-- eight are outcomes ClassifyMail can return ("auction" has no button; its
-- word is the one its row says, "AH Mail"); "all" is a filter the collect
-- tab offers and is never a classification result, and "alts" is a sweep by
-- SENDER -- mail from the player's own characters -- whatever its kind. Core/CollectTab.lua filters on
-- these tokens and Core/Locales.lua has to carry a label for each, so a new
-- category is a three-file change and starts here.
local CATEGORY_LOCALE_KEY = {
  sold     = "CAT_SOLD",
  bought   = "CAT_BOUGHT",
  expired  = "CAT_EXPIRED",
  canceled = "CAT_CANCELED",
  other    = "CAT_OTHER",
  all      = "CAT_ALL",
  alts     = "CAT_ALTS",
  -- An auction mail whose subject never arrived (Mail.SubjectPending): a kind
  -- of its own, so no category button claims it; wherever a kind is named
  -- (the reading view's line) it says what its row says: "AH Mail".
  auction  = "ROW_AH_MAIL",
}
-- One more family of tokens has no entry here because it has no fixed label:
-- "group:<id>", a sweep by the senders in one of the player's character
-- groups (Core/CharacterGroups.lua), labelled with the player's own name for
-- it. The queue builders resolve it through Mail.SenderSet below.

-- token -> the player's word for it, translated on first ask and remembered.
-- Deferring the lookup is what keeps this module free of a load-order
-- dependency on Core/Locales.lua: nothing wants a category label until a
-- mailbox is open, by which point every file has loaded. Consumers only ever
-- index this table, never iterate it.
ns.CATEGORY_LABELS = setmetatable({}, {
  __index = function(cache, token)
    local key = CATEGORY_LOCALE_KEY[token]
    if not key then return nil end
    local label = ns.L[key]
    rawset(cache, token, label)
    return label
  end,
})

-------------------------------------------------------------
-- Header reads
--
-- GetInboxHeaderInfo returns, in order:
--   packageIcon, stationeryIcon, sender, subject, money, codAmount, daysLeft,
--   itemCount, wasRead, wasReturned, textCreated, canReply, isGM, ...
-- Blizzard has appended returns to it across expansions, so nothing here reads
-- past isGM.
-------------------------------------------------------------

-- One read, and the three answers anything downstream wants from it: has the
-- client sent this header yet, and the two fields classification turns on.
--
-- Emptiness has to be judged across the group rather than field by field.
-- System mail carries no sender, an ordinary letter carries neither money nor
-- COD, and every one of those is a real mail; only a header the client has not
-- delivered is absent in all four at once.
local function ReadHeader(index)
  local _, _, sender, subject, money, cod = GetInboxHeaderInfo(index)
  local arrived = sender ~= nil or subject ~= nil or money ~= nil or cod ~= nil
  return arrived, subject, cod, sender
end

-- index -> boolean, for callers that only want to know whether the row is
-- worth asking about yet.
local function HeaderLoaded(index)
  return (ReadHeader(index))
end

Mail.HeaderLoaded = HeaderLoaded

-------------------------------------------------------------
-- Classification
--
-- Two tiers, consulted in order, because they come good at different moments.
-- The invoice tier is authoritative but silent until the mail's body has been
-- fetched; the subject tier answers immediately and in every locale. Running
-- both is what keeps a mail's category from changing under the player the
-- instant they open it -- and a category that moves mid-run is a category
-- button that collects a different set of mail than it offered to.
-------------------------------------------------------------

-- Invoice token -> category. These tokens come off the server verbatim and are
-- the same in every locale, which is what makes this tier the trusted one. A
-- sale the server has not finished settling reports the temporary form; it is
-- still a sale, and letting it fall through to the subject tier would be a
-- visible flicker between categories.
local INVOICE_CATEGORY = {
  seller              = "sold",
  seller_temp_invoice = "sold",
  buyer               = "bought",
}

local function InvoiceCategory(index)
  if type(GetInboxInvoiceInfo) ~= "function" then return nil end
  local token = GetInboxInvoiceInfo(index)
  if type(token) ~= "string" then return nil end
  -- An unknown or empty token is simply not in the table, so no guard is owed
  -- to either: both fall through to the subject tier.
  return INVOICE_CATEGORY[token]
end

-- Subject template -> what a match means. The templates are the client's own
-- globals, already in the player's language, which is the whole point: hunting
-- for English fragments such as "cancel" or "expired" would miss in every
-- other locale and, worse, would drag an ordinary player letter whose subject
-- happens to contain the word into a bulk-collect run.
--
-- Captured at load; these are GlobalStrings and exist long before any addon.
-- A build missing one leaves that template nil, which SubjectLooksLike reads
-- as "no match" rather than erroring.
--
-- Sales are listed alongside failures deliberately. They are exactly the cases
-- the invoice tier will answer later, and listing them here is what stops a
-- sold auction reading as "other" for as long as it sits unopened.
local SUBJECT_CATEGORY = {
  { AUCTION_SOLD_MAIL_SUBJECT,    "sold"     },
  { AUCTION_WON_MAIL_SUBJECT,     "bought"   },
  { AUCTION_EXPIRED_MAIL_SUBJECT, "expired"  },
  { AUCTION_REMOVED_MAIL_SUBJECT, "canceled" },
}

-- subject -> category, remembered: this runs for every mail on every refresh,
-- and every inbox update of a collect run, and a subject's answer never
-- changes (the templates above are fixed at load). Bounded the way Helpers'
-- template cache is: when full it starts again, so a long session of auction
-- mail cannot grow it without limit. `false` remembers "no category".
local SUBJECT_MEMO_MAX = 256
local subjectMemo, subjectMemoCount = {}, 0

local function SubjectCategory(subject)
  if type(subject) ~= "string" or subject == "" then return nil end
  local known = subjectMemo[subject]
  if known ~= nil then return known or nil end
  local H = ns.Helpers
  -- Folded once, not once per rule.
  local folded = H.Lower(subject)
  local category = nil
  for _, rule in ipairs(SUBJECT_CATEGORY) do
    if H.SubjectLooksLike(subject, rule[1], folded) then
      category = rule[2]
      break
    end
  end
  if subjectMemoCount >= SUBJECT_MEMO_MAX then
    subjectMemo, subjectMemoCount = {}, 0
  end
  subjectMemo[subject] = category or false
  subjectMemoCount = subjectMemoCount + 1
  return category
end

-- index -> category token, hasCOD
--
-- hasCOD gates bulk collection, so it is deliberately pessimistic: a mail whose
-- header has not arrived reports true and is never swept up by a category
-- button. BuildQueue counts those separately rather than letting them vanish
-- into a run that then reports success.
function Mail.ClassifyMail(index)
  local arrived, subject, cod, sender = ReadHeader(index)
  if not arrived then return "other", true end

  local category = InvoiceCategory(index) or SubjectCategory(subject)
  if not category then
    -- The third tier: the auction house's mail whose subject the game never
    -- filled in (Mail.SubjectPending). One comparison for every other mail.
    category = (subject == RETRIEVING_DATA and Mail.SubjectPending(sender, subject)) and "auction" or "other"
  end
  return category, (tonumber(cod) or 0) > 0
end

-- sender, subject -> whether this is the auction house's mail whose subject
-- the game has not filled in: the subject is exactly the client's own
-- placeholder (RETRIEVING_DATA, "Retrieving data") and the sender is the
-- auction house (Helpers.IsAuctionHouse). Seen on Forever: the game never
-- fills it in, across reopens and a /reload, and its own inbox prints the
-- placeholder too. A player's letter titled "Retrieving data" is not one.
-- Such a mail is classified "auction" (an auction mail, outcome unknown)
-- until its invoice says sold or won; the Mail tab shows the item it holds
-- where the placeholder stood. Its fingerprint, identity and the queue keep
-- the game's subject. Any other subject costs one comparison.
function Mail.SubjectPending(sender, subject)
  local placeholder = RETRIEVING_DATA
  if type(placeholder) ~= "string" or placeholder == "" or subject ~= placeholder then return false end
  local H = ns.Helpers
  return H ~= nil and type(H.IsAuctionHouse) == "function" and H.IsAuctionHouse(sender) == true
end

-------------------------------------------------------------
-- Presentation data
-------------------------------------------------------------

-- index -> texture path or file ID. Never nil.
--
-- The attachment scan is gated on the header's item count so that a mail with
-- no attachments costs one header read instead of MAX_ATTACHMENTS misses -- this
-- runs once per visible row on every list refresh.
function Mail.GetMailIcon(index)
  local packageIcon, stationeryIcon, _, _, _, _, _, itemCount = GetInboxHeaderInfo(index)

  if (tonumber(itemCount) or 0) > 0 then
    -- The first attachment's own texture is more specific than the generic
    -- package icon, but it is nil until the body has been fetched.
    for slot = 1, MAX_ATTACHMENTS do
      local _, _, texture = GetInboxItem(index, slot)
      if texture then return texture end
    end
    if packageIcon and packageIcon ~= "" then return packageIcon end
  end

  if stationeryIcon and stationeryIcon ~= "" then return stationeryIcon end
  return FALLBACK_ICON
end

-------------------------------------------------------------
-- "Is there anything left in it"
-------------------------------------------------------------

-- Money still attached to the mail, in copper.
function Mail.MoneyLeft(index)
  local _, _, _, _, money = GetInboxHeaderInfo(index)
  return tonumber(money) or 0
end

-- Attachments still in the mail, counted rather than probed slot by slot.
-- Emptying a slot can let a higher attachment compact down into it, so "is slot
-- 7 still occupied" cannot tell a refusal from a neighbour moving in; "does this
-- mail still hold the same number of attachments" can.
function Mail.AttachmentsLeft(index)
  local n = 0
  for slot = 1, MAX_ATTACHMENTS do
    if GetInboxItemLink(index, slot) then n = n + 1 end
  end
  return n
end

-- Attachment slots the mail needs, from the header. Unlike AttachmentsLeft this
-- works before the body has been fetched, which is what makes a bag-space
-- pre-flight possible without a round trip per mail.
function Mail.AttachmentCount(index)
  local _, _, _, _, _, _, _, itemCount = GetInboxHeaderInfo(index)
  return tonumber(itemCount) or 0
end

-- Whether the mail still holds anything worth taking. False for a mail that is
-- no longer there.
function Mail.HasContent(index)
  local _, _, sender, subject, money = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return false end
  if (tonumber(money) or 0) > 0 then return true end
  return Mail.AttachmentsLeft(index) > 0
end

-- A take of one thing alone (Mail.CollectMail's opts.only): an item's id,
-- which is every stack of that item and nothing else, or "money", the gold
-- alone.
--
-- index, only -> how many of the mail's stacks such a take takes: read from
-- the inbox's own item ids, which are there before the mail is opened.
function Mail.OnlyCount(index, only)
  if type(only) ~= "number" then return 0 end
  local n = 0
  for slot = 1, MAX_ATTACHMENTS do
    local _, id = GetInboxItem(index, slot)
    if id == only then n = n + 1 end
  end
  return n
end

-- index, only -> whether the mail still holds what such a take takes.
function Mail.OnlyLeft(index, only)
  if only == "money" then return Mail.MoneyLeft(index) > 0 end
  return Mail.OnlyCount(index, only) > 0
end

-- index -> boolean. True iff the mail has been read AND has no money left AND
-- has no attachments left.
--
-- This drives the Collect tab's two view modes, and "was read" alone will not
-- do: collection marks every mail read as a side effect of loading its
-- attachments, so a mail that was read but still holds items -- the normal
-- outcome when bags fill mid-run -- has to stay in the actionable list.
function Mail.IsReadPersistent(index)
  local _, _, _, _, money, _, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  if not wasRead then return false end
  if (tonumber(money) or 0) > 0 then return false end
  -- The header's count is the cheap early-out; the link scan is the one that is
  -- authoritative after a partial take, so a mail only reaches "done" when both
  -- agree.
  if (tonumber(itemCount) or 0) > 0 then return false end
  return Mail.AttachmentsLeft(index) == 0
end

-- money, cod, itemCount (a header's, as numbers), wasRead -> whether the
-- mail is an unread letter: no gold, no C.O.D., nothing attached, and not
-- read yet. The CLICK's rule: a click on its row opens it to read
-- (CollectTab, PreviewGesture) and its hint says so, and the one bag says
-- such mail as a line (BagView, BV.IsLetter). By the header alone, so any
-- mail with nothing in it counts: a player's letter, the game's own, and an
-- auction house mail holding nothing (a sale whose gold is still to come).
-- One read, nothing scanned: an unread mail has had nothing taken, so the
-- header's count is the whole answer. Read, with nothing in it, the mail is
-- finished (Mail.IsReadPersistent). What the SWEEPS leave is narrower:
-- Mail.SweepLeavesLetter, below.
function Mail.IsLetter(money, cod, itemCount, wasRead)
  return money <= 0 and cod <= 0 and itemCount <= 0 and not wasRead
end

-- index -> Mail.IsLetter, on its header. False for a header the client has
-- not sent (it is not known to hold nothing).
function Mail.UnreadLetter(index)
  local _, _, sender, subject, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  if wasRead or (sender == nil and subject == nil and money == nil and cod == nil) then return false end
  return Mail.IsLetter(tonumber(money) or 0, tonumber(cod) or 0, tonumber(itemCount) or 0, wasRead)
end

-- kind (Mail.ClassifyMail's, or nil), sender, money, cod, itemCount (as
-- numbers), wasRead, index (or nil) -> whether All mail, the sweeps by kind
-- and by sender and Collect shown LEAVE the mail, unread, for the player:
-- an unread letter (Mail.IsLetter) that is not auction mail. Auction mail
-- holding nothing (a sale whose gold is still to come) is swept and read
-- as ever: classified as an auction's, signed by the auction house, or
-- carrying an invoice. Read by Consider, the list walk's counts, the
-- samples' counts and SenderTally, so a count and its run agree. Asks
-- more than the header only of a letter: the rest is one comparison.
function Mail.SweepLeavesLetter(kind, sender, money, cod, itemCount, wasRead, index)
  if not Mail.IsLetter(money, cod, itemCount, wasRead) then return false end
  if kind == nil and index then kind = Mail.ClassifyMail(index) end
  if kind ~= nil and kind ~= "other" then return false end
  local H = ns.Helpers
  if H ~= nil and type(H.IsAuctionHouse) == "function" and H.IsAuctionHouse(sender) == true then return false end
  return not (index and InvoiceCategory(index))
end

-- index, kind -> Mail.SweepLeavesLetter, on the mail's header.
function Mail.SweepLeaves(index, kind)
  local _, _, sender, _, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  if wasRead then return false end
  return Mail.SweepLeavesLetter(kind, sender, tonumber(money) or 0, tonumber(cod) or 0, tonumber(itemCount) or 0,
    wasRead, index)
end

-- index -> what the server does with the mail when it expires: "back" (it
-- goes back to its sender), "gone" (it is deleted), or nil where the client
-- cannot say. The client's InboxItemCanDelete answers it: false for a mail
-- from a player that still holds gold or items, which is returned; true for
-- everything else -- auction house and other system mail, a plain letter,
-- an emptied mail, one already returned once -- which is deleted. Blizzard's
-- own inbox asks it for the same thing (its time left's tooltip, "until
-- returned" or "until deleted"), and its open-mail frame offers Return in
-- place of Delete on it. The one place Postbox asks: the rows' marks, their
-- tooltip, Mail Memory's capture and the reading view's buttons all come
-- here. Guarded, so a client without the function, or one that throws for
-- an index, answers nil; nothing is allocated. The second value says
-- whether the client answered at all (an answer of nil included), for the
-- reading view's buttons, which read any answer but true as Return.
function Mail.ExpiryFate(index)
  local ask = InboxItemCanDelete
  if type(ask) ~= "function" then return nil, false end
  local ok, canDelete = pcall(ask, index)
  if not ok then return nil, false end
  if canDelete == nil then return nil, true end
  return canDelete and "gone" or "back", true
end

-- isCOD, hasContent, fate, answered -> whether a mail can be sent back: it
-- holds gold or items, and it is C.O.D. or the client says it goes back
-- (Mail.ExpiryFate's two answers; no answer reads as deleted). The one rule:
-- the reading view's Return and a row's arrow (RV.Offers), the one bag's
-- return (Mail.Returnable) and the return sweep's last look before each
-- command (Mail.ReturnMails) all ask it here.
function Mail.ReturnRule(isCOD, hasContent, fate, answered)
  local canDelete = fate == "gone" or not answered
  return (hasContent and (isCOD or not canDelete)) and true or false
end

-- index -> whether the mail there can be sent back, by Mail.ReturnRule, from
-- its header as it stands. Nothing is allocated.
function Mail.Returnable(index)
  local _, _, sender, subject, money, cod, _, itemCount = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return false end
  local holds = (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0
  local fate, answered = Mail.ExpiryFate(index)
  return Mail.ReturnRule((tonumber(cod) or 0) > 0, holds, fate, answered)
end

-- index, id, name -> whether it is CERTAIN the mail there holds nothing but
-- the item `id` (or, with no id, the item named `name`): the header's own
-- item count is known and equals the stacks of that item the slots read
-- back, no slot reads as anything else, the header's gold is zero, it owes
-- no C.O.D., and the client says outright that it has no text of its own
-- (its text flag true; nil or unknown is not a no). Anything short of
-- certain answers false. The one bag's return goes without a question
-- only on this, at the click and again right before the command
-- (Mail.ReturnMails). Nothing is allocated.
function Mail.OnlyItem(index, id, name)
  local _, _, sender, subject, money, cod, _, itemCount, _, _, textCreated = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return false end
  itemCount = tonumber(itemCount)
  if not itemCount or itemCount < 1 then return false end
  if (tonumber(money) or 0) ~= 0 or (tonumber(cod) or 0) ~= 0 then return false end
  if textCreated ~= true then return false end
  local mine = 0
  for slot = 1, MAX_ATTACHMENTS do
    local slotName, slotId, tex = GetInboxItem(index, slot)
    if slotName or slotId or tex then
      local same
      if id ~= nil then same = slotId == id else same = slotName ~= nil and slotName == name end
      if not same then return false end
      mine = mine + 1
    end
  end
  return mine == itemCount
end

-------------------------------------------------------------
-- Queue construction -- the order, and the critical identity invariant
-------------------------------------------------------------

-- category [, order] -> queue, info
--
-- `queue` is an array of inbox indices in the order a run takes them: the
-- order the player sees them in (`order`, the collect screen's list as it is
-- drawn), or without one the box's own, newest first. An index names its
-- mail only as the queue is built. When a mail's last attachment and last
-- copper are taken the server deletes it and every higher index shifts down
-- by one; new mail arriving shifts every index up. A run that took queued
-- indices as they stand would loot the wrong mails -- including the C.O.D.
-- mails that were deliberately excluded. So a run keeps each queued mail's
-- identity and finds the mail again before each take ("A queued mail, found
-- again", below), and every take checks once more, immediately before its
-- command, that its index still names that mail (Mail.CollectMail, RunPlan).
-- This is the single most dangerous thing in the addon to get wrong.
--
-- `info` reports what the queue does NOT contain, so the caller can say so
-- instead of reporting a clean run over a truncated list:
--   numItems    mails addressable now
--   totalItems  mails the server has (may exceed numItems)
--   unreachable totalItems - numItems
--   unloaded    indices whose header has not arrived yet
--   skippedCOD  matching mails held back because they are C.O.D.
--   heldBack    matching mails left for now (Mail.HeldBack): stuck, or
--               holding items while the bags are full
--   left        mails All mail leaves where they are because of who sent
--               them ("All mail takes", Mail.SenderKind): 0 for every other
--               queue, and for All mail while it takes every mail
-- The player's own characters, as recipient keys: Postbox.lua's census,
-- account-wide, every realm. Read-only to every caller. Kept between calls
-- -- it was rebuilt on every list refresh, ten string operations per alt --
-- and rebuilt when the census has changed: characters are only ever added
-- to it (at their login), so the count of names is the whole signature. Each
-- name carries its realm, so a key never depends on the realm being known yet.
local ownKeys, ownKeysFrom, ownKeysCount = nil, nil, -1
function Mail.OwnCharacterKeys()
  local R = ns.Recipients
  local alts = ns.Store and ns.Store.Get and ns.Store.Get("alts")
  if not (R and type(R.Key) == "function") or type(alts) ~= "table" then return {} end
  local count = 0
  for _, names in pairs(alts) do
    if type(names) == "table" then count = count + #names end
  end
  if ownKeys and ownKeysFrom == alts and ownKeysCount == count then return ownKeys end
  local set = {}
  for realm, names in pairs(alts) do
    if type(names) == "table" then
      for i = 1, #names do
        -- Name-Realm's key; on Forever the full name's (R.CharacterKey).
        local key = (type(R.CharacterKey) == "function") and R.CharacterKey(names[i], realm)
          or R.Key(names[i] .. "-" .. realm)
        if key then set[key] = true end
      end
    end
  end
  ownKeys, ownKeysFrom, ownKeysCount = set, alts, count
  return set
end

-- sender text -> its recipient key, or nil for no sender at all (the game's
-- own mail) or a key that cannot be built. A bare sender is on the player's
-- realm, which R.Key resolves.
--
-- Remembered per sender text, because every list refresh asks it of every
-- mail. R.Key is pure once the player's realm is known, so an answer is kept
-- only when it carried a realm: a bare name keyed in the moment after login
-- when the realm is not known yet is asked again. The census is no part of a
-- key, so nothing it learns makes one stale. Bounded as the subjects are.
local SENDER_MEMO_MAX = 256
local senderMemo, senderMemoCount = {}, 0

local function SenderKeyOf(sender)
  if type(sender) ~= "string" or sender == "" then return nil end
  local known = senderMemo[sender]
  if known ~= nil then return known or nil end
  local R = ns.Recipients
  if not (R and type(R.Key) == "function") then return nil end
  local key, _, realm = R.Key(sender)
  if type(key) ~= "string" or key == "" then key = nil end
  if type(realm) == "string" and realm ~= "" then
    if senderMemoCount >= SENDER_MEMO_MAX then
      senderMemo, senderMemoCount = {}, 0
    end
    senderMemo[sender] = key or false
    senderMemoCount = senderMemoCount + 1
  end
  return key
end

-- index [, keys] -> whether the mail is from one of the player's own
-- characters. A bare sender is on the player's realm, which R.Key resolves.
function Mail.FromOwnCharacter(index, keys)
  local _, _, sender = GetInboxHeaderInfo(index)
  local key = SenderKeyOf(sender)
  return key ~= nil and (keys or Mail.OwnCharacterKeys())[key] == true
end

-- index -> the mail's sender as a recipient key, or nil.
function Mail.SenderKey(index)
  local _, _, sender = GetInboxHeaderInfo(index)
  return SenderKeyOf(sender)
end

-- category -> the set of sender keys (key -> true) a sweep BY SENDER takes,
-- or nil when the category is not one. Resolved at call time, so a group
-- deleted after its button was drawn resolves to the empty set and its sweep
-- finds nothing, never everything. The set is the caller's to read, never to
-- write.
local NO_SENDERS = {}
function Mail.SenderSet(category)
  if type(category) ~= "string" then return nil end
  local id = category:match("^group:(.+)$")
  if not id then return nil end
  local groups = ns.CharacterGroups
  local set = groups and type(groups.KeySet) == "function" and groups.KeySet(id) or nil
  return type(set) == "table" and set or NO_SENDERS
end

-------------------------------------------------------------
-- Who a mail is from, as one of four kinds
--
-- "All mail takes" (Options, Mail tab) lets All mail leave the mail of some
-- senders in the box. The kinds, and what tells them apart:
--
--   own      one of the player's own characters: the sender's key is in the
--            census (Mail.OwnCharacterKeys). Asked first, so their mail is
--            theirs whatever else is true of it.
--   players  another player. A mail holding gold or items says so itself:
--            the client knows whether the server would send it back to its
--            sender when it expires (Mail.ExpiryFate, "back"), which it does
--            for a player's mail and for no other. A subject or a name is
--            never taken for it, so a mail titled like an auction's is
--            still a player's.
--   ah       the auction house: a mail the server would delete ("gone")
--            that is classified as an auction's or signed by the house.
--   game     the game's own mail with something in it: any other mail the
--            server would delete rather than send back (the postmaster, a
--            quest's or a holiday's reward, a crafting order).
--
-- What cannot be told reads as a player's, so that it is left: a mail
-- holding nothing (a letter from one of the game's characters reads like a
-- player's), unless the auction house signed it or it carries an invoice;
-- a mail that was sent back (it would be deleted now, as the game's own
-- is, and is from whoever returned it); a mail from a game master, which
-- Blizzard's own Open All leaves for the player's hand too; and any mail
-- on a client that cannot say what becomes of it. One header read and at
-- most one question to the client; nothing is built.
-------------------------------------------------------------

-- index [, kind [, keys]] -> "own", "players", "ah" or "game". `kind` is
-- Mail.ClassifyMail's answer where the caller has it, `keys` the census.
function Mail.SenderKind(index, kind, keys)
  local _, _, sender, _, money, _, _, itemCount, _, wasReturned, _, _, isGM = GetInboxHeaderInfo(index)
  local key = SenderKeyOf(sender)
  if key ~= nil and (keys or Mail.OwnCharacterKeys())[key] == true then return "own" end
  if isGM then return "players" end
  local H = ns.Helpers
  local house = H ~= nil and type(H.IsAuctionHouse) == "function" and H.IsAuctionHouse(sender) == true
  if (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0 then
    if wasReturned then return "players" end
    local fate = Mail.ExpiryFate(index)
    if fate == "back" then return "players" end
    if fate == "gone" then
      if kind == nil then kind = Mail.ClassifyMail(index) end
      return (kind ~= "other" or house) and "ah" or "game"
    end
    -- The client cannot say: only the server's own invoice vouches for it.
    return InvoiceCategory(index) and "ah" or "players"
  end
  if house or InvoiceCategory(index) then return "ah" end
  return "players"
end

-- One inbox index, tested against the queue's rules and either taken or
-- accounted for in `info`. Shared by both builders below so they cannot
-- disagree about what a collectable mail is.
local function Consider(index, category, queue, info)
  if not HeaderLoaded(index) then
    info.unloaded = info.unloaded + 1
  elseif not Mail.IsReadPersistent(index) then
    local kind, hasCOD = Mail.ClassifyMail(index)
    -- "alts" and "other" split what is not auction mail between them: mail
    -- from your own characters, and everything else. They never overlap, so
    -- the two buttons never count or take the same mail.
    local match
    if info.senders then
      -- A sweep by sender (a character group): the mail these characters
      -- sent, of whatever kind.
      match = info.senders[Mail.SenderKey(index) or ""] == true
    elseif category == "alts" then
      match = Mail.FromOwnCharacter(index, info.altKeys)
    elseif category == "other" then
      match = kind == "other" and not Mail.FromOwnCharacter(index, info.altKeys)
    else
      match = (category == "all" or kind == category)
    end
    if match then
      if hasCOD then
        -- Bulk collection must never spend the player's money.
        info.skippedCOD = info.skippedCOD + 1
      elseif not info.picked and Mail.SweepLeaves(index, kind) then
        -- An unread letter with nothing attached that is not auction mail
        -- (Mail.SweepLeavesLetter): there is nothing to take, and a sweep
        -- would only read it unseen. It stays where it is, unread, for the
        -- player's click. Not mail left for who sent it either: the run's
        -- "Not taken" line does not count it. Auction mail holding nothing
        -- is taken (read) as ever. The player's own picks take what they
        -- pick, letters too.
        info.letters = info.letters + 1
      elseif info.takes and not info.takes[Mail.SenderKind(index, kind, info.altKeys)] then
        -- All mail, told to leave this sender's mail ("All mail takes"): it
        -- stays as it is, unread where it was unread, for the player's hand.
        info.left = info.left + 1
      elseif not info.picked and Mail.HeldBack(index) then
        -- Stuck, or waiting for bag room: a sweep that took it would only
        -- meet the same refusal again. The player's own picks are tried.
        info.heldBack = info.heldBack + 1
      else
        queue[#queue + 1] = index
      end
    end
  end
end

-- Each index once, however often a list names it: scratch for the two
-- builders below, emptied after each use.
local queueSeen = {}

-- indices, category, queue, info -> each inbox index of `indices` that is
-- one, in their order, considered once. Entries that name no mail -- the
-- collect list's divider -- are passed over.
local function ConsiderEach(indices, category, queue, info)
  local numItems = info.numItems
  for i = 1, #indices do
    local index = tonumber(indices[i])
    if index and index >= 1 and index <= numItems and not queueSeen[index] then
      queueSeen[index] = true
      Consider(index, category, queue, info)
    end
  end
end

-- `takes`, for All mail alone: the sender kinds it takes, kind -> true
-- (MailboxUI.GetAllMailTakes), or nil where it takes every mail. A mail of
-- any other kind is counted in info.left and not queued. No other queue is
-- given one: a sweep by kind or by sender, the rows on screen and the
-- player's picks are named choices, and take what they name.
function Mail.BuildQueue(category, order, takes)
  -- A new run: gold left from a stranger is asked about again.
  for fingerprint in pairs(stranger.declined) do stranger.declined[fingerprint] = nil end
  local numItems, totalItems = Mail.InboxNumItems()
  numItems = tonumber(numItems) or 0
  totalItems = tonumber(totalItems) or numItems

  local queue = {}
  local info = {
    numItems = numItems,
    totalItems = totalItems,
    unreachable = math.max(totalItems - numItems, 0),
    unloaded = 0,
    skippedCOD = 0,
    heldBack = 0,
    left = 0,
    letters = 0,
  }

  if category == "alts" or category == "other" then info.altKeys = Mail.OwnCharacterKeys() end
  info.senders = Mail.SenderSet(category)
  if category == "all" and type(takes) == "table" then
    info.takes, info.altKeys = takes, Mail.OwnCharacterKeys()
  end

  -- GetInboxNumItems returns 0 between MAIL_SHOW and the first
  -- MAIL_INBOX_UPDATE while a request for the inbox is out (with none out,
  -- the game's last list), so an empty result here means "nothing to do OR
  -- nothing known yet" and the caller is told which by info.totalItems.
  -- The mails in the order given, then any it does not name -- a list folded
  -- under its divider, or drawn before the last inbox update -- in the box's
  -- own order, so the whole inbox is still considered.
  if type(order) == "table" then ConsiderEach(order, category, queue, info) end
  for index = 1, numItems do
    if not queueSeen[index] then Consider(index, category, queue, info) end
  end
  for index in pairs(queueSeen) do queueSeen[index] = nil end

  return queue, info
end

-- The same queue, over an explicit set of inbox indices rather than the whole
-- inbox: what the collect screen's search hands over, so that "Collect" under
-- a filtered list takes the mails on screen and nothing else. Every rule
-- BuildQueue applies -- unloaded headers, finished mail, C.O.D., held back --
-- applies here too, and the queue comes out in the order the indices are
-- given: the caller's, which is the order the player sees.
-- `picked`: these are rows the player picked one by one, which are tried as a
-- click on each row would be -- stuck or not, bags full or not, an unread
-- letter too (C.O.D. is
-- still never swept).
function Mail.BuildQueueFor(indices, category, picked)
  for fingerprint in pairs(stranger.declined) do stranger.declined[fingerprint] = nil end
  category = category or "all"
  local numItems, totalItems = Mail.InboxNumItems()
  numItems = tonumber(numItems) or 0
  totalItems = tonumber(totalItems) or numItems

  local queue = {}
  local info = {
    numItems = numItems,
    totalItems = totalItems,
    unreachable = math.max(totalItems - numItems, 0),
    unloaded = 0,
    skippedCOD = 0,
    heldBack = 0,
    left = 0,
    letters = 0,
    picked = picked and true or nil,
  }

  if category == "alts" or category == "other" then info.altKeys = Mail.OwnCharacterKeys() end
  info.senders = Mail.SenderSet(category)
  ConsiderEach(indices, category, queue, info)
  for index in pairs(queueSeen) do queueSeen[index] = nil end

  return queue, info
end

-------------------------------------------------------------
-- A queued mail, found again
--
-- A collect run keeps what each queued mail IS, not where it was: it takes
-- mail in the order the player sees, so the mails it empties and the server
-- deletes are as often above the next one as below it, each moving its
-- index, and new mail arriving moves every index. What it keeps is
-- Fingerprint's fields -- sender, subject, C.O.D. -- compared as the header
-- hands them over, so finding a mail builds no string. Two mails alike in
-- all three are interchangeable here, as they are to the stuck registry.
-------------------------------------------------------------

-- index -> sender, subject, C.O.D. (a number): what a run keeps of a mail.
function Mail.QueuedIdentity(index)
  local _, _, sender, subject, _, cod = GetInboxHeaderInfo(index)
  return sender, subject, tonumber(cod) or 0
end

-- index, sender, subject, cod -> whether the mail at this index is that
-- queued mail (or its twin) and still has something to collect: the same
-- three fields, and not finished (Mail.IsReadPersistent's tests, on the one
-- header read). A letter emptied and kept, or a mail emptied on its way out,
-- is not it; nor is a mail that owes a C.O.D. it was not queued with -- no
-- queued mail owes one (Consider).
function Mail.QueuedAt(index, sender, subject, cod)
  local _, _, s, j, money, c, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  if s ~= sender or j ~= subject or (s == nil and j == nil) then return false end
  if (tonumber(c) or 0) ~= cod then return false end
  if not wasRead or (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0 then return true end
  return Mail.AttachmentsLeft(index) > 0
end

-- indices [, done] -> sender key -> how many of those mails a sweep by sender
-- would take right now. Consider's rules -- the header has arrived, something
-- is left in the mail, no C.O.D., not an unread letter, not held back --
-- applied once to the whole
-- list, so every sender-based button counts from ONE walk (a character group's
-- count is a sum over its members) instead of one walk per button. `done`,
-- where given, is the caller's verdict for each position of `indices` (true:
-- finished), which the collect screen's list walk has already paid for;
-- without it each mail is asked, sixteen slots and all. Entries that are not
-- inbox indices -- the list's divider -- are skipped.
function Mail.SenderTally(indices, done)
  local tally = {}
  if type(indices) ~= "table" then return tally end
  local numItems = tonumber((GetInboxNumItems())) or 0
  for i = 1, #indices do
    local index = tonumber(indices[i])
    if index and index >= 1 and index <= numItems then
      local _, _, sender, subject, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
      -- ReadHeader's "has it arrived", on the one read.
      local arrived = sender ~= nil or subject ~= nil or money ~= nil or cod ~= nil
      if arrived and (tonumber(cod) or 0) <= 0 then
        local finished
        if done then
          finished = done[i] == true
        else
          finished = Mail.IsReadPersistent(index)
        end
        itemCount = tonumber(itemCount) or 0
        -- An unread letter is left by every sweep (Consider): not counted.
        if not finished
           and not (not wasRead and Mail.SweepLeavesLetter(nil, sender, tonumber(money) or 0, 0, itemCount, wasRead, index))
           and not Mail.HeldBack(index, itemCount) then
          local key = SenderKeyOf(sender)
          if key then tally[key] = (tally[key] or 0) + 1 end
        end
      end
    end
  end
  return tally
end

-- Mails that "delete all read" may remove: read, no money, no attachments.
-- Descending: each delete moves every index above it down, so working
-- downwards leaves the indices still to go naming their mails.
function Mail.BuildDeleteQueue()
  local numItems = tonumber((GetInboxNumItems())) or 0
  local queue = {}
  for index = numItems, 1, -1 do
    if HeaderLoaded(index) then
      local _, _, _, _, money, _, _, itemCount, wasRead = GetInboxHeaderInfo(index)
      if wasRead and (tonumber(money) or 0) == 0 and (tonumber(itemCount) or 0) == 0
         and Mail.AttachmentsLeft(index) == 0 then
        queue[#queue + 1] = index
      end
    end
  end
  return queue
end

-------------------------------------------------------------
-- Bag space
--
-- Collecting marks every queued mail read, which resets its expiry clock and
-- moves it out of the unread view. Doing that for mails whose attachments
-- cannot physically fit is the damaging part, so the room is counted first.
-------------------------------------------------------------

-- Special bags and the reagent bag: what each can take of the mail.
--
-- An item fits a special bag where the item's family (C_Item.GetItemFamily)
-- shares a bit with the bag's (the second return of
-- C_Container.GetContainerNumFreeSlots), as the game's own rule has it; a
-- bag or quiver mailed as an item reports the family it HOLDS, so it fits
-- none. An item fits the reagent bag where it is a crafting reagent (the
-- 17th return of C_Item.GetItemInfo). No list of kinds is kept: a soul bag
-- takes only soul shards, which can never arrive by mail, so the mail never
-- fits it and it is never room.
--
-- Read for All mail's tooltip, a collect run's pre-flight, and a run keeping
-- bag slots free once it has reached them; never per frame. The bags are
-- read afresh each time; an item's family and reagent flag are kept by id,
-- at most FAMILY_MAX of them, and only once the client has described the
-- item (an undescribed one fits nothing, this time).
local special = {
  -- The bags with room as last read (Mail.SpecialRoom): family (0 for the
  -- reagent bag) and the room still unspent by the count under way.
  n = 0, family = {}, left = {}, usedSpecial = 0, usedReagent = 0,
  fam = {}, reagent = {}, cached = 0, FAMILY_MAX = 512,
  -- Each bag's id and the attachments the count has put in it; the room as
  -- it stood before a mail (special.Fit gives back a mail that does not
  -- fit); which mails of a queue fit (Mail.QueueRoomFit); and the special
  -- bags by name (Mail.SpecialRoomBags).
  bag = {}, used = {}, save = {}, saveUsed = {}, fit = {}, names = {}, counts = {},
  -- The slots of a mail Mail.KeepFreePlan has counted, by the mail's mark
  -- (`gen`), so nothing is cleared between mails.
  seen = {}, gen = 0,
  -- Stacks that need no slot (special.TopsUp): each item's stack size as
  -- the client gives it, kept by id like `fam` (at most FAMILY_MAX); the
  -- room the count under way has left in stacks of each item, false where
  -- it cannot be read (begun again by Mail.SpecialRoom); and what a mail
  -- changed of it, so special.Fit can give it back (special.Undo).
  stack = {}, stacks = 0, room = {}, undoId = {}, undoRoom = {}, undoN = 0,
}

-- The bag id of the reagent bag's slot, or nil where the client has none.
function special.ReagentSlot(lastBag)
  local slot = type(Enum) == "table" and type(Enum.BagIndex) == "table" and Enum.BagIndex.ReagentBag or nil
  if slot == nil and type(NUM_TOTAL_EQUIPPED_BAG_SLOTS) == "number" and NUM_TOTAL_EQUIPPED_BAG_SLOTS > lastBag then
    slot = lastBag + 1
  end
  return slot
end

-- family -> whether the bag in the reagent bag's slot is a reagent bag. On
-- retail that slot takes nothing else; on WoW Forever a soul bag or a
-- profession pouch can sit there, known by its family.
function special.IsReagentBag(family)
  return ns.IsForever ~= true or (tonumber(family) or 0) == 0
end

-- a, b -> whether two bag-family bitfields share a bit (Lua 5.1 has no bit
-- operators; the fields are under 2^28).
function special.Shares(a, b)
  while a > 0 and b > 0 do
    if a % 2 == 1 and b % 2 == 1 then return true end
    a, b = math.floor(a / 2), math.floor(b / 2)
  end
  return false
end

-- C_Item.GetItemInfo's returns -> the name, and whether the item is a
-- crafting reagent (its 17th).
function special.NameAndReagent(name, ...)
  return name, (select(16, ...)) == true
end

-- itemID -> its bag family and whether it is a crafting reagent, or nil
-- while the client has not described it.
function special.Describe(id)
  local fam = special.fam[id]
  if fam ~= nil then return fam, special.reagent[id] end
  if type(C_Item) ~= "table" or type(C_Item.GetItemFamily) ~= "function" then return nil end
  fam = tonumber((C_Item.GetItemFamily(id)))
  if fam == nil then return nil end
  local name, craft = nil, nil
  if type(C_Item.GetItemInfo) == "function" then name, craft = special.NameAndReagent(C_Item.GetItemInfo(id)) end
  -- A bag (class 1) or quiver (class 11) holds its family; it is no part of it.
  if type(C_Item.GetItemInfoInstant) == "function" then
    local classID = select(6, C_Item.GetItemInfoInstant(id))
    if classID == 1 or classID == 11 then fam = 0 end
  end
  if name == nil then return fam, false end
  if special.cached >= special.FAMILY_MAX then
    for k in pairs(special.fam) do special.fam[k], special.reagent[k] = nil, nil end
    special.cached = 0
  end
  special.fam[id], special.reagent[id] = fam, craft
  special.cached = special.cached + 1
  return fam, craft
end

-- A stack that joins one of the same item already in the bags fills that
-- stack's room and takes no slot; two stacks of one item in the mail fill
-- one slot between them where they fit one stack. Counted from what the
-- client says of the item alone: its stack size and how many of it the
-- bags hold (C_Item.GetItemCount), never by walking the bag slots. Held as
-- n of a stack of m, the bags have at least ceil(n / m) * m - n room in
-- stacks of it (more where it is split over several part stacks), so the
-- count never finds room the bags do not have. Where either cannot be read
-- the item counts a slot a stack, as it always did: that only ever asks or
-- stops sooner. Whether the game puts a stack it cannot join with (a bound
-- copy, say) in a slot of its own anyway is its own to say: with no slot
-- left it refuses the take, and the run stops for full bags as it does.

-- v -> v where it is a plain number, else nil (a secret value too).
function special.Number(v)
  if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
  return type(v) == "number" and v or nil
end

-- itemID -> how many of it make one stack, or nil where the client does
-- not say.
function special.StackSize(id)
  local m = special.stack[id]
  if m then return m end
  local api = C_Item
  if type(id) ~= "number" or type(api) ~= "table" or type(api.GetItemMaxStackSizeByID) ~= "function" then return nil end
  local ok, v = pcall(api.GetItemMaxStackSizeByID, id)
  m = ok and special.Number(v) or nil
  if not m or m < 1 then return nil end
  m = math.floor(m)
  if special.stacks >= special.FAMILY_MAX then
    for k in pairs(special.stack) do special.stack[k] = nil end
    special.stacks = 0
  end
  special.stack[id], special.stacks = m, special.stacks + 1
  return m
end

-- itemID, m -> the room the bags have now in stacks of it, at least (see
-- above), or nil where the count cannot be read.
function special.HeldRoom(id, m)
  local api = C_Item
  if type(api) ~= "table" or type(api.GetItemCount) ~= "function" then return nil end
  local ok, v = pcall(api.GetItemCount, id)
  local n = ok and special.Number(v) or nil
  if not n or n < 0 then return nil end
  return math.ceil(n / m) * m - n
end

-- id -> the room the count under way has left in stacks of the item (read
-- from the bags the first time it is asked), or nil where it is not known;
-- and its stack size.
function special.Room(id)
  local m = special.StackSize(id)
  if not m or m <= 1 then return nil end
  local r = special.room[id]
  if r == nil then
    r = special.HeldRoom(id, m) or false
    special.room[id] = r
  end
  return r or nil, m
end

-- id, r -> nothing: the item's room becomes r, the change kept for
-- special.Undo.
function special.SetRoom(id, r)
  local u = special.undoN + 1
  special.undoN, special.undoId[u], special.undoRoom[u] = u, id, special.room[id]
  special.room[id] = r
end

-- id, count -> true where a stack of `count` goes wholly into room the
-- count under way has in stacks of the item, that room then spent: it
-- takes no slot.
function special.TopsUp(id, count)
  local r = id ~= nil and special.Room(id)
  if not r or count > r then return false end
  special.SetRoom(id, r - count)
  return true
end

-- id, count -> nothing: a stack the count gives a slot of its own (it did
-- not top up). It fills what room was left first, and the rest begins a
-- stack whose room the next stack of the item can fill.
function special.Opens(id, count)
  local r, m = special.Room(id)
  if not r then return end
  local rest = count - r
  special.SetRoom(id, (rest >= 1 and rest <= m) and (m - rest) or false)
end

-- mark -> nothing: the room in stacks as it was when special.undoN was
-- `mark`.
function special.Undo(mark)
  for u = special.undoN, mark + 1, -1 do
    special.room[special.undoId[u]] = special.undoRoom[u]
  end
  special.undoN = mark
end

-- -> free slots in the general bags, free slots in the reagent bag, free
-- slots in special bags; nil when the container API is unavailable -- in
-- which case the caller should skip the check rather than guess.
--
-- The general bags are the backpack and the four bag slots (NUM_BAG_SLOTS),
-- and of those only the ones of family 0. That is the room any attachment
-- can use.
--
-- The reagent bag is counted apart. It takes only crafting reagents, so its
-- free slots are room for some mail and none at all for the rest -- and it
-- cannot be told apart by family, since it reports family 0 like any ordinary
-- bag (the client's own container code knows it by its bag id). Added into
-- one number, as it once was, a reagent bag with room left read as room while
-- every general slot was full. All mail's tooltip names it on a line of its
-- own.
--
-- Special bags are the bags of a non-zero family: a profession bag (herbs,
-- enchanting, mining...), a quiver or ammo pouch, a soul bag. Each takes only
-- the items that share its family. On retail they sit in the bag slots; on
-- WoW Forever the reagent bag's slot takes a soul bag or a profession pouch
-- too, so there a bag in that slot is the reagent bag only while its family
-- is 0. What a special bag can take of the mail is Mail.SpecialRoom's to say.
function Mail.FreeBagSlots()
  local getFree = (type(C_Container) == "table" and C_Container.GetContainerNumFreeSlots) or nil
  if type(getFree) ~= "function" then return nil end

  local lastBag = (type(NUM_BAG_SLOTS) == "number" and NUM_BAG_SLOTS) or 4
  local reagentBag = special.ReagentSlot(lastBag)

  local free, other = 0, 0
  for bag = 0, lastBag do
    if bag ~= reagentBag then
      local slots, family = getFree(bag)
      if (tonumber(family) or 0) == 0 then
        free = free + (tonumber(slots) or 0)
      else
        other = other + (tonumber(slots) or 0)
      end
    end
  end
  local reagent = 0
  if reagentBag then
    local slots, family = getFree(reagentBag)
    if special.IsReagentBag(family) then
      reagent = tonumber(slots) or 0
    else
      other = other + (tonumber(slots) or 0)
    end
  end
  return free, reagent, other
end

-- Begins a count of what the special bags and the reagent bag can take:
-- reads each that has room, special bags first (an herb fits an herb bag
-- before it fits the reagent bag). -> the number of special bags with room,
-- and whether the reagent bag has room.
function Mail.SpecialRoom()
  local s = special
  s.n, s.usedSpecial, s.usedReagent = 0, 0, 0
  -- The room in stacks is read afresh for each count too (special.Room).
  for k in pairs(s.room) do s.room[k] = nil end
  s.undoN = 0
  local getFree = (type(C_Container) == "table" and C_Container.GetContainerNumFreeSlots) or nil
  if type(getFree) ~= "function" then return 0, false end
  local lastBag = (type(NUM_BAG_SLOTS) == "number" and NUM_BAG_SLOTS) or 4
  local reagentBag = special.ReagentSlot(lastBag)
  local reagentFree = 0
  for bag = 1, (reagentBag and math.max(reagentBag, lastBag) or lastBag) do
    if bag <= lastBag or bag == reagentBag then
      local slots, family = getFree(bag)
      slots, family = tonumber(slots) or 0, tonumber(family) or 0
      if bag == reagentBag and special.IsReagentBag(family) then
        reagentFree = slots
      elseif family ~= 0 and slots > 0 then
        s.n = s.n + 1
        s.family[s.n], s.left[s.n], s.bag[s.n], s.used[s.n] = family, slots, bag, 0
      end
    end
  end
  local specials = s.n
  if reagentFree > 0 then
    s.n = s.n + 1
    s.family[s.n], s.left[s.n], s.bag[s.n], s.used[s.n] = 0, reagentFree, reagentBag, 0
  end
  return specials, reagentFree > 0
end

-- itemID [, spend] -> whether a bag of the count under way (Mail.SpecialRoom)
-- still has room for this item; with `spend`, that room is then spent.
function Mail.SpecialRoomFits(id, spend)
  local s = special
  if s.n == 0 or id == nil then return false end
  local fam, craft = special.Describe(id)
  if fam == nil then return false end
  for k = 1, s.n do
    local bagFamily = s.family[k]
    if s.left[k] > 0 and ((bagFamily == 0 and craft) or (bagFamily ~= 0 and special.Shares(fam, bagFamily))) then
      if spend then
        s.left[k], s.used[k] = s.left[k] - 1, s.used[k] + 1
        if bagFamily == 0 then s.usedReagent = s.usedReagent + 1 else s.usedSpecial = s.usedSpecial + 1 end
      end
      return true
    end
  end
  return false
end

-- index -> how many of this mail's attachments the bags of the count under
-- way take, spending their room. Read from the inbox's own item ids, which
-- are there before the mail is opened.
function Mail.SpecialRoomMail(index)
  if special.n == 0 then return 0 end
  local n = 0
  for slot = 1, MAX_ATTACHMENTS do
    local _, id = GetInboxItem(index, slot)
    if id ~= nil and Mail.SpecialRoomFits(id, true) then n = n + 1 end
  end
  return n
end

-- -> the attachments the count under way has put in special bags, and in
-- the reagent bag.
function Mail.SpecialRoomUsed()
  return special.usedSpecial, special.usedReagent
end

-- -> how many names the special bags of the count under way go by, among
-- those it put attachments in (never the reagent bag, whose room is said on
-- its own line; never a bag nothing fits, such as a soul bag). Each is then
-- Mail.SpecialRoomBag(i). Two bags of one name are one, their counts added.
-- The names are the client's own, so in the player's language
-- (C_Container.GetBagName); a bag whose name the client does not give is
-- named false.
function Mail.SpecialRoomBags()
  local s = special
  local getName = type(C_Container) == "table" and C_Container.GetBagName or nil
  local m = 0
  for k = 1, s.n do
    if s.family[k] ~= 0 and s.used[k] > 0 then
      local name = type(getName) == "function" and getName(s.bag[k]) or nil
      if type(name) ~= "string" or name == "" then name = false end
      local j = 0
      for q = 1, m do
        if s.names[q] == name then j = q end
      end
      if j > 0 then
        s.counts[j] = s.counts[j] + s.used[k]
      else
        m = m + 1
        s.names[m], s.counts[m] = name, s.used[k]
      end
    end
  end
  return m
end

-- i -> the attachments the count put in the i-th name of
-- Mail.SpecialRoomBags, and the name (false where the client gives none).
function Mail.SpecialRoomBag(i)
  return special.counts[i], special.names[i]
end

-- index, only -> the attachments of the mail a run takes: every one, or,
-- where the run takes one thing alone (opts.only), that item's stacks (the
-- gold alone: none).
function special.Count(index, only)
  if only ~= nil then return Mail.OnlyCount(index, only) end
  return Mail.AttachmentCount(index)
end

-- index, count, only -> how many of those need no general slot, their room
-- spent: the stacks that join stacks of their item (special.TopsUp), and
-- those the special bags and the reagent bag of the count under way take.
-- The mail's own items in turn, or, for one thing alone, each of that
-- item's stacks.
function special.Own(index, count, only)
  local own = 0
  for slot = 1, MAX_ATTACHMENTS do
    local _, id, _, n = GetInboxItem(index, slot)
    if id ~= nil and (only == nil or id == only) then
      n = tonumber(n) or 1
      if special.TopsUp(id, n) then
        own = own + 1
      else
        if Mail.SpecialRoomFits(id, true) then own = own + 1 end
        special.Opens(id, n)
      end
    end
  end
  return math.min(count, own)
end

-- queue, usable -> the mails of the queue that fit, in its order, and that
-- many; a mail fits when all its attachments do, in the special bags and the
-- reagent bag where they fit and in the general slots left of `usable` for
-- the rest. A mail that does not fit is passed over and takes nothing of the
-- room: a later one may fit what is left. Each attachment counts as a slot of
-- its own but one that joins a stack of its item (special.TopsUp). Gold and
-- a mail with nothing attached need no room. `only`, as Mail.QueueRoom's:
-- what is asked room for is that one thing's stacks.
function special.Fit(queue, usable, only)
  local s = special
  Mail.SpecialRoom()
  local fits, general = 0, 0
  for i = 1, #queue do
    local count = special.Count(queue[i], only)
    local own = 0
    if count > 0 then
      for k = 1, s.n do s.save[k], s.saveUsed[k] = s.left[k], s.used[k] end
      local usedS, usedR, mark = s.usedSpecial, s.usedReagent, s.undoN
      own = special.Own(queue[i], count, only)
      if general + count - own > usable then
        for k = 1, s.n do s.left[k], s.used[k] = s.save[k], s.saveUsed[k] end
        s.usedSpecial, s.usedReagent = usedS, usedR
        special.Undo(mark)
      end
    end
    if general + count - own <= usable then
      general = general + count - own
      fits = fits + 1
      s.fit[i] = true
    else
      s.fit[i] = false
    end
  end
  return fits
end

-- queue, usable -> how many mails of the queue fit (Mail.QueueRoomFit says
-- which), the attachment slots the whole queue needs, and those of them the
-- general bags must hold: what the special bags and the reagent bag take is
-- theirs (Mail.SpecialRoomUsed and Mail.SpecialRoomBags say how much, after,
-- of the whole queue), and a stack that joins a stack of its item needs no
-- slot (special.TopsUp). `usable` is the general slots the run may fill.
--
-- Where it all fits, every mail does and nothing more is asked. Where it does
-- not, the mails that fit are found in the queue's order, passing over each
-- that does not (special.Fit): a mail of gear that needs a general slot no
-- longer keeps the cloth behind it from the reagent bag. Worked out once
-- before a run, never per take.
--
-- `only`, where the run takes one thing alone (opts.only): that item's
-- stacks are all that is counted and all that is asked room for, each asked
-- of the special bags and the reagent bag by itself, under the same rule (a
-- mail whose stacks of it do not fit is passed over); the gold alone needs
-- no slot.
function Mail.QueueRoom(queue, usable, only)
  local specials, reagent = Mail.SpecialRoom()
  local scan = specials > 0 or reagent
  local needed, general = 0, 0
  for i = 1, #queue do
    local count = special.Count(queue[i], only)
    local own = 0
    if count > 0 then own = special.Own(queue[i], count, only) end
    needed = needed + count
    general = general + count - own
  end
  if general <= usable then
    for i = 1, #queue do special.fit[i] = true end
    return #queue, needed, general
  end
  local fits = special.Fit(queue, usable, only)
  -- The count of the whole queue again, for what the messages say beside the
  -- slots it needs (Mail.SpecialRoomUsed, Mail.SpecialRoomBags).
  Mail.SpecialRoom()
  if scan then
    for i = 1, #queue do
      local count = special.Count(queue[i], only)
      if count > 0 then special.Own(queue[i], count, only) end
    end
  end
  return fits, needed, general
end

-- i -> whether the i-th mail of the queue Mail.QueueRoom last counted fits.
function Mail.QueueRoomFit(i)
  return special.fit[i] == true
end

-- Letting the bags catch up, for runs that keep bag slots free.
--
-- The bags' count can lag a take: the take's handshake clears, and the item
-- reaches the bags (and the free count moves) a moment later. Read in that
-- moment, the count still offers the slot the take has just used, so a run
-- stopping at the slots it keeps went one item past them for every take
-- that lagged. Counting the takes ourselves instead would stop short: an
-- item that joins a stack in the bags uses no slot, and only the bags know.
-- So an item take of such a run is not over until the bags have caught up
-- with it -- their BAG_UPDATE_DELAYED, which usually comes before the
-- handshake clears and costs no wait at all -- and the next take is decided
-- from the count as it then stands. One take is watched at a time (a plan
-- runs its takes one by one), so the update after it is its own. Bounded by
-- one one-shot deadline; a take whose update never came counts as the slot
-- it would have used until the bags next update. BAG_UPDATE_DELAYED is
-- listened to only while a take is watched or so counted.
local bagsCatch = { gen = 0, watching = false, unconfirmed = 0, fn = nil, frame = nil, DEADLINE = 2 }

function bagsCatch.Listen(on)
  if on then
    if not bagsCatch.frame then
      bagsCatch.frame = CreateFrame("Frame")
      bagsCatch.frame:SetScript("OnEvent", bagsCatch.Updated)
    end
    bagsCatch.frame:RegisterEvent("BAG_UPDATE_DELAYED")
  elseif bagsCatch.frame then
    bagsCatch.frame:UnregisterEvent("BAG_UPDATE_DELAYED")
  end
end

function bagsCatch.Updated()
  bagsCatch.gen = bagsCatch.gen + 1
  bagsCatch.unconfirmed = 0
  local fn = bagsCatch.fn
  bagsCatch.fn = nil
  if not bagsCatch.watching then bagsCatch.Listen(false) end
  if fn then fn() end
end

-- keepFree -> the bags' update count as an item take is issued, or nil
-- where the run counts no slots (nil) and nothing is watched.
function bagsCatch.Watch(keepFree)
  if type(keepFree) ~= "number" or keepFree < 0 then return nil end
  bagsCatch.watching = true
  bagsCatch.Listen(true)
  return bagsCatch.gen
end

-- The watched take is over without anything reaching the bags (refused,
-- or no answer at all).
function bagsCatch.Drop(since)
  if since == nil then return end
  bagsCatch.watching = false
  if bagsCatch.unconfirmed == 0 then bagsCatch.Listen(false) end
end

-- since, fn -> fn(), now if the bags have updated since the take went out
-- (or nothing was watched), otherwise at their update or the deadline.
function bagsCatch.After(since, fn)
  if since == nil then return fn() end
  local function caughtUp()
    bagsCatch.Drop(since)
    fn()
  end
  if bagsCatch.gen > since then return caughtUp() end
  -- The frame probe's count of what a run's takes wait on (Postbox.lua, "The
  -- frame probe"; Perf.Pace counts only during a probed run).
  local pf = ns.Perf
  if pf and pf.Pace then pf.Pace("bags") end
  bagsCatch.fn = caughtUp
  C_Timer.After(bagsCatch.DEADLINE, function()
    if bagsCatch.fn ~= caughtUp then return end
    bagsCatch.fn = nil
    bagsCatch.watching = false
    bagsCatch.unconfirmed = bagsCatch.unconfirmed + 1
    fn()
  end)
end

-- keepFree -> true when a collect run keeping that many general bag slots
-- free ("Keep bag slots free", UI.GetKeepFreeSlots) must not take another
-- item: the next one could fill a slot, and there are no more free than
-- that. Counted from the general bags only, as the option says; what may
-- still go into a special bag or the reagent bag past that point is
-- Mail.KeepFreeGoesOn's to say. nil is never reached -- runs then go until
-- the bags are full, as they always have; 0 is a run that keeps none free
-- filling the bags to their last slot by its plan (CollectTab, BeginRun),
-- reached with none left -- and bags that cannot be counted do not stop a
-- run.
--
-- Asked of the bags as they stand once they have caught up with the run's
-- last take (bagsCatch, above); a take whose update never came counts as
-- the slot it would have used.
function Mail.KeepFreeReached(keepFree)
  if type(keepFree) ~= "number" or keepFree < 0 then return false end
  local free = Mail.FreeBagSlots()
  return free ~= nil and free - bagsCatch.unconfirmed <= keepFree
end

-- A run that has reached the slots it keeps free still takes what fits a
-- special bag or the reagent bag while that has room: the game fills such a
-- bag first, so the general slots stay as they are. Only while the general
-- slots are not below those kept: had an item gone to a general slot after
-- all, the next take finds one fewer, and nothing more goes but gold. A run
-- that began with fewer general slots free than it keeps measures from those
-- (Mail.KeepFreeFloor): what fits a special bag still goes, as the run's
-- question counted it, and nothing goes once a general slot is used.
--
-- keepFree [, id] -> whether the run may still take an item at all (some
-- special bag or the reagent bag has room, the general slots are not below
-- those kept), and, given an item id, whether that item fits such a bag.
function Mail.KeepFreeGoesOn(keepFree, id)
  if type(keepFree) ~= "number" or keepFree < 0 then return false, false end
  local free = Mail.FreeBagSlots()
  if free == nil or free - bagsCatch.unconfirmed < math.min(keepFree, bagsCatch.floor or keepFree) then
    return false, false
  end
  local specials, reagent = Mail.SpecialRoom()
  if specials == 0 and not reagent then return false, false end
  return true, id ~= nil and Mail.SpecialRoomFits(id)
end

-- And a stack that joins one of its item in the bags takes no slot, so a run
-- at the slots it keeps free still takes it, by the same measure: while the
-- general slots are not below those kept (or below where the run began),
-- and only once the bags have caught up with every take (bagsCatch), so
-- the count read is the bags' own (special.HeldRoom).
--
-- keepFree, id, count -> whether a stack of `count` of the item joins room
-- in stacks of it the bags hold now.
function Mail.KeepFreeTopsUp(keepFree, id, count)
  if type(keepFree) ~= "number" or keepFree < 0 or id == nil or bagsCatch.unconfirmed > 0 then return false end
  local free = Mail.FreeBagSlots()
  if free == nil or free < math.min(keepFree, bagsCatch.floor or keepFree) then return false end
  local m = special.StackSize(id)
  if not m or m <= 1 then return false end
  local r = special.HeldRoom(id, m)
  return r ~= nil and (tonumber(count) or 1) <= r
end

-- keepFree, index, only -> whether any stack of this mail (of `only`, an
-- item's id, where given) joins room in stacks the bags hold now
-- (Mail.KeepFreeTopsUp). Read from the inbox's own items.
function Mail.KeepFreeTopsUpMail(keepFree, index, only)
  for slot = 1, MAX_ATTACHMENTS do
    local _, id, _, count = GetInboxItem(index, slot)
    if id ~= nil and (only == nil or id == only) and Mail.KeepFreeTopsUp(keepFree, id, count) then return true end
  end
  return false
end

-- free -> nothing. A collect run's general slots free as it begins
-- (Mail.KeepFreeGoesOn); nil forgets them.
function Mail.KeepFreeFloor(free)
  bagsCatch.floor = tonumber(free)
end

-- keepFree, index -> whether any item of this mail may still be taken by a
-- run that has reached the slots it keeps free (Mail.KeepFreeGoesOn). Read
-- from the inbox's own item ids: the mail is not opened to ask.
function Mail.KeepFreeFitsMail(keepFree, index)
  if not Mail.KeepFreeGoesOn(keepFree) then return false end
  for slot = 1, MAX_ATTACHMENTS do
    local _, id = GetInboxItem(index, slot)
    if id ~= nil and Mail.SpecialRoomFits(id) then return true end
  end
  return false
end

-- index, opts -> true where a collect run keeping bag slots free
-- (opts.keepFree) has reached them and this mail holds nothing it may still
-- take: only items, none of which fits a special bag or the reagent bag with
-- room or joins a stack of its item in the bags (Mail.KeepFreeTopsUpMail).
-- Such a mail is left as it is -- not even fetched, so it stays unread
-- -- and Mail.CollectMail answers it "refused", kind "keep". One with gold
-- goes on: the gold needs no room, and the plan stops at its first item.
-- A take of one item alone (opts.only) leaves the gold, so the gold does not
-- carry it on, and only that item is asked of those bags; the gold alone
-- needs no room. Read from the header and the inbox's item ids, with no
-- command and nothing built: a run asks it of each mail before taking it
-- (CollectTab, RunStep), and passes over the ones it is true of.
function Mail.KeptBack(index, opts)
  local keepFree = opts and opts.keepFree
  if type(keepFree) ~= "number" or keepFree < 0 then return false end
  local _, _, _, _, money, cod, _, itemCount = GetInboxHeaderInfo(index)
  money, itemCount = tonumber(money) or 0, tonumber(itemCount) or 0
  -- What Mail.CollectMail answers otherwise before it asks this: a C.O.D. it
  -- may not pay, or one thing alone of which the mail holds none.
  if (tonumber(cod) or 0) > 0 and not opts.allowCOD then return false end
  local only = opts.only
  if only ~= nil and not Mail.OnlyLeft(index, only) then return false end
  if not (itemCount > 0 and (money <= 0 or type(only) == "number") and only ~= "money") then return false end
  if not Mail.KeepFreeReached(keepFree) then return false end
  if Mail.KeepFreeTopsUpMail(keepFree, index, type(only) == "number" and only or nil) then return false end
  if type(only) == "number" then return not select(2, Mail.KeepFreeGoesOn(keepFree, only)) end
  return not Mail.KeepFreeFitsMail(keepFree, index)
end

-- queue, usable, only, units -> what a collect run keeping bag slots free
-- will take of the queue, read before it begins and changing nothing: the
-- item stacks it takes, all the item stacks of the queue, and whether any
-- mail's gold comes out; `units[i]` is filled with what the run takes of the
-- i-th mail, its stacks and one for its gold (0 where it passes over it
-- whole). The run's own rules, in its own order: each mail's gold first (it
-- needs no room; never in a take of one item alone), then its stacks the
-- largest first (MailService, PlanOrder), each taken where it joins a stack
-- of its item (special.TopsUp: no slot), while a general slot above the kept
-- ones is left (`usable`, spent one a stack) or while it fits a special bag
-- or the reagent bag with room (Mail.SpecialRoom, spent instead: the game
-- fills such a bag first), passed over otherwise (Mail.KeptBack,
-- Mail.KeepFreeGoesOn, Mail.KeepFreeTopsUp). A C.O.D. gives nothing: a run
-- never pays one. `only` as Mail.QueueRoom's. Read from the headers, the
-- inbox's items and the bags' count of each, before any mail is opened. Where
-- the bags hold a stack split over several part stacks, a run can take more
-- than planned, never less for that reason. Leaves the special bags' count as
-- this plan spent them, for the words (Mail.SpecialRoomUsed,
-- Mail.SpecialRoomBags).
function Mail.KeepFreePlan(queue, usable, only, units)
  local s = special
  Mail.SpecialRoom()
  local left, taken, total, gold = math.max(0, tonumber(usable) or 0), 0, 0, false
  for i = 1, #queue do
    local index = queue[i]
    local _, _, _, _, money, cod = GetInboxHeaderInfo(index)
    local paysCOD = (tonumber(cod) or 0) > 0
    local u = 0
    if only == nil and not paysCOD and (tonumber(money) or 0) > 0 then u, gold = 1, true end
    if only ~= "money" then
      s.gen = s.gen + 1
      local mark = s.gen
      while true do
        local best, most, bestId = nil, 0, nil
        for slot = MAX_ATTACHMENTS, 1, -1 do
          if s.seen[slot] ~= mark then
            local _, id, _, count = GetInboxItem(index, slot)
            if id ~= nil and (only == nil or id == only) then
              count = tonumber(count) or 1
              if not best or count > most then best, most, bestId = slot, count, id end
            end
          end
        end
        if not best then break end
        s.seen[best] = mark
        total = total + 1
        if not paysCOD then
          if special.TopsUp(bestId, most) then
            u, taken = u + 1, taken + 1
          elseif Mail.SpecialRoomFits(bestId, true) then
            u, taken = u + 1, taken + 1
            special.Opens(bestId, most)
          elseif left > 0 then
            left, u, taken = left - 1, u + 1, taken + 1
            special.Opens(bestId, most)
          end
        end
      end
    end
    units[i] = u
  end
  return taken, total, gold
end

-- Total attachment slots a queue needs.
function Mail.QueueAttachmentSlots(queue)
  local needed = 0
  for i = 1, #queue do
    needed = needed + Mail.AttachmentCount(queue[i])
  end
  return needed
end

-- How many mails from the FRONT of the queue fit in `free` slots, and how many
-- slots that uses. The prefix, not an arbitrary subset: a run takes the queue
-- in its order, the order the player sees, so what fits is the first mails of
-- it and what waits is the rest.
function Mail.QueuePrefixThatFits(queue, free)
  local used, fits = 0, 0
  for i = 1, #queue do
    local need = Mail.AttachmentCount(queue[i])
    if used + need > free then break end
    used = used + need
    fits = fits + 1
  end
  return fits, used
end

-------------------------------------------------------------
-- Command layer :: the handshake
-------------------------------------------------------------

local COMMAND_POLL_INTERVAL = 0.05
-- 6 s. A congested realm can take several seconds to acknowledge a take, and
-- the 2 s this used to allow made the give-up path the common case. The real
-- fix is not the number: it is that giving up now stops the run and is reported
-- as a stop, rather than being treated as "the server is ready".
local COMMAND_MAX_ATTEMPTS = 120

-- How long to keep watching for the server's error text after the handshake
-- clears. The error packet and the command acknowledgement race each other, so
-- closing the watch the instant the handshake clears misses the reason about
-- half the time. Only refusals pay this; successful takes close it immediately.
local ERROR_WATCH_GRACE = 0.2

local function CommandPending()
  if type(C_Mail) ~= "table" or type(C_Mail.IsCommandPending) ~= "function" then
    return false
  end
  return C_Mail.IsCommandPending() and true or false
end

-- Is the mailbox still open? Asked before every irreversible command and again
-- between the steps of a bulk run, so that a run whose mailbox closes mid-flight
-- stops instead of firing the rest of its commands at nothing.
--
-- Two independent witnesses, and the answer is their OR.
--
--   THE CLIENT   C_PlayerInteractionManager, asked for a MailInfo interaction.
--                This used to ask IsMailboxOpen(), which is a Classic-era global
--                that retail no longer defines: the type() guard therefore
--                always fell through to `return true`, the answer was always
--                "open", and every "closed" early-stop in this file was
--                unreachable. Reviving them on one unverified probe is the risk
--                being managed here.
--   THE SHELL    our own session flag, set from MAIL_SHOW /
--                PLAYER_INTERACTION_MANAGER_FRAME_SHOW and cleared on the
--                matching close.
--
-- Deliberately fail-open. A wrong "open" costs one command the server declines
-- and a line of chat; a wrong "closed" is total and silent -- every collect in
-- the addon would stop before issuing anything. So ANY witness answering
-- "open" wins outright, "closed" needs at least one witness to have answered
-- with none answering open, and a client that answers neither question is
-- treated as open, exactly as before the probe existed. (In practice the
-- shell's flag always answers, so both witnesses agree before a run stops.)
local function MailboxOpen()
  local answered = false

  local manager = C_PlayerInteractionManager
  local enum = type(Enum) == "table" and Enum.PlayerInteractionType or nil
  local kind = enum and enum.MailInfo
  if type(manager) == "table"
     and type(manager.IsInteractingWithNpcOfType) == "function"
     and kind ~= nil then
    local ok, open = pcall(manager.IsInteractingWithNpcOfType, kind)
    if ok then
      if open then return true end
      answered = true
    end
  end

  local UI = ns.MailboxUI
  if UI and type(UI.IsMailboxOpen) == "function" then
    local ok, open = pcall(UI.IsMailboxOpen)
    if ok then
      if open then return true end
      answered = true
    end
  end

  return not answered
end

-- Published so the screens ask the same question of the same code rather than
-- keeping a second copy that can drift from this one.
Mail.IsMailboxOpen = MailboxOpen

-- Whether a command of Postbox's own is waiting for its answer (`on`), and
-- what the inbox's follower ("the inbox, followed") does on seeing the
-- channel held by a command that is not: `busy`, set there.
--
-- `yield`: at this mailbox a command of Postbox's has gone unanswered while
-- the client deleted a mail Postbox had emptied -- the client's delete is a
-- command of its own, sent a moment after the take it follows, and a
-- command sent in that moment is lost. From then on, while a mail Postbox
-- emptied is still to go (`leaving`, set by the follower), the next command
-- waits one frame, so the client's delete takes the channel first and is
-- waited for. `ahead`: the frame being waited.
local flight = { on = false, busy = nil, yield = false, leaving = nil, ahead = false }

-- The wait under way (WaitForCommand) and WhenIdle's: one at a time, since
-- one Postbox sequence at a time owns the channel, so each is a table kept,
-- not a closure made per command. A second while one is under way -- never
-- expected -- is waited for the old way, with a closure of its own.
local wait = { on = false, fn = nil, attempts = 0 }
local idle = { fn = nil, onTimeout = nil, aheadFn = nil, aheadTimeout = nil }

-- One poll of the wait under way.
local function WaitPoll()
  -- Blizzard's dialog is asking the player about gold from a stranger for
  -- this take: no deadline runs while they read it. Picked up again once
  -- the answer shows (stranger.Unpark, "Gold from a stranger").
  if stranger.asking then
    stranger.parked = true
    return
  end
  wait.attempts = wait.attempts + 1
  if CommandPending() then
    if wait.attempts >= COMMAND_MAX_ATTEMPTS then
      local fn = wait.fn
      wait.on, wait.fn = false, nil
      flight.on = false
      fn(true)
      return
    end
    C_Timer.After(COMMAND_POLL_INTERVAL, WaitPoll)
    return
  end
  local fn = wait.fn
  wait.on, wait.fn = false, nil
  flight.on = false
  fn(false)
end

-- The parked wait goes on, with a whole deadline from now, answering `fn`
-- instead where one is given. -> whether a wait was parked.
function stranger.Unpark(fn)
  if not stranger.parked then return false end
  stranger.parked = false
  if fn then wait.fn = fn end
  wait.attempts = 0
  C_Timer.After(COMMAND_POLL_INTERVAL, WaitPoll)
  return true
end

-- Polls until the server is ready, then calls callback(timedOut). The callback
-- always runs, but `timedOut` true means we gave up waiting: the command may
-- still be in flight, so the caller must NOT treat it as success and must not
-- issue another command on the back of it. `idle`: the wait is for a command
-- that is not Postbox's, before one of its own goes (WhenIdle).
local function WaitForCommand(callback, idleWait)
  if not idleWait then flight.on = true end
  if not wait.on then
    wait.on, wait.fn, wait.attempts = true, callback, 0
    C_Timer.After(COMMAND_POLL_INTERVAL, WaitPoll)
    return
  end
  local attempts = 0
  local function poll()
    attempts = attempts + 1
    if CommandPending() then
      if attempts >= COMMAND_MAX_ATTEMPTS then
        flight.on = false
        callback(true)
        return
      end
      C_Timer.After(COMMAND_POLL_INTERVAL, poll)
      return
    end
    flight.on = false
    callback(false)
  end
  C_Timer.After(COMMAND_POLL_INTERVAL, poll)
end

local WhenIdle

-- WhenIdle's wait is over.
local function IdleDone(timedOut)
  local pf = ns.Perf
  if pf and pf.Pace then pf.Pace("idle", wait.attempts) end
  local fn, onTimeout = idle.fn, idle.onTimeout
  idle.fn, idle.onTimeout = nil, nil
  if timedOut then
    onTimeout()
    return
  end
  fn()
end

-- The frame waited ahead of a command (`yield` above) is over.
local function IdleAhead()
  local fn, onTimeout = idle.aheadFn, idle.aheadTimeout
  idle.aheadFn, idle.aheadTimeout = nil, nil
  WhenIdle(fn, onTimeout)
  flight.ahead = false
end

-- Runs `fn` once the command channel is idle. Never issues anything itself.
function WhenIdle(fn, onTimeout)
  if not CommandPending() then
    -- One frame first, where the client's own delete may be about to take
    -- the channel (`yield` above); then as ever.
    if flight.yield and not flight.ahead and flight.leaving and flight.leaving() then
      local pf = ns.Perf
      if pf and pf.Pace then pf.Pace("yield") end
      flight.ahead = true
      idle.aheadFn, idle.aheadTimeout = fn, onTimeout
      C_Timer.After(0, IdleAhead)
      return
    end
    fn()
    return
  end
  -- Held by a command that is not Postbox's, as one of its own is about to
  -- go: the client's own, perhaps deleting a mail Postbox emptied.
  if flight.busy then flight.busy() end
  if idle.fn then
    WaitForCommand(function(timedOut)
      if timedOut then
        onTimeout()
        return
      end
      fn()
    end, true)
    return
  end
  idle.fn, idle.onTimeout = fn, onTimeout
  WaitForCommand(IdleDone, true)
end

-------------------------------------------------------------
-- Command layer :: exclusive ownership of the channel
--
-- IsCommandPending is a client-wide flag, not a per-caller one, so two Postbox
-- sequences running at once would interleave their commands and each would read
-- the other's handshake as its own. One sequence at a time, enforced here rather
-- than trusted to the UI: clicking a mail row during a bulk run must be a no-op,
-- not a corrupted run.
-------------------------------------------------------------

-- The sequence that owns the channel, as a number: each claim's own, so a
-- release by a sequence long over cannot free another's claim, and a claim
-- makes no table.
local channelOwner, channelClaims = nil, 0

function Mail.IsBusy()
  return channelOwner ~= nil
end

local function Claim()
  if channelOwner then return nil end
  channelClaims = channelClaims + 1
  channelOwner = channelClaims
  return channelOwner
end

local function Release(token)
  if channelOwner == token then channelOwner = nil end
end

-- Test mail (MailboxUI.SetTestMail): while the Mail tab lists sample mail in
-- the inbox's place, nothing goes to the inbox from here. A sample row
-- stands on an index that may be a real mail's; the screens already leave
-- the samples alone, and this is the floor under them, so a path that slips
-- past them still sends nothing. Every command answers "closed", which
-- every caller already stops on, and the body fetch answers nil. Never on
-- while a command is out: the switch waits for the channel to be free.
local testHold = false

function Mail.Hold(on)
  testHold = on and true or false
end

function Mail.Held()
  return testHold
end

-------------------------------------------------------------
-- Command layer :: the body fetch
--
-- GetInboxText is the one mail API the UI used to call for itself, and it is
-- the one that most deserves not to be: it reads like a getter and it is not.
-- It is a server command that loads the body AND the attachment links AND marks
-- the mail read -- which, on a mail holding nothing else, moves it out of the
-- Collect tab's actionable list the moment it lands. Every caller has to know
-- that, so it is stated here once instead of in a comment beside each call.
--
-- Refused while another Postbox sequence owns the channel: a command issued
-- then is discarded by the server, and its handshake would be read by the
-- sequence that does own the channel as its own acknowledgement. nil means
-- "nothing was sent"; "" means the mail genuinely has no text.
--
-- No handshake of its own. This is a fetch whose result the caller reads
-- immediately from the cache the client keeps for the open mailbox; the
-- sequences that need the fetch to have LANDED (Mail.CollectMail) wait on
-- IsCommandPending themselves and do not come through here.
-------------------------------------------------------------

function Mail.FetchMailBody(index)
  if testHold or type(GetInboxText) ~= "function" then return nil end
  if Mail.IsBusy() then return nil end
  if not MailboxOpen() then return nil end
  local text = GetInboxText(index)
  if type(text) ~= "string" then return "" end
  return text
end

-------------------------------------------------------------
-- Command layer :: server refusal reason (best effort)
--
-- When the server refuses a take it tells the player why, as an ordinary red UI
-- error ("You already have one of those", "You can't carry any more of those
-- items"). That text is far more useful than anything we could infer, so it is
-- captured -- carefully, because UI_ERROR_MESSAGE is global and fires for
-- anything the player does.
--
-- Every one of these holds before the text is handed back:
--   * the listener is open only from just before a take until shortly after its
--     handshake clears, so errors from the rest of the session are never seen;
--   * the text is only read after we have INDEPENDENTLY established, from the
--     mail's own contents, that the take was refused;
--   * if two different messages arrived inside the window we cannot say which
--     (if either) belongs to the mail, so nothing is returned.
--
-- The caller is expected to attribute it as the game's words, never as our own
-- conclusion about the cause.
-------------------------------------------------------------

local ErrorWatch = { message = nil, ambiguous = false, active = false, frame = nil }

function ErrorWatch.Open()
  if not ErrorWatch.frame then
    local f = CreateFrame("Frame")
    f:SetScript("OnEvent", function(_, _, a1, a2)
      if not ErrorWatch.active then return end
      -- Words the game keeps secret cannot be compared or kept: not ours.
      if issecretvalue and (issecretvalue(a1) or issecretvalue(a2)) then return end
      -- Retail passes (errorType, message); older signatures pass the message
      -- alone. Take whichever argument is the string.
      local msg = (type(a2) == "string" and a2) or (type(a1) == "string" and a1) or nil
      if not msg or msg == "" then return end
      if ErrorWatch.message == nil then
        ErrorWatch.message = msg
      elseif ErrorWatch.message ~= msg then
        ErrorWatch.ambiguous = true
      end
    end)
    ErrorWatch.frame = f
  end
  ErrorWatch.message = nil
  ErrorWatch.ambiguous = false
  ErrorWatch.active = true
  ErrorWatch.frame:RegisterEvent("UI_ERROR_MESSAGE")
end

function ErrorWatch.Close()
  if ErrorWatch.frame then
    ErrorWatch.frame:UnregisterEvent("UI_ERROR_MESSAGE")
  end
  ErrorWatch.active = false
  if ErrorWatch.ambiguous then return nil end
  return ErrorWatch.message
end

-------------------------------------------------------------
-- Command layer :: does this index still name the mail we started on
--
-- An index stops naming a mail the moment that mail is emptied: the server
-- deletes it and every higher index slides down onto it. Anything measured
-- after that is a fact about somebody else's mail. Sender + subject + C.O.D. is
-- not a unique id -- two identical auction mails collide -- but a collision
-- means the two are interchangeable for the only question being asked, and the
-- alternative (no check at all) is to keep firing takes at whatever moved in.
-------------------------------------------------------------

local function Fingerprint(index)
  local _, _, sender, subject, _, cod = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return nil end
  return tostring(sender) .. "\001" .. tostring(subject) .. "\001" .. tostring(tonumber(cod) or 0)
end

-- fingerprint -> what the same mail's fingerprint reads once its C.O.D. is
-- paid, or nil for a mail that owes none. The first take from a C.O.D. mail
-- pays the whole amount and the header reads 0 from then on, so a mail with
-- more than one item changes fingerprint under a take that landed while the
-- rest of its items are still in it. RunPlan follows it across that one
-- change and no other. A mail that owes nothing -- almost every mail --
-- answers from the find, which builds no string.
local function PaidFingerprint(fingerprint)
  if type(fingerprint) ~= "string" or fingerprint:find("\0010$") then return nil end
  local head, cod = fingerprint:match("^(.*\001)([^\001]*)$")
  if not head or (tonumber(cod) or 0) <= 0 then return nil end
  return head .. "0"
end

-- How many mails the inbox lists now.
local function Listed()
  return tonumber((GetInboxNumItems())) or 0
end

-------------------------------------------------------------
-- Command layer :: the inbox, followed
--
-- An index names a mail only while nothing moves under it, and a good deal
-- moves under a collect. A mail Postbox has emptied that has no text of its
-- own is deleted by the client a moment later ("Mail on its way out"), new
-- mail comes in at the top of the box, a box too big to list whole lists
-- more at its foot, and a mail can expire or be returned. Judging from the
-- count alone ("one mail fewer, so the take landed") takes an unrelated mail
-- leaving for a take, and waiting for each emptied mail to go before the next
-- take costs a removal's time per mail.
--
-- So the inbox is followed. From Postbox's first command or run at a mailbox
-- until it closes, the mails' headers are kept as last read -- sender,
-- subject, money, C.O.D. and items -- and whenever an inbox update arrives,
-- it is read again and lined up against them, mail by mail. What
-- Postbox expects is tried first: the emptied mails it is waiting on to
-- leave, and the mail its command may be emptying (`target`, compared by
-- sender and subject alone, since its own take changes the rest). Failing
-- that, one other mail leaving, new mail at the top (1 to 3), or more listed
-- at the foot (1 to 3), in that order. An update that leaves the count as it
-- was can still have moved every mail ("Same count", below). What moved is
-- written to a short log
-- -- this mail went, so many came in at the top -- and anything that holds an
-- index keeps a stamp (Mail.Stamp: the log as it read the index) and asks
-- Mail.Rebase where that mail is now: an index; nil, the mail went (one
-- Postbox emptied, deleted by the client, or one that left by itself); or
-- false, when the log cannot say -- two mails alike could each be the one
-- that went, or nothing lined up at all. False is never guessed past: a take
-- stops as "moved" and a run looks for the mail again by what it is.
--
-- Lining up is a narrow band: only as many mails as are fewer can have gone,
-- so each mail is weighed against a few places, and the two extreme ways of
-- lining them up (each mail as early as it can be, and as late) are compared.
-- A mail placed the same by both is known; one placed differently is not,
-- unless every mail it could be is one emptied and on its way out, and then
-- which is which changes nothing.
--
-- Same count. A list refresh can bring new mail in at the top while the last
-- listed drops off the foot (a box listing all it can), take mail away while
-- as many more are listed at the foot, or take one mail away while another
-- comes in, and the count reads as it did with every index moved. So each
-- update is read, whatever the count says, and lined up: every mail where it
-- was (the target by sender and subject); `k` new at the top with the last
-- `k` dropped off the foot, only where the server's count rose; `d` gone
-- with `d` more listed at the foot, only where it fell, lined up as a change
-- of count is; or every mail where it was with one holding less (another
-- addon took its gold). A box that reads the same more than one of those
-- ways cannot say which happened, and nothing is vouched for. Anything else
-- lines nothing up.
--
-- Cost: one count per inbox update, and each header read once; lining up
-- reads nothing more. No table is made after the first time. Nothing is
-- read away from a mailbox, or before Postbox has acted at it.
-------------------------------------------------------------

-- At most this many may have gone in one change of count, and one log holds
-- this many changes: a stamp older than that answers false.
local TRACK_BAND, TRACK_LOG = 8, 64
-- An emptied mail not gone within this many seconds is taken to stay.
local TRACK_LEAVE = 10
-- Log entries: a span whose mails cannot be told apart, a mail gone, mail
-- in at the top, and everything at once.
local T_AMB, T_DEL, T_INS, T_LOST = 1, 2, 3, 4

local track = {
  -- `viaBus`: the updates come through the event bus (TrackOnUpdate).
  on = false, frame = nil, viaBus = false,
  -- An inbox update has arrived since the inbox was last read.
  dirty = false,
  -- What the server says it holds, as last read (GetInboxNumItems' second).
  total = 0,
  -- Of that, mails the list was seen to lose while the server's count did
  -- not fall with them: gone, and still counted until the game lists the
  -- box again (Mail.InboxNumItems, "The server's count, behind", below).
  ghost = 0,
  -- The mails as last read (`n` of them): sender, subject, money, C.O.D.,
  -- items; `left`, when Postbox emptied the mail and expects the client to
  -- delete it (GetTime, or false); `busy`, whether the command channel was
  -- seen held by a command not Postbox's while it waited to go.
  n = 0, s = {}, j = {}, m = {}, c = {}, i = {}, left = {}, busy = {},
  -- The mails as read now, lined up against them, and the scratch the
  -- lining up writes (swapped in as the new reading).
  cs = {}, cj = {}, cm = {}, ci = {}, cc = {}, cleft = {}, cbusy = {},
  ok = {}, lo = {}, hi = {}, gl = {}, gr = {}, amb = {},
  -- How many of the mails are waiting to leave, and how many have been seen
  -- to go since the mailbox opened.
  leaving = 0, gone = 0,
  -- The mail a command of Postbox's is working on, in the numbering above:
  -- an index, nil once it went as its command emptied it, or false when it
  -- cannot be said. `leaves`: the command under way may empty it and see it
  -- go, and `sentAt` when that command was sent (GetTime).
  target = nil, leaves = false, sentAt = 0,
  -- Where the target would be had its take been refused while a twin of it
  -- went, when the last reading could not say which (TrackStayed), or nil.
  stay = nil,
  -- The log: `seq` entries so far, the last TRACK_LOG of them kept.
  seq = 0, kind = {}, a = {}, b = {},
  -- Readings made (TrackSync), and the last lining up weighed of one
  -- (TrackFits: its reading, its ways and its answer).
  sync = 0, fitSync = -1, fitA = 0, fitF = 0, fitU = 0, fitR = false, fitD = nil, fitW = nil, fitUU = nil,
}

local function TrackLog(kind, a, b)
  track.seq = track.seq + 1
  local k = (track.seq - 1) % TRACK_LOG + 1
  track.kind[k], track.a[k], track.b[k] = kind, a or 0, b or 0
end

-- Row `x` of the inbox into the arrays given.
local function TrackRead(x, S, J, M, C, I)
  local _, _, sender, subject, money, cod, _, items = GetInboxHeaderInfo(x)
  S[x], J[x] = (sender == nil) and false or sender, (subject == nil) and false or subject
  M[x], C[x], I[x] = tonumber(money) or 0, tonumber(cod) or 0, tonumber(items) or 0
end

-- TrackSame, the rule every lining up weighs a mail by: the mail last read
-- at `x` against the one read now at `y`, the same by sender and subject,
-- and by its contents unless it is the command's target. Written out where
-- it is weighed (TrackFits, TrackWalk, TrackInPlace, TrackShifted), with the
-- tables read once a pass rather than once a mail:
--   S[x] == CS[y] and J[x] == CJ[y]
--     and (x == target or (M[x] == CM[y] and C[x] == CC[y] and I[x] == CI[y]))

-- Whether the mail last read at `x` may go unexplained: Postbox emptied it,
-- or the command under way may.
local function TrackMayGo(x)
  local t = track
  return t.left[x] or (x == t.target and t.leaves)
end

-- One way of lining up: the `a` mails read first are new at the top, the
-- `f` read last are new at the foot, and between them the mails last read,
-- in order, less those gone -- each that may go freely (TrackMayGo), and at
-- most `u` others. Fills `ok` from the end (whether the rest can be lined
-- up from mail x with the band at d, u others still allowed) and answers
-- whether all of it can.
--
-- The same reading is often weighed the same way twice in one sync (the
-- same count tries the ways, then the one that fitted is walked): the last
-- answer is kept with the reading it was made of (t.sync, moved as each
-- sync reads the inbox) and its ways, and asked again it is given again,
-- `ok` still holding what it filled. TrackSame is written out in the loop,
-- the same comparisons in the same order, once for each mail and place
-- rather than once for each count of others allowed.
local function TrackFits(a, f, u)
  local t = track
  if t.fitSync == t.sync and t.fitA == a and t.fitF == f and t.fitU == u then
    return t.fitR, t.fitD, t.fitW, t.fitUU
  end
  local n, m = t.n, Listed() - a - f
  local D = n - m
  t.fitSync, t.fitA, t.fitF, t.fitU = t.sync, a, f, u
  if m < 0 or D < 0 or D > TRACK_BAND then
    t.fitR, t.fitD, t.fitW, t.fitUU = false, nil, nil, nil
    return false
  end
  local ok, U = t.ok, u + 1
  local W = (D + 1) * U
  local S, J, M, C, I = t.s, t.j, t.m, t.c, t.i
  local CS, CJ, CM, CC, CI = t.cs, t.cj, t.cm, t.cc, t.ci
  local target, left, leaves = t.target, t.left, t.leaves
  for x = n + 1, 1, -1 do
    local mayGo = x <= n and (left[x] or (x == target and leaves))
    for d = 0, D do
      local y = x - d
      -- TrackSame(x, a + y), where y may be matched at all.
      local same = false
      if x <= n and y >= 1 and y <= m then
        local z = a + y
        same = S[x] == CS[z] and J[x] == CJ[z]
          and (x == target or (M[x] == CM[z] and C[x] == CC[z] and I[x] == CI[z]))
      end
      for v = 0, u do
        local yes
        if x > n then
          yes = (d == D)
        elseif y < 1 then
          yes = false
        else
          yes = (same and ok[x * W + d * U + v + 1 + W])
            or (d < D and mayGo and ok[x * W + (d + 1) * U + v + 1 + W])
            or (v > 0 and d < D and ok[x * W + (d + 1) * U + v + W])
        end
        ok[(x - 1) * W + d * U + v + 1 + W] = yes and true or false
      end
    end
  end
  local fits = ok[0 * W + 0 * U + u + 1 + W] == true
  t.fitR, t.fitD, t.fitW, t.fitUU = fits, D, W, U
  return fits, D, W, U
end

-- One walk over a lining up that fits: `late` lines each mail up as late as
-- it can (each that may go, goes first), else as early. Writes where each
-- mail last read is now into `into` (0: gone) and, for each mail read now,
-- which mail it is into `at`. (TrackSame and TrackMayGo written out, as in
-- TrackFits.)
local function TrackWalk(a, u, D, W, U, late, into, at)
  local t = track
  local ok, n = t.ok, t.n
  local m = n - D
  local d, v = 0, u
  local S, J, M, C, I = t.s, t.j, t.m, t.c, t.i
  local CS, CJ, CM, CC, CI = t.cs, t.cj, t.cm, t.cc, t.ci
  local target, left, leaves = t.target, t.left, t.leaves
  for x = 1, n do
    local y = x - d
    local match = false
    if y >= 1 and y <= m then
      local z = a + y
      match = S[x] == CS[z] and J[x] == CJ[z]
        and (x == target or (M[x] == CM[z] and C[x] == CC[z] and I[x] == CI[z]))
        and ok[x * W + d * U + v + 1 + W]
    end
    local free = d < D and (left[x] or (x == target and leaves)) and ok[x * W + (d + 1) * U + v + 1 + W]
    local other = v > 0 and d < D and ok[x * W + (d + 1) * U + v + W]
    if match and not (late and (free or other)) then
      into[x], at[y] = a + y, x
    elseif free then
      into[x], d = 0, d + 1
    else
      into[x], d, v = 0, d + 1, v - 1
    end
  end
end

-- What became of mail `x` (last read), as an index now, nil (gone), or
-- false, from the walks' answer. Gone is nil only for a mail that may go
-- (TrackMayGo); any other gone is a mail the log cannot vouch for.
local function TrackFate(x)
  local t = track
  if t.amb[x] then return false end
  local now = t.lo[x]
  if now ~= 0 then return now end
  if TrackMayGo(x) then return nil end
  return false
end

-- The target lined up as gone as its command emptied it, while the reading
-- kept of it still holds what that command was to take -- its landing was
-- never seen -- and a mail read now where it would be had it stayed reads
-- exactly as it did (a + y, `y` from x less as many as went, to x). The
-- take may have been refused and that twin of it have gone instead: the
-- two cannot be told apart by the log (`amb`, between the target and the
-- mail lined up there), and `stay` keeps where the target would be, for the
-- command's own evidence to decide (PlanLook). Only until the next reading.
local function TrackStayed(a, D, m, gl, gr, amb)
  local t = track
  local x = t.target
  if type(x) ~= "number" or not t.leaves or t.lo[x] ~= 0 or amb[x] then return end
  if t.m[x] <= 0 and t.i[x] <= 0 then return end
  for y = x - D, x do
    local z = a + y
    if y >= 1 and y <= m and t.cs[z] == t.s[x] and t.cj[z] == t.j[x] and t.cm[z] == t.m[x]
       and t.cc[z] == t.c[x] and t.ci[z] == t.i[x] then
      local first, last = x, x
      if gl[y] < first then first = gl[y] end
      if gr[y] < first then first = gr[y] end
      if gl[y] > last then last = gl[y] end
      if gr[y] > last then last = gr[y] end
      for k = first, last do amb[k] = true end
      t.stay = z
      return
    end
  end
end

-- For the removals line of /postbox debug (Postbox.lua, Perf.Removal), only
-- while recording is on: mail `x`, on its way out, went (`gone`) -- the time
-- since the take that emptied it was sent, and whether the channel was held
-- by another command meanwhile -- or was not seen to go.
local function TrackPerf(x, gone)
  local perf = ns.Perf
  if not (perf and perf.Removal) then return end
  if gone then
    perf.Removal(((GetTime() or 0) - track.left[x]) * 1000, track.busy[x] and true or false)
  elseif perf.RemovalStayed then
    perf.RemovalStayed()
  end
end

-- The channel is held by a command that is not Postbox's while mails it
-- emptied wait to go: noted against each, for the removals line.
local function TrackBusy()
  local t = track
  if t.leaving == 0 or flight.on or not ns.Perf then return end
  for x = 1, t.n do if t.left[x] then t.busy[x] = true end end
end
flight.busy = TrackBusy
flight.leaving = function() return track.on and track.leaving > 0 end

-- A command of Postbox's went out when `gone` emptied mails had been seen to
-- go, and it went unanswered: if one went while it was out, the client's
-- delete took its moment (flight.yield).
local function TrackUnanswered(gone)
  if track.gone > gone then flight.yield = true end
end

-- Emptied mails still listed after TRACK_LEAVE are taken to stay.
local function TrackLapse()
  local t = track
  if t.leaving == 0 then return end
  local now = GetTime() or 0
  for x = 1, t.n do
    if t.left[x] and now - t.left[x] > TRACK_LEAVE then
      TrackPerf(x, false)
      t.left[x], t.busy[x] = false, false
      t.leaving = t.leaving - 1
    end
  end
end

local function TrackAll()
  local t = track
  local n, total = GetInboxNumItems()
  t.n = tonumber(n) or 0
  t.total = tonumber(total) or t.n
  t.ghost = 0
  t.dirty = false
  t.leaving = 0
  for x = 1, t.n do
    TrackRead(x, t.s, t.j, t.m, t.c, t.i)
    t.left[x], t.busy[x] = false, false
  end
  for x = t.n + 1, #t.left do t.left[x], t.busy[x] = nil, nil end
end

-- Same count ("Same count", above): every mail read now where it was last
-- read, as TrackSame weighs it (the target by sender and subject).
-- (TrackSame written out, as in TrackFits.)
local function TrackInPlace()
  local t = track
  local S, J, M, C, I = t.s, t.j, t.m, t.c, t.i
  local CS, CJ, CM, CC, CI = t.cs, t.cj, t.cm, t.cc, t.ci
  local target = t.target
  for x = 1, t.n do
    if not (S[x] == CS[x] and J[x] == CJ[x]
        and (x == target or (M[x] == CM[x] and C[x] == CC[x] and I[x] == CI[x]))) then
      return false
    end
  end
  return true
end

-- `k` new at the top and the last `k` dropped off the foot: every mail read
-- now below the new ones is the one `k` above it. (TrackSame written out.)
local function TrackShifted(k)
  local t = track
  local S, J, M, C, I = t.s, t.j, t.m, t.c, t.i
  local CS, CJ, CM, CC, CI = t.cs, t.cj, t.cm, t.cc, t.ci
  local target = t.target
  for y = k + 1, t.n do
    local x = y - k
    if not (S[x] == CS[y] and J[x] == CJ[y]
        and (x == target or (M[x] == CM[y] and C[x] == CC[y] and I[x] == CI[y]))) then
      return false
    end
  end
  return true
end

-- Every mail where it was by sender and subject, and one at most, other than
-- the target, holding something else now: a mail changed where it is. Only
-- by holding less -- what another addon's take leaves -- and never one on
-- its way out (`left`): a mail does not fill up where it stands, and an
-- emptied one "full again" is one gone with another in its place.
local function TrackOneChanged()
  local t = track
  local changed = false
  for x = 1, t.n do
    if t.s[x] ~= t.cs[x] or t.j[x] ~= t.cj[x] then return false end
    if x ~= t.target and not (t.m[x] == t.cm[x] and t.c[x] == t.cc[x] and t.i[x] == t.ci[x]) then
      if changed or t.left[x] or t.cm[x] > t.m[x] or t.cc[x] > t.c[x] or t.ci[x] > t.i[x] then return false end
      changed = true
    end
  end
  return true
end

-- The same count, read again, `total` the server's now -> 0, nothing moved;
-- `k`, k new at the top and the last k dropped off the foot; nil and `d`,
-- `u`, d gone and d more listed at the foot (u of them not expected to go:
-- TrackFits); or false, nothing lines up, or two ways do.
--
-- Which ways are tried follows the server's count. New mail at the top
-- pushes the last off the foot of a full list only with new mail on the
-- server: tried only where its count rose. Mail gone with as many more
-- listed at the foot, only with less on it: tried where its count fell, by
-- at least as many. Either way the box may also read as it did -- the new
-- mail kept back, or mail gone that was never listed -- and when it reads
-- two ways nothing is vouched for.
local function TrackSameCount(total)
  local t = track
  local arrived, fell = total > t.total, total < t.total
  local inPlace = TrackInPlace()
  local shift, refill, ru = 0, 0, 0
  if arrived then
    local most = t.n - 1
    if most > TRACK_BAND then most = TRACK_BAND end
    for k = 1, most do
      if TrackShifted(k) then
        if shift ~= 0 then return false end
        shift = k
      end
    end
  elseif fell then
    local most = t.total - total
    if most > TRACK_BAND then most = TRACK_BAND end
    if most > t.n then most = t.n end
    for d = 1, most do
      if TrackFits(0, d, 0) then
        if refill ~= 0 then return false end
        refill = d
      end
    end
    -- Or one other mail gone unexplained, with one more at the foot: as
    -- one other may go where the count falls (TrackSync).
    if refill == 0 and most >= 1 and TrackFits(0, 1, 1) then refill, ru = 1, 1 end
  end
  if inPlace then
    if shift ~= 0 or refill ~= 0 then return false end
    return 0
  end
  if shift ~= 0 then return shift end
  local changed = not arrived and TrackOneChanged()
  if refill ~= 0 then
    if changed then return false end
    return nil, refill, ru
  end
  if changed then return 0 end
  return false
end

-- The same count read again (Track*, above) and lined up as nothing moved,
-- new mail at the top, or nothing at all (`how`, TrackSameCount's): the
-- log told, the target and the marks of what is on its way out followed,
-- and the reading kept.
local function TrackKeepSame(total, how)
  local t = track
  local n = t.n
  -- The mails still counted after they went (t.ghost): the server's count
  -- moving up, or anything new lined up, is the game's word on the box
  -- again; its count falling takes as many of them off.
  if how ~= 0 or total > t.total then
    t.ghost = 0
  elseif total < t.total then
    t.ghost = math.max(0, t.ghost - (t.total - total))
  end
  t.total = total
  if how == false then
    -- Nothing lines up: every index held is unknown from here on.
    TrackLog(T_LOST)
    if t.target ~= nil then t.target = false end
    for x = 1, n do
      if t.left[x] then TrackPerf(x, false) end
      t.left[x], t.busy[x] = false, false
    end
    t.leaving = 0
  elseif how > 0 then
    -- The last `how` are no longer listed: where they are, nothing says.
    TrackLog(T_AMB, n - how + 1, n)
    TrackLog(T_INS, how)
    for x = n - how + 1, n do if t.left[x] then TrackPerf(x, false) end end
    if type(t.target) == "number" then
      if t.target > n - how then t.target = false else t.target = t.target + how end
    end
    local cleft, cbusy = t.cleft, t.cbusy
    for y = 1, how do cleft[y], cbusy[y] = false, false end
    t.leaving = 0
    for x = 1, n - how do
      cleft[x + how], cbusy[x + how] = t.left[x], t.busy[x]
      if t.left[x] then t.leaving = t.leaving + 1 end
    end
    t.left, t.cleft = t.cleft, t.left
    t.busy, t.cbusy = t.cbusy, t.busy
  end
  t.s, t.cs = t.cs, t.s
  t.j, t.cj = t.cj, t.j
  t.m, t.cm = t.cm, t.m
  t.c, t.cc = t.cc, t.c
  t.i, t.ci = t.ci, t.i
end

-- The inbox as it reads now, lined up against the mails last read: the log
-- told what moved, the target followed, and the reading kept. Read again on
-- every update (`dirty`) and on any change of either count.
local function TrackSync()
  local t = track
  if not t.on then return end
  local now, total = GetInboxNumItems()
  now = tonumber(now) or 0
  total = tonumber(total) or now
  if now == t.n and total == t.total and not t.dirty then return end
  if not MailboxOpen() then return end
  t.dirty, t.stay = false, nil
  TrackLapse()
  for y = 1, now do TrackRead(y, t.cs, t.cj, t.cm, t.cc, t.ci) end
  -- A new reading: no lining up made of the last one stands (TrackFits).
  t.sync = t.sync + 1
  local a, f, u = 0, 0, 0
  local fits, D, W, U
  if now == t.n then
    -- The same count ("Same count", above): mail gone with as many more at
    -- the foot is lined up below, as a change of count is; the rest is
    -- TrackKeepSame's.
    local how, d, du = TrackSameCount(total)
    if how ~= nil then return TrackKeepSame(total, how) end
    f, u = d, du
    fits, D, W, U = TrackFits(0, f, u)
  else
    -- Expected first; then one other gone; then new mail at the top, or more
    -- listed at the foot -- the server's count grows with new mail and not
    -- with more of it listed, so that says which to try first -- with as many
    -- as the count says, and each as many more as may have gone.
    fits, D, W, U = TrackFits(0, 0, 0)
    if not fits then u = 1; fits, D, W, U = TrackFits(0, 0, 1) end
    local topFirst = total > t.total
    for d = 0, TRACK_BAND do
      if fits then break end
      local k = now - t.n + d
      if k >= 1 then
        for pass = 1, 2 do
          if not fits then
            if (pass == 1) == topFirst then
              a, f, u = k, 0, 0
            else
              a, f, u = 0, k, 0
            end
            fits, D, W, U = TrackFits(a, f, 0)
          end
        end
      end
    end
  end
  -- The server's count, behind (Mail.InboxNumItems): the mails lined up as
  -- gone that its count did not fall with are still counted in it. Nothing
  -- lined up, anything new listed, or its count rising: its word stands.
  if not fits or a > 0 or f > 0 or total > t.total then
    t.ghost = 0
  else
    local fell = t.total - total
    if fell < 0 then fell = 0 end
    t.ghost = math.max(0, t.ghost + (t.n - now) - fell)
  end
  t.total = total
  local n = t.n
  if not fits then
    -- Nothing lines up: every index held is unknown from here on.
    TrackLog(T_LOST)
    if t.target ~= nil then t.target = false end
    for x = 1, n do if t.left[x] then TrackPerf(x, false) end end
  else
    local lo, hi, gl, gr, amb = t.lo, t.hi, t.gl, t.gr, t.amb
    TrackWalk(a, u, D, W, U, false, lo, gl)
    TrackWalk(a, u, D, W, U, true, hi, gr)
    for x = 1, n do amb[x] = false end
    -- A mail read now that the two walks put on different mails: every
    -- mail between could be it, unless each is one on its way out and the
    -- mail read now is empty -- any of them, and nothing else moves.
    local m = now - a - f
    for y = 1, m do
      local x1, x2 = gl[y], gr[y]
      if x1 < x2 then
        local same = t.cm[a + y] == 0 and t.ci[a + y] == 0
        for x = x1, x2 do if not TrackMayGo(x) then same = false end end
        if not same then
          for x = x1, x2 do amb[x] = true end
        end
      end
    end
    TrackStayed(a, D, m, gl, gr, amb)
    -- The log: the spans that cannot be told apart, each mail gone (from
    -- the last, so each names the numbering before it), then the new.
    local x = 1
    while x <= n do
      if amb[x] then
        local first = x
        while x < n and amb[x + 1] do x = x + 1 end
        TrackLog(T_AMB, first, x)
      end
      x = x + 1
    end
    for x2 = n, 1, -1 do
      if lo[x2] == 0 then
        TrackLog(T_DEL, x2)
        if t.left[x2] then
          t.gone = t.gone + 1
          if not amb[x2] then TrackPerf(x2, true) end
        end
      end
    end
    if a > 0 then TrackLog(T_INS, a) end
    -- The target, and the marks of what is on its way out, follow. A target
    -- gone as its command emptied it is a removal the removals line counts,
    -- from the command's sending.
    if type(t.target) == "number" then
      local x = t.target
      t.target = TrackFate(x)
      if t.target == nil and t.leaves and lo[x] == 0 then
        t.gone = t.gone + 1
        local perf = ns.Perf
        if perf and perf.Removal then perf.Removal(((GetTime() or 0) - t.sentAt) * 1000, false) end
      end
    end
    local cleft, cbusy = t.cleft, t.cbusy
    for y = 1, now do cleft[y], cbusy[y] = false, false end
    t.leaving = 0
    for x3 = 1, n do
      local y = lo[x3]
      if y > 0 and t.left[x3] and not amb[x3] then
        cleft[y], cbusy[y] = t.left[x3], t.busy[x3]
        t.leaving = t.leaving + 1
      end
    end
  end
  -- The reading now becomes the one kept.
  t.s, t.cs = t.cs, t.s
  t.j, t.cj = t.cj, t.j
  t.m, t.cm = t.cm, t.m
  t.c, t.cc = t.cc, t.c
  t.i, t.ci = t.ci, t.i
  if fits then
    t.left, t.cleft = t.cleft, t.left
    t.busy, t.cbusy = t.cbusy, t.busy
  else
    for y = 1, now do t.left[y], t.busy[y] = false, false end
    t.leaving = 0
  end
  t.n = now
end

-- Inbox updates seen this session, counted whether the inbox is followed or
-- not (Mail.InboxGen).
local inboxGen = 0

-- For /postbox debug's Performance block, only while recording is on
-- (Postbox.lua, Perf.Days and Perf.Window): two things about the client
-- that no source says and two rules here lean on. Does a mail's time left
-- (daysLeft) run down between inbox updates, or only change with one (the
-- C.O.D. click's CLICK_DAYS_SLACK)? And does new mail arriving at a list of
-- fifty move the list -- new at the top, the last off the foot -- with the
-- count the same ("Same count", above), and does a mail leaving such a list
-- bring one more in at its foot in the same update? So at each update the
-- first and the last mail listed are read and kept, with the count, the
-- server's count and the time; the next update compares, and so does the
-- start of any command of Postbox's with no update since. Numbers and "the
-- same mail or not" only: no name is kept beyond the next reading. Off, the
-- update reads ns.Perf, finds nil, and none of this runs.
local look = {
  visit = nil, gen = -1, at = 0, n = 0, total = 0,
  s1 = nil, j1 = nil, m1 = 0, c1 = 0, d1 = nil,
  sn = nil, jn = nil, mn = 0, cn = 0, dn = nil,
}

local function LookRead(x)
  local _, _, sender, subject, money, cod, days = GetInboxHeaderInfo(x)
  return sender, subject, tonumber(money) or 0, tonumber(cod) or 0, tonumber(days)
end

-- The first mail as read now against the kept reading: the same mail, by
-- what it holds and who sent it.
local function LookSameTop(s, j, m, c)
  local L = look
  return (s ~= nil or j ~= nil) and s == L.s1 and j == L.j1 and m == L.m1 and c == L.c1
end

-- An update (TrackOnUpdate): the two ends read again and weighed against
-- the last update's reading, then kept.
local function LookUpdate(perf)
  local L = look
  local n, total = GetInboxNumItems()
  n = tonumber(n) or 0
  total = tonumber(total) or n
  local now = GetTime() or 0
  local s1, j1, m1, c1, d1, sn, jn, mn, cn, dn
  if n >= 1 then
    s1, j1, m1, c1, d1 = LookRead(1)
    sn, jn, mn, cn, dn = LookRead(n)
  end
  if L.visit == perf.visit and L.gen >= 0 and n >= 1 then
    if perf.Days and LookSameTop(s1, j1, m1, c1) and d1 and L.d1 and now - L.at >= 1 then
      perf.Days((L.d1 - d1) * 86400, now - L.at, false)
    end
    -- New mail at an unchanged count; or mail gone from a full list (more
    -- on the server than it listed), the count unchanged or not.
    if perf.Window and ((n == L.n and total > L.total) or (total < L.total and L.total > L.n and n <= L.n)) then
      local footSame = (sn ~= nil or jn ~= nil) and sn == L.sn and jn == L.jn and mn == L.mn and cn == L.cn
      perf.Window(n, L.total, total, not LookSameTop(s1, j1, m1, c1), not footSame, L.d1, d1, L.dn, dn, L.n)
    end
  end
  L.visit, L.gen, L.at, L.n, L.total = perf.visit, inboxGen, now, n, total
  L.s1, L.j1, L.m1, L.c1, L.d1 = s1, j1, m1, c1, d1
  L.sn, L.jn, L.mn, L.cn, L.dn = sn, jn, mn, cn, dn
end

-- A command of Postbox's starting (TrackBegin) with no update since the
-- last: the first mail's time left now against that update's reading.
local function LookBetween()
  local perf = ns.Perf
  local L = look
  if not (perf and perf.Days) or L.visit ~= perf.visit or L.gen ~= inboxGen or L.n < 1 then return end
  local s1, j1, m1, c1, d1 = LookRead(1)
  local now = GetTime() or 0
  if LookSameTop(s1, j1, m1, c1) and d1 and L.d1 and now - L.at >= 1 then
    perf.Days((L.d1 - d1) * 86400, now - L.at, true)
  end
end

-- An inbox update: read before anything else is told of it. Postbox's
-- event bus calls this first of all its handlers (registered as this file
-- loads, below), so nothing asks where a mail is from a reading the update
-- has made stale.
local function TrackOnUpdate()
  inboxGen = inboxGen + 1
  local perf = ns.Perf
  if perf then LookUpdate(perf) end
  local t = track
  if not t.on then return end
  t.dirty = true
  if ns.Perf and t.leaving > 0 and CommandPending() then TrackBusy() end
  TrackSync()
end

local function TrackOnEvent(_, event, kind)
  if event == "MAIL_INBOX_UPDATE" then return TrackOnUpdate() end
  if event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
    local enum = type(Enum) == "table" and Enum.PlayerInteractionType or nil
    if not (enum and kind == enum.MailInfo) then return end
  end
  -- The mailbox closed: nothing held survives it.
  local t = track
  t.on = false
  flight.yield = false
  if t.frame then
    t.frame:UnregisterEvent("MAIL_INBOX_UPDATE")
    t.frame:UnregisterEvent("MAIL_CLOSED")
    t.frame:UnregisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
  end
  for x = 1, t.n do if t.left[x] then TrackPerf(x, false) end end
  t.n, t.leaving, t.target, t.leaves, t.stay, t.ghost = 0, 0, nil, false, nil, 0
  TrackLog(T_LOST)
end

-- Followed from now, at an open mailbox, if it is not already.
local function TrackArm()
  local t = track
  if t.on or not MailboxOpen() or type(CreateFrame) ~= "function" then return end
  if not t.frame then
    t.frame = CreateFrame("Frame")
    t.frame:SetScript("OnEvent", TrackOnEvent)
  end
  t.on = true
  if not t.viaBus then t.frame:RegisterEvent("MAIL_INBOX_UPDATE") end
  t.frame:RegisterEvent("MAIL_CLOSED")
  t.frame:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
  TrackAll()
  -- A stamp from before is from another reading altogether.
  TrackLog(T_LOST)
end

-- The inbox's updates come through the event bus, first of its handlers;
-- without a bus, through the journal's own frame while it is armed.
do
  local bus = ns.Events
  if bus and type(bus.Register) == "function" and bus.Register("MAIL_INBOX_UPDATE", TrackOnUpdate) then
    track.viaBus = true
  end
end

-- -> how many inbox updates have arrived this session: a mark of the inbox
-- that costs nothing to take and follows nothing. Whatever was bound to an
-- index at one mark is bound to the same mail at the same mark; once the
-- mark has moved it may not be (the collect screen's rows, ConfirmCOD).
function Mail.InboxGen()
  return inboxGen
end

-- -> the log as it stands: a stamp for Mail.Rebase. Followed from here on.
function Mail.Stamp()
  if ns.Perf then LookBetween() end
  TrackArm()
  TrackSync()
  return track.seq
end

-- index, stamp -> where the mail that was at `index` when `stamp` was taken
-- is now: an index; nil, it went; false, the log cannot say (see above).
function Mail.Rebase(index, stamp)
  local t = track
  if not t.on or type(index) ~= "number" or type(stamp) ~= "number" then return false end
  TrackSync()
  local seq = t.seq
  if stamp > seq or seq - stamp >= TRACK_LOG then return false end
  for e = stamp + 1, seq do
    local k = (e - 1) % TRACK_LOG + 1
    local kind = t.kind[k]
    if kind == T_LOST then return false end
    if kind == T_AMB then
      if index >= t.a[k] and index <= t.b[k] then return false end
    elseif kind == T_DEL then
      local r = t.a[k]
      if index == r then return nil end
      if index > r then index = index - 1 end
    elseif kind == T_INS then
      index = index + t.a[k]
    end
  end
  return index
end

do
  -- stamp, n, map -> whether the inbox is followed and the log reaches back
  -- to `stamp`; when it does, map[x] for x = 1..n is where the mail that was
  -- at x when `stamp` was taken is now, as Mail.Rebase answers it one at a
  -- time: an index, 0 (it went) or false (the log cannot say). Mail
  -- Memory's capture lines its last look up with this (CaptureNow). Arms
  -- nothing and reads nothing: it answers false where the inbox is not
  -- followed, or where the reading kept is not the inbox as it stands (an
  -- update not yet read, a count that moved), so it never reads ahead of the
  -- take path's own reading.
  local function TrackCurrent()
    local t = track
    if not t.on or t.dirty then return false end
    local now, total = GetInboxNumItems()
    now = tonumber(now) or 0
    return now == t.n and (tonumber(total) or now) == t.total
  end

  function Mail.LinedUp(stamp, n, map)
    local t = track
    if type(stamp) ~= "number" or not TrackCurrent() then return false end
    local seq = t.seq
    if stamp > seq or seq - stamp >= TRACK_LOG then return false end
    for x = 1, n do map[x] = x end
    for e = stamp + 1, seq do
      local k = (e - 1) % TRACK_LOG + 1
      local kind = t.kind[k]
      if kind == T_LOST then return false end
      local a = t.a[k]
      for x = 1, n do
        local at = map[x]
        if at then
          if kind == T_AMB then
            if at >= a and at <= t.b[k] then map[x] = false end
          elseif kind == T_DEL then
            if at == a then map[x] = 0 elseif at > a then map[x] = at - 1 end
          elseif kind == T_INS then
            if at > 0 then map[x] = at + a end
          end
        end
      end
    end
    return true
  end

  -- -> the log's mark now (a stamp for Mail.LinedUp), or nil where the
  -- reading kept is not the inbox as it stands (TrackCurrent). Arms nothing.
  function Mail.LogMark()
    if not TrackCurrent() then return nil end
    return track.seq
  end

  -- The server's count, behind. GetInboxNumItems' second number is the
  -- server's count as the game last listed the box, and a mail that leaves
  -- the list (emptied and deleted by the client, deleted, returned) can
  -- leave it before that count is told again: a WoW Forever box read 1
  -- listed of 2 for 15 seconds after its one AH mail was emptied, until the
  -- game's own next listing (Blizzard's inbox asks for one whenever the two
  -- differ below the cap, MailFrame's InboxFrame update) said 1 of 1. A
  -- collect run asks for that listing as it ends; a single take does not.
  -- So the mails the following above lined up as gone, beyond any fall of
  -- the server's count in the same reading, are taken off it (t.ghost)
  -- until the game lists the box again: its count moving at all, new mail
  -- listed, or nothing lining up clears them, so real mail held past the
  -- list is never hidden past the game's next word, and only mail seen to
  -- go is ever taken off. Never below the list itself.
  -- -> listed, held (the server's count less those): every count of the
  -- box shown -- the Mail tab's line of mail past the list, its Inbox
  -- plate and All mail, a run's queue, Mail Memory and through it the
  -- minimap icon -- reads this, never GetInboxNumItems' second.
  -- Read only: it syncs nothing and arms nothing; where the reading kept is
  -- not the inbox as it stands (TrackCurrent), the game's numbers as they
  -- are.
  function Mail.InboxNumItems()
    local n, total = GetInboxNumItems()
    n = tonumber(n) or 0
    total = tonumber(total) or n
    local t = track
    if t.ghost > 0 and t.on and not t.dirty and n == t.n and total == t.total then
      total = total - t.ghost
      if total < n then total = n end
    end
    return n, total
  end
end

-- A command sequence's mail, followed while it works (Mail.CollectMail,
-- Mail.TakeAttachment, the single commands): begun at `index`, then asked
-- where it is before each command and after each answer.
local function TrackBegin(index)
  if ns.Perf then LookBetween() end
  TrackArm()
  TrackSync()
  local t = track
  t.target, t.leaves, t.stay = t.on and index or nil, false, nil
end

-- -> the target's index now, nil (it went as its command emptied it), or
-- false (not known); its index as begun when nothing is followed.
local function TrackWhere(index)
  local t = track
  if not t.on then return index end
  TrackSync()
  return t.target
end

-- The command about to go may empty the target and see it deleted.
local function TrackMayEmpty(leaves)
  track.leaves = leaves and true or false
  if leaves then track.sentAt = GetTime() or 0 end
end

-- The command's answer is read: the target as it now stands is the reading
-- kept of it, and, emptied with no text of its own (`gone`), it is on its
-- way out.
local function TrackSettled(gone)
  local t = track
  t.leaves = false
  local x = t.target
  if not t.on or type(x) ~= "number" then return end
  TrackSync()
  x = t.target
  if type(x) ~= "number" or x > t.n then return end
  TrackRead(x, t.s, t.j, t.m, t.c, t.i)
  if gone and not t.left[x] then
    -- Waited on from the moment the command that emptied it was sent.
    t.left[x], t.busy[x] = t.sentAt or GetTime() or 0, false
    t.leaving = t.leaving + 1
  end
end

local function TrackEnd()
  track.target, track.leaves, track.stay = nil, false, nil
end

-- -> whether the target is not known only because the last reading could
-- not say whether it went as its command emptied it or stayed while a twin
-- went (TrackStayed). TrackWent settles it as gone, on the command's own
-- evidence.
local function TrackMaybeWent()
  return track.target == false and track.stay ~= nil
end

local function TrackWent()
  local t = track
  t.target, t.stay = nil, nil
  t.gone = t.gone + 1
  local perf = ns.Perf
  if perf and perf.Removal then perf.Removal(((GetTime() or 0) - t.sentAt) * 1000, false) end
end

-------------------------------------------------------------
-- Command layer :: the C.O.D. the player confirmed
--
-- The first take from a C.O.D. mail pays it, so a C.O.D. is paid only for
-- the mail the player clicked and confirmed, and for nothing that merely
-- reads like it. Sender, subject and amount do not tell two C.O.D.s from one
-- trader apart, and an index names a mail only while nothing has moved under
-- it: a mail below it leaving moves it down one, and its twin above slides
-- into the index reading exactly as it did. So what was clicked is kept
-- whole -- its index with a stamp of the inbox as it stood ("the inbox,
-- followed"), its fingerprint, the first item it holds, and the mail's time
-- left with when it was read -- and every command on that mail, from the
-- question's answer to the plan's last take, goes only to where that mail
-- is known to be now, while it still reads as it did. Anything else is
-- answered "moved", with nothing more sent.
--
-- The time left (GetInboxHeaderInfo's daysLeft) is fractional and two mails
-- sent apart differ in it; whether the client counts it down between inbox
-- updates is not known, so it matches either way: as it was, or as it was
-- less the time since (CLICK_DAYS_SLACK, about a minute, either side).
--
-- And one confirmation pays once. The take that is to pay goes once for
-- what was clicked (`spent` from then on): seen to pay, the plan goes on
-- with the paid mail; not seen to -- refused, or the mail not where the
-- journal says -- the plan ends there, and only the character's money says
-- whether it paid. Anything more is the player's next click.
-------------------------------------------------------------

local CLICK_DAYS_SLACK = 0.0007

-- index -> the item in the mail's first slot that holds one, by its item ID
-- (GetInboxItem, which the header brings without the body), or nil. Two
-- C.O.D.s from one trader with one subject and one price can hold different
-- things: what the mail holds is part of what was clicked, and nothing is
-- taken out of a mail before the take that pays.
local function FirstItem(index)
  for slot = 1, MAX_ATTACHMENTS do
    local _, id = GetInboxItem(index, slot)
    if id ~= nil then return id end
  end
  return nil
end
Mail.FirstItem = FirstItem

-- index -> what was clicked, for a mail that owes a C.O.D.: { index, stamp,
-- fingerprint, days, at, item }. nil for a header that has not arrived.
function Mail.Clicked(index)
  local _, _, sender, subject, _, _, days = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return nil end
  return {
    index = index,
    stamp = Mail.Stamp(),
    fingerprint = Fingerprint(index),
    days = tonumber(days),
    at = type(GetTime) == "function" and GetTime() or 0,
    item = FirstItem(index),
  }
end

-- clicked -> where the mail clicked is now (Mail.Rebase), or nil when that
-- is not known.
function Mail.ClickedAt(clicked)
  if type(clicked) ~= "table" then return nil end
  local at = Mail.Rebase(clicked.index, clicked.stamp)
  return type(at) == "number" and at or nil
end

-- index, clicked [, paid] -> whether the mail at `index` is still the one
-- clicked: it is where the mail clicked is known to be now, it reads as its
-- fingerprint (or as `paid`, its paid form, once a take of the plan's has
-- paid it), it holds the item it held first (FirstItem), and its time left
-- is where it was, or where it has run down to since. False once the take
-- that pays has gone for it (`spent`).
function Mail.StillClicked(index, clicked, paid)
  if type(clicked) ~= "table" or clicked.spent then return false end
  if Mail.ClickedAt(clicked) ~= index then return false end
  local now = Fingerprint(index)
  if now ~= clicked.fingerprint and (paid == nil or now ~= paid) then return false end
  if clicked.item ~= nil and FirstItem(index) ~= clicked.item then return false end
  if clicked.days == nil then return true end
  local _, _, _, _, _, _, days = GetInboxHeaderInfo(index)
  days = tonumber(days)
  if days == nil then return false end
  local drift = days - clicked.days
  if drift < 0 then drift = -drift end
  if drift <= CLICK_DAYS_SLACK then return true end
  local elapsed = ((type(GetTime) == "function" and GetTime() or 0) - (clicked.at or 0)) / 86400
  local down = days - clicked.days + elapsed
  if down < 0 then down = -down end
  return down <= CLICK_DAYS_SLACK
end

-------------------------------------------------------------
-- The stuck registry
--
-- A mail whose attachment the server refuses stays in the inbox looking exactly
-- like a mail nobody has got round to yet: read, still holding something, and
-- silent about why. The registry is what turns that into a statement -- this
-- mail, this reason -- so the screens can say it instead of leaving the player
-- to work it out from a chat line that scrolled away.
--
-- Keyed by FINGERPRINT, not by index. An index stops naming its mail the moment
-- a neighbour is emptied, so an index-keyed flag would migrate onto whichever
-- mail slid down into the slot -- exactly the bug LiveIndex exists to prevent,
-- reintroduced in a table.
--
-- WHAT GETS RECORDED. Only a hard per-item refusal, with evidence that it is
-- about the mail: the take was issued, the server acknowledged the command,
-- the grace period passed, the mail is verifiably unchanged, AND either the
-- game said why in words of its own, or the same take, tried once more after
-- a settle (RunPlan), was refused again with no words at all. A take that
-- simply did not land is not evidence: a command can go unanswered for
-- reasons that are the moment's, and one recorded on that alone was held out
-- of every sweep while a click took it at once. Such a mail is left as it
-- is, recorded nowhere. The transient stops are deliberately excluded and
-- each would be a lie in a different way:
--   timeout  the command may still be in flight; the take may yet land.
--   busy     nothing was sent at all -- another sequence owned the channel.
--   closed   nothing was sent at all -- the player walked away.
-- And one refusal is not about the mail at all: no room in the bags. That is
-- a state of the character -- every mail with an item in it would be refused
-- the same way, and all of them come out the moment a slot is free -- so it
-- is kept as one (see "Bags full" below) and never recorded here. Nor is a
-- refusal in the words of the server's own passing trouble (the mail
-- database's error): the next try takes the mail. Nor does a collect whose
-- every take landed record anything for what is left in the mail: no take
-- was refused. What is recorded is what stays true of THIS mail until it is
-- taken: "you can't carry any more of those", a unique the player already
-- holds, or the same take refused twice without a word while the bags had
-- room.
--
-- COUNTED BY MAIL. Every read below is per inbox index: two identical mails
-- that share a fingerprint are two stuck mails, and both are counted and
-- listed. (The registry keys them together, which is right for the only
-- question it answers -- the twin of a mail refused for a unique would be
-- refused too.)
--
-- LIFETIME. The session -- entries live until logout, not until the mailbox
-- closes (see .dev/SPEC-RunMemory.md: the close-time wipe was reversed, since
-- reopening to find every warning gone made the one mail that would not come
-- out look exactly like the ones that would). A refusal is a fact established
-- by a command WE issued; the rules below keep it honest between visits:
--   * recorded when a take is refused (WHAT GETS RECORDED), with the game's
--     own words where the error watch could attribute them to this mail and
--     `true` where the take was refused twice with none (two refusals with
--     different words collapse to `true` as well: quoting one would
--     misdescribe the other);
--   * cleared for a mail whose attachments are subsequently taken -- a take that
--     lands is proof the condition has gone, and it is the reason a player who
--     empties a bag and retries does not keep the marker;
--   * cleared, too, once what the character held may have changed enough:
--     a limit refusal (too many of an item, a unique already held) is a fact
--     about the character's holdings, so each recorded item refusal writes
--     beside the entry how many of that item the character holds -- in the
--     bags, and everywhere the game counts (`held`). Holding fewer of any of
--     them later than at the refusal, or than at any look since, forgets the
--     entry, and the sweeps take the mail again. No limit is ever needed --
--     some items allow 1, some 20, some 100, and Postbox cannot know which --
--     because a drop that was not enough costs one refused take, which
--     records the counts afresh, so the mail is not tried again until they
--     drop again. Looked at when the mailbox opens and at each bag update
--     while it is open (listened to only then, only while an entry has
--     counts); zero cost while none has. An entry with no counts -- a gold
--     refusal, an item whose id or counts could not be read, a record saved
--     before counts were kept -- is cleared only by a take. A limit shared
--     with other items (one limit category over several item ids) cannot be
--     seen this way: getting rid of the OTHER item lifts nothing, and a click
--     on the row is still the way to try again;
--   * ignored -- neither shown nor counted -- while no mail currently in the
--     inbox matches the fingerprint, or while the mail it matches is empty. That
--     is what stops ghosts of collected, deleted and returned mail inflating the
--     count, and it also covers a mail emptied from outside Postbox, where no
--     clear path of ours ever ran. Filtered rather than deleted, because the
--     inbox is truncated above ~50 mails and, between MAIL_SHOW and the first
--     MAIL_INBOX_UPDATE, reads empty while a request for it is out (or holds
--     the game's last list): an entry that matches nothing right now may
--     match again a moment later, and deleting it there would lose a live fact;
--   * NOT wiped at mailbox close. The filter above already silences any entry
--     the next visit cannot re-match, the marker is phrased as history in the
--     game's own words rather than a claim about the present, and one retry
--     re-establishes the truth. Run memory saves a capped snapshot at each
--     close (Core/CollectTab.lua), the counts with it, and seeds it back
--     after a relog.
-------------------------------------------------------------

-- fingerprint -> the game's error text, or `true` for "refused, no attributable
-- reason". Never false and never nil for a live entry, so `~= nil` is the test.
local stuck = {}
local stuckEntries = 0
-- Scratch for the prune pass, so it allocates nothing.
local stuckSeen = {}
-- sender -> subject -> how many entries carry that sender and subject: the
-- part of a fingerprint a header read hands over without building a string.
-- StuckAt asks it first, so a mail that shares neither with any stuck mail --
-- almost every mail, on every list walk and row bind -- costs two lookups
-- and no fingerprint. Kept in step by the three writers below.
local stuckMarks = {}

-- What the character held of each refused item, beside the entries that
-- have it (LIFETIME, "what the character held"). by: fingerprint -> a flat
-- list { itemID, in the bags, everywhere, itemID, ... }, one triple per item
-- refused, written per refusal and only updated in place after; n: how many
-- entries have one. An entry with no list is lifted only by a take. The
-- bags are listened to (frame) only while the mailbox is open and n > 0.
local held = { by = {}, n = 0, on = false, frame = nil }

-- The game's words for "no room in your bags", in the client's own language:
-- its global strings, compared as they are (the error watch hands over the
-- text the client displayed). Built on first use; a client missing one simply
-- has one fewer to match.
local bagWords = nil

local function IsBagsWords(text)
  if type(text) ~= "string" or text == "" then return false end
  if not bagWords then
    bagWords = {}
    if type(ERR_INV_FULL) == "string" and ERR_INV_FULL ~= "" then bagWords[ERR_INV_FULL] = true end
    if type(ERR_BAG_FULL) == "string" and ERR_BAG_FULL ~= "" then bagWords[ERR_BAG_FULL] = true end
  end
  return bagWords[text] == true
end

-- The game's words for trouble of the server's own -- its mail database
-- answering with an error -- which say nothing about the mail: the same take
-- goes through a moment later. Like the bags' words they are never recorded,
-- and a saved record carrying them is not revived (NoteStuck, SeedStuck).
-- Only words known to mean that are here; a refusal in any other words, or
-- in none, is still recorded as the mail's own.
local passingWords = nil

local function IsPassingWords(text)
  if type(text) ~= "string" or text == "" then return false end
  if not passingWords then
    passingWords = {}
    if type(ERR_MAIL_DATABASE_ERROR) == "string" and ERR_MAIL_DATABASE_ERROR ~= "" then
      passingWords[ERR_MAIL_DATABASE_ERROR] = true
    end
  end
  return passingWords[text] == true
end

-- fingerprint -> its sender and subject as Fingerprint wrote them.
local function MarkOf(fingerprint)
  return fingerprint:match("^([^\001]*)\001(.*)\001[^\001]*$")
end

local function Mark(fingerprint, delta)
  local sender, subject = MarkOf(fingerprint)
  if not sender then return end
  local bySender = stuckMarks[sender]
  if not bySender then
    if delta < 0 then return end
    bySender = {}
    stuckMarks[sender] = bySender
  end
  local n = (bySender[subject] or 0) + delta
  if n > 0 then
    bySender[subject] = n
  else
    bySender[subject] = nil
    if next(bySender) == nil then stuckMarks[sender] = nil end
  end
end

-- The one way in. `fingerprint` is the mail's, `reason` the game's words or
-- nil; words that are about the bags, or about the server's own passing
-- trouble, are never recorded (see above). -> whether it was recorded, and
-- whether the entry is new: the caller writes what the character holds of
-- the refused item beside it (held.Note).
local function NoteStuck(fingerprint, reason)
  if not fingerprint then return false end
  local text = (type(reason) == "string" and reason ~= "") and reason or nil
  if text and (IsBagsWords(text) or IsPassingWords(text)) then return false end
  -- Nor is a refusal of an auction mail whose subject never arrived
  -- (Mail.SubjectPending): every such mail from the house shares its
  -- fingerprint whatever it holds, so an entry would hold back mail that
  -- was never refused. It is tried again, as any mail is, next time.
  if Mail.SubjectPending(MarkOf(fingerprint)) then return false end

  local prior = stuck[fingerprint]
  if prior == nil then
    stuckEntries = stuckEntries + 1
    stuck[fingerprint] = text or true
    Mark(fingerprint, 1)
    return true, true
  end
  -- A refusal with no attributable text leaves what we already have alone.
  -- Words where there were none (`true`: refused twice without a word) say
  -- what the silence did not, and replace it; words that differ from those
  -- kept are kept beside them, once, as the game gave both -- as RunPlan's
  -- PlanNoteReason says them. So `true` means only the game's silence.
  if text and prior ~= text then
    if prior == true then
      stuck[fingerprint] = text
    elseif not prior:find(" / ", 1, true) then
      stuck[fingerprint] = prior .. " / " .. text
    end
  end
  return true, false
end

-- One count as the client gave it, or nil where there is none an addon may
-- read: not a number, or a secret value (restricted contexts, 12.0+).
function held.Read(v)
  if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
  return type(v) == "number" and v or nil
end

-- itemID -> how many of it the character holds: in the bags, and
-- everywhere the game counts (C_Item.GetItemCount with the bank, the
-- reagent bank and the warband bank). nil when either cannot be read.
function held.Counts(itemID)
  local count = type(C_Item) == "table" and C_Item.GetItemCount or nil
  if type(count) ~= "function" or type(itemID) ~= "number" or itemID <= 0 then return nil end
  local bags = held.Read(count(itemID))
  local all = held.Read(count(itemID, true, false, true, true))
  if not (bags and all) then return nil end
  return bags, all
end

-- The bags are listened to while the mailbox is open and an entry has
-- something to compare; the mailbox closing ends it, by either signal.
function held.Listen(on)
  if held.on == on then return end
  held.on = on
  local f = held.frame
  if on then
    if not f then
      f = CreateFrame("Frame")
      f:SetScript("OnEvent", held.OnEvent)
      held.frame = f
    end
    f:RegisterEvent("BAG_UPDATE_DELAYED")
    f:RegisterEvent("MAIL_CLOSED")
    f:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
  elseif f then
    f:UnregisterEvent("BAG_UPDATE_DELAYED")
    f:UnregisterEvent("MAIL_CLOSED")
    f:UnregisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
  end
end

function held.Arm()
  if held.n > 0 and MailboxOpen() then held.Listen(true) end
end

-- The entry's list goes: the entry is forgotten, or a refusal with nothing
-- to count joined it.
function held.Drop(fingerprint)
  if held.by[fingerprint] == nil then return end
  held.by[fingerprint] = nil
  held.n = held.n - 1
  if held.n == 0 then held.Listen(false) end
end

-- A refusal of `itemID` from the mail `fingerprint` has just been recorded:
-- what the character holds of it now goes beside the entry. `start`: this
-- refusal begins the entry's list (a new entry, or the first refusal of an
-- attempt on the whole mail, which is the whole truth about it); otherwise
-- the item joins the list, or updates its own counts there. A refusal with
-- nothing to count -- the gold, an item whose id or counts cannot be read --
-- leaves the entry with no list, and an entry with none gains one only
-- from a new start.
function held.Note(fingerprint, itemID, start)
  local list = held.by[fingerprint]
  local bags, all = held.Counts(itemID)
  if not bags then return held.Drop(fingerprint) end
  if list and start then
    for i = #list, 1, -1 do list[i] = nil end
  elseif not list then
    if not start then return end
    list = {}
    held.by[fingerprint] = list
    held.n = held.n + 1
  end
  local at = #list + 1
  for i = 1, #list, 3 do
    if list[i] == itemID then at = i break end
  end
  list[at], list[at + 1], list[at + 2] = itemID, bags, all
  held.Arm()
end

-- A paid C.O.D. mail's entry, carried to its paid fingerprint (RunPlan): the
-- list goes with it, as a copy, since the unpaid fingerprint can still name
-- an identical mail.
function held.Copy(from, to)
  local src = held.by[from]
  if not src or held.by[to] then return end
  local list = {}
  for i = 1, #src do list[i] = src[i] end
  held.by[to] = list
  held.n = held.n + 1
end

-- A saved list, checked and copied as it is revived (Mail.SeedStuck). The
-- everywhere counts are taken again at the first look rather than trusted
-- (-1, "not known yet"): what the client reports of the banks just after a
-- login is not certain to be complete, and a count that only seems to have
-- dropped would lift the entry for nothing. The bags are always known.
function held.Seed(fingerprint, saved)
  if type(saved) ~= "table" or held.by[fingerprint] then return end
  local n = #saved
  if n == 0 or n % 3 ~= 0 or n > MAX_ATTACHMENTS * 3 then return end
  for i = 1, n, 3 do
    if type(saved[i]) ~= "number" or saved[i] <= 0 or type(saved[i + 1]) ~= "number" then return end
  end
  local list = {}
  for i = 1, n, 3 do
    list[i], list[i + 1], list[i + 2] = saved[i], saved[i + 1], -1
  end
  held.by[fingerprint] = list
  held.n = held.n + 1
end

-- One mail forgets its refusal -- a take of it landed, its mail has gone, or
-- what the character held of what was refused has dropped (held.Check); the
-- whole-registry wipe that once lived alongside it went with the close-time
-- lifetime (see LIFETIME above).
local function ForgetStuck(fingerprint)
  if not fingerprint or stuck[fingerprint] == nil then return end
  stuck[fingerprint] = nil
  stuckEntries = stuckEntries - 1
  Mark(fingerprint, -1)
  held.Drop(fingerprint)
end

-- -> true when an entry was let go: the character holds fewer of one of the
-- items refused from its mail, in the bags or everywhere, than at the
-- refusal or at any look since (the most it has held since is kept, as the
-- bags-full state keeps the fewest free slots). Never asks for a limit: the
-- mail is tried again, and a refusal records the counts afresh, so a drop
-- that was not enough costs one refused take and no more. Allocates nothing.
function held.Check()
  if held.n == 0 then return false end
  local lifted = false
  for fingerprint, list in pairs(held.by) do
    for i = 1, #list, 3 do
      local bags, all = held.Counts(list[i])
      if bags then
        local wasAll = list[i + 2]
        if bags < list[i + 1] or (wasAll >= 0 and all < wasAll) then
          ForgetStuck(fingerprint)
          lifted = true
          break
        end
        if bags > list[i + 1] then list[i + 1] = bags end
        if all > wasAll then list[i + 2] = all end
      end
    end
  end
  return lifted
end

function held.OnEvent(_, event, kind)
  if event == "MAIL_CLOSED" then return held.Listen(false) end
  if event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
    local enum = type(Enum) == "table" and Enum.PlayerInteractionType or nil
    if enum and kind == enum.MailInfo then held.Listen(false) end
    return
  end
  if not MailboxOpen() then return held.Listen(false) end
  if held.Check() then
    -- The rows, the buttons, the status line and the Mail tab's dot follow.
    local UI = ns.MailboxUI
    if UI and type(UI.OnStuckLifted) == "function" then pcall(UI.OnStuckLifted) end
  end
end

-- The mailbox opened (Core/MailboxUI.lua: after run memory's seed, before the
-- first list build, so nothing lifted is ever drawn). The character may have
-- got rid of what was refused while away: each entry with a list is weighed
-- once here, and the bags are listened to for the rest of the visit while
-- any is left. Quiet -- the open paints everything after it. One comparison
-- while no entry has a list.
function Mail.StuckVisit()
  if held.n == 0 then return end
  held.Check()
  held.Arm()
end

-- index -> entry, fingerprint. The single reading of "is the mail at this index
-- stuck", so the marker on a row, the line in the detail view and the number in
-- the summary can never disagree.
--
-- Four tests, and each rules out a different way of being wrong:
--   the registry is empty         nothing has been refused this visit. First,
--                                 because it is the answer almost every time and
--                                 it costs no API call at all -- which is what
--                                 makes this free to call from the row binder,
--                                 once per visible row per refresh.
--   sender and subject are marked no stuck mail looks like this one, which
--                                 one header read and two lookups settle
--                                 without building its fingerprint.
--   the fingerprint matches       the flag belongs to the mail AT this index and
--                                 not to whoever slid down into the slot.
--   the mail still holds something  a flag only means anything while what was
--                                 refused is still in there. The native mailbox
--                                 or another addon can empty a mail without our
--                                 clear paths running, and "Not collected" on an
--                                 empty mail is simply false.
local function StuckAt(index)
  if stuckEntries == 0 then return nil end
  local _, _, sender, subject = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return nil end
  local bySender = stuckMarks[tostring(sender)]
  if not (bySender and bySender[tostring(subject)]) then return nil end
  local fingerprint = Fingerprint(index)
  if not fingerprint then return nil end
  local entry = stuck[fingerprint]
  if entry == nil then return nil end
  if not Mail.HasContent(index) then return nil end
  return entry, fingerprint
end

-- index -> the game's refusal text for this mail, `true` when it was refused
-- with nothing quotable, or nil when it is not stuck. One value, always, and
-- only ever about the mail itself: a refusal for want of bag room is never
-- recorded, so it never answers here.
function Mail.StuckReason(index)
  return (StuckAt(index))
end

-- How many stuck mails are actually in the inbox right now: one per inbox
-- index, so two identical mails refused alike are two (COUNTED BY MAIL).
function Mail.StuckCount()
  if stuckEntries == 0 then return 0 end

  local numItems = tonumber((GetInboxNumItems())) or 0
  local n = 0
  for index = 1, numItems do
    if StuckAt(index) ~= nil then n = n + 1 end
  end
  return n
end

-- How many fingerprints the registry holds, matched or not: for /postbox
-- debug, where a large number is the cost every inbox update pays (PruneStuck
-- and StuckCount walk the inbox whenever this is above zero).
function Mail.StuckEntries()
  return stuckEntries
end

-- The stuck mails as the status tooltip tells them: one row per stuck mail in
-- the inbox, twins included -- sender, subject, and the game's words where it
-- left any. nil rather than an empty table when there is nothing to say, so
-- callers can gate on the return alone. Built only when the tooltip opens.
function Mail.StuckDetails()
  if stuckEntries == 0 then return nil end

  local numItems = tonumber((GetInboxNumItems())) or 0
  local out
  for index = 1, numItems do
    local entry = StuckAt(index)
    if entry ~= nil then
      local _, _, sender, subject = GetInboxHeaderInfo(index)
      out = out or {}
      out[#out + 1] = {
        sender  = tostring(sender or ""),
        subject = tostring(subject or ""),
        reason  = type(entry) == "string" and entry or nil,
      }
    end
  end
  return out
end

-- Forgets the fingerprints no mail in the inbox carries any more -- but only
-- when the whole inbox is in view: every mail the server holds is listed and
-- every header has arrived. A truncated or half-loaded inbox cannot tell
-- "gone" from "not shown yet" (LIFETIME, above), which is why every read
-- filters rather than deletes; this is the one place "gone" is a safe
-- verdict. Without it an entry outlived its mail for good -- saved at each
-- close, revived the next session -- and the next mail with the same sender,
-- subject and C.O.D. (another "Auction won:" for the same item) wore a
-- refusal it never had. `seen` is the caller's word that a real inbox update
-- has landed this visit.
function Mail.PruneStuck(seen)
  if stuckEntries == 0 or not seen or not MailboxOpen() or Mail.IsBusy() then return end
  local numItems, totalItems = Mail.InboxNumItems()
  numItems = tonumber(numItems) or 0
  totalItems = tonumber(totalItems) or numItems
  if totalItems ~= numItems then return end
  for key in pairs(stuckSeen) do stuckSeen[key] = nil end
  for index = 1, numItems do
    local _, _, sender, subject, money, _, _, itemCount = GetInboxHeaderInfo(index)
    if sender == nil and subject == nil then return end
    -- Whatever the header still counts keeps the entry: an emptied mail's
    -- header reads zero, one whose item links have not loaded yet does not.
    if (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0
      or Mail.AttachmentsLeft(index) > 0 then
      stuckSeen[Fingerprint(index)] = true
    end
  end
  for fingerprint in pairs(stuck) do
    if not stuckSeen[fingerprint] then ForgetStuck(fingerprint) end
  end
end

-- The registry flattened for run memory's saved layer (fingerprint -> reason,
-- `true` where nothing was quotable), capped so a pathological session cannot
-- bloat SavedVariables. nil when there is nothing worth saving. The second
-- value is what the character held, for the saved entries that have it
-- (fingerprint -> { itemID, bags, everywhere, ... }, copies), or nil.
local STUCK_SNAPSHOT_CAP = 25

function Mail.StuckSnapshot()
  if stuckEntries == 0 then return nil end
  local out, n, lists = {}, 0, nil
  for fingerprint, entry in pairs(stuck) do
    n = n + 1
    if n > STUCK_SNAPSHOT_CAP then break end
    out[fingerprint] = entry
    local list = held.by[fingerprint]
    if list then
      local copy = {}
      for i = 1, #list do copy[i] = list[i] end
      lists = lists or {}
      lists[fingerprint] = copy
    end
  end
  if next(out) == nil then return nil end
  return out, lists
end

-- The inverse, at the next session's first mailbox visit: revive a saved
-- snapshot into the live registry so the row triangles and the Stuck count
-- come back after a relog, not just the summary sentence. Additive, and it
-- loses to live entries -- a fingerprint this session has already judged
-- keeps this session's verdict. Safe to revive optimistically: every read
-- re-validates against the live inbox (StuckAt), so an entry whose mail was
-- collected, returned or expired since simply never shows.
--
-- An entry in the game's words for full bags is dropped, not revived: records
-- saved before bags full became a state of its own carry them, and full bags
-- were never a fact about the mail (see WHAT GETS RECORDED). So is one in the
-- words of the server's own passing trouble, which records saved before
-- those were set apart can carry.
--
-- `lists`, the snapshot's second value, revives what the character held
-- beside the entries saved with it (held.Seed). A record saved before it
-- existed has none, and its entries in the game's words come back as they
-- were: lifted by a take, never by what the character holds. An entry with
-- no words (`true`) comes back only with its counts: one saved without them
-- was recorded under the old rule, on a single take that did not land, and
-- may never have been refused at all. Left out, the worst it costs is one
-- refused take, which records it again by the rule that holds now.
function Mail.SeedStuck(entries, lists)
  if type(entries) ~= "table" then return end
  if type(lists) ~= "table" then lists = nil end
  for fingerprint, entry in pairs(entries) do
    if type(fingerprint) == "string" and stuck[fingerprint] == nil
      and not Mail.SubjectPending(MarkOf(fingerprint))
      and ((entry == true and lists ~= nil and type(lists[fingerprint]) == "table")
        or (type(entry) == "string" and not IsBagsWords(entry)
          and not IsPassingWords(entry))) then
      stuckEntries = stuckEntries + 1
      stuck[fingerprint] = entry
      Mark(fingerprint, 1)
      if lists then held.Seed(fingerprint, lists[fingerprint]) end
    end
  end
end

-------------------------------------------------------------
-- Bags full
--
-- A take the server refuses for want of room (the game's words are
-- ERR_INV_FULL or ERR_BAG_FULL, or it said nothing we could attribute while
-- no general bag slot was free) is a fact about the character, not the mail:
-- every mail with an item in it would be refused the same way, and every one
-- of them comes out once there is room. So it is a state, set by the refusal
-- (RunPlan), and it does three things while it holds:
--   * the run that met it stops there, as a bags stop;
--   * bulk collection leaves every mail holding items where it is
--     (Mail.HeldBack), so the buttons count, and take, only what needs no
--     room -- gold -- instead of walking into the same refusal mail by mail;
--   * the status line says so, with how many mails are waiting for room
--     (Mail.BagsWaiting).
-- Nothing is marked on a mail and nothing is saved.
--
-- It lasts while the mailbox is open and the bags have no more room than they
-- had when it was set. BAG_UPDATE_DELAYED is listened to only while it holds,
-- and each one compares the free slots (Mail.FreeBagSlots, general, reagent
-- and special together: room in any may be what the refused item needed) with the
-- fewest seen since: more than that, and it clears -- the shell is told, and
-- the buttons count those mails again. It never collects by itself; the
-- player clicks. The mailbox closing ends it quietly, and the listener goes
-- with it.
-------------------------------------------------------------

local bags = { on = false, low = nil, frame = nil }

-- Every free slot the player has, or nil when the bags cannot be counted.
local function RoomNow()
  local free, reagent, other = Mail.FreeBagSlots()
  if free == nil then return nil end
  return free + (reagent or 0) + (other or 0)
end

-- The shell repaints its status line and recounts the buttons.
local function BagsChanged()
  local UI = ns.MailboxUI
  if UI and type(UI.OnBagsFullChanged) == "function" then pcall(UI.OnBagsFullChanged) end
end

local function ClearBagsFull(quiet)
  if not bags.on then return end
  bags.on, bags.low = false, nil
  local f = bags.frame
  if f then
    f:UnregisterEvent("BAG_UPDATE_DELAYED")
    f:UnregisterEvent("MAIL_CLOSED")
    f:UnregisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
  end
  if not quiet then BagsChanged() end
end

local function OnBagsEvent(_, event, kind)
  if not bags.on then return end
  -- The mailbox closed, by either signal: the state ends with the visit. The
  -- interaction manager's hide is every window's; only the mailbox's counts.
  if event == "MAIL_CLOSED" then return ClearBagsFull(true) end
  if event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
    local enum = type(Enum) == "table" and Enum.PlayerInteractionType or nil
    if enum and kind == enum.MailInfo then ClearBagsFull(true) end
    return
  end
  if not MailboxOpen() then return ClearBagsFull(true) end
  local free = RoomNow()
  -- Uncountable bags cannot say there is still no room; the next try will.
  if free == nil or bags.low == nil or free > bags.low then return ClearBagsFull() end
  if free < bags.low then bags.low = free end
end

-- A take was refused for want of room. Idempotent: a second refusal only
-- lowers the mark room has to rise above.
local function SetBagsFull()
  local free = RoomNow()
  if bags.on then
    if free and bags.low and free < bags.low then bags.low = free end
    return
  end
  bags.on, bags.low = true, free
  if not bags.frame then
    bags.frame = CreateFrame("Frame")
    bags.frame:SetScript("OnEvent", OnBagsEvent)
  end
  bags.frame:RegisterEvent("BAG_UPDATE_DELAYED")
  bags.frame:RegisterEvent("MAIL_CLOSED")
  bags.frame:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
  BagsChanged()
end

-- Whether the bags-full state holds. A mailbox that has closed without either
-- close signal reaching us ends it here, quietly.
function Mail.BagsFull()
  if not bags.on then return false end
  if not MailboxOpen() then
    ClearBagsFull(true)
    return false
  end
  return true
end

-- The same state without a refusal: a run that keeps no slot free stopped
-- by its own plan with no general slot left (CollectTab, FinishRun), before
-- the game was asked for a stack it had no room for. Held and lifted as one
-- a refusal set.
function Mail.BagsFilled()
  SetBagsFull()
end

-- index [, itemCount] -> why bulk collection leaves this mail where it is for
-- now, or nil: "bags" for a mail holding items while the bags are full,
-- "stuck" for a mail the server refused (Mail.StuckReason). `itemCount`, the
-- header's, where the caller has already read it. Free while neither state
-- holds -- two comparisons -- so the list walk asks it of every mail.
function Mail.HeldBack(index, itemCount)
  if bags.on then
    if itemCount == nil then itemCount = Mail.AttachmentCount(index) end
    if itemCount > 0 then return "bags" end
  end
  if stuckEntries > 0 and StuckAt(index) ~= nil then return "stuck" end
  return nil
end

-- How many mails are waiting for bag room: holding items, and otherwise
-- what a sweep would take (no C.O.D., not stuck, not on its way out). 0 while
-- the bags are not full. Asked by the status line, never by the list walk.
function Mail.BagsWaiting()
  if not bags.on then return 0 end
  local numItems = tonumber((GetInboxNumItems())) or 0
  local n = 0
  for index = 1, numItems do
    local _, _, sender, subject, _, cod, _, itemCount = GetInboxHeaderInfo(index)
    if (sender ~= nil or subject ~= nil) and (tonumber(itemCount) or 0) > 0
      and (tonumber(cod) or 0) <= 0 and StuckAt(index) == nil and not Mail.Leaving(index) then
      n = n + 1
    end
  end
  return n
end

-------------------------------------------------------------
-- Mail on its way out
--
-- A mail with no text of its own -- every auction house mail, most of the
-- game's own mail, a parcel sent without a note -- does not outlive what is
-- in it: once its last item or coin is taken, the client deletes it. That
-- delete is a round trip of its own, so the inbox update that removes the
-- mail comes a moment after the one that shows it emptied, and in between it
-- reads read and empty -- exactly what finished mail looks like. The collect
-- screen listed it under the divider and counted it, and the next update
-- took it away again: "Read, nothing left (1)" flashing up at the foot of
-- the list for a mail that was never going to stay.
--
-- WHICH MAILS GO. The header's textCreated. A mail sent with no text arrives
-- already marked as copied -- there is nothing in it to copy -- just as one
-- is marked once its text has been taken as a letter, and it is the flag the
-- client's own mail frame deletes an emptied mail on as it closes. A letter
-- that still has its words does not carry it, and stays. An auction mail has
-- no text to keep whatever the flag says, so its category is a second
-- witness.
--
-- WHICH MAILS ARE HELD. Only a mail Postbox is emptying. Each take marks its
-- mail as it is issued -- before, because the update showing the mail
-- emptied can reach the list before the take's own handshake is read -- and
-- again once it has landed. Marked by sender and subject, the part of a mail
-- a take cannot change (a paid C.O.D. reads 0 afterwards); two identical
-- auction mails share a mark, and both are on their way out once empty.
--
-- FOR HOW LONG. Until it goes, which needs nothing from here: the mail stops
-- matching. A mark lapses LEAVING_HOLD seconds after its last take, so a mail
-- that stays after all -- a letter whose text was taken as an item outside
-- Postbox -- is listed and counted again then, and the collect screen looks
-- again when it lapses (Core/CollectTab.lua, RV.Leaving). Session state only.
-------------------------------------------------------------

local LEAVING_HOLD = 5

-- sender -> subject -> when that mark's hold lapses (GetTime). Two levels
-- rather than one joined key, so the list walk's lookup builds no string.
-- `last` is the latest lapse of all, so a registry whose holds have all
-- lapsed empties itself on the next ask.
local leaving = { marks = {}, count = 0, last = 0 }

-- index -> the mail's mark, as sender and subject; nil for a header that has
-- not arrived.
local function LeavingMark(index)
  local _, _, sender, subject = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return nil end
  return sender or "", subject or ""
end

-- When Postbox last sent a delete, or emptied a mail the client then
-- deletes (HoldLeaving), by GetTime: Mail Memory leaves a visit's record out
-- of the letters it keeps in Done when the box closed so soon after that the
-- record may still hold the letter (MailMemory, R.KeptSave). One write.
function Mail.NoteDelete()
  if type(GetTime) == "function" then Mail.deleteAt = GetTime() end
end

-- Starts, or restarts, a mark's hold.
local function HoldLeaving(sender, subject)
  if sender == nil or type(GetTime) ~= "function" then return end
  Mail.NoteDelete()
  local at = GetTime() + LEAVING_HOLD
  local bySender = leaving.marks[sender]
  if not bySender then
    bySender = {}
    leaving.marks[sender] = bySender
  end
  if bySender[subject] == nil then leaving.count = leaving.count + 1 end
  bySender[subject] = at
  if at > leaving.last then leaving.last = at end
end

-- index -> when the hold on the mail at this index lapses, or nil. Non-nil:
-- Postbox has just emptied this mail and the client is deleting it, so the
-- collect screen leaves it out of the list and every count. Free while
-- nothing is held -- the answer almost every time -- so the list walk asks
-- it of every mail.
function Mail.Leaving(index)
  if leaving.count == 0 then return nil end
  local now = GetTime()
  if now >= leaving.last then
    for sender in pairs(leaving.marks) do leaving.marks[sender] = nil end
    leaving.count = 0
    return nil
  end
  local _, _, sender, subject, money, _, _, itemCount, _, _, textCreated = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return nil end
  local bySender = leaving.marks[sender or ""]
  local at = bySender and bySender[subject or ""]
  if not at or now >= at then return nil end
  if (tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0 then return nil end
  if not textCreated and Mail.ClassifyMail(index) == "other" then return nil end
  if Mail.AttachmentsLeft(index) > 0 then return nil end
  return at
end

-- index -> whether the mail has words of its own: a letter somebody wrote,
-- whose text goes with it when it is deleted. The rule above, read the other
-- way round: textCreated (sent with no text, or its text already taken as a
-- letter) or an auction mail's category says there is nothing of its own to
-- keep. False for a header that has not arrived.
function Mail.HasOwnText(index)
  local _, _, sender, subject, _, _, _, _, _, _, textCreated = GetInboxHeaderInfo(index)
  if sender == nil and subject == nil then return false end
  if textCreated then return false end
  return Mail.ClassifyMail(index) == "other"
end

-------------------------------------------------------------
-- Command layer :: per-mail take runner
--
-- Two very different things go wrong during a take and they need opposite
-- responses:
--
--   Handshake timeout -- IsCommandPending never cleared. The command may still
--     be in flight and the next one would be silently discarded, so the run has
--     to stop. This is the mail-loss guard.
--
--   Refusal -- the handshake completed normally but the mail is unchanged, so
--     the server rejected this particular take: an item the player already
--     holds, a unique item, one they cannot carry more of. Nothing is at risk.
--     Skip that slot and carry on, because one un-takeable item must not block
--     everything else. Unless the refusal was for want of room ("Bags full"):
--     then every further take would be refused too, and the plan ends there.
--
-- What a refusal says depends on its words. The game's own, other than the
-- server's passing trouble, say why, and are taken at once: recorded against
-- the mail (the stuck registry), or the bags-full state. A take that did not
-- land with no words -- or words that could not be told apart from another
-- message, or the passing trouble's -- says nothing about the mail: a command
-- can go unanswered for reasons that are the moment's, and a mail recorded
-- on that alone was held out of every sweep for a take a click then made at
-- once. So that take is tried once more, after RETRY_SETTLE and an idle
-- channel, and only if the mail is still the one the plan was given, still
-- holds the item and owes no C.O.D. (a try never pays). Landing late, or on
-- the second try, it is taken; refused again with words, they decide; refused
-- twice with no words at all, that is the evidence, and it is recorded (or,
-- with no general slot free, it is the bags); anything else leaves the mail
-- as it is -- counted in `missed`, recorded nowhere, taken by the next sweep.
--
-- `plan` entries are { kind = "money" } or { kind = "item", slot = n [, id =
-- itemID, count = stack] }. The plan is a snapshot and each entry fires at
-- most twice -- once, and the one more try above -- so the runner cannot loop.
-- An entry naming its item and stack is taken from whichever slot holds that
-- stack as the take goes out (PlanSlot); one naming only a slot -- a tile the
-- player picked -- from that slot.
--
-- A refusal in the game's words of one stack of an item is a limit of the
-- character's: what it holds only grows while a plan runs, so the plan's
-- other stacks of that item as large or larger would be refused alike, and
-- are not tried. A smaller one may fit, and is. That is one refusal of the
-- item, however many stacks it leaves in the mail, and the entry recorded
-- for it carries what the character holds of it (held.Note), so holding
-- fewer later lifts it as for any limit. With the largest stacks first
-- (PlanOrder), a mail takes the most that fits for the fewest refusals.
--
-- Calls done(timedOut, refusedCount, reason, fingerprint, bags, kept, missed,
-- moved, closed, paid) exactly once, where `fingerprint` is the mail's as the
-- plan last knew it: the one it was given, or its paid form once a take has
-- paid the mail's C.O.D. (PaidFingerprint), `bags` is true when a take was
-- refused for want of room and the plan stopped there, `missed` counts the
-- takes that did not land and were not recorded, `moved` is true when the
-- plan stopped because, with a take of it still to come, the index named
-- another mail, `paid` is the C.O.D. a take of the plan's paid, in copper,
-- or nil: known only from the plan's own evidence (a take seen to land on the
-- mail while it owed, or, where the inbox moved under the take, the
-- character's money down by exactly the amount), and `money` is the gold its
-- takes were seen to take, in copper. `refusedCount` counts only the
-- refusals that were (bags included); `reason` is their words, or the missed
-- takes' where there were no others.
-------------------------------------------------------------

-- How long a take that did not land, unexplained, waits before its one more
-- try: room for an inbox update that is merely late, words that are, and
-- whatever the server was busy with.
local RETRY_SETTLE = 1

-- The history (Core/MailMemory.lua, 2c): what is known of a mail before its
-- first take, and each CONFIRMED take after it. One record is one History
-- entry, so a caller making several separate takes from one mail -- the
-- reading view's tiles and its Take all -- hands the same record to each.
-- Under pcall: a record that fails to write must never stop a collection.
-- A record handed on is asked its auction invoice again: the game gives it
-- only once the body is fetched, and the plan's takes come after the fetch
-- (RunPlan), so a won auction opened unread has its price by its first take.
local function HistoryRecord(index, given)
  local History = ns.MailMemory
  if given then
    -- A sender the game named since the record began (MM.HistoryNamed).
    if History and type(History.HistoryNamed) == "function" then pcall(History.HistoryNamed, given, index) end
    if History and type(History.HistoryInvoice) == "function" then pcall(History.HistoryInvoice, given, index) end
    return given
  end
  if not (History and type(History.HistoryBegin) == "function") then return nil end
  local ok, record = pcall(History.HistoryBegin, index)
  return ok and record or nil
end

local function HistoryNote(record, what, value, count)
  local History = ns.MailMemory
  if record and History and type(History.HistoryTook) == "function" then
    pcall(History.HistoryTook, record, what, value, count)
  end
end

Mail.HistoryRecord = HistoryRecord
Mail.HistoryNote = HistoryNote

-- The order of a whole mail's takes: the gold first, then the largest stack
-- first, so each item's largest stack is tried before its smaller ones --
-- against a limit, the most that fits is taken before any refusal (stacks
-- of 100 and 14 against a limit of 100: the 100, not the 14). Equal stacks
-- go highest slot first, as every take once did.
local function PlanOrder(a, b)
  if a.kind ~= b.kind then return a.kind == "money" end
  if a.count ~= b.count then return a.count > b.count end
  return a.slot > b.slot
end

-- index, op -> the slot that holds the plan entry's stack now, or nil once
-- none does. Its own slot while that still holds the same item and stack;
-- else any slot that does: attachments can compact into the gaps a take
-- leaves, or a late update move them, and a take aimed by slot number alone
-- would then go to another stack. An entry naming no item -- a tile the
-- player picked -- is its slot.
local function PlanSlot(index, op)
  local slot = op.slot
  if op.id == nil then return GetInboxItemLink(index, slot) and slot or nil end
  local _, id, _, count = GetInboxItem(index, slot)
  if id == op.id and (tonumber(count) or 1) == op.count and GetInboxItemLink(index, slot) then return slot end
  for other = 1, MAX_ATTACHMENTS do
    if other ~= slot then
      _, id, _, count = GetInboxItem(index, other)
      if id == op.id and (tonumber(count) or 1) == op.count and GetInboxItemLink(index, other) then
        return other
      end
    end
  end
  return nil
end

-- `keepFree`, where a collect run passes it: the general bag slots the run
-- leaves free ("Keep bag slots free", Mail.KeepFreeReached). An item take
-- that would go below it is not issued; the plan ends there with `kept`
-- (done's sixth value) and nothing recorded against the mail -- or, while a
-- special bag or the reagent bag has room, takes what fits there, passes
-- over the rest and ends with `kept` after its last (Mail.KeepFreeGoesOn).
-- Money takes need no room and still go.
--
-- `attempt`, where the caller is taking the whole mail (Mail.CollectMail): a
-- table of its own, { noted = false }, so the first refusal recorded in it
-- starts the entry's list of what the character held afresh (held.Note) --
-- an attempt on everything in the mail is the whole truth about it. A take
-- of one slot passes none, and its refusal joins the list there is. The
-- attempt also keeps the item limits its refusals have shown (`limits`,
-- itemID -> the smallest stack refused in the game's words), made at the
-- first.
--
-- Each take goes to the mail where it is now, and is judged there ("the
-- inbox, followed"): a mail that cannot be found ends the plan, "moved"
-- (done's eighth value), with nothing more sent.
--
-- `clicked`, where the mail owes a C.O.D. the player has confirmed
-- (Mail.Clicked, "The C.O.D. the player confirmed"): the take that pays goes
-- only while the mail is where the one clicked is known to be and reads as
-- it did. A take of such a mail is judged only where the mail is known --
-- by its reading as its paid form or holding less -- and never by its having
-- gone: a C.O.D. mail that cannot be read stops the plan, and only the
-- character's money can then say the take paid.
-- The plan under way: one at a time, since one sequence at a time owns the
-- channel, so its state is this one table, kept, and its steps are the
-- functions below it rather than closures made per take. `pending` names the
-- one continuation it is waiting on (the handshake, the grace, the one more
-- try), so a timer that finds another plan's state does nothing. The plan's
-- entries come from `pool`, kept too, and `limits` is emptied per plan.
local plan = {
  index = nil, fingerprint = nil, list = nil, done = nil, record = nil, keepFree = nil, clicked = nil,
  -- An attempt on the whole mail (Mail.CollectMail; RunPlan's `attempt`):
  -- whether a refusal has been recorded in it, and the limits its refusals
  -- have shown.
  whole = false, noted = false, limits = {},
  cursor = 0, refused = 0, missed = 0, reason = nil, reasonMixed = false, missedText = nil,
  again = nil, firstWords = nil, paidFingerprint = nil, tookItem = false, codPlan = false,
  -- `paying`: the take under way is the one that pays the mail's C.O.D.
  owed = 0, moneyBefore = nil, paidAmount = nil, tookMoney = 0, paying = false,
  markSender = nil, markSubject = nil,
  -- The take under way.
  op = nil, slot = nil, before = 0, takes = nil, takeCount = nil, takeItem = nil,
  purse = nil, inBags = nil, watched = nil, goneAtIssue = 0, retried = false, text = nil,
  pending = nil,
  -- An item passed over at the slots kept free, while special room was left.
  kept = false,
  -- The caller's word for each take that lands (opts.onTake), or nil.
  onTake = nil,
  pool = {}, entries = {},
}

-- `closed`: the mailbox closed with a take of the plan's in flight or
-- waiting for its one more try, and what that take did is not known.
-- Everything is read before `done` runs: it may begin the next plan.
local function PlanOver(timedOut, full, kept, moved, closed)
  local p = plan
  local done = p.done
  p.done, p.pending = nil, nil
  stranger.armed = nil
  local refused = p.refused
  done(timedOut, refused, p.reason or (refused == 0 and p.missedText) or nil, p.fingerprint, full, kept, p.missed,
    moved, closed, p.paidAmount, p.tookMoney)
end

-- A refusal held against the mail, with what the character holds of the
-- item beside it. The first in an attempt on the whole mail starts its
-- list afresh. -> whether it was recorded.
local function PlanRecord(text, itemID)
  local p = plan
  local recorded, new = NoteStuck(p.fingerprint, text)
  if not recorded then return false end
  local fresh = p.whole and not p.noted
  if p.whole then p.noted = true end
  held.Note(p.fingerprint, itemID, new or fresh)
  return true
end

-- Each take is recorded once it is CONFIRMED, from the places below that
-- establish it. The mail's mark for "Mail on its way out" is read before
-- each take while the index still names it: by the time a take is
-- confirmed, an emptied mail may already be gone and the index somebody
-- else's.
local function PlanTook(op, value, count)
  local p = plan
  if op.kind == "item" then
    -- The first item take of a C.O.D. mail that lands is the one that paid.
    if not p.tookItem and p.codPlan and p.owed > 0 then p.paidAmount = p.owed end
    p.tookItem = true
  else
    p.tookMoney = p.tookMoney + (tonumber(value) or 0)
  end
  HoldLeaving(p.markSender, p.markSubject)
  HistoryNote(p.record, op.kind, value, count)
end

-- The take that was to pay went out and the mail cannot be found to say
-- what it did: the character's money can. Down by exactly what the mail
-- owed, and it landed (the C.O.D. is charged as the item is handed over);
-- anything else, and nothing is claimed.
local function PlanPurseSaysPaid()
  local p = plan
  return p.owed > 0 and p.moneyBefore ~= nil and type(GetMoney) == "function"
    and GetMoney() == p.moneyBefore - p.owed
end

local function PlanMoneySaysPaid()
  local p = plan
  local op = p.op
  if op.kind ~= "item" or p.tookItem or not p.codPlan or not PlanPurseSaysPaid() then return end
  PlanTook(op, p.takes, p.takeCount)
end

-- Any other take whose mail cannot be found to say what it did: the
-- character can. A sum of gold is in the purse to the copper (`purse`, read
-- as the take went), and an item in the bags as many more as the stack held
-- (`inBags`); bags that have not caught up say nothing, and nothing is
-- claimed. -> whether it landed.
local function PlanCharacterSays()
  local p = plan
  if p.op.kind == "money" then
    return p.purse ~= nil and type(GetMoney) == "function" and GetMoney() == p.purse + (tonumber(p.takes) or 0)
  end
  if p.inBags == nil or p.takeItem == nil or type(C_Item) ~= "table" or type(C_Item.GetItemCount) ~= "function" then
    return false
  end
  local now = held.Read(C_Item.GetItemCount(p.takeItem))
  return now ~= nil and now >= p.inBags + (tonumber(p.takeCount) or 1)
end

local function PlanNoteReason(text)
  local p = plan
  if not text or text == "" or p.reasonMixed then return end
  if p.reason == nil then
    p.reason = text
  elseif p.reason ~= text then
    -- Two attachments refused for different reasons; quoting one would
    -- misdescribe the other, so both are said, as the game gave them.
    p.reason, p.reasonMixed = p.reason .. " / " .. text, true
  end
end

-- The mail as it reads once a take of ours has paid its C.O.D. (`now`, its
-- paid fingerprint) becomes the plan's. A refusal recorded against it as it
-- read before the payment is still this mail's -- an item refused ahead of
-- the take that paid -- and goes with it, with what the character held.
local function PlanAdopt(now)
  local p = plan
  local entry = stuck[p.fingerprint]
  if entry ~= nil then
    local recorded, new = NoteStuck(now, entry ~= true and entry or nil)
    if recorded and new then held.Copy(p.fingerprint, now) end
  end
  p.fingerprint, p.paidFingerprint = now, nil
end

-- What the take under way is measured by: the gold left, or the items.
local function PlanMeasure()
  local p = plan
  if p.op.kind == "money" then return Mail.MoneyLeft(p.index) end
  return Mail.AttachmentsLeft(p.index)
end

-- What the take did, read where the mail is now: "took", "same" (it reads
-- as it did), or "lost" (it cannot be found to say; for a C.O.D., also when
-- it went, which is never taken for a landing). A mail lined up as gone
-- while a twin of it, reading as it did before the take, stands where it
-- would be had the take been refused, is gone only when the purse or the
-- bags say the take landed (TrackStayed).
local function PlanLook()
  local p = plan
  local at = TrackWhere(p.index)
  if at == false and TrackMaybeWent() and PlanCharacterSays() then
    TrackWent()
    at = nil
  end
  if at == nil then return p.codPlan and "lost" or "took" end
  if at == false then return "lost" end
  p.index = at
  if Fingerprint(p.index) ~= p.fingerprint or PlanMeasure() < p.before then return "took" end
  return "same"
end

-- It landed: recorded, and the mail as it now stands is the reading kept of
-- it -- on its way out once it is empty with no text of its own.
local function PlanLanded()
  local p = plan
  PlanTook(p.op, p.takes, p.takeCount)
  local at = TrackWhere(p.index)
  TrackSettled(type(at) == "number" and Mail.MoneyLeft(at) <= 0 and Mail.AttachmentsLeft(at) == 0
    and not Mail.HasOwnText(at))
  if p.onTake then p.onTake() end
end

local PlanStep

local function PlanRetryTimeout()
  PlanOver(true)
end

-- The one more try's settle is over (RETRY_SETTLE).
local function PlanOnRetry()
  local p = plan
  if p.pending ~= "retry" then return end
  p.pending = nil
  if not MailboxOpen() then return PlanOver(false, false, false, false, true) end
  -- The take landed after all; the inbox said so late.
  local late = PlanLook()
  if late == "took" then
    p.again = nil
    PlanLanded()
    return PlanStep()
  end
  if late == "lost" then return PlanOver(false, false, false, true) end
  -- The same take again, through every check step makes before any take:
  -- the mail, the slot, the room kept free.
  p.cursor = p.cursor - 1
  WhenIdle(PlanStep, PlanRetryTimeout)
end

-- The take that was to pay a C.O.D. went and was not seen to land where the
-- mail is (`seen`, "same" or "lost"; `text`, the game's words): nothing more
-- goes on this confirmation. The character's money says whether it paid --
-- the take and the payment are then reported, whichever mail the server
-- took it from -- and otherwise the game's words say why it was refused, as
-- for any take.
local function PlanPayingOver(seen, text)
  local p = plan
  PlanMoneySaysPaid()
  if not MailboxOpen() then return PlanOver(false, false, false, false, true) end
  if p.tookItem then return PlanOver(false, false, false, true) end
  if text and not IsPassingWords(text) then
    if IsBagsWords(text) then
      p.refused = p.refused + 1
      PlanNoteReason(text)
      SetBagsFull()
      return PlanOver(false, true)
    end
    if PlanRecord(text, p.takeItem) then
      p.refused = p.refused + 1
      PlanNoteReason(text)
    else
      p.missed = p.missed + 1
      p.missedText = p.missedText or text
    end
    return PlanOver(false)
  end
  if seen == "lost" then return PlanOver(false, false, false, true) end
  p.missed = p.missed + 1
  p.missedText = p.missedText or text or nil
  PlanOver(false)
end

-- Waiting for the character's word. Where the inbox alone cannot say what a
-- take did -- its mail lined up as gone while a twin of it stands where it
-- would be had the take been refused (TrackStayed), a mail that cannot be
-- followed at all, or the take that pays a C.O.D. not seen to land -- and
-- the game gave no words to settle it, only the character's purse and bags
-- can (PlanCharacterSays, PlanPurseSaysPaid). They can trail the inbox
-- update by more than the grace. So the take waits for them: their own
-- events, PLAYER_MONEY and BAG_UPDATE_DELAYED, each looked at as it comes,
-- for WAIT seconds at most; the mailbox closing ends the wait at once.
-- Listened to only while a take waits, one at a time (the plan's), and the
-- deadline told from a later one's by counters, not a closure.
local evidence = { WAIT = 1.5, frame = nil, armN = 0, fireN = 0 }

local PlanDecide

-- Whether what the character says now settles the take as landed: the
-- purse for the take that pays, else the purse or the bags.
function evidence.Says()
  if plan.paying then return PlanPurseSaysPaid() end
  return PlanCharacterSays()
end

-- seen, text -> whether the take is to wait for the character's word: no
-- words of the game's that are the take's own, the mail lost (or the take
-- the one that pays), and nothing said yet.
function evidence.Wanted(seen, text)
  if text and not IsPassingWords(text) then return false end
  if not (plan.paying or seen == "lost") or not MailboxOpen() then return false end
  return not evidence.Says()
end

function evidence.Over()
  local p = plan
  if p.pending ~= "evidence" then return end
  p.pending = nil
  local f = evidence.frame
  f:UnregisterEvent("PLAYER_MONEY")
  f:UnregisterEvent("BAG_UPDATE_DELAYED")
  f:UnregisterEvent("MAIL_CLOSED")
  PlanDecide(true)
end

function evidence.OnEvent(_, event)
  if plan.pending ~= "evidence" then return end
  if event == "MAIL_CLOSED" or evidence.Says() then evidence.Over() end
end

function evidence.Due()
  evidence.fireN = evidence.fireN + 1
  if evidence.fireN == evidence.armN then evidence.Over() end
end

function evidence.Await()
  plan.pending = "evidence"
  local f = evidence.frame
  if not f then
    f = CreateFrame("Frame")
    f:SetScript("OnEvent", evidence.OnEvent)
    evidence.frame = f
  end
  f:RegisterEvent("PLAYER_MONEY")
  f:RegisterEvent("BAG_UPDATE_DELAYED")
  f:RegisterEvent("MAIL_CLOSED")
  evidence.armN = evidence.armN + 1
  C_Timer.After(evidence.WAIT, evidence.Due)
end

-- The grace after a handshake that left the mail as it was.
local function PlanOnGrace()
  local p = plan
  if p.pending ~= "grace" then return end
  p.pending = nil
  p.text = ErrorWatch.Close()
  PlanDecide(false)
end

-- What the take did, decided from the inbox, the game's words (`text`, read
-- at the grace's end) and, where they cannot say, the character's word,
-- waited for once (`waited`).
function PlanDecide(waited)
  local p = plan
  local op, text = p.op, p.text
  local seen = PlanLook()
  if seen == "took" then
    PlanLanded()
    bagsCatch.After(p.watched, PlanStep)
    return
  end
  if not waited and evidence.Wanted(seen, text) then return evidence.Await() end
  -- Nothing moved: nothing is on its way to the bags either. (The take may
  -- still land, late: until the plan decides, its mail may still go by it.)
  bagsCatch.Drop(p.watched)
  -- The take that was to pay a C.O.D., not seen to: the plan ends here
  -- ("The C.O.D. the player confirmed").
  if p.paying then return PlanPayingOver(seen, text) end
  -- The mailbox closed with this command in flight -- the player walked
  -- away mid-take. The unchanged mail proves NOTHING: the server refuses
  -- everything from out of range, and the client's inbox cache keeps
  -- answering with the old headers for a beat, so without this test the
  -- walk-away paints a phantom refusal onto a perfectly collectable mail
  -- (and, via the fingerprint, onto every identical sibling). End the plan
  -- as closed; record nothing.
  if not MailboxOpen() then
    PlanOver(false, false, false, false, true)
    return
  end

  -- Which refusal this was decides everything after it (see the header).
  -- The game's words, other than its passing trouble: no room in the bags is
  -- the character's state -- nothing is recorded against the mail, and the
  -- plan stops, since every further take would meet the same want of room
  -- -- and any other words are the mail's own, recorded here, by what the
  -- mail is and wherever it now stands. This, and the second try below, are
  -- the only places a refusal is established; no timeout, busy or closed
  -- path can reach them, and a close DURING flight is caught just above.
  if text and not IsPassingWords(text) then
    if op.kind == "item" and IsBagsWords(text) then
      p.refused = p.refused + 1
      PlanNoteReason(text)
      SetBagsFull()
      PlanOver(false, true)
      return
    end
    if PlanRecord(text, p.takeItem) then
      p.refused = p.refused + 1
      PlanNoteReason(text)
      -- The item's limit, for the stacks of it still to come.
      if p.whole and op.kind == "item" and p.takeItem ~= nil then
        local limits = p.limits
        if not limits[p.takeItem] or p.takeCount < limits[p.takeItem] then limits[p.takeItem] = p.takeCount end
      end
    else
      p.missed = p.missed + 1
      p.missedText = p.missedText or text
    end
    return PlanStep()
  end

  -- No words, and the mail cannot be found to say what the take did:
  -- nothing more goes. Only the purse or the bags can say the take landed;
  -- then the plan is over as after any take that landed -- "moved" only
  -- while a take of it is still to come (PlanStep).
  if seen == "lost" then
    if PlanCharacterSays() then
      PlanLanded()
      return PlanStep()
    end
    PlanOver(false, false, false, true)
    return
  end

  -- No words: the client's own delete may have taken its moment.
  if text == nil then TrackUnanswered(p.goneAtIssue) end
  -- No words, or none that are the mail's: tried once more, if the mail is
  -- one a try may touch. Never a C.O.D. the mail still owes.
  if not p.retried then
    local _, _, _, _, _, cod = GetInboxHeaderInfo(p.index)
    if (tonumber(cod) or 0) <= 0 then
      p.again, p.firstWords = p.cursor, text or false
      p.pending = "retry"
      C_Timer.After(RETRY_SETTLE, PlanOnRetry)
      return
    end
  elseif text == nil and p.firstWords == false then
    -- Twice, and not a word either time: the evidence the first try lacked.
    -- With no general slot free that is the bags, as ever.
    if op.kind == "item" and Mail.FreeBagSlots() == 0 then
      p.refused = p.refused + 1
      SetBagsFull()
      PlanOver(false, true)
      return
    end
    if PlanRecord(nil, p.takeItem) then
      p.refused = p.refused + 1
      return PlanStep()
    end
  end
  -- Not recorded: the mail stays as it was, for the next sweep.
  p.missed = p.missed + 1
  p.missedText = p.missedText or text or p.firstWords or nil
  PlanStep()
end

-- The take's handshake.
local function PlanOnHandshake(timedOut)
  local p = plan
  if p.pending ~= "handshake" then return end
  p.pending = nil
  local pf = ns.Perf
  if pf and pf.Pace then pf.Pace("take", wait.attempts) end
  if timedOut then
    ErrorWatch.Close()
    bagsCatch.Drop(p.watched)
    -- The take that was to pay, unanswered: the character's money says
    -- whether it paid, and what it says is reported.
    if p.paying then PlanMoneySaysPaid() end
    PlanOver(true)
    return
  end
  if PlanLook() == "took" then
    ErrorWatch.Close()
    PlanLanded()
    bagsCatch.After(p.watched, PlanStep)
    return
  end
  -- Looks refused, or cannot be read: the handshake completed but the mail
  -- is unchanged where it is. Two things race the acknowledgement -- the
  -- server's error text, and the inbox update that would show the take did
  -- land -- so this grace both catches the reason and avoids calling a slow
  -- update a refusal.
  if pf and pf.Pace then pf.Pace("grace") end
  p.pending = "grace"
  C_Timer.After(ERROR_WATCH_GRACE, PlanOnGrace)
end

function PlanStep()
  local p = plan
  p.cursor = p.cursor + 1
  local op = p.list[p.cursor]
  -- The take before this one is decided: its mail is no longer expected to
  -- go by it, nor its gold asked about.
  TrackMayEmpty(false)
  stranger.armed = nil
  -- Where the mail is now ("the inbox, followed"): gone, as a take of the
  -- plan's emptied it, and there is nothing left to take; not known, and
  -- nothing more goes -- "moved" only while a take of the plan's is still to
  -- come: after its last, the plan is over wherever the mail is.
  local where = TrackWhere(p.index)
  if where == false and op then
    PlanOver(false, false, false, true)
    return
  end
  if type(where) == "number" then p.index = where else op = nil end
  if not op then
    -- The take that paid can be the plan's last, with a refusal ahead of
    -- it: the mail still holds that item, under its paid fingerprint.
    if where and p.tookItem and p.paidFingerprint and Fingerprint(p.index) == p.paidFingerprint then
      PlanAdopt(p.paidFingerprint)
    end
    PlanOver(false, false, p.kept)
    return
  end
  local index = p.index

  -- The take that pays a C.O.D. goes only while the index still reads as
  -- what was clicked (see `clicked` above).
  if p.codPlan and not p.tookItem and p.clicked and not Mail.StillClicked(index, p.clicked) then
    PlanOver(false, false, false, true)
    return
  end

  -- The index came to name another mail. Whatever is at this index now is
  -- not ours to take from.
  local now = Fingerprint(index)
  if now ~= p.fingerprint then
    -- Except the one change our own take makes to a mail that stays: the
    -- C.O.D. it paid, which the header reads as 0 from then on. Same sender
    -- and subject, nothing owed, and an item of the plan's still to take,
    -- so the take that paid cannot have emptied it: this is the mail the
    -- player confirmed, paid, with the rest of its items. Adopted once; from
    -- then on a mail that still owes a C.O.D. never matches, so nothing is
    -- paid twice and nothing is paid unasked.
    if not (p.tookItem and p.paidFingerprint and now == p.paidFingerprint) then
      PlanOver(false, false, false, true)
      return
    end
    PlanAdopt(now)
  end

  p.op = op
  local slot = nil
  if op.kind == "item" then
    -- A stack of an item refused in this plan at its size or smaller:
    -- refused alike, so not tried, and nothing more said (see above).
    local most = p.whole and op.id ~= nil and p.limits[op.id]
    if most and op.count >= most then return PlanStep() end
    slot = PlanSlot(index, op)
    -- The stack is no longer in the mail: an earlier take emptied the mail,
    -- or took it. Nothing was refused here.
    if not slot then return PlanStep() end
  end
  p.slot = slot

  local before = PlanMeasure()
  if before <= 0 then return PlanStep() end
  p.before = before

  -- At the slots it keeps free, an item that fits a special bag or the
  -- reagent bag with room, or joins a stack of its item in the bags, still
  -- goes (Mail.KeepFreeGoesOn, Mail.KeepFreeTopsUp); one that does not is
  -- passed over while such room is left -- a later stack may fit it -- and
  -- the plan ends as kept.
  if op.kind == "item" and Mail.KeepFreeReached(p.keepFree) then
    local _, slotId, _, slotCount = GetInboxItem(index, slot)
    local id = op.id or slotId
    local goesOn, fits = Mail.KeepFreeGoesOn(p.keepFree, id)
    if not fits then fits = Mail.KeepFreeTopsUp(p.keepFree, id, slotCount or op.count) end
    if not fits then
      -- A take of one item alone has only that item's stacks to come.
      if goesOn or Mail.KeepFreeTopsUpMail(p.keepFree, index, (not p.whole) and id or nil) then
        p.kept = true
        return PlanStep()
      end
      PlanOver(false, false, true)
      return
    end
  end

  -- What this take is about to move, read before it moves: the sum, or the
  -- item, its id and its stack size.
  p.takes, p.takeCount, p.takeItem = before, nil, nil
  if op.kind == "item" then
    p.takes = GetInboxItemLink(index, slot)
    local _, id, _, count = GetInboxItem(index, slot)
    p.takeCount, p.takeItem = tonumber(count) or 1, id
  end

  -- The take that pays: what it owes, and the money before it. It goes once
  -- for what was clicked ("The C.O.D. the player confirmed").
  p.paying = p.codPlan and not p.tookItem and op.kind == "item"
  if p.paying then
    local _, _, _, _, _, codNow = GetInboxHeaderInfo(index)
    p.owed = tonumber(codNow) or 0
    p.moneyBefore = type(GetMoney) == "function" and GetMoney() or nil
    if p.clicked then p.clicked.spent = true end
  end
  -- The character's purse and bags as the take goes, the last witnesses of
  -- what it did (PlanCharacterSays).
  p.purse = type(GetMoney) == "function" and GetMoney() or nil
  p.inBags = nil
  if p.takeItem ~= nil and type(C_Item) == "table" and type(C_Item.GetItemCount) == "function" then
    p.inBags = held.Read(C_Item.GetItemCount(p.takeItem))
  end

  -- Whether this take empties the mail and the client then deletes it: the
  -- last of its contents, from a mail with no text of its own. Its going is
  -- then expected, not a mail moving under the take.
  local empties
  if op.kind == "money" then
    empties = Mail.AttachmentsLeft(index) == 0
  else
    empties = Mail.MoneyLeft(index) <= 0 and Mail.AttachmentsLeft(index) <= 1
  end
  TrackMayEmpty(empties and not Mail.HasOwnText(index))

  p.markSender, p.markSubject = LeavingMark(index)
  HoldLeaving(p.markSender, p.markSubject)
  ErrorWatch.Open()
  -- A keep-free run's item take is over once the bags have caught up with
  -- it (bagsCatch): the next take is decided from their count.
  p.watched = nil
  p.goneAtIssue = track.gone
  if op.kind == "money" then
    -- The server may ask the player about this gold first (a stranger's).
    stranger.Arm("plan", p.fingerprint, index, before)
    TakeInboxMoney(index)
  else
    p.watched = bagsCatch.Watch(p.keepFree)
    TakeInboxItem(index, slot)
  end

  -- This try is the one more try of a take that did not land.
  p.retried = p.again == p.cursor
  p.again = nil

  p.pending = "handshake"
  WaitForCommand(PlanOnHandshake)
end

-- The plan's entries, from the pool: `n` of them, the first given its
-- fields here. -> the entry.
local function PlanEntry(n, kind, slot, id, count)
  local pool = plan.pool
  local op = pool[n]
  if not op then
    op = {}
    pool[n] = op
  end
  op.kind, op.slot, op.id, op.count = kind, slot, id, count
  plan.entries[n] = op
  return op
end

-- The entries in use end at `n`.
local function PlanEntries(n)
  local entries = plan.entries
  for k = #entries, n + 1, -1 do entries[k] = nil end
  return entries
end

-- `whole`, where the caller is taking the whole mail (Mail.CollectMail),
-- stands for the `attempt` described above.
local function RunPlan(index, fingerprint, list, done, record, keepFree, whole, clicked, onTake)
  local p = plan
  p.index, p.fingerprint, p.list, p.done, p.keepFree, p.clicked = index, fingerprint, list, done, keepFree, clicked
  p.onTake = onTake
  p.whole, p.noted = whole and true or false, false
  for id in pairs(p.limits) do p.limits[id] = nil end
  p.cursor, p.refused, p.missed = 0, 0, 0
  p.reason, p.reasonMixed, p.missedText = nil, false, nil
  p.again, p.firstWords = nil, nil
  p.paidFingerprint, p.tookItem = PaidFingerprint(fingerprint), false
  p.codPlan = p.paidFingerprint ~= nil
  p.owed, p.moneyBefore, p.paidAmount, p.tookMoney, p.paying = 0, nil, nil, 0, false
  p.markSender, p.markSubject = nil, nil
  p.op, p.pending, p.kept = nil, nil, false
  p.record = HistoryRecord(index, record)
  PlanStep()
end

-------------------------------------------------------------
-- Command layer :: gold from a stranger
--
-- On World of Warcraft: Forever, and on retail from 12.1.7, the gold in a
-- mail from someone the server counts as a stranger is not handed over on
-- TakeInboxMoney. The server asks the player first: the client fires
-- SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY, and Blizzard's own secure dialog
-- (TAKE_MONEY_FROM_STRANGER: "Really take from %s the following amount?")
-- names the sender and the sum. Accept takes the gold, Cancel leaves it in
-- the mail. The dialog lives in Blizzard's secure environment: Postbox
-- never answers it, never calls C_SecureTransfer, and cannot see it. The
-- player's own click decides.
--
-- A take of Postbox's that meets the question waits for the answer. Its
-- handshake wait is parked, so no deadline runs while the player reads; a
-- plan already past its handshake (the grace, the wait for the character's
-- word, the one more try) waits instead of trying again, which would only
-- ask again; and the collect screen says what is happening
-- (Core/CollectTab.lua, CT.StrangerAsking). Nothing reports the click, so
-- the answer is read off what it did:
--
--   took      the gold left the mail (the mail reads less, or it went):
--             the take is judged as any take is, and the sequence goes on.
--   declined  the dialog went and the gold stayed: Blizzard's own word for
--             it (SECURE_TRANSFER_CANCEL, which takes the dialog down;
--             MAIL_FAILED or MAIL_OPEN_ALL_CANCELED once the moment it
--             asked has passed), or, where the take held the channel
--             through the question, the channel let go after a click with
--             the gold still in the mail. The gold stays where it is, and a
--             run leaves it for the rest of the run, as it leaves a C.O.D.,
--             so the same question is never asked twice (`declined`); the
--             mail's items are taken as ever.
--   closed    the mailbox closed: as a walk-away mid-take always has.
--
-- With no answer the take waits as long as the dialog stands: nothing is
-- reported failed or stuck while the player is reading.
--
-- Only a take of Postbox's own counts (`armed`): a question about another
-- addon's take is not Postbox's. Who counts as a stranger is the server's
-- to say. On a client without the event (retail before 12.1.7) nothing is
-- registered and nothing here runs.
--
-- Blizzard's own Open All tells the client it is opening all
-- (C_Mail.SetOpeningAll) and stops on MAIL_OPEN_ALL_CANCELED, which the
-- client fires (no Lua does); whether at the question or at a Cancel, the
-- source does not say. Postbox never says it is opening all, and reads that
-- event only as one more sign of a Cancel.
-------------------------------------------------------------

stranger.CONFIRM = "SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY"
-- What the answer is read from, listened to only while the dialog stands.
stranger.WATCH = {
  "MAIL_INBOX_UPDATE", "MAIL_SUCCESS", "MAIL_FAILED", "MAIL_CLOSED",
  "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "SECURE_TRANSFER_CANCEL",
  "MAIL_OPEN_ALL_CANCELED", "GLOBAL_MOUSE_UP",
}
-- How long after a click the channel is looked at again: the server's
-- answer to a Cancel is a round trip. One look per click, the last click's
-- (`recheckAt`: when it is due).
stranger.RECHECK = 1.5
stranger.recheckAt, stranger.heldAtClick = 0, false
-- The least time a person takes to read the question and answer it: the
-- client's words before then are part of asking (stranger.Judge).
stranger.READ = 1
-- What the questions of this session did, for /postbox debug: the last
-- NOTES events, kept only once a question has come.
stranger.notes, stranger.noteN, stranger.NOTES = nil, 0, 24

-- Whether this client knows the event (true where it cannot be asked: the
-- protected register then decides).
function stranger.Known(event)
  if C_EventUtils and type(C_EventUtils.IsEventValid) == "function" then
    local ok, valid = pcall(C_EventUtils.IsEventValid, event)
    if ok then return valid and true or false end
  end
  return true
end

function stranger.Register(event)
  if not stranger.Known(event) then return false end
  return (pcall(stranger.frame.RegisterEvent, stranger.frame, event))
end

-- The question is listened for from Postbox's first gold take of the
-- session, on a client that has it, and then for the session: it is quiet
-- unless the server asks.
function stranger.Listen()
  local s = stranger
  s.listening = false
  if type(CreateFrame) ~= "function" or not s.Known(s.CONFIRM) then return end
  s.frame = CreateFrame("Frame")
  s.frame:SetScript("OnEvent", s.OnEvent)
  s.listening = s.Register(s.CONFIRM)
end

-- A gold take of Postbox's is going out: whose (`kind`), to which mail, and
-- the gold it holds.
function stranger.Arm(kind, fingerprint, index, amount)
  local s = stranger
  if s.listening == nil then s.Listen() end
  s.armed, s.fingerprint, s.index, s.amount = kind, fingerprint, index, tonumber(amount) or 0
end

function stranger.Note(what)
  local s = stranger
  if not s.notes then s.notes = {} end
  s.noteN = s.noteN + 1
  s.notes[(s.noteN - 1) % s.NOTES + 1] = string.format("%s@%.1f%s", what,
    (GetTime() or 0) - (s.askedAt or 0), CommandPending() and "*" or "")
end

-- The collect screen is told when the question goes up and when it is over.
function stranger.Tell(asking)
  local CT = ns.CollectTab
  if CT and type(CT.StrangerAsking) == "function" then pcall(CT.StrangerAsking, asking) end
end

-- Whether the gold has left the mail the take went to: it reads less, or
-- the mail went (emptied by it).
function stranger.GoldGone()
  local s = stranger
  local at = TrackWhere(s.index)
  if at == nil then return true end
  if at == false or Fingerprint(at) ~= s.fingerprint then return false end
  return Mail.MoneyLeft(at) < s.amount
end

-- Whether the client's `event` belongs to a send of Postbox's that is out
-- (SendTab's IsSending): a MAIL_FAILED then is the send's, not an answer
-- to the question about this mail's gold.
function stranger.Sending(event)
  if event ~= "MAIL_FAILED" then return false end
  local ST = ns.SendTab
  return ST ~= nil and type(ST.IsSending) == "function" and ST.IsSending() and true or false
end

-- The question is up, for a take of Postbox's.
function stranger.Ask()
  local s = stranger
  if not s.armed or s.asking then return end
  s.asking, s.askedAt, s.heldAtClick = true, GetTime(), false
  s.Note("ask")
  local watch = s.WATCH
  for k = 1, #watch do s.Register(watch[k]) end
  if s.armed == "plan" then
    local p = plan
    local was = p.pending
    -- The game's words that come while the player reads are not this take's.
    if was == "handshake" or was == "grace" then ErrorWatch.Close() end
    -- Past its handshake: it waits here rather than look, or try, again.
    if was == "grace" or was == "retry" or was == "evidence" then
      if was == "evidence" then
        local f = evidence.frame
        f:UnregisterEvent("PLAYER_MONEY")
        f:UnregisterEvent("BAG_UPDATE_DELAYED")
        f:UnregisterEvent("MAIL_CLOSED")
      end
      p.pending, p.again = "stranger", nil
    end
  end
  s.Tell(true)
end

-- The plan's take was answered Cancel: once the channel is free, the plan
-- goes on with the mail's next take.
function stranger.AfterDecline(timedOut)
  local p = plan
  if p.pending ~= "stranger" then return end
  p.pending = nil
  if timedOut then return PlanOver(true) end
  if not MailboxOpen() then return PlanOver(false, false, false, false, true) end
  PlanStep()
end

-- The question is over (`how`: "took", "declined" or "closed").
function stranger.Resolve(how)
  local s = stranger
  if not s.asking then return end
  s.asking = false
  s.Note(how)
  local watch, f = s.WATCH, s.frame
  for k = 1, #watch do pcall(f.UnregisterEvent, f, watch[k]) end
  s.Tell(false)
  local p = plan
  local inPlan = s.armed == "plan"
  local waiting = inPlan and p.pending == "stranger"
  if how == "took" then
    -- Judged as any take: where the mail is, what it holds.
    if waiting then
      p.pending = "handshake"
      WaitForCommand(PlanOnHandshake)
      return
    end
    s.Unpark()
    return
  end
  if how == "declined" then
    if inPlan then
      s.declined[s.fingerprint] = true
      p.pending = "stranger"
      if not s.Unpark(s.AfterDecline) then WaitForCommand(s.AfterDecline) end
      return
    end
    -- The coin alone: its own look finds the gold still there.
    s.Unpark()
    return
  end
  -- The mailbox closed. Nothing more goes, and what the take did is not
  -- known: over as closed, without waiting out a deadline.
  if s.parked then
    local fn = wait.fn
    s.parked = false
    wait.on, wait.fn = false, nil
    flight.on = false
    if inPlan then
      p.pending = nil
      return PlanOver(false, false, false, false, true)
    end
    if fn then fn(false) end
    return
  end
  if waiting then
    p.pending = nil
    PlanOver(false, false, false, false, true)
  end
end

-- What the answer did, as far as anything shows yet.
function stranger.Judge(event)
  local s = stranger
  if not MailboxOpen() then return s.Resolve("closed") end
  if s.GoldGone() then return s.Resolve("took") end
  if event == "SECURE_TRANSFER_CANCEL" then return s.Resolve("declined") end
  -- Said within a second of the question, they are part of asking it: no
  -- one reads it and clicks Cancel faster (Escape is SECURE_TRANSFER_CANCEL,
  -- and a click is looked at again, stranger.Recheck). A MAIL_FAILED while
  -- a send of Postbox's is out is the send's.
  if (event == "MAIL_FAILED" or event == "MAIL_OPEN_ALL_CANCELED")
     and (GetTime() or 0) - (s.askedAt or 0) >= s.READ and not s.Sending(event) then
    return s.Resolve("declined")
  end
  if event == "recheck" and s.heldAtClick and not CommandPending() then
    return s.Resolve("declined")
  end
end

-- The look after a click: the last click's only, and only while the
-- question stands.
function stranger.Recheck()
  local s = stranger
  if not s.asking or (GetTime() or 0) < s.recheckAt - 0.001 then return end
  s.Judge("recheck")
end

function stranger.OnEvent(_, event, kind)
  local s = stranger
  if event == s.CONFIRM then return s.Ask() end
  if not s.asking then return end
  s.Note(event)
  if event == "GLOBAL_MOUSE_UP" then
    -- Whether the take still held the channel as the player clicked: if it
    -- lets go with the gold still in the mail, the click was the answer.
    s.heldAtClick = CommandPending()
    s.recheckAt = (GetTime() or 0) + s.RECHECK
    C_Timer.After(s.RECHECK, s.Recheck)
    return
  end
  if event == "MAIL_CLOSED" then return s.Resolve("closed") end
  if event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
    local enum = type(Enum) == "table" and Enum.PlayerInteractionType or nil
    if enum and kind == enum.MailInfo then s.Resolve("closed") end
    return
  end
  s.Judge(event)
end

-- Whether Blizzard is asking the player about gold from a stranger for a
-- take of Postbox's right now.
function Mail.StrangerAsking()
  return stranger.asking
end

-- -> what the questions about gold from a stranger did this session, oldest
-- first ("event@seconds since it asked", * while the channel was held), or
-- nil when none came (/postbox debug).
function Mail.StrangerReport()
  local s = stranger
  if not s.notes then return nil end
  local out, n = {}, math.min(s.noteN, s.NOTES)
  for k = s.noteN - n + 1, s.noteN do out[#out + 1] = s.notes[(k - 1) % s.NOTES + 1] end
  return table.concat(out, " ")
end

-------------------------------------------------------------
-- Command layer :: letting the header catch up
--
-- A mail's attachments are read two ways, and for a moment after a take the
-- two can disagree: the slot links, which the take's own result clears, and
-- the header's item count, which comes with the inbox update that follows.
-- That update and the command's handshake race. When the handshake is read
-- first, the links say empty while the header still counts the item, and
-- everything that asks whether a mail is finished (Mail.IsReadPersistent,
-- and through it the "delete" read-mail mode) needs both to agree -- so it
-- answered "not yet" and the question was never asked again.
--
-- So a take that has left the links empty while the header still counts is
-- not over until the header agrees: the sequence keeps the channel and waits
-- for MAIL_INBOX_UPDATE. Event-driven, registered only for the wait, and
-- bounded by one one-shot deadline in case no update comes. Whatever ends
-- the wait, the caller then reads the mail as it stands; a header that never
-- caught up still reads "not finished", and nothing is deleted on the link
-- scan alone. Only the sequence that owns the channel waits, so there is
-- never more than one wait at a time.
--
-- The read flag is the header's other half of "finished", and it trails the
-- same way: the fetch that reads a mail is answered before the update that
-- marks it read. A sequence that read the mail itself (`read`: it fetched
-- the body) and emptied it waits for that flag as it waits for the count,
-- or a quick mail -- a letter's gold, one item -- was handed over still
-- reading unread, and the "delete" read-mail mode passed it over for good.
-------------------------------------------------------------

local SETTLE_DEADLINE = 3

local settle = { fn = nil, index = nil, fingerprint = nil, read = false, gen = 0 }

-- index, fingerprint, read -> true while the mail is still this one, holds
-- no money and no linked attachment, and its header still counts an item
-- -- or, where the sequence read it (`read`), does not say read yet. The
-- header first: no count and read is the answer after almost every take,
-- and it costs one call.
local function HeaderBehind(index, fingerprint, read)
  local _, _, _, _, money, _, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  if (tonumber(itemCount) or 0) <= 0 and (wasRead or not read) then return false end
  if (tonumber(money) or 0) > 0 then return false end
  if Mail.AttachmentsLeft(index) > 0 then return false end
  return Fingerprint(index) == fingerprint
end

local OnSettleEvent

local function EndSettle()
  local fn = settle.fn
  if not fn then return end
  settle.fn, settle.index, settle.fingerprint, settle.read = nil, nil, nil, false
  settle.gen = settle.gen + 1
  local bus = ns.Events
  if bus and type(bus.Unregister) == "function" then
    bus.Unregister("MAIL_INBOX_UPDATE", OnSettleEvent)
    bus.Unregister("MAIL_CLOSED", OnSettleEvent)
  end
  fn()
end

-- An inbox update ends the wait once the header agrees, or once the mail it
-- was waiting on is no longer the one at the index; a closing mailbox ends it
-- outright (the caller's own look then finds the mailbox closed).
function OnSettleEvent(event)
  if not settle.fn then return end
  if event == "MAIL_INBOX_UPDATE" and MailboxOpen() then
    -- Where the mail is now ("the inbox, followed"); one that cannot be
    -- followed is not waited for.
    local at = TrackWhere(settle.index)
    if type(at) == "number" then
      settle.index = at
      if HeaderBehind(at, settle.fingerprint, settle.read) then return end
    end
  end
  EndSettle()
end

-- index, fingerprint, fn [, read] -> fn(), now or once the header agrees.
-- `read`: the sequence read the mail itself, so the header owes it the flag.
local function AfterHeaderSettles(index, fingerprint, fn, read)
  read = read and true or false
  if not HeaderBehind(index, fingerprint, read) or not MailboxOpen() then return fn() end
  local bus = ns.Events
  if not (bus and type(bus.Register) == "function") or type(C_Timer) ~= "table" then
    return fn()
  end
  EndSettle()
  local pf = ns.Perf
  if pf and pf.Pace then pf.Pace("settle") end
  settle.fn, settle.index, settle.fingerprint, settle.read = fn, index, fingerprint, read
  settle.gen = settle.gen + 1
  local gen = settle.gen
  bus.Register("MAIL_INBOX_UPDATE", OnSettleEvent)
  bus.Register("MAIL_CLOSED", OnSettleEvent)
  C_Timer.After(SETTLE_DEADLINE, function()
    if settle.gen == gen then EndSettle() end
  end)
end

-------------------------------------------------------------
-- Command layer :: public entry points
--
-- Collection statuses, shared by CollectMail and TakeAttachment:
--   "collected" the mail (or slot) is empty.
--   "refused"   every handshake completed, but the server would not hand over
--               `refusedCount` of the attachments. They are still in the
--               mailbox, nothing is at risk, and the caller should carry on.
--   "timeout"   the server stopped acknowledging commands. The caller must not
--               issue another one.
--   "busy"      another Postbox command sequence owns the channel.
--   "closed"    the mailbox is not open; nothing was attempted.
--   "moved"     before the mail was emptied, its index came to name another
--               mail (new mail came in at the top of the box, or one above it
--               went) and nothing more was taken: a run finds it again, a
--               click is answered with nothing. For a C.O.D. the player
--               confirmed (opts.clicked), also when the inbox stopped listing
--               as many mails before or between its takes ("The C.O.D. the
--               player confirmed").
-- A "refused" answer carries a fourth value, `kind`: "bags" when the take was
-- refused for want of bag room ("Bags full": nothing is recorded against the
-- mail, and a run stops), "keep" when a run's opts.keepFree stopped it before
-- an item take (nothing taken from that mail's items, nothing recorded), nil
-- when the refusal is the mail's own (recorded in the stuck registry). A
-- "refused" with a count of 0 and no kind is a mail left as it was with
-- nothing recorded: a take that did not land and was never explained
-- (RunPlan), links that never loaded, or a C.O.D. the caller may not pay.
-------------------------------------------------------------

-- The collect under way: one at a time (it owns the channel), so its state
-- is this one table, kept, and its stages the functions below it, not
-- closures made per mail. `pending` names the stage it is waiting on, so a
-- callback that finds another collect's state does nothing. Everything is
-- read before the caller's onDone runs: it may begin the next collect.
local job = {
  token = nil, onDone = nil, opts = nil,
  index = nil, fingerprint = nil, money = 0, itemCount = 0, wasRead = false,
  record = nil, clicked = nil, needFetch = false, relooked = false, fetchGone = nil,
  paid = nil, tookMoney = 0,
  -- What the plan answered, kept for the header's settling.
  current = nil, refusedCount = 0, reason = nil,
  pending = nil,
}

local function JobFinish(status, refusedCount, reason, kind)
  local j = job
  if not j.token then return end
  -- The mail's gold stayed because the player answered Blizzard's question
  -- about it with Cancel: "stranger", so nothing is said of a refusal.
  if status == "refused" and kind == nil and stranger.declined[j.fingerprint] then kind = "stranger" end
  local token, onDone, paid, tookMoney, record = j.token, j.onDone, j.paid, j.tookMoney, j.record
  j.token, j.onDone, j.pending = nil, nil, nil
  j.opts, j.clicked, j.record = nil, nil, nil
  TrackEnd()
  Release(token)
  if onDone then onDone(status, tonumber(refusedCount) or 0, reason, kind, paid, tookMoney, record) end
end

local function JobTimeout()
  JobFinish("timeout")
end

local JobExecute

-- The fetch, or the one more fetch, has its answer.
local function JobOnFetched(timedOut)
  local j = job
  if j.pending ~= "fetch" then return end
  j.pending = nil
  local pf = ns.Perf
  if pf and pf.Pace then pf.Pace("fetch", wait.attempts) end
  if timedOut then
    -- Attachment data never arrived. Taking blind would fire commands at a
    -- server that is still busy.
    return JobFinish("timeout")
  end
  JobExecute()
end

-- The one more look, once the channel is idle: the body fetched once more
-- where not one link came of the first.
local function JobRefetch()
  local j = job
  if j.pending ~= "relook" then return end
  j.pending = nil
  local at = TrackWhere(j.index)
  if type(at) ~= "number" then return JobFinish("moved") end
  j.index = at
  if not (j.needFetch and Mail.AttachmentsLeft(j.index) == 0 and Fingerprint(j.index) == j.fingerprint) then
    return JobExecute()
  end
  GetInboxText(j.index)
  j.pending = "fetch"
  WaitForCommand(JobOnFetched)
end

-- RETRY_SETTLE after links that had not loaded.
local function JobRelook()
  local j = job
  if j.pending ~= "relook" then return end
  if not MailboxOpen() then return JobFinish("closed") end
  WhenIdle(JobRefetch, JobTimeout)
end

-- Once the header agrees with the links ("Letting the header catch up").
local function JobSettled()
  local j = job
  if j.pending ~= "settle" then return end
  j.pending = nil
  local refusedCount, reason, current = j.refusedCount, j.reason, j.current
  if not MailboxOpen() then
    return JobFinish("closed", refusedCount, reason)
  end
  local now = TrackWhere(j.index)
  if type(now) == "number" then j.index = now end
  local index = j.index
  if type(now) == "number" and Fingerprint(index) == current and Mail.HasContent(index) then
    -- A take of one thing alone (opts.only) with all of it out: what else
    -- the mail holds was never this take's, so it is done, and nothing the
    -- registry holds about the mail is forgotten.
    local only = j.opts ~= nil and j.opts.only or nil
    if only ~= nil and not Mail.OnlyLeft(index, only) then
      return JobFinish("collected", 0, reason)
    end
    -- Every handshake completed and the mail is still not empty. Nothing
    -- attributable to one take -- so where items stayed while no general
    -- slot was free, that is the bags (see "Bags full"). Otherwise nothing
    -- is recorded: no take was refused, so there is nothing to hold against
    -- the mail (WHAT GETS RECORDED), and it is left as it is for the next
    -- sweep or a click.
    if Mail.AttachmentsLeft(index) > 0 and Mail.FreeBagSlots() == 0 then
      SetBagsFull()
      return JobFinish("refused", 1, reason, "bags")
    end
    return JobFinish("refused", 0, reason)
  end
  ForgetStuck(j.fingerprint)
  if current ~= j.fingerprint then ForgetStuck(current) end
  JobFinish("collected", 0, reason)
end

-- The plan's answer (RunPlan's `done`).
local function JobPlanDone(timedOut, refusedCount, reason, current, full, kept, missed, shifted, _, paidNow, moneyNow)
  local j = job
  if j.pending ~= "plan" then return end
  j.pending = nil
  j.paid, j.tookMoney = paidNow, moneyNow or 0
  if timedOut then return JobFinish("timeout", refusedCount, reason) end
  if full then return JobFinish("refused", refusedCount, reason, "bags") end
  if kept then return JobFinish("refused", refusedCount, reason, "keep") end
  if refusedCount > 0 then return JobFinish("refused", refusedCount, reason) end
  -- The index came to name another mail with a take of this one's still to
  -- come: it is not collected. A run finds it again; a click is told that
  -- nothing more was sent.
  if shifted then return JobFinish("moved", 0, reason) end
  -- A take that did not land, unexplained even on its one more try
  -- (RunPlan): the mail is left as it is, with nothing recorded, for the
  -- next sweep or a click. No count -- nothing was refused for a reason of
  -- the mail's own.
  if (missed or 0) > 0 then return JobFinish("refused", 0, reason) end
  -- Verify rather than assume, independently of the per-operation
  -- measurements. Only meaningful while the index still names this mail:
  -- once it is emptied the server deletes it and a different mail slides
  -- in. And only meaningful while the mailbox is still OPEN: after a
  -- mid-collection walk-away the cached headers read "still full" for every
  -- mail, including ones a retry would take instantly.
  if not MailboxOpen() then
    return JobFinish("closed", refusedCount, reason)
  end
  -- Checked against the mail as the plan last knew it: a C.O.D. it paid
  -- reads 0 now, and the mail it names is still this one.
  current = current or j.fingerprint
  -- Every take landed and the mail, emptied, has gone (the client deletes a
  -- mail with no text of its own), or cannot be found to look at: there is
  -- nothing of it to wait for or to look at.
  local at = TrackWhere(j.index)
  if type(at) ~= "number" then
    ForgetStuck(j.fingerprint)
    if current ~= j.fingerprint then ForgetStuck(current) end
    return JobFinish("collected", 0, reason)
  end
  j.index = at
  -- Once the header agrees with the links ("Letting the header catch up"):
  -- a caller told "collected" goes on to ask whether the mail is finished,
  -- and that answer reads the header.
  j.current, j.refusedCount, j.reason = current, refusedCount, reason
  j.pending = "settle"
  -- Read by this collect's fetch, or by the caller's (opts.skipFetch): the
  -- header owes it the read flag too.
  AfterHeaderSettles(j.index, current, JobSettled, j.needFetch or (j.opts ~= nil and j.opts.skipFetch))
end

-- Where the mail is, and whether it is still the one asked for, is looked at
-- before the fetch and before the plan is made, as RunPlan looks before each
-- take, for every caller: a run finds it again, and a click is told nothing
-- more was taken.
function JobExecute()
  local j = job
  local at = TrackWhere(j.index)
  if type(at) ~= "number" then return JobFinish("moved") end
  j.index = at
  local index = at
  if j.clicked and not Mail.StillClicked(index, j.clicked) then return JobFinish("moved") end
  if Fingerprint(index) ~= j.fingerprint then
    -- A letter that held nothing was all read by the fetch, which went to it
    -- before anything moved: it is done.
    if j.money <= 0 and j.itemCount <= 0 and j.needFetch then
      if not j.wasRead then HistoryNote(j.record, "read") end
      return JobFinish("collected")
    end
    return JobFinish("moved")
  end
  -- Enumerate only now: before the fetch landed, every link is nil. The
  -- entries come from the plan's pool.
  local n = 0
  -- A take of one thing alone (opts.only): the plan is that item's stacks,
  -- or the gold, and nothing else of the mail.
  local only = j.opts ~= nil and j.opts.only or nil
  -- Gold the player left in this mail at Blizzard's question, earlier in
  -- this run, is not asked about again ("Gold from a stranger").
  local leftGold = j.opts ~= nil and j.opts.moves and stranger.declined[j.fingerprint]
  if Mail.MoneyLeft(index) > 0 and type(TakeInboxMoney) == "function" and not leftGold
    and (only == nil or only == "money") then
    n = n + 1
    PlanEntry(n, "money", nil, nil, nil)
  end
  local list = nil
  if type(TakeInboxItem) == "function" and only ~= "money" then
    -- Each stack by its item and size, found again as it is taken
    -- (PlanSlot), and the largest first (PlanOrder).
    for slot = MAX_ATTACHMENTS, 1, -1 do
      if GetInboxItemLink(index, slot) then
        local _, id, _, count = GetInboxItem(index, slot)
        if only == nil or id == only then
          n = n + 1
          PlanEntry(n, "item", slot, id, tonumber(count) or 1)
        end
      end
    end
    list = PlanEntries(n)
    if n > 1 then table.sort(list, PlanOrder) end
  else
    list = PlanEntries(n)
  end

  if n == 0 and only ~= nil and (only == "money" or not Mail.OnlyLeft(index, only)) then
    -- A take of one thing alone and none of it here: taken since it was
    -- queued, or the gold left at Blizzard's question, which stays as the
    -- player said. What else the mail holds is not this take's to judge:
    -- nothing is forgotten, and nothing is noted of a letter.
    if leftGold and Mail.MoneyLeft(index) > 0 then return JobFinish("refused", 0, nil) end
    return JobFinish("collected")
  end

  if n == 0 then
    -- The header still counts items that no link shows: they have not loaded
    -- (the fetch above finds every link nil until it lands, and an item the
    -- client has not described yet can trail it). Looked at once more after
    -- RETRY_SETTLE, as a take that did not land is tried once more (RunPlan)
    -- -- with the body fetched once more where it was to be and not one link
    -- has come, as a fetch that did not land is tried again -- never for a
    -- mail that owes a C.O.D., whose first take pays: that waits for the
    -- player's next click. Still nothing, and the mail is left as it is --
    -- nothing was taken and nothing is known, so it is not called collected
    -- and nothing is recorded.
    local _, _, _, _, _, codNow, _, itemsNow = GetInboxHeaderInfo(index)
    if (tonumber(itemsNow) or 0) > 0 and Fingerprint(index) == j.fingerprint then
      if j.relooked or (tonumber(codNow) or 0) > 0 or type(C_Timer) ~= "table" then
        return JobFinish("refused", 0, nil)
      end
      j.relooked = true
      -- Not one link from the fetch: the client's own delete may have taken
      -- its moment.
      if j.needFetch and j.fetchGone and Mail.AttachmentsLeft(index) == 0 then TrackUnanswered(j.fetchGone) end
      j.pending = "relook"
      C_Timer.After(RETRY_SETTLE, JobRelook)
      return
    end
    -- Only the gold left at Blizzard's question: it stays, as the player said.
    if leftGold and Mail.MoneyLeft(index) > 0 then return JobFinish("refused", 0, nil) end
    -- Nothing left to take: the mail is empty, so whatever was refused before
    -- is no longer true of it.
    ForgetStuck(j.fingerprint)
    -- A letter with nothing in it is dealt with by reading it, and the fetch
    -- above just did: History lists it, however it was collected.
    if not j.wasRead and j.needFetch then HistoryNote(j.record, "read") end
    return JobFinish("collected")
  end

  j.pending = "plan"
  -- An attempt on everything in the mail (RunPlan's `whole`) unless it takes
  -- one thing alone, whose refusals join what the registry has, as a tile's
  -- take's do.
  RunPlan(index, j.fingerprint, list, JobPlanDone, j.record, j.opts and j.opts.keepFree, only == nil, j.clicked,
    j.opts and j.opts.onTake)
end

-- The channel is idle: the fetch, or the plan where none is needed.
local function JobStart()
  local j = job
  if j.pending ~= "start" then return end
  j.pending = nil
  if not j.needFetch then return JobExecute() end
  local at = TrackWhere(j.index)
  if type(at) ~= "number" then return JobFinish("moved") end
  j.index = at
  if j.clicked and not Mail.StillClicked(j.index, j.clicked) then return JobFinish("moved") end
  if Fingerprint(j.index) ~= j.fingerprint then return JobFinish("moved") end
  -- The body comes back with the fetch: History keeps a letter's words (the
  -- mail may be deleted once it is finished with).
  j.fetchGone = track.gone
  local body = GetInboxText(j.index)
  if j.record and type(body) == "string" and body ~= "" then j.record.body = body end
  j.pending = "fetch"
  WaitForCommand(JobOnFetched)
end

local function JobStartTimeout()
  if job.pending ~= "start" then return end
  job.pending = nil
  JobFinish("timeout")
end

-- index, onDone [, opts] -> nothing. onDone(status, refusedCount, reason, kind,
-- paid, money, record): `paid` is the C.O.D. a take paid, in copper, from the
-- plan's own evidence (RunPlan), or nil, and `money` the gold its takes were
-- seen to take -- whatever the status, "moved" included; `record` is the
-- History record the takes went to (opts.history, or one begun here), for a
-- caller that comes back to the same mail to hand on.
-- opts.history    the History record of this mail's earlier takes, so the
--                 mail stays one History entry however many times it is
--                 taken from.
--
-- opts.skipFetch  the caller has already loaded this mail's body (the detail
--                 overlay has), so the fetch would be a wasted round trip that
--                 can also race a cached response.
-- opts.keepFree   a collect run's "Keep bag slots free": the general bag slots
--                 it leaves free (RunPlan). A mail with items met at that
--                 point, with no gold to take and nothing that fits a
--                 special bag or the reagent bag with room, is left as it
--                 is -- not even fetched, so it stays unread.
-- opts.moves      a collect run, which keeps what each mail is and finds it
--                 again when it is answered "moved".
-- opts.allowCOD   the caller has just had the player confirm this mail's
--                 C.O.D., and opts.clicked is what was clicked (Mail.Clicked):
--                 the only way a take that pays is ever sent.
-- opts.only       one thing alone is taken from the mail: an item's id, which
--                 is every stack of that item and never the gold, or "money",
--                 the gold and never an item. Everything above holds as it
--                 does for the whole mail: a C.O.D. mail is refused, the
--                 slots kept free are kept, the mail is followed. What it
--                 leaves in the mail is as a tile's take leaves it
--                 (Mail.TakeAttachment, Mail.TakeMoney): a mail it took an
--                 item from was fetched first, so it reads read; it is
--                 "collected" once none of that one thing is left, whatever
--                 else the mail still holds; and its takes are one History
--                 record.
-- opts.onTake     called with nothing each time one of the mail's takes
--                 lands (its gold, or one stack): a collect run's progress
--                 line (CollectTab, Run.Took). One function the caller keeps,
--                 not one made per mail.
function Mail.CollectMail(index, onDone, opts)
  if testHold then
    if onDone then onDone("closed", 0, nil) end
    return
  end
  local token = Claim()
  if not token then
    if onDone then onDone("busy", 0, nil) end
    return
  end
  local j = job
  j.token, j.onDone, j.opts, j.index = token, onDone, opts, index
  -- The C.O.D. a take of the plan paid (RunPlan's evidence), told with
  -- whatever the answer is.
  j.paid, j.tookMoney, j.record, j.clicked, j.pending = nil, 0, nil, nil, nil
  j.relooked, j.fetchGone, j.needFetch = false, nil, false

  if not MailboxOpen() then return JobFinish("closed") end

  local fingerprint = Fingerprint(index)
  if not fingerprint then return JobFinish("collected") end
  j.fingerprint = fingerprint
  -- Followed from here ("the inbox, followed"): each command goes to the
  -- mail where it is, and is judged there.
  TrackBegin(index)

  local _, _, _, _, money, cod, _, itemCount, wasRead = GetInboxHeaderInfo(index)
  money = tonumber(money) or 0
  itemCount = tonumber(itemCount) or 0
  j.money, j.itemCount, j.wasRead = money, itemCount, wasRead
  -- Taken before anything moves: the entry names the mail as it arrived.
  j.record = HistoryRecord(index, opts and opts.history)

  -- TakeInboxItem on a C.O.D. mail PAYS it, and only the single-mail path --
  -- which just showed the player this exact mail's amount -- may do that
  -- (opts.allowCOD). Bulk queues exclude C.O.D. at build time, but that
  -- exclusion named an index, and indices shift: this is the last look before
  -- any command (even the read-marking body fetch) is issued, so the promise
  -- is enforced here, on the mail the index names NOW. Refused with no count:
  -- nothing was taken, nothing is stuck, the mail is not this caller's to
  -- touch.
  if (tonumber(cod) or 0) > 0 and not (opts and opts.allowCOD) then
    return JobFinish("refused", 0, nil)
  end
  -- The C.O.D. the player confirmed: every command on it goes only to where
  -- the mail clicked is known to be, while it reads as it did ("The C.O.D.
  -- the player confirmed"), from here to the plan's last take.
  if (tonumber(cod) or 0) > 0 then
    j.clicked = opts.clicked or Mail.Clicked(index)
    if not Mail.StillClicked(index, j.clicked) then return JobFinish("moved") end
  end

  -- A take of one thing alone (opts.only) from a mail that holds none of
  -- it: nothing to take, and the mail is left as it is, not even fetched.
  local only = opts and opts.only or nil
  if only ~= nil and not Mail.OnlyLeft(index, only) then return JobFinish("collected") end

  -- The run keeps bag slots free and has reached them: a mail that holds
  -- only items has nothing this run may take, and fetching it would only
  -- mark it read (Mail.KeptBack).
  if Mail.KeptBack(index, opts) then return JobFinish("refused", 0, nil, "keep") end

  -- The body fetch does two jobs: it loads the attachment links (which are nil
  -- until it lands -- enumerating before that finds nothing, which is what makes
  -- a naive implementation report "collected 40 mails" while collecting none),
  -- and it marks the mail read so the server clears its "new mail" flag.
  --
  -- A money-only mail with no text of its own needs neither: taking its money
  -- empties it and the server deletes it, so there is nothing left to be
  -- unread. Skipping the fetch there saves a full round trip per mail, and
  -- auction gold is the bulk case.
  local needFetch = not (opts and opts.skipFetch)
  -- A letter with words of its own (Mail.HasOwnText) is fetched however
  -- little it holds, read or unread: it outlives its gold, the fetch is what
  -- hands its words to History -- the only copy once the "delete" read-mail
  -- mode has removed the letter -- and it marks the letter read, as taking
  -- an item from one does, so an emptied letter reads finished.
  -- The gold alone (opts.only) needs no link either, whatever else the mail
  -- holds: taken as the coin tile takes it (Mail.TakeMoney), which reads
  -- only a letter with words of its own.
  if (itemCount == 0 or only == "money") and money > 0 and not Mail.HasOwnText(index) then
    needFetch = false
  end

  -- skipFetch is a hint, not a promise. If the header says this mail has
  -- attachments and not one link has loaded, the body was never fetched -- so
  -- enumerating now would build an empty plan and report the mail collected
  -- while every attachment was still in it. Fetch regardless.
  if not needFetch and itemCount > 0 and only ~= "money" and Mail.AttachmentsLeft(index) == 0 then
    needFetch = true
  end

  if type(GetInboxText) ~= "function" then needFetch = false end
  j.needFetch = needFetch

  j.pending = "start"
  WhenIdle(JobStart, JobStartTimeout)
end

-- One attachment slot of a mail whose body is already loaded.
-- onDone(status, refusedCount, reason, kind), as Mail.CollectMail's.
--
-- opts.fetch  the caller may be taking from a mail whose body was never
--             fetched (the Mail tab's fan, which opens on a hover): the slot's
--             link is nil until the fetch lands, so where it is, the body is
--             fetched first, inside this take's own claim of the channel, as
--             Mail.CollectMail fetches before it enumerates. The fetch marks
--             the mail read, as taking anything from it would.
-- opts.allowCOD, opts.clicked  as Mail.CollectMail's: a tile of a C.O.D. mail
--             is taken, and paid for, only while the index still reads as what
--             the player clicked, with the inbox listing as many mails.
function Mail.TakeAttachment(index, slot, onDone, opts)
  if testHold then
    if onDone then onDone("closed", 0, nil) end
    return
  end
  local token = Claim()
  local finished = false
  -- As Mail.CollectMail's: the C.O.D. the take paid, from RunPlan's evidence.
  local paid = nil

  local function finish(status, refusedCount, reason, kind)
    if finished then return end
    finished = true
    TrackEnd()
    Release(token)
    if onDone then onDone(status, tonumber(refusedCount) or 0, reason, kind, paid) end
  end

  if not token then
    if onDone then onDone("busy", 0, nil) end
    return
  end
  if not MailboxOpen() then return finish("closed") end
  if type(TakeInboxItem) ~= "function" then return finish("collected") end

  local fingerprint = Fingerprint(index)
  -- Followed from here, as Mail.CollectMail's mail is.
  if fingerprint then TrackBegin(index) end
  -- Not loaded yet, and the caller asked for the fetch: the slot must at
  -- least hold an item the header knows of. Or loaded, by a reading
  -- earlier than this record's, with the letter's words not in it: fetched
  -- again for them, as a collect fetches every letter it takes from, since
  -- History is the only copy once the "delete" read-mail mode has removed
  -- the letter.
  local linked = fingerprint ~= nil and GetInboxItemLink(index, slot) ~= nil
  local fetch = fingerprint ~= nil and opts ~= nil and opts.fetch and type(GetInboxText) == "function"
    and ((not linked and GetInboxItem(index, slot) ~= nil)
      or (linked and opts.history ~= nil and opts.history.body == nil and Mail.HasOwnText(index)))
  if not fingerprint or not (fetch or linked) then
    return finish("collected")
  end

  -- The FIRST take from a C.O.D. mail pays the whole amount, and this path is
  -- reachable from a preview overlay opened on any mail. Same choke-point rule
  -- as Mail.CollectMail: no caller pays without opts.allowCOD, which only the
  -- flows that just confirmed this mail's amount with the player may pass.
  local _, _, _, _, _, codNow = GetInboxHeaderInfo(index)
  if (tonumber(codNow) or 0) > 0 and not (opts and opts.allowCOD) then
    return finish("refused", 0, nil)
  end
  -- The C.O.D. the player confirmed, kept whole from the click to the take
  -- ("The C.O.D. the player confirmed").
  local clicked = nil
  if (tonumber(codNow) or 0) > 0 then
    clicked = opts.clicked or Mail.Clicked(index)
    if not Mail.StillClicked(index, clicked) then return finish("moved") end
  end

  local function take()
    -- The one entry, from the plan's pool: the slot the player picked.
    PlanEntry(1, "item", slot, nil, nil)
    RunPlan(index, fingerprint, PlanEntries(1),
      function(timedOut, refusedCount, reason, current, full, _, missed, moved, closed, paidNow)
        paid = paidNow
        if timedOut then return finish("timeout", refusedCount, reason) end
        -- The mailbox closed before the take was seen to land: nothing is
        -- known to have been taken, and nothing the registry holds is
        -- forgotten.
        if closed then return finish("closed", refusedCount, reason) end
        if full then return finish("refused", refusedCount, reason, "bags") end
        if refusedCount > 0 then return finish("refused", refusedCount, reason) end
        -- The index stopped naming the mail before the take went, or, for a
        -- C.O.D., the inbox stopped listing as many mails: nothing more was
        -- sent, and nothing the registry holds is forgotten.
        if moved then return finish("moved", 0, reason) end
        -- Did not land, unexplained even on its one more try: nothing taken,
        -- nothing recorded, and nothing the registry holds is forgotten.
        if (missed or 0) > 0 then return finish("refused", 0, reason) end
        -- A take that landed is proof the refusal no longer holds -- the player
        -- made room, or dropped the unique they already had. If the next slot
        -- is refused anyway, RunPlan records it again immediately. (Under the
        -- paid fingerprint too, where the take paid a C.O.D.)
        ForgetStuck(fingerprint)
        if current and current ~= fingerprint then ForgetStuck(current) end
        -- The last tile of a mail is over once the header agrees, as a whole
        -- collect is: the reading view's Back asks whether it is finished.
        -- An item is taken only from a mail whose body was fetched, which
        -- read it, so the header owes it the read flag too.
        local at = TrackWhere(index)
        if type(at) ~= "number" then return finish("collected", 0, reason) end
        index = at
        AfterHeaderSettles(index, current or fingerprint, function()
          finish("collected", 0, reason)
        end, true)
      end, opts and opts.history, nil, false, clicked)
  end

  WhenIdle(function()
    local at = TrackWhere(index)
    if type(at) ~= "number" then return finish("moved") end
    index = at
    if clicked and not Mail.StillClicked(index, clicked) then return finish("moved") end
    if not fetch then return take() end
    -- The body first, and the take only once it has landed, on the same
    -- mail, with the slot's item now named by a link (Mail.CollectMail).
    local body = GetInboxText(index)
    local record = opts.history
    if record and type(body) == "string" and body ~= "" and not record.body then record.body = body end
    WaitForCommand(function(timedOut)
      if timedOut then return finish("timeout") end
      if not MailboxOpen() then return finish("closed") end
      local now = TrackWhere(index)
      if type(now) ~= "number" then return finish("moved") end
      index = now
      if clicked and not Mail.StillClicked(index, clicked) then return finish("moved") end
      if Fingerprint(index) ~= fingerprint then return finish("moved") end
      if not GetInboxItemLink(index, slot) then return finish("collected") end
      take()
    end)
  end, function() finish("timeout") end)
end

-------------------------------------------------------------
-- Command layer :: single irreversible commands
--
-- Statuses: "done" | "timeout" | "busy" | "closed" | "unavailable" | "moved".
-- Both reindex the inbox, so a caller batching them must work downwards.
-- Neither asks for confirmation -- that is the UI's job, and the UI must do it.
--
-- `expected` (optional): the fingerprint of the mail the caller means, read
-- when the player acted. The command waits for an idle channel, and another
-- addon's command landing in that wait can reindex the inbox, so the mail is
-- followed there ("the inbox, followed") and checked immediately before the
-- command goes, as Mail.DeleteMails does: a mail that has moved where it
-- cannot be followed, or reads as another, is left alone and the answer is
-- "moved", with nothing sent.
--
-- `stamp` (optional): Mail.Stamp as `index` was read -- at the click, where
-- a question stands between the click and the command. The mail is followed
-- from then, not from the answer: a twin of it sliding into the index while
-- the question waits reads exactly as it did.
--
-- `item` (optional): the first item the mail held as the question asked
-- (Mail.FirstItem). Twins can share sender, subject and C.O.D. and hold
-- different things; the command goes only to a mail still holding it.
-------------------------------------------------------------

-- issue(at) sends the command to the mail at `at` and answers whether it may
-- empty the mail and see it go; judge(where), where given, reads what it did
-- once its handshake clears, with the mail's index then (or nil, gone, or
-- false, not known), and answers whether the mail is now on its way out.
local function SingleCommand(issue, onDone, index, expected, judge, stamp, item, fetch)
  if testHold then
    if onDone then onDone("closed") end
    return
  end
  local token = Claim()
  if not token then
    if onDone then onDone("busy") end
    return
  end

  local finished = false
  local function finish(status)
    if finished then return end
    finished = true
    TrackEnd()
    Release(token)
    if onDone then onDone(status) end
  end

  if not MailboxOpen() then return finish("closed") end
  -- Where the mail read at `stamp` is now (see `stamp` above).
  if type(stamp) == "number" then
    local now = Mail.Rebase(index, stamp)
    if type(now) ~= "number" then return finish("moved") end
    index = now
  end
  TrackBegin(index)

  -- `fetch(at)`, where given, may read the mail first: true when it fetched
  -- the body, and the command then waits for that fetch and looks again.
  -- A mail the command read is over once the header says read ("Letting
  -- the header catch up").
  local fetched = false
  local function command()
    -- The last look before the command (see `expected` above).
    local at = TrackWhere(index)
    if type(at) ~= "number" then return finish("moved") end
    if expected and Fingerprint(at) ~= expected then return finish("moved") end
    if item ~= nil and FirstItem(at) ~= item then return finish("moved") end
    if fetch and not fetched and fetch(at) then
      fetched, index = true, at
      WaitForCommand(function(timedOut)
        if timedOut then return finish("timeout") end
        if not MailboxOpen() then return finish("closed") end
        command()
      end)
      return
    end
    local leaves = issue(at)
    TrackMayEmpty(leaves)
    WaitForCommand(function(timedOut)
      if timedOut then return finish("timeout") end
      local where = TrackWhere(at)
      local going
      if judge then going = judge(where) else going = leaves end
      TrackSettled(going and true or false)
      if fetched and type(where) == "number" then
        return AfterHeaderSettles(where, Fingerprint(where), function() finish("done") end, true)
      end
      finish("done")
    end)
  end
  WhenIdle(command, function() finish("timeout") end)
end

function Mail.DeleteMail(index, onDone, expected, stamp, item)
  if testHold then
    if onDone then onDone("closed") end
    return
  end
  if type(DeleteInboxItem) ~= "function" then
    if onDone then onDone("unavailable") end
    return
  end
  SingleCommand(function(at)
    DeleteInboxItem(at)
    Mail.NoteDelete()
    return true
  end, onDone, index, expected, nil, stamp, item)
end

-- The money alone, for the reading view's coin tile. Same channel rules as
-- everything else: one command at a time, settled by the inbox update.
-- `history` is the reading view's record for this mail, so the coin and the
-- items taken after it land in one History entry. `expected` and `stamp`,
-- as the single commands': the fingerprint of the mail clicked, and the
-- stamp its index was read at; the gold goes only from that mail, followed
-- to where it is ("moved", with nothing sent, otherwise).
function Mail.TakeMoney(index, onDone, history, expected, stamp)
  if testHold then
    if onDone then onDone("closed") end
    return
  end
  if type(TakeInboxMoney) ~= "function" then
    if onDone then onDone("unavailable") end
    return
  end
  if type(stamp) == "number" then
    local now = Mail.Rebase(index, stamp)
    if type(now) ~= "number" then
      if onDone then onDone("moved") end
      return
    end
    index = now
  end
  if expected and Fingerprint(index) ~= expected then
    if onDone then onDone("moved") end
    return
  end
  -- The coin tile's take is recorded like a run's (Core/MailMemory.lua, 2c),
  -- and only once the sum has actually left the mail: "done" means only that
  -- the handshake cleared.
  local record = HistoryRecord(index, history)
  local fingerprint = Fingerprint(index)
  local amount = Mail.MoneyLeft(index)
  -- Held as a run's take is ("Mail on its way out"): a gold-only mail with
  -- no text goes with its gold.
  local markSender, markSubject
  -- A letter with words of its own is read first, as a collect reads every
  -- letter it takes from (Mail.CollectMail): unread, or read before this
  -- record began and its words not in it. The fetch marks it read, so a
  -- letter whose gold was the last of it reads finished, and hands its
  -- words to History, the only copy once the "delete" read-mail mode has
  -- removed it.
  local function fetch(at)
    if type(GetInboxText) ~= "function" or not Mail.HasOwnText(at) then return false end
    local _, _, _, _, _, _, _, _, wasRead = GetInboxHeaderInfo(at)
    if wasRead and not (record and record.body == nil) then return false end
    local body = GetInboxText(at)
    if record and type(body) == "string" and body ~= "" and not record.body then record.body = body end
    return true
  end
  SingleCommand(function(at)
    markSender, markSubject = LeavingMark(at)
    HoldLeaving(markSender, markSubject)
    -- Gold the last of what the mail holds, with no text of its own: it goes
    -- with its gold.
    local leaves = Mail.AttachmentsLeft(at) == 0 and not Mail.HasOwnText(at)
    -- The server may ask the player about this gold first (a stranger's).
    stranger.Arm("single", fingerprint, at, amount)
    TakeInboxMoney(at)
    return leaves
  end, function(status)
    -- Its own take only: a "busy" answer leaves the sequence that has the
    -- channel armed as it was.
    if status ~= "busy" and stranger.armed == "single" then stranger.armed = nil end
    if onDone then onDone(status) end
  end, index, expected, function(where)
    -- Landed: the sum has left the mail where it is, or the mail, emptied
    -- by it, has gone.
    if amount > 0 and (where == nil
        or (type(where) == "number" and (Fingerprint(where) ~= fingerprint or Mail.MoneyLeft(where) < amount))) then
      HoldLeaving(markSender, markSubject)
      HistoryNote(record, "money", amount)
      return type(where) == "number" and Mail.MoneyLeft(where) <= 0 and Mail.AttachmentsLeft(where) == 0
        and not Mail.HasOwnText(where)
    end
    return false
  end, nil, nil, fetch)
end

-- at -> what the mail there holds, for Mail Memory once it has gone back
-- (MailMemory.ReturnRecord, which keeps only those sent back to one of the
-- player's own characters): read just before the command goes. Its items
-- as Sent keeps them, one entry per link. nil for a mail with no sender.
function Mail.ReturnCapture(at)
  local _, _, sender, subject, money, cod = GetInboxHeaderInfo(at)
  if type(sender) ~= "string" or sender == "" then return nil end
  local items
  if type(GetInboxItemLink) == "function" then
    for slot = 1, MAX_ATTACHMENTS do
      local link = GetInboxItemLink(at, slot)
      if type(link) == "string" and link ~= "" then
        local _, _, _, count = GetInboxItem(at, slot)
        count = tonumber(count) or 1
        items = items or {}
        local merged = false
        for j = 1, #items do
          if items[j].l == link then
            items[j].n = items[j].n + count
            merged = true
            break
          end
        end
        if not merged then items[#items + 1] = { l = link, n = count } end
      end
    end
  end
  money, cod = tonumber(money) or 0, tonumber(cod) or 0
  return { s = sender, sub = tostring(subject or ""), it = items, m = (money > 0) and money or nil,
    c = (cod > 0) and cod or nil }
end

local sweep

function Mail.ReturnMail(index, onDone, expected, stamp, item)
  if testHold then
    if onDone then onDone("closed") end
    return
  end
  if type(ReturnInboxItem) ~= "function" then
    if onDone then onDone("unavailable") end
    return
  end
  -- What the mail held, read just before the command goes, and handed to
  -- Mail Memory only once the mail has left the inbox by it (the judge,
  -- below; Mail.ReturnCapture).
  local capture
  SingleCommand(function(at)
    capture = Mail.ReturnCapture(at)
    ReturnInboxItem(at)
    return true
  end, onDone, index, expected, function(where)
    -- Confirmed: the mail is gone from the inbox (nil), not merely asked.
    if where == nil and capture then
      local MM = ns.MailMemory
      -- Guarded: an error there is reported, and the command's own end
      -- (the channel released, the caller told) still comes.
      if MM and type(MM.ReturnRecord) == "function" then sweep.Call(MM.ReturnRecord, capture) end
    end
    capture = nil
    return true
  end, stamp, item)
end

-- Deletes a list of mails, one command at a time, stopping at the first
-- handshake that times out rather than firing the next into a busy server.
-- onDone(deletedCount, status) where status is "done" | "timeout" | "busy" |
-- "closed" | "unavailable".
--
-- The list is sorted descending here regardless of what the caller passed:
-- deleting reindexes the inbox, and a caller that got the order wrong would
-- delete mail the player never selected.
--
-- `expected` (optional): index -> fingerprint, what the caller believes each
-- index names -- captured when its confirmation dialog went up. Deleting is
-- the irreversible command, so each index is re-verified immediately before
-- its DeleteInboxItem and skipped on a mismatch: the inbox can reindex while
-- a dialog waits AND between the sweep's own commands (a mail arriving
-- mid-sweep shifts every index), and a skipped mail costs one more click
-- where a wrong delete costs the mail. Each is followed from `stamp`
-- (Mail.Stamp, taken as the indices were read; now when not given) to where
-- it is ("the inbox, followed"), and checked there. And only finished mail
-- goes (Mail.IsReadPersistent, asked again right before each command): read,
-- with no gold and nothing attached, so a sweep never deletes a mail that
-- still holds something or has not been read.
--
-- The sweep under way: one at a time (it owns the channel), so its state is
-- this one table, kept, and its steps the functions below it, not closures
-- made per sweep or per delete. `pending` names the handshake it waits on.
--
-- The same table runs the return sweep (Mail.ReturnMails, below): `kind`
-- says which ("delete" | "return"), `want` is what the player agreed to
-- return, and `deleted` counts what went either way.
sweep = {
  token = nil, onDone = nil, expected = nil, stamp = 0,
  list = {}, n = 0, cursor = 0, deleted = 0, pending = nil,
  kind = nil, want = nil, at = nil, capture = nil, waiting = false, waitArmed = 0, waitFired = 0,
  seen = false, listening = false,
  -- A return command is out and its mail not yet seen to go or stay
  -- (`out`); the game's error words heard for it (`errors`); how long the
  -- inbox's word on a mail still listed after its answer is waited for.
  out = false, errors = false, WAIT = 10,
}

local function SweepOrder(a, b) return a > b end

-- onDone(count, status, n, cursor, unsure): how many went, why it ended,
-- how many it was given, the place in its list it ended at, and (a return
-- sweep only) whether one more mail may have gone that Postbox cannot see:
-- its command was sent and neither its leaving nor its staying is known.
-- `count` is only what is certain.
local function SweepFinish(status)
  local s = sweep
  if not s.token then return end
  s.waiting, s.seen = false, false
  if s.listening then pcall(sweep.Unlisten) end
  if s.errors then
    s.errors = false
    pcall(ErrorWatch.Close)
  end
  if s.out then
    -- The last command's mail, looked for by what it is: listed nowhere
    -- in a box that lists every mail, it went back.
    local ok, gone = pcall(sweep.Absent)
    if ok and gone then
      s.out = false
      sweep.Record()
      s.deleted = s.deleted + 1
    end
  end
  local unsure = s.out
  s.out = false
  local token, onDone, deleted, n, cursor = s.token, s.onDone, s.deleted, s.n, s.cursor
  s.token, s.onDone, s.expected, s.pending = nil, nil, nil, nil
  s.kind, s.want, s.at, s.capture = nil, nil, nil, nil
  TrackEnd()
  Release(token)
  if onDone then onDone(deleted, status, n, cursor, unsure) end
end

local function SweepTimeout()
  SweepFinish("timeout")
end

local SweepStep

local function SweepOnHandshake(timedOut)
  local s = sweep
  local pending = s.pending
  if pending ~= "delete" and pending ~= "return" then return end
  s.pending = nil
  if timedOut then return SweepFinish("timeout") end
  if pending == "return" then return sweep.Run(sweep.Returned) end
  TrackSettled(true)
  TrackEnd()
  s.deleted = s.deleted + 1
  SweepStep()
end

function SweepStep()
  local s = sweep
  s.cursor = s.cursor + 1
  if s.cursor > s.n then return SweepFinish("done") end
  local index = s.list[s.cursor]
  if not MailboxOpen() then return SweepFinish("closed") end
  if s.kind == "return" then return sweep.Run(sweep.ReturnStep) end

  -- The last look before the irreversible command (see the contract above).
  -- A mail that cannot be followed, or reads as another, is skipped, not
  -- chased: fingerprints are not unique across identical auction mails, so
  -- relocating by fingerprint could delete a sibling the caller never
  -- listed. Never by the index alone: the inbox is followed from the sweep's
  -- start (Mail.DeleteMails arms it), and where it cannot be, nothing goes.
  local at = Mail.Rebase(index, s.stamp)
  if type(at) ~= "number" or (s.expected and Fingerprint(at) ~= s.expected[index])
     or not Mail.IsReadPersistent(at) then
    return SweepStep()
  end

  TrackBegin(at)
  TrackMayEmpty(true)
  DeleteInboxItem(at)
  Mail.NoteDelete()
  s.pending = "delete"
  WaitForCommand(SweepOnHandshake)
end

function Mail.DeleteMails(indices, onDone, expected, stamp)
  if testHold then
    if onDone then onDone(0, "closed") end
    return
  end
  if type(DeleteInboxItem) ~= "function" then
    if onDone then onDone(0, "unavailable") end
    return
  end
  -- Followed from here, if it was not already. A question answered after
  -- the mailbox closed and opened again carries a stamp from a reading that
  -- ended with the close: arming the inbox again says so (the stamp follows
  -- nothing), and the sweep deletes nothing by index alone.
  TrackArm()
  if type(stamp) ~= "number" then stamp = Mail.Stamp() end

  local any = false
  for i = 1, #indices do
    if tonumber(indices[i]) then any = true break end
  end
  if not any then
    if onDone then onDone(0, "done") end
    return
  end

  local token = Claim()
  if not token then
    if onDone then onDone(0, "busy") end
    return
  end

  -- The list, highest index first, into the sweep's own.
  local s = sweep
  local list, n = s.list, 0
  for i = 1, #indices do
    local index = tonumber(indices[i])
    if index then
      n = n + 1
      list[n] = index
    end
  end
  for k = #list, n + 1, -1 do list[k] = nil end
  if n > 1 then table.sort(list, SweepOrder) end
  s.token, s.onDone, s.expected, s.stamp = token, onDone, expected, stamp
  s.n, s.cursor, s.deleted, s.pending = n, 0, 0, nil
  s.kind, s.want = "delete", nil

  if not MailboxOpen() then return SweepFinish("closed") end

  WhenIdle(SweepStep, SweepTimeout)
end

-------------------------------------------------------------
-- The return sweep (s33 bagalt): mails the player agreed to send back, in
-- one question (the one bag's tile, with Return and Delete with Alt), sent
-- back one command at a time on the delete sweep's own machinery.
--
-- `want` is what the question named, noted as it went up (Mail.ReturnWant,
-- then Mail.ReturnNote for each mail, in the order the question reads):
-- each mail's place in the inbox, its fingerprint, its sender, what it
-- holds (gold, and each slot's item and count), its time left, and a
-- stamp of the inbox (Mail.Stamp). Nothing else is ever sent back.
--
-- Right before each command the mail is looked at again, all of it: found
-- for certain where it now is (the log, Mail.Rebase; never by its index
-- alone, never by its fingerprint), reading as the same mail, from the
-- same sender, holding exactly what it held, its time left where it was
-- (a twin that arrived later reads otherwise), still holding something,
-- and still one the game sends back (Mail.Returnable). The first mail
-- that fails any of it STOPS the sweep ("changed"): nothing after it is
-- sent, where the delete sweep skips. After each command the mail must be
-- seen to leave the inbox (by the inbox's log, or listed nowhere by what
-- it is); one the game kept by its own error words ("refused", after
-- waiting up to WAIT for the inbox), one whose fate the inbox never told
-- ("unknown"), the mailbox closing ("closed"), no answer ("timeout") and
-- an error in Postbox's own code ("error", reported as any error) stop it
-- too. Whatever stops it, every mail not yet commanded is untouched, and
-- the count is only what is certain: `unsure` says one more may have gone.
--
-- onDone(returned, status, n, cursor, unsure), status "done" | "changed" |
-- "refused" | "unknown" | "closed" | "timeout" | "error" | "busy" |
-- "unavailable". want.onStep
-- (returned, n), where given, hears each mail go. Mail Memory is told of
-- each one only once it has left (Mail.ReturnCapture, MailMemory's
-- ReturnRecord), as for a single return.
-------------------------------------------------------------
do
  local MOD = 2147483629

  -- at -> one number for what the mail holds: its gold, the header's item
  -- count, and each slot's item and count. Nothing is allocated.
  function sweep.Held(at)
    local _, _, _, _, money, _, _, itemCount = GetInboxHeaderInfo(at)
    local h = ((tonumber(money) or 0) % MOD + (tonumber(itemCount) or 0)) % MOD
    for slot = 1, MAX_ATTACHMENTS do
      local name, id, tex, count = GetInboxItem(at, slot)
      if name or id or tex then
        h = (h * 31 + slot * 7 + ((tonumber(id) or 0) % 1000003) * 13 + (tonumber(count) or 0)) % MOD
      end
    end
    return h
  end

  -- at, was, t0 -> whether the mail's time left is where it was at the
  -- question (`was`, read at `t0`), or where it has run down to since
  -- (Mail.StillClicked's rule).
  function sweep.DaysHold(at, was, t0)
    if was == nil then return true end
    local _, _, _, _, _, _, days = GetInboxHeaderInfo(at)
    days = tonumber(days)
    if days == nil then return false end
    local drift = days - was
    if drift < 0 then drift = -drift end
    if drift <= CLICK_DAYS_SLACK then return true end
    local down = days - was + (((type(GetTime) == "function" and GetTime() or 0) - (t0 or 0)) / 86400)
    if down < 0 then down = -down end
    return down <= CLICK_DAYS_SLACK
  end

  function sweep.ReturnStep()
    local s = sweep
    -- Every mail still to go, followed from the last stamp to where it is
    -- now, and the log begun again from here, so a long sweep never runs
    -- past the log's length. One that cannot be followed is lost (-1).
    for j = s.cursor, s.n do
      local was = s.list[j]
      if was > 0 then
        local at = Mail.Rebase(was, s.stamp)
        s.list[j] = (type(at) == "number") and at or -1
      end
    end
    s.stamp = Mail.Stamp()
    local k, w = s.cursor, s.want
    local at = s.list[k]
    if at < 1 or Fingerprint(at) ~= w.expected[k] then return SweepFinish("changed") end
    local _, _, sender, _, money, _, _, itemCount = GetInboxHeaderInfo(at)
    if sender ~= w.senders[k] then return SweepFinish("changed") end
    if not ((tonumber(money) or 0) > 0 or (tonumber(itemCount) or 0) > 0) then return SweepFinish("changed") end
    if sweep.Held(at) ~= w.held[k] or not sweep.DaysHold(at, w.days[k], w.t0) then return SweepFinish("changed") end
    if not Mail.Returnable(at) then return SweepFinish("changed") end
    -- Sent with no question, as holding nothing but one item: still
    -- certain of that now (Mail.OnlyItem), or nothing goes.
    if w.only and not Mail.OnlyItem(at, w.onlyId, w.onlyName) then return SweepFinish("changed") end
    s.capture = Mail.ReturnCapture(at)
    s.at, s.seen = at, false
    TrackBegin(at)
    TrackMayEmpty(true)
    ErrorWatch.Open()
    s.errors, s.out = true, true
    ReturnInboxItem(at)
    s.pending = "return"
    WaitForCommand(SweepOnHandshake)
  end

  -- The inbox heard for the length of a return sweep (Listen at its start,
  -- Unlisten at its end; Postbox's event bus, whose first handler follows
  -- the inbox): an update that no longer lists the mail just commanded is
  -- noted as it comes (`seen`), so a mailbox that closes before the answer
  -- is read still counts what went; after the answer, the wait for it.
  function sweep.Listen()
    local s = sweep
    local bus = ns.Events
    if s.listening or not (bus and type(bus.Register) == "function") then return end
    s.listening = true
    bus.Register("MAIL_INBOX_UPDATE", sweep.OnEvent)
    bus.Register("MAIL_CLOSED", sweep.OnEvent)
  end

  function sweep.Unlisten()
    local s = sweep
    if not s.listening then return end
    s.listening = false
    local bus = ns.Events
    if bus and type(bus.Unregister) == "function" then
      bus.Unregister("MAIL_INBOX_UPDATE", sweep.OnEvent)
      bus.Unregister("MAIL_CLOSED", sweep.OnEvent)
    end
  end

  function sweep.OnEvent(event)
    return sweep.Run(sweep.Heard, event)
  end

  function sweep.Heard(event)
    local s = sweep
    if not s.listening or s.at == nil then return end
    if event == "MAIL_CLOSED" then
      if s.waiting then
        s.waiting = false
        SweepFinish("closed")
      end
      return
    end
    if s.pending == "return" then
      -- The answer not in yet: only noted.
      if TrackWhere(s.at) == nil then s.seen = true end
      return
    end
    if not s.waiting then return end
    local where = TrackWhere(s.at)
    if where == nil then
      s.waiting = false
      return sweep.Went()
    end
    if where == false then
      s.waiting = false
      return sweep.Unsure()
    end
  end

  -- The command's answer: the mail gone (seen go, or gone now), it counts
  -- and the next goes; still listed, the inbox's word on it is waited for,
  -- up to WAIT seconds. One wait at a time, ended by one one-shot timer told
  -- from an older one by two counts; nothing made per wait.
  function sweep.Returned()
    local s = sweep
    if s.seen then return sweep.Went() end
    if not MailboxOpen() then return SweepFinish("closed") end
    local where = TrackWhere(s.at)
    if where == nil then return sweep.Went() end
    if where == false then return sweep.Unsure() end
    if not s.listening or type(C_Timer) ~= "table" then return SweepFinish("unknown") end
    s.waiting = true
    s.waitArmed = s.waitArmed + 1
    C_Timer.After(s.WAIT, sweep.WaitDue)
  end

  -- The wait is over with the mail still listed. It was kept only where
  -- the game said so (its error words heard while the command was out);
  -- otherwise Postbox does not know, and says that ("unknown": one more
  -- may have gone).
  function sweep.WaitDue()
    local s = sweep
    s.waitFired = s.waitFired + 1
    if not (s.waiting and s.waitFired == s.waitArmed) then return end
    s.waiting = false
    local said = nil
    if s.errors then
      s.errors = false
      said = ErrorWatch.Close()
    end
    if said then
      s.out = false
      return SweepFinish("refused")
    end
    SweepFinish("unknown")
  end

  -- The reading cannot follow the mail: a twin of it beside it went or it
  -- did (TrackStayed), which the command's own evidence settles as this one
  -- (TrackWent), as a run settles it; or the mail is listed nowhere in a box
  -- that lists every mail (Absent): it went. Otherwise stop, with the last
  -- mail not known. The next mail is followed again before its command.
  function sweep.Unsure()
    if TrackMaybeWent() then
      TrackWent()
      return sweep.Went()
    end
    if sweep.Absent() then
      TrackEnd()
      return sweep.Went()
    end
    return SweepFinish("changed")
  end

  -- Whether the mail of the command out is listed nowhere: no mail in the
  -- box reads as it did (fingerprint, what it holds, its time left), and
  -- the box lists every mail it has (none past the game's listing could
  -- be it). By what it is, never by its place.
  function sweep.Absent()
    local s = sweep
    local w, k = s.want, s.cursor
    if not (w and w.expected[k]) or not MailboxOpen() then return false end
    local now, total = Mail.InboxNumItems()
    if total > now then return false end
    local fp, held, days = w.expected[k], w.held[k], w.days[k]
    for i = 1, now do
      if Fingerprint(i) == fp and sweep.Held(i) == held and sweep.DaysHold(i, days, w.t0) then return false end
    end
    return true
  end

  -- Mail Memory told of the mail that went (its capture), once.
  function sweep.Record()
    local s = sweep
    local capture = s.capture
    s.capture = nil
    if capture then
      local MM = ns.MailMemory
      if MM and type(MM.ReturnRecord) == "function" then sweep.Call(MM.ReturnRecord, capture) end
    end
  end

  -- fn(a, b) run guarded: an error in it is reported (Report) and goes no
  -- further, so nobody else's code can stop the sweep's own steps.
  function sweep.Call(fn, a, b)
    local ok, err = pcall(fn, a, b)
    if not ok then sweep.Report(err) end
  end

  -- A step of the sweep run guarded: an error ends the sweep cleanly (the
  -- channel released, the listener and the wait gone, the caller told
  -- "error" with what went) and is then reported as any error is.
  function sweep.Run(fn, a)
    local ok, err = pcall(fn, a)
    if ok then return end
    pcall(SweepFinish, "error")
    sweep.Report(err)
  end

  function sweep.Report(err)
    if ns.NoteError then ns.NoteError(err) end
    local handler = type(geterrorhandler) == "function" and geterrorhandler() or nil
    -- The game's own error handler (BugSack and the like hook it); every
    -- client has one.
    if type(handler) == "function" then pcall(handler, err) end
  end

  function sweep.Went()
    local s = sweep
    s.seen, s.at, s.out = false, nil, false
    if s.errors then
      s.errors = false
      ErrorWatch.Close()
    end
    TrackSettled(true)
    TrackEnd()
    sweep.Record()
    s.deleted = s.deleted + 1
    local w = s.want
    if w and w.onStep then sweep.Call(w.onStep, s.deleted, s.n) end
    return SweepStep()
  end
end

-- want -> emptied, for the mails a question names, with the inbox's stamp
-- and the time taken now. Returns want.
function Mail.ReturnWant(want)
  want.list, want.expected = want.list or {}, want.expected or {}
  want.senders, want.held, want.days = want.senders or {}, want.held or {}, want.days or {}
  local n = want.n or 0
  for k = 1, n do
    want.list[k], want.expected[k], want.senders[k], want.held[k], want.days[k] = nil, nil, nil, nil, nil
  end
  want.n = 0
  want.stamp = Mail.Stamp()
  want.t0 = type(GetTime) == "function" and GetTime() or 0
  -- Set by a caller that sends with no question, as one mail holding only
  -- this item (Mail.OnlyItem): checked again before the command.
  want.only, want.onlyId, want.onlyName = false, nil, nil
  return want
end

-- index, want -> the mail at `index` noted as the question shows it (see
-- the return sweep above), the next in the order it will go.
function Mail.ReturnNote(index, want)
  local _, _, sender, _, _, _, days = GetInboxHeaderInfo(index)
  local k = (want.n or 0) + 1
  want.n = k
  want.list[k] = index
  want.expected[k] = Fingerprint(index)
  want.senders[k] = sender
  want.held[k] = sweep.Held(index)
  want.days[k] = tonumber(days)
end

-- want, onDone -> the mails `want` names sent back, one at a time, each
-- checked again right before it goes (the return sweep, above).
function Mail.ReturnMails(want, onDone)
  if testHold then
    if onDone then onDone(0, "closed", 0, 0) end
    return
  end
  if type(ReturnInboxItem) ~= "function" then
    if onDone then onDone(0, "unavailable", 0, 0) end
    return
  end
  local n = type(want) == "table" and tonumber(want.n) or 0
  if n < 1 then
    if onDone then onDone(0, "done", 0, 0) end
    return
  end
  -- Followed from here, if it was not already: a stamp from a reading that
  -- ended with a closed mailbox follows nothing, and the first look stops.
  TrackArm()
  local token = Claim()
  if not token then
    if onDone then onDone(0, "busy", n, 0) end
    return
  end
  local s = sweep
  local list = s.list
  for k = 1, n do list[k] = tonumber(want.list[k]) or -1 end
  for k = #list, n + 1, -1 do list[k] = nil end
  s.token, s.onDone, s.expected, s.stamp = token, onDone, nil, want.stamp
  s.n, s.cursor, s.deleted, s.pending = n, 0, 0, nil
  s.kind, s.want, s.at, s.capture = "return", want, nil, nil

  if not MailboxOpen() then return SweepFinish("closed") end
  sweep.Listen()

  WhenIdle(SweepStep, SweepTimeout)
end

-------------------------------------------------------------
-- Inbox refresh
--
-- CheckInbox has been server-throttled to roughly 30 s since 8.3, and a call
-- inside the cooldown is ignored rather than queued. C_Mail.CanCheckInbox
-- reports both facts, so a refused refresh is rescheduled for when it will
-- actually be honoured instead of being dropped.
--
-- `visit`: the open's number (MailboxUI's _state.visit) when the request is
-- for an open whose list has not come (MailboxUI, InboxAsk); nil when the
-- refresh is wanted whatever has happened since (after a run). A retry made
-- for a visit is let go when that visit has had its MAIL_INBOX_UPDATE in the
-- meantime or is over, so a slow but healthy answer draws no second request.
-- Returns "now" when CheckInbox went out, "later" when it waits for the
-- throttle, nil when this client has no CheckInbox; with "later", second,
-- the seconds until the waiting retry sends it (MailboxUI's InboxAsk times
-- its own look at the answer from then).
--
-- `arrival`: true when the request is for mail that has just arrived
-- (MailboxUI, InboxAsk.Arrived), asked only while nothing is at work on
-- the mail (Mail.AtWork). A retry only an arrival wants is let go if
-- something is at work by the time it is due: a collect run asks again as
-- it ends, and nothing else's commands are crossed by a CheckInbox of
-- ours. Any other request joining it makes it that request's, as before.
-------------------------------------------------------------

-- scheduled: one retry is waiting. visit: whom it is for (nil: anyone, as
-- a run's is; a run's request makes a waiting retry anyone's). due: the
-- GetTime() it runs at, read only while scheduled. arrival: only an
-- arrival wants it (see above).
local refresh = { scheduled = false, visit = nil, due = 0, arrival = false }

function Mail.RequestInboxRefresh(visit, arrival)
  if type(CheckInbox) ~= "function" then return nil end

  if type(C_Mail) ~= "table" or type(C_Mail.CanCheckInbox) ~= "function" then
    CheckInbox()
    return "now"
  end

  local canCheck, secondsUntilNext = C_Mail.CanCheckInbox()
  if canCheck then
    CheckInbox()
    return "now"
  end

  -- One pending retry at a time; a run that finishes inside the cooldown would
  -- otherwise stack a timer per attempt.
  if refresh.scheduled then
    if refresh.visit ~= nil then refresh.visit = visit end
    if not arrival then refresh.arrival = false end
    return "later", math.max(0, refresh.due - GetTime())
  end
  refresh.scheduled, refresh.visit, refresh.arrival = true, visit, arrival == true
  local delay = (tonumber(secondsUntilNext) or 30) + 0.5
  refresh.due = GetTime() + delay
  C_Timer.After(delay, function()
    local forVisit, forArrival = refresh.visit, refresh.arrival
    refresh.scheduled, refresh.visit, refresh.arrival = false, nil, false
    if type(CheckInbox) ~= "function" or not MailboxOpen() then return end
    if forArrival and Mail.AtWork() then return end
    if forVisit ~= nil then
      local UI = ns.MailboxUI
      local state = UI and UI._state
      if not state or state.visit ~= forVisit or state.inboxSeen then return end
    end
    CheckInbox()
  end)
  return "later", delay
end

-- What is at work on the mail right now, as a word, or nil when nothing
-- is: "run", a collect run (the Mail tab's, between its takes too);
-- "channel", any sequence of Postbox's holding the mail channel (a single
-- take, the gold, a sweep, a return or delete pass, Delete all done);
-- "command", a command out with the server whoever sent it (the client's
-- own flag, so another addon's take counts); "send", a send of Postbox's
-- (a mail with the server, a pass moving queued items into the slots, a
-- run of mails between two sends). An arrival asks for nothing while any
-- of these stands (MailboxUI, InboxAsk.Arrived). Calls only; nothing made.
function Mail.AtWork()
  local CT = ns.CollectTab
  if CT and type(CT.IsRunning) == "function" and CT.IsRunning() then return "run" end
  if channelOwner then return "channel" end
  if CommandPending() then return "command" end
  local ST = ns.SendTab
  if ST and type(ST.IsSending) == "function" and ST.IsSending() then return "send" end
  return nil
end
